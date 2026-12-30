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

    #if BREWMDM_PROTOCOL_REVISION_b9b5e71852eac5a5b0fa29e8ea2bd36944585dd0
    public static let compiledProtocolRevision = "b9b5e71852eac5a5b0fa29e8ea2bd36944585dd0"
    #else
    #error("A compiled BrewMDM protocol revision must be selected by Package.swift")
    #endif
}
