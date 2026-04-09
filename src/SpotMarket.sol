// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "./PriceOracle.sol";
import "./CommodityToken.sol";
import "./LiquidityPool.sol";

/**
 * @title SpotMarket
 * @notice Buy and sell commodity tokens at live oracle prices.
 *
 * Buy:  Pay USDC -> receive commodity tokens (minted)
 * Sell: Return commodity tokens (burned) -> receive USDC
 *
 * Fee: 0.3% of trade value -> sent to LiquidityPool
 *
 * Pricing: Direct oracle price, no spread.
 * Example: RICE oracle = $17.55 per cwt
 *   Buy 10 RICE tokens -> pay 10 * $17.55 = $175.50 USDC + 0.3% fee
 */
contract SpotMarket is ReentrancyGuard, Ownable {

    PriceOracle   public immutable oracle;
    LiquidityPool public immutable liquidityPool;
    IERC20        public immutable usdc;

    mapping(string => address) public commodityTokens; // symbol -> CommodityToken

    uint256 public constant FEE_BPS     = 30;    // 0.30%
    uint256 public constant BPS_DIVISOR = 10_000;

    event TokensBought(
        address indexed buyer,
        string symbol,
        uint256 tokenAmount,
        uint256 usdcPaid,
        uint256 fee
    );

    event TokensSold(
        address indexed seller,
        string symbol,
        uint256 tokenAmount,
        uint256 usdcReceived,
        uint256 fee
    );

    constructor(
        address _oracle,
        address _liquidityPool,
        address _usdc
    ) Ownable(msg.sender) {
        oracle        = PriceOracle(_oracle);
        liquidityPool = LiquidityPool(_liquidityPool);
        usdc          = IERC20(_usdc);
    }

    // -- Trading --

    /**
     * @notice Buy commodity tokens with USDC.
     * @param symbol    "RICE", "COFFEE", "CORN", "CPO"
     * @param tokenAmount Number of commodity tokens to buy (18 decimals)
     */
    function buy(string calldata symbol, uint256 tokenAmount)
        external nonReentrant
    {
        require(tokenAmount > 0, "Spot: amount must be > 0");
        address tokenAddr = commodityTokens[symbol];
        require(tokenAddr != address(0), "Spot: unknown commodity");

        (uint256 priceE8,) = oracle.getPrice(symbol);

        // usdcCost = tokenAmount * priceE8 / 1e8 / 1e12 (adjust decimals: 18->6)
        uint256 usdcCost = (tokenAmount * priceE8) / 1e8 / 1e12;
        uint256 fee      = (usdcCost * FEE_BPS) / BPS_DIVISOR;
        uint256 total    = usdcCost + fee;

        usdc.transferFrom(msg.sender, address(this), total);

        // Send fee to LP pool
        usdc.approve(address(liquidityPool), fee);
        liquidityPool.receiveFees(fee);

        // Mint commodity tokens to buyer
        CommodityToken(tokenAddr).mint(msg.sender, tokenAmount);

        emit TokensBought(msg.sender, symbol, tokenAmount, total, fee);
    }

    /**
     * @notice Sell commodity tokens for USDC.
     * @param symbol      "RICE", "COFFEE", "CORN", "CPO"
     * @param tokenAmount Number of tokens to sell (18 decimals)
     */
    function sell(string calldata symbol, uint256 tokenAmount)
        external nonReentrant
    {
        require(tokenAmount > 0, "Spot: amount must be > 0");
        address tokenAddr = commodityTokens[symbol];
        require(tokenAddr != address(0), "Spot: unknown commodity");

        (uint256 priceE8,) = oracle.getPrice(symbol);

        uint256 usdcValue = (tokenAmount * priceE8) / 1e8 / 1e12;
        uint256 fee       = (usdcValue * FEE_BPS) / BPS_DIVISOR;
        uint256 payout    = usdcValue - fee;

        // Burn commodity tokens from seller
        CommodityToken(tokenAddr).burn(msg.sender, tokenAmount);

        // Send fee to LP pool
        usdc.approve(address(liquidityPool), fee);
        liquidityPool.receiveFees(fee);

        // Send USDC to seller
        usdc.transfer(msg.sender, payout);

        emit TokensSold(msg.sender, symbol, tokenAmount, payout, fee);
    }

    // -- View --

    /// @notice Preview buy: how much USDC for N tokens
    function previewBuy(string calldata symbol, uint256 tokenAmount)
        external view returns (uint256 usdcCost, uint256 fee, uint256 total)
    {
        (uint256 priceE8,) = oracle.getPrice(symbol);
        usdcCost = (tokenAmount * priceE8) / 1e8 / 1e12;
        fee      = (usdcCost * FEE_BPS) / BPS_DIVISOR;
        total    = usdcCost + fee;
    }

    /// @notice Preview sell: how much USDC for N tokens
    function previewSell(string calldata symbol, uint256 tokenAmount)
        external view returns (uint256 usdcReceived, uint256 fee)
    {
        (uint256 priceE8,) = oracle.getPrice(symbol);
        uint256 usdcValue = (tokenAmount * priceE8) / 1e8 / 1e12;
        fee          = (usdcValue * FEE_BPS) / BPS_DIVISOR;
        usdcReceived = usdcValue - fee;
    }

    // -- Admin --

    function addCommodity(string calldata symbol, address tokenAddr)
        external onlyOwner
    {
        commodityTokens[symbol] = tokenAddr;
    }

    /// @notice Withdraw USDC from contract (in case of imbalance)
    function withdrawUSDC(uint256 amount) external onlyOwner {
        usdc.transfer(msg.sender, amount);
    }
}
