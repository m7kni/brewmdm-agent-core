import BrewMDMBuild
import BrewMDMDeviceProof
import BrewMDMProtocol
import Foundation
import Testing

@testable import BrewMDMEnrollmentCore

#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Pins the requests a Mac sends and the bytes it signs while it enrols, with a token and
/// interactively. The confirmed reader pair is not covered. A change here changes what deployed
/// servers and Macs already agree on. The expected values were worked out from the protocol
/// documents, not copied from this code's output.
@Suite("the bytes a Mac sends to enrol")
struct EnrollmentMacBytesTests {
    @Test("a token claim keeps its v2 claim and v1 commitment bytes")
    func tokenClaimBytes() async throws {
        let key = try RecordingSigningKey()
        let proofDigest = projectionDigest(
            #"""
            {"authorizationUseId":"\#(testUseId)","challengeId":"123e4567-e89b-42d3-a456-426614174004",\#
            "claimId":"\#(testClaimId)","deviceId":"\#(testDeviceId)","endpointUpdateVariant":"\#(buildVariant)",\#
            "keyId":"\#(testKeyId)","proposedDeviceName":"Build Mac","publicKey":"\#(RecordingSigningKey.publicKey)"}
            """#)
        let server = RecordingEnrollmentServer(
            created: try tokenClaimCreated(bodyDigest: proofDigest),
            challenge: try challengeResponse(bodyDigest: "q8uxBQpT0EYXq4NsnTLuJzGlWEp6sBLfD0yf3xu2VL8"),
            completions: [interactiveCompletionResponse(credentialState: "issued")])
        let pending = try await enrollmentClient(key: key, server: server).beginManaged(
            token: Data(repeating: 7, count: 32), proposedDeviceName: "Build Mac")
        try await pending.provePreapproval()
        let result = try await pending.complete()

        #expect(result.credentialState == .issued)
        let sent = await server.bodies.map { String(bytes: $0, encoding: .utf8) }
        try #require(sent.count == 4)
        let claim = #"""
            {"endpointUpdateVariant":"\#(buildVariant)","messageType":"preauthorized-claim-initiation",\#
            "preAuthorization":"BwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwc","proposedDeviceName":"Build Mac",\#
            "protocolVersion":2,"publicKey":"\#(RecordingSigningKey.publicKey)"}
            """#
        #expect(sent[0] == claim)
        let proof = proofSubmission(bodyDigest: proofDigest, signature: await key.sentSignature(0))
        #expect(sent[1] == proof)
        try await expectMacCompletion(sent, key: key, proofDigest: proofDigest)
    }

    @Test("a token claim that names the Mac, for a server with no policy key, keeps its bytes")
    func identifiedTokenClaimBytes() async throws {
        let key = try RecordingSigningKey()
        let proofDigest = projectionDigest(
            #"""
            {"authorizationUseId":"\#(testUseId)","challengeId":"123e4567-e89b-42d3-a456-426614174004",\#
            "claimId":"\#(testClaimId)","deviceId":"\#(testDeviceId)","endpointUpdateVariant":"\#(buildVariant)",\#
            "hardwareUuid":"66666666-6666-4666-8666-66666666666a","keyId":"\#(testKeyId)",\#
            "proposedDeviceName":"Build Mac","publicKey":"\#(RecordingSigningKey.publicKey)","serialNumber":"SERIAL/0001"}
            """#)
        let server = RecordingEnrollmentServer(
            created: try tokenClaimCreated(bodyDigest: proofDigest),
            challenge: try challengeResponse(
                bodyDigest: "q8uxBQpT0EYXq4NsnTLuJzGlWEp6sBLfD0yf3xu2VL8", expectedPolicyKeyEpoch: nil),
            completions: [interactiveCompletionResponse(credentialState: "issued", expectedPolicyKeyEpoch: nil)])
        let identity = try #require(
            EnrollmentMacIdentity(serialNumber: "SERIAL/0001", hardwareUUID: "66666666-6666-4666-8666-66666666666A"))
        let pending = try await enrollmentClient(key: key, macIdentity: identity, server: server).beginManaged(
            token: Data(repeating: 7, count: 32), proposedDeviceName: "Build Mac")
        try await pending.provePreapproval()
        _ = try await pending.complete()

        let sent = await server.bodies.map { String(bytes: $0, encoding: .utf8) }
        try #require(sent.count == 4)
        let claim = #"""
            {"endpointUpdateVariant":"\#(buildVariant)","hardwareUuid":"66666666-6666-4666-8666-66666666666a",\#
            "messageType":"preauthorized-claim-initiation","preAuthorization":"BwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwc",\#
            "proposedDeviceName":"Build Mac","protocolVersion":2,"publicKey":"\#(RecordingSigningKey.publicKey)",\#
            "serialNumber":"SERIAL/0001"}
            """#
        #expect(sent[0] == claim)
        let proof = proofSubmission(bodyDigest: proofDigest, signature: await key.sentSignature(0))
        #expect(sent[1] == proof)
        try await expectMacCompletion(sent, key: key, proofDigest: proofDigest, hasPolicyKeyEpoch: false)
    }

    @Test("an interactive claim keeps its v2 claim and v1 commitment bytes")
    func interactiveClaimBytes() async throws {
        let key = try RecordingSigningKey()
        let claim = #"""
            {"endpointUpdateVariant":"\#(buildVariant)","messageType":"interactive-claim-initiation",\#
            "proposedDeviceName":"Build Mac","proposedPlacement":"engineering/macos","protocolVersion":2,\#
            "publicKey":"\#(RecordingSigningKey.publicKey)"}
            """#
        let server = RecordingEnrollmentServer(
            created: try createdResponse(bodyDigest: digest(Data(claim.utf8)), claimSecret: Data(0..<32)),
            challenge: try challengeResponse(bodyDigest: "q8uxBQpT0EYXq4NsnTLuJzGlWEp6sBLfD0yf3xu2VL8"),
            completions: [interactiveCompletionResponse(credentialState: "issued")])
        let pending = try await enrollmentClient(key: key, server: server)
            .begin(proposedDeviceName: "Build Mac", proposedPlacement: "engineering/macos")
        try await pending.provePreapproval()
        _ = try await pending.complete()

        let sent = await server.bodies.map { String(bytes: $0, encoding: .utf8) }
        try #require(sent.count == 4)
        #expect(sent[0] == claim)
        let proof = proofSubmission(bodyDigest: digest(Data(claim.utf8)), signature: await key.sentSignature(0))
        #expect(sent[1] == proof)
        try await expectMacCompletion(sent, key: key, proofDigest: digest(Data(claim.utf8)))
    }

    private func expectMacCompletion(
        _ sent: [String?], key: RecordingSigningKey, proofDigest: String, hasPolicyKeyEpoch: Bool = true
    ) async throws {
        #expect(sent[2] == #"{"homebrewPrefix":"/opt/homebrew","platform":"macos"}"#)
        let signature = await key.sentSignature(1)
        let submission = #"""
            {"bodyDigest":"q8uxBQpT0EYXq4NsnTLuJzGlWEp6sBLfD0yf3xu2VL8",\#
            "challenge":"QEFCQ0RFRkdISUpLTE1OT1BRUlNUVVZXWFlaW1xdXl8","challengeId":"123e4567-e89b-42d3-a456-426614174005",\#
            "deviceAuthorityVersion":1,"deviceId":"\#(testDeviceId)","expectedPolicyKeyEpoch":\#(hasPolicyKeyEpoch ? "1" : "null"),\#
            "homebrewPrefix":"/opt/homebrew","keyId":"\#(testKeyId)","messageType":"enrollment-commitment-submission",\#
            "platform":"macos","protocolVersion":1,"signature":"\#(signature)"}
            """#
        #expect(sent[3] == submission)
        let signed = await key.signed
        #expect(signed.map(\.purpose) == [.deviceAuthenticationV2, .deviceEnrollmentCommitmentV1])
        try #require(signed.count == 2)
        // The digest is the last frame. It names the build variant, so it is not a literal.
        let proofFrames = """
            001d627265776d646d2e6465766963652d61757468656e7469636174696f6e0001020010123e4567e89b42d3a456426614174000001965\
            6e726f6c6c6d656e742d6b65792d706f7373657373696f6e0020202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c\
            3d3e3f0010123e4567e89b42d3a4564266141740040010123e4567e89b42d3a4564266141740020010123e4567e89b42d3a45642661417\
            40030004504f5354001d2f6167656e742f76312f656e726f6c6c6d656e742f636f6d706c6574650008000000006a7066a0000800000000\
            6a7067cc0020
            """
        #expect(signed[0].hex == proofFrames + digestHex(proofDigest))
        let epochFrame = hasPolicyKeyEpoch ? "00080000000000000001" : "0000"
        let commitment = """
            0024627265776d646d2e6465766963652d656e726f6c6c6d656e742d636f6d6d69746d656e740001010010123e4567e89b42d3a4564266\
            141740000015656e726f6c6c6d656e742d636f6d6d69746d656e740020404142434445464748494a4b4c4d4e4f50515253545556575859\
            5a5b5c5d5e5f0010123e4567e89b42d3a4564266141740050010123e4567e89b42d3a4564266141740020010123e4567e89b42d3a45642\
            661417400300080000000000000001\(epochFrame)00056d61636f73000d2f6f70742f686f6d65627265770004504f5354001d\
            2f6167656e742f76312f656e726f6c6c6d656e742f636f6d706c6574650008000000006a7066a00008000000006a7067cc0020abcbb105\
            0a53d04617ab836c9d32ee2731a5584a7ab012df0f4c9fdf1bb654bf
            """
        #expect(signed[1].hex == commitment)
    }
}

let testUseId = "123e4567-e89b-42d3-a456-426614174007"
let buildVariant = BrewMDMAgentBuild.variant.rawValue

func projectionDigest(_ projection: String) -> String {
    digest(Data("brewmdm.pre-authorisation-proof-projection.v1\u{0}\(projection)".utf8))
}

private func digestHex(_ digest: String) -> String {
    let base64 = digest.replacing("-", with: "+").replacing("_", with: "/") + "="
    return (Data(base64Encoded: base64) ?? Data()).map { String(format: "%02x", $0) }.joined()
}

func proofSubmission(bodyDigest: String, signature: String) -> String {
    #"""
    {"bodyDigest":"\#(bodyDigest)","challenge":"ICEiIyQlJicoKSorLC0uLzAxMjM0NTY3ODk6Ozw9Pj8",\#
    "challengeId":"123e4567-e89b-42d3-a456-426614174004","deviceId":"\#(testDeviceId)","keyId":"\#(testKeyId)",\#
    "messageType":"proof-submission","protocolVersion":2,"signature":"\#(signature)"}
    """#
}

func tokenClaimCreated(bodyDigest: String) throws -> Data {
    try JSONSerialization.data(withJSONObject: [
        "messageType": "preauthorized-claim-created", "protocolVersion": 2, "instanceId": testInstanceId,
        "claimId": testClaimId, "authorizationUseId": testUseId,
        "claimSecret": DeviceAuthenticationProtocolV2.encodeCanonicalBase64URL(Data(0..<32)),
        "expiresAt": 1_785_751_800, "proofKind": "enrollment-key-possession",
        "challenge": "ICEiIyQlJicoKSorLC0uLzAxMjM0NTY3ODk6Ozw9Pj8", "challengeId": "123e4567-e89b-42d3-a456-426614174004",
        "deviceId": testDeviceId, "keyId": testKeyId, "method": "POST", "registeredRoute": "/agent/v1/enrollment/complete",
        "issuedAt": 1_785_751_200, "challengeExpiresAt": 1_785_751_500, "bodyDigest": bodyDigest,
    ])
}

private func enrollmentClient(
    key: RecordingSigningKey, macIdentity: EnrollmentMacIdentity? = nil, server: RecordingEnrollmentServer
) throws -> InteractiveDeviceEnrollmentClient {
    InteractiveDeviceEnrollmentClient(
        origin: try EnrollmentOrigin(#require(URL(string: "https://brewmdm.uk"))), signingKey: key,
        macIdentity: macIdentity, transport: server,
        platformPrefixValidator: TopologyOmittingPlatformPrefixValidator(),
        unixSeconds: { 1_785_751_200 }, idempotencyKey: { "enrollment-operation-0001" })
}

/// Signs with one fixed key and keeps what it was asked to sign. It has no custody of its own.
actor RecordingSigningKey: DeviceIdentitySigningKey {
    struct Request: Sendable {
        let purpose: DeviceIdentitySigningPurpose
        let message: Data
        var hex: String { message.map { String(format: "%02x", $0) }.joined() }
    }

    static let publicKey = "BG_wO5SSQc4drdQ1GeaWDgqFtBppoFwygQOqK84VlMoWPE91OlW_AdxT9sCwx-7ni0DG_30lqW4igrmJzvccFEo"
    private let key: P256.Signing.PrivateKey
    private(set) var signed = [Request]()
    private var signatures = [Data]()

    init() throws { key = try P256.Signing.PrivateKey(rawRepresentation: Data(repeating: 1, count: 32)) }

    func publicKeyX963() async throws -> Data { key.publicKey.x963Representation }

    func sign(_ message: Data, purpose: DeviceIdentitySigningPurpose) async throws -> Data {
        let signature = try key.signature(for: message).rawRepresentation
        signed.append(Request(purpose: purpose, message: message))
        signatures.append(signature)
        return signature
    }

    /// The signature in the form a request carries, or nothing if fewer were made.
    func sentSignature(_ index: Int) -> String {
        guard signatures.indices.contains(index) else { return "" }
        let encoded = DeviceAuthenticationProtocolV2.encodeCanonicalBase64URL(signatures[index])
        return (try? DeviceAuthenticationProtocolV2.normalizeP1363Signature(encoded)) ?? ""
    }
}

/// Gives fixed answers in order and keeps every body. It checks nothing, so each test does.
actor RecordingEnrollmentServer: EnrollmentHTTPTransport {
    private let createdStatus: Int
    private let created: Data
    private let challenge: Data
    /// Nil loses the answer after the server has acted.
    private var completions: [Data?]
    private(set) var bodies = [Data]()

    init(createdStatus: Int = 201, created: Data, challenge: Data = Data(), completions: [Data?] = []) {
        self.createdStatus = createdStatus
        self.created = created
        self.challenge = challenge
        self.completions = completions
    }

    func createClaim(body: Data) async throws -> EnrollmentHTTPResponse {
        bodies.append(body)
        return EnrollmentHTTPResponse(statusCode: createdStatus, retryAfter: nil, body: created)
    }

    func readerSelection(claimID _: String, claimSecret _: DeviceClaimSecret) async throws -> EnrollmentHTTPResponse {
        EnrollmentHTTPResponse(statusCode: 204, retryAfter: nil, body: Data())
    }

    func provePreapproval(body: Data, claimID _: String, claimSecret _: DeviceClaimSecret) async throws -> EnrollmentHTTPResponse {
        bodies.append(body)
        return EnrollmentHTTPResponse(statusCode: 204, retryAfter: nil, body: Data())
    }

    func claimChallenge(body: Data, claimID _: String, claimSecret _: DeviceClaimSecret) async throws -> EnrollmentHTTPResponse {
        bodies.append(body)
        return EnrollmentHTTPResponse(statusCode: 200, retryAfter: nil, body: challenge)
    }

    func completeEnrollment(
        body: Data, claimID _: String, claimSecret _: DeviceClaimSecret, idempotencyKey _: String
    ) async throws -> EnrollmentHTTPResponse {
        bodies.append(body)
        guard !completions.isEmpty, let answer = completions.removeFirst() else {
            throw EnrollmentHTTPTransportError.transportFailedPostDispatch
        }
        return EnrollmentHTTPResponse(statusCode: 200, retryAfter: nil, body: answer)
    }
}
