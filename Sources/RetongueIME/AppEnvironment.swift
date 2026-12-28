import AppKit
import Darwin
import Foundation
import RetongueRime

@MainActor
final class AppEnvironment {
    static let shared = AppEnvironment()

    private(set) var runtime: RimeRuntime?

    private init() {}

    func start() throws {
        guard runtime == nil else { return }
        runtime = try Self.prepareUserRuntime()
    }

    func startForInput() async throws {
        guard runtime == nil else { return }
        runtime = try await Task.detached(priority: .userInitiated) {
            try Self.prepareUserRuntime()
        }.value
    }

    private nonisolated static func prepareUserRuntime() throws -> RimeRuntime {
        let appSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let userData = appSupport
            .appendingPathComponent("Retongue", isDirectory: true)
            .appendingPathComponent("Rime", isDirectory: true)

        return try prepareRuntime(userData: userData)
    }

    nonisolated static func prepareRuntime(userData: URL) throws -> RimeRuntime {
        guard let resources = Bundle.main.resourceURL else {
            throw EnvironmentError.missingBundleResources
        }
        // Installer and an IMK auto-launch can start together during an upgrade.
        // Hold the per-user lock only while librime deploys its data.
        try FileManager.default.createDirectory(at: userData, withIntermediateDirectories: true)
        let lock = open(userData.appendingPathComponent(".deploy.lock").path,
                        O_CREAT | O_RDWR | O_EXLOCK | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard lock >= 0 else { throw EnvironmentError.dictionariesUnavailable }
        defer { close(lock) }

        return try RimeRuntime(
            sharedDataDirectory: resources.appendingPathComponent("Rime", isDirectory: true),
            userDataDirectory: userData
        ) {
            try validateTables(in: userData)
        }
    }

    private nonisolated static func validateTables(in userData: URL) throws {
        // The bridge waits for maintenance, but librime does not report its result.
        let build = userData.appendingPathComponent("build", isDirectory: true)
        for name in ["luna_pinyin.table", "luna_pinyin.reverse", "luna_pinyin.prism",
                     "luna_pinyin_simp.prism", "retongue_jyutping.table",
                     "retongue_jyutping.reverse", "retongue_jyutping.prism"] {
            let table = build.appendingPathComponent(name + ".bin")
            let values = try table.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? 0) > 0
            else { throw EnvironmentError.dictionariesUnavailable }
        }
    }

    func makeEngine() throws -> RimeEngine {
        guard let runtime else {
            throw EnvironmentError.rimeNotStarted
        }
        return try RimeEngine(runtime: runtime)
    }
}

enum EnvironmentError: LocalizedError {
    case missingBundleResources
    case dictionariesUnavailable
    case rimeNotStarted

    var errorDescription: String? {
        switch self {
        case .missingBundleResources: "Retongue 找不到输入法资源。"
        case .dictionariesUnavailable: "Retongue 无法准备拼音和粤拼词表。"
        case .rimeNotStarted: "Retongue 的拼音引擎尚未启动。"
        }
    }
}
