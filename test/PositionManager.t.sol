// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/MockUSDC.sol";
import "../src/PriceOracle.sol";
import "../src/LiquidityPool.sol";
import "../src/PositionManager.sol";

contract PositionManagerTest is Test {
    MockUSDC        public usdc;
    PriceOracle     public oracle;
    LiquidityPool   public lp;
    PositionManager public pm;

    address public owner;
    address public updater;
    address public alice;
    address public bob;

    // RICE: $17.55 => 1755000000 (8 decimals)
    uint256 constant RICE_PRICE = 1755000000;

    function setUp() public {
        owner   = address(this);
        updater = makeAddr("updater");
        alice   = makeAddr("alice");
        bob     = makeAddr("bob");

        usdc   = new MockUSDC();
        oracle = new PriceOracle();
        lp     = new LiquidityPool(address(usdc));
        pm     = new PositionManager(address(oracle), address(lp), address(usdc));

        // Wire up
        oracle.authorizeUpdater(updater);
        lp.authorizeFeeDepositor(address(pm));

        // Set price
        vm.prank(updater);
        oracle.updatePrice("RICE", RICE_PRICE);

        // Fund treasury
        usdc.mint(owner, 50_000 * 1e6);
        usdc.approve(address(pm), 50_000 * 1e6);
        pm.fundTreasury(50_000 * 1e6);

        // Fund alice
        usdc.mint(alice, 10_000 * 1e6);
    }

    // -- Open Long --

    function test_openLong() public {
        uint256 collateral = 100 * 1e6; // 100 USDC
        uint8 leverage = 2;
        uint256 size = collateral * leverage; // 200 USDC
        uint256 openFee = (size * 10) / 10_000; // 0.1% = 0.02 USDC = 20000

        vm.startPrank(alice);
        usdc.approve(address(pm), collateral + openFee);
        uint256 posId = pm.openLong("RICE", leverage, collateral);
        vm.stopPrank();

        assertEq(posId, 0);

        PositionManager.Position memory pos = pm.getPosition(0);
        assertEq(pos.trader, alice);
        assertEq(keccak256(bytes(pos.symbol)), keccak256(bytes("RICE")));
        assertTrue(pos.direction == PositionManager.Direction.LONG);
        assertEq(pos.collateral, collateral);
        assertEq(pos.size, size);
        assertEq(pos.entryPrice, RICE_PRICE);
        assertEq(pos.leverage, leverage);
        assertTrue(pos.status == PositionManager.Status.OPEN);
    }

    // -- Open Short --

    function test_openShort() public {
        uint256 collateral = 100 * 1e6;
        uint8 leverage = 3;
        uint256 size = collateral * leverage;
        uint256 openFee = (size * 10) / 10_000;

        vm.startPrank(alice);
        usdc.approve(address(pm), collateral + openFee);
        uint256 posId = pm.openShort("RICE", leverage, collateral);
        vm.stopPrank();

        PositionManager.Position memory pos = pm.getPosition(posId);
        assertTrue(pos.direction == PositionManager.Direction.SHORT);
        assertEq(pos.size, size);
    }

    // -- Validation --

    function test_openZeroCollateralReverts() public {
        vm.prank(alice);
        vm.expectRevert("PM: collateral required");
        pm.openLong("RICE", 2, 0);
    }

    function test_openInvalidLeverageReverts() public {
        vm.startPrank(alice);
        usdc.approve(address(pm), 1000 * 1e6);

        vm.expectRevert("PM: invalid leverage");
        pm.openLong("RICE", 0, 100 * 1e6);

        vm.expectRevert("PM: invalid leverage");
        pm.openLong("RICE", 6, 100 * 1e6);
        vm.stopPrank();
    }

    // -- Close with Profit (Long) --

    function test_closeLongWithProfit() public {
        uint256 collateral = 1000 * 1e6; // 1000 USDC
        uint8 leverage = 2;
        uint256 size = collateral * leverage;
        uint256 openFee = (size * 10) / 10_000;

        vm.startPrank(alice);
        usdc.approve(address(pm), collateral + openFee);
        uint256 posId = pm.openLong("RICE", leverage, collateral);
        vm.stopPrank();

        // Price goes up 10%: $17.55 -> $19.305
        uint256 newPrice = RICE_PRICE * 110 / 100; // 1930500000
        vm.prank(updater);
        oracle.updatePrice("RICE", newPrice);

        // PnL = (newPrice - entry) * size / entry
        // = (1930500000 - 1755000000) * 2000000000 / 1755000000
        // = 175500000 * 2000000000 / 1755000000
        // = 200000000 = 200 USDC (with rounding)
        uint256 aliceBalBefore = usdc.balanceOf(alice);

        vm.prank(alice);
        pm.closePosition(posId);

        uint256 aliceBalAfter = usdc.balanceOf(alice);
        // Should receive collateral + profit - closeFee
        assertTrue(aliceBalAfter > aliceBalBefore);

        PositionManager.Position memory pos = pm.getPosition(posId);
        assertTrue(pos.status == PositionManager.Status.CLOSED);
    }

    // -- Close with Loss (Long) --

    function test_closeLongWithLoss() public {
        uint256 collateral = 1000 * 1e6;
        uint8 leverage = 2;
        uint256 size = collateral * leverage;
        uint256 openFee = (size * 10) / 10_000;

        vm.startPrank(alice);
        usdc.approve(address(pm), collateral + openFee);
        uint256 posId = pm.openLong("RICE", leverage, collateral);
        vm.stopPrank();

        // Price goes down 10%: $17.55 -> $15.795
        uint256 newPrice = RICE_PRICE * 90 / 100;
        vm.prank(updater);
        oracle.updatePrice("RICE", newPrice);

        uint256 aliceBalBefore = usdc.balanceOf(alice);

        vm.prank(alice);
        pm.closePosition(posId);

        uint256 aliceBalAfter = usdc.balanceOf(alice);
        // Should receive collateral - loss - closeFee (less than collateral)
        assertTrue(aliceBalAfter > aliceBalBefore); // still gets something back
        assertTrue(aliceBalAfter - aliceBalBefore < collateral); // but less than collateral
    }

    // -- Close Short with Profit --

    function test_closeShortWithProfit() public {
        uint256 collateral = 1000 * 1e6;
        uint8 leverage = 2;
        uint256 size = collateral * leverage;
        uint256 openFee = (size * 10) / 10_000;

        vm.startPrank(alice);
        usdc.approve(address(pm), collateral + openFee);
        uint256 posId = pm.openShort("RICE", leverage, collateral);
        vm.stopPrank();

        // Price goes down 10% (profitable for short)
        uint256 newPrice = RICE_PRICE * 90 / 100;
        vm.prank(updater);
        oracle.updatePrice("RICE", newPrice);

        uint256 aliceBalBefore = usdc.balanceOf(alice);

        vm.prank(alice);
        pm.closePosition(posId);

        uint256 aliceBalAfter = usdc.balanceOf(alice);
        assertTrue(aliceBalAfter > aliceBalBefore);

        PositionManager.Position memory pos = pm.getPosition(posId);
        assertTrue(pos.status == PositionManager.Status.CLOSED);
    }

    // -- Not your position --

    function test_closeNotYourPositionReverts() public {
        uint256 collateral = 100 * 1e6;
        uint8 leverage = 1;
        uint256 openFee = (collateral * 10) / 10_000;

        vm.startPrank(alice);
        usdc.approve(address(pm), collateral + openFee);
        uint256 posId = pm.openLong("RICE", leverage, collateral);
        vm.stopPrank();

        vm.prank(bob);
        vm.expectRevert("PM: not your position");
        pm.closePosition(posId);
    }

    // -- Close already closed --

    function test_closeAlreadyClosedReverts() public {
        uint256 collateral = 100 * 1e6;
        uint8 leverage = 1;
        uint256 openFee = (collateral * 10) / 10_000;

        vm.startPrank(alice);
        usdc.approve(address(pm), collateral + openFee);
        uint256 posId = pm.openLong("RICE", leverage, collateral);

        pm.closePosition(posId);

        vm.expectRevert("PM: not open");
        pm.closePosition(posId);
        vm.stopPrank();
    }

    // -- Liquidation --

    function test_liquidation() public {
        uint256 collateral = 1000 * 1e6;
        uint8 leverage = 5;
        uint256 size = collateral * leverage;
        uint256 openFee = (size * 10) / 10_000;

        vm.startPrank(alice);
        usdc.approve(address(pm), collateral + openFee);
        uint256 posId = pm.openLong("RICE", leverage, collateral);
        vm.stopPrank();

        // Price drops ~20% => with 5x leverage, loss = 100% of collateral
        // Need loss >= 80% of collateral
        // PnL = (entry - exit) * size / entry
        // For 80% loss: 0.8 * 1000e6 = 800e6
        // 800e6 = priceDrop * 5000e6 / entry
        // priceDrop = 800e6 * entry / 5000e6 = 0.16 * entry
        // So exit = entry * 0.84 = 1474200000
        uint256 crashPrice = RICE_PRICE * 84 / 100; // ~$14.742
        vm.prank(updater);
        oracle.updatePrice("RICE", crashPrice);

        assertTrue(pm.isLiquidatable(posId));

        uint256 bobBalBefore = usdc.balanceOf(bob);

        vm.prank(bob);
        pm.liquidate(posId);

        uint256 bobBalAfter = usdc.balanceOf(bob);
        uint256 reward = (collateral * 500) / 10_000; // 5% = 50 USDC
        assertEq(bobBalAfter - bobBalBefore, reward);

        PositionManager.Position memory pos = pm.getPosition(posId);
        assertTrue(pos.status == PositionManager.Status.LIQUIDATED);
    }

    function test_notLiquidatableReverts() public {
        uint256 collateral = 100 * 1e6;
        uint8 leverage = 1;
        uint256 openFee = (collateral * 10) / 10_000;

        vm.startPrank(alice);
        usdc.approve(address(pm), collateral + openFee);
        uint256 posId = pm.openLong("RICE", leverage, collateral);
        vm.stopPrank();

        // Price unchanged, should not be liquidatable
        assertFalse(pm.isLiquidatable(posId));

        vm.prank(bob);
        vm.expectRevert("PM: not liquidatable");
        pm.liquidate(posId);
    }

    // -- Unrealized PnL --

    function test_getUnrealizedPnL() public {
        uint256 collateral = 1000 * 1e6;
        uint8 leverage = 2;
        uint256 size = collateral * leverage;
        uint256 openFee = (size * 10) / 10_000;

        vm.startPrank(alice);
        usdc.approve(address(pm), collateral + openFee);
        uint256 posId = pm.openLong("RICE", leverage, collateral);
        vm.stopPrank();

        // Price up 5%
        uint256 newPrice = RICE_PRICE * 105 / 100;
        vm.prank(updater);
        oracle.updatePrice("RICE", newPrice);

        (int256 pnl, uint256 currentPrice) = pm.getUnrealizedPnL(posId);
        assertEq(currentPrice, newPrice);
        assertTrue(pnl > 0);
    }

    function test_getUnrealizedPnLClosedReverts() public {
        uint256 collateral = 100 * 1e6;
        uint8 leverage = 1;
        uint256 openFee = (collateral * 10) / 10_000;

        vm.startPrank(alice);
        usdc.approve(address(pm), collateral + openFee);
        uint256 posId = pm.openLong("RICE", leverage, collateral);
        pm.closePosition(posId);
        vm.stopPrank();

        vm.expectRevert("PM: not open");
        pm.getUnrealizedPnL(posId);
    }

    // -- Open Fee goes to LP --

    function test_openFeeGoesToLP() public {
        uint256 collateral = 1000 * 1e6;
        uint8 leverage = 2;
        uint256 size = collateral * leverage;
        uint256 expectedFee = (size * 10) / 10_000; // 0.1% of 2000 = 2 USDC

        uint256 lpBalBefore = usdc.balanceOf(address(lp));

        vm.startPrank(alice);
        usdc.approve(address(pm), collateral + expectedFee);
        pm.openLong("RICE", leverage, collateral);
        vm.stopPrank();

        assertEq(usdc.balanceOf(address(lp)) - lpBalBefore, expectedFee);
    }

    // -- Multiple positions --

    function test_multiplePositionIds() public {
        uint256 collateral = 100 * 1e6;
        uint8 leverage = 1;
        uint256 openFee = (collateral * 10) / 10_000;

        vm.startPrank(alice);
        usdc.approve(address(pm), (collateral + openFee) * 3);

        uint256 id0 = pm.openLong("RICE", leverage, collateral);
        uint256 id1 = pm.openShort("RICE", leverage, collateral);
        uint256 id2 = pm.openLong("RICE", leverage, collateral);
        vm.stopPrank();

        assertEq(id0, 0);
        assertEq(id1, 1);
        assertEq(id2, 2);
        assertEq(pm.nextPositionId(), 3);
    }

    // -- Admin --

    function test_fundTreasury() public {
        uint256 pmBalBefore = usdc.balanceOf(address(pm));
        usdc.mint(owner, 5000 * 1e6);
        usdc.approve(address(pm), 5000 * 1e6);
        pm.fundTreasury(5000 * 1e6);
        assertEq(usdc.balanceOf(address(pm)), pmBalBefore + 5000 * 1e6);
    }

    function test_withdrawTreasury() public {
        uint256 ownerBalBefore = usdc.balanceOf(owner);
        pm.withdrawTreasury(1000 * 1e6);
        assertEq(usdc.balanceOf(owner), ownerBalBefore + 1000 * 1e6);
    }

    function test_nonOwnerCannotFundTreasury() public {
        vm.prank(alice);
        vm.expectRevert();
        pm.fundTreasury(100 * 1e6);
    }

    function test_nonOwnerCannotWithdrawTreasury() public {
        vm.prank(alice);
        vm.expectRevert();
        pm.withdrawTreasury(100 * 1e6);
    }

    // -- Constants --

    function test_constants() public view {
        assertEq(pm.MAX_LEVERAGE(), 5);
        assertEq(pm.LIQUIDATION_THRESHOLD(), 80);
        assertEq(pm.OPEN_FEE_BPS(), 10);
        assertEq(pm.CLOSE_FEE_BPS(), 10);
        assertEq(pm.LIQUIDATION_REWARD_BPS(), 500);
        assertEq(pm.BPS_DIVISOR(), 10_000);
    }
}
