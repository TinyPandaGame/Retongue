import AppKit
import RetongueCore
import SwiftUI

private final class SelectionWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private struct SelectionCard: View {
    let title: String
    let detail: String
    let result: String?
    let working: Bool
    let width: CGFloat
    let heightLimit: CGFloat
    let cancel: () -> Void
    let confirm: () -> Void

    private var preview: some View {
        Text(verbatim: result ?? "")
            .font(.system(size: 15)).lineSpacing(4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if working {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: result == nil ? "info.circle" : "text.badge.checkmark")
                        .foregroundStyle(.secondary)
                }
                Text(title).font(.headline)
                Spacer(minLength: 4)
                if working {
                    Button("取消  esc", action: cancel)
                } else if result == nil {
                    Button("关闭", action: cancel)
                }
            }
            if !detail.isEmpty {
                Text(verbatim: detail).font(.system(size: 13))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if result != nil {
                Divider()
                ViewThatFits(in: .vertical) {
                    preview
                    ScrollView { preview.padding(.trailing, 8) }
                }.frame(maxHeight: heightLimit)
                Divider()
                HStack {
                    Text("仅替换选中文字").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("取消  esc", action: cancel)
                    Button("替换  ↩", action: confirm).buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(16)
        .frame(width: width)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.14)))
    }
}

@MainActor
final class SelectionPanel {
    static let shared = SelectionPanel()
    private let panel = SelectionWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                        backing: .buffered, defer: false)
    private weak var owner: AnyObject?
    var translationHost: NSView? { panel.isVisible ? panel.contentView : nil }

    private init() {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.canHide = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }

    func show(owner: AnyObject, anchor: NSRect, level: CGWindowLevel, title: String, detail: String,
              result: String?, working: Bool, cancel: @escaping () -> Void, confirm: @escaping () -> Void) {
        let screen = NSScreen.screens.first { $0.frame.contains(anchor.origin) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { cancel(); return }
        let width = min(result == nil ? 370 : 460, frame.width - 24)
        let heightLimit = min(280, frame.height * 0.45)
        let view = NSHostingView(rootView: SelectionCard(title: title, detail: detail, result: result,
            working: working, width: width, heightLimit: heightLimit, cancel: cancel, confirm: confirm))
        self.owner = owner
        panel.contentView = view
        let size = view.fittingSize
        let origin = UnifiedPanelLayout.origin(anchor: anchor, panelSize: size, visibleFrame: frame)
        panel.level = .init(rawValue: max(NSWindow.Level.popUpMenu.rawValue, Int(level) + 1))
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
    }

    func hide(owner: AnyObject) {
        guard self.owner === owner else { return }
        panel.orderOut(nil)
        panel.contentView = nil
        self.owner = nil
    }
}
