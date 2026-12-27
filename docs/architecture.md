---
kind: explanation
reader: integrator
---

# Architecture and use

The package has five library products. Each uses `BrewMDMProtocol`.
`BrewMDMDeviceReporting` also uses `BrewMDMDeviceProof`, and hashes with SwiftCrypto on Linux.
`BrewMDMEnrollmentCore` does the same and uses `BrewMDMBuild` too. SwiftCrypto is already a dependency of the protocol, and the
manifest declares the same version range. Reporting, enrolment and inventory share the internal
`BrewMDMJSONPreflight` target, which is not a library product. The picture shows the build and inventory targets:

![Dependencies of two of the library targets. BrewMDMBuild and BrewMDMInventoryCore both depend on BrewMDMProtocol.](assets/diagrams/package-dependencies.svg)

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

`HomebrewInventoryReportClient` in `BrewMDMDeviceReporting` is the other way to deliver a
snapshot. It sends the upload and handles the receipt and retries itself.

## Device proof and enrolment

`DeviceIdentityProofBuilder` asks a `DeviceIdentitySigningKey` for the public key and
a signature, then checks the signature before returning a proof. The product
implements that protocol. This package does not create the key, store it or ask where it is
kept. The signing-purpose names are fixed strings that a product may pass to another process.

`InteractiveDeviceEnrollmentClient` starts a claim that a person approves (`begin`) or one
that an enrolment token authorises (`beginManaged`). Both return a capability that proves
the key and then completes the claim. A retry sends the same signed bytes. The product supplies:

| Input | What the product owns |
| --- | --- |
| `DeviceIdentitySigningKey` | The device key and its custody. |
| `EnrollmentHTTPTransport` | The HTTP client. Its error says whether the request had already been sent. |
| `EnrollmentPlatformPrefixValidationProviding` | The platform and Homebrew prefix, and the check that the prefix has not changed. |

A client uses the records that have no custody member, which means a Mac, unless it is given an
`EnrollmentDeclaredCustody`. With one, the token claim names the platform and key custody (claim v3),
and the proposal, commitment and receipt that follow are the v2 records. A client never moves from one
set to the other, also after a refusal. `begin` refuses a declared custody, because an interactive
claim does not carry it yet.

The result for a declared custody has a `localBinding`, made only after the receipt matched the claim.
The product signs it with `DeviceIdentityProofBuilder.makeBindingRecord` and stores the record before it
reports enrolment complete. It can sign again if that fails. After a restart it reads the record with
the protocol's `DeviceEnrollmentBindingProtocolV5.openRecord` and
`EnrollmentDeclaredCustody.bindingContext`.

## Device sessions and inventory upload

`DeviceSessionClient` answers a server challenge with a device proof and returns a session
credential. `HomebrewInventoryReportClient` collects one snapshot, uploads it with that
credential and checks the receipt. It sends the same bytes on every retry, stops after five
uploads, and opens a new session once if the server refuses the credential.

Choose `reader: .inventoryReporting` when a session needs ordinary policy only for inventory
reporting. It sends a candidate without reader capabilities and does not fall back to the
script reader if the server refuses it. The default, `.automatic`, offers the tap trust reader
and can fall back to the script reader. `.linuxFormulaOperations` requests the formula operations
reader and leaves refusal handling to the caller.

Use `SignedPolicyPreview(reportingPolicy:bootstrap:device:inventory:at:maximumInventoryAge:)`
only to scope catalogue details in an inventory report. It verifies the independently provisioned
bootstrap and signed policy, rejects future policy issue times and requires an inventory no older
than `maximumInventoryAge`. It does not impose a maximum age on the signed policy, so unchanged
terms can be reused. You must still enforce your policy revision floor. This preview cannot
authorise a write or establish that a revision is current. The
`SignedPolicyPreview(policy:bootstrap:device:inventory:at:maximumAge:)` initializer applies
`maximumAge` to both the inventory and the signed policy.

For an HTTP 200 inventory response, the client checks the complete JSON document before decoding
the receipt. The response must be UTF-8 JSON without a byte order mark or duplicate object names.
Its byte count, nesting depth and node count must fit the protocol's
`DeviceAuthenticationV2Limits.authenticationIngressBytes`, `nestingDepth` and `aggregateJsonNodes`.
When upgrading, ensure the server returns responses within these limits. If it does not, the client
throws `HomebrewInventoryReportError.terminal` and does not retry that response.

Both use `DeviceHTTPTransport`, which has three routes: challenge, session and inventory. The product
supplies the HTTP client. A client with more routes can implement this interface directly or through a small
adapter. It must throw `AgentHTTPTransportError`. Of those errors, only `transportFailed` leads to another try.

## Version-lock preview

Use `VersionLockPreview(manifest:platform:assignment:)` in `BrewMDMDeviceReporting` to
inspect a version-lock visibility manifest for one platform. Pass the manifest bytes, a
`VersionLockPlatformV1` and the assignment from authenticated policy. The preview decodes
the manifest, computes its digest and checks that both the digest and snapshot ID match the
assignment. Pass `nil` for the assignment only when inspecting a standalone manifest offline.
The preview does not authenticate the assignment or grant permission to install anything.

The result exposes `snapshotID`, `digest` and an `entries` array. Each entry contains the
formula `identity`, `version`, `revision`, `dependencies` and optional `unavailableReason`.
Dependencies and availability come from the selected platform's details. For macOS formulae
without platform details, dependencies come from the formula and the unavailable reason is `nil`.

The initialiser throws `VersionLockPreview.Refusal.assignmentMismatch` if the assignment does
not match the manifest. It throws `VersionLockPreview.Refusal.missingPlatform` if the manifest
does not list the platform or a formula lacks details for it, except for the macOS fallback above.
Manifest decoding and digest errors also propagate to the caller.

## Boundary for product code

The core does not perform installation, signing, packaging, notarisation,
process supervision, network transport, or device key custody. Both agent products can consume
the same protocol-facing behaviour while retaining their own platform and
deployment boundaries.

## Build and test entry points

`Scripts/check.sh` is the package gate. It runs the package-policy and
build-variant consistency fixture suites, builds the targets listed in
`Scripts/linux-neutral-targets.txt`, runs the Swift test suite and builds the
release configuration. The target build runs on the current host - running
it on macOS does not prove that those targets compile on Linux.

`BrewMDMBuildTests` covers build identity and shim asset constants.
`BrewMDMDeviceProofTests` covers proofs against the protocol vectors and the handling of
credentials. `BrewMDMDeviceReportingTests` covers sessions, uploads, receipts and
retry delays. `BrewMDMEnrollmentCoreTests` covers the claim states, retries, refusals and response checks.
It reads vectors from the pinned protocol checkout, or from `BREWMDM_PROTOCOL_ROOT`.
`BrewMDMInventoryCoreTests` covers source validation, inventory projection
and the protocol golden content hash. `BrewMDMJSONPreflightTests` covers strict JSON syntax,
duplicate names and preflight limits. The hosted workflow checks both build
variants on arm64 Linux and arm64 macOS. For pull requests changing only
approved prose files, CI can omit both Swift matrices; workflow lint and
package policy checks still run. `ci-success` reports the combined result.

See [dependency pinning](dependency-pinning.md) before changing the protocol
or core relationship.
