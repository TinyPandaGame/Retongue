import AppKit
import XCTest
@testable import RetongueIME

final class CaretGeometryTests: XCTestCase {
    private let frames = [CGRect(x: 0, y: 0, width: 1440, height: 900)]
    private let bottom = CGRect(x: 467, y: 64, width: 1, height: 19)
    private let top = CGRect(x: 319, y: 550, width: 0, height: 19)
    private let missing = NSRange(location: NSNotFound, length: 0)

    func testLineTopFromInputKitIsConvertedOnceAtDifferentFontSizes() {
        for height: CGFloat in [18, 26, 50] {
            let raw = CGRect(x: 170, y: 188, width: 0, height: height)
            XCTAssertEqual(CaretGeometry.screenRect(raw).minY, 188 - height)
        }
    }

    func testUnrelatedSelectionIsNotUsedAsMarkedTextPosition() {
        let result = CaretGeometry.resolve(
            marked: NSRange(location: 850, length: 6), selected: NSRange(location: 0, length: 0),
            previous: bottom, screens: frames, firstRect: { range in
                if range.location == 0 { return (self.top, range) }
                return (.zero, self.missing)
            }, lineRect: { _ in .zero })
        XCTAssertEqual(result, bottom)
    }

    func testLineIndexIsRelativeToCompositionEvenAfterLongPrefix() {
        let result = CaretGeometry.resolve(
            marked: NSRange(location: 1700, length: 6), selected: missing, previous: nil,
            screens: frames, firstRect: { _ in (.zero, self.missing) },
            lineRect: { index in
                XCTAssertEqual(index, 5)
                return index < 6 ? self.bottom : self.top
            })
        XCTAssertEqual(result, bottom)
    }

    func testNoMarkedTextUsesSelectionForLineMetrics() {
        let result = CaretGeometry.resolve(
            marked: missing, selected: NSRange(location: 407, length: 0), previous: nil,
            screens: frames, firstRect: { _ in (.zero, self.missing) },
            lineRect: { index in XCTAssertEqual(index, 0); return self.bottom })
        XCTAssertEqual(result, bottom)
    }

    func testWrongActualRangeFallsBackToFinalMarkedGlyph() {
        let result = CaretGeometry.resolve(
            marked: NSRange(location: 100, length: 6), selected: NSRange(location: 106, length: 0),
            previous: nil, screens: frames, firstRect: { range in
                if range.length == 0 { return (self.top, NSRange(location: 0, length: 0)) }
                XCTAssertEqual(range, NSRange(location: 105, length: 1))
                return (CGRect(x: 455, y: 64, width: 12, height: 19), range)
            }, lineRect: { _ in .zero })
        XCTAssertEqual(result?.origin, bottom.origin)
    }

    func testStaleOnScreenCaretCanBeOutvotedWithoutFreezingAfterScroll() {
        for (caret, glyph, expected) in [(top, bottom, bottom), (top, top, top)] {
            let result = CaretGeometry.resolve(
                marked: NSRange(location: 5, length: 3), selected: NSRange(location: 8, length: 0),
                previous: bottom, screens: frames, firstRect: { range in
                    (range.length == 0 ? caret : glyph, range)
                }, lineRect: { _ in glyph })
            XCTAssertEqual(result?.minY, expected.minY)
        }
    }

    func testInvalidRangeDoesNotQueryDocumentOrOverflow() {
        XCTAssertNil(CaretGeometry.resolve(
            marked: NSRange(location: Int.max - 2, length: 12), selected: missing, previous: nil,
            screens: frames, firstRect: { _ in XCTFail(); return (.zero, self.missing) },
            lineRect: { index in XCTAssertEqual(index, 0); return .zero }))
    }
}
