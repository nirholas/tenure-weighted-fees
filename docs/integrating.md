# Integrating TenureWeightedFees

## From Solidity

```solidity
import {TenureWeightedFeesHook} from "tenure-weighted-fees/src/hooks/TenureWeightedFeesHook.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";

// The tier schedule and skim are constructor arguments. See script/Deploy.s.sol for how the salt is mined.
TenureWeightedFeesHook.Tier[] memory tiers = new TenureWeightedFeesHook.Tier[](3);
tiers[0] = TenureWeightedFeesHook.Tier({heldFor: 0, multiplierBps: 10_000});
tiers[1] = TenureWeightedFeesHook.Tier({heldFor: 7 days, multiplierBps: 15_000});
tiers[2] = TenureWeightedFeesHook.Tier({heldFor: 30 days, multiplierBps: 20_000});
TenureWeightedFeesHook hook = new TenureWeightedFeesHook{salt: salt}(poolManager, tiers, 2_000);

PoolKey memory key = PoolKey({
    currency0: currencyA,          // must sort below currency1
    currency1: currencyB,
    fee: 3000,
    tickSpacing: 60,
    hooks: IHooks(address(hook))
});

poolManager.initialize(key, startingSqrtPriceX96);   // binds the hook to this pool; any other pool reverts WrongPool

// For a position opened by `owner` (the address that calls modifyLiquidity on the PoolManager):
bytes32 id = hook.positionKey(owner, tickLower, tickUpper, positionSalt);
hook.pending(id);                                    // claimable now, per currency
hook.poke(id);                                       // anyone may apply the position's current tenure tier
hook.claim(tickLower, tickUpper, positionSalt, to);  // must be called by `owner`
```

## From TypeScript

`@hookforge/sdk` is not published to npm. Build it from a clone of [HookForge](https://github.com/nirholas/hookforge) (`npm run build -w @hookforge/registry -w @hookforge/sdk`).

```ts
import {getHook, hookAddress, poolKeyFor, poolId} from "@hookforge/sdk";

const hook = getHook("tenure-weighted-fees");
const address = hookAddress("tenure-weighted-fees", 8453);              // Base
const key = poolKeyFor({
  hook: address,
  currencyA: USDC,
  currencyB: WETH,
  tickSpacing: 60,
});
console.log(poolId(key));
```

## Identifying the hook from an address

Any caller holding only a hook address can find out what it is, without a registry:

```solidity
IHookMetadata(hookAddress).hookName();   // "TenureWeightedFees"
IHookMetadata(hookAddress).specURI();    // points at hook.json
```

The permission bits are in the address itself, so a caller can also decode what the hook participates in with no call at all:

```ts
import {permissionsOf} from "@hookforge/sdk";
permissionsOf(address);
```

## Things that will bite you

- **Deterministic addresses are not deployments.** An address published before a deploy is where the hook *will* be. There is no code at it until the deploy runs.

More at https://tenure-weighted-fees.pages.dev.
