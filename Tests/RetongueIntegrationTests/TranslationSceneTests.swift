import XCTest
import RetongueCore
@testable import RetongueIME

@MainActor
final class TranslationSceneTests: XCTestCase {
    func testEditingAndRestoringOnePresetDoesNotChangeOthers() throws {
        let suite = "RetongueSceneStyles." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var styles = SceneStyles.load(defaults)
        XCTAssertEqual(Set(TranslationScene.allCases.map(\.preset)).count, 4)
        for scene in TranslationScene.allCases {
            XCTAssertEqual(styles[scene], "")
            styles[scene] = scene.preset + "\n偏好短句"
        }
        styles.save(defaults)
        var draft = SceneStyles.load(defaults)
        XCTAssertEqual(styles, draft)
        draft[.formal] = "  简短明确  "
        XCTAssertEqual(draft[.formal], "简短明确")
        XCTAssertNotEqual(draft, SceneStyles.load(defaults))
        draft[.formal] = String(repeating: "字", count: 501)
        XCTAssertEqual(draft[.formal], "简短明确")
        draft[.formal] = TranslationScene.formal.preset
        draft.save(defaults)
        let restored = SceneStyles.load(defaults)
        XCTAssertEqual(restored[.formal], "")
        XCTAssertEqual(restored[.game], styles[.game])
        XCTAssertEqual(restored[.daily], styles[.daily])
        XCTAssertEqual(restored[.banter], styles[.banter])
    }

    func testSameSceneStyleChangeInvalidatesSessionAndRejectsCredential() throws {
        let service = TranslationService()
        let session = try XCTUnwrap(service.session())
        let previous = service.version
        var styles = SceneStyles()
        styles[.daily] = "使用简短句子"
        let preset = ServiceDraft.Provider.claude.preset
        XCTAssertNil(service.apply(preset, key: "test-fixture", save: false, styles: styles))
        XCTAssertGreaterThan(service.version, previous)
        XCTAssertTrue(session.setLanguages(service.direction))
        XCTAssertEqual(service.styles[.daily], "使用简短句子")
        styles[.game] = "test-fixture"
        XCTAssertNotNil(service.apply(preset, key: "test-fixture", save: false, styles: styles))
        XCTAssertEqual(service.styles[.game], "")
    }

    func testPreferencesDefaultAndRoundTrip() throws {
        let suite = "RetongueScenes." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(TranslationScene.load(defaults), .daily)
        XCTAssertEqual(TranslationScene.allCases.map(\.rawValue), ["daily", "game", "formal", "banter"])
        XCTAssertEqual(TranslationScene.allCases.map(\.title), ["日常沟通", "游戏用语", "正式场合", "轻松调侃"])
        for scene in TranslationScene.allCases {
            scene.save(defaults)
            XCTAssertEqual(TranslationScene.load(defaults), scene)
        }
        defaults.set("unknown", forKey: "Retongue.translationScene")
        XCTAssertEqual(TranslationScene.load(defaults), .daily)
    }

    func testBothPreviousGamePreferencesMigrateToOneScene() throws {
        let suite = "RetongueScenes." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "Retongue.translationScene"
        for old in ["game_ui", "game_dialogue"] {
            defaults.set(old, forKey: key)
            XCTAssertEqual(TranslationScene.load(defaults).rawValue, "game")
            XCTAssertEqual(defaults.string(forKey: key), "game")
            XCTAssertEqual(TranslationScene.load(defaults).title, "游戏用语")
        }
    }

    func testSwitchPreservesProviderAndDirectionAndClearsAlternatives() throws {
        let service = TranslationService()
        let pair = LanguagePair(source: .cantonese, target: .english)
        let provider = ServiceDraft.Provider.claude.preset
        XCTAssertNil(service.apply(provider, key: "fixture", save: false, pair: pair, scene: .banter))
        let session = try XCTUnwrap(service.session())
        let previous = service.version
        service.selectScene(.banter, save: false)
        XCTAssertEqual(service.version, previous)
        service.selectScene(.formal, save: false)
        XCTAssertGreaterThan(service.version, previous)
        XCTAssertEqual(service.scene, .formal)
        XCTAssertEqual(service.settings, provider)
        XCTAssertEqual(service.direction, pair)
        XCTAssertTrue(service.hasKey)
        XCTAssertNil(session.cached(1))
        XCTAssertNotNil(service.apply(provider, key: "", save: false, scene: .game))
        XCTAssertEqual(service.scene, .formal)
        for scene in TranslationScene.allCases {
            service.selectScene(scene, save: false)
            XCTAssertTrue(session.setLanguages(pair))
        }
    }

    func testSwitchDropsInFlightCallbackAndCannotRegenerateOldScene() async throws {
        // The no-key failure is delivered asynchronously through the same FFI
        // callback as a cloud result, without starting a real network request.
        let service = TranslationService()
        let session = try XCTUnwrap(service.session())
        let stale = expectation(description: "old scene must not be delivered")
        stale.isInverted = true
        session.start(text: "重试", reading: "chong shi") { _, _, _ in stale.fulfill() }
        service.selectScene(.game, save: false)
        await fulfillment(of: [stale], timeout: 0.15)
        var rejected = false
        session.start(text: "重试", reading: "chong shi", alternative: true) { value, final, failed in
            rejected = final && failed && value.contains("重新翻译")
        }
        XCTAssertTrue(rejected)
        let fresh = expectation(description: "next scene accepts fresh input")
        session.start(text: "重试", reading: "chong shi") { value, final, failed in
            XCTAssertTrue(final && failed && value.contains("API key"))
            fresh.fulfill()
        }
        await fulfillment(of: [fresh], timeout: 1)
    }

    func testLocalAndDirectRoutesNeverGoOnlineForScene() async throws {
        let service = TranslationService(local: LocalTranslation(status: { _ in .installed },
            translate: { text, _ in XCTAssertEqual(text, "再来一次"); return "Again" }))
        XCTAssertNil(service.apply(.init(), key: "fixture", save: false))
        service.chooseLocal(pair: LanguagePair(), save: false)
        service.selectScene(.game, save: false)
        let route = await service.route(for: LanguagePair())
        XCTAssertEqual(route, .apple)
        for target in [InputLanguage.simplified, .traditional] {
            let route = await service.route(for: .init(source: .simplified, target: target))
            XCTAssertEqual(route, .builtIn)
        }
        let session = try XCTUnwrap(service.session())
        let result = expectation(description: "Apple received original text only")
        session.translate(text: "再来一次", reading: "") { value, final, failed in
            XCTAssertTrue(final && !failed && value == "再来一次\nAgain")
            result.fulfill()
        }
        await fulfillment(of: [result], timeout: 1)
        XCTAssertTrue(service.prefersApple)
    }
}
