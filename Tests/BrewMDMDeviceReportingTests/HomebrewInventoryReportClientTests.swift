import BrewMDMDeviceProof
import BrewMDMProtocol
import Foundation
import Testing

@testable import BrewMDMDeviceReporting

@Suite("Homebrew inventory report client")
struct HomebrewInventoryReportClientTests {
    @Test("collection cancellation is surfaced before session acquisition or upload")
    func collectionCancellationIsSurfaced() async {
        let sessions = ReportTestSessions()
        let transport = ReportTestTransport(inventoryResults: [])
        let client = HomebrewInventoryReportClient(
            collect: { throw CancellationError() },
            sessionAcquirer: sessions,
            transport: transport,
            sleep: { _ in }
        )

        await #expect(throws: HomebrewInventoryReportError.cancelled) {
            _ = try await client.report()
        }
        #expect(await sessions.count == 0)
        #expect(await transport.inventoryBodies.isEmpty)
    }

    @Test("collects and verifies once then retries the exact retained bytes")
    func retainsExactBytesAcrossRetry() async throws {
        let collection = ReportTestCollection(snapshot: try reportSnapshot())
        let sessions = ReportTestSessions()
        let transport = ReportTestTransport(
            inventoryResults: [
                .failure(AgentHTTPTransportError.transportFailed),
                .success(DeviceHTTPResponse(statusCode: 200, retryAfter: nil, body: try committedResponse())),
            ]
        )
        let sleeps = ReportTestSleeps()
        let client = HomebrewInventoryReportClient(
            collect: { await collection.collect() },
            sessionAcquirer: sessions,
            transport: transport,
            retryPolicy: ReportingRetryPolicy(
                now: { Date(timeIntervalSince1970: 1_785_744_000) },
                random: { 0.5 }
            ),
            sleep: { delay in await sleeps.record(delay) }
        )

        let result = try await client.report()

        #expect(result.status == .committed)
        #expect(result.receipt.id == "123e4567-e89b-42d3-a456-426614174001")
        #expect(await collection.count == 1)
        #expect(await sessions.count == 1)
        #expect(await transport.inventoryBodies.count == 2)
        #expect(await transport.inventoryBodies[0] == transport.inventoryBodies[1])
        #expect(await sleeps.values == [2.5])
    }

    @Test("reacquires once after an upload 401 without recollecting or changing bytes")
    func reacquiresOnceAfterUnauthorized() async throws {
        let collection = ReportTestCollection(snapshot: try reportSnapshot())
        let sessions = ReportTestSessions()
        let transport = ReportTestTransport(
            inventoryResults: [
                .success(DeviceHTTPResponse(statusCode: 401, retryAfter: nil, body: Data())),
                .success(DeviceHTTPResponse(statusCode: 200, retryAfter: nil, body: try replayedResponse())),
            ]
        )
        let client = HomebrewInventoryReportClient(
            collect: { await collection.collect() },
            sessionAcquirer: sessions,
            transport: transport,
            sleep: { _ in }
        )

        let result = try await client.report()

        #expect(result.status == .replayed)
        #expect(await collection.count == 1)
        #expect(await sessions.count == 2)
        #expect(await sessions.invalidationCount == 1)
        #expect(await transport.inventoryBodies.count == 2)
        #expect(await transport.inventoryBodies[0] == transport.inventoryBodies[1])
    }

    @Test("counts every ambiguous upload against the five attempt budget")
    func uploadAttemptBudget() async throws {
        let collection = ReportTestCollection(snapshot: try reportSnapshot())
        let sessions = ReportTestSessions()
        let transport = ReportTestTransport(
            inventoryResults: Array(
                repeating: .failure(AgentHTTPTransportError.transportFailed),
                count: 5
            )
        )
        let sleeps = ReportTestSleeps()
        let client = HomebrewInventoryReportClient(
            collect: { await collection.collect() },
            sessionAcquirer: sessions,
            transport: transport,
            sleep: { delay in await sleeps.record(delay) }
        )

        await #expect(throws: HomebrewInventoryReportError.unavailable) {
            _ = try await client.report()
        }
        #expect(await collection.count == 1)
        #expect(await sessions.count == 1)
        let bodies = await transport.inventoryBodies
        let delays = await sleeps.values
        #expect(bodies.count == 5)
        #expect(delays.count == 4)
    }

    @Test("the receipt preserves both Boolean values", arguments: [true, false])
    func receiptBooleanFlag(_ flag: Bool) async throws {
        let client = try clientWithReceiptFlag(NSNumber(value: flag))
        let result = try await client.report()
        #expect(result.receipt.becameCurrent == flag)
    }

    @Test("the receipt rejects numeric values for becameCurrent", arguments: [0, 1])
    func receiptNumericFlag(_ number: Int) async throws {
        let client = try clientWithReceiptFlag(NSNumber(value: number))
        await #expect(throws: HomebrewInventoryReportError.terminal) {
            _ = try await client.report()
        }
    }

    @Test(
        "a success receipt must contain a real calendar time",
        arguments: ["2026-02-29T08:00:01Z", "2026-04-31T08:00:01.123456Z", "2026-08-03T08:00:01Z\n"]
    )
    func rejectsInvalidReceiptTime(_ timestamp: String) async throws {
        let client = clientWithReceipt(try committedResponse(acceptedAt: timestamp))
        await #expect(throws: HomebrewInventoryReportError.terminal) {
            _ = try await client.report()
        }
    }

    @Test("a leap day receipt keeps the server's fractional precision")
    func acceptsLeapDayReceipt() async throws {
        let timestamp = "2028-02-29T23:59:59.999999Z"
        let client = clientWithReceipt(try committedResponse(acceptedAt: timestamp))
        let result = try await client.report()
        #expect(result.receipt.acceptedAt == timestamp)
    }

    @Test("rejects a success receipt with unknown or missing fields")
    func strictReceipt() async throws {
        let malformed = try JSONSerialization.data(
            withJSONObject: [
                "status": "committed",
                "receipt": [
                    "id": "123e4567-e89b-42d3-a456-426614174001",
                    "unexpected": true,
                ],
            ],
            options: [.sortedKeys]
        )
        let client = HomebrewInventoryReportClient(
            collect: { try reportSnapshot() },
            sessionAcquirer: ReportTestSessions(),
            transport: ReportTestTransport(
                inventoryResults: [
                    .success(DeviceHTTPResponse(statusCode: 200, retryAfter: nil, body: malformed))
                ]
            ),
            sleep: { _ in }
        )

        await #expect(throws: HomebrewInventoryReportError.terminal) {
            _ = try await client.report()
        }

        let duplicate = Data(
            // swiftlint:disable:next line_length - exact wire bytes
            #"{"status":"committed","receipt":{"id":"123e4567-e89b-42d3-a456-426614174001","id":"123e4567-e89b-42d3-a456-426614174001","collectedAt":"2026-08-03T08:00:00.000Z","acceptedAt":"2026-08-03T08:00:01.000Z","becameCurrent":true}}"#
                .utf8
        )
        let duplicateClient = HomebrewInventoryReportClient(
            collect: { try reportSnapshot() },
            sessionAcquirer: ReportTestSessions(),
            transport: ReportTestTransport(
                inventoryResults: [
                    .success(DeviceHTTPResponse(statusCode: 200, retryAfter: nil, body: duplicate))
                ]
            ),
            sleep: { _ in }
        )
        await #expect(throws: HomebrewInventoryReportError.terminal) {
            _ = try await duplicateClient.report()
        }
    }

    @Test("retries bounded session acquisition and upload 503 using Retry-After")
    func retriesAcquisitionAndServiceUnavailable() async throws {
        let credential = try DeviceSessionCredential(bytes: Data(0..<32))
        let sessions = ReportTestRetryingSessions(
            results: [
                .failure(
                    .retryable(
                        retryAfter: DeviceSessionRetryAfter(delaySeconds: 600)
                    )),
                .success(credential),
            ]
        )
        let transport = ReportTestTransport(
            inventoryResults: [
                .success(DeviceHTTPResponse(statusCode: 503, retryAfter: "600", body: Data())),
                .success(DeviceHTTPResponse(statusCode: 200, retryAfter: nil, body: try committedResponse())),
            ]
        )
        let sleeps = ReportTestSleeps()
        let client = HomebrewInventoryReportClient(
            collect: { try reportSnapshot() },
            sessionAcquirer: sessions,
            transport: transport,
            retryPolicy: ReportingRetryPolicy(
                now: { Date(timeIntervalSince1970: 1_785_744_000) },
                random: { 0 }
            ),
            sleep: { delay in await sleeps.record(delay) }
        )

        _ = try await client.report()

        #expect(await sessions.count == 2)
        let bodies = await transport.inventoryBodies
        let delays = await sleeps.values
        #expect(bodies.count == 2)
        #expect(delays == [600, 600])
    }

    @Test("maps cancelled, terminal and exhausted session acquisition without uploading")
    func sessionAcquisitionErrorMapping() async {
        struct Scenario {
            let failure: DeviceSessionAcquisitionError
            let expectedError: HomebrewInventoryReportError
            let attempts: Int
            let delays: [TimeInterval]
        }

        let cases: [Scenario] = [
            .init(failure: .cancelled, expectedError: .cancelled, attempts: 1, delays: []),
            .init(failure: .terminal, expectedError: .terminal, attempts: 1, delays: []),
            .init(failure: .retryable(retryAfter: DeviceSessionRetryAfter(delaySeconds: 7)), expectedError: .unavailable, attempts: 3, delays: [7, 7]),
        ]
        for scenario in cases {
            let sessions = ReportTestRetryingSessions(results: Array(repeating: .failure(scenario.failure), count: 4))
            let transport = ReportTestTransport(inventoryResults: [.failure(AgentHTTPTransportError.invalidRequest)])
            let sleeps = ReportTestSleeps()
            let client = HomebrewInventoryReportClient(
                collect: { try reportSnapshot() },
                sessionAcquirer: sessions,
                transport: transport,
                retryPolicy: ReportingRetryPolicy(random: { 0 }),
                sleep: { delay in await sleeps.record(delay) }
            )

            await #expect(throws: scenario.expectedError) { _ = try await client.report() }
            #expect(await sessions.count == scenario.attempts)
            #expect(await transport.inventoryBodies.isEmpty)
            #expect(await sleeps.values == scenario.delays)
        }
    }

    @Test("a timeout or gateway failure retries the exact retained bytes with backoff", arguments: [408, 502, 504])
    func transientStatusRetriesInventory(_ status: Int) async throws {
        let transport = ReportTestTransport(
            inventoryResults: [
                .success(DeviceHTTPResponse(statusCode: status, retryAfter: nil, body: Data())),
                .success(DeviceHTTPResponse(statusCode: 200, retryAfter: nil, body: try replayedResponse())),
            ]
        )
        let sleeps = ReportTestSleeps()
        let client = HomebrewInventoryReportClient(
            collect: { try reportSnapshot() },
            sessionAcquirer: ReportTestSessions(),
            transport: transport,
            retryPolicy: ReportingRetryPolicy(random: { 0.5 }),
            sleep: { delay in await sleeps.record(delay) }
        )

        let result = try await client.report()

        #expect(result.status == .replayed)
        let bodies = await transport.inventoryBodies
        try #require(bodies.count == 2)
        #expect(bodies[0] == bodies[1])
        #expect(await sleeps.values == [2.5])
    }

    @Test("repeated timeouts or gateway failures stop at five uploads", arguments: [408, 502, 504])
    func transientStatusInventoryBudget(_ status: Int) async throws {
        let transport = ReportTestTransport(
            inventoryResults: Array(
                repeating: .success(DeviceHTTPResponse(statusCode: status, retryAfter: nil, body: Data())),
                count: 5
            )
        )
        let sleeps = ReportTestSleeps()
        let client = HomebrewInventoryReportClient(
            collect: { try reportSnapshot() },
            sessionAcquirer: ReportTestSessions(),
            transport: transport,
            sleep: { delay in await sleeps.record(delay) }
        )

        await #expect(throws: HomebrewInventoryReportError.unavailable) {
            _ = try await client.report()
        }
        #expect(await transport.inventoryBodies.count == 5)
        #expect(await sleeps.values.count == 4)
    }

    @Test("non-ambiguous transport failures are terminal fixed errors")
    func terminalTransportFailure() async throws {
        let client = HomebrewInventoryReportClient(
            collect: { try reportSnapshot() },
            sessionAcquirer: ReportTestSessions(),
            transport: ReportTestTransport(
                inventoryResults: [.failure(AgentHTTPTransportError.invalidRequest)]
            ),
            sleep: { _ in }
        )

        await #expect(throws: HomebrewInventoryReportError.terminal) {
            _ = try await client.report()
        }
    }

    @Test("a second upload unauthorized response is terminal")
    func secondUnauthorizedIsTerminal() async throws {
        let sessions = ReportTestSessions()
        let transport = ReportTestTransport(
            inventoryResults: [
                .success(DeviceHTTPResponse(statusCode: 401, retryAfter: nil, body: Data())),
                .success(DeviceHTTPResponse(statusCode: 401, retryAfter: nil, body: Data())),
            ]
        )
        let client = HomebrewInventoryReportClient(
            collect: { try reportSnapshot() },
            sessionAcquirer: sessions,
            transport: transport,
            sleep: { _ in }
        )

        await #expect(throws: HomebrewInventoryReportError.terminal) {
            _ = try await client.report()
        }
        #expect(await sessions.count == 2)
        #expect(await sessions.invalidationCount == 2)
        #expect(await transport.inventoryBodies.count == 2)
    }

    @Test("inventory response preflight enforces protocol ingress, depth, and node limits")
    func responsePreflightEnforcesProtocolLimits() throws {
        let depthAtLimit =
            String(repeating: #"{"a":"#, count: DeviceAuthenticationV2Limits.nestingDepth)
            + "0"
            + String(repeating: "}", count: DeviceAuthenticationV2Limits.nestingDepth)
        let depthOverLimit =
            String(repeating: #"{"a":"#, count: DeviceAuthenticationV2Limits.nestingDepth + 1)
            + "0"
            + String(repeating: "}", count: DeviceAuthenticationV2Limits.nestingDepth + 1)
        let arrayDepthAtLimit =
            String(repeating: "[", count: DeviceAuthenticationV2Limits.nestingDepth)
            + "0"
            + String(repeating: "]", count: DeviceAuthenticationV2Limits.nestingDepth)
        let arrayDepthOverLimit =
            String(repeating: "[", count: DeviceAuthenticationV2Limits.nestingDepth + 1)
            + "0"
            + String(repeating: "]", count: DeviceAuthenticationV2Limits.nestingDepth + 1)
        let nodesAtLimit =
            "["
            + Array(repeating: "0", count: DeviceAuthenticationV2Limits.aggregateJsonNodes - 1)
            .joined(separator: ",")
            + "]"
        let nodesOverLimit =
            "["
            + Array(repeating: "0", count: DeviceAuthenticationV2Limits.aggregateJsonNodes)
            .joined(separator: ",")
            + "]"

        try HomebrewInventoryReportJSONPreflight.validate(Data(depthAtLimit.utf8))
        try HomebrewInventoryReportJSONPreflight.validate(Data(arrayDepthAtLimit.utf8))
        try HomebrewInventoryReportJSONPreflight.validate(Data(nodesAtLimit.utf8))

        for overLimit in [depthOverLimit, arrayDepthOverLimit, nodesOverLimit] {
            #expect(throws: HomebrewInventoryReportError.terminal) {
                try HomebrewInventoryReportJSONPreflight.validate(Data(overLimit.utf8))
            }
        }
    }

    @Test("inventory upload rejects oversized, over-nested, over-node, BOM, and escaped duplicate responses")
    func rejectsPreflightViolationsThroughClient() async throws {
        let baseReceipt = try committedResponse()
        let padding = DeviceAuthenticationV2Limits.authenticationIngressBytes - baseReceipt.count
        #expect(padding > 0)
        var atIngressLimit = baseReceipt
        atIngressLimit.append(Data(repeating: 0x20, count: padding))
        #expect(atIngressLimit.count == DeviceAuthenticationV2Limits.authenticationIngressBytes)

        let accepted = try await clientWithReceipt(atIngressLimit).report()
        #expect(accepted.status == .committed)

        var overIngressLimit = atIngressLimit
        overIngressLimit.append(0x20)

        var bomResponse = Data([0xEF, 0xBB, 0xBF])
        bomResponse.append(baseReceipt)

        let escapedDuplicate = Data(
            // swiftlint:disable:next line_length - exact wire bytes
            #"{"status":"committed","stat\u0075s":"replayed","receipt":{"id":"123e4567-e89b-42d3-a456-426614174001","collectedAt":"2026-08-03T08:00:00.000Z","acceptedAt":"2026-08-03T08:00:01.000Z","becameCurrent":true}}"#
                .utf8
        )
        let depthOverLimit = Data(
            (String(repeating: #"{"a":"#, count: DeviceAuthenticationV2Limits.nestingDepth + 1)
                + "0"
                + String(repeating: "}", count: DeviceAuthenticationV2Limits.nestingDepth + 1))
                .utf8
        )
        let nodesOverLimit = Data(
            ("["
                + Array(repeating: "0", count: DeviceAuthenticationV2Limits.aggregateJsonNodes)
                .joined(separator: ",")
                + "]")
                .utf8
        )

        for body in [overIngressLimit, bomResponse, escapedDuplicate, depthOverLimit, nodesOverLimit] {
            let client = clientWithReceipt(body)
            await #expect(throws: HomebrewInventoryReportError.terminal) {
                _ = try await client.report()
            }
        }
    }

}

private actor ReportTestCollection {
    private let snapshot: HomebrewInventorySnapshotV2
    private(set) var count = 0

    init(snapshot: HomebrewInventorySnapshotV2) {
        self.snapshot = snapshot
    }

    func collect() -> HomebrewInventorySnapshotV2 {
        count += 1
        return snapshot
    }
}

private actor ReportTestSessions: DeviceSessionAcquiring {
    // swiftlint:disable:next force_try - constant fixture
    private let credential = try! DeviceSessionCredential(bytes: Data(0..<32))
    private(set) var count = 0
    private(set) var invalidationCount = 0

    func acquireSession() -> DeviceSessionCredential {
        count += 1
        return credential
    }

    func invalidateSession(rejectedCredential: DeviceSessionCredential) {
        #expect(rejectedCredential === credential)
        invalidationCount += 1
    }
}

private actor ReportTestRetryingSessions: DeviceSessionAcquiring {
    private var results: [Result<DeviceSessionCredential, DeviceSessionAcquisitionError>]
    private(set) var count = 0

    init(results: [Result<DeviceSessionCredential, DeviceSessionAcquisitionError>]) {
        self.results = results
    }

    func acquireSession() throws -> DeviceSessionCredential {
        count += 1
        return try results.removeFirst().get()
    }
}

private actor ReportTestTransport: DeviceHTTPTransport {
    private var inventoryResults: [Result<DeviceHTTPResponse, any Error>]
    private(set) var inventoryBodies: [Data] = []

    init(inventoryResults: [Result<DeviceHTTPResponse, any Error>]) {
        self.inventoryResults = inventoryResults
    }

    func challenge(body: Data) async throws -> DeviceHTTPResponse {
        throw AgentHTTPTransportError.invalidRequest
    }

    func session(body: Data, idempotencyKey: String) async throws -> DeviceHTTPResponse {
        throw AgentHTTPTransportError.invalidRequest
    }

    func inventory(
        body: Data,
        credential: DeviceSessionCredential
    ) throws -> DeviceHTTPResponse {
        inventoryBodies.append(body)
        return try inventoryResults.removeFirst().get()
    }
}

private actor ReportTestSleeps {
    private(set) var values: [TimeInterval] = []

    func record(_ value: TimeInterval) {
        values.append(value)
    }
}

func reportSnapshot() throws -> HomebrewInventorySnapshotV2 {
    let installed = HomebrewInventoryContentV1(
        hashRevision: HomebrewInventoryProtocolV1.contentHashRevision,
        sourceFormat: HomebrewInventoryProtocolV1.sourceFormat,
        formulae: [],
        casks: []
    )
    let content = HomebrewInventoryContentV2(
        hashRevision: HomebrewInventoryProtocolV2.contentHashRevision,
        installed: installed,
        outdated: .init(
            sourceFormat: HomebrewInventoryProtocolV2.outdatedSourceFormat,
            formulae: [],
            casks: []
        ),
        catalogueMetadata: []
    )
    return HomebrewInventorySnapshotV2(
        collectedAt: "2026-08-03T08:00:00.000Z",
        agentVersion: "1.0.0",
        endpointUpdateVariant: .production,
        sourceVersions: .init(homebrewVersion: "6.0.14", workbrewVersion: nil),
        content: content,
        contentHash: try HomebrewInventoryConformance.contentHash(for: content)
    )
}

private func clientWithReceiptFlag(_ flag: NSNumber) throws -> HomebrewInventoryReportClient {
    clientWithReceipt(try committedResponse(becameCurrent: flag))
}

private func clientWithReceipt(_ body: Data) -> HomebrewInventoryReportClient {
    return HomebrewInventoryReportClient(
        collect: { try reportSnapshot() },
        sessionAcquirer: ReportTestSessions(),
        transport: ReportTestTransport(
            inventoryResults: [.success(DeviceHTTPResponse(statusCode: 200, retryAfter: nil, body: body))]
        )
    )
}

private func committedResponse(
    becameCurrent: NSNumber = NSNumber(value: true),
    acceptedAt: String = "2026-08-03T08:00:01.123456Z"
) throws -> Data {
    try JSONSerialization.data(
        withJSONObject: [
            "status": "committed",
            "receipt": [
                "id": "123e4567-e89b-42d3-a456-426614174001",
                "collectedAt": "2026-08-03T08:00:00Z",
                "acceptedAt": acceptedAt,
                "becameCurrent": becameCurrent,
            ],
        ],
        options: [.sortedKeys]
    )
}

private func replayedResponse() throws -> Data {
    try JSONSerialization.data(
        withJSONObject: [
            "status": "replayed",
            "receipt": [
                "id": "123e4567-e89b-42d3-a456-426614174001",
                "collectedAt": "2026-08-03T08:00:00.000Z",
                "acceptedAt": "2026-08-03T08:00:01.000Z",
                "becameCurrent": true,
            ],
        ],
        options: [.sortedKeys]
    )
}
