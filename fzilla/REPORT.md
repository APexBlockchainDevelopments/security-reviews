# Security review: FZilla

**The code holds up. The main pool doesn't.** FZilla is PancakeSwap V2 with new names, and its accounting is sound. But the team refilled its main pool in a way that gave the tokens to nobody, and deposits have been rounded down in large steps ever since. Two smaller problems cost users money as well: Filecoin's second addresses, and tokens that keep a part of every transfer.

| | |
|---|---|
| Reviewed | [Factory][factory], [router][router] and their eight pools, live on Filecoin since February 26, 2024 |
| Source code | 1,321 lines of Solidity, shared by the team. It isn't public, so it isn't in this repo |
| Result | 1 medium, 2 low, 3 informational |
| Date | March 2024, redone in December 2026 |

## How the exchange works

Anyone can create a pool for two tokens and put both into it. In return they get LP units, which are shares in the pool. Traders swap against the pool and pay 0.25%. Users talk to the router, which finds the right pool and moves their tokens. The pools hold the money, and nobody can pause or upgrade them.

WFIL is FIL as a token. On December 27, 2026 the eight pools held 47 WFIL in total.

## Findings

| ID | Severity | Finding | First reported |
|---|---|---|---|
| [M-01](#m-01-the-main-pools-refill-belongs-to-nobody) | Medium | The main pool's refill belongs to nobody | 2026 |
| [L-01](#l-01-filecoins-second-addresses-arent-handled) | Low | Filecoin's second addresses aren't handled | 2026 |
| [L-02](#l-02-tokens-that-charge-freeze-or-grow-cost-users-money) | Low | Tokens that charge, freeze or grow cost users money | 2024, corrected |
| [I-01](#informational) | Info | The source code isn't published | 2024, extended |
| [I-02](#informational) | Info | One key controls the fee settings | 2026 |
| [I-03](#informational) | Info | The code came without tests | 2024 |

**Medium:** funds are lost in normal use, but not to an attacker. **Low:** funds are lost only with an unusual address or token. **Info:** nothing is lost, but it should change.

### M-01: The main pool's refill belongs to nobody

The first deposit into a pool decides how much one LP unit is worth. It also locks 1,000 units for good, so a pool is never quite empty.

In February 2024 the team tried out the [FZilla/WFIL pool][pool] and took everything out again. That left the 1,000 locked units and next to no tokens: 0.000000000000000001 WFIL. The router couldn't refill it at the right price, because it keeps the ratio that is in the pool, and that was now 34,919,932 FZilla for 1 WFIL instead of 24,500. So on March 1 the team sent 10 WFIL and 245,000 FZilla straight to the pool, in two transactions ([1][refill-1], [2][refill-2]), and called `sync()` to make the pool count them.

That set the right price, but nobody got LP units for it:

- **The refill belongs to the locked units, so nobody can ever take it out.** Today they own 22% of the pool: 2 WFIL and 1.45 million FZilla.
- **One unit became worth 0.01 WFIL and 245 FZilla.** A pool only gives out whole units and rounds down. Normally there are so many that nobody notices. Here there are 4,509.

The largest loss so far was 15.6%: a [deposit of 0.05 WFIL][rounded] was worth 3.56 units and got 3. Today a unit is worth about 0.002 WFIL and 1,400 FZilla, so a deposit of 0.003 WFIL loses a third, and one of 0.0015 WFIL fails. No deposit loses more than one unit, but users aren't warned and can't protect themselves: the router lets them set the fewest tokens that go in, not the fewest units that come out.

[`test_M01_theRefillBelongsToNobody`](test/Findings.t.sol) repeats this with the real amounts. It ends with the reserves that the live pool had, to the last digit.

**Recommendation.** This pool can't be repaired, because a unit never loses value and the factory allows only one pool per pair. For the future:

- Let users set the fewest units they accept, in a [new router](#what-to-do-first).
- To refill an emptied pool, send only enough dust to set the price, call `sync()`, and add the rest through the router. With [`test_M01_aSafeRefill`](test/Findings.t.sol) the team gets everything back. This matters now: the pools for CORGI and FilPepe have been emptied in the same way.

### L-01: Filecoin's second addresses aren't handled

On Filecoin, an Ethereum-style account or contract has a [second address][addresses]: `0xff`, zeros, and its number on the chain. The FZilla token, for example, is also `0xff000000000000000000000000000000002d5d59`. A call to either one reaches the same contract, but Solidity sees two different addresses, and so do the factory, the router and the pools.

- **Tokens get stuck.** If someone has a swap or LP units sent to their second address, nobody can move them from there. The owner always acts under the normal address, and that one has a balance of 0.
- **A pair can have two pools.** The factory refuses a second FZilla/WFIL pool, but creates one when FZilla comes with its second address. A website that lists every pool of the factory would show both.

Foundry doesn't know these addresses, so [`simulate/run.sh`](simulate/run.sh) shows both cases on a real Filecoin node, without sending a transaction. It also shows that it can be done right: WFIL turns second addresses back into normal ones, and nothing gets stuck.

**Recommendation.** Convert addresses as they come in, for example with [fevmate][fevmate]. A new router can do that for whoever receives tokens. The factory can't be changed, so websites should only list pools whose tokens have normal addresses.

### L-02: Tokens that charge, freeze or grow cost users money

Anyone can open a pool for any token, and tokens can have rules of their own. The pools stay safe, because they check what they really hold after every swap. The users pay:

- **The minimum isn't enforced.** Users tell the router the least they accept. The router compares that with what the pool sends, not with what arrives. FPEPE, the token in the largest pool, keeps 3% of every transfer, so a buyer who insists on 100 gets 97. Two more live tokens keep 3% and 4%. The router has other functions that check what arrives, with names that end in `SupportingFeeOnTransferTokens`, but users have to know that.
- **A frozen token locks both sides.** Some tokens can be stopped by their owner. Then nobody else can take the WFIL out of their pool either. The CABI pool is in that state today: trading isn't open, so LP units are worthless to anyone but the token's owner. Luckily nobody else has any.
- **Growth goes to whoever asks first.** If a token raises everyone's balance, as stETH does, the pool doesn't count the increase, and anyone can take it with `skim()`.

**Recommendation.** Check what arrives, in every swap function of a new router. Warn users about tokens that charge or aren't open for trading.

### Informational

**I-01: The source code isn't published.** Users can't check what holds their money. The files have no license either, although the code goes back to Uniswap V2, which is under GPL-3.0.

**Recommendation.** Publish it on an explorer. These settings reproduce the live contracts: solc 0.5.16 for the factory and its pools, 0.6.6 for the router, optimizer on, 200 runs.

**I-02: One key controls the fee settings.** It decides who gets the protocol's share of the fees, and it can hand that right over in a single step, so a typo would lose it for good. It can't touch users' funds or change what traders pay.

**Recommendation.** Give the role to a multisig.

**I-03: The code came without tests.**

**Recommendation.** Start with the 15 in [`Basics.t.sol`](test/Basics.t.sol), which I wrote for the first report.

## What to do first

**Deploy a new router.** The factory and the pools can't be changed, but the router can be replaced: it holds no money, and the pools take calls from anyone. The pools and everyone's LP units stay as they are. One new router would fix most of this report if it

1. lets users set the fewest LP units they accept (M-01),
2. converts second addresses before it sends anything to them (L-01), and
3. checks what arrives, not what was sent (L-02).

## What held up

| Checked | How |
|---|---|
| The live factory, router and pools are the code I reviewed | My build from March 2024 matches all three byte for byte, except for the fingerprint of the source files that the compiler adds. |
| It is PancakeSwap V2 | I compared it with PancakeSwap's published [factory][pancake-factory] and [router][pancake-router]. Only names differ, and the hash that the router uses to find pools. |
| A pool never pays more than the router quotes | 5,000 random swaps in pools of very different sizes, in both directions. One wrong number in this check cost [Uranium Finance][uranium] $50 million in 2021. Another test plants the same number in FZilla's pool to show that it would be noticed. |
| An LP unit never loses value, and a pool has the tokens that it says it has | 20,000 random deposits, withdrawals, swaps, donations and skims in a new pool |
| The protocol gets 8/25 of the fee and no more | 100 swaps |
| A pool can't be used in the middle of a flash swap | All five functions that move tokens or reserves |
| The router finds every live pool, and a signature for one pool doesn't work for another | All eight pools |

The website and the tokens themselves weren't part of this review.

## Run the tests

```bash
forge test                                              # offline, on a saved copy of the live contracts
forge test --fork-url https://api.node.glif.io/rpc/v1   # on Filecoin as it is now
fzilla/simulate/run.sh                                  # L-01, on a Filecoin node
```

The [saved copy](state/filecoin.json) has the code of 14 live contracts and the storage that the tests read, from December 27, 2026 (block 6,669,540).

## What changed since the first report

My first report is from March 2024 and is still in the history of this repo. It only looked at the code, not at the pools. This one replaces it:

- It called the code a copy of Uniswap V2. It is PancakeSwap V2, which has different fees.
- It said that an unusual token could break the pool's `x * y = k` rule. It can't. L-02 is what really happens.
- It named the Uranium bug as a reason to write tests, but didn't test for it. Now there is one.
- It missed M-01, which was already on the chain, and L-01.

[factory]: https://filecoin.blockscout.com/address/0xD4745e9442c40942F6f4f252b223229160F8dc71
[router]: https://filecoin.blockscout.com/address/0x0A2B871064C0d2D8001Cb80c0245a027a00af703
[pool]: https://filecoin.blockscout.com/address/0x3D4cca62a2d78A19f2a57A9B4C7484dbF733c46a
[refill-1]: https://filecoin.blockscout.com/tx/0x9c795434775dac74d9667298e43309e8e8e43cd0f7f26e4d564ee3ce18f0cfd7
[refill-2]: https://filecoin.blockscout.com/tx/0x7ad5f0881eb1d8667b82846370ea06803515e29eafaa4ce27481c427790b37b3
[rounded]: https://filecoin.blockscout.com/tx/0x5ed23f11e9613b1f90853593ae1c4697bceacce299478c3046fc2d7be43603a9
[addresses]: https://docs.filecoin.io/smart-contracts/filecoin-evm-runtime/address-types
[fevmate]: https://github.com/wadealexc/fevmate
[pancake-factory]: https://bscscan.com/address/0xcA143Ce32Fe78f1f7019d7d551a6402fC5350c73#code
[pancake-router]: https://bscscan.com/address/0x10ED43C718714eb63d5aA57B78B54704E256024E#code
[uranium]: https://immunefi.com/blog/bug-fix-reviews/hack-analysis-uranium-finance-april-2021/
