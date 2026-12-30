import Foundation
import CDsime

/// Stable identifiers shared with the translation core. No text is stored here.
enum TranslationScene: String, CaseIterable {
    case daily
    case game
    case formal
    case banter

    var preset: String {
        guard let value = ds_scene_preset(rawValue) else { return hint }
        defer { ds_string_free(value) }
        return String(cString: value)
    }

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

/// Only preferences explicitly edited in Settings are stored. Never cache composed text here.
struct SceneStyles: Equatable {
    private static let preference = "Retongue.sceneStyles"
    private var changes: [String: String] = [:]

    static func load(_ defaults: UserDefaults = .standard) -> Self {
        var result = Self()
        let saved = defaults.dictionary(forKey: preference)
        for scene in TranslationScene.allCases {
            if let value = saved?[scene.rawValue] as? String { result[scene] = value }
        }
        return result
    }

    func save(_ defaults: UserDefaults = .standard) {
        if changes.isEmpty { defaults.removeObject(forKey: Self.preference) }
        else { defaults.set(changes, forKey: Self.preference) }
    }

    static func valid(_ value: String) -> Bool {
        !value.isEmpty && value.utf16.count <= 500 && !value.utf8.contains(0)
    }

    func contains(secret: String) -> Bool {
        secret.count >= 8 && changes.values.contains { $0.contains(secret) }
    }

    subscript(scene: TranslationScene) -> String {
        get { changes[scene.rawValue] ?? "" }
        set {
            let value = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.valid(value) else { return }
            changes[scene.rawValue] = value == scene.preset ? nil : value
        }
    }
}
