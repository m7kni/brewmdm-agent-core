import BrewMDMDeviceProof
import BrewMDMEnrollmentCore
import Foundation
import Testing

/// Imports nothing with `@testable`, so it builds only while a product can supply its own
/// signer, transport and platform check.
@Suite("Enrollment core public API")
struct EnrollmentPublicAPITests {
    @Test("a product supplies the signer, transport and platform check")
    func productSuppliesItsParts() async throws {
        let approvalOrigin = try EnrollmentApprovalOrigin("https://approve.example")
        let client = try InteractiveDeviceEnrollmentClient(
            origin: EnrollmentOrigin(#require(URL(string: "https://brewmdm.uk"))),
            approvalOrigin: approvalOrigin,
            signingKey: ProductSigningKey(),
            macIdentity: nil,
            transport: ProductTransport(),
            platformPrefixValidator: ProductPlatformValidator(),
            unixSeconds: { 1_785_744_000 },
            idempotencyKey: { "public-api-idempotency" }
        )

        #expect(client.origin.url.absoluteString == "https://brewmdm.uk")
        #expect(client.approvalOrigin == approvalOrigin)
        #expect(client.macIdentity == nil)
        // The fixed key is not a curve point, so nothing is sent.
        await #expect(throws: EnrollmentTransportError.terminal) {
            _ = try await client.begin(proposedDeviceName: "Build host", proposedPlacement: nil)
        }
    }

    @Test("a platform check can build its own proposal")
    func productBuildsItsProposal() throws {
        let validation = try ProductPlatformValidator().beginValidation()

        #expect(validation.canonicalProposal == Data(#"{"homebrewPrefix":"/opt/homebrew","platform":"macos"}"#.utf8))
        try validation.recheck()
    }
}

private struct ProductSigningKey: DeviceIdentitySigningKey {
    func publicKeyX963() async throws -> Data { Data(repeating: 0, count: 65) }
    func sign(_: Data, purpose _: DeviceIdentitySigningPurpose) async throws -> Data {
        Data(repeating: 0, count: 64)
    }
}

private struct ProductPlatformValidator: EnrollmentPlatformPrefixValidationProviding {
    func beginValidation() throws -> EnrollmentPlatformPrefixValidation {
        let binding = try EnrollmentPlatformPrefixBinding(platform: "macos", homebrewPrefix: "/opt/homebrew")
        return try EnrollmentPlatformPrefixValidation(
            binding: binding, canonicalProposal: binding.canonicalProposalData(), recheck: {}
        )
    }
}

private struct ProductTransport: EnrollmentHTTPTransport {
    func createClaim(body _: Data) async throws -> EnrollmentHTTPResponse {
        Issue.record("nothing should be sent")
        return EnrollmentHTTPResponse(statusCode: 500, retryAfter: nil, body: Data())
    }

    func provePreapproval(
        body _: Data, claimID _: String, claimSecret _: DeviceClaimSecret
    ) async throws -> EnrollmentHTTPResponse {
        throw EnrollmentHTTPTransportError.invalidRequest
    }

    func claimChallenge(
        body _: Data, claimID _: String, claimSecret _: DeviceClaimSecret
    ) async throws -> EnrollmentHTTPResponse {
        throw EnrollmentHTTPTransportError.invalidRequest
    }

    func completeEnrollment(
        body _: Data, claimID _: String, claimSecret _: DeviceClaimSecret, idempotencyKey _: String
    ) async throws -> EnrollmentHTTPResponse {
        throw EnrollmentHTTPTransportError.invalidRequest
    }
}
