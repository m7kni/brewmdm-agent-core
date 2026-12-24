import BrewMDMDeviceReporting
import BrewMDMProtocol
import Foundation
import Testing

@Suite("Portable operation decisions")
struct OperationDecisionTests {
    typealias Examples = OperationExamples
    typealias Refusal = OperationPlan.Refusal

    @Test("A stored trust must cover the same enrolment and at least its original epoch")
    func enrolment() {
        let context = PolicyTrustBootstrapContextV2(
            instanceId: "instance", deviceId: "device", activeDeviceKeyFingerprint: Examples.binding.deviceKeyFingerprint,
            deviceAuthorityVersion: 1, canonicalOrigin: "https://mdm.example.com", expectedPolicyKeyEpoch: 2)
        var pinned = PolicyPinnedTrustV2(
            instanceId: context.instanceId, deviceId: context.deviceId, policyKeyEpoch: 1,
            policyRootPublicKey: "public", policyRootFingerprint: "fingerprint")
        #expect(!OperationPolicyRevision.covers(pinned, enrolment: context))
        pinned.policyKeyEpoch = 2
        #expect(OperationPolicyRevision.covers(pinned, enrolment: context))
        pinned.policyKeyEpoch = 3
        #expect(OperationPolicyRevision.covers(pinned, enrolment: context))
        pinned.deviceId = "other"
        #expect(!OperationPolicyRevision.covers(pinned, enrolment: context))
        pinned.deviceId = context.deviceId
        pinned.instanceId = "other"
        #expect(!OperationPolicyRevision.covers(pinned, enrolment: context))
    }

    @Test("The authenticated bytes determine identity and the update verdict")
    func revisions() throws {
        let previous = try OperationPolicyRevision(protocolVersion: 12, authenticatedState: Examples.revision())
        #expect(previous.identity == Examples.identity)
        for change in Examples.changes {
            let candidate = try OperationPolicyRevision(protocolVersion: change.version, authenticatedState: change.state)
            let answer: String
            do {
                answer = String(describing: try candidate.update(from: previous))
            } catch {
                answer = String(describing: error)
            }
            #expect(answer == change.expected)
        }
        var changed = previous.state
        changed.authenticatedEnvelopeBytes.append(0)
        #expect(throws: OperationPolicyRevision.Refusal.invalidEnvelope) { try OperationPolicyRevision(protocolVersion: 12, authenticatedState: changed) }
        let old = try OperationPolicyRevision(protocolVersion: 9, authenticatedState: Examples.revision(2))
        let downgrade = try OperationPolicyRevision(protocolVersion: 2, authenticatedState: Examples.revision())
        #expect(throws: OperationPolicyRevision.Refusal.rollback) { try downgrade.update(from: old) }
    }

    @Test("Policy separates tap admission, package prohibitions, presence and candidate licence evidence")
    func rules() throws {
        let policy = try Examples.policy()
        #expect(policy.admits(Examples.app))
        let packages = [Examples.app, Examples.denied, Examples.dependency].map {
            PolicyPackageEvaluationInputV2(kind: .formula, identity: $0.identity, isLocalPath: false)
        }
        #expect(policy.admissions(for: packages) == [.admitted, .denied, .admitted])
        #expect(!policy.admits(Examples.denied))
        #expect(!policy.admits(Examples.outside))
        #expect(!policy.admits(.init(kind: .formula, identity: "homebrew/core/forbidden")))
        #expect(policy.admits(.init(kind: .cask, identity: "homebrew/core/forbidden")))
        #expect(policy.admission(for: .init(kind: .formula, identity: Examples.app.identity, isLocalPath: true)) == .denied)
        #expect(policy.evaluate(.init(formulae: ["app"], casks: [], requestedFormulae: [], requestedCasks: [], containsLocalPathInstall: false)) == .denied)
        for (expression, expected) in Examples.licences {
            let answer = policy.evaluateCandidate(Examples.evidence(expression))
            #expect(answer.directFinding == expected)
            #expect(answer.blocksAdmission == (expected == .forbiddenLicence))
            // The strict codec requires the licenceExpression key even for missing evidence.
            if expression == nil {
                #expect(throws: LicenceEvidenceProtocolError.invalidProtocol) { try LicenceEvidenceProtocolV1.decode(JSONEncoder().encode(Examples.evidence(nil))) }
            }
            #expect(answer.closureFindings.map(\.finding) == [.forbiddenLicence])
            #expect(answer.coverageComplete == (expected != .unknown))
        }
    }

    @Test("Missing licence evidence never hides a direct licence or package refusal")
    func partialEvidence() throws {
        let policy = try Examples.policy()
        let state = try OperationPackageState(entries: [])
        let plan = Examples.plan(references: [Examples.app, Examples.dependency])
        let check = try OperationPlan(offer: Examples.offer(), policy: policy, state: state, prediction: plan)
        var evidence = Examples.evidence("GPL-3.0-only")
        evidence.packages[1].licenceExpression = nil
        let answer = policy.evaluateCandidate(evidence)
        #expect(answer.directFinding == .forbiddenLicence)
        #expect(answer.closureFindings.map(\.finding) == [.unknown])
        #expect(!answer.coverageComplete)
        #expect(answer.blocksAdmission)
        #expect(throws: Refusal.predictedMemberDenied) {
            try check.recheckAfterStart(state: state, policy: policy, prediction: plan, evidence: evidence)
        }

        evidence.packages[0].licenceExpression = nil
        try check.recheckAfterStart(state: state, policy: policy, prediction: plan, evidence: evidence)
        evidence.candidate.identity = "homebrew/core/forbidden"
        evidence.packages[0].package = evidence.candidate
        let refusal = policy.evaluateCandidate(evidence)
        #expect(refusal.directFinding == .forbiddenPackage)
        #expect(refusal.blocksAdmission)
        #expect(!refusal.coverageComplete)
    }

    @Test("A malformed dependency is distinct from a missing licence at handoff")
    func invalidEvidence() throws {
        let policy = try Examples.policy()
        let state = try OperationPackageState(entries: [])
        let plan = Examples.plan(references: [Examples.app, Examples.dependency])
        let check = try OperationPlan(offer: Examples.offer(), policy: policy, state: state, prediction: plan)
        var evidence = Examples.evidence("GPL-3.0-only")
        evidence.packages[1].licenceExpression = nil
        evidence.packages[1].closureDepth = 0
        #expect(policy.evaluateCandidate(evidence).blocksAdmission)
        #expect(throws: Refusal.containmentUnknown) {
            try check.recheckAfterStart(state: state, policy: policy, prediction: plan, evidence: evidence)
        }
    }

    @Test("Direct and scheduled requests apply their own admission rules to the whole canonical plan")
    func plans() throws {
        let policy = try Examples.policy()
        let empty = try OperationPackageState(entries: [])
        let offer = try Examples.offer()
        func check(_ prediction: HomebrewDependencyPlanV2?) throws -> OperationPlan {
            try OperationPlan(offer: offer, policy: policy, state: empty, prediction: prediction)
        }
        #expect(throws: Refusal.predictionUnavailableOrAmbiguous) { try check(nil) }
        #expect(throws: Refusal.predictionUnavailableOrAmbiguous) { try check(Examples.plan(.uninstall)) }
        for references in [[Examples.dependency], [Examples.dependency, Examples.app], [Examples.app, Examples.app]] {
            #expect(throws: Refusal.predictionUnavailableOrAmbiguous) { try check(Examples.plan(references: references)) }
        }
        #expect(throws: Refusal.predictedMemberDenied) { try check(Examples.plan(references: [Examples.app, Examples.denied])) }
        #expect(throws: Refusal.targetDenied) {
            try OperationPlan(offer: Examples.offer(.upgrade), policy: policy, state: empty, prediction: Examples.plan(.upgrade))
        }
        #expect(policy.admitsScheduledPlan(Examples.plan(), state: empty))
        let state = try OperationPackageState(entries: [Examples.row(Examples.denied)])
        var removal = HomebrewDependencyPlanV2(operation: .uninstall, target: Examples.denied, references: [Examples.denied])
        #expect(policy.admitsScheduledPlan(removal, state: state))
        #expect(throws: Refusal.targetDenied) {
            try OperationPlan(offer: Examples.offer(.uninstall, target: Examples.denied), policy: policy, state: state, prediction: removal)
        }
        removal.references.insert(Examples.app, at: 0)
        #expect(!policy.admitsScheduledPlan(removal, state: state))
    }

    @Test("A second plan, live state, limits, policy identity and licence evidence must still agree after start")
    func revalidation() throws {
        let policy = try Examples.policy()
        let offer = try Examples.offer()
        let state = try OperationPackageState(entries: [])
        let changed = try OperationPackageState(entries: [Examples.row(Examples.app)])
        let plan = Examples.plan(references: [Examples.app, Examples.dependency])
        let check = try OperationPlan(offer: offer, policy: policy, state: state, prediction: plan)
        let newIdentity = PolicyIdentityV1(effectiveRevision: 4, authenticatedEnvelopeDigest: policy.identity.authenticatedEnvelopeDigest)
        let replacement = try OperationPolicy(identity: newIdentity, authenticatedPayload: Examples.payload)
        let capped = try OperationPolicy(identity: policy.identity, authenticatedPayload: Examples.payload, versionCeilings: [])
        #expect(throws: Refusal.predictedMemberDenied) { try OperationPlan(offer: offer, policy: capped, state: state, prediction: plan) }
        #expect(throws: Refusal.preStateChanged) { try check.recheck(state: changed, policy: policy) }
        #expect(throws: Refusal.policyUnavailableOrChanged) { try check.recheck(state: state, policy: replacement) }
        #expect(throws: Refusal.policyUnavailableOrChanged) { try check.recheck(state: state, policy: capped) }
        try check.recheck(state: state, policy: policy)
        let evidence = Examples.evidence("MIT")
        try check.recheckAfterStart(state: state, policy: policy, prediction: plan, evidence: evidence)
        #expect(throws: Refusal.containmentUnknown) { try check.recheckAfterStart(state: state, policy: policy, prediction: plan) }
        #expect(throws: Refusal.containmentUnknown) { try check.recheckAfterStart(state: state, policy: policy, prediction: Examples.plan(), evidence: evidence) }
        #expect(throws: Refusal.containmentUnknown) { try check.recheckAfterStart(state: changed, policy: policy, prediction: plan, evidence: evidence) }
        #expect(throws: Refusal.containmentUnknown) { try check.recheckAfterStart(state: state, policy: replacement, prediction: plan, evidence: evidence) }
        #expect(throws: Refusal.predictedMemberDenied) {
            try check.recheckAfterStart(state: state, policy: policy, prediction: plan, evidence: Examples.evidence("GPL-3.0-only"))
        }
        #expect(check.matches(offer: offer, planDigest: check.planDigest, preStateDigest: state.digest))
        #expect(!check.matches(offer: offer, planDigest: check.planDigest, preStateDigest: changed.digest))
    }

    @Test("The state digest binds both outdated flags and rejects duplicate and malformed entries")
    func digest() throws {
        let entry = Examples.row(Examples.app)
        let dependency = Examples.row(Examples.dependency)
        let first = try OperationPackageState(entries: [entry, dependency])
        #expect(try OperationPackageState(entries: [dependency, entry]) == first)
        #expect(try OperationPackageState(entries: [Examples.outdated, dependency]).digest != first.digest)
        #expect(try OperationPackageState(entries: [Examples.row(Examples.app, greedy: true), dependency]).digest != first.digest)
        #expect(throws: (any Error).self) { try OperationPackageState(entries: [entry, entry]) }
        #expect(throws: OperationPackageState.ValidationError.invalidState) {
            try OperationPackageState(entries: [.init(reference: Examples.app, contentDigest: Data())])
        }
    }

    @Test("Only observed postconditions and the full unexpected change set settle containment")
    func observations() throws {
        let policy = try Examples.policy()
        for sample in Examples.observations {
            let before = try OperationPackageState(entries: sample.before)
            let after = try OperationPackageState(entries: sample.after)
            let plan = try OperationPlan(offer: Examples.offer(sample.operation), policy: policy, state: before, prediction: Examples.plan(sample.operation))
            let result = try plan.reconcile(policy: policy, postState: after, completion: sample.completion)
            #expect(result.outcome == sample.outcome)
            if result.outcome == .containmentBreach {
                #expect(result.unexpectedChanges.map(\.change) == [.added, .removed])
                #expect(result.unexpectedChanges.map(\.admission) == [.admitted, .denied])
            }
            #expect(try plan.reconcile(policy: policy, postState: nil, completion: .succeeded).outcome == .containmentUnknown)
            #expect(throws: OperationFailure.authoritativeStateUnavailable) { try plan.reconcile(policy: policy, postState: nil, completion: .interrupted) }
        }
    }

    @Test("A self-updating cask requires independent evidence, separate from formula decisions")
    func artifactEvidence() throws {
        let state = try OperationPackageState(entries: [Examples.row(Examples.cask, greedy: true)])
        let policy = try Examples.policy()
        let prediction = HomebrewDependencyPlanV2(operation: .upgrade, target: Examples.cask, references: [Examples.cask])
        let offer = try Examples.offer(.upgrade, target: Examples.cask, caskPolicy: .includeSelfUpdating)
        let plan = try OperationPlan(offer: offer, policy: policy, state: state, prediction: prediction)
        #expect(try plan.reconcile(policy: policy, postState: state, completion: .succeeded).outcome == .containmentUnknown)
        #expect(try plan.reconcile(policy: policy, postState: state, completion: .succeeded, artifact: .unchanged).outcome == .executionFailedContained)
        #expect(try plan.reconcile(policy: policy, postState: state, completion: .succeeded, artifact: .changed).outcome == .executedContained)
    }
}
