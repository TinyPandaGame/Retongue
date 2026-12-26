import CoreGraphics
import Foundation

public enum LiveTranslationDraft {
    public static func sourceText(
        committed: SentenceSnapshot?,
        provisionalCandidate: String?
    ) -> String? {
        let candidate = provisionalCandidate?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let candidate, !candidate.isEmpty {
            guard let committed, !committed.isFinal else { return candidate }
            return committed.text + candidate
        }

        return committed?.text
    }
}

public enum UnifiedPanelLayout {
    public static let minimumWidth: CGFloat = 220
    public static let maximumWidth: CGFloat = 440
    public static let horizontalPadding: CGFloat = 12
    public static let verticalPadding: CGFloat = 12
    public static let rowSpacing: CGFloat = 4
    public static let screenMargin: CGFloat = 6
    public static let anchorGap: CGFloat = 6

    public static func size(
        contentWidths: [CGFloat],
        rowHeights: [CGFloat]
    ) -> CGSize {
        let measuredWidth = (contentWidths.max() ?? 0) + horizontalPadding * 2
        let width = min(max(measuredWidth, minimumWidth), maximumWidth)
        let rowsHeight = rowHeights.reduce(0, +)
        let spacing = CGFloat(max(0, rowHeights.count - 1)) * rowSpacing
        let height = rowsHeight + spacing + verticalPadding * 2
        return CGSize(width: ceil(width), height: ceil(height))
    }

    public static func origin(
        anchor: CGRect,
        panelSize: CGSize,
        visibleFrame: CGRect
    ) -> CGPoint {
        let minimumX = visibleFrame.origin.x + screenMargin
        let maximumX = max(
            minimumX,
            visibleFrame.origin.x + visibleFrame.size.width - panelSize.width - screenMargin
        )
        let x = min(max(anchor.origin.x, minimumX), maximumX)

        let minimumY = visibleFrame.origin.y + screenMargin
        let maximumY = max(
            minimumY,
            visibleFrame.origin.y + visibleFrame.size.height - panelSize.height - screenMargin
        )
        let below = anchor.origin.y - panelSize.height - anchorGap
        let preferredY = below >= minimumY
            ? below
            : anchor.origin.y + anchor.size.height + anchorGap
        let y = min(max(preferredY, minimumY), maximumY)

        return CGPoint(x: x, y: y)
    }

    /// A client can return the document origin for line metrics, or no geometry
    /// at all. Keep the fallback stable for this composition until the caret arrives.
    public static func candidateAnchor(
        carets: [CGRect], line: CGRect, previous: CGRect?, pointer: CGPoint?, screens: [CGRect]
    ) -> CGRect? {
        guard let primary = screens.first else { return nil }
        if let caret = firstUsableAnchor(candidates: carets, visibleFrames: screens) { return caret }
        // A fallback line can point at the top of the document for a frame.
        // Allow wrapping, but don't jump across the window on that evidence alone.
        let last = previous.flatMap { firstUsableAnchor(candidates: [$0], visibleFrames: screens) }
        if let current = firstUsableAnchor(candidates: [line], visibleFrames: screens) {
            if let last, !nearbyLine(last, current) { return last }
            return current
        }
        if let last { return last }
        guard let pointer else { return nil }
        let fallback = CGRect(origin: pointer, size: CGSize(width: 1, height: 18))
        return firstUsableAnchor(candidates: [fallback], visibleFrames: screens)
            ?? CGRect(x: primary.midX, y: primary.midY, width: 1, height: 18)
    }

    public static func nearbyLine(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.midY - b.midY) <= 2 * max(a.height, b.height)
    }

    public static func firstUsableAnchor(
        candidates: [CGRect],
        visibleFrames: [CGRect]
    ) -> CGRect? {
        candidates.first { rect in
            guard
                rect.origin.x.isFinite,
                rect.origin.y.isFinite,
                rect.size.width.isFinite,
                rect.size.height.isFinite,
                rect.size.height > 1,
                abs(rect.size.width) <= max(64, 2 * rect.height)
            else {
                return false
            }

            return visibleFrames.contains { frame in
                rect.height < frame.height / 2 && frame.insetBy(dx: 1, dy: 1).contains(rect.origin)
            }
        }
    }
}
