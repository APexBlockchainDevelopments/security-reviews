// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IFactory, IPool, IRouter} from "../test/FZillaTest.sol";

/// L-01, simulated on a real Filecoin node by run.sh. It is never deployed and spends nothing.
///
/// On Filecoin, an Ethereum-style account or contract has a second address: 0xff, zeros, and its number on the chain.
contract AddressForms {
    IFactory constant factory = IFactory(0xD4745e9442c40942F6f4f252b223229160F8dc71);
    IRouter constant router = IRouter(0x0A2B871064C0d2D8001Cb80c0245a027a00af703);
    IPool constant pool = IPool(0x3D4cca62a2d78A19f2a57A9B4C7484dbF733c46a); // WFIL and FZilla
    address constant WFIL = 0x60E1773636CF5E4A227d9AC24F20fEca034ee25A;
    address constant FZILLA = 0xc3f11c20C6cbe40089A428f0C9559aDf42DeDEcE;

    /// The only way to get an answer out of a simulated deployment is to revert with it.
    error Result(address secondPool, uint256 paidFor, uint256 received, uint256 stuck, uint256 wfilReceived);

    constructor() payable {
        // The WFIL/FZilla pool exists. With FZilla's second address, the factory makes another one.
        require(factory.getPair(WFIL, FZILLA) == address(pool));
        address secondPool = factory.createPair(WFIL, secondAddress(FZILLA));

        // This contract buys FZilla and has it sent to its own second address. Nobody can move it from there.
        address me = secondAddress(address(this));
        address[] memory path = new address[](2);
        (path[0], path[1]) = (WFIL, FZILLA);
        uint256 paidFor = router.swapExactETHForTokens{value: 0.1 ether}(0, path, me, block.timestamp)[1];

        // WFIL shows how to do it right. It turns second addresses back into normal ones.
        (bool ok,) = WFIL.call{value: 0.1 ether}("");
        require(ok && IPool(WFIL).transfer(me, 0.1 ether));

        revert Result(
            secondPool,
            paidFor,
            IPool(FZILLA).balanceOf(address(this)),
            IPool(FZILLA).balanceOf(me),
            IPool(WFIL).balanceOf(address(this))
        );
    }

    /// Asks Filecoin for the number of an account or contract, and builds its second address from it.
    function secondAddress(address a) private view returns (address) {
        address resolver = 0xFE00000000000000000000000000000000000001;
        (bool ok, bytes memory id) = resolver.staticcall(abi.encodePacked(hex"040a", a));
        require(ok && id.length == 32);
        return address(uint160(0xff) << 152 | uint160(abi.decode(id, (uint256))));
    }
}
