import Foundation
import Translation

@main
struct RetongueTranslationChecks {
    static func main() async throws {
        guard #available(macOS 26.0, *) else {
            print("Apple Translation self-check requires macOS 26 or later")
            exit(2)
        }
        let source = Locale.Language(identifier: "zh-Hans")
        let target = Locale.Language(identifier: "en")
        let status = await LanguageAvailability().status(from: source, to: target)

        switch status {
        case .installed:
            let session = TranslationSession(installedSource: source, target: target)
            let response = try await session.translate("你好，很高兴认识你。")
            let reverseSession = TranslationSession(installedSource: target, target: source)
            let reverseResponse = try await reverseSession.translate("Hello, nice to meet you.")
            guard response.targetText.range(of: "[A-Za-z]", options: .regularExpression) != nil,
                  reverseResponse.targetText.range(of: "[\\p{Han}]", options: .regularExpression) != nil else {
                print("Apple Translation returned an unexpected script")
                exit(1)
            }
            print("Retongue Translation checks passed in both directions")
        case .supported:
            print("Retongue Translation models are supported but not installed")
            exit(2)
        case .unsupported:
            print("Retongue Translation language pair is unsupported")
            exit(1)
        @unknown default:
            print("Retongue Translation status is unknown")
            exit(1)
        }
    }
}
