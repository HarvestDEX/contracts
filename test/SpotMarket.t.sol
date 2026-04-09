// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/MockUSDC.sol";
import "../src/PriceOracle.sol";
import "../src/CommodityToken.sol";
import "../src/LiquidityPool.sol";
import "../src/SpotMarket.sol";

contract SpotMarketTest is Test {
    MockUSDC       public usdc;
    PriceOracle    public oracle;
    LiquidityPool  public lp;
    SpotMarket     public spot;
    CommodityToken public riceToken;

    address public owner;
    address public updater;
    address public alice;

    // RICE price: $17.55 => 1755000000 (8 decimals)
    uint256 constant RICE_PRICE = 1755000000;

    function setUp() public {
        owner   = address(this);
        updater = makeAddr("updater");
        alice   = makeAddr("alice");

        // Deploy core contracts
        usdc   = new MockUSDC();
        oracle = new PriceOracle();
        lp     = new LiquidityPool(address(usdc));
        spot   = new SpotMarket(address(oracle), address(lp), address(usdc));

        // Deploy commodity token
        riceToken = new CommodityToken("RICE", "Rice Token", "RICE", "Rice");
        riceToken.setSpotMarket(address(spot));

        // Wire up
        spot.addCommodity("RICE", address(riceToken));
        lp.authorizeFeeDepositor(address(spot));
        oracle.authorizeUpdater(updater);

        // Set price
        vm.prank(updater);
        oracle.updatePrice("RICE", RICE_PRICE);

        // Fund SpotMarket with USDC for sell payouts
        usdc.mint(address(spot), 100_000 * 1e6);

        // Fund alice with USDC
        usdc.mint(alice, 10_000 * 1e6);
    }

    // -- Buy --

    function test_buy() public {
        uint256 tokenAmount = 10 * 1e18; // 10 RICE tokens

        // usdcCost = 10e18 * 1755000000 / 1e8 / 1e12 = 175500000 = 175.5 USDC
        // fee = 175500000 * 30 / 10000 = 526500 = 0.5265 USDC
        // total = 175500000 + 526500 = 176026500

        uint256 expectedCost = (tokenAmount * RICE_PRICE) / 1e8 / 1e12;
        uint256 expectedFee  = (expectedCost * 30) / 10_000;
        uint256 expectedTotal = expectedCost + expectedFee;

        vm.startPrank(alice);
        usdc.approve(address(spot), expectedTotal);
        spot.buy("RICE", tokenAmount);
        vm.stopPrank();

        assertEq(riceToken.balanceOf(alice), tokenAmount);
        // Alice paid expectedTotal USDC
        assertEq(usdc.balanceOf(alice), 10_000 * 1e6 - expectedTotal);
    }

    function test_buyZeroReverts() public {
        vm.prank(alice);
        vm.expectRevert("Spot: amount must be > 0");
        spot.buy("RICE", 0);
    }

    function test_buyUnknownCommodityReverts() public {
        vm.prank(alice);
        vm.expectRevert("Spot: unknown commodity");
        spot.buy("WHEAT", 1e18);
    }

    // -- Sell --

    function test_sell() public {
        uint256 tokenAmount = 10 * 1e18;

        // First buy tokens
        uint256 buyCost = (tokenAmount * RICE_PRICE) / 1e8 / 1e12;
        uint256 buyFee  = (buyCost * 30) / 10_000;
        uint256 buyTotal = buyCost + buyFee;

        vm.startPrank(alice);
        usdc.approve(address(spot), buyTotal);
        spot.buy("RICE", tokenAmount);

        // Now sell them
        uint256 usdcValue = (tokenAmount * RICE_PRICE) / 1e8 / 1e12;
        uint256 sellFee   = (usdcValue * 30) / 10_000;
        uint256 payout    = usdcValue - sellFee;

        uint256 aliceBalBefore = usdc.balanceOf(alice);
        spot.sell("RICE", tokenAmount);
        vm.stopPrank();

        assertEq(riceToken.balanceOf(alice), 0);
        assertEq(usdc.balanceOf(alice), aliceBalBefore + payout);
    }

    function test_sellZeroReverts() public {
        vm.prank(alice);
        vm.expectRevert("Spot: amount must be > 0");
        spot.sell("RICE", 0);
    }

    // -- Fees go to LP --

    function test_feesGoToLP() public {
        uint256 tokenAmount = 10 * 1e18;
        uint256 usdcCost = (tokenAmount * RICE_PRICE) / 1e8 / 1e12;
        uint256 fee      = (usdcCost * 30) / 10_000;
        uint256 total    = usdcCost + fee;

        uint256 lpBalBefore = usdc.balanceOf(address(lp));

        vm.startPrank(alice);
        usdc.approve(address(spot), total);
        spot.buy("RICE", tokenAmount);
        vm.stopPrank();

        assertEq(usdc.balanceOf(address(lp)), lpBalBefore + fee);
        assertEq(lp.totalFeesAccumulated(), fee);
    }

    // -- Preview --

    function test_previewBuy() public view {
        uint256 tokenAmount = 10 * 1e18;
        (uint256 usdcCost, uint256 fee, uint256 total) = spot.previewBuy("RICE", tokenAmount);

        uint256 expectedCost = (tokenAmount * RICE_PRICE) / 1e8 / 1e12;
        uint256 expectedFee  = (expectedCost * 30) / 10_000;

        assertEq(usdcCost, expectedCost);
        assertEq(fee, expectedFee);
        assertEq(total, expectedCost + expectedFee);
    }

    function test_previewSell() public view {
        uint256 tokenAmount = 10 * 1e18;
        (uint256 usdcReceived, uint256 fee) = spot.previewSell("RICE", tokenAmount);

        uint256 expectedValue = (tokenAmount * RICE_PRICE) / 1e8 / 1e12;
        uint256 expectedFee   = (expectedValue * 30) / 10_000;

        assertEq(fee, expectedFee);
        assertEq(usdcReceived, expectedValue - expectedFee);
    }

    // -- Admin --

    function test_addCommodity() public {
        CommodityToken corn = new CommodityToken("CORN", "Corn Token", "CORN", "Corn");
        spot.addCommodity("CORN", address(corn));
        assertEq(spot.commodityTokens("CORN"), address(corn));
    }

    function test_nonOwnerCannotAddCommodity() public {
        vm.prank(alice);
        vm.expectRevert();
        spot.addCommodity("CORN", address(1));
    }

    function test_withdrawUSDC() public {
        uint256 spotBal = usdc.balanceOf(address(spot));
        uint256 ownerBal = usdc.balanceOf(owner);
        spot.withdrawUSDC(1000 * 1e6);
        assertEq(usdc.balanceOf(owner), ownerBal + 1000 * 1e6);
        assertEq(usdc.balanceOf(address(spot)), spotBal - 1000 * 1e6);
    }

    // -- Constants --

    function test_feeBps() public view {
        assertEq(spot.FEE_BPS(), 30);
        assertEq(spot.BPS_DIVISOR(), 10_000);
    }
}
