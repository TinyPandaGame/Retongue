import XCTest
import RetongueCore
@testable import RetongueIME

@MainActor
final class LocalTranslationTests: XCTestCase {
    func testLanguageManagerOpensTranslationAndFallsBackToLanguageAndRegion() {
        var opened: [String] = []
        let pane = "x-apple.systempreferences:com.apple.Localization-Settings.extension"
        XCTAssertTrue(LanguagePackSettings.open { opened.append($0.absoluteString); return true })
        XCTAssertEqual(opened, [pane + "?translation"])
        opened.removeAll()
        XCTAssertTrue(LanguagePackSettings.open { url in
            opened.append(url.absoluteString)
            return url.query == nil
        })
        XCTAssertEqual(opened, [pane + "?translation", pane])
        XCTAssertFalse(LanguagePackSettings.open { _ in false })
    }

    func testRemovalIsDetectedWithoutRedownloadingOrSendingText() async {
        var state = LocalAvailability.installed
        let service = TranslationService(local: LocalTranslation(status: { _ in state },
            translate: { _, _ in XCTFail("No automatic translation"); return "" }))
        let pair = LanguagePair()
        XCTAssertNil(service.apply(ServiceDraft.Provider.claude.preset, key: "test-only", save: false))
        service.chooseLocal(pair: pair, save: false)
        let before = await service.route(for: pair)
        XCTAssertEqual(before, .apple)
        state = .download
        let after = await service.route(for: pair)
        XCTAssertEqual(after, .unavailable(.download))
        XCTAssertTrue(service.prefersApple && service.hasKey)
    }

    func testUnconfiguredAndKeyedDefaultsDoNotProbeApple() async throws {
        let service = TranslationService(local: LocalTranslation(status: { _ in
            XCTFail("Apple availability must not be queried until explicitly selected")
            return .download
        }, translate: { _, _ in XCTFail("Unexpected Apple session"); return "" }))
        let pair = LanguagePair()
        let unconfigured = await service.route(for: pair)
        XCTAssertEqual(unconfigured, .needsService)
        XCTAssertEqual(SettingsProvider(service: service), .unconfigured)
        XCTAssertFalse(service.prefersApple)
        let session = try XCTUnwrap(service.session())
        let prompt = expectation(description: "ask for a service, not a download")
        session.translate(text: "测试", reading: "") { message, last, error in
            XCTAssertTrue(last && error)
            XCTAssertTrue(message.contains("Apple") && message.contains("API key"))
            XCTAssertFalse(message.contains("下载"))
            prompt.fulfill()
        }
        await fulfillment(of: [prompt], timeout: 2)
        XCTAssertNil(service.apply(ServiceDraft.Provider.claude.preset, key: "test-only", save: false))
        let configured = await service.route(for: pair)
        XCTAssertEqual(configured, .cloud(fallback: false))
        XCTAssertEqual(SettingsProvider(service: service), .cloud(.claude))
        let direct = await service.route(for: .init(source: .simplified, target: .traditional))
        XCTAssertEqual(direct, .builtIn)
    }

    func testDownloadEstimatesAndConsentAreSpecificToSelectedPair() {
        let pair = LanguagePair()
        let traditional = LanguagePair(source: .english, target: .traditional)
        XCTAssertEqual(LanguagePackEstimate(for: pair), LanguagePackEstimate(for: pair.swapped))
        XCTAssertEqual(LanguagePackEstimate(for: pair)?.downloadMB, 673)
        XCTAssertEqual(LanguagePackEstimate(for: pair)?.installedMB, 1310)
        XCTAssertEqual(LanguagePackEstimate(for: traditional)?.downloadMB, 631)
        XCTAssertEqual(LanguagePackEstimate(for: traditional)?.installedMB, 1320)
        XCTAssertTrue(LanguagePackEstimate.summary(for: pair).contains("673 MB"))
        XCTAssertTrue(LanguagePackEstimate.summary(for: pair.swapped).contains("1.31 GB"))
        XCTAssertTrue(LanguagePackEstimate.summary(for: traditional).contains("1.32 GB"))
        XCTAssertNil(LanguagePackEstimate(for: .init(source: .cantonese, target: .english)))
        XCTAssertNil(LanguagePackEstimate(for: .init(source: .simplified, target: .traditional)))
        var consent = LanguagePackConsent()
        XCTAssertNil(consent.requested)
        consent.review(pair)
        XCTAssertNil(consent.requested)
        consent.cancel()
        consent.confirm(pair)
        XCTAssertNil(consent.requested)
        consent.review(pair)
        consent.confirm(traditional)
        XCTAssertNil(consent.requested)
        consent.review(pair)
        consent.confirm(pair)
        XCTAssertEqual(consent.requested, pair)
        consent.cancel()
        XCTAssertNil(consent.requested)
    }

    func testInstalledAppleLanguagePairsInInputSession() async throws {
        guard #available(macOS 26, *) else { throw XCTSkip("Requires a headless Apple session") }
        let service = TranslationService()
        service.chooseLocal(pair: LanguagePair(), save: false)
        let session = try XCTUnwrap(service.session())
        var tested = 0
        for language in [InputLanguage.simplified, .traditional] {
            let forward = LanguagePair(source: language, target: .english)
            for pair in [forward, forward.swapped] {
                guard await service.route(for: pair) == .apple else { continue }
                XCTAssertTrue(session.setLanguages(pair))
                let done = expectation(description: "Installed Apple translation \(pair.label)")
                let text = pair.source == .english ? "Good morning." : "早上好。"
                session.translate(text: text, reading: "", onRoute: { route in
                    XCTAssertEqual(route, .apple)
                }) { result, final, error in
                    XCTAssertTrue(final && !error)
                    XCTAssertTrue(result.hasPrefix(text + "\n"))
                    let translated = String(result.dropFirst(text.count + 1))
                    let pattern = pair.target == .english ? "[A-Za-z]" : "[\\p{Han}]"
                    XCTAssertTrue(translated.range(of: pattern, options: .regularExpression) != nil)
                    done.fulfill()
                }
                await fulfillment(of: [done], timeout: 15)
                tested += 1
            }
        }
        try XCTSkipIf(tested == 0, "No installed English and Chinese language pair")
        print("Apple input-session translations verified: \(tested) directions")
    }

    func testUnsupportedNeedsKeyOrUsesConfiguredCloud() async {
        for state in [LocalAvailability.unsupported, .olderSystem] {
            XCTAssertEqual(TranslationRoute.resolve(local: state, hasKey: false), .unavailable(state))
            XCTAssertEqual(TranslationRoute.resolve(local: state, hasKey: true), .cloud(fallback: true))
        }
        for hasKey in [true, false] {
            XCTAssertEqual(TranslationRoute.resolve(local: .installed, hasKey: hasKey), .apple)
            XCTAssertEqual(TranslationRoute.resolve(local: .download, hasKey: hasKey), .unavailable(.download))
            XCTAssertEqual(TranslationRoute.resolve(local: .unknown, hasKey: hasKey), .unavailable(.unknown))
        }
    }

    func testFallbackOnlyForUnsupportedDirectionAndCanCancelBeforeSending() async throws {
        let service = TranslationService(local: LocalTranslation(status: { pair in
            pair.source == .cantonese ? .unsupported : .installed
        }, translate: { _, _ in XCTFail("Unsupported pair"); return "" }))
        let config = ServiceSettings(address: "https://example.invalid/v1", model: "test")
        XCTAssertNil(service.apply(config, key: "test-only", save: false))
        service.chooseLocal(pair: .init(source: .cantonese, target: .english), save: false)
        let session = try XCTUnwrap(service.session())
        let routed = expectation(description: "fallback announced before sending")
        session.translate(text: "测试", reading: "", onRoute: { route in
            XCTAssertEqual(route, .cloud(fallback: true))
            session.reset()
            routed.fulfill()
        }) { _, _, _ in XCTFail("Cancelled request") }
        await fulfillment(of: [routed], timeout: 2)
        let supported = await service.route(for: LanguagePair())
        XCTAssertEqual(supported, .apple)
    }

    func testLocalFailureDoesNotUploadWithSavedKey() async throws {
        let service = TranslationService(local: LocalTranslation(status: { _ in .installed },
            translate: { _, _ in throw CancellationError() }))
        let config = ServiceSettings(address: "https://example.invalid/v1", model: "test")
        XCTAssertNil(service.apply(config, key: "test-only", save: false))
        service.chooseLocal(pair: LanguagePair(), save: false)
        let session = try XCTUnwrap(service.session())
        let failed = expectation(description: "local error")
        session.translate(text: "测试", reading: "") { message, last, error in
            XCTAssertTrue(last && error)
            XCTAssertTrue(message.contains("本地翻译失败"))
            XCTAssertEqual(session.currentRoute, .apple)
            failed.fulfill()
        }
        await fulfillment(of: [failed], timeout: 2)
    }

    func testLocalAndCloudSelectionKeepsConfiguredProvider() async throws {
        let service = TranslationService(local: LocalTranslation(status: { _ in .installed },
            translate: { _, _ in "test" }))
        let pair = LanguagePair()
        var route = await service.route(for: pair)
        XCTAssertEqual(route, .needsService)
        let config = ServiceDraft.Provider.claude.preset
        XCTAssertNil(service.apply(config, key: "test-only", save: false))
        route = await service.route(for: pair)
        XCTAssertEqual(route, .cloud(fallback: false))
        service.chooseLocal(pair: pair, save: false)
        route = await service.route(for: pair)
        XCTAssertEqual(route, .apple)
        XCTAssertEqual(SettingsProvider(service: service), .apple)
        XCTAssertTrue(service.hasKey)
        XCTAssertEqual(service.settings, config)
        for builtIn in [LanguagePair(source: .english, target: .english),
                        LanguagePair(source: .simplified, target: .traditional)] {
            route = await service.route(for: builtIn)
            XCTAssertEqual(route, .builtIn)
        }
    }

    func testLocalResultAndCancelledRequest() async throws {
        let service = TranslationService(local: LocalTranslation(status: { _ in .installed },
            translate: { source, pair in
                XCTAssertEqual(source, "测试")
                XCTAssertEqual(pair, LanguagePair())
                return "Test\ntranslation"
            }))
        service.chooseLocal(pair: LanguagePair(), save: false)
        let session = try XCTUnwrap(service.session())
        let result = expectation(description: "local translation")
        session.translate(text: "测试", reading: "ceshi") { value, last, error in
            XCTAssertTrue(last && !error)
            XCTAssertEqual(value, "测试\nTest translation")
            result.fulfill()
        }
        await fulfillment(of: [result], timeout: 2)
        let late = expectation(description: "cancelled")
        late.isInverted = true
        session.translate(text: "测试", reading: "ceshi") { _, _, _ in late.fulfill() }
        session.reset()
        await fulfillment(of: [late], timeout: 0.15)
    }

    func testLateAppleResponseAfterChangingSettingsIsIgnored() async throws {
        let started = expectation(description: "system translation in progress")
        let late = expectation(description: "obsolete answer")
        late.isInverted = true
        var finish: CheckedContinuation<String, Never>?
        let service = TranslationService(local: LocalTranslation(status: { _ in .installed },
            translate: { _, _ in
                await withCheckedContinuation { continuation in
                    finish = continuation
                    started.fulfill()
                }
            }))
        service.chooseLocal(pair: LanguagePair(), save: false)
        let session = try XCTUnwrap(service.session())
        session.translate(text: "测试", reading: "") { _, _, _ in late.fulfill() }
        await fulfillment(of: [started], timeout: 2)
        service.chooseLocal(pair: LanguagePair().swapped, save: false)
        try XCTUnwrap(finish).resume(returning: "Late result")
        await fulfillment(of: [late], timeout: 0.15)
    }

    func testUnsupportedPreservesOriginalAndMentionsKey() async throws {
        let service = TranslationService(local: LocalTranslation(status: { _ in .unsupported },
            translate: { _, _ in XCTFail("Unavailable language must not be submitted"); return "" }))
        service.chooseLocal(pair: LanguagePair(), save: false)
        let session = try XCTUnwrap(service.session())
        let result = expectation(description: "clear guidance")
        var input = InlineComposition()
        input.select("测试", reading: "ceshi")
        let id = input.begin()
        session.translate(text: input.original, reading: input.reading) { message, last, error in
            XCTAssertTrue(last && error)
            XCTAssertTrue(message.contains("API key"))
            XCTAssertTrue(message.contains("换"))
            input.fail(message, revision: id)
            XCTAssertEqual(input.marked, "测试")
            result.fulfill()
        }
        await fulfillment(of: [result], timeout: 2)
    }
}
