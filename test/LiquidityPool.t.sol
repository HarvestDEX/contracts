// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/MockUSDC.sol";
import "../src/LiquidityPool.sol";

contract LiquidityPoolTest is Test {
    MockUSDC      public usdc;
    LiquidityPool public lp;

    address public owner;
    address public alice;
    address public bob;
    address public feeDepositor;

    function setUp() public {
        owner        = address(this);
        alice        = makeAddr("alice");
        bob          = makeAddr("bob");
        feeDepositor = makeAddr("feeDepositor");

        usdc = new MockUSDC();
        lp   = new LiquidityPool(address(usdc));

        lp.authorizeFeeDepositor(feeDepositor);

        // Fund users
        usdc.mint(alice, 10_000 * 1e6);
        usdc.mint(bob, 10_000 * 1e6);
        usdc.mint(feeDepositor, 10_000 * 1e6);
    }

    // -- Deposit --

    function test_firstDeposit() public {
        uint256 amount = 1000 * 1e6; // 1000 USDC

        vm.startPrank(alice);
        usdc.approve(address(lp), amount);
        lp.deposit(amount);
        vm.stopPrank();

        // First deposit: 1:1 ratio with 1e12 scaling (6 decimals -> 18 decimals)
        uint256 expectedLP = amount * 1e12;
        assertEq(lp.balanceOf(alice), expectedLP);
        assertEq(usdc.balanceOf(address(lp)), amount);
    }

    function test_depositZeroReverts() public {
        vm.prank(alice);
        vm.expectRevert("LP: amount must be > 0");
        lp.deposit(0);
    }

    function test_secondDepositProportional() public {
        // Alice deposits 1000 USDC
        vm.startPrank(alice);
        usdc.approve(address(lp), 1000 * 1e6);
        lp.deposit(1000 * 1e6);
        vm.stopPrank();

        // Bob deposits 500 USDC
        vm.startPrank(bob);
        usdc.approve(address(lp), 500 * 1e6);
        lp.deposit(500 * 1e6);
        vm.stopPrank();

        // Bob should get half the LP tokens that Alice got
        uint256 aliceLP = lp.balanceOf(alice);
        uint256 bobLP   = lp.balanceOf(bob);
        assertEq(bobLP, aliceLP / 2);
    }

    // -- Withdraw --

    function test_withdraw() public {
        uint256 amount = 1000 * 1e6;

        vm.startPrank(alice);
        usdc.approve(address(lp), amount);
        lp.deposit(amount);

        uint256 lpTokens = lp.balanceOf(alice);
        lp.withdraw(lpTokens);
        vm.stopPrank();

        assertEq(lp.balanceOf(alice), 0);
        assertEq(usdc.balanceOf(alice), 10_000 * 1e6); // Back to original
    }

    function test_withdrawZeroReverts() public {
        vm.prank(alice);
        vm.expectRevert("LP: amount must be > 0");
        lp.withdraw(0);
    }

    function test_withdrawInsufficientReverts() public {
        vm.prank(alice);
        vm.expectRevert("LP: insufficient balance");
        lp.withdraw(1e18);
    }

    function test_withdrawPartial() public {
        uint256 amount = 1000 * 1e6;

        vm.startPrank(alice);
        usdc.approve(address(lp), amount);
        lp.deposit(amount);

        uint256 lpTokens = lp.balanceOf(alice);
        lp.withdraw(lpTokens / 2);
        vm.stopPrank();

        assertEq(lp.balanceOf(alice), lpTokens / 2);
        assertEq(usdc.balanceOf(alice), 10_000 * 1e6 - 500 * 1e6);
    }

    // -- Fees --

    function test_receiveFees() public {
        vm.startPrank(feeDepositor);
        usdc.approve(address(lp), 100 * 1e6);
        lp.receiveFees(100 * 1e6);
        vm.stopPrank();

        assertEq(lp.totalFeesAccumulated(), 100 * 1e6);
        assertEq(usdc.balanceOf(address(lp)), 100 * 1e6);
    }

    function test_receiveFeesUnauthorizedReverts() public {
        vm.prank(alice);
        vm.expectRevert("LP: not authorized");
        lp.receiveFees(100 * 1e6);
    }

    function test_feesIncreaseLPValue() public {
        // Alice deposits 1000 USDC
        vm.startPrank(alice);
        usdc.approve(address(lp), 1000 * 1e6);
        lp.deposit(1000 * 1e6);
        vm.stopPrank();

        // Fees come in: 100 USDC
        vm.startPrank(feeDepositor);
        usdc.approve(address(lp), 100 * 1e6);
        lp.receiveFees(100 * 1e6);
        vm.stopPrank();

        // Pool now has 1100 USDC
        // Alice should be able to withdraw 1100 USDC
        uint256 preview = lp.previewWithdraw(alice);
        assertEq(preview, 1100 * 1e6);
    }

    // -- View --

    function test_lpTokenPriceInitial() public view {
        // No deposits yet
        assertEq(lp.lpTokenPrice(), 1e6);
    }

    function test_lpTokenPriceAfterDeposit() public {
        vm.startPrank(alice);
        usdc.approve(address(lp), 1000 * 1e6);
        lp.deposit(1000 * 1e6);
        vm.stopPrank();

        // 1000 USDC / (1000 * 1e12) LP tokens = 1e6 per LP token (scaled by 1e18)
        // lpTokenPrice = (1000e6 * 1e18) / (1000e6 * 1e12) = 1e6
        assertEq(lp.lpTokenPrice(), 1e6);
    }

    function test_lpTokenPriceAfterFees() public {
        vm.startPrank(alice);
        usdc.approve(address(lp), 1000 * 1e6);
        lp.deposit(1000 * 1e6);
        vm.stopPrank();

        // Add 100 USDC in fees
        vm.startPrank(feeDepositor);
        usdc.approve(address(lp), 100 * 1e6);
        lp.receiveFees(100 * 1e6);
        vm.stopPrank();

        // lpTokenPrice = (1100e6 * 1e18) / (1000e6 * 1e12) = 1.1e6
        assertEq(lp.lpTokenPrice(), 1_100_000);
    }

    function test_previewWithdrawZeroBalance() public view {
        assertEq(lp.previewWithdraw(alice), 0);
    }

    // -- Admin --

    function test_authorizeFeeDepositor() public {
        address newDepositor = makeAddr("newDepositor");
        lp.authorizeFeeDepositor(newDepositor);
        assertTrue(lp.authorizedFeeDepositors(newDepositor));
    }

    function test_nonOwnerCannotAuthorize() public {
        vm.prank(alice);
        vm.expectRevert();
        lp.authorizeFeeDepositor(alice);
    }

    // -- Token metadata --

    function test_lpTokenMetadata() public view {
        assertEq(lp.name(), "HarvestDEX LP");
        assertEq(lp.symbol(), "lpUSDC");
    }
}
