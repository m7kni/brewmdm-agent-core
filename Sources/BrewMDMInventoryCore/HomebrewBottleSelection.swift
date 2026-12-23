import BrewMDMProtocol
import Foundation

/// The platform that catalogue availability describes, and the bottle that Homebrew would pour on it.
struct HomebrewBottleTarget {
    let platform: String
    let architecture: String
    /// The running macOS release. It has no meaning on Linux.
    let macOSMajorVersion: Int

    #if os(macOS)
    private static let currentPlatform = "macos"
    #elseif os(Linux)
    private static let currentPlatform = "linux"
    #else
    #error("Unsupported catalogue target")
    #endif

    #if arch(arm64)
    private static let currentArchitecture = "arm64"
    #elseif arch(x86_64)
    private static let currentArchitecture = "x86_64"
    #else
    #error("Unsupported catalogue target")
    #endif

    static let current = HomebrewBottleTarget(
        platform: currentPlatform,
        architecture: currentArchitecture,
        macOSMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    )

    /// Homebrew's names for the macOS releases that have Apple silicon bottles.
    private static let macOSReleases = [
        "big_sur": 11, "monterey": 12, "ventura": 13, "sonoma": 14, "sequoia": 15, "tahoe": 26, "golden_gate": 27,
    ]

    /// Follows Homebrew's order: the bottle for this exact platform, then `all`, then on macOS the
    /// newest one for an earlier release. The result is always a tag that the protocol accepts,
    /// because a server refuses a whole report for one tag that it does not.
    func selectBottleTag(from offered: some Sequence<String>) -> String? {
        let tags = Set(offered)
        let universal = tags.contains("all") ? "all" : nil
        if platform == "linux" {
            let own = "\(architecture)_linux"
            return tags.contains(own) ? own : universal
        }
        // The protocol has no tag for an Intel macOS bottle, only for one that fits every platform.
        guard architecture == "arm64" else { return universal }

        let pourable = tags.compactMap { tag -> (tag: String, release: Int)? in
            guard let release = Self.macOSRelease(ofTag: tag), release <= macOSMajorVersion else { return nil }
            return (tag, release)
        }.max { ($0.release, $1.tag) < ($1.release, $0.tag) }
        if let pourable, pourable.release == macOSMajorVersion { return pourable.tag }
        return universal ?? pourable?.tag
    }

    /// The release that an Apple silicon macOS tag names. A well-formed name that this build does not
    /// know can only be later than every release it does know.
    private static func macOSRelease(ofTag tag: String) -> Int? {
        let prefix = "arm64_"
        guard tag.hasPrefix(prefix), tag != "arm64_linux",
            tag.utf8.count <= HomebrewInventoryLimits.maximumBottleTagAsciiBytes
        else { return nil }
        let words = tag.dropFirst(prefix.count).split(separator: "_", omittingEmptySubsequences: false)
        guard
            words.allSatisfy({ word in
                !word.isEmpty && word.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x7A).contains($0) }
            })
        else { return nil }
        let name = String(tag.dropFirst(prefix.count))
        return macOSReleases[name] ?? (macOSReleases.values.max() ?? 0) + 1
    }
}
