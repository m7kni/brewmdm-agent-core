import BrewMDMProtocol

public enum BrewMDMAgentBuildVariant: String, CaseIterable, Codable, Equatable, Sendable {
    case test
    case production

    public var endpointUpdateVariant: EndpointUpdateVariantV1 {
        switch self {
        case .test: .test
        case .production: .production
        }
    }

    public var productIdentifierPrefix: String {
        switch self {
        case .test: ["uk", "brewmdm"].joined(separator: ".")
        case .production: "app.brewmdm"
        }
    }

    public var installerPackageIdentifier: String {
        "\(productIdentifierPrefix).agent.\(rawValue)"
    }

    public func packageVersion(baseVersion: String) -> String {
        "\(baseVersion)-\(rawValue)"
    }
}

public enum BrewMDMAgentBuild {
    #if BREWMDM_BUILD_VARIANT_TEST
    public static let variant = BrewMDMAgentBuildVariant.test
    #elseif BREWMDM_BUILD_VARIANT_PRODUCTION
    public static let variant = BrewMDMAgentBuildVariant.production
    #else
    #error("A BrewMDM build variant must be selected by Package.swift")
    #endif

    #if BREWMDM_PROTOCOL_REVISION_bc278f90c630028834b00bf731aa9094d94c57a1
    public static let compiledProtocolRevision = "bc278f90c630028834b00bf731aa9094d94c57a1"
    #else
    #error("A compiled BrewMDM protocol revision must be selected by Package.swift")
    #endif
}
