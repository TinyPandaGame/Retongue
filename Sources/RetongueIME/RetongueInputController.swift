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

    override init!(server: IMKServer!, delegate: Any!, client inputClient: Any!) {
        super.init(server: server, delegate: delegate, client: inputClient)
        activeClient = inputClient as? any IMKTextInput
        if let engine = try? AppEnvironment.shared.makeEngine() {
            input = InlineInput(engine: engine)
        }
    }

    override func menu() -> NSMenu! {
        let menu = NSMenu()
        menu.addItem(withTitle: "简 → 英", action: nil, keyEquivalent: "").isEnabled = false
        let settings = menu.addItem(withTitle: "Retongue 设置…", action: #selector(openSettings(_:)), keyEquivalent: "")
        settings.target = self
        return menu
    }

    @objc func openSettings(_ sender: Any?) {
        commitComposition(activeClient)
        SettingsWindow.shared.show()
    }

    override func activateServer(_ sender: Any!) {
        activeClient = sender as? any IMKTextInput
    }

    override func deactivateServer(_ sender: Any!) {
        commitComposition(sender)
        lastValidAnchor = nil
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
        if IsSecureEventInputEnabled() { discard(); return false }
        guard let client = (sender as? any IMKTextInput) ?? activeClient else { return false }
        activeClient = client
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.isDisjoint(with: [.command, .control, .option]),
              let key = rimeKeyMapping(for: event, modifiers: flags) else {
            commitComposition(sender)
            return false
        }

        let previous = input.state.revision
        switch input.key(key.keyCode, shift: flags.contains(.shift)) {
        case .pass:
            if !displayed.isEmpty { commitComposition(sender) }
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
        guard let session, service.hasKey else {
            input.fail("请先在菜单里填写 API key", revision: revision)
            render()
            return
        }
        render()
        guard input.state.revision == revision else { return }
        if IsSecureEventInputEnabled() { discard(); return }
        session.start(text: input.state.original, reading: input.state.reading, alternative: alternative) {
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
        panelController.update(owner: self, state: state, snapshot: input.snapshot,
                               anchor: anchor, windowLevel: client.windowLevel())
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
