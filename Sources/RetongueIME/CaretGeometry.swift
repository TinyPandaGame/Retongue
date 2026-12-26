import Foundation
import RetongueCore

enum CaretGeometry {
    // IMK's client proxy supplies the top edge. Our AppKit panels are placed
    // relative to the lower edge of the text line, in screen points.
    static func screenRect(_ rect: CGRect) -> CGRect {
        rect.offsetBy(dx: 0, dy: -rect.size.height)
    }

    // firstRect uses document offsets. IMK line metrics use offsets in the
    // inline session, or zero for the current selection outside a session.
    static func resolve(
        marked: NSRange, selected: NSRange, previous: CGRect?, screens: [CGRect],
        firstRect: (NSRange) -> (CGRect, NSRange), lineRect: (Int) -> CGRect
    ) -> CGRect? {
        func end(_ range: NSRange) -> Int? {
            guard range.location >= 0, range.length >= 0,
                  range.length < NSNotFound - range.location else { return nil }
            return range.location + range.length
        }
        func usable(_ rect: CGRect) -> CGRect? {
            UnifiedPanelLayout.firstUsableAnchor(candidates: [rect], visibleFrames: screens)
        }
        func query(_ range: NSRange) -> CGRect? {
            let (rect, actual) = firstRect(range)
            // Some clients leave actualRange unset. An explicit range pointing
            // to a different character, however, isn't a caret measurement.
            if actual.location != NSNotFound {
                guard let limit = end(actual), actual.location <= range.location,
                      limit >= range.location + range.length else { return nil }
            }
            return usable(rect)
        }

        let markedEnd = marked.length > 0 ? end(marked) : nil
        let selectedEnd = end(selected)
        let last = previous.flatMap(usable)
        var caret = markedEnd.flatMap { query(NSRange(location: $0, length: 0)) }
        if caret == nil, let selectedEnd, selectedEnd != markedEnd,
           markedEnd.map({ (marked.location...$0).contains(selectedEnd) }) ?? true {
            caret = query(NSRange(location: selectedEnd, length: 0))
        }
        if let caret, last.map({ UnifiedPanelLayout.nearbyLine($0, caret) }) ?? true {
            return caret
        }

        // A zero-length query at the end of the composition can fail or lag
        // a layout pass. Probe only the final marked character, never history.
        if let markedEnd, let glyph = query(NSRange(location: markedEnd - 1, length: 1)) {
            if let caret, UnifiedPanelLayout.nearbyLine(caret, glyph) { return caret }
            var edge = glyph
            edge.origin.x += glyph.size.width
            edge.size.width = 0
            if let anchor = usable(edge) { return anchor }
        }
        let line = lineRect(markedEnd == nil ? 0 : marked.length - 1)
        if let caret, usable(line) == nil || UnifiedPanelLayout.nearbyLine(caret, line) {
            return caret
        }
        return UnifiedPanelLayout.candidateAnchor(
            carets: [], line: line, previous: last, pointer: nil, screens: screens
        )
    }
}
