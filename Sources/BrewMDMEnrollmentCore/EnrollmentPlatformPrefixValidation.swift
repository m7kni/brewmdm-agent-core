import BrewMDMProtocol
import Foundation

public struct EnrollmentPlatformPrefixBinding: Equatable, Sendable {
    public let platform: String
    public let homebrewPrefix: String

    public init(platform: String, homebrewPrefix: String) throws {
        let canonicalProposal = try Self.encodeCanonicalProposal(
            platform: platform,
            homebrewPrefix: homebrewPrefix
        )
        let decoded = try DeviceEnrollmentCommitmentProtocolV1.decodePlatformPrefixProposal(
            canonicalProposal
        )
        guard decoded.platform == platform, decoded.homebrewPrefix == homebrewPrefix else {
            throw EnrollmentTransportError.invalidInput
        }
        self.platform = platform
        self.homebrewPrefix = homebrewPrefix
    }

    public func canonicalProposalData() throws -> Data {
        try Self.encodeCanonicalProposal(platform: platform, homebrewPrefix: homebrewPrefix)
    }

    private static func encodeCanonicalProposal(
        platform: String,
        homebrewPrefix: String
    ) throws -> Data {
        try JSONSerialization.data(
            withJSONObject: [
                "platform": platform,
                "homebrewPrefix": homebrewPrefix,
            ],
            options: [.sortedKeys, .withoutEscapingSlashes]
        )
    }
}

public struct EnrollmentPlatformPrefixValidation: Sendable {
    public let binding: EnrollmentPlatformPrefixBinding
    public let canonicalProposal: Data
    private let recheckOperation: @Sendable () throws -> Void

    public init(
        binding: EnrollmentPlatformPrefixBinding,
        canonicalProposal: Data,
        recheck: @escaping @Sendable () throws -> Void
    ) {
        self.binding = binding
        self.canonicalProposal = canonicalProposal
        recheckOperation = recheck
    }

    public func recheck() throws {
        try recheckOperation()
    }
}

public protocol EnrollmentPlatformPrefixValidationProviding: Sendable {
    func beginValidation() throws -> EnrollmentPlatformPrefixValidation
}
