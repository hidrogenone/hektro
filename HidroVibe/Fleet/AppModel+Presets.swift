// HidroVibe/Fleet/AppModel+Presets.swift
import AppKit
import HidroVibeKit

extension AppModel {
    var presetStore: PresetStore { PresetStore(root: store.root) }
    var presets: [PresetRecord] { presetStore.load() }

    enum PresetDeployOutcome: Equatable { case deployed, notFound }

    /// Teams one after another (each at the next free spot), then the orchestrators linked to them.
    func deployPreset(_ preset: PresetRecord) {
        var teamIds: [UUID?] = []
        for team in preset.teams {
            let request = TeamRequest(name: team.name, role: team.role, seats: team.seats)
            guard !team.seats.isEmpty, let teamId = spawnTeam(request) else { teamIds.append(nil); continue }
            teamIds.append(teamId)
        }
        for orchestrator in preset.orchestrators {
            guard let id = addOrchestrator(), let location = orchestratorLocation(id) else { continue }
            workspaces[location.workspace].orchestrators[location.position].name = orchestrator.name
            saver.schedule(workspaces[location.workspace])
            for index in orchestrator.teamIndexes where teamIds.indices.contains(index) {
                if let teamId = teamIds[index] { toggleLink(id, console: nil, team: teamId) }
            }
        }
        if let workspace = activeWorkspace {
            let rects = workspace.teams.map(\.frame.cgRect) + workspace.orchestrators.map(\.frame.cgRect)
            board.scrollView.fitAll(boardRects: rects)
        }
        fleet.revision += 1
    }

    @discardableResult
    func deployPreset(named name: String) -> PresetDeployOutcome {
        guard let preset = presets.first(where: { TextFold.key($0.name) == TextFold.key(name) }) else { return .notFound }
        deployPreset(preset)
        return .deployed
    }

    func saveBoardAsPreset() {
        guard let workspace = activeWorkspace, !workspace.teams.isEmpty else {
            notice = "A preset saves teams and orchestrators — this board has no team yet."
            return
        }
        let alert = NSAlert()
        alert.messageText = "Save this board as a preset"
        alert.informativeText = "Teams, their seats and orchestrator links are saved. Conversations are not."
        let field = NSTextField(string: workspace.name)
        field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do { try presetStore.save(PresetLibrary.capture(name: name, workspace: workspace)) }
        catch { notice = "Couldn't save the preset: \(error.localizedDescription)" }
        fleet.revision += 1
    }
}
