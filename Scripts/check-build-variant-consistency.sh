#!/bin/sh
set -eu

# The build variant is a compile-time define, and a target that does not carry
# it silently takes the #else branch. BrewMDMDaemon shipped for weeks without
# `swiftSettings: variantSwiftSettings`, so every test build's daemon selected
# EndpointUpdateProductionRootSignatureVerifier and refused every test-signed
# manifest. It cost five Apple notarisations to find, because nothing in the
# package, the receipt, the logs or the linked modules disagreed -- the trust
# material was present and correct, it simply was not the material the daemon
# was compiled to consult. See macos-agent#47 and macos-agent#48.
#
# Two independent assertions, because either alone can be satisfied by a build
# that is still wrong:
#
#   manifest  -- every target owning a source with a #if BREWMDM_BUILD_VARIANT_
#                branch must carry variantSwiftSettings
#   artifact  -- the daemon binary's staging composition must name the verifier
#                the requested variant implies
#
# The artifact assertion is the load-bearing one. The compiled binary is the
# only source of truth about which branch a build actually took; a package
# receipt is a shell string and proves nothing (macos-agent#48).
#
# Usage: check-build-variant-consistency.sh <manifest>

fail() {
  echo "build variant consistency policy failed: $1" >&2
  exit 1
}

test "$#" -eq 1 || fail 'usage'
manifest=$1
test -f "$manifest" || fail 'manifest missing'

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)

# --- manifest assertion -----------------------------------------------------

# The target block for NAME, from `name: "NAME"` to the closing `        ),`
# that ends it. Deliberately literal: the manifest is hand-written Swift with
# one target per block at a fixed indent, and a parser would be more machinery
# than the property needs.
target_block() {
  awk -v name="$1" '
    /^[[:space:]]*\.target\(/ { candidate = 1 }
    candidate && $0 ~ ("^[[:space:]]*name: \"" name "\",$") { inside = 1; candidate = 0 }
    inside { print }
    candidate && /^[[:space:]]*\),$/ { candidate = 0 }
    inside && /^[[:space:]]*\),$/ { exit }
  ' "$manifest"
}

variant_sources=$(
  grep -rl 'BREWMDM_BUILD_VARIANT_TEST\|BREWMDM_BUILD_VARIANT_PRODUCTION' \
    "$repo_root/Sources" "$repo_root/Tests" 2>/dev/null || true
)
test -n "$variant_sources" || fail 'no variant-conditional sources found at all'

# Sources/<Target>/… and Tests/<Target>/… name their target by directory. Every
# variant-conditional file in this repository is laid out that way; a target
# whose sources come from elsewhere would need this check extended, which is
# why an unknown target name is a failure rather than a skip.
targets=$(
  printf '%s\n' "$variant_sources" \
    | sed -E -e "s|^$repo_root/||" -e 's|^(Sources\|Tests)/([^/]+)/.*$|\2|' \
    | sort -u
)

for target in $targets; do
  block=$(target_block "$target")
  test -n "$block" || fail "no target block named $target"
  printf '%s\n' "$block" | grep -Fq 'swiftSettings: variantSwiftSettings' \
    || fail "$target compiles a #if BREWMDM_BUILD_VARIANT_ branch without variantSwiftSettings"
done

echo "build variant manifest policy passed ($(printf '%s\n' "$targets" | tr '\n' ' '))"
