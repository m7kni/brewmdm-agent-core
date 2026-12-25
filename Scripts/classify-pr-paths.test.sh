#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
python=${BREWMDM_POLICY_PYTHON:-python3}
command -v "$python" >/dev/null 2>&1 || {
  echo 'python3 is required to run the pull request path classifier tests' >&2
  exit 1
}

"$python" -I "$repo_root/Scripts/test_classify_pr_paths.py"
