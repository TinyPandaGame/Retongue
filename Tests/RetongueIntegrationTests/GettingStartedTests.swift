import XCTest
import RetongueCore
@testable import RetongueIME

final class GettingStartedTests: XCTestCase {
    func testFirstRunSurvivesDeferredPresentationAndShowsOncePerUser() throws {
        let suite = "Retongue.Onboarding." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var first = FirstRun(defaults: defaults, existingConfiguration: false)
        XCTAssertFalse(first.claimPresentation(installed: false, secure: false))
        XCTAssertFalse(first.claimPresentation(installed: true, secure: true))
        first = FirstRun(defaults: defaults, existingConfiguration: true)
        XCTAssertTrue(first.claimPresentation(installed: true, secure: false))
        XCTAssertFalse(first.claimPresentation(installed: true, secure: false))
        let next = FirstRun(defaults: defaults, existingConfiguration: true)
        XCTAssertFalse(next.claimPresentation(installed: true, secure: false))
    }

    func testUpgradeDoesNotInterruptExistingUsers() throws {
        let suite = "Retongue.Upgrade." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let existing = FirstRun(defaults: defaults, existingConfiguration: true)
        XCTAssertFalse(existing.claimPresentation(installed: true, secure: false))
    }

    func testLocalChoiceAlwaysWorksWithoutAKey() {
        for input in InputLanguage.allCases {
            let local = LanguagePair(source: input, target: input)
            XCTAssertTrue(local.canUseWithoutKey)
            for output in InputLanguage.allCases {
                let pair = LanguagePair(source: input, target: output)
                XCTAssertEqual(pair.canUseWithoutKey, pair.direct || pair.localScript)
                XCTAssertFalse(pair.exampleKeys.isEmpty)
            }
        }
    }
}
