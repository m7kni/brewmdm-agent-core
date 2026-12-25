import BrewMDMJSONPreflight
import Foundation

enum SourceJSONPreflight {
    private static let maximumNestingDepth = 64
    private static let maximumNodes = 1_000_000
    private static let maximumStringUTF8Bytes = 1_048_576

    static func validate(_ data: Data) throws {
        do {
            try StrictJSONPreflight.validate(
                data,
                maximumNestingDepth: Self.maximumNestingDepth,
                maximumNodes: Self.maximumNodes,
                maximumStringUTF8Bytes: Self.maximumStringUTF8Bytes
            )
        } catch let error as StrictJSONPreflightError {
            switch error {
            case .invalidUTF8:
                throw HomebrewInventorySourceError.invalidUTF8
            case .invalidJSON:
                throw HomebrewInventorySourceError.invalidJSON
            case .duplicateKey:
                throw HomebrewInventorySourceError.duplicateKey
            case .limitExceeded:
                throw HomebrewInventorySourceError.limitExceeded
            }
        }
    }
}
