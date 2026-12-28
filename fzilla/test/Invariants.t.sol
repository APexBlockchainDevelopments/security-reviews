// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {FZillaTest, IPool, IRouter, sqrt} from "./FZillaTest.sol";
import {Token} from "./Tokens.sol";

/// Random deposits, withdrawals, swaps, donations and skims by three users, in any order. After each one:
/// - an LP unit is worth at least as much as before
/// - the pool holds at least the tokens it says it holds
contract InvariantsTest is FZillaTest {
    Users users;

    function setUp() public override {
        super.setUp();
        (Token a, Token b) = (new Token(), new Token());
        if (address(a) > address(b)) (a, b) = (b, a);
        IPool pool = IPool(factory.createPair(address(a), address(b)));
        a.mint(address(pool), 1000 ether);
        b.mint(address(pool), 5000 ether);
        pool.mint(address(this)); // stays in the pool, so that rounding stays small

        users = new Users(pool, router, a, b);
        targetContract(address(users));
        targetSender(address(this));
    }

    function invariant_anLpUnitNeverLosesValue() public view {
        assertFalse(users.lostValue());
    }

    function invariant_thePoolHoldsItsReserves() public view {
        (uint256 reserve0, uint256 reserve1,) = users.pool().getReserves();
        assertGe(users.token0().balanceOf(address(users.pool())), reserve0);
        assertGe(users.token1().balanceOf(address(users.pool())), reserve1);
    }
}

contract Users is Test {
    IPool public immutable pool;
    Token public immutable token0;
    Token public immutable token1;
    IRouter immutable router;
    address[3] users = [makeAddr("ann"), makeAddr("ben"), makeAddr("cat")];

    uint256 public lastValue;
    bool public lostValue;

    constructor(IPool pool_, IRouter router_, Token token0_, Token token1_) {
        (pool, router, token0, token1) = (pool_, router_, token0_, token1_);
        lastValue = _unitValue();
    }

    modifier watched() {
        _;
        uint256 value = _unitValue();
        if (value + value / 1e15 < lastValue) lostValue = true; // leaves room for the rounding in _unitValue
        lastValue = value;
    }

    function deposit(uint256 who, uint256 amount0, uint256 amount1) external watched {
        token0.mint(address(pool), bound(amount0, 1e6, 1e24));
        token1.mint(address(pool), bound(amount1, 1e6, 1e24));
        pool.mint(users[who % 3]);
    }

    function withdraw(uint256 who, uint256 units) external watched {
        address user = users[who % 3];
        units = bound(units, 0, pool.balanceOf(user));
        if (units < 1e6) return;
        vm.prank(user);
        pool.transfer(address(pool), units);
        pool.burn(user);
    }

    /// Tries to take more than the quote first, up to everything the pool has.
    function swap(uint256 who, uint256 amountIn, uint256 greed, bool zeroForOne) external watched {
        amountIn = bound(amountIn, 1e6, 1e24);
        (uint256 reserveIn, uint256 reserveOut,) = pool.getReserves();
        if (!zeroForOne) (reserveIn, reserveOut) = (reserveOut, reserveIn);
        (zeroForOne ? token0 : token1).mint(address(pool), amountIn);

        uint256 quote = router.getAmountOut(amountIn, reserveIn, reserveOut);
        greed = bound(greed, quote + 1, reserveOut);
        try pool.swap(zeroForOne ? 0 : greed, zeroForOne ? greed : 0, users[who % 3], "") {}
        catch {
            if (quote > 0) pool.swap(zeroForOne ? 0 : quote, zeroForOne ? quote : 0, users[who % 3], "");
        }
    }

    function donate(uint256 amount0, uint256 amount1, bool sync) external watched {
        token0.mint(address(pool), bound(amount0, 0, 1e24));
        token1.mint(address(pool), bound(amount1, 0, 1e24));
        if (sync) pool.sync();
    }

    function skim(uint256 who) external watched {
        pool.skim(users[who % 3]);
    }

    /// The square root of k for each LP unit, counting the units that the protocol is owed but hasn't been paid yet.
    function _unitValue() private view returns (uint256) {
        (uint256 reserve0, uint256 reserve1,) = pool.getReserves();
        uint256 root = sqrt(reserve0 * reserve1);
        uint256 rootLast = sqrt(pool.kLast());
        uint256 units = pool.totalSupply();
        if (root > rootLast) units += units * (root - rootLast) * 8 / (root * 17 + rootLast * 8);
        return root * 1e18 / units;
    }
}
