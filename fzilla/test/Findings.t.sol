// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {FZillaTest, IERC20, IPool} from "./FZillaTest.sol";
import {RebasingToken, Token} from "./Tokens.sol";

/// Tests that show M-01 and L-02. L-01 is in ../simulate, because it needs a real Filecoin node.
contract FindingsTest is FZillaTest {
    IERC20 constant fzilla = IERC20(0xc3f11c20C6cbe40089A428f0C9559aDf42DeDEcE);
    IPool constant fzillaPool = IPool(0x3D4cca62a2d78A19f2a57A9B4C7484dbF733c46a); // WFIL and FZilla

    address team = makeAddr("team");
    address user = makeAddr("user");

    /// Repeats what happened to the live pool, with the amounts from the chain. It ends with the same reserves.
    function test_M01_theRefillBelongsToNobody() public {
        (Token token, IPool pool) = _emptiedPool();

        // March 1, 2024: the team refills the pool. It sends the tokens there directly and calls sync().
        _send(token, pool, 1 ether, 24_500 ether);
        pool.sync();
        _send(token, pool, 9 ether, 220_500 ether);
        pool.sync();

        _assertReserves(pool, 10 ether + 1, 245_000 ether + 34_919_932);
        // Nobody got LP units for it. The 1000 that are locked for good own the whole pool.
        assertEq(pool.totalSupply(), 1000);
        assertEq(pool.balanceOf(address(0)), 1000);
    }

    /// The same refill done right: a little dust sets the price, then the rest goes in as normal liquidity.
    function test_M01_aSafeRefill() public {
        (Token token, IPool pool) = _emptiedPool();
        _send(token, pool, 1e4 - 1, 1e4 * 24_500 - 34_919_932);
        pool.sync();
        _assertReserves(pool, 1e4, 1e4 * 24_500);

        token.mint(team, 245_000 ether);
        vm.deal(team, 10 ether);
        vm.startPrank(team);
        token.approve(address(router), 245_000 ether);
        (,, uint256 units) = router.addLiquidityETH{value: 10 ether}(
            address(token), 245_000 ether, 245_000 ether, 10 ether, team, block.timestamp
        );
        assertEq(units, 1 ether); // the team owns the pool, except for 1000 units

        pool.approve(address(router), units);
        router.removeLiquidityETH(address(token), units, 0, 0, team, block.timestamp);
        vm.stopPrank();
        assertApproxEqAbs(team.balance, 10 ether, 1e5); // and can take everything out again, except for dust
        assertApproxEqAbs(token.balanceOf(team), 245_000 ether, 1e5 * 24_500);
    }

    /// The live pool today: a deposit worth 1.8 units gets 1, even though the user accepts no slippage at all.
    function test_M01_aSmallDepositLosesAlmostHalf() public {
        (uint256 reserveFil, uint256 reserveToken,) = fzillaPool.getReserves();
        uint256 tokens = reserveToken * 18 / (fzillaPool.totalSupply() * 10);
        uint256 fil = router.quote(tokens, reserveToken, reserveFil);
        vm.deal(user, fil);
        deal(address(fzilla), user, tokens);

        vm.startPrank(user);
        fzilla.approve(address(router), tokens);
        (,, uint256 units) =
            router.addLiquidityETH{value: fil}(address(fzilla), tokens, tokens, fil, user, block.timestamp);
        assertEq(units, 1);

        fzillaPool.approve(address(router), units);
        router.removeLiquidityETH(address(fzilla), units, 0, 0, user, block.timestamp);
        vm.stopPrank();
        assertLt(user.balance, fil * 6 / 10);
        assertLt(fzilla.balanceOf(user), tokens * 6 / 10);
    }

    /// FPEPE takes 3% of every transfer. The buyer asks for the full quote or nothing, and gets 97% of it.
    function test_L02_theMinimumIsNotEnforced() public {
        IERC20 fpepe = IERC20(0x5F4a110044FeaEB1908D2BB69c82c5E8ACDEbe25);
        address[] memory path = _path(address(wfil), address(fpepe));
        uint256 minimum = router.getAmountsOut(1 ether, path)[1];
        vm.deal(user, 2 ether);

        vm.startPrank(user);
        // The router has a second function for such tokens. That one checks what really arrives.
        vm.expectRevert("FZillaRouter: INSUFFICIENT_OUTPUT_AMOUNT");
        router.swapExactETHForTokensSupportingFeeOnTransferTokens{value: 1 ether}(minimum, path, user, block.timestamp);

        router.swapExactETHForTokens{value: 1 ether}(minimum, path, user, block.timestamp);
        vm.stopPrank();
        assertApproxEqRel(fpepe.balanceOf(user), minimum * 97 / 100, 0.001e18);
    }

    /// Trading in CABI isn't open. Anyone but its owner who holds LP units of its pool can't get the WFIL out either.
    function test_L02_aFrozenTokenLocksBothSides() public {
        IPool pool = IPool(0xb40E77Db877A76e2DAe4BB9e1f3fA4bAAF46378F); // WFIL and CABI
        address owner = 0x42913243e1cD5591aDAfB9A134f1362B8e86499C;
        uint256 units = pool.balanceOf(owner);
        assertGt(units, 0);
        vm.prank(owner);
        pool.transfer(user, units);

        vm.startPrank(user);
        pool.transfer(address(pool), units);
        vm.expectRevert("FZilla: TRANSFER_FAILED");
        pool.burn(user);
        vm.stopPrank();
    }

    /// When balances grow by themselves, the growth goes to whoever calls skim() first.
    function test_L02_anyoneCanTakeARebase() public {
        RebasingToken token = new RebasingToken();
        IPool pool = IPool(factory.createPair(address(token), address(wfil)));
        _send(token, pool, 100 ether, 100 ether);
        pool.mint(team);

        token.grow(25);
        vm.prank(user);
        pool.skim(user);
        assertEq(token.balanceOf(user), 25 ether);
    }

    /// The first three transactions of the live pool, on February 27, 2024. They leave 1 wei of WFIL in it.
    function _emptiedPool() private returns (Token token, IPool pool) {
        do {
            token = new Token();
        } while (address(token) < address(wfil)); // the same order as in the live pool
        vm.prank(factory.feeToSetter());
        factory.setFeeTo(address(0)); // the protocol fee was still off

        address tester = makeAddr("tester");
        token.mint(tester, 100_000_000 ether);
        vm.deal(tester, 0.081 ether);
        vm.startPrank(tester);
        token.approve(address(router), 100_000_000 ether);
        (,, uint256 units) =
            router.addLiquidityETH{value: 0.08 ether}(address(token), 100_000_000 ether, 0, 0, tester, block.timestamp);
        address[] memory path = _path(address(wfil), address(token));
        router.swapExactETHForTokens{value: 0.001 ether}(0, path, tester, block.timestamp);
        pool = IPool(factory.getPair(address(token), address(wfil)));
        pool.approve(address(router), units);
        router.removeLiquidityETH(address(token), units, 0, 0, tester, block.timestamp);
        vm.stopPrank();

        _assertReserves(pool, 1, 34_919_932);
        assertEq(pool.totalSupply(), 1000);
    }

    function _send(Token token, IPool pool, uint256 fil, uint256 tokens) private {
        vm.deal(address(this), fil);
        (bool ok,) = address(wfil).call{value: fil}(abi.encodeWithSignature("deposit()"));
        assertTrue(ok);
        wfil.transfer(address(pool), fil);
        token.mint(address(pool), tokens);
    }

    function _assertReserves(IPool pool, uint256 fil, uint256 tokens) private view {
        (uint256 reserve0, uint256 reserve1,) = pool.getReserves();
        assertEq(reserve0, fil);
        assertEq(reserve1, tokens);
    }
}
