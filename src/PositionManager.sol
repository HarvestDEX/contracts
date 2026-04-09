// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "./PriceOracle.sol";
import "./LiquidityPool.sol";

/**
 * @title PositionManager
 * @notice Perpetual long/short trading on commodity prices.
 *
 * Collateral: USDC
 * Max leverage: 5x
 * Liquidation: 80% loss of collateral
 * Counterparty: Pre-funded treasury (deployer deposits USDC)
 *
 * Fee structure (all fees -> LiquidityPool):
 *   Open position:  0.1% of notional
 *   Close position: 0.1% of notional
 *   Liquidation:    5% of collateral -> liquidator gets 5%, rest to LP
 *
 * P&L settlement in USDC.
 */
contract PositionManager is ReentrancyGuard, Ownable {

    PriceOracle   public immutable oracle;
    LiquidityPool public immutable liquidityPool;
    IERC20        public immutable usdc;

    enum Direction { LONG, SHORT }
    enum Status    { OPEN, CLOSED, LIQUIDATED }

    struct Position {
        address   trader;
        string    symbol;        // "RICE", "COFFEE", etc.
        Direction direction;
        uint256   collateral;    // USDC deposited (6 decimals)
        uint256   size;          // notional = collateral * leverage (6 decimals)
        uint256   entryPrice;    // oracle price at open (8 decimals)
        uint8     leverage;      // 1-5
        Status    status;
        uint64    openedAt;
    }

    mapping(uint256 => Position) public positions;
    uint256 public nextPositionId;

    uint8   public constant MAX_LEVERAGE           = 5;
    uint256 public constant LIQUIDATION_THRESHOLD  = 80;  // 80% loss
    uint256 public constant OPEN_FEE_BPS           = 10;  // 0.1%
    uint256 public constant CLOSE_FEE_BPS          = 10;  // 0.1%
    uint256 public constant LIQUIDATION_REWARD_BPS = 500; // 5%
    uint256 public constant BPS_DIVISOR            = 10_000;

    event PositionOpened(
        uint256 indexed positionId,
        address indexed trader,
        string symbol,
        Direction direction,
        uint256 collateral,
        uint256 size,
        uint256 entryPrice,
        uint8 leverage
    );

    event PositionClosed(
        uint256 indexed positionId,
        uint256 exitPrice,
        int256 pnl,
        uint256 fee
    );

    event PositionLiquidated(
        uint256 indexed positionId,
        address indexed liquidator,
        uint256 reward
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

    // -- Open Position --

    function openLong(string calldata symbol, uint8 leverage, uint256 collateral)
        external nonReentrant returns (uint256)
    {
        return _open(symbol, Direction.LONG, leverage, collateral);
    }

    function openShort(string calldata symbol, uint8 leverage, uint256 collateral)
        external nonReentrant returns (uint256)
    {
        return _open(symbol, Direction.SHORT, leverage, collateral);
    }

    function _open(
        string calldata symbol,
        Direction direction,
        uint8 leverage,
        uint256 collateral
    ) internal returns (uint256 positionId) {
        require(collateral > 0,                      "PM: collateral required");
        require(leverage >= 1 && leverage <= MAX_LEVERAGE, "PM: invalid leverage");

        (uint256 entryPrice,) = oracle.getPrice(symbol);

        uint256 size    = collateral * leverage;
        uint256 openFee = (size * OPEN_FEE_BPS) / BPS_DIVISOR;

        // Collect collateral + open fee
        usdc.transferFrom(msg.sender, address(this), collateral + openFee);

        // Send open fee to LP
        usdc.approve(address(liquidityPool), openFee);
        liquidityPool.receiveFees(openFee);

        positionId = nextPositionId++;
        positions[positionId] = Position({
            trader:    msg.sender,
            symbol:    symbol,
            direction: direction,
            collateral: collateral,
            size:      size,
            entryPrice: entryPrice,
            leverage:  leverage,
            status:    Status.OPEN,
            openedAt:  uint64(block.timestamp)
        });

        emit PositionOpened(positionId, msg.sender, symbol, direction, collateral, size, entryPrice, leverage);
    }

    // -- Close Position --

    function closePosition(uint256 positionId) external nonReentrant {
        Position storage pos = positions[positionId];
        require(pos.trader == msg.sender, "PM: not your position");
        require(pos.status == Status.OPEN, "PM: not open");

        (uint256 exitPrice,) = oracle.getPrice(pos.symbol);
        int256 pnl = _calcPnL(pos, exitPrice);

        uint256 closeFee = (pos.size * CLOSE_FEE_BPS) / BPS_DIVISOR;
        pos.status = Status.CLOSED;

        _settle(msg.sender, pos.collateral, pnl, closeFee);

        emit PositionClosed(positionId, exitPrice, pnl, closeFee);
    }

    // -- Liquidation --

    function liquidate(uint256 positionId) external nonReentrant {
        Position storage pos = positions[positionId];
        require(pos.status == Status.OPEN, "PM: not open");

        (uint256 currentPrice,) = oracle.getPrice(pos.symbol);
        int256 pnl = _calcPnL(pos, currentPrice);

        // Check: loss >= 80% of collateral
        require(
            pnl < 0 && uint256(-pnl) >= (pos.collateral * LIQUIDATION_THRESHOLD) / 100,
            "PM: not liquidatable"
        );

        pos.status = Status.LIQUIDATED;

        // Liquidator reward = 5% of collateral
        uint256 reward = (pos.collateral * LIQUIDATION_REWARD_BPS) / BPS_DIVISOR;
        uint256 remaining = pos.collateral - reward;

        usdc.transfer(msg.sender, reward);

        // Send remaining to LP pool
        usdc.approve(address(liquidityPool), remaining);
        liquidityPool.receiveFees(remaining);

        emit PositionLiquidated(positionId, msg.sender, reward);
    }

    // -- Internal --

    function _calcPnL(Position memory pos, uint256 exitPrice)
        internal pure returns (int256)
    {
        uint256 entry = pos.entryPrice;
        uint256 size  = pos.size;

        if (pos.direction == Direction.LONG) {
            if (exitPrice >= entry) {
                return int256((exitPrice - entry) * size / entry);
            } else {
                return -int256((entry - exitPrice) * size / entry);
            }
        } else {
            if (exitPrice <= entry) {
                return int256((entry - exitPrice) * size / entry);
            } else {
                return -int256((exitPrice - entry) * size / entry);
            }
        }
    }

    function _settle(
        address trader,
        uint256 collateral,
        int256 pnl,
        uint256 fee
    ) internal {
        if (pnl >= 0) {
            uint256 profit = uint256(pnl);
            uint256 payout = collateral + profit - fee;
            require(usdc.balanceOf(address(this)) >= payout + fee, "PM: insufficient treasury");
            // Fee to LP
            usdc.approve(address(liquidityPool), fee);
            liquidityPool.receiveFees(fee);
            // Payout to trader
            usdc.transfer(trader, payout);
        } else {
            uint256 loss   = uint256(-pnl);
            uint256 payout = loss >= collateral ? 0 : collateral - loss - fee;
            // Fee to LP (only if collateral covers it)
            if (collateral > loss) {
                uint256 actualFee = fee <= (collateral - loss) ? fee : (collateral - loss);
                usdc.approve(address(liquidityPool), actualFee);
                liquidityPool.receiveFees(actualFee);
            }
            if (payout > 0) usdc.transfer(trader, payout);
        }
    }

    // -- View --

    function getPosition(uint256 positionId)
        external view returns (Position memory)
    {
        return positions[positionId];
    }

    function getUnrealizedPnL(uint256 positionId)
        external view returns (int256 pnl, uint256 currentPrice)
    {
        Position memory pos = positions[positionId];
        require(pos.status == Status.OPEN, "PM: not open");
        (currentPrice,) = oracle.getPrice(pos.symbol);
        pnl = _calcPnL(pos, currentPrice);
    }

    function isLiquidatable(uint256 positionId)
        external view returns (bool)
    {
        Position memory pos = positions[positionId];
        if (pos.status != Status.OPEN) return false;
        (uint256 price,) = oracle.getPrice(pos.symbol);
        int256 pnl = _calcPnL(pos, price);
        return pnl < 0 && uint256(-pnl) >= (pos.collateral * LIQUIDATION_THRESHOLD) / 100;
    }

    // -- Admin --

    /// @notice Pre-fund treasury with USDC to pay winning traders.
    /// Call this after deploy: deposit 10,000 USDC minimum.
    function fundTreasury(uint256 amount) external onlyOwner {
        usdc.transferFrom(msg.sender, address(this), amount);
    }

    function withdrawTreasury(uint256 amount) external onlyOwner {
        usdc.transfer(msg.sender, amount);
    }
}
