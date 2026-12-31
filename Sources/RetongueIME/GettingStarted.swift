import AppKit
import Carbon
import SwiftUI
import RetongueCore
import RetongueRime

struct FirstRun {
    private let defaults: UserDefaults
    private static let key = "Retongue.showSetupOnLaunch"

    init(defaults: UserDefaults = .standard, existingConfiguration: Bool) {
        self.defaults = defaults
        // Record pending setup before the engine creates its first config file.
        if defaults.object(forKey: Self.key) == nil {
            defaults.set(!existingConfiguration, forKey: Self.key)
        }
    }

    func claimPresentation(installed: Bool, secure: Bool) -> Bool {
        guard installed, !secure, defaults.bool(forKey: Self.key) else { return false }
        defaults.set(false, forKey: Self.key)
        return true
    }
}

extension LanguagePair {
    var canUseWithoutKey: Bool { direct || localScript }

    var exampleKeys: String {
        switch source {
        case .simplified, .traditional: "ceshi"
        case .cantonese: "msaigap"
        case .english: "Hello!"
        }
    }

    /// Use the same local selection path as typing, in a separate Rime session.
    @MainActor
    func example(engine: RimeEngine) throws -> (text: String, reading: String) {
        if source == .english { return (exampleKeys, "") }
        let input = InlineInput(engine: engine)
        _ = try input.change(to: .init(source: source, target: .english))
        for key in exampleKeys.utf8 { _ = input.key(Int32(key)) }
        _ = input.key(32)
        guard !input.state.original.isEmpty else {
            throw RimeEngineError.sessionCreationFailed("没有找到示例的候选字")
        }
        return (input.state.original, input.state.reading)
    }
}

@MainActor
struct GettingStarted: View {
    enum Step: Int, CaseIterable { case enable, configure, practice }
    let service: TranslationService
    let sourceEnabled: () -> Bool
    let close: () -> Void
    @State private var step = Step.enable
    @State private var enabled = false
    @State private var pair = LanguagePair()
    @State private var result = ""
    @State private var request: RetongueTranslationSession?
    @State private var route: TranslationRoute?
    private let ink = Color(red: 0.345, green: 0.231, blue: 0.188)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ForEach(Step.allCases, id: \.self) { item in
                    if item != .enable {
                        Rectangle().fill(Color.secondary.opacity(0.25)).frame(height: 1)
                    }
                    HStack(spacing: 7) {
                        Text("\(item.rawValue + 1)").font(.callout.bold())
                            .frame(width: 22, height: 22)
                            .foregroundStyle(item == step ? Color.white : .secondary)
                            .background(item == step ? ink : Color.secondary.opacity(0.12), in: Circle())
                        Text(["启用输入法", "选择语言", "试打一句"][item.rawValue])
                            .font(.callout.weight(.medium)).fixedSize()
                    }
                    .foregroundStyle(item == step ? Color.primary : .secondary)
                }
            }.padding(.horizontal, 24).padding(.vertical, 16)
            Divider()
            switch step {
            case .enable:
                welcome
            case .configure:
                SettingsForm(service: service, saved: ServiceSettings.saved(), goBack: {
                    step = .enable
                }, onSaved: { direction in
                    pair = direction
                    route = nil
                    result = ""
                    step = .practice
                })
            case .practice:
                practice
            }
        }
        .frame(width: 538)
        .onAppear { enabled = sourceEnabled() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            enabled = sourceEnabled()
        }
        .onDisappear { cancel() }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("欢迎使用 Retongue").font(.system(size: 25, weight: .bold))
            Text("照常打字，停顿后在光标处看译文。按回车确认，或按 Shift + 回车保留原文。")
                .font(.body).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 12) {
                Label(enabled ? "Retongue 已启用" : "在键盘设置中添加 Retongue",
                      systemImage: enabled ? "checkmark.circle.fill" : "keyboard")
                    .font(.headline)
                Text(enabled ? "点屏幕右上角的输入法菜单，选择 Retongue，就可以在备忘录、浏览器等应用里使用。" :
                        "进入「键盘 → 文字输入 → 编辑」，点 ＋ 添加 Retongue。若列表里找不到，请注销后重新登录。")
                    .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                if !enabled {
                    HStack {
                        Button("打开键盘设置") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        Button("重新检测") { enabled = sourceEnabled() }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16).background(Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
            Label("拼音、粤拼、简繁转换和支持的 Apple 本地翻译都无需密钥。", systemImage: "lock")
                .foregroundStyle(.secondary)
            HStack {
                Button("稍后设置", action: close)
                Spacer()
                primary(enabled ? "选择语言" : "先配置语言") { step = .configure }
            }
        }.padding(24)
    }

    private var practice: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("试试\(pair.source.name) → \(pair.target.name)").font(.title.bold())
            Text(pair.source == .english ? "在其他应用里切到 Retongue，直接输入英文，空格用于分词。" :
                 "在其他应用里切到 Retongue，用\(pair.source.keyboard)输入下方字母，再按空格选字。")
                .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(verbatim: pair.exampleKeys).font(.system(size: 21, weight: .medium, design: .monospaced))
                    Spacer()
                    Button(request == nil ? "运行示例" : "正在翻译…", action: runExample)
                        .disabled(request != nil || route == nil)
                }
                if !result.isEmpty {
                    Text(verbatim: result).font(.title3).lineLimit(3).textSelection(.enabled)
                }
                Text(exampleHint)
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(16).background(Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
            Text(pair.direct ? "输入和输出语言相同，直接上屏。需要翻译时可从输入法菜单切换输出语言。" :
                 pair.source == .english ? "看到完整译文后按回车确认。按 Shift + 回车保留原文，按 Esc 退回原文继续编辑。" :
                 "按 Tab 或点选英文原词，接着打拼音。回车翻译整句，再按回车上屏。Shift + 回车保留原文。")
                .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            if !enabled {
                Label("尚未启用，请先到「系统设置 → 键盘」添加 Retongue。", systemImage: "keyboard")
            }
            Divider()
            HStack {
                Button("上一步") { cancel(); step = .configure }
                Spacer()
                primary("完成", action: close)
            }
        }.padding(24)
        .task(id: pair.label) {
            let current = await service.route(for: pair)
            if !Task.isCancelled { route = current }
        }
    }

    private var exampleHint: String {
        switch route {
        case .none: "正在检查翻译服务…"
        case .needsService: TranslationRoute.setupHint
        case .builtIn, .apple: "这个示例只在本机运行。"
        case .unavailable(let state): state.hint
        case .cloud(let fallback):
            (fallback ? "当前方向已自动切换至\(service.cloudName)。" : "") +
            "点击「运行示例」后，只将固定示例和读音发送到 \(service.settings.base_url)。"
        }
    }

    private func primary(_ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).fontWeight(.semibold).padding(.horizontal, 18).padding(.vertical, 9)
                .foregroundStyle(.white).background(ink, in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain)
    }

    private func cancel() {
        request?.reset()
        request = nil
    }

    private func runExample() {
        guard !IsSecureEventInputEnabled() else { cancel(); return }
        do {
            let sample = try pair.example(engine: AppEnvironment.shared.makeEngine())
            if !service.translationEnabled || pair.direct { result = sample.text; return }
            if pair.localScript {
                guard let value = pair.convertScript(sample.text) else { result = "本机转换失败"; return }
                result = "\(sample.text) → \(value)"
                return
            }
            guard service.direction == pair, let session = service.session(), session.setLanguages(pair) else {
                result = "翻译方向已改变，请返回上一步确认"
                return
            }
            result = sample.text
            request = session
            session.translate(text: sample.text, reading: sample.reading, onRoute: { newRoute in
                if route != newRoute {
                    cancel()
                    route = newRoute
                    result = "翻译服务已改变，请重新运行示例。"
                }
            }) { value, final, error in
                guard final else { return }
                request = nil
                if IsSecureEventInputEnabled() { result = ""; return }
                let translated = value.split(separator: "\n").last.map(String.init) ?? ""
                result = error ? value : "\(sample.text) → \(translated)"
            }
        } catch {
            result = "暂时无法加载词库，请重新选择 Retongue。"
        }
    }
}
