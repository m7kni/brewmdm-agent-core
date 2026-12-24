import BrewMDMProtocol
import Foundation

/// A formula operation and the evidence needed to resume it after a restart.
public struct OperationEvidence: Codable, Equatable, Sendable {
    public enum Refusal: Error, Equatable, Sendable {
        case unsafe, conflict, invalidTransition
    }

    /// Retain the original bytes. A restart must never rebuild a message from a newer
    /// observation or assume it can repeat an accepted start.
    public enum Event: Codable, Equatable, Sendable {
        case received
        case preflightAccepted(plan: Data, preState: Data)
        case startPending(acknowledgement: Data)
        case startAccepted(receipt: Data)
        /// If a clock correction invalidates a scan, repeat this marker on the
        /// corrected clock, wait for the next second and collect a fresh snapshot.
        case awaitingInventory
        case observed(Data)
        case resultPending(Data)

        fileprivate var requiresCurrentPolicy: Bool {
            switch self {
            case .received, .preflightAccepted, .startPending: true
            // The server may accept a start whose answer arrives after the lease or policy ends.
            case .startAccepted, .awaitingInventory, .observed, .resultPending: false
            }
        }
    }

    private struct Step: Codable, Equatable, Sendable {
        let event: Event
        let at: UInt64
    }

    public let offer: OperationOfferV1
    private var steps: [Step] = []
    public var phase: Event? { steps.last?.event }
    /// Every recorded event, oldest first, with the original bytes. Recovery reads
    /// the plan and the inventory from before the change here.
    public var events: [Event] { steps.map(\.event) }

    public init(offer: OperationOfferV1) throws {
        guard offer.target.kind == .formula, verifyOperationOfferDigestV1(offer) else { throw Refusal.conflict }
        self.offer = offer
    }

    private enum CodingKeys: String, CodingKey { case offer, steps }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(offer: fields.decode(OperationOfferV1.self, forKey: .offer))
        let history = try fields.decode([Step].self, forKey: .steps)
        guard !history.isEmpty else { throw Refusal.unsafe }
        // Replay against the recorded policy. A newer policy may block a new start
        // but must never prevent recovery of an operation that already started.
        for step in history { try append(step.event, at: step.at, currentPolicy: offer.policyIdentity) }
        guard steps.count == history.count else { throw Refusal.invalidTransition }
    }

    public mutating func append(_ event: Event, at now: UInt64, currentPolicy: PolicyIdentityV1?) throws {
        if event.requiresCurrentPolicy, currentPolicy != offer.policyIdentity { throw Refusal.conflict }
        // The transition sequence orders the journal. A wall clock correction
        // cannot reorder a server receipt or undo a launch.
        let previous = steps.last?.at ?? now
        switch (phase, event) {
        case (nil, .received), (.startAccepted, .awaitingInventory): break
        case (.awaitingInventory, .awaitingInventory) where now < previous:
            // Replace only the lower bound for a fresh scan. The start receipt
            // stays final, and repeated corrections cannot grow the journal.
            steps.removeLast()
        case (.received, .preflightAccepted(let bytes, let preState)):
            guard bytes.count <= OperationTransportLimitsV1.messageIngressBytes else { throw Refusal.unsafe }
            let plan = try JSONDecoder().decode(HomebrewDependencyPlanV2.self, from: bytes)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            guard try encoder.encode(plan) == bytes, plan.operation == offer.operation, plan.target == offer.target,
                plan.references.allSatisfy({ $0.kind == .formula })
            else { throw Refusal.conflict }
            _ = try buildHomebrewDependencyPlanBytesV2(operation: plan.operation, target: plan.target, references: plan.references)
            try checkInventory(preState, after: previous, at: now, preflight: true)
        case (.preflightAccepted, .startPending(let bytes)):
            let ack = try decodeOperationAcknowledgementReceiptV1(bytes)
            guard ack.acceptedAt < offer.leaseExpiresAt else { throw Refusal.conflict }
            try match(ack.operationId, ack.deliveryAttemptId, ack.offerDigest, ack.acceptedAt, serverTimes())
        case (.startPending, .startAccepted(let bytes)):
            let receipt = try decodeOperationStartReceiptV1(bytes)
            guard receipt.policyIdentity == offer.policyIdentity, receipt.acceptedAt < offer.leaseExpiresAt else { throw Refusal.conflict }
            try match(receipt.operationId, receipt.deliveryAttemptId, receipt.offerDigest, receipt.acceptedAt, serverTimes())
        case (.awaitingInventory, .observed(let bytes)):
            try checkInventory(bytes, after: previous, at: now, preflight: false)
        case (_, .resultPending(let bytes)):
            try checkResult(bytes, times: min(previous, now)...now)
        default: throw Refusal.invalidTransition
        }
        steps.append(Step(event: event, at: now))
    }

    private func checkResult(_ bytes: Data, times: ClosedRange<UInt64>) throws {
        let stage: String
        switch phase {
        case .received, .preflightAccepted, .startPending: stage = "prelaunch"
        case .startAccepted, .awaitingInventory: stage = "post-start"
        case .observed:
            if let result = try? decodeOperationResultV1(bytes) {
                return try match(result.operationId, result.deliveryAttemptId, result.offerDigest, result.completedAt, times)
            }
            stage = "post-start"
        default: throw Refusal.invalidTransition
        }
        let failure = try decodeOperationFailureRequestV1(bytes)
        guard failure.stage == stage else { throw Refusal.conflict }
        try match(failure.operationId, failure.deliveryAttemptId, failure.offerDigest, failure.failedAt, times)
    }

    public func checkCompletion(_ bytes: Data) throws {
        guard case .resultPending(let pending) = phase else { throw Refusal.invalidTransition }
        if let result = try? decodeOperationResultV1(pending) {
            let receipt = try decodeOperationResultReceiptV1(bytes)
            let digest = try hashOperationV1(.outputManifest(result.outputManifest))
            guard receipt.containmentReportDigest == result.containmentReportDigest,
                receipt.outputManifestDigest == DeviceAuthenticationProtocolV2.encodeCanonicalBase64URL(digest)
            else { throw Refusal.conflict }
            try match(receipt.operationId, receipt.deliveryAttemptId, receipt.offerDigest, receipt.acceptedAt, serverTimes())
        } else {
            let failure = try decodeOperationFailureRequestV1(pending)
            let receipt = try decodeOperationFailureReceiptV1(bytes)
            guard receipt.journalDigest == failure.journalDigest, receipt.stage == failure.stage, receipt.failureReason == failure.failureReason else {
                throw Refusal.conflict
            }
            try match(receipt.operationId, receipt.deliveryAttemptId, receipt.offerDigest, receipt.acceptedAt, serverTimes())
        }
    }

    // Only server receipts advance the server clock. Derive the lower bound
    // from the original bytes so reopening the journal uses the same evidence.
    // Completion, unlike acknowledgement and start, may follow lease expiry.
    private func serverTimes() throws -> ClosedRange<UInt64> {
        for step in steps.reversed() {
            switch step.event {
            case .startAccepted(let bytes):
                return try decodeOperationStartReceiptV1(bytes).acceptedAt...UInt64.max
            case .startPending(let bytes):
                return try decodeOperationAcknowledgementReceiptV1(bytes).acceptedAt...UInt64.max
            default: continue
            }
        }
        return offer.offeredAt...UInt64.max
    }

    private func match(_ operation: String, _ attempt: String, _ digest: String, _ at: UInt64, _ times: ClosedRange<UInt64>) throws {
        guard operation == offer.operationId, attempt == offer.deliveryAttemptId, digest == offer.offerDigest, times.contains(at) else { throw Refusal.conflict }
    }

    private func checkInventory(_ bytes: Data, after previous: UInt64, at now: UInt64, preflight: Bool) throws {
        let snapshot = try HomebrewInventoryConformance.decodeSnapshotV2(from: bytes)
        let clock = ISO8601DateFormatter()
        clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        // A repeated wall-clock interval can include the preflight timestamp.
        // It can never turn the preflight itself into a post-launch observation.
        if !preflight, case .preflightAccepted(_, let before) = steps[1].event {
            guard try HomebrewInventoryConformance.decodeSnapshotV2(from: before).collectedAt != snapshot.collectedAt else { throw Refusal.conflict }
        }
        // Without a new marker there is no evidence for a longer window.
        let earliest = now < previous ? Double(now) : Double(previous) + (preflight ? 0 : 1)
        guard let time = clock.date(from: snapshot.collectedAt)?.timeIntervalSince1970,
            time < Double(now) + 1, time >= earliest
        else { throw Refusal.conflict }
    }
}
