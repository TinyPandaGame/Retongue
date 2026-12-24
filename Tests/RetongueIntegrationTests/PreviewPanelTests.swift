import AppKit
import RetongueCore
import RetongueRime
import XCTest
@testable import RetongueIME

@MainActor
final class PreviewPanelTests: XCTestCase {
    private func translated(_ original: String, _ corrected: String) -> InlineComposition {
        var state = InlineComposition()
        state.select(original, reading: "")
        let revision = state.begin()
        state.receive(corrected + "\nEnglish", final: true, revision: revision)
        return state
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

    func testIdleAndWaitingDoNotShowSourceOrPanel() async {
        var state = InlineComposition()
        XCTAssertNil(PreviewRow(state, snapshot: nil, maxWidth: 500, dark: false))
        state.select("你好", reading: "nihao")
        XCTAssertNil(PreviewRow(state, snapshot: nil, maxWidth: 500, dark: false))
    }
}
