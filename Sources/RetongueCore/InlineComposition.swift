import Foundation

/// The only owner of marked text. It never reconstructs text from the host.
public struct InlineComposition {
    public enum Phase: Equatable {
        case idle, choosing, waiting, translating, translated, paused, failed(String)
    }
    private struct Segment {
        var text: String
        var reading: String
        var syllables: [String]
        let pasted: Bool
    }

    private var segments: [Segment] = []
    private var translation: String?
    private var overflow = false
    public private(set) var phase: Phase = .idle
    public private(set) var corrected: String?
    public private(set) var preedit = ""
    public private(set) var revision: UInt64 = 0
    public var original: String { segments.map(\.text).joined() }
    public var hasPaste: Bool { segments.contains(where: \.pasted) }
    public var hasEnglish: Bool { segments.contains { $0.text.utf8.contains { (65...90).contains($0) || (97...122).contains($0) } } }
    public var reading: String { segments.map(\.reading).filter { !$0.isEmpty }.joined(separator: " ") }
    public var marked: String { translation ?? (original + preedit) }
    private static let maximumLength = 280
    public var full: Bool { original.unicodeScalars.count >= Self.maximumLength }
    public var limitReached: Bool { full || overflow }

    public init() {}

    private mutating func invalidate() {
        revision &+= 1
        translation = nil
        corrected = nil
        overflow = false
    }

    public mutating func compose(_ value: String) {
        invalidate()
        preedit = value
        phase = value.isEmpty ? phaseAfterEditing : .choosing
    }

    // Pasted content is only sent after the user explicitly requests translation.
    private var phaseAfterEditing: Phase {
        if segments.isEmpty { return .idle }
        return hasPaste ? .paused : .waiting
    }

    public mutating func select(_ text: String, reading: String, preedit: String = "") {
        compose("")
        guard !text.isEmpty else { return }
        guard original.unicodeScalars.count + text.unicodeScalars.count <= Self.maximumLength else {
            overflow = true
            phase = segments.isEmpty ? .idle : .paused
            return
        }
        // Rime splits complete syllables in its preedit. Retain exact raw input
        // for translation, but keep boundaries for character-by-character undo.
        let parts = preedit.split(whereSeparator: { $0 == " " || $0 == "'" }).map(String.init)
        let aligned = parts.count == text.count && parts.joined() == reading.replacingOccurrences(of: "'", with: "")
        segments.append(Segment(text: text, reading: reading, syllables: aligned ? parts : [], pasted: false))
        phase = phaseAfterEditing
    }

    public mutating func paste(_ text: String) -> Bool {
        let room = Self.maximumLength - original.unicodeScalars.count
        guard preedit.isEmpty,
              text.unicodeScalars.prefix(room + 1).count <= room,
              text.contains(where: { !$0.isWhitespace }),
              !text.unicodeScalars.contains(where: {
                  $0.properties.generalCategory == .control || $0 == "\u{2028}" || $0 == "\u{2029}"
              }) else { return false }
        invalidate()
        segments.append(Segment(text: text, reading: "", syllables: [], pasted: true))
        phase = .paused
        return true
    }

    public mutating func restore() {
        compose("")
        if !segments.isEmpty { phase = .paused }
    }

    public mutating func backspace() {
        if phase == .translated { restore(); return }
        guard var last = segments.popLast() else { return }
        last.text.removeLast()
        if !last.text.isEmpty {
            // Never send the reading of a deleted character with a later request.
            if !last.syllables.isEmpty { last.syllables.removeLast() }
            last.reading = last.syllables.joined()
            segments.append(last)
        }
        compose("")
    }

    @discardableResult
    public mutating func begin() -> UInt64 {
        invalidate()
        phase = .translating
        return revision
    }

    public mutating func receive(_ pair: String, final: Bool, revision: UInt64) {
        guard self.revision == revision, phase == .translating else { return }
        let lines = pair.components(separatedBy: "\n")
        guard lines.count == 2, lines.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            fail("译文格式有误", revision: revision)
            return
        }
        corrected = lines[0]
        translation = lines[1]
        if final { phase = .translated }
    }

    public mutating func fail(_ reason: String, revision: UInt64) {
        guard revision == self.revision, phase == .translating else { return }
        invalidate()
        phase = .failed(reason)
    }

    public mutating func clear() {
        segments.removeAll()
        compose("")
    }

    public mutating func finish(original useOriginal: Bool) -> String? {
        let result = useOriginal ? original : marked
        clear()
        return result.isEmpty ? nil : result
    }
}
