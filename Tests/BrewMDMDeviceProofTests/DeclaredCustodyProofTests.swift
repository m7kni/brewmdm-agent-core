import BrewMDMProtocol
import Foundation
import Testing

@testable import BrewMDMDeviceProof

#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

@Suite("proofs for a device that declares its custody")
struct DeclaredCustodyProofTests {
    @Test("every purpose the Linux signer admits has the same name here")
    func purposesMatchTheLinuxSigner() {
        for purpose in LinuxSignerPurposeV1.allCases {
            #expect(DeviceIdentitySigningPurpose(rawValue: purpose.rawValue) != nil, "\(purpose.rawValue)")
        }
    }

    @Test("a commitment is signed for its own revision only")
    func commitmentRevisions() async throws {
        let key = OneKeySigner()
        let envelope = try makeCommitment()
        let proof = try await DeviceIdentityProofBuilder(signingKey: key).makeProof(envelope: envelope)
        #expect(await key.purposes == [.deviceEnrollmentCommitmentV2])
        #expect(
            try DeviceEnrollmentCommitmentProtocolV2.verifySignature(
                publicKey: proof.publicKey, signature: proof.signature, envelope: envelope))

        // The v1 path refuses fields marked as v2, so neither can stand in for the other.
        await #expect(throws: DeviceIdentityError.invalidProof) {
            _ = try await DeviceIdentityProofBuilder(signingKey: key).makeProof(envelope: envelope.signedFields)
        }
        #expect(await key.purposes.count == 1)
    }

    @Test("a commitment that is not one row of the custody table is not signed")
    func refusesAnUnknownRow() async throws {
        let key = OneKeySigner()
        let envelope = DeviceEnrollmentCommitmentSignedEnvelopeV2(
            signedFields: try makeCommitment().signedFields, deviceIdentityCustody: "system-keychain-root-helper/v1")
        await #expect(throws: DeviceIdentityError.invalidProof) {
            _ = try await DeviceIdentityProofBuilder(signingKey: key).makeProof(envelope: envelope)
        }
        #expect(await key.purposes.isEmpty)
    }

    @Test("a binding record opens with the key that signed it, and no other key can make it")
    func bindingRecord() async throws {
        let key = OneKeySigner()
        let publicKey = DeviceAuthenticationProtocolV2.encodeCanonicalBase64URL(try await key.publicKeyX963())
        let binding = try makeBinding(publicKey: publicKey)
        let record = try await DeviceIdentityProofBuilder(signingKey: key).makeBindingRecord(binding)
        #expect(await key.purposes == [.deviceEnrollmentBindingV5])
        let context = DeviceEnrollmentBindingContextV5(
            origin: "https://brewmdm.uk", platform: "linux", deviceIdentityCustody: "root-key-file-root-signer/v1")
        let opened = try DeviceEnrollmentBindingProtocolV5.openRecord(record, publicKey: publicKey, context: context)
        #expect(opened == binding)

        await #expect(throws: DeviceIdentityError.invalidSignature) {
            _ = try await DeviceIdentityProofBuilder(signingKey: OneKeySigner()).makeBindingRecord(binding)
        }
    }

    private func makeCommitment() throws -> DeviceEnrollmentCommitmentSignedEnvelopeV2 {
        let challenge = #"""
            {"messageType":"enrollment-commitment-challenge","protocolVersion":2,\#
            "instanceId":"00112233-4455-6677-8899-aabbccddeeff","proofKind":"enrollment-commitment",\#
            "challenge":"AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8","challengeId":"11223344-5566-7788-99aa-bbccddeeff00",\#
            "deviceId":"22334455-6677-8899-aabb-ccddeeff0011","keyId":"33445566-7788-99aa-bbcc-ddeeff001122",\#
            "deviceAuthorityVersion":7,"expectedPolicyKeyEpoch":null,"platform":"linux",\#
            "homebrewPrefix":"/home/linuxbrew/.linuxbrew","method":"POST","registeredRoute":"/agent/v1/enrollment/complete",\#
            "issuedAt":1785888000,"expiresAt":1785888300,"bodyDigest":"ICEiIyQlJicoKSorLC0uLzAxMjM0NTY3ODk6Ozw9Pj8",\#
            "deviceIdentityCustody":"root-key-file-root-signer/v1"}
            """#
        return try DeviceEnrollmentCommitmentProtocolV2.decodeChallengeTransport(Data(challenge.utf8))
    }

    private func makeBinding(publicKey: String) throws -> DeviceEnrollmentBindingV5 {
        let keyBytes = try DeviceAuthenticationProtocolV2.validateP256PublicKey(publicKey)
        let fingerprint = DeviceAuthenticationProtocolV2.encodeCanonicalBase64URL(Data(SHA256.hash(data: keyBytes)))
        let binding = #"""
            {"protocolVersion":5,"origin":"https://brewmdm.uk","instanceId":"00112233-4455-6677-8899-aabbccddeeff",\#
            "claimId":"44556677-8899-aabb-ccdd-eeff00112233","deviceId":"22334455-6677-8899-aabb-ccddeeff0011",\#
            "keyId":"33445566-7788-99aa-bbcc-ddeeff001122","deviceKeyFingerprint":"\#(fingerprint)",\#
            "deviceAuthorityVersion":7,"expectedPolicyKeyEpoch":null,"platform":"linux",\#
            "deviceIdentityCustody":"root-key-file-root-signer/v1","homebrewPrefix":"/home/linuxbrew/.linuxbrew",\#
            "approvalSource":"preauthorized"}
            """#
        return try JSONDecoder().decode(DeviceEnrollmentBindingV5.self, from: Data(binding.utf8))
    }
}

private actor OneKeySigner: DeviceIdentitySigningKey {
    private let key = P256.Signing.PrivateKey()
    private(set) var purposes = [DeviceIdentitySigningPurpose]()

    func publicKeyX963() async throws -> Data { key.publicKey.x963Representation }

    func sign(_ message: Data, purpose: DeviceIdentitySigningPurpose) async throws -> Data {
        purposes.append(purpose)
        return try key.signature(for: message).rawRepresentation
    }
}
