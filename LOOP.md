# Loop: brewmdm-agent-core
tier: guarded
gate: Scripts/check.sh
ci-required: ci-success
guarded-paths: .github/workflows/**, justfile, LOOP.md
landing: pr

Use the platform gates in `AGENTS.md` and CI. Do not tag a documentation-only change.

In a loop run, this overrides `AGENTS.md`'s local `just check` / `Scripts/check.sh` instructions:
before pushing, changed-file formatting and light lint only (`git diff --check`, `ruff format`/
`ruff check` on changed Python files, `actionlint` on changed workflows) may run locally; no tests,
no compiles, no `ty` typecheck, no full-repo lint, no Darwin or Docker Swift gates, and no
local-load or concurrency caps (the full Python, policy and Swift gates run in hosted CI
`ci-success`). Open ready pull requests
without waiting in draft for red proofs (run any red proof in parallel), do not wait for `main`'s
merge run between landings (check `main` and stop landing only if `main` goes red), and do not
re-sync branches on unrelated `main` moves (re-sync only for conflicts, overlapping files or
protocol repins).
