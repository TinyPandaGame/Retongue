import CDsime
import RetongueCore
import Foundation
import Security

struct ServiceSettings: Codable, Equatable {
    static let deepSeek = "https://api.deepseek.com/v1"
    var base_url = deepSeek
    var model = "deepseek-flash"

    init(address: String = deepSeek, model: String = "deepseek-flash") {
        base_url = address.trimmingCharacters(in: .whitespacesAndNewlines)
        while base_url.last == "/" { base_url.removeLast() }
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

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
    private var activeKey = ""
    private var initialRead: Task<String?, Never>?
    var hasKey: Bool { !activeKey.isEmpty }
    private var version = 0
    private var engine: OpaquePointer?
    var debounce: UInt32 { ds_engine_debounce_ms(engine) }

    init(persist: Bool = false) {
        if persist {
            direction = .load()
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
            let address = settings.base_url
            let generation = version
            let read = Task.detached { Credentials.load(address) }
            initialRead = read
            Task { [weak self] in
                let key = await read.value
                guard let self, self.version == generation else { return }
                self.initialRead = nil
                if let key { self.setKey(key) }
            }
        }
    }

    deinit { ds_engine_free(engine) }

    private func setKey(_ key: String) {
        activeKey = ds_engine_set_api_key(engine, key) == DS_OK ? key : ""
    }

    func savedKey(for address: String) async -> String? {
        guard !address.isEmpty else { return nil }
        if address == settings.base_url {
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

    func apply(_ config: ServiceSettings, key: String, save: Bool, pair: LanguagePair? = nil) -> String? {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !key.contains("\0") else { return "请填写当前服务的 API key" }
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
        if save && (config.base_url != settings.base_url || activeKey != key)
            && !Credentials.store(key, for: config.base_url) { return "无法写入钥匙串，请检查访问权限" }
        guard ds_engine_set_config_json(engine, json) == DS_OK else { return "无法写入配置" }
        version += 1
        initialRead = nil
        settings = config
        setKey(key)
        if let pair { direction = pair }
        if save {
            config.remember()
            direction.save()
            NotificationCenter.default.post(name: Self.changed, object: self)
        }
        return nil
    }

    func session() -> TranslationSession? {
        guard let engine, let handle = ds_session_new(engine) else { return nil }
        return TranslationSession(handle: handle, owner: self)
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
final class TranslationSession {
    private let handle: OpaquePointer
    private let owner: TranslationService
    private var active: UInt64 = 0

    fileprivate init(handle: OpaquePointer, owner: TranslationService) {
        self.handle = handle
        self.owner = owner
        _ = setLanguages(owner.direction)
    }

    deinit { ds_session_free(handle) }

    func setLanguages(_ pair: LanguagePair) -> Bool {
        active = 0
        return ds_session_set_languages(handle, pair.source.rawValue, pair.target.rawValue) == DS_OK
    }

    func reset() {
        active = 0
        ds_session_reset(handle)
    }

    func cached(_ direction: Int32) -> String? {
        let result = takeString(ds_session_candidate_cached(handle, direction))
        return result.isEmpty ? nil : result
    }

    func start(text: String, reading: String, alternative: Bool = false,
               deliver: @escaping @MainActor (String, Bool, Bool) -> Void) {
        if !alternative && ds_session_set_source(handle, text, reading) != DS_OK {
            deliver("请检查原文长度", true, true)
            return
        }
        let box = Unmanaged.passRetained(CallbackBox { [weak self] id, status, final, value in
            guard let self, self.active == id else { return }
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
