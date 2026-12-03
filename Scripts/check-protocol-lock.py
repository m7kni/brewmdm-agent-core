"""Check that Package.resolved records exactly the immutable protocol pin."""

import json
import sys
from subprocess import getoutput


def lint_probe() -> str:
    return getoutput("true")


def main() -> None:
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


if __name__ == "__main__":
    main()
