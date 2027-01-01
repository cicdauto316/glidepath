import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A GitHub release returned by the latest-release endpoint.
public struct UpdateRelease: Equatable, Sendable {
    /// Display version with a leading "v"/"V" stripped (e.g. "0.1.0").
    public let version: String
    /// Raw tag name from GitHub (e.g. "v0.1.0").
    public let tagName: String
    public let releaseName: String?
    public let releaseURL: URL
    public let publishedAt: String?
    /// First `.dmg` asset's browser download URL, when the release ships one.
    public let downloadURL: URL?

    public init(
        version: String,
        tagName: String,
        releaseName: String?,
        releaseURL: URL,
        publishedAt: String?,
        downloadURL: URL?
    ) {
        self.version = version
        self.tagName = tagName
        self.releaseName = releaseName
        self.releaseURL = releaseURL
        self.publishedAt = publishedAt
        self.downloadURL = downloadURL
    }
}

/// Outcome of comparing the running app version against the latest GitHub release.
public enum UpdateStatus: Equatable, Sendable {
    case upToDate(current: String, latest: String)
    case updateAvailable(current: String, latest: String, releaseURL: URL, downloadURL: URL?)
}

public enum UpdateCheckerError: Error, LocalizedError, Equatable, Sendable {
    case noPublishedReleases
    case rateLimited
    case invalidResponse(String)

    public var errorDescription: String? {
        switch self {
        case .noPublishedReleases:
            return "No published releases were found on GitHub."
        case .rateLimited:
            return "GitHub is rate limiting requests. Try again later."
        case .invalidResponse(let detail):
            return "GitHub returned an unexpected release response: \(detail)"
        }
    }
}

/// Checks GitHub Releases for the app repository. Read-only: no downloading or installing.
public struct UpdateChecker: Sendable {
    private let http: HTTPClient
    private let repository: String

    public init(http: HTTPClient = URLSessionHTTPClient(), repository: String = "cicdauto316/glidepath") {
        self.http = http
        self.repository = repository
    }

    public func checkForUpdates(currentVersion: String) async throws -> (status: UpdateStatus, release: UpdateRelease) {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else {
            throw UpdateCheckerError.invalidResponse("Invalid repository identifier “\(repository)”.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Glidepath", forHTTPHeaderField: "User-Agent")
        let response = try await http.send(request)
        guard response.isSuccess else {
            switch response.statusCode {
            case 404:
                throw UpdateCheckerError.noPublishedReleases
            case 403 where response.bodyText.localizedCaseInsensitiveContains("rate limit"), 429:
                throw UpdateCheckerError.rateLimited
            default:
                throw HTTPError.status(code: response.statusCode, body: response.bodyText)
            }
        }
        let release = try Self.parseRelease(data: response.body)
        guard Self.versionComponents(release.version) != nil, Self.versionComponents(currentVersion) != nil else {
            throw UpdateCheckerError.invalidResponse("Could not compare release tag ‘\(release.tagName)’ with installed version ‘\(currentVersion)’.")
        }
        let status: UpdateStatus
        if Self.isNewer(release.version, than: currentVersion) {
            status = .updateAvailable(
                current: currentVersion,
                latest: release.version,
                releaseURL: release.releaseURL,
                downloadURL: release.downloadURL
            )
        } else {
            status = .upToDate(current: currentVersion, latest: release.version)
        }
        return (status, release)
    }

    /// Strips a leading "v"/"V" and whitespace from a tag name for display (e.g. "v0.1.0" -> "0.1.0").
    public static func displayVersion(from tagName: String) -> String {
        var text = tagName.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        return text
    }

    /// Returns true when `candidate` is numerically greater than `current`, comparing dot-separated
    /// components padded with zeros. Leading digits of each component are used so suffixes such as
    /// "-beta" are ignored. Unparseable versions never claim an update.
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard let candidateParts = versionComponents(candidate),
              let currentParts = versionComponents(current) else {
            return false
        }
        let count = max(candidateParts.count, currentParts.count)
        for index in 0..<count {
            let lhs = index < candidateParts.count ? candidateParts[index] : 0
            let rhs = index < currentParts.count ? currentParts[index] : 0
            if lhs != rhs { return lhs > rhs }
        }
        return false
    }

    private static func versionComponents(_ raw: String) -> [Int]? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        guard !text.isEmpty else { return nil }
        var components: [Int] = []
        for part in text.split(separator: ".", omittingEmptySubsequences: false) {
            let digits = part.prefix { character in
                character.isASCII && character.isNumber
            }
            guard !digits.isEmpty, let value = Int(digits) else { return nil }
            components.append(value)
        }
        return components
    }

    static func parseRelease(data: Data) throws -> UpdateRelease {
        let root: JSONValue
        do {
            root = try JSONDecoder().decode(JSONValue.self, from: data)
        } catch {
            throw UpdateCheckerError.invalidResponse("Unreadable JSON.")
        }
        guard let tagName = root["tag_name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !tagName.isEmpty else {
            throw UpdateCheckerError.invalidResponse("Missing tag_name.")
        }
        let version = displayVersion(from: tagName)
        guard !version.isEmpty else {
            throw UpdateCheckerError.invalidResponse("Missing version in tag_name.")
        }
        guard let htmlString = root["html_url"]?.stringValue,
              let releaseURL = URL(string: htmlString) else {
            throw UpdateCheckerError.invalidResponse("Missing release page URL.")
        }
        var downloadURL: URL?
        if let assets = root["assets"]?.arrayValue {
            for asset in assets {
                guard let name = asset["name"]?.stringValue, name.lowercased().hasSuffix(".dmg") else { continue }
                if let urlString = asset["browser_download_url"]?.stringValue,
                   let url = URL(string: urlString) {
                    downloadURL = url
                    break
                }
            }
        }
        return UpdateRelease(
            version: version,
            tagName: tagName,
            releaseName: root["name"]?.stringValue,
            releaseURL: releaseURL,
            publishedAt: root["published_at"]?.stringValue,
            downloadURL: downloadURL
        )
    }
}
