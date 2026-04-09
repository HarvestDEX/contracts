// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title CommodityToken
 * @notice ERC-20 token representing a real-world agricultural commodity.
 *         1 token = 1 unit of the commodity (1 kg rice, 1 lb coffee, etc.)
 *         Minted by SpotMarket when users buy, burned when users sell.
 */
contract CommodityToken is ERC20, Ownable {

    string public commoditySymbol;    // "RICE", "COFFEE", "CORN", "CPO"
    string public commodityName;      // "Rice", "Arabica Coffee", "Corn", "Crude Palm Oil"
    address public spotMarket;        // authorized to mint/burn

    constructor(
        string memory _symbol,
        string memory _name,
        string memory _commoditySymbol,
        string memory _commodityName
    ) ERC20(_name, _symbol) Ownable(msg.sender) {
        commoditySymbol = _commoditySymbol;
        commodityName = _commodityName;
    }

    modifier onlySpotMarket() {
        require(msg.sender == spotMarket, "Commodity: not spot market");
        _;
    }

    function setSpotMarket(address _spotMarket) external onlyOwner {
        spotMarket = _spotMarket;
    }

    function mint(address to, uint256 amount) external onlySpotMarket {
        _mint(to, amount);
    }

    function burn(address from, uint256 amount) external onlySpotMarket {
        _burn(from, amount);
    }
}
