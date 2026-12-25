import AppKit
import SwiftUI

@MainActor
final class UpdateWindow: NSObject, NSWindowDelegate {
    static let shared = UpdateWindow()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let panel = NSWindow(contentViewController: NSHostingController(rootView: UpdateView()))
            panel.styleMask = [.titled, .closable]
            panel.title = "检查更新"
            panel.isReleasedWhenClosed = false
            panel.isRestorable = false
            panel.delegate = self
            panel.center()
            window = panel
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { window = nil }
}

struct UpdateView: View {
    private enum Status {
        case checking, current, available(UpdateCheck.Release), failed(String)
    }
    @State private var status = Status.checking
    @State private var attempt = 0
    private let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "未知"

    private var installationHint: String {
        let personal = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Input Methods")
        if Bundle.main.bundleURL.deletingLastPathComponent().standardizedFileURL.path == personal.standardizedFileURL.path {
            return "当前使用个人目录版，请按原方式更新。DMG 会安装系统版，请避免同时安装两份。"
        }
        return "请先完成当前输入，切换到其他输入法，再打开下载的 DMG 运行安装程序。"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Retongue").font(.title2.bold())
                    Text("当前版本  \(installed)").foregroundStyle(.secondary)
                }
            }
            Divider()
            switch status {
            case .checking:
                HStack {
                    ProgressView().controlSize(.small)
                    Text("正在检查 GitHub 上的正式版和预发布版…")
                }
            case .current:
                Label("已是最新版本", systemImage: "checkmark.circle.fill").font(.headline)
                Text("已检查 GitHub 上的正式版和预发布版。").foregroundStyle(.secondary)
            case .available(let release):
                Text("发现新版本  \(release.version)\(release.prerelease ? "（预发布版）" : "")").font(.headline)
                Text(installationHint).foregroundStyle(.secondary)
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle")
            }
            HStack {
                if case .available(let release) = status {
                    Link("查看更新说明", destination: release.pageURL)
                    Spacer()
                    Button("下载通用版") { NSWorkspace.shared.open(release.downloadURL) }
                        .buttonStyle(.borderedProminent)
                } else {
                    Link("打开 GitHub 发布页", destination: UpdateCheck.releases)
                    Spacer()
                    if case .checking = status {
                        Text("不会自动安装").foregroundStyle(.secondary)
                    } else {
                        Button("重新检查") { attempt += 1 }
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(22).frame(width: 400, alignment: .leading)
        .task(id: attempt) { await check() }
    }

    private func check() async {
        status = .checking
        guard UpdateCheck.parse(installed) != nil else {
            status = .failed("无法识别当前版本，请在发布页核对。")
            return
        }
        let result: Status
        do {
            let release = try await UpdateCheck.fetch()
            result = release.isNewer(than: installed) ? .available(release) : .current
        } catch UpdateCheck.Failure.limited {
            result = .failed("GitHub 暂时限制了访问，请稍后重试。")
        } catch UpdateCheck.Failure.noInstaller {
            result = .failed("暂时没有可下载的通用安装包。")
        } catch {
            result = .failed("暂时无法检查更新，请检查网络后重试。")
        }
        guard !Task.isCancelled else { return }
        status = result
    }
}
