import BrewMDMDeviceProof
import Foundation

/// The routes every agent uses. A product's HTTP client may offer more, but the shared
/// clients need only these. Throw `AgentHTTPTransportError` so that they can tell a request
/// worth repeating from one that is not.
public protocol DeviceHTTPTransport: Sendable {
    func challenge(body: Data) async throws -> DeviceHTTPResponse

    func session(body: Data, idempotencyKey: String) async throws -> DeviceHTTPResponse

    func inventory(
        body: Data,
        credential: DeviceSessionCredential
    ) async throws -> DeviceHTTPResponse
}

public struct DeviceHTTPResponse: Equatable, Sendable {
    public let statusCode: Int
    public let retryAfter: String?
    public let body: Data

    /// The server, or a load balancer in front of it, could not serve the request now, or
    /// asked the agent to slow down. After a 502 or 504 the server may still have acted on
    /// it, so use this only where a repeat is safe.
    var isTemporarilyUnavailable: Bool { [408, 429, 502, 503, 504].contains(statusCode) }

    public init(statusCode: Int, retryAfter: String?, body: Data) {
        self.statusCode = statusCode
        self.retryAfter = retryAfter
        self.body = body
    }
}

public enum AgentHTTPTransportError: Error, Equatable, Sendable,
    CustomStringConvertible, CustomDebugStringConvertible
{
    case invalidOrigin
    case invalidRequest
    case requestTooLarge
    case responseTooLarge
    case invalidResponse
    case transportFailed
    case cancelled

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
        case .transportFailed:
            "transport-failed"
        case .cancelled:
            "cancelled"
        }
    }

    public var debugDescription: String { description }
}
