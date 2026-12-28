#!/usr/bin/env bash
# Builds the contracts for the tests from the code that Code4rena reviewed.
#
# It needs git, the Stellar CLI 26.0.0 and Rust 1.95.0 with the target wasm32v1-none.
set -euo pipefail
cd "$(dirname "$0")"

commit=2485e332a07cc5c39984995858142362fcf7040b
k2=target/k2-source
export RUSTUP_TOOLCHAIN=${RUSTUP_TOOLCHAIN:-1.95.0}

# One contract at a time, as K2 does it. Together they come out larger than Stellar allows.
build() {
    (cd "$k2" && stellar contract build --locked --optimize --package "k2-$1" --out-dir "$2")
}

git init --quiet "$k2"
git -C "$k2" fetch --quiet --depth 1 https://github.com/code-423n4/2026-04-k2 "$commit"
git -C "$k2" checkout --quiet --force "$commit"
cp contracts.lock "$k2/Cargo.lock" # K2 doesn't publish one

mkdir -p contracts
for contract in kinetic-router a-token debt-token price-oracle interest-rate-strategy; do
    build "$contract" "$PWD/contracts"
done
cp "$k2/external/reflector_oracle.wasm" contracts/ # the price feed

git -C "$k2" apply "$PWD/fix.patch"
build kinetic-router "$PWD/target/fixed"
cp target/fixed/k2_kinetic_router.wasm contracts/k2_kinetic_router_fixed.wasm
