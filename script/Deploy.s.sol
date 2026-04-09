// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";
import "../src/MockUSDC.sol";
import "../src/PriceOracle.sol";
import "../src/CommodityToken.sol";
import "../src/CommodityFactory.sol";
import "../src/LiquidityPool.sol";
import "../src/SpotMarket.sol";
import "../src/PositionManager.sol";

contract Deploy is Script {
    function run() external {
        uint256 deployerKey   = vm.envUint("PRIVATE_KEY");
        address deployerAddr  = vm.addr(deployerKey);
        address backendWallet = vm.envAddress("BACKEND_WALLET");

        vm.startBroadcast(deployerKey);

        // 1. MockUSDC
        MockUSDC usdc = new MockUSDC();
        console.log("MockUSDC:", address(usdc));

        // 2. PriceOracle
        PriceOracle oracle = new PriceOracle();
        oracle.authorizeUpdater(backendWallet);
        console.log("PriceOracle:", address(oracle));

        // 3. LiquidityPool
        LiquidityPool lp = new LiquidityPool(address(usdc));
        console.log("LiquidityPool:", address(lp));

        // 4. CommodityFactory + deploy 4 tokens
        CommodityFactory factory = new CommodityFactory();
        address riceAddr   = factory.deploy("RICE",   "Rice Token",     "RICE",   "Rice");
        address coffeeAddr = factory.deploy("COFFEE", "Coffee Token",   "COFFEE", "Arabica Coffee");
        address cornAddr   = factory.deploy("CORN",   "Corn Token",     "CORN",   "Corn");
        address cpoAddr    = factory.deploy("CPO",    "Palm Oil Token", "CPO",    "Crude Palm Oil");
        console.log("RICE token:",   riceAddr);
        console.log("COFFEE token:", coffeeAddr);
        console.log("CORN token:",   cornAddr);
        console.log("CPO token:",    cpoAddr);

        // 5. SpotMarket
        SpotMarket spot = new SpotMarket(address(oracle), address(lp), address(usdc));
        spot.addCommodity("RICE",   riceAddr);
        spot.addCommodity("COFFEE", coffeeAddr);
        spot.addCommodity("CORN",   cornAddr);
        spot.addCommodity("CPO",    cpoAddr);
        lp.authorizeFeeDepositor(address(spot));
        console.log("SpotMarket:", address(spot));

        // Set SpotMarket as minter/burner on each token
        CommodityToken(riceAddr).setSpotMarket(address(spot));
        CommodityToken(coffeeAddr).setSpotMarket(address(spot));
        CommodityToken(cornAddr).setSpotMarket(address(spot));
        CommodityToken(cpoAddr).setSpotMarket(address(spot));

        // 6. PositionManager
        PositionManager pm = new PositionManager(address(oracle), address(lp), address(usdc));
        lp.authorizeFeeDepositor(address(pm));
        console.log("PositionManager:", address(pm));

        // 7. Fund PositionManager treasury with 10,000 USDC
        usdc.approve(address(pm), 10_000 * 1e6);
        pm.fundTreasury(10_000 * 1e6);
        console.log("Treasury funded: 10,000 USDC");

        // 8. Seed SpotMarket with 50,000 USDC for sell payouts
        usdc.mint(address(spot), 50_000 * 1e6);
        console.log("SpotMarket seeded: 50,000 USDC");

        vm.stopBroadcast();

        console.log("\n=== DEPLOYED ADDRESSES ===");
        console.log("MockUSDC:        ", address(usdc));
        console.log("PriceOracle:     ", address(oracle));
        console.log("LiquidityPool:   ", address(lp));
        console.log("CommodityFactory:", address(factory));
        console.log("SpotMarket:      ", address(spot));
        console.log("PositionManager: ", address(pm));
        console.log("RICE:            ", riceAddr);
        console.log("COFFEE:          ", coffeeAddr);
        console.log("CORN:            ", cornAddr);
        console.log("CPO:             ", cpoAddr);
    }
}
