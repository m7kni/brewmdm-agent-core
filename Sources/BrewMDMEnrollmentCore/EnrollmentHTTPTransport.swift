import BrewMDMDeviceProof
import Foundation

public protocol EnrollmentHTTPTransport: Sendable {
    /// Fetch the independent Owner decision without sending any proposed values.
    func readerSelection(claimID: String, claimSecret: DeviceClaimSecret) async throws -> EnrollmentHTTPResponse

    func createClaim(body: Data) async throws -> EnrollmentHTTPResponse

    func provePreapproval(
        body: Data,
        claimID: String,
        claimSecret: DeviceClaimSecret
    ) async throws -> EnrollmentHTTPResponse

    func claimChallenge(
        body: Data,
        claimID: String,
        claimSecret: DeviceClaimSecret
    ) async throws -> EnrollmentHTTPResponse

    func completeEnrollment(
        body: Data,
        claimID: String,
        claimSecret: DeviceClaimSecret,
        idempotencyKey: String
    ) async throws -> EnrollmentHTTPResponse
}

extension EnrollmentHTTPTransport {
    public func readerSelection(claimID _: String, claimSecret _: DeviceClaimSecret) async throws -> EnrollmentHTTPResponse {
        throw EnrollmentHTTPTransportError.invalidRequest
    }
}

public struct EnrollmentHTTPResponse: Equatable, Sendable {
    public let statusCode: Int
    public let retryAfter: String?
    public let body: Data

    public init(statusCode: Int, retryAfter: String?, body: Data) {
        self.statusCode = statusCode
        self.retryAfter = retryAfter
        self.body = body
    }

    /// The server, or a load balancer in front of it, could not serve the request now.
    /// After a 502 or 504 the server may still have acted on it, so use this only
    /// where a repeat is safe.
    var isTemporarilyUnavailable: Bool { [408, 429, 502, 503, 504].contains(statusCode) }
}

public enum EnrollmentHTTPTransportError: Error, Equatable, Sendable,
    CustomStringConvertible, CustomDebugStringConvertible
{
    case invalidOrigin
    case invalidRequest
    case requestTooLarge
    case responseTooLarge
    case invalidResponse
    case transportFailedPostDispatch
    case cancelledPreDispatch
    case cancelledPostDispatch

    public var description: String {
        switch self {
        case .invalidOrigin:
            "invalid-origin"
        case .invalidRequest:
            "invalid-request"
        case .requestTooLarge:
            "request-too-large"
        case .responseTooLarge:
            "response-too-large"
        case .invalidResponse:
            "invalid-response"
        case .transportFailedPostDispatch:
            "transport-failed-post-dispatch"
        case .cancelledPreDispatch:
            "cancelled-pre-dispatch"
        case .cancelledPostDispatch:
            "cancelled-post-dispatch"
        }
    }

    public var debugDescription: String { description }
}
