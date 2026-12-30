import BrewMDMDeviceProof
import BrewMDMDeviceReporting
import BrewMDMProtocol
import Foundation
import Testing

@Suite("Ubuntu security update client")
struct UbuntuSecurityUpdateClientTests {
    @Test("formats the device session bearer authorization header canonically")
    func authorizationHeaderFormatting() throws {
        let rawBytes = Data((0..<DeviceAuthenticationV2Limits.credentialBytes).map { UInt8($0) })
        let credential = try DeviceSessionCredential(bytes: rawBytes)
        let expectedToken = DeviceAuthenticationProtocolV2.encodeCanonicalBase64URL(rawBytes)
        #expect(UbuntuSecurityUpdateClient.authorizationHeaderValue(for: credential) == "Bearer \(expectedToken)")
    }

    @Test("uploads encoded status to PUT /agent/v1/ubuntu-security-updates/status", arguments: [200, 204])
    func statusUploadSucceeds(_ statusCode: Int) async throws {
        let status = sampleStatus()
        let sessions = UpdateTestSessions()
        let responseBody = statusCode == 200 ? Data(#"{"status":"recorded"}"#.utf8) : Data()
        let transport = UpdateTestTransport(responses: [
            .success(DeviceHTTPResponse(statusCode: statusCode, retryAfter: nil, body: responseBody))
        ])
        let client = UbuntuSecurityUpdateClient(
            sessionAcquirer: sessions,
            transport: transport,
            sleep: { _ in }
        )

        try await client.uploadStatus(status)

        let captured = await transport.requests
        #expect(captured.count == 1)
        let request = try #require(captured.first)
        #expect(request.endpoint == .status)
        #expect(request.method == "PUT")
        #expect(request.path == "/agent/v1/ubuntu-security-updates/status")
        #expect(request.contentType == "application/json")
        #expect(request.requestBodyLimit == Int(UbuntuSecurityUpdateLimitsV1.statusBytes))
        #expect(request.responseBodyLimit == DeviceAuthenticationV2Limits.authenticationIngressBytes)
        let sentBody = try #require(request.body)
        #expect(try UbuntuSecurityUpdateProtocolV1.decodeStatus(sentBody) == status)
        let headers = await transport.authorizationHeaders
        #expect(headers.count == 1)
        #expect(headers[0].hasPrefix("Bearer "))
    }

    @Test("rejects invalid status locally before acquiring a session or sending")
    func invalidStatusRejectedLocally() async {
        var invalid = sampleStatus()
        invalid.keyEpoch = nil
        let sessions = UpdateTestSessions()
        let transport = UpdateTestTransport(responses: [])
        let client = UbuntuSecurityUpdateClient(
            sessionAcquirer: sessions,
            transport: transport,
            sleep: { _ in }
        )

        await #expect(throws: UbuntuSecurityUpdateClientError.invalidRequest) {
            try await client.uploadStatus(invalid)
        }
        #expect(await sessions.acquireCount == 0)
        #expect(await transport.requests.isEmpty)
    }

    @Test("rejects oversized 200 or non-empty 204 status responses")
    func statusResponseBounds() async {
        let oversized = Data(repeating: 0x20, count: DeviceAuthenticationV2Limits.authenticationIngressBytes + 1)
        let oversizedClient = UbuntuSecurityUpdateClient(
            sessionAcquirer: UpdateTestSessions(),
            transport: UpdateTestTransport(responses: [
                .success(DeviceHTTPResponse(statusCode: 200, retryAfter: nil, body: oversized))
            ]),
            sleep: { _ in }
        )
        await #expect(throws: UbuntuSecurityUpdateClientError.responseTooLarge) {
            try await oversizedClient.uploadStatus(sampleStatus())
        }

        let nonEmptyNoContentClient = UbuntuSecurityUpdateClient(
            sessionAcquirer: UpdateTestSessions(),
            transport: UpdateTestTransport(responses: [
                .success(DeviceHTTPResponse(statusCode: 204, retryAfter: nil, body: Data("{}".utf8)))
            ]),
            sleep: { _ in }
        )
        await #expect(throws: UbuntuSecurityUpdateClientError.invalidResponse) {
            try await nonEmptyNoContentClient.uploadStatus(sampleStatus())
        }
    }

    @Test("returns nil on 204 No Content from GET /agent/v1/ubuntu-security-updates/work")
    func workNoContentReturnsNil() async throws {
        let transport = UpdateTestTransport(responses: [
            .success(DeviceHTTPResponse(statusCode: 204, retryAfter: nil, body: Data()))
        ])
        let client = UbuntuSecurityUpdateClient(
            sessionAcquirer: UpdateTestSessions(),
            transport: transport,
            sleep: { _ in }
        )

        let envelope = try await client.fetchWork()

        #expect(envelope == nil)
        let request = try #require(await transport.requests.first)
        #expect(request.endpoint == .work)
        #expect(request.method == "GET")
        #expect(request.path == "/agent/v1/ubuntu-security-updates/work")
        #expect(request.contentType == nil)
        #expect(request.body == nil)
        #expect(request.responseBodyLimit == Int(UbuntuSecurityUpdateLimitsV1.envelopeBytes))
    }

    @Test("returns opaque signed envelope bytes verbatim without parsing on 200 OK")
    func workReturnsOpaqueBytesWithoutParsing() async throws {
        // Deliberately non-JSON bytes prove the transport client never parses signed payloads.
        let opaque = Data([0x00, 0xFF, 0x7B, 0x21]) + Data("not-json-opaque-envelope".utf8)
        let transport = UpdateTestTransport(responses: [
            .success(DeviceHTTPResponse(statusCode: 200, retryAfter: nil, body: opaque))
        ])
        let client = UbuntuSecurityUpdateClient(
            sessionAcquirer: UpdateTestSessions(),
            transport: transport,
            sleep: { _ in }
        )

        let received = try await client.fetchWork()
        #expect(received == opaque)
    }

    @Test("accepts work body at exact envelopeBytes limit and refuses one byte over or empty")
    func workResponseBounds() async throws {
        let limit = Int(UbuntuSecurityUpdateLimitsV1.envelopeBytes)
        let exactBody = Data(repeating: 0x41, count: limit)
        let exactClient = UbuntuSecurityUpdateClient(
            sessionAcquirer: UpdateTestSessions(),
            transport: UpdateTestTransport(responses: [
                .success(DeviceHTTPResponse(statusCode: 200, retryAfter: nil, body: exactBody))
            ]),
            sleep: { _ in }
        )
        #expect(try await exactClient.fetchWork() == exactBody)

        let oversizedBody = Data(repeating: 0x41, count: limit + 1)
        let oversizedClient = UbuntuSecurityUpdateClient(
            sessionAcquirer: UpdateTestSessions(),
            transport: UpdateTestTransport(responses: [
                .success(DeviceHTTPResponse(statusCode: 200, retryAfter: nil, body: oversizedBody))
            ]),
            sleep: { _ in }
        )
        await #expect(throws: UbuntuSecurityUpdateClientError.responseTooLarge) {
            _ = try await oversizedClient.fetchWork()
        }

        let transportOversized = UpdateTestTransport(responses: [
            .failure(AgentHTTPTransportError.responseTooLarge)
        ])
        let transportOversizedClient = UbuntuSecurityUpdateClient(
            sessionAcquirer: UpdateTestSessions(),
            transport: transportOversized,
            sleep: { _ in }
        )
        await #expect(throws: UbuntuSecurityUpdateClientError.responseTooLarge) {
            _ = try await transportOversizedClient.fetchWork()
        }
        #expect(await transportOversized.requests.count == 1)

        let emptyWorkClient = UbuntuSecurityUpdateClient(
            sessionAcquirer: UpdateTestSessions(),
            transport: UpdateTestTransport(responses: [
                .success(DeviceHTTPResponse(statusCode: 200, retryAfter: nil, body: Data()))
            ]),
            sleep: { _ in }
        )
        await #expect(throws: UbuntuSecurityUpdateClientError.invalidResponse) {
            _ = try await emptyWorkClient.fetchWork()
        }

        let nonEmptyNoContentClient = UbuntuSecurityUpdateClient(
            sessionAcquirer: UpdateTestSessions(),
            transport: UpdateTestTransport(responses: [
                .success(DeviceHTTPResponse(statusCode: 204, retryAfter: nil, body: Data("x".utf8)))
            ]),
            sleep: { _ in }
        )
        await #expect(throws: UbuntuSecurityUpdateClientError.invalidResponse) {
            _ = try await nonEmptyNoContentClient.fetchWork()
        }
    }

    @Test("uploads encoded result and parses committed and replayed acks on 200 and 201")
    func resultUploadCommittedAndReplayed() async throws {
        let result = sampleResult()
        let cases: [ResultAckCase] = [
            ResultAckCase(statusCode: 200, bodyText: #"{"status":"committed"}"#, expectedAck: .committed),
            ResultAckCase(
                statusCode: 201,
                bodyText: #"{"status":"committed","receipt":{"runId":"\#(result.runId)","acceptedAt":"2026-12-28T08:00:00Z"}}"#,
                expectedAck: .committed
            ),
            ResultAckCase(
                statusCode: 200,
                bodyText: #"{"status":"replayed","runId":"\#(result.runId)"}"#,
                expectedAck: .replayed
            ),
            ResultAckCase(statusCode: 201, bodyText: #"{"status":"replayed"}"#, expectedAck: .replayed),
        ]

        for testCase in cases {
            let transport = UpdateTestTransport(responses: [
                .success(
                    DeviceHTTPResponse(
                        statusCode: testCase.statusCode,
                        retryAfter: nil,
                        body: Data(testCase.bodyText.utf8)
                    ))
            ])
            let client = UbuntuSecurityUpdateClient(
                sessionAcquirer: UpdateTestSessions(),
                transport: transport,
                sleep: { _ in }
            )

            let ack = try await client.uploadResult(result)

            #expect(ack == testCase.expectedAck)
            let request = try #require(await transport.requests.first)
            #expect(request.endpoint == .results)
            #expect(request.method == "POST")
            #expect(request.path == "/agent/v1/ubuntu-security-updates/results")
            #expect(request.contentType == "application/json")
            #expect(request.requestBodyLimit == Int(UbuntuSecurityUpdateLimitsV1.resultBytes))
            #expect(request.requestBodyLimit == 1_048_576)
            let sentBody = try #require(request.body)
            #expect(try UbuntuSecurityUpdateProtocolV1.decodeResult(sentBody) == result)
        }
    }

    @Test("rejects invalid result locally and rejects malformed, mismatched, or oversized result acks")
    func resultValidationAndMalformedAcks() async {
        var invalid = sampleResult()
        invalid.packages = []
        let sessions = UpdateTestSessions()
        let unusedTransport = UpdateTestTransport(responses: [])
        let invalidClient = UbuntuSecurityUpdateClient(
            sessionAcquirer: sessions,
            transport: unusedTransport,
            sleep: { _ in }
        )
        await #expect(throws: UbuntuSecurityUpdateClientError.invalidRequest) {
            _ = try await invalidClient.uploadResult(invalid)
        }
        #expect(await sessions.acquireCount == 0)

        let badBodies: [(Data, UbuntuSecurityUpdateClientError)] = [
            (Data(), .invalidResponse),
            (Data("not-json".utf8), .invalidResponse),
            (Data(#"{"status":"unknown"}"#.utf8), .invalidResponse),
            (Data(#"{"status":"committed","status":"replayed"}"#.utf8), .invalidResponse),
            (Data(#"{"status":"committed","runId":"123e4567-e89b-42d3-a456-426614174099"}"#.utf8), .invalidResponse),
            (
                Data(#"{"status":"committed","receipt":{"runId":"123e4567-e89b-42d3-a456-426614174099"}}"#.utf8),
                .invalidResponse
            ),
            (
                Data(repeating: 0x20, count: DeviceAuthenticationV2Limits.authenticationIngressBytes + 1),
                .responseTooLarge
            ),
        ]

        for (body, expectedError) in badBodies {
            let client = UbuntuSecurityUpdateClient(
                sessionAcquirer: UpdateTestSessions(),
                transport: UpdateTestTransport(responses: [
                    .success(DeviceHTTPResponse(statusCode: 200, retryAfter: nil, body: body))
                ]),
                sleep: { _ in }
            )
            await #expect(throws: expectedError) {
                _ = try await client.uploadResult(sampleResult())
            }
        }
    }

    @Test("propagates non-retryable HTTP errors without retrying", arguments: [400, 403, 404, 409, 413, 500])
    func nonRetryableHTTPErrorPropagation(_ statusCode: Int) async {
        let transport = UpdateTestTransport(responses: [
            .success(DeviceHTTPResponse(statusCode: statusCode, retryAfter: nil, body: Data()))
        ])
        let client = UbuntuSecurityUpdateClient(
            sessionAcquirer: UpdateTestSessions(),
            transport: transport,
            sleep: { _ in }
        )

        await #expect(throws: UbuntuSecurityUpdateClientError.httpError(statusCode: statusCode)) {
            _ = try await client.fetchWork()
        }
        #expect(await transport.requests.count == 1)
    }

    @Test("invalidates and reacquires session once on 401 then propagates 401 if still rejected")
    func unauthorizedReacquiresOnce() async throws {
        let okSessions = UpdateTestSessions()
        let okTransport = UpdateTestTransport(responses: [
            .success(DeviceHTTPResponse(statusCode: 401, retryAfter: nil, body: Data())),
            .success(DeviceHTTPResponse(statusCode: 200, retryAfter: nil, body: Data(#"{"status":"committed"}"#.utf8))),
        ])
        let okClient = UbuntuSecurityUpdateClient(
            sessionAcquirer: okSessions,
            transport: okTransport,
            sleep: { _ in }
        )

        let ack = try await okClient.uploadResult(sampleResult())
        #expect(ack == .committed)
        #expect(await okSessions.acquireCount == 2)
        #expect(await okSessions.invalidationCount == 1)
        let sent = await okTransport.requests
        #expect(sent.count == 2)
        #expect(sent[0].body == sent[1].body)

        let failSessions = UpdateTestSessions()
        let failTransport = UpdateTestTransport(responses: [
            .success(DeviceHTTPResponse(statusCode: 401, retryAfter: nil, body: Data())),
            .success(DeviceHTTPResponse(statusCode: 401, retryAfter: nil, body: Data())),
        ])
        let failClient = UbuntuSecurityUpdateClient(
            sessionAcquirer: failSessions,
            transport: failTransport,
            sleep: { _ in }
        )

        await #expect(throws: UbuntuSecurityUpdateClientError.httpError(statusCode: 401)) {
            try await failClient.uploadStatus(sampleStatus())
        }
        #expect(await failSessions.acquireCount == 2)
        #expect(await failSessions.invalidationCount == 2)
    }

    @Test("retries transient HTTP and transport failures with exact retained bytes then fails unavailable")
    func retriesTransientFailures() async throws {
        let sleeps = UpdateTestSleeps()
        let recoverTransport = UpdateTestTransport(responses: [
            .failure(AgentHTTPTransportError.transportFailed),
            .success(DeviceHTTPResponse(statusCode: 503, retryAfter: "2", body: Data())),
            .success(DeviceHTTPResponse(statusCode: 204, retryAfter: nil, body: Data())),
        ])
        let recoverClient = UbuntuSecurityUpdateClient(
            sessionAcquirer: UpdateTestSessions(),
            transport: recoverTransport,
            retryPolicy: ReportingRetryPolicy(
                now: { Date(timeIntervalSince1970: 1_785_744_000) },
                random: { 0.0 }
            ),
            sleep: { delay in await sleeps.record(delay) }
        )

        #expect(try await recoverClient.fetchWork() == nil)
        #expect(await recoverTransport.requests.count == 3)
        #expect(await sleeps.values == [0.0, 2.0])

        let exhaustedTransport = UpdateTestTransport(responses: [
            .success(DeviceHTTPResponse(statusCode: 503, retryAfter: nil, body: Data())),
            .success(DeviceHTTPResponse(statusCode: 503, retryAfter: nil, body: Data())),
            .success(DeviceHTTPResponse(statusCode: 503, retryAfter: nil, body: Data())),
        ])
        let exhaustedClient = UbuntuSecurityUpdateClient(
            sessionAcquirer: UpdateTestSessions(),
            transport: exhaustedTransport,
            sleep: { _ in }
        )
        await #expect(throws: UbuntuSecurityUpdateClientError.unavailable) {
            try await exhaustedClient.uploadStatus(sampleStatus())
        }
        #expect(await exhaustedTransport.requests.count == 3)
    }

    @Test("maps cancelled, terminal and exhausted session acquisition without sending")
    func sessionAcquisitionErrorMapping() async {
        struct Scenario {
            let failure: DeviceSessionAcquisitionError
            let expectedError: UbuntuSecurityUpdateClientError
            let attempts: Int
            let delays: [TimeInterval]
        }

        let cases: [Scenario] = [
            .init(failure: .cancelled, expectedError: .cancelled, attempts: 1, delays: []),
            .init(failure: .terminal, expectedError: .authenticationFailed, attempts: 1, delays: []),
            .init(failure: .retryable(retryAfter: DeviceSessionRetryAfter(delaySeconds: 7)), expectedError: .unavailable, attempts: 3, delays: [7, 7]),
        ]
        for scenario in cases {
            let sessions = UpdateTestSessions(results: Array(repeating: .failure(scenario.failure), count: 4))
            let transport = UpdateTestTransport(responses: [.failure(AgentHTTPTransportError.invalidRequest)])
            let sleeps = UpdateTestSleeps()
            let client = UbuntuSecurityUpdateClient(
                sessionAcquirer: sessions,
                transport: transport,
                retryPolicy: ReportingRetryPolicy(random: { 0 }),
                sleep: { delay in await sleeps.record(delay) }
            )

            await #expect(throws: scenario.expectedError) { _ = try await client.fetchWork() }
            #expect(await sessions.acquireCount == scenario.attempts)
            #expect(await transport.requests.isEmpty)
            #expect(await sleeps.values == scenario.delays)
        }
    }

    @Test("propagates session authentication failure and cancellation cleanly")
    func authenticationFailureAndCancellation() async {
        let authClient = UbuntuSecurityUpdateClient(
            sessionAcquirer: UpdateTestSessions(results: [.failure(DeviceSessionAcquisitionError.terminal)]),
            transport: UpdateTestTransport(responses: []),
            sleep: { _ in }
        )
        await #expect(throws: UbuntuSecurityUpdateClientError.authenticationFailed) {
            _ = try await authClient.fetchWork()
        }

        let cancelledClient = UbuntuSecurityUpdateClient(
            sessionAcquirer: UpdateTestSessions(),
            transport: UpdateTestTransport(responses: [.failure(AgentHTTPTransportError.cancelled)]),
            sleep: { _ in }
        )
        await #expect(throws: UbuntuSecurityUpdateClientError.cancelled) {
            _ = try await cancelledClient.fetchWork()
        }
    }
}

private actor UpdateTestSessions: DeviceSessionAcquiring {
    private var results: [Result<DeviceSessionCredential, any Error>]
    private(set) var acquireCount = 0
    private(set) var invalidationCount = 0

    init(results: [Result<DeviceSessionCredential, any Error>] = []) {
        self.results = results
    }

    func acquireSession() throws -> DeviceSessionCredential {
        acquireCount += 1
        if !results.isEmpty {
            return try results.removeFirst().get()
        }
        return try DeviceSessionCredential(
            bytes: Data(repeating: UInt8(acquireCount), count: DeviceAuthenticationV2Limits.credentialBytes)
        )
    }

    func invalidateSession(rejectedCredential _: DeviceSessionCredential) {
        invalidationCount += 1
    }
}

private actor UpdateTestTransport: UbuntuSecurityUpdateHTTPTransport {
    private var responses: [Result<DeviceHTTPResponse, any Error>]
    private(set) var requests: [UbuntuSecurityUpdateHTTPRequest] = []
    private(set) var authorizationHeaders: [String] = []

    init(responses: [Result<DeviceHTTPResponse, any Error>]) {
        self.responses = responses
    }

    func send(
        _ request: UbuntuSecurityUpdateHTTPRequest,
        credential: DeviceSessionCredential
    ) throws -> DeviceHTTPResponse {
        requests.append(request)
        authorizationHeaders.append(UbuntuSecurityUpdateClient.authorizationHeaderValue(for: credential))
        return try responses.removeFirst().get()
    }
}

private struct ResultAckCase {
    let statusCode: Int
    let bodyText: String
    let expectedAck: UbuntuSecurityUpdateResultAck
}

private actor UpdateTestSleeps {
    private(set) var values: [TimeInterval] = []

    func record(_ value: TimeInterval) {
        values.append(value)
    }
}

private func sampleDigest(_ byte: UInt8) -> String {
    DeviceAuthenticationProtocolV2.encodeCanonicalBase64URL(Data(repeating: byte, count: 32))
}

private func sampleStatus() -> UbuntuSecurityUpdateStatusV1 {
    let packageSha = String(repeating: "a", count: 64)
    return UbuntuSecurityUpdateStatusV1(
        runnerVersion: "0.9.0",
        switchState: UbuntuSecurityUpdateVocabularyV1.switchStateEnabled,
        trustState: UbuntuSecurityUpdateVocabularyV1.trustStateReady,
        keyEpoch: 1,
        keyFingerprint: sampleDigest(0x11),
        rebootRequired: nil,
        assessment: UbuntuSecurityUpdateAssessmentV1(
            state: UbuntuSecurityUpdateVocabularyV1.assessmentStateComplete,
            observationId: "123e4567-e89b-42d3-a456-426614174010",
            observedAt: "2026-12-28T08:00:00Z",
            indexDate: "2026-12-28T07:00:00Z",
            indexExpiresAt: "2026-12-30T07:00:00Z",
            updates: [
                UbuntuSecurityUpdateCandidateV1(
                    name: "jq",
                    architecture: "amd64",
                    installed: "1.7.1-3build1",
                    candidate: "1.7.1-3ubuntu0.1",
                    component: UbuntuSecurityUpdateVocabularyV1.componentMain,
                    sha256: packageSha,
                    eligibility: UbuntuSecurityUpdateVocabularyV1.eligibilityEligible,
                    planStatus: UbuntuSecurityUpdateVocabularyV1.planStatusReady,
                    requiredUpgrades: []
                )
            ]
        )
    )
}

private func sampleResult() -> UbuntuSecurityUpdateResultV1 {
    UbuntuSecurityUpdateResultV1(
        runId: "123e4567-e89b-42d3-a456-426614174020",
        instanceId: "123e4567-e89b-42d3-a456-426614174021",
        deviceId: "123e4567-e89b-42d3-a456-426614174022",
        deviceKeySha256: sampleDigest(0x22),
        requestDigest: sampleDigest(0x33),
        outcome: UbuntuSecurityUpdateVocabularyV1.outcomeSucceeded,
        startedAt: 1_798_444_800_000,
        finishedAt: 1_798_444_805_000,
        rebootRequiredBefore: false,
        rebootRequiredAfter: false,
        dpkgExitCode: 0,
        packages: [
            UbuntuSecurityUpdatePackageOutcomeV1(
                name: "jq",
                architecture: "amd64",
                expectedInstalled: "1.7.1-3build1",
                expectedCandidate: "1.7.1-3ubuntu0.1",
                observedBefore: "1.7.1-3build1",
                observedAfter: "1.7.1-3ubuntu0.1",
                status: UbuntuSecurityUpdateVocabularyV1.packageOutcomeStatusUpgraded
            )
        ]
    )
}
