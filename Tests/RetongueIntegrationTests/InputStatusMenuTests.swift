import AppKit
import RetongueCore
@testable import RetongueIME
import XCTest

@MainActor
final class InputStatusMenuTests: XCTestCase {
    func testEntryFollowsSelectionAndPreferenceWithoutAnInputController() {
        XCTAssertTrue(InputStatusMenu.shouldShow(selected: true, preference: nil))
        XCTAssertTrue(InputStatusMenu.shouldShow(selected: true, preference: true))
        XCTAssertFalse(InputStatusMenu.shouldShow(selected: true, preference: false))
        XCTAssertFalse(InputStatusMenu.shouldShow(selected: false, preference: true))
        XCTAssertFalse(InputStatusMenu.shouldShow(selected: false, preference: nil))
    }

    func testMenuIsIndependentAndUsesCurrentDirectionAndScene() throws {
        _ = NSApplication.shared
        let service = TranslationService()
        let status = InputStatusMenu(service: service)
        let menu = NSMenu()
        status.menuNeedsUpdate(menu)
        XCTAssertEqual(menu.items.first?.title, service.direction.label)
        XCTAssertTrue(menu.item(withTitle: "Retongue 设置…")?.target === status)
        XCTAssertNotNil(menu.item(withTitle: "交换翻译方向"))
        XCTAssertNotNil(menu.item(withTitle: "使用引导…"))
        XCTAssertNotNil(menu.item(withTitle: "检查更新…"))
        XCTAssertNotNil(menu.item(withTitle: "翻译服务")?.submenu?.item(withTitle: "管理翻译服务…"))
        service.chooseLocal(pair: service.direction.swapped, save: false, scene: .game)
        status.menuNeedsUpdate(menu)
        XCTAssertEqual(menu.items.first?.title, service.direction.label)
        let scenes = try XCTUnwrap(menu.item(withTitle: "翻译场景")?.submenu)
        XCTAssertEqual(scenes.items.filter { $0.state == .on }.map(\.title), [TranslationScene.game.title])
        XCTAssertEqual(scenes.items.count, TranslationScene.allCases.count)
        XCTAssertEqual(menu.item(withTitle: "翻译服务")?.submenu?.items.first?.state, .on)
        XCTAssertEqual(menu.items.filter { $0.title == "Retongue 设置…" }.count, 1)
    }
}
