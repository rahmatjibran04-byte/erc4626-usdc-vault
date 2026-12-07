# ERC-4626 USDC Yield Vault — Base Sepolia

**Deposit USDC, get vault shares, earn simulated yield, redeem any time.**
A Foundry project: an ERC-4626 tokenised vault (OpenZeppelin) with a mock
yield strategy, full test suite (unit + invariant + fuzz), and a deploy script
for Base Sepolia.

## What it does

1. **Deposit** USDC → receive `vUSDC` shares (ERC-4626, 1:1 at first deposit).
2. **Yield** accrues in the strategy at a set annual rate — call `harvest()`
   any time to realise it; share price rises, so every share is worth more.
3. **Withdraw / redeem** shares → USDC + yield, any time (unless paused).

```
USDC ──► USDCVault ──► MockStrategy (holds USDC, accrues yield)
  ▲           │                  │
  └── redeem/withdraw ◄──────────┘
```

## How to run

```bash
forge install          # fetch forge-std + OpenZeppelin (submodules)
forge build            # compile
forge test             # unit + invariant + fuzz
forge test --match-contract USDCVaultInvariantTest -vvv   # invariants only
```

Deploy to Base Sepolia (needs a funded deployer key — never commit one):

```bash
forge script script/Deploy.s.sol --rpc-url $RPC_URL --broadcast
```

After deploying, point the strategy at the vault (deploy order needs it):

```solidity
strategy.setVault(address(vault));
```

## Design

- **ERC-4626 on OpenZeppelin**, Solidity ^0.8.20, Foundry.
- **Safety built in:** reentrancy guard on every entry point; pausable
  (guardian role); role-based access (owner / curator / guardian);
  deposit cap + minimum deposit; `_decimalsOffset() = 1` so the classic
  inflation attack (deposit 1 wei, donate a fortune, front-run the next
  depositor) costs far more than it can gain — see
  `test_InflationAttackIsUnprofitable`.
- **Yield is simulated honestly:** `MockStrategy` mints test USDC at a
  configured annual rate (default 10%). There is no real T-bill or DeFi
  backing in v1 — the point is the vault mechanics, tests, and deployment
  flow, not fake returns.

### One explicit tradeoff

**One strategy, no diversification.** All assets sit in a single strategy,
which keeps the code small, the accounting trivial to audit, and the tests
fast. The price is concentration risk: if that strategy is wrong, everything
is wrong. A production vault would split across several strategies behind a
curator (see "Next steps").

## Known limitations

- Yield is mocked, not real. Swap `MockStrategy` for an Aave/Morpho adapter
  before touching real money.
- `setStrategy` migrates all funds at once; a large migration can be gassy.
- No oracle, no fees, no multi-asset support.
- **Not audited. Never use with real funds.**

## Next steps

- TypeScript frontend (Next.js + wagmi/viem): deposit/withdraw UI, share
  price and APY from on-chain reads.
- Real yield adapter (Sepolia Aave/Morpho) behind the same interface.
- Public security review + Code4rena/Sherlock/Cantina contest entry.
- Rust/Solana as a second language, after this sequence.

## License

MIT. Built as a portfolio project for learning and hiring signal.
