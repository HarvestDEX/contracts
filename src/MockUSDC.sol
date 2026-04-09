// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title MockUSDC
 * @notice Mintable USDC for HashKey Chain Testnet demo.
 *         Anyone can claim 1000 USDC per day via the faucet.
 */
contract MockUSDC is ERC20, Ownable {

    uint256 public constant FAUCET_AMOUNT   = 1000 * 1e6; // 1000 USDC
    uint256 public constant FAUCET_COOLDOWN = 1 days;

    mapping(address => uint256) public lastClaim;

    constructor() ERC20("Mock USDC", "USDC") Ownable(msg.sender) {
        // Pre-mint 100,000 USDC to deployer (for treasury funding)
        _mint(msg.sender, 100_000 * 1e6);
    }

    /// @notice Returns 6 (USDC standard)
    function decimals() public pure override returns (uint8) {
        return 6;
    }

    /// @notice Claim 1000 USDC once per day
    function faucet() external {
        require(
            block.timestamp >= lastClaim[msg.sender] + FAUCET_COOLDOWN,
            "USDC: faucet cooldown active"
        );
        lastClaim[msg.sender] = block.timestamp;
        _mint(msg.sender, FAUCET_AMOUNT);
    }

    /// @notice Owner can mint for testing
    function mint(address to, uint256 amount) external onlyOwner {
        _mint(to, amount);
    }
}
