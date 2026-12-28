import XCTest
@testable import RetongueCore

final class InlineCompositionTests: XCTestCase {
    func testExplicitPasteStartsPausedAndOnlyTranslatesOnRequest() {
        var state = InlineComposition()
        for invalid in ["", " ", "a\nb", String(repeating: "字", count: 281)] {
            XCTAssertFalse(state.paste(invalid))
            XCTAssertEqual(state.phase, .idle)
        }
        XCTAssertTrue(state.paste("TinyBox"))
        XCTAssertEqual(state.phase, .paused)
        state.select("写代码", reading: "xiedaima")
        XCTAssertEqual(state.marked, "TinyBox写代码")
        XCTAssertEqual(state.reading, "xiedaima")
        XCTAssertEqual(state.phase, .paused)
    }

    func testPasteInterruptsPreviewWithoutLosingTypedTextOrInventingReadings() {
        var state = InlineComposition()
        state.select("你好", reading: "nihao")
        let id = state.begin()
        state.receive("你好\nHello", final: true, revision: id)
        XCTAssertFalse(state.paste("a\rb"))
        XCTAssertEqual(state.marked, "Hello")
        XCTAssertEqual(state.revision, id)
        XCTAssertTrue(state.paste(" 小熊🐼"))
        state.fail("late", revision: id)
        state.backspace()
        state.select("来了", reading: "laile")
        XCTAssertEqual(state.phase, .paused)
        XCTAssertEqual(state.marked, "你好 小熊来了")
        XCTAssertEqual(state.reading, "nihao laile")
        XCTAssertEqual(state.finish(original: true), "你好 小熊来了")
        XCTAssertFalse(state.hasPaste)
    }

    func testPasteNeverTruncatesAndClearsManualModeAfterUndo() {
        var state = InlineComposition()
        state.select(String(repeating: "你", count: 279), reading: "")
        XCTAssertFalse(state.paste("两个"))
        XCTAssertTrue(state.paste("🐼"))
        XCTAssertTrue(state.full)
        XCTAssertFalse(state.paste("多"))
        state.backspace()
        XCTAssertFalse(state.hasPaste)
        XCTAssertEqual(state.phase, .waiting)
    }

    func testSelectionStaysMarkedAndLateResponsesAreIgnored() {
        var state = InlineComposition()
        state.select("我玩颠倒", reading: "wowandiandao", preedit: "wo wan dian dao")
        XCTAssertEqual(state.phase, .waiting)
        XCTAssertEqual(state.marked, "我玩颠倒")
        XCTAssertEqual(state.reading, "wowandiandao")
        let revision = state.begin()
        state.receive("我晚点到\nI'll be", final: false, revision: revision)
        XCTAssertEqual(state.marked, "I'll be")
        state.compose("ni")
        state.receive("我晚点到\nstale", final: true, revision: revision)
        state.fail("stale", revision: revision)
        XCTAssertEqual(state.marked, "我玩颠倒ni")
        XCTAssertEqual(state.phase, .choosing)
        state.compose("")
        XCTAssertEqual(state.marked, "我玩颠倒")
        XCTAssertEqual(state.finish(original: false), "我玩颠倒")
        XCTAssertNil(state.finish(original: false))
    }

    func testErrorsAndOriginalCommit() {
        for error in ["网络不可用", "API key 无效", "请求超时"] {
            var state = InlineComposition()
            state.select("我明天优势", reading: "womingtianyoushi")
            let id = state.begin()
            state.receive("我明天有事\nI", final: false, revision: id)
            state.fail(error, revision: id)
            XCTAssertEqual(state.phase, .failed(error))
            XCTAssertEqual(state.marked, "我明天优势")
            XCTAssertEqual(state.finish(original: true), "我明天优势")
        }
    }

    func testUndoNeverAcceptsCorrectionOrRestartsTimer() {
        var state = InlineComposition()
        state.select("我玩颠倒", reading: "wowandiandao", preedit: "wo wan dian dao")
        let id = state.begin()
        state.receive("我晚点到\nI'm running late", final: true, revision: id)
        XCTAssertEqual(state.phase, .translated)
        XCTAssertEqual(state.corrected, "我晚点到")
        state.backspace()
        XCTAssertEqual(state.marked, "我玩颠倒")
        XCTAssertEqual(state.phase, .paused)
        state.backspace()
        XCTAssertEqual(state.reading, "wowandian")
        XCTAssertEqual(state.marked, "我玩颠")
        let next = state.begin()
        state.receive("我晚点\nLater", final: true, revision: next)
        XCTAssertEqual(state.finish(original: true), "我玩颠")
    }

    func testFocusUsesVisiblePartialAndMalformedResponseFailsClosed() {
        var state = InlineComposition()
        state.select("你好", reading: "nihao")
        let id = state.begin()
        state.receive("你好\nHi", final: false, revision: id)
        XCTAssertEqual(state.finish(original: false), "Hi")
        state.select("再见", reading: "zaijian")
        let next = state.begin()
        state.receive("one line", final: true, revision: next)
        XCTAssertEqual(state.marked, "再见")
        XCTAssertNotEqual(state.phase, .translated)
        state.clear()
        state.receive("再见\nBye", final: true, revision: next)
        XCTAssertEqual(state.marked, "")
        XCTAssertTrue(state.reading.isEmpty)
    }

    func testLimitDoesNotDiscardExistingText() {
        var state = InlineComposition()
        state.select(String(repeating: "中", count: 279), reading: "")
        state.select("你好", reading: "nihao")
        XCTAssertEqual(state.marked.count, 279)
        XCTAssertTrue(state.limitReached)
        state.select("！", reading: "!")
        XCTAssertEqual(state.marked.count, 280)
        state.select("？", reading: "?")
        XCTAssertTrue(state.marked.hasSuffix("！"))
        state.backspace()
        XCTAssertFalse(state.limitReached)
    }
}
