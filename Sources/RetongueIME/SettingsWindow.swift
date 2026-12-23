import AppKit
import SwiftUI

@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let panel = NSWindow(contentViewController: NSHostingController(rootView: SettingsForm()))
            panel.styleMask = [.titled, .closable, .miniaturizable]
            panel.title = "Retongue 设置"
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

private struct SettingsForm: View {
    private let service = TranslationService.shared
    @State private var address = TranslationService.shared.settings.base_url
    @State private var model = TranslationService.shared.settings.model
    @State private var key = ""
    @State private var status = ""
    @State private var failed = false
    @State private var testing: TranslationSession?
    @State private var notices = false
    private let ink = Color(red: 0x58/255, green: 0x3b/255, blue: 0x30/255)
    private var config: ServiceSettings { ServiceSettings(address: address, model: model) }
    private var existing: Bool { service.hasKey && service.settings.base_url == config.base_url }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("翻译服务").font(.title2.bold())
                Spacer()
                Text("简 → 英").font(.headline)
            }
            VStack(alignment: .leading, spacing: 12) {
                field("服务地址") {
                    TextField("OpenAI 兼容的 HTTPS 地址", text: $address)
                        .onChange(of: address) { key = ""; reset() }
                }
                field("模型") { TextField("模型名称", text: $model).onChange(of: model) { reset() } }
                field("API key") {
                    SecureField(existing ? "已存入钥匙串，留空保留" : "填写服务商提供的密钥", text: $key)
                        .onChange(of: key) { reset() }
                }
                HStack(spacing: 10) {
                    Button(testing == nil ? "测试连接" : "正在测试…") { apply(test: true) }
                        .disabled(testing != nil)
                    Text("用「你好」和 nihao 测试当前地址").font(.callout).foregroundStyle(.secondary)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Label("隐私说明", systemImage: "lock").font(.headline)
                Text("你选好的文字和读音会发送到你填写的 AI 服务。本应用不保存这些内容。密码框里的内容不会被读取或发送。")
                    .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            }
            Text(status).foregroundStyle(failed ? .red : .primary).font(.callout).frame(minHeight: 18)
            HStack {
                Button("第三方许可证") { notices = true }
                Spacer()
                Button { apply(test: false) } label: {
                    Text("保存设置").fontWeight(.semibold).padding(.horizontal, 18).padding(.vertical, 9)
                        .foregroundStyle(.white).background(ink, in: RoundedRectangle(cornerRadius: 10))
                }.buttonStyle(.plain).disabled(testing != nil)
            }
        }
        .textFieldStyle(.roundedBorder).controlSize(.large)
        .padding(24).frame(width: 526)
        .sheet(isPresented: $notices) { LicensesView() }
        .onDisappear { reset() }
    }

    private func field(_ title: String, @ViewBuilder _ input: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).fontWeight(.medium)
            input().labelsHidden().accessibilityLabel(title)
        }
    }

    private func reset() {
        testing?.reset()
        testing = nil
        status = ""
    }

    private func apply(test: Bool) {
        let settings = config
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = trimmed.isEmpty && existing ? Credentials.load(settings.base_url) ?? "" : trimmed
        failed = true
        guard !secret.isEmpty else { status = "请填写当前服务的 API key"; return }
        let target = test ? TranslationService() : service
        if let error = target.apply(settings, key: secret, save: !test) {
            status = error
            return
        }
        if !test {
            key = ""
            failed = false
            DispatchQueue.main.async { status = "已保存，密钥仅存于本机钥匙串" }
            return
        }
        guard let session = target.session() else { status = "无法创建测试请求"; return }
        testing = session
        status = ""
        session.start(text: "你好", reading: "nihao") { value, final, error in
            guard final else { return }
            testing = nil
            failed = error
            status = error ? value : "连接成功，已收到有效译文"
        }
    }
}

private struct LicensesView: View {
    @Environment(\.dismiss) private var dismiss
    private static let contents: String = {
        guard let root = Bundle.main.resourceURL else { return "无法打开资源目录" }
        let files = (try? FileManager.default.contentsOfDirectory(
            at: root.appendingPathComponent("ThirdPartyLicenses"), includingPropertiesForKeys: nil)) ?? []
        let all = [root.appendingPathComponent("THIRD_PARTY_NOTICES.md"),
                   root.appendingPathComponent("Retongue-LICENSE.txt")] +
            files.sorted { $0.lastPathComponent < $1.lastPathComponent }
        return all.compactMap { url -> String? in
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            return "\(url.lastPathComponent)\n\n\(text)"
        }.joined(separator: "\n\n")
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("第三方许可证").font(.title2.bold())
            ScrollView {
                Text(verbatim: Self.contents).font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack { Spacer(); Button("完成") { dismiss() }.keyboardShortcut(.cancelAction) }
        }.padding(24).frame(width: 660, height: 510)
    }
}
