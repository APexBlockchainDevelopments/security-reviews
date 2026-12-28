# Security finding: K2

**A borrower could make their own loan impossible to liquidate, for free.** K2 is a lending protocol on Stellar. To liquidate a loan, it goes through every asset that the borrower has flagged as collateral, and it let them flag assets they don't have. With ten of those, a liquidation needed more memory than Stellar allows. If the real collateral then lost its value, the lenders took the loss.

| | |
|---|---|
| Reviewed | [K2's contracts][k2], in Code4rena's contest from April 17 to May 27, 2026 |
| Finding | [H-12][h12] in the public report, severity High. 79 people and teams found it. I'm one of them, as APex |
| This page | A new proof and a fix, from December 2026. My report in April only showed that the flags get past K2's limit |
| Fixed? | I can't tell. K2's current code isn't public |

## How K2 works

Lenders deposit tokens and earn interest. Borrowers deposit tokens as collateral and borrow others. When the collateral isn't worth enough anymore, anyone can repay some of the debt and take some of the collateral at a discount. That is a liquidation, and it keeps the lenders from losing money.

Users choose which of their deposits count as collateral. K2 stores that as one flag per asset.

## The bug

[`set_user_use_reserve_as_coll`][flag] sets a flag. It checks that K2 lists the asset and has a price for it. It doesn't check that the user has deposited any, and it skips the limit of 15 assets per user that deposits and loans respect.

Every flag makes a liquidation more expensive. The [health check][health] at the start looks up the price of each flagged asset and asks the asset's deposit contract for the borrower's balance. Only then does it see that there is none.

So a borrower

1. deposits collateral and takes out a loan,
2. flags ten assets they don't have, which costs them only the transaction fees, and
3. waits. If the price goes up, they repay and leave. If it goes down, nobody can liquidate them, and in the end the collateral is worth less than the debt.

## What it takes

This is what a liquidation in one transaction uses:

| Empty flags | Memory, during the contest | Ledger entries, today |
|---:|---:|---:|
| 0 | 18.1 MB | 43 |
| 8 | 40.3 MB | 107 |
| 10 | **45.6 MB** | 123 |
| 43 | | 387 |
| 46 | | **411** |
| Limit | 41.9 MB | 400 |

**During the contest, the memory ran out.** The public report's example uses 24 empty flags. Ten are enough in these tests, if K2 lists at least 12 assets. On the network it took fewer, because the test library [doesn't count all the work][resources] that a node does. K2 knew that many assets are a problem: its [README][known] says that a liquidation "works up to ~6-7 reserves per user". The bug let a borrower get there without depositing anything.

**Today, it's the ledger entries.** Since [September 2026][refund] a contract on Stellar gives its memory back when a call ends. The 15 assets that K2 allows now fit easily. But the bug lets a borrower have more, and with 46 empty flags a liquidation touches more entries than [one transaction may][entries]. K2 would have to list 48 assets for that. It has room for 64.

This blocks both of K2's ways to liquidate, in one transaction and in two. K2 can also cache prices, which is off unless its admin turns it on. Then it takes 20 flags instead of 10, and 62 instead of 46.

## The fix

[`fix.patch`](fix.patch) changes three things in the router:

- **A flag needs a deposit.** Without one, K2 refuses it.
- **The limit of 15 applies to flags too.**
- **Anyone can clear empty flags.** Loans that were flagged before the fix would otherwise stay blocked.

The public report recommends the first two as well. With the fix the router has 122,359 bytes, and Stellar allows 131,072.

During the contest this wouldn't have been enough. The limit of 15 was too high for the network at that time: with 15 real deposits and loans, even tiny ones, a liquidation needed 54 MB.

## Not tested

- **A live network.** Everything here runs in Soroban's test library.
- **Prices from RedStone.** The tests use Reflector, where K2 gets its prices by default.
- **A real exchange.** The liquidation in two transactions sells the collateral on an exchange. The one in the tests costs next to nothing to call, so a real one would hit the limit sooner.

## Run the tests

You need Rust and the [Stellar CLI][cli] 26.0.0.

```bash
cd k2
rustup toolchain install 1.95.0 --profile minimal --target wasm32v1-none
./build-contracts.sh    # downloads K2's code from Code4rena and compiles it, with and without the fix
cargo test
```

| | |
|---|---|
| [`contest/tests/h12.rs`](contest/tests/h12.rs) | The bug and the fix, with the version of Soroban that K2 uses |
| [`today/tests/h12.rs`](today/tests/h12.rs) | The same loans with the version that Stellar's main network runs in December 2026 |
| [`market.rs`](market.rs) | The lending market that both use, made of K2's compiled contracts |

[k2]: https://github.com/code-423n4/2026-04-k2/tree/2485e332a07cc5c39984995858142362fcf7040b
[h12]: https://code4rena.com/reports/2026-04-k2#h-12-zero-balance-collateral-opt-in-can-make-unhealthy-positions-unliquidatable
[flag]: https://github.com/code-423n4/2026-04-k2/blob/2485e332a07cc5c39984995858142362fcf7040b/contracts/kinetic-router/src/router.rs#L1256-L1305
[health]: https://github.com/code-423n4/2026-04-k2/blob/2485e332a07cc5c39984995858142362fcf7040b/contracts/kinetic-router/src/calculation.rs#L99
[known]: https://github.com/code-423n4/2026-04-k2/blob/2485e332a07cc5c39984995858142362fcf7040b/README.md?plain=1#L46
[resources]: https://docs.rs/soroban-sdk/23.5.3/soroban_sdk/testutils/cost_estimate/struct.CostEstimate.html#method.resources
[refund]: https://github.com/stellar/rs-soroban-env/pull/1716
[entries]: https://github.com/stellar/stellar-protocol/blob/master/limits/slp-0005.md
[cli]: https://developers.stellar.org/docs/tools/cli/install-cli
