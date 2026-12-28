// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// A plain ERC20 that anyone can mint.
contract Token {
    uint256 public totalSupply;
    mapping(address => uint256) internal held;
    mapping(address => mapping(address => uint256)) public allowance;

    function balanceOf(address owner) public view virtual returns (uint256) {
        return held[owner];
    }

    function mint(address to, uint256 value) external {
        totalSupply += value;
        held[to] += value;
    }

    function approve(address spender, uint256 value) external returns (bool) {
        allowance[msg.sender][spender] = value;
        return true;
    }

    function transfer(address to, uint256 value) external returns (bool) {
        _move(msg.sender, to, value);
        return true;
    }

    function transferFrom(address from, address to, uint256 value) external returns (bool) {
        allowance[from][msg.sender] -= value;
        _move(from, to, value);
        return true;
    }

    function _move(address from, address to, uint256 value) internal virtual {
        held[from] -= value;
        held[to] += value;
    }
}

/// Every balance can grow at once, the way stETH pays its yield.
contract RebasingToken is Token {
    uint256 private percent = 100;

    function grow(uint256 byPercent) external {
        percent += byPercent;
    }

    function balanceOf(address owner) public view override returns (uint256) {
        return held[owner] * percent / 100;
    }

    function _move(address from, address to, uint256 value) internal override {
        super._move(from, to, value * 100 / percent);
    }
}
