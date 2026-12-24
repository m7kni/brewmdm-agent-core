import BrewMDMProtocol
import Foundation

extension OperationPlan {
    /// Only the observer can supply artifact evidence for a self-updating cask.
    public enum ArtifactEvidence: Sendable {
        case unavailable, unchanged, changed
    }

    public enum Completion: Sendable {
        case succeeded, failed, interrupted
    }

    public struct Reconciliation: Equatable, Sendable {
        public let outcome: HomebrewContainmentOutcomeV1
        public let unexpectedChanges: [HomebrewContainmentChangeV1]
    }

    /// Compare a complete, independently collected post-state with the admitted plan.
    /// Missing evidence cannot be represented by an empty inventory. An empty inventory
    /// is affirmative evidence that no packages remain.
    public func reconcile(
        policy: OperationPolicy, postState: OperationPackageState?, completion: Completion,
        artifact: ArtifactEvidence = .unavailable
    ) throws -> Reconciliation {
        guard policy.identity == offer.policyIdentity else { throw OperationFailure.policyChanged }
        guard let postState else {
            if completion == .interrupted { throw OperationFailure.authoritativeStateUnavailable }
            return Reconciliation(outcome: .containmentUnknown, unexpectedChanges: [])
        }
        let predicted = Set(plan.references.map(OperationPackageKey.init))
        let changes = try OperationPackageState.diff(preState: preState, postState: postState)
        let unexpected = changes.compactMap { row -> HomebrewContainmentChangeV1? in
            guard !predicted.contains(OperationPackageKey(row.reference)) else { return nil }
            return HomebrewContainmentChangeV1(reference: row.reference, change: row.change, admission: policy.admits(row.reference) ? .admitted : .denied)
        }
        guard UInt64(unexpected.count) <= HomebrewContainmentReportV1Limits.unexpectedChanges else {
            if completion == .interrupted { throw OperationFailure.authoritativeStateUnavailable }
            return Reconciliation(outcome: .containmentUnknown, unexpectedChanges: [])
        }
        let requiresArtifact = Self.requiresGreedyCaskArtifactEvidence(
            operation: plan.operation, target: plan.target, preState: preState, caskUpgradePolicy: offer.caskUpgradePolicy)
        let satisfied = Self.targetPostconditionSatisfied(
            operation: plan.operation, target: plan.target, preState: preState, postState: postState, caskUpgradePolicy: offer.caskUpgradePolicy)
        let outcome: HomebrewContainmentOutcomeV1
        if completion == .interrupted {
            // Observation cannot tell which process made a change after a lost start.
            outcome = .containmentUnknown
        } else if unexpected.contains(where: { $0.admission == .denied }) {
            outcome = .containmentBreach
        } else if requiresArtifact && artifact == .unavailable {
            outcome = .containmentUnknown
        } else if completion == .succeeded && satisfied && (!requiresArtifact || artifact == .changed) {
            outcome = unexpected.isEmpty ? .executedContained : .executedWithAdmittedDivergence
        } else {
            outcome = .executionFailedContained
        }
        return Reconciliation(outcome: outcome, unexpectedChanges: unexpected)
    }

    private static func targetPostconditionSatisfied(
        operation: HomebrewPolicyOperationV1,
        target: HomebrewPackageReferenceV1,
        preState: OperationPackageState,
        postState: OperationPackageState,
        caskUpgradePolicy: HomebrewCaskUpgradePolicyV1?
    ) -> Bool {
        let preEntry = preState.entries.first { $0.reference == target }
        let postEntry = postState.entries.first { $0.reference == target }
        switch operation {
        case .install:
            return postEntry != nil
        case .uninstall:
            return postEntry == nil
        case .upgrade:
            guard let preEntry, let postEntry else { return false }
            let ordinaryUpgradeCompleted =
                preEntry.contentDigest != postEntry.contentDigest
                && preEntry.isOutdated
                && !postEntry.isOutdated
            switch target.kind {
            case .formula:
                return ordinaryUpgradeCompleted
            case .cask:
                switch caskUpgradePolicy {
                case .skipSelfUpdating:
                    return ordinaryUpgradeCompleted
                case .includeSelfUpdating:
                    if preEntry.isOutdated {
                        return ordinaryUpgradeCompleted
                    }
                    return preEntry.isOutdatedGreedy
                case nil:
                    return false
                }
            }
        case .tapAdd:
            return false
        }
    }

    private static func requiresGreedyCaskArtifactEvidence(
        operation: HomebrewPolicyOperationV1,
        target: HomebrewPackageReferenceV1,
        preState: OperationPackageState,
        caskUpgradePolicy: HomebrewCaskUpgradePolicyV1?
    ) -> Bool {
        guard operation == .upgrade,
            target.kind == .cask,
            caskUpgradePolicy == .includeSelfUpdating,
            let preEntry = preState.entries.first(where: { $0.reference == target })
        else { return false }
        return !preEntry.isOutdated && preEntry.isOutdatedGreedy
    }
}
