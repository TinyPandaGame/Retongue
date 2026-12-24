import Foundation

enum APIFormat: String, Codable, CaseIterable {
    case chat, responses, messages, gemini

    var name: String {
        switch self {
        case .chat: "OpenAI Chat Completions"
        case .responses: "OpenAI Responses"
        case .messages: "Anthropic Messages"
        case .gemini: "Gemini generateContent"
        }
    }
}

enum ThinkingStyle: String, Codable, CaseIterable {
    case auto, thinking, enable, effort, router

    var name: String {
        switch self {
        case .auto: "自动"
        case .thinking: "thinking.type"
        case .enable: "enable_thinking"
        case .effort: "reasoning_effort"
        case .router: "reasoning.enabled"
        }
    }
}

struct ServiceSettings: Codable, Equatable {
    static let deepSeek = "https://api.deepseek.com/v1"
    static let defaultModel = "deepseek-flash"
    let base_url: String
    let model: String
    let api_format: APIFormat
    let reasoning: Bool
    let thinking_style: ThinkingStyle

    // Preserve the old Keychain account for existing Chat Completions profiles.
    var credentialID: String { api_format == .chat ? base_url : "\(api_format.rawValue)|\(base_url)" }

    init(address: String = deepSeek, model: String = defaultModel, format: APIFormat = .chat,
         reasoning: Bool = false, style: ThinkingStyle = .auto) {
        var url = address.trimmingCharacters(in: .whitespacesAndNewlines)
        while url.last == "/" { url.removeLast() }
        base_url = url
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.api_format = format
        self.reasoning = reasoning
        thinking_style = format == .chat ? style : .auto
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(address: fields.decode(String.self, forKey: .base_url),
                      model: fields.decode(String.self, forKey: .model),
                      format: fields.decodeIfPresent(APIFormat.self, forKey: .api_format) ?? .chat,
                      reasoning: fields.decodeIfPresent(Bool.self, forKey: .reasoning) ?? false,
                      style: fields.decodeIfPresent(ThinkingStyle.self, forKey: .thinking_style) ?? .auto)
    }

    static let profiles = "Retongue.serviceModels"
    static func saved(_ defaults: UserDefaults = .standard) -> [ServiceSettings] {
        guard let data = defaults.data(forKey: profiles) else { return [] }
        return (try? JSONDecoder().decode([ServiceSettings].self, from: data)) ?? []
    }

    func remember(_ defaults: UserDefaults = .standard) {
        let profiles = [self] + Self.saved(defaults).filter { $0.credentialID != credentialID }
        defaults.set(try? JSONEncoder().encode(profiles), forKey: Self.profiles)
    }
}

/// This form contains the unsaved secret and must never be encoded.
struct ServiceDraft {
    enum Provider: String, CaseIterable {
        case deepSeek = "DeepSeek"
        case openAI = "OpenAI"
        case claude = "Claude · Anthropic"
        case gemini = "Gemini · Google"
        case kimi = "Kimi · 月之暗面"
        case qwen = "通义千问 · 阿里云百炼"
        case glm = "GLM · 智谱"
        case doubao = "豆包 · 火山方舟"
        case silicon = "硅基流动"
        case router = "OpenRouter"
        case custom = "自定义"

        var preset: ServiceSettings {
            let model = models.first?.id ?? ""
            return switch self {
            case .deepSeek: .init(model: model)
            case .openAI: .init(address: "https://api.openai.com/v1", model: model)
            case .claude: .init(address: "https://api.anthropic.com/v1", model: model, format: .messages)
            case .gemini: .init(address: "https://generativelanguage.googleapis.com/v1beta", model: model, format: .gemini)
            case .qwen: .init(address: "https://dashscope.aliyuncs.com/compatible-mode/v1", model: model)
            case .kimi: .init(address: "https://api.moonshot.cn/v1", model: model)
            case .glm: .init(address: "https://open.bigmodel.cn/api/paas/v4", model: model)
            case .doubao: .init(address: "https://ark.cn-beijing.volces.com/api/v3", model: model)
            case .silicon: .init(address: "https://api.siliconflow.cn/v1", model: model)
            case .router: .init(address: "https://openrouter.ai/api/v1", model: model)
            case .custom: .init(address: "", model: "")
            }
        }
    }

    private(set) var provider: Provider
    private(set) var address: String
    private(set) var format: APIFormat
    var models: ModelMenu
    var model: String { models.id }
    var reasoning: Bool
    var style: ThinkingStyle
    var key = ""
    var revealed = false
    var canReason: Bool {
        let id = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !id.isEmpty && !(id.hasPrefix("gpt-4") || id.hasPrefix("openai/gpt-4") ||
            id.hasPrefix("gpt-3.5") || id.hasPrefix("gemini-2.0") || id.hasPrefix("claude-3-5"))
    }
    var config: ServiceSettings {
        .init(address: address, model: model, format: format, reasoning: reasoning && canReason, style: style)
    }

    init(config: ServiceSettings) {
        provider = Provider.allCases.first { $0.preset.credentialID == config.credentialID } ?? .custom
        address = config.base_url
        models = ModelMenu(provider: provider, format: config.api_format, savedID: config.model)
        format = config.api_format
        reasoning = config.reasoning
        style = config.thinking_style
    }

    mutating func switchTo(_ provider: Provider, saved: [ServiceSettings]) {
        let preset = provider.preset
        self = ServiceDraft(config: saved.first { $0.credentialID == preset.credentialID } ?? preset)
    }

    mutating func editAddress(_ value: String) {
        guard address != value else { return }
        let previous = config.credentialID
        address = value
        if previous != config.credentialID {
            models = ModelMenu(provider: provider, format: format)
            reasoning = false
            style = .auto
        }
        key = ""
        revealed = false
    }

    mutating func editFormat(_ value: APIFormat) {
        guard format != value else { return }
        format = value
        models = ModelMenu(provider: provider, format: format)
        style = .auto
        key = ""
        revealed = false
        reasoning = false
    }

    mutating func restorePreferences(_ saved: [ServiceSettings]) {
        let identity = config.credentialID
        guard let profile = saved.first(where: { $0.credentialID == identity }) else { return }
        models = ModelMenu(provider: provider, format: format, savedID: profile.model)
        reasoning = profile.reasoning
        style = profile.thinking_style
    }

    mutating func restore(_ secret: String?, address: String) {
        guard address == config.credentialID, key.isEmpty else { return }
        key = secret ?? ""
        revealed = false
    }
}
