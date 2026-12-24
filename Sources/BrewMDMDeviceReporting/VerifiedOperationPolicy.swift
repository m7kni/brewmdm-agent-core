import BrewMDMProtocol
import Foundation

#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Terms bound to one authenticated formula policy. A lock assignment names a
/// manifest. The caller must verify that manifest before relying on its locks.
public struct VerifiedOperationPolicy: Sendable {
    public let protocolVersion: UInt64
    public let identity: PolicyIdentityV1
    public let baselineRevision: UInt64
    public let signingKeyEpoch: UInt64
    public let issuedAt: UInt64
    /// Common rules for OperationPolicy. Always apply the accompanying terms too.
    public let payload: EffectivePolicyPayloadV2
    public let versionCeilings: [VersionCeilingV1]?
    public let versionLockAssignment: VersionLockAssignmentV1?
    public var upgradeSafety: EffectivePolicyEnvelopeV2UpgradeSafety? { payload.upgradeSafety }

    /// The caller checks live enrolment, freshness, the current head and rollback floor.
    public static func authenticate(_ bytes: Data, pinned: PolicyPinnedTrustV2, now: UInt64) throws -> Self {
        guard bytes.count <= EffectivePolicyV2Generated.outerIngressBytes else { throw EffectivePolicyProtocolError.limitExceeded }
        struct Header: Decodable { let protocolVersion: UInt64 }
        let capabilities: Set<String> = [VersionLockProtocolV1.capability, versionCeilingsEnforcementCapabilityV1]
        // Dispatch only. Each codec validates the full original envelope.
        switch try JSONDecoder().decode(Header.self, from: bytes).protocolVersion {
        case 2:
            let (value, identity) = try VerifiedPolicyV2.authenticate(bytes, pinned: pinned, now: now)
            return Self(
                protocolVersion: 2, identity: identity, baselineRevision: value.baselineRevision, signingKeyEpoch: value.signingKeyEpoch,
                issuedAt: value.issuedAt, payload: value.payload, versionCeilings: nil, versionLockAssignment: nil)
        case 3:
            let value = try VersionLockProtocolV1.decodeEffectivePolicyV3(bytes, capabilities: capabilities)
            try checkTrust(value, pinned: pinned, now: now)
            guard try VersionLockProtocolV1.verifyEffectivePolicyV3(value, publicKey: pinned.policyRootPublicKey, capabilities: capabilities) else {
                throw EffectivePolicyProtocolError.invalidSignature
            }
            let signed = try VersionLockProtocolV1.buildEffectivePolicySignedBytesV3(value, capabilities: capabilities)
            return Self(
                protocolVersion: value.protocolVersion, identity: try identity(revision: value.effectiveRevision, signed: signed, signatures: value.signatures),
                baselineRevision: value.baselineRevision, signingKeyEpoch: value.signingKeyEpoch, issuedAt: value.issuedAt,
                payload: value.payload.commonRules, versionCeilings: nil, versionLockAssignment: value.payload.versionLockAssignment)
        case 4:
            let value = try EffectivePolicyProtocolV4.decodeEffectivePolicyV4(bytes, capabilities: capabilities)
            try checkTrust(value, pinned: pinned, now: now)
            guard try EffectivePolicyProtocolV4.verifyEffectivePolicyV4(value, publicKey: pinned.policyRootPublicKey, capabilities: capabilities) else {
                throw EffectivePolicyProtocolError.invalidSignature
            }
            let signed = try EffectivePolicyProtocolV4.buildEffectivePolicySignedBytesV4(value, capabilities: capabilities)
            return Self(
                protocolVersion: value.protocolVersion, identity: try identity(revision: value.effectiveRevision, signed: signed, signatures: value.signatures),
                baselineRevision: value.baselineRevision, signingKeyEpoch: value.signingKeyEpoch, issuedAt: value.issuedAt,
                payload: value.payload.commonRules, versionCeilings: value.payload.versionCeilings, versionLockAssignment: value.payload.versionLockAssignment)
        default:
            throw EffectivePolicyProtocolError.invalidEnvelope
        }
    }

    private static func checkTrust(_ value: any PolicyTrustHeader, pinned: PolicyPinnedTrustV2, now: UInt64) throws {
        guard value.instanceId == pinned.instanceId, value.deviceId == pinned.deviceId, value.signingKeyEpoch == pinned.policyKeyEpoch,
            value.issuedAt <= now, now <= EffectivePolicyV2Generated.maximumSafeInteger,
            try EffectivePolicyProtocolV2.keyFingerprint(pinned.policyRootPublicKey) == pinned.policyRootFingerprint
        else { throw EffectivePolicyProtocolError.invalidTrust }
    }

    // The server appends the compact signature list in wire order to the signed bytes.
    static func identity(revision: UInt64, signed: Data, signatures: [EffectivePolicySignatureV2]) throws -> PolicyIdentityV1 {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let authenticated = signed + (try encoder.encode(signatures))
        let digest = EffectivePolicyProtocolV2.encodeCanonicalBase64URL(Data(SHA256.hash(data: authenticated)))
        return PolicyIdentityV1(effectiveRevision: revision, authenticatedEnvelopeDigest: digest)
    }
}

private protocol PolicyTrustHeader {
    var instanceId: String { get }
    var deviceId: String { get }
    var signingKeyEpoch: UInt64 { get }
    var issuedAt: UInt64 { get }
}

extension EffectivePolicyEnvelopeV3: PolicyTrustHeader {}
extension EffectivePolicyEnvelopeV4: PolicyTrustHeader {}

protocol CommonPolicyTerms {
    var formulae: EffectivePolicyRulesV2 { get }
    var casks: EffectivePolicyRulesV2 { get }
    var forbiddenLicences: [String]? { get }
    var forbiddenPackages: [EffectivePolicyEnvelopeV2PackageReference]? { get }
    var allowedTaps: [String]? { get }
    var administratorContact: EffectivePolicyEnvelopeV2AdministratorContact? { get }
    var upgradeSafety: EffectivePolicyEnvelopeV2UpgradeSafety? { get }
}

extension EffectivePolicyPayloadV3: CommonPolicyTerms {}
extension EffectivePolicyPayloadV4: CommonPolicyTerms {}

extension CommonPolicyTerms {
    fileprivate var commonRules: EffectivePolicyPayloadV2 {
        EffectivePolicyPayloadV2(
            formulae: formulae, casks: casks, forbiddenLicences: forbiddenLicences, forbiddenPackages: forbiddenPackages,
            allowedTaps: allowedTaps, administratorContact: administratorContact, upgradeSafety: upgradeSafety)
    }
}
