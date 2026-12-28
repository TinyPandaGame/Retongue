@preconcurrency import AppKit
@preconcurrency import Carbon
@preconcurrency import InputMethodKit
import Darwin

/// Launch Services and a directly invoked binary can race even when both
/// are the same installed app. Acquire ownership before creating NSApp or
/// registering an IMK connection. Closing the descriptor releases the lock
/// even on an abnormal exit. Never unlink a file another launch may hold.
final class InputServiceLease {
    private let fd: Int32

    init?(directory: URL) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch { return nil }
        let file = directory.appendingPathComponent(".input-service.lock")
        let descriptor = open(file.path, O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { return nil }
        fd = descriptor
    }

    deinit { close(fd) }
}

/// Publish the IMK endpoint before waiting for any dictionary work. A retry
/// must never create a second server after the first one has connected.
@MainActor
final class InputStartup {
    private var work: Task<Void, Never>?

    func start(retryDelay: Duration = .milliseconds(100),
               connect: @escaping @MainActor () -> Bool,
               prepare: @escaping @MainActor () async throws -> Void) {
        guard work == nil else { return }
        let listening = connect()
        work = Task {
            var delay = retryDelay
            var connected = listening
            while !Task.isCancelled {
                if connected {
                    do {
                        try await prepare()
                        return
                    } catch is CancellationError { return }
                    catch { /* Retry preparation without touching live clients. */ }
                }
                do { try await Task.sleep(for: delay) } catch { return }
                delay = min(delay * 2, .seconds(8))
                if !connected { connected = connect() }
            }
        }
    }

    deinit { work?.cancel() }
}

@MainActor
final class RetongueApplicationDelegate: NSObject, NSApplicationDelegate {
    private var inputMethodServer: IMKServer?
    private let startup = InputStartup()
    private lazy var statusMenu = InputStatusMenu(service: .shared)
    private static var firstRun: FirstRun?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusMenu.start()
        Self.presentSetupIfNeeded()
    }

    func applicationWillTerminate(_ notification: Notification) {
        inputMethodServer = nil
    }

    static func presentSetupIfNeeded() {
        guard firstRun != nil else { return }
        // Wait for IMKit activation to finish before bringing up a window.
        DispatchQueue.main.async {
            guard let firstRun, !IsSecureEventInputEnabled() else { return }
            Self.firstRun = nil
            if firstRun.claimPresentation(installed: RetongueApplication.isInstalled, secure: false) {
                SettingsWindow.shared.show(guide: true)
            }
        }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        let bundle = Bundle.main
        guard let identifier = bundle.bundleIdentifier,
              let name = bundle.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String,
              !name.isEmpty else { exit(1) }
        startup.start(connect: { [weak self] in
            guard let self else { return false }
            self.inputMethodServer = IMKServer(name: name, bundleIdentifier: identifier)
            return self.inputMethodServer != nil
        }, prepare: {
            try await AppEnvironment.shared.startForInput()
        })
        let path = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Retongue/config.json")
        Self.firstRun = FirstRun(existingConfiguration: FileManager.default.fileExists(atPath: path.path))
        _ = TranslationService.shared
    }
}

@main
@MainActor
enum RetongueApplication {
    private static func stringProperty(
        _ source: TISInputSource,
        key: CFString
    ) -> String? {
        guard let pointer = TISGetInputSourceProperty(source, key) else {
            return nil
        }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }

    private static func boolProperty(
        _ source: TISInputSource,
        key: CFString
    ) -> Bool {
        guard let pointer = TISGetInputSourceProperty(source, key) else {
            return false
        }
        return CFBooleanGetValue(
            Unmanaged<CFBoolean>.fromOpaque(pointer).takeUnretainedValue()
        )
    }

    private static func inputSource(
        bundleIdentifier: String,
        sourceIdentifier: String,
        includeAllInstalled: Bool
    ) -> TISInputSource? {
        let sources = TISCreateInputSourceList(nil, includeAllInstalled)
            .takeRetainedValue() as NSArray
        for case let candidate as TISInputSource in sources {
            guard stringProperty(candidate, key: kTISPropertyBundleID) == bundleIdentifier,
                  stringProperty(candidate, key: kTISPropertyInputSourceID) == sourceIdentifier else {
                continue
            }
            return candidate
        }
        return nil
    }

    private static func inputSourceIdentifiers() -> (bundle: String, source: String)? {
        guard let bundleIdentifier = Bundle.main.bundleIdentifier,
              let sourceIdentifier = Bundle.main.object(
                forInfoDictionaryKey: "TISInputSourceID"
              ) as? String,
              !sourceIdentifier.isEmpty else {
            return nil
        }
        return (bundleIdentifier, sourceIdentifier)
    }

    private static func hasSupportedInstallationPath(bundleIdentifier: String) -> Bool {
        bundleIdentifier == "com.tinypanda.inputmethod.Retongue"
            && canServe(at: Bundle.main.bundleURL, home: FileManager.default.homeDirectoryForCurrentUser)
    }

    static func canServe(at bundle: URL, home: URL) -> Bool {
        let bundleName = "Retongue.app"
        let currentPath = bundle.standardizedFileURL.path
        let systemPath = "/Library/Input Methods/\(bundleName)"
        let userPath = home
            .appendingPathComponent("Library/Input Methods", isDirectory: true)
            .appendingPathComponent(bundleName, isDirectory: true)
            .standardizedFileURL.path
        return currentPath == systemPath || currentPath == userPath
    }

    // Valid maintenance commands return before the GUI launch path.
    static func canLaunchServer(arguments: [String]) -> Bool {
        !arguments.contains { $0.hasPrefix("--") }
    }

    private static func isEnabledAndSelectable(
        bundleIdentifier: String,
        sourceIdentifier: String
    ) -> Bool {
        guard hasSupportedInstallationPath(bundleIdentifier: bundleIdentifier),
              let source = inputSource(
                bundleIdentifier: bundleIdentifier,
                sourceIdentifier: sourceIdentifier,
                includeAllInstalled: false
              ) else {
            return false
        }
        return boolProperty(source, key: kTISPropertyInputSourceIsEnabled)
            && boolProperty(source, key: kTISPropertyInputSourceIsSelectCapable)
    }

    static var isInstalled: Bool {
        guard let ids = inputSourceIdentifiers() else { return false }
        return hasSupportedInstallationPath(bundleIdentifier: ids.bundle)
    }

    static var sourceSelected: Bool {
        guard let ids = inputSourceIdentifiers(),
              let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return false }
        return stringProperty(source, key: kTISPropertyInputSourceID) == ids.source
            && stringProperty(source, key: kTISPropertyBundleID) == ids.bundle
    }

    static var sourceEnabled: Bool {
        guard let ids = inputSourceIdentifiers() else { return false }
        return isEnabledAndSelectable(bundleIdentifier: ids.bundle, sourceIdentifier: ids.source)
    }

    private static func installInputSource(
        bundleIdentifier: String,
        sourceIdentifier: String
    ) -> Bool {
        guard hasSupportedInstallationPath(bundleIdentifier: bundleIdentifier) else {
            fputs("Retongue is not running from a supported Input Methods path\n", stderr)
            return false
        }
        let registerStatus = TISRegisterInputSource(Bundle.main.bundleURL as CFURL)
        guard registerStatus == noErr else {
            fputs("TISRegisterInputSource failed with status \(registerStatus)\n", stderr)
            return false
        }

        // LaunchServices may publish a newly installed input method slightly
        // after TISRegisterInputSource returns. Poll a fresh list instead of
        // treating a noErr registration result as proof that the source exists.
        for _ in 0..<15 {
            if hasSupportedInstallationPath(bundleIdentifier: bundleIdentifier),
               let source = inputSource(
                bundleIdentifier: bundleIdentifier,
                sourceIdentifier: sourceIdentifier,
                includeAllInstalled: true
               ) {
                let enableStatus = TISEnableInputSource(source)
                if enableStatus == noErr {
                    var stableChecks = 0
                    for _ in 0..<2 {
                        Thread.sleep(forTimeInterval: 0.2)
                        if isEnabledAndSelectable(
                            bundleIdentifier: bundleIdentifier,
                            sourceIdentifier: sourceIdentifier
                        ) {
                            stableChecks += 1
                        } else {
                            break
                        }
                    }
                    if stableChecks == 2 {
                        print("Retongue input source registered, enabled, and verified")
                        return true
                    }
                }
            }
            Thread.sleep(forTimeInterval: 0.2)
        }

        fputs("Retongue input source did not become enabled and selectable\n", stderr)
        return false
    }

    static func main() {
        if CommandLine.arguments.dropFirst().elementsEqual(["--prepare-dictionaries"]) {
            // Run as the desktop user, before IMK, onboarding or any cloud services.
            guard geteuid() != 0, isInstalled else { exit(1) }
            umask(0o077)
            do { try AppEnvironment.shared.start() }
            catch { fputs("Retongue 拼音和粤拼词表生成失败\n", stderr); exit(1) }
            return
        }

        if CommandLine.arguments.dropFirst().elementsEqual(["--check-packaged-runtime"]) {
            do { try RuntimeCheck.run() }
            catch { fputs("Retongue package self-check failed\n", stderr); exit(1) }
            return
        }

        if CommandLine.arguments == [CommandLine.arguments[0], "--store-deepseek-key-stdin"] {
            // Do not accept credentials on the command line or on an echoing terminal.
            var mode = termios()
            guard isatty(STDIN_FILENO) == 0 ||
                    (tcgetattr(STDIN_FILENO, &mode) == 0 && (mode.c_lflag & UInt(ECHO)) == 0),
                  let key = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines),
                  key.hasPrefix("sk-"), key.count > 10,
                  Credentials.store(key, for: ServiceSettings.deepSeek),
                  Credentials.load(ServiceSettings.deepSeek) == key else { exit(1) }
            print("Retongue 钥匙串写入和回读通过")
            return
        }

        if CommandLine.arguments.contains("--install-input-source") {
            guard let identifiers = inputSourceIdentifiers() else {
                fputs("Retongue input-source identifiers are missing\n", stderr)
                exit(1)
            }
            exit(installInputSource(
                bundleIdentifier: identifiers.bundle,
                sourceIdentifier: identifiers.source
            ) ? 0 : 1)
        }

        if CommandLine.arguments.contains("--verify-input-source") {
            guard let identifiers = inputSourceIdentifiers() else {
                fputs("Retongue input-source identifiers are missing\n", stderr)
                exit(1)
            }
            guard isEnabledAndSelectable(
                bundleIdentifier: identifiers.bundle,
                sourceIdentifier: identifiers.source
            ) else {
                fputs("Retongue input source is not enabled and selectable\n", stderr)
                exit(1)
            }
            print("Retongue input source is enabled and selectable")
            return
        }

        if CommandLine.arguments.contains("--register-input-source") {
            guard let identifiers = inputSourceIdentifiers(),
                  hasSupportedInstallationPath(bundleIdentifier: identifiers.bundle) else {
                fputs("Retongue is not running from a supported Input Methods path\n", stderr)
                exit(1)
            }
            let status = TISRegisterInputSource(Bundle.main.bundleURL as CFURL)
            if status != noErr {
                fputs("TISRegisterInputSource failed with status \(status)\n", stderr)
                exit(Int32(status))
            }
            print("Retongue input source registered")
            return
        }

        if CommandLine.arguments.contains("--enable-input-source") {
            guard let identifiers = inputSourceIdentifiers() else {
                fputs("Retongue input-source identifiers are missing\n", stderr)
                exit(1)
            }
            guard hasSupportedInstallationPath(bundleIdentifier: identifiers.bundle) else {
                fputs("Retongue is not running from a supported Input Methods path\n", stderr)
                exit(1)
            }
            let matchingSource = inputSource(
                bundleIdentifier: identifiers.bundle,
                sourceIdentifier: identifiers.source,
                includeAllInstalled: true
            )
            guard let matchingSource else {
                fputs("Retongue input source is not registered\n", stderr)
                exit(1)
            }
            let status = TISEnableInputSource(matchingSource)
            guard status == noErr else {
                fputs("TISEnableInputSource failed with status \(status)\n", stderr)
                exit(Int32(status))
            }
            guard isEnabledAndSelectable(
                bundleIdentifier: identifiers.bundle,
                sourceIdentifier: identifiers.source
            ) else {
                fputs("Retongue input source did not become enabled and selectable\n", stderr)
                exit(1)
            }
            print("Retongue input source enabled")
            return
        }

        // Staging, backup and test copies share the signed bundle identifier.
        // Never let one of them claim the installed application's IMK endpoint.
        guard isInstalled, canLaunchServer(arguments: Array(CommandLine.arguments.dropFirst())) else { exit(1) }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Retongue", isDirectory: true)
        guard let lease = InputServiceLease(directory: support) else { return }
        let application = NSApplication.shared
        let applicationDelegate = RetongueApplicationDelegate()
        application.delegate = applicationDelegate
        application.setActivationPolicy(.accessory)
        withExtendedLifetime((lease, applicationDelegate)) { application.run() }
    }
}
