import RetongueCore

/// A single IMK client owns one of these and one Rime session. Host writes and
/// network requests are effects, so keyboard behavior can run without IMKit.
@MainActor
public final class InlineInput {
    public enum Effect: Equatable {
        case pass, render, translate, commit(String), cycle(Int32)
    }
    private let engine: RimeEngine
    public private(set) var snapshot: RimeSnapshot?
    public private(set) var state = InlineComposition()
    public private(set) var pair = LanguagePair()

    /// Resolve the old schema's selection before changing the Rime session.
    public func change(to newPair: LanguagePair) throws -> Effect {
        guard pair != newPair else { return .render }
        if pair.source != newPair.source {
            resolve()
            switch newPair.source {
            case .simplified: try engine.selectSchema("luna_pinyin_simp")
            case .traditional: try engine.selectSchema("luna_pinyin")
            case .cantonese: try engine.selectSchema("retongue_jyutping")
            case .english: engine.clear()
            }
        }
        pair = newPair
        if state.phase == .choosing { return .render }
        state.restore()
        guard !state.original.isEmpty else { return .render }
        if pair.direct { return finish(original: true).map(Effect.commit) ?? .render }
        if state.hasPaste { return .render }
        return .translate
    }

    public init(engine: RimeEngine) { self.engine = engine }
    public func pauseTranslation() {
        if state.phase != .choosing { state.restore() }
    }

    public func begin() -> UInt64 { state.begin() }
    public func receive(_ pair: String, final: Bool, revision: UInt64) {
        guard state.revision == revision else { return }
        let result = self.pair.preview(pair, original: state.original)
        state.receive(result, final: final, revision: revision)
    }
    public func fail(_ message: String, revision: UInt64) {
        state.fail(message, revision: revision)
    }
    public func clear() {
        engine.clear()
        snapshot = nil
        state.clear()
    }

    private func rime(_ key: Int32) {
        let raw = engine.rawInput
        let before = state.preedit
        let result = engine.process(keyCode: key)
        if let commit = result.commit, !commit.isEmpty {
            state.select(commit, reading: raw, preedit: before)
        }
        let pending = engine.rawInput
        // Rime can show an already selected Han prefix followed by the next
        // reading (你hao). Leave that prefix out of the literal candidate.
        let selected = Self.selectedPrefix(in: result.preedit)
        let spelling: String
        if selected.isEmpty {
            spelling = pending
        } else {
            let remaining = result.preedit.dropFirst(selected.count).filter { !$0.isWhitespace && $0 != "'" }
            spelling = String(pending.suffix(remaining.count))
        }
        let hasSpelling = !spelling.isEmpty && spelling.utf8.allSatisfy { (97...122).contains($0) }
        let prefer = hasSpelling && selected.isEmpty && ((97...122).contains(key) || key == RimeKey.backspace)
            && EnglishSpelling.preferred(spelling, preedit: result.preedit)
        snapshot = result.preedit.isEmpty ? nil : RimeSnapshot(
            consumed: result.consumed, preedit: result.preedit, candidates: result.candidates,
            highlightedIndex: result.highlightedIndex, commit: result.commit,
            spelling: hasSpelling ? spelling : nil, prefersSpelling: prefer)
        if result.commit == nil || snapshot != nil { state.compose(prefer ? spelling : result.preedit) }
    }

    private static func selectedPrefix(in preedit: String) -> Substring {
        preedit.prefix { $0.unicodeScalars.first?.properties.isIdeographic == true }
    }

    private func keepSelectedPrefix() {
        guard let snapshot, let spelling = snapshot.spelling else { return }
        let prefix = Self.selectedPrefix(in: snapshot.preedit)
        guard !prefix.isEmpty else { return }
        state.select(String(prefix), reading: String(engine.rawInput.dropLast(spelling.count)))
    }

    // Explicit casing or a technical identifier is unambiguous. Keep the word
    // editable as a single preedit without feeding it back through the speller.
    private func literal(_ text: String) {
        engine.clear()
        snapshot = text.isEmpty ? nil : RimeSnapshot(
            consumed: true, preedit: text, candidates: [], highlightedIndex: 0, commit: nil,
            spelling: text, prefersSpelling: true)
        state.compose(text)
    }

    private func acceptSpelling(_ spelling: String) {
        keepSelectedPrefix()
        engine.clear()
        snapshot = nil
        state.select(spacedSpelling(spelling), reading: "")
    }

    private func spacedSpelling(_ spelling: String) -> String {
        let needsSpace = state.original.last.map { $0.isASCII && ($0.isLetter || $0.isNumber) } ?? false
        return (needsSpace ? " " : "") + spelling
    }

    public var canPaste: Bool { !pair.direct && !state.full }

    /// Try the whole edit before clearing Rime. An oversized paste must not
    /// consume the highlighted candidate, its reading, or a partial translation.
    public func paste(_ text: String) -> Bool {
        guard canPaste else { return false }
        var next = state
        if let snapshot {
            if snapshot.prefersSpelling, let spelling = snapshot.spelling {
                next.select(spacedSpelling(spelling), reading: "")
            } else {
                guard let selection = engine.commitPreview else { return false }
                next.select(selection, reading: engine.rawInput, preedit: snapshot.preedit)
            }
            guard !next.limitReached else { return false }
        }
        guard next.paste(text) else { return false }
        engine.clear()
        snapshot = nil
        state = next
        return true
    }

    /// Split only unselected, contiguous letters. Nothing is sent to the
    /// host or the translator until the complete composition is confirmed.
    private func joinLanguages(_ prefix: String, letter: String) -> Bool {
        guard pair.source == .simplified || pair.source == .traditional,
              state.preedit.utf8.allSatisfy({ $0 < 128 }) else { return false }
        if letter.first?.isUppercase == true, snapshot?.prefersSpelling == false,
           snapshot?.candidates.isEmpty == false, Pinyin.matches(prefix) {
            resolve()
            literal(letter)
            return true
        }
        guard let boundary = EnglishSpelling.boundary(in: prefix + letter) else { return false }
        switch boundary {
        case let .startEnglish(reading, word):
            engine.clear()
            for byte in reading.utf8 { rime(Int32(byte)) }
            resolve()
            literal(word)
        case let .resumePinyin(word, reading):
            acceptSpelling(word)
            for byte in reading.utf8 { rime(Int32(byte)) }
        }
        return true
    }

    private func resolve() {
        guard let snapshot else { return }
        if snapshot.prefersSpelling, let spelling = snapshot.spelling {
            acceptSpelling(spelling)
            return
        }
        let raw = engine.rawInput
        let result = engine.commitComposition()
        let text = result.commit ?? snapshot.preedit
        engine.clear()
        self.snapshot = nil
        state.select(text, reading: raw, preedit: snapshot.preedit)
    }

    public func finish(original: Bool = false) -> String? {
        resolve()
        let text = state.finish(original: original)
        engine.clear()
        return text
    }

    /// AppKit can end the marked range synchronously just before inserting a paste.
    /// Resolve Rime once. Keep its value (not a live session) for that edit only.
    public struct HostCommit {
        fileprivate let composition: InlineComposition
        fileprivate let revision: UInt64
        fileprivate let pair: LanguagePair
        public var text: String { composition.marked }
    }

    public func commitForHost() -> HostCommit {
        resolve()
        let composition = state
        clear()
        return HostCommit(composition: composition, revision: state.revision, pair: pair)
    }

    public func resume(_ commit: HostCommit, appending text: String) -> Bool {
        guard state.phase == .idle, state.revision == commit.revision,
              pair == commit.pair, !pair.direct else { return false }
        var next = commit.composition
        next.restore()
        guard next.paste(text) else { return false }
        state = next
        return true
    }

    public func key(_ code: Int32, shift: Bool = false) -> Effect {
        if pair.source == .english {
            if pair.direct { return .pass }
            if (32...126).contains(code) {
                if code == 32 && state.phase == .idle { return .pass }
                let scalar = shift && (97...122).contains(code) ? code - 32 : code
                state.select(String(UnicodeScalar(UInt32(scalar))!), reading: "")
                return .render
            }
        }
        let effect = composeKey(code, shift: shift)
        if pair.direct && state.phase != .choosing && !state.original.isEmpty {
            return finish(original: true).map(Effect.commit) ?? .render
        }
        // Do not send a partial mixed-language sentence between words.
        if pair.source != .english, state.phase == .waiting, state.hasEnglish {
            state.restore()
        }
        return effect
    }

    private func composeKey(_ code: Int32, shift: Bool) -> Effect {
        let choosing = state.phase == .choosing
        let idle = state.phase == .idle
        if code == RimeKey.tab {
            guard !shift, choosing, let spelling = snapshot?.spelling else { return .pass }
            acceptSpelling(spelling)
            return .render
        }
        if choosing, let snapshot, let spelling = snapshot.spelling {
            if code == 48 && !snapshot.prefersSpelling {
                acceptSpelling(spelling)
                return .render
            }
            if snapshot.prefersSpelling {
                if code == RimeKey.backspace && snapshot.candidates.isEmpty {
                    literal(String(spelling.dropLast()))
                    return .render
                }
                let selectChinese = code > 48 && code <= 57 && Int(code - 49) < snapshot.candidates.count
                if ((48...57).contains(code) && !selectChinese) || [35, 43, 45, 46, 47, 64, 95].contains(code) {
                    if state.original.unicodeScalars.count + spelling.utf8.count < 280 {
                        literal(spelling + String(UnicodeScalar(UInt32(code))!))
                    }
                    return .render
                }
            }
        }
        switch code {
        case RimeKey.return, 32:
            if idle { return .pass }
            let enter = code == RimeKey.return
            if enter && shift {
                return finish(original: true).map(Effect.commit) ?? .render
            }
            if state.phase == .translated {
                return finish().map(Effect.commit) ?? .render
            }
            if !enter && !choosing && (state.hasEnglish || state.hasPaste) {
                state.select(" ", reading: "")
                return .render
            }
            if choosing {
                if !enter && snapshot?.prefersSpelling == false && snapshot?.candidates.isEmpty == false {
                    rime(32)
                    return .render
                }
                resolve()
                if !enter || (state.phase != .waiting && !state.hasPaste) { return .render }
            }
            return .translate

        case RimeKey.escape:
            if idle { return .pass }
            if choosing {
                engine.clear()
                snapshot = nil
                state.compose("")
            } else if state.phase == .translated {
                state.restore()
            } else {
                clear()
            }
        case RimeKey.backspace:
            if idle { return .pass }
            if choosing { rime(code) } else { state.backspace() }
        case RimeKey.up, RimeKey.down:
            if idle { return .pass }
            if choosing && snapshot?.candidates.isEmpty == false { rime(code) }
            if state.phase == .translated { return .cycle(code == RimeKey.up ? -1 : 1) }
        case RimeKey.left, RimeKey.right, RimeKey.pageUp, RimeKey.pageDown, RimeKey.home, RimeKey.end:
            guard choosing, snapshot?.candidates.isEmpty == false else { return .pass }
            rime(code)
        case 97...122, 65...90:
            guard !state.full else { return .render }
            let upper = shift || (65...90).contains(code)
            let scalar = shift && (97...122).contains(code) ? code - 32 : code
            let letter = String(UnicodeScalar(UInt32(scalar))!)
            if choosing, let prefix = snapshot?.spelling, prefix.utf8.count >= 2,
               state.original.unicodeScalars.count + prefix.utf8.count < 280,
               joinLanguages(prefix, letter: letter) { return .render }
            if upper || (snapshot?.prefersSpelling == true && snapshot?.candidates.isEmpty == true) {
                let prefix = snapshot?.spelling ?? engine.rawInput
                let selected = Self.selectedPrefix(in: state.preedit)
                guard state.original.unicodeScalars.count + selected.unicodeScalars.count + prefix.utf8.count < 280
                else { return .render }
                if upper { keepSelectedPrefix() }
                literal(prefix + letter)
            } else {
                rime(code)
            }
        case 48...57:
            if idle { return .pass }
            if choosing {
                if code > 48 && Int(code - 49) < (snapshot?.candidates.count ?? 0) { rime(code) }
            } else {
                let digit = String(UnicodeScalar(UInt32(code))!)
                state.select(digit, reading: digit)
            }
        case 33...126:
            let symbol = String(UnicodeScalar(UInt32(code))!)
            if idle {
                let result = engine.process(keyCode: code)
                engine.clear()
                return result.commit.map(Effect.commit) ?? .pass
            }
            resolve()
            let punctuation = [",": "，", ".": "。", "!": "！", "?": "？", ":": "：",
                               ";": "；", "(": "（", ")": "）", "<": "《", ">": "》", "\\": "、"]
            let decimal = code == 46 && state.original.last?.isNumber == true
            state.select(decimal ? "." : (punctuation[symbol] ?? symbol), reading: symbol)
        default:
            return .pass
        }
        return .render
    }
}
