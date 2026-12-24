import BrewMDMDeviceReporting
import BrewMDMProtocol
import Foundation
import Testing

private struct OperationProof {
    typealias Event = OperationEvidence.Event
    let preflight: Event
    let ack: Event
    let start: Event
    let observed: Event
    let result: Event
    let resultReceipt: Data
    let failure: Data
    let failureReceipt: Data

    init(_ offer: OperationOfferV1, deviceTime: UInt64? = nil) throws {
        let now = offer.offeredAt
        let local = deviceTime ?? now
        func encoded(_ value: some Encodable) throws -> Data {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return try encoder.encode(value)
        }

        func snapshot(_ seconds: Int) throws -> Data {
            var value = try reportSnapshot()
            let clock = ISO8601DateFormatter()
            clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            // An installed cask has no part in a formula operation and must not stop it.
            value.content.installed.casks = [
                HomebrewInventoryCaskV1(
                    identity: .init(kind: .cask, tap: "homebrew/cask", token: "example"), installedVersion: "1.0", pinned: false, pinnedVersion: nil,
                    autoUpdates: nil, outdated: false)
            ]
            value.contentHash = try HomebrewInventoryConformance.contentHash(for: value.content)
            value.collectedAt = clock.string(from: Date(timeIntervalSince1970: Double(local) + Double(seconds)))
            return try encoded(value)
        }

        func message(_ schema: String, _ fields: [String: Any]) throws -> Data {
            var object = fields
            object["schemaId"] = schema
            object["protocolVersion"] = 1
            object["operationId"] = offer.operationId
            object["deliveryAttemptId"] = offer.deliveryAttemptId
            object["offerDigest"] = offer.offerDigest
            return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) + Data("\n".utf8)
        }

        let plan = HomebrewDependencyPlanV2(operation: offer.operation, target: offer.target, references: [offer.target])
        let pre = try snapshot(0)
        preflight = .preflightAccepted(plan: try encoded(plan), preState: pre)
        ack = .startPending(
            acknowledgement: try message(
                OperationSchemaIDsV1.operation_acknowledgement_receipt, ["acceptedAt": now, "state": "acknowledged", "journalDigest": offer.requestDigest]))
        let policy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(offer.policyIdentity))
        start = .startAccepted(receipt: try message(OperationSchemaIDsV1.operation_start_receipt, ["acceptedAt": now, "state": "running", "policyIdentity": policy]))
        observed = .observed(try snapshot(75))
        let manifest = OperationOutputManifestV1(
            disposition: "not-captured", chunkDigests: [], aggregateDigest: "47DEQpj8HBSa-_TImW-5JCeuQeRkm5NMpJWZG3hSuFU", redactedBytes: 0, truncated: false)
        let response = OperationResultV1(
            operationId: offer.operationId, deliveryAttemptId: offer.deliveryAttemptId, offerDigest: offer.offerDigest,
            journalDigest: offer.requestDigest, postStateDigest: offer.requestDigest, containmentReportDigest: offer.requestDigest,
            outputManifest: manifest, completedAt: local + 90)
        result = .resultPending(try encoded(response) + Data("\n".utf8))
        let digest = try DeviceAuthenticationProtocolV2.encodeCanonicalBase64URL(hashOperationV1(.outputManifest(manifest)))
        resultReceipt = try message(
            OperationSchemaIDsV1.operation_result_receipt,
            ["acceptedAt": now + 90, "containmentReportDigest": offer.requestDigest, "outputManifestDigest": digest, "targetState": "succeeded"])
        let refusal: [String: Any] = ["journalDigest": offer.requestDigest, "stage": "prelaunch", "failureReason": "policy-changed"]
        failure = try message(OperationSchemaIDsV1.operation_failure_request, refusal.merging(["failedAt": local + 60]) { _, new in new })
        failureReceipt = try message(
            OperationSchemaIDsV1.operation_failure_receipt, refusal.merging(["acceptedAt": now + 60, "targetState": "failed"]) { _, new in new })
    }
}

@Suite("Formula operation evidence")
struct OperationEvidenceTests {
    typealias Refusal = OperationEvidence.Refusal
    typealias Examples = OperationExamples

    private func replacing(_ field: String, with value: Any, in bytes: Data) throws -> Data {
        var object = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        object[field] = value
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) + Data("\n".utf8)
    }

    private func mismatches(_ receipt: Data) throws -> [Data] {
        try [
            replacing("operationId", with: "60000000-0000-4000-8000-000000000006", in: receipt),
            replacing("deliveryAttemptId", with: "70000000-0000-4000-8000-000000000007", in: receipt),
            replacing("offerDigest", with: Examples.digest(Data("another offer".utf8)), in: receipt),
        ]
    }

    @Test("Receipts survive restart with independent clocks", arguments: [-86400, -300, -1, 1, 300, 86400])
    func clockSkew(seconds: Int) throws {
        let offer = try Examples.offer(offeredAt: 100_000)
        let local = UInt64(Int(offer.offeredAt) + seconds)
        let proof = try OperationProof(offer, deviceTime: local)
        guard case .startPending(let ack) = proof.ack, case .startAccepted(let start) = proof.start else {
            Issue.record("Missing receipt")
            return
        }
        var entry = try OperationEvidence(offer: offer)
        func record(_ event: OperationEvidence.Event, _ offset: UInt64 = 0) throws {
            try entry.append(event, at: local + offset, currentPolicy: offer.policyIdentity)
        }
        func reopened(_ journal: OperationEvidence) throws -> OperationEvidence {
            try JSONDecoder().decode(OperationEvidence.self, from: JSONEncoder().encode(journal))
        }
        try record(.received)
        try record(proof.preflight)
        for mismatch in try mismatches(ack) {
            #expect(throws: Refusal.conflict) { try record(.startPending(acknowledgement: mismatch)) }
        }
        try record(proof.ack)
        entry = try reopened(entry)

        var refused = entry
        try refused.append(.resultPending(proof.failure), at: local + 60, currentPolicy: nil)
        refused = try reopened(refused)
        for mismatch in try mismatches(proof.failureReceipt) {
            #expect(throws: Refusal.conflict) { try refused.checkCompletion(mismatch) }
        }
        let wrongDigest = Examples.digest(Data("another journal".utf8))
        #expect(throws: Refusal.conflict) { try refused.checkCompletion(replacing("journalDigest", with: wrongDigest, in: proof.failureReceipt)) }
        try refused.checkCompletion(proof.failureReceipt)

        for mismatch in try mismatches(start) {
            #expect(throws: Refusal.conflict) { try record(.startAccepted(receipt: mismatch)) }
        }
        try record(proof.start)
        try record(.awaitingInventory, 1)
        try record(proof.observed, 75)
        try record(proof.result, 90)
        entry = try reopened(entry)
        for mismatch in try mismatches(proof.resultReceipt) {
            #expect(throws: Refusal.conflict) { try entry.checkCompletion(mismatch) }
        }
        for field in ["containmentReportDigest", "outputManifestDigest"] {
            #expect(throws: Refusal.conflict) { try entry.checkCompletion(replacing(field, with: wrongDigest, in: proof.resultReceipt)) }
        }
        try entry.checkCompletion(proof.resultReceipt)
    }

    @Test("Server receipts cannot precede the offer or each other, even across a restart")
    func serverOrder() throws {
        let offer = try Examples.offer()
        let proof = try OperationProof(offer)
        let now = offer.offeredAt
        guard case .startPending(let ack) = proof.ack, case .startAccepted(let start) = proof.start else {
            Issue.record("Missing receipt")
            return
        }
        var entry = try OperationEvidence(offer: offer)
        func record(_ event: OperationEvidence.Event, _ offset: UInt64 = 0) throws {
            try entry.append(event, at: now + offset, currentPolicy: offer.policyIdentity)
        }
        try record(.received)
        try record(proof.preflight)
        for invalid in [now - 1, offer.leaseExpiresAt] {
            let receipt = try replacing("acceptedAt", with: invalid, in: ack)
            #expect(throws: Refusal.conflict) { try record(.startPending(acknowledgement: receipt)) }
        }
        try record(.startPending(acknowledgement: replacing("acceptedAt", with: now + 1, in: ack)), 1)
        var refused = entry
        try refused.append(.resultPending(proof.failure), at: now + 60, currentPolicy: nil)
        #expect(throws: Refusal.conflict) { try refused.checkCompletion(replacing("acceptedAt", with: now, in: proof.failureReceipt)) }
        #expect(throws: Never.self) { try refused.checkCompletion(replacing("acceptedAt", with: now + 59, in: proof.failureReceipt)) }
        for invalid in [now, offer.leaseExpiresAt] {
            let receipt = try replacing("acceptedAt", with: invalid, in: start)
            #expect(throws: Refusal.conflict) { try record(.startAccepted(receipt: receipt), 2) }
        }
        try record(.startAccepted(receipt: replacing("acceptedAt", with: now + 2, in: start)), 2)

        var interrupted = entry
        let failure = try replacing("stage", with: "post-start", in: proof.failure)
        let receipt = try replacing("stage", with: "post-start", in: proof.failureReceipt)
        try interrupted.append(.resultPending(failure), at: now + 60, currentPolicy: nil)
        #expect(throws: Refusal.conflict) { try interrupted.checkCompletion(replacing("acceptedAt", with: now + 1, in: receipt)) }
        #expect(throws: Never.self) { try interrupted.checkCompletion(replacing("acceptedAt", with: now + 2, in: receipt)) }

        try record(.awaitingInventory, 3)
        try record(proof.observed, 75)
        try record(proof.result, 90)
        entry = try JSONDecoder().decode(OperationEvidence.self, from: JSONEncoder().encode(entry))
        #expect(throws: Refusal.conflict) { try entry.checkCompletion(replacing("acceptedAt", with: now + 1, in: proof.resultReceipt)) }
        #expect(throws: Never.self) { try entry.checkCompletion(replacing("acceptedAt", with: now + 89, in: proof.resultReceipt)) }
        try entry.checkCompletion(replacing("acceptedAt", with: offer.leaseExpiresAt + 1, in: proof.resultReceipt))
    }

    @Test("Every recovered step keeps the original bytes and rejects a different delivery attempt")
    func receipts() throws {
        let offer = try Examples.offer(.upgrade)
        let proof = try OperationProof(offer)
        let wrong = try OperationProof(Examples.offer(.uninstall))
        let other = try OperationProof(
            buildOperationOfferV1(
                OperationOfferDraftV1(
                    operationId: offer.operationId, deliveryAttemptId: "50000000-0000-4000-8000-000000000005",
                    requestDigest: offer.requestDigest, targetBinding: offer.targetBinding, operation: offer.operation, target: offer.target,
                    policyIdentity: offer.policyIdentity, offeredAt: offer.offeredAt, leaseExpiresAt: offer.leaseExpiresAt)))
        var entry = try OperationEvidence(offer: offer)
        let now = offer.offeredAt
        func record(_ event: OperationEvidence.Event, _ offset: UInt64 = 0) throws {
            try entry.append(event, at: now + offset, currentPolicy: offer.policyIdentity)
            let bytes = try JSONEncoder().encode(entry)
            let reopened = try JSONDecoder().decode(OperationEvidence.self, from: bytes)
            #expect(reopened == entry)
            #expect(reopened.phase == event)
            entry = reopened
        }
        try record(.received)
        #expect(throws: Refusal.conflict) { try record(wrong.preflight) }
        try record(proof.preflight)
        #expect(throws: Refusal.conflict) { try record(other.ack) }
        try record(proof.ack)
        #expect(throws: Refusal.conflict) { try record(other.start) }
        try record(proof.start)
        try record(.awaitingInventory, 1)
        guard case .preflightAccepted(_, let stale) = proof.preflight else {
            Issue.record("Missing preflight")
            return
        }
        #expect(throws: Refusal.conflict) { try record(.observed(stale), 75) }
        #expect(throws: Refusal.conflict) { try record(proof.observed, 74) }
        #expect(throws: (any Error).self) { try record(proof.result, 90) }
        try record(proof.observed, 75)
        #expect(throws: Refusal.conflict) { try record(other.result, 90) }
        #expect(throws: Refusal.conflict) { try record(.resultPending(proof.failure), 90) }
        try record(proof.result, 90)
        #expect(throws: (any Error).self) { try entry.checkCompletion(proof.resultReceipt.dropLast(2)) }
        #expect(throws: Refusal.conflict) { try entry.checkCompletion(other.resultReceipt) }
        try entry.checkCompletion(proof.resultReceipt)
        // Recovery needs the plan and inventory from before the change, not only the last event.
        #expect(entry.events == [.received, proof.preflight, proof.ack, proof.start, .awaitingInventory, proof.observed, proof.result])
    }

    @Test("A five-minute clock correction does not strand a receipt, observation or result", arguments: 1...6)
    func clockCorrection(before index: Int) throws {
        let offer = try Examples.offer()
        let now = offer.offeredAt
        let original = try OperationProof(offer)
        let corrected = try OperationProof(offer, deviceTime: now - 300)
        var entry = try OperationEvidence(offer: offer)
        let events: [OperationEvidence.Event] = [
            .received, index == 1 ? corrected.preflight : original.preflight, original.ack, original.start,
            .awaitingInventory, index <= 5 ? corrected.observed : original.observed, corrected.result,
        ]
        let offsets: [UInt64] = [0, 0, 0, 0, 1, 75, 90]
        for (step, event) in events.enumerated() {
            let time = now + offsets[step] - (step >= index ? 300 : 0)
            if step == index, step == 5 || step == 6 {
                let stale = try OperationProof(offer, deviceTime: now - 301)
                for proof in [stale, original] {
                    #expect(throws: Refusal.conflict) {
                        try entry.append(step == 5 ? proof.observed : proof.result, at: time, currentPolicy: offer.policyIdentity)
                    }
                }
            }
            try entry.append(event, at: time, currentPolicy: offer.policyIdentity)
            entry = try JSONDecoder().decode(OperationEvidence.self, from: JSONEncoder().encode(entry))
        }
        #expect(entry.events == events)
        try entry.checkCompletion(corrected.resultReceipt)
    }

    @Test("A fresh, slow inventory can follow a clock correction while waiting or collecting", arguments: [false, true])
    func slowInventory(stepDuringCollection: Bool) throws {
        let offer = try Examples.offer()
        let now = offer.offeredAt
        let proof = try OperationProof(offer)
        let corrected = try OperationProof(offer, deviceTime: now - 300)
        var entry = try OperationEvidence(offer: offer)
        func record(_ event: OperationEvidence.Event, _ at: UInt64) throws {
            try entry.append(event, at: at, currentPolicy: offer.policyIdentity)
            entry = try JSONDecoder().decode(OperationEvidence.self, from: JSONEncoder().encode(entry))
        }
        for event in [OperationEvidence.Event.received, proof.preflight, proof.ack, proof.start] {
            try record(event, now)
        }
        try record(.awaitingInventory, now + 1)
        if stepDuringCollection {
            // The scan straddled the step. Discard it and sample again.
            #expect(throws: Refusal.conflict) { try record(proof.observed, now - 230) }
        }
        try record(.awaitingInventory, now - 230)
        #expect(entry.events.count == 5)
        guard case .preflightAccepted(_, let old) = proof.preflight else { throw Refusal.unsafe }
        #expect(throws: Refusal.conflict) { try record(.observed(old), now + 2) }
        let earlier = try OperationProof(offer, deviceTime: now - 306)
        #expect(throws: Refusal.conflict) { try record(earlier.observed, now - 215) }
        try record(corrected.observed, now - 215)
        try record(corrected.result, now - 210)
        try entry.checkCompletion(corrected.resultReceipt)
    }

    @Test("A prelaunch refusal can be reported after a backward clock correction")
    func clockCorrectionBeforeFailure() throws {
        let offer = try Examples.offer()
        let now = offer.offeredAt
        let original = try OperationProof(offer)
        let corrected = try OperationProof(offer, deviceTime: now - 300)
        var entry = try OperationEvidence(offer: offer)
        for event in [.received, original.preflight, original.ack] {
            try entry.append(event, at: now, currentPolicy: offer.policyIdentity)
        }
        try entry.append(.resultPending(corrected.failure), at: now - 240, currentPolicy: nil)
        let reopened = try JSONDecoder().decode(OperationEvidence.self, from: JSONEncoder().encode(entry))
        try reopened.checkCompletion(corrected.failureReceipt)
    }

    @Test("A changed policy or an out-of-order server receipt still prevents start after a local clock reversal")
    func refusal() throws {
        let offer = try Examples.offer()
        let proof = try OperationProof(offer)
        let now = offer.offeredAt
        var entry = try OperationEvidence(offer: offer)
        try entry.append(.received, at: now, currentPolicy: offer.policyIdentity)
        #expect(throws: Refusal.invalidTransition) { try entry.append(proof.start, at: now, currentPolicy: offer.policyIdentity) }
        try entry.append(proof.preflight, at: now, currentPolicy: offer.policyIdentity)
        #expect(throws: Refusal.conflict) { try entry.append(proof.ack, at: now, currentPolicy: nil) }
        #expect(throws: Refusal.conflict) { try entry.append(proof.ack, at: now - 1, currentPolicy: nil) }
        guard case .startPending(let ack) = proof.ack else {
            Issue.record("Missing acknowledgement")
            return
        }
        let early = try replacing("acceptedAt", with: now - 1, in: ack)
        #expect(throws: Refusal.conflict) { try entry.append(.startPending(acknowledgement: early), at: now - 1, currentPolicy: offer.policyIdentity) }
        try entry.append(proof.ack, at: now - 1, currentPolicy: offer.policyIdentity)
        try entry.append(.resultPending(proof.failure), at: offer.leaseExpiresAt, currentPolicy: nil)
        try entry.checkCompletion(proof.failureReceipt)
    }

    @Test("A start accepted within the lease is kept when its answer arrives late")
    func lateStart() throws {
        let offer = try Examples.offer()
        let proof = try OperationProof(offer)
        var entry = try OperationEvidence(offer: offer)
        for event in [.received, proof.preflight, proof.ack] { try entry.append(event, at: offer.offeredAt, currentPolicy: offer.policyIdentity) }
        guard case .startAccepted(let receipt) = proof.start else {
            Issue.record("Missing start receipt")
            return
        }
        var fields = try #require(JSONSerialization.jsonObject(with: receipt) as? [String: Any])
        fields["acceptedAt"] = offer.leaseExpiresAt
        let late = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes]) + Data("\n".utf8)
        #expect(throws: Refusal.conflict) { try entry.append(.startAccepted(receipt: late), at: offer.leaseExpiresAt, currentPolicy: offer.policyIdentity) }
        try entry.append(proof.start, at: offer.leaseExpiresAt, currentPolicy: nil)
        let reopened = try JSONDecoder().decode(OperationEvidence.self, from: JSONEncoder().encode(entry))
        #expect(reopened == entry && reopened.phase == proof.start)
    }

    @Test("Existing journal bytes reopen only when all recorded transitions are valid")
    func replay() throws {
        let offer = try Examples.offer()
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(offer))
        let step: [String: Any] = ["at": offer.offeredAt, "event": ["received": [String: String]()]]
        func decode(_ steps: [[String: Any]]) throws -> OperationEvidence {
            let bytes = try JSONSerialization.data(withJSONObject: ["offer": object, "steps": steps], options: [.sortedKeys, .withoutEscapingSlashes])
            let entry = try JSONDecoder().decode(OperationEvidence.self, from: bytes)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            #expect(try encoder.encode(entry) == bytes)
            return entry
        }
        #expect(try decode([step]).phase == .received)
        #expect(throws: Refusal.unsafe) { try decode([]) }
        #expect(throws: Refusal.invalidTransition) { try decode([step, step]) }
    }
}
