# TenureWeightedFees

# TenureWeightedFees

TenureWeightedFees is a Uniswap v4 hook (Solidity, Foundry) that pays liquidity providers for staying: it skims a small slice of every swap into a pot and shares the pot by liquidity multiplied by a tenure multiplier that steps up the longer a position has been in the pool.

The ordinary Uniswap fee is untouched and still goes to whoever is in range, so arriving is not taxed. Just-in-time liquidity earns no extra, because a new position starts at the lowest tier. **Unaudited.**

- **Site:** https://tenure-weighted-fees.pages.dev
- **Catalogue:** https://hookforge.pages.dev
- **Contract:** [`src/hooks/TenureWeightedFeesHook.sol`](src/hooks/TenureWeightedFeesHook.sol)
- **Licence:** Apache-2.0

## What it does

| | |
|---|---|
| Callbacks | `afterInitialize`, `afterAddLiquidity`, `afterRemoveLiquidity`, `afterSwap`, `afterSwapReturnsDelta` (mask `0x1544`) |
| Pool fee | Static. The pool's own LP fee is not changed. |
| Skim | `skimBps`, in hundredths of a bip, taken from the unspecified currency of each swap. Ceiling 100000 (10%). |
| Where the skim sits | In the hook, as ERC-6909 claims on the `PoolManager`, until providers claim it. The hook does hold the pot. |
| Pools served | One. The first pool initialized with the hook is bound, and any other reverts `WrongPool`. |
| Admin | No owner, no pause switch, no upgrade path. The tier schedule and `skimBps` are constructor arguments and cannot change. |

## How it works

A Uniswap pool pays for capital present at the moment of a swap and is indifferent to everything else. That is a defensible rule and it has a consequence: the most profitable way to provide liquidity is to not provide it. Wait until a large trade is visible, add liquidity in front of it, collect the fee, and remove.

The position existed for two transactions, earned the same rate as capital that had been quoting for a month, and took none of the risk that month carried. Just-in-time provision is the sharpest version, and hooks exist that penalise it directly. But the penalty is treating a symptom: the pool's fee schedule genuinely does not distinguish a month of quoting from a moment of it, and every provider who does the useful thing is underpaid relative to one who does not.

This hook adds a second, parallel payment that does distinguish. It skims `skimBps` of every swap into a pot, and shares the pot by tenure-weighted stake: a position's share is its liquidity multiplied by a tenure multiplier that steps up as it stays. The ordinary Uniswap fee is untouched and still goes to whoever is in range, so nobody is taxed for arriving; the tenure pot is simply money a passer-through never accrues any claim on.

The multiplier steps at configured thresholds rather than growing continuously, and that is deliberate. A share that grows continuously cannot be tracked by a reward accumulator without either re-deriving every position on every swap or accepting drift. Discrete tiers change a position's share at known instants, which an accumulator handles exactly, so nobody is short-changed by an approximation.

A position's tier is applied when it is next touched, and `poke` lets anybody touch any position, so realising an upgrade never depends on the pool being busy. Rewards accrue in whichever currency each swap paid them in, so the pot holds both. Claims settle both sides.

## Prior art

Liquidity-mining schemes weight by liquidity and time, off-pool and funded by an emissions budget. LiquidityPenalty and the JIT-defence hooks punish short-lived positions. Curve's vote-escrow weights governance by lock length. Paying tenure out of the pool's own trading flow, alongside an untouched Uniswap fee, so that staying is rewarded without arriving being taxed, is the contribution here.

## Where it does not help

Tenure is measured per position key, so a provider who removes and re-adds starts again, and one who tops up an existing position keeps their tier on the larger amount. That is the intended behaviour but it means the tier is a property of the position rather than of the provider, and a provider holding several positions accrues several independent tenures. The pot is also funded by a skim, so it is not free: swappers pay it, and a pool that sets `skimBps` too high will simply be routed around.

## Using it

The tier schedule and the skim are constructor arguments, so they are fixed per deployment. A tier is `{heldFor, multiplierBps}`: seconds a position must have been held, and its multiplier in basis points (`10000` is 1.0x). At most 6 tiers. The first must be `0` seconds at `10000`, and both fields must strictly ascend, or the constructor reverts `InvalidTiers`.

```solidity
TenureWeightedFeesHook.Tier[] memory tiers = new TenureWeightedFeesHook.Tier[](3);
tiers[0] = TenureWeightedFeesHook.Tier({heldFor: 0, multiplierBps: 10_000});         // 1.0x on day 0
tiers[1] = TenureWeightedFeesHook.Tier({heldFor: 7 days, multiplierBps: 15_000});    // 1.5x after 7 days
tiers[2] = TenureWeightedFeesHook.Tier({heldFor: 30 days, multiplierBps: 20_000});   // 2.0x after 30 days

// Deploy at a CREATE2 address whose low bits are 0x1544 (script/Deploy.s.sol mines the salt).
TenureWeightedFeesHook hook = new TenureWeightedFeesHook{salt: salt}(poolManager, tiers, 2_000); // 0.2% skim

PoolKey memory key = PoolKey(currency0, currency1, 3000, 60, IHooks(address(hook)));
poolManager.initialize(key, startingSqrtPriceX96);   // binds this pool to the hook
```

Then, for any position:

```solidity
bytes32 id = hook.positionKey(owner, tickLower, tickUpper, salt);
(uint256 owed0, uint256 owed1) = hook.pending(id);   // what it could claim now
hook.poke(id);                                       // anyone may apply its current tier
hook.claim(tickLower, tickUpper, salt, recipient);   // owner of the key takes both currencies as real tokens
```

`owner` in the position key is the address that called `modifyLiquidity` on the `PoolManager`, which is the `sender` the hook sees. `claim` derives the key from `msg.sender`, so it must be called from that same address. A position opened through a router or position manager that cannot call `claim` cannot be claimed.

### Parameters

| Constructor argument | Meaning | Limits |
|---|---|---|
| `tiers_` | Tier schedule: `heldFor` seconds and `multiplierBps` | 1 to 6 entries; first is `(0, 10000)`; strictly ascending in both fields |
| `_skimBps` | Share of each swap sent to the pot, in hundredths of a bip (`2000` is 0.2%) | At most `100000` (10%), else `SkimTooLarge` |

## What it reverts with

| Error | Meaning |
| --- | --- |
| `HookFeeTooLarge()` | Fee is higher than the maximum allowed fee. |
| `InvalidTiers()` | The tier schedule was empty, too long, out of order, or started above the unweighted multiplier. |
| `PayoutNotPoolManager()` | Only the `PoolManager` may drive the callback. Named distinctly because `BaseHook` declares its own. |
| `SkimTooLarge()` | The skim must leave the swap worth doing. |
| `WrongPool()` | This hook serves one pool, bound at its first initialization. |

## The callbacks it claims

Uniswap v4 reads a hook's permissions from the low fourteen bits of its own address, which is why deploying one means mining a CREATE2 salt. This hook claims 5 of the fourteen:

- `afterInitialize`
- `afterAddLiquidity`
- `afterRemoveLiquidity`
- `afterSwap`
- `afterSwapReturnsDelta`

Mask: `0x1544`, so every deployment of this hook has an address ending in those bits.

## It says what it is, on-chain

Every hook in this family implements `IHookMetadata`: four view functions that let an indexer, a wallet, a router or an agent identify a hook from its address alone, with no registry in the loop.

```bash
cast call $HOOK "hookName()(string)"    # TenureWeightedFees
cast call $HOOK "hookVersion()(string)" # 1.0.0
cast call $HOOK "specURI()(string)"     # the machine-readable manifest
cast call $HOOK "hookTags()(string[])"  # lp-economics, tenure, jit-defence, rewards, no-admin
```

The manifest this repository ships as [`hook.json`](hook.json) is what `specURI()` points at.

## Build and test

```bash
git clone --recurse-submodules https://github.com/nirholas/tenure-weighted-fees
cd tenure-weighted-fees
forge build
forge test
```

Solidity 0.8.26, EVM version `cancun` (Uniswap v4 requires transient storage). Tested with Foundry 1.10.1.

## Deploy

```bash
# Dry run: mines the salt and prints the address without sending anything.
forge script script/Deploy.s.sol --rpc-url $RPC_URL

# For real.
forge script script/Deploy.s.sol --rpc-url $RPC_URL --broadcast --verify
```

Needs `PRIVATE_KEY`, `TIER_HELD_FOR`, `TIER_MULTIPLIER_BPS` and `SKIM_BPS` in the environment (the tier schedule and skim are fixed at deployment; see `.env.example`) and a funded deployer on the target chain. See [`docs/deploying.md`](docs/deploying.md).

## Status

**Unaudited.** Built on OpenZeppelin's `uniswap-hooks` base contracts and tested against a real `PoolManager` with 13 hook tests and 6 deploy-script tests. No third party has reviewed it. Read "where it does not help" above before putting money behind it.

Not affiliated with Uniswap Labs.

## FAQ

### What does TenureWeightedFees do?

It adds a second payment alongside the normal Uniswap fee. Each swap sends `skimBps` of its unspecified currency into a pot held by the hook. The pot is shared by position, weighted by `liquidity x tier multiplier / 10000`, and the multiplier steps up as the position stays. Providers who stay longer earn a larger share of every later swap's skim.

### Does it tax liquidity providers or traders more than a normal pool?

Traders pay the skim on each swap, up to a 10% ceiling set at deployment (the example uses 0.2%), on top of the pool's fee. Providers are not charged to arrive. If no position holds any shares when a swap happens, no skim is taken at all.

### How is tenure measured, and what resets it?

From the block timestamp when a position was first opened. Adding liquidity to an existing position keeps its tenure. Removing all of its liquidity resets it to zero. A tier is applied when the position is next touched, and `poke(positionKey)` lets anyone touch any position, so a tier upgrade does not wait for the owner.

### Does it stop just-in-time liquidity?

It does not block it or penalise it. A new position starts at the first tier (1.0x), so liquidity that appears for one swap and leaves earns only the unweighted share for the moment it was there, while long-held positions earn up to the top tier's multiplier on every swap.

### Does the hook hold funds?

Yes. The skim is held by the hook as ERC-6909 claims on the `PoolManager` until a provider calls `claim`, which pays both currencies as real tokens. There is no owner, so nobody can sweep it: `handleHookFees` is a no-op.

### Can one deployment serve several pools?

No. It binds the first pool initialized with it, and every other pool reverts `WrongPool`. Deploy one hook per pool.

### Is it audited?

No. Nobody outside this repository has reviewed it. Read the contract, `Where it does not help` above, and the tests in `test/TenureWeightedFeesHook.t.sol` before putting liquidity behind it.

### How do I deploy it and run the tests?

`forge test` runs the suite (19 tests passed with Foundry 1.10.1 on 2026-12-10). To deploy, set `PRIVATE_KEY`, `RPC_URL`, `TIER_HELD_FOR`, `TIER_MULTIPLIER_BPS` and `SKIM_BPS` and run `forge script script/Deploy.s.sol --rpc-url $RPC_URL --broadcast`. The script mines the CREATE2 salt for the `0x1544` address bits.

<!-- three.ws:growth -->
## More from the same author

- [All repositories by nirholas](https://github.com/nirholas/nirholas#readme): the full catalog, grouped by topic
- [three.ws](https://three.ws): the platform for 3D AI agents with Solana wallets, a skill marketplace and x402 payments
- Questions or ideas: [open an issue](https://github.com/nirholas/tenure-weighted-fees/issues) or [start a discussion](https://github.com/nirholas/tenure-weighted-fees/discussions)

<!-- /three.ws:growth -->

<!-- nirholas:watermark -->

---

<p align="center">
  Built by <a href="https://github.com/nirholas"><b>nirholas</b></a> · <a href="https://x.com/nichxbt">@nichxbt</a> · <a href="https://github.com/nirholas">github.com/nirholas</a>
</p>

<!-- /nirholas:watermark -->
