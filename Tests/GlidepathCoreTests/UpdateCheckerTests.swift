import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import GlidepathCore

final class UpdateCheckerTests: XCTestCase {
    private static let releaseJSON = #"""
    {
      "tag_name": "v0.2.0",
      "name": "Glidepath 0.2.0",
      "html_url": "https://github.com/cicdauto316/glidepath/releases/tag/v0.2.0",
      "published_at": "2026-01-15T10:00:00Z",
      "body": "Release notes",
      "assets": [
        {
          "name": "Glidepath-0.2.0.zip",
          "browser_download_url": "https://github.com/cicdauto316/glidepath/releases/download/v0.2.0/Glidepath-0.2.0.zip"
        },
        {
          "name": "Glidepath-0.2.0.dmg",
          "browser_download_url": "https://github.com/cicdauto316/glidepath/releases/download/v0.2.0/Glidepath-0.2.0.dmg"
        }
      ]
    }
    """#

    func testCheckBuildsGitHubRequest() async throws {
        let http = MockHTTPClient(send: { _ in
            HTTPResponse(statusCode: 200, body: Data(Self.releaseJSON.utf8))
        })
        let checker = UpdateChecker(http: http)
        _ = try await checker.checkForUpdates(currentVersion: "0.1.0")

        let request = try XCTUnwrap(http.requests.last)
        XCTAssertEqual(request.url?.absoluteString, "https://api.github.com/repos/cicdauto316/glidepath/releases/latest")
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "Glidepath")
    }

    func testParsesReleaseFieldsAndDMGAsset() async throws {
        let http = MockHTTPClient(send: { _ in
            HTTPResponse(statusCode: 200, body: Data(Self.releaseJSON.utf8))
        })
        let checker = UpdateChecker(http: http)
        let (_, release) = try await checker.checkForUpdates(currentVersion: "0.1.0")

        XCTAssertEqual(release.version, "0.2.0")
        XCTAssertEqual(release.tagName, "v0.2.0")
        XCTAssertEqual(release.releaseName, "Glidepath 0.2.0")
        XCTAssertEqual(release.releaseURL.absoluteString, "https://github.com/cicdauto316/glidepath/releases/tag/v0.2.0")
        XCTAssertEqual(release.publishedAt, "2026-01-15T10:00:00Z")
        XCTAssertEqual(release.downloadURL?.absoluteString, "https://github.com/cicdauto316/glidepath/releases/download/v0.2.0/Glidepath-0.2.0.dmg")
    }

    func testReleaseWithoutAssetsHasNilDownloadURL() async throws {
        let json = #"""
        {
          "tag_name": "v0.2.0",
          "html_url": "https://github.com/cicdauto316/glidepath/releases/tag/v0.2.0",
          "assets": []
        }
        """#
        let http = MockHTTPClient(send: { _ in
            HTTPResponse(statusCode: 200, body: Data(json.utf8))
        })
        let checker = UpdateChecker(http: http)
        let (_, release) = try await checker.checkForUpdates(currentVersion: "0.1.0")

        XCTAssertNil(release.downloadURL)
        XCTAssertNil(release.releaseName)
        XCTAssertNil(release.publishedAt)
    }

    func testEqualVersionsReportUpToDate() async throws {
        let json = #"""
        {
          "tag_name": "v0.1.0",
          "html_url": "https://github.com/cicdauto316/glidepath/releases/tag/v0.1.0",
          "assets": []
        }
        """#
        let http = MockHTTPClient(send: { _ in
            HTTPResponse(statusCode: 200, body: Data(json.utf8))
        })
        let checker = UpdateChecker(http: http)
        let (status, release) = try await checker.checkForUpdates(currentVersion: "0.1.0")

        XCTAssertEqual(status, .upToDate(current: "0.1.0", latest: "0.1.0"))
        XCTAssertEqual(release.version, "0.1.0")
    }

    func testOlderReleaseReportsUpToDate() async throws {
        let json = #"""
        {
          "tag_name": "v0.0.9",
          "html_url": "https://github.com/cicdauto316/glidepath/releases/tag/v0.0.9",
          "assets": []
        }
        """#
        let http = MockHTTPClient(send: { _ in
            HTTPResponse(statusCode: 200, body: Data(json.utf8))
        })
        let checker = UpdateChecker(http: http)
        let (status, _) = try await checker.checkForUpdates(currentVersion: "0.1.0")

        XCTAssertEqual(status, .upToDate(current: "0.1.0", latest: "0.0.9"))
    }

    func testNewerReleaseReportsUpdateAvailable() async throws {
        let http = MockHTTPClient(send: { _ in
            HTTPResponse(statusCode: 200, body: Data(Self.releaseJSON.utf8))
        })
        let checker = UpdateChecker(http: http)
        let (status, _) = try await checker.checkForUpdates(currentVersion: "0.1.0")

        XCTAssertEqual(status, .updateAvailable(
            current: "0.1.0",
            latest: "0.2.0",
            releaseURL: URL(string: "https://github.com/cicdauto316/glidepath/releases/tag/v0.2.0")!,
            downloadURL: URL(string: "https://github.com/cicdauto316/glidepath/releases/download/v0.2.0/Glidepath-0.2.0.dmg")!
        ))
    }

    // MARK: - Version comparison

    func testVersionComparisonEdgeCases() {
        XCTAssertTrue(UpdateChecker.isNewer("1.0.0", than: "0.10.0"))
        XCTAssertFalse(UpdateChecker.isNewer("0.10.0", than: "1.0.0"))
        XCTAssertFalse(UpdateChecker.isNewer("0.2", than: "0.2.0"))
        XCTAssertFalse(UpdateChecker.isNewer("0.2.0", than: "0.2"))
        XCTAssertTrue(UpdateChecker.isNewer("v0.2.0-beta", than: "0.1.0"))
        XCTAssertTrue(UpdateChecker.isNewer("0.2.1", than: "0.2.0"))
        XCTAssertFalse(UpdateChecker.isNewer("0.2.0", than: "0.2.0-beta"))
        XCTAssertTrue(UpdateChecker.isNewer("1.0", than: "0.9.9"))
        XCTAssertFalse(UpdateChecker.isNewer("0.1.0", than: "0.1.0"))
        XCTAssertFalse(UpdateChecker.isNewer("", than: "0.1.0"))
        XCTAssertFalse(UpdateChecker.isNewer("0.1.0", than: ""))
        XCTAssertFalse(UpdateChecker.isNewer("not-a-version", than: "0.1.0"))
        XCTAssertFalse(UpdateChecker.isNewer("0.2.0", than: "garbage"))
        XCTAssertFalse(UpdateChecker.isNewer("v", than: "0.1.0"))
    }

    // MARK: - Errors

    func testUnversionedReleaseCannotReportUpToDate() async {
        let json = Self.releaseJSON.replacingOccurrences(of: "v0.2.0", with: "stable")
        let checker = UpdateChecker(http: MockHTTPClient(send: { _ in
            HTTPResponse(statusCode: 200, body: Data(json.utf8))
        }))
        do {
            _ = try await checker.checkForUpdates(currentVersion: "0.1.0")
            XCTFail("Expected a version comparison error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Could not compare"))
        }
    }

    func testNotFoundProducesNoPublishedReleasesError() async {
        let http = MockHTTPClient(send: { _ in
            HTTPResponse(statusCode: 404, body: Data(#"{"message":"Not Found"}"#.utf8))
        })
        let checker = UpdateChecker(http: http)
        do {
            _ = try await checker.checkForUpdates(currentVersion: "0.1.0")
            XCTFail("Expected noPublishedReleases")
        } catch let error as UpdateCheckerError {
            XCTAssertEqual(error, .noPublishedReleases)
            XCTAssertEqual(error.errorDescription, "No published releases were found on GitHub.")
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testForbiddenRateLimitProducesRateLimitedError() async {
        let http = MockHTTPClient(send: { _ in
            HTTPResponse(statusCode: 403, body: Data(#"{"message":"API rate limit exceeded"}"#.utf8))
        })
        let checker = UpdateChecker(http: http)
        do {
            _ = try await checker.checkForUpdates(currentVersion: "0.1.0")
            XCTFail("Expected rateLimited")
        } catch let error as UpdateCheckerError {
            XCTAssertEqual(error, .rateLimited)
            XCTAssertTrue(error.errorDescription?.contains("rate limiting") == true)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testServerErrorPropagatesHTTPError() async {
        let http = MockHTTPClient(send: { _ in
            HTTPResponse(statusCode: 500, body: Data("oops".utf8))
        })
        let checker = UpdateChecker(http: http)
        do {
            _ = try await checker.checkForUpdates(currentVersion: "0.1.0")
            XCTFail("Expected HTTPError.status")
        } catch let error as HTTPError {
            XCTAssertEqual(error.statusCode, 500)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testTransportFailurePropagates() async {
        let http = MockHTTPClient(send: { _ in
            throw HTTPError.transport("offline")
        })
        let checker = UpdateChecker(http: http)
        do {
            _ = try await checker.checkForUpdates(currentVersion: "0.1.0")
            XCTFail("Expected transport error")
        } catch let error as HTTPError {
            if case .transport(let detail) = error {
                XCTAssertEqual(detail, "offline")
            } else {
                XCTFail("Unexpected error: \(error)")
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testMalformedReleaseJSONProducesInvalidResponse() async {
        let http = MockHTTPClient(send: { _ in
            HTTPResponse(statusCode: 200, body: Data("not json".utf8))
        })
        let checker = UpdateChecker(http: http)
        do {
            _ = try await checker.checkForUpdates(currentVersion: "0.1.0")
            XCTFail("Expected invalidResponse")
        } catch let error as UpdateCheckerError {
            if case .invalidResponse = error {} else { XCTFail("Unexpected error: \(error)") }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}
