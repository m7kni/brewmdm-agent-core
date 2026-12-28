import BrewMDMDeviceReporting
import BrewMDMProtocol
import Foundation
import Testing

@Suite struct LinuxDeviceFactsReportTests {
    private func input(_ release: String = "24.04") -> Data {
        let json = """
            {"hashRevision":"brewmdm.device-facts/v3","platform":"linux","collectedAt":"2026-12-01T12:00:00Z",
            "operatingSystem":{"name":"Linux","distributionId":"ubuntu","version":"\(release)","kernelRelease":"6.8.0"},
            "hardware":{"architecture":"x86_64","modelIdentifier":null,"marketingName":null,"chip":null,
              "physicalMemoryBytes":null,"storageCapacityBytes":null,"storageFreeBytes":null,"serialNumber":null},
            "runtime":{"uptimeSeconds":null,"lastBootAt":null,"locale":null,"timeZone":null},
            "security":{"uefiSecureBoot":"unknown","kernelLockdown":"unknown","selinux":"unknown","appArmor":"unknown","rootVolumeEncryption":"unknown"}}
            """
        return Data(json.utf8)
    }

    private let row = UbuntuPackageUpdateV5(name: "jq", architecture: "amd64", installed: "1.7.1-3build1", candidate: "1.7.1-3ubuntu0.1", eligibility: "held")

    @Test func olderReport() throws {
        let absent = try LinuxDeviceFactsReport(v3: input()) { _ in nil }
        #expect(absent.body == input())
        #expect(absent.legacyBody == nil)
        let older = try LinuxDeviceFactsReport(v3: input("22.04")) { _ in
            Issue.record("A different release must not consume the Ubuntu assessment")
            return nil
        }
        #expect(older.body == input("22.04"))
        #expect(older.legacyBody == nil)
        #expect(throws: DeviceInventoryProtocolError.invalidRecord) {
            try LinuxDeviceFactsReport(v3: Data("{}".utf8)) { _ in nil }
        }
    }

    @Test func assessmentStates() throws {
        for result in [
            UbuntuSecurityUpdatesV5(state: "stale"), .init(state: "unavailable"),
            .init(state: "complete", observedAt: "2026-12-01T10:00:00Z", indexExpiresAt: "2026-12-02T00:00:00Z", updates: []),
            .init(state: "complete", observedAt: "2026-12-01T11:00:00Z", indexExpiresAt: "2026-12-02T00:00:00Z", updates: [row]),
        ] {
            let report = try LinuxDeviceFactsReport(v3: input()) { architecture in
                #expect(architecture == .x86_64)
                return result
            }
            #expect(report.legacyBody == input())
            let facts = try DeviceFactsProtocolV5.decode(report.body)
            #expect(facts.ubuntuSecurityUpdates == result)
            #expect(facts.collectedAt == "2026-12-01T12:00:00Z")
        }
    }

    @Test func badEvidenceNeverLooksEmpty() throws {
        func state(_ observed: String, _ expires: String, _ rows: [UbuntuPackageUpdateV5]) throws -> UbuntuSecurityUpdatesV5 {
            let report = try LinuxDeviceFactsReport(v3: input()) { _ in
                .init(state: "complete", observedAt: observed, indexExpiresAt: expires, updates: rows)
            }
            return try DeviceFactsProtocolV5.decode(report.body).ubuntuSecurityUpdates
        }
        let now = "2026-12-01T12:00:00Z"
        let later = "2026-12-01T12:00:01Z"
        #expect(try state("2026-12-01T09:59:59Z", later, []) == .init(state: "stale"))
        #expect(try state("2026-12-01T11:59:59Z", now, [row]) == .init(state: "stale"))
        #expect(try state(later, later, [row]) == .init(state: "unavailable"))
        #expect(try state(now, later, [row, row]) == .init(state: "unavailable"))
        let rows = (0...Int(DeviceFactsLimitsV5.maximumUpdates)).map { index in
            var update = row
            update.name = "tool\(index)"
            return update
        }
        #expect(try state(now, later, rows) == .init(state: "unavailable"))
    }
}
