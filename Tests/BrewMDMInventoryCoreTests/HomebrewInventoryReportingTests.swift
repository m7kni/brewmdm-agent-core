import BrewMDMInventoryCore
import BrewMDMProtocol
import Foundation
import Testing

struct HomebrewInventoryReportingTests {
  private let deviceID = UUID(uuid: (0, 0, 0, 0, 0, 0, 64, 0, 128, 0, 0, 0, 0, 0, 0, 1))
  private let time = "2026-01-01T00:00:00.000Z"

  private func snapshot(at time: String) throws -> Data {
    try HomebrewInventorySourceV2.encodeSnapshot(
      installedJSON: Data(#"{"formulae":[{"name":"lua","tap":"homebrew/core","installed":[{"version":"5.5.0","installed_on_request":true}],"linked_keg":"5.5.0","keg_only":false,"pinned":false,"outdated":true}],"casks":[]}"#.utf8),
      outdatedJSON: Data(#"{"formulae":[{"name":"lua","installed_versions":["5.5.0"],"current_version":"5.5.1","pinned":false,"pinned_version":null}],"casks":[]}"#.utf8),
      versionOutput: Data("Homebrew 6.0.14\n".utf8), collectedAt: time, agentVersion: "1.0.0",
      endpointUpdateVariant: .test
    )
  }

  @Test func projectionKeepsObservationTimeAndInstalledAndOutdatedFacts() throws {
    let observation = try HomebrewInventoryConformance.decodeSnapshotV2(from: snapshot(at: time))
    #expect(observation.collectedAt == time)
    #expect(observation.endpointUpdateVariant == .test)
    #expect(observation.content.installed.formulae.map(\.identity.token) == ["lua"])
    #expect(observation.content.outdated.formulae.map(\.currentVersion) == ["5.5.1"])
  }

  @Test func replayAfterUncertainDeliveryCannotReplaceOrOverlapTheObservation() async throws {
    let first = try snapshot(at: time)
    let later = try snapshot(at: "2026-01-01T00:01:00.000Z")
    let peer = Fixture()
    let reporter = HomebrewInventoryReporter(enrolledDeviceID: deviceID) { id, body in
      try await peer.deliver(id, body)
    }
    // Re-enter during the first send, without sleep or scheduler assumptions.
    await peer.onFirstAttempt {
      await #expect(throws: HomebrewInventoryReporter.SubmissionError.uploadInProgress) {
        try await reporter.submit(later)
      }
      await #expect(throws: HomebrewInventoryReporter.SubmissionError.uploadInProgress) {
        try await reporter.retryPending()
      }
    }
    await #expect(throws: Fixture.Failure.lostReply) { try await reporter.submit(first) }
    await #expect(throws: HomebrewInventoryReporter.SubmissionError.observationPending) {
      try await reporter.submit(later)
    }
    let result = try await reporter.retryPending()
    #expect(result == .replayed)
    let pending = try await reporter.retryPending()
    #expect(pending == nil)
    let requests = await peer.requests
    #expect(requests.map(\.deviceID) == [deviceID, deviceID])
    #expect(requests.map(\.body) == [first, first])
  }

  @Test func cancelledSubmissionDoesNotCreatePendingDelivery() async throws {
    let body = try snapshot(at: time)
    let peer = Fixture()
    let reporter = HomebrewInventoryReporter(enrolledDeviceID: deviceID) { id, body in
      try await peer.deliver(id, body)
    }
    let cancelled = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await reporter.submit(body)
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    let beforeRetry = await peer.requests
    #expect(beforeRetry.isEmpty)
    let retry = try await reporter.retryPending()
    #expect(retry == nil)
    let afterRetry = await peer.requests
    #expect(afterRetry.isEmpty)
  }

  @Test func cancelledRetryPreservesPendingDeliveryWithoutSending() async throws {
    let body = try snapshot(at: time)
    let peer = Fixture()
    let reporter = HomebrewInventoryReporter(enrolledDeviceID: deviceID) { id, body in
      try await peer.deliver(id, body)
    }
    await peer.onFirstAttempt {}
    await #expect(throws: Fixture.Failure.lostReply) { try await reporter.submit(body) }

    let cancelled = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await reporter.retryPending()
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    let beforeRetry = await peer.requests
    #expect(beforeRetry.map(\.deviceID) == [deviceID])
    #expect(beforeRetry.map(\.body) == [body])

    let retry = try await reporter.retryPending()
    #expect(retry == .replayed)
    let afterRetry = await peer.requests
    #expect(afterRetry.map(\.deviceID) == [deviceID, deviceID])
    #expect(afterRetry.map(\.body) == [body, body])
  }

  @Test func invalidDigestIsNeverDeliveredAndDefinitiveRefusalCanBeFollowedByNewWork() async throws {
    let first = try snapshot(at: time)
    let later = try snapshot(at: "2026-01-01T00:01:00.000Z")
    var wire = try #require(JSONSerialization.jsonObject(with: first) as? [String: Any])
    wire["contentHash"] = String(repeating: "A", count: 43)
    let tampered = try JSONSerialization.data(withJSONObject: wire)
    let reporter = HomebrewInventoryReporter(enrolledDeviceID: deviceID) { _, body in
      if body == first { return .refused }
      #expect(body == later)
      return .committed
    }
    await #expect(throws: HomebrewInventoryProtocolError.self) { try await reporter.submit(tampered) }
    let refused = try await reporter.submit(first)
    #expect(refused == .refused)
    let pending = try await reporter.retryPending()
    #expect(pending == nil)
    let committed = try await reporter.submit(later)
    #expect(committed == .committed)
  }
}

private actor Fixture {
  enum Failure: Error { case lostReply }
  struct Request {
    let deviceID: UUID
    let body: Data
  }
  private(set) var requests: [Request] = []
  private var duringSend: (@Sendable () async -> Void)?

  func onFirstAttempt(_ action: @escaping @Sendable () async -> Void) { duringSend = action }

  func deliver(_ deviceID: UUID, _ body: Data) async throws -> HomebrewInventoryReporter.Delivery {
    requests.append(Request(deviceID: deviceID, body: body))
    if let action = duringSend {
      duringSend = nil
      await action()
      throw Failure.lostReply
    }
    return .replayed
  }
}
