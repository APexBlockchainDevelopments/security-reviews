# Security reviews

Smart contract reviews by Austin Patkos, [Apex Offensive](https://apexoffensive.net). The findings come with tests that show them.

| Review | What it is | Result |
|---|---|---|
| [**K2**](k2/REPORT.md) | A lending protocol on Stellar, written in Rust. From Code4rena's contest in April 2026, with a new proof and a fix from December 2026. | 1 high |
| [**FZilla**](fzilla/REPORT.md) | An exchange that is live on Filecoin, copied from PancakeSwap V2. Reviewed in March 2024, redone in December 2026. | 1 medium, 2 low, 3 informational |
| [**Loan marketplace**](https://github.com/APexBlockchainDevelopments/Decentralized-Loan-Market-Place/blob/main/audit/REPORT.md) | My own lending contract. 10 of the 11 findings are fixed, with a proof that it always holds the collateral of every active loan. | 2 critical, 1 high, 4 medium, 4 low |

## K2

Borrowers could flag assets as collateral that they don't have. Every flag makes a liquidation more expensive, and with ten of them it needed more memory than Stellar allows. 79 people and teams found this in the contest, and I'm one of them. The proof here is new. It also shows what has changed since: Stellar got more generous in September 2026, and now it takes 46 flags.

| | |
|---|---|
| [`REPORT.md`](k2/REPORT.md) | The bug, what it takes, and the fix |
| [`contest/`](k2/contest/tests/h12.rs) | Tests with the version of Soroban that K2 uses |
| [`today/`](k2/today/tests/h12.rs) | The same loans on Stellar as it is now |
| [`market.rs`](k2/market.rs) | A small lending market made of K2's compiled contracts |
| [`fix.patch`](k2/fix.patch) | The fix |

You need Rust and the [Stellar CLI](https://developers.stellar.org/docs/tools/cli/install-cli) 26.0.0.

```bash
git clone --depth 1 https://github.com/APexBlockchainDevelopments/security-reviews
cd security-reviews/k2

rustup toolchain install 1.95.0 --profile minimal --target wasm32v1-none
./build-contracts.sh    # downloads K2's code from Code4rena and compiles it, with and without the fix
cargo test
```

## FZilla

The code holds up. The surprise was on the chain: the team had refilled its main pool by sending 10 WFIL and 245,000 FZilla straight to it, so the deposit belongs to nobody, and later deposits lose to rounding. [One test](fzilla/test/Findings.t.sol) repeats that with the real amounts and ends with the reserves that the live pool had, to the last digit.

| | |
|---|---|
| [`REPORT.md`](fzilla/REPORT.md) | The findings, what to do about them, and what held up |
| [`Findings.t.sol`](fzilla/test/Findings.t.sol) | Tests that show M-01 and L-02 |
| [`Checks.t.sol`](fzilla/test/Checks.t.sol) | What could have been wrong and wasn't |
| [`Invariants.t.sol`](fzilla/test/Invariants.t.sol) | Random users who try to get more out of a pool than they should |
| [`simulate/`](fzilla/simulate) | L-01, which only shows on a real Filecoin node |
| [`Basics.t.sol`](fzilla/test/Basics.t.sol) | The 15 tests from March 2024, tidied up |

All of them run on the contracts that are live on Filecoin. You need [Foundry](https://getfoundry.sh).

```bash
git clone --depth 1 --recurse-submodules https://github.com/APexBlockchainDevelopments/security-reviews
cd security-reviews

forge test                                              # offline, on a saved copy of the live contracts
forge test --fork-url https://api.node.glif.io/rpc/v1   # on Filecoin as it is now
fzilla/simulate/run.sh                                  # on a Filecoin node, without sending anything
```
