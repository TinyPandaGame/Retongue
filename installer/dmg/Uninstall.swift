import AppKit
import Carbon

@main
@MainActor
enum Uninstall {
    private static func property(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }

    private static func matches(_ source: TISInputSource) -> Bool {
        property(source, kTISPropertyBundleID) == Removal.identifier &&
            property(source, kTISPropertyInputSourceID) == Removal.identifier
    }

    private static func message(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    private static func confirm() -> Bool {
        let alert = NSAlert()
        alert.messageText = "卸载 Retongue 系统版？"
        alert.informativeText = """
        本次卸载对这台 Mac 的所有用户生效。个人设置、词库和钥匙串中的密钥会保留。

        请先保存正在输入的文字，切换到其他输入法。继续时 macOS 会请求管理员授权。
        """
        let location = NSTextField(labelWithString: Removal.path)
        location.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        location.textColor = .secondaryLabelColor
        location.sizeToFit()
        alert.accessoryView = location
        let cancel = alert.addButton(withTitle: "取消")
        cancel.keyEquivalent = "\r"
        let remove = alert.addButton(withTitle: "卸载系统版…")
        remove.hasDestructiveAction = true
        remove.keyEquivalent = ""
        return alert.runModal() == .alertSecondButtonReturn
    }

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.activate(ignoringOtherApps: true)
        let fs = FileManager.default
        let personal = fs.homeDirectoryForCurrentUser.appendingPathComponent("Library/Input Methods/Retongue.app")
        guard fs.fileExists(atPath: Removal.path) else {
            message("未找到 Retongue 系统版", fs.fileExists(atPath: personal.path)
                ? "检测到个人目录中的 Retongue。这个工具只处理系统版，个人目录里的文件不会被移除。"
                : "这台 Mac 上没有需要卸载的系统版输入法。")
            return
        }
        guard Removal.validInstallation() else {
            message("无法确认安装来源", "安装位置或开发者签名与正式版不符。为保护其他文件，工具已停止，没有移除任何内容。")
            return
        }
        guard confirm() else { return }
        guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(), !matches(current) else {
            message("请先切换输入法", "请在菜单栏选择其他输入法，然后重新打开卸载工具。")
            return
        }
        let enabled = TISCreateInputSourceList(nil, false).takeRetainedValue() as NSArray
        let processes = NSRunningApplication.runningApplications(withBundleIdentifier: Removal.identifier)
            .filter { $0.bundleURL?.standardizedFileURL.path == Removal.path }
        guard let script = NSAppleScript(source: Removal.adminScript) else {
            message("无法请求管理员授权", "请重新打开卸载工具。")
            return
        }
        var error: NSDictionary?
        script.executeAndReturnError(&error)
        if let error {
            if (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue != -128 {
                message("卸载未完成", "请检查管理员权限和安装文件的完整性，然后重试。")
            }
            return
        }
        guard !fs.fileExists(atPath: Removal.path) else {
            message("卸载未完成", "系统版仍在安装目录中。请稍后重试。")
            return
        }

        // Retain the input source if a personal build with the same ID exists.
        if !fs.fileExists(atPath: personal.path) {
            for case let source as TISInputSource in enabled where matches(source) {
                TISDisableInputSource(source)
            }
        }
        for process in processes { process.terminate() }
        message("Retongue 系统版已卸载", "个人设置、词库和钥匙串中的密钥已保留。如果菜单栏仍显示 Retongue，请注销后重新登录。")
    }
}
