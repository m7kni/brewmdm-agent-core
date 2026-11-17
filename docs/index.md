# BrewMDM Agent Core

BrewMDM Agent Core is the shared, platform-neutral Swift package for the
agent products. It exists so build identity and Homebrew inventory projection
have one implementation boundary instead of being copied into each product.
The package is a library-only dependency: its manifest declares the two
products listed below and no executable.

## Products and modules

| Product | Module | Responsibility |
| --- | --- | --- |
| `BrewMDMBuild` | `BrewMDMBuild` | Selects the test or production build variant, exposes the compiled protocol revision, and provides the command-path shim asset constants used by the product boundary. |
| `BrewMDMInventoryCore` | `BrewMDMInventoryCore` | Validates captured source bytes and projects Homebrew inventory, catalogue metadata, licence metadata, outdated records, and version output into protocol models. |

Both targets import the `BrewMDMProtocol` package product. The core owns the
shared transformation and identity rules; product repositories own the
device-facing integration around them.

## Consumers

The macOS agent consumes both library products as an immutable package. The
dependency contract reserves the same shared core for the future Linux agent v2
programme; that repository is not an implemented or released product. Neither
product hosts a copy of these modules. The direct protocol pin in each product
remains part of the lockstep and must equal the protocol revision embedded in
the selected core coordinate.

Read [the architecture and usage guide](architecture.md) for the module
boundaries and call shapes. The [dependency-pinning contract](dependency-pinning.md)
is the authoritative record for the three-deep protocol, core, and product
lockstep.

## Scope boundary

This package does not own signing, packaging, notarisation, launch services,
Keychain access, or XPC. Those are product concerns. The core accepts captured
bytes and returns protocol-facing values; callers own the surrounding device
and transport boundaries.

<!-- Disposable CI path-routing proof. -->
