import AppKit
import RetongueCore
import RetongueRime

/// A solid, non-vibrant surface keeps the text independent of the window behind it.
@MainActor
final class PreviewPanelView: NSView {
    private var spinner: NSProgressIndicator?
    var choose: ((Int32) -> Void)?

    var row: PreviewRow? {
        didSet {
            updateSpinner()
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
    }

    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { row?.choosing == true }

    override func resetCursorRects() {
        super.resetCursorRects()
        for item in row?.items ?? [] where item.key != nil {
            addCursorRect(item.frame, cursor: .pointingHand)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let key = row?.items.first(where: { $0.frame.contains(point) })?.key else { return }
        choose?(key)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateSpinner()
    }

    override func viewDidHide() {
        super.viewDidHide()
        updateSpinner()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updateSpinner()
    }

    private func updateSpinner() {
        guard let frame = row?.spinnerFrame, window != nil, !isHiddenOrHasHiddenAncestor else {
            spinner?.stopAnimation(nil)
            spinner?.removeFromSuperview()
            spinner = nil
            return
        }
        if let spinner {
            spinner.frame = frame
            return
        }
        let indicator = NSProgressIndicator(frame: frame)
        indicator.style = .spinning
        indicator.controlSize = .small
        indicator.isIndeterminate = true
        indicator.isDisplayedWhenStopped = false
        indicator.setAccessibilityLabel("翻译中")
        addSubview(indicator)
        indicator.startAnimation(nil)
        spinner = indicator
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let row else { return }
        let colors = row.palette
        let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), xRadius: 12, yRadius: 12)
        colors.paper.setFill()
        card.fill()
        colors.edge.setStroke()
        card.lineWidth = 1.5
        card.stroke()

        for (i, item) in row.items.enumerated() {
            let frame = item.frame
            if item.selected {
                (row.choosing ? colors.accent : colors.badge).setFill()
                NSBezierPath(roundedRect: frame, xRadius: 7, yRadius: 7).fill()
            } else if row.choosing, i > 0, row.items[i - 1].frame.minY == frame.minY, !row.items[i - 1].selected {
                colors.divider.setFill()
                NSRect(x: frame.minX - 2, y: frame.midY - 8, width: 1, height: 16).fill()
            }
            let size = item.text.size()
            let point = NSPoint(x: round(frame.midX - size.width / 2), y: round(frame.midY - size.height / 2))
            item.text.draw(at: point)
        }
    }
}

@MainActor
final class PreviewPanelController {
    static let shared = PreviewPanelController()
    var translationHost: NSView? { panel.isVisible ? surface : nil }

    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
    private let surface = PreviewPanelView()
    private var activeOwner: ObjectIdentifier?

    func isShowing(for owner: AnyObject) -> Bool {
        activeOwner == ObjectIdentifier(owner) && surface.row != nil
    }

    private init() {
        panel.contentView = surface
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // IMKit can keep composing in the host while macOS hides the IME.
        // Only the active composition should control this window's lifetime.
        panel.canHide = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }

    func update(owner: AnyObject, state: InlineComposition, snapshot: RimeSnapshot?,
                anchor: NSRect, windowLevel: CGWindowLevel, pair: LanguagePair, notice: String? = nil,
                choose: @escaping (Int32) -> Void) {
        let screen = NSScreen.screens.first { $0.frame.contains(anchor.origin) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { hide(owner: owner); return }
        let dark = surface.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let maxWidth = frame.width - 2 * UnifiedPanelLayout.screenMargin
        guard let row = PreviewRow(state, snapshot: snapshot, maxWidth: maxWidth, dark: dark, pair: pair, notice: notice) else {
            hide(owner: owner)
            return
        }
        activeOwner = ObjectIdentifier(owner)
        let size = row.bounds.size
        let origin = UnifiedPanelLayout.origin(anchor: anchor, panelSize: size, visibleFrame: frame)
        panel.level = NSWindow.Level(rawValue: max(NSWindow.Level.popUpMenu.rawValue, Int(windowLevel) + 1))
        panel.ignoresMouseEvents = !row.choosing
        surface.choose = row.choosing ? choose : nil
        surface.row = row
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        // AppKit can still report an ordered panel after a Space switch.
        if NSApp.isHidden || !panel.isVisible || !panel.occlusionState.contains(.visible) || !panel.isOnActiveSpace {
            panel.orderFrontRegardless()
        }
    }

    func hide(owner: AnyObject) {
        guard activeOwner == ObjectIdentifier(owner) else { return }
        panel.orderOut(nil)
        surface.choose = nil
        surface.row = nil
        activeOwner = nil
    }
}
