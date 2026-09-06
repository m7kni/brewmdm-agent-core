# Shared agent-core dependency pinning

Status: extraction-release contract. This document freezes the dependency
relationship and selects `v0.1.1` as the first immutable core coordinate that
products may consume. The tag is published only after the extraction package
passes its gate.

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
3. The macOS-agent owner and the future Linux-agent owner each repin their
   product to the selected immutable agent-core release. Each product also
   retains its direct protocol pin for imports that are not supplied by the
   core. That direct protocol pin must equal the protocol revision embedded in
   the selected core release.

The two product repins are independent consumers of the same immutable core
release. A product must not select a core release and a different direct
protocol revision. A protocol change therefore proceeds through the complete
order above before either product release is repinned.

The Linux-agent relationship is recorded here for its future bootstrap only.
Linux-agent is not edited by this lane, and no Linux-agent package or release
path is inferred from this document.

## First immutable release boundary

The first consumable core release is `v0.1.1`. It is tagged on a commit that
carries the extraction, never on the seed/document-only commit. That release
embeds the pinned protocol revision and is the sole core coordinate products may
select for this initial extraction.

**`v0.1.0` is superseded and must not be selected by any product — Rob,
2026-08-23.** It remains published and immutable at `9b9acf8`; it is not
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

The following inventory was captured from the current checkouts. “None” means
no such pin or manifest exists at present; it is not permission to create one.

### Core pins and package/release manifests

| Repository | Core pin paths currently present | Package and release workflow paths currently present |
| --- | --- | --- |
| `m7kni/brewmdm-agent-core` | `Package.swift`; `Package.resolved`; `.github/workflows/ci.yml`; `Scripts/check-package-policy.sh` (+ its `.test.sh`); `Sources/BrewMDMBuild/BrewMDMAgentBuild.swift` — 15 exact-revision occurrences in 6 files at the wave-71 repin. Count live, never trust this number. | `Package.swift` and `Package.resolved`; CI exists (`.github/workflows/ci.yml`, itself carrying 8 of the pin occurrences); no release workflow. |
| `m7kni/brewmdm-macos-agent` | `Package.swift` (tag, not revision); `Package.resolved`; `.github/workflows/ci.yml` (three agent-core checkouts, 17 occurrences); `.github/workflows/release-package.yml` (5); `Scripts/check-ci-policy.sh` (+ its `.test.sh`); `Scripts/check-release-workflow-policy.sh` (+ its `.test.sh`). 27 exact-revision occurrences in 7 files at the v0.1.6 repin. Count live, never trust this number. **A manifest-only repin leaves the packaging gate red**: CI resolves the manifest's revision and then finds no checkout at it, and only that job fails. After any repin, grep the previous revision across the checkout excluding `backlog/**` and `docs/history/**`; the count must be zero before the commit. | `Package.swift`; `Package.resolved`; `.github/workflows/ci.yml`; `.github/workflows/release-package.yml` |
| `m7kni/brewmdm-linux-agent` | None | `Package.swift` absent; `Package.resolved` absent; `.github/workflows/ci.yml` absent; `.github/workflows/release-package.yml` absent. |

### Existing direct protocol-revision references in macOS-agent

The current protocol revision is identified below only by short prefix
`1b8999d`. The required case-insensitive, hidden-file count from the macOS
agent checkout is 42 occurrences in these 14 paths, excluding `backlog/**`
and `docs/history/**`:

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

There are currently no direct protocol-revision pin paths in the agent-core
seed or Linux-agent checkout.

## Scope boundary

This record does not remove product-to-protocol dependencies, introduce a
re-export API, select a core tag/version, create package manifests, alter
signing or packaging, edit Linux-agent, dispatch a workflow, or perform any
external mutation. Those actions resume only after an immutable core release
and publication authority exist.
