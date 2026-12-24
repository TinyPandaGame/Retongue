import XCTest
import RetongueCore
import RetongueRime
@testable import RetongueIME

@MainActor
final class LanguageSwitchTests: XCTestCase {
    func testAllPairsSwapAndPersist() async throws {
        let suite = "RetongueTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(LanguagePair.load(defaults), LanguagePair())
        XCTAssertEqual(InputLanguage.allCases.count, 4)
        for a in InputLanguage.allCases {
            for b in InputLanguage.allCases {
                let pair = LanguagePair(source: a, target: b)
                pair.save(defaults)
                XCTAssertEqual(LanguagePair.load(defaults), pair)
                XCTAssertEqual(pair.swapped.swapped, pair)
                XCTAssertEqual(pair.swapped.source, b)
                XCTAssertEqual(pair.direct, a == b)
                let row = try XCTUnwrap(PreviewRow(sample(), snapshot: nil, maxWidth: 440, dark: false, pair: pair))
                XCTAssertEqual(row.items.first?.text.string, pair.label)
            }
        }
    }

    private func sample() -> InlineComposition {
        var state = InlineComposition()
        state.select("測試", reading: "")
        let id = state.begin()
        state.receive("測試\nTest", final: true, revision: id)
        return state
    }

    func testScriptSwitchPreservesNumbersAndDoesNotNeedCloud() async {
        let pair = LanguagePair(source: .simplified, target: .traditional)
        XCTAssertEqual(pair.convertScript("汉语测试 v2.3"), "漢語測試 v2.3")
        XCTAssertEqual(pair.swapped.convertScript("漢語測試 v2.3"), "汉语测试 v2.3")
        XCTAssertNil(LanguagePair().convertScript("测试"))
        XCTAssertEqual(LanguagePair(source: .cantonese, target: .english).label, "粤 → 英")
    }

    func testCorrectionPreservesSourceScriptAndLanguage() async {
        let toYue = LanguagePair(source: .simplified, target: .cantonese)
        XCTAssertEqual(toYue.preview("我還沒吃飯\n我仲未食飯", original: "我还没吃饭"), "我还没吃饭\n我仲未食飯")
        XCTAssertEqual(toYue.preview("我晚點到\n我會遲啲到", original: "我玩点到"), "我晚点到\n我會遲啲到")
        XCTAssertEqual(toYue.swapped.preview("我还没吃饭\n我还没吃饭", original: "我仲未食飯"), "我仲未食飯\n我还没吃饭")
        XCTAssertEqual(toYue.preview("bad", original: "错"), "bad")
        XCTAssertEqual(LanguagePair().preview("我晚点到\nLater", original: "我玩点到"), "我晚点到\nLater")
    }

    func testShortcutTargetsAndSavedModels() async throws {
        let pair = LanguagePair()
        XCTAssertEqual(pair.shortcut(0)?.source, .cantonese)
        XCTAssertEqual(pair.shortcut(0)?.shortcut(0)?.source, .simplified)
        XCTAssertEqual([1, 2, 3, 4].compactMap { pair.shortcut($0)?.target },
                       [.simplified, .cantonese, .english, .traditional])
        let suite = "RetongueTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let custom = ServiceSettings(address: "https://example.org/v1/", model: "test-model")
        custom.remember(defaults)
        ServiceSettings(model: "saved-model").remember(defaults)
        ServiceSettings(model: "updated-model").remember(defaults)
        let profiles = ServiceSettings.saved(defaults)
        XCTAssertEqual(profiles.count, 2)
        XCTAssertEqual(profiles.last, custom)
        var draft = ServiceDraft(config: custom)
        draft.switchTo(.deepSeek, saved: profiles)
        XCTAssertEqual(draft.model, "updated-model")
    }

    func testServiceSwitchAndCredentialIsolation() async throws {
        let service = TranslationService()
        let primary = ServiceSettings()
        let secondary = ServiceDraft.Provider.openAI.preset
        XCTAssertNil(service.apply(primary, key: "fixture-A", save: false))
        let first = await service.savedKey(for: primary.base_url)
        XCTAssertEqual(first, "fixture-A")
        XCTAssertNotNil(service.apply(secondary, key: "", save: false))
        XCTAssertNotNil(service.apply(.init(address: "https://example.org/fixture-A"), key: "fixture-A", save: false))
        XCTAssertNotNil(service.apply(.init(model: "fixture-A"), key: "fixture-A", save: false))
        XCTAssertEqual(service.settings, primary)
        XCTAssertNil(service.apply(secondary, key: "fixture-B", save: false))
        let second = await service.savedKey(for: secondary.base_url)
        XCTAssertEqual(second, "fixture-B")
        var draft = ServiceDraft(config: secondary)
        draft.key = second ?? ""
        draft.revealed = true
        draft.switchTo(.deepSeek, saved: [primary, secondary])
        draft.restore(first, address: primary.base_url)
        draft.restore(second, address: secondary.base_url)
        XCTAssertEqual(draft.key, "fixture-A")
        XCTAssertFalse(draft.revealed)
    }

    func testAddressChangeNeverCarriesOrRevealsCredential() async throws {
        var draft = ServiceDraft(config: ServiceSettings())
        draft.key = "fixture"
        draft.revealed = true
        draft.switchTo(.openAI, saved: [])
        XCTAssertFalse(draft.revealed)
        XCTAssertTrue(draft.key.isEmpty)
        XCTAssertEqual(draft.config.base_url, "https://api.openai.com/v1")
        draft.key = "second-fixture"
        draft.editAddress("https://example.org/v1")
        XCTAssertTrue(draft.key.isEmpty)
        draft.revealed = true
        draft.restore("loaded", address: ServiceSettings.deepSeek)
        XCTAssertTrue(draft.key.isEmpty)
        draft.restore("loaded", address: draft.config.base_url)
        XCTAssertEqual(draft.key, "loaded")
        XCTAssertFalse(draft.revealed)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(draft.config), as: UTF8.self).contains("loaded"))
    }
}
