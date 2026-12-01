import BrewMDMProtocol
import Foundation

extension HomebrewInventorySourceV2 {
  /// Builds a conformant snapshot from the same observation's installed, outdated and version
  /// captures. The product supplies its build variant and the original collection time.
  public static func encodeSnapshot(
    installedJSON: Data,
    outdatedJSON: Data,
    versionOutput: Data,
    collectedAt: String,
    agentVersion: String,
    endpointUpdateVariant: EndpointUpdateVariantV1
  ) throws -> Data {
    let installed = try decodeAndProject(installedJSON)
    let outdated = try decodeOutdatedAndProject(outdatedJSON, installed: installed)
    let content = HomebrewInventoryContentV2(
      hashRevision: HomebrewInventoryProtocolV2.contentHashRevision,
      installed: installed,
      outdated: outdated,
      catalogueMetadata: []
    )
    let snapshot = HomebrewInventorySnapshotV2(
      collectedAt: collectedAt,
      agentVersion: agentVersion,
      endpointUpdateVariant: endpointUpdateVariant,
      sourceVersions: try parseVersions(versionOutput),
      content: content,
      contentHash: try HomebrewInventoryConformance.contentHash(for: content)
    )
    let bytes = try JSONEncoder().encode(snapshot)
    _ = try HomebrewInventoryConformance.decodeSnapshotV2(from: bytes)
    return bytes
  }
}

/// Keeps at most one unconfirmed v2 observation in memory for one enrolled device.
/// No timer, persistence or connection is created. Each call makes at most one delivery attempt.
public actor HomebrewInventoryReporter {
  public enum Delivery: Equatable, Sendable {
    case committed, replayed, refused
  }

  public enum SubmissionError: Error, Equatable {
    case observationPending, uploadInProgress
  }

  /// Bound to the same authority and device for this reporter's lifetime. The caller must check
  /// the receipt, throw for an unconfirmed outcome and return `refused` only for a final refusal.
  public typealias Send = @Sendable (_ enrolledDeviceID: UUID, _ body: Data) async throws -> Delivery

  private enum State {
    case idle, sending, pending(Data)
  }

  private let enrolledDeviceID: UUID
  private let send: Send
  private var state: State = .idle

  public init(enrolledDeviceID: UUID, send: @escaping Send) {
    self.enrolledDeviceID = enrolledDeviceID
    self.send = send
  }

  /// Rejects malformed or digest-mismatched input before calling the sender. A later observation
  /// cannot displace a pending one, even while the sender is suspended.
  public func submit(_ body: Data) async throws -> Delivery {
    switch state {
    case .idle: break
    case .pending: throw SubmissionError.observationPending
    case .sending: throw SubmissionError.uploadInProgress
    }
    _ = try HomebrewInventoryConformance.decodeSnapshotV2(from: body)
    // Cancellation before delivery leaves the idle slot untouched.
    try Task.checkCancellation()
    state = .sending
    return try await deliver(body)
  }

  /// Retries the original bytes once, or returns nil if no delivery is outstanding.
  public func retryPending() async throws -> Delivery? {
    switch state {
    case .idle: return nil
    case .sending: throw SubmissionError.uploadInProgress
    case .pending(let body):
      // Cancellation before a retry leaves the original observation pending.
      try Task.checkCancellation()
      state = .sending
      return try await deliver(body)
    }
  }

  private func deliver(_ body: Data) async throws -> Delivery {
    do {
      let result = try await send(enrolledDeviceID, body)
      state = .idle
      return result
    } catch {
      state = .pending(body)
      throw error
    }
  }
}
