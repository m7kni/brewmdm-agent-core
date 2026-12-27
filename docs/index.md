# BrewMDM Agent Core

BrewMDM Agent Core is the shared, platform-neutral Swift package for the
agent products. It exists so build identity, enrolment, device sessions and Homebrew
inventory have one implementation boundary instead of being copied into each
product. The package is a library-only dependency: its manifest declares the five
products listed below and no executable.

## Products and modules

| Product | Module | Responsibility |
| --- | --- | --- |
| `BrewMDMBuild` | `BrewMDMBuild` | Selects the test or production build variant, exposes the compiled protocol revision, and provides the command-path shim asset constants used by the product boundary. |
| `BrewMDMDeviceProof` | `BrewMDMDeviceProof` | Builds and checks device identity proofs with a signer the product supplies, and holds claim secrets and session credentials in memory. |
| `BrewMDMDeviceReporting` | `BrewMDMDeviceReporting` | Opens a device session and uploads the Homebrew inventory, with bounded retries, over a transport the product supplies. It also provides an advisory [version-lock preview](architecture.md#version-lock-preview). |
| `BrewMDMEnrollmentCore` | `BrewMDMEnrollmentCore` | Runs the enrolment claim, proof and completion steps over a transport and a platform check the product supplies. |
| `BrewMDMInventoryCore` | `BrewMDMInventoryCore` | Validates captured source bytes and projects Homebrew inventory, catalogue metadata, licence metadata, outdated records, and version output into protocol models. |

All five targets import the `BrewMDMProtocol` package product. The core owns the
shared transformation and identity rules; product repositories own the
device-facing integration around them.

## Consumers

The [macOS agent](https://github.com/m7kni/brewmdm-macos-agent) and
[Linux agent](https://github.com/m7kni/brewmdm-linux-agent) consume this package
from immutable core tags. Their manifests show which libraries each agent
links. Keep that dependency pinned to a tag. To install the Linux agent, use the
[published Debian or RPM packages](https://github.com/m7kni/brewmdm-linux-agent/releases).

Each consumer's direct protocol revision must match the one embedded in its
selected core tag. Consumers do not need to select the same core tag as each
other.

Read [the architecture and usage guide](architecture.md) for the module
boundaries and call shapes. The [dependency-pinning contract](dependency-pinning.md)
is the authoritative record for the three-deep protocol, core, and product
lockstep.

## Scope boundary

This package does not own signing, packaging, notarisation, launch services,
Keychain access, XPC, or the custody of a device key. Those are product concerns. The inventory library
accepts captured bytes and returns protocol-facing values; callers own the
surrounding device and transport boundaries.
