// HidroVibeUITests/FleetUITests.swift
import XCTest

final class FleetUITests: XCTestCase {
    let dataDir = "/tmp/hvui-\(UUID().uuidString.prefix(8))"
    let projectDir = "/tmp"
    /// Read-only use of the repo file: the sandboxed runner cannot create files.
    let standIn = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/standin-agent.sh").path

    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = ["HV_DATA_DIR": dataDir, "HV_OPEN_PROJECT": projectDir,
                                 "HV_CLAUDE_BIN": standIn, "HV_CODEX_BIN": standIn]
        app.launch()
        return app
    }

    func workspaceJSON() -> [String: Any]? {
        let root = URL(fileURLWithPath: dataDir).appendingPathComponent("workspaces")
        guard let folder = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first,
              let file = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .first(where: { $0.pathExtension == "json" }),
              let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    @MainActor
    func waitFor(_ timeout: TimeInterval = 8, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return false
    }

    @MainActor
    func testTeamOfFourTerminalsIsOneFramedGroup() throws {
        let app = launch()
        let teamButton = app.descendants(matching: .any)["rail-team"].firstMatch
        XCTAssertTrue(teamButton.waitForExistence(timeout: 15), "the project did not open")
        teamButton.click()
        app.descendants(matching: .any)["composer-all-terminal"].firstMatch.click()
        app.descendants(matching: .any)["composer-launch"].firstMatch.click()
        XCTAssertTrue(waitFor { app.descendants(matching: .any).matching(identifier: "console-card").count == 4 })
        XCTAssertTrue(app.descendants(matching: .any)["team-frame"].firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["team-chip"].firstMatch.exists, "the team chip is not an accessible button")
        XCTAssertTrue(waitFor {
            guard let json = self.workspaceJSON(), let teams = json["teams"] as? [[String: Any]],
                  let consoles = json["consoles"] as? [[String: Any]], teams.count == 1 else { return false }
            let teamId = teams[0]["id"] as? String
            return consoles.count == 4 && consoles.allSatisfy { $0["teamId"] as? String == teamId }
        }, "workspace file does not hold one team of four")
    }

    /// The orchestrator card's controls take real pointer clicks with the board zoomed (here 80 %):
    /// SwiftUI on the zoomed board used to miss them, so a click on the message field never gave it
    /// the keyboard (13 Oct 2026). Every click here goes to the control's on-screen frame.
    @MainActor
    func testOrchestratorControlsTakeClicksOnAZoomedBoard() throws {
        let app = launch()
        let orchestratorButton = app.descendants(matching: .any)["rail-orchestrator"].firstMatch
        XCTAssertTrue(orchestratorButton.waitForExistence(timeout: 15), "the project did not open")
        app.typeKey("-", modifierFlags: .command) // Board > Zoom Out: 80 %
        orchestratorButton.click()
        let card = app.descendants(matching: .any)["orchestrator-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertEqual(card.frame.width, 340 * 0.8, accuracy: 1, "the board is not at 80 %")
        let input = card.descendants(matching: .any)["orchestrator-input"].firstMatch
        XCTAssertTrue(waitFor { input.exists && input.isHittable })
        input.click()
        XCTAssertTrue(waitFor(3) { input.value(forKey: "hasKeyboardFocus") as? Bool == true },
                      "a click on the orchestrator field did not give it keyboard focus")
        input.typeText(">typed then Return\r")
        XCTAssertTrue(waitFor { self.orchestratorLog().contains("typed then Return") }, "Return in the field did not submit")
        input.typeText(">sent by the button")
        card.descendants(matching: .any)["orchestrator-send"].firstMatch.click()
        XCTAssertTrue(waitFor { self.orchestratorLog().contains("sent by the button") }, "the Send button did not submit")
        let link = card.descendants(matching: .any)["orchestrator-link"].firstMatch
        link.click()
        XCTAssertTrue(waitFor(3) { link.label == "Done" }, "Link consoles did not start link mode")
        link.click()
        XCTAssertTrue(waitFor(3) { link.label == "Link consoles" }, "Done did not end link mode")
    }

    /// The first orchestrator's log lines, as saved.
    func orchestratorLog() -> [String] {
        let orchestrators = workspaceJSON()?["orchestrators"] as? [[String: Any]]
        return (orchestrators?.first?["log"] as? [[String: Any]])?.compactMap { $0["text"] as? String } ?? []
    }

    @MainActor
    func testOrchestratorBroadcastReachesLinkedStandIns() throws {
        let app = launch()
        let teamButton = app.descendants(matching: .any)["rail-team"].firstMatch
        XCTAssertTrue(teamButton.waitForExistence(timeout: 15))
        teamButton.click()
        let nameField = app.descendants(matching: .any)["composer-name"].firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.click()
        nameField.typeKey("a", modifierFlags: .command)
        nameField.typeText("Alpha")
        app.descendants(matching: .any)["composer-seats"].firstMatch.decrementArrows.firstMatch.click() // 4 → 3 seats
        app.descendants(matching: .any)["composer-launch"].firstMatch.click()   // stand-in "claude" seats
        XCTAssertTrue(waitFor { app.descendants(matching: .any).matching(identifier: "console-card").count >= 3 })
        app.descendants(matching: .any)["rail-orchestrator"].firstMatch.click()
        let card = app.descendants(matching: .any)["orchestrator-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        let input = card.descendants(matching: .any)["orchestrator-input"].firstMatch
        XCTAssertTrue(waitFor { input.exists && input.isHittable })
        input.click() // the board stays zoomed to fit the team (about 39 %)
        input.typeText("link Alpha\r")
        XCTAssertTrue(waitFor {
            guard let orchestrators = self.workspaceJSON()?["orchestrators"] as? [[String: Any]] else { return false }
            return (orchestrators.first?["linkedTeamIds"] as? [String])?.count == 1
        }, "the local 'link Alpha' command did not link the team")
        input.click()
        input.typeText("say hi to the board\r")
        XCTAssertTrue(waitFor(10) {
            let logs = (try? FileManager.default.contentsOfDirectory(atPath: self.dataDir))?.filter { $0.hasPrefix("standin-") } ?? []
            return logs.count >= 3 && logs.allSatisfy {
                ((try? String(contentsOfFile: "\(self.dataDir)/\($0)", encoding: .utf8)) ?? "").contains("say hi to the board")
            }
        }, "the broadcast did not reach every linked stand-in")
        // The Confirm row's buttons take clicks on the zoomed board too: Cancel runs nothing, Confirm runs it.
        let confirm = card.descendants(matching: .any)["orchestrator-confirm"].firstMatch
        input.click()
        input.typeText("close the Alpha team\r")
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "closing a team did not ask for an OK")
        card.descendants(matching: .any)["orchestrator-cancel"].firstMatch.click()
        XCTAssertTrue(waitFor { !confirm.exists }, "Cancel did not dismiss the Confirm row")
        XCTAssertEqual((workspaceJSON()?["consoles"] as? [[String: Any]])?.count, 3, "Cancel closed consoles")
        input.click()
        input.typeText("close the Alpha team\r")
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "closing a team did not ask for an OK the second time")
        confirm.click()
        XCTAssertTrue(waitFor { (self.workspaceJSON()?["consoles"] as? [[String: Any]])?.isEmpty == true },
                      "Confirm did not close the team's consoles")
    }

    @MainActor
    func testStatusCheckLoopTemplateSavesAndSwitchesOn() throws {
        let app = launch()
        let loopsButton = app.descendants(matching: .any)["rail-loops"].firstMatch
        XCTAssertTrue(loopsButton.waitForExistence(timeout: 15), "the project did not open")
        loopsButton.click()
        let template = app.descendants(matching: .any)["loop-template-status"].firstMatch
        XCTAssertTrue(template.waitForExistence(timeout: 5), "the Status check template is not in the loops panel")
        template.click()
        app.buttons["Save and switch on"].firstMatch.click()
        XCTAssertTrue(waitFor {
            guard let loops = self.workspaceJSON()?["loops"] as? [[String: Any]] else { return false }
            return loops.count == 1 && loops[0]["enabled"] as? Bool == true && loops[0]["name"] as? String == "Status check"
        }, "workspace file does not hold exactly one enabled loop named Status check")
        // Cancel used to crash the app (a Binding into the panel's optional draft): open, cancel, still alive.
        template.click()
        app.buttons["Cancel"].firstMatch.click()
        XCTAssertTrue(template.waitForExistence(timeout: 5), "the loops list did not come back after Cancel")
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertEqual((workspaceJSON()?["loops"] as? [[String: Any]])?.count, 1, "Cancel changed the saved loops")
    }

    /// Arrange in Grid moves cards without a drag; every team frame must still hold its members,
    /// before and after Undo.
    @MainActor
    func testArrangeInGridKeepsTeamFramesAroundTheirMembers() throws {
        let app = launch()
        let teamButton = app.descendants(matching: .any)["rail-team"].firstMatch
        XCTAssertTrue(teamButton.waitForExistence(timeout: 15), "the project did not open")
        teamButton.click()
        app.descendants(matching: .any)["composer-all-terminal"].firstMatch.click()
        app.descendants(matching: .any)["composer-launch"].firstMatch.click()
        XCTAssertTrue(waitFor { app.descendants(matching: .any).matching(identifier: "console-card").count == 4 })
        app.menuBars.menuBarItems["Board"].click()
        app.menuBars.menuItems["Arrange in Grid"].click()
        XCTAssertTrue(waitFor { self.teamFramesHoldTheirMembers() }, "after Arrange a team frame does not hold its members")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(waitFor { self.teamFramesHoldTheirMembers() }, "after Undo a team frame does not hold its members")
    }

    /// Every team in the workspace file has members, and its frame contains each member's frame.
    func teamFramesHoldTheirMembers() -> Bool {
        func rect(_ value: Any?) -> CGRect? {
            guard let f = value as? [String: Any], let x = f["x"] as? Double, let y = f["y"] as? Double,
                  let w = f["w"] as? Double, let h = f["h"] as? Double else { return nil }
            return CGRect(x: x, y: y, width: w, height: h)
        }
        guard let json = workspaceJSON(), let teams = json["teams"] as? [[String: Any]], !teams.isEmpty,
              let consoles = json["consoles"] as? [[String: Any]] else { return false }
        return teams.allSatisfy { team in
            guard let frame = rect(team["frame"]) else { return false }
            let members = consoles.filter { $0["teamId"] as? String == team["id"] as? String }
            return !members.isEmpty && members.allSatisfy { rect($0["frame"]).map(frame.contains) ?? false }
        }
    }
}
