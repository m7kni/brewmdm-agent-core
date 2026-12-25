---
kind: reference
reader: integrator
---

# Shared agent-core dependency pinning

Status: extraction-release contract. This document freezes the dependency
relationship and the rule by which a product selects an immutable core tag. It
does not name the tag a product currently selects; read the product's manifest.

## Settled lockstep

The dependency order is:

```text
brewmdm-protocol -> brewmdm-agent-core -> both product releases
```

The order is also the repin ownership order:

1. The protocol owner lands or identifies the immutable protocol revision.
2. The agent-core owner repins `m7kni/brewmdm-agent-core` to that exact
   protocol revision, validates the core, and publishes an immutable core
   release. That release embeds the protocol revision it was built against.
3. Each consumer selects an immutable core tag and retains its own direct
   protocol pin. The direct pin must equal `protocolRevision` in the selected
   tag's `Package.swift`, not in the core's main branch.

Consumers may move at different times and select different tags. For example,
if macOS moves to a newer core tag, the Linux bootstrap can stay on its
existing tag and matching protocol revision. This is a dependency rule, not a
claim about released Linux agent support.

## First immutable release boundary

The first consumable core tag was `v0.1.1`. It points to a documentation
commit that already includes the extraction and compiled-revision fix in its
history. It is a historical coordinate, not a precedent for cutting a tag
for a documentation-only change.

The selection rule: a product selects an immutable core tag whose embedded
protocol revision equals the product's own direct protocol pin, and never
`v0.1.0`. Compare the tag's embedded revision with the product pin before
selecting it; list the available tags with `git tag -l` in this repository.

**`v0.1.0` is superseded and must not be selected by any product (decided
2026-08-23).** It remains published and immutable at `9b9acf8`; it is not
retagged, moved or deleted. It is superseded because `c495786` fixed a latent
defect in the manifest it froze: the compiled-revision define retyped the
protocol SHA instead of interpolating `protocolRevision`, so repinning the
dependency alone built clean while `compiledProtocolRevision` still reported the
old revision. `v0.1.0` had no landed consumer at the moment it was superseded,
so nothing depended on it and no repin cycle is owed. Selecting it now would
ship the first product repin against a manifest with a known defect and require
an immediate second repin.

The macOS product does not substitute a local path dependency. It selects the
immutable tagged package, retains its direct protocol pin for non-core imports,
and validates that the two revisions are equal.

## Read-only path inventory

This inventory is a dated snapshot of the checkouts when it was last edited.
Recount the counts and rows live before relying on them. “None” and “absent”
mean no such pin or manifest existed then; they are not permission to create one.

### Core pins and package/release manifests

| Repository | Core pin paths currently present | Package and release workflow paths currently present |
| --- | --- | --- |
| `m7kni/brewmdm-agent-core` | `Package.swift`; `Package.resolved`; `.github/workflows/ci.yml`; `Scripts/check-package-policy.sh` (+ its `.test.sh`); `Sources/BrewMDMBuild/BrewMDMAgentBuild.swift` - 15 exact-revision occurrences in 6 files at one earlier repin. Count live, never trust this number. | `Package.swift`, `Package.resolved`, `.github/workflows/ci.yml` and `.github/workflows/release-please.yml`. |
| `m7kni/brewmdm-macos-agent` | `Package.swift` (tag, not revision); `Package.resolved`; `.github/workflows/ci.yml` (three agent-core checkouts, 17 occurrences); `.github/workflows/release-package.yml` (5); `Scripts/check-ci-policy.sh` (+ its `.test.sh`); `Scripts/check-release-workflow-policy.sh` (+ its `.test.sh`). 27 exact-revision occurrences in 7 files at the v0.1.6 repin. Count live, never trust this number. **A manifest-only repin leaves the packaging gate red**: CI resolves the manifest's revision and then finds no checkout at it, and only that job fails. After any repin, grep the previous revision across the whole checkout; the count must be zero before the commit. | `Package.swift`; `Package.resolved`; `.github/workflows/ci.yml`; `.github/workflows/release-package.yml` |
| `m7kni/brewmdm-linux-agent` | `Package.swift` (selects a core tag); `Package.resolved`. | `Package.swift`, `Package.resolved` and `.github/workflows/ci.yml` present; `.github/workflows/release-package.yml` absent. |

Merging the release-please pull request creates the core tag and matching GitHub release.

### Historical direct protocol-revision references in macOS-agent

The protocol pin in this snapshot had the short prefix `1b8999d`. The 42
occurrences below illustrate how far a repin can reach. These counts are not
current; search for the full previous revision across tracked files,
including dot-directories, before editing and again before committing.

| Path | Occurrences | Current role |
| --- | ---: | --- |
| `.github/workflows/ci.yml` | 16 | Immutable protocol checkout and mirror assertions for CI jobs |
| `.github/workflows/release-package.yml` | 10 | Immutable protocol checkout and mirror assertions for the release workflow |
| `Package.resolved` | 1 | Resolved protocol revision |
| `Package.swift` | 2 | Direct protocol revision and package product dependency declarations |
| `README.md` | 1 | Revision reference |
| `Scripts/check-ci-policy.sh` | 1 | CI pin policy assertion |
| `Scripts/check-ci-policy.test.sh` | 1 | CI pin policy mutation test |
| `Scripts/check-package-policy.sh` | 1 | Package pin policy assertion |
| `Scripts/check-package-policy.test.sh` | 2 | Package pin policy mutation tests |
| `Scripts/check-release-workflow-policy.sh` | 1 | Release-workflow pin policy assertion |
| `Scripts/check-release-workflow-policy.test.sh` | 1 | Release-workflow pin policy mutation test |
| `Sources/BrewMDMBuild/BrewMDMAgentBuild.swift` | 2 | Build-variant protocol revision declaration |
| `Tests/BrewMDMLoggingTests/BrewMDMEndpointLogTests.swift` | 2 | Fixture/assertion revision references |
| `docs/architecture.md` | 1 | Architecture revision reference |

The package manifests and the two workflows are the dependency-bearing paths.
The remaining paths are policy, test, source, README, or architecture
references that must remain internally consistent if a later authorized
repin changes the protocol revision.

## Verify a consumer's pins

1. Read the consumer's selected core tag and direct protocol revision in its
   `Package.swift`. Use the actual checkout being verified, not the newest
   available tag.
2. In the core repository, use `git rev-parse "$tag^{commit}"` and
   `git show "$tag:Package.swift"` with that tag. Compare the commit with the
   consumer's resolved core revision, and the tag's `protocolRevision` with
   the consumer's direct protocol revision.
3. Confirm the consumer's `Package.resolved` records the same protocol
   revision with identity `brewmdm-protocol` and the URL
   `https://github.com/m7kni/brewmdm-protocol.git`. A core release made before
   that URL change declares the old one, so an agent that selects it keeps a
   mirror for each origin until it repins.
   Where CI checks out the core or protocol separately, check the full
   commit SHA there too.

When repinning the core itself, update the lockfile, compiled-revision
selector, CI checkout and assertions, and policy checks and their negative
fixtures together. The manifest define must still interpolate
`protocolRevision`, not a duplicate SHA. See the
[build and test entry points](architecture.md#build-and-test-entry-points)
for the gate and its policy fixture suites.
