import AppKit
import SwiftUI

/// This accessory app has no Edit menu. Route editing commands only inside its settings window.
@MainActor
final class SettingsPanel: NSWindow {
    weak var keyEntry: KeyEntryView?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard event.type == .keyDown, modifiers == .command,
              let editor = firstResponder as? NSTextView, editor.isFieldEditor,
              let key = event.charactersIgnoringModifiers?.lowercased() else {
            return super.performKeyEquivalent(with: event)
        }
        if let entry = keyEntry, entry.field.currentEditor() === editor,
           entry.performEdit(key) { return true }
        switch key {
        case "a": editor.selectAll(nil)
        case "c": editor.copy(nil)
        case "x": editor.cut(nil)
        case "v": editor.pasteAsPlainText(nil)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    // The active AppKit field editor normally receives the click instead of the text field.
    override func sendEvent(_ event: NSEvent) {
        if let entry = keyEntry, let menu = entry.menuForClick(event) {
            NSMenu.popUpContextMenu(menu, with: event, for: entry)
            return
        }
        super.sendEvent(event)
    }
}

struct APIKeyField: NSViewRepresentable {
    @Binding var text: String
    let revealed: Bool
    let prompt: String

    func makeNSView(context: Context) -> KeyEntryView { KeyEntryView() }

    func updateNSView(_ view: KeyEntryView, context: Context) {
        view.changed = { text = $0 }
        view.configure(value: text, revealed: revealed, prompt: prompt)
    }

    static func dismantleNSView(_ view: KeyEntryView, coordinator: ()) {
        view.changed = nil
        view.field.stringValue = ""
    }
}

@MainActor
final class KeyEntryView: NSView, NSTextFieldDelegate {
    private(set) var field: NSTextField = NSSecureTextField()
    var changed: ((String) -> Void)?
    var pasteboard = NSPasteboard.general

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        (window as? SettingsPanel)?.keyEntry = self
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let panel = window as? SettingsPanel, panel.keyEntry === self { panel.keyEntry = nil }
        super.viewWillMove(toWindow: newWindow)
    }

    func configure(value: String, revealed: Bool, prompt: String) {
        if field.superview == nil || (field is NSSecureTextField) == revealed {
            let selection = field.currentEditor()?.selectedRange
            field.delegate = nil
            field.removeFromSuperview()
            field.stringValue = ""
            field = revealed ? NSTextField() : NSSecureTextField()
            field.delegate = self
            field.controlSize = .large
            if revealed {
                field.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize(for: .large), weight: .regular)
            }
            field.bezelStyle = .roundedBezel
            field.usesSingleLineMode = true
            field.lineBreakMode = .byClipping
            field.setAccessibilityLabel("API key")
            field.identifier = .init("Retongue.APIKey")
            field.frame = bounds
            field.autoresizingMask = [.width, .height]
            field.stringValue = value
            addSubview(field)
            if let selection, NSMaxRange(selection) <= value.utf16.count, window?.isKeyWindow == true {
                window?.makeFirstResponder(field)
                field.currentEditor()?.selectedRange = selection
            }
        }
        field.placeholderString = prompt
        if field.stringValue != value { field.stringValue = value }
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
        guard let editor = field.currentEditor() as? NSTextView else { return }
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.allowsUndo = false
    }

    func controlTextDidChange(_ notification: Notification) {
        changed?(field.stringValue)
    }

    @discardableResult
    func performEdit(_ key: String) -> Bool {
        guard let editor = field.currentEditor() as? NSTextView else { return false }
        let range = editor.selectedRange()
        switch key {
        case "a":
            editor.selectAll(nil)
        case "c", "x":
            guard range.length > 0, NSMaxRange(range) <= editor.string.utf16.count else { return true }
            let selected = (editor.string as NSString).substring(with: range)
            let item = NSPasteboardItem()
            item.setString(selected, forType: .string)
            item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
            pasteboard.prepareForNewContents(with: .currentHostOnly)
            if pasteboard.writeObjects([item]), key == "x" {
                editor.insertText("", replacementRange: range)
            }
        case "v":
            guard let value = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty, !value.contains(where: \.isNewline) else { return true }
            editor.insertText(value, replacementRange: range)
        default: return false
        }
        return true
    }

    func menuForClick(_ event: NSEvent) -> NSMenu? {
        guard event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)),
              let window, event.window === window, !isHiddenOrHasHiddenAncestor,
              field.bounds.contains(field.convert(event.locationInWindow, from: nil)) else { return nil }
        if field.currentEditor() == nil { window.makeFirstResponder(field) }
        guard let editor = field.currentEditor() else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (key, label) in [("x", "剪切"), ("c", "复制"), ("v", "粘贴"), ("a", "全选")] {
            let item = menu.addItem(withTitle: label, action: #selector(edit(_:)), keyEquivalent: key)
            item.target = self
            if key == "c" || key == "x" { item.isEnabled = editor.selectedRange.length > 0 }
        }
        return menu
    }

    @objc private func edit(_ item: NSMenuItem) { performEdit(item.keyEquivalent) }
}
