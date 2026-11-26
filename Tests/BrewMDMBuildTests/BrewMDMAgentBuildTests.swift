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
        struct Resolution: Decodable {
            struct Pin: Decodable {
                struct State: Decodable {
                    let revision: String
                }
                let identity: String
                let state: State
            }
            let pins: [Pin]
        }

        let lock = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Package.resolved")
        let resolution = try JSONDecoder().decode(Resolution.self, from: Data(contentsOf: lock))
        let protocolPin = try #require(resolution.pins.first { $0.identity == "protocol" })
        #expect(BrewMDMAgentBuild.compiledProtocolRevision == protocolPin.state.revision)
    }

    @Test("selects exactly one compile-time variant")
    func selectedVariant() {
        let configuredVariant = ProcessInfo.processInfo.environment["BREWMDM_BUILD_VARIANT"]
            ?? BrewMDMAgentBuildVariant.production.rawValue
        #expect(BrewMDMAgentBuild.variant.rawValue == configuredVariant)
    }
}
