import BrewMDMProtocol
import Foundation

#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Verifies the v2 policy and derives the identity used by operation offers.
public enum VerifiedPolicyV2 {
    /// Supply the current Unix second for admission. The caller checks the live
    /// enrolment, policy head and rollback floor before applying the policy.
    public static func authenticate(
        _ bytes: Data, pinned: PolicyPinnedTrustV2, now: UInt64
    ) throws -> (envelope: EffectivePolicyEnvelopeV2, identity: PolicyIdentityV1) {
        let envelope = try verifiedEnvelope(bytes, pinned: pinned)
        guard envelope.issuedAt <= now, now <= EffectivePolicyV2Generated.maximumSafeInteger else {
            throw EffectivePolicyProtocolError.invalidTrust
        }

        // The server appends the compact signature list in wire order to the signed bytes.
        var authenticated = try EffectivePolicyProtocolV2.buildSignedBytes(envelope)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        authenticated.append(try encoder.encode(envelope.signatures))
        let digest = EffectivePolicyProtocolV2.encodeCanonicalBase64URL(Data(SHA256.hash(data: authenticated)))
        return (envelope, PolicyIdentityV1(effectiveRevision: envelope.effectiveRevision, authenticatedEnvelopeDigest: digest))
    }

    static func verifiedEnvelope(_ bytes: Data, pinned: PolicyPinnedTrustV2) throws -> EffectivePolicyEnvelopeV2 {
        let envelope = try EffectivePolicyProtocolV2.decodeEffectivePolicyEnvelope(from: bytes)
        guard try EffectivePolicyProtocolV2.verifyEffectivePolicy(envelope, pinned: pinned) else {
            throw EffectivePolicyProtocolError.invalidSignature
        }
        return envelope
    }
}
