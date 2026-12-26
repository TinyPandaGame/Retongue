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
    private var fallbackPointer: NSPoint?
    private var layoutRefresh: Task<Void, Never>?
    private let panelController = PreviewPanelController.shared
    private var displayed = ""
    private var active = false
    private var edit: SelectionEdit?
    private var editVisible = false
    private var editWatch: Task<Void, Never>?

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
        item("润色选中文字  \(SelectionAction.polish.shortcut)", action: #selector(polishSelection(_:)))
        item("翻译选中文字  \(pair.label)  \(SelectionAction.translate.shortcut)", action: #selector(translateSelection(_:)))
        menu.addItem(.separator())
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
        for (index, scene) in TranslationScene.allCases.enumerated() {
            item("云端场景 · \(scene.title)", action: #selector(chooseScene(_:)), tag: 30 + index,
                 checked: scene == service.scene)
        }
        menu.addItem(.separator())
        item("Retongue 设置…", action: #selector(openSettings(_:)))
        item("使用引导…", action: #selector(openGuide(_:)))
        item("检查更新…", action: #selector(checkForUpdates(_:)))
        return menu
    }

    @objc private func swapLanguages(_ sender: Any?) { service.select(service.direction.swapped) }

    @objc private func polishSelection(_ sender: Any?) { beginSelection(.polish) }
    @objc private func translateSelection(_ sender: Any?) { beginSelection(.translate) }

    // IMKit wraps the selected item in a dictionary. AppKit sends it directly.
    private func menuEntry(_ sender: Any?) -> NSMenuItem? {
        (sender as? NSMenuItem) ?? ((sender as? NSDictionary)?[kIMKCommandMenuItemName] as? NSMenuItem)
    }

    @objc private func chooseScene(_ sender: Any?) {
        guard let tag = menuEntry(sender)?.tag, tag >= 30,
              TranslationScene.allCases.indices.contains(tag - 30) else { return }
        service.selectScene(TranslationScene.allCases[tag - 30])
    }

    @objc private func chooseLanguage(_ sender: Any?) {
        guard let entry = menuEntry(sender),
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
        cancelSelection()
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
        cancelSelection()
        resetAnchor()
        activeClient = sender as? any IMKTextInput
        active = true
        RetongueApplicationDelegate.presentSetupIfNeeded()
        if IsSecureEventInputEnabled() { discard(); return }
        syncDirection()
    }

    override func deactivateServer(_ sender: Any!) {
        commitComposition(sender)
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
        cancelSelection()
        resetAnchor()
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

    private var canEdit: Bool {
        active && !IsSecureEventInputEnabled() && !SettingsWindow.shared.isEditing
            && displayed.isEmpty && input?.state.phase == .idle
    }

    private func cancelSelection() {
        guard editVisible || edit != nil else { return }
        editWatch?.cancel()
        editWatch = nil
        editVisible = false
        edit = nil
        session?.reset()
        SelectionPanel.shared.hide(owner: self)
    }

    private func selectedText(_ client: any IMKTextInput, _ range: NSRange) -> String? {
        guard canEdit, client.selectedRange() == range else { return nil }
        let value: NSAttributedString? = client.attributedSubstring(from: range)
        guard canEdit, value?.length == range.length, client.selectedRange() == range else { return nil }
        return value?.string
    }

    private func unchanged(_ request: SelectionEdit) -> Bool {
        guard edit === request, canEdit, let client = activeClient else { return false }
        let matches = request.matches(client as AnyObject, range: client.selectedRange(), allowed: canEdit) {
            selectedText(client, $0)
        }
        return matches && edit === request && canEdit
    }

    private func beginSelection(_ action: SelectionAction) {
        cancelSelection()
        if IsSecureEventInputEnabled() { discard(); return }
        guard canEdit, let client = activeClient else { NSSound.beep(); return }
        let range = client.selectedRange()
        guard canEdit else { return }
        resetAnchor()
        captureCaretAnchor(client: client)
        if action == .translate && service.direction.direct {
            selectionFailure("输入和输出语言相同，请切换方向或选择润色")
            return
        }
        do {
            let request = try SelectionEdit(client as AnyObject, range: range, allowed: canEdit) {
                selectedText(client, $0)
            }
            guard canEdit, let session, session.setLanguages(service.direction) else {
                selectionFailure("无法启动服务，请检查语言设置")
                return
            }
            edit = request
            let version = service.version
            editWatch = Task { [weak self, weak request] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                    guard let self, let request, self.edit === request else { return }
                    guard self.canEdit, self.service.version == version,
                          self.activeClient?.selectedRange() == request.range else {
                        self.cancelSelection()
                        return
                    }
                }
            }
            processSelection(request, action)
        } catch let error as SelectionEdit.Failure {
            selectionFailure(error.hint)
        } catch {
            selectionFailure("无法获取选中文字")
        }
    }

    private func processSelection(_ request: SelectionEdit, _ action: SelectionAction) {
        guard unchanged(request), let session else { cancelSelection(); return }
        let title = action == .polish ? "原文润色" : "翻译  " + service.direction.label
        let detail: String
        switch session.currentRoute {
        case .apple: detail = "Apple 本地"
        case .builtIn: detail = "本机简繁转换"
        case .cloud: detail = service.cloudName + " · " + service.scene.title
        default: detail = "正在准备"
        }
        if let result = request.result {
            session.reset()
            showSelection(title, detail: detail, result: result)
            return
        }
        guard let part = request.next else { cancelSelection(); return }
        let current = request.completed
        showSelection(title, detail: "\(detail)  ·  \(current + 1) / \(request.count)", working: true)
        guard edit === request else { return }
        session.translate(text: part, reading: "", polish: action == .polish, onRoute: {
            [weak self, weak request] _ in
            guard let self, let request, self.edit === request else { return }
            if !self.unchanged(request) { self.cancelSelection() }
        }) { [weak self, weak request] value, final, error in
            guard final, let self, let request, self.edit === request, request.completed == current else { return }
            guard self.unchanged(request) else { self.cancelSelection(); return }
            if error {
                let hint = value.replacingOccurrences(of: "回车重试", with: "按 \(action.shortcut) 重试")
                self.selectionFailure(hint)
                return
            }
            guard request.accept(value) else {
                self.selectionFailure("没有收到完整结果，请重新选择")
                return
            }
            self.processSelection(request, action)
        }
    }

    private func selectionFailure(_ message: String) {
        cancelSelection()
        showSelection("原文已保留", detail: message)
    }

    private func showSelection(_ title: String, detail: String, result: String? = nil, working: Bool = false) {
        guard canEdit, let client = activeClient else { cancelSelection(); return }
        let anchor = lastValidAnchor ?? NSRect(origin: NSEvent.mouseLocation, size: .zero)
        editVisible = true
        SelectionPanel.shared.show(owner: self, anchor: anchor, level: client.windowLevel(),
            title: title, detail: detail, result: result, working: working,
            cancel: { [weak self] in self?.cancelSelection() },
            confirm: { [weak self, weak request = edit] in
                guard let self, let request, self.edit === request else { return }
                self.confirmSelection()
            })
    }

    private func confirmSelection() {
        guard let request = edit, let result = request.result, unchanged(request),
              let client = activeClient else { cancelSelection(); return }
        cancelSelection()
        guard canEdit, client.selectedRange() == request.range else { return }
        client.insertText(result, replacementRange: request.range)
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event, event.type == .keyDown, let input else { return false }
        if IsSecureEventInputEnabled() || SettingsWindow.shared.isEditing { discard(); return false }
        guard let client = (sender as? any IMKTextInput) ?? activeClient else { return false }
        activeClient = client
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        active = true
        let held = flags.intersection([.command, .control, .option, .shift])
        if held == [.control, .option], let action = SelectionAction(keyCode: event.keyCode) {
            guard input.state.phase == .idle, displayed.isEmpty else { return false }
            if !event.isARepeat { beginSelection(action) }
            return true
        }
        if editVisible {
            if held.isEmpty && event.keyCode == 53 { cancelSelection(); return true }
            if held.isEmpty && (event.keyCode == 36 || event.keyCode == 76) {
                if edit?.result != nil { confirmSelection() }
                else if edit == nil { cancelSelection() }
                return true
            }
            cancelSelection()
        }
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
        layoutRefresh?.cancel()
        let state = input.state
        let marked = state.marked
        if displayed != marked {
            if displayed.isEmpty {
                // A web editor can temporarily lose the insertion point when
                // replacing its selection with the first marked character.
                resetAnchor()
                captureCaretAnchor(client: client)
                guard active, input.state.revision == state.revision else { return }
            }
            displayed = marked
            client.setMarkedText(marked, selectionRange: NSRange(location: marked.utf16.count, length: 0),
                                 replacementRange: Self.notFoundRange)
        }
        guard input.state.revision == state.revision else { return }
        if marked.isEmpty {
            resetAnchor()
            panelController.hide(owner: self)
            return
        }
        guard let anchor = captureCaretAnchor(client: client) else {
            panelController.hide(owner: self)
            return
        }
        guard active, input.state.revision == state.revision else { return }
        showPanel(input, client: client, anchor: anchor)
        guard state.phase == .choosing else { return }
        // Give the host a layout pass after setMarkedText. Only refresh geometry:
        // don't re-send text, replay a key or start another translation.
        let revision = state.revision
        layoutRefresh = Task { [weak self] in
            var position = anchor
            var delay = 50
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                // Scrolling and window moves can happen without another key.
                // Only the active candidate row needs to follow those changes.
                delay = 300
                guard let self, self.active, let input = self.input, input.state.revision == revision,
                      let client = self.activeClient, self.panelController.isShowing(for: self) else { return }
                if IsSecureEventInputEnabled() { self.discard(); return }
                guard let next = self.captureCaretAnchor(client: client),
                      !Task.isCancelled, self.active, input.state.revision == revision,
                      self.panelController.isShowing(for: self) else { return }
                if next != position {
                    self.showPanel(input, client: client, anchor: next)
                    position = next
                }
            }
        }
    }

    private func showPanel(_ input: InlineInput, client: any IMKTextInput, anchor: NSRect) {
        let state = input.state
        let notice: String?
        switch session?.currentRoute {
        case .cloud(let fallback):
            let label = service.scene == .daily ? nil : service.scene.title
            if fallback {
                notice = "本地不支持，已切至 " + service.cloudName + (label.map { " · " + $0 } ?? "")
            } else {
                notice = label
            }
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

    private func resetAnchor() {
        layoutRefresh?.cancel()
        layoutRefresh = nil
        lastValidAnchor = nil
        fallbackPointer = nil
    }

    @discardableResult
    private func captureCaretAnchor(client: any IMKTextInput) -> NSRect? {
        let screens = NSScreen.screens.map(\.frame)
        let marked = displayed.isEmpty ? Self.notFoundRange : client.markedRange()
        lastValidAnchor = CaretGeometry.resolve(
            marked: marked, selected: client.selectedRange(), previous: lastValidAnchor,
            screens: screens, firstRect: { range in
                var actual = Self.notFoundRange
                let rect = client.firstRect(forCharacterRange: range, actualRange: &actual)
                return (CaretGeometry.screenRect(rect), actual)
            }, lineRect: { index in
                var line = NSRect.zero
                _ = client.attributes(forCharacterIndex: index, lineHeightRectangle: &line)
                return line
            })
        if let lastValidAnchor { return lastValidAnchor }
        if fallbackPointer == nil {
            fallbackPointer = NSEvent.mouseLocation
        }
        return UnifiedPanelLayout.candidateAnchor(
            carets: [], line: .zero, previous: nil, pointer: fallbackPointer, screens: screens
        )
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
