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
        guard let resources = Bundle.main.resourceURL,
              let controller = Bundle.main.object(forInfoDictionaryKey: "InputMethodServerControllerClass") as? String,
              NSClassFromString(controller) == RetongueInputController.self else { throw Failure.missingRuntime }
        let runtime = try RimeRuntime(
            sharedDataDirectory: resources.appendingPathComponent("Rime"),
            userDataDirectory: isolated)
        let service = TranslationService()
        guard let session = service.session() else { throw Failure.missingRuntime }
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
        #if arch(arm64)
        let cpu = "arm64"
        #else
        let cpu = "x86_64"
        #endif
        print("Retongue \(cpu) OK: Swift, Rust, Rime, 4 onboarding samples, 16 directions")
    }

    private enum Failure: Error { case missingRuntime, badCandidate, badLanguage }
}
