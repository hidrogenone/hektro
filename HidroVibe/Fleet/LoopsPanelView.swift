// HidroVibe/Fleet/LoopsPanelView.swift
import HidroVibeKit
import SwiftUI

/// "Loops": list, templates and editor.
struct LoopsPanelView: View {
    let model: AppModel
    @State private var editing: LoopRecord?

    var body: some View {
        let _ = model.fleet.revision
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Loops").font(.title3.weight(.semibold))
                    Text("Instructions that repeat on their own — and stop when the job is done.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if editing == nil { Button("New loop") { editing = LoopTemplates.all[0].draft(now: Date()).blank() } }
                Button("Close") { model.fleet.loopsOpen = false }.keyboardShortcut(.cancelAction)
            }
            // The editor gets a copy, never a Binding into `editing`: a force-unwrapped
            // `Binding($editing)` crashed on Save and Cancel, because
            // SwiftUI could update the editor once more after `editing` became nil.
            if let draft = editing {
                LoopEditorView(model: model, initial: draft, onSave: { save($0) }, onCancel: { editing = nil })
                    .id(draft.id)
            } else if model.loopsOfActiveWorkspace.isEmpty {
                Text("No loops yet. Start from one of these:").font(.callout)
                templates
            } else {
                ScrollView { VStack(spacing: 8) { ForEach(model.loopsOfActiveWorkspace) { row($0) } } }
                Divider()
                Text("Templates").font(.caption).foregroundStyle(.secondary)
                templates
            }
        }
        .padding(20)
        .frame(width: 820, height: 600)
    }

    /// Saves the edited loop (the engine merges it with its own run state) and, for a loop that
    /// was off, switches it on: the button said "Save and switch on".
    private func save(_ record: LoopRecord) {
        model.saveLoop(record)
        if !record.enabled { model.setLoopEnabled(record.id, true) }
        editing = nil
    }

    private var templates: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(LoopTemplates.all) { template in
                Button { editing = template.draft(now: Date()) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(template.title).font(.system(size: 12, weight: .semibold))
                        Text(template.blurb).font(.system(size: 10.5)).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, minHeight: 60, alignment: .topLeading).padding(10)
                    .background(Theme.cardColor, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("loop-template-\(template.id)")
            }
        }
    }

    private func row(_ loop: LoopRecord) -> some View {
        let workspace = model.activeWorkspace
        let names = Dictionary(uniqueKeysWithValues: (workspace?.consoles ?? []).map { ($0.id, $0.name) })
        return HStack(alignment: .top, spacing: 10) {
            Circle().fill(loop.enabled ? Theme.accentColor : Theme.hairlineColor).frame(width: 8, height: 8).padding(.top, 5)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(loop.name).font(.system(size: 13, weight: .semibold))
                    Text("\(loop.runs) run\(loop.runs == 1 ? "" : "s")").font(.system(size: 10)).padding(.horizontal, 6)
                        .background(Theme.hairlineColor, in: Capsule())
                }
                Text(LoopEngine.describe(loop, teams: workspace?.teams ?? [], consoleNames: names)).font(.system(size: 11)).foregroundStyle(.secondary)
                Text(loop.instruction).font(.system(size: 11)).lineLimit(1)
                if let result = loop.lastResult { Text(result).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary) }
            }
            Spacer()
            Button { model.runLoopNow(loop.id) } label: { Image(systemName: "play.fill") }.help("Run now")
            Toggle("", isOn: Binding(get: { loop.enabled }, set: { model.setLoopEnabled(loop.id, $0) })).toggleStyle(.switch).labelsHidden()
            Menu {
                Button("Edit…") { editing = loop }
                Button("Delete", role: .destructive) { model.deleteLoop(loop.id) }
            } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 24)
        }
        .padding(10)
        .background(Theme.cardColor, in: RoundedRectangle(cornerRadius: 12))
    }
}

private extension LoopRecord {
    /// "New loop" starts empty, not from a template's text.
    func blank() -> LoopRecord {
        var copy = self
        copy.name = ""
        copy.instruction = ""
        copy.trigger = .schedule(minutes: 15)
        return copy
    }
}

struct LoopEditorView: View {
    let model: AppModel
    let onSave: (LoopRecord) -> Void
    let onCancel: () -> Void
    /// The editor's own draft: the panel's state is only told the result.
    @State private var loop: LoopRecord

    init(model: AppModel, initial: LoopRecord, onSave: @escaping (LoopRecord) -> Void, onCancel: @escaping () -> Void) {
        self.model = model
        self.onSave = onSave
        self.onCancel = onCancel
        _loop = State(initialValue: initial)
    }

    @State private var kind = 0          // 0 schedule, 1 agent finished, 2 output
    @State private var minutes = 15
    @State private var outputText = ""
    @State private var isRegex = false
    @State private var targetKind = 0    // 0 all, 1 team, 2 consoles
    @State private var teamId: UUID?
    @State private var consoleIds: Set<UUID> = []
    @State private var useRuns = false
    @State private var runs = 10
    @State private var useMinutes = false
    @State private var limitMinutes = 120
    @State private var useGoal = false
    @State private var goalKind = 0
    @State private var goalCommand = ""
    @State private var goalQuestion = ""

    var body: some View {
        let workspace = model.activeWorkspace
        let agents = (workspace?.consoles ?? []).filter { $0.agent != .zsh }
        Form {
            TextField("Name (optional)", text: $loop.name)
            VStack(alignment: .leading) {
                Text("Instruction").font(.caption)
                TextEditor(text: $loop.instruction).frame(height: 70).font(.system(size: 12))
                Text("Hektro sends this text, unchanged, to every console you choose.").font(.caption2).foregroundStyle(.secondary)
            }
            Picker("When", selection: $kind) {
                Text("Every few minutes").tag(0)
                Text("When an agent finishes").tag(1)
                Text("When output mentions…").tag(2)
            }
            if kind == 0 {
                Stepper("Every \(minutes) min", value: $minutes, in: LoopRecord.minimumMinutes...240, step: 5)
            } else if kind == 2 {
                TextField("Text to look for", text: $outputText)
                Toggle("Regular expression", isOn: $isRegex)
            }
            Picker("Send to", selection: $targetKind) {
                Text("All consoles").tag(0)
                Text("A team").tag(1)
                Text("Chosen consoles").tag(2)
            }
            if targetKind == 1 {
                if teams.isEmpty {
                    Text("No teams on this board yet").font(.callout).foregroundStyle(.secondary)
                        .accessibilityIdentifier("loop-no-teams")
                } else {
                    Picker("Team", selection: $teamId) {
                        ForEach(teams) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .accessibilityIdentifier("loop-team")
                }
            } else if targetKind == 2 {
                ForEach(agents) { console in
                    Toggle(console.name, isOn: Binding(get: { consoleIds.contains(console.id) },
                                                       set: { if $0 { consoleIds.insert(console.id) } else { consoleIds.remove(console.id) } }))
                }
            }
            Section("Stop") {
                Toggle("Limit the number of runs", isOn: $useRuns)
                if useRuns { Stepper("\(runs) runs", value: $runs, in: 1...1000) }
                Toggle("Limit the total time", isOn: $useMinutes)
                if useMinutes { Stepper("\(limitMinutes) min", value: $limitMinutes, in: 5...1440, step: 5) }
                Toggle("When the goal is reached", isOn: $useGoal)
                if useGoal {
                    Picker("Goal", selection: $goalKind) {
                        Text("A command succeeds").tag(0)
                        Text("An agent confirms it").tag(1)
                    }
                    if goalKind == 0 {
                        TextField("Command, e.g. swift test", text: $goalCommand).font(.system(size: 12, design: .monospaced))
                    } else {
                        TextField("Question, e.g. Do all tests pass?", text: $goalQuestion)
                        Text("A throwaway \(AppSettings.brainAgent.displayName) session reads the project and answers. It never changes anything.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if !useRuns && !useMinutes && !useGoal {
                    Text("This loop has no limit. Turn it off when you are done.").font(.caption2).foregroundStyle(.secondary)
                }
            }
            Toggle("Keep running while this board's tab is not shown", isOn: $loop.keepRunningInOtherTabs)
            Text(summary(agentsCount: targetCount(agents))).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.accentColor)
            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                Button(loop.enabled ? "Save" : "Save and switch on") { save() }
                    .buttonStyle(.borderedProminent).disabled(!isValid)
                    .accessibilityIdentifier("loop-save")
            }
        }
        .onAppear(perform: load)
        // "A team" starts on the first team, never on a blank popup. A loop
        // loaded with a removed team keeps it blank: Save stays off until a team is picked.
        .onChange(of: targetKind) { _, kind in
            if kind == 1, teamId == nil { teamId = teams.first?.id }
        }
    }

    private var teams: [TeamRecord] { model.activeWorkspace?.teams ?? [] }

    /// The team must be one of this board's teams: a nil or removed team fails, whatever the popup shows.
    private var isValid: Bool {
        !loop.instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (kind != 2 || !outputText.isEmpty)
            && (targetKind != 1 || teams.contains { $0.id == teamId })
            && (targetKind != 2 || !consoleIds.isEmpty)
            && (!useGoal || (goalKind == 0 ? !goalCommand.trimmingCharacters(in: .whitespaces).isEmpty : !goalQuestion.isEmpty))
    }

    private func targetCount(_ agents: [ConsoleRecord]) -> Int {
        switch targetKind {
        case 1: agents.filter { $0.teamId == teamId }.count
        case 2: consoleIds.count
        default: agents.count
        }
    }

    private func summary(agentsCount: Int) -> String {
        LoopEngine.promptsPerHour(built(), targetCount: agentsCount)
    }

    private func built() -> LoopRecord {
        var copy = loop
        copy.trigger = switch kind {
        case 1: .agentFinished
        case 2: .outputContains(text: outputText, isRegex: isRegex)
        default: .schedule(minutes: minutes)
        }
        copy.target = switch targetKind {
        case 1: teamId.map { .team($0) } ?? .allConsoles
        case 2: .consoles(Array(consoleIds))
        default: .allConsoles
        }
        copy.stop = LoopStop(afterRuns: useRuns ? runs : nil, afterMinutes: useMinutes ? limitMinutes : nil,
                             goal: useGoal ? (goalKind == 0 ? .commandPasses(goalCommand) : .agentJudges(goalQuestion)) : nil)
        if copy.name.trimmingCharacters(in: .whitespaces).isEmpty {
            copy.name = String(copy.instruction.prefix(40)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return copy
    }

    /// `built()` keeps the draft's `enabled`, so the panel can tell "Save" from "Save and switch on".
    private func save() { onSave(built()) }

    private func load() {
        switch loop.trigger {
        case .schedule(let m): kind = 0; minutes = m
        case .agentFinished: kind = 1
        case .outputContains(let text, let regex): kind = 2; outputText = text; isRegex = regex
        }
        switch loop.target {
        case .allConsoles: targetKind = 0
        case .team(let id): targetKind = 1; teamId = id
        case .consoles(let ids): targetKind = 2; consoleIds = Set(ids)
        }
        useRuns = loop.stop.afterRuns != nil; runs = loop.stop.afterRuns ?? 10
        useMinutes = loop.stop.afterMinutes != nil; limitMinutes = loop.stop.afterMinutes ?? 120
        switch loop.stop.goal {
        case .commandPasses(let c)?: useGoal = true; goalKind = 0; goalCommand = c
        case .agentJudges(let q)?: useGoal = true; goalKind = 1; goalQuestion = q
        case nil: useGoal = false
        }
    }
}
