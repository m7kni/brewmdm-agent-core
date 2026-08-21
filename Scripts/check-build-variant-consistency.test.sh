#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
checker="$repo_root/Scripts/check-build-variant-consistency.sh"
temporary_root=$(mktemp -d "${TMPDIR:-/tmp}/brewmdm-build-variant.XXXXXX")
case "$temporary_root" in
  "${TMPDIR:-/tmp}"/brewmdm-build-variant.*) ;;
  *) echo 'unexpected temporary path' >&2; exit 1 ;;
esac
trap 'rm -rf -- "$temporary_root"' EXIT HUP INT TERM

# Every mutation must actually change bytes. A rejection earned by a no-op edit
# proves nothing about the policy, and this repository has been bitten by a
# check that looked strict and asserted nothing.
mutate() {
  name=$1
  shift
  cp "$repo_root/Package.swift" "$temporary_root/Package.swift"
  perl -0pi -e "$1" "$temporary_root/Package.swift"
  if cmp -s "$repo_root/Package.swift" "$temporary_root/Package.swift"; then
    echo "mutation $name changed nothing" >&2
    exit 1
  fi
}

expect_failure() {
  name=$1
  shift
  if "$checker" "$@" >"$temporary_root/$name.stdout" 2>"$temporary_root/$name.stderr"; then
    echo "policy unexpectedly accepted $name" >&2
    exit 1
  fi
  grep -q '^build variant consistency policy failed: ' "$temporary_root/$name.stderr" \
    || { echo "policy failed $name for the wrong reason" >&2; exit 1; }
}

"$checker" "$repo_root/Package.swift" >/dev/null

# The shared build target contains the compile-time branch. Losing its settings
# silently selects the #else branch, so the manifest policy must reject it.
mutate build-loses-settings 's/(name: "BrewMDMBuild",(?s:.*?))            swiftSettings: variantSwiftSettings\n/$1/'
expect_failure build-loses-settings "$temporary_root/Package.swift"

mutate build-target-renamed 's/(\.target\(\n            name: )"BrewMDMBuild"/$1"BrewMDMBuildRenamed"/'
expect_failure build-target-renamed "$temporary_root/Package.swift"

expect_failure missing-manifest "$temporary_root/absent-manifest.swift"

echo 'build variant consistency policy tests passed'
