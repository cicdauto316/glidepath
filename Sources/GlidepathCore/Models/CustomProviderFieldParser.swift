import Foundation

public enum CustomProviderFieldError: Error, LocalizedError, Equatable, Sendable {
    case invalidHeader(lineNumber: Int, line: String)
    case invalidJSON
    case jsonNotObject

    public var errorDescription: String? {
        switch self {
        case .invalidHeader(let lineNumber, let line):
            return "Headers line \(lineNumber) must look like “Name: value” (got “\(line.prefix(60))”)."
        case .invalidJSON:
            return "Extra JSON body fields aren't valid JSON."
        case .jsonNotObject:
            return "Extra JSON body fields must be a JSON object, for example {\"key\": \"value\"}."
        }
    }
}

/// Parses the two free-text fields on custom provider configuration:
/// `Name: value` header lines and an optional JSON object merged into chat request bodies.
public enum CustomProviderFieldParser {
    public static func parseHeaders(_ text: String) throws -> [String: String] {
        var result: [String: String] = [:]
        for (index, rawLine) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard let colon = line.firstIndex(of: ":") else {
                throw CustomProviderFieldError.invalidHeader(lineNumber: index + 1, line: line)
            }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else {
                throw CustomProviderFieldError.invalidHeader(lineNumber: index + 1, line: line)
            }
            result[name] = value
        }
        return result
    }

    public static func parseExtraBody(_ text: String) throws -> [String: JSONValue] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [:] }
        let value: JSONValue
        do {
            value = try JSONValue.parse(trimmed)
        } catch {
            throw CustomProviderFieldError.invalidJSON
        }
        guard let object = value.objectValue else {
            throw CustomProviderFieldError.jsonNotObject
        }
        return object
    }
}
