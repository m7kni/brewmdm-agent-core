import BrewMDMDeviceReporting
import BrewMDMProtocol
import Testing

@Suite("Remote operation progress")
struct OperationProgressTests {
    typealias Stage = OperationProgress
    typealias Delivery = OperationDelivery
    typealias Examples = OperationExamples

    @Test("A change to the binding or signed digest stops handoff on either side of a refresh")
    func authority() throws {
        let offer = try Examples.offer()
        let identity = Examples.identity
        let binding = Examples.binding
        func check(
            before: TargetBindingV1? = Examples.binding, refreshed: Bool = true,
            current: PolicyIdentityV1? = Examples.identity, after: TargetBindingV1? = Examples.binding, recovery: Bool = false
        ) throws {
            try OperationFailure.checkAuthority(
                offer: offer, beforeRefresh: before, refresh: refreshed ? .refreshed(current) : .unavailable, afterRefresh: after, recoveringStart: recovery)
        }
        try check()
        let rotated = TargetBindingV1(
            endpointId: binding.endpointId, deviceKeyId: binding.deviceKeyId, deviceKeyFingerprint: binding.deviceKeyFingerprint,
            authorityVersion: binding.authorityVersion + 1)
        #expect(throws: OperationFailure.targetAuthorityChanged) { try check(before: rotated) }
        #expect(throws: OperationFailure.targetAuthorityChanged) { try check(after: nil) }
        #expect(throws: OperationFailure.policyRefreshUnavailable) { try check(refreshed: false) }
        #expect(throws: OperationFailure.policyChanged) { try check(refreshed: false, recovery: true) }
        #expect(throws: OperationFailure.policyChanged) { try check(after: rotated, recovery: true) }
        #expect(throws: OperationFailure.policyChanged) {
            try check(current: PolicyIdentityV1(effectiveRevision: identity.effectiveRevision, authenticatedEnvelopeDigest: binding.deviceKeyFingerprint))
        }
    }

    @Test("Interrupting each step replays the outstanding message or reconciles an accepted start")
    func interruptions() throws {
        var current = Stage.received
        #expect(current.recovery == .revalidate)
        let trace: [(Stage.Event, Stage.Recovery)] = [
            (.preflight, .replayAcknowledgement), (.acknowledgementReceipt, .replayStart), (.startReceipt, .reconcile),
            (.report(.containmentUnknown), .replayReport), (.reportReceipt, .replayResult), (.resultReceipt, .settled),
        ]
        for (event, recovery) in trace {
            current = try #require(current.applying(event))
            #expect(current.recovery == recovery)
            #expect(current.applying(event) == nil)
            #expect(current.applying(.preflight) == nil)
        }
        #expect(Stage.received.applying(.startReceipt) == nil)
        #expect(Stage.preflightAccepted.applying(.startReceipt) == nil)
        #expect(Stage.startAccepted.applying(.resultReceipt) == nil)
        #expect(Stage.reportPending.applying(.resultReceipt) == nil)
        #expect(Stage.completed.applying(.failure(.policyChanged)) == nil)
    }

    @Test("Durable journal recovery requires the same attempt and consistent companion evidence")
    func restore() throws {
        let offer = try Examples.offer()
        let records: [(String, Stage)] = [("received", .received), ("preflight-accepted", .preflightAccepted), ("start-accepted", .startAccepted)]
        for (phase, expected) in records {
            let bytes = try Examples.journal(phase)
            #expect(try Stage.restore(journal: bytes, offer: offer, evidence: .none) == expected)
            #expect(throws: OperationProtocolError.invalidProtocol) { try Stage.restore(journal: bytes, offer: Examples.offer(.upgrade), evidence: .none) }
            #expect(throws: OperationProtocolError.invalidProtocol) { try Stage.restore(journal: bytes, offer: offer, evidence: .failureReceipt) }
        }
        let pending = try Examples.journal("preflight-accepted")
        #expect(try Stage.restore(journal: pending, offer: offer, evidence: .pendingStartRequest) == .startPending)
        let terminals: [(String, Stage)] = [("report-pending", .reportPending), ("result-pending", .resultPending), ("completed", .completed)]
        for (terminal, expected) in terminals {
            let bytes = try Examples.journal("terminal", terminal: terminal)
            #expect(try Stage.restore(journal: bytes, offer: offer, evidence: .none) == expected)
            #expect(throws: OperationProtocolError.invalidProtocol) { try Stage.restore(journal: bytes, offer: offer, evidence: .pendingStartRequest) }
        }
        let failed = try Examples.journal("terminal", terminal: "post-start-failed", failure: "policy-changed")
        #expect(try Stage.restore(journal: failed, offer: offer, evidence: .none) == .postStartFailed(.policyChanged))
        #expect(try Stage.restore(journal: failed, offer: offer, evidence: .failureReceipt) == .completed)
    }

    @Test("Only pre-start refusals can bypass start, and failure receipts settle without a result")
    func refusal() {
        let refusals: [HomebrewContainmentOutcomeV1] = [
            .policyUnavailableOrCorrupt, .targetDenied, .predictionUnavailableOrAmbiguous, .predictedMemberDenied, .preStateChanged,
        ]
        let results: [HomebrewContainmentOutcomeV1] = [
            .executedContained, .executedWithAdmittedDivergence, .executionFailedContained, .containmentBreach, .containmentUnknown,
        ]
        for outcome in refusals + results {
            #expect(Stage.received.applying(.report(outcome)) == (refusals.contains(outcome) ? .reportPending : nil))
            #expect(Stage.startAccepted.applying(.report(outcome)) == .reportPending)
        }
        for reason in OperationFailure.allCases {
            let before = Stage.received.applying(.failure(reason))
            let after = Stage.startAccepted.applying(.failure(reason))
            #expect(before == (reason == .reportUnavailable ? nil : .prelaunchFailed(reason)))
            let postStart: [OperationFailure] = [.targetAuthorityChanged, .policyChanged, .authoritativeStateUnavailable, .reportUnavailable]
            #expect(after == (postStart.contains(reason) ? .postStartFailed(reason) : nil))
            for failure in [before, after].compactMap({ $0 }) {
                #expect(failure.recovery == .replayFailure)
                #expect(failure.applying(.resultReceipt) == nil)
                #expect(failure.applying(.failureReceipt) == .completed)
            }
        }
    }

    @Test("Only transient delivery failures retry, and only for the bounded delivery window")
    func retries() {
        let attempts: [Delivery] = [.retry(afterSeconds: 5), .retry(afterSeconds: 10), .retry(afterSeconds: 20), .retry(afterSeconds: 40), .exhausted]
        for (index, expected) in attempts.enumerated() {
            #expect(Delivery.afterFailure(.transient, attempts: UInt64(index + 1)) == expected)
        }
        #expect(Delivery.afterFailure(.transient, attempts: .max) == .exhausted)
        #expect(Delivery.afterFailure(.transient, attempts: 0) == .exhausted)
        #expect(Delivery.afterFailure(.refused, attempts: 1) == .refused)
        #expect(Delivery.afterFailure(.unauthorized, attempts: 1) == .unauthorized)
        #expect(Delivery.afterFailure(.cancelled, attempts: 1) == .cancelled)
    }

    @Test("No successor overtakes failure, output, result or uncertain recovery")
    func drain() {
        func next(_ disposition: Delivery.Disposition, failure: Bool = false, output: Bool = false, result: Bool = false) -> Delivery.Next {
            Delivery.next(after: disposition, pendingFailure: failure, pendingOutput: output, pendingResult: result)
        }
        for disposition in [Delivery.Disposition.terminalReplay, .recoveredPendingReport, .executed(reportDeliveryPending: false)] {
            #expect(next(disposition, failure: true, output: true, result: true) == .deliverFailure)
            #expect(next(disposition, output: true, result: true) == .deliverOutput)
            #expect(next(disposition, result: true) == .deliverResult)
            #expect(next(disposition) == .poll)
        }
        let blocked: [Delivery.Disposition] = [
            .executed(reportDeliveryPending: true), .reportDeliveryPending, .journalAuthorityUnavailableOrCorrupt, .startOutcomeUnknown,
            .reportRecoveryUnavailableOrCorrupt, .targetAuthorityChanged, .policyChanged,
        ]
        for disposition in blocked { #expect(next(disposition) == .wait(seconds: OperationTransportLimitsV1.recoveryPollSeconds)) }
        #expect(next(.upgradeSafetyDeferred(retryAfterSeconds: 0)) == .wait(seconds: 1))
        #expect(next(.upgradeSafetyDeferred(retryAfterSeconds: 300)) == .wait(seconds: 300))
    }
}
