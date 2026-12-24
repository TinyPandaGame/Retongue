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
        snapshot = result.preedit.isEmpty ? nil : result
        if result.commit == nil || snapshot != nil { state.compose(result.preedit) }
    }

    private func resolve() {
        guard let snapshot else { return }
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
        return effect
    }

    private func composeKey(_ code: Int32, shift: Bool) -> Effect {
        let choosing = state.phase == .choosing
        let idle = state.phase == .idle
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
            if choosing {
                if !enter && snapshot?.candidates.isEmpty == false {
                    rime(32)
                    return .render
                }
                resolve()
                if !enter || state.phase != .waiting { return .render }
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
            if choosing { rime(code) }
            if state.phase == .translated { return .cycle(code == RimeKey.up ? -1 : 1) }
        case RimeKey.left, RimeKey.right, RimeKey.pageUp, RimeKey.pageDown, RimeKey.home, RimeKey.end:
            guard choosing else { return .pass }
            rime(code)
        case 97...122, 65...90:
            guard !state.full else { return .render }
            rime(code >= 65 && code <= 90 ? code + 32 : code)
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
