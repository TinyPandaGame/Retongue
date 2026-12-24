import Foundation

/// Display names stay local. Only the exact API identifier enters the translation configuration.
struct ModelMenu {
    struct Option: Identifiable {
        let id: String
        let title: String

        init(_ id: String, _ title: String) {
            self.id = id
            self.title = title
        }
    }

    enum Selection: Hashable {
        case listed(String)
        case manual
    }

    let options: [Option]
    var selection: Selection
    var manualID: String

    var id: String {
        switch selection {
        case .listed(let value): value
        case .manual: manualID
        }
    }

    init(provider: ServiceDraft.Provider, format: APIFormat, savedID: String = "") {
        var choices = provider == .custom ? Self.compatible(with: format) : provider.models
        // A private endpoint or a model removed from the catalog must survive upgrades.
        let extra = !savedID.isEmpty && !choices.contains { $0.id == savedID }
        if extra { choices.append(Option(savedID, savedID)) }
        options = choices
        manualID = extra ? savedID : ""
        selection = .listed(savedID)
    }

    private static func compatible(with format: APIFormat) -> [Option] {
        typealias Provider = ServiceDraft.Provider
        switch format {
        case .messages: return Provider.claude.models
        case .gemini: return Provider.gemini.models
        case .responses: return Provider.openAI.models
        case .chat:
            let providers: [Provider] = [.openAI, .deepSeek, .kimi, .qwen, .glm, .doubao, .silicon, .router]
            return providers.flatMap(\.models)
        }
    }
}

extension ServiceDraft.Provider {
    // The first item is the default for a new account. This list needs no key or network.
    var models: [ModelMenu.Option] {
        switch self {
        case .deepSeek:
            [.init(ServiceSettings.defaultModel, "DeepSeek Flash"),
             .init("deepseek-v4-pro", "DeepSeek V4 Pro")]
        case .openAI:
            [.init("gpt-4.1-mini", "GPT-4.1 mini"),
             .init("gpt-4.1-nano", "GPT-4.1 nano"),
             .init("gpt-4.1", "GPT-4.1"),
             .init("gpt-5-mini", "GPT-5 mini")]
        case .claude:
            [.init("claude-haiku-4-5", "Claude Haiku 4.5"),
             .init("claude-sonnet-4-6", "Claude Sonnet 4.6"),
             .init("claude-opus-4-6", "Claude Opus 4.6")]
        case .gemini:
            [.init("gemini-3.1-flash-lite", "Gemini 3.1 Flash-Lite"),
             .init("gemini-3.5-flash-lite", "Gemini 3.5 Flash-Lite"),
             .init("gemini-3.5-flash", "Gemini 3.5 Flash")]
        case .kimi:
            [.init("kimi-k3.1-pro", "Kimi K3.1 Pro"),
             .init("kimi-k3.1-pro-highspeed", "Kimi K3.1 Pro 高速版"),
             .init("kimi-k2.6", "Kimi K2.6")]
        case .qwen:
            [.init("qwen-flash", "Qwen Flash"),
             .init("qwen-plus", "Qwen Plus"),
             .init("qwen3.5-flash", "Qwen 3.5 Flash")]
        case .glm:
            [.init("glm-4.5-flash", "GLM-4.5 Flash"),
             .init("glm-4.7-flash", "GLM-4.7 Flash"),
             .init("glm-5.3-flash", "GLM-5.3 Flash")]
        case .doubao:
            [.init("doubao-seed-2-0-mini-260428", "豆包 Seed 2.0 Mini"),
             .init("doubao-seed-2-0-lite-260428", "豆包 Seed 2.0 Lite"),
             .init("doubao-seed-2-0-pro-260215", "豆包 Seed 2.0 Pro")]
        case .silicon:
            [.init("Qwen/Qwen3.8-27B", "Qwen 3.8 27B"),
             .init("Qwen/Qwen3.6-27B", "Qwen 3.6 27B")]
        case .router:
            [.init("openai/gpt-4.1-mini", "OpenRouter · GPT-4.1 mini"),
             .init("anthropic/claude-haiku-4.5", "OpenRouter · Claude Haiku 4.5")]
        case .custom: []
        }
    }
}
