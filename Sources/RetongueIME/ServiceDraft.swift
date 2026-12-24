import Foundation

/// Each HTTPS endpoint owns its own model preference and Keychain entry.
/// This form is intentionally not Codable.
struct ServiceDraft {
    enum Provider: String, CaseIterable {
        case deepSeek = "DeepSeek"
        case openAI = "OpenAI"
        case custom = "自定义"

        var preset: ServiceSettings {
            switch self {
            case .deepSeek: .init()
            case .openAI: .init(address: "https://api.openai.com/v1", model: "gpt-4.1-mini")
            case .custom: .init(address: "", model: "")
            }
        }
    }

    private(set) var provider: Provider
    private(set) var address: String
    var model: String
    var key = ""
    var revealed = false
    var config: ServiceSettings { .init(address: address, model: model) }

    init(config: ServiceSettings) {
        provider = Provider.allCases.first { $0.preset.base_url == config.base_url } ?? .custom
        address = config.base_url
        model = config.model
    }

    mutating func switchTo(_ provider: Provider, saved: [ServiceSettings]) {
        self = ServiceDraft(config: saved.first { $0.base_url == provider.preset.base_url } ?? provider.preset)
    }

    mutating func editAddress(_ value: String) {
        guard address != value else { return }
        address = value
        key = ""
        revealed = false
    }

    mutating func restore(_ secret: String?, address: String) {
        guard address == config.base_url, key.isEmpty else { return }
        key = secret ?? ""
        revealed = false
    }
}

extension ServiceSettings {
    static let profiles = "Retongue.serviceModels"

    static func saved(_ defaults: UserDefaults = .standard) -> [ServiceSettings] {
        guard let data = defaults.data(forKey: profiles) else { return [] }
        return (try? JSONDecoder().decode([ServiceSettings].self, from: data)) ?? []
    }

    func remember(_ defaults: UserDefaults = .standard) {
        let profiles = [self] + Self.saved(defaults).filter { $0.base_url != base_url }
        defaults.set(try? JSONEncoder().encode(profiles), forKey: Self.profiles)
    }
}
