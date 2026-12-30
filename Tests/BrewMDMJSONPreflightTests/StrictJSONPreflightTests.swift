import BrewMDMJSONPreflight
import Foundation
import Testing

@Suite("Strict JSON preflight")
struct StrictJSONPreflightTests {
    @Test("accepts valid RFC 8259 values, escapes, surrogate pairs, and whitespace")
    func acceptsValidJSON() throws {
        let validPayloads = [
            " \t\n\r{} \r\n\t ",
            #"{"a":0,"b":-0,"c":123.45e+6,"d":1E-2,"e":true,"f":false,"g":null}"#,
            #"["\"\\\/\b\f\n\r\t","\u0041","\uD83D\uDE00","\uD800"]"#,
            #"{"key":"value","nested":[1,{"inner":[]}]}"#,
        ]

        for payload in validPayloads {
            try StrictJSONPreflight.validate(
                Data(payload.utf8),
                maximumNestingDepth: 8,
                maximumNodes: 64
            )
        }
    }

    @Test("accepts canonical UInt64 member values without restricting other JSON values")
    func acceptsCanonicalUnsignedIntegerMembers() throws {
        let payload = #"[{"\u0069ssuedAt":0,"other":-1.25e+2},{"issuedAt":18446744073709551615},-1]"#
        try StrictJSONPreflight.validate(
            Data(payload.utf8),
            maximumNestingDepth: 8,
            maximumNodes: 64,
            canonicalUnsignedIntegerMembers: ["issuedAt", "deadlineAt"]
        )
    }

    @Test(
        "rejects noncanonical and nonnumeric values for selected member names only",
        arguments: ["-0", "-1", "1.0", "1e+0", "1E0", "18446744073709551616", #""1""#, "true", "null", "[]", "{}"]
    )
    func rejectsNoncanonicalUnsignedIntegerMembers(_ value: String) throws {
        let payload = Data(#"{"scopes":[{"\u0069ssuedAt":\#(value)}]}"#.utf8)
        try StrictJSONPreflight.validate(payload, maximumNestingDepth: 8, maximumNodes: 64)
        #expect(throws: StrictJSONPreflightError.invalidJSON) {
            try StrictJSONPreflight.validate(
                payload,
                maximumNestingDepth: 8,
                maximumNodes: 64,
                canonicalUnsignedIntegerMembers: ["issuedAt"]
            )
        }
    }

    @Test("rejects invalid UTF-8 with invalidUTF8")
    func rejectsInvalidUTF8() {
        let payloads = [
            Data([0xFF]),
            Data([0x7B, 0x22, 0x6B, 0x22, 0x3A, 0x22, 0xC3, 0x28, 0x22, 0x7D]),
        ]

        for payload in payloads {
            #expect(throws: StrictJSONPreflightError.invalidUTF8) {
                try StrictJSONPreflight.validate(
                    payload,
                    maximumNestingDepth: 8,
                    maximumNodes: 64
                )
            }
        }
    }

    @Test("rejects leading UTF-8 BOM and malformed RFC 8259 syntax with invalidJSON")
    func rejectsBOMAndMalformedJSON() {
        var bomPayload = Data([0xEF, 0xBB, 0xBF])
        bomPayload.append(Data(#"{"ok":true}"#.utf8))
        #expect(throws: StrictJSONPreflightError.invalidJSON) {
            try StrictJSONPreflight.validate(
                bomPayload,
                maximumNestingDepth: 8,
                maximumNodes: 64
            )
        }

        let malformedPayloads = [
            "",
            "   ",
            "{} {}",
            "{",
            "[1,]",
            #"{"a":1,}"#,
            #"{"a":01}"#,
            #"{"a":1.}"#,
            #"{"a":1e+}"#,
            #"{"a":tru}"#,
            #"{"a":"\x"}"#,
            #"{"a":"\u123"}"#,
            "{\"a\":\"line\nbreak\"}",
            "\u{00A0}{}",
        ]

        for payload in malformedPayloads {
            #expect(throws: StrictJSONPreflightError.invalidJSON) {
                try StrictJSONPreflight.validate(
                    Data(payload.utf8),
                    maximumNestingDepth: 8,
                    maximumNodes: 64
                )
            }
        }
    }

    @Test("rejects plain, escaped, surrogate-pair, and unpaired-surrogate duplicate keys")
    func rejectsDuplicateKeys() {
        let duplicatePayloads = [
            #"{"k":1,"k":2}"#,
            #"{"key":1,"k\u0065y":2}"#,
            #"{"\uD83D\uDE00":1,"😀":2}"#,
            #"{"\uD800":1,"\uD800":2}"#,
        ]

        for payload in duplicatePayloads {
            #expect(throws: StrictJSONPreflightError.duplicateKey) {
                try StrictJSONPreflight.validate(
                    Data(payload.utf8),
                    maximumNestingDepth: 8,
                    maximumNodes: 64
                )
            }
        }
    }

    @Test("distinguishes distinct unpaired-surrogate keys")
    func allowsDistinctUnpairedSurrogates() throws {
        let payload = #"{"\uD800":1,"\uD801":2}"#
        try StrictJSONPreflight.validate(
            Data(payload.utf8),
            maximumNestingDepth: 8,
            maximumNodes: 64
        )
    }

    @Test("enforces maximumBytes at and over the limit")
    func enforcesMaximumBytes() throws {
        let payload = Data(#"{"a":1}"#.utf8)
        try StrictJSONPreflight.validate(
            payload,
            maximumBytes: payload.count,
            maximumNestingDepth: 8,
            maximumNodes: 64
        )
        #expect(throws: StrictJSONPreflightError.limitExceeded) {
            try StrictJSONPreflight.validate(
                payload,
                maximumBytes: payload.count - 1,
                maximumNestingDepth: 8,
                maximumNodes: 64
            )
        }
    }

    @Test("enforces maximumNestingDepth for objects and arrays at and over the limit")
    func enforcesMaximumNestingDepth() throws {
        let objectAtLimit =
            String(repeating: #"{"a":"#, count: 8) + "0" + String(repeating: "}", count: 8)
        let objectOverLimit =
            String(repeating: #"{"a":"#, count: 9) + "0" + String(repeating: "}", count: 9)
        let arrayAtLimit = String(repeating: "[", count: 8) + "0" + String(repeating: "]", count: 8)
        let arrayOverLimit = String(repeating: "[", count: 9) + "0" + String(repeating: "]", count: 9)

        try StrictJSONPreflight.validate(
            Data(objectAtLimit.utf8),
            maximumNestingDepth: 8,
            maximumNodes: 64
        )
        try StrictJSONPreflight.validate(
            Data(arrayAtLimit.utf8),
            maximumNestingDepth: 8,
            maximumNodes: 64
        )
        #expect(throws: StrictJSONPreflightError.limitExceeded) {
            try StrictJSONPreflight.validate(
                Data(objectOverLimit.utf8),
                maximumNestingDepth: 8,
                maximumNodes: 64
            )
        }
        #expect(throws: StrictJSONPreflightError.limitExceeded) {
            try StrictJSONPreflight.validate(
                Data(arrayOverLimit.utf8),
                maximumNestingDepth: 8,
                maximumNodes: 64
            )
        }
    }

    @Test("enforces maximumNodes at and over the limit")
    func enforcesMaximumNodes() throws {
        let atLimit = "[" + Array(repeating: "0", count: 7).joined(separator: ",") + "]"
        let overLimit = "[" + Array(repeating: "0", count: 8).joined(separator: ",") + "]"

        try StrictJSONPreflight.validate(
            Data(atLimit.utf8),
            maximumNestingDepth: 8,
            maximumNodes: 8
        )
        #expect(throws: StrictJSONPreflightError.limitExceeded) {
            try StrictJSONPreflight.validate(
                Data(overLimit.utf8),
                maximumNestingDepth: 8,
                maximumNodes: 8
            )
        }
    }

    @Test("enforces optional maximumStringUTF8Bytes for raw, escaped, and surrogate-pair strings")
    func enforcesMaximumStringUTF8Bytes() throws {
        let asciiAtLimit = #"{"k":"abcd"}"#
        let asciiOverLimit = #"{"k":"abcde"}"#
        let escapedAtLimit = #"{"k":"\u0061\u0062\u0063\u0064"}"#
        let escapedOverLimit = #"{"k":"\u0061\u0062\u0063\u0064\u0065"}"#
        let surrogateAtLimit = #"{"k":"\uD83D\uDE00"}"#
        let surrogateOverLimit = #"{"k":"\uD83D\uDE00a"}"#
        let keyOverLimit = #"{"abcde":1}"#

        for atLimit in [asciiAtLimit, escapedAtLimit, surrogateAtLimit] {
            try StrictJSONPreflight.validate(
                Data(atLimit.utf8),
                maximumNestingDepth: 8,
                maximumNodes: 64,
                maximumStringUTF8Bytes: 4
            )
        }
        for overLimit in [asciiOverLimit, escapedOverLimit, surrogateOverLimit, keyOverLimit] {
            #expect(throws: StrictJSONPreflightError.limitExceeded) {
                try StrictJSONPreflight.validate(
                    Data(overLimit.utf8),
                    maximumNestingDepth: 8,
                    maximumNodes: 64,
                    maximumStringUTF8Bytes: 4
                )
            }
            try StrictJSONPreflight.validate(
                Data(overLimit.utf8),
                maximumNestingDepth: 8,
                maximumNodes: 64,
                maximumStringUTF8Bytes: nil
            )
        }
    }
}
