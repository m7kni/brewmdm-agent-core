// swift-tools-version: 6.1

import Foundation
import PackageDescription

let protocolRevision = "0cd98badb7c5bf46b7135a02842d155319470bca"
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
        .macOS("26.0"),
    ],
    products: [
        .library(name: "BrewMDMBuild", targets: ["BrewMDMBuild"]),
        .library(name: "BrewMDMInventoryCore", targets: ["BrewMDMInventoryCore"]),
    ],
    dependencies: [
        .package(
            url: "https://github.com/brewmdm/protocol.git",
            revision: protocolRevision
        ),
    ],
    targets: [
        .target(
            name: "BrewMDMBuild",
            dependencies: [
                .product(name: "BrewMDMProtocol", package: "protocol"),
            ],
            swiftSettings: variantSwiftSettings
        ),
        .target(
            name: "BrewMDMInventoryCore",
            dependencies: [
                .product(name: "BrewMDMProtocol", package: "protocol"),
            ]
        ),
        .testTarget(name: "BrewMDMBuildTests", dependencies: ["BrewMDMBuild"]),
        .testTarget(
            name: "BrewMDMInventoryCoreTests",
            dependencies: [
                "BrewMDMInventoryCore",
                .product(name: "BrewMDMProtocol", package: "protocol"),
            ],
            exclude: ["Fixtures"]
        ),
    ]
)
