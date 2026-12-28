import AppKit

@MainActor
enum InlinePaste {
    static let shortcut = "⌃⌥V"

    static func matches(_ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags) -> Bool {
        keyCode == 9 && (modifiers == [.command] || modifiers == [.control, .option])
    }

    static func shouldInsert(_ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags, composing: Bool) -> Bool {
        matches(keyCode, modifiers) && (composing || modifiers == [.control, .option])
    }

    static func isSystemEdit(_ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags) -> Bool {
        modifiers == [.command] && (keyCode == 8 || matches(keyCode, modifiers))
    }

    // Read only on an explicit action. Reject password-manager and Retongue
    // key copies before requesting the item's string representation.
    static func plainText(from board: NSPasteboard) -> String? {
        let generation = board.changeCount
        guard let items = board.pasteboardItems, items.count == 1, let item = items.first,
              !item.types.contains(.init("org.nspasteboard.ConcealedType")),
              !item.types.contains(.fileURL), item.types.contains(.string),
              let text = item.string(forType: .string), board.changeCount == generation else { return nil }
        return text
    }
}

/// The editor may unmark the composition before performing its own Paste.
/// Track offsets only, never text outside the current composition.
struct HostPasteAnchor: Equatable {
    let marked: NSRange
    private let trailingLength: Int

    init?(marked: NSRange, documentLength: Int) {
        guard marked.location >= 0, marked.length > 0, documentLength < NSNotFound,
              marked.location < documentLength, documentLength - marked.location >= marked.length
        else { return nil }
        self.marked = marked
        trailingLength = documentLength - NSMaxRange(marked)
    }

    func replacingMark(length: Int) -> Self? {
        guard length > 0, length < NSNotFound - marked.location - trailingLength else { return nil }
        return Self(marked: NSRange(location: marked.location, length: length),
                    documentLength: marked.location + length + trailingLength)
    }

    func isAtInsertionPoint(caret: NSRange, documentLength: Int) -> Bool {
        caret.length == 0 && documentLength >= trailingLength && documentLength < NSNotFound
            && caret.location == documentLength - trailingLength
    }

    func caretMovedPastMark(_ caret: NSRange) -> Bool {
        caret.length == 0 && caret.location != NSNotFound && caret.location > NSMaxRange(marked)
    }

    func committedRange(caret: NSRange, documentLength: Int, prefixes: [String],
                        read: (NSRange) -> String?) -> NSRange? {
        guard isAtInsertionPoint(caret: caret, documentLength: documentLength),
              caret.location > marked.location else { return nil }
        let range = NSRange(location: marked.location, length: caret.location - marked.location)
        guard prefixes.contains(where: { $0.utf16.count == range.length }),
              let actual = read(range),
              prefixes.contains(where: { $0.utf16.elementsEqual(actual.utf16) }) else { return nil }
        return range
    }

    func extendedRange(caret: NSRange, documentLength: Int) -> NSRange? {
        let end = NSMaxRange(marked)
        // A Unicode scalar takes at most two UTF-16 units. The composition
        // enforces the actual 280-scalar limit after resolving the candidate.
        guard isAtInsertionPoint(caret: caret, documentLength: documentLength),
              caretMovedPastMark(caret), caret.location - end <= 560 else { return nil }
        return NSRange(location: marked.location, length: caret.location - marked.location)
    }

    func insertion(in text: String, original: String, range: NSRange) -> String? {
        guard range.location == marked.location, range.length > marked.length,
              text.utf16.count == range.length, original.utf16.count == marked.length,
              text.utf16.prefix(marked.length).elementsEqual(original.utf16) else { return nil }
        let appended = (text as NSString).substring(from: marked.length)
        guard !appended.contains("\u{fffc}") else { return nil }
        return appended
    }
}
