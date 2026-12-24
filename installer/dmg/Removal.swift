import Foundation

// No command-line arguments, environment variables, or user-selected paths
// are accepted by the privileged operation. Check again after authorization.
enum Removal {
    static let identifier = "com.tinypanda.inputmethod.Retongue"
    static let path = "/Library/Input Methods/Retongue.app"

    static let verify = #"""
    set -eu
    export PATH=/usr/bin:/bin:/usr/sbin:/sbin
    parent='/Library/Input Methods'
    [ -d "$parent" ] && [ ! -L "$parent" ] || exit 41
    cd -P "$parent"
    [ "$(/bin/pwd -P)" = "$parent" ] || exit 41
    app=./Retongue.app
    [ -d "$app" ] && [ ! -L "$app" ] || exit 42
    info="$app/Contents/Info.plist"
    [ -f "$info" ] && [ ! -L "$info" ] || exit 43
    [ "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$info")" = com.tinypanda.inputmethod.Retongue ] || exit 44
    [ "$(/usr/bin/plutil -extract CFBundleExecutable raw -o - "$info")" = RetongueIME ] || exit 45
    /usr/bin/codesign --verify --strict --all-architectures -R '=anchor apple generic and identifier "com.tinypanda.inputmethod.Retongue" and certificate leaf[subject.OU] = "F82L8D4YCM"' "$app" || exit 46
    """#

    static let operation = verify + "\n" + #"""
    /bin/rm -rf ./Retongue.app
    [ ! -e ./Retongue.app ] && [ ! -L ./Retongue.app ] || exit 47
    /usr/sbin/pkgutil --forget com.tinypanda.pkg.Retongue.input-methods >/dev/null 2>&1 || :
    """#

    static var quotedCommand: String {
        let escaped = operation.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }
    static var adminScript: String {
        "do shell script \(quotedCommand) with administrator privileges"
    }

    static func validInstallation() -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", verify]
        task.standardError = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        do { try task.run() } catch { return false }
        task.waitUntilExit()
        return task.terminationStatus == 0
    }
}
