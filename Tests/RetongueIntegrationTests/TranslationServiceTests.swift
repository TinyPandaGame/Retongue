import XCTest
import Darwin
import RetongueCore
@testable import RetongueIME

final class TranslationServiceTests: XCTestCase {
    @MainActor
    private func check(_ service: TranslationService, expected: String) async throws {
        var input = InlineComposition()
        input.select("你好", reading: "nihao")
        let revision = input.begin()
        let session = try XCTUnwrap(service.session())
        let done = expectation(description: "One terminal error")
        session.start(text: input.original, reading: input.reading) { output, final, error in
            XCTAssertTrue(final && error)
            XCTAssertEqual(output, expected)
            input.fail(output, revision: revision)
            XCTAssertEqual(input.marked, "你好")
            XCTAssertEqual(input.finish(original: true), "你好")
            XCTAssertNil(input.finish(original: true))
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 12)
        withExtendedLifetime(session) {}
    }

    @MainActor func testMissingKey() async throws {
        try await check(TranslationService(), expected: "请先在菜单里填写 API key")
    }

    @MainActor func testInvalidKey() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RETONGUE_TEST_AUTH_FAILURE"] == "1",
                          "Opt in to the synthetic service authentication check")
        let service = TranslationService()
        XCTAssertNil(service.apply(.init(), key: "invalid-test-fixture", save: false))
        try await check(service, expected: "API key 无效或没有访问权限")
    }

    @MainActor func testDroppedConnectionAndTimeout() async throws {
        // Drop the first connection, then leave the next unanswered for 8 s.
        // No change to the Mac's network.
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0)
        defer { Darwin.close(fd) }
        var local = sockaddr_in()
        local.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        local.sin_family = sa_family_t(AF_INET)
        local.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(local.sin_len)
        try withUnsafeMutablePointer(to: &local) { ptr in
            try ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { addr in
                guard Darwin.bind(fd, addr, length) == 0, getsockname(fd, addr, &length) == 0 else {
                    throw POSIXError(.EADDRNOTAVAIL)
                }
            }
        }
        let service = TranslationService()
        let url = "https://127.0.0.1:\(UInt16(bigEndian: local.sin_port))"
        XCTAssertNil(service.apply(.init(address: url), key: "fixture", save: false))
        XCTAssertEqual(Darwin.listen(fd, 2), 0)
        let accepted = expectation(description: "Local connection closed by peer")
        DispatchQueue.global().async {
            let client = Darwin.accept(fd, nil, nil)
            if client >= 0 {
                Darwin.close(client)
                accepted.fulfill()
            }
        }
        try await check(service, expected: "无法连接翻译服务")
        await fulfillment(of: [accepted], timeout: 1)
        try await check(service, expected: "请求超时")
    }

    @MainActor func testHTTPRejectedAndResetSuppressesQueuedCallback() async throws {
        let service = TranslationService()
        XCTAssertNotNil(service.apply(.init(address: "http://invalid.example"), key: "fixture", save: false))
        let session = try XCTUnwrap(service.session())
        let late = expectation(description: "Cancelled callback")
        late.isInverted = true
        session.start(text: "你好", reading: "nihao") { _, _, _ in late.fulfill() }
        session.reset()
        await fulfillment(of: [late], timeout: 0.15)
        withExtendedLifetime(session) {}
    }
}
