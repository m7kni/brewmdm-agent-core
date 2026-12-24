import BrewMDMProtocol
import Foundation

/// The reader and monotonic evidence from a verified envelope. Use the authenticated
/// envelope bytes from the protocol, never the transport's JSON serialisation.
public struct OperationPolicyRevision: Equatable, Sendable {
    public enum Refusal: Error, Equatable, Sendable {
        case rollback
        case equivocation
        case invalidEnvelope
    }

    public let protocolVersion: UInt8
    public let state: PolicyMonotonicStateV2

    public init(protocolVersion: UInt8, authenticatedState: PolicyMonotonicStateV2) throws {
        self.protocolVersion = protocolVersion
        self.state = authenticatedState
        _ = try update(from: nil)
    }

    public var identity: PolicyIdentityV1 {
        PolicyIdentityV1(effectiveRevision: state.effectiveRevision, authenticatedEnvelopeDigest: state.authenticatedEnvelopeDigest)
    }

    /// An idempotent result never replaces the stored policy or extends its lifetime.
    public func update(from previous: Self?) throws(Refusal) -> PolicyMonotonicUpdateV2 {
        let result: PolicyMonotonicUpdateV2
        do {
            result = try EffectivePolicyProtocolV2.assessMonotonicUpdate(previous: previous?.state, candidate: state)
        } catch EffectivePolicyProtocolError.rollback {
            throw .rollback
        } catch EffectivePolicyProtocolError.equivocation {
            throw .equivocation
        } catch {
            throw .invalidEnvelope
        }
        if let floor = previous?.protocolVersion, floor >= UInt8(effectivePolicyProtocolVersionV9), protocolVersion < floor {
            // A session without a confirmed pair can withdraw managed taps at a newer revision.
            guard floor == UInt8(CombinedPolicyV12.protocolVersion), protocolVersion == UInt8(ScriptAuthorityV3.protocolVersion)
            else { throw .rollback }
        }
        return result
    }

    /// The product must first verify the binding, bootstrap and any intervening key transitions.
    public static func covers(_ pinned: PolicyPinnedTrustV2, enrolment: PolicyTrustBootstrapContextV2) -> Bool {
        pinned.instanceId == enrolment.instanceId && pinned.deviceId == enrolment.deviceId && pinned.policyKeyEpoch >= enrolment.expectedPolicyKeyEpoch
    }
}
