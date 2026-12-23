import BrewMDMDeviceProof
import BrewMDMDeviceReporting
import Foundation
import Synchronization
import Testing

/// Imports nothing with `@testable`, so it builds only while a product can supply its own
/// HTTP client, including one with more routes than the shared interface.
@Suite("Device reporting public API")
struct DeviceReportingPublicAPITests {
    @Test("the clients call only the shared routes of a product's transport")
    func productSuppliesItsTransport() async throws {
        let transport = ProductTransport()
        let sessions = DeviceSessionClient(
            instanceId: "123e4567-e89b-42d3-a456-426614174000",
            deviceId: "123e4567-e89b-42d3-a456-426614174001",
            keyId: "123e4567-e89b-42d3-a456-426614174002",
            proofBuilder: DeviceIdentityProofBuilder(signingKey: ProductSigningKey()),
            transport: transport,
            idempotencyKey: { "public-api-idempotency" }
        )

        let expected = DeviceSessionAcquisitionError.retryable(
            retryAfter: DeviceSessionRetryAfter(delaySeconds: 7)
        )
        await #expect(throws: expected) { _ = try await sessions.acquireSession() }
        #expect(transport.routes.withLock { $0 } == ["challenge"])
        _ = HomebrewInventoryReportClient(
            collect: { throw CancellationError() }, sessionAcquirer: sessions, transport: transport
        )
    }

    @Test("only the listed statuses are worth another try", arguments: [429, 502, 503, 504, 500, 501])
    func retryableStatuses(_ status: Int) async throws {
        let sessions = DeviceSessionClient(
            instanceId: "123e4567-e89b-42d3-a456-426614174000",
            deviceId: "123e4567-e89b-42d3-a456-426614174001",
            keyId: "123e4567-e89b-42d3-a456-426614174002",
            proofBuilder: DeviceIdentityProofBuilder(signingKey: ProductSigningKey()),
            transport: ProductTransport(status: status, retryAfter: nil),
            idempotencyKey: { "public-api-idempotency" }
        )

        let expected: DeviceSessionAcquisitionError =
            [429, 502, 503, 504].contains(status) ? .retryable(retryAfter: nil) : .terminal
        await #expect(throws: expected) { _ = try await sessions.acquireSession() }
    }
}

private struct ProductSigningKey: DeviceIdentitySigningKey {
    func publicKeyX963() async throws -> Data { Data(repeating: 0, count: 65) }
    func sign(_: Data, purpose _: DeviceIdentitySigningPurpose) async throws -> Data {
        Data(repeating: 0, count: 64)
    }
}

private final class ProductTransport: DeviceHTTPTransport {
    let routes = Mutex([String]())
    private let status: Int
    private let retryAfter: String?

    init(status: Int = 503, retryAfter: String? = "7") {
        self.status = status
        self.retryAfter = retryAfter
    }

    func challenge(body _: Data) async throws -> DeviceHTTPResponse { answer("challenge") }

    func session(body _: Data, idempotencyKey _: String) async throws -> DeviceHTTPResponse { answer("session") }

    func inventory(body _: Data, credential _: DeviceSessionCredential) async throws -> DeviceHTTPResponse {
        answer("inventory")
    }

    /// A route that only this product has.
    func productOnlyRoute() async throws -> DeviceHTTPResponse { answer("product-only") }

    private func answer(_ route: String) -> DeviceHTTPResponse {
        routes.withLock { $0.append(route) }
        return DeviceHTTPResponse(statusCode: status, retryAfter: retryAfter, body: Data())
    }
}
