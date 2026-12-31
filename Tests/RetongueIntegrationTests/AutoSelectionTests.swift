import AppKit
import XCTest
import RetongueCore
@testable import RetongueIME

final class AutoSelectionTests: XCTestCase {
    private let all = NSRange(location: 0, length: 4)
    private let caret = NSRange(location: 4, length: 0)

    private func armed() -> AutoSelection {
        var state = AutoSelection()
        XCTAssertFalse(state.observe(caret, length: 4, keys: 10, now: 0))
        return state
    }

    func testOnlyActiveIdleUnprotectedRetongueCanStart() {
        var conditions = AutoSelection.Conditions(enabled: true, active: true, selected: true, idle: true,
                                                  secure: false, settings: false, pair: .init())
        XCTAssertTrue(conditions.allowed)
        for key in [\AutoSelection.Conditions.enabled, \.active, \.selected, \.idle, \.secure, \.settings] {
            conditions[keyPath: key].toggle()
            XCTAssertFalse(conditions.allowed)
            conditions[keyPath: key].toggle()
        }
        conditions.pair.target = .simplified
        XCTAssertFalse(conditions.allowed)
    }

    func testOnlyNewFullSelectionAfterHalfASecondFiresOnce() {
        var state = AutoSelection()
        for t in [0.0, 1.0] { XCTAssertFalse(state.observe(all, length: 4, keys: 9, now: t)) }
        state = armed()
        for t in [1.0, 1.499] { XCTAssertFalse(state.observe(all, length: 4, keys: 11, now: t)) }
        XCTAssertTrue(state.observe(all, length: 4, keys: 11, now: 1.5))
        state.interrupt()
        XCTAssertFalse(state.observe(all, length: 4, keys: 12, now: 3))
        XCTAssertFalse(state.observe(caret, length: 4, keys: 12, now: 4))
        XCTAssertFalse(state.observe(all, length: 4, keys: 12, now: 5))
        XCTAssertTrue(state.observe(all, length: 4, keys: 12, now: 5.5), "Menu selection without a key")
    }

    func testInvalidOffsetsChromeZeroLengthAndLongSelectionsNeverTrigger() {
        for (start, count, length) in [(1, 4, 4), (0, 3, 4), (0, 4, 0), (0, 0, 0),
                                       (NSNotFound, 4, 4), (0, 281, 281), (0, 4, NSNotFound)] {
            var state = armed()
            for t in [1.0, 2.0] {
                XCTAssertFalse(state.observe(NSRange(location: start, length: count),
                                             length: length, keys: 11, now: t))
            }
        }
        var state = armed()
        let limit = NSRange(location: 0, length: 280)
        XCTAssertFalse(state.observe(limit, length: 280, keys: 11, now: 1))
        XCTAssertTrue(state.observe(limit, length: 280, keys: 11, now: 1.5))
    }

    func testCopyCutDeleteAndLetterBeforeDeadlineSuppressEvenWhenHostConsumesKey() {
        for key in ["⌘C", "⌘X", "Delete", "a"] {
            var state = armed()
            XCTAssertFalse(state.observe(all, length: 4, keys: 11, now: 1))
            if key == "⌘C" || key == "⌘X" {
                XCTAssertFalse(state.observe(all, length: 4, keys: 12, now: 1.25))
            } else {
                state.interrupt()
            }
            XCTAssertFalse(state.observe(all, length: 4, keys: 12, now: 2), key)
            XCTAssertFalse(state.observe(all, length: 4, keys: 12, now: 3), key)
        }
        var fast = armed()
        for t in [1.0, 2.0] { XCTAssertFalse(fast.observe(all, length: 4, keys: 12, now: t)) }
    }

    func testMovingSelectionOrSwitchingClientInvalidatesDelayedResult() throws {
        var state = armed()
        XCTAssertFalse(state.observe(all, length: 4, keys: 11, now: 1))
        XCTAssertFalse(state.observe(caret, length: 4, keys: 11, now: 1.4))
        XCTAssertFalse(state.observe(all, length: 4, keys: 11, now: 1.6))
        let client = NSObject()
        let request = try SelectionEdit(client, range: all, allowed: true) { _ in "我晚点到" }
        XCTAssertTrue(request.accept("我晚点到\nI'm running late"))
        XCTAssertFalse(request.matches(client, range: caret, allowed: true) { _ in XCTFail(); return nil })
        XCTAssertFalse(request.matches(NSObject(), range: all, allowed: true) { _ in XCTFail(); return nil })
        XCTAssertFalse(request.matches(client, range: all, allowed: false) { _ in XCTFail(); return nil })
        XCTAssertFalse(request.matches(client, range: all, allowed: true) { _ in "我已经到" })
    }

    func testDelayedCommandAEventCountIsNotMistakenForCopy() {
        var state = armed()
        XCTAssertFalse(state.observe(all, length: 4, keys: 10, now: 1))
        XCTAssertFalse(state.observe(all, length: 4, keys: 11, now: 1.375))
        XCTAssertTrue(state.observe(all, length: 4, keys: 11, now: 1.51))
        state = armed()
        XCTAssertFalse(state.observe(all, length: 4, keys: 10, now: 1))
        XCTAssertFalse(state.observe(all, length: 4, keys: 12, now: 1.51))
    }

    func testTypingAndShiftReturnStillWaitingInSystemCount() {
        for copies: UInt32 in [0, 1] {
            var state = armed()
            state.handledKey(keys: 10, now: 1)
            state.handledKey(keys: 10, now: 1.06)
            state.committed()
            XCTAssertFalse(state.observe(all, length: 4, keys: 10, now: 1.15))
            XCTAssertEqual(state.observe(all, length: 4, keys: 13 + copies, now: 1.66), copies == 0)
        }
    }

    func testFirstKeystrokeBeforeFirstPollThenImmediateSelectAllInNotes() {
        // Notes can deliver the first key before the controller has seen a caret.
        // The system publishes the first three key-downs together, then the
        // other four (including Shift-Return) in the same batch as Cmd-A.
        for moveFirst in [false, true] {
            for copied: UInt32 in [0, 1] {
                var state = AutoSelection()
                if moveFirst {
                    XCTAssertFalse(state.observe(caret, length: 4, keys: 100, now: 0.8))
                }
                for (i, keys) in [100, 100, 100, 103, 103, 103, 103].enumerated() {
                    state.handledKey(keys: UInt32(keys), now: 1 + Double(i) * 0.09)
                }
                state.committed()
                let selected = NSRange(location: 0, length: 2)
                XCTAssertFalse(state.observe(selected, length: 2, keys: 103, now: 1.67))
                XCTAssertFalse(state.observe(selected, length: 2, keys: 108 + copied, now: 1.72))
                XCTAssertEqual(state.observe(selected, length: 2, keys: 108 + copied, now: 2.2),
                               copied == 0, "moved first: \(moveFirst), extra key: \(copied)")
                XCTAssertFalse(state.observe(selected, length: 2, keys: 108 + copied, now: 3))
            }
        }
    }

    func testCommandAIsFirstEventWithoutPriorCaretSample() {
        var state = AutoSelection()
        state.willSelectAll(keys: 30)
        XCTAssertFalse(state.observe(all, length: 4, keys: 31, now: 1))
        XCTAssertTrue(state.observe(all, length: 4, keys: 31, now: 1.51))
        state.interrupt()
        state.willSelectAll(keys: 32)
        XCTAssertFalse(state.observe(all, length: 4, keys: 32, now: 2))
        XCTAssertFalse(state.observe(all, length: 4, keys: 32, now: 3))
    }

    func testAutomaticLimitCheckedBeforeReadingAndManualLimitUnchanged() throws {
        let client = NSObject()
        let text = String(repeating: "到", count: 280)
        let range = NSRange(location: 0, length: 280)
        let edit = try SelectionEdit(client, range: range, allowed: true, automatic: true) { _ in text }
        XCTAssertEqual(edit.next, text)
        XCTAssertThrowsError(try SelectionEdit(client, range: .init(location: 0, length: 281),
                                               allowed: true, automatic: true) { _ in XCTFail(); return nil })
        XCTAssertThrowsError(try SelectionEdit(client, range: range, allowed: true) { _ in text })
    }

    func testLanguageAndJustReplacedText() {
        var state = armed()
        for source in [InputLanguage.simplified, .traditional, .cantonese] {
            XCTAssertTrue(state.accepts("I'm busy，晚點到", source: source))
            XCTAssertFalse(state.accepts("I'm busy", source: source))
        }
        XCTAssertTrue(state.accepts("I'm busy", source: .english))
        XCTAssertFalse(state.accepts("123!", source: .english))
        XCTAssertFalse(state.accepts("I'm busy，晚點到", source: .english))
        state.replaced("晚點到")
        XCTAssertFalse(state.accepts("晚點到", source: .simplified))
        XCTAssertTrue(state.accepts("明天到", source: .simplified))
    }

    @MainActor func testDelayedCopyCancelsBeforeCloudDispatch() async throws {
        let service = TranslationService()
        XCTAssertNil(service.apply(.init(address: "https://127.0.0.1:1"), key: "fixture", save: false))
        let session = try XCTUnwrap(service.session())
        XCTAssertTrue(session.setLanguages(.init()))
        session.translate(text: "到", reading: "", cloudNotBefore: .now + .milliseconds(150),
                          onRoute: { _ in XCTFail("Cancelled request reached the route") }) { _, _, _ in
            XCTFail("Cancelled request delivered a result")
        }
        try await Task.sleep(for: .milliseconds(40))
        session.reset()
        try await Task.sleep(for: .milliseconds(160))
    }

    func testMissingServiceHintIsPerActivation() {
        var state = AutoSelection()
        XCTAssertFalse(state.promptedForService)
        state.markServicePrompt()
        state.interrupt()
        XCTAssertTrue(state.promptedForService)
        XCTAssertFalse(AutoSelection().promptedForService)
    }
}
