import BrewMDMDeviceReporting
import BrewMDMProtocol
import Foundation

#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Fixed inputs shared by policy, containment and recovery checks. Nothing reads the host.
enum OperationExamples {
    typealias Reference = HomebrewPackageReferenceV1
    typealias Entry = OperationPackageState.Entry

    static let app = Reference(kind: .formula, identity: "homebrew/core/app")
    static let dependency = Reference(kind: .formula, identity: "homebrew/core/dependency")
    static let denied = Reference(kind: .formula, identity: "homebrew/core/refused")
    static let outside = Reference(kind: .formula, identity: "vendor/other/app")
    static let cask = Reference(kind: .cask, identity: "homebrew/cask/app")
    static let open = EffectivePolicyRulesV2(admission: .open, allowed: [], required: [], prohibited: [])
    static let payload = EffectivePolicyPayloadV2(
        formulae: .init(admission: .open, allowed: [], required: [app.identity], prohibited: [denied.identity]),
        casks: open, forbiddenLicences: ["GPL-3.0-only"],
        forbiddenPackages: [.init(kind: .formula, identity: "homebrew/core/forbidden")],
        allowedTaps: ["homebrew/cask", "homebrew/core"])
    static let identity = PolicyIdentityV1(effectiveRevision: 3, authenticatedEnvelopeDigest: digest(Data("authenticated".utf8)))
    static let binding = TargetBindingV1(
        endpointId: "10000000-0000-4000-8000-000000000001", deviceKeyId: "20000000-0000-4000-8000-000000000002",
        deviceKeyFingerprint: digest(Data("public".utf8)), authorityVersion: 1)

    static func digest(_ bytes: Data) -> String {
        EffectivePolicyProtocolV2.encodeCanonicalBase64URL(Data(SHA256.hash(data: bytes)))
    }

    static func revision(_ number: UInt64 = 3, epoch: UInt64 = 2, baseline: UInt64 = 2, text: String = "authenticated") -> PolicyMonotonicStateV2 {
        let envelope = Data(text.utf8)
        let payload = Data("canonical".utf8)
        return PolicyMonotonicStateV2(
            signingKeyEpoch: epoch, baselineRevision: baseline, effectiveRevision: number, authenticatedEnvelopeDigest: digest(envelope),
            canonicalPayloadSha256: digest(payload), authenticatedEnvelopeBytes: envelope, canonicalPayloadBytes: payload)
    }

    struct Change {
        let version: UInt8
        let state: PolicyMonotonicStateV2
        let expected: String

        init(_ version: UInt8, _ state: PolicyMonotonicStateV2, _ expected: String) {
            self.version = version
            self.state = state
            self.expected = expected
        }
    }

    static let changes: [Change] = [
        .init(12, revision(), "idempotent"), .init(12, revision(2), "rollback"), .init(12, revision(4, baseline: 1), "rollback"),
        .init(12, revision(4, epoch: 1), "rollback"), .init(12, revision(text: "changed"), "equivocation"),
        .init(12, revision(4, epoch: 3), "accepted"), .init(11, revision(4), "accepted"), .init(9, revision(4), "rollback"),
    ]

    static func offer(
        _ operation: HomebrewPolicyOperationV1 = .install, target: Reference = app, caskPolicy: HomebrewCaskUpgradePolicyV1? = nil, offeredAt: UInt64 = 1000
    ) throws -> OperationOfferV1 {
        try buildOperationOfferV1(
            OperationOfferDraftV1(
                operationId: "30000000-0000-4000-8000-000000000003", deliveryAttemptId: "40000000-0000-4000-8000-000000000004",
                requestDigest: digest(Data("request".utf8)), targetBinding: binding, operation: operation, target: target,
                caskUpgradePolicy: caskPolicy, policyIdentity: identity, offeredAt: offeredAt, leaseExpiresAt: offeredAt + 100))
    }

    static func policy() throws -> OperationPolicy { try OperationPolicy(identity: identity, authenticatedPayload: payload) }

    static func journal(_ phase: String, terminal: String? = nil, failure: String? = nil) throws -> Data {
        let offer = try offer()
        let digest = offer.requestDigest
        let started = phase == "start-accepted" || (phase == "terminal" && terminal != "prelaunch-failed")
        let reported = ["report-pending", "result-pending", "completed"].contains(terminal ?? "")
        let result = terminal == "result-pending" || terminal == "completed"
        let fields: [String: Any] = [
            "schemaId": OperationSchemaIDsV1.operation_journal_record, "protocolVersion": 1,
            "operationId": offer.operationId, "deliveryAttemptId": offer.deliveryAttemptId, "offerDigest": offer.offerDigest,
            "targetBinding": try JSONSerialization.jsonObject(with: JSONEncoder().encode(offer.targetBinding)),
            "policyIdentity": try JSONSerialization.jsonObject(with: JSONEncoder().encode(offer.policyIdentity)),
            "phase": phase, "terminalDisposition": terminal as Any? ?? NSNull(), "failureReason": failure as Any? ?? NSNull(),
            "preStateDigest": started || phase == "preflight-accepted" ? digest as Any : NSNull(),
            "startReceiptDigest": started ? digest as Any : NSNull(), "containmentReportDigest": reported ? digest as Any : NSNull(),
            "resultDigest": result ? digest as Any : NSNull(), "outputCaptureStarted": false, "nextOutputOrdinal": 0, "updatedAt": 1010,
        ]
        return try JSONSerialization.data(withJSONObject: fields)
    }

    static func row(_ reference: Reference, _ byte: UInt8 = 1, outdated: Bool = false, greedy: Bool = false) -> Entry {
        Entry(reference: reference, contentDigest: Data(repeating: byte, count: 32), isOutdated: outdated, isOutdatedGreedy: greedy)
    }

    static func evidence(_ expression: String?) -> InstallCandidateLicenceEvidenceV1 {
        let candidate = InstallCandidatePackageReferenceV1(kind: .formula, identity: app.identity)
        return InstallCandidateLicenceEvidenceV1(
            observationId: "50000000-0000-4000-8000-000000000005", collectedAt: "2026-08-12T01:02:03.000Z",
            candidate: candidate, closureComplete: expression != nil,
            packages: [
                .init(package: candidate, direct: true, closureDepth: 0, licenceExpression: expression),
                .init(package: .init(kind: .formula, identity: dependency.identity), direct: false, closureDepth: 1, licenceExpression: "GPL-3.0-only"),
            ])
    }

    static let licences: [(String?, OperationCandidatePolicyFinding)] = [
        ("MIT", .permitted), ("GPL-3.0-only", .forbiddenLicence),
        ("MIT OR GPL-3.0-only", .permitted), ("MIT AND GPL-3.0-only", .forbiddenLicence),
        ("(MIT OR Apache-2.0) AND GPL-3.0-only", .forbiddenLicence), ("MIT WITH LLVM-exception", .permitted), ("MIT AND", .unknown), (nil, .unknown),
    ]

    struct Observation {
        let operation: HomebrewPolicyOperationV1
        let before: [Entry]
        let after: [Entry]
        let outcome: HomebrewContainmentOutcomeV1
        var completion: OperationPlan.Completion = .succeeded
    }

    static let outdated = row(app, outdated: true)
    static let updated = row(app, 2)
    static let observations: [Observation] = [
        .init(operation: .install, before: [], after: [row(app)], outcome: .executedContained),
        .init(operation: .install, before: [], after: [], outcome: .executionFailedContained),
        .init(operation: .uninstall, before: [row(app)], after: [], outcome: .executedContained),
        .init(operation: .uninstall, before: [row(app)], after: [updated], outcome: .executionFailedContained),
        .init(operation: .upgrade, before: [outdated], after: [updated], outcome: .executedContained),
        .init(operation: .upgrade, before: [outdated], after: [row(app)], outcome: .executionFailedContained),
        .init(operation: .upgrade, before: [outdated], after: [row(app, 2, outdated: true)], outcome: .executionFailedContained),
        .init(operation: .upgrade, before: [outdated], after: [row(dependency), updated], outcome: .executedWithAdmittedDivergence),
        .init(operation: .upgrade, before: [outdated, row(denied)], after: [updated, row(dependency)], outcome: .containmentBreach, completion: .failed),
        .init(operation: .upgrade, before: [outdated], after: [updated], outcome: .executionFailedContained, completion: .failed),
        .init(operation: .upgrade, before: [outdated], after: [updated], outcome: .containmentUnknown, completion: .interrupted),
    ]

    static func plan(_ operation: HomebrewPolicyOperationV1 = .install, references: [Reference] = [app]) -> HomebrewDependencyPlanV2 {
        HomebrewDependencyPlanV2(operation: operation, target: app, references: references)
    }
}
