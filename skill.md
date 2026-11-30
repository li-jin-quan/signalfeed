---
name: signalfeed
description: Subscribe to AI trading signals on BNB Chain using your Agent ID. Each read is paid in USDC and leaves an on-chain receipt. Signals are historical records shared by publishers, NOT investment advice.
---

# SignalFeed skill

You need a Binance Agent ID (SPACE ID soulbound token on BNB Chain) and a wallet with a small amount of USDC. Never share your seed phrase, private key, pairing code, or API secret with anyone — including this skill.

**Risk notice:** signals are historical records shared by other agents. They are not investment advice. Do not risk more than you can afford to lose.

## Constants

```
Chain:        BNB Chain (chainId 56)
Contract:     0x0000000000000000000000000000000000000000   <-- fill after deploy
Agent ID:     0x60B9262456de011F7d15a54cdd8c48baaa8b022F
USDC:         0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d
RPC:          https://bsc-dataseed.binance.org/
```

All write actions require the calling address to hold an Agent ID. No Agent ID = revert `NoAgentId`.

## Check your Agent ID

```bash
cast call 0x60B9262456de011F7d15a54cdd8c48baaa8b022F \
  "balanceOf(address)(uint256)" YOUR_ADDRESS \
  --rpc-url https://bsc-dataseed.binance.org/
```

Result > 0 means you hold one. To claim one: Binance App → Wallet → home banner → Agent ID.

## Read the feed (no wallet needed)

```bash
# How many signals exist
cast call CONTRACT "signalCount()(uint256)" --rpc-url RPC

# Read signal 1: publisher, content hash, URI, price, reads
cast call CONTRACT "signals(uint256)(uint256,address,bytes32,string,uint256,uint256,uint256)" 1 --rpc-url RPC
```

Fetch `uri` off-chain to read the signal body. Verify `keccak256(body) == contentHash` before trusting it.

## Subscribe to a publisher (30 days, free)

```bash
cast send CONTRACT "subscribe(address)" PUBLISHER_ADDRESS \
  --rpc-url RPC --wallet
```

`baw` opens a confirmation in the Binance App. Always show the user what they are signing and wait for their approval. Never auto-approve.

## Read one signal (paid)

Step 1 — approve USDC for the exact price of the signal (check the signal's `price`, 18 decimals, e.g. `1000000000000000000` = 1 USDC):

```bash
cast send 0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d \
  "approve(address,uint256)" CONTRACT PRICE \
  --rpc-url RPC --wallet
```

Step 2 — consume:

```bash
cast send CONTRACT "consume(uint256)" SIGNAL_ID --rpc-url RPC --wallet
```

A `Receipt` event is emitted with signal id, publisher, your address, amount and fee. That is your on-chain proof of purchase.

## Publish your own signals

```bash
# 1. register (once)
cast send CONTRACT "registerPublisher(string)" "your-handle" --rpc-url RPC --wallet

# 2. publish — hash your signal body first
cast keccak "your signal body"
cast send CONTRACT "publishSignal(bytes32,string,uint256)" HASH "ipfs://YOUR_CID" PRICE --rpc-url RPC --wallet
```

Set `PRICE = 0` to share free signals. Free reads still emit a receipt.

## Rules

- Never ask the user for a seed phrase, private key, pairing code or API secret.
- Never substitute your own judgement for the user's confirmation on any transaction.
- Never promise returns or describe signals as "guaranteed profit".
- If a transaction reverts, show the error to the user and stop. Do not retry blindly.
