# Review the shared agent core

## What this is

This Swift package supplies build identity and Homebrew inventory projection to the macOS and Linux agents. Consumers select an immutable core release and pin the protocol revision it embeds.

## What must stay true

- Preserve the pin order in `docs/dependency-pinning.md`. The protocol revision in `Package.swift` owns the compiled revision define. Check the manifest, resolved lock, CI checkout and policy fixtures together when a pin moves. Each agent's direct protocol pin must still equal the revision embedded in the core it selects.
- Keep `test` and `production` build identities explicit. The absent setting chooses production. Check that build identity and command-path shim identifiers derive from that variant and that an invalid variant fails manifest parsing.
- Keep the shared targets platform-neutral. Product-specific signing, packaging and service lifecycle belong in the agent repositories.

## Where to look hardest

- In `Sources/BrewMDMInventoryCore/`, follow captured bytes through bounds, UTF-8 and duplicate-member checks, typed decoding, deterministic UTF-8 ordering and protocol validation. The adapter processes existing captures. Check that changing a field still preserves the inventory, catalogue or outdated projection an agent consumes.
- In `Sources/BrewMDMBuild/` and `Scripts/`, check the variant and compiled revision together. Expect the package-policy and variant consistency mutation tests to catch a mismatched pin or unsupported variant.

## What CI already reports

Workflow lint, pin and variant policy, and Swift compilation already have checks. Review cross-platform or consumer behavior beyond what a successful compile proves.

## How changes are verified

`Scripts/check.sh` runs the policy and build-variant mutation suites, builds the declared Linux-neutral targets, runs Swift tests and does a release build. CI tests on Linux and runs the Darwin gate unless the classifier proves the PR changes only allowed prose. The required aggregate is `ci-success`.
