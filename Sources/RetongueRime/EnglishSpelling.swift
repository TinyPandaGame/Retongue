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
        "chat", "hi", "like", "love", "name", "nice", "ok", "please", "thanks", "time"
    ]

    // Sorted, newline-delimited words. Binary search the mapped file instead
    // of building a large dictionary on the first keypress.
    private static let words = try? Data(contentsOf: URL(fileURLWithPath: "/usr/share/dict/words"),
                                         options: .mappedIfSafe)

    static func preferred(_ spelling: String, preedit: String) -> Bool {
        if common.contains(spelling) { return true }
        // Keep ambiguous pinyin such as you, an, shi, long and women first.
        guard spelling.count >= 4, let words else { return false }
        if preedit == spelling && spelling.count <= 5 &&
            ["a", "e", "i", "o", "u", "n", "ng"].contains(where: { spelling.hasSuffix($0) }) {
            return false
        }
        if spelling == "women" || spelling == "shanghai" { return false }
        var low = words.startIndex, high = words.endIndex
        while low < high {
            let mid = low + (high - low) / 2
            var start = mid
            while start > low && words[start - 1] != 10 { start -= 1 }
            let end = words[mid..<high].firstIndex(of: 10) ?? high
            let word = String(decoding: words[start..<end], as: UTF8.self).lowercased()
            if word == spelling { return true }
            if word < spelling { low = end + 1 } else { high = start }
        }
        return false
    }
}
