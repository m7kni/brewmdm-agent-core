check: fmt-check lint typecheck test
    git diff --check

fmt:
    uv run --locked ruff format .

fmt-check:
    uv run --locked ruff format --check .

lint:
    uv run --locked ruff check .

typecheck:
    uv run --locked ty check

test:
    Scripts/check-package-policy.test.sh
    Scripts/check-build-variant-consistency.test.sh

# Sweep the lines this branch adds for identifiers that must not be published.
[group('check')]
privacy:
    python3 .github/privacy/sweep
