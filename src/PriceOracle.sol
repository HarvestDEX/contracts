// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title PriceOracle
 * @notice Stores real commodity prices on HashKey Chain.
 *         Updated every 10 minutes by the backend cron job
 *         using live data from commodities-api.com.
 *
 * Price format: USD with 8 decimal places
 * Example: RICE $17.55 -> stored as 1755000000
 */
contract PriceOracle is Ownable {

    struct Price {
        uint256 value;      // USD price * 1e8
        uint64  updatedAt;  // unix timestamp of last update
    }

    mapping(string => Price) private _prices;
    mapping(address => bool) public authorizedUpdaters;

    // Price is considered stale after 30 minutes
    uint256 public constant STALENESS_THRESHOLD = 30 minutes;

    event PriceUpdated(string indexed symbol, uint256 price, uint64 timestamp);
    event UpdaterAuthorized(address indexed updater);

    modifier onlyUpdater() {
        require(authorizedUpdaters[msg.sender], "Oracle: not authorized");
        _;
    }

    constructor() Ownable(msg.sender) {}

    // -- Write --

    /// @notice Update a single commodity price. Called by cron job.
    function updatePrice(string calldata symbol, uint256 price)
        external onlyUpdater
    {
        require(price > 0, "Oracle: price must be > 0");
        _prices[symbol] = Price({ value: price, updatedAt: uint64(block.timestamp) });
        emit PriceUpdated(symbol, price, uint64(block.timestamp));
    }

    /// @notice Batch update all commodities in one tx (saves gas).
    /// Called once per cron job cycle.
    function updatePrices(
        string[] calldata symbols,
        uint256[] calldata prices
    ) external onlyUpdater {
        require(symbols.length == prices.length, "Oracle: length mismatch");
        for (uint256 i = 0; i < symbols.length; i++) {
            require(prices[i] > 0, "Oracle: price must be > 0");
            _prices[symbols[i]] = Price({
                value: prices[i],
                updatedAt: uint64(block.timestamp)
            });
            emit PriceUpdated(symbols[i], prices[i], uint64(block.timestamp));
        }
    }

    // -- Read --

    /// @notice Get price. Reverts if not set or stale.
    function getPrice(string calldata symbol)
        external view returns (uint256 price, uint64 updatedAt)
    {
        Price memory p = _prices[symbol];
        require(p.updatedAt > 0, "Oracle: price not set");
        require(
            block.timestamp - p.updatedAt <= STALENESS_THRESHOLD,
            "Oracle: price is stale"
        );
        return (p.value, p.updatedAt);
    }

    /// @notice Get price without staleness check (for display only).
    function getPriceRaw(string calldata symbol)
        external view returns (uint256 price, uint64 updatedAt)
    {
        Price memory p = _prices[symbol];
        return (p.value, p.updatedAt);
    }

    // -- Admin --

    function authorizeUpdater(address updater) external onlyOwner {
        authorizedUpdaters[updater] = true;
        emit UpdaterAuthorized(updater);
    }

    function revokeUpdater(address updater) external onlyOwner {
        authorizedUpdaters[updater] = false;
    }
}
