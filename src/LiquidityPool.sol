// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title LiquidityPool
 * @notice Simple LP system for HarvestDEX.
 *
 * LPs deposit USDC -> receive lpUSDC tokens
 * Fees from SpotMarket and PositionManager accumulate in this pool
 * LP token value increases as fees accumulate
 * LPs bear NO trader price risk (treasury handles that)
 *
 * Fee sources:
 *   - Spot trades: 0.3% of trade value
 *   - Perp open/close: 0.1% each
 *   - Perp liquidations: 5% of collateral
 */
contract LiquidityPool is ERC20, ReentrancyGuard, Ownable {

    IERC20 public immutable usdc;

    // Authorized contracts that can deposit fees
    mapping(address => bool) public authorizedFeeDepositors;

    uint256 public totalFeesAccumulated;

    event Deposited(address indexed user, uint256 usdcAmount, uint256 lpTokens);
    event Withdrawn(address indexed user, uint256 lpTokens, uint256 usdcAmount);
    event FeesReceived(address indexed from, uint256 amount);

    constructor(address _usdc) ERC20("HarvestDEX LP", "lpUSDC") Ownable(msg.sender) {
        usdc = IERC20(_usdc);
    }

    modifier onlyFeeDepositor() {
        require(authorizedFeeDepositors[msg.sender], "LP: not authorized");
        _;
    }

    // -- LP Actions --

    /**
     * @notice Deposit USDC into the pool, receive lpUSDC tokens.
     * LP token price = totalUSDC / totalLPSupply
     * First depositor sets the initial price (1:1).
     */
    function deposit(uint256 usdcAmount) external nonReentrant {
        require(usdcAmount > 0, "LP: amount must be > 0");

        uint256 lpTokens;
        uint256 poolBalance = usdc.balanceOf(address(this));

        if (totalSupply() == 0 || poolBalance == 0) {
            // First deposit -- 1:1 ratio (6 decimals -> 18 decimals)
            lpTokens = usdcAmount * 1e12;
        } else {
            // Proportional to current pool value
            lpTokens = (usdcAmount * totalSupply()) / poolBalance;
        }

        usdc.transferFrom(msg.sender, address(this), usdcAmount);
        _mint(msg.sender, lpTokens);

        emit Deposited(msg.sender, usdcAmount, lpTokens);
    }

    /**
     * @notice Burn lpUSDC tokens, receive USDC back.
     * Amount received = (lpTokens / totalSupply) * poolBalance
     * Will include accumulated fees proportionally.
     */
    function withdraw(uint256 lpTokens) external nonReentrant {
        require(lpTokens > 0, "LP: amount must be > 0");
        require(balanceOf(msg.sender) >= lpTokens, "LP: insufficient balance");

        uint256 poolBalance = usdc.balanceOf(address(this));
        uint256 usdcAmount  = (lpTokens * poolBalance) / totalSupply();

        _burn(msg.sender, lpTokens);
        usdc.transfer(msg.sender, usdcAmount);

        emit Withdrawn(msg.sender, lpTokens, usdcAmount);
    }

    // -- Fee Collection --

    /// @notice Called by SpotMarket and PositionManager to deposit fees.
    function receiveFees(uint256 amount) external onlyFeeDepositor {
        usdc.transferFrom(msg.sender, address(this), amount);
        totalFeesAccumulated += amount;
        emit FeesReceived(msg.sender, amount);
    }

    // -- View --

    /// @notice Current USDC value of 1 lpUSDC token (in USDC, 6 decimals)
    function lpTokenPrice() external view returns (uint256) {
        if (totalSupply() == 0) return 1e6; // 1 USDC
        return (usdc.balanceOf(address(this)) * 1e18) / totalSupply();
    }

    /// @notice How much USDC user would receive for their lpUSDC
    function previewWithdraw(address user) external view returns (uint256) {
        uint256 lp = balanceOf(user);
        if (lp == 0 || totalSupply() == 0) return 0;
        return (lp * usdc.balanceOf(address(this))) / totalSupply();
    }

    // -- Admin --

    function authorizeFeeDepositor(address addr) external onlyOwner {
        authorizedFeeDepositors[addr] = true;
    }
}
