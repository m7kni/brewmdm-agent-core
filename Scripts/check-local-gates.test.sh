#!/usr/bin/env bash
# The local guardrails: the pre-push hook, `just setup`, and the privacy sweep in `just check`.
set -euo pipefail

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
fail() {
    echo "check-local-gates: $*" >&2
    exit 1
}

# `just check` sweeps, and the full gate leaves the sweep to it, so each local run sweeps once.
recipes=$(cd "$root" && just --dry-run check 2>&1)
[ "$(grep -c '^python3 \.github/privacy/sweep$' <<<"$recipes")" = 1 ] || fail 'just check must run the privacy sweep once'
if grep -q 'privacy/sweep' "$root/Scripts/check.sh"; then fail 'Scripts/check.sh must leave the privacy sweep to just check'; fi

# shellcheck disable=SC2046 # one variable name per word
unset $(git rev-parse --local-env-vars)
repo="$scratch/repo"
mkdir -p "$repo/.githooks" "$scratch/bin"
git init -q "$repo"
cp "$root/justfile" "$repo/justfile"
printf '#!/bin/sh\nexit 0\n' >"$scratch/bin/uv"
chmod +x "$scratch/bin/uv"
(cd "$repo" && PATH="$scratch/bin:$PATH" just setup >/dev/null 2>&1) || fail 'just setup failed'
[ "$(git -C "$repo" config core.hooksPath)" = .githooks ] || fail 'just setup must install .githooks'

[ -x "$root/.githooks/pre-push" ] || fail '.githooks/pre-push must be tracked and executable'
cp "$root/.githooks/pre-push" "$repo/.githooks/pre-push"
cat >"$scratch/bin/just" <<'EOS'
#!/bin/sh
echo "$1 GIT_DIR=${GIT_DIR:-unset}" >>"$CALLS"
[ "$1" != "${FAILING:-}" ]
EOS
chmod +x "$scratch/bin/just"
# Git exports GIT_DIR to a hook run from a linked worktree.
push() {
    : >"$scratch/calls"
    (cd "$repo" && PATH="$scratch/bin:$PATH" CALLS="$scratch/calls" GIT_DIR="$repo/.git" FAILING="${1:-}" .githooks/pre-push >/dev/null 2>&1)
}
push || fail 'the hook must pass when both checks pass'
[ "$(cat "$scratch/calls")" = 'privacy GIT_DIR=unset
check-fast GIT_DIR=unset' ] || fail "the hook ran: $(cat "$scratch/calls")"
if push privacy; then fail 'a privacy finding must block the push'; fi
[ "$(grep -c . "$scratch/calls")" = 1 ] || fail 'the hook must stop at a privacy finding'
if push check-fast; then fail 'a failed check must block the push'; fi

echo 'local gate checks passed'
