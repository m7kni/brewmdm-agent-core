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

## Cursor Cloud specific instructions

The shared Linux image includes the tools for these offline checks. The two library products need
no startup service or preview.

```sh
actionlint .github/workflows/*.yml &&
  Scripts/check-package-policy.test.sh &&
  Scripts/check-build-variant-consistency.test.sh &&
  git diff --check
```

Run `BREWMDM_BUILD_VARIANT=production Scripts/check.sh` in an authorized environment with Swift
6.4 and the exact private protocol revision from `Package.resolved` available through the immutable
SwiftPM Git mirror used in CI. The Cursor environment prepares the offline policy and workflow
checks. Hosted CI runs the Linux Swift build and tests and the Darwin gate on its Apple Silicon pool.
