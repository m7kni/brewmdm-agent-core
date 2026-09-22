#!/bin/sh
set -eu

# `fail` always ends stderr with the exact, stable marker line below --
# Scripts/check-package-policy.test.sh's `expect_failure` helper asserts on
# that literal last line across a dozen deliberately-broken fixtures, so it
# must never change. The optional $1 is an additional diagnostic line
# printed *before* the marker, naming which specific assertion tripped and
# what it expected -- without it, every rejection reads identically as
# "immutable protocol dependency policy failed" with no way to tell which of
# the checks below actually fired, on this machine or any other.
fail() {
  reason=${1:-}
  if [ -n "$reason" ]; then
    echo "check-package-policy: $reason" >&2
  fi
  echo 'immutable protocol dependency policy failed' >&2
  exit 1
}

test "$#" -eq 2 || fail "expected exactly 2 arguments (manifest, resolved), got $#"
manifest=$1
resolved=$2
test -f "$manifest" || fail "manifest not found: $manifest"
test -f "$resolved" || fail "resolved file not found: $resolved"
command -v python3 >/dev/null 2>&1 || fail 'python3 is required to validate Package.resolved'

revision='6155a6dd3406dcb3832d2cc98d22af4968bdf074'
url='https://github.com/brewmdm/protocol.git'

count=$(grep -Fxc '        .macOS("27.0"),' "$manifest" || true)
test "$count" -eq 1 || fail "expected exactly one '.macOS(\"27.0\")' platform floor in $manifest, found $count"

count=$(grep -Fxc "let protocolRevision = \"$revision\"" "$manifest" || true)
test "$count" -eq 1 || fail "expected exactly one line 'let protocolRevision = \"$revision\"' in $manifest, found $count"

count=$(grep -Fc "url: \"$url\"" "$manifest" || true)
test "$count" -eq 1 || fail "expected exactly one occurrence of 'url: \"$url\"' in $manifest, found $count"

count=$(grep -Fc 'revision: protocolRevision' "$manifest" || true)
test "$count" -eq 1 || fail "expected exactly one occurrence of 'revision: protocolRevision' in $manifest, found $count"

# The compiled-revision define must be DERIVED from protocolRevision, never
# retyped. The define and the `#if`/literal pair in
# Sources/BrewMDMBuild/BrewMDMAgentBuild.swift already protect each other --
# a mismatch trips that file's `#else #error`. Nothing tied either of them
# back to the dependency pin, so repinning protocolRevision alone used to
# build clean while compiledProtocolRevision still reported the OLD SHA.
# Interpolating closes the chain: pin -> define -> compiled constant.
count=$(grep -Fc '.define("BREWMDM_PROTOCOL_REVISION_\(protocolRevision)")' "$manifest" || true)
test "$count" -eq 1 || fail "expected exactly one interpolated '.define(\"BREWMDM_PROTOCOL_REVISION_\\(protocolRevision)\")' in $manifest, found $count"

if grep -Eq 'BREWMDM_PROTOCOL_REVISION_[0-9a-f]{40}' "$manifest"; then
  fail "found a hard-coded protocol revision in a BREWMDM_PROTOCOL_REVISION_ define in $manifest; it must interpolate \\(protocolRevision) so a repin cannot silently leave it behind"
fi

count=$(grep -Fc '.product(name: "BrewMDMProtocol", package: "protocol")' "$manifest" || true)
test "$count" -eq 3 || fail "expected exactly 3 occurrences of '.product(name: \"BrewMDMProtocol\", package: \"protocol\")' in $manifest, found $count"

count=$(grep -Fc '.package(' "$manifest" || true)
test "$count" -eq 1 || fail "expected exactly one '.package(' declaration in $manifest, found $count"

if grep -Eq 'branch:|from:|exact:|\.upToNext|\.range' "$manifest"; then
  fail "found a mutable version selector (branch:/from:/exact:/.upToNext.../.range...) in $manifest; the protocol dependency must be pinned by revision: only"
fi

python3 - "$resolved" "$url" "$revision" <<'PY' || fail 'Package.resolved protocol pin is not exact and immutable'
import json
import sys

path, expected_url, expected_revision = sys.argv[1:]
try:
    with open(path, encoding="utf-8") as handle:
        document = json.load(handle)
except (OSError, UnicodeError, json.JSONDecodeError):
    raise SystemExit(1)

pins = document.get("pins")
if not isinstance(pins, list):
    raise SystemExit(1)
matches = [pin for pin in pins if pin.get("identity") == "protocol"]
if len(matches) != 1:
    raise SystemExit(1)
pin = matches[0]
if pin.get("kind") != "remoteSourceControl":
    raise SystemExit(1)
if pin.get("location") != expected_url:
    raise SystemExit(1)
if pin.get("state") != {"revision": expected_revision}:
    raise SystemExit(1)
PY

echo 'immutable protocol dependency policy passed'
