# brewmdm-agent-core

The platform-neutral Swift core both BrewMDM agent products consume as an **immutable tagged
package**. Neither product hosts it; neither product may substitute a local path dependency.

Two library products only: `BrewMDMBuild` and `BrewMDMInventoryCore`. Nothing macOS-specific belongs
here — no signing, no packaging, no notarisation, no launchd, no Keychain, no XPC. If a change needs
any of those, it belongs in the product repo, not here.

## This repo has no board and no task prefix

**Deliberate — Rob's decision 2026-08-21. Do not invent a prefix; a prefix is permanent and appears
in every future commit message.** Work on this repo is tracked as `bma` on the **macos-agent** board,
principally BMA-0031. File nothing here and initialise no Backlog board.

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

- **A repin touches exactly two files: `Package.swift` and `Scripts/check-package-policy.sh`.**
  `let protocolRevision` is the single source of truth in the manifest — the compiled-revision
  define interpolates it (`BREWMDM_PROTOCOL_REVISION_\(protocolRevision)`), and
  `Sources/BrewMDMBuild/BrewMDMAgentBuild.swift`'s `#else #error` rejects a literal that drifts from
  it. **Never retype the SHA into the define**; `check-package-policy.sh` fails the build if you do,
  and three negative fixtures in its `.test.sh` hold that guard honest. The policy script hardcodes
  the expected revision deliberately, so it is the second file a repin must update — and the one
  that makes forgetting the first impossible.
- **The protocol dependency URL is `https://github.com/brewmdm/protocol.git` — the pre-rename org
  path.** It resolves via GitHub's owner redirect, so it works and fails silently rather than
  loudly. `macos-agent/Package.swift` carries the identical URL. **Do not "fix" it here alone** —
  a SwiftPM URL change alters resolved package identity, so it is a coordinated BMA-0031 change
  across both manifests and both `Package.resolved` files, or it is nothing.
- **`BREWMDM_BUILD_VARIANT` must be `test` or `production`**; the manifest `fatalError`s otherwise,
  which surfaces as a manifest-parse failure rather than a readable message.
- **Tags are the release surface and there are no GitHub Releases.** `v0.1.0` is a git tag on the
  extraction commit. Never tag a seed or document-only commit.
- **CI does not exist in this repo yet.** It is scoped to BMA-0031 and is parked with it. This repo
  is currently validated only as a checked-out dependency of macos-agent's CI, which asserts the
  full 40-char SHA and never the movable tag. Absence of `.github/` here is expected, not an
  oversight to correct.
- **`.gitignore` covers only `.build/` and `.swiftpm/`.** The codex-sync hook mirrors `codex/` and
  `docs/superpowers/` only when they are gitignored, and warns rather than syncing when they are
  not. Add them before either directory appears.

## Gate

`Scripts/check.sh`. The package-policy and build-variant-consistency scripts each ship their own
`.test.sh`; run those too when changing what they assert, or a weakened policy passes itself.
