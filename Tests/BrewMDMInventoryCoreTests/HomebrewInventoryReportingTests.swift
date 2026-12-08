import BrewMDMInventoryCore
import BrewMDMProtocol
import Foundation
import Testing

struct HomebrewInventoryReportingTests {
    private let deviceID = UUID(uuid: (0, 0, 0, 0, 0, 0, 64, 0, 128, 0, 0, 0, 0, 0, 0, 1))
    private let collectionTime = "2026-01-01T00:00:00.000Z"

    @Test func encodesTheOriginalObservation() throws {
        let snapshot = try HomebrewInventoryConformance.decodeSnapshotV2(from: observation())
        #expect(snapshot.collectedAt == collectionTime)
        #expect(snapshot.agentVersion == "1.0.0")
        #expect(snapshot.endpointUpdateVariant == .test)
        #expect(snapshot.sourceVersions.homebrewVersion == "6.0.14")
        #expect(snapshot.content.installed.formulae.map(\.identity.token) == ["lua"])
        #expect(snapshot.content.outdated.formulae.map(\.currentVersion) == ["5.5.1"])
    }

    @Test func lostRepliesPreserveTheSameObservationUntilReplay() async throws {
        let first = try observation()
        let later = try observation(at: "2026-01-01T00:01:00.000Z")
        let sender = RecordingSender { attempt in
            if attempt <= 2 { throw LostReply() }
            return attempt == 3 ? .replayed : .committed
        }
        let reporter = makeReporter(sender)

        await #expect(throws: LostReply.self) { try await reporter.submit(first) }
        await #expect(throws: HomebrewInventoryReporter.SubmissionError.observationPending) {
            try await reporter.submit(later)
        }
        await #expect(throws: LostReply.self) { try await reporter.retryPending() }
        await #expect(throws: HomebrewInventoryReporter.SubmissionError.observationPending) {
            try await reporter.submit(later)
        }
        #expect(try await reporter.retryPending() == .replayed)
        #expect(try await reporter.retryPending() == nil)
        #expect(try await reporter.submit(later) == .committed)
        let requests = await sender.requests
        #expect(requests.map(\.deviceID) == [deviceID, deviceID, deviceID, deviceID])
        #expect(requests.map(\.body) == [first, first, first, later])
    }

    enum InFlightOutcome: CaseIterable, Equatable, Sendable {
        case cancelled, committed
    }

    @Test(arguments: InFlightOutcome.allCases)
    func cancellationAfterSenderEntryFollowsTheSenderOutcome(_ outcome: InFlightOutcome) async throws {
        let first = try observation()
        let later = try observation(at: "2026-01-01T00:01:00.000Z")
        let pause = SenderPause()
        let sender = RecordingSender { attempt in
            guard attempt == 1 else { return .replayed }
            await pause.park()
            #expect(Task.isCancelled)
            if outcome == .cancelled { try Task.checkCancellation() }
            return .committed
        }
        let reporter = makeReporter(sender)
        let upload = Task {
            defer { pause.finish() }
            return try await reporter.submit(first)
        }

        // The sender has recorded the request and parked before we cancel. A task that
        // exits without entering the sender finishes the stream instead of hanging the test.
        var arrivals = pause.entered.makeAsyncIterator()
        let entered = await arrivals.next()
        try #require(entered != nil)
        await #expect(throws: HomebrewInventoryReporter.SubmissionError.uploadInProgress) {
            try await reporter.submit(later)
        }
        await #expect(throws: HomebrewInventoryReporter.SubmissionError.uploadInProgress) {
            try await reporter.retryPending()
        }
        upload.cancel()
        await pause.release()

        switch outcome {
        case .cancelled:
            await #expect(throws: CancellationError.self) { try await upload.value }
            await #expect(throws: HomebrewInventoryReporter.SubmissionError.observationPending) {
                try await reporter.submit(later)
            }
            #expect(try await reporter.retryPending() == .replayed)
        case .committed:
            #expect(try await upload.value == .committed)
        }
        #expect(try await reporter.retryPending() == nil)
        let requests = await sender.requests
        #expect(requests.map(\.deviceID) == (outcome == .cancelled ? [deviceID, deviceID] : [deviceID]))
        #expect(requests.map(\.body) == (outcome == .cancelled ? [first, first] : [first]))
    }

    @Test func cancellationBeforeSubmitDoesNotSendOrLeavePendingWork() async throws {
        let body = try observation()
        let sender = RecordingSender { _ in .committed }
        let reporter = makeReporter(sender)
        let upload = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await reporter.submit(body)
        }
        await #expect(throws: CancellationError.self) { try await upload.value }
        #expect(try await reporter.retryPending() == nil)
        let requests = await sender.requests
        #expect(requests.isEmpty)
    }

    @Test func cancellationBeforeRetryLeavesTheOriginalObservationPending() async throws {
        let body = try observation()
        let sender = RecordingSender { attempt in
            if attempt == 1 { throw LostReply() }
            return .replayed
        }
        let reporter = makeReporter(sender)
        await #expect(throws: LostReply.self) { try await reporter.submit(body) }

        let retry = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await reporter.retryPending()
        }
        await #expect(throws: CancellationError.self) { try await retry.value }
        let beforeRetry = await sender.requests
        #expect(beforeRetry.map(\.body) == [body])
        #expect(try await reporter.retryPending() == .replayed)
        let afterRetry = await sender.requests
        #expect(afterRetry.map(\.body) == [body, body])
    }

    @Test func rejectsAnInvalidDigestAndFinishesOnDefinitiveRefusal() async throws {
        let first = try observation()
        let later = try observation(at: "2026-01-01T00:01:00.000Z")
        var damaged = try HomebrewInventoryConformance.decodeSnapshotV2(from: first)
        damaged.contentHash = String(repeating: "A", count: 43)
        let invalid = try JSONEncoder().encode(damaged)
        let sender = RecordingSender { attempt in
            if attempt == 1 { throw LostReply() }
            return attempt == 2 ? .refused : .committed
        }
        let reporter = makeReporter(sender)

        await #expect(throws: HomebrewInventoryProtocolError(.digestMismatch, path: ["contentHash"])) {
            try await reporter.submit(invalid)
        }
        await #expect(throws: LostReply.self) { try await reporter.submit(first) }
        #expect(try await reporter.retryPending() == .refused)
        #expect(try await reporter.retryPending() == nil)
        #expect(try await reporter.submit(later) == .committed)
        let requests = await sender.requests
        #expect(requests.map(\.body) == [first, first, later])
    }

    private func observation(at time: String? = nil) throws -> Data {
        let installed = #"""
            {"formulae":[{"name":"lua","tap":"homebrew/core",
            "installed":[{"version":"5.5.0","installed_on_request":true}],
            "linked_keg":"5.5.0","keg_only":false,"pinned":false,"outdated":true}],"casks":[]}
            """#
        let body = try HomebrewInventorySourceV2.encodeSnapshot(
            installedJSON: Data(installed.utf8),
            outdatedJSON: Data(#"{"formulae":[{"name":"lua","installed_versions":["5.5.0"],"current_version":"5.5.1","pinned":false,"pinned_version":null}],"casks":[]}"#.utf8),
            versionOutput: Data("Homebrew 6.0.14\n".utf8), collectedAt: time ?? collectionTime,
            agentVersion: "1.0.0", endpointUpdateVariant: .test
        )
        // Legal wire whitespace makes a decode/re-encode fail the exact-byte assertions.
        return Data(" \n".utf8) + body + Data("\n".utf8)
    }

    private func makeReporter(_ sender: RecordingSender) -> HomebrewInventoryReporter {
        HomebrewInventoryReporter(enrolledDeviceID: deviceID) { id, body in
            try await sender.send(id, body)
        }
    }
}

private struct LostReply: Error {}

private actor RecordingSender {
    struct Request: Sendable {
        let deviceID: UUID
        let body: Data
    }

    private(set) var requests: [Request] = []
    private let respond: @Sendable (Int) async throws -> HomebrewInventoryReporter.Delivery

    init(_ respond: @escaping @Sendable (Int) async throws -> HomebrewInventoryReporter.Delivery) {
        self.respond = respond
    }

    func send(_ id: UUID, _ body: Data) async throws -> HomebrewInventoryReporter.Delivery {
        requests.append(Request(deviceID: id, body: body))
        return try await respond(requests.count)
    }
}

private actor SenderPause {
    nonisolated let entered: AsyncStream<Void>
    private nonisolated let arrival: AsyncStream<Void>.Continuation
    private var parked: CheckedContinuation<Void, Never>?

    init() {
        let stream = AsyncStream<Void>.makeStream()
        entered = stream.stream
        arrival = stream.continuation
    }

    func park() async {
        await withCheckedContinuation { continuation in
            parked = continuation
            arrival.yield(())
        }
    }

    func release() {
        parked?.resume()
        parked = nil
    }

    nonisolated func finish() { arrival.finish() }
}
