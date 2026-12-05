# Architecture and use

The package has two library targets and one shared protocol dependency:

```text
BrewMDMBuild -----------┐
                        ├── BrewMDMProtocol
BrewMDMInventoryCore ---┘
```

The dependency is declared by revision in `Package.swift`. The package
manifest also derives the compiled protocol-revision define from that one
manifest value, so build identity and the dependency pin travel together.

## Build identity

`BrewMDMAgentBuildVariant` has exactly two cases: `test` and `production`.
The package selects the case through `BREWMDM_BUILD_VARIANT`, defaulting to
`production` when the environment variable is absent. Any other value,
including an empty string, fails manifest evaluation. Each case maps to an
endpoint-update variant, a product identifier prefix, an installer package
identifier and a suffixed package version. Privilege decisions belong to
product code.

`BrewMDMAgentBuild` exposes the selected `variant` and the
`compiledProtocolRevision`. The compile-time guards in the source reject a
build that does not select both a build variant and a protocol revision.

`BrewCommandPathShimAssets` is the other part of this library. It publishes
the paths and identifiers the product uses for command-path activation, the
launcher, the observer, state, and the bundled launcher/tombstone templates.
It derives package-owned identifiers from the selected build prefix rather
than maintaining a second set of variant literals.

For a caller that needs the selected identity:

```swift
import BrewMDMBuild

let variant = BrewMDMAgentBuild.variant
let protocolRevision = BrewMDMAgentBuild.compiledProtocolRevision
let observerIdentifier = BrewCommandPathShimAssets.observerBundleIdentifier
```

## Inventory projection

`HomebrewInventorySourceV2` accepts already-captured `Data`. It does not fetch
metadata from a server. The source boundary is deliberately layered:

1. `SourceJSONPreflight` checks UTF-8 and parses the complete JSON document,
   rejecting malformed documents, duplicate object members, excessive nesting,
   excessive node counts, and oversized strings.
2. The typed decoder reads the selected formula and cask fields and rejects
   invalid source shapes or source limits.
3. Projection creates protocol models, sorts identities and versions using
   deterministic UTF-8 ordering, and validates the resulting model with the
   protocol conformance checks.

The main entry points are:

| Entry point | Result |
| --- | --- |
| `decodeAndProject(_:)` | Installed formula and cask content in the protocol's V1 model. |
| `decodeCatalogueMetadata(_:)` | Endpoint-owned catalogue presentation metadata and target availability derived from captured local info data. |
| `decodeFormulaLicenceMetadata(_:)` | Formula-only identity and licence metadata. Rejects casks and input that is not already in canonical identity order. |
| `decodeFormulaCandidateVersion(_:expectedIdentity:)` | Stable text and explicit package revision for one canonical formula. Keeps this observation separate from the inventory wire. |
| `decodeOutdatedAndProject(_:installed:)` | Outdated formula and cask projection correlated to the installed identities. |
| `parseVersions(_:)` | Validated source-version values from captured version output. |

The source adapter reports failures through `HomebrewInventorySourceError`,
including invalid UTF-8, invalid JSON, duplicate keys, source limits, invalid
source fields, invalid projected content, and invalid version output.

For a caller that already has the local JSON capture:

```swift
import BrewMDMInventoryCore

let installed = try HomebrewInventorySourceV2.decodeAndProject(capturedJSON)
let catalogue = try HomebrewInventorySourceV2.decodeCatalogueMetadata(capturedJSON)
```

`decodeCatalogueMetadata` builds identities from the source tap and token, then
selects availability for the compilation target. The caller still owns when
and how the capture is obtained; this module only validates and projects the
bytes it receives.

The candidate version projection requires the captured record to match the
requested canonical identity. A missing revision is not revision zero.
`packageVersion` uses the stable text unchanged for an explicit zero and adds
`_<revision>` otherwise. Stable text containing `_` is refused rather than
letting the comparator mistake part of that text for a revision. The immutable
protocol comparator still decides whether the resulting string is comparable.
An info record alone does not establish what an install or upgrade will write.

## Inventory delivery

`HomebrewInventorySourceV2.encodeSnapshot` validates and encodes the captures
from one observation with its original collection time. For one enrolled
device, `HomebrewInventoryReporter` can submit that body to a caller-supplied
sender, one attempt at a time.

If the sender throws, the outcome is uncertain. The reporter keeps the exact
wire bytes in memory and rejects newer observations until `retryPending()`
gets a definitive response. Cancellation observed before starting the send
leaves the slot unchanged. Once the sender is called, a thrown cancellation
retains the bytes, while a definitive response still clears them. The slot
is lost on process restart. The product owns transport, receipt verification
and retry scheduling.

## Boundary for product code

The core does not perform installation, signing, packaging, notarisation,
process supervision, or network transport. Both agent products can consume
the same protocol-facing behaviour while retaining their own platform and
deployment boundaries.

## Build and test entry points

`Scripts/check.sh` is the package gate. It runs the package-policy and
build-variant consistency fixture suites, builds the targets listed in
`Scripts/linux-neutral-targets.txt`, runs the Swift test suite and builds the
release configuration. The target build runs on the current host - running
it on macOS does not prove that those targets compile on Linux.

`BrewMDMBuildTests` covers build identity and shim asset constants.
`BrewMDMInventoryCoreTests` covers source validation, inventory projection
and the protocol golden content hash. The hosted workflow checks both build
variants on arm64 Linux and, when required, arm64 macOS. For pull requests
changing only approved prose files, CI can omit the macOS matrix; the Linux
matrix and policy checks still run. `ci-success` reports the combined result.

See [dependency pinning](dependency-pinning.md) before changing the protocol
or core relationship.
