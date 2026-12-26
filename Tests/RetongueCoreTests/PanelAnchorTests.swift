import XCTest
@testable import RetongueCore

final class PanelAnchorTests: XCTestCase {
    private let screens = [
        CGRect(x: 0, y: 0, width: 1440, height: 900),
        CGRect(x: -1280, y: 0, width: 1280, height: 800)
    ]

    func testCaretBeatsDocumentStartAndPreviousPosition() {
        let caret = CGRect(x: -510, y: 410, width: 0, height: 22)
        let start = CGRect(x: 52, y: 850, width: 1, height: 20)
        XCTAssertEqual(UnifiedPanelLayout.candidateAnchor(
            carets: [caret], line: start, previous: start, pointer: .zero, screens: screens
        ), caret)
    }

    func testMissingGeometryKeepsLastPositionOnlyOnConnectedScreen() {
        let last = CGRect(x: -510, y: 410, width: 1, height: 22)
        let mouse = CGPoint(x: 530, y: 160)
        XCTAssertEqual(UnifiedPanelLayout.candidateAnchor(
            carets: [.zero], line: .zero, previous: last, pointer: mouse, screens: screens
        ), last)
        let fallback = UnifiedPanelLayout.candidateAnchor(
            carets: [.zero], line: .zero, previous: last, pointer: mouse, screens: [screens[0]]
        )
        XCTAssertEqual(fallback?.origin, mouse)
        XCTAssertGreaterThan(fallback?.height ?? 0, 1)
    }

    func testNoCaretNeverHidesPanelOrPinsItToOrigin() throws {
        let anchor = try XCTUnwrap(UnifiedPanelLayout.candidateAnchor(
            carets: [], line: .zero, previous: nil, pointer: .zero, screens: screens
        ))
        XCTAssertTrue(screens[0].contains(anchor.origin))
        XCTAssertNotEqual(anchor.origin, .zero)
        XCTAssertNil(UnifiedPanelLayout.candidateAnchor(
            carets: [], line: .zero, previous: nil, pointer: .zero, screens: []
        ))
    }

    func testStaleLineAtTopDoesNotDisplaceCurrentCompositionAtBottom() {
        let previous = CGRect(x: 472, y: 65, width: 0, height: 20)
        let stale = CGRect(x: 318, y: 550, width: 1, height: 20)
        XCTAssertEqual(UnifiedPanelLayout.candidateAnchor(
            carets: [], line: stale, previous: previous, pointer: .zero, screens: screens
        ), previous)
        let wrapped = CGRect(x: 120, y: 45, width: 1, height: 20)
        XCTAssertEqual(UnifiedPanelLayout.candidateAnchor(
            carets: [], line: wrapped, previous: previous, pointer: .zero, screens: screens
        ), wrapped)
    }

    func testDocumentBoundsAreNotACaret() {
        let bounds = CGRect(x: 160, y: 60, width: 700, height: 560)
        let line = CGRect(x: 472, y: 65, width: 1, height: 20)
        XCTAssertEqual(UnifiedPanelLayout.candidateAnchor(
            carets: [bounds], line: line, previous: nil, pointer: .zero, screens: screens
        ), line)
    }
}
