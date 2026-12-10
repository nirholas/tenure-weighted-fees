# AGENTS.md

Operating notes for AI coding agents (Claude Code, Codex, Cursor, Copilot and others) working in this repository. Everything here is derived from the files actually in the tree, so trust it over guesses, and update it when the facts change.

## What this repository is

A Uniswap v4 hook (Solidity, Foundry) that skims a slice of each swap into a pot shared by liquidity weighted by how long each position has stayed. Unaudited.

- Homepage: https://tenure-weighted-fees.pages.dev
- Source: https://github.com/nirholas/tenure-weighted-fees
- Primary language: Solidity
- License: Apache License 2.0 (see the LICENSE file)

## Repository layout

- `src/hooks/TenureWeightedFeesHook.sol`: the hook. `src/base/`: `ForgeMetadata` (IHookMetadata) and `ForgePayout` (pays claims as real tokens).
- `test/`: `TenureWeightedFeesHook.t.sol` (13 tests), `DeployScript.t.sol` (6 tests), `utils/ForgeTest.sol`.
- `script/Deploy.s.sol`: mines the CREATE2 salt and deploys. Reads `TIER_HELD_FOR`, `TIER_MULTIPLIER_BPS`, `SKIM_BPS`, `PRIVATE_KEY` from the environment (see `.env.example`).
- `web/`: the site source. `node web/build.mjs` writes `web/dist` (index, sitemap, robots, llms.txt, security.txt, `_headers`).
- `docs/`: deploying and integrating notes. `hook.json`: the manifest `specURI()` points at.
- `lib/`: git submodules (forge-std, v4-core, v4-periphery, openzeppelin-contracts, solmate, uniswap-hooks, prb-math). Clone with `--recurse-submodules`.

## Setup

```bash
git clone --recurse-submodules https://github.com/nirholas/tenure-weighted-fees
cd tenure-weighted-fees
```

No npm install is needed. Foundry is required for the contracts; Node is only used for `node web/build.mjs`.

## Commands

| Task | Command |
|---|---|
| build contracts | `forge build` |
| test (19 tests) | `forge test` |
| build the site | `node web/build.mjs` |

Run `forge test` before you consider a change finished. If a command fails on code you did not touch, say so in your report instead of silently skipping it.

## Hook rules

- The hook's callbacks are fixed by the low 14 bits of its address (mask `0x1544`). Changing `getHookPermissions()` changes the salt that must be mined.
- The tier schedule and `skimBps` are constructor arguments. The hook serves one pool (`WrongPool` otherwise).
- It is unaudited. The hook holds the pot as ERC-6909 claims until providers claim, so do not describe it as holding no funds.

## Conventions

- `.env` files are gitignored; never commit credentials, and read configuration from environment variables.
- Commit messages follow Conventional Commits (`type(scope): summary`), matching the existing history.
- Read the surrounding code before adding to it, and match its naming, file organisation and error-handling style.
- Keep `README.md` accurate: if a change alters behaviour, commands or configuration, update the docs in the same commit.
- Do not leave TODO comments, stub functions, placeholder data or commented-out code behind. Finish what you start or leave it out.
- Small, focused commits with a subject line that describes the change, not the act of committing.

## Where to raise things

- Bugs and feature requests: https://github.com/nirholas/tenure-weighted-fees/issues
- Questions and ideas: https://github.com/nirholas/tenure-weighted-fees/discussions
- Security issues: report privately at https://github.com/nirholas/tenure-weighted-fees/security/advisories/new, never in a public issue.
