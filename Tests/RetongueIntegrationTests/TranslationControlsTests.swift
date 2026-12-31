import XCTest
import SwiftUI
import RetongueCore
@testable import RetongueIME

@MainActor
final class TranslationControlsTests: XCTestCase {
    func testSwitchRestoresTargetAndNeverOverridesSameLanguage() async throws {
        let suite = "Retongue.Switch." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = TranslationService(preferences: defaults)
        XCTAssertTrue(service.translationEnabled)
        for source in InputLanguage.allCases {
            for target in InputLanguage.allCases {
                let pair = LanguagePair(source: source, target: target)
                service.chooseLocal(pair: pair, save: false)
                XCTAssertEqual(service.inputDirection, pair)
                let version = service.version
                service.setTranslationEnabled(false)
                XCTAssertGreaterThan(service.version, version)
                XCTAssertEqual(service.inputDirection, LanguagePair(source: source, target: source))
                XCTAssertEqual(service.direction, pair)
                XCTAssertFalse(service.allowsTranslation)
                XCTAssertFalse(TranslationService(preferences: defaults).translationEnabled)
                service.setTranslationEnabled(true)
                XCTAssertEqual(service.inputDirection, pair)
                XCTAssertEqual(service.allowsTranslation, source != target)
            }
        }
    }

    func testDisabledOrSameLanguageDoesNotStartTranslation() async throws {
        let service = TranslationService(local: LocalTranslation(status: { _ in .installed },
            translate: { _, _ in XCTFail("Unexpected local translation"); return "" }))
        service.chooseLocal(pair: LanguagePair(), save: false)
        let session = try XCTUnwrap(service.session())
        service.setTranslationEnabled(false)
        session.translate(text: "示例", reading: "") { _, _, _ in XCTFail("Disabled") }
        session.translate(text: "示例", reading: "", polish: true) { _, _, _ in XCTFail("Disabled polish") }
        XCTAssertNil(session.currentRoute)
        let same = LanguagePair(source: .simplified, target: .simplified)
        service.chooseLocal(pair: same, save: false)
        service.setTranslationEnabled(true)
        XCTAssertTrue(session.setLanguages(same))
        session.translate(text: "示例", reading: "") { _, _, _ in XCTFail("Same language") }
        await Task.yield()
        XCTAssertNil(session.currentRoute)
    }

    func testSelectionCardFitsContentAndCapsLongResults() async {
        func size(_ result: String?, detail: String = "DeepSeek · 日常沟通", hint: String? = nil) -> CGSize {
            let card = SelectionCard(title: "简 → 英", detail: detail, result: result,
                working: result == nil, available: CGSize(width: 800, height: 600), hint: hint, cancel: {}, confirm: {})
            return NSHostingView(rootView: card).fittingSize
        }
        let short = size("I'm running late.")
        let long = size(String(repeating: "A fairly long sentence. ", count: 100))
        XCTAssertLessThanOrEqual(short.width, 300)
        XCTAssertLessThan(short.height, 140)
        XCTAssertGreaterThan(short.height, 70)
        XCTAssertLessThan(size(nil).height, short.height)
        XCTAssertGreaterThan(size("One\nTwo\nThree").height, short.height)
        XCTAssertGreaterThan(size("Hi", hint: "可以在设置里关闭全选自动翻译。").height, short.height)
        XCTAssertGreaterThan(long.width, short.width)
        XCTAssertLessThanOrEqual(long.width, 424)
        XCTAssertGreaterThan(long.height, short.height)
        XCTAssertLessThan(long.height, 390)
    }
}
