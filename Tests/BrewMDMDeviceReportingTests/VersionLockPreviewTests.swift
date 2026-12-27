import BrewMDMDeviceReporting
import BrewMDMProtocol
import Foundation
import Testing

@Suite struct VersionLockPreviewTests {
    @Test func platformSelectionAndAssignment() throws {
        let arm = VersionLockPlatformV1(os: "linux", architecture: "arm64")
        let intel = VersionLockPlatformV1(os: "linux", architecture: "x86_64")
        let library = "homebrew/core/libexample"
        let app = "homebrew/core/tool"
        func formula(_ name: String, needsLibrary: Bool) -> VersionLockFormulaV1 {
            let armBottle = VersionLockBottleV1(os: "linux", architecture: "arm64", tag: "arm64_linux", sha256: String(repeating: "a", count: 64))
            let intelBottle = VersionLockBottleV1(os: "linux", architecture: "x86_64", tag: "x86_64_linux", sha256: String(repeating: "b", count: 64))
            return VersionLockFormulaV1(
                identity: name, version: "2.5", revision: 1, dependencies: [], bottles: needsLibrary ? [armBottle] : [armBottle, intelBottle],
                platformDetails: [
                    .init(os: "linux", architecture: "arm64", dependencies: needsLibrary ? [library] : []),
                    .init(os: "linux", architecture: "x86_64", dependencies: [], unavailableReason: needsLibrary ? "no bottle" : nil),
                ])
        }
        let manifest = VersionLockVisibilityManifestV1(
            manifestId: "00112233-4455-6677-8899-aabbccddeeff", createdAt: "2026-12-01T00:00:00Z", generatorVersion: "test",
            brewfileSourceDigest: String(repeating: "1", count: 64), snapshot: .init(id: "baseline", tapCommit: String(repeating: "2", count: 40)),
            platforms: [arm, intel], formulae: [formula(library, needsLibrary: false), formula(app, needsLibrary: true)])
        let bytes = try VersionLockProtocolV1.canonicalManifestBytes(manifest)
        let digest = try VersionLockProtocolV1.manifestDigest(manifest)
        let assignmentJSON = """
            {"schemaId":"urn:brewmdm:protocol:version-lock-assignment:v1","schemaVersion":1,"semantic":"advisory-desired-state",
            "requiredConsumerCapability":"version-locking-visibility/v1","effectiveRevision":1,"manifestDigest":"\(digest)",
            "snapshotId":"baseline","issuedAt":"2026-12-01T00:00:01Z"}
            """
        var assignment = try JSONDecoder().decode(VersionLockAssignmentV1.self, from: Data(assignmentJSON.utf8))
        let available = try VersionLockPreview(manifest: bytes, platform: arm, assignment: assignment)
        let entry = try #require(available.entries.first { $0.identity == app })
        #expect(entry.dependencies == [library] && entry.unavailableReason == nil)
        let absent = try VersionLockPreview(manifest: bytes, platform: intel, assignment: nil)
        let missing = try #require(absent.entries.first { $0.identity == app })
        #expect(missing.dependencies.isEmpty && missing.unavailableReason == "no bottle")
        #expect(throws: VersionLockPreview.Refusal.missingPlatform) {
            try VersionLockPreview(manifest: bytes, platform: .init(os: "macos", architecture: "arm64"), assignment: nil)
        }
        assignment.snapshotId = "different"
        #expect(throws: VersionLockPreview.Refusal.assignmentMismatch) { try VersionLockPreview(manifest: bytes, platform: arm, assignment: assignment) }
        assignment.snapshotId = "baseline"
        assignment.manifestDigest = String(repeating: "0", count: 64)
        #expect(throws: VersionLockPreview.Refusal.assignmentMismatch) { try VersionLockPreview(manifest: bytes, platform: arm, assignment: assignment) }
    }
}
