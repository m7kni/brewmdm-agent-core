import BrewMDMDeviceReporting
import BrewMDMProtocol
import Foundation
import Testing

#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

private let referenceTime: UInt64 = 1_785_744_000

/// An independent, temporary policy authority for the enrolled test device.
private struct PreviewAuthority {
    let device: DeviceEnrollmentBindingV5
    let key = P256.Signing.PrivateKey()

    private func sign(_ data: Data) throws -> String {
        try DeviceAuthenticationProtocolV2.normalizeP1363Signature(
            EffectivePolicyProtocolV2.encodeCanonicalBase64URL(key.signature(for: data).rawRepresentation))
    }

    func bootstrap() throws -> Data {
        let point = EffectivePolicyProtocolV2.encodeCanonicalBase64URL(key.publicKey.x963Representation)
        var value = PolicyTrustBootstrapV2(
            instanceId: device.instanceId, deviceId: device.deviceId, deviceKeyFingerprint: device.deviceKeyFingerprint,
            deviceAuthorityVersion: device.deviceAuthorityVersion, canonicalOrigin: device.origin, policyKeyEpoch: 1,
            policyRootPublicKey: point, policyRootFingerprint: try EffectivePolicyProtocolV2.keyFingerprint(point),
            signature: try sign(Data()))
        value.signature = try sign(EffectivePolicyProtocolV2.buildBootstrapBytes(value))
        return try JSONEncoder().encode(value)
    }

    func policy(
        version: Int = 12, issued: UInt64 = referenceTime, target: String? = nil, cask: Bool = false, indirect: Bool = false, assigned: Bool = false
    ) throws -> Data {
        let rules = EffectivePolicyRulesV2(admission: .open, allowed: [], required: ["homebrew/core/git"], prohibited: ["homebrew/core/tree"])
        let empty = EffectivePolicyRulesV2(admission: .open, allowed: [], required: cask ? ["homebrew/cask/app"] : [], prohibited: [])
        let terms = EffectivePolicyPayloadV2(
            formulae: rules, casks: empty, forbiddenLicences: ["MIT"],
            forbiddenPackages: indirect ? [.init(kind: .cask, identity: "homebrew/cask/other")] : nil,
            allowedTaps: ["example/tools"],
            upgradeSafety: .init(quietHours: .init(startMinute: 60, endMinute: 120, timeZone: "Europe/London"), packages: []))
        let data = try EffectivePolicyProtocolV2.canonicalPayloadBytes(terms)
        var envelope = EffectivePolicyEnvelopeV2(
            instanceId: device.instanceId, deviceId: target ?? device.deviceId, baselineRevision: 1, effectiveRevision: 3,
            signingKeyEpoch: 1, issuedAt: issued, payload: terms,
            canonicalPayloadSha256: EffectivePolicyProtocolV2.encodeCanonicalBase64URL(Data(SHA256.hash(data: data))),
            canonicalPayloadLength: UInt64(data.count), signatures: [.init(epoch: 1, signature: try sign(Data()))])
        if version == 2 {
            envelope.signatures[0].signature = try sign(EffectivePolicyProtocolV2.buildSignedBytes(envelope))
            return try JSONEncoder().encode(envelope)
        }
        let encoded = try JSONEncoder().encode(envelope)
        var fields = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var payload = try #require(fields["payload"] as? [String: Any])
        if version != 3 {
            payload["versionCeilings"] = [["package": ["kind": "formula", "identity": "homebrew/core/git"], "maximumVersion": "2.45"]]
        }
        if assigned {
            payload["versionLockAssignment"] =
                [
                    "schemaId": "urn:brewmdm:protocol:version-lock-assignment:v1", "schemaVersion": 1,
                    "semantic": "advisory-desired-state", "requiredConsumerCapability": VersionLockProtocolV1.capability,
                    "effectiveRevision": 3, "manifestDigest": String(repeating: "a", count: 64), "snapshotId": "snapshot",
                    "issuedAt": "2026-08-03T06:00:00Z",
                ] as [String: Any]
        }
        payload["schemaRevision"] = "brewmdm.effective-policy/v\(version)"
        if version == 12 {
            payload["tapTrust"] = []
            payload["versionLockProjection"] = "none"
        }
        fields["payload"] = payload
        fields["schemaId"] = "urn:brewmdm:protocol:effective-policy:v\(version)"
        fields["protocolVersion"] = version
        let capabilities: Set<String> = [VersionLockProtocolV1.capability, versionCeilingsEnforcementCapabilityV1]
        if version == 3 {
            var value = try JSONDecoder().decode(EffectivePolicyEnvelopeV3.self, from: JSONSerialization.data(withJSONObject: fields))
            let bytes = try VersionLockProtocolV1.canonicalEffectivePolicyPayloadV3(value.payload)
            value.canonicalPayloadLength = UInt64(bytes.count)
            value.canonicalPayloadSha256 = EffectivePolicyProtocolV2.encodeCanonicalBase64URL(Data(SHA256.hash(data: bytes)))
            value.signatures[0].signature = try sign(VersionLockProtocolV1.buildEffectivePolicySignedBytesV3(value, capabilities: capabilities))
            return try JSONEncoder().encode(value)
        }
        if version == 4 {
            var value = try JSONDecoder().decode(EffectivePolicyEnvelopeV4.self, from: JSONSerialization.data(withJSONObject: fields))
            let bytes = try EffectivePolicyProtocolV4.canonicalEffectivePolicyPayloadV4(value.payload)
            value.canonicalPayloadLength = UInt64(bytes.count)
            value.canonicalPayloadSha256 = EffectivePolicyProtocolV2.encodeCanonicalBase64URL(Data(SHA256.hash(data: bytes)))
            value.signatures[0].signature = try sign(EffectivePolicyProtocolV4.buildEffectivePolicySignedBytesV4(value, capabilities: capabilities))
            return try JSONEncoder().encode(value)
        }
        fields["signatures"] = []
        let raw = try JSONSerialization.data(withJSONObject: fields)
        if version == 11 {
            var value = try JSONDecoder().decode(EffectivePolicyEnvelopeV11.self, from: raw)
            let bytes = try EffectivePolicyProtocolV11.canonicalPayload(value.payload)
            value.canonicalPayloadLength = UInt64(bytes.count)
            value.canonicalPayloadSha256 = EffectivePolicyProtocolV2.encodeCanonicalBase64URL(Data(SHA256.hash(data: bytes)))
            let signed = try EffectivePolicyProtocolV11.signingInput(value, capabilities: ScriptAuthorityV3.readerSet)
            value.signatures = [.init(epoch: 1, signature: try sign(signed))]
            return try EffectivePolicyProtocolV11.encode(value, capabilities: ScriptAuthorityV3.readerSet)
        }
        var value = try JSONDecoder().decode(EffectivePolicyEnvelopeV12.self, from: raw)
        let bytes = try EffectivePolicyProtocolV12.canonicalPayload(value.payload)
        value.canonicalPayloadLength = UInt64(bytes.count)
        value.canonicalPayloadSha256 = EffectivePolicyProtocolV2.encodeCanonicalBase64URL(Data(SHA256.hash(data: bytes)))
        let signed = try EffectivePolicyProtocolV12.signingInput(value, capabilities: CombinedPolicyV12.readerSet)
        value.signatures = [.init(epoch: 1, signature: try sign(signed))]
        return try EffectivePolicyProtocolV12.encode(value, capabilities: CombinedPolicyV12.readerSet)
    }
}

@Suite("Signed offline package policy")
struct SignedPolicyPreviewTests {
    private func binding(fingerprint: UInt8 = 1) throws -> DeviceEnrollmentBindingV5 {
        let digest = DeviceAuthenticationProtocolV2.encodeCanonicalBase64URL(Data(repeating: fingerprint, count: 32))
        let json = #"""
            {"protocolVersion":5,"origin":"https://mdm.example.com","instanceId":"00112233-4455-6677-8899-aabbccddeeff",
            "claimId":"44556677-8899-aabb-ccdd-eeff00112233","deviceId":"22334455-6677-8899-aabb-ccddeeff0011",
            "keyId":"33445566-7788-99aa-bbcc-ddeeff001122","deviceKeyFingerprint":"\#(digest)",
            "deviceAuthorityVersion":7,"expectedPolicyKeyEpoch":1,"platform":"linux",
            "deviceIdentityCustody":"root-key-file-root-signer/v1","homebrewPrefix":"/home/linuxbrew/.linuxbrew",
            "approvalSource":"preauthorized"}
            """#
        return try JSONDecoder().decode(DeviceEnrollmentBindingV5.self, from: Data(json.utf8))
    }

    @Test("A v2 operation binds the verified signed bytes and compact signature list")
    func operationIdentity() throws {
        let device = try binding()
        let authority = PreviewAuthority(device: device)
        let context = PolicyTrustBootstrapContextV2(
            instanceId: device.instanceId, deviceId: device.deviceId, activeDeviceKeyFingerprint: device.deviceKeyFingerprint,
            deviceAuthorityVersion: device.deviceAuthorityVersion, canonicalOrigin: device.origin, expectedPolicyKeyEpoch: 1)
        let pinned = try EffectivePolicyProtocolV2.verifyBootstrap(EffectivePolicyProtocolV2.decodeBootstrap(from: authority.bootstrap()), context: context)
        let bytes = try authority.policy(version: 2)
        var envelope = try EffectivePolicyProtocolV2.decodeEffectivePolicyEnvelope(from: bytes)
        let signatures = #"[{"epoch":1,"signature":"\#(envelope.signatures[0].signature)"}]"#
        let input = try EffectivePolicyProtocolV2.buildSignedBytes(envelope) + Data(signatures.utf8)
        let expected = EffectivePolicyProtocolV2.encodeCanonicalBase64URL(Data(SHA256.hash(data: input)))
        let formatted = try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: bytes), options: [.prettyPrinted, .sortedKeys])
        for wire in [bytes, formatted] {
            let verified = try VerifiedPolicyV2.authenticate(wire, pinned: pinned, now: referenceTime)
            #expect(verified.envelope == envelope)
            #expect(verified.identity == PolicyIdentityV1(effectiveRevision: 3, authenticatedEnvelopeDigest: expected))
        }

        let wrongKey = try PreviewAuthority(device: device).policy(version: 2)
        let wrongDevice = try authority.policy(version: 2, target: device.instanceId)
        envelope.effectiveRevision += 1
        let tampered = try JSONEncoder().encode(envelope)
        envelope.signatures = []
        let unsigned = try JSONEncoder().encode(envelope)
        for invalid in [wrongKey, wrongDevice, tampered, unsigned, try authority.policy(version: 2, issued: referenceTime + 1)] {
            #expect(throws: EffectivePolicyProtocolError.self) {
                _ = try VerifiedPolicyV2.authenticate(invalid, pinned: pinned, now: referenceTime)
            }
        }
    }

    @Test("Operation terms and identity come from the same authenticated policy", arguments: [2, 3, 4])
    func operationTerms(version: Int) throws {
        let device = try binding()
        let authority = PreviewAuthority(device: device)
        let context = PolicyTrustBootstrapContextV2(
            instanceId: device.instanceId, deviceId: device.deviceId, activeDeviceKeyFingerprint: device.deviceKeyFingerprint,
            deviceAuthorityVersion: device.deviceAuthorityVersion, canonicalOrigin: device.origin, expectedPolicyKeyEpoch: 1)
        let pinned = try EffectivePolicyProtocolV2.verifyBootstrap(EffectivePolicyProtocolV2.decodeBootstrap(from: authority.bootstrap()), context: context)
        let bytes = try authority.policy(version: version, indirect: true, assigned: version != 2)
        let policy = try VerifiedOperationPolicy.authenticate(bytes, pinned: pinned, now: referenceTime)
        #expect(policy.protocolVersion == UInt64(version))
        #expect(policy.baselineRevision == 1)
        #expect(policy.issuedAt == referenceTime)
        #expect(policy.signingKeyEpoch == 1)
        #expect(policy.payload.formulae.required == ["homebrew/core/git"])
        #expect(policy.payload.forbiddenPackages == [.init(kind: .cask, identity: "homebrew/cask/other")])
        #expect(policy.upgradeSafety?.quietHours.startMinute == 60)
        #expect(policy.versionCeilings?.first?.maximumVersion == (version == 4 ? "2.45" : nil))
        #expect(policy.versionLockAssignment?.snapshotId == (version == 2 ? nil : "snapshot"))
        #expect(policy.versionLockAssignment?.manifestDigest == (version == 2 ? nil : String(repeating: "a", count: 64)))

        let capabilities: Set<String> = [VersionLockProtocolV1.capability, versionCeilingsEnforcementCapabilityV1]
        let signed: Data
        switch version {
        case 2:
            signed = try EffectivePolicyProtocolV2.buildSignedBytes(EffectivePolicyProtocolV2.decodeEffectivePolicyEnvelope(from: bytes))
        case 3:
            let envelope = try VersionLockProtocolV1.decodeEffectivePolicyV3(bytes, capabilities: capabilities)
            signed = try VersionLockProtocolV1.buildEffectivePolicySignedBytesV3(envelope, capabilities: capabilities)
        default:
            let envelope = try EffectivePolicyProtocolV4.decodeEffectivePolicyV4(bytes, capabilities: capabilities)
            signed = try EffectivePolicyProtocolV4.buildEffectivePolicySignedBytesV4(envelope, capabilities: capabilities)
        }
        var wire = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let signatures = try JSONSerialization.data(withJSONObject: #require(wire["signatures"]), options: [.sortedKeys, .withoutEscapingSlashes])
        let expected = EffectivePolicyProtocolV2.encodeCanonicalBase64URL(Data(SHA256.hash(data: signed + signatures)))
        #expect(policy.identity == PolicyIdentityV1(effectiveRevision: 3, authenticatedEnvelopeDigest: expected))

        let otherEpoch = PolicyPinnedTrustV2(
            instanceId: pinned.instanceId, deviceId: pinned.deviceId, policyKeyEpoch: 2,
            policyRootPublicKey: pinned.policyRootPublicKey, policyRootFingerprint: pinned.policyRootFingerprint)
        #expect(throws: EffectivePolicyProtocolError.invalidTrust) {
            _ = try VerifiedOperationPolicy.authenticate(bytes, pinned: otherEpoch, now: referenceTime)
        }
        var wrongTrust = pinned
        wrongTrust.policyRootFingerprint = device.deviceKeyFingerprint
        #expect(throws: EffectivePolicyProtocolError.invalidTrust) {
            _ = try VerifiedOperationPolicy.authenticate(bytes, pinned: wrongTrust, now: referenceTime)
        }
        #expect(throws: EffectivePolicyProtocolError.invalidTrust) {
            _ = try VerifiedOperationPolicy.authenticate(bytes, pinned: pinned, now: referenceTime - 1)
        }
        var changed = wire
        changed["baselineRevision"] = 2
        let tampered = try JSONSerialization.data(withJSONObject: changed)
        #expect(throws: EffectivePolicyProtocolError.invalidSignature) {
            _ = try VerifiedOperationPolicy.authenticate(tampered, pinned: pinned, now: referenceTime)
        }
        wire["protocolVersion"] = 99
        let newer = try JSONSerialization.data(withJSONObject: wire)
        for unsupported in [newer, try authority.policy(version: 11), try authority.policy(version: 12)] {
            #expect(throws: EffectivePolicyProtocolError.invalidEnvelope) {
                _ = try VerifiedOperationPolicy.authenticate(unsupported, pinned: pinned, now: referenceTime)
            }
        }
    }

    @Test("The supported reader formats retain package kinds and applicable ceilings", arguments: [2, 3, 4, 11, 12])
    func normalisesTerms(version: Int) throws {
        let device = try binding()
        let authority = PreviewAuthority(device: device)
        var inventory = try reportSnapshot()
        inventory.content.installed.formulae = [
            .init(
                identity: .init(kind: .formula, tap: "homebrew/core", token: "wget"),
                installed: [.init(version: "1.0", installedOnRequest: true)], linkedVersion: "1.0",
                kegOnly: false, pinned: false, outdated: false)
        ]
        inventory.contentHash = try HomebrewInventoryConformance.contentHash(for: inventory.content)
        let preview = try SignedPolicyPreview(
            policy: authority.policy(version: version, cask: true, indirect: true, assigned: version == 3 || version == 4), bootstrap: authority.bootstrap(),
            device: device, inventory: inventory, at: Date(timeIntervalSince1970: TimeInterval(referenceTime)), maximumAge: 7200)
        #expect(preview.versionLockAssignment?.snapshotId == (version == 3 || version == 4 ? "snapshot" : nil))
        #expect(preview.revision == 3)
        #expect(preview.issuedAt == referenceTime)
        #expect(preview.formulae.required == ["homebrew/core/git"])
        #expect(preview.formulae.prohibited == ["homebrew/core/tree"])
        #expect(preview.casks.required == ["homebrew/cask/app"])
        #expect(preview.installedFormulae == ["homebrew/core/wget"])
        #expect(preview.forbiddenLicences == ["MIT"])
        #expect(preview.allowedTaps == ["example/tools"])
        let safety = EffectivePolicyEnvelopeV2UpgradeSafety(
            quietHours: .init(startMinute: 60, endMinute: 120, timeZone: "Europe/London"), packages: [])
        #expect(preview.upgradeSafety == safety)
        #expect(preview.forbiddenPackages == [.init(kind: .cask, identity: "homebrew/cask/other")])
        #expect(preview.versionCeilings.map(\.maximumVersion) == (version < 4 ? [] : ["2.45"]))
    }

    @Test("inventory scope accepts old signed terms but still verifies trust, time and inventory", arguments: [2, 3, 4])
    func reportingScope(version: Int) throws {
        let device = try binding()
        let authority = PreviewAuthority(device: device)
        let bootstrap = try authority.bootstrap()
        let inventory = try reportSnapshot()
        let now = Date(timeIntervalSince1970: TimeInterval(referenceTime))
        func scope(_ policy: Data, snapshot: HomebrewInventorySnapshotV2? = nil) throws -> SignedPolicyPreview {
            try SignedPolicyPreview(
                reportingPolicy: policy, bootstrap: bootstrap, device: device, inventory: snapshot ?? inventory,
                at: now, maximumInventoryAge: 7200)
        }
        let issued = referenceTime - 86_400
        let old = try authority.policy(version: version, issued: issued)
        let terms = try scope(old)
        #expect(terms.formulae.required == ["homebrew/core/git"])
        #expect(terms.issuedAt == issued)
        #expect(throws: SignedPolicyPreview.Refusal.invalidSignature) {
            try scope(PreviewAuthority(device: device).policy(version: version, issued: issued))
        }
        #expect(throws: SignedPolicyPreview.Refusal.invalidTrust) {
            try scope(authority.policy(version: version, issued: issued, target: device.keyId))
        }
        #expect(throws: SignedPolicyPreview.Refusal.self) {
            try scope(authority.policy(version: version, issued: referenceTime + 1))
        }
        var stale = inventory
        stale.collectedAt = "2026-08-03T05:59:59.000Z"
        #expect(throws: SignedPolicyPreview.Refusal.inventoryTime) { try scope(old, snapshot: stale) }
    }

    @Test("Rejects the wrong signer, enrolment, device or time, including for the oldest envelope", arguments: [2, 3, 4, 11, 12])
    func validatesInputs(version: Int) throws {
        let device = try binding()
        let authority = PreviewAuthority(device: device)
        let signed = try authority.policy(version: version)
        let bootstrap = try authority.bootstrap()
        let snapshot = try reportSnapshot()
        let instant = Date(timeIntervalSince1970: TimeInterval(referenceTime))
        func refusal(_ input: Data, trust: Data? = nil, observed: HomebrewInventorySnapshotV2? = nil) -> SignedPolicyPreview.Refusal? {
            do {
                _ = try SignedPolicyPreview(policy: input, bootstrap: trust ?? bootstrap, device: device, inventory: observed ?? snapshot, at: instant, maximumAge: 7200)
                return nil
            } catch { return error }
        }
        #expect(try refusal(signed, trust: PreviewAuthority(device: binding(fingerprint: 2)).bootstrap()) == .invalidBootstrap)
        #expect(try refusal(signed, trust: PreviewAuthority(device: device).bootstrap()) == .invalidSignature)
        #expect(try refusal(authority.policy(version: version, target: device.keyId)) == .invalidTrust)
        #expect(try refusal(authority.policy(version: version, issued: referenceTime - 7201)) == .policyTime)
        #expect(try refusal(authority.policy(version: version, issued: referenceTime - 7200)) == nil)
        #expect(try refusal(authority.policy(version: version, issued: referenceTime + 1)) != nil)
        var old = snapshot
        old.collectedAt = "2026-08-03T05:59:59.000Z"
        #expect(refusal(signed, observed: old) == .inventoryTime)
        var changed = try #require(try JSONSerialization.jsonObject(with: signed) as? [String: Any])
        changed["effectiveRevision"] = 4
        #expect(try refusal(JSONSerialization.data(withJSONObject: changed)) == .invalidSignature)
        #expect(refusal(Data(#"{"protocolVersion":99}"#.utf8)) == .unsupportedVersion)
        #expect(refusal(Data(#"{"protocolVersion":2,"protocolVersion":2}"#.utf8)) == .invalidPolicy)
    }
}
