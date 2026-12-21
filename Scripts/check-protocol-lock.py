"""Check the immutable protocol and SwiftCrypto pins in Package.resolved."""

import json
import sys

LOCK_READ_ERRORS = (OSError, UnicodeError, json.JSONDecodeError)


def require_pin(pins: list, identity: str, location: str, state: dict[str, str]) -> None:
    matches = [pin for pin in pins if pin.get("identity") == identity]
    if len(matches) != 1:
        raise SystemExit(1)
    pin = matches[0]
    if pin.get("kind") != "remoteSourceControl":
        raise SystemExit(1)
    if pin.get("location") != location:
        raise SystemExit(1)
    if pin.get("state") != state:
        raise SystemExit(1)


def main() -> None:
    path, expected_url, expected_revision = sys.argv[1:]
    try:
        with open(path, encoding="utf-8") as handle:
            document = json.load(handle)
    except LOCK_READ_ERRORS:
        raise SystemExit(1)

    pins = document.get("pins")
    if not isinstance(pins, list):
        raise SystemExit(1)
    require_pin(pins, "brewmdm-protocol", expected_url, {"revision": expected_revision})
    require_pin(
        pins,
        "swift-crypto",
        "https://github.com/apple/swift-crypto.git",
        {"revision": "df01f95c89b1e93435419ed15ffd51c9d98293db", "version": "5.4.0"},
    )


if __name__ == "__main__":
    main()
