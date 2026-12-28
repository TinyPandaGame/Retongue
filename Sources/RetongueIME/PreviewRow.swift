import AppKit
import RetongueCore
import RetongueRime

/// Measure the same attributed runs that the panel paints. The host app can
/// change its colors independently of the input method, so avoid vibrancy.
@MainActor
struct PreviewRow {
    struct Item {
        let text: NSAttributedString
        let frame: NSRect
        let selected: Bool
        let key: Int32?
    }

    struct Palette {
        let paper, text, secondary, edge, divider, badge, badgeText, error: NSColor
        let accent = NSColor(rgb: 0xf1c05d)
        let onAccent = NSColor(rgb: 0x342521)

        init(dark: Bool) {
            paper = NSColor(rgb: dark ? 0x302723 : 0xfff8eb)
            text = NSColor(rgb: dark ? 0xfff8eb : 0x342521)
            secondary = NSColor(rgb: dark ? 0xe0c8b5 : 0x765c4c)
            edge = NSColor(rgb: dark ? 0xbb9d82 : 0x583b30)
            divider = NSColor(rgb: dark ? 0x70594d : 0xddc4aa)
            badge = NSColor(rgb: dark ? 0xf4dfc3 : 0x583b30)
            badgeText = NSColor(rgb: dark ? 0x342521 : 0xfff8eb)
            error = NSColor(rgb: dark ? 0xffad91 : 0xad3b2b)
        }
    }

    let palette: Palette
    let items: [Item]
    let spinnerFrame: NSRect?
    let bounds: NSRect
    let choosing: Bool

    init?(_ state: InlineComposition, snapshot: RimeSnapshot?, maxWidth: CGFloat, dark: Bool,
          pair: LanguagePair = LanguagePair(), notice: String? = nil) {
        let colors = Palette(dark: dark)
        palette = colors
        var candidates = snapshot?.candidates ?? []
        let spellingIndex = snapshot?.spelling.map { spelling in
            let index = candidates.count
            candidates.append(RimeCandidate(text: spelling, comment: nil))
            return index
        }
        let highlighted = snapshot?.prefersSpelling == true ? spellingIndex : snapshot?.highlightedIndex
        choosing = state.phase == .choosing && !candidates.isEmpty
        let width = min(maxWidth, 780)
        var entries: [Item] = []
        var x: CGFloat = 7
        var y: CGFloat = 7

        func add(_ text: NSAttributedString, selected: Bool, inset: CGFloat, gap: CGFloat, key: Int32? = nil) {
            let frame = NSRect(x: x, y: y, width: ceil(text.size().width) + 2 * inset, height: 30)
            entries.append(Item(text: text, frame: frame, selected: selected, key: key))
            x = frame.maxX + gap
        }

        if choosing {
            spinnerFrame = nil
            let titles = candidates.map { Self.label($0.text, size: 16, color: colors.text, weight: .medium) }
            let digits = candidates.indices.map { i in
                let key = i == spellingIndex ? "Tab" : String(i + 1)
                return Self.label(key + "\u{2002}", size: 13,
                           color: i == highlighted ? colors.onAccent : colors.secondary,
                           weight: .semibold)
            }
            // Keep the original spelling readable even with five long candidates.
            // Wrap it below the numbered choices on narrow screens.
            let natural = titles.map { ceil($0.size().width) }
            let overhead = digits.map { 18 + ceil($0.size().width) }
            // A long Chinese choice needs at least two glyphs and an ellipsis.
            var limits = candidates.indices.map { min(natural[$0], $0 == spellingIndex ? 128 : 50) }
            var lines: [Range<Int>] = []
            var start = 0
            var free = width - 14
            for i in candidates.indices {
                let minimum = overhead[i] + limits[i]
                if i > start && minimum > free {
                    lines.append(start..<i)
                    start = i
                    free = width - 14
                }
                free -= minimum + 4
            }
            lines.append(start..<titles.count)
            for (line, indices) in lines.enumerated() {
                x = 7
                y = 7 + 34 * CGFloat(lines.count - line - 1)
                var remaining = width - 14 - 4 * CGFloat(indices.count - 1) - overhead[indices].reduce(0, +)
                if indices.count == 1 { limits[indices.lowerBound] = max(0, remaining) }
                remaining -= limits[indices].reduce(0, +)
                let ordered = indices.sorted { natural[$0] - limits[$0] < natural[$1] - limits[$1] }
                for (offset, i) in ordered.enumerated() {
                    let share = floor(remaining / CGFloat(indices.count - offset))
                    let extra = max(0, min(natural[i] - limits[i], share))
                    limits[i] += extra
                    remaining -= extra
                }
                for i in indices {
                    let selected = i == highlighted
                    let label = NSMutableAttributedString(attributedString: digits[i])
                    label.append(Self.fit(titles[i], width: limits[i], focus: nil))
                    if selected {
                        label.addAttribute(.foregroundColor, value: colors.onAccent,
                                           range: NSRange(location: 0, length: label.length))
                    }
                    add(label, selected: selected, inset: 9, gap: 4,
                        key: i == spellingIndex ? RimeKey.tab : Int32(49 + i))
                }
            }
        } else {
            let message: NSAttributedString
            var focus: Int?
            switch state.phase {
            case .choosing:
                message = Self.label("暂无候选", color: colors.secondary)
            case .failed(let reason):
                let error = NSMutableAttributedString(attributedString: Self.label(reason, color: colors.error))
                error.append(Self.label("   ⇧↩ 上屏原文", size: 13, color: colors.secondary))
                message = error
            case .paused where !state.limitReached && (state.hasPaste || (pair.source != .english && state.hasEnglish)):
                message = Self.label("回车翻译整句 · ⇧↩ 保留原文", size: 13, color: colors.secondary)
            case .translated, .translating:
                if let corrected = state.corrected {
                    let content = NSMutableAttributedString(attributedString: Self.label(corrected, size: 16, color: colors.text))
                    for change in Array(corrected).difference(from: Array(state.original)).insertions {
                        guard case let .insert(offset, _, _) = change else { continue }
                        focus = focus ?? offset
                        let start = corrected.index(corrected.startIndex, offsetBy: offset)
                        let range = NSRange(start...start, in: corrected)
                        content.addAttributes([.backgroundColor: colors.accent, .foregroundColor: colors.onAccent,
                                               .font: NSFont.systemFont(ofSize: 16, weight: .bold),
                                               .underlineStyle: NSUnderlineStyle.single.rawValue], range: range)
                    }
                    message = content
                } else {
                    message = Self.label("翻译中…", color: colors.secondary)
                }
            default:
                guard state.limitReached else { return nil }
                message = Self.label("原文最多 280 个字符", color: colors.error)
            }
            add(Self.label(pair.label, size: 14, color: colors.badgeText, weight: .semibold),
                selected: true, inset: 10, gap: 12)
            // Streaming stays in .translating after the first usable result.
            if state.phase == .translating, state.corrected == nil, !pair.direct, !pair.localScript {
                let frame = NSRect(x: x, y: 14, width: 16, height: 16)
                spinnerFrame = frame
                x = frame.maxX + 6
            } else {
                spinnerFrame = nil
            }
            let limit = state.full && (state.phase == .translated || state.phase == .translating)
                ? Self.label("已达 280 字", size: 13, color: colors.secondary) : nil
            let tail = limit.map { ceil($0.size().width) + 12 } ?? 0
            let visible = NSMutableAttributedString()
            if let notice, !pair.canUseWithoutKey {
                visible.append(Self.label(notice + "  ·  ", size: 13, color: colors.secondary))
                focus = focus.map { $0 + visible.string.count }
            }
            visible.append(message)
            add(Self.fit(visible, width: width - x - tail - 14, focus: focus),
                selected: false, inset: 0, gap: 12)
            if let limit { add(limit, selected: false, inset: 0, gap: 0) }
        }
        items = entries
        bounds = NSRect(x: 0, y: 0,
                        width: (entries.map { $0.frame.maxX }.max() ?? 0) + (choosing ? 7 : 14),
                        height: (entries.first?.frame.maxY ?? 37) + 7)
    }

    private static func label(_ text: String, size: CGFloat = 15, color: NSColor,
                              weight: NSFont.Weight = .regular) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color
        ])
    }

    // Trim only the preview. A correction near the middle of a long sentence
    // stays in view. Slice on Character boundaries, including multi-scalar emoji.
    private static func fit(_ text: NSAttributedString, width: CGFloat, focus: Int?) -> NSAttributedString {
        guard ceil(text.size().width) > width else { return text }
        let string = text.string
        let indices = Array(string.indices) + [string.endIndex]
        let length = indices.count - 1
        let ellipsis = NSAttributedString(string: "…", attributes: [
            .font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.secondaryLabelColor
        ])
        var best = NSAttributedString(string: "")
        var low = 0, high = length
        while low <= high {
            let n = (low + high) / 2
            let start = min(max(0, (focus ?? 0) - n / 2), length - n)
            let result = NSMutableAttributedString()
            if start > 0 { result.append(ellipsis) }
            let span = NSRange(indices[start]..<indices[start + n], in: string)
            result.append(text.attributedSubstring(from: span))
            if start + n < length { result.append(ellipsis) }
            if ceil(result.size().width) <= width {
                best = result
                low = n + 1
            } else {
                high = n - 1
            }
        }
        return best
    }
}

private extension NSColor {
    convenience init(rgb: Int) {
        self.init(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                  blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}
