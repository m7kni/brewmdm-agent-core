# brewmdm-agent-core

The platform-neutral Swift core both BrewMDM agent products consume as an **immutable tagged
package**. Neither product hosts it; neither product may substitute a local path dependency.

Two library products only: `BrewMDMBuild` and `BrewMDMInventoryCore`. Nothing macOS-specific belongs
here — no signing, no packaging, no notarisation, no launchd, no Keychain, no XPC. If a change needs
any of those, it belongs in the product repo, not here.

## This repo has no board and no task prefix

**Deliberate — Rob's decision 2026-08-21. Do not invent a prefix; a prefix is permanent and appears
in every future commit message.** Work on this repo is tracked as `bma` on the **macos-agent** board.
File nothing here and initialise no Backlog board.

## The lockstep is three deep

```
brewmdm-protocol -> brewmdm-agent-core -> both agent products
```

`docs/dependency-pinning.md` is the frozen contract. **Read it before changing any pin** — it owns
the repin ownership order and the equality lock, and this file deliberately does not restate it.

The one rule worth repeating here because breaking it is silent: each product retains its **direct**
protocol pin for non-core imports, and that pin **must equal** the protocol revision embedded in the
core release it selects. A product selecting core release X plus a different protocol revision
compiles fine and drifts the graph. That equality is the point of the lock (Rob, 2026-08-21, option
A; the re-export migration was option B and is REJECTED — do not re-propose it).

## Traps

- **Count live pin sites before every repin.** Update the manifest, resolved lock,
  compiled-revision selector, policy assertions and negative fixtures, and immutable CI
  checkouts together. The former two-file instruction missed required checked-in pins;
  the package-policy gate rejects that partial repin. Keep `let protocolRevision` as the
  manifest authority and interpolate the compiled define; never retype its SHA there.
  Preserve canonical `protocol` identity in the resolved lock. Run both policy fixture
  suites as well as the full gate.
- **The protocol dependency URL is `https://github.com/brewmdm/protocol.git` — the pre-rename org
  path.** It resolves via GitHub's owner redirect, so it works and fails silently rather than
  loudly. `macos-agent/Package.swift` carries the identical URL. **Do not "fix" it here alone** —
  a SwiftPM URL change alters resolved package identity, so it is a coordinated change
  across both manifests and both `Package.resolved` files, or it is nothing.
- **`BREWMDM_BUILD_VARIANT` must be `test` or `production`**; the manifest `fatalError`s otherwise,
  which surfaces as a manifest-parse failure rather than a readable message.
- **Tags are the release surface and there are no GitHub Releases.** Never tag a seed or document-only
  commit.
- **CI is `.github/workflows/ci.yml`.** macos-agent's CI additionally checks this repo out and asserts
  the full 40-char SHA, never the movable tag.
- **`.gitignore` does not cover `codex/` or `docs/superpowers/`.** The codex-sync hook mirrors `codex/` and
  `docs/superpowers/` only when they are gitignored, and warns rather than syncing when they are
  not. Add them before either directory appears.

## Gate

`Scripts/check.sh`. The package-policy and build-variant-consistency scripts each ship their own
`.test.sh`; run those too when changing what they assert, or a weakened policy passes itself.
