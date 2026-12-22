#!/usr/bin/env bash
# Agents pin this package by commit, so every push to main must finish its own CI run. Only a
# newer head of the same pull request may cancel a run.
set -euo pipefail

workflow="${1:-$(dirname "$0")/../.github/workflows/ci.yml}"

actual="$(awk '/^concurrency:$/ { inside = 1; next } inside && /^[^[:space:]]/ { exit } inside && NF' "$workflow")"
expected="$(cat <<'YAML'
  group: ci-${{ github.event_name }}-${{ github.event_name == 'pull_request' && github.event.pull_request.number || github.run_id }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}
YAML
)"

if [[ "$actual" != "$expected" ]]; then
    echo 'ci.yml concurrency would let one main push cancel or replace another' >&2
    printf '%s\n' "$actual" >&2
    exit 1
fi
echo 'ci.yml concurrency: main pushes finish; superseded pull request runs cancel'
