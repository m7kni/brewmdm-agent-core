import BrewMDMDeviceProof
import BrewMDMProtocol
import Foundation
import Testing

@testable import BrewMDMEnrollmentCore

/// The records a Linux device sends and reads. Expected bytes were worked out from the protocol
/// documents, not copied from this code's output.
@Suite("enrolment of a device that declares its custody")
struct EnrollmentDeclaredCustodyTests {
    @Test("a Linux device names its platform in every record and gets a binding to keep")
    func completesWithDeclaredCustody() async throws {
        let key = try RecordingSigningKey()
        let server = RecordingEnrollmentServer(
            created: try tokenClaimCreated(bodyDigest: linuxProofDigest), challenge: try linuxChallenge(),
            completions: [try linuxCompletion()])
        let pending = try await client(key: key, server: server).beginManaged(token: token, proposedDeviceName: "Build host")
        try await pending.provePreapproval()
        let result = try await pending.complete()

        let sent = await server.bodies.map { String(bytes: $0, encoding: .utf8) }
        try #require(sent.count == 4)
        let claim = #"""
            {"deviceIdentityCustody":"root-key-file-root-signer/v1","endpointUpdateVariant":"\#(buildVariant)",\#
            "messageType":"preauthorized-claim-initiation","platform":"linux",\#
            "preAuthorization":"BwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwc","proposedDeviceName":"Build host",\#
            "protocolVersion":3,"publicKey":"\#(RecordingSigningKey.publicKey)"}
            """#
        #expect(sent[0] == claim)
        let proof = proofSubmission(bodyDigest: linuxProofDigest, signature: await key.sentSignature(0))
        #expect(sent[1] == proof)
        #expect(sent[2] == linuxProposal)
        let signature = await key.sentSignature(1)
        let submission = #"""
            {"bodyDigest":"\#(linuxProposalDigest)",\#
            "challenge":"QEFCQ0RFRkdISUpLTE1OT1BRUlNUVVZXWFlaW1xdXl8","challengeId":"123e4567-e89b-42d3-a456-426614174005",\#
            "deviceAuthorityVersion":1,"deviceId":"\#(testDeviceId)",\#
            "deviceIdentityCustody":"root-key-file-root-signer/v1","expectedPolicyKeyEpoch":1,\#
            "homebrewPrefix":"/home/linuxbrew/.linuxbrew","keyId":"\#(testKeyId)",\#
            "messageType":"enrollment-commitment-submission","platform":"linux","protocolVersion":2,"signature":"\#(signature)"}
            """#
        #expect(sent[3] == submission)

        #expect(result.credentialState == .issued)
        let credential = try #require(result.sessionCredential)
        #expect(credential.withUnsafeBytes { Data($0) } == Data(96..<128))
        #expect(result.approvalProvenance == .organisationalAuthorisation)
        #expect(result.platformPrefix.platform == "linux")
        #expect(result.receipt.deviceName == "Build host")
        // The token fixes the placement, so only the receipt can report it.
        #expect(result.receipt.placement == "engineering/linux")
        #expect(result.receipt.enrolledAt == "2026-08-03T10:00:00.000Z")

        let binding = try #require(result.localBinding)
        let record = try await DeviceIdentityProofBuilder(signingKey: key).makeBindingRecord(binding)
        let context = try EnrollmentDeclaredCustody.linuxRootSigner.bindingContext(origin: origin())
        let opened = try DeviceEnrollmentBindingProtocolV5.openRecord(
            record, publicKey: RecordingSigningKey.publicKey, context: context)
        #expect(opened == binding)

        let signed = await key.signed
        #expect(signed.map(\.purpose) == [.deviceAuthenticationV2, .deviceEnrollmentCommitmentV2, .deviceEnrollmentBindingV5])
        let commitmentBytes = """
            0024627265776d646d2e6465766963652d656e726f6c6c6d656e742d636f6d6d69746d656e740001020010123e4567e89b42d3a4564266\
            141740000015656e726f6c6c6d656e742d636f6d6d69746d656e740020404142434445464748494a4b4c4d4e4f50515253545556575859\
            5a5b5c5d5e5f0010123e4567e89b42d3a4564266141740050010123e4567e89b42d3a4564266141740020010123e4567e89b42d3a45642\
            6614174003000800000000000000010008000000000000000100056c696e7578001c726f6f742d6b65792d66696c652d726f6f742d7369\
            676e65722f7631001a2f686f6d652f6c696e7578627265772f2e6c696e7578627265770004504f5354001d2f6167656e742f76312f656e\
            726f6c6c6d656e742f636f6d706c6574650008000000006a7066a00008000000006a7067cc0020ea911c0efa783db2ecfdba094328db4e\
            aacff2022ccd2d99305845fc8ccc0350
            """
        let bindingBytes = """
            001a627265776d646d2e656e726f6c6c6d656e742d62696e64696e67000105001268747470733a2f2f627265776d646d2e756b0010123e\
            4567e89b42d3a4564266141740000010123e4567e89b42d3a4564266141740010010123e4567e89b42d3a4564266141740020010123e45\
            67e89b42d3a4564266141740030020256b1be32745d1d1c9d49121cc87bc451c4f2dfa756d89b4c910afaeb6258ae00008000000000000\
            00010008000000000000000100056c696e7578001c726f6f742d6b65792d66696c652d726f6f742d7369676e65722f7631001a2f686f6d\
            652f6c696e7578627265772f2e6c696e757862726577000d707265617574686f72697a6564
            """
        try #require(signed.count == 3)
        #expect(signed[1].hex == commitmentBytes)
        #expect(signed[2].hex == bindingBytes)
        // The Linux signer decides with this check, so every request has to pass it.
        for request in signed {
            let admitted = try LinuxSignerProtocolV1.requireAdmissible(
                purpose: request.purpose.rawValue, signedBytes: request.message, publicKey: RecordingSigningKey.publicKey)
            #expect(admitted.rawValue == request.purpose.rawValue)
        }
    }

    @Test("a lost completion is sent again unchanged and still gives the binding")
    func lostCompletionKeepsTheBinding() async throws {
        let server = RecordingEnrollmentServer(
            created: try tokenClaimCreated(bodyDigest: linuxProofDigest), challenge: try linuxChallenge(),
            completions: [nil, try linuxCompletion(state: "not-reissued")])
        let pending = try await client(server: server).beginManaged(token: token, proposedDeviceName: "Build host")
        try await pending.provePreapproval()
        await #expect(throws: EnrollmentTransportError.retryable(.completion)) { _ = try await pending.complete() }
        let result = try await pending.complete()

        #expect(result.credentialState == .notReissued)
        #expect(result.sessionCredential == nil)
        #expect(result.localBinding?.claimId == testClaimId)
        let sent = await server.bodies
        try #require(sent.count == 5)
        #expect(sent[3] == sent[4])
    }

    @Test("a claim the server recorded without the platform is not proved", arguments: [200, 201])
    func refusesADigestWithoutThePlatform(_ status: Int) async throws {
        let macDigest = projectionDigest(
            #"""
            {"authorizationUseId":"\#(testUseId)","challengeId":"123e4567-e89b-42d3-a456-426614174004",\#
            "claimId":"\#(testClaimId)","deviceId":"\#(testDeviceId)","endpointUpdateVariant":"\#(buildVariant)",\#
            "keyId":"\#(testKeyId)","proposedDeviceName":"Build host","publicKey":"\#(RecordingSigningKey.publicKey)"}
            """#)
        let key = try RecordingSigningKey()
        let server = RecordingEnrollmentServer(createdStatus: status, created: try tokenClaimCreated(bodyDigest: macDigest))
        let enrolment = try client(key: key, server: server)
        await #expect(throws: EnrollmentTransportError.retryable(.preapproval)) {
            _ = try await enrolment.beginManaged(token: token, proposedDeviceName: "Build host")
        }
        #expect(await key.signed.isEmpty)
        #expect(await server.bodies.count == 1)
    }

    @Test("a claim the server answers again is accepted when it names the platform")
    func acceptsAReplayedClaim() async throws {
        let key = try RecordingSigningKey()
        let server = RecordingEnrollmentServer(createdStatus: 200, created: try tokenClaimCreated(bodyDigest: linuxProofDigest))
        let pending = try await client(key: key, server: server).beginManaged(token: token, proposedDeviceName: "Build host")
        try await pending.provePreapproval()
        #expect(await key.signed.count == 1)
    }

    @Test("a refused token is reported and never tried again as a Mac")
    func refusalNeverFallsBack() async throws {
        let refusal = #"{"messageType":"preauthorized-claim-refused","protocolVersion":2,"reason":"authorization-refused"}"#
        let server = RecordingEnrollmentServer(createdStatus: 403, created: Data(refusal.utf8))
        let enrolment = try client(server: server)
        await #expect(throws: EnrollmentTransportError.tokenRefused) {
            _ = try await enrolment.beginManaged(token: token, proposedDeviceName: "Build host")
        }
        #expect(await server.bodies.count == 1)
    }

    @Test("a challenge for another revision, custody or proposal is not signed", arguments: ChallengeFault.allCases)
    func refusesAnotherChallenge(_ fault: ChallengeFault) async throws {
        let answer: Data
        switch fault {
        case .revisionOne:
            // The digest of the proposal without a custody, so only the revision can refuse it.
            answer = try challengeResponse(
                bodyDigest: "eMhVLiX3me4luhXKWf34-ZNjzgOMnoxW3QeNZ1VoDfY", platform: "linux",
                homebrewPrefix: "/home/linuxbrew/.linuxbrew")
        case .macCustody: answer = try linuxChallenge(macRow)
        case .anotherProposal: answer = try linuxChallenge(["bodyDigest": digest(canonicalMacOSProposal)])
        case .anotherInstance: answer = try linuxChallenge(["instanceId": testClaimId])
        case .anotherDevice: answer = try linuxChallenge(["deviceId": testKeyId])
        case .anotherKey: answer = try linuxChallenge(["keyId": testDeviceId])
        case .expired: answer = try linuxChallenge(["issuedAt": 1_785_750_000, "expiresAt": 1_785_750_300])
        }
        let key = try RecordingSigningKey()
        let server = RecordingEnrollmentServer(
            created: try tokenClaimCreated(bodyDigest: linuxProofDigest), challenge: answer,
            completions: [try linuxCompletion()])
        let pending = try await client(key: key, server: server).beginManaged(token: token, proposedDeviceName: "Build host")
        try await pending.provePreapproval()
        await #expect(throws: EnrollmentTransportError.terminal) { _ = try await pending.complete() }
        #expect(await key.signed.count == 1)
        #expect(await server.bodies.count == 3)
    }

    @Test("a receipt that does not repeat the claim gives no credential and no binding", arguments: ReceiptFault.allCases)
    func refusesAnotherReceipt(_ fault: ReceiptFault) async throws {
        let answer: Data
        switch fault {
        case .revisionOne:
            // It agrees with the claim in every field, so only the revision can refuse it.
            answer = interactiveCompletionResponse(credentialState: "issued", deviceName: "Build host")
        case .macCustody: answer = try linuxCompletion(macRow)
        case .anotherClaim: answer = try linuxCompletion(["claimId": testKeyId])
        case .anotherKey: answer = try linuxCompletion(["keyId": testDeviceId])
        case .anotherName: answer = try linuxCompletion(["deviceName": "Another host"])
        case .anotherEpoch: answer = try linuxCompletion(["expectedPolicyKeyEpoch": 2])
        }
        let server = RecordingEnrollmentServer(
            created: try tokenClaimCreated(bodyDigest: linuxProofDigest), challenge: try linuxChallenge(), completions: [answer])
        let pending = try await client(server: server).beginManaged(token: token, proposedDeviceName: "Build host")
        try await pending.provePreapproval()
        await #expect(throws: EnrollmentTransportError.terminal) { _ = try await pending.complete() }
        #expect(await server.bodies.count == 4)
    }

    @Test("a prefix check for a Mac ends a Linux enrolment before the challenge")
    func refusesTheOtherPlatformsPrefix() async throws {
        let server = RecordingEnrollmentServer(created: try tokenClaimCreated(bodyDigest: linuxProofDigest))
        let pending = try await client(server: server, validator: TopologyOmittingPlatformPrefixValidator())
            .beginManaged(token: token, proposedDeviceName: "Build host")
        try await pending.provePreapproval()
        await #expect(throws: EnrollmentTransportError.terminal) { _ = try await pending.complete() }
        #expect(await server.bodies.count == 2)
    }

    @Test("an interactive claim is refused, because it would claim to be a Mac")
    func interactiveClaimSendsNothing() async throws {
        let server = RecordingEnrollmentServer(created: Data())
        let enrolment = try client(server: server)
        await #expect(throws: EnrollmentTransportError.invalidInput) {
            _ = try await enrolment.begin(proposedDeviceName: "Build host", proposedPlacement: nil)
        }
        #expect(await server.bodies.isEmpty)
    }

    @Test("an origin the binding cannot hold is refused before anything is sent")
    func unusableOriginSendsNothing() async throws {
        let server = RecordingEnrollmentServer(created: Data())
        let enrolment = try client(server: server, origin: "https://BREWMDM.uk")
        await #expect(throws: EnrollmentTransportError.invalidInput) {
            _ = try await enrolment.beginManaged(token: token, proposedDeviceName: "Build host")
        }
        #expect(await server.bodies.isEmpty)
    }

    enum ChallengeFault: CaseIterable, Sendable {
        case revisionOne, macCustody, anotherProposal, anotherInstance, anotherDevice, anotherKey, expired
    }
    enum ReceiptFault: CaseIterable, Sendable { case revisionOne, macCustody, anotherClaim, anotherKey, anotherName, anotherEpoch }

    private func origin(_ text: String = "https://brewmdm.uk") throws -> EnrollmentOrigin {
        try EnrollmentOrigin(#require(URL(string: text)))
    }

    private func client(
        key: RecordingSigningKey? = nil, server: RecordingEnrollmentServer,
        validator: any EnrollmentPlatformPrefixValidationProviding = LinuxPrefixValidator(),
        origin text: String = "https://brewmdm.uk"
    ) throws -> InteractiveDeviceEnrollmentClient {
        InteractiveDeviceEnrollmentClient(
            origin: try origin(text), signingKey: try key ?? RecordingSigningKey(), custody: .linuxRootSigner,
            transport: server, platformPrefixValidator: validator,
            unixSeconds: { 1_785_751_200 }, idempotencyKey: { "enrollment-operation-0001" })
    }
}

private let token = Data(repeating: 7, count: 32)
private let linuxProposal =
    #"{"deviceIdentityCustody":"root-key-file-root-signer/v1","homebrewPrefix":"/home/linuxbrew/.linuxbrew","platform":"linux"}"#
private let linuxProposalDigest = "6pEcDvp4PbLs_boJQyjbTqrP8gIszS2ZMFhF_IzMA1A"
private let linuxProofDigest = projectionDigest(
    #"""
    {"authorizationUseId":"\#(testUseId)","challengeId":"123e4567-e89b-42d3-a456-426614174004",\#
    "claimId":"\#(testClaimId)","deviceId":"\#(testDeviceId)",\#
    "deviceIdentityCustody":"root-key-file-root-signer/v1","endpointUpdateVariant":"\#(buildVariant)",\#
    "keyId":"\#(testKeyId)","platform":"linux","proposedDeviceName":"Build host",\#
    "publicKey":"\#(RecordingSigningKey.publicKey)"}
    """#)
/// The other valid row of the custody table, so only the held claim can refuse it.
private let macRow = [
    "platform": "macos", "deviceIdentityCustody": "system-keychain-root-helper/v1", "homebrewPrefix": "/opt/homebrew",
]

private func linuxChallenge(_ changes: [String: Any] = [:]) throws -> Data {
    let fields: [String: Any] = [
        "messageType": "enrollment-commitment-challenge", "protocolVersion": 2, "instanceId": testInstanceId,
        "proofKind": "enrollment-commitment", "challenge": "QEFCQ0RFRkdISUpLTE1OT1BRUlNUVVZXWFlaW1xdXl8",
        "challengeId": "123e4567-e89b-42d3-a456-426614174005", "deviceId": testDeviceId, "keyId": testKeyId,
        "deviceAuthorityVersion": 1, "expectedPolicyKeyEpoch": 1, "platform": "linux",
        "deviceIdentityCustody": "root-key-file-root-signer/v1", "homebrewPrefix": "/home/linuxbrew/.linuxbrew",
        "method": "POST", "registeredRoute": "/agent/v1/enrollment/complete", "issuedAt": 1_785_751_200,
        "expiresAt": 1_785_751_500, "bodyDigest": linuxProposalDigest,
    ]
    return try JSONSerialization.data(withJSONObject: fields.merging(changes) { _, new in new })
}

private func linuxCompletion(_ changes: [String: Any] = [:], state: String = "issued") throws -> Data {
    let receipt: [String: Any] = [
        "protocolVersion": 2, "instanceId": testInstanceId, "claimId": testClaimId, "deviceId": testDeviceId,
        "keyId": testKeyId, "sessionId": "123e4567-e89b-42d3-a456-426614174006", "deviceName": "Build host",
        "placement": "engineering/linux", "deviceAuthorityVersion": 1, "expectedPolicyKeyEpoch": 1,
        "platform": "linux", "deviceIdentityCustody": "root-key-file-root-signer/v1",
        "homebrewPrefix": "/home/linuxbrew/.linuxbrew", "enrolledAt": 1_785_751_200,
        "sessionIdleExpiresAt": 1_785_751_500, "sessionAbsoluteExpiresAt": 1_785_752_100,
    ]
    var answer: [String: Any] = ["credentialState": state, "receipt": receipt.merging(changes) { _, new in new }]
    if state == "issued" {
        let session: [String: Any] = [
            "messageType": "device-session", "protocolVersion": 2, "authorizationScheme": "Bearer",
            "sessionToken": DeviceAuthenticationProtocolV2.encodeCanonicalBase64URL(Data(96..<128)),
            "issuedAt": 1_785_751_200, "idleExpiresAt": 1_785_751_500, "expiresAt": 1_785_752_100,
        ]
        answer["session"] = session
    }
    return try JSONSerialization.data(withJSONObject: answer)
}

private struct LinuxPrefixValidator: EnrollmentPlatformPrefixValidationProviding {
    func beginValidation() throws -> EnrollmentPlatformPrefixValidation {
        let binding = try EnrollmentPlatformPrefixBinding(platform: "linux", homebrewPrefix: "/home/linuxbrew/.linuxbrew")
        return try EnrollmentPlatformPrefixValidation(
            binding: binding, canonicalProposal: binding.canonicalProposalData(), recheck: {})
    }
}
