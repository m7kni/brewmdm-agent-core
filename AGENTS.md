# brewmdm-agent-core

The platform-neutral Swift core both BrewMDM agent products consume as an **immutable tagged
package**. No product hosts it or may substitute a local path dependency.

Six library products only: `BrewMDMBuild`, `BrewMDMDeviceProof`, `BrewMDMDeviceReporting`,
`BrewMDMEnrollmentCore`, `BrewMDMInventoryCore` and `BrewMDMJSONPreflight`.
Nothing macOS-specific belongs here: no code signing, packaging, notarisation, launchd,
Keychain or XPC; such changes belong in the product repo. Device keys stay there too: the product passes in a
signer, an HTTP transport and a platform check, and this package never learns where the key is kept.
`DeviceHTTPTransport` holds only the routes that every agent uses; a route that one product needs stays in that product.

**No board and no task prefix, deliberately.** Do not invent a prefix or initialise a board. Work
here is tracked as `bma` on the macos-agent board.

**Never name a competing product** in code, comments, commits, docs, tests, fixtures, tasks or UI prose.

## Pins

The lockstep is `brewmdm-protocol -> brewmdm-agent-core -> both agent products`.
**Read `docs/dependency-pinning.md` before changing any pin**; it owns the order and the equality
lock. Each product's direct protocol pin must equal the protocol revision embedded in the core
release it selects; a mismatch compiles fine and drifts silently. Re-exporting protocol through core was rejected; do not re-propose it.

## Traps

- **Count live pin sites before every repin** and update them together: manifest, resolved lock,
  compiled-revision selector, policy assertions and negative fixtures, immutable CI checkouts. Keep
  `let protocolRevision` as the manifest authority and interpolate the compiled define; never retype
  its SHA. Keep canonical `brewmdm-protocol` identity in the resolved lock.
- The protocol dependency URL is the real repository, `https://github.com/m7kni/brewmdm-protocol.git`
  (SwiftPM identity `brewmdm-protocol`). The `github.com/brewmdm` name only redirects and could be
  registered by someone else, so never write it. A core release before this change still declares the old
  URL; an agent that selects such a release maps both origins to its one protocol checkout until it
  repins to a release that carries this URL.
- `BREWMDM_BUILD_VARIANT` must be `test` or `production`; anything else is a manifest-parse failure.
- Tags are the release surface. `release-please.yml` makes them: merging its release pull request tags
  the version and creates a GitHub release. Do not tag by hand, and never edit `CHANGELOG.md` or
  `.release-please-manifest.json`.
- macos-agent CI checks this repo out and asserts the full SHA, never the tag.
- `.gitignore` must cover `codex/` and `docs/superpowers/` before either directory appears.

## Task interface

`Scripts/check.sh` is the full gate, including the Swift checks. `just check`, which it runs
locally, covers the privacy sweep, lint, the locked Python checks and the policy fixture suites.
`just setup` installs a `.githooks/pre-push` hook that runs `just privacy` and then
`just check-fast` (the hosted policy checks, with no Swift build or container); it does not
replace the gate.
When changing what the package-policy or build-variant-consistency scripts assert, run their
`.test.sh` too, or a weakened policy passes itself. Run both policy fixture suites on a repin.

### Python

Use uv `0.13.12` and Python `3.15` for tooling. Run `uv sync --locked`, then `just check`. Use
`just fmt` to reformat Python. The policy scripts still support system Python 3.9 so the Darwin
Swift gate and the standalone checks do not need the Python tooling environment. The standalone
hub privacy sweep keeps its own runtime and is not part of project lint or type checking.

Keep Git calls in the pull request path classifier (`Scripts/classify-pr-paths.py`) as argument
lists that raise on failure. A failed Git command must not be mistaken for a prose-only diff and
skip the Darwin and Linux Swift gates. Do not edit the vended
Ruff base. A waiver names the rule in a `noqa` or `ty: ignore` and gives a reason on the line. Never
apply unsafe fixes wholesale. Do not narrow a catch just to satisfy `BLE001` or `S110`. Preserve the
error behaviour and test the error path. See the [shared Python standard](https://github.com/rknightion/.github/blob/main/docs/python-standard.md).
