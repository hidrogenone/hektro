import XCTest

/// HV_DATA_DIR makes the app use the isolated
/// settings suite, so this test never changes the user's own Hektro settings.
final class SettingsThemeUITests: XCTestCase {
    let dataDir = "/tmp/hvui-\(UUID().uuidString.prefix(8))"

    override func setUpWithError() throws {
        continueAfterFailure = false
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

    @MainActor
    func testPickingLightThenGraphiteRethemesTheApp() throws {
        let app = XCUIApplication()
        app.launchEnvironment = ["HV_DATA_DIR": dataDir, "HV_OPEN_PROJECT": "/tmp"]
        app.launch()
        let probe = app.descendants(matching: .any)["theme-probe"].firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 10), "no theme probe")
        XCTAssertEqual(probe.value as? String, "hidrogenone-dark", "defaults must be today's look")

        app.typeKey(",", modifierFlags: .command)
        let pane = app.descendants(matching: .any)["settings-pane-appearance"].firstMatch
        XCTAssertTrue(pane.waitForExistence(timeout: 5), "Settings did not open")
        pane.click()

        app.radioButtons["Light"].firstMatch.click()
        XCTAssertTrue(waitFor { probe.value as? String == "hidrogenone-light" }, "Light did not apply")

        app.radioButtons["Dark"].firstMatch.click()
        app.buttons["theme-tile-graphite"].firstMatch.click()
        XCTAssertTrue(waitFor { probe.value as? String == "graphite" }, "Graphite did not apply")
    }
}
