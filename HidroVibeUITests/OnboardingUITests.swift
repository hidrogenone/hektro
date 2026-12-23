import XCTest

/// Wizard and practice board end to end. XCUITest quits every running Hektro
/// with this bundle id before it starts: run it only after the user has closed his copy.
final class OnboardingUITests: XCTestCase {
    /// Short paths: the hook socket lives in HV_DATA_DIR and sun_path is limited to 104 bytes.
    let dataDir = "/tmp/hvui-\(UUID().uuidString.prefix(8))"
    var practiceDir: String { dataDir + "-practice" }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func launch(openProject: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        var environment = ["HV_DATA_DIR": dataDir, "HV_PRACTICE_DIR": practiceDir]
        if openProject { environment["HV_OPEN_PROJECT"] = "/tmp" }
        app.launchEnvironment = environment
        app.launch()
        return app
    }

    @MainActor
    func waitFor(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return false
    }

    func onboardingJSON() -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: dataDir + "/onboarding.json") else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    func practiceFolders() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: practiceDir)) ?? []).filter { $0.hasPrefix("Hektro-practice-") }
    }

    @MainActor
    func testFreshFolderRunsTheWizardAndThePracticeBoard() throws {
        let app = launch()
        XCTAssertTrue(app.staticTexts["Welcome to Hektro"].waitForExistence(timeout: 10), "no welcome on a fresh folder")
        app.buttons["welcome-start"].click()
        XCTAssertTrue(app.staticTexts["Check your agents"].waitForExistence(timeout: 5))
        let proceed = app.buttons["agents-continue"]
        XCTAssertTrue(proceed.waitForExistence(timeout: 5))
        proceed.click() // always enabled, even mid-check
        let tryIt = app.buttons["practice-offer-try"]
        XCTAssertTrue(tryIt.waitForExistence(timeout: 5))
        tryIt.click()

        XCTAssertTrue(app.staticTexts["Practice board — nothing here is real"].waitForExistence(timeout: 10))
        XCTAssertTrue(waitFor { app.descendants(matching: .any).matching(identifier: "console-card").count == 3 },
                      "the practice board should open with three cards")
        XCTAssertEqual(practiceFolders().count, 1, "one sandbox while practising")

        let skip = app.buttons["coach-skip"]
        for exercise in 1...6 {
            XCTAssertTrue(skip.waitForExistence(timeout: 5), "no Skip step on exercise \(exercise)")
            skip.click()
        }
        XCTAssertTrue(app.staticTexts["You're ready."].waitForExistence(timeout: 5))
        app.buttons["coach-done"].click()

        XCTAssertTrue(app.buttons["Open folder…"].waitForExistence(timeout: 5), "the launcher should follow the wizard")
        XCTAssertTrue(waitFor { onboardingJSON()?["welcomeDone"] as? Bool == true }, "wizard not saved as done")
        XCTAssertTrue(waitFor { practiceFolders().isEmpty }, "the sandbox was not deleted")
        app.terminate()

        let again = launch()
        XCTAssertTrue(again.buttons["Open folder…"].waitForExistence(timeout: 10))
        XCTAssertFalse(again.staticTexts["Welcome to Hektro"].exists, "the wizard came back after it was done")
        again.terminate()
    }

    @MainActor
    func testAFolderUsedBeforeOnboardingNeverShowsTheWizard() throws {
        // A launch that opens a project writes projects.json, as every Hektro before onboarding did.
        let first = launch(openProject: true)
        XCTAssertTrue(first.descendants(matching: .any)["rail-new-console"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(first.staticTexts["Welcome to Hektro"].exists)
        first.terminate()

        let app = launch()
        XCTAssertTrue(app.buttons["Open folder…"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Welcome to Hektro"].exists, "an existing user saw the wizard")
        XCTAssertEqual(onboardingJSON()?["welcomeDone"] as? Bool, true)
        app.terminate()
    }
}
