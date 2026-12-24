import Foundation

public enum InputLanguage: String, CaseIterable, Codable, Sendable {
    case simplified = "zh-Hans", traditional = "zh-Hant", english = "en", cantonese = "yue-Hant-HK"

    public var name: String {
        switch self {
        case .simplified: "简体中文"
        case .traditional: "繁体中文"
        case .english: "英文"
        case .cantonese: "粤语"
        }
    }

    public var keyboard: String {
        switch self {
        case .simplified, .traditional: "拼音"
        case .english: "英文直输"
        case .cantonese: "粤拼"
        }
    }

    public var abbreviation: String {
        switch self {
        case .simplified: "简"
        case .traditional: "繁"
        case .english: "英"
        case .cantonese: "粤"
        }
    }
}

public struct LanguagePair: Equatable, Codable, Sendable {
    public var source: InputLanguage
    public var target: InputLanguage

    public init(source: InputLanguage = .simplified, target: InputLanguage = .english) {
        self.source = source
        self.target = target
    }

    public var label: String { "\(source.abbreviation) → \(target.abbreviation)" }
    public var direct: Bool { source == target }
    public var swapped: Self { .init(source: target, target: source) }
    public var localScript: Bool {
        (source == .simplified && target == .traditional) || (source == .traditional && target == .simplified)
    }

    public func convertScript(_ text: String) -> String? {
        guard localScript else { return nil }
        let transform = StringTransform(source == .traditional ? "Hant-Hans" : "Hans-Hant")
        return text.applyingTransform(transform, reverse: false)
    }

    /// Keep a source-side correction separate from a provider's accidental
    /// translation of the first line. The editable selection never changes.
    public func preview(_ response: String, original: String) -> String {
        guard let newline = response.firstIndex(of: "\n") else { return response }
        let first = String(response[..<newline])
        let second = response[response.index(after: newline)...]
        guard !first.isEmpty, !second.isEmpty, first != original else { return response }
        let corrected: String
        if source == .english || (target != .english && first == second) {
            corrected = original
        } else if target != .english && !localScript {
            let transform = StringTransform(source == .simplified ? "Hant-Hans" : "Hans-Hant")
            let converted = first.applyingTransform(transform, reverse: false) ?? first
            // An entire Mandarin paraphrase is not a Jyutping correction.
            corrected = source == .cantonese && converted != first ? original : converted
        } else {
            corrected = first
        }
        return corrected + "\n" + second
    }

    public func shortcut(_ digit: Int) -> LanguagePair? {
        var result = self
        switch digit {
        case 0: result.source = source == .cantonese ? .simplified : .cantonese
        case 1: result.target = .simplified
        case 2: result.target = .cantonese
        case 3: result.target = .english
        case 4: result.target = .traditional
        default: return nil
        }
        return result
    }

    private static let preference = "Retongue.languagePair"
    public static func load(_ defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: preference),
              let result = try? JSONDecoder().decode(Self.self, from: data) else { return .init() }
        return result
    }

    public func save(_ defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.preference)
    }
}
