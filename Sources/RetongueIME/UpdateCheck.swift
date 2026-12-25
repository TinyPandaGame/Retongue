import Foundation

/// This client is independent of translation, user settings and the Keychain.
enum UpdateCheck {
    static let releases = URL(string: "https://github.com/TinyPandaGame/Retongue/releases")!
    enum Failure: Error { case unavailable, limited, noInstaller }

    struct Release {
        let version: String
        let prerelease: Bool
        let pageURL: URL
        let downloadURL: URL
        fileprivate let components: [Int]

        func isNewer(than installed: String) -> Bool {
            guard let local = UpdateCheck.parse(installed) else { return false }
            return local.lexicographicallyPrecedes(components)
        }
    }

    private struct Entry: Decodable {
        struct Asset: Decodable {
            let name: String
            let state: String
        }
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    static func parse(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var result = [Int]()
        for part in parts {
            guard let number = Int(part), number >= 0, String(number) == part else { return nil }
            result.append(number)
        }
        return result
    }

    static func latest(data: Data, status: Int) throws -> Release {
        if status == 403 || status == 429 { throw Failure.limited }
        guard status == 200 else { throw Failure.unavailable }
        let entries = try JSONDecoder().decode([Entry].self, from: data)
        let available = entries.compactMap { entry -> Release? in
            let tag = entry.tag_name
            let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            guard !entry.draft, let components = parse(version) else { return nil }
            let file = "Retongue-\(version)-macOS-universal.dmg"
            guard entry.assets.contains(where: { $0.name == file && $0.state == "uploaded" }) else { return nil }
            // Only link to this repository, never to a URL supplied by the response.
            return Release(version: version, prerelease: entry.prerelease,
                           pageURL: releases.appendingPathComponent("tag/\(tag)"),
                           downloadURL: releases.appendingPathComponent("download/\(tag)/\(file)"),
                           components: components)
        }
        guard let newest = available.max(by: { $0.components.lexicographicallyPrecedes($1.components) })
        else { throw Failure.noInstaller }
        return newest
    }

    static func fetch() async throws -> Release {
        // The /latest endpoint excludes pre-releases, including our current distribution.
        let endpoint = URL(string: "https://api.github.com/repos/TinyPandaGame/Retongue/releases?per_page=100")!
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("Retongue-UpdateCheck", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.unavailable }
        return try latest(data: data, status: http.statusCode)
    }
}
