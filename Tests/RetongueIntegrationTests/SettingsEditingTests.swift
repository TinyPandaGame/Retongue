import AppKit
import SwiftUI
import XCTest
@testable import RetongueIME

@MainActor
final class SettingsEditingTests: XCTestCase {
    private func command(_ letter: String, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                       timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                       characters: letter, charactersIgnoringModifiers: letter,
                                       isARepeat: false, keyCode: ["a": 0, "c": 8, "v": 9, "x": 7][letter] ?? 12))
    }

    func testSettingsCanSelectAllWithoutApplicationEditMenu() throws {
        _ = NSApplication.shared
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 235, height: 28))
        let panel = SettingsPanel(contentRect: field.frame, styleMask: .titled, backing: .buffered, defer: false)
        panel.contentView?.addSubview(field)
        field.stringValue = "sample"
        XCTAssertTrue(panel.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor())
        editor.selectedRange = NSRange(location: 0, length: 0)
        XCTAssertTrue(panel.performKeyEquivalent(with: try command("a", in: panel)))
        XCTAssertEqual(editor.selectedRange.length, 6)
    }

    func testVisibleKeyCanBeEditedInPlaceAndHiddenAgain() throws {
        _ = NSApplication.shared
        let entry = KeyEntryView(frame: NSRect(x: 0, y: 0, width: 280, height: 30))
        let panel = SettingsPanel(contentRect: entry.frame, styleMask: .titled, backing: .buffered, defer: false)
        panel.contentView?.addSubview(entry)
        var draft = "before-old-after"
        entry.changed = { draft = $0 }
        entry.configure(value: draft, revealed: false, prompt: "")
        entry.configure(value: draft, revealed: true, prompt: "")
        XCTAssertTrue(entry.field.isEditable)
        XCTAssertTrue(panel.makeFirstResponder(entry.field))
        let editor = try XCTUnwrap(entry.field.currentEditor() as? NSTextView)
        editor.selectedRange = NSRange(location: 7, length: 3)
        editor.insertText("new", replacementRange: editor.selectedRange())
        XCTAssertTrue(draft == "before-new-after")
        entry.configure(value: draft, revealed: false, prompt: "")
        XCTAssertTrue(entry.field is NSSecureTextField)
        XCTAssertTrue(entry.field.stringValue == "before-new-after")
        entry.configure(value: draft, revealed: true, prompt: "")
        XCTAssertTrue(entry.field.stringValue == "before-new-after")
        XCTAssertTrue(panel.makeFirstResponder(entry.field))
        let next = try XCTUnwrap(entry.field.currentEditor() as? NSTextView)
        next.selectAll(nil)
        next.deleteBackward(nil)
        XCTAssertTrue(draft.isEmpty)
        next.insertText("replacement", replacementRange: next.selectedRange())
        XCTAssertTrue(draft == "replacement")
    }

    func testSwiftUIHostedControlClickAndCutWithShortcuts() throws {
        _ = NSApplication.shared
        var draft = "one-two-three"
        let binding = Binding<String>(get: { draft }, set: { draft = $0 })
        let root = APIKeyField(text: binding, revealed: false, prompt: "API key")
            .frame(width: 280, height: 30).padding(20)
        let panel = SettingsPanel(contentViewController: NSHostingController(rootView: root))
        panel.setContentSize(NSSize(width: 320, height: 70))
        panel.contentView?.layoutSubtreeIfNeeded()
        let entry = try XCTUnwrap(panel.keyEntry)
        XCTAssertGreaterThan(entry.field.bounds.width, 250)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        entry.pasteboard = board
        func menu(at point: NSPoint) throws -> NSMenu? {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point,
                modifierFlags: .control, timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
            return entry.menuForClick(event)
        }
        let outside = entry.field.convert(NSPoint(x: -10, y: 15), to: nil)
        XCTAssertNil(try menu(at: outside))
        let inside = entry.field.convert(NSPoint(x: 35, y: 15), to: nil)
        XCTAssertNotNil(try menu(at: inside))
        let editor = try XCTUnwrap(entry.field.currentEditor())
        editor.selectedRange = NSRange(location: 4, length: 3)
        XCTAssertTrue(panel.performKeyEquivalent(with: try command("x", in: panel)))
        XCTAssertTrue(board.string(forType: .string) == "two")
        XCTAssertTrue(draft == "one--three")
        XCTAssertTrue(panel.performKeyEquivalent(with: try command("v", in: panel)))
        XCTAssertTrue(draft == "one-two-three")
        panel.makeFirstResponder(nil)
    }

    func testCopyPasteAndMenuInBothModes() throws {
        _ = NSApplication.shared
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let entry = KeyEntryView(frame: NSRect(x: 0, y: 0, width: 255, height: 30))
        entry.pasteboard = board
        let panel = SettingsPanel(contentRect: entry.frame, styleMask: .titled, backing: .buffered, defer: false)
        panel.contentView?.addSubview(entry)
        XCTAssertTrue(panel.keyEntry === entry)
        for show in [false, true, false] {
            var draft = "sample"
            entry.changed = { draft = $0 }
            entry.configure(value: draft, revealed: show, prompt: "API key")
            XCTAssertEqual(entry.field is NSSecureTextField, !show)
            XCTAssertTrue(panel.makeFirstResponder(entry.field))
            let editor = try XCTUnwrap(entry.field.currentEditor())
            XCTAssertTrue(panel.performKeyEquivalent(with: try command("a", in: panel)))
            XCTAssertTrue(panel.performKeyEquivalent(with: try command("c", in: panel)))
            XCTAssertTrue(board.string(forType: .string) == "sample")
            XCTAssertTrue(board.types?.contains(.init("org.nspasteboard.ConcealedType")) == true)
            board.clearContents()
            board.setString("  abc-123==\n", forType: .string)
            XCTAssertTrue(panel.performKeyEquivalent(with: try command("v", in: panel)))
            XCTAssertTrue(draft == "abc-123==")
            editor.selectedRange = NSRange(location: 4, length: 3)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 35, y: 15),
                modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
            let menu = try XCTUnwrap(entry.menuForClick(event))
            func click(_ name: String) throws {
                let index = menu.indexOfItem(withTitle: name)
                XCTAssertGreaterThanOrEqual(index, 0)
                if index >= 0 { menu.performActionForItem(at: index) }
            }
            try click("复制")
            XCTAssertTrue(board.string(forType: .string) == "123")
            try click("全选")
            try click("粘贴")
            XCTAssertTrue(draft == "123")
            board.clearContents()
            board.setString("invalid\nsecond", forType: .string)
            try click("粘贴")
            XCTAssertTrue(draft == "123")
            XCTAssertFalse(panel.performKeyEquivalent(with: try command("q", in: panel)))
            panel.makeFirstResponder(nil)
        }
        entry.removeFromSuperview()
        XCTAssertNil(panel.keyEntry)
    }
}
