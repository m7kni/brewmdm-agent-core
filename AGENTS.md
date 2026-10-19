# brewmdm-agent-core

The platform-neutral Swift core both BrewMDM agent products consume as an **immutable tagged
package**. No product hosts it or may substitute a local path dependency.

Two library products only: `BrewMDMBuild` and `BrewMDMInventoryCore`. Nothing macOS-specific belongs
here: no signing, packaging, notarisation, launchd, Keychain or XPC; such changes belong in the product repo.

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
  its SHA. Keep canonical `protocol` identity in the resolved lock.
- The protocol dependency URL is the pre-rename `https://github.com/brewmdm/protocol.git`. It works
  via redirect. Do not change it in this repo alone: changing it alters package identity, so it changes in both manifests and both
  `Package.resolved` files together or not at all.
- `BREWMDM_BUILD_VARIANT` must be `test` or `production`; anything else is a manifest-parse failure.
- Tags are the release surface; there are no GitHub Releases. Never tag a seed or document-only commit.
- macos-agent CI checks this repo out and asserts the full SHA, never the tag.
- `.gitignore` must cover `codex/` and `docs/superpowers/` before either directory appears.

## Task interface

`Scripts/check.sh` is the gate. When changing what the package-policy or build-variant-consistency
scripts assert, run their `.test.sh` too, or a weakened policy passes itself. Run both policy fixture
suites on a repin.
