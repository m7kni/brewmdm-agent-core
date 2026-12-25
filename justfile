set shell := ["bash", "-euo", "pipefail", "-c"]
set positional-arguments

# Use the same read-only checks locally and in the hosted tool images.
swiftlint_image := env('SWIFTLINT_IMAGE', 'ghcr.io/realm/swiftlint:0.65.1@sha256:f47e083201e47a136cda5ae847595bfe00226c444ca226fa74fa5dc648a9b057')
swift_format_image := env('SWIFT_IMAGE', 'docker.io/library/swift:6.4.3-jammy@sha256:a76121ceda0315af40b7c15e71a8447248a318787b0d8b41b212a2812279542f')
swift_lint_paths := 'Sources Tests'
swiftlint_check := 'swiftlint lint --strict --no-cache --config .swiftlint.yml Sources Tests'
swift_format_check := 'swift format lint --strict --recursive --configuration .swift-format Sources Tests'

# Install the pre-push hook and the locked Python tools.
[group('setup')]
setup:
    if git rev-parse --git-dir >/dev/null 2>&1; then git config core.hooksPath .githooks; fi
    uv sync --locked

[group('check')]
check: privacy fmt-check lint typecheck test
    git diff --check

# The fast pre-push tier: the hosted policy checks, with no Swift build or container.
[group('check')]
check-fast: _ci-host

fmt:
    uv run --locked ruff format .

fmt-check:
    uv run --locked ruff format --check .

lint:
    #!/usr/bin/env bash
    set -euo pipefail
    uv run --locked ruff check .
    if command -v swiftlint >/dev/null 2>&1; then
        {{ swiftlint_check }}
    elif command -v docker >/dev/null 2>&1; then
        just _ci-swiftlint
    else
        echo 'just lint requires swiftlint on PATH or Docker' >&2
        exit 1
    fi
    if swift format --version >/dev/null 2>&1; then
        {{ swift_format_check }}
    elif command -v docker >/dev/null 2>&1; then
        just _ci-swift-format
    else
        echo 'just lint requires swift format on PATH or Docker' >&2
        exit 1
    fi

typecheck:
    uv run --locked ty check

test:
    Scripts/check-ci-concurrency.test.sh
    Scripts/check-package-policy.test.sh
    Scripts/check-build-variant-consistency.test.sh
    Scripts/check-local-gates.test.sh
    Scripts/classify-pr-paths.test.sh

# Sweep the lines this branch adds for identifiers that must not be published.
[group('check')]
privacy:
    python3 .github/privacy/sweep

[private]
_ci-host: fmt-check typecheck test
    uv run --locked ruff check .
    git diff --check

# Stream only lint inputs; no runner paths, dependency checkouts or credentials enter the containers.
[private]
_ci-swiftlint:
    @tar -cf - .swiftlint.yml {{ swift_lint_paths }} | docker run --rm -i --network none --user 65534:65534 --cap-drop ALL --security-opt no-new-privileges --entrypoint /bin/sh {{ quote(swiftlint_image) }} -ec 'cd "$(mktemp -d)"; tar --no-same-owner -xf -; swiftlint version; exec /bin/sh -ec "$1"' swift-lint {{ quote(swiftlint_check) }}

[private]
_ci-swift-format:
    @tar -cf - .swift-format {{ swift_lint_paths }} | docker run --rm -i --network none --user 65534:65534 --cap-drop ALL --security-opt no-new-privileges --entrypoint /bin/sh {{ quote(swift_format_image) }} -ec 'cd "$(mktemp -d)"; tar --no-same-owner -xf -; swift --version; exec /bin/sh -ec "$1"' swift-format-lint {{ quote(swift_format_check) }}
