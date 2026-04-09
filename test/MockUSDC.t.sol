// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/MockUSDC.sol";

contract MockUSDCTest is Test {
    MockUSDC public usdc;
    address public owner;
    address public alice;
    address public bob;

    function setUp() public {
        // Warp to a realistic timestamp so faucet cooldown logic works
        // (block.timestamp defaults to 1, but lastClaim defaults to 0,
        //  and the check requires block.timestamp >= lastClaim + 1 day)
        vm.warp(1_700_000_000);

        owner = address(this);
        alice = makeAddr("alice");
        bob   = makeAddr("bob");

        usdc = new MockUSDC();
    }

    function test_decimals() public view {
        assertEq(usdc.decimals(), 6);
    }

    function test_initialMint() public view {
        assertEq(usdc.balanceOf(owner), 100_000 * 1e6);
    }

    function test_nameAndSymbol() public view {
        assertEq(usdc.name(), "Mock USDC");
        assertEq(usdc.symbol(), "USDC");
    }

    function test_faucet() public {
        vm.prank(alice);
        usdc.faucet();
        assertEq(usdc.balanceOf(alice), 1000 * 1e6);
    }

    function test_faucetCooldown() public {
        vm.prank(alice);
        usdc.faucet();

        vm.prank(alice);
        vm.expectRevert("USDC: faucet cooldown active");
        usdc.faucet();
    }

    function test_faucetAfterCooldown() public {
        vm.prank(alice);
        usdc.faucet();
        assertEq(usdc.balanceOf(alice), 1000 * 1e6);

        // Warp past cooldown
        vm.warp(block.timestamp + 1 days);

        vm.prank(alice);
        usdc.faucet();
        assertEq(usdc.balanceOf(alice), 2000 * 1e6);
    }

    function test_faucetMultipleUsers() public {
        vm.prank(alice);
        usdc.faucet();

        vm.prank(bob);
        usdc.faucet();

        assertEq(usdc.balanceOf(alice), 1000 * 1e6);
        assertEq(usdc.balanceOf(bob), 1000 * 1e6);
    }

    function test_ownerMint() public {
        usdc.mint(alice, 5000 * 1e6);
        assertEq(usdc.balanceOf(alice), 5000 * 1e6);
    }

    function test_nonOwnerCannotMint() public {
        vm.prank(alice);
        vm.expectRevert();
        usdc.mint(alice, 1000 * 1e6);
    }

    function test_faucetAmount() public view {
        assertEq(usdc.FAUCET_AMOUNT(), 1000 * 1e6);
    }

    function test_faucetCooldownConstant() public view {
        assertEq(usdc.FAUCET_COOLDOWN(), 1 days);
    }
}
