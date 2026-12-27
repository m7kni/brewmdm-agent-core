import BrewMDMProtocol
import Foundation

/// The advisory lock entries for one platform. These describe availability and grant no permission to install.
public struct VersionLockPreview: Sendable {
    public enum Refusal: Error { case assignmentMismatch, missingPlatform }

    public struct Entry: Sendable {
        public let identity: String
        public let version: String
        public let revision: UInt64
        public let dependencies: [String]
        public let unavailableReason: String?
    }

    public let snapshotID: String
    public let digest: String
    public let entries: [Entry]

    /// Pass the assignment from the authenticated policy to bind this view to its exact snapshot and canonical bytes.
    /// Pass nil only to inspect a standalone manifest offline.
    public init(manifest bytes: Data, platform: VersionLockPlatformV1, assignment: VersionLockAssignmentV1?) throws {
        let manifest = try VersionLockProtocolV1.decodeManifest(bytes)
        let hash = try VersionLockProtocolV1.manifestDigest(manifest)
        if let assignment {
            guard assignment.manifestDigest == hash, assignment.snapshotId == manifest.snapshot.id else { throw Refusal.assignmentMismatch }
        }
        guard manifest.platforms.contains(platform) else { throw Refusal.missingPlatform }
        digest = hash
        snapshotID = manifest.snapshot.id
        entries = try manifest.formulae.map { formula in
            let detail = formula.platformDetails?.first { $0.os == platform.os && $0.architecture == platform.architecture }
            guard detail != nil || (platform.os == "macos" && formula.platformDetails == nil) else { throw Refusal.missingPlatform }
            return Entry(
                identity: formula.identity, version: formula.version, revision: formula.revision,
                dependencies: detail?.dependencies ?? formula.dependencies, unavailableReason: detail?.unavailableReason)
        }
    }
}
