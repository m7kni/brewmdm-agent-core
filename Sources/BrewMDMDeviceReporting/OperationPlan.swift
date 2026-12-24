import BrewMDMProtocol
import Foundation

/// The portable part of remote package preflight. This decision cannot grant a
/// lease, verify a mirror, approve an upgrade window or start an operation.
public struct OperationPlan: Sendable {
    public enum Refusal: Error, Equatable, Sendable {
        case invalidOffer
        case policyUnavailableOrChanged
        case targetDenied
        case predictionUnavailableOrAmbiguous
        case predictedMemberDenied
        case preStateChanged
        case containmentUnknown
    }

    public let offer: OperationOfferV1
    public let plan: HomebrewDependencyPlanV2
    public let planDigest: Data
    public let preState: OperationPackageState
    private let versionCeilings: [VersionCeilingV1]?

    /// The product supplies the result of resolving actual versions against any ceilings.
    public init(
        offer: OperationOfferV1, policy: OperationPolicy, state: OperationPackageState,
        prediction: HomebrewDependencyPlanV2?, ceilingsSatisfied: Bool = false
    ) throws(Refusal) {
        guard verifyOperationOfferDigestV1(offer) else { throw .invalidOffer }
        guard policy.identity == offer.policyIdentity else { throw .policyUnavailableOrChanged }
        guard policy.admits(offer.target) else { throw .targetDenied }
        if offer.operation == .upgrade {
            let entry = state.entries.first { $0.reference == offer.target }
            if offer.target.kind == .cask && offer.caskUpgradePolicy == .includeSelfUpdating {
                guard entry?.isOutdatedGreedy == true else { throw .targetDenied }
            } else {
                guard entry?.isOutdated == true else { throw .targetDenied }
            }
        }
        // The protocol rejects unordered references, duplicates and a missing target.
        guard let prediction, prediction.operation == offer.operation, prediction.target == offer.target,
            let digest = try? hashHomebrewDependencyPlanV2(operation: prediction.operation, target: prediction.target, references: prediction.references)
        else { throw .predictionUnavailableOrAmbiguous }
        guard prediction.references.allSatisfy(policy.admits),
            policy.versionCeilings == nil || offer.operation == .uninstall || ceilingsSatisfied
        else { throw .predictedMemberDenied }
        self.offer = offer
        plan = prediction
        planDigest = digest
        preState = state
        versionCeilings = policy.versionCeilings
    }

    /// Before requesting a start the caller can still report which precondition failed.
    public func recheck(state: OperationPackageState, policy: OperationPolicy) throws(Refusal) {
        guard state == preState else { throw .preStateChanged }
        guard policy.identity == offer.policyIdentity else { throw .policyUnavailableOrChanged }
        guard plan.references.allSatisfy(policy.admits) else { throw .predictedMemberDenied }
        guard policy.versionCeilings == versionCeilings else { throw .policyUnavailableOrChanged }
    }

    /// After a start receipt a failed re-read is an uncertain outcome. Never reuse the old
    /// prediction when the second resolution fails, even if the target still matches.
    public func recheckAfterStart(
        state: OperationPackageState?, policy: OperationPolicy?, prediction: HomebrewDependencyPlanV2?,
        evidence: InstallCandidateLicenceEvidenceV1? = nil
    ) throws(Refusal) {
        guard let state, let policy, state == preState, policy.identity == offer.policyIdentity,
            prediction == plan, policy.versionCeilings == versionCeilings, plan.references.allSatisfy(policy.admits)
        else { throw .containmentUnknown }
        if plan.operation != .uninstall && policy.requiresCandidateLicenceEvidence {
            guard let evidence, evidence.candidate.identity == plan.target.identity,
                evidence.candidate.kind.rawValue == plan.target.kind.rawValue,
                let evaluation = policy.validatedCandidate(evidence)
            else { throw .containmentUnknown }
            guard !evaluation.blocksAdmission else { throw .predictedMemberDenied }
        }
    }

    /// Match persisted recovery evidence to the original offer before comparing observations.
    public func matches(offer: OperationOfferV1, planDigest: Data, preStateDigest: Data) -> Bool {
        self.offer == offer && self.planDigest == planDigest && preState.digest == preStateDigest
    }
}

extension OperationPolicy {
    /// Scheduled reconciliation is narrower than a remote request. Only a prohibited
    /// package can be removed and that removal cannot include any other reference.
    public func admitsScheduledPlan(_ plan: HomebrewDependencyPlanV2, state: OperationPackageState) -> Bool {
        guard (try? buildHomebrewDependencyPlanBytesV2(operation: plan.operation, target: plan.target, references: plan.references)) != nil else {
            return false
        }
        let formulae = state.entries.compactMap { $0.reference.kind == .formula ? $0.reference.identity : nil }
        let casks = state.entries.compactMap { $0.reference.kind == .cask ? $0.reference.identity : nil }
        guard
            case .evaluated(let evaluation) = evaluate(
                PolicyEvaluationInputV2(formulae: formulae, casks: casks, requestedFormulae: [], requestedCasks: [], containsLocalPathInstall: false))
        else { return false }
        switch (plan.operation, plan.target.kind) {
        case (.install, .formula):
            return evaluation.missingRequiredFormulae.contains(plan.target.identity) && plan.references.allSatisfy(admits)
        case (.uninstall, .formula):
            return plan.references == [plan.target] && evaluation.prohibitedFormulae.contains(plan.target.identity)
        case (.uninstall, .cask):
            return plan.references == [plan.target] && evaluation.prohibitedCasks.contains(plan.target.identity)
        default: return false
        }
    }
}
