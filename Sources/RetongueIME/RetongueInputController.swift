@preconcurrency import AppKit
@preconcurrency import Carbon
@preconcurrency import InputMethodKit
import RetongueCore
import RetongueRime

@objc(RetongueInputController)
@MainActor
final class RetongueInputController: IMKInputController {

    private var activeClient: (any IMKTextInput)?
    private var input: InlineInput?
    private let service = TranslationService.shared
    private lazy var session = service.session()
    private var timer: Task<Void, Never>?
    private var lastValidAnchor: NSRect?
    private let panelController = PreviewPanelController.shared
    private var displayed = ""
    private var active = false

    override init!(server: IMKServer!, delegate: Any!, client inputClient: Any!) {
        super.init(server: server, delegate: delegate, client: inputClient)
        activeClient = inputClient as? any IMKTextInput
        if let engine = try? AppEnvironment.shared.makeEngine() {
            input = InlineInput(engine: engine)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged),
                                               name: TranslationService.changed, object: nil)
    }

    override func menu() -> NSMenu! {
        let menu = NSMenu()
        let pair = service.direction
        func item(_ title: String, action: Selector?, tag: Int = 0, checked: Bool = false) {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.tag = tag
            entry.state = checked ? .on : .off
        }
        item("交换方向  \(pair.label)", action: #selector(swapLanguages(_:)))
        for source in [true, false] {
            menu.addItem(.separator())
            for (index, language) in InputLanguage.allCases.enumerated() {
                let name = source ? "输入 · \(language.name)（\(language.keyboard)）" : "输出 · \(language.name)"
                item(name, action: #selector(chooseLanguage(_:)), tag: (source ? 10 : 20) + index,
                     checked: (source ? pair.source : pair.target) == language)
            }
        }
        menu.addItem(.separator())
        item("Retongue 设置…", action: #selector(openSettings(_:)))
        item("使用引导…", action: #selector(openGuide(_:)))
        item("检查更新…", action: #selector(checkForUpdates(_:)))
        return menu
    }

    @objc private func swapLanguages(_ sender: Any?) { service.select(service.direction.swapped) }

    @objc private func chooseLanguage(_ sender: Any?) {
        // IMKit invokes menu actions with an info dictionary. AppKit can also
        // send the item directly when this controller is the menu target.
        let item = (sender as? NSDictionary)?[kIMKCommandMenuItemName] as? NSMenuItem
        guard let entry = (sender as? NSMenuItem) ?? item,
              InputLanguage.allCases.indices.contains(entry.tag % 10) else { return }
        let language = InputLanguage.allCases[entry.tag % 10]
        var pair = service.direction
        if entry.tag / 10 == 1 { pair.source = language }
        else if entry.tag / 10 == 2 { pair.target = language }
        else { return }
        service.select(pair)
    }

    @objc private func settingsChanged() {
        guard active else { return }
        if IsSecureEventInputEnabled() { discard(); return }
        if input?.pair == service.direction {
            // Do not replay the current composition to a newly chosen endpoint.
            stop()
            input?.pauseTranslation()
            render()
        } else {
            syncDirection()
        }
    }

    private func syncDirection() {
        guard let input, input.pair != service.direction else { return }
        stop()
        do {
            let effect = try input.change(to: service.direction)
            switch effect {
            case .commit(let text): end(text, in: activeClient)
            case .translate: translate()
            default: render()
            }
        } catch {
            // A missing schema must never silently route text as a different language.
            end(input.finish(original: true), in: activeClient)
            NSSound.beep()
        }
    }

    @objc private func checkForUpdates(_ sender: Any?) {
        commitComposition(activeClient)
        UpdateWindow.shared.show()
    }

    @objc private func openGuide(_ sender: Any?) {
        commitComposition(activeClient)
        SettingsWindow.shared.show(guide: true)
    }

    @objc func openSettings(_ sender: Any?) {
        commitComposition(activeClient)
        SettingsWindow.shared.show()
    }

    override func activateServer(_ sender: Any!) {
        activeClient = sender as? any IMKTextInput
        active = true
        RetongueApplicationDelegate.presentSetupIfNeeded()
        if IsSecureEventInputEnabled() { discard(); return }
        syncDirection()
    }

    override func deactivateServer(_ sender: Any!) {
        commitComposition(sender)
        lastValidAnchor = nil
        active = false
        activeClient = nil
    }

    override func commitComposition(_ sender: Any!) {
        if IsSecureEventInputEnabled() { discard(); return }
        let text = input?.finish()
        let client = (sender as? any IMKTextInput) ?? activeClient
        end(text, in: client)
    }

    override func composedString(_ sender: Any!) -> Any! {
        if IsSecureEventInputEnabled() { discard(); return "" }
        return input?.state.marked ?? ""
    }

    override func candidates(_ sender: Any!) -> [Any]! { [] }

    private func stop() {
        timer?.cancel()
        timer = nil
        session?.reset()
        panelController.hide(owner: self)
    }

    private func discard() {
        input?.clear()
        displayed = ""
        stop()
    }

    private func end(_ text: String?, in client: (any IMKTextInput)?) {
        let wasMarked = !displayed.isEmpty
        displayed = ""
        stop()
        if let text {
            client?.insertText(text, replacementRange: Self.notFoundRange)
        } else if wasMarked {
            client?.setMarkedText("", selectionRange: NSRange(location: 0, length: 0),
                                  replacementRange: Self.notFoundRange)
        }
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event, event.type == .keyDown, let input else { return false }
        if IsSecureEventInputEnabled() || SettingsWindow.shared.isEditing { discard(); return false }
        guard let client = (sender as? any IMKTextInput) ?? activeClient else { return false }
        activeClient = client
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        active = true
        if flags.intersection([.command, .control, .option, .shift]) == [.control, .option],
           let digit = [29: 0, 18: 1, 19: 2, 20: 3, 21: 4][Int(event.keyCode)],
           let pair = service.direction.shortcut(digit) {
            if !event.isARepeat { service.select(pair) }
            return true
        }
        syncDirection()
        guard input.pair == service.direction else { return false }
        guard flags.isDisjoint(with: [.command, .control, .option]),
              let key = rimeKeyMapping(for: event, modifiers: flags) else {
            commitComposition(sender)
            return false
        }

        let actual = event.characters?.unicodeScalars.first
        let printable = (32...126).contains(key.keyCode) && actual?.isASCII == true
        let code = printable ? actual.map { Int32($0.value) } ?? key.keyCode : key.keyCode
        return dispatchKey(code, shift: !printable && flags.contains(.shift), input: input, client: client)
    }

    private func dispatchKey(_ code: Int32, shift: Bool, input: InlineInput, client: any IMKTextInput) -> Bool {
        let previous = input.state.revision
        switch input.key(code, shift: shift) {
        case .pass:
            if !displayed.isEmpty { commitComposition(client) }
            return false
        case .commit(let text):
            end(text, in: client)
        case .render:
            guard previous != input.state.revision else { return true }
            timer?.cancel()
            session?.reset()
            render()
            if input.state.phase == .waiting {
                let revision = input.state.revision
                let delay = service.debounce
                timer = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                    guard let self, self.input?.state.revision == revision else { return }
                    self.translate()
                }
            }
        case .translate:
            translate()
        case .cycle(let direction):
            if input.pair.localScript || session?.currentRoute == .apple { return true }
            if let pair = session?.cached(direction) {
                let id = input.begin()
                input.receive(pair, final: true, revision: id)
                render()
            } else if direction > 0 {
                translate(alternative: true)
            }
        }
        return true
    }

    private func translate(alternative: Bool = false) {
        timer?.cancel()
        timer = nil
        guard let input, activeClient != nil, !input.state.original.isEmpty else { return }
        if IsSecureEventInputEnabled() { discard(); return }
        let revision = input.begin()
        let pair = input.pair
        if pair.localScript {
            if let converted = pair.convertScript(input.state.original) {
                input.receive(input.state.original + "\n" + converted, final: true, revision: revision)
            } else {
                input.fail("本机简繁转换失败", revision: revision)
            }
            render()
            return
        }
        guard let session else {
            input.fail("无法启动翻译服务", revision: revision)
            render()
            return
        }
        if !alternative && !session.setLanguages(pair) {
            input.fail("不支持这个语言方向", revision: revision)
            render()
            return
        }
        render()
        guard input.state.revision == revision else { return }
        if IsSecureEventInputEnabled() { discard(); return }
        session.translate(text: input.state.original, reading: input.state.reading, alternative: alternative,
                         onRoute: { [weak self] _ in
            guard let self, self.input?.state.revision == revision else { return }
            self.render()
        }) {
            [weak self] text, final, error in
            guard let self, let input = self.input, input.state.revision == revision,
                  self.activeClient != nil else { return }
            if IsSecureEventInputEnabled() { self.discard(); return }
            if error { input.fail(text, revision: revision) }
            else { input.receive(text, final: final, revision: revision) }
            self.render()
        }
    }

    private func render() {
        guard let client = activeClient, let input else { return }
        let state = input.state
        let marked = state.marked
        if displayed != marked {
            displayed = marked
            client.setMarkedText(marked, selectionRange: NSRange(location: marked.utf16.count, length: 0),
                                 replacementRange: Self.notFoundRange)
        }
        guard input.state.revision == state.revision else { return }
        if marked.isEmpty { panelController.hide(owner: self); return }
        captureCaretAnchor(client: client)
        guard let anchor = lastValidAnchor else { panelController.hide(owner: self); return }
        let notice: String?
        switch session?.currentRoute {
        case .cloud(fallback: true): notice = "本地不支持，已切至 " + service.cloudName
        case .apple: notice = "Apple 本地"
        default: notice = nil
        }
        let revision = state.revision
        panelController.update(owner: self, state: state, snapshot: input.snapshot,
                               anchor: anchor, windowLevel: client.windowLevel(), pair: input.pair,
                               notice: notice) { [weak self] code in
            guard let self, self.active, let client = self.activeClient, let input = self.input,
                  input.state.revision == revision, input.state.phase == .choosing,
                  input.pair == self.service.direction else { return }
            if IsSecureEventInputEnabled() || SettingsWindow.shared.isEditing { self.discard(); return }
            _ = self.dispatchKey(code, shift: false, input: input, client: client)
        }
    }

    private func captureCaretAnchor(client: (any IMKTextInput)?) {
        guard let client else { return }

        var lineHeightRect = NSRect.zero
        _ = client.attributes(
            forCharacterIndex: 0,
            lineHeightRectangle: &lineHeightRect
        )

        let markedRange = client.markedRange()
        let selectedRange = client.selectedRange()
        let preferredRanges = displayed.isEmpty
            ? [selectedRange, markedRange]
            : [markedRange, selectedRange]
        var candidates = [lineHeightRect]
        for range in preferredRanges where range.location != NSNotFound {
            let endLocation = range.location.addingReportingOverflow(range.length)
            guard !endLocation.overflow else { continue }

            var actualRange = NSRange(location: NSNotFound, length: 0)
            let rect = client.firstRect(
                forCharacterRange: NSRange(location: endLocation.partialValue, length: 0),
                actualRange: &actualRange
            )
            candidates.append(rect)
        }

        if let anchor = UnifiedPanelLayout.firstUsableAnchor(
            candidates: candidates,
            visibleFrames: NSScreen.screens.map(\.frame)
        ) {
            lastValidAnchor = anchor
        }
    }

    private func rimeKeyMapping(
        for event: NSEvent,
        modifiers: NSEvent.ModifierFlags
    ) -> RimeKeyMapping? {
        let specialKey: Int32?
        switch event.keyCode {
        case 36, 76: specialKey = RimeKey.return
        case 48: specialKey = RimeKey.tab
        case 51: specialKey = RimeKey.backspace
        case 53: specialKey = RimeKey.escape
        case 115: specialKey = RimeKey.home
        case 116: specialKey = RimeKey.pageUp
        case 119: specialKey = RimeKey.end
        case 121: specialKey = RimeKey.pageDown
        case 123: specialKey = RimeKey.left
        case 124: specialKey = RimeKey.right
        case 125: specialKey = RimeKey.down
        case 126: specialKey = RimeKey.up
        default:
            specialKey = nil
        }

        if let specialKey {
            return RimeKeyMapping(
                keyCode: specialKey,
                modifiers: rimeModifiers(from: modifiers)
            )
        }

        return RimeKeyboardMapper.printable(
            characters: event.characters,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            shift: modifiers.contains(.shift),
            control: modifiers.contains(.control)
        )
    }

    private func rimeModifiers(from modifiers: NSEvent.ModifierFlags) -> Int32 {
        var result: Int32 = 0
        if modifiers.contains(.shift) { result |= 1 }
        if modifiers.contains(.control) { result |= 4 }
        return result
    }

    private static let notFoundRange = NSRange(location: NSNotFound, length: 0)
}
