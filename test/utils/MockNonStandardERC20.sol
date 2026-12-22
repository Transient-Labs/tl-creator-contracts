// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice USDT-style token: `transfer` returns no value
contract MockNoReturnERC20 {
    mapping(address => uint256) public balanceOf;

    constructor(address recipient, uint256 amount) {
        balanceOf[recipient] = amount;
    }

    function transfer(address to, uint256 amount) external {
        require(balanceOf[msg.sender] >= amount, "balance");
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
    }
}

/// @notice Token whose `transfer` returns false without moving funds
contract MockReturnFalseERC20 {
    mapping(address => uint256) public balanceOf;

    constructor(address recipient, uint256 amount) {
        balanceOf[recipient] = amount;
    }

    function transfer(address, uint256) external pure returns (bool) {
        return false;
    }
}
