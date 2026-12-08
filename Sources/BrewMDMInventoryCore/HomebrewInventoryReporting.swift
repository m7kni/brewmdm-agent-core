import BrewMDMProtocol
import Foundation

extension HomebrewInventorySourceV2 {
    /// Encodes the installed, outdated and version captures from one observation as a validated
    /// v2 snapshot. The caller supplies the original collection time and the agent's identity.
    public static func encodeSnapshot(  // swiftlint:disable:this function_parameter_count
        installedJSON: Data,
        outdatedJSON: Data,
        versionOutput: Data,
        collectedAt: String,
        agentVersion: String,
        endpointUpdateVariant: EndpointUpdateVariantV1
    ) throws -> Data {
        let installed = try decodeAndProject(installedJSON)
        let content = HomebrewInventoryContentV2(
            hashRevision: HomebrewInventoryProtocolV2.contentHashRevision,
            installed: installed,
            outdated: try decodeOutdatedAndProject(outdatedJSON, installed: installed),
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
        let body = try JSONEncoder().encode(snapshot)
        _ = try HomebrewInventoryConformance.decodeSnapshotV2(from: body)
        return body
    }
}

/// Retains one unconfirmed observation in memory for one enrolled device. The product owns when
/// to attempt delivery and supplies its transport. The reporter does not persist or schedule work.
public actor HomebrewInventoryReporter {
    /// A definitive outcome, established by the product transport.
    public enum Delivery: Equatable, Sendable {
        case committed, replayed, refused
    }

    public enum SubmissionError: Error, Equatable {
        case observationPending, uploadInProgress
    }

    /// The sender must stay bound to the enrolled device and its authority. Return only a confirmed
    /// outcome, including a final refusal. Throw when delivery is uncertain, including cancellation
    /// without a definitive response. The reporter cannot infer whether the endpoint committed it.
    public typealias Send = @Sendable (_ enrolledDeviceID: UUID, _ body: Data) async throws -> Delivery

    private enum State {
        case idle
        case sending
        case pending(Data)
    }

    private let enrolledDeviceID: UUID
    private let send: Send
    private var state: State = .idle

    public init(enrolledDeviceID: UUID, send: @escaping Send) {
        self.enrolledDeviceID = enrolledDeviceID
        self.send = send
    }

    /// Validates the wire body and attempts delivery once. Pending and in-flight work cannot be
    /// displaced. Cancellation observed before starting the send leaves the reporter idle.
    public func submit(_ body: Data) async throws -> Delivery {
        switch state {
        case .idle: break
        case .sending: throw SubmissionError.uploadInProgress
        case .pending: throw SubmissionError.observationPending
        }
        _ = try HomebrewInventoryConformance.decodeSnapshotV2(from: body)
        try Task.checkCancellation()
        state = .sending
        return try await deliver(body)
    }

    /// Tries the original bytes once, or returns nil if idle. Cancellation observed before starting
    /// the send leaves the original observation pending.
    public func retryPending() async throws -> Delivery? {
        switch state {
        case .idle: return nil
        case .sending: throw SubmissionError.uploadInProgress
        case .pending(let body):
            try Task.checkCancellation()
            state = .sending
            return try await deliver(body)
        }
    }

    private func deliver(_ body: Data) async throws -> Delivery {
        do {
            let outcome = try await send(enrolledDeviceID, body)
            // A confirmed result is definitive even if the caller cancelled during the send.
            state = .idle
            return outcome
        } catch {
            state = .pending(body)
            throw error
        }
    }
}
