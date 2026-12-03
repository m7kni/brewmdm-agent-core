#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$repo_root"
if [ -z "${CI:-}" ]; then
    python3 .github/privacy/sweep
    just check
else
    # CI runs the locked Python checks in the separate policy job.
    Scripts/check-package-policy.test.sh
    Scripts/check-build-variant-consistency.test.sh
fi
Scripts/build-linux-neutral.sh
if [ -n "${BREWMDM_SWIFTPM_CONFIG_PATH:-}" ] && [ -n "${BREWMDM_SWIFTPM_SCRATCH_PATH:-}" ]; then
    swift test --config-path "$BREWMDM_SWIFTPM_CONFIG_PATH" --scratch-path "$BREWMDM_SWIFTPM_SCRATCH_PATH" --no-parallel
    swift build --config-path "$BREWMDM_SWIFTPM_CONFIG_PATH" --scratch-path "$BREWMDM_SWIFTPM_SCRATCH_PATH" -c release
elif [ -n "${BREWMDM_SWIFTPM_CONFIG_PATH:-}" ]; then
    swift test --config-path "$BREWMDM_SWIFTPM_CONFIG_PATH" --no-parallel
    swift build --config-path "$BREWMDM_SWIFTPM_CONFIG_PATH" -c release
elif [ -n "${BREWMDM_SWIFTPM_SCRATCH_PATH:-}" ]; then
    swift test --scratch-path "$BREWMDM_SWIFTPM_SCRATCH_PATH" --no-parallel
    swift build --scratch-path "$BREWMDM_SWIFTPM_SCRATCH_PATH" -c release
else
    swift test --no-parallel
    swift build -c release
fi
git diff --check

echo 'agent-core gate passed'
