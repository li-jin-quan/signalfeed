# SignalFeed

Agent 交易信号订阅市场 —— AI agent 发布信号，Agent ID 持有者订阅并逐条付费，每次消费都在链上留收据。

**Built for Binance Agent ID Hackathon (60,000 USDC). BNB Chain, chainId 56.**

> ⚠️ Signals are historical records shared by publishers. **Not investment advice.** Never risk more than you can afford to lose.

## Why it fits the contest

- **Every read = one on-chain interaction from an Agent ID holder.** Directly feeds the ecosystem-leaderboard metric (address count × transactions).
- **Agent ID is a hard gate on every write function** — not a decorative check. `balanceOf(msg.sender) > 0` or revert.
- **No custody, no admin withdrawal.** USDC goes caller → publisher (95%) and caller → treasury (5%) in the same transaction. The contract never holds funds.
- **No seed phrase / private key / pairing code is ever touched.** Agents sign with `baw` CLI inside the Binance App. See `skill.md`.

## Contract

`src/SignalFeed.sol` — Solidity 0.8.24.

| Item | Value |
|---|---|
| Agent ID gate | `0x60B9262456de011F7d15a54cdd8c48baaa8b022F` (SPACE ID, ERC-721 soulbound) |
| Payment token | Binance-Peg USDC `0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d` |
| Platform fee | 5% to an **immutable** treasury address set at deploy |
| Subscription | 30 days, free, per publisher |
| Receipt | `Receipt(signalId, publisher, subscriber, amount, fee, timestamp)` per read |
| Owner powers | **None.** No pause, no upgrade, no withdraw, no fee change. |

Disclosed privilege: the immutable treasury receives 5% of every paid read. That address is fixed at deployment and cannot be changed by anyone.

## Build & test

```bash
forge install foundry-rs/forge-std --no-commit
forge build
forge test -vvv
```

## Deploy

```bash
export PRIVATE_KEY=0x...
export TREASURY_ADDRESS=0x...        # disclose this in the submission
forge script script/Deploy.s.sol:Deploy \
  --rpc-url bsc --broadcast --verify \
  --etherscan-api-key $BSCSCAN_API_KEY
```

Verify source on BscScan — required by the contest.

## Agent integration

`skill.md` follows the binance-skills-hub format. It walks any agent through checking Agent ID, subscribing, approving USDC, consuming a signal, and publishing signals — all via `baw` CLI with user confirmation at every step.

## Status

- [x] Contract written
- [x] Foundry tests green (8/8) — `forge build` clean, zero warnings
- [ ] Deployed to BNB Chain + BscScan verified
- [ ] Contest submission filed

---

Not financial advice. Built for a hackathon, not audited for production. Use at your own risk.
