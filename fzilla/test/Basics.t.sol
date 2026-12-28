// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {FZillaTest, IPool} from "./FZillaTest.sol";
import {Token} from "./Tokens.sol";

/// The tests from the March 2024 review: does everything work on Filecoin as it does on Ethereum?
contract BasicsTest is FZillaTest {
    Token tokenA;
    Token tokenB;
    IPool pool;

    address lpProvider = makeAddr("lpProvider");
    address swapper = makeAddr("swapper");

    function setUp() public override {
        super.setUp();
        tokenA = new Token();
        tokenB = new Token();
        pool = IPool(factory.createPair(address(tokenA), address(tokenB)));

        tokenA.mint(lpProvider, 1e18);
        tokenB.mint(lpProvider, 1e18);
        vm.deal(lpProvider, 5e18);
        tokenA.mint(swapper, 1e18);
        vm.deal(swapper, 1e18);
    }

    // Factory

    function test_getFeeReceiver() public view {
        assertEq(factory.feeTo(), 0x42913243e1cD5591aDAfB9A134f1362B8e86499C);
        assertEq(factory.feeToSetter(), 0x6A396A60775F4951f4E033eBC01f13a24023a092);
    }

    function test_feeSetterCanChangeFeeTo() public {
        address next = makeAddr("next");
        vm.prank(factory.feeToSetter());
        factory.setFeeTo(next);
        assertEq(factory.feeTo(), next);
    }

    function test_feeSetterCanChangeFeeToSetter() public {
        address next = makeAddr("next");
        vm.prank(factory.feeToSetter());
        factory.setFeeToSetter(next);
        assertEq(factory.feeToSetter(), next);
    }

    function test_createPair() public {
        uint256 before = factory.allPairsLength();
        address created = factory.createPair(address(tokenA), address(wfil));
        assertEq(factory.allPairsLength(), before + 1);
        assertEq(factory.allPairs(before), created);
    }

    function test_cantCreatePairIfAlreadyExists() public {
        vm.expectRevert("FZilla: PAIR_EXISTS");
        factory.createPair(address(tokenA), address(tokenB));
    }

    // Pool

    function test_basicInfoPairAtInitialization() public {
        (address token0, address token1) =
            address(tokenA) < address(tokenB) ? (address(tokenA), address(tokenB)) : (address(tokenB), address(tokenA));
        assertEq(pool.name(), "FZilla LPs");
        assertEq(pool.symbol(), "FZilla-LP");
        assertEq(pool.decimals(), 18);
        assertEq(pool.totalSupply(), 0);
        assertEq(pool.MINIMUM_LIQUIDITY(), 1000);
        assertEq(pool.factory(), address(factory));
        assertEq(pool.token0(), token0);
        assertEq(pool.token1(), token1);
        (uint256 reserve0, uint256 reserve1,) = pool.getReserves();
        assertEq(reserve0, 0);
        assertEq(reserve1, 0);

        vm.expectRevert("FZilla: FORBIDDEN");
        pool.initialize(address(1), address(2));
    }

    // Router

    function test_basicRouterInfo() public view {
        assertEq(router.factory(), address(factory));
        assertEq(router.WETH(), address(wfil));
    }

    function test_addLiquidity() public {
        uint256 units = _addLiquidity(5e17, 5e17);
        assertEq(pool.balanceOf(lpProvider), units);
        assertEq(tokenA.balanceOf(lpProvider), 5e17);
        assertEq(tokenB.balanceOf(lpProvider), 5e17);
        assertEq(tokenA.balanceOf(address(pool)), 5e17);
        assertEq(tokenB.balanceOf(address(pool)), 5e17);
    }

    function testFuzz_addLiquidity(uint256 amountA, uint256 amountB) public {
        amountA = bound(amountA, 1001, type(uint112).max);
        amountB = bound(amountB, 1001, type(uint112).max);
        tokenA.mint(lpProvider, amountA);
        tokenB.mint(lpProvider, amountB);

        uint256 units = _addLiquidity(amountA, amountB);
        assertEq(pool.balanceOf(lpProvider), units);
        assertEq(tokenA.balanceOf(lpProvider), 1e18);
        assertEq(tokenB.balanceOf(lpProvider), 1e18);
        assertEq(tokenA.balanceOf(address(pool)), amountA);
        assertEq(tokenB.balanceOf(address(pool)), amountB);
    }

    function test_addLiquidityEth() public {
        (IPool filPool, uint256 units) = _addLiquidityEth();
        assertEq(filPool.balanceOf(lpProvider), units);
        assertEq(tokenA.balanceOf(lpProvider), 5e17);
        assertEq(lpProvider.balance, 5e18 - 5e17);
        assertEq(tokenA.balanceOf(address(filPool)), 5e17);
        assertEq(wfil.balanceOf(address(filPool)), 5e17);
    }

    function test_removeLiquidity() public {
        uint256 units = _addLiquidity(5e17, 5e17);
        vm.startPrank(lpProvider);
        pool.approve(address(router), units);
        (uint256 outA, uint256 outB) = router.removeLiquidity(
            address(tokenA), address(tokenB), units, 5e17 - 1000, 5e17 - 1000, lpProvider, block.timestamp
        );
        vm.stopPrank();

        assertEq(pool.balanceOf(lpProvider), 0);
        assertEq(tokenA.balanceOf(lpProvider), 5e17 + outA);
        assertEq(tokenB.balanceOf(lpProvider), 5e17 + outB);
        (uint256 reserve0, uint256 reserve1,) = pool.getReserves();
        assertEq(reserve0 + outA, 5e17);
        assertEq(reserve1 + outB, 5e17);
    }

    function test_removeLiquidityEth() public {
        (IPool filPool, uint256 units) = _addLiquidityEth();
        uint256 filBefore = lpProvider.balance;
        vm.startPrank(lpProvider);
        filPool.approve(address(router), units);
        (uint256 outToken, uint256 outFil) =
            router.removeLiquidityETH(address(tokenA), units, 5e17 - 1000, 5e17 - 1000, lpProvider, block.timestamp);
        vm.stopPrank();

        assertEq(filPool.balanceOf(lpProvider), 0);
        assertEq(lpProvider.balance, filBefore + outFil);
        assertEq(tokenA.balanceOf(lpProvider), 5e17 + outToken);
        assertEq(wfil.balanceOf(address(filPool)), 5e17 - outFil);
        assertEq(tokenA.balanceOf(address(filPool)), 5e17 - outToken);
    }

    function test_swapExactTokensForTokens() public {
        _addLiquidity(5e17, 5e17);
        vm.startPrank(swapper);
        tokenA.approve(address(router), 1e15);
        uint256[] memory amounts = router.swapExactTokensForTokens(
            1e15, 1e14, _path(address(tokenA), address(tokenB)), swapper, block.timestamp
        );
        vm.stopPrank();

        assertEq(tokenA.balanceOf(swapper), 1e18 - 1e15);
        assertEq(tokenB.balanceOf(swapper), amounts[1]);
        assertEq(tokenA.balanceOf(address(pool)), 5e17 + 1e15);
        assertEq(tokenB.balanceOf(address(pool)), 5e17 - amounts[1]);
    }

    function test_swapExactEthForTokens() public {
        (IPool filPool,) = _addLiquidityEth();
        vm.prank(swapper);
        uint256[] memory amounts = router.swapExactETHForTokens{value: 2e15}(
            1e15, _path(address(wfil), address(tokenA)), swapper, block.timestamp
        );

        assertEq(swapper.balance, 1e18 - 2e15);
        assertEq(tokenA.balanceOf(swapper), 1e18 + amounts[1]);
        assertEq(wfil.balanceOf(address(filPool)), 5e17 + 2e15);
        assertEq(tokenA.balanceOf(address(filPool)), 5e17 - amounts[1]);
    }

    function test_swapExactTokensForEth() public {
        (IPool filPool,) = _addLiquidityEth();
        vm.startPrank(swapper);
        tokenA.approve(address(router), 1e15);
        uint256[] memory amounts =
            router.swapExactTokensForETH(1e15, 5e14, _path(address(tokenA), address(wfil)), swapper, block.timestamp);
        vm.stopPrank();

        assertEq(swapper.balance, 1e18 + amounts[1]);
        assertEq(tokenA.balanceOf(swapper), 1e18 - 1e15);
        assertEq(wfil.balanceOf(address(filPool)), 5e17 - amounts[1]);
        assertEq(tokenA.balanceOf(address(filPool)), 5e17 + 1e15);
    }

    function _addLiquidity(uint256 amountA, uint256 amountB) private returns (uint256 units) {
        vm.startPrank(lpProvider);
        tokenA.approve(address(router), amountA);
        tokenB.approve(address(router), amountB);
        (,, units) = router.addLiquidity(
            address(tokenA), address(tokenB), amountA, amountB, amountA, amountB, lpProvider, block.timestamp
        );
        vm.stopPrank();
    }

    function _addLiquidityEth() private returns (IPool filPool, uint256 units) {
        vm.startPrank(lpProvider);
        tokenA.approve(address(router), 5e17);
        (,, units) = router.addLiquidityETH{value: 5e17}(address(tokenA), 5e17, 5e17, 5e17, lpProvider, block.timestamp);
        vm.stopPrank();
        filPool = IPool(factory.getPair(address(tokenA), address(wfil)));
    }
}
