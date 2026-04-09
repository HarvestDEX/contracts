// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./CommodityToken.sol";

/**
 * @title CommodityFactory
 * @notice Deploys all 4 commodity tokens and tracks their addresses.
 */
contract CommodityFactory is Ownable {

    mapping(string => address) public tokens; // symbol -> token address
    string[] public symbols;

    event TokenDeployed(string symbol, address token);

    constructor() Ownable(msg.sender) {}

    function deploy(
        string calldata symbol,      // e.g., "RICE"
        string calldata name,        // e.g., "Rice Token"
        string calldata commoditySymbol, // e.g., "RICE"
        string calldata commodityName    // e.g., "Rice"
    ) external onlyOwner returns (address) {
        require(tokens[symbol] == address(0), "Factory: already deployed");

        CommodityToken token = new CommodityToken(
            symbol, name, commoditySymbol, commodityName
        );
        token.transferOwnership(msg.sender);

        tokens[symbol] = address(token);
        symbols.push(symbol);

        emit TokenDeployed(symbol, address(token));
        return address(token);
    }

    function getToken(string calldata symbol) external view returns (address) {
        return tokens[symbol];
    }

    function getAllSymbols() external view returns (string[] memory) {
        return symbols;
    }
}
