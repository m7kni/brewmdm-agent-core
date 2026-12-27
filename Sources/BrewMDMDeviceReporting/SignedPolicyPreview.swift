import BrewMDMProtocol
import Foundation

/// A read-only comparison. The caller supplies the verified enrolment, an independently
/// provisioned bootstrap and a conformant local snapshot. No policy can supply its own trust.
/// This subset cannot authorise a write or establish that a revision is still current.
public struct SignedPolicyPreview: Sendable {
    public enum Refusal: Error, Equatable, Sendable {
        case missingKeyEpoch
        case invalidBootstrap
        case inventoryTime
        case policyTime
        case unsupportedVersion
        case invalidTrust
        case invalidSignature
        case invalidPolicy
        case missingTap
    }

    public let revision: UInt64
    public let issuedAt: UInt64
    public let formulae: EffectivePolicyRulesV2
    public let casks: EffectivePolicyRulesV2
    public let forbiddenPackages: [EffectivePolicyEnvelopeV2PackageReference]
    public let forbiddenLicences: [String]
    public let allowedTaps: [String]?
    public let upgradeSafety: EffectivePolicyEnvelopeV2UpgradeSafety?
    public let versionCeilings: [VersionCeilingV1]
    public let versionLockAssignment: VersionLockAssignmentV1?
    public let installedFormulae: Set<String>

    public init(
        policy: Data, bootstrap: Data, device: DeviceEnrollmentBindingV5, inventory: HomebrewInventorySnapshotV2,
        at now: Date, maximumAge: TimeInterval
    ) throws(Refusal) {
        try self.init(
            policy: policy, bootstrap: bootstrap, device: device, inventory: inventory,
            at: now, maximumAge: maximumAge, maximumPolicyAge: maximumAge)
    }

    /// Only for scoping catalogue details in an inventory report. The server may reuse
    /// unchanged signed terms indefinitely. The caller must still enforce its revision floor.
    public init(
        reportingPolicy policy: Data, bootstrap: Data, device: DeviceEnrollmentBindingV5, inventory: HomebrewInventorySnapshotV2,
        at now: Date, maximumInventoryAge: TimeInterval
    ) throws(Refusal) {
        try self.init(
            policy: policy, bootstrap: bootstrap, device: device, inventory: inventory,
            at: now, maximumAge: maximumInventoryAge, maximumPolicyAge: nil)
    }

    private init(
        policy: Data, bootstrap: Data, device: DeviceEnrollmentBindingV5, inventory: HomebrewInventorySnapshotV2,
        at now: Date, maximumAge: TimeInterval, maximumPolicyAge: TimeInterval?
    ) throws(Refusal) {
        guard let epoch = device.expectedPolicyKeyEpoch, epoch > 0 else { throw .missingKeyEpoch }
        let context = PolicyTrustBootstrapContextV2(
            instanceId: device.instanceId, deviceId: device.deviceId, activeDeviceKeyFingerprint: device.deviceKeyFingerprint,
            deviceAuthorityVersion: device.deviceAuthorityVersion, canonicalOrigin: device.origin, expectedPolicyKeyEpoch: epoch)
        guard let value = try? EffectivePolicyProtocolV2.decodeBootstrap(from: bootstrap),
            let pinned = try? EffectivePolicyProtocolV2.verifyBootstrap(value, context: context)
        else { throw .invalidBootstrap }

        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard maximumAge.isFinite, maximumAge >= 0, let collected = format.date(from: inventory.collectedAt),
            (0...maximumAge).contains(now.timeIntervalSince(collected))
        else { throw .inventoryTime }
        let seconds = now.timeIntervalSince1970
        guard (0...Double(EffectivePolicyV2Generated.maximumSafeInteger)).contains(seconds) else { throw .policyTime }
        let signed = try Self.authenticate(policy, pinned: pinned, now: UInt64(seconds))
        let policyAge = seconds - Double(signed.issued)
        guard policyAge >= 0 else { throw .policyTime }
        if let maximumPolicyAge, policyAge > maximumPolicyAge { throw .policyTime }
        revision = signed.revision
        issuedAt = signed.issued
        formulae = signed.payload.formulae
        casks = signed.payload.casks
        forbiddenPackages = signed.payload.forbiddenPackages ?? []
        forbiddenLicences = signed.payload.forbiddenLicences ?? []
        allowedTaps = signed.payload.allowedTaps
        upgradeSafety = signed.payload.upgradeSafety
        versionCeilings = signed.ceilings
        versionLockAssignment = signed.assignment

        var installed = Set<String>()
        for formula in inventory.content.installed.formulae {
            guard let tap = formula.identity.tap else { throw .missingTap }
            installed.insert("\(tap)/\(formula.identity.token)")
        }
        installedFormulae = installed
    }

    private struct Authenticated {
        let revision: UInt64
        let issued: UInt64
        let payload: any CommonPolicyTerms
        let ceilings: [VersionCeilingV1]
        var assignment: VersionLockAssignmentV1?
    }

    private static func authenticate(
        _ bytes: Data, pinned: PolicyPinnedTrustV2, now: UInt64
    ) throws(Refusal) -> Authenticated {
        guard bytes.count <= EffectivePolicyV2Generated.outerIngressBytes else { throw .invalidPolicy }
        do {
            // Dispatch only. The selected strict codec verifies the original bytes.
            struct Header: Decodable { let protocolVersion: UInt64 }
            switch try JSONDecoder().decode(Header.self, from: bytes).protocolVersion {
            case 2:
                let envelope = try VerifiedPolicyV2.verifiedEnvelope(bytes, pinned: pinned)
                return Authenticated(revision: envelope.effectiveRevision, issued: envelope.issuedAt, payload: envelope.payload, ceilings: [])
            case 3, 4:
                let policy = try VerifiedOperationPolicy.authenticate(bytes, pinned: pinned, now: now)
                return Authenticated(
                    revision: policy.identity.effectiveRevision, issued: policy.issuedAt, payload: policy.payload,
                    ceilings: policy.versionCeilings ?? [], assignment: policy.versionLockAssignment)
            case 11:
                let envelope = try EffectivePolicyProtocolV11.authenticate(bytes, capabilities: ScriptAuthorityV3.readerSet, pinned: pinned, now: now).envelope
                return Authenticated(
                    revision: envelope.effectiveRevision, issued: envelope.issuedAt, payload: envelope.payload,
                    ceilings: envelope.payload.versionCeilings ?? [], assignment: envelope.payload.versionLockAssignment)
            case 12:
                let envelope = try EffectivePolicyProtocolV12.authenticate(bytes, capabilities: CombinedPolicyV12.readerSet, pinned: pinned, now: now).envelope
                return Authenticated(
                    revision: envelope.effectiveRevision, issued: envelope.issuedAt, payload: envelope.payload,
                    ceilings: envelope.payload.versionCeilings ?? [], assignment: envelope.payload.versionLockAssignment)
            default: throw Refusal.unsupportedVersion
            }
        } catch let error as Refusal {
            throw error
        } catch EffectivePolicyProtocolError.invalidTrust {
            throw .invalidTrust
        } catch EffectivePolicyProtocolError.invalidSignature {
            throw .invalidSignature
        } catch {
            throw .invalidPolicy
        }
    }
}

extension EffectivePolicyPayloadV2: CommonPolicyTerms {}
extension EffectivePolicyPayloadV11: CommonPolicyTerms {}
extension EffectivePolicyPayloadV12: CommonPolicyTerms {}
