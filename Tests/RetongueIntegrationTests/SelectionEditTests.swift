import AppKit
import XCTest
import RetongueCore
@testable import RetongueIME

final class SelectionEditTests: XCTestCase {
    @MainActor func testSelectAllAndReplaceInTextView() throws {
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 200))
        editor.string = "  Tomorrow\n\n  Next week"
        editor.selectAll(nil)
        let range = editor.selectedRange()
        let edit = try SelectionEdit(editor, range: range, allowed: true) {
            editor.attributedSubstring(forProposedRange: $0, actualRange: nil)?.string
        }
        XCTAssertTrue(edit.accept("Tomorrow\n明天"))
        XCTAssertTrue(edit.accept("Next week\n下周"))
        XCTAssertEqual(editor.string, "  Tomorrow\n\n  Next week")
        XCTAssertTrue(edit.matches(editor, range: editor.selectedRange(), allowed: true) {
            editor.attributedSubstring(forProposedRange: $0, actualRange: nil)?.string
        })
        editor.insertText(try XCTUnwrap(edit.result), replacementRange: range)
        XCTAssertEqual(editor.string, "  明天\n\n  下周")
    }

    @MainActor func testPolishCannotUpgradeLocalServiceOrUseMissingKey() async throws {
        let service = TranslationService()
        for apple in [false, true] {
            if apple {
                XCTAssertNil(service.apply(.init(), key: "test-only", save: false))
                service.chooseLocal(pair: LanguagePair(), save: false)
            }
            let session = try XCTUnwrap(service.session())
            let done = expectation(description: "No network or local translation")
            session.translate(text: "Test", reading: "", polish: true, onRoute: { route in
                XCTAssertEqual(route, .needsService)
            }) { message, final, error in
                XCTAssertTrue(final && error && message.contains("润色"))
                done.fulfill()
            }
            await fulfillment(of: [done], timeout: 2)
            withExtendedLifetime(session) {}
        }
    }

    func testSnapshotOnlyReadsTheExplicitSelectionAndNeverReadsInsecureState() throws {
        let client = NSObject()
        let r = NSRange(location: 41, length: 2)
        var reads = 0
        func read(_ range: NSRange) -> String? {
            reads += 1
            XCTAssertEqual(range, r)
            return "😃"
        }
        for invalid in [NSRange(location: NSNotFound, length: 2), NSRange(location: 7, length: 0),
                        NSRange(location: 1, length: 5000)] {
            XCTAssertThrowsError(try SelectionEdit(client, range: invalid, allowed: true, read: read))
        }
        XCTAssertThrowsError(try SelectionEdit(client, range: r, allowed: false, read: read))
        XCTAssertEqual(reads, 0)
        XCTAssertThrowsError(try SelectionEdit(client, range: r, allowed: true) { _ in "too much" })
        let edit = try SelectionEdit(client, range: r, allowed: true, read: read)
        XCTAssertFalse(edit.matches(client, range: r, allowed: false, read: read))
        XCTAssertFalse(edit.matches(NSObject(), range: r, allowed: true, read: read))
        XCTAssertFalse(edit.matches(client, range: NSRange(location: 2, length: 2), allowed: true, read: read))
        XCTAssertEqual(reads, 1)
        XCTAssertFalse(edit.matches(client, range: r, allowed: true) { _ in "😎" })
        XCTAssertTrue(edit.matches(client, range: r, allowed: true, read: read))
    }

    func testOnlyCompleteEditsAreReadyAndKeepLayout() throws {
        let text = "  你好！ \r\n\r\n\t周一见。  "
        let edit = try SelectionEdit(NSObject(), range: NSRange(location: 0, length: text.utf16.count),
                                     allowed: true) { _ in text }
        XCTAssertEqual(edit.next, "你好！")
        XCTAssertFalse(edit.accept("错误\nHello!"))
        XCTAssertTrue(edit.accept("你好！\nHello!"))
        XCTAssertNil(edit.result)
        XCTAssertFalse(edit.accept("周一见。\nSee you\nextra"))
        XCTAssertTrue(edit.accept("周一见。\nSee you Monday."))
        XCTAssertEqual(edit.result, "  Hello! \r\n\r\n\tSee you Monday.  ")
        XCTAssertNil(edit.next)
        XCTAssertFalse(edit.accept("周一见。\nStale"))
    }

    func testLongTextAndEmptySelections() throws {
        func capture(_ text: String) throws -> SelectionEdit {
            try SelectionEdit(NSObject(), range: NSRange(location: 10, length: text.utf16.count),
                              allowed: true) { _ in text }
        }
        for text in [" \t\n", "a\u{0000}b", "\u{fffc}", String(repeating: "a\n", count: 70)] {
            XCTAssertThrowsError(try capture(text))
        }
        let text = String(repeating: "One example.  ", count: 55)
        let edit = try capture(text)
        XCTAssertGreaterThan(edit.count, 1)
        while let part = edit.next {
            XCTAssertLessThanOrEqual(part.unicodeScalars.count, 280)
            guard edit.accept(part + "\n" + part) else { return XCTFail("Bad segment") }
        }
        XCTAssertEqual(edit.result, text)
    }
}
