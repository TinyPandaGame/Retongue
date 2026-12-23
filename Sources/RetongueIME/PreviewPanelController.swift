import AppKit
import RetongueCore
import RetongueRime

@MainActor
final class PreviewPanelController {
    static let shared = PreviewPanelController()

    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
    private var activeOwner: ObjectIdentifier?
    private let label = NSTextField(labelWithString: "")
    private let surface = NSVisualEffectView()
    private let ink = NSColor(srgbRed: 0x58/255, green: 0x3b/255, blue: 0x30/255, alpha: 1)
    private let paper = NSColor(srgbRed: 1, green: 0xf8/255, blue: 0xeb/255, alpha: 1)

    private init() {
        surface.material = .popover
        surface.state = .active
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 10
        surface.layer?.masksToBounds = true
        surface.addSubview(label)
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        panel.contentView = surface
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }

    private func line(_ state: InlineComposition, _ snapshot: RimeSnapshot?) -> NSAttributedString? {
        let result = NSMutableAttributedString()
        let plain = NSColor.labelColor
        func append(_ string: String, color: NSColor = .labelColor, size: CGFloat = 14,
                    highlight: Bool = false) {
            var style: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: size, weight: highlight ? .semibold : .regular),
                .foregroundColor: highlight ? paper : color
            ]
            if highlight { style[.backgroundColor] = ink }
            result.append(NSAttributedString(string: string, attributes: style))
        }
        if state.phase == .choosing, let snapshot {
            for (i, candidate) in snapshot.candidates.enumerated() {
                if i != 0 { append("  ") }
                let title = candidate.text.count > 12 ? String(candidate.text.prefix(11)) + "…" : candidate.text
                append(" \(i + 1) \(title) ", size: 16, highlight: snapshot.highlightedIndex == i)
            }
            if result.length == 0 { append("暂无候选", color: .secondaryLabelColor) }
            return result
        }
        append("简 → 英   ", color: .secondaryLabelColor, size: 13)
        switch state.phase {
        case .failed(let reason):
            append(reason, color: .systemRed)
            append("   ⇧↩ 上屏原文", color: .secondaryLabelColor, size: 13)
        case .translated, .translating:
            if let corrected = state.corrected {
                let changes = Array(corrected).difference(from: Array(state.original))
                var different = Set<Int>()
                for change in changes {
                    if case let .insert(offset, _, _) = change { different.insert(offset) }
                }
                for (i, char) in corrected.enumerated() {
                    append(String(char), color: plain, highlight: different.contains(i))
                }
            } else {
                append("翻译中…", color: .secondaryLabelColor)
            }
        default:
            guard state.limitReached else { return nil }
            append("原文最多 280 个字符", color: .systemRed)
        }
        if state.full && (state.phase == .translated || state.phase == .translating) {
            append("   已达 280 字", color: .secondaryLabelColor)
        }
        return result
    }

    func update(owner: AnyObject, state: InlineComposition, snapshot: RimeSnapshot?,
                anchor: NSRect, windowLevel: CGWindowLevel) {
        guard let content = line(state, snapshot) else { hide(owner: owner); return }
        activeOwner = ObjectIdentifier(owner)
        let screen = NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main
        let frame = screen?.visibleFrame ?? .zero
        let size = NSSize(width: min(max(120, frame.width - 24), 850, ceil(content.size().width) + 26),
                          height: max(36, ceil(content.size().height) + 16))
        let origin = UnifiedPanelLayout.origin(anchor: anchor, panelSize: size, visibleFrame: frame)
        panel.level = NSWindow.Level(rawValue: max(NSWindow.Level.popUpMenu.rawValue, Int(windowLevel) + 1))
        label.attributedStringValue = content
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        label.frame = NSRect(x: 12, y: 8, width: size.width - 24, height: size.height - 16)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func hide(owner: AnyObject) {
        guard activeOwner == ObjectIdentifier(owner) else { return }
        panel.orderOut(nil)
        label.stringValue = ""
        activeOwner = nil
    }
}
