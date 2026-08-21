# Shared agent-core dependency pinning

Status: AC5 documentation-first record. This document freezes the dependency
relationship; it does not create a package manifest, move source, publish a
release, or repin a product.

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

## Current unresolved release boundary

The exact agent-core tag/version is unresolved. The core repository currently
has only its `main` seed and no immutable package release. Publication
authority is absent for this lane. Consequently implementation cannot begin:
there is no permitted core tag to put in either product manifest, and no core
release whose embedded protocol revision can satisfy the equality lock.

This lane must not create or push a tag, create or publish a release, or choose
a package product/target coordinate. It must also not add a local path
dependency as a substitute for the immutable package relationship.

## Read-only path inventory

The following inventory was captured from the current checkouts. “None” means
no such pin or manifest exists at present; it is not permission to create one.

### Core pins and package/release manifests

| Repository | Core pin paths currently present | Package and release workflow paths currently present |
| --- | --- | --- |
| `m7kni/brewmdm-agent-core` (`/private/tmp/agent-core-seed`) | None | `Package.swift` absent; `Package.resolved` absent; `.github/workflows/release-package.yml` absent. The seed contains only `.coderabbit.yaml`. |
| `m7kni/brewmdm-macos-agent` | None yet | `Package.swift`; `Package.resolved`; `.github/workflows/ci.yml`; `.github/workflows/release-package.yml` |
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
