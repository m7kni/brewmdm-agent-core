import BrewMDMProtocol
import Foundation

/// Failure reasons shared by the remote operation journal and delivery client.
public enum OperationFailure: String, Error, Sendable, CaseIterable {
    case targetAuthorityChanged = "target-authority-changed"
    case policyRefreshUnavailable = "policy-refresh-unavailable"
    case policyChanged = "policy-changed"
    case authoritativeStateUnavailable = "authoritative-state-unavailable"
    case mirrorAdmissionRefused = "mirror-admission-refused"
    case mirrorAdmissionUnavailable = "mirror-admission-unavailable"
    case reportUnavailable = "report-construction-or-reservation-unavailable"

    public enum Refresh: Sendable {
        case unavailable
        case refreshed(PolicyIdentityV1?)
    }

    /// Check both sides of a policy refresh. After an accepted start, a failed
    /// refresh or changed authority during refresh invalidates recovery.
    public static func checkAuthority(
        offer: OperationOfferV1, beforeRefresh: TargetBindingV1?, refresh: Refresh,
        afterRefresh: TargetBindingV1?, recoveringStart: Bool
    ) throws(Self) {
        guard beforeRefresh == offer.targetBinding else { throw .targetAuthorityChanged }
        guard case .refreshed(let current) = refresh else { throw recoveringStart ? .policyChanged : .policyRefreshUnavailable }
        guard current == offer.policyIdentity else { throw .policyChanged }
        guard afterRefresh == offer.targetBinding else { throw recoveringStart ? .policyChanged : .targetAuthorityChanged }
    }
}

/// The product binds every event to the exact journalled operation, attempt and offer
/// digest. It must persist the new phase and corresponding bytes before delivery.
public enum OperationProgress: Equatable, Sendable {
    case received
    case preflightAccepted
    case startPending
    case startAccepted
    case reportPending
    case resultPending
    case prelaunchFailed(OperationFailure)
    case postStartFailed(OperationFailure)
    case completed

    public enum Event: Sendable {
        case preflight, acknowledgementReceipt, startReceipt
        case report(HomebrewContainmentOutcomeV1)
        case reportReceipt, resultReceipt
        case failure(OperationFailure)
        case failureReceipt
    }

    public enum Recovery: Equatable, Sendable {
        case revalidate, replayAcknowledgement, replayStart, reconcile, replayReport, replayResult, replayFailure, settled
    }

    /// Two boundaries are recorded in companion files by the product. Supply only
    /// independently verified evidence for this exact attempt.
    public enum Evidence: Sendable {
        case none, pendingStartRequest, failureReceipt
    }

    /// Decode the strict journal record and match its authority before resuming.
    /// The product still owns validating the actual retained message and receipt bytes.
    public static func restore(journal: Data, offer: OperationOfferV1, evidence: Evidence) throws -> Self {
        let record = try decodeOperationJournalRecordV1(journal)
        guard verifyOperationOfferDigestV1(offer), record.operationId == offer.operationId,
            record.deliveryAttemptId == offer.deliveryAttemptId, record.offerDigest == offer.offerDigest,
            record.targetBinding == offer.targetBinding, record.policyIdentity == offer.policyIdentity
        else { throw OperationProtocolError.invalidProtocol }
        switch (record.phase, record.terminalDisposition, evidence) {
        case ("received", nil, .none): return .received
        case ("preflight-accepted", nil, .none): return .preflightAccepted
        case ("preflight-accepted", nil, .pendingStartRequest): return .startPending
        case ("start-accepted", nil, .none): return .startAccepted
        case ("terminal", "report-pending", .none): return .reportPending
        case ("terminal", "result-pending", .none): return .resultPending
        case ("terminal", "completed", .none): return .completed
        case ("terminal", "prelaunch-failed", _), ("terminal", "post-start-failed", _):
            let prior: Self = record.terminalDisposition == "prelaunch-failed" ? .received : .startAccepted
            guard evidence != .pendingStartRequest, let reason = record.failureReason.flatMap(OperationFailure.init(rawValue:)),
                let failure = prior.applying(.failure(reason))
            else { throw OperationProtocolError.invalidProtocol }
            return evidence == .failureReceipt ? .completed : failure
        default: throw OperationProtocolError.invalidProtocol
        }
    }

    public var recovery: Recovery {
        switch self {
        case .received: .revalidate
        case .preflightAccepted: .replayAcknowledgement
        case .startPending: .replayStart
        case .startAccepted: .reconcile
        case .reportPending: .replayReport
        case .resultPending: .replayResult
        case .prelaunchFailed, .postStartFailed: .replayFailure
        case .completed: .settled
        }
    }

    /// Nil means the event cannot advance this journal. A repeated receipt is
    /// checked against the retained bytes by the product, never treated as a new start.
    public func applying(_ event: Event) -> Self? {
        switch (self, event) {
        case (.received, .preflight): return .preflightAccepted
        case (.preflightAccepted, .acknowledgementReceipt): return .startPending
        case (.startPending, .startReceipt): return .startAccepted
        case (.received, .report(let outcome)) where Self.noStart(outcome): return .reportPending
        case (.startAccepted, .report): return .reportPending
        case (.reportPending, .reportReceipt): return .resultPending
        case (.resultPending, .resultReceipt), (.prelaunchFailed, .failureReceipt), (.postStartFailed, .failureReceipt): return .completed
        case (.received, .failure(let reason)), (.preflightAccepted, .failure(let reason)), (.startPending, .failure(let reason)):
            return reason == .reportUnavailable ? nil : .prelaunchFailed(reason)
        case (.startAccepted, .failure(let reason)):
            switch reason {
            case .targetAuthorityChanged, .authoritativeStateUnavailable, .policyChanged, .reportUnavailable: return .postStartFailed(reason)
            default: return nil
            }
        default: return nil
        }
    }

    private static func noStart(_ outcome: HomebrewContainmentOutcomeV1) -> Bool {
        switch outcome {
        case .policyUnavailableOrCorrupt, .targetDenied, .predictionUnavailableOrAmbiguous, .predictedMemberDenied, .preStateChanged: true
        default: false
        }
    }
}

/// Scheduling decisions only. A retry always uses the retained request bytes.
public enum OperationDelivery: Equatable, Sendable {
    case retry(afterSeconds: UInt64)
    case refused, unauthorized, cancelled, exhausted

    public enum Failure: Sendable { case refused, unauthorized, cancelled, transient }

    /// Count the failed request as one attempt. A refusal or lost session never enters backoff.
    public static func afterFailure(_ failure: Failure, attempts: UInt64) -> Self {
        switch failure {
        case .refused: return .refused
        case .unauthorized: return .unauthorized
        case .cancelled: return .cancelled
        case .transient:
            guard attempts > 0, attempts < OperationTransportLimitsV1.maximumDeliveryAttempts else { return .exhausted }
            let multiplier = UInt64(1) << min(attempts - 1, 63)
            let delay = OperationTransportLimitsV1.retryBaseSeconds.multipliedReportingOverflow(by: multiplier)
            let cap = OperationTransportLimitsV1.retryMaximumSeconds
            return .retry(afterSeconds: delay.overflow ? cap : min(cap, delay.partialValue))
        }
    }

    public enum Disposition: Sendable {
        case terminalReplay, recoveredPendingReport
        case executed(reportDeliveryPending: Bool)
        case reportDeliveryPending, reportRecoveryUnavailableOrCorrupt, startOutcomeUnknown
        case journalAuthorityUnavailableOrCorrupt, targetAuthorityChanged, policyChanged
        case upgradeSafetyDeferred(retryAfterSeconds: UInt64)
    }

    /// Run again after recovery, since reconciliation can itself leave a failure or result.
    public enum Next: Equatable, Sendable {
        case deliverFailure, deliverOutput, deliverResult, poll
        case wait(seconds: UInt64)
    }

    public static func next(after disposition: Disposition, pendingFailure: Bool, pendingOutput: Bool, pendingResult: Bool) -> Next {
        switch disposition {
        case .upgradeSafetyDeferred(let seconds): return .wait(seconds: max(1, seconds))
        case .terminalReplay, .recoveredPendingReport, .executed(reportDeliveryPending: false):
            if pendingFailure { return .deliverFailure }
            if pendingOutput { return .deliverOutput }
            if pendingResult { return .deliverResult }
            return .poll
        default: return .wait(seconds: OperationTransportLimitsV1.recoveryPollSeconds)
        }
    }
}
