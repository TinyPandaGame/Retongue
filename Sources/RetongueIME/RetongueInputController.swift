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
    private var pasteAnchor: HostPasteAnchor?
    private var pasteWatch: Task<Void, Never>?
    private var reportedMark: NSRange?
    private var hostCommit: (before: String, resolved: InlineInput.HostCommit)?
    private let panelController = PreviewPanelController.shared
    private var displayed = ""
    private var active = false
    private var edit: SelectionEdit?
    private var editVisible = false
    private var editWatch: Task<Void, Never>?
    private var autoSelection = AutoSelection()
    private var selectionPoll: Task<Void, Never>?
    private var hostPID: pid_t?
    private struct AutomaticPreview {
        let cloudNotBefore = ContinuousClock.now + .milliseconds(500)
        let range: NSRange
        let keys: UInt32
        let version: Int
        let showHint: Bool
    }
    private var automatic: AutomaticPreview?

    override init!(server: IMKServer!, delegate: Any!, client inputClient: Any!) {
        super.init(server: server, delegate: delegate, client: inputClient)
        activeClient = inputClient as? any IMKTextInput
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged),
                                               name: TranslationService.changed, object: nil)
    }

    // IMK can create a controller before the installer's dictionary lock is
    // released. Only cache successful creation, never a transient failure.
    @discardableResult
    private func ensureInput() -> InlineInput? {
        if let input { return input }
        guard let engine = try? AppEnvironment.shared.makeEngine() else { return nil }
        let created = InlineInput(engine: engine)
        input = created
        syncDirection()
        return created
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
        item("Retongue 设置…", action: #selector(openSettings(_:)))
        menu.addItem(.separator())
        if service.translationEnabled {
            item("粘贴到当前句  \(InlinePaste.shortcut)", action: #selector(pasteIntoComposition(_:)))
            item("润色选中文字  \(SelectionAction.polish.shortcut)", action: #selector(polishSelection(_:)))
            item("翻译选中文字  \(pair.label)  \(SelectionAction.translate.shortcut)", action: #selector(translateSelection(_:)))
            menu.addItem(.separator())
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
        for (index, scene) in TranslationScene.allCases.enumerated() {
            item("云端场景 · \(scene.title)", action: #selector(chooseScene(_:)), tag: 30 + index,
                 checked: scene == service.scene)
        }
        menu.addItem(.separator())
        item("使用引导…", action: #selector(openGuide(_:)))
        item("检查更新…", action: #selector(checkForUpdates(_:)))
        return menu
    }

    @objc private func swapLanguages(_ sender: Any?) { service.select(service.direction.swapped) }

    @objc private func polishSelection(_ sender: Any?) { beginSelection(.polish) }
    @objc private func translateSelection(_ sender: Any?) { beginSelection(.translate) }

    @objc private func pasteIntoComposition(_ sender: Any?) {
        if !tryInlinePaste() { NSSound.beep() }
    }

    private func tryInlinePaste(requireComposition: Bool = false) -> Bool {
        if IsSecureEventInputEnabled() || SettingsWindow.shared.isEditing { discard(); return false }
        if hostCommit == nil, reconcileHostPaste() { return false }
        guard active, let client = activeClient, let input = ensureInput(), input.canPaste,
              !requireComposition || !displayed.isEmpty,
              !editVisible, input.pair == service.inputDirection else { return false }
        let revision = input.state.revision
        let pending = hostCommit
        let caret = client.selectedRange()
        let mark = client.markedRange()
        func current() -> Bool {
            guard active, let owner = activeClient, (owner as AnyObject) === (client as AnyObject),
                  input.state.revision == revision, input.pair == service.inputDirection, !editVisible,
                  !IsSecureEventInputEnabled(), !SettingsWindow.shared.isEditing else { return false }
            return client.selectedRange() == caret && client.markedRange() == mark
        }
        guard current() else { return false }
        let text = InlinePaste.plainText(from: .general)
        // The pasteboard owner may provide data lazily while focus changes.
        if IsSecureEventInputEnabled() || SettingsWindow.shared.isEditing { discard(); return false }
        guard let text, current() else { return false }
        var replacement: NSRange?
        if let pending {
            let length = client.length()
            guard mark.location == NSNotFound || mark.length == 0,
                  let anchor = pasteAnchor,
                  let range = anchor.committedRange(caret: caret, documentLength: length,
                      prefixes: [pending.before, pending.resolved.text], read: {
                          client.attributedSubstring(from: $0)?.string
                      }),
                  client.length() == length, current(), hostCommit != nil, pasteAnchor == anchor,
                  input.resume(pending.resolved, appending: text) else { return false }
            replacement = range
            hostCommit = nil
        } else {
            guard input.paste(text) else { return false }
        }
        timer?.cancel()
        timer = nil
        session?.reset()
        render(replacing: replacement)
        return true
    }

    /// A menu or mouse paste need never send a key event to the input method.
    /// Reclaim only our exact mark plus a verified insertion at the old caret.
    @discardableResult
    private func reconcileHostPaste(waitForInsertion: Bool = false) -> Bool {
        guard active, let client = activeClient, let input, let anchor = pasteAnchor else { return false }
        if IsSecureEventInputEnabled() || SettingsWindow.shared.isEditing { discard(); return true }
        let revision = input.state.revision
        func current() -> Bool {
            guard active, let owner = activeClient, (owner as AnyObject) === (client as AnyObject),
                  input.state.revision == revision, pasteAnchor == anchor else { return false }
            if IsSecureEventInputEnabled() || SettingsWindow.shared.isEditing { discard(); return false }
            return true
        }
        let mark = client.markedRange()
        let caret = client.selectedRange()
        guard current() else { return true }
        let pending = hostCommit
        let sameMark = pending == nil && mark == reportedMark
        // IMK can cache the old marked range after the editor unmarks. The
        // selection and length can already reflect the editor's completed paste.
        if sameMark && !anchor.caretMovedPastMark(caret) {
            pasteWatch?.cancel()
            pasteWatch = nil
            return false
        }
        // Some editors retain the raw preedit when they unmark, others use
        // the candidate returned by commitComposition. Both belong to us.
        let raw = pending?.before ?? displayed
        let resolved = pending?.resolved.text ?? raw
        let length = client.length()
        if waitForInsertion, mark.location == NSNotFound || mark.length == 0,
           anchor.isAtInsertionPoint(caret: caret, documentLength: length),
           [raw, resolved].contains(where: {
               anchor.replacingMark(length: $0.utf16.count).map { NSMaxRange($0.marked) == caret.location } == true
           }) {
            watchHostPaste(revision: revision)
            return true
        }
        func append() -> NSRange? {
            let prefixes = raw == resolved ? [raw] : [raw, resolved].sorted { $0.utf16.count > $1.utf16.count }
            for prefix in prefixes {
                guard let prefixAnchor = anchor.replacingMark(length: prefix.utf16.count),
                      let range = prefixAnchor.extendedRange(caret: caret, documentLength: length),
                      current(), let value = client.attributedSubstring(from: range),
                      !prefixes.contains(where: { $0.utf16.elementsEqual(value.string.utf16) }),
                      let addition = prefixAnchor.insertion(in: value.string, original: prefix, range: range)
                else { continue }
                guard client.markedRange() == mark, client.selectedRange() == caret, client.length() == length,
                      current(), input.pair == service.inputDirection else { return nil }
                let accepted = pending.map { input.resume($0.resolved, appending: addition) } ?? input.paste(addition)
                return accepted ? range : nil
            }
            return nil
        }
        // The host already owns the visible text. Never commit it again if
        // the focus moved, the old mark was edited, or the append is invalid.
        guard sameMark || mark.location == NSNotFound || mark.length == 0, let range = append() else {
            if current() && !(waitForInsertion && pending != nil) { discard() }
            return true
        }
        hostCommit = nil
        pasteWatch?.cancel()
        pasteWatch = nil
        timer?.cancel()
        timer = nil
        session?.reset()
        render(replacing: range)
        return true
    }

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
        autoSelection.interrupt()
        cancelSelection()
        if IsSecureEventInputEnabled() { discard(); return }
        if input?.pair == service.inputDirection {
            // Do not replay the current composition to a newly chosen endpoint.
            stop()
            input?.pauseTranslation()
            render()
        } else {
            syncDirection()
        }
    }

    private func syncDirection() {
        guard let input, input.pair != service.inputDirection else { return }
        stop()
        do {
            let effect = try input.change(to: service.inputDirection)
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
        finishNow(activeClient)
        UpdateWindow.shared.show()
    }

    @objc private func openGuide(_ sender: Any?) {
        finishNow(activeClient)
        SettingsWindow.shared.show(guide: true)
    }

    @objc func openSettings(_ sender: Any?) {
        finishNow(activeClient)
        SettingsWindow.shared.show()
    }

    override func activateServer(_ sender: Any!) {
        if active, let owner = activeClient, let next = sender as? any IMKTextInput,
           (owner as AnyObject) !== (next as AnyObject) {
            finishNow(owner)
        }
        cancelSelection()
        resetAnchor()
        activeClient = sender as? any IMKTextInput
        active = true
        startSelectionPoll()
        RetongueApplicationDelegate.presentSetupIfNeeded()
        if IsSecureEventInputEnabled() { discard(); return }
        ensureInput()
        syncDirection()
    }

    override func deactivateServer(_ sender: Any!) {
        stopSelectionPoll()
        finishNow(sender)
        active = false
        activeClient = nil
    }

    override func inputControllerWillClose() {
        stopSelectionPoll()
        active = false
        activeClient = nil
        discard()
        input = nil
        NotificationCenter.default.removeObserver(self)
        super.inputControllerWillClose()
    }

    override func commitComposition(_ sender: Any!) {
        if IsSecureEventInputEnabled() || SettingsWindow.shared.isEditing { discard(); return }
        guard hostCommit == nil else { return }
        guard active, let client = activeClient, let input, input.canPaste, let anchor = pasteAnchor,
              !displayed.isEmpty, client.markedRange() == reportedMark else { finishNow(sender); return }
        let before = displayed
        let resolved = input.commitForHost()
        let revision = input.state.revision
        end(resolved.text, in: client)
        guard active, let owner = activeClient, (owner as AnyObject) === (client as AnyObject),
              input.state.revision == revision, !IsSecureEventInputEnabled() else { return }
        // An input menu may stay open beyond the editor's short paste watch.
        // Keep the snapshot for an explicit paste until another key or focus change.
        pasteAnchor = anchor
        hostCommit = (before, resolved)
        watchHostPaste(revision: revision)
    }

    private func watchHostPaste(revision: UInt64) {
        guard pasteWatch == nil else { return }
        pasteWatch = Task { [weak self] in
            // An editor may unmark first, with or without calling commitComposition.
            for attempt in 1...10 {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                guard let self, self.active, self.input?.state.revision == revision else { return }
                self.reconcileHostPaste(waitForInsertion: self.hostCommit != nil || attempt < 10)
            }
            self?.pasteWatch = nil
        }
    }

    private func finishNow(_ sender: Any!) {
        if IsSecureEventInputEnabled() { discard(); return }
        let client = (sender as? any IMKTextInput) ?? activeClient
        if hostCommit != nil || (pasteAnchor != nil && client?.markedRange() != reportedMark) { discard(); return }
        let text = input?.finish()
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
        autoSelection.interrupt()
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
        service.translationEnabled && active && !IsSecureEventInputEnabled() && !SettingsWindow.shared.isEditing
            && displayed.isEmpty && input?.state.phase == .idle
    }

    // Notes handles Command shortcuts itself. Observe the aggregate count only,
    // without a key tap, clipboard access or reading any key's contents.
    private var keyCount: UInt32 {
        CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown)
    }

    private var canAutoTranslate: Bool {
        let enabled = UserDefaults.standard.object(forKey: AutoSelection.preferenceKey) as? Bool ?? true
        guard enabled, service.allowsTranslation, active, let hostPID, let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier == hostPID, app.bundleIdentifier != "com.google.Chrome",
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return false }
        return AutoSelection.Conditions(
            enabled: enabled,
            active: active, selected: RetongueApplication.sourceSelected,
            idle: displayed.isEmpty && input?.state.phase == .idle && input?.pair == service.inputDirection
                && hostCommit == nil && pasteWatch == nil,
            secure: IsSecureEventInputEnabled(), settings: SettingsWindow.shared.isEditing,
            pair: service.direction
        ).allowed
    }

    private func stopSelectionPoll() {
        selectionPoll?.cancel()
        selectionPoll = nil
        hostPID = nil
        autoSelection = AutoSelection()
    }

    private func startSelectionPoll() {
        stopSelectionPoll()
        hostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        selectionPoll = Task { [weak self] in
            while !Task.isCancelled {
                guard self?.active == true else { return }
                self?.pollSelection()
                let delay = self?.autoSelection.waiting == true || self?.automatic != nil ? 50 : 125
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            }
        }
    }

    private func pollSelection() {
        if let preview = automatic {
            if !validPreview(preview) { cancelSelection() }
            return
        }
        if input == nil, AppEnvironment.shared.runtime != nil, !IsSecureEventInputEnabled(),
           !SettingsWindow.shared.isEditing { ensureInput() }
        guard !editVisible, edit == nil, canAutoTranslate, let client = activeClient else {
            autoSelection.interrupt()
            return
        }
        let range = client.selectedRange()
        let length = range.length > 0 && range.length <= AutoSelection.limit && range.location == 0
            ? client.length() : 0
        let keys = keyCount
        guard !Task.isCancelled, autoSelection.observe(range, length: length, keys: keys,
                                                       now: ProcessInfo.processInfo.systemUptime)
        else { return }
        let preview = AutomaticPreview(range: range, keys: keys, version: service.version,
            showHint: !UserDefaults.standard.bool(forKey: AutoSelection.hintKey))
        guard validPreview(preview) else { return }
        beginSelection(.translate, automatic: preview)
    }

    private func validPreview(_ preview: AutomaticPreview, confirming: Bool = false) -> Bool {
        guard canAutoTranslate, let client = activeClient, service.version == preview.version,
              client.selectedRange() == preview.range,
              AutoSelection.full(preview.range, length: client.length()),
              canAutoTranslate, let owner = activeClient, (owner as AnyObject) === (client as AnyObject)
        else { return false }
        return keyCount &- preview.keys <= (confirming ? 1 : 0)
    }

    private func cancelSelection() {
        guard editVisible || edit != nil || automatic != nil else { return }
        automatic = nil
        autoSelection.interrupt()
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

    private func unchanged(_ request: SelectionEdit, confirming: Bool = false) -> Bool {
        guard edit === request, canEdit, let client = activeClient else { return false }
        if let automatic, !validPreview(automatic, confirming: confirming) { return false }
        let matches = request.matches(client as AnyObject, range: client.selectedRange(), allowed: canEdit) {
            selectedText(client, $0)
        }
        return matches && edit === request && canEdit
            && (automatic.map { validPreview($0, confirming: confirming) } ?? true)
    }

    private func beginSelection(_ action: SelectionAction, automatic preview: AutomaticPreview? = nil) {
        cancelSelection()
        autoSelection.interrupt()
        if IsSecureEventInputEnabled() { discard(); return }
        guard canEdit, let client = activeClient else {
            if preview == nil { NSSound.beep() }
            return
        }
        let range = client.selectedRange()
        guard canEdit else { return }
        if let preview {
            guard range == preview.range, validPreview(preview),
                  !autoSelection.promptedForService || service.hasKey || service.prefersApple
                    || service.direction.canUseWithoutKey else { return }
        }
        resetAnchor()
        captureCaretAnchor(client: client)
        if action == .translate && service.direction.direct {
            guard preview == nil else { return }
            selectionFailure("输入和输出语言相同，请切换方向或选择润色")
            return
        }
        do {
            let request = try SelectionEdit(client as AnyObject, range: range, allowed: canEdit,
                                            automatic: preview != nil) { range in
                if let preview, !validPreview(preview) { return nil }
                guard let value = selectedText(client, range) else { return nil }
                if let preview {
                    guard validPreview(preview), autoSelection.accepts(value, source: service.direction.source)
                    else { return nil }
                }
                return value
            }
            guard canEdit, let session, session.setLanguages(service.direction) else {
                guard preview == nil else { return }
                selectionFailure("无法启动服务，请检查语言设置")
                return
            }
            edit = request
            automatic = preview
            if preview != nil {
                processSelection(request, action)
                return
            }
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
            guard preview == nil else { return }
            selectionFailure(error.hint)
        } catch {
            guard preview == nil else { return }
            selectionFailure("无法获取选中文字")
        }
    }

    private func processSelection(_ request: SelectionEdit, _ action: SelectionAction) {
        guard unchanged(request), let session else { cancelSelection(); return }
        let title = action == .polish ? "原文润色" : service.direction.label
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
        let progress = request.count > 1 ? " · \(current + 1)/\(request.count)" : ""
        showSelection(title, detail: detail + progress, working: true)
        guard edit === request else { return }
        session.translate(text: part, reading: "", polish: action == .polish,
                          cloudNotBefore: automatic?.cloudNotBefore, onRoute: {
            [weak self, weak request] _ in
            guard let self, let request, self.edit === request else { return }
            if !self.unchanged(request) { self.cancelSelection() }
        }) { [weak self, weak request] value, final, error in
            guard final, let self, let request, self.edit === request, request.completed == current else { return }
            guard self.unchanged(request) else { self.cancelSelection(); return }
            if error {
                if self.automatic != nil, self.session?.currentRoute == .needsService {
                    self.autoSelection.markServicePrompt()
                }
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
        let preview = automatic
        cancelSelection()
        automatic = preview
        showSelection("原文已保留", detail: message)
    }

    private func showSelection(_ title: String, detail: String, result: String? = nil, working: Bool = false) {
        guard canEdit, let client = activeClient else { cancelSelection(); return }
        let anchor = lastValidAnchor ?? NSRect(origin: NSEvent.mouseLocation, size: .zero)
        editVisible = true
        let hint = automatic?.showHint == true ? "可以在设置里关闭全选自动翻译。" : nil
        if hint != nil && !UserDefaults.standard.bool(forKey: AutoSelection.hintKey) {
            UserDefaults.standard.set(true, forKey: AutoSelection.hintKey)
        }
        SelectionPanel.shared.show(owner: self, anchor: anchor, level: client.windowLevel(),
            title: title, detail: detail, result: result, working: working, hint: hint,
            cancel: { [weak self] in self?.cancelSelection() },
            confirm: { [weak self, weak request = edit] in
                guard let self, let request, self.edit === request else { return }
                self.confirmSelection()
            })
    }

    private func confirmSelection() {
        guard let request = edit, let result = request.result, unchanged(request, confirming: true),
              let client = activeClient else { cancelSelection(); return }
        let preview = automatic
        cancelSelection()
        guard canEdit, client.selectedRange() == request.range else { return }
        if let preview, !validPreview(preview, confirming: true) { return }
        autoSelection.replaced(result)
        client.insertText(result, replacementRange: request.range)
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event, event.type == .keyDown else { return false }
        if IsSecureEventInputEnabled() || SettingsWindow.shared.isEditing { discard(); return false }
        guard let client = (sender as? any IMKTextInput) ?? activeClient else { return false }
        if let owner = activeClient, (owner as AnyObject) !== (client as AnyObject) {
            finishNow(owner)
        }
        activeClient = client
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        active = true
        if selectionPoll == nil { startSelectionPoll() }
        guard let input = ensureInput() else { return false }
        let held = flags.intersection([.command, .control, .option, .shift])
        if held == [.command] && event.keyCode == 0 {
            if !event.isARepeat, canAutoTranslate, !editVisible {
                autoSelection.willSelectAll(keys: keyCount)
            }
        } else {
            if event.isARepeat { autoSelection.interrupt() }
            else { autoSelection.handledKey(keys: keyCount, now: ProcessInfo.processInfo.systemUptime) }
        }
        if automatic != nil {
            if held.isEmpty && event.keyCode == 53 { cancelSelection(); return true }
            if held.isEmpty && (event.keyCode == 36 || event.keyCode == 76) {
                if edit?.result != nil { confirmSelection() }
                else if edit == nil { cancelSelection() }
                return true
            }
            cancelSelection()
            guard held == [.control, .option], SelectionAction(keyCode: event.keyCode) != nil else { return false }
        }
        let composing = input.state.phase != .idle && !displayed.isEmpty
        if service.allowsTranslation, !editVisible, !input.pair.direct, InlinePaste.shouldInsert(event.keyCode, held, composing: composing) {
            if event.isARepeat { return true }
            if tryInlinePaste(requireComposition: held == [.command]) { return true }
            if held == [.command] { return false }
            NSSound.beep()
            return true
        }
        if hostCommit != nil && pasteWatch == nil { discard() }
        reconcileHostPaste()
        guard active, !IsSecureEventInputEnabled(), !SettingsWindow.shared.isEditing else { return false }
        if InlinePaste.isSystemEdit(event.keyCode, held), !editVisible { return false }
        if held == [.control, .option], let action = SelectionAction(keyCode: event.keyCode) {
            guard service.translationEnabled, input.state.phase == .idle, displayed.isEmpty else { return false }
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
        guard input.pair == service.inputDirection else { return false }
        guard flags.isDisjoint(with: [.command, .control, .option]),
              let key = rimeKeyMapping(for: event, modifiers: flags) else {
            finishNow(sender)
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
            if !displayed.isEmpty { finishNow(client) }
            return false
        case .commit(let text):
            end(text, in: client)
            if !text.isEmpty { autoSelection.committed() }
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
                    guard let self, self.input?.state.revision == revision, !self.reconcileHostPaste(waitForInsertion: true) else { return }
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
        guard service.allowsTranslation, let input, input.pair == service.direction,
              activeClient != nil, !input.state.original.isEmpty else { return }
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
            guard let self, self.input?.state.revision == revision, !self.reconcileHostPaste(waitForInsertion: true) else { return }
            self.render()
        }) {
            [weak self] text, final, error in
            guard let self, let input = self.input, input.state.revision == revision,
                  self.activeClient != nil, !self.reconcileHostPaste(waitForInsertion: true) else { return }
            if IsSecureEventInputEnabled() { self.discard(); return }
            if error { input.fail(text, revision: revision) }
            else { input.receive(text, final: final, revision: revision) }
            self.render()
        }
    }

    private func render(replacing range: NSRange? = nil) {
        guard let client = activeClient, let input else { return }
        pasteWatch?.cancel()
        pasteWatch = nil
        layoutRefresh?.cancel()
        let state = input.state
        let marked = state.marked
        if displayed != marked || range != nil {
            if displayed.isEmpty && range == nil {
                // A web editor can temporarily lose the insertion point when
                // replacing its selection with the first marked character.
                resetAnchor()
                captureCaretAnchor(client: client)
                guard active, input.state.revision == state.revision else { return }
            }
            displayed = marked
            client.setMarkedText(marked, selectionRange: NSRange(location: marked.utf16.count, length: 0),
                                 replacementRange: range ?? Self.notFoundRange)
        }
        guard input.state.revision == state.revision else { return }
        if marked.isEmpty {
            resetAnchor()
            panelController.hide(owner: self)
            return
        }
        guard let anchor = captureCaretAnchor(client: client, trackPaste: !input.pair.direct) else {
            panelController.hide(owner: self)
            return
        }
        guard active, input.state.revision == state.revision else { return }
        showPanel(input, client: client, anchor: anchor)
        guard state.phase == .choosing || pasteAnchor != nil else { return }
        // A host paste or a layout change can happen without another key.
        let revision = state.revision
        layoutRefresh = Task { [weak self] in
            var position = anchor
            var delay = 50
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                delay = 300
                guard let self, self.active, let input = self.input, input.state.revision == revision,
                      let client = self.activeClient, !self.reconcileHostPaste(waitForInsertion: true) else { return }
                if IsSecureEventInputEnabled() { self.discard(); return }
                if input.state.phase != .choosing { continue }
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
                  input.pair == self.service.inputDirection, !self.reconcileHostPaste() else { return }
            if IsSecureEventInputEnabled() || SettingsWindow.shared.isEditing { self.discard(); return }
            _ = self.dispatchKey(code, shift: false, input: input, client: client)
        }
    }

    private func resetAnchor() {
        pasteAnchor = nil
        pasteWatch?.cancel()
        pasteWatch = nil
        reportedMark = nil
        hostCommit = nil
        layoutRefresh?.cancel()
        layoutRefresh = nil
        lastValidAnchor = nil
        fallbackPointer = nil
    }

    @discardableResult
    private func captureCaretAnchor(client: any IMKTextInput, trackPaste: Bool = false) -> NSRect? {
        let screens = NSScreen.screens.map(\.frame)
        let marked = displayed.isEmpty ? Self.notFoundRange : client.markedRange()
        if trackPaste {
            if marked.length != displayed.utf16.count || marked.location == NSNotFound {
                pasteAnchor = nil
            } else if pasteAnchor == nil {
                // Retry on the next render if the host hasn't published the new length yet.
                pasteAnchor = HostPasteAnchor(marked: marked, documentLength: client.length())
            } else {
                // After an explicit replacement IMK may report the old caret as
                // the mark's origin. Keep the verified document offset separate.
                pasteAnchor = pasteAnchor?.replacingMark(length: marked.length)
            }
            reportedMark = marked
        }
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
