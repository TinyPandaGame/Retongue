import Foundation
import RetongueCore
import RetongueRime

/// A release smoke test. No IMK registration, host document, Keychain or network.
@MainActor
enum RuntimeCheck {
    static func run() throws {
        let fm = FileManager.default
        let isolated = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: isolated, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: isolated) }
        guard let controller = Bundle.main.object(forInfoDictionaryKey: "InputMethodServerControllerClass") as? String,
              NSClassFromString(controller) == RetongueInputController.self else { throw Failure.missingRuntime }
        let runtime = try AppEnvironment.prepareRuntime(userData: isolated)
        let mixed = InlineInput(engine: try RimeEngine(runtime: runtime))
        for code in "wozaiyong GitHub xiedaima ".utf8 {
            guard mixed.key(Int32(code)) == .render else { throw Failure.badCandidate }
        }
        guard mixed.state.original == "我在用GitHub写代码", mixed.state.phase == .paused,
              mixed.state.reading == "wozaiyong xiedaima", mixed.key(RimeKey.return) == .translate,
              mixed.finish(original: true) == "我在用GitHub写代码", mixed.finish() == nil
        else { throw Failure.badCandidate }
        for code in "wozaiyongGitHubxiedaima".utf8 {
            guard mixed.key(Int32(code)) == .render, mixed.state.phase == .choosing else {
                throw Failure.badCandidate
            }
        }
        guard mixed.key(RimeKey.return) == .translate,
              mixed.state.reading == "wozaiyong xiedaima",
              mixed.finish(original: true) == "我在用GitHub写代码" else { throw Failure.badCandidate }
        for code in "nihao you".utf8 {
            guard mixed.key(Int32(code)) == .render else { throw Failure.badCandidate }
        }
        guard mixed.snapshot?.spelling == "you", mixed.key(RimeKey.tab) == .render,
              mixed.state.phase == .paused, mixed.state.original == "你好you" else { throw Failure.badCandidate }
        for code in "ceshi ".utf8 {
            guard mixed.key(Int32(code)) == .render else { throw Failure.badCandidate }
        }
        guard mixed.state.phase == .paused, mixed.state.reading == "nihao ceshi",
              mixed.key(RimeKey.return) == .translate,
              mixed.finish(original: true) == "你好you测试" else { throw Failure.badCandidate }
        for code in "wozaiyong".utf8 {
            guard mixed.key(Int32(code)) == .render else { throw Failure.badCandidate }
        }
        guard InlinePaste.isSystemEdit(9, [.command]), InlinePaste.isSystemEdit(8, [.command]),
              InlinePaste.matches(9, [.control, .option]),
              !InlinePaste.matches(9, [.command, .shift]), !InlinePaste.matches(8, [.command]),
              mixed.paste("TinyBox") else { throw Failure.badCandidate }
        for code in "xiedaima ".utf8 {
            guard mixed.key(Int32(code)) == .render else { throw Failure.badCandidate }
        }
        guard mixed.state.phase == .paused, mixed.state.reading == "wozaiyong xiedaima",
              mixed.key(RimeKey.return) == .translate,
              mixed.finish(original: true) == "我在用TinyBox写代码" else { throw Failure.badCandidate }
        let service = TranslationService()
        guard let session = service.session() else { throw Failure.missingRuntime }
        guard SettingsProvider(service: service) == .unconfigured,
              LanguagePackEstimate(for: LanguagePair())?.downloadMB == 673,
              LanguagePackConsent().requested == nil,
              TranslationRoute.resolve(local: .installed, hasKey: false) == .apple,
              TranslationRoute.resolve(local: .unsupported, hasKey: true) == .cloud(fallback: true),
              TranslationRoute.resolve(local: .unsupported, hasKey: false) == .unavailable(.unsupported),
              TranslationRoute.resolve(local: .olderSystem, hasKey: true) == .cloud(fallback: true),
              TranslationRoute.resolve(local: .download, hasKey: true) == .unavailable(.download),
              TranslationRoute.resolve(local: .unknown, hasKey: true) == .unavailable(.unknown)
        else { throw Failure.badService }
        for source in InputLanguage.allCases {
            let direct = LanguagePair(source: source, target: source)
            let sample = try direct.example(engine: RimeEngine(runtime: runtime))
            let expected: String
            switch source {
            case .simplified: expected = "测试"
            case .traditional: expected = "測試"
            case .cantonese: expected = "唔使急"
            case .english: expected = "Hello!"
            }
            guard sample.text == expected,
                  sample.reading == (source == .english ? "" : direct.exampleKeys) else {
                throw Failure.badCandidate
            }
            for target in InputLanguage.allCases {
                let pair = LanguagePair(source: source, target: target)
                guard session.setLanguages(pair) else { throw Failure.badLanguage }
                if pair.localScript {
                    guard pair.convertScript(sample.text) == (target == .traditional ? "測試" : "测试")
                    else { throw Failure.badCandidate }
                }
            }
        }
        for scene in TranslationScene.allCases {
            service.selectScene(scene, save: false)
            guard session.setLanguages(LanguagePair()) else { throw Failure.badService }
        }
        // Exercise the Swift-to-Rust configuration bridge in the shipped binary.
        // Use a temporary in-memory value only. Never start a network request.
        for format in APIFormat.allCases {
            for reasoning in [false, true] {
                let profile = ServiceSettings(address: "https://example.invalid/v1",
                    model: "sample", format: format, reasoning: reasoning)
                guard service.apply(profile, key: UUID().uuidString, save: false) == nil,
                      service.settings == profile else { throw Failure.badService }
            }
        }
        var modelCount = 0
        for provider in ServiceDraft.Provider.allCases where provider != .custom {
            var draft = ServiceDraft(config: provider.preset)
            guard draft.models.options.count > 1, draft.model == draft.models.options.first?.id
            else { throw Failure.badService }
            for item in draft.models.options {
                draft.models.selection = .listed(item.id)
                guard service.apply(draft.config, key: UUID().uuidString, save: false) == nil,
                      SettingsProvider(service: service) == .cloud(provider),
                      service.settings.model == item.id, service.settings.credentialID == provider.preset.credentialID
                else { throw Failure.badService }
                modelCount += 1
            }
        }
        #if arch(arm64)
        let cpu = "arm64"
        #else
        let cpu = "x86_64"
        #endif
        print("Retongue \(cpu) OK: Swift, Rust, Rime, mixed input, 4 onboarding samples, 16 directions, \(TranslationScene.allCases.count) scenes, 4 API formats × 2 reasoning settings, \(modelCount) model choices, local and cloud routes")
    }

    private enum Failure: Error { case missingRuntime, badCandidate, badLanguage, badService }
}
