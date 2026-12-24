import AppKit
import SwiftUI
import RetongueCore

@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()
    private var window: NSWindow?
    var isEditing: Bool { window?.isKeyWindow == true }

    private var showingGuide = false

    func show(guide: Bool = false) {
        if guide != showingGuide { window?.close() }
        if window == nil {
            showingGuide = guide
            let content: NSViewController
            if guide {
                content = NSHostingController(rootView: GettingStarted(
                    service: .shared, sourceEnabled: { RetongueApplication.sourceEnabled },
                    close: { [weak self] in self?.window?.close() }))
            } else {
                content = NSHostingController(rootView: SettingsForm(service: .shared, saved: ServiceSettings.saved()))
            }
            let panel = NSWindow(contentViewController: content)
            panel.styleMask = [.titled, .closable, .miniaturizable]
            panel.title = guide ? "Retongue 使用引导" : "Retongue 设置"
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

struct SettingsForm: View {
    private let service: TranslationService
    @State private var pair: LanguagePair
    @State private var draft: ServiceDraft
    @State private var saved: [ServiceSettings]
    @State private var status = ""
    @State private var failed = false
    @State private var fetching = false
    @State private var testing: TranslationSession?
    @State private var notices = false
    private let ink = Color(red: 0x58/255, green: 0x3b/255, blue: 0x30/255)

    private let goBack: (() -> Void)?
    private let onSaved: ((LanguagePair) -> Void)?
    private var localSetup: Bool { onSaved != nil && pair.canUseWithoutKey }

    init(service: TranslationService, saved: [ServiceSettings], goBack: (() -> Void)? = nil,
         onSaved: ((LanguagePair) -> Void)? = nil) {
        self.service = service
        self.goBack = goBack
        self.onSaved = onSaved
        _pair = State(initialValue: service.direction)
        _draft = State(initialValue: ServiceDraft(config: service.settings))
        _saved = State(initialValue: saved)
    }

    private var custom: [ServiceSettings] {
        saved.filter { ServiceDraft(config: $0).provider == .custom }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("翻译方向").font(.title2.bold())
                Spacer()
                if onSaved != nil && !localSetup {
                    Button("先用本机输入") { pair.target = pair.source }
                        .help("将输入和输出设为同一语言，无需 API key")
                }
            }
            HStack(alignment: .bottom, spacing: 14) {
                language("输入", selection: $pair.source, input: true)
                Button { pair = pair.swapped } label: {
                    Image(systemName: "arrow.left.arrow.right").frame(width: 24, height: 20)
                }
                .accessibilityLabel("交换输入和输出语言").help("交换输入和输出语言")
                language("输出", selection: $pair.target, input: false)
            }
            Text(directionHint).font(.callout).foregroundStyle(.secondary)
            Divider()
            if localSetup {
                Label("当前方向无需 API key，文字和读音留在本机。", systemImage: "lock")
            } else {
                serviceFields
            }
            HStack {
                if let goBack { Button("上一步", action: goBack) }
                Button("第三方许可证") { draft.revealed = false; notices = true }
                Spacer()
                Button { apply(test: false) } label: {
                    Text(onSaved == nil ? "保存设置" : "保存并试用").fontWeight(.semibold)
                        .padding(.horizontal, 18).padding(.vertical, 9)
                        .foregroundStyle(.white).background(ink, in: RoundedRectangle(cornerRadius: 10))
                }.buttonStyle(.plain).disabled(testing != nil || (fetching && !localSetup))
            }
        }
        .textFieldStyle(.roundedBorder).controlSize(.large)
        .padding(22).frame(width: 538)
        .task(id: draft.address) { await refill() }
        .onChange(of: pair) { _ in reset(); draft.revealed = false }
        .onReceive(NotificationCenter.default.publisher(for: TranslationService.changed)) { _ in
            if pair != service.direction { pair = service.direction }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            draft.revealed = false
        }
        .sheet(isPresented: $notices) { LicensesView() }
        .onDisappear { reset(); draft.revealed = false; draft.key = "" }
    }

    @ViewBuilder private var serviceFields: some View {
        HStack {
            Text("翻译服务").font(.title2.bold())
            Spacer()
            if draft.provider == .custom && !custom.isEmpty {
                Menu("已保存的服务") {
                    ForEach(custom, id: \.base_url) { config in
                        Button(config.base_url) { reset(); draft = ServiceDraft(config: config) }
                    }
                    Divider()
                    Button("新增地址") { reset(); draft.switchTo(.custom, saved: []) }
                }.fixedSize()
            }
        }
        Picker("服务商", selection: Binding(get: { draft.provider }, set: { provider in
            reset()
            if provider == .custom, let last = custom.first {
                draft = ServiceDraft(config: last)
            } else {
                draft.switchTo(provider, saved: saved)
            }
        })) {
            ForEach(ServiceDraft.Provider.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.labelsHidden().pickerStyle(.segmented)

        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 11) {
            GridRow {
                Text("服务地址")
                if draft.provider == .custom {
                    TextField("OpenAI 兼容的 HTTPS 地址", text: Binding(
                        get: { draft.address }, set: { value in
                            guard draft.address != value else { return }
                            draft.editAddress(value)
                            if let profile = saved.first(where: { $0.base_url == draft.config.base_url }) {
                                draft.model = profile.model
                            }
                            reset()
                        }
                    ))
                } else {
                    Text(verbatim: draft.address).font(.body.monospaced())
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            GridRow {
                Text("模型")
                TextField("模型名称", text: $draft.model).onChange(of: draft.model) { _ in reset() }
            }
            GridRow {
                Text("API key")
                HStack(spacing: 8) {
                    if draft.revealed {
                        ScrollView(.horizontal, showsIndicators: false) {
                            Text(verbatim: draft.key).font(.body.monospaced()).textSelection(.enabled)
                                .lineLimit(1).fixedSize().padding(.horizontal, 8)
                        }
                        .frame(height: 30)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    } else {
                        SecureField(fetching ? "正在读取钥匙串…" : "填写服务商提供的密钥",
                                    text: Binding(get: { draft.key }, set: { draft.key = $0; reset() }))
                            .id(draft.config.base_url)
                    }
                    Button { draft.revealed.toggle() } label: {
                        Image(systemName: draft.revealed ? "eye.slash" : "eye")
                            .frame(width: 23, height: 20)
                    }
                    .disabled(draft.key.isEmpty || fetching)
                    .accessibilityLabel(draft.revealed ? "隐藏 API key" : "显示 API key")
                    .help(draft.revealed ? "隐藏并继续编辑" : "查看 API key")
                }
            }
        }

        HStack(spacing: 10) {
            Button(testing == nil ? "测试连接" : "正在测试…") { apply(test: true) }
                .disabled(testing != nil || fetching)
            Text(status.isEmpty ? "用「你好」和 nihao 测试当前地址" : status)
                .font(.callout).foregroundStyle(failed ? Color.red : Color.secondary)
        }
        Divider()
        VStack(alignment: .leading, spacing: 6) {
            Label("隐私说明", systemImage: "lock").font(.headline)
            Text("你选好的文字和读音会发送到你填写的 AI 服务。本应用不保存这些内容。密码框里的内容不会被读取或发送。")
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var directionHint: String {
        if pair.direct { return "同语直接上屏，内容留在本机。" }
        if pair.localScript { return "简繁转换在本机完成，回车确认，Shift + 回车保留原文。" }
        if pair.source == .english { return "空格分词，停顿后翻译，回车确认。Shift + 回车保留英文。" }
        return "空格选字，停顿后翻译，回车确认。Shift + 回车保留原文。"
    }

    private func language(_ name: String, selection: Binding<InputLanguage>, input: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(name).font(.callout).foregroundStyle(.secondary)
            Picker(name, selection: selection) {
                ForEach(InputLanguage.allCases, id: \.self) { language in
                    Text(input && language != .english ? "\(language.name) · \(language.keyboard)" : language.name)
                        .tag(language)
                }
            }.labelsHidden().frame(maxWidth: .infinity)
        }
    }

    private func refill() async {
        let address = draft.config.base_url
        fetching = false
        guard !address.isEmpty, draft.key.isEmpty,
              address == service.settings.base_url || saved.contains(where: { $0.base_url == address })
        else { return }
        fetching = true
        if draft.provider == .custom { try? await Task.sleep(for: .milliseconds(250)) }
        guard !Task.isCancelled else { return }
        let key = await service.savedKey(for: address)
        guard !Task.isCancelled, draft.config.base_url == address else { return }
        draft.restore(key, address: address)
        fetching = false
    }

    private func reset() {
        testing?.reset()
        testing = nil
        status = ""
        failed = false
    }

    private func apply(test: Bool) {
        draft.revealed = false
        let key = draft.key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !test && localSetup {
            service.select(pair)
            onSaved?(pair)
            return
        }
        if !test && onSaved == nil && key.isEmpty && draft.config == service.settings && !service.hasKey {
            service.select(pair)
            status = "已保存翻译方向"
            failed = false
            return
        }
        let target = test ? TranslationService() : service
        if let error = target.apply(draft.config, key: key, save: !test, pair: test ? nil : pair) {
            status = error
            failed = true
            return
        }
        failed = false
        if !test {
            saved = ServiceSettings.saved()
            draft.key = key
            status = "已保存，密钥仅存于本机钥匙串"
            onSaved?(pair)
            return
        }
        guard let session = target.session() else { status = "无法创建测试请求"; failed = true; return }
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
