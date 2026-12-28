#!/usr/bin/env bash
# Simulates L-01 on a real Filecoin node, because Foundry doesn't know Filecoin's second addresses.
# It sends no transaction and needs no key. Needs Foundry, curl and jq.
set -euo pipefail
cd "$(dirname "$0")/../.."

rpc=${1:-https://api.node.glif.io/rpc/v1}
payer=0x000000000000000000000000000000000000dEaD # has some FIL, and only pays in the simulation

code=$(forge inspect fzilla/simulate/AddressForms.sol:AddressForms bytecode)
answer=$(curl -sS "$rpc" -H 'content-type: application/json' -d '{
  "jsonrpc": "2.0", "id": 1, "method": "eth_call",
  "params": [{"from": "'$payer'", "value": "0x2c68af0bb140000", "data": "'"$code"'"}, "latest"]
}')
data=$(jq -r '.error.data // empty' <<<"$answer")
if [ ${#data} -ne 330 ]; then # 0x, 4 bytes for the name of the error and 5 values of 32 bytes, in hex
  echo "The simulation didn't run as expected: $answer" >&2
  exit 1
fi
result=$(cast decode-error --sig 'Result(address,uint256,uint256,uint256,uint256)' "$data")
{ read -r pool; read -r paid _; read -r usable _; read -r stuck _; read -r wfil _; } <<<"$result"

echo "A second FZilla/WFIL pool, at $pool"
echo "The buyer paid for $(cast from-wei "$paid") FZilla and can use $(cast from-wei "$usable")"
echo "At the buyer's second address: $(cast from-wei "$stuck") FZilla"
echo "Of 0.1 WFIL sent there, the buyer got $(cast from-wei "$wfil")"
