import XCTest

final class BoardPersistenceUITests: XCTestCase {
    /// Short paths: the hook socket lives in HV_DATA_DIR and sun_path is limited to 104 bytes.
    /// The app creates this folder; every run gets its own, so no workspace leaks between runs.
    let dataDir = "/tmp/hvui-\(UUID().uuidString.prefix(8))"
    /// The project folder must already exist (it is the console's cwd). Xcode signs the UI-test
    /// runner with an app sandbox that can read `/` but not write it, so the test cannot create a
    /// fresh folder: it opens `/tmp`. Workspace state lives in `dataDir`, keyed by this path.
    let projectDir = "/tmp"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = ["HV_DATA_DIR": dataDir, "HV_OPEN_PROJECT": projectDir]
        app.launch()
        return app
    }

    /// The project's workspace JSON, parsed (used only to know the debounced save has landed).
    func workspaceJSON() -> [String: Any]? {
        let root = URL(fileURLWithPath: dataDir).appendingPathComponent("workspaces")
        guard let folder = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first,
              let file = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .first(where: { $0.pathExtension == "json" }),
              let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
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

    /// Card centre relative to the window centre: independent of where the window opens.
    @MainActor
    func cardOffset(_ app: XCUIApplication) -> CGVector {
        let card = app.descendants(matching: .any)["console-card"].firstMatch.frame
        let window = app.windows.firstMatch.frame
        return CGVector(dx: card.midX - window.midX, dy: card.midY - window.midY)
    }

    @MainActor
    func testZshCardKeepsFrameCameraAndZoomAcrossRelaunch() throws {
        var app = launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10), "no window after launch")
        let window = app.windows.firstMatch.frame.size
        if window == CGSize(width: 1200, height: 800) {
            throw XCTSkip("window is the scroll view's init size; the centre-drift bug would not show")
        }

        // The board (and its rail) appears only once the login-shell PATH is known (up to 5 s).
        let rail = app.descendants(matching: .any)["rail-new-console"].firstMatch
        XCTAssertTrue(rail.waitForExistence(timeout: 15), "the project did not open")
        rail.click()
        let terminalItem = app.menuItems["Terminal"]
        XCTAssertTrue(terminalItem.waitForExistence(timeout: 5), "new-console menu has no Terminal item")
        terminalItem.click()
        let card = app.descendants(matching: .any)["console-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))

        // Pan the board on empty canvas (right edge, upper half) while the card still sits in its
        // default spot, centred: at the 900 pt minimum window width a card moved first would cover
        // that point.
        let offsetAtSpawn = cardOffset(app)
        let empty = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.35))
        empty.click(forDuration: 0.2, thenDragTo: empty.withOffset(CGVector(dx: -90, dy: 50)))
        XCTAssertTrue(waitFor { abs(cardOffset(app).dx - offsetAtSpawn.dx) > 20 }, "the canvas drag did not pan the board")

        // Move the card.
        XCTAssertTrue(waitFor { card.value as? String != nil }, "the card has no board frame value")
        let frameAtSpawn = try XCTUnwrap(card.value as? String)
        let grab = card.descendants(matching: .any)["card-titlebar"].firstMatch
            .coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        grab.click(forDuration: 0.2, thenDragTo: grab.withOffset(CGVector(dx: 120, dy: 80)))
        XCTAssertTrue(waitFor { (card.value as? String).map { $0 != frameAtSpawn } ?? false },
                      "the title-bar drag did not move the card")

        // Zoom in.
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [.command, .shift]) // make sure no terminal has focus
        app.typeKey("=", modifierFlags: .command)

        let zoomLabel = app.descendants(matching: .any)["zoom-label"].firstMatch
        XCTAssertTrue(waitFor { zoomLabel.label != "100%" }, "zoom did not change")
        let zoomBefore = zoomLabel.label
        let frameBefore = try XCTUnwrap(card.value as? String)
        let offsetBefore = cardOffset(app)

        // Let the debounced save land: the latest snapshot carries the moved frame, the pan and the zoom.
        XCTAssertTrue(waitFor {
            guard let camera = workspaceJSON()?["camera"] as? [String: Double] else { return false }
            return camera["zoom"] != 1 && (camera["x"] != 0 || camera["y"] != 0)
        }, "workspace was not saved")
        RunLoop.current.run(until: Date().addingTimeInterval(1)) // one more debounce period

        app.terminate()
        app = launch()
        let restored = app.descendants(matching: .any)["console-card"].firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 15))
        XCTAssertTrue(waitFor { app.descendants(matching: .any)["zoom-label"].firstMatch.label == zoomBefore },
                      "zoom label after relaunch: \(app.descendants(matching: .any)["zoom-label"].firstMatch.label)")
        XCTAssertEqual(restored.value as? String, frameBefore, "card board frame")
        let offsetAfter = cardOffset(app)
        XCTAssertEqual(offsetAfter.dx, offsetBefore.dx, accuracy: 2, "camera x drifted")
        XCTAssertEqual(offsetAfter.dy, offsetBefore.dy, accuracy: 2, "camera y drifted")
        app.terminate()
    }
}
