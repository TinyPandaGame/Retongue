import Foundation

/// Stable identifiers shared with the translation core. No text is stored here.
enum TranslationScene: String, CaseIterable {
    case daily
    case game
    case formal
    case banter

    var title: String {
        switch self {
        case .daily: "日常沟通"
        case .game: "游戏用语"
        case .formal: "正式场合"
        case .banter: "轻松调侃"
        }
    }

    var hint: String {
        switch self {
        case .daily: "通用自然意译，保留原来的语气"
        case .game: "界面简洁地道，对白贴合角色和情绪"
        case .formal: "措辞严谨，适合邮件和商务沟通"
        case .banter: "用俚语和反讽，保留原文的粗口和玩笑尺度"
        }
    }

    private static let preference = "Retongue.translationScene"

    static func load(_ defaults: UserDefaults = .standard) -> Self {
        guard let value = defaults.string(forKey: preference) else { return .daily }
        if value == "game_ui" || value == "game_dialogue" {
            Self.game.save(defaults)
            return .game
        }
        return Self(rawValue: value) ?? .daily
    }

    func save(_ defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.preference)
    }
}
