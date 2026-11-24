# Loop: brewmdm-agent-core
tier: guarded
gate: Scripts/check.sh
ci-required: ci-success
guarded-paths: .github/workflows/**, justfile, LOOP.md
landing: pr

Use the platform gates in `AGENTS.md` and CI. Do not tag a documentation-only change.
