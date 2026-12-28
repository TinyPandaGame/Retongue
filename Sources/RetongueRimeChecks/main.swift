import Foundation
import RetongueRime
import RetongueCore

@main
@MainActor
struct RetongueRimeChecks {
    static func main() throws {
        guard CommandLine.arguments.count == 3 else {
            fputs("usage: retongue-rime-checks <shared-data-dir> <user-data-dir>\n", stderr)
            exit(2)
        }

        let sharedDataDirectory = URL(fileURLWithPath: CommandLine.arguments[1])
        let requiredOpenCCResources = [
            "t2s.json",
            "t2hk.json",
            "t2tw.json",
            "TSPhrases.ocd2",
            "TSCharacters.ocd2",
            "HKVariants.ocd2",
            "TWVariants.ocd2",
        ]
        for resource in requiredOpenCCResources {
            let resourceURL = sharedDataDirectory
                .appendingPathComponent("opencc", isDirectory: true)
                .appendingPathComponent(resource)
            guard FileManager.default.isReadableFile(atPath: resourceURL.path) else {
                fputs("Bundled OpenCC resource is missing: \(resourceURL.path)\n", stderr)
                exit(1)
            }
        }

        let userDataDirectory = URL(fileURLWithPath: CommandLine.arguments[2])
        let runtime = try RimeRuntime(
            sharedDataDirectory: sharedDataDirectory,
            userDataDirectory: userDataDirectory
        )
        let engine = try RimeEngine(runtime: runtime)
        let shiftedPunctuation: [(actual: String, unmodified: String, expected: Int32)] = [
            ("?", "/", 0x3f),
            ("~", "`", 0x7e),
            ("|", "\\", 0x7c),
        ]
        for sample in shiftedPunctuation {
            let mapped = RimeKeyboardMapper.printable(
                characters: sample.actual,
                charactersIgnoringModifiers: sample.unmodified,
                shift: true,
                control: false
            )
            guard mapped == .init(keyCode: sample.expected, modifiers: 0) else {
                fputs("Shift punctuation mapped incorrectly: \(sample), got \(String(describing: mapped))\n", stderr)
                exit(1)
            }
        }

        let question = engine.process(keyCode: 0x3f)
        guard question.commit == "？" else {
            fputs("Rime did not commit a Chinese question mark: \(question)\n", stderr)
            exit(1)
        }

        var latest = RimeSnapshot(
            consumed: false,
            preedit: "",
            candidates: [],
            highlightedIndex: 0,
            commit: nil
        )
        for scalar in "nihao".unicodeScalars {
            latest = engine.process(keyCode: Int32(scalar.value))
        }

        guard latest.consumed, !latest.preedit.isEmpty, !latest.candidates.isEmpty else {
            fputs("Rime did not produce candidates for nihao: \(latest)\n", stderr)
            exit(1)
        }

        precondition(engine.rawInput == "nihao", "Expected the raw input before selection")
        let committed = engine.process(keyCode: 0x20)
        guard let text = committed.commit, !text.isEmpty else {
            fputs("Rime did not commit the first candidate\n", stderr)
            exit(1)
        }

        precondition(engine.rawInput.isEmpty, "Old reading survived selection")
        for scalar in "ceshi".unicodeScalars {
            latest = engine.process(keyCode: Int32(scalar.value))
        }

        guard latest.consumed, latest.candidates.contains(where: { $0.text == "测试" }) else {
            fputs("Rime did not produce the simplified candidate 测试 for ceshi: \(latest)\n", stderr)
            exit(1)
        }

        engine.clear()
        let input = InlineInput(engine: engine)
        func type(_ letters: String) {
            for code in letters.utf8 { precondition(input.key(Int32(code)) == .render) }
        }
        let tab = RimeKey.tab
        precondition(input.key(tab) == .pass)
        precondition(input.paste("TinyBox") && input.state.phase == .paused)
        type("xiedaima ")
        precondition(input.state.marked == "TinyBox写代码" && input.state.phase == .paused)
        precondition(input.key(RimeKey.return) == .translate)
        input.clear()
        type("wozaiyong")
        let beforePaste = input.snapshot
        for invalid in ["", " \t", "甲\n乙", "a\0b", "x\u{2028}y", String(repeating: "文", count: 278)] {
            precondition(!input.paste(invalid) && input.snapshot == beforePaste)
        }
        guard input.paste("TinyBox"), input.snapshot == nil, input.state.marked == "我在用TinyBox",
              input.state.phase == .paused, input.state.reading == "wozaiyong" else {
            fputs("Paste must keep the pending candidate and clipboard word in one composition\n", stderr)
            exit(1)
        }
        type("xiedaima ")
        precondition(input.state.phase == .paused && input.state.reading == "wozaiyong xiedaima")
        precondition(input.key(RimeKey.return) == .translate)
        let firstTranslation = input.begin()
        input.receive("我在用TinyBox写代码\nI'm coding", final: false, revision: firstTranslation)
        precondition(input.paste("和文档"))
        input.receive("我在用TinyBox写代码\nStale", final: true, revision: firstTranslation)
        precondition(input.state.marked == "我在用TinyBox写代码和文档" && input.state.phase == .paused)
        precondition(input.key(RimeKey.return, shift: true) == .commit("我在用TinyBox写代码和文档"))
        precondition(input.finish() == nil)

        type("nihao ")
        precondition(input.paste("世界"))
        type("ceshi ")
        precondition(input.state.phase == .paused && input.state.marked == "你好世界测试")
        precondition(input.key(RimeKey.return) == .translate)
        let updated = input.begin()
        input.receive("你好世界测试\nHello world test", final: true, revision: updated)
        precondition(input.key(32) == .commit("Hello world test") && input.finish() == nil)
        type("nihao ")
        precondition(input.state.phase == .waiting)
        precondition(input.paste("新词"))
        type("ceshi")
        precondition(input.key(RimeKey.return) == .translate && input.state.marked == "你好新词测试")
        input.clear()
        type("TinyBox")
        precondition(input.paste("文档") && input.state.marked == "TinyBox文档")
        let afterPaste = try input.change(to: LanguagePair(source: .english, target: .simplified))
        precondition(afterPaste == .render && input.state.phase == .paused)
        input.clear()
        type("See ")
        precondition(input.paste("v2.1"))
        type(" now")
        precondition(input.state.phase == .paused && input.state.marked == "See v2.1 now")
        precondition(input.finish() == "See v2.1 now")
        _ = try input.change(to: LanguagePair(source: .simplified, target: .simplified))
        type("nihao")
        precondition(!input.paste("word") && input.key(32) == .commit("你好"))
        _ = try input.change(to: LanguagePair())
        input.clear()
        type("wozaiyong")
        let hostCommit = input.commitForHost()
        precondition(hostCommit.text == "我在用" && input.state.phase == .idle)
        precondition(input.resume(hostCommit, appending: "TinyBox"))
        type("xiedaima ")
        precondition(input.state.original == "我在用TinyBox写代码" && input.state.phase == .paused)
        precondition(input.state.reading == "wozaiyong xiedaima" && input.key(RimeKey.return) == .translate)
        precondition(input.finish(original: true) == "我在用TinyBox写代码" && input.finish() == nil)
        precondition(!input.resume(hostCommit, appending: "old"))
        print("Inline paste, continuing in Chinese, cancellation and single commit passed")
        for word in ["x", "lv", "nve", "you", "eBay", "iPhone10", "TinyBox", "github", "AI"] {
            type("wozaiyong ")
            for (index, code) in word.utf8.enumerated() {
                guard input.key(Int32(code)) == .render,
                      input.snapshot?.spelling == String(word.prefix(index + 1)) else {
                    fputs("Missing literal candidate while typing \(word)\n", stderr)
                    exit(1)
                }
            }
            guard input.key(tab) == .render, input.snapshot == nil,
                  input.state.phase == .paused, input.state.original == "我在用" + word,
                  input.state.reading == "wozaiyong" else {
                fputs("Tab must accept only the literal word and wait\n", stderr)
                exit(1)
            }
            type("xiedaima ")
            precondition(input.state.original == "我在用" + word + "写代码")
            precondition(input.state.phase == .paused && input.state.reading == "wozaiyong xiedaima")
            precondition(input.key(RimeKey.return) == .translate)
            let revision = input.begin()
            input.receive(input.state.original + "\nI use " + word + " to write code.", final: true, revision: revision)
            precondition(input.key(RimeKey.return) == .commit("I use " + word + " to write code."))
            precondition(input.finish() == nil)
        }
        type("nihao5")
        guard input.snapshot?.spelling == "hao", input.key(tab) == .render,
              input.state.original == "你hao", input.state.reading == "ni" else {
            fputs("Literal candidate must keep a partial Chinese selection\n", stderr)
            exit(1)
        }
        input.clear()
        type("you")
        precondition(input.key(tab, shift: true) == .pass)
        precondition(input.key(RimeKey.pageDown) == .render && input.snapshot?.spelling == "you")
        precondition(input.key(tab) == .render && input.state.original == "you")
        input.clear()
        type("nihao ")
        let pendingWord = input.begin()
        type("you")
        precondition(input.key(tab) == .render && input.state.phase == .paused)
        input.receive("你好\nStale", final: true, revision: pendingWord)
        precondition(input.state.marked == "你好you" && input.state.phase == .paused)
        type("ceshi")
        precondition(input.key(RimeKey.return) == .translate && input.state.original == "你好you测试")
        input.clear()
        print("Always-visible spelling, Tab selection and Chinese continuation passed")
        type("nihao")
        _ = input.key(32)
        let pending = input.begin()
        type("GitHub")
        input.receive("你好\nStale", final: true, revision: pending)
        guard input.key(32) == .render, input.state.original == "你好GitHub",
              input.state.phase == .paused, input.state.reading == "nihao" else {
            fputs("Expected an intact English word in the same Chinese sentence, without early translation\n", stderr)
            exit(1)
        }
        type("ceshi")
        precondition(input.key(32) == .render && input.state.phase == .paused)
        precondition(input.key(RimeKey.return) == .translate)
        precondition(input.state.original == "你好GitHub测试" && input.state.reading == "nihao ceshi")
        precondition(input.key(RimeKey.return, shift: true) == .commit("你好GitHub测试"))
        precondition(input.finish() == nil)
        type("wozaiyong")
        _ = input.key(32)
        _ = input.key(103, shift: true)
        type("itHub")
        precondition(input.state.marked == "我在用GitHub")
        _ = input.key(32)
        type("xiedaima")
        precondition(input.key(RimeKey.return) == .translate && input.state.original == "我在用GitHub写代码")
        let mixed = input.begin()
        input.receive("我在用GitHub写代码\nI use GitHub to write code.", final: true, revision: mixed)
        precondition(input.key(RimeKey.return) == .commit("I use GitHub to write code."))
        type("hello")
        _ = input.key(32)
        type("world")
        _ = input.key(32)
        precondition(input.state.marked == "hello world" && input.state.reading.isEmpty)
        type("you")
        precondition(input.snapshot?.prefersSpelling == false)
        _ = input.key(48)
        precondition(input.state.original == "hello world you")
        input.clear()
        type("nihao")
        _ = input.key(32)
        type("iPhone")
        _ = input.key(RimeKey.backspace)
        type("e16")
        precondition(input.finish() == "你好iPhone16" && input.finish() == nil)
        type("nihao")
        _ = input.key(32)
        type("API")
        _ = input.key(RimeKey.escape)
        precondition(input.state.marked == "你好" && input.state.phase == .waiting)
        input.clear()
        print("Mixed Chinese and English, casing, ambiguous words and whole-sentence commit passed")
        type("wozaiyongG")
        guard input.state.marked == "我在用G" else {
            fputs("Keep Chinese visible from the first capital letter\n", stderr)
            exit(1)
        }
        input.clear()
        for word in ["GitHub", "github", "ChatGPT", "OpenAI", "DeepSeek", "API", "iPhone16", "hello",
                     "AI", "Claude", "macOS", "Swift", "Codex", "English", "PDF", "PPT", "Retongue"] {
            type("wozaiyong" + word + "xiedaima")
            guard input.key(RimeKey.return) == .translate,
                  input.state.original == "我在用" + word + "写代码",
                  input.state.reading == "wozaiyong xiedaima" else {
                fputs("Consecutive pinyin and \(word) must form one mixed sentence without spaces\n", stderr)
                exit(1)
            }
            input.clear()
        }
        type("wozaiyongGitHub")
        _ = input.key(RimeKey.backspace)
        type("bxiedaima")
        precondition(input.key(RimeKey.return) == .translate)
        let continuous = input.begin()
        input.receive("我在用GitHub写代码\nI write code using GitHub.", final: true, revision: continuous)
        precondition(input.key(RimeKey.return) == .commit("I write code using GitHub."))
        precondition(input.finish() == nil)
        type("woyongChatGPTxueyingyu")
        guard input.key(RimeKey.return) == .translate,
              input.state.original == "我用ChatGPT学英语", input.state.reading == "woyong xueyingyu"
        else { fputs("Learning example failed\n", stderr); exit(1) }
        input.clear()
        _ = try input.change(to: .init(source: .traditional, target: .english))
        type("nihaoGitHubceshi")
        precondition(input.key(RimeKey.return) == .translate && input.state.original == "你好GitHub測試")
        input.clear()
        _ = try input.change(to: .init(source: .simplified, target: .english))
        for pinyin in ["nihaoshijie", "wobugan", "jianchata", "bianmacuowu", "woaini", "women", "shanghai", "wozaibeijing"] {
            type(pinyin)
            guard input.state.original.isEmpty && input.snapshot?.prefersSpelling != true else {
                fputs("A pinyin phrase was split at a possible English word: \(pinyin)\n", stderr)
                exit(1)
            }
            input.clear()
        }
        for identifier in ["GitHub.com", "GitHubDesktop", "iPhone16Pro", "GitLab", "OpenAPI", "Application", "Chatting", "MacBookPro"] {
            type(identifier)
            guard input.finish() == identifier else {
                fputs("An English token was split too early: \(identifier)\n", stderr)
                exit(1)
            }
        }
        type("wozaiyongGitHubxiedaim")
        _ = input.key(RimeKey.backspace)
        type("ma")
        precondition(input.key(32) == .render && input.state.phase == .paused)
        precondition(input.key(RimeKey.return, shift: true) == .commit("我在用GitHub写代码"))
        print("Space-free pinyin, inline English, undo and word boundaries passed")
        type("nihao")
        precondition(input.key(32) == .render && input.state.marked == "你好")
        precondition(input.state.reading == "nihao" && input.state.phase == .waiting)
        type("ceshi")
        precondition(input.key(RimeKey.return) == .translate && input.state.original == "你好测试")
        let stale = input.begin()
        type("ni")
        input.receive("你好测试\nOld", final: true, revision: stale)
        precondition(input.state.phase == .choosing)
        precondition(input.key(RimeKey.escape) == .render && input.state.marked == "你好测试")
        precondition(input.key(RimeKey.return, shift: true) == .commit("你好测试"))
        precondition(input.finish() == nil)
        type("nihao")
        precondition(input.key(49) == .render && input.state.original == "你好")
        type("ceshi")
        precondition(input.key(63) == .render && input.state.original == "你好测试？")
        let id = input.begin()
        input.receive("你好测试？\nHi?", final: true, revision: id)
        precondition(input.key(RimeKey.down) == .cycle(1))
        precondition(input.key(32) == .commit("Hi?"))
        type("nihao")
        precondition(input.finish() == "你好" && input.finish() == nil)
        type("ni")
        _ = input.key(RimeKey.down)
        let chosen = input.snapshot!.candidates[input.snapshot!.highlightedIndex].text
        precondition(input.finish() == chosen)
        type("nihao")
        _ = input.key(32)
        let another = input.begin()
        input.receive("你好\nHi", final: true, revision: another)
        precondition(input.key(RimeKey.escape) == .render && input.state.phase == .paused)
        precondition(input.key(50) == .render && input.state.original == "你好2")
        _ = input.key(46)
        _ = input.key(51)
        precondition(input.state.original == "你好2.3")
        _ = input.key(RimeKey.escape)
        precondition(input.state.marked.isEmpty)
        print("Inline selection, undo, focus, shortcuts and stale callbacks passed")

        func check(_ source: InputLanguage, _ code: String, _ expected: String) throws {
            _ = try input.change(to: .init(source: source, target: .english))
            type(code)
            guard input.snapshot?.candidates.first?.text == expected else {
                fputs("Unexpected first candidate for fixture \(code): \(input.snapshot?.candidates.first?.text ?? "-")\n", stderr)
                exit(1)
            }
            precondition(input.key(32) == .render)
            precondition(input.state.original == expected && input.state.reading == code)
            input.clear()
        }
        try check(.cantonese, "msaigap", "唔使急")
        try check(.cantonese, "neihou", "你好")
        try check(.cantonese, "ngozungmeisikfaan", "我仲未食飯")
        try check(.cantonese, "gamjathoudungaa", "今日好凍呀")
        try check(.simplified, "nikanzhebanba", "你看着办吧")
        try check(.cantonese, "msaigap", "唔使急")
        try check(.traditional, "ceshi", "測試")
        try check(.simplified, "ceshi", "测试")
        type("nihao")
        let switched = try input.change(to: .init(source: .cantonese, target: .english))
        precondition(switched == .translate && input.state.original == "你好")
        input.clear()
        _ = try input.change(to: .init(source: .simplified, target: .simplified))
        type("you")
        precondition(input.key(tab) == .commit("you") && input.finish() == nil)
        type("GitHub")
        precondition(input.key(32) == .commit("GitHub") && input.state.marked.isEmpty)
        type("nihao")
        precondition(input.key(32) == .commit("你好") && input.state.marked.isEmpty)
        _ = try input.change(to: .init(source: .english, target: .simplified))
        precondition(input.key(tab) == .pass)
        type("Hello")
        let old = input.begin()
        input.receive("Hello\n你好", final: true, revision: old)
        type(" there!")
        precondition(input.state.original == "Hello there!" && input.state.reading.isEmpty)
        let changed = try input.change(to: .init(source: .english, target: .cantonese))
        precondition(changed == .translate)
        input.receive("Hello\n过期", final: true, revision: old)
        precondition(input.state.marked == "Hello there!")
        let committedOriginal = try input.change(to: .init(source: .english, target: .english))
        precondition(committedOriginal == .commit("Hello there!") && input.key(65) == .pass)
        print("Jyutping, traditional, simplified, English, switching and direct commit passed")

        let files = try FileManager.default.contentsOfDirectory(atPath: userDataDirectory.path)
        guard !files.contains(where: { $0.hasSuffix(".userdb") }) else {
            fputs("Rime created a persistent user dictionary. Run checks with an empty data directory.\n", stderr)
            exit(1)
        }
        print("Retongue Rime checks passed: nihao -> \(text), ceshi -> 测试, no user dictionary")
    }
}
