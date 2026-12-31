import Foundation
import RetongueCore

enum SelectionAction {
    case polish, translate

    var shortcut: String { self == .polish ? "⌃⌥P" : "⌃⌥T" }

    init?(keyCode: UInt16) {
        switch keyCode {
        case 35: self = .polish
        case 17: self = .translate
        default: return nil
        }
    }
}

/// An explicit selection is independent of the current Rime composition.
/// Indexes from the host are UTF-16 offsets, but the core limits Unicode scalars.
final class SelectionEdit {
    enum Failure: Error {
        case unavailable, empty, tooLong, unsupported

        var hint: String {
            switch self {
            case .unavailable: "当前应用不支持读取选区，原文已保留"
            case .empty: "请先选中文字，或按 ⌘A 全选"
            case .tooLong: "选区过长，请分段选择（最多 4096 个 UTF-16 单元、32 段）"
            case .unsupported: "选区含附件、过长的连续文本或复杂标记，请分段选择纯文字"
            }
        }
    }

    let range: NSRange
    private let owner: ObjectIdentifier
    private let original: String
    private let ranges: [Range<String.Index>]
    private var replacements: [String] = []

    init(_ client: AnyObject, range: NSRange, allowed: Bool, automatic: Bool = false,
         read: (NSRange) -> String?) throws {
        guard allowed, range.location >= 0, range.location != NSNotFound,
              range.length >= 0, range.length < NSNotFound - range.location else { throw Failure.unavailable }
        guard range.length > 0 else { throw Failure.empty }
        guard range.length <= (automatic ? AutoSelection.limit : 4096) else { throw Failure.tooLong }
        guard let text = read(range), text.utf16.count == range.length else { throw Failure.unavailable }
        guard !text.contains("\0"), !text.contains("\u{FFFC}") else { throw Failure.unsupported }
        self.range = range
        owner = ObjectIdentifier(client)
        original = text
        ranges = try Self.segments(text, limit: automatic ? AutoSelection.limit : 240)
    }

    func matches(_ client: AnyObject, range current: NSRange, allowed: Bool,
                 read: (NSRange) -> String?) -> Bool {
        guard allowed, owner == ObjectIdentifier(client), current == range,
              let now = read(current) else { return false }
        return now.utf8.elementsEqual(original.utf8)
    }

    private static func segments(_ text: String, limit: Int) throws -> [Range<String.Index>] {
        var parts: [Range<String.Index>] = []
        for line in text.split(whereSeparator: { $0.isNewline || $0 == "\t" }) {
            var rest = line.drop(while: \.isWhitespace)
            while !rest.isEmpty {
                guard parts.count < 32 else { throw Failure.tooLong }
                var end = rest.endIndex
                if rest.unicodeScalars.count > limit {
                    // Do not split a tag, format argument, URL or unbroken word.
                    guard !rest.contains(where: { "<{%".contains($0) }) else { throw Failure.unsupported }
                    var used = 0
                    var boundary: String.Index?
                    for i in rest.indices {
                        let ch = rest[i]
                        used += ch.unicodeScalars.count
                        if used > limit { break }
                        if ch.isWhitespace || "。！？；".contains(ch) {
                            boundary = rest.index(after: i)
                        }
                    }
                    guard let boundary else { throw Failure.unsupported }
                    end = boundary
                }
                let chunk = rest[..<end]
                if let last = chunk.lastIndex(where: { !$0.isWhitespace }) {
                    parts.append(chunk.startIndex..<chunk.index(after: last))
                }
                rest = rest[end...].drop(while: \.isWhitespace)
            }
        }
        guard !parts.isEmpty else { throw Failure.empty }
        return parts
    }

    var count: Int { ranges.count }
    var completed: Int { replacements.count }
    var next: String? {
        guard completed < count else { return nil }
        return String(original[ranges[completed]])
    }

    func accept(_ response: String) -> Bool {
        guard let next, let newline = response.firstIndex(of: "\n"),
              next.utf8.elementsEqual(response[..<newline].utf8) else { return false }
        let value = response[response.index(after: newline)...]
        guard !value.contains(where: \.isNewline), value.contains(where: { !$0.isWhitespace }) else { return false }
        replacements.append(String(value))
        return true
    }

    var result: String? {
        guard completed == count else { return nil }
        var output = ""
        var start = original.startIndex
        for (range, value) in zip(ranges, replacements) {
            output += original[start..<range.lowerBound]
            if start == range.lowerBound, let last = output.last, ".!?;".contains(last),
               value.first?.isASCII == true {
                output += " "
            }
            output += value
            start = range.upperBound
        }
        output += original[start...]
        return output
    }
}
