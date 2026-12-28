import Foundation
@testable import RetongueIME
import XCTest

@MainActor
final class InputStartupTests: XCTestCase {
    func testOnlyOneServerCanOwnTheConnectionUntilExit() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            let original = try XCTUnwrap(InputServiceLease(directory: folder))
            withExtendedLifetime(original) {
                XCTAssertNil(InputServiceLease(directory: folder))
                XCTAssertNil(InputServiceLease(directory: folder))
            }
        }
        XCTAssertNotNil(InputServiceLease(directory: folder))
    }

    func testUnrecognizedMaintenanceFlagsCannotStartAnInputServer() {
        XCTAssertTrue(RetongueApplication.canLaunchServer(arguments: []))
        XCTAssertTrue(RetongueApplication.canLaunchServer(arguments: ["-psn_0_12345"]))
        XCTAssertFalse(RetongueApplication.canLaunchServer(arguments: ["--unknown"]))
        XCTAssertFalse(RetongueApplication.canLaunchServer(arguments: ["--prepare-dictionaries", "extra"]))
    }

    func testUninstalledCopiesCannotServeTheLiveInputSource() {
        let home = URL(fileURLWithPath: "/Users/fixture", isDirectory: true)
        func allowed(_ path: String) -> Bool {
            RetongueApplication.canServe(at: URL(fileURLWithPath: path), home: home)
        }
        XCTAssertTrue(allowed("/Library/Input Methods/Retongue.app"))
        XCTAssertTrue(allowed("/Users/fixture/Library/Input Methods/Retongue.app"))
        XCTAssertFalse(allowed("/Users/fixture/.build/Retongue.app"))
        XCTAssertFalse(allowed("/Users/fixture/Library/Input Methods/Retongue.app.backup"))
        XCTAssertFalse(allowed("/Users/fixture/Library/Input Methods/staged/Retongue.app"))
        XCTAssertFalse(allowed("/Users/another/Library/Input Methods/Retongue.app"))
    }

    func testConnectsBeforeDeploymentAndRetriesOnlyTheFailedStep() async throws {
        let startup = InputStartup()
        var calls: [String] = []
        var connected = false
        var ready = false
        func start() {
            startup.start(retryDelay: .milliseconds(5), connect: {
                calls.append("connect")
                defer { connected = true }
                return connected
            }, prepare: {
                calls.append("prepare")
                if !ready {
                    ready = true
                    throw EnvironmentError.dictionariesUnavailable
                }
            })
        }
        start()
        XCTAssertEqual(calls, ["connect"])
        start()
        for _ in 0..<100 where calls.count < 4 { try await Task.sleep(for: .milliseconds(5)) }
        start()
        XCTAssertEqual(calls, ["connect", "connect", "prepare", "prepare"])
    }

    func testSlowDeploymentDoesNotBlockServerOrRegisterTwice() async throws {
        let startup = InputStartup()
        var servers = 0
        var preparations = 0
        var release: CheckedContinuation<Void, Never>?
        func start() {
            startup.start(connect: {
                servers += 1
                return true
            }, prepare: {
                preparations += 1
                await withCheckedContinuation { release = $0 }
            })
        }
        start()
        XCTAssertEqual(servers, 1)
        for _ in 0..<100 where release == nil { try await Task.sleep(for: .milliseconds(2)) }
        XCTAssertNotNil(release)
        start()
        release?.resume()
        await Task.yield()
        start()
        XCTAssertEqual(servers, 1)
        XCTAssertEqual(preparations, 1)
    }
}
