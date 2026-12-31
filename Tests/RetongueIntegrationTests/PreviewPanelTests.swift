import AppKit
import RetongueCore
import RetongueRime
import XCTest
@testable import RetongueIME

@MainActor
final class PreviewPanelTests: XCTestCase {
    func testHiddenInputMethodRevealsBothPanelsWithoutTakingFocus() async throws {
        let app = NSApplication.shared
        guard let screen = NSScreen.main else { throw XCTSkip("Needs a window server") }
        let anchor = NSRect(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY, width: 1, height: 18)
        let owner = NSObject()
        let preview = PreviewPanelController.shared
        let selection = SelectionPanel.shared
        defer {
            preview.hide(owner: owner)
            selection.hide(owner: owner)
            if app.isHidden { app.unhideWithoutActivation() }
        }
        func assertPresented(_ view: NSView?) async throws {
            let panel = try XCTUnwrap(view?.window)
            for hidden in [false, true] {
                if hidden { app.hide(nil) }
                try await Task.sleep(for: .milliseconds(100))
                XCTAssertFalse(panel.isKeyWindow)
                let visible = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
                XCTAssertTrue(visible?.contains { $0[kCGWindowNumber as String] as? Int == panel.windowNumber } == true,
                              "Input panel must stay on screen until its owner dismisses it")
            }
        }

        var state = InlineComposition()
        state.compose("ni hao")
        let snapshot = RimeSnapshot(consumed: true, preedit: state.marked,
            candidates: [RimeCandidate(text: "你好", comment: nil)], highlightedIndex: 0, commit: nil)
        app.hide(nil)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(app.isHidden)
        preview.update(owner: owner, state: state, snapshot: snapshot, anchor: anchor,
                       windowLevel: 0, pair: LanguagePair()) { _ in }
        try await assertPresented(preview.translationHost)
        preview.hide(owner: owner)
        XCTAssertNil(preview.translationHost)

        app.hide(nil)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(app.isHidden)
        selection.show(owner: owner, anchor: anchor, level: 0, title: "润色", detail: "",
                       result: "你好", working: false, hint: nil, cancel: {}, confirm: {})
        try await assertPresented(selection.translationHost)
        let frame = try XCTUnwrap(selection.translationHost?.window?.frame)
        XCTAssertLessThanOrEqual(frame.width, 300)
        XCTAssertLessThan(frame.height, 140)
        selection.hide(owner: owner)
        XCTAssertNil(selection.translationHost)
    }

    private func translated(_ original: String, _ corrected: String) -> InlineComposition {
        var state = InlineComposition()
        state.select(original, reading: "")
        let revision = state.begin()
        state.receive(corrected + "\nEnglish", final: true, revision: revision)
        return state
    }

    private func previewPanel(dark: Bool = false) -> (NSPanel, PreviewPanelView) {
        _ = NSApplication.shared
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 44),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let view = PreviewPanelView()
        panel.contentView = view
        panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        return (panel, view)
    }

    func testSpinnerFitsBesideTranslationStatusUntilFirstResult() async throws {
        for dark in [false, true] {
            let (panel, view) = previewPanel(dark: dark)
            defer { panel.contentView = nil }
            var state = InlineComposition()
            let source = String(repeating: "你", count: 280)
            state.select(source, reading: "")
            let revision = state.begin()
            let row = try XCTUnwrap(PreviewRow(state, snapshot: nil, maxWidth: 320, dark: dark))
            let narrow = try XCTUnwrap(PreviewRow(state, snapshot: nil, maxWidth: 250, dark: dark))
            view.row = narrow
            XCTAssertLessThanOrEqual(narrow.bounds.width, 250)
            XCTAssertEqual(narrow.items.last?.text.string, "已达 280 字")
            view.row = row
            let indicators = view.subviews.compactMap { $0 as? NSProgressIndicator }
            let spinner = try XCTUnwrap(indicators.first)
            XCTAssertEqual(indicators.count, 1)
            XCTAssertEqual(spinner.style, .spinning)
            XCTAssertEqual(spinner.controlSize, .small)
            XCTAssertTrue(spinner.isIndeterminate)
            XCTAssertFalse(spinner.isHidden)
            XCTAssertEqual(spinner.accessibilityLabel(), "翻译中")
            XCTAssertEqual(row.items.map { $0.text.string }, ["简 → 英", "翻译中…", "已达 280 字"])
            XCTAssertLessThanOrEqual(row.bounds.width, 320)
            XCTAssertTrue(row.bounds.contains(spinner.frame))
            XCTAssertLessThan(row.items[0].frame.maxX, spinner.frame.minX)
            XCTAssertLessThan(spinner.frame.maxX, row.items[1].frame.minX)
            XCTAssertEqual(spinner.frame.midY, row.items[1].frame.midY)
            XCTAssertEqual(state.marked, source)

            state.receive(source + "\nHi", final: false, revision: revision)
            XCTAssertEqual(state.phase, .translating)
            view.row = PreviewRow(state, snapshot: nil, maxWidth: 320, dark: dark)
            XCTAssertTrue(spinner.isHidden || spinner.superview == nil)
            XCTAssertEqual(state.marked, "Hi")
        }
    }

    func testSpinnerStopsForLocalInputFailureCancellationAndPanelRemoval() async throws {
        let (panel, view) = previewPanel()
        func spinning() -> Bool {
            view.subviews.contains { $0 is NSProgressIndicator && !$0.isHidden }
        }
        var state = InlineComposition()
        state.select("你好", reading: "nihao")
        let id = state.begin()
        for target in [InputLanguage.simplified, .traditional] {
            view.row = PreviewRow(state, snapshot: nil, maxWidth: 320, dark: false,
                                  pair: LanguagePair(source: .simplified, target: target))
            XCTAssertFalse(spinning())
        }
        let pending = try XCTUnwrap(PreviewRow(state, snapshot: nil, maxWidth: 320, dark: false))
        view.row = pending
        XCTAssertTrue(spinning())
        state.fail("翻译失败", revision: id)
        view.row = PreviewRow(state, snapshot: nil, maxWidth: 320, dark: false)
        XCTAssertFalse(spinning())
        view.row = pending
        view.row = nil
        XCTAssertFalse(spinning())
        view.row = pending
        view.isHidden = true
        XCTAssertFalse(spinning())
        view.isHidden = false
        XCTAssertTrue(spinning())
        panel.contentView = nil
        XCTAssertFalse(spinning())
    }

    func testDirectionAndLastCharacterFitInBothAppearances() async throws {
        for dark in [false, true] {
            let state = translated("我玩点到", "我晚点到")
            let row = try XCTUnwrap(PreviewRow(state, snapshot: nil, maxWidth: 360, dark: dark))
            XCTAssertEqual(row.items.map { $0.text.string }, ["简 → 英", "我晚点到"])
            for item in row.items {
                XCTAssertTrue(row.bounds.contains(item.frame))
                XCTAssertGreaterThanOrEqual(item.frame.width, ceil(item.text.size().width))
            }
            let text = row.items[1].text
            XCTAssertNotNil(text.attribute(.backgroundColor, at: 1, effectiveRange: nil))
            XCTAssertNil(text.attribute(.backgroundColor, at: 3, effectiveRange: nil))
            XCTAssertFalse(text.string.contains("English"))
        }
    }

    func testLongSourceKeepsDirectionAndCorrection() async throws {
        let half = String(repeating: "你", count: 120)
        let state = translated(half + "玩" + half, half + "晚" + half)
        let row = try XCTUnwrap(PreviewRow(state, snapshot: nil, maxWidth: 320, dark: false))
        XCTAssertEqual(row.items.first?.text.string, "简 → 英")
        XCTAssertTrue(row.items[1].text.string.contains("晚"))
        XCTAssertTrue(row.items[1].text.string.contains("…"))
        XCTAssertLessThanOrEqual(row.bounds.width, 320)
    }

    func testCandidatesStayNumberedAndLastSelectionRemainsVisible() async throws {
        var state = InlineComposition()
        state.compose("shi")
        let candidates = (1...5).map { _ in RimeCandidate(text: String(repeating: "是", count: 24), comment: nil) }
        let snapshot = RimeSnapshot(consumed: true, preedit: "shi", candidates: candidates,
                                    highlightedIndex: 4, commit: nil)
        let row = try XCTUnwrap(PreviewRow(state, snapshot: snapshot, maxWidth: 390, dark: true))
        XCTAssertEqual(row.items.count, 5)
        XCTAssertEqual(row.items.filter(\.selected).count, 1)
        XCTAssertTrue(row.items[4].selected)
        XCTAssertLessThanOrEqual(row.bounds.width, 390)
        for (i, item) in row.items.enumerated() {
            XCTAssertTrue(item.text.string.hasPrefix(String(i + 1)))
            XCTAssertTrue(item.text.string.contains("是"))
            XCTAssertTrue(row.bounds.contains(item.frame))
        }
    }

    func testEnglishSpellingAndMixedSentenceHint() throws {
        for dark in [true, false] {
            var state = InlineComposition()
            state.compose("you")
            let options = RimeSnapshot(consumed: true, preedit: "you",
                candidates: ["有", "又", "由", "游", "右"].map { RimeCandidate(text: $0, comment: nil) },
                highlightedIndex: 0, commit: nil, spelling: "you")
            let row = try XCTUnwrap(PreviewRow(state, snapshot: options, maxWidth: 390, dark: dark))
            XCTAssertTrue(row.items[0].selected)
            XCTAssertTrue(row.items[5].text.string.hasPrefix("Tab"))
            XCTAssertTrue(row.items[5].text.string.hasSuffix("you"))
            XCTAssertLessThanOrEqual(row.bounds.width, 390)
            state.select("你好", reading: "nihao")
            state.select("GitHub", reading: "")
            state.restore()
            let hint = try XCTUnwrap(PreviewRow(state, snapshot: nil, maxWidth: 320, dark: dark))
            XCTAssertTrue(hint.items.last?.text.string.contains("回车翻译整句") == true)
            XCTAssertNil(hint.spinnerFrame)
        }
    }

    func testEnglishCandidateHasSpaceInNarrowRows() throws {
        for width: CGFloat in [280, 320, 390, 780] {
            for spelling in ["x", "TinyBox", "iPhone10", String(repeating: "Ab", count: 100)] {
                var state = InlineComposition()
                state.compose(spelling)
                let snapshot = RimeSnapshot(consumed: true, preedit: spelling,
                    candidates: (0..<5).map { _ in RimeCandidate(text: "特别长的候选词", comment: nil) },
                    highlightedIndex: 0, commit: nil, spelling: spelling, prefersSpelling: true)
                let row = try XCTUnwrap(PreviewRow(state, snapshot: snapshot, maxWidth: width, dark: false))
                let last = try XCTUnwrap(row.items.last)
                XCTAssertLessThanOrEqual(row.bounds.width, width)
                XCTAssertTrue(last.selected)
                XCTAssertTrue(last.text.string.hasPrefix("Tab"))
                XCTAssertTrue(last.text.string.contains(String(spelling.prefix(min(spelling.count, 8)))))
                XCTAssertEqual(row.items.count, 6)
                for item in row.items.prefix(5) {
                    XCTAssertTrue(item.text.string.contains("特别"))
                    XCTAssertTrue(row.bounds.contains(item.frame))
                }
            }
        }
    }

    func testClickingWordUsesSameKeyAsKeyboardAndIgnoresGaps() throws {
        let (panel, view) = previewPanel()
        var state = InlineComposition()
        state.compose("you")
        let options = RimeSnapshot(consumed: true, preedit: "you",
            candidates: ["有", "又", "由", "游", "右"].map { RimeCandidate(text: $0, comment: nil) },
            highlightedIndex: 0, commit: nil, spelling: "you")
        let row = try XCTUnwrap(PreviewRow(state, snapshot: options, maxWidth: 280, dark: false))
        panel.setContentSize(row.bounds.size)
        view.row = row
        var keys: [Int32] = []
        view.choose = { keys.append($0) }
        func click(_ point: CGPoint) throws {
            let click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown,
                location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            view.mouseDown(with: click)
        }
        for item in row.items {
            try click(CGPoint(x: item.frame.midX, y: item.frame.midY))
            try click(CGPoint(x: item.frame.minX - 1, y: item.frame.midY))
        }
        XCTAssertEqual(keys, [49, 50, 51, 52, 53, RimeKey.tab])
        XCTAssertFalse(view.acceptsFirstResponder)
        view.row = nil
        try click(CGPoint(x: 10, y: 12))
        XCTAssertEqual(keys.count, 6)
    }

    func testIdleAndWaitingDoNotShowSourceOrPanel() async {
        var state = InlineComposition()
        XCTAssertNil(PreviewRow(state, snapshot: nil, maxWidth: 500, dark: false))
        state.select("你好", reading: "nihao")
        XCTAssertNil(PreviewRow(state, snapshot: nil, maxWidth: 500, dark: false))
    }
}
