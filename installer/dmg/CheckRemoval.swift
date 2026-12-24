import AppKit

// Test executable only. Never execute the administrative script or touch a receipt.
@main
enum CheckRemoval {
    static func main() throws {
        precondition(CommandLine.arguments.count == 2 && getuid() != 0)
        let source = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
        precondition(source.path.contains("/.build/") && source.lastPathComponent == "Retongue.app")
        let fs = FileManager.default
        let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            .appendingPathComponent("Retongue-check-" + UUID().uuidString)
        try fs.createDirectory(at: root, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        defer { try? fs.removeItem(at: root) }

        let parent = root.appendingPathComponent("Input Methods")
        let app = parent.appendingPathComponent("Retongue.app")
        let unrelated = root.appendingPathComponent("unrelated")
        try fs.createDirectory(at: unrelated, withIntermediateDirectories: false)
        let sentinel = unrelated.appendingPathComponent("keep")
        try "stay".write(to: sentinel, atomically: true, encoding: .utf8)
        var error: NSDictionary?
        guard NSAppleScript(source: Removal.adminScript)?.compileAndReturnError(&error) == true else {
            fatalError("Cannot compile authorization script: \(String(describing: error))")
        }
        let decoded = NSAppleScript(source: "return " + Removal.quotedCommand)?
            .executeAndReturnError(&error).stringValue
        precondition(decoded == Removal.operation)

        let escaped = parent.path.replacingOccurrences(of: "'", with: "'\\''")
        let fixtureScript = Removal.operation.components(separatedBy: "/usr/sbin/pkgutil")[0]
            .replacingOccurrences(of: "parent='/Library/Input Methods'", with: "parent='\(escaped)'")
        precondition(!fixtureScript.contains("/Library/") && !fixtureScript.contains("pkgutil"))
        precondition(fixtureScript.contains("parent='\(escaped)'"))
        func attempt(_ expected: Int32) throws {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/sh")
            task.arguments = ["-c", fixtureScript]
            task.currentDirectoryURL = root
            task.standardError = FileHandle.nullDevice
            try task.run()
            task.waitUntilExit()
            precondition(task.terminationStatus == expected,
                         "Expected \(expected), got \(task.terminationStatus)")
            let kept = try String(contentsOf: sentinel, encoding: .utf8)
            precondition(kept == "stay")
        }
        try attempt(41)
        try fs.createSymbolicLink(at: parent, withDestinationURL: unrelated)
        try attempt(41)
        try fs.removeItem(at: parent)
        try fs.createDirectory(at: parent, withIntermediateDirectories: false)
        try attempt(42)
        try fs.createSymbolicLink(at: app, withDestinationURL: unrelated)
        try attempt(42)
        try fs.removeItem(at: app)
        let contents = app.appendingPathComponent("Contents")
        try fs.createDirectory(at: contents, withIntermediateDirectories: true)
        try attempt(43)
        func mock(_ identifier: String, _ executable: String) throws {
            let info = ["CFBundleIdentifier":identifier,"CFBundleExecutable":executable]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
        }
        try mock("com.example.unrelated", "Other")
        try attempt(44)
        try mock(Removal.identifier, "Other")
        try attempt(45)
        try mock(Removal.identifier, "RetongueIME")
        try attempt(46)
        try fs.removeItem(at: app)
        try fs.copyItem(at: source, to: app)
        try attempt(0)
        precondition(!fs.fileExists(atPath: app.path))
        try attempt(42)
        print("PASS: temporary deletion, absent install, symlinks, mismatched ID, executable and signature, repeat uninstall")
    }
}
