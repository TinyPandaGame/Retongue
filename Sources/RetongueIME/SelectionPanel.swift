import AppKit
import RetongueCore
import SwiftUI

private final class SelectionWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
struct SelectionCard: View {
    let title: String
    let detail: String
    let result: String?
    let working: Bool
    let available: CGSize
    var hint: String? = nil
    let cancel: () -> Void
    let confirm: () -> Void
    @Environment(\.colorScheme) private var scheme

    private var colors: PreviewRow.Palette { .init(dark: scheme == .dark) }

    private var width: CGFloat {
        func measure(_ text: String, size: CGFloat) -> CGFloat {
            text.components(separatedBy: .newlines).map {
                ceil(($0 as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size)]).width)
            }.max() ?? 0
        }
        let heading = measure(title, size: 12) + (working ? 140 : 44)
        let metadata = measure(detail, size: 12) + (result == nil && !working ? 0 : heading)
        let body = max(measure(hint ?? "", size: 12), measure(result ?? "", size: 15))
        return min(424, available.width - 24, max(242, metadata + 26, body + 30))
    }

    @ViewBuilder private func action(_ label: String, key: String, primary: Bool = false,
                                     perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 5) {
                Text(label).font(.system(size: 12, weight: .medium))
                Text(key).font(.system(size: 11, weight: .medium)).opacity(0.8)
            }
            .padding(.horizontal, 10).frame(height: 26)
            .foregroundStyle(Color(nsColor: primary ? colors.onAccent : colors.secondary))
            .background(primary ? Color(nsColor: colors.accent) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func content(_ value: String, error: Bool) -> some View {
        Text(verbatim: value)
            .font(.system(size: error ? 13 : 15)).lineSpacing(3)
            .foregroundStyle(Color(nsColor: error ? colors.error : colors.text))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        let error = result == nil && !working
        let limit = min(258, available.height * 0.43)
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                if working {
                    ProgressView().controlSize(.small)
                }
                Text(title).font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .foregroundStyle(Color(nsColor: colors.badgeText))
                    .background(Color(nsColor: colors.badge), in: RoundedRectangle(cornerRadius: 6))
                    .fixedSize()
                if !error {
                    Text(verbatim: detail).font(.system(size: 12))
                        .lineLimit(1).truncationMode(.middle)
                        .help(detail)
                }
                Spacer(minLength: 0)
                if result == nil { action(working ? "取消" : "关闭", key: "esc", perform: cancel) }
            }
            if let value = result ?? (error ? detail : nil) {
                ViewThatFits(in: .vertical) {
                    content(value, error: error)
                    ScrollView { content(value, error: error).padding(.trailing, 8) }
                        .frame(height: limit)
                }.frame(maxHeight: limit).fixedSize(horizontal: false, vertical: true)
            }
            if let hint {
                Text(verbatim: hint).font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if result != nil {
                HStack(spacing: 3) {
                    Spacer()
                    action("取消", key: "esc", perform: cancel)
                    action("替换", key: "↩", primary: true, perform: confirm)
                }
            }
        }
        .foregroundStyle(Color(nsColor: colors.secondary))
        .padding(.horizontal, 13).padding(.vertical, 11)
        .frame(width: width)
        .background(Color(nsColor: colors.paper), in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color(nsColor: colors.divider)))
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
              result: String?, working: Bool, hint: String?, cancel: @escaping () -> Void, confirm: @escaping () -> Void) {
        let screen = NSScreen.screens.first { $0.frame.contains(anchor.origin) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { cancel(); return }
        let view = NSHostingView(rootView: SelectionCard(title: title, detail: detail, result: result,
            working: working, available: frame.size, hint: hint, cancel: cancel, confirm: confirm))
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
