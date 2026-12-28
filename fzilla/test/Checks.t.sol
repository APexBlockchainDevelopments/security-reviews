// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {FZillaTest, IPool, sqrt} from "./FZillaTest.sol";
import {Token} from "./Tokens.sol";

/// What I expected could go wrong in a copy of PancakeSwap V2, and didn't.
contract ChecksTest is FZillaTest {
    Token token0;
    Token token1;
    IPool pool;

    function setUp() public override {
        super.setUp();
        (token0, token1) = (new Token(), new Token());
        if (address(token0) > address(token1)) (token0, token1) = (token1, token0);
        pool = IPool(factory.createPair(address(token0), address(token1)));
    }

    /// The router computes each pool's address from a hash in its code. A wrong hash would send tokens nowhere.
    function test_theRouterFindsEveryLivePool() public view {
        bytes32 hash = factory.INIT_CODE_PAIR_HASH();
        for (uint256 i = 0; i < factory.allPairsLength(); i++) {
            IPool live = IPool(factory.allPairs(i));
            (address a, address b) = (live.token0(), live.token1());
            address computed = vm.computeCreate2Address(keccak256(abi.encodePacked(a, b)), hash, address(factory));
            assertEq(computed, address(live));
            assertEq(factory.getPair(a, b), address(live));
            assertEq(factory.getPair(b, a), address(live));

            // The router reads this pool's reserves, and no other pool's.
            (uint256 reserve0, uint256 reserve1,) = live.getReserves();
            if (reserve0 == 0) continue; // one pool is empty
            assertEq(router.getAmountsOut(1e18, _path(a, b))[1], router.getAmountOut(1e18, reserve0, reserve1));
        }
    }

    /// LP units can be approved with a signature. It counts for one pool on Filecoin, and nowhere else.
    function test_signaturesAreBoundToOnePoolOnFilecoin() public view {
        bytes32 domain = keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
        for (uint256 i = 0; i < factory.allPairsLength(); i++) {
            IPool live = IPool(factory.allPairs(i));
            bytes memory expected = abi.encode(domain, keccak256("FZilla LPs"), keccak256("1"), 314, live);
            assertEq(live.DOMAIN_SEPARATOR(), keccak256(expected));
        }
    }

    /// A pool pays what the router quotes, and not one unit more. Uranium Finance lost $50 million in 2021 because
    /// its copy of this check compared numbers on different scales.
    function testFuzz_aPoolNeverPaysMoreThanTheQuote(
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 amountIn,
        bool zeroForOne
    ) public {
        reserveIn = bound(reserveIn, 1e4, 1e30);
        reserveOut = bound(reserveOut, 1e4, 1e30);
        amountIn = bound(amountIn, 1, reserveIn * 1000);
        if (zeroForOne) _fill(reserveIn, reserveOut);
        else _fill(reserveOut, reserveIn);
        (Token tokenIn, Token tokenOut) = zeroForOne ? (token0, token1) : (token1, token0);
        uint256 quote = router.getAmountOut(amountIn, reserveIn, reserveOut);
        tokenIn.mint(address(pool), amountIn);

        vm.expectRevert("FZilla: K");
        _take(quote + 1, zeroForOne);
        if (quote > 0) _take(quote, zeroForOne);
        assertEq(tokenOut.balanceOf(address(this)), quote);
    }

    /// The test above has teeth: with Uranium's mistake planted in the pool's code, 100 times the quote gets through.
    function test_uraniumsMistakeWouldShow() public {
        _fill(1000 ether, 1000 ether);
        uint256 quote = router.getAmountOut(1 ether, 1000 ether, 1000 ether);
        token0.mint(address(pool), 1 ether);
        vm.expectRevert("FZilla: K");
        _take(quote * 100, true);

        bytes memory code = address(pool).code;
        assertEq(uint8(code[2589]), 0x63); // PUSH4 10000**2, the scale on one side of the check
        (code[2590], code[2591], code[2592], code[2593]) = (0x00, 0x0f, 0x42, 0x40); // 1000**2
        vm.etch(address(pool), code);
        _take(quote * 100, true);
    }

    /// Traders pay 0.25%. Of what the pool earns, 8/25 goes to the protocol.
    function test_theProtocolGetsItsShareAndNoMore() public {
        _fill(1000 ether, 1000 ether);
        uint256 rootBefore = 1000 ether;
        for (uint256 i = 0; i < 50; i++) {
            (uint256 reserve0, uint256 reserve1,) = pool.getReserves();
            token0.mint(address(pool), 100 ether);
            _take(router.getAmountOut(100 ether, reserve0, reserve1), true);
            (reserve0, reserve1,) = pool.getReserves();
            token1.mint(address(pool), 100 ether);
            _take(router.getAmountOut(100 ether, reserve1, reserve0), false);
        }
        (uint256 r0, uint256 r1,) = pool.getReserves();
        uint256 root = sqrt(r0 * r1);
        assertGt(root, rootBefore * 101 / 100);

        address feeTo = factory.feeTo();
        token0.mint(address(pool), 1e6);
        token1.mint(address(pool), 1e6);
        pool.mint(address(this)); // the protocol is paid when someone adds or removes liquidity
        uint256 share = root * pool.balanceOf(feeTo) / pool.totalSupply();
        assertApproxEqRel(share, (root - rootBefore) * 8 / 25, 1e9);
    }

    /// Nobody can use a pool while it is in the middle of a flash swap.
    function test_aPoolIsLockedDuringAFlashSwap() public {
        _fill(1000 ether, 1000 ether);
        Reenter borrower = new Reenter();
        token0.mint(address(borrower), 1 ether); // for the fee
        pool.swap(100 ether, 0, address(borrower), "x");
        assertEq(borrower.blocked(), 5);
    }

    function test_onlyTheFeeSetterCanChangeTheFeeSettings() public {
        address anyone = makeAddr("anyone");
        vm.startPrank(anyone);
        vm.expectRevert("FZilla: FORBIDDEN");
        factory.setFeeTo(anyone);
        vm.expectRevert("FZilla: FORBIDDEN");
        factory.setFeeToSetter(anyone);
    }

    function _take(uint256 amount, bool zeroForOne) private {
        pool.swap(zeroForOne ? 0 : amount, zeroForOne ? amount : 0, address(this), "");
    }

    function _fill(uint256 amount0, uint256 amount1) private {
        token0.mint(address(pool), amount0);
        token1.mint(address(pool), amount1);
        pool.mint(address(this));
    }
}

/// Borrows from a pool, tries to use it again before paying back, and counts how often that was refused.
contract Reenter {
    uint256 public blocked;

    function fzillaCall(address, uint256 amount0, uint256, bytes calldata) external {
        _try(abi.encodeCall(IPool.swap, (0, 1, address(this), "")));
        _try(abi.encodeCall(IPool.mint, (address(this))));
        _try(abi.encodeCall(IPool.burn, (address(this))));
        _try(abi.encodeCall(IPool.skim, (address(this))));
        _try(abi.encodeCall(IPool.sync, ()));
        Token(IPool(msg.sender).token0()).transfer(msg.sender, amount0 * 10_000 / 9975 + 1);
    }

    function _try(bytes memory data) private {
        (bool ok, bytes memory reason) = msg.sender.call(data);
        if (!ok && keccak256(reason) == keccak256(abi.encodeWithSignature("Error(string)", "FZilla: LOCKED"))) {
            blocked++;
        }
    }
}
