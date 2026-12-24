import XCTest
@testable import RetongueIME

@MainActor
final class ProviderTests: XCTestCase {
    func testProviderCatalog() async throws {
        let providers = ServiceDraft.Provider.allCases
        XCTAssertGreaterThanOrEqual(providers.count, 10)
        for name in ["Gemini", "Claude", "千问", "Kimi", "智谱", "豆包", "硅基流动", "OpenRouter"] {
            XCTAssertTrue(providers.contains { $0.rawValue.contains(name) }, name)
        }
        XCTAssertEqual(providers.last, .custom)
        XCTAssertEqual(Set(providers.map { $0.preset.credentialID }).count, providers.count)
        let apps: [(String, APIFormat)] = [("DeepSeek", .chat), ("OpenAI", .chat),
                                           ("Claude", .messages), ("Gemini", .gemini), ("Kimi", .chat)]
        for (brand, format) in apps {
            let choice = try XCTUnwrap(providers.first { $0.rawValue.hasPrefix(brand) }, brand)
            XCTAssertEqual(choice.preset.api_format, format)
        }
    }

    func testSwitchingProvidersRejectsLateKeysAndRestoresSavedModels() async throws {
        let profiles = ServiceDraft.Provider.allCases.filter { $0 != .custom }.map {
            ServiceSettings(address: $0.preset.base_url, model: "saved-" + $0.preset.model,
                            format: $0.preset.api_format)
        }
        var form = ServiceDraft(config: ServiceSettings())
        for provider in ServiceDraft.Provider.allCases.dropFirst() + [.deepSeek] {
            let previous = form.config.credentialID
            form.key = "old"
            form.revealed = true
            form.switchTo(provider, saved: profiles)
            form.restore("late", address: previous)
            XCTAssertEqual(form.provider, provider)
            XCTAssertEqual(form.key, "")
            XCTAssertFalse(form.revealed)
            if provider == .custom { continue }
            XCTAssertEqual(form.model, "saved-" + provider.preset.model)
            form.restore("current", address: provider.preset.credentialID)
            XCTAssertEqual(form.key, "current")
            XCTAssertFalse(form.revealed)
        }
    }
}

extension ProviderTests {
    func testModelMenusOfferReadyToUseChoicesForEveryProvider() async throws {
        let service = TranslationService()
        var draft = ServiceDraft(config: ServiceSettings())
        for provider in ServiceDraft.Provider.allCases where provider != .custom {
            draft.switchTo(provider, saved: [])
            let models = draft.models.options
            XCTAssertGreaterThanOrEqual(models.count, 2, provider.rawValue)
            XCTAssertEqual(Set(models.map(\.id)).count, models.count)
            XCTAssertEqual(draft.model, models.first?.id)
            XCTAssertEqual(draft.model, provider.preset.model)
            draft.key = "test-value"
            for model in models {
                XCTAssertFalse(model.title.isEmpty)
                draft.models.selection = .listed(model.id)
                XCTAssertEqual(draft.config.model, model.id)
                XCTAssertEqual(draft.config.credentialID, provider.preset.credentialID)
                XCTAssertEqual(draft.key, "test-value")
                XCTAssertNil(service.apply(draft.config, key: draft.key, save: false))
                XCTAssertEqual(service.settings.model, model.id)
            }
        }
    }

    func testModelRestorationAndPrivateEndpoint() async throws {
        let saved = ServiceSettings(address: ServiceDraft.Provider.doubao.preset.base_url, model: "ep-private")
        var draft = ServiceDraft(config: saved)
        XCTAssertEqual(draft.models.selection, .listed(saved.model))
        XCTAssertTrue(draft.models.options.contains { $0.id == saved.model })
        draft.models.selection = .manual
        XCTAssertEqual(draft.model, saved.model)
        draft.models.manualID = "ep-another"
        XCTAssertEqual(draft.config.model, "ep-another")
        draft.switchTo(.claude, saved: [saved])
        XCTAssertTrue(draft.models.options.allSatisfy { $0.id.hasPrefix("claude-") })
        XCTAssertTrue(draft.models.manualID.isEmpty)
        draft.switchTo(.doubao, saved: [saved])
        XCTAssertEqual(draft.config, saved)
    }

    func testCustomModelMenuFollowsFormatAndCannotReusePrivateIDAcrossAddresses() async throws {
        var draft = ServiceDraft(config: ServiceDraft.Provider.custom.preset)
        draft.editAddress("https://example.org/v1")
        for format in APIFormat.allCases {
            draft.editFormat(format)
            XCTAssertFalse(draft.models.options.isEmpty)
            XCTAssertTrue(draft.model.isEmpty)
            if format == .gemini { XCTAssertTrue(draft.models.options.allSatisfy { $0.id.hasPrefix("gemini-") }) }
            draft.models.selection = .manual
            draft.models.manualID = "tenant-model"
        }
        draft.editAddress("https://example.net/v1")
        XCTAssertTrue(draft.model.isEmpty)
        XCTAssertTrue(draft.models.manualID.isEmpty)
    }

    func testLegacyProfilesAndProtocolSeparation() async throws {
        let old = Data(#"{"base_url":"https://api.deepseek.com/v1","model":"retained"}"#.utf8)
        let legacy = try JSONDecoder().decode(ServiceSettings.self, from: old)
        XCTAssertEqual(legacy.credentialID, ServiceSettings.deepSeek)
        XCTAssertEqual(legacy.model, "retained")
        XCTAssertFalse(legacy.reasoning)
        let name = "RetongueProviders." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let address = "https://example.org/v1"
        let service = TranslationService()
        for format in APIFormat.allCases {
            let config = ServiceSettings(address: address, model: "test-\(format.rawValue)",
                                         format: format, reasoning: format != .messages, style: .enable)
            config.remember(store)
            let secret = "fixture-\(format.rawValue)"
            XCTAssertNil(service.apply(config, key: secret, save: false))
            let active = await service.savedKey(for: config.credentialID)
            XCTAssertEqual(active, secret)
            XCTAssertEqual(service.settings, config)
        }
        let profiles = ServiceSettings.saved(store)
        XCTAssertEqual(Set(profiles.map(\.credentialID)).count, 4)
        XCTAssertFalse(String(decoding: try XCTUnwrap(store.data(forKey: ServiceSettings.profiles)),
                              as: UTF8.self).contains("fixture"))
        var draft = ServiceDraft(config: profiles[0])
        for option in APIFormat.allCases where option != draft.format {
            let oldID = draft.config.credentialID
            draft.key = "fixture"
            draft.revealed = true
            draft.editFormat(option)
            draft.restorePreferences(profiles)
            draft.restore("stale", address: oldID)
            XCTAssertTrue(draft.key.isEmpty)
            XCTAssertFalse(draft.revealed)
            XCTAssertEqual(draft.config, profiles.first { $0.api_format == option })
        }
    }

    func testAllPresetsAcceptTheirOwnKeysWithoutPrefixOrNetwork() async throws {
        var draft = ServiceDraft(config: ServiceSettings())
        let service = TranslationService()
        for provider in ServiceDraft.Provider.allCases where provider != .custom {
            draft.key = "never carry"
            draft.revealed = true
            draft.switchTo(provider, saved: [])
            XCTAssertEqual(draft.provider,provider)
            XCTAssertTrue(draft.key.isEmpty)
            XCTAssertFalse(draft.revealed)
            XCTAssertTrue(draft.address.hasPrefix("https://"))
            XCTAssertFalse(draft.reasoning)
            draft.reasoning = true
            XCTAssertEqual(draft.config.reasoning,draft.canReason)
            XCTAssertNil(service.apply(draft.config, key:"test_without_required_prefix", save:false))
            XCTAssertNotNil(service.apply(draft.config, key:"bad\nkey", save:false))
            XCTAssertFalse(String(decoding: try JSONEncoder().encode(service.settings), as: UTF8.self)
                .contains("test_without_required_prefix"))
        }
    }
}
