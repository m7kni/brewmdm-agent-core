import BrewMDMProtocol
import Foundation

/// One collection, kept intact across retries. Only a server rejecting the newer
/// schema or its size can receive the same collection without the assessment.
public struct LinuxDeviceFactsReport: Sendable {
    public let body: Data
    public let legacyBody: Data?

    /// A product without a collector returns nil. A collector that could not
    /// establish a complete result supplies an explicit unavailable assessment.
    public init(v3: Data, ubuntuUpdates: (DeviceArchitectureV1) -> UbuntuSecurityUpdatesV5?) throws {
        guard case .linux(let machine) = try DeviceFactsProtocolV3.decode(v3) else {
            throw DeviceInventoryProtocolError.invalidRecord
        }
        guard machine.operatingSystem.distributionId == "ubuntu", machine.operatingSystem.version == "24.04",
            let assessment = ubuntuUpdates(machine.hardware.architecture)
        else {
            body = v3
            legacyBody = nil
            return
        }
        legacyBody = v3
        let record = DeviceFactsV5(linux: machine, ubuntuSecurityUpdates: assessment)
        if let encoded = try? DeviceFactsProtocolV5.encode(record) {
            body = encoded
            return
        }
        // A bad row or an oversized list invalidates the entire observation.
        // Never truncate a list, refresh the observation time or infer zero.
        let state = Self.expired(assessment, at: machine.collectedAt) ? "stale" : "unavailable"
        body = try DeviceFactsProtocolV5.encode(DeviceFactsV5(linux: machine, ubuntuSecurityUpdates: .init(state: state)))
    }

    private static func expired(_ assessment: UbuntuSecurityUpdatesV5, at collectedAt: String) -> Bool {
        let format = ISO8601DateFormatter()
        guard assessment.state == "complete", let start = assessment.observedAt, let end = assessment.indexExpiresAt,
            let observed = format.date(from: start), format.string(from: observed) == start,
            let expiry = format.date(from: end), format.string(from: expiry) == end,
            let collected = format.date(from: collectedAt), observed <= collected
        else { return false }
        return expiry <= collected || collected.timeIntervalSince(observed) > TimeInterval(DeviceFactsLimitsV5.maximumAssessmentAgeSeconds)
    }
}
