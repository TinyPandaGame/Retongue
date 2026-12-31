import AppKit
import Carbon

/// A selected input source need not have an IMK client (for example, while
/// switching apps). This entry belongs to the application, never a controller.
@MainActor
final class InputStatusMenu: NSObject, NSMenuDelegate {
    static let preferenceKey = "Retongue.showStatusMenu"
    private let service: TranslationService
    private var item: NSStatusItem?
    private var refresh: Task<Void, Never>?
    private var switching: Task<Void, Never>?

    init(service: TranslationService) {
        self.service = service
    }

    static func shouldShow(selected: Bool, preference: Bool?) -> Bool {
        selected && (preference ?? true)
    }

    func start() {
        let sourceChanged = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(changed), name: sourceChanged,
            object: nil, suspensionBehavior: .deliverImmediately)
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(changed), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(changed), name: UserDefaults.didChangeNotification,
            object: UserDefaults.standard)
        changed()
    }

    // Defaults notifications may arrive on the thread that wrote the setting.
    @objc private nonisolated func changed() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.refresh?.cancel()
            self.sync()
            // During a Space or app switch TIS can still report the previous layout.
            self.refresh = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                self?.sync()
            }
        }
    }

    private func sync() {
        let preference = UserDefaults.standard.object(forKey: Self.preferenceKey) as? Bool
        guard Self.shouldShow(selected: RetongueApplication.sourceSelected, preference: preference) else {
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            return
        }
        guard item == nil else { return }
        let entry = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        entry.button?.title = "R"
        entry.button?.font = .systemFont(ofSize: 15, weight: .bold)
        entry.button?.toolTip = "Retongue 快捷菜单"
        entry.button?.setAccessibilityLabel("Retongue 快捷菜单")
        let menu = NSMenu(title: "Retongue")
        menuNeedsUpdate(menu)
        menu.delegate = self
        entry.menu = menu
        item = entry
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector? = nil, to parent: NSMenu? = nil,
                 checked: Bool = false, value: Any? = nil) -> NSMenuItem {
            let command = (parent ?? menu).addItem(withTitle: title, action: action, keyEquivalent: "")
            command.target = self
            command.state = checked ? .on : .off
            command.representedObject = value
            return command
        }
        add(service.allowsTranslation ? service.direction.label : service.direction.source.name + " · 仅打字").isEnabled = false
        menu.addItem(.separator())
        _ = add("交换翻译方向", #selector(swap))
        let scenes = NSMenu(title: "翻译场景")
        add(scenes.title).submenu = scenes
        for scene in TranslationScene.allCases {
            _ = add(scene.title, #selector(chooseScene), to: scenes, checked: service.scene == scene, value: scene)
        }
        let providers = NSMenu(title: "翻译服务")
        add(providers.title).submenu = providers
        _ = add("Apple 本地翻译", #selector(chooseLocal), to: providers, checked: service.prefersApple)
        for config in ServiceSettings.saved() {
            let provider = ServiceDraft(config: config).provider
            let name = provider == .custom ? URL(string: config.base_url)?.host ?? "自定义" : provider.rawValue
            _ = add(name + " · " + config.model, #selector(chooseCloud), to: providers,
                    checked: !service.prefersApple && service.hasKey && config == service.settings, value: config)
        }
        providers.addItem(.separator())
        _ = add("管理翻译服务…", #selector(settings), to: providers)
        menu.addItem(.separator())
        _ = add("Retongue 设置…", #selector(settings))
        _ = add("使用引导…", #selector(guide))
        _ = add("检查更新…", #selector(updates))
    }

    @objc private func settings() { SettingsWindow.shared.show() }
    @objc private func guide() { SettingsWindow.shared.show(guide: true) }
    @objc private func updates() { UpdateWindow.shared.show() }
    @objc private func swap() { service.select(service.direction.swapped) }
    @objc private func chooseScene(_ sender: NSMenuItem) {
        if let scene = sender.representedObject as? TranslationScene { service.selectScene(scene) }
    }
    @objc private func chooseLocal() {
        switching?.cancel()
        service.chooseLocal(pair: service.direction)
    }
    @objc private func chooseCloud(_ sender: NSMenuItem) {
        guard let config = sender.representedObject as? ServiceSettings else { return }
        switching?.cancel()
        let version = service.version
        switching = Task { [service] in
            let key = await service.savedKey(for: config.credentialID)
            guard !Task.isCancelled, version == service.version, !IsSecureEventInputEnabled() else { return }
            guard let key, service.apply(config, key: key, save: true) == nil else {
                SettingsWindow.shared.show()
                return
            }
        }
    }
}
