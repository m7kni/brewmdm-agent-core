import BrewMDMProtocol
import Foundation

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

        let identity = try VerifiedOperationPolicy.identity(
            revision: envelope.effectiveRevision, signed: EffectivePolicyProtocolV2.buildSignedBytes(envelope), signatures: envelope.signatures)
        return (envelope, identity)
    }

    static func verifiedEnvelope(_ bytes: Data, pinned: PolicyPinnedTrustV2) throws -> EffectivePolicyEnvelopeV2 {
        let envelope = try EffectivePolicyProtocolV2.decodeEffectivePolicyEnvelope(from: bytes)
        guard try EffectivePolicyProtocolV2.verifyEffectivePolicy(envelope, pinned: pinned) else {
            throw EffectivePolicyProtocolError.invalidSignature
        }
        return envelope
    }
}
