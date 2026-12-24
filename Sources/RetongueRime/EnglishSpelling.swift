import Foundation

/// Rank the literal spelling next to Rime candidates. No keystrokes are sent
/// to a spelling service, learned, or stored in a personal dictionary.
enum EnglishSpelling {
    // The system dictionary may be absent, or predate common software terms.
    private static let common: Set<String> = [
        "api", "app", "bug", "chatgpt", "claude", "code", "copilot", "codex", "css", "debug",
        "deepseek", "demo", "docker", "email", "gemini", "git", "github", "gmail", "google",
        "gpt", "hello", "html", "http", "https", "ios", "ipad", "iphone", "java", "javascript",
        "json", "kimi", "linux", "mac", "macos", "openai", "pdf", "pr", "python", "readme",
        "retongue", "sdk", "sql", "swift", "test", "url", "usb", "web", "wifi", "windows", "world",
        "chat", "hi", "like", "love", "name", "nice", "ok", "please", "thanks", "time",
        "gitlab", "macbook", "xcode", "wechat", "youtube", "cursor", "vscode", "unity",
        "apple", "android", "figma", "notion", "slack", "zoom", "applewatch", "tiktok", "chrome",
        "english", "meeting", "project", "prompt", "review", "design", "game", "update", "server",
        "excel", "word", "ppt", "markdown", "teams", "discord", "telegram", "whatsapp", "claudecode"
    ]

    // Only infer boundaries for recognizable words. Many ordinary English
    // dictionary entries are also valid pinyin, including "you" and "women".
    private static let inlineWords = common.union(["ai", "ui", "ux", "cpu", "gpu", "openapi"])
    private static let maxWord = inlineWords.map(\.count).max() ?? 0
    private static let continuations = Set(inlineWords.union(["application", "chatting", "machine"]).flatMap { word in
        (1...word.count).map { String(word.prefix($0)) }
    })

    enum Boundary {
        case startEnglish(reading: String, word: String)
        case resumePinyin(word: String, reading: String)
    }

    static func boundary(in raw: String) -> Boundary? {
        // Called only on contiguous ASCII spellings, never on document text.
        let count = raw.utf8.count
        guard count >= 4, count <= 80 else { return nil }
        let lower = raw.lowercased()
        guard !continuations.contains(lower) else { return nil }
        // An attached number belongs to the name, e.g. iPhone16.
        for length in 2...min(6, count - 2) {
            let suffix = String(raw.suffix(length))
            guard Pinyin.syllables.contains(suffix) else { continue }
            var stem = lower.dropLast(length)
            while stem.last?.isNumber == true { stem = stem.dropLast() }
            let word = String(raw.dropLast(length))
            let name = String(stem)
            let acronym = word.count >= 2 && word.allSatisfy(\.isUppercase)
            let capitalized = word.first?.isUppercase == true && name.count >= 4
            guard inlineWords.contains(name) || acronym || (capitalized && inDictionary(name, prefix: false)),
                  word != stem || !Pinyin.matches(name),
                  !inDictionary(lower, prefix: true) else { continue }
            return .resumePinyin(word: word, reading: suffix)
        }
        // Never break a valid lowercase pinyin run just because it contains
        // a short spelling like "hi" in "shi" or "ai" in "wozai".
        for length in stride(from: min(maxWord, count - 2), through: 2, by: -1) {
            guard inlineWords.contains(String(lower.suffix(length))) else { continue }
            let word = String(raw.suffix(length))
            guard word != word.lowercased() ||
                  (length >= 3 && !Pinyin.matches(raw, allowPartialLast: true)) else { continue }
            let reading = String(raw.dropLast(length))
            if Pinyin.matches(reading) {
                return .startEnglish(reading: reading, word: word)
            }
        }
        return nil
    }

    // Sorted, newline-delimited words. Binary search the mapped file instead
    // of building a large dictionary on the first keypress.
    private static let words = try? Data(contentsOf: URL(fileURLWithPath: "/usr/share/dict/words"),
                                         options: .mappedIfSafe)

    static func preferred(_ spelling: String, preedit: String) -> Bool {
        if common.contains(spelling) { return true }
        // Keep ambiguous pinyin such as you, an, shi, long and women first.
        guard spelling.count >= 4 else { return false }
        if preedit == spelling && spelling.count <= 5 &&
            ["a", "e", "i", "o", "u", "n", "ng"].contains(where: { spelling.hasSuffix($0) }) {
            return false
        }
        if spelling == "women" || spelling == "shanghai" { return false }
        return inDictionary(spelling, prefix: false)
    }

    private static func inDictionary(_ spelling: String, prefix: Bool) -> Bool {
        guard let words else { return false }
        var low = words.startIndex, high = words.endIndex
        while low < high {
            let mid = low + (high - low) / 2
            var start = mid
            while start > low && words[start - 1] != 10 { start -= 1 }
            let end = words[mid..<high].firstIndex(of: 10) ?? high
            let word = String(decoding: words[start..<end], as: UTF8.self).lowercased()
            if word == spelling || (prefix && word.hasPrefix(spelling)) { return true }
            if word < spelling { low = end + 1 } else { high = start }
        }
        return false
    }
}
