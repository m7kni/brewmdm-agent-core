"""Recognize pull requests that change only the package's prose documents."""

import os
import re
import subprocess

PROSE = {b"docs/architecture.md", b"docs/dependency-pinning.md", b"docs/index.md"}
COMMIT = re.compile(r"[0-9a-f]{40}")
REGULAR_CHANGE = re.compile(rb":(?:000000|100644) (?:000000|100644) [0-9a-f]+ [0-9a-f]+ [ADM]")
CLASSIFICATION_ERRORS = (OSError, subprocess.CalledProcessError, UnicodeError)


def git(*args: str) -> bytes:
    return subprocess.check_output(["git", *args], stderr=subprocess.DEVNULL)


def prose_only(base: str, head: str) -> bool:
    if not COMMIT.fullmatch(base) or not COMMIT.fullmatch(head):
        return False
    if git("rev-parse", "--is-shallow-repository").strip() != b"false":
        return False

    merge_base = git("merge-base", "--all", base, head).decode("ascii").strip()
    if not COMMIT.fullmatch(merge_base):
        return False

    changes = git(
        "diff",
        "--raw",
        "-z",
        "--no-renames",
        "--no-ext-diff",
        "--no-textconv",
        "--no-relative",
        "--ignore-submodules=none",
        merge_base,
        head,
        "--",
    ).split(b"\0")
    if len(changes) < 3 or changes.pop() or len(changes) % 2:
        return False
    return all(
        path in PROSE and REGULAR_CHANGE.fullmatch(record)
        for record, path in zip(changes[::2], changes[1::2])
    )


def classify(base: str, head: str) -> bool:
    try:
        return prose_only(base, head)
    except CLASSIFICATION_ERRORS:
        return False


def main() -> None:
    docs_only = classify(os.getenv("BASE_SHA", ""), os.getenv("HEAD_SHA", ""))

    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
        print(f"docs-only={'true' if docs_only else 'false'}", file=output)

    if docs_only:
        print("The complete pull request diff changes only approved prose documents.")
    else:
        print("Darwin and Linux Swift gates are required for this pull request.")


if __name__ == "__main__":
    main()
