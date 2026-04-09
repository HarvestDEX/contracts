// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/PriceOracle.sol";

contract PriceOracleTest is Test {
    PriceOracle public oracle;
    address public owner;
    address public updater;
    address public unauthorized;

    function setUp() public {
        owner        = address(this);
        updater      = makeAddr("updater");
        unauthorized = makeAddr("unauthorized");

        oracle = new PriceOracle();
        oracle.authorizeUpdater(updater);
    }

    // -- Authorization --

    function test_authorizeUpdater() public view {
        assertTrue(oracle.authorizedUpdaters(updater));
    }

    function test_revokeUpdater() public {
        oracle.revokeUpdater(updater);
        assertFalse(oracle.authorizedUpdaters(updater));
    }

    function test_onlyOwnerCanAuthorize() public {
        vm.prank(unauthorized);
        vm.expectRevert();
        oracle.authorizeUpdater(unauthorized);
    }

    function test_unauthorizedCannotUpdatePrice() public {
        vm.prank(unauthorized);
        vm.expectRevert("Oracle: not authorized");
        oracle.updatePrice("RICE", 1755000000);
    }

    // -- Single Price Update --

    function test_updatePrice() public {
        vm.prank(updater);
        oracle.updatePrice("RICE", 1755000000);

        (uint256 price, uint64 updatedAt) = oracle.getPrice("RICE");
        assertEq(price, 1755000000);
        assertEq(updatedAt, uint64(block.timestamp));
    }

    function test_updatePriceZeroReverts() public {
        vm.prank(updater);
        vm.expectRevert("Oracle: price must be > 0");
        oracle.updatePrice("RICE", 0);
    }

    // -- Batch Price Update --

    function test_updatePricesBatch() public {
        string[] memory symbols = new string[](4);
        symbols[0] = "RICE";
        symbols[1] = "COFFEE";
        symbols[2] = "CORN";
        symbols[3] = "CPO";

        uint256[] memory prices = new uint256[](4);
        prices[0] = 1755000000;    // $17.55
        prices[1] = 42760000000;   // $427.60
        prices[2] = 731000000;     // $7.31
        prices[3] = 118064000000;  // $1180.64

        vm.prank(updater);
        oracle.updatePrices(symbols, prices);

        (uint256 ricePrice,) = oracle.getPrice("RICE");
        assertEq(ricePrice, 1755000000);

        (uint256 coffeePrice,) = oracle.getPrice("COFFEE");
        assertEq(coffeePrice, 42760000000);

        (uint256 cornPrice,) = oracle.getPrice("CORN");
        assertEq(cornPrice, 731000000);

        (uint256 cpoPrice,) = oracle.getPrice("CPO");
        assertEq(cpoPrice, 118064000000);
    }

    function test_updatePricesLengthMismatch() public {
        string[] memory symbols = new string[](2);
        symbols[0] = "RICE";
        symbols[1] = "COFFEE";

        uint256[] memory prices = new uint256[](1);
        prices[0] = 1755000000;

        vm.prank(updater);
        vm.expectRevert("Oracle: length mismatch");
        oracle.updatePrices(symbols, prices);
    }

    function test_updatePricesBatchZeroReverts() public {
        string[] memory symbols = new string[](2);
        symbols[0] = "RICE";
        symbols[1] = "COFFEE";

        uint256[] memory prices = new uint256[](2);
        prices[0] = 1755000000;
        prices[1] = 0;

        vm.prank(updater);
        vm.expectRevert("Oracle: price must be > 0");
        oracle.updatePrices(symbols, prices);
    }

    // -- Read --

    function test_getPriceNotSet() public {
        vm.expectRevert("Oracle: price not set");
        oracle.getPrice("RICE");
    }

    function test_getPriceStale() public {
        vm.prank(updater);
        oracle.updatePrice("RICE", 1755000000);

        // Warp past staleness threshold (30 minutes + 1 second)
        vm.warp(block.timestamp + 30 minutes + 1);

        vm.expectRevert("Oracle: price is stale");
        oracle.getPrice("RICE");
    }

    function test_getPriceNotStaleAtBoundary() public {
        vm.prank(updater);
        oracle.updatePrice("RICE", 1755000000);

        // Warp to exactly 30 minutes (should still be valid)
        vm.warp(block.timestamp + 30 minutes);

        (uint256 price,) = oracle.getPrice("RICE");
        assertEq(price, 1755000000);
    }

    function test_getPriceRawIgnoresStaleness() public {
        vm.prank(updater);
        oracle.updatePrice("RICE", 1755000000);

        // Warp way past staleness
        vm.warp(block.timestamp + 1 hours);

        (uint256 price,) = oracle.getPriceRaw("RICE");
        assertEq(price, 1755000000);
    }

    function test_getPriceRawUnsetReturnsZero() public view {
        (uint256 price, uint64 updatedAt) = oracle.getPriceRaw("RICE");
        assertEq(price, 0);
        assertEq(updatedAt, 0);
    }

    // -- Events --

    event PriceUpdated(string indexed symbol, uint256 price, uint64 timestamp);

    function test_emitsPriceUpdated() public {
        vm.prank(updater);
        vm.expectEmit(false, false, false, true);
        emit PriceUpdated("RICE", 1755000000, uint64(block.timestamp));
        oracle.updatePrice("RICE", 1755000000);
    }

    function test_stalenessThreshold() public view {
        assertEq(oracle.STALENESS_THRESHOLD(), 30 minutes);
    }
}
