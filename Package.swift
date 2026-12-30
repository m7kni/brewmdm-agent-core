// swift-tools-version: 6.2

import Foundation
import PackageDescription

let protocolRevision = "b9b5e71852eac5a5b0fa29e8ea2bd36944585dd0"
let buildVariant = ProcessInfo.processInfo.environment["BREWMDM_BUILD_VARIANT"] ?? "production"
guard ["test", "production"].contains(buildVariant) else {
    fatalError("BREWMDM_BUILD_VARIANT must be test or production")
}

let variantSwiftSettings: [SwiftSetting] = [
    .define(buildVariant == "test" ? "BREWMDM_BUILD_VARIANT_TEST" : "BREWMDM_BUILD_VARIANT_PRODUCTION"),
    .define("BREWMDM_PROTOCOL_REVISION_\(protocolRevision)"),
]

let package = Package(
    name: "BrewMDMAgentCore",
    platforms: [
        .macOS("27.0"),
    ],
    products: [
        .library(name: "BrewMDMBuild", targets: ["BrewMDMBuild"]),
        .library(name: "BrewMDMDeviceProof", targets: ["BrewMDMDeviceProof"]),
        .library(name: "BrewMDMDeviceReporting", targets: ["BrewMDMDeviceReporting"]),
        .library(name: "BrewMDMEnrollmentCore", targets: ["BrewMDMEnrollmentCore"]),
        .library(name: "BrewMDMInventoryCore", targets: ["BrewMDMInventoryCore"]),
        .library(name: "BrewMDMJSONPreflight", targets: ["BrewMDMJSONPreflight"]),
    ],
    dependencies: [
        .package(
            url: "https://github.com/m7kni/brewmdm-protocol.git",
            revision: protocolRevision
        ),
        // The protocol's own range, so a product still resolves one copy. Package.resolved holds the release.
        .package(url: "https://github.com/apple/swift-crypto.git", "5.4.0"..<"6.0.0"),
    ],
    targets: [
        .target(
            name: "BrewMDMBuild",
            dependencies: [
                .product(name: "BrewMDMProtocol", package: "brewmdm-protocol"),
            ],
            swiftSettings: variantSwiftSettings
        ),
        .target(
            name: "BrewMDMDeviceProof",
            dependencies: [
                .product(name: "BrewMDMProtocol", package: "brewmdm-protocol"),
            ]
        ),
        .target(
            name: "BrewMDMJSONPreflight",
            dependencies: []
        ),
        .target(
            name: "BrewMDMDeviceReporting",
            dependencies: [
                "BrewMDMDeviceProof",
                "BrewMDMJSONPreflight",
                .product(name: "BrewMDMProtocol", package: "brewmdm-protocol"),
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
            ]
        ),
        .target(
            name: "BrewMDMEnrollmentCore",
            dependencies: [
                "BrewMDMBuild",
                "BrewMDMDeviceProof",
                "BrewMDMJSONPreflight",
                .product(name: "BrewMDMProtocol", package: "brewmdm-protocol"),
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
            ]
        ),
        .target(
            name: "BrewMDMInventoryCore",
            dependencies: [
                "BrewMDMJSONPreflight",
                .product(name: "BrewMDMProtocol", package: "brewmdm-protocol"),
            ]
        ),
        .testTarget(name: "BrewMDMBuildTests", dependencies: ["BrewMDMBuild"]),
        .testTarget(
            name: "BrewMDMDeviceProofTests",
            dependencies: [
                "BrewMDMDeviceProof",
                .product(name: "BrewMDMProtocol", package: "brewmdm-protocol"),
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
            ]
        ),
        .testTarget(
            name: "BrewMDMDeviceReportingTests",
            dependencies: [
                "BrewMDMDeviceProof",
                "BrewMDMDeviceReporting",
                .product(name: "BrewMDMProtocol", package: "brewmdm-protocol"),
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
            ]
        ),
        .testTarget(
            name: "BrewMDMEnrollmentCoreTests",
            dependencies: [
                "BrewMDMBuild",
                "BrewMDMDeviceProof",
                "BrewMDMEnrollmentCore",
                .product(name: "BrewMDMProtocol", package: "brewmdm-protocol"),
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
            ]
        ),
        .testTarget(
            name: "BrewMDMInventoryCoreTests",
            dependencies: [
                "BrewMDMInventoryCore",
                .product(name: "BrewMDMProtocol", package: "brewmdm-protocol"),
            ],
            exclude: ["Fixtures"]
        ),
        .testTarget(
            name: "BrewMDMJSONPreflightTests",
            dependencies: ["BrewMDMJSONPreflight"]
        ),
    ]
)
