import Foundation

public enum DeviceIdentityError: String, Error, Equatable, Sendable {
    case keyCreationFailed = "key-creation-failed"
    case publicKeyUnavailable = "public-key-unavailable"
    case signingFailed = "signing-failed"
    case invalidSignature = "invalid-signature"
    case invalidProof = "invalid-proof"
    case invalidCredential = "invalid-credential"
}

extension DeviceIdentityError: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { rawValue }
    public var debugDescription: String { rawValue }
}

public enum DeviceIdentitySigningPurpose: String, Codable, Equatable, Sendable {
    case deviceAuthenticationV2 = "device-authentication-v2"
    case deviceLifecycleV1 = "device-lifecycle-v1"
    case deviceEnrollmentCommitmentV1 = "device-enrollment-commitment-v1"
    case deviceEnrollmentCommitmentV2 = "device-enrollment-commitment-v2"
    case deviceEnrollmentBindingV5 = "device-enrollment-binding-v5"
    case endpointLogBatchV1 = "endpoint-log-batch-v1"
    case versionLockApplicationReceiptV1 = "version-lock-application-receipt-v1"
}

/// The device key as the shared code sees it. Where the key is kept is the product's business.
public protocol DeviceIdentitySigningKey: Sendable {
    func publicKeyX963() async throws -> Data
    func sign(
        _ message: Data,
        purpose: DeviceIdentitySigningPurpose
    ) async throws -> Data
}
