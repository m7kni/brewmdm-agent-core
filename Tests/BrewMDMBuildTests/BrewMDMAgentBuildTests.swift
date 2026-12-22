import BrewMDMBuild
import Foundation
import Testing

@Suite("compile-time agent build variant")
struct BrewMDMAgentBuildTests {
    @Test("maps each variant to its endpoint-update variant and product identifiers")
    func closedMappings() {
        #expect(BrewMDMAgentBuildVariant.allCases == [.test, .production])
        #expect(BrewMDMAgentBuildVariant.test.endpointUpdateVariant == .test)
        #expect(BrewMDMAgentBuildVariant.production.endpointUpdateVariant == .production)
        #expect(BrewMDMAgentBuildVariant.test.productIdentifierPrefix == "uk.brewmdm")
        #expect(BrewMDMAgentBuildVariant.production.productIdentifierPrefix == "app.brewmdm")
        #expect(BrewMDMAgentBuildVariant.test.installerPackageIdentifier == "uk.brewmdm.agent.test")
        #expect(BrewMDMAgentBuildVariant.production.installerPackageIdentifier == "app.brewmdm.agent.production")
        #expect(BrewMDMAgentBuildVariant.test.packageVersion(baseVersion: "1.2.3") == "1.2.3-test")
        #expect(BrewMDMAgentBuildVariant.production.packageVersion(baseVersion: "1.2.3") == "1.2.3-production")
    }

    @Test("reads back the exact locked protocol revision from the compiled package")
    func compiledProtocolRevisionMatchesLock() throws {
        let lock = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Package.resolved")
        let resolution = try JSONDecoder().decode(Resolution.self, from: Data(contentsOf: lock))
        let protocolPin = try #require(resolution.protocolPin, "Expected one protocol pin at its original URL")
        #expect(BrewMDMAgentBuild.compiledProtocolRevision == protocolPin.state.revision)
        let expectedRevision = "7f0642708a1e306bb7ff789448a36340e0367fc6"
        #expect(
            BrewMDMAgentBuild.compiledProtocolRevision == expectedRevision,
            "Compiled protocol revision must match the approved lockstep revision"
        )
    }

    @Test("selects only one canonical or revision-qualified protocol pin at its original URL")
    func selectsExpectedProtocolPin() {
        let revision = String(repeating: "a", count: 40)
        let otherRevision = String(repeating: "b", count: 40)
        func pin(_ identity: String, at location: String = "https://github.com/m7kni/brewmdm-protocol.git") -> Resolution.Pin {
            .init(identity: identity, kind: "remoteSourceControl", location: location, state: .init(revision: revision))
        }
        let canonical = pin("brewmdm-protocol")
        let mirror = pin("protocol-\(revision)")
        let wrongLocation = pin("protocol-\(revision)", at: "file:///tmp/protocol-\(revision)")

        #expect(Resolution(pins: [canonical]).protocolPin?.state.revision == revision)
        #expect(Resolution(pins: [mirror]).protocolPin?.state.revision == revision)
        #expect(Resolution(pins: []).protocolPin == nil)
        #expect(Resolution(pins: [canonical, mirror]).protocolPin == nil)
        #expect(Resolution(pins: [wrongLocation]).protocolPin == nil)
        #expect(Resolution(pins: [canonical, wrongLocation]).protocolPin == nil)
        #expect(Resolution(pins: [pin("unrelated")]).protocolPin == nil)
        #expect(Resolution(pins: [pin("protocol-\(otherRevision)")]).protocolPin == nil)
    }

    @Test("selects exactly one compile-time variant")
    func selectedVariant() {
        let configuredVariant =
            ProcessInfo.processInfo.environment["BREWMDM_BUILD_VARIANT"]
            ?? BrewMDMAgentBuildVariant.production.rawValue
        #expect(BrewMDMAgentBuild.variant.rawValue == configuredVariant)
    }
}

private struct Resolution: Decodable {
    struct Pin: Decodable {
        struct State: Decodable {
            let revision: String
        }
        let identity: String
        let kind: String
        let location: String
        let state: State

        var hasProtocolIdentity: Bool {
            identity == "brewmdm-protocol" || identity == "protocol-\(state.revision)"
        }
    }
    let pins: [Pin]

    var protocolPin: Pin? {
        let originalLocation = "https://github.com/m7kni/brewmdm-protocol.git"
        // SwiftPM writes the mirror basename as the identity but stores the original URL.
        let candidates = pins.filter { $0.location == originalLocation || $0.hasProtocolIdentity }
        guard candidates.count == 1, let pin = candidates.first,
            pin.location == originalLocation, pin.kind == "remoteSourceControl",
            pin.hasProtocolIdentity
        else {
            return nil
        }
        return pin
    }
}
