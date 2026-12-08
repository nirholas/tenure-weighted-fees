// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {HookMiner} from "@uniswap/v4-periphery/test/shared/HookMiner.sol";

import {Chains} from "src/libraries/Chains.sol";
import {IHookMetadata} from "src/interfaces/IHookMetadata.sol";
import {TenureWeightedFeesHook} from "src/hooks/TenureWeightedFeesHook.sol";

/**
 * @title DeployTenureWeightedFees
 * @notice Deploys TenureWeightedFees deterministically to any chain with a Uniswap v4 `PoolManager`.
 *
 * @dev A v4 hook only works at an address whose low fourteen bits spell out the callbacks it implements, so the
 * deployment starts by mining a CREATE2 salt. Mining against `Chains.CREATE2_DEPLOYER` makes the result
 * reproducible: anyone can re-run this script and derive the same address without trusting a published one.
 *
 * The address is not the same on every chain, because the hook takes its `PoolManager` as a constructor argument
 * and that changes the init code. What is guaranteed is that the address is a pure function of (source, compiler
 * settings, chain).
 *
 * Usage:
 *
 *   forge script script/Deploy.s.sol --rpc-url $RPC_URL                       # dry run, sends nothing
 *   forge script script/Deploy.s.sol --rpc-url $RPC_URL --broadcast --verify  # for real
 *
 * Salt mining is a view loop that never reaches the chain, but it does consume script gas; some chains need
 * `--gas-limit 30000000000` or it fails with `EvmError: OutOfGas` inside the miner.
 *
 * Requires `TIER_HELD_FOR`, `TIER_MULTIPLIER_BPS` and `SKIM_BPS` in the environment: the pool's tier schedule and
 * swap skim are constructor arguments that cannot change afterwards. For example, the schedule the tests use:
 *
 *   TIER_HELD_FOR=0,604800,2592000 TIER_MULTIPLIER_BPS=10000,15000,20000 SKIM_BPS=2000
 *
 * Also requires `PRIVATE_KEY` in the environment (or `--account` / `--ledger`). Re-running is safe: a hook already
 * deployed at its mined address is reported and skipped rather than redeployed.
 */
contract DeployTenureWeightedFees is Script {
    uint160 internal constant FLAGS = uint160(Hooks.AFTER_INITIALIZE_FLAG | Hooks.AFTER_ADD_LIQUIDITY_FLAG | Hooks.AFTER_REMOVE_LIQUIDITY_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG);

    /// @dev A tier threshold or multiplier in the environment does not fit the hook's `Tier` field.
    error TierValueTooLarge(string name, uint256 value);

    /// @dev `TIER_HELD_FOR` and `TIER_MULTIPLIER_BPS` must list the same number of tiers.
    error TierListsDiffer(uint256 heldForCount, uint256 multiplierCount);

    /// @dev `SKIM_BPS` does not fit the hook's `uint24`.
    error SkimValueTooLarge(uint256 value);

    /// @notice Reads the tier schedule from `TIER_HELD_FOR` (seconds, comma separated) and `TIER_MULTIPLIER_BPS`
    /// (basis points, comma separated), one entry per tier, ascending. The hook's constructor then enforces the
    /// rules: first tier at 0 seconds and 10000 bps, strictly ascending, at most `MAX_TIERS`.
    /// @dev The schedule is part of what the pool is and cannot change after deployment, so it is deliberately
    /// supplied by whoever deploys rather than baked into the script.
    function tiersFromEnv() public view returns (TenureWeightedFeesHook.Tier[] memory) {
        return buildTiers(vm.envUint("TIER_HELD_FOR", ","), vm.envUint("TIER_MULTIPLIER_BPS", ","));
    }

    /// @notice Packs parallel threshold and multiplier lists into the hook's `Tier` array, refusing any value the
    /// narrower struct fields would silently truncate.
    function buildTiers(uint256[] memory heldFor, uint256[] memory multipliers)
        public
        pure
        returns (TenureWeightedFeesHook.Tier[] memory tiers)
    {
        if (heldFor.length != multipliers.length) revert TierListsDiffer(heldFor.length, multipliers.length);

        tiers = new TenureWeightedFeesHook.Tier[](heldFor.length);
        for (uint256 i = 0; i < heldFor.length; i++) {
            if (heldFor[i] > type(uint64).max) revert TierValueTooLarge("TIER_HELD_FOR", heldFor[i]);
            if (multipliers[i] > type(uint32).max) revert TierValueTooLarge("TIER_MULTIPLIER_BPS", multipliers[i]);
            tiers[i] = TenureWeightedFeesHook.Tier({heldFor: uint64(heldFor[i]), multiplierBps: uint32(multipliers[i])});
        }
    }

    /// @notice Reads the swap skim from `SKIM_BPS`, in hundredths of a bip (`100000` is 10%, the hook's ceiling).
    function skimFromEnv() public view returns (uint24) {
        return checkedSkim(vm.envUint("SKIM_BPS"));
    }

    /// @notice Narrows a skim to the hook's `uint24`, refusing a value that would silently truncate.
    function checkedSkim(uint256 value) public pure returns (uint24) {
        if (value > type(uint24).max) revert SkimValueTooLarge(value);
        return uint24(value);
    }

    function run() external {
        IPoolManager manager = Chains.poolManager(block.chainid);
        require(address(manager) != address(0), "no Uniswap v4 PoolManager known for this chain");

        TenureWeightedFeesHook.Tier[] memory tiers = tiersFromEnv();
        uint24 skimBps = skimFromEnv();

        bytes memory creationCode = type(TenureWeightedFeesHook).creationCode;
        bytes memory constructorArgs = abi.encode(manager, tiers, skimBps);

        (address predicted, bytes32 salt) =
            HookMiner.find(Chains.CREATE2_DEPLOYER, FLAGS, creationCode, constructorArgs);

        console2.log("chain          ", block.chainid);
        console2.log("PoolManager    ", address(manager));
        console2.log("TenureWeightedFees ", predicted);

        if (predicted.code.length > 0) {
            console2.log("already deployed; nothing to do");
            return;
        }

        vm.startBroadcast();
        TenureWeightedFeesHook hook = new TenureWeightedFeesHook{salt: salt}(manager, tiers, skimBps);
        vm.stopBroadcast();

        require(address(hook) == predicted, "mined address did not match the deployment");
        // A hook that cannot say what it is defeats the point of the catalogue, so prove it answers before finishing.
        require(
            keccak256(bytes(IHookMetadata(address(hook)).hookName())) == keccak256(bytes("TenureWeightedFees")),
            "deployed hook does not identify itself"
        );

        console2.log("deployed and verified self-description");
    }
}
