import XCTest

@testable import BrewMDMInventoryCore

final class HomebrewBottleSelectionTests: XCTestCase {
    func testAppleSiliconMacSelectsTheBottleThatHomebrewPours() {
        let cases: [(name: String, macOS: Int, offered: [String], selected: String?)] = [
            ("own release", 27, ["arm64_golden_gate"], "arm64_golden_gate"),
            ("own release before all", 27, ["all", "arm64_golden_gate"], "arm64_golden_gate"),
            ("own release before earlier ones", 27, ["arm64_tahoe", "arm64_golden_gate", "arm64_sequoia"], "arm64_golden_gate"),
            ("all alone", 27, ["all"], "all"),
            ("all before an earlier release", 27, ["arm64_tahoe", "all"], "all"),
            ("newest earlier release", 27, ["arm64_sequoia", "arm64_tahoe", "arm64_sonoma"], "arm64_tahoe"),
            ("later release", 26, ["arm64_golden_gate"], nil),
            ("later release beside a usable one", 26, ["arm64_golden_gate", "arm64_sequoia"], "arm64_sequoia"),
            ("release unknown to this build, on a later macOS", 28, ["arm64_later_release", "arm64_golden_gate"], "arm64_later_release"),
            ("release unknown to this build, on a known macOS", 27, ["arm64_later_release"], nil),
            ("other platforms", 27, ["arm64_linux", "x86_64_linux", "tahoe", "x86_64_tahoe"], nil),
            ("tags that the protocol refuses", 28, ["arm64_", "arm64__a", "arm64_A", "arm64_\(String(repeating: "a", count: 59))"], nil),
            ("no files", 27, [], nil),
        ]
        for testCase in cases {
            let target = HomebrewBottleTarget(
                platform: "macos", architecture: "arm64", macOSMajorVersion: testCase.macOS)
            XCTAssertEqual(target.selectBottleTag(from: testCase.offered), testCase.selected, testCase.name)
        }
    }

    func testLinuxAndIntelMacsSelectOnlyWhatTheProtocolCanName() {
        let offered = ["arm64_linux", "x86_64_linux", "arm64_golden_gate", "tahoe"]
        func select(_ platform: String, _ architecture: String, _ tags: [String]) -> String? {
            HomebrewBottleTarget(platform: platform, architecture: architecture, macOSMajorVersion: 27)
                .selectBottleTag(from: tags)
        }
        XCTAssertEqual(select("linux", "arm64", offered + ["all"]), "arm64_linux")
        XCTAssertEqual(select("linux", "x86_64", offered + ["all"]), "x86_64_linux")
        XCTAssertEqual(select("linux", "arm64", ["x86_64_linux", "all"]), "all")
        XCTAssertNil(select("linux", "arm64", ["x86_64_linux", "arm64_golden_gate"]))
        XCTAssertEqual(select("macos", "x86_64", offered + ["all"]), "all")
        XCTAssertNil(select("macos", "x86_64", offered))
    }
}
