import Foundation

/// A failure to preflight a JSON document before decoding it.
public enum StrictJSONPreflightError: Error, Equatable, Sendable {
    case invalidUTF8
    case invalidJSON
    case duplicateKey
    case limitExceeded
}

/// Validates UTF-8 JSON syntax, duplicate object names and caller-supplied limits.
public enum StrictJSONPreflight {
    /// Validates one complete JSON value, without requiring an object at the root.
    /// Container nesting starts at one, and each JSON value counts as one node.
    /// The optional string byte limit counts decoded UTF-8 bytes in names and values.
    ///
    /// If present, object members whose decoded UTF-8 names match `canonicalUnsignedIntegerMembers`
    /// must have a bare decimal integer value from `0` through `UInt64.max`, with no sign, leading
    /// zeroes, fraction or exponent. The rule applies at every depth and violations throw `.invalidJSON`.
    public static func validate(
        _ data: Data,
        maximumBytes: Int? = nil,
        maximumNestingDepth: Int,
        maximumNodes: Int,
        maximumStringUTF8Bytes: Int? = nil,
        canonicalUnsignedIntegerMembers: [String] = []
    ) throws {
        if let maximumBytes, data.count > maximumBytes {
            throw StrictJSONPreflightError.limitExceeded
        }
        guard String(data: data, encoding: .utf8) != nil else {
            throw StrictJSONPreflightError.invalidUTF8
        }

        var parser = StrictJSONPreflightParser(
            bytes: Array(data),
            maximumNestingDepth: maximumNestingDepth,
            maximumNodes: maximumNodes,
            maximumStringUTF8Bytes: maximumStringUTF8Bytes,
            canonicalUnsignedIntegerMembers: Set(canonicalUnsignedIntegerMembers.map { Data($0.utf8) })
        )
        try parser.parseDocument()
    }
}

private struct StrictJSONPreflightParser {
    private let bytes: [UInt8]
    private let maximumNestingDepth: Int
    private let maximumNodes: Int
    private let maximumStringUTF8Bytes: Int?
    private let canonicalUnsignedIntegerMembers: Set<Data>
    private var position = 0
    private var nodeCount = 0

    init(
        bytes: [UInt8],
        maximumNestingDepth: Int,
        maximumNodes: Int,
        maximumStringUTF8Bytes: Int?,
        canonicalUnsignedIntegerMembers: Set<Data>
    ) {
        self.bytes = bytes
        self.maximumNestingDepth = maximumNestingDepth
        self.maximumNodes = maximumNodes
        self.maximumStringUTF8Bytes = maximumStringUTF8Bytes
        self.canonicalUnsignedIntegerMembers = canonicalUnsignedIntegerMembers
    }

    mutating func parseDocument() throws {
        skipWhitespace()
        try parseValue(containerDepth: 0)
        skipWhitespace()
        guard position == bytes.count else { throw StrictJSONPreflightError.invalidJSON }
    }

    private mutating func parseValue(containerDepth: Int, requiresCanonicalUnsignedInteger: Bool = false) throws {
        nodeCount += 1
        guard nodeCount <= maximumNodes else {
            throw StrictJSONPreflightError.limitExceeded
        }
        guard let byte = currentByte else { throw StrictJSONPreflightError.invalidJSON }
        if requiresCanonicalUnsignedInteger {
            try parseNumber(requiresCanonicalUnsignedInteger: true)
            return
        }

        switch byte {
        case 0x7B: try parseObject(parentDepth: containerDepth)
        case 0x5B: try parseArray(parentDepth: containerDepth)
        case 0x22: _ = try parseString(collect: false)
        case 0x74: try consumeLiteral([0x74, 0x72, 0x75, 0x65])
        case 0x66: try consumeLiteral([0x66, 0x61, 0x6C, 0x73, 0x65])
        case 0x6E: try consumeLiteral([0x6E, 0x75, 0x6C, 0x6C])
        case 0x2D, 0x30...0x39: try parseNumber()
        default: throw StrictJSONPreflightError.invalidJSON
        }
    }

    private mutating func parseObject(parentDepth: Int) throws {
        let depth = parentDepth + 1
        guard depth <= maximumNestingDepth else {
            throw StrictJSONPreflightError.limitExceeded
        }
        position += 1
        skipWhitespace()
        if consume(0x7D) { return }

        var memberNames = Set<Data>()
        while true {
            guard currentByte == 0x22 else { throw StrictJSONPreflightError.invalidJSON }
            let memberName = try parseString(collect: true)
            guard memberNames.insert(memberName).inserted else {
                throw StrictJSONPreflightError.duplicateKey
            }
            skipWhitespace()
            guard consume(0x3A) else { throw StrictJSONPreflightError.invalidJSON }
            skipWhitespace()
            try parseValue(
                containerDepth: depth,
                requiresCanonicalUnsignedInteger: canonicalUnsignedIntegerMembers.contains(memberName)
            )
            skipWhitespace()
            if consume(0x7D) { return }
            guard consume(0x2C) else { throw StrictJSONPreflightError.invalidJSON }
            skipWhitespace()
        }
    }

    private mutating func parseArray(parentDepth: Int) throws {
        let depth = parentDepth + 1
        guard depth <= maximumNestingDepth else {
            throw StrictJSONPreflightError.limitExceeded
        }
        position += 1
        skipWhitespace()
        if consume(0x5D) { return }

        while true {
            try parseValue(containerDepth: depth)
            skipWhitespace()
            if consume(0x5D) { return }
            guard consume(0x2C) else { throw StrictJSONPreflightError.invalidJSON }
            skipWhitespace()
        }
    }

    private mutating func parseString(collect: Bool) throws -> Data {
        guard consume(0x22) else { throw StrictJSONPreflightError.invalidJSON }
        var result: [UInt8] = []
        var decodedByteCount = 0

        while let byte = currentByte {
            position += 1
            switch byte {
            case 0x22:
                return collect ? Data(result) : Data()
            case 0x00...0x1F:
                throw StrictJSONPreflightError.invalidJSON
            case 0x5C:
                decodedByteCount += try appendEscape(to: &result, collect: collect)
            default:
                decodedByteCount += 1
                if collect { result.append(byte) }
            }
            if let maximumStringUTF8Bytes, decodedByteCount > maximumStringUTF8Bytes {
                throw StrictJSONPreflightError.limitExceeded
            }
        }
        throw StrictJSONPreflightError.invalidJSON
    }

    private mutating func appendEscape(
        to result: inout [UInt8],
        collect: Bool
    ) throws -> Int {
        guard let escaped = currentByte else { throw StrictJSONPreflightError.invalidJSON }
        position += 1
        let unescaped: UInt8
        switch escaped {
        case 0x22, 0x2F, 0x5C: unescaped = escaped
        case 0x62: unescaped = 0x08
        case 0x66: unescaped = 0x0C
        case 0x6E: unescaped = 0x0A
        case 0x72: unescaped = 0x0D
        case 0x74: unescaped = 0x09
        case 0x75:
            return try appendUnicodeEscape(to: &result, collect: collect)
        default:
            throw StrictJSONPreflightError.invalidJSON
        }
        if collect { result.append(unescaped) }
        return 1
    }

    private mutating func appendUnicodeEscape(
        to result: inout [UInt8],
        collect: Bool
    ) throws -> Int {
        let first = try parseHexQuad()
        let scalarValue: UInt32?
        if (0xD800...0xDBFF).contains(first) {
            let savedPosition = position
            if consume(0x5C), consume(0x75) {
                let second = try parseHexQuad()
                if (0xDC00...0xDFFF).contains(second) {
                    scalarValue = 0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00)
                } else {
                    position = savedPosition
                    scalarValue = nil
                }
            } else {
                position = savedPosition
                scalarValue = nil
            }
        } else if (0xDC00...0xDFFF).contains(first) {
            scalarValue = nil
        } else {
            scalarValue = first
        }

        if let scalarValue, let scalar = UnicodeScalar(scalarValue) {
            if collect { result.append(contentsOf: scalar.utf8) }
            return scalar.utf8.count
        } else {
            // Raw UTF-8 cannot contain 0xFF, so this marker preserves an unpaired
            // UTF-16 code unit for duplicate-name comparison without collision.
            if collect {
                result.append(0xFF)
                result.append(UInt8((first >> 8) & 0xFF))
                result.append(UInt8(first & 0xFF))
            }
            return 3
        }
    }

    private mutating func parseHexQuad() throws -> UInt32 {
        var value: UInt32 = 0
        for _ in 0..<4 {
            guard let byte = currentByte, let digit = hexValue(byte) else {
                throw StrictJSONPreflightError.invalidJSON
            }
            position += 1
            value = (value << 4) | digit
        }
        return value
    }

    private func hexValue(_ byte: UInt8) -> UInt32? {
        switch byte {
        case 0x30...0x39: UInt32(byte - 0x30)
        case 0x41...0x46: UInt32(byte - 0x41 + 10)
        case 0x61...0x66: UInt32(byte - 0x61 + 10)
        default: nil
        }
    }

    private mutating func parseNumber(requiresCanonicalUnsignedInteger: Bool = false) throws {
        let start = position
        if !requiresCanonicalUnsignedInteger { _ = consume(0x2D) }

        if consume(0x30) {
            if let byte = currentByte, (0x30...0x39).contains(byte) {
                throw StrictJSONPreflightError.invalidJSON
            }
        } else {
            guard let byte = currentByte, (0x31...0x39).contains(byte) else {
                throw StrictJSONPreflightError.invalidJSON
            }
            position += 1
            while let byte = currentByte, (0x30...0x39).contains(byte) { position += 1 }
        }

        if requiresCanonicalUnsignedInteger {
            // UInt64.max has 20 digits; avoid allocating a string for longer tokens.
            guard position - start <= 20,
                let digits = String(bytes: bytes[start..<position], encoding: .ascii),
                UInt64(digits) != nil
            else {
                throw StrictJSONPreflightError.invalidJSON
            }
            // The enclosing object requires a delimiter, so a fraction or exponent is rejected.
            return
        }

        if consume(0x2E) {
            guard let byte = currentByte, (0x30...0x39).contains(byte) else {
                throw StrictJSONPreflightError.invalidJSON
            }
            while let byte = currentByte, (0x30...0x39).contains(byte) { position += 1 }
        }

        if currentByte == 0x65 || currentByte == 0x45 {
            position += 1
            if currentByte == 0x2B || currentByte == 0x2D { position += 1 }
            guard let byte = currentByte, (0x30...0x39).contains(byte) else {
                throw StrictJSONPreflightError.invalidJSON
            }
            while let byte = currentByte, (0x30...0x39).contains(byte) { position += 1 }
        }
    }

    private mutating func consumeLiteral(_ literal: [UInt8]) throws {
        guard position + literal.count <= bytes.count,
            bytes[position..<(position + literal.count)].elementsEqual(literal)
        else {
            throw StrictJSONPreflightError.invalidJSON
        }
        position += literal.count
    }

    private mutating func skipWhitespace() {
        while let byte = currentByte,
            byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
        {
            position += 1
        }
    }

    private mutating func consume(_ byte: UInt8) -> Bool {
        guard currentByte == byte else { return false }
        position += 1
        return true
    }

    private var currentByte: UInt8? {
        position < bytes.count ? bytes[position] : nil
    }
}
