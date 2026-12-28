import BrewMDMDeviceProof
import BrewMDMJSONPreflight
import BrewMDMProtocol
import Foundation

public enum UbuntuSecurityUpdateEndpoint: Equatable, Sendable {
    case status
    case work
    case results

    public var method: String {
        switch self {
        case .status: "PUT"
        case .work: "GET"
        case .results: "POST"
        }
    }

    public var path: String {
        switch self {
        case .status: "/agent/v1/ubuntu-security-updates/status"
        case .work: "/agent/v1/ubuntu-security-updates/work"
        case .results: "/agent/v1/ubuntu-security-updates/results"
        }
    }

    public var requestBodyLimit: Int {
        switch self {
        case .status: Int(UbuntuSecurityUpdateLimitsV1.statusBytes)
        case .work: 0
        case .results: Int(UbuntuSecurityUpdateLimitsV1.resultBytes)
        }
    }

    public var responseBodyLimit: Int {
        switch self {
        case .status: DeviceAuthenticationV2Limits.authenticationIngressBytes
        case .work: Int(UbuntuSecurityUpdateLimitsV1.envelopeBytes)
        case .results: DeviceAuthenticationV2Limits.authenticationIngressBytes
        }
    }
}

public struct UbuntuSecurityUpdateHTTPRequest: Equatable, Sendable {
    public let endpoint: UbuntuSecurityUpdateEndpoint
    public let method: String
    public let path: String
    public let contentType: String?
    public let body: Data?
    public let requestBodyLimit: Int
    public let responseBodyLimit: Int

    public init(endpoint: UbuntuSecurityUpdateEndpoint, body: Data? = nil) {
        self.endpoint = endpoint
        method = endpoint.method
        path = endpoint.path
        contentType = body == nil ? nil : "application/json"
        self.body = body
        requestBodyLimit = endpoint.requestBodyLimit
        responseBodyLimit = endpoint.responseBodyLimit
    }
}

public protocol UbuntuSecurityUpdateHTTPTransport: Sendable {
    func send(
        _ request: UbuntuSecurityUpdateHTTPRequest,
        credential: DeviceSessionCredential
    ) async throws -> DeviceHTTPResponse
}

public enum UbuntuSecurityUpdateResultAck: Equatable, Sendable {
    case committed
    case replayed
}

public enum UbuntuSecurityUpdateClientError: Error, Equatable, Sendable,
    CustomStringConvertible, CustomDebugStringConvertible
{
    case invalidRequest
    case requestTooLarge
    case responseTooLarge
    case invalidResponse
    case authenticationFailed
    case httpError(statusCode: Int)
    case unavailable
    case cancelled

    public var description: String {
        switch self {
        case .invalidRequest: "invalid-request"
        case .requestTooLarge: "request-too-large"
        case .responseTooLarge: "response-too-large"
        case .invalidResponse: "invalid-response"
        case .authenticationFailed: "authentication-failed"
        case .httpError(let statusCode): "http-\(statusCode)"
        case .unavailable: "unavailable"
        case .cancelled: "cancelled"
        }
    }

    public var debugDescription: String { description }
}

public struct UbuntuSecurityUpdateClient: Sendable {
    private static let maxSessionAcquisitionCycles = 3
    private static let maxAttempts = 3

    private let sessionAcquirer: any DeviceSessionAcquiring
    private let transport: any UbuntuSecurityUpdateHTTPTransport
    private let retryPolicy: ReportingRetryPolicy
    private let sleep: @Sendable (TimeInterval) async throws -> Void

    public init(
        sessionAcquirer: any DeviceSessionAcquiring,
        transport: any UbuntuSecurityUpdateHTTPTransport,
        retryPolicy: ReportingRetryPolicy = .init(),
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { delay in
            try await Task.sleep(for: .seconds(delay))
        }
    ) {
        self.sessionAcquirer = sessionAcquirer
        self.transport = transport
        self.retryPolicy = retryPolicy
        self.sleep = sleep
    }

    public static func authorizationHeaderValue(for credential: DeviceSessionCredential) -> String {
        let token = DeviceAuthenticationProtocolV2.encodeCanonicalBase64URL(
            credential.withUnsafeBytes { Data($0) }
        )
        return "Bearer \(token)"
    }

    public func uploadStatus(_ status: UbuntuSecurityUpdateStatusV1) async throws {
        let body = try Self.encodeStatus(status)
        let request = UbuntuSecurityUpdateHTTPRequest(endpoint: .status, body: body)
        let response = try await perform(request)
        switch response.statusCode {
        case 200:
            guard response.body.count <= request.responseBodyLimit else {
                throw UbuntuSecurityUpdateClientError.responseTooLarge
            }
        case 204:
            guard response.body.isEmpty else {
                throw UbuntuSecurityUpdateClientError.invalidResponse
            }
        default:
            throw UbuntuSecurityUpdateClientError.httpError(statusCode: response.statusCode)
        }
    }

    /// Fetches the opaque signed envelope bytes without parsing the payload.
    /// Signature verification and payload decoding belong exclusively to the root updater.
    public func fetchWork() async throws -> Data? {
        let request = UbuntuSecurityUpdateHTTPRequest(endpoint: .work)
        let response = try await perform(request)
        switch response.statusCode {
        case 204:
            guard response.body.isEmpty else {
                throw UbuntuSecurityUpdateClientError.invalidResponse
            }
            return nil
        case 200:
            guard !response.body.isEmpty else {
                throw UbuntuSecurityUpdateClientError.invalidResponse
            }
            guard UInt64(response.body.count) <= UbuntuSecurityUpdateLimitsV1.envelopeBytes else {
                throw UbuntuSecurityUpdateClientError.responseTooLarge
            }
            return response.body
        default:
            throw UbuntuSecurityUpdateClientError.httpError(statusCode: response.statusCode)
        }
    }

    public func uploadResult(_ result: UbuntuSecurityUpdateResultV1) async throws -> UbuntuSecurityUpdateResultAck {
        let body = try Self.encodeResult(result)
        let request = UbuntuSecurityUpdateHTTPRequest(endpoint: .results, body: body)
        let response = try await perform(request)
        switch response.statusCode {
        case 200, 201:
            return try Self.decodeResultAck(response.body, expectedRunId: result.runId)
        default:
            throw UbuntuSecurityUpdateClientError.httpError(statusCode: response.statusCode)
        }
    }

    private func perform(
        _ request: UbuntuSecurityUpdateHTTPRequest
    ) async throws -> DeviceHTTPResponse {
        var transientAttempts = 0
        var sawUnauthorized = false
        for acquisitionCycle in 1...Self.maxSessionAcquisitionCycles {
            if Task.isCancelled { throw UbuntuSecurityUpdateClientError.cancelled }
            guard let credential = try await acquireCredential(cycle: acquisitionCycle) else {
                continue
            }
            var shouldReacquire = false
            while !shouldReacquire {
                if Task.isCancelled { throw UbuntuSecurityUpdateClientError.cancelled }
                let outcome = try await sendAttempt(
                    request,
                    credential: credential,
                    transientAttempts: &transientAttempts
                )
                switch outcome {
                case .response(let response):
                    guard response.statusCode == 401 else {
                        return response
                    }
                    await sessionAcquirer.invalidateSession(rejectedCredential: credential)
                    guard !sawUnauthorized, acquisitionCycle < Self.maxSessionAcquisitionCycles else {
                        throw UbuntuSecurityUpdateClientError.httpError(statusCode: 401)
                    }
                    sawUnauthorized = true
                    shouldReacquire = true
                case .retry(let retryAfter):
                    try await sleepBeforeRetry(ordinal: transientAttempts, retryAfter: retryAfter)
                }
            }
        }
        throw UbuntuSecurityUpdateClientError.unavailable
    }

    private enum SendOutcome {
        case response(DeviceHTTPResponse)
        case retry(retryAfter: String?)
    }

    private func sendAttempt(
        _ request: UbuntuSecurityUpdateHTTPRequest,
        credential: DeviceSessionCredential,
        transientAttempts: inout Int
    ) async throws -> SendOutcome {
        do {
            let response = try await transport.send(request, credential: credential)
            if response.isTemporarilyUnavailable {
                transientAttempts += 1
                guard transientAttempts < Self.maxAttempts else {
                    throw UbuntuSecurityUpdateClientError.unavailable
                }
                return .retry(retryAfter: response.retryAfter)
            }
            return .response(response)
        } catch let error as AgentHTTPTransportError {
            if error == .transportFailed {
                transientAttempts += 1
                guard transientAttempts < Self.maxAttempts else {
                    throw UbuntuSecurityUpdateClientError.unavailable
                }
                return .retry(retryAfter: nil)
            }
            throw Self.mapTransportError(error)
        } catch let error as UbuntuSecurityUpdateClientError {
            throw error
        } catch is CancellationError {
            throw UbuntuSecurityUpdateClientError.cancelled
        } catch {
            if Task.isCancelled { throw UbuntuSecurityUpdateClientError.cancelled }
            throw UbuntuSecurityUpdateClientError.unavailable
        }
    }

    private func acquireCredential(cycle: Int) async throws -> DeviceSessionCredential? {
        do {
            return try await sessionAcquirer.acquireSession()
        } catch let error as DeviceSessionAcquisitionError {
            switch error {
            case .retryable(let retryAfter):
                guard cycle < Self.maxSessionAcquisitionCycles else {
                    throw UbuntuSecurityUpdateClientError.unavailable
                }
                try await sleepBeforeSessionRetry(ordinal: cycle, retryAfter: retryAfter)
                return nil
            case .terminal:
                throw UbuntuSecurityUpdateClientError.authenticationFailed
            case .cancelled:
                throw UbuntuSecurityUpdateClientError.cancelled
            }
        } catch is CancellationError {
            throw UbuntuSecurityUpdateClientError.cancelled
        } catch {
            if Task.isCancelled { throw UbuntuSecurityUpdateClientError.cancelled }
            throw UbuntuSecurityUpdateClientError.authenticationFailed
        }
    }

    private func sleepBeforeRetry(ordinal: Int, retryAfter: String?) async throws {
        do {
            try await sleep(retryPolicy.delay(forRetryOrdinal: ordinal, retryAfter: retryAfter))
        } catch is CancellationError {
            throw UbuntuSecurityUpdateClientError.cancelled
        } catch {
            if Task.isCancelled { throw UbuntuSecurityUpdateClientError.cancelled }
            throw UbuntuSecurityUpdateClientError.unavailable
        }
    }

    private func sleepBeforeSessionRetry(
        ordinal: Int,
        retryAfter: DeviceSessionRetryAfter?
    ) async throws {
        do {
            try await sleep(
                retryPolicy.delay(
                    forRetryOrdinal: ordinal,
                    deviceSessionRetryAfter: retryAfter
                ))
        } catch is CancellationError {
            throw UbuntuSecurityUpdateClientError.cancelled
        } catch {
            if Task.isCancelled { throw UbuntuSecurityUpdateClientError.cancelled }
            throw UbuntuSecurityUpdateClientError.unavailable
        }
    }

    private static func mapTransportError(
        _ error: AgentHTTPTransportError
    ) -> UbuntuSecurityUpdateClientError {
        switch error {
        case .invalidOrigin, .invalidRequest:
            .invalidRequest
        case .requestTooLarge:
            .requestTooLarge
        case .responseTooLarge:
            .responseTooLarge
        case .invalidResponse:
            .invalidResponse
        case .transportFailed:
            .unavailable
        case .cancelled:
            .cancelled
        }
    }

    private static func encodeStatus(_ status: UbuntuSecurityUpdateStatusV1) throws -> Data {
        do {
            let bytes = try UbuntuSecurityUpdateProtocolV1.encodeStatus(status)
            guard UInt64(bytes.count) <= UbuntuSecurityUpdateLimitsV1.statusBytes else {
                throw UbuntuSecurityUpdateClientError.requestTooLarge
            }
            return bytes
        } catch let error as UbuntuSecurityUpdateClientError {
            throw error
        } catch {
            if let byteCount = encodedByteCount(status),
                byteCount > UbuntuSecurityUpdateLimitsV1.statusBytes
            {
                throw UbuntuSecurityUpdateClientError.requestTooLarge
            }
            throw UbuntuSecurityUpdateClientError.invalidRequest
        }
    }

    private static func encodeResult(_ result: UbuntuSecurityUpdateResultV1) throws -> Data {
        do {
            let bytes = try UbuntuSecurityUpdateProtocolV1.encodeResult(result)
            guard UInt64(bytes.count) <= UbuntuSecurityUpdateLimitsV1.resultBytes else {
                throw UbuntuSecurityUpdateClientError.requestTooLarge
            }
            return bytes
        } catch let error as UbuntuSecurityUpdateClientError {
            throw error
        } catch {
            if let byteCount = encodedByteCount(result),
                byteCount > UbuntuSecurityUpdateLimitsV1.resultBytes
            {
                throw UbuntuSecurityUpdateClientError.requestTooLarge
            }
            throw UbuntuSecurityUpdateClientError.invalidRequest
        }
    }

    private static func encodedByteCount<Value: Encodable>(_ value: Value) -> UInt64? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value) else { return nil }
        return UInt64(data.count)
    }

    private static func decodeResultAck(
        _ data: Data,
        expectedRunId: String
    ) throws -> UbuntuSecurityUpdateResultAck {
        guard data.count <= UbuntuSecurityUpdateEndpoint.results.responseBodyLimit else {
            throw UbuntuSecurityUpdateClientError.responseTooLarge
        }
        do {
            try StrictJSONPreflight.validate(
                data,
                maximumBytes: UbuntuSecurityUpdateEndpoint.results.responseBodyLimit,
                maximumNestingDepth: DeviceAuthenticationV2Limits.nestingDepth,
                maximumNodes: DeviceAuthenticationV2Limits.aggregateJsonNodes
            )
        } catch {
            throw UbuntuSecurityUpdateClientError.invalidResponse
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let statusValue = object["status"] as? String
        else {
            throw UbuntuSecurityUpdateClientError.invalidResponse
        }
        if let returnedRunId = object["runId"] {
            guard let runIdString = returnedRunId as? String, runIdString == expectedRunId else {
                throw UbuntuSecurityUpdateClientError.invalidResponse
            }
        }
        if let receipt = object["receipt"] {
            guard let receiptObject = receipt as? [String: Any] else {
                throw UbuntuSecurityUpdateClientError.invalidResponse
            }
            if let receiptRunId = receiptObject["runId"] {
                guard let runIdString = receiptRunId as? String, runIdString == expectedRunId else {
                    throw UbuntuSecurityUpdateClientError.invalidResponse
                }
            }
        }
        switch statusValue {
        case "committed":
            return .committed
        case "replayed":
            return .replayed
        default:
            throw UbuntuSecurityUpdateClientError.invalidResponse
        }
    }
}
