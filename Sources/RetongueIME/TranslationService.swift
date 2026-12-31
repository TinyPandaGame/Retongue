import CDsime
import RetongueCore
import Foundation
import Security
import Carbon

enum Credentials {
    // Bind credentials to the exact configured service, including its path.
    private static func query(_ address: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.tinypanda.inputmethod.Retongue.API",
         kSecAttrAccount as String: address,
         kSecAttrSynchronizable as String: false]
    }

    static func load(_ address: String) -> String? {
        var match = query(address)
        match[kSecReturnData as String] = true
        match[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(match as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func store(_ key: String, for address: String) -> Bool {
        var match = query(address)
        guard !key.isEmpty else {
            let status = SecItemDelete(match as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let value = [kSecValueData as String: Data(key.utf8)]
        let status = SecItemUpdate(match as CFDictionary, value as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        match[kSecAttrLabel as String] = "Retongue · \(address)"
        match[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        match.merge(value) { _, new in new }
        return SecItemAdd(match as CFDictionary, nil) == errSecSuccess
    }
}

private func takeString(_ pointer: UnsafeMutablePointer<CChar>?) -> String {
    guard let pointer else { return "" }
    defer { ds_string_free(pointer) }
    return String(cString: pointer)
}

@MainActor
final class TranslationService {
    static let shared = TranslationService(persist: true)
    private(set) var settings = ServiceSettings()
    static let changed = Notification.Name("Retongue.translationChanged")
    private(set) var direction = LanguagePair()
    private static let translationPreference = "Retongue.translationEnabled"
    private let preferences: UserDefaults?
    private(set) var translationEnabled: Bool
    var allowsTranslation: Bool { translationEnabled && !direction.direct }
    var inputDirection: LanguagePair {
        translationEnabled ? direction : LanguagePair(source: direction.source, target: direction.source)
    }

    func setTranslationEnabled(_ enabled: Bool) {
        guard translationEnabled != enabled else { return }
        translationEnabled = enabled
        preferences?.set(enabled, forKey: Self.translationPreference)
        version += 1
        NotificationCenter.default.post(name: Self.changed, object: self, userInfo: ["toggle": true])
    }
    private(set) var scene = TranslationScene.daily
    private(set) var styles = SceneStyles()
    private var activeKey = ""
    private var initialRead: Task<String?, Never>?
    var hasKey: Bool { !activeKey.isEmpty }
    private static let localPreference = "Retongue.preferAppleTranslation"
    private(set) var prefersApple = false
    private(set) var version = 0
    let local: LocalTranslation
    var cloudName: String {
        let provider = ServiceDraft(config: settings).provider
        return provider == .custom ? (URL(string: settings.base_url)?.host ?? "自定义服务") : provider.rawValue
    }
    private var engine: OpaquePointer?
    var debounce: UInt32 { ds_engine_debounce_ms(engine) }

    init(persist: Bool = false, local: LocalTranslation = .system, preferences: UserDefaults? = nil) {
        let defaults = preferences ?? (persist ? UserDefaults.standard : nil)
        self.preferences = defaults
        translationEnabled = defaults?.object(forKey: Self.translationPreference) as? Bool ?? true
        self.local = local
        if persist {
            prefersApple = UserDefaults.standard.bool(forKey: Self.localPreference)
            direction = .load()
            scene = .load()
            styles = .load()
            let path = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Retongue/config.json")
            engine = ds_engine_new(path.path)
        } else {
            engine = ds_engine_new(nil)
        }
        guard let engine else { return }
        let json = takeString(ds_engine_get_config_json(engine))
        if let config = try? JSONDecoder().decode(ServiceSettings.self, from: Data(json.utf8)) {
            settings = config
        }
        if persist {
            // Keep the active profile available when upgrading a single-service installation.
            settings.remember()
            let address = settings.credentialID
            let read = Task.detached { Credentials.load(address) }
            initialRead = read
            Task { [weak self] in await self?.finishKeyRead() }
        }
    }

    deinit { ds_engine_free(engine) }

    private func setKey(_ key: String) {
        activeKey = ds_engine_set_api_key(engine, key) == DS_OK ? key : ""
    }

    func finishKeyRead() async {
        guard let read = initialRead else { return }
        let key = await read.value
        guard initialRead == read else { return }
        initialRead = nil
        if let key { setKey(key) }
    }

    func route(for pair: LanguagePair) async -> TranslationRoute {
        if pair.canUseWithoutKey { return .builtIn }
        await finishKeyRead()
        guard prefersApple else { return hasKey ? .cloud(fallback: false) : .needsService }
        return .resolve(local: await local.status(pair), hasKey: hasKey)
    }

    func selectScene(_ scene: TranslationScene, save: Bool = true) {
        guard scene != self.scene else { return }
        self.scene = scene
        version += 1
        if save {
            scene.save()
            NotificationCenter.default.post(name: Self.changed, object: self)
        }
    }

    func chooseLocal(pair: LanguagePair, save: Bool = true, scene: TranslationScene? = nil,
                     styles: SceneStyles? = nil) {
        version += 1
        direction = pair
        prefersApple = true
        if let scene { self.scene = scene }
        if let styles { self.styles = styles }
        if save {
            self.styles.save()
            self.scene.save()
            UserDefaults.standard.set(true, forKey: Self.localPreference)
            direction.save()
            NotificationCenter.default.post(name: Self.changed, object: self)
        }
    }

    func savedKey(for address: String) async -> String? {
        guard !address.isEmpty else { return nil }
        if address == settings.credentialID {
            if hasKey { return activeKey }
            if let initialRead { return await initialRead.value }
        }
        return await Task.detached { Credentials.load(address) }.value
    }

    func select(_ pair: LanguagePair) {
        guard direction != pair else { return }
        direction = pair
        pair.save()
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    func apply(_ config: ServiceSettings, key: String, save: Bool, pair: LanguagePair? = nil,
               scene: TranslationScene? = nil, styles: SceneStyles? = nil) -> String? {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return "请填写当前服务的 API key" }
        if let styles, styles.contains(secret: key) || styles.contains(secret: activeKey) {
            return "场景说明中不能包含 API key"
        }
        guard key.utf8.allSatisfy({ (33...126).contains($0) }) else { return "请检查 API key 是否含有空格或换行" }
        guard !config.model.isEmpty else { return "请选择模型，或在「其他模型…」中填写 ID" }
        if [key, activeKey].contains(where: { secret in
            !secret.isEmpty && (config.model == secret || (secret.count >= 8 &&
                (config.model.contains(secret) || config.base_url.contains(secret))))
        }) { return "请将 API key 只填在密钥栏，服务地址和模型会保存在本机配置中" }
        guard let engine, let encoded = try? JSONEncoder().encode(config) else { return "翻译服务初始化失败" }
        let json = String(decoding: encoded, as: UTF8.self)
        // Validate with a memory-only engine before changing a saved credential.
        guard let check = ds_engine_new(nil) else { return "无法初始化翻译服务" }
        defer { ds_engine_free(check) }
        guard ds_engine_set_config_json(check, json) == DS_OK else {
            return "请输入有效的 HTTPS 服务地址和模型名称"
        }
        if save && (config.credentialID != settings.credentialID || activeKey != key)
            && !Credentials.store(key, for: config.credentialID) { return "无法写入钥匙串，请检查访问权限" }
        guard ds_engine_set_config_json(engine, json) == DS_OK else { return "无法写入配置" }
        version += 1
        initialRead = nil
        prefersApple = false
        settings = config
        setKey(key)
        if let pair { direction = pair }
        if let scene { self.scene = scene }
        if let styles { self.styles = styles }
        if save {
            self.styles.save()
            self.scene.save()
            UserDefaults.standard.set(false, forKey: Self.localPreference)
            config.remember()
            direction.save()
            NotificationCenter.default.post(name: Self.changed, object: self)
        }
        return nil
    }

    func session() -> RetongueTranslationSession? {
        guard let engine, let handle = ds_session_new(engine) else { return nil }
        return RetongueTranslationSession(handle: handle, owner: self)
    }
}

private final class CallbackBox {
    let deliver: @MainActor (UInt64, Int32, Bool, String) -> Void
    init(_ deliver: @escaping @MainActor (UInt64, Int32, Bool, String) -> Void) {
        self.deliver = deliver
    }
}

private let streamCallback: DsStreamCallback = { raw, id, status, last, pointer in
    guard let raw else { return }
    let retained = Unmanaged<CallbackBox>.fromOpaque(raw)
    let box = last == 0 ? retained.takeUnretainedValue() : retained.takeRetainedValue()
    let text = pointer.map { String(cString: $0) } ?? ""
    DispatchQueue.main.async { box.deliver(id, status, last != 0, text) }
}

@MainActor
final class RetongueTranslationSession {
    private let handle: OpaquePointer
    private let owner: TranslationService
    private var active: UInt64 = 0
    private var candidateVersion: Int?
    private var configuredScene: TranslationScene?
    private var configuredStyle = ""
    private var pending: Task<Void, Never>?
    private var pair = LanguagePair()
    private(set) var currentRoute: TranslationRoute?

    fileprivate init(handle: OpaquePointer, owner: TranslationService) {
        self.handle = handle
        self.owner = owner
        _ = setLanguages(owner.direction)
    }

    deinit { pending?.cancel(); ds_session_free(handle) }

    func setLanguages(_ pair: LanguagePair) -> Bool {
        pending?.cancel()
        currentRoute = nil
        active = 0
        candidateVersion = nil
        guard ds_session_set_languages(handle, pair.source.rawValue, pair.target.rawValue) == DS_OK,
              configureScene() else { return false }
        self.pair = pair
        return true
    }

    private func configureScene() -> Bool {
        let style = owner.styles[owner.scene]
        if configuredScene == owner.scene && configuredStyle == style { return true }
        guard ds_session_set_scene_style(handle, owner.scene.rawValue, style) == DS_OK else { return false }
        configuredStyle = style
        configuredScene = owner.scene
        return true
    }

    func reset() {
        pending?.cancel()
        pending = nil
        currentRoute = nil
        active = 0
        candidateVersion = nil
        ds_session_reset(handle)
    }

    func cached(_ direction: Int32) -> String? {
        guard case .cloud = currentRoute, candidateVersion == owner.version else { return nil }
        let result = takeString(ds_session_candidate_cached(handle, direction))
        return result.isEmpty ? nil : result
    }

    /// Only explicit cloud configuration or an unsupported local direction can go online.
    /// Missing packages, cancellation and runtime failures never retry on the network.
    func translate(text: String, reading: String, alternative: Bool = false, polish: Bool = false,
                   cloudNotBefore: ContinuousClock.Instant? = nil,
                   onRoute: @escaping @MainActor (TranslationRoute) -> Void = { _ in },
                   deliver: @escaping @MainActor (String, Bool, Bool) -> Void) {
        guard owner.translationEnabled, polish || !pair.direct else { reset(); return }
        pending?.cancel()
        let generation = owner.version
        active = 0
        pending = Task { [weak self, owner, pair] in
            guard !Task.isCancelled, !IsSecureEventInputEnabled() else { return }
            let route: TranslationRoute
            if polish {
                // Do not upgrade a local-only session to the network for an edit.
                await owner.finishKeyRead()
                route = !owner.prefersApple && owner.hasKey ? .cloud(fallback: false) : .needsService
            } else {
                route = await owner.route(for: pair)
            }
            // Some hosts consume Copy and WindowServer batches its key count.
            // Give it one update interval before the final onRoute selection check.
            if case .cloud = route, let cloudNotBefore {
                do { try await Task.sleep(until: cloudNotBefore, clock: .continuous) } catch { return }
            }
            guard let self, !Task.isCancelled, generation == owner.version, !IsSecureEventInputEnabled() else { return }
            self.currentRoute = route
            onRoute(route)
            guard !Task.isCancelled, generation == owner.version, !IsSecureEventInputEnabled() else { return }
            switch route {
            case .needsService:
                deliver(polish ? "润色需要在设置中选择云端服务并填写 API key" : TranslationRoute.setupHint, true, true)
            case .builtIn:
                deliver(text + "\n" + (pair.convertScript(text) ?? text), true, false)
            case .unavailable(let state):
                deliver(state.hint, true, true)
            case .cloud:
                self.start(text: text, reading: reading, alternative: alternative, polish: polish, deliver: deliver)
            case .apple:
                do {
                    let value = try await owner.local.translate(text, pair)
                    guard !Task.isCancelled, generation == owner.version, !IsSecureEventInputEnabled() else { return }
                    let line = value.split(whereSeparator: \.isNewline).joined(separator: " ")
                    guard !line.trimmingCharacters(in: .whitespaces).isEmpty else {
                        deliver("本地翻译没有返回译文", true, true)
                        return
                    }
                    deliver(text + "\n" + line, true, false)
                } catch {
                    guard !Task.isCancelled, generation == owner.version, !IsSecureEventInputEnabled() else { return }
                    deliver("本地翻译失败，请检查语言包或更换服务商", true, true)
                }
            }
        }
    }

    func start(text: String, reading: String, alternative: Bool = false, polish: Bool = false,
               deliver: @escaping @MainActor (String, Bool, Bool) -> Void) {
        guard owner.translationEnabled, polish || !pair.direct else { reset(); return }
        let generation = owner.version
        if alternative {
            guard candidateVersion == generation else {
                deliver("翻译设置已更新，回车重新翻译", true, true)
                return
            }
        } else {
            guard configureScene(), (polish ? ds_session_set_polish_source(handle, text)
                                             : ds_session_set_source(handle, text, reading)) == DS_OK else {
                deliver("请检查原文长度或场景", true, true)
                return
            }
            candidateVersion = generation
        }
        let box = Unmanaged.passRetained(CallbackBox { [weak self] id, status, final, value in
            guard let self, self.active == id, self.owner.version == generation else { return }
            if final { self.active = 0 }
            deliver(value, final, status != DS_OK)
        })
        active = alternative
            ? ds_session_regenerate(handle, streamCallback, box.toOpaque())
            : ds_session_convert_stream(handle, streamCallback, box.toOpaque())
        if active == 0 {
            box.release()
            deliver("无法发起翻译", true, true)
        }
    }
}
