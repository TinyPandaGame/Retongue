import AppKit
import Carbon
import RetongueCore
import SwiftUI
import Translation

enum LocalAvailability: Equatable {
    case installed, download, unsupported, olderSystem, unknown

    var hint: String {
        switch self {
        case .installed: "语言包已就绪，翻译在本机完成。"
        case .download: "请在 Retongue 设置中下载语言包，或选择云端服务。"
        case .unsupported: "本机不支持此方向，请换语言或填写 API key。"
        case .olderSystem: "本地翻译需要 macOS 15 及以上，请换方向或填写 API key。"
        case .unknown: "暂时无法确认本地翻译状态，请稍后重新检测。"
        }
    }
}

enum TranslationRoute: Equatable {
    case builtIn, needsService, apple, cloud(fallback: Bool), unavailable(LocalAvailability)

    static let setupHint = "请在设置中选择 Apple 本地翻译，或填写云端 API key。"

    static func resolve(local: LocalAvailability, hasKey: Bool) -> Self {
        switch local {
        case .installed: .apple
        case .download, .unknown: .unavailable(local)
        case .unsupported, .olderSystem: hasKey ? .cloud(fallback: true) : .unavailable(local)
        }
    }
}

/// Reference totals for a fresh pair on macOS 27, including speech resources.
/// Apple's public availability API doesn't report the remaining transfer size.
struct LanguagePackEstimate: Equatable {
    let downloadMB: Int
    let installedMB: Int

    init?(for pair: LanguagePair) {
        switch (pair.source, pair.target) {
        case (.english, .simplified), (.simplified, .english):
            downloadMB = 673
            installedMB = 1310
        case (.english, .traditional), (.traditional, .english):
            downloadMB = 631
            installedMB = 1320
        default:
            return nil
        }
    }

    static func summary(for pair: LanguagePair) -> String {
        guard let estimate = Self(for: pair) else {
            return "系统未提供这个方向的下载量和安装占用。"
        }
        let space = String(format: "%.2f", Double(estimate.installedMB) / 1000)
        return "完整语言包预计下载 \(estimate.downloadMB) MB，安装后约占 \(space) GB。"
    }
}

enum LanguagePackConsent: Equatable {
    case idle, reviewing(LanguagePair), approved(LanguagePair)

    init() { self = .idle }
    var requested: LanguagePair? {
        if case .approved(let pair) = self { return pair }
        return nil
    }
    mutating func review(_ pair: LanguagePair) { self = .reviewing(pair) }
    mutating func cancel() { self = .idle }
    mutating func confirm(_ pair: LanguagePair) {
        self = self == .reviewing(pair) ? .approved(pair) : .idle
    }
}

struct LocalTranslation {
    var status: @MainActor (LanguagePair) async -> LocalAvailability
    var translate: @MainActor (String, LanguagePair) async throws -> String

    static let system = LocalTranslation(status: { pair in
        guard #available(macOS 15, *) else { return .olderSystem }
        let availability = LanguageAvailability()
        let result = await availability.status(from: pair.appleSource, to: pair.appleTarget)
        switch result {
        case .installed: return .installed
        case .supported: return .download
        case .unsupported: return .unsupported
        @unknown default: return .unknown
        }
    }, translate: { text, pair in
        if #available(macOS 26, *) {
            let session = TranslationSession(installedSource: pair.appleSource, target: pair.appleTarget)
            return try await session.translate(text).targetText
        } else if #available(macOS 15, *) {
            return try await translateUsingView(text, pair: pair)
        }
        throw Failure.unavailable
    })

    private enum Failure: Error { case unavailable }

    // macOS 15 provides sessions only inside a SwiftUI translation task.
    // Use an existing visible view. Never activate a new window while typing.
    @available(macOS 15, *)
    @MainActor private static func translateUsingView(_ text: String, pair: LanguagePair) async throws -> String {
        guard let host = SettingsWindow.shared.translationHost ?? SelectionPanel.shared.translationHost
                ?? PreviewPanelController.shared.translationHost
        else { throw Failure.unavailable }
        let (results, output) = AsyncThrowingStream<String, Error>.makeStream()
        let taskView = NSHostingView(rootView: Color.clear.frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .translationTask(source: pair.appleSource, target: pair.appleTarget) { session in
                guard !Task.isCancelled, !IsSecureEventInputEnabled() else { output.finish(); return }
                do { output.yield(try await session.translate(text).targetText); output.finish() }
                catch { output.finish(throwing: Failure.unavailable) }
            })
        host.addSubview(taskView)
        let timeout = Task {
            try await Task.sleep(for: .seconds(12))
            output.finish(throwing: Failure.unavailable)
        }
        defer { timeout.cancel(); output.finish(); taskView.removeFromSuperview() }
        for try await result in results { return result }
        throw Failure.unavailable
    }
}

private extension LanguagePair {
    var appleSource: Locale.Language { .init(identifier: source.rawValue) }
    var appleTarget: Locale.Language { .init(identifier: target.rawValue) }
}

@available(macOS 15, *)
struct DownloadLanguagesButton: View {
    let pair: LanguagePair
    let completed: (Bool) -> Void
    @State private var consent = LanguagePackConsent()
    @State private var showConfirmation = false

    @ViewBuilder
    var body: some View {
        if let approved = consent.requested, approved == pair {
            // Mount the system task only for a confirmed, unchanged pair.
            ProgressView("正在准备语言包…").controlSize(.small)
                .translationTask(source: approved.appleSource, target: approved.appleTarget) { session in
                    guard !Task.isCancelled, consent.requested == approved else { return }
                    let success: Bool
                    do {
                        try await session.prepareTranslation()
                        success = true
                    } catch {
                        success = false
                    }
                    guard !Task.isCancelled, consent.requested == approved else { return }
                    consent.cancel()
                    completed(success)
                }
        } else {
            Button("下载语言包…") {
                consent.review(pair)
                showConfirmation = true
            }
            .alert("下载\(pair.source.name)和\(pair.target.name)语言包？", isPresented: $showConfirmation) {
                Button("取消", role: .cancel) { consent.cancel() }
                Button("确认下载") { consent.confirm(pair) }
            } message: {
                Text(LanguagePackEstimate.summary(for: pair) + "实际用量取决于系统版本和已有资源。")
            }
        }
    }
}
