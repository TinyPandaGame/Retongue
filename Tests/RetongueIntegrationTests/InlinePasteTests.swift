import AppKit
import RetongueCore
@testable import RetongueIME
import XCTest

@MainActor
final class InlinePasteTests: XCTestCase {
    func testSystemPasteRequiresTheSameMarkedPrefixAndANewTail() throws {
        let marked = NSRange(location: 8, length: 2)
        let anchor = try XCTUnwrap(HostPasteAnchor(marked: marked, documentLength: 10))
        let caret = NSRange(location: 15, length: 0)
        let range = try XCTUnwrap(anchor.extendedRange(caret: caret, documentLength: 15))
        XCTAssertEqual(range, NSRange(location: 8, length: 7))
        XCTAssertEqual(anchor.insertion(in: "前缀猫🐼v2", original: "前缀", range: range), "猫🐼v2")
        XCTAssertNil(anchor.insertion(in: "别的猫🐼v2", original: "前缀", range: range))
        XCTAssertNil(anchor.insertion(in: "前缀猫", original: "前缀", range: range))
        XCTAssertNil(anchor.insertion(in: "前缀\u{fffc}", original: "前缀", range: NSRange(location: 8, length: 3)))
        XCTAssertNil(anchor.extendedRange(caret: NSRange(location: 571, length: 0), documentLength: 571))
        XCTAssertNil(anchor.extendedRange(caret: caret, documentLength: 25))
        XCTAssertNil(anchor.extendedRange(caret: NSRange(location: 15, length: 1), documentLength: 15))
        XCTAssertNil(anchor.extendedRange(caret: NSRange(location: 10, length: 0), documentLength: 10))
        XCTAssertNil(anchor.extendedRange(caret: NSRange(location: NSNotFound, length: 0), documentLength: NSNotFound))
        XCTAssertNil(HostPasteAnchor(marked: marked, documentLength: 9))
        XCTAssertNil(HostPasteAnchor(marked: NSRange(location: NSNotFound, length: 3), documentLength: 10))
    }

    func testNativePasteBeforeExistingTextDoesNotIncludeThatText() throws {
        let anchor = try XCTUnwrap(HostPasteAnchor(marked: NSRange(location: 4, length: 6),
                                                   documentLength: 17))
        // Converting the preedit to a candidate changes its length, not the suffix.
        let resolved = try XCTUnwrap(anchor.replacingMark(length: 2))
        let caret = NSRange(location: 9, length: 0)
        let range = try XCTUnwrap(resolved.extendedRange(caret: caret, documentLength: 16))
        XCTAssertEqual(range, NSRange(location: 4, length: 5))
        XCTAssertEqual(resolved.insertion(in: "你好猫🐼", original: "你好", range: range), "猫🐼")
        XCTAssertNil(resolved.extendedRange(caret: caret, documentLength: 17))
        XCTAssertNil(resolved.extendedRange(caret: NSRange(location: 10, length: 0), documentLength: 16))
    }

    func testCaretAfterPasteIsDetectableEvenWhenIMKRetainsThePreviousMark() throws {
        let previous = NSRange(location: 1, length: 11)
        let anchor = try XCTUnwrap(HostPasteAnchor(marked: previous, documentLength: 13))
        XCTAssertFalse(anchor.caretMovedPastMark(previous))
        XCTAssertFalse(anchor.caretMovedPastMark(NSRange(location: 12, length: 0)))
        XCTAssertFalse(anchor.caretMovedPastMark(NSRange(location: NSNotFound, length: 0)))
        let afterPaste = NSRange(location: 19, length: 0)
        XCTAssertTrue(anchor.caretMovedPastMark(afterPaste))
        XCTAssertEqual(anchor.extendedRange(caret: afterPaste, documentLength: 20),
                       NSRange(location: 1, length: 18))
    }

    func testAnotherPasteUsesOriginalOffsetAfterIMKReplacesTheReading() throws {
        let anchor = try XCTUnwrap(HostPasteAnchor(marked: NSRange(location: 3, length: 11), documentLength: 14))
        let replaced = try XCTUnwrap(anchor.replacingMark(length: "我在用TinyBox".utf16.count))
        XCTAssertNil(anchor.replacingMark(length: NSNotFound))
        let range = try XCTUnwrap(replaced.extendedRange(caret: NSRange(location: 16, length: 0), documentLength: 16))
        XCTAssertEqual(range.location, 3)
        XCTAssertEqual(replaced.insertion(in: "我在用TinyBox猫🐼", original: "我在用TinyBox", range: range), "猫🐼")
    }

    func testNativePasteReplacesOnlyTheCurrentComposition() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let editor = NSTextView()
        editor.isRichText = false
        let prefix = "🍵 "
        let suffix = " 留在右边🐼"
        let original = "我在用"
        for word in ["TinyBox", "詞典", "ゲーム", "猫🐼v2"] {
            board.clearContents()
            XCTAssertTrue(board.setString(word, forType: .string))
            editor.string = prefix + suffix
            editor.setSelectedRange(NSRange(location: prefix.utf16.count, length: 0))
            editor.setMarkedText(original, selectedRange: NSRange(location: original.utf16.count, length: 0),
                                 replacementRange: NSRange(location: NSNotFound, length: 0))
            let anchor = try XCTUnwrap(HostPasteAnchor(marked: editor.markedRange(),
                                                       documentLength: editor.string.utf16.count))
            XCTAssertTrue(editor.readSelection(from: board, type: .string))
            let range = try XCTUnwrap(anchor.extendedRange(caret: editor.selectedRange(),
                                                           documentLength: editor.string.utf16.count))
            let scope = try XCTUnwrap(editor.attributedSubstring(forProposedRange: range, actualRange: nil))
            let insertion = try XCTUnwrap(anchor.insertion(in: scope.string, original: original, range: range))
            var state = InlineComposition()
            state.select(original, reading: "wozaiyong")
            XCTAssertTrue(state.paste(insertion))
            XCTAssertEqual(state.phase, .paused)
            state.select("写代码", reading: "xiedaima")
            editor.setMarkedText(state.marked, selectedRange: NSRange(location: state.marked.utf16.count, length: 0),
                                 replacementRange: range)
            XCTAssertEqual(editor.string, prefix + original + word + "写代码" + suffix)
            XCTAssertEqual(editor.markedRange(), NSRange(location: prefix.utf16.count, length: state.marked.utf16.count))
            editor.unmarkText()
        }
    }

    func testCommandPasteRequiresAnActiveComposition() {
        XCTAssertFalse(InlinePaste.shouldInsert(9, [.command], composing: false))
        XCTAssertTrue(InlinePaste.shouldInsert(9, [.command], composing: true))
        XCTAssertFalse(InlinePaste.shouldInsert(8, [.command], composing: true))
        XCTAssertFalse(InlinePaste.shouldInsert(9, [.command, .shift], composing: true))
        XCTAssertTrue(InlinePaste.shouldInsert(9, [.control, .option], composing: false))
    }

    func testMenuPasteOnlyReplacesTheExactCommittedPrefix() throws {
        let anchor = try XCTUnwrap(HostPasteAnchor(marked: NSRange(location: 3, length: 11), documentLength: 16))
        let caret = NSRange(location: 6, length: 0)
        let expected = NSRange(location: 3, length: 3)
        func match(_ value: String, location: NSRange, length: Int) -> NSRange? {
            anchor.committedRange(caret: location, documentLength: length, prefixes: ["wo zai yong", "我在用"]) {
                XCTAssertEqual($0, expected)
                return value
            }
        }
        XCTAssertEqual(match("我在用", location: caret, length: 8), expected)
        XCTAssertNil(match("我没用", location: caret, length: 8))
        XCTAssertNil(match("我在用", location: caret, length: 9))
        XCTAssertNil(match("我在用", location: NSRange(location: 7, length: 0), length: 9))
        XCTAssertNil(match("我在用", location: NSRange(location: 6, length: 1), length: 8))
    }

    func testSystemEditRecognition() {
        XCTAssertTrue(InlinePaste.isSystemEdit(8, [.command]))
        XCTAssertTrue(InlinePaste.isSystemEdit(9, [.command]))
        XCTAssertFalse(InlinePaste.isSystemEdit(9, [.command, .option]))
        XCTAssertFalse(InlinePaste.isSystemEdit(7, [.command]))
    }

    func testOnlyExplicitPasteReadsASinglePlainTextItem() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        XCTAssertNil(InlinePaste.plainText(from: board))
        XCTAssertTrue(board.setString(" TinyBox V2 ", forType: .string))
        XCTAssertEqual(InlinePaste.plainText(from: board), " TinyBox V2 ")
        for type in [NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"), .fileURL] {
            board.clearContents()
            let item = NSPasteboardItem()
            item.setString("protected", forType: .string)
            item.setData(Data(), forType: type)
            XCTAssertTrue(board.writeObjects([item]))
            XCTAssertNil(InlinePaste.plainText(from: board))
        }
        board.clearContents()
        let items = ["one", "two"].map { text in
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            return item
        }
        XCTAssertTrue(board.writeObjects(items))
        XCTAssertNil(InlinePaste.plainText(from: board))
    }

    func testCommandPasteAndFallbackLeaveOtherShortcutsAlone() {
        XCTAssertEqual(InlinePaste.shortcut, "⌃⌥V")
        XCTAssertTrue(InlinePaste.matches(9, [.command]))
        XCTAssertTrue(InlinePaste.matches(9, [.control, .option]))
        XCTAssertFalse(InlinePaste.matches(9, [.command, .shift]))
        XCTAssertFalse(InlinePaste.matches(9, [.command, .option]))
        XCTAssertFalse(InlinePaste.matches(9, [.command, .control]))
        XCTAssertFalse(InlinePaste.matches(9, [.control, .shift, .option]))
        for key: UInt16 in [0, 7, 8, 17, 35] {
            XCTAssertFalse(InlinePaste.matches(key, [.command]))
            XCTAssertFalse(InlinePaste.matches(key, [.control, .option]))
        }
    }

    func testPastedChineseAlsoShowsManualTranslationHint() throws {
        var state = InlineComposition()
        state.select("你好", reading: "nihao")
        XCTAssertTrue(state.paste("世界"))
        let row = try XCTUnwrap(PreviewRow(state, snapshot: nil, maxWidth: 640, dark: false))
        XCTAssertTrue(row.items.contains { $0.text.string.contains("回车翻译整句") })
    }
}
