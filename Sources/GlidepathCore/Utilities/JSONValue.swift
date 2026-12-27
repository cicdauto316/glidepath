import Foundation

/// A flexible JSON value used for provider-specific payloads, tool arguments and settings.
public enum JSONValue: Sendable, Equatable, Hashable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])
}

extension JSONValue: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value):
            if value.rounded() == value, abs(value) < 9_007_199_254_740_992 {
                try container.encode(Int(value))
            } else {
                try container.encode(value)
            }
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
    ExpressibleByFloatLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByNilLiteral
{
    public init(stringLiteral value: String) { self = .string(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(floatLiteral value: Double) { self = .number(value) }
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        var result: [String: JSONValue] = [:]
        for (key, value) in elements { result[key] = value }
        self = .object(result)
    }
    public init(nilLiteral: ()) { self = .null }
}

public extension JSONValue {
    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var numberValue: Double? {
        if case .number(let value) = self { return value }
        return nil
    }

    var intValue: Int? {
        if case .number(let value) = self { return Int(value) }
        if case .string(let value) = self { return Int(value) }
        return nil
    }

    var doubleValue: Double? {
        if case .number(let value) = self { return value }
        if case .string(let value) = self { return Double(value) }
        return nil
    }

    var arrayValue: [JSONValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    var objectValue: [String: JSONValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    subscript(key: String) -> JSONValue? {
        get { objectValue?[key] }
        set {
            guard case .object(var dict) = self else { return }
            dict[key] = newValue
            self = .object(dict)
        }
    }

    subscript(index: Int) -> JSONValue? {
        guard case .array(let values) = self, values.indices.contains(index) else { return nil }
        return values[index]
    }

    /// Decodes this JSON value into any Decodable type.
    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        let data = try JSONEncoder().encode(self)
        return try JSONDecoder().decode(type, from: data)
    }

    /// Compact JSON string representation with sorted keys.
    func jsonString(pretty: Bool = false) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(self), let string = String(data: data, encoding: .utf8) else {
            return "null"
        }
        return string
    }

    /// Parses a JSON string into a JSONValue.
    static func parse(_ string: String) throws -> JSONValue {
        guard let data = string.data(using: .utf8) else {
            throw JSONValueError.invalidUTF8
        }
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }

    /// Returns a copy with object entries merged at the top level.
    func merging(_ extra: [String: JSONValue]) -> JSONValue {
        guard case .object(var dict) = self else { return .object(extra) }
        for (key, value) in extra { dict[key] = value }
        return .object(dict)
    }

    /// Compact UTF-8 JSON bytes for provider request bodies. Writes directly into a byte buffer instead of
    /// going through JSONEncoder's boxed containers, which is several times faster on multi-megabyte vision
    /// payloads. Object key order is unspecified, just like JSONEncoder without `.sortedKeys`.
    public func encodedJSONData() throws -> Data {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(4096)
        try JSONValue.writeJSON(self, into: &bytes)
        return Data(bytes)
    }

    private static func writeJSON(_ value: JSONValue, into out: inout [UInt8]) throws {
        switch value {
        case .null:
            out.append(contentsOf: [0x6E, 0x75, 0x6C, 0x6C])
        case .bool(let flag):
            if flag {
                out.append(contentsOf: [0x74, 0x72, 0x75, 0x65])
            } else {
                out.append(contentsOf: [0x66, 0x61, 0x6C, 0x73, 0x65])
            }
        case .number(let number):
            guard number.isFinite else { throw JSONValueError.invalidNumber(number) }
            if number.rounded() == number, abs(number) < 9_007_199_254_740_992 {
                var integer = Int(number)
                if integer == 0 {
                    out.append(0x30)
                    return
                }
                if integer < 0 {
                    out.append(0x2D)
                    integer = -integer
                }
                var digits: [UInt8] = []
                digits.reserveCapacity(20)
                while integer > 0 {
                    digits.append(UInt8(48 + integer % 10))
                    integer /= 10
                }
                for digit in digits.reversed() { out.append(digit) }
            } else {
                out.append(contentsOf: String(number).utf8)
            }
        case .string(let string):
            writeJSONString(string, into: &out)
        case .array(let items):
            out.append(0x5B)
            var first = true
            for item in items {
                if !first { out.append(0x2C) }
                first = false
                try writeJSON(item, into: &out)
            }
            out.append(0x5D)
        case .object(let object):
            out.append(0x7B)
            var first = true
            for (key, item) in object {
                if !first { out.append(0x2C) }
                first = false
                writeJSONString(key, into: &out)
                out.append(0x3A)
                try writeJSON(item, into: &out)
            }
            out.append(0x7D)
        }
    }

    private static func writeJSONString(_ string: String, into out: inout [UInt8]) {
        out.append(0x22)
        let handled = string.utf8.withContiguousStorageIfAvailable { buffer -> Bool in
            appendJSONEscaped(buffer, into: &out)
            return true
        }
        if handled == nil {
            // Non-contiguous UTF-8 (rare): scalar-by-scalar fallback.
            for scalar in string.unicodeScalars {
                if scalar.value < 0x20 || scalar.value == 0x22 || scalar.value == 0x5C {
                    appendJSONEscape(scalar.value, into: &out)
                } else {
                    out.append(contentsOf: String(scalar).utf8)
                }
            }
        }
        out.append(0x22)
    }

    private static func appendJSONEscaped(_ buffer: UnsafeBufferPointer<UInt8>, into out: inout [UInt8]) {
        var runStart = buffer.startIndex
        var index = buffer.startIndex
        let end = buffer.endIndex
        while index < end {
            let byte = buffer[index]
            if byte == 0x22 || byte == 0x5C || byte < 0x20 {
                if index > runStart {
                    out.append(contentsOf: UnsafeBufferPointer(rebasing: buffer[runStart..<index]))
                }
                appendJSONEscape(UInt32(byte), into: &out)
                runStart = index + 1
            }
            index += 1
        }
        if runStart < end {
            out.append(contentsOf: UnsafeBufferPointer(rebasing: buffer[runStart..<end]))
        }
    }

    private static func appendJSONEscape(_ code: UInt32, into out: inout [UInt8]) {
        switch code {
        case 0x22: out.append(contentsOf: [0x5C, 0x22])
        case 0x5C: out.append(contentsOf: [0x5C, 0x5C])
        case 0x0A: out.append(contentsOf: [0x5C, 0x6E])
        case 0x0D: out.append(contentsOf: [0x5C, 0x72])
        case 0x09: out.append(contentsOf: [0x5C, 0x74])
        case 0x08: out.append(contentsOf: [0x5C, 0x62])
        case 0x0C: out.append(contentsOf: [0x5C, 0x66])
        default:
            let hex: [UInt8] = [
                0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37,
                0x38, 0x39, 0x61, 0x62, 0x63, 0x64, 0x65, 0x66,
            ]
            out.append(contentsOf: [0x5C, 0x75, 0x30, 0x30, hex[Int((code >> 4) & 0xF)], hex[Int(code & 0xF)]])
        }
    }
}

public enum JSONValueError: Error, LocalizedError {
    case invalidUTF8
    case invalidNumber(Double)

    public var errorDescription: String? {
        switch self {
        case .invalidUTF8: return "Invalid UTF-8 data"
        case .invalidNumber(let value): return "\(value) is not a valid JSON number."
        }
    }
}

/// Minimal JSON schema builders used by tool definitions and custom provider probes.
public enum JSONSchema {
    public static func object(
        properties: [String: JSONValue] = [:],
        required: [String] = [],
        additionalProperties: Bool = false,
        description: String? = nil
    ) -> JSONValue {
        var schema: [String: JSONValue] = [
            "type": "object",
            "properties": .object(properties),
            "additionalProperties": .bool(additionalProperties),
        ]
        if !required.isEmpty { schema["required"] = .array(required.map { .string($0) }) }
        if let description { schema["description"] = .string(description) }
        return .object(schema)
    }

    public static func string(description: String? = nil, enumValues: [String]? = nil) -> JSONValue {
        var schema: [String: JSONValue] = ["type": "string"]
        if let description { schema["description"] = .string(description) }
        if let enumValues { schema["enum"] = .array(enumValues.map { .string($0) }) }
        return .object(schema)
    }

    public static func integer(description: String? = nil, minimum: Int? = nil, maximum: Int? = nil) -> JSONValue {
        var schema: [String: JSONValue] = ["type": "integer"]
        if let description { schema["description"] = .string(description) }
        if let minimum { schema["minimum"] = .number(Double(minimum)) }
        if let maximum { schema["maximum"] = .number(Double(maximum)) }
        return .object(schema)
    }

    public static func number(description: String? = nil) -> JSONValue {
        var schema: [String: JSONValue] = ["type": "number"]
        if let description { schema["description"] = .string(description) }
        return .object(schema)
    }

    public static func boolean(description: String? = nil, default defaultValue: Bool? = nil) -> JSONValue {
        var schema: [String: JSONValue] = ["type": "boolean"]
        if let description { schema["description"] = .string(description) }
        if let defaultValue { schema["default"] = .bool(defaultValue) }
        return .object(schema)
    }

    public static func array(items: JSONValue, description: String? = nil) -> JSONValue {
        var schema: [String: JSONValue] = ["type": "array", "items": items]
        if let description { schema["description"] = .string(description) }
        return .object(schema)
    }

    public static func stringArray(description: String? = nil, enumValues: [String]? = nil) -> JSONValue {
        array(items: string(enumValues: enumValues), description: description)
    }
}
