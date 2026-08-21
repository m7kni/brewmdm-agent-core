#!/bin/sh
set -eu

script_directory=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
target_manifest="$script_directory/linux-neutral-targets.txt"
scratch_path=${LINUX_NEUTRAL_SWIFTPM_SCRATCH:-"${TMPDIR:-/tmp}/brewmdm-linux-neutral-swiftpm"}

test -f "$target_manifest"
mkdir -p "$scratch_path"
target_count=0

while IFS= read -r target || [ -n "$target" ]; do
    case "$target" in
        ''|'#'*) continue ;;
        *[!A-Za-z0-9_]* )
            echo "invalid Linux-neutral SwiftPM target: $target" >&2
            exit 1
            ;;
    esac
    target_count=$((target_count + 1))
    if [ -n "${BREWMDM_SWIFTPM_CONFIG_PATH:-}" ]; then
        swift build --config-path "$BREWMDM_SWIFTPM_CONFIG_PATH" --disable-dependency-cache --scratch-path "$scratch_path" --target "$target"
    else
        swift build --disable-dependency-cache --scratch-path "$scratch_path" --target "$target"
    fi
done < "$target_manifest"

test "$target_count" -gt 0 || {
    echo 'Linux-neutral target manifest contains no targets' >&2
    exit 1
}
