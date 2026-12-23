import BrewMDMBuild
import BrewMDMDeviceProof
import BrewMDMProtocol
import Foundation

public final class PreauthorisedPendingEnrollmentCapability:
    CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable,
    Sendable
{
    let backing: any EnrollmentCapabilityBacking

    init(backing: any EnrollmentCapabilityBacking) {
        self.backing = backing
    }

    public func provePreapproval() async throws {
        try await backing.provePreapproval()
    }

    public func complete() async throws -> EnrollmentResult {
        try await backing.complete()
    }

    public var description: String {
        "PreauthorisedPendingEnrollmentCapability(<redacted>)"
    }
    public var debugDescription: String { description }
    public var customMirror: Mirror {
        Mirror(self, children: ["value": "<redacted>"], displayStyle: .class)
    }
}

enum PreauthorisedDeviceEnrollmentClient {
    // One-device and reusable tokens use the same claim projection and device proof.
    static func initiateClaim(
        transport: any EnrollmentHTTPTransport, unixSeconds: @Sendable () -> UInt64,
        capability: Data, publicKey: String, proposal: EnrollmentClaimProposal
    ) async throws -> EnrollmentTrustedClaim {
        var initiation: [String: Any] = [
            "messageType": "preauthorized-claim-initiation", "protocolVersion": 2,
            "endpointUpdateVariant": BrewMDMAgentBuild.variant.rawValue,
            "proposedDeviceName": proposal.deviceName, "publicKey": publicKey,
            "preAuthorization": DeviceAuthenticationProtocolV2.encodeCanonicalBase64URL(capability),
        ]
        for (name, value) in proposal.macIdentity?.claimMembers ?? [:] { initiation[name] = value }
        if let context = proposal.context {
            initiation["protocolVersion"] = PreauthorisedClaimInitiationV3.protocolVersion
            initiation["platform"] = context.platform
            initiation["deviceIdentityCustody"] = context.deviceIdentityCustody
        }
        let body = try JSONSerialization.data(
            withJSONObject: initiation, options: [.sortedKeys, .withoutEscapingSlashes])
        var declared: EnrollmentDeclaredClaim?
        if let context = proposal.context {
            declared = EnrollmentDeclaredClaim(
                initiation: try PreauthorisedEnrollmentProtocolV2.decodeClaimInitiationV3(body), context: context)
        } else {
            _ = try PreauthorisedEnrollmentProtocolV2.decodeTransport(body)
        }
        let response = try await transport.createClaim(body: body)
        if response.statusCode == 403,
            let refusal = try? PreauthorisedEnrollmentProtocolV2.decodeTransport(response.body),
            refusal["messageType"] as? String == "preauthorized-claim-refused"
        {
            throw EnrollmentTransportError.tokenRefused
        }
        // Any other answer, such as a proxy's 403, a 404 or a malformed claim, settles nothing about
        // the token, and the server returns the same claim to an equal request. A claim that names
        // its platform is never sent again without it: that would claim to be a Mac.
        guard [200, 201].contains(response.statusCode),
            let value = try? PreauthorisedEnrollmentProtocolV2.decodeTransport(response.body),
            let claim = try? EnrollmentApplicationModels.decodePreauthorisedCreatedClaim(
                value, expectedPublicKey: publicKey,
                expectedDeviceName: proposal.deviceName,
                macIdentity: proposal.macIdentity, replayed: response.statusCode == 200,
                declared: declared
            ),
            (try? DeviceAuthenticationProtocolV2.isFresh(
                claim.preapprovalEnvelope, serverUnixSeconds: unixSeconds())) == true,
            claim.expiresAt > unixSeconds()
        else { throw EnrollmentTransportError.retryable(.preapproval) }
        return claim
    }
}
