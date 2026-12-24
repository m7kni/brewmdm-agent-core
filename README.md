# BrewMDM Agent Core - Swift package for Homebrew inventory on macOS and Linux

[![CI](https://github.com/m7kni/brewmdm-agent-core/actions/workflows/ci.yml/badge.svg)](https://github.com/m7kni/brewmdm-agent-core/actions/workflows/ci.yml)
[![Swift 6.2](https://img.shields.io/badge/Swift-6.2-003f40?style=flat&logo=swift&logoColor=8cebd2)](Package.swift)
[![Licence: Apache-2.0](https://img.shields.io/badge/Licence-Apache--2.0-003f40?style=flat)](LICENSE)
[![Status: Pre-v1](https://img.shields.io/badge/Status-Pre--v1-ffbf47?style=flat)](SECURITY.md)
[![BrewMDM](https://img.shields.io/badge/BrewMDM-brewmdm.app-003f40?style=flat)](https://brewmdm.app/)

BrewMDM Agent Core is the shared, platform-neutral Swift library package for [BrewMDM](https://brewmdm.app/) endpoint agents. It provides a single implementation boundary for build identity, Homebrew inventory JSON preflight validation and protocol projection, snapshot encoding, and single-slot in-memory delivery coordination - consumed as an immutable tagged SwiftPM dependency rather than copied into product repositories.

> **Pre-v1 status:** BrewMDM is unreleased and has no supported release or security-backport window yet. The macOS agent consumes `BrewMDMBuild` and `BrewMDMInventoryCore` from an immutable core tag, and has not yet adopted the enrolment and reporting libraries; the Linux agent bootstrap manifest pins this package without an executable target, and a passing Linux core build does not mean a Linux agent has shipped.

## Architecture and dependency lockstep

![Agent core and protocol dependencies. The brewmdm-protocol package is pinned by commit. BrewMDMBuild and BrewMDMInventoryCore both use it, and ship together in BrewMDMAgentCore as an immutable Git tag. BrewMDM agent products use both libraries, and keep a direct protocol pin that matches the revision in the core package.](docs/assets/diagrams/dependency-lockstep.svg)

Tags are the release surface for this package; release-please creates them, with a matching GitHub release. Each consuming agent selects an immutable core tag and retains a matching direct `BrewMDMProtocol` revision pin so build identity and protocol schemas stay in lockstep. See [docs/dependency-pinning.md](docs/dependency-pinning.md) for the authoritative pinning contract.

## Products

This manifest declares five library products and no executable:

| Product | Responsibility |
| --- | --- |
| `BrewMDMBuild` | Selects the `test` or `production` build variant from `BREWMDM_BUILD_VARIANT`, exposes the compiled protocol revision, and publishes command-path shim path and identifier constants derived from the active variant prefix. |
| `BrewMDMDeviceProof` | Builds and checks device identity proofs with a signer the product supplies, and holds claim secrets and session credentials in memory that is cleared on release. |
| `BrewMDMDeviceReporting` | Opens a device session and uploads the Homebrew inventory, with bounded retries, over an HTTP transport the product supplies. |
| `BrewMDMEnrollmentCore` | Runs the enrolment claim, proof and completion steps over an HTTP transport and a platform check that the product supplies. |
| `BrewMDMInventoryCore` | Runs strict UTF-8 and JSON preflight checks on captured Homebrew bytes, projects installed formulae, casks, catalogue metadata, formula licence metadata, outdated records, and version output into `BrewMDMProtocol` models, encodes validated v2 snapshots, and coordinates single-slot in-memory submission via `HomebrewInventoryReporter`. |

## Quick start

### Consume from an agent manifest

Add `BrewMDMAgentCore` as an immutable tagged dependency in `Package.swift` alongside the matching direct `BrewMDMProtocol` revision (read the tag's `Package.swift` for its `protocolRevision`):

```swift
dependencies: [
    .package(url: "https://github.com/m7kni/brewmdm-agent-core.git", exact: "<core-version>"),
    // Retain the matching direct protocol pin required by docs/dependency-pinning.md.
],
```

Set `BREWMDM_BUILD_VARIANT` to `production` (default when unset) or `test` when building. Any other value - including an empty string - fails manifest evaluation.

### Use the libraries

```swift
import BrewMDMBuild
import BrewMDMInventoryCore

// Build identity and command-path shim constants
let variant = BrewMDMAgentBuild.variant
let protocolRevision = BrewMDMAgentBuild.compiledProtocolRevision
let observerID = BrewCommandPathShimAssets.observerBundleIdentifier

// Validate captured Homebrew JSON bytes and project to protocol models
let installed = try HomebrewInventorySourceV2.decodeAndProject(capturedInstalledJSON)
let outdated = try HomebrewInventorySourceV2.decodeOutdatedAndProject(
    capturedOutdatedJSON,
    installed: installed
)
let snapshotBody = try HomebrewInventorySourceV2.encodeSnapshot(
    installedJSON: capturedInstalledJSON,
    outdatedJSON: capturedOutdatedJSON,
    versionOutput: capturedVersionOutput,
    collectedAt: collectedAtISO8601,
    agentVersion: agentVersion,
    endpointUpdateVariant: variant.endpointUpdateVariant
)
```

For full module boundaries, preflight limits, error cases, and `HomebrewInventoryReporter` delivery semantics, see [docs/architecture.md](docs/architecture.md).

## Scope and non-goals

BrewMDM Agent Core owns only platform-neutral transformation, validation, enrolment-state, session, upload-retry and build-identity logic. It deliberately excludes:

- Code signing, installer packaging, and notarisation
- OS integration such as `launchd`, Keychain access, XPC, or process supervision
- Capturing Homebrew output from a host, persisting pending snapshots across restarts, or providing the HTTP client and deciding when to report
- Creating, storing or protecting the device key

Those boundaries remain with the product repository that ships the endpoint binary.

## Local checks

```sh
# Once: install the pre-push hook and the locked Python tooling
just setup

# What the hook runs, after the privacy sweep: formatting, type checks and policy suites
just check-fast

# Privacy sweep, SwiftLint and Swift format (on PATH or in Docker) and the above
just check

# The privacy sweep over branch additions, on its own
just privacy
```

`Scripts/check.sh` runs the full Swift and policy verification gate (requiring the pinned `BrewMDMProtocol` mirror configured as in `.github/workflows/ci.yml`). CI verifies both `production` and `test` build variants on arm64 Linux and arm64 macOS.

## About BrewMDM

[BrewMDM](https://brewmdm.app/) is an open-source, self-hosted MDM for Mac, iPhone and iPad with Homebrew management built in. It is pre-release. See [what is built and what is planned](https://brewmdm.app/features/) and the [other BrewMDM repositories](https://github.com/brewmdm).

## Documentation and governance

- [Overview](docs/index.md) - products, consumers, and scope boundary
- [Architecture and use](docs/architecture.md) - module call shapes, JSON preflight, and reporter semantics
- [Dependency pinning](docs/dependency-pinning.md) - protocol, core, and product lockstep contract
- [Security policy](SECURITY.md) - private vulnerability reporting and pre-v1 support posture
- [Licence](LICENSE) - Apache License 2.0
