import AppKit
import SwiftUI
import RetongueCore

@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()
    private var window: NSWindow?
    var isEditing: Bool { window?.isKeyWindow == true || window?.attachedSheet?.isKeyWindow == true }
    var translationHost: NSView? { window?.isVisible == true ? window?.contentView : nil }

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
            let panel = SettingsPanel(contentViewController: content)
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

enum LanguagePackSettings {
    static let instructions = "前往「系统设置 → 通用 → 语言与地区 → 翻译语言」，点语言旁的「移除」即可删除系统共享的语言包。"

    // Older versions of System Settings may only recognize the parent pane.
    static func open(using launch: (URL) -> Bool) -> Bool {
        let pane = "x-apple.systempreferences:com.apple.Localization-Settings.extension"
        for address in [pane + "?translation", pane] {
            if let url = URL(string: address), launch(url) { return true }
        }
        return false
    }
}

enum SettingsProvider: Hashable {
    case unconfigured, apple, cloud(ServiceDraft.Provider)

    @MainActor init(service: TranslationService) {
        if service.prefersApple { self = .apple }
        else if service.hasKey { self = .cloud(ServiceDraft(config: service.settings).provider) }
        else { self = .unconfigured }
    }
}

struct SettingsForm: View {
    @AppStorage(InputStatusMenu.preferenceKey) private var showStatusMenu = true
    @AppStorage(AutoSelection.preferenceKey) private var autoTranslateAll = true
    private let service: TranslationService
    @State private var pair: LanguagePair
    @State private var translationEnabled: Bool
    @State private var scene: TranslationScene
    @State private var styles: SceneStyles
    @State private var editingScene = false
    @State private var draft: ServiceDraft
    @State private var saved: [ServiceSettings]
    @State private var provider: SettingsProvider
    private var useApple: Bool { provider == .apple }
    @State private var choseProvider = false
    @State private var availability: (LanguagePair, LocalAvailability)?
    @State private var checkID = 0
    @State private var status = ""
    @State private var failed = false
    @State private var fetching = false
    @State private var testing: RetongueTranslationSession?
    @State private var notices = false
    @State private var showLanguagePackHelp = false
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
        _translationEnabled = State(initialValue: service.translationEnabled)
        _scene = State(initialValue: service.scene)
        _styles = State(initialValue: service.styles)
        _draft = State(initialValue: ServiceDraft(config: service.settings))
        _provider = State(initialValue: SettingsProvider(service: service))
        _saved = State(initialValue: saved)
    }

    private var custom: [ServiceSettings] {
        saved.filter { ServiceDraft(config: $0).provider == .custom }
    }

    private var localRoute: TranslationRoute? {
        if pair.canUseWithoutKey { return .builtIn }
        guard let (checked, state) = availability, checked == pair else { return nil }
        return .resolve(local: state, hasKey: service.hasKey)
    }

    private var canSave: Bool {
        if onSaved == nil && !translationEnabled && provider == .unconfigured { return true }
        if localSetup || (provider == .unconfigured && pair.canUseWithoutKey) { return true }
        if provider == .unconfigured { return false }
        if testing != nil || fetching { return false }
        if !useApple { return true }
        guard let localRoute else { return false }
        if case .unavailable = localRoute { return false }
        return true
    }

    private func selectProvider(_ choice: SettingsProvider) {
        reset()
        draft.revealed = false
        choseProvider = true
        provider = choice
        if case .cloud(let next) = choice, draft.provider != next { draft.switchTo(next, saved: saved) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("翻译方向").font(.title2.bold())
                Spacer()
                if onSaved == nil {
                    Toggle("启用翻译", isOn: $translationEnabled)
                        .toggleStyle(.switch).controlSize(.small)
                        .accessibilityIdentifier("Retongue.TranslationEnabled")
                        .help("立即生效。关闭后只打字，保留翻译方向和服务设置。")
                        .onChange(of: translationEnabled) { service.setTranslationEnabled($0) }
                    Toggle("显示菜单栏 R 图标", isOn: $showStatusMenu)
                        .toggleStyle(.switch).controlSize(.small)
                        .accessibilityIdentifier("Retongue.ShowStatusMenu")
                        .help("只在选中 Retongue 时显示，立即生效。点 R 可打开设置、切换方向、场景和服务。")
                }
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
            if onSaved == nil {
                HStack(spacing: 12) {
                    Toggle("全选后自动翻译", isOn: $autoTranslateAll)
                        .toggleStyle(.switch).controlSize(.small)
                        .accessibilityIdentifier("Retongue.AutoTranslateAll")
                        .disabled(!translationEnabled || pair.direct)
                    Text("全选后，这段文字会发送到你选的翻译服务。使用本机翻译时不会发送。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Divider()
            if localSetup {
                Label("当前方向无需 API key，文字和读音留在本机。", systemImage: "lock")
            } else {
                serviceFields
            }
            HStack {
                if let goBack { Button("上一步", action: goBack) }
                Button("第三方许可证") { draft.revealed = false; notices = true }
                if onSaved == nil {
                    Button("检查更新…") { draft.revealed = false; UpdateWindow.shared.show() }
                        .help("手动检查 GitHub 上的正式版和预发布版，不会自动安装")
                }
                Spacer()
                Button { apply(test: false) } label: {
                    Text(onSaved == nil ? "保存设置" : "保存并试用").fontWeight(.semibold)
                        .padding(.horizontal, 18).padding(.vertical, 9)
                        .foregroundStyle(.white).background(ink, in: RoundedRectangle(cornerRadius: 10))
                }.buttonStyle(.plain).disabled(!canSave)
            }
        }
        .pickerStyle(.menu)
        .textFieldStyle(.roundedBorder).controlSize(.large)
        .padding(22).frame(width: 538)
        .task {
            await service.finishKeyRead()
            guard !Task.isCancelled, !choseProvider else { return }
            provider = SettingsProvider(service: service)
        }
        .task(id: useApple || provider == .unconfigured ? "inactive" : draft.format.rawValue + "|" + draft.address) {
            if case .cloud = provider { await refill() } else { fetching = false }
        }
        .task(id: useApple ? pair.label + String(checkID) : "cloud") {
            guard useApple, !pair.canUseWithoutKey else { availability = nil; return }
            let checked = pair
            await service.finishKeyRead()
            guard !Task.isCancelled, useApple, checked == pair else { return }
            let state = await service.local.status(checked)
            guard !Task.isCancelled, useApple, checked == pair else { return }
            availability = (checked, state)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if useApple { checkID += 1 }
        }
        .onChange(of: pair) { _ in reset(); draft.revealed = false }
        .onReceive(NotificationCenter.default.publisher(for: TranslationService.changed)) { notification in
            if notification.userInfo?["toggle"] != nil {
                translationEnabled = service.translationEnabled
                return
            }
            if pair != service.direction { pair = service.direction }
            if scene != service.scene { scene = service.scene; reset() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            draft.revealed = false
        }
        .sheet(isPresented: $editingScene) {
            SceneEditor(scene: scene, styles: $styles) { reset() }
        }
        .sheet(isPresented: $notices) { LicensesView() }
        .alert("无法打开翻译语言设置", isPresented: $showLanguagePackHelp) {
            Button("好", role: .cancel) {}
        } message: {
            Text(LanguagePackSettings.instructions)
        }
        .onDisappear { reset(); draft.revealed = false; draft.key = "" }
    }

    @ViewBuilder private var serviceFields: some View {
        HStack {
            Text("翻译服务").font(.title2.bold())
            Spacer()
            Button {
                draft.revealed = false
                showLanguagePackHelp = !LanguagePackSettings.open { NSWorkspace.shared.open($0) }
            } label: {
                Label("管理语言包…", systemImage: "arrow.up.forward.square")
            }
            .controlSize(.regular)
            .accessibilityIdentifier("Retongue.ManageLanguagePacks")
            .help(LanguagePackSettings.instructions)
            if provider == .cloud(.custom) && !custom.isEmpty {
                Menu("已保存的服务") {
                    ForEach(custom, id: \.credentialID) { config in
                        Button(config.api_format.name + " · " + config.base_url) { reset(); draft = ServiceDraft(config: config) }
                    }
                    Divider()
                    Button("新增地址") { reset(); draft.switchTo(.custom, saved: []) }
                }.fixedSize()
            }
        }
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
            GridRow {
                Text("服务商")
                Picker("服务商", selection: Binding(get: { provider }, set: selectProvider)) {
                    if provider == .unconfigured {
                        Text("选择翻译服务").tag(SettingsProvider.unconfigured).disabled(true)
                    }
                    Text("Apple 本地翻译").tag(SettingsProvider.apple)
                    Divider()
                    ForEach(ServiceDraft.Provider.allCases, id: \.self) { item in
                        Text(item.rawValue).tag(SettingsProvider.cloud(item))
                    }
                }
                .labelsHidden().frame(maxWidth: .infinity)
                .accessibilityIdentifier("Retongue.ServiceProvider")
                .help(provider == .unconfigured ? "选择本地或云端翻译" : useApple ? "使用系统语言包翻译" : draft.format.name)
            }
            if case .cloud = provider { cloudRows }
            if useApple, case .cloud = localRoute { sceneRow }
        }
        switch provider {
        case .unconfigured:
            Text(pair.canUseWithoutKey
                 ? "当前方向在本机处理，无需配置翻译服务。"
                 : "选择「Apple 本地翻译」可离线使用。使用云端翻译，请选择服务商并填写 API key。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        case .apple: appleFields
        case .cloud: cloudActions
        }
    }

    @ViewBuilder private var appleFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch localRoute {
            case .none, .needsService:
                Label("正在检查本机语言包…", systemImage: "globe")
            case .builtIn:
                Label("同语输入和简繁转换都在本机完成。", systemImage: "lock")
            case .apple:
                Label("语言包已就绪，\(pair.label) 可以离线翻译。", systemImage: "checkmark.circle")
            case .cloud:
                if availability?.1 == .olderSystem {
                    Label("本地翻译需要 macOS 15 及以上，已自动切换至 \(service.cloudName)。", systemImage: "cloud")
                } else {
                    Label("本地不支持 \(pair.label)，已自动切换至 \(service.cloudName)。", systemImage: "cloud")
                    Text("换到本机支持的方向后，会恢复本地翻译。")
                        .font(.callout).foregroundStyle(.secondary)
                }
            case .unavailable(let state):
                if state == .download {
                    Label("\(pair.source.name)与\(pair.target.name)互译需要系统语言包", systemImage: "arrow.down.circle")
                        .font(.headline)
                    Text(LanguagePackEstimate.summary(for: pair))
                    Text("已有资源可复用，实际用量因系统版本而异。确认后才会开始下载。")
                        .font(.callout).foregroundStyle(.secondary)
                    HStack {
                        if #available(macOS 15, *) {
                            DownloadLanguagesButton(pair: pair) { success in
                                failed = !success
                                status = success ? "" : "语言包尚未就绪，可在系统设置的「语言与地区」中下载。"
                                checkID += 1
                            }.id(pair.label)
                        }
                        Button("重新检测") { reset(); checkID += 1 }
                        if service.hasKey {
                            Button("使用已配置的云端服务") {
                                draft = ServiceDraft(config: service.settings)
                                selectProvider(.cloud(draft.provider))
                            }
                        }
                    }
                } else {
                    Label(state.hint, systemImage: "exclamationmark.triangle")
                    if state == .unknown {
                        Button("重新检测") { reset(); checkID += 1 }
                    } else {
                        Button("填写 API key") { selectProvider(.cloud(draft.provider)) }
                    }
                }
            }
            if !status.isEmpty { Text(status).foregroundStyle(failed ? Color.red : Color.secondary) }
            Divider()
            Label("隐私说明", systemImage: "lock").font(.headline)
            Text(verbatim: localPrivacy).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var localPrivacy: String {
        switch localRoute {
        case .cloud:
            return "翻译时，所选文字、读音和当前场景说明会发送到\n\(service.settings.base_url)"
        case .unavailable(.download):
            return "下载由 macOS 管理。语言包就绪前不会翻译，也不会上传输入内容。"
        case .unavailable:
            return "当前方向暂时无法翻译，输入内容不会上传。"
        case .builtIn:
            return "当前方向无需 API key，文字和读音只在本机处理。"
        case .apple, .none, .needsService:
            return service.hasKey
                ? "本地翻译只在 Mac 上处理。切换到不支持的方向时，所选文字、读音和当前场景说明会自动发送到 \(service.cloudName) 的服务地址\n\(service.settings.base_url)"
                : "本地翻译无需 API key，输入内容不会上传。"
        }
    }

    private var sceneRow: some View {
        GridRow {
            Text("云端场景")
            HStack(spacing: 10) {
                Picker("云端场景", selection: $scene) {
                    ForEach(TranslationScene.allCases, id: \.self) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                .labelsHidden().frame(width: 122)
                .accessibilityIdentifier("Retongue.Scene")
                .onChange(of: scene) { _ in reset() }
                Button(styles[scene].isEmpty ? "编辑…" : "已自定义 · 编辑…") {
                    draft.revealed = false
                    editingScene = true
                }.controlSize(.small)
                Text(styles[scene].isEmpty ? scene.hint : "使用自己的风格说明")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .help("只影响云端意译和润色。Apple 本地翻译、同语输入和简繁转换保持原样。")
        }
    }

    @ViewBuilder private var cloudRows: some View {
        if draft.provider == .custom {
            GridRow {
                Text("接口格式")
                Picker("接口格式", selection: Binding(get: { draft.format }, set: { format in
                    reset()
                    draft.editFormat(format)
                    draft.restorePreferences(saved)
                })) {
                    ForEach(APIFormat.allCases, id: \.self) { Text($0.name).tag($0) }
                }.labelsHidden().frame(maxWidth: .infinity)
            }
        }
        GridRow {
            Text("服务地址")
            if draft.provider == .custom {
                TextField(draft.format == .gemini ? "HTTPS 基础地址，填到 /v1beta" : "HTTPS 基础地址或完整接口地址", text: Binding(
                    get: { draft.address }, set: { value in
                        guard draft.address != value else { return }
                        draft.editAddress(value)
                        draft.restorePreferences(saved)
                        reset()
                    }
                ))
            } else {
                Text(verbatim: draft.address).font(.callout.monospaced()).lineLimit(1).minimumScaleFactor(0.82)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        GridRow {
            Text("模型")
            modelPicker
        }
        if !pair.canUseWithoutKey { sceneRow }
        GridRow {
            Text("推理")
            HStack(spacing: 10) {
                Toggle("开启推理", isOn: $draft.reasoning)
                    .toggleStyle(.switch).controlSize(.small).labelsHidden()
                    .disabled(!draft.canReason)
                    .onChange(of: draft.reasoning) { _ in reset() }
                Text(reasoningHint).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if draft.provider == .custom && draft.format == .chat {
                    Picker("推理参数", selection: $draft.style) {
                        ForEach(ThinkingStyle.allCases, id: \.self) { Text($0.name).tag($0) }
                    }.controlSize(.small).labelsHidden().frame(width: 150)
                        .help("按厂商文档选择推理参数。自动模式对未知服务默认不附加参数。")
                        .onChange(of: draft.style) { _ in reset() }
                }
            }
        }
        GridRow {
            Text("API key")
            HStack(spacing: 8) {
                APIKeyField(text: Binding(get: { draft.key }, set: { draft.key = $0; reset() }),
                            revealed: draft.revealed, prompt: fetching ? "正在读取钥匙串…" : keyPrompt)
                    .frame(maxWidth: .infinity).frame(height: 30)
                    .id(draft.config.credentialID)
                    .help("⌘A 全选，⌘C 复制，⌘V 粘贴，也可右键操作。复制的是选中的明文。")
                Button { draft.revealed.toggle() } label: {
                    Image(systemName: draft.revealed ? "eye.slash" : "eye")
                        .frame(width: 23, height: 20)
                }
                .disabled(fetching)
                .accessibilityLabel(draft.revealed ? "隐藏 API key" : "显示 API key")
                .help(draft.revealed ? "隐藏 API key" : "显示并编辑 API key")
            }
        }
    }

    @ViewBuilder private var cloudActions: some View {
        HStack(spacing: 10) {
            Button(testing == nil ? "测试连接" : "正在测试…") { apply(test: true) }
                .disabled(testing != nil || fetching)
            Text(status.isEmpty ? "用「你好」和 nihao 测试当前地址" : status)
                .font(.callout).foregroundStyle(failed ? Color.red : Color.secondary)
        }
        Divider()
        VStack(alignment: .leading, spacing: 6) {
            Label("隐私说明", systemImage: "lock").font(.headline)
            Text("翻译时发送当前文字和读音，处理选区时发送选中文字。两者都会向上方地址发送当前场景说明。密钥按地址和接口格式分开保存。不保存输入内容，不读取密码框。")
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var modelPicker: some View {
        let manual = draft.models.selection == .manual
        return HStack(spacing: 8) {
            Picker("模型", selection: $draft.models.selection) {
                if draft.models.selection == .listed("") {
                    Text("选择模型").tag(ModelMenu.Selection.listed("")).disabled(true)
                }
                ForEach(draft.models.options) { item in
                    Text(verbatim: item.title).lineLimit(1).tag(ModelMenu.Selection.listed(item.id))
                }
                Divider()
                Text("其他模型…").tag(ModelMenu.Selection.manual)
            }
            .labelsHidden().frame(maxWidth: manual ? 132 : .infinity)
            .accessibilityIdentifier("Retongue.Model")
            .help(manual || draft.model.isEmpty ? "选择服务商支持的模型" : draft.model)
            if manual {
                TextField("模型 ID 或接入点 ID", text: $draft.models.manualID)
                    .accessibilityLabel("自定义模型 ID 或接入点 ID")
            }
        }
        .onChange(of: draft.model) { _ in
            if !draft.canReason { draft.reasoning = false }
            reset()
        }
    }

    private var keyPrompt: String {
        draft.provider == .custom ? "填写服务商提供的密钥" : "填写 \(draft.provider.rawValue) 的 API key"
    }

    private var reasoningHint: String {
        if draft.config.model.isEmpty { return "选择模型后可设置" }
        if !draft.canReason { return "当前模型不支持推理开关" }
        if draft.reasoning { return "已开启，等待可能更久，用量也会增加" }
        if draft.provider == .custom { return "快速优先，按接口能力生效" }
        return "快速优先，尽量关闭推理或降到最低"
    }

    private var directionHint: String {
        if onSaved == nil && !translationEnabled { return "翻译已关闭，选字直接上屏。重新开启后沿用当前翻译方向。" }
        if pair.direct { return "同语直接上屏，内容留在本机。" }
        if pair.localScript { return "简繁转换在本机完成，回车确认，Shift + 回车保留原文。" }
        if pair.source == .english { return "空格分词，停顿后翻译，回车确认。Shift + 回车保留英文。" }
        return "空格选字，Tab 保留英文后继续打拼音。回车翻译整句，Shift + 回车保留原文。"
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
        let address = draft.config.credentialID
        fetching = false
        guard !draft.config.base_url.isEmpty, draft.key.isEmpty,
              address == service.settings.credentialID || saved.contains(where: { $0.credentialID == address })
        else { return }
        fetching = true
        if draft.provider == .custom { try? await Task.sleep(for: .milliseconds(250)) }
        guard !Task.isCancelled else { return }
        let key = await service.savedKey(for: address)
        guard !Task.isCancelled, draft.config.credentialID == address else { return }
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
        if styles.contains(secret: key) {
            failed = true
            status = "场景说明中不能包含 API key"
            return
        }
        if !test && (localSetup || (provider == .unconfigured && (pair.canUseWithoutKey || !translationEnabled))) {
            service.select(pair)
            status = "已保存翻译方向"
            onSaved?(pair)
            return
        }
        if !test && useApple {
            guard canSave else { return }
            service.chooseLocal(pair: pair, scene: scene, styles: styles)
            status = "已保存翻译设置"
            failed = false
            onSaved?(pair)
            return
        }
        let target = test ? TranslationService() : service
        if let error = target.apply(draft.config, key: key, save: !test,
                                    pair: test ? nil : pair, scene: scene, styles: test ? nil : styles) {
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


private struct SceneEditor: View {
    let scene: TranslationScene
    @Binding var styles: SceneStyles
    let changed: () -> Void
    @State private var text: String
    @Environment(\.dismiss) private var dismiss

    init(scene: TranslationScene, styles: Binding<SceneStyles>, changed: @escaping () -> Void) {
        self.scene = scene
        _styles = styles
        self.changed = changed
        let value = styles.wrappedValue[scene]
        _text = State(initialValue: value.isEmpty ? scene.preset : value)
    }

    var body: some View {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 12) {
            Text("编辑场景 · \(scene.title)").font(.title2.bold())
            Text("改写风格说明，或在末尾补充常用术语和表达偏好。")
            TextEditor(text: $text)
                .font(.body).frame(height: 138).padding(6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
                .accessibilityLabel("场景说明")
            HStack {
                Text("仅在云端翻译和润色时发送给所选服务。请勿填写密钥或隐私信息。")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Text("\(value.utf16.count) / 500").monospacedDigit()
                    .foregroundColor(SceneStyles.valid(value) ? .secondary : .red)
            }.font(.callout).foregroundStyle(.secondary)
            Divider()
            HStack {
                Button("恢复默认") { text = scene.preset }.disabled(value == scene.preset)
                Spacer()
                Text("完成后请保存设置").font(.callout).foregroundStyle(.secondary)
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("完成") {
                    styles[scene] = value
                    changed()
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(!SceneStyles.valid(value))
            }
        }.padding(22).frame(width: 480)
    }
}
