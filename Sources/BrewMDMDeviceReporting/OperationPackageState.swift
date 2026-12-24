import BrewMDMProtocol
import Foundation

#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Complete authoritative inventory at one instant. A digest covers every installed
/// version of one reference. Ordering of the input rows has no effect.
public struct OperationPackageState: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public let reference: HomebrewPackageReferenceV1
        public let contentDigest: Data
        public let isOutdated: Bool
        public let isOutdatedGreedy: Bool

        public init(
            reference: HomebrewPackageReferenceV1,
            contentDigest: Data,
            isOutdated: Bool = false,
            isOutdatedGreedy: Bool = false
        ) {
            self.reference = reference
            self.contentDigest = contentDigest
            self.isOutdated = isOutdated
            self.isOutdatedGreedy = isOutdatedGreedy
        }
    }

    public enum ValidationError: Error { case invalidState }

    public let entries: [Entry]
    public let digest: Data

    public init(entries: [Entry]) throws {
        let references = try canonicalizeHomebrewPackageReferencesV1(
            entries.map(\.reference)
        )
        let entriesByReference = Dictionary(
            uniqueKeysWithValues: entries.map { (OperationPackageKey($0.reference), $0) }
        )
        let canonicalEntries = try references.map { reference in
            guard let entry = entriesByReference[OperationPackageKey(reference)],
                entry.contentDigest.count
                    == Int(HomebrewContainmentReportV1Limits.digestBytes)
            else {
                throw ValidationError.invalidState
            }
            return entry
        }
        self.entries = canonicalEntries
        digest = try Self.hash(canonicalEntries)
    }

    private static func hash(_ entries: [Entry]) throws -> Data {
        var bytes = Data()
        // v3 is a replacement commitment. Both outdated flags are execution
        // authority for upgrades, so omitting either would allow the same digest
        // to represent materially different preconditions.
        for frame in [Data("brewmdm.homebrew-authoritative-state/v3".utf8)]
            + entries.flatMap({ entry in
                [
                    Data(entry.reference.kind.rawValue.utf8),
                    Data(entry.reference.identity.utf8),
                    entry.contentDigest,
                    Data([entry.isOutdated ? 1 : 0]),
                    Data([entry.isOutdatedGreedy ? 1 : 0]),
                ]
            })
        {
            try appendFrame(frame, to: &bytes)
        }
        return Data(SHA256.hash(data: bytes))
    }

    private static func appendFrame(_ frame: Data, to output: inout Data) throws {
        var remainingLength = frame.count
        var encodedLength = Data(
            repeating: 0,
            count: Int(HomebrewContainmentReportV1Limits.frameLengthBytes)
        )
        for index in encodedLength.indices.reversed() {
            encodedLength[index] = UInt8(truncatingIfNeeded: remainingLength)
            remainingLength >>= UInt8.bitWidth
        }
        guard remainingLength == 0 else {
            throw ValidationError.invalidState
        }
        output.append(encodedLength)
        output.append(frame)
    }

    static func diff(
        preState: OperationPackageState,
        postState: OperationPackageState
    ) throws -> [HomebrewStateChange] {
        let before = Dictionary(
            uniqueKeysWithValues: preState.entries.map { (OperationPackageKey($0.reference), $0) }
        )
        let after = Dictionary(
            uniqueKeysWithValues: postState.entries.map { (OperationPackageKey($0.reference), $0) }
        )
        let referencesByKey = Dictionary(
            (preState.entries + postState.entries).map {
                (OperationPackageKey($0.reference), $0.reference)
            },
            uniquingKeysWith: { current, _ in current }
        )
        let canonicalReferences = try canonicalizeHomebrewPackageReferencesV1(
            Array(referencesByKey.values)
        )
        return canonicalReferences.compactMap { reference -> HomebrewStateChange? in
            let key = OperationPackageKey(reference)
            switch (before[key], after[key]) {
            case (nil, .some):
                return HomebrewStateChange(reference: reference, change: .added)
            case (.some, nil):
                return HomebrewStateChange(reference: reference, change: .removed)
            case (.some(let old), .some(let new)) where old.contentDigest != new.contentDigest:
                return HomebrewStateChange(reference: reference, change: .changed)
            default:
                return nil
            }
        }
    }
}

struct OperationPackageKey: Hashable, Sendable {
    let kind: String
    let identity: String

    init(_ reference: HomebrewPackageReferenceV1) {
        kind = reference.kind.rawValue
        identity = reference.identity
    }
}

struct HomebrewStateChange: Sendable {
    let reference: HomebrewPackageReferenceV1
    let change: HomebrewContainmentChangeKindV1
}
