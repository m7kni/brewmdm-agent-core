import BrewMDMProtocol
import Foundation

/// A fixed, non-diagnostic outcome for offline presence and admission checks.
public enum OperationPolicyEvaluation: Equatable, Sendable {
    case evaluated(PolicyEvaluationResultV2)
    case denied
}

public enum OperationCandidatePolicyFinding: Equatable, Sendable {
    case permitted
    case forbiddenLicence
    case forbiddenPackage
    case unknown
}

public struct OperationCandidateClosureFinding: Equatable, Sendable {
    public let identity: String
    public let finding: OperationCandidatePolicyFinding

    public init(identity: String, finding: OperationCandidatePolicyFinding) {
        self.identity = identity
        self.finding = finding
    }
}

public struct OperationCandidatePolicyEvaluation: Equatable, Sendable {
    public let directFinding: OperationCandidatePolicyFinding
    public let closureFindings: [OperationCandidateClosureFinding]
    public let coverageComplete: Bool
    public let blocksAdmission: Bool

    public init(
        directFinding: OperationCandidatePolicyFinding,
        closureFindings: [OperationCandidateClosureFinding],
        coverageComplete: Bool,
        blocksAdmission: Bool
    ) {
        self.directFinding = directFinding
        self.closureFindings = closureFindings
        self.coverageComplete = coverageComplete
        self.blocksAdmission = blocksAdmission
    }
}

/// Pure offline evaluation of a previously verified last-known-good policy.
public struct OperationPolicy: Sendable {
    private static let identityValidationPayload = EffectivePolicyPayloadV2(
        formulae: EffectivePolicyRulesV2(
            admission: .open,
            allowed: [],
            required: [],
            prohibited: []
        ),
        casks: EffectivePolicyRulesV2(
            admission: .open,
            allowed: [],
            required: [],
            prohibited: []
        )
    )

    private let payload: EffectivePolicyPayloadV2

    public var requiresCandidateLicenceEvidence: Bool {
        !(payload.forbiddenLicences ?? []).isEmpty
    }

    public let identity: PolicyIdentityV1
    public let versionCeilings: [VersionCeilingV1]?

    /// Pass one authenticated envelope's identity, projected rules and limits together.
    /// Signature verification, freshness and the live enrolment check remain with the caller.
    public init(identity: PolicyIdentityV1, authenticatedPayload: EffectivePolicyPayloadV2, versionCeilings: [VersionCeilingV1]? = nil) throws {
        guard identity.effectiveRevision <= EffectivePolicyV2Generated.maximumSafeInteger else { throw EffectivePolicyProtocolError.invalidEnvelope }
        _ = try DeviceAuthenticationProtocolV1.decodeCanonicalBase64URL(
            identity.authenticatedEnvelopeDigest, expectedByteCount: EffectivePolicyV2Generated.payloadDigestBytes)
        _ = try EffectivePolicyProtocolV2.canonicalPayloadBytes(authenticatedPayload)
        self.identity = identity
        self.payload = authenticatedPayload
        self.versionCeilings = versionCeilings
    }

    public func admits(_ reference: HomebrewPackageReferenceV1) -> Bool {
        admission(
            for: PolicyPackageEvaluationInputV2(
                kind: reference.kind == .formula ? .formula : .cask, identity: reference.identity, isLocalPath: false)) == .admitted
    }

    public func evaluate(_ input: PolicyEvaluationInputV2) -> OperationPolicyEvaluation {
        guard !input.containsLocalPathInstall,
            Self.areCanonicalIdentities(input.formulae, kind: .formula),
            Self.areCanonicalIdentities(input.casks, kind: .cask),
            Self.areCanonicalIdentities(input.requestedFormulae, kind: .formula),
            Self.areCanonicalIdentities(input.requestedCasks, kind: .cask)
        else { return .denied }

        do {
            return .evaluated(try EffectivePolicyProtocolV2.evaluate(payload, input: input))
        } catch {
            return .denied
        }
    }

    public func admission(
        for input: PolicyPackageEvaluationInputV2
    ) -> PolicyPackageAdmissionV2 {
        do {
            let existing = try EffectivePolicyProtocolV2.evaluateEffectivePolicyPackage(
                payload,
                input: input
            )
            guard existing == .admitted,
                !isForbiddenPackage(input),
                tapIsAllowed(input.identity)
            else { return .denied }
            return .admitted
        } catch {
            return .denied
        }
    }

    public func admissions(for inputs: [PolicyPackageEvaluationInputV2]) -> [PolicyPackageAdmissionV2] {
        inputs.map(admission(for:))
    }

    /// `allowedTaps` is distinct from package admission.  A non-empty policy
    /// list authorises only an exact canonical tap identity; absent and empty
    /// lists intentionally remain unrestricted.
    public func allowsTap(_ identity: String) -> Bool {
        guard let allowedTaps = payload.allowedTaps, !allowedTaps.isEmpty else { return true }
        return allowedTaps.contains(identity)
    }

    /// Evaluates install-candidate evidence entirely from the verified policy and
    /// endpoint-collected metadata. Missing licences are non-blocking. Invalid evidence
    /// cannot be used to admit a candidate.
    public func evaluateCandidate(
        _ evidence: InstallCandidateLicenceEvidenceV1
    ) -> OperationCandidatePolicyEvaluation {
        validatedCandidate(evidence)
            ?? OperationCandidatePolicyEvaluation(directFinding: .unknown, closureFindings: [], coverageComplete: false, blocksAdmission: true)
    }

    func validatedCandidate(_ evidence: InstallCandidateLicenceEvidenceV1) -> OperationCandidatePolicyEvaluation? {
        guard (try? Self.validate(evidence)) == evidence, let direct = evidence.packages.first(where: { $0.direct }) else { return nil }

        let directFinding = finding(for: direct)
        let closureFindings = evidence.packages
            .filter { !$0.direct }
            .map {
                OperationCandidateClosureFinding(
                    identity: $0.package.identity,
                    finding: finding(for: $0)
                )
            }
        let evidenceComplete =
            evidence.closureComplete
            && !([directFinding] + closureFindings.map(\.finding)).contains(.unknown)
        return OperationCandidatePolicyEvaluation(
            directFinding: directFinding,
            closureFindings: closureFindings,
            coverageComplete: evidenceComplete,
            blocksAdmission: directFinding == .forbiddenLicence
                || directFinding == .forbiddenPackage
        )
    }

    /// The v1 decoder requires every licenceExpression key. Swift's synthesised encoder
    /// omits nil optionals, so restore explicit nulls before applying the strict codec.
    private static func validate(_ evidence: InstallCandidateLicenceEvidenceV1) throws -> InstallCandidateLicenceEvidenceV1 {
        guard evidence.packages.count <= InstallCandidateLicenceLimitsV1.packageEvidenceEntries else { throw LicenceEvidenceProtocolError.invalidProtocol }
        var bytes = try JSONEncoder().encode(evidence)
        if evidence.packages.contains(where: { $0.licenceExpression == nil }) {
            guard bytes.count <= InstallCandidateLicenceLimitsV1.outerIngressBytes,
                var object = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                var packages = object["packages"] as? [[String: Any]]
            else { throw LicenceEvidenceProtocolError.invalidProtocol }
            for index in packages.indices where packages[index]["licenceExpression"] == nil {
                packages[index]["licenceExpression"] = NSNull()
            }
            object["packages"] = packages
            bytes = try JSONSerialization.data(withJSONObject: object)
        }
        return try LicenceEvidenceProtocolV1.decode(bytes)
    }

    private func finding(
        for evidence: InstallCandidatePackageLicenceEvidenceV1
    ) -> OperationCandidatePolicyFinding {
        if isForbiddenPackage(evidence.package) { return .forbiddenPackage }
        guard let expression = evidence.licenceExpression,
            let forbidden = SPDXDenylistExpression.evaluate(
                expression,
                forbidden: Set(payload.forbiddenLicences ?? [])
            )
        else { return .unknown }
        return forbidden ? .forbiddenLicence : .permitted
    }

    private func isForbiddenPackage(_ input: PolicyPackageEvaluationInputV2) -> Bool {
        guard let identity = input.identity else { return false }
        return (payload.forbiddenPackages ?? []).contains {
            $0.identity == identity && $0.kind.rawValue == input.kind.rawValue
        }
    }

    private func isForbiddenPackage(_ input: InstallCandidatePackageReferenceV1) -> Bool {
        (payload.forbiddenPackages ?? []).contains {
            $0.identity == input.identity && $0.kind.rawValue == input.kind.rawValue
        }
    }

    private func tapIsAllowed(_ identity: String?) -> Bool {
        guard let identity else { return false }
        let components = identity.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count >= 3 else { return false }
        return allowsTap("\(components[0])/\(components[1])")
    }

    private static func areCanonicalIdentities(
        _ identities: [String],
        kind: PolicyPackageKindV2
    ) -> Bool {
        identities.allSatisfy { identity in
            let input = PolicyPackageEvaluationInputV2(
                kind: kind,
                identity: identity,
                isLocalPath: false
            )
            return
                (try? EffectivePolicyProtocolV2.evaluateEffectivePolicyPackage(
                    identityValidationPayload,
                    input: input
                )) == .admitted
        }
    }
}

private struct SPDXDenylistExpression {
    private enum Token: Equatable {
        case identifier(String)
        case and
        case or
        case with
        case leftParenthesis
        case rightParenthesis
    }

    private let tokens: [Token]
    private let forbidden: Set<String>
    private var index = 0

    static func evaluate(_ expression: String, forbidden: Set<String>) -> Bool? {
        guard let tokens = tokenize(expression), !tokens.isEmpty else { return nil }
        var parser = Self(tokens: tokens, forbidden: forbidden)
        guard let value = parser.parseOr(), parser.index == tokens.count else { return nil }
        return value
    }

    private mutating func parseOr() -> Bool? {
        guard var value = parseAnd() else { return nil }
        while consume(.or) {
            guard let right = parseAnd() else { return nil }
            value = value && right
        }
        return value
    }

    private mutating func parseAnd() -> Bool? {
        guard var value = parseWith() else { return nil }
        while consume(.and) {
            guard let right = parseWith() else { return nil }
            value = value || right
        }
        return value
    }

    private mutating func parseWith() -> Bool? {
        guard let value = parsePrimary() else { return nil }
        if consume(.with) {
            guard case .identifier = peek else { return nil }
            index += 1
        }
        return value
    }

    private mutating func parsePrimary() -> Bool? {
        guard index < tokens.count else { return nil }
        switch tokens[index] {
        case .identifier(let value):
            index += 1
            return forbidden.contains(value)
        case .leftParenthesis:
            index += 1
            guard let value = parseOr(), consume(.rightParenthesis) else { return nil }
            return value
        case .and, .or, .with, .rightParenthesis:
            return nil
        }
    }

    private var peek: Token? {
        index < tokens.count ? tokens[index] : nil
    }

    private mutating func consume(_ token: Token) -> Bool {
        guard peek == token else { return false }
        index += 1
        return true
    }

    private static func tokenize(_ expression: String) -> [Token]? {
        var tokens: [Token] = []
        var current = ""
        func appendCurrent() -> Bool {
            guard !current.isEmpty else { return true }
            switch current {
            case "AND": tokens.append(.and)
            case "OR": tokens.append(.or)
            case "WITH": tokens.append(.with)
            default:
                guard
                    current.unicodeScalars.allSatisfy({ scalar in
                        CharacterSet.alphanumerics.contains(scalar)
                            || scalar == "-" || scalar == "." || scalar == "+" || scalar == ":"
                    })
                else { return false }
                tokens.append(.identifier(current))
            }
            current = ""
            return true
        }
        for character in expression {
            if character.isWhitespace {
                guard appendCurrent() else { return nil }
            } else if character == "(" || character == ")" {
                guard appendCurrent() else { return nil }
                tokens.append(character == "(" ? .leftParenthesis : .rightParenthesis)
            } else {
                current.append(character)
            }
        }
        guard appendCurrent() else { return nil }
        return tokens
    }
}
