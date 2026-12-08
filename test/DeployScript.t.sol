// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.26;

import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";

import {TenureWeightedFeesHook} from "src/hooks/TenureWeightedFeesHook.sol";
import {DeployTenureWeightedFees} from "script/Deploy.s.sol";
import {ForgeTest} from "./utils/ForgeTest.sol";

/// @notice The deploy script takes the pool's tier schedule and skim from the environment, because both are
/// constructor arguments that cannot change after deployment. These tests pin how that input is read and that a
/// schedule it reads is one the hook's constructor accepts.
/// @dev Process environment variables are shared by every test Foundry runs in parallel, so exactly one test touches
/// the environment and the rest exercise the pure functions the script builds on.
contract DeployScriptTest is ForgeTest {
    uint160 internal constant FLAGS = uint160(
        Hooks.AFTER_INITIALIZE_FLAG | Hooks.AFTER_ADD_LIQUIDITY_FLAG | Hooks.AFTER_REMOVE_LIQUIDITY_FLAG
            | Hooks.AFTER_SWAP_FLAG | Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG
    );

    DeployTenureWeightedFees internal script;

    function setUp() public {
        setUpForge();
        script = new DeployTenureWeightedFees();
    }

    function _list(uint256 a, uint256 b, uint256 c) private pure returns (uint256[] memory list) {
        list = new uint256[](3);
        list[0] = a;
        list[1] = b;
        list[2] = c;
    }

    function _one(uint256 a) private pure returns (uint256[] memory list) {
        list = new uint256[](1);
        list[0] = a;
    }

    function test_readsTheScheduleAndSkimFromTheEnvironment() public {
        vm.setEnv("TIER_HELD_FOR", "0,604800,2592000");
        vm.setEnv("TIER_MULTIPLIER_BPS", "10000,15000,20000");
        vm.setEnv("SKIM_BPS", "2000");

        TenureWeightedFeesHook.Tier[] memory tiers = script.tiersFromEnv();
        assertEq(tiers.length, 3);
        assertEq(tiers[0].heldFor, 0);
        assertEq(tiers[0].multiplierBps, 10_000);
        assertEq(tiers[1].heldFor, 7 days);
        assertEq(tiers[1].multiplierBps, 15_000);
        assertEq(tiers[2].heldFor, 30 days);
        assertEq(tiers[2].multiplierBps, 20_000);
        assertEq(script.skimFromEnv(), 2_000);
    }

    function test_aBuiltScheduleIsAcceptedByTheHookConstructor() public {
        TenureWeightedFeesHook.Tier[] memory tiers =
            script.buildTiers(_list(0, 7 days, 30 days), _list(10_000, 15_000, 20_000));
        TenureWeightedFeesHook hook = TenureWeightedFeesHook(
            deployHookTo(
                "src/hooks/TenureWeightedFeesHook.sol:TenureWeightedFeesHook",
                FLAGS,
                abi.encode(address(manager), tiers, script.checkedSkim(2_000))
            )
        );
        assertEq(hook.tiers().length, 3);
        assertEq(hook.skimBps(), 2_000);
    }

    function test_revertsWhenTheListsDiffer() public {
        vm.expectRevert(abi.encodeWithSelector(DeployTenureWeightedFees.TierListsDiffer.selector, 3, 1));
        script.buildTiers(_list(0, 7 days, 30 days), _one(10_000));
    }

    function test_revertsWhenAThresholdOverflowsItsField() public {
        uint256 tooBig = uint256(type(uint64).max) + 1;
        vm.expectRevert(
            abi.encodeWithSelector(DeployTenureWeightedFees.TierValueTooLarge.selector, "TIER_HELD_FOR", tooBig)
        );
        script.buildTiers(_one(tooBig), _one(10_000));
    }

    function test_revertsWhenAMultiplierOverflowsItsField() public {
        uint256 tooBig = uint256(type(uint32).max) + 1;
        vm.expectRevert(
            abi.encodeWithSelector(DeployTenureWeightedFees.TierValueTooLarge.selector, "TIER_MULTIPLIER_BPS", tooBig)
        );
        script.buildTiers(_one(0), _one(tooBig));
    }

    function test_revertsWhenTheSkimOverflowsItsField() public {
        uint256 tooBig = uint256(type(uint24).max) + 1;
        vm.expectRevert(abi.encodeWithSelector(DeployTenureWeightedFees.SkimValueTooLarge.selector, tooBig));
        script.checkedSkim(tooBig);
    }
}
