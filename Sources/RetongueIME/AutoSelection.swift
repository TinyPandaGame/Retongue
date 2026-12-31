import Foundation
import RetongueCore

/// Per activation. Never fetch host text while waiting for the selection to settle.
struct AutoSelection {
    static let preferenceKey = "Retongue.autoTranslateAll"
    static let hintKey = "Retongue.shownAutoTranslateAllHint"
    static let limit = 280

    struct Conditions {
        var enabled, active, selected, idle, secure, settings: Bool
        var pair: LanguagePair

        var allowed: Bool {
            enabled && active && selected && idle && !secure && !settings && !pair.direct
        }
    }

    private enum Phase {
        case blocked
        case armed(UInt32)
        case waiting(NSRange, UInt32, TimeInterval)
    }

    private var phase = Phase.blocked
    private var keyFloor: UInt32 = 0
    private var floorUntil: TimeInterval = 0
    private var lastReplacement: Int?
    private(set) var promptedForService = false

    var waiting: Bool {
        if case .waiting = phase { return true }
        return false
    }

    mutating func interrupt() { phase = .blocked }

    // IMK sees typing synchronously. A single WindowServer update may later
    // include the last syllable, Shift-Return and Cmd-A together.
    mutating func handledKey(keys: UInt32, now: TimeInterval) {
        interrupt()
        if now > floorUntil { keyFloor = min(keyFloor, keys) }
        keyFloor = max(keys, keyFloor &+ 1)
        floorUntil = now + 0.6
    }

    mutating func committed() {
        lastReplacement = nil
        phase = .armed(keyFloor)
    }

    mutating func replaced(_ text: String) {
        interrupt()
        lastReplacement = text.hashValue
    }

    mutating func markServicePrompt() { promptedForService = true }

    static func full(_ range: NSRange, length: @autoclosure () -> Int) -> Bool {
        range.location == 0 && (1...limit).contains(range.length) && range.length == length()
    }

    mutating func observe(_ range: NSRange, length: Int, keys: UInt32, now: TimeInterval) -> Bool {
        guard Self.full(range, length: length) else {
            // An unavailable document length must not arm an existing selection.
            if range.location != NSNotFound && (range.length == 0 || range.location > 0 ||
                (length > 0 && range.length < length && length != NSNotFound)) {
                keyFloor = now > floorUntil ? keys : max(keys, keyFloor)
                floorUntil = keyFloor == keys ? now + 0.6 : floorUntil
                phase = .armed(keyFloor)
            } else {
                interrupt()
            }
            return false
        }
        switch phase {
        case .blocked:
            return false
        case .armed(let previous):
            // A menu action adds zero keys, Cmd-A adds one. Copy immediately
            // after Cmd-A can happen entirely between two polls.
            guard keys <= previous || keys &- previous <= 1 else { interrupt(); return false }
            // WindowServer can publish the Cmd-A count after selectedRange
            // has already changed. Count from the last non-full observation.
            phase = .waiting(range, previous, now)
            return false
        case let .waiting(original, count, since):
            guard original == range, keys <= count || keys &- count <= 1 else { interrupt(); return false }
            guard now - since >= 0.5 else { return false }
            interrupt()
            return keys >= count
        }
    }

    func accepts(_ text: String, source: InputLanguage) -> Bool {
        guard !text.isEmpty, text.utf16.count <= Self.limit, text.hashValue != lastReplacement else { return false }
        let han = text.range(of: #"\p{sc=Han}"#, options: .regularExpression) != nil
        if source == .english {
            return !han && text.utf8.contains { (65...90).contains($0) || (97...122).contains($0) }
        }
        return han
    }
}
