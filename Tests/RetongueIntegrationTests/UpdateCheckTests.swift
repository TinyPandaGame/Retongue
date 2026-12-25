import Foundation
import XCTest
@testable import RetongueIME

final class UpdateCheckTests: XCTestCase {
    private func sample(_ tag: String, draft: Bool = false, preview: Bool = false,
                        asset: String? = nil, state: String = "uploaded") -> String {
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let name = asset ?? "Retongue-\(version)-macOS-universal.dmg"
        return """
        {"tag_name":"\(tag)","draft":\(draft),"prerelease":\(preview),
         "html_url":"https://example.invalid","assets":[{"name":"\(name)","state":"\(state)","browser_download_url":"https://example.invalid"}]}
        """
    }

    private func data(_ samples: String...) -> Data {
        Data(("[" + samples.joined(separator: ",") + "]").utf8)
    }

    func testUsesNewestPackagedVersionIncludingPreReleases() throws {
        let input = data(sample("v0.0.9"), sample("v0.1.1", draft: true), sample("v0.0.10", preview: true),
                         sample("0.0.11", asset: "other.dmg"), sample("v0.0.12", state: "starter"))
        let release = try UpdateCheck.latest(data: input, status: 200)
        XCTAssertTrue(release.isNewer(than: "0.0.2"))
        XCTAssertFalse(release.isNewer(than: "0.0.10"))
        XCTAssertFalse(release.isNewer(than: "1.0.0"))
        XCTAssertTrue(release.prerelease)
        XCTAssertEqual(release.downloadURL.absoluteString,
                       "https://github.com/TinyPandaGame/Retongue/releases/download/v0.0.10/Retongue-0.0.10-macOS-universal.dmg")
        XCTAssertEqual(release.pageURL.absoluteString, "https://github.com/TinyPandaGame/Retongue/releases/tag/v0.0.10")
    }

    func testRejectsIncompleteOrInvalidReleasesAndHandlesRateLimit() {
        let invalid = data(sample("main"), sample("v-1.0.2"), sample("v0.0.2/.."), sample("v1.0.0-beta"),
                           sample("v1.2"), sample("v01.0.2"), sample("1.0.0", asset: "Retongue-1.0.0-macOS-universal-unsigned.dmg"))
        XCTAssertThrowsError(try UpdateCheck.latest(data: invalid, status: 200))
        XCTAssertThrowsError(try UpdateCheck.latest(data: data(), status: 200))
        XCTAssertThrowsError(try UpdateCheck.latest(data: Data(), status: 200))
        for status in [403, 429, 503] {
            XCTAssertThrowsError(try UpdateCheck.latest(data: data(sample("v1.2.3")), status: status))
        }
    }

    func testPublicEndpointWithNoUserData() async throws {
        guard let path = ProcessInfo.processInfo.environment["RETONGUE_RELEASE_FIXTURE"] else {
            throw XCTSkip("Set RETONGUE_RELEASE_FIXTURE to compare against the public GitHub API")
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let release = try UpdateCheck.latest(data: data, status: 200)
        let live = try await UpdateCheck.fetch()
        XCTAssertEqual(release.downloadURL, live.downloadURL)
    }
}
