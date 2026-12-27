import Testing

enum CompletionDuplicate: CaseIterable, CustomTestStringConvertible, Sendable {
    case outerState
    case receiptDeviceId
    case sessionToken

    var testDescription: String {
        switch self {
        case .outerState: "outer credential state"
        case .receiptDeviceId: "receipt device ID"
        case .sessionToken: "nested session token"
        }
    }
}

enum ChallengeSubstitution: CaseIterable, CustomTestStringConvertible, Sendable {
    case instanceId
    case deviceId
    case keyId
    case bodyDigest
    case proofKind
    case method
    case registeredRoute

    var testDescription: String { String(describing: self) }
}

enum CompletionViolation: CaseIterable, CustomTestStringConvertible, Sendable {
    case notReissued
    case receiptInstanceId
    case receiptDeviceId
    case receiptKeyId
    case receiptChallengeId
    case receiptTimestamp
    case nestedTimestamp
    case nestedToken
    case unknownOuterKey

    var testDescription: String { String(describing: self) }
}
