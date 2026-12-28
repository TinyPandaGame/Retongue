import AppKit
import Carbon

// Used only by install-local.sh. An active text client must release its IMK
// connection before the binary behind that connection is replaced.
let identifier = "com.tinypanda.inputmethod.Retongue"
let keyboard = "com.apple.keylayout.ABC"

func selected() -> String? {
    let source = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
    guard let value = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
    return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
}

func selectSource(_ id: String) -> Bool {
    let query = [kTISPropertyInputSourceID as String: id] as CFDictionary
    let list = TISCreateInputSourceList(query, false).takeRetainedValue() as NSArray
    guard list.count == 1 else { return false }
    let source = list[0] as! TISInputSource
    guard TISSelectInputSource(source) == noErr else { return false }
    for _ in 0..<30 {
        if selected() == id { return true }
        Thread.sleep(forTimeInterval: 0.05)
    }
    return false
}

func stopInstalledCopy() -> Bool {
    let app = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Input Methods/Retongue.app").standardizedFileURL
    let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
    guard running.allSatisfy({ $0.bundleURL?.standardizedFileURL.path == app.path }) else { return false }
    // TIS can report the new layout before the old client finishes deactivation.
    guard !running.isEmpty else { return true }
    for _ in 0..<5 {
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        guard !IsSecureEventInputEnabled(), let current = selected(), current != identifier else { return false }
    }
    for process in running where !process.isTerminated {
        guard process.terminate() else { return false }
    }
    for _ in 0..<60 {
        if running.allSatisfy(\.isTerminated),
           NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty { return true }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
    return false
}

switch CommandLine.arguments.dropFirst().first {
case "prepare":
    guard !IsSecureEventInputEnabled(), let current = selected() else { exit(1) }
    let restore = current == identifier
    if restore && !selectSource(keyboard) { exit(1) }
    guard selected() != identifier, stopInstalledCopy() else {
        if restore && selected() == keyboard { _ = selectSource(identifier) }
        fputs("Retongue 仍在使用，已保留原安装。\n", stderr)
        exit(1)
    }
    print(restore ? "restore" : "unchanged")
case "restore":
    // A new choice by the user always takes precedence.
    if !IsSecureEventInputEnabled(), selected() == keyboard, !selectSource(identifier) { exit(1) }
default:
    exit(64)
}
