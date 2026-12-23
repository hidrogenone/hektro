import AppKit
import HidroVibeKit
import SwiftUI

struct TopBarView: View {
    let model: AppModel
    @Environment(UpdateController.self) private var updates: UpdateController?

    var body: some View {
        HStack(spacing: 8) {
            Button { model.closeProject() } label: { pill { Text("← Projects") } }
                .buttonStyle(.plain)
                .accessibilityIdentifier("top-back")
            Menu {
                ForEach(model.store.recentProjects(), id: \.path) { project in
                    Button((project.path as NSString).lastPathComponent) { model.openProject(project.path) }
                }
            } label: {
                Label((model.projectPath.map { ($0 as NSString).lastPathComponent }) ?? "", systemImage: "folder")
            }
            .menuStyle(.borderlessButton).fixedSize()
            ForEach(model.workspaces) { workspace in
                WorkspaceTab(model: model, workspace: workspace)
            }
            Button { model.newWorkspace() } label: { pill { Image(systemName: "plus") } }
                .buttonStyle(.plain)
            Button { model.closeActiveWorkspace() } label: { pill { Text("Close tab") } }
                .buttonStyle(.plain)
                .accessibilityIdentifier("top-close")
            Spacer()
            if let updates, let label = updates.pill.label {
                Button { updates.pillClicked() } label: {
                    Text(label)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Theme.brandColor, in: Capsule())
                        .foregroundStyle(Theme.onAccentColor)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("A new Hektro is downloaded and ready")
                .accessibilityIdentifier("update-pill")
            }
            Button { model.setLiveOpen(!model.fleet.liveOpen) } label: {
                pill {
                    HStack(spacing: 6) {
                        Circle().fill(Color(nsColor: Theme.live)).frame(width: 7, height: 7)
                        Text("\(model.liveCount) live")
                    }
                }
            }
            .buttonStyle(.plain)
            .help("See the running consoles and zoom on one")
            .accessibilityIdentifier("live-pill")
            .popover(isPresented: Binding(get: { model.fleet.liveOpen }, set: { model.setLiveOpen($0) }), arrowEdge: .bottom) {
                LivePanelView(model: model)
            }
            SettingsLink { Image(systemName: "gearshape") }.buttonStyle(.plain)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(Theme.textColor)
        .padding(.horizontal, 14).padding(.top, 30).padding(.bottom, 8)
    }

    private func pill<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Theme.cardColor, in: Capsule())
            .overlay(Capsule().stroke(Theme.hairlineColor, lineWidth: 1))
            .contentShape(Capsule())
    }
}

/// One workspace tab: name, purple console-count badge, × on hover. Double-click it, or
/// right-click ▸ Rename…, and the name becomes a field (TabNameField).
/// Two sibling buttons rather than a tap gesture with a button inside it: buttons take the first
/// click on an inactive window and are pressable through accessibility (VoiceOver, UI tests).
struct WorkspaceTab: View {
    let model: AppModel
    let workspace: Workspace
    @State private var hovered = false
    @State private var renaming = false

    var body: some View {
        let active = workspace.id == model.activeWorkspaceId
        let count = workspace.consoles.count // observed (part of model.workspaces), unlike the slots
        HStack(spacing: 0) {
            if renaming {
                TabNameField(initial: workspace.name, onCommit: commitRename, onCancel: { renaming = false })
                    .frame(width: 140, height: 16)
                    .padding(.horizontal, 12).padding(.vertical, 6)
            } else {
                Button { model.switchWorkspace(workspace.id) } label: {
                    HStack(spacing: 6) {
                        Text(workspace.name).lineLimit(1).truncationMode(.tail).frame(maxWidth: 200)
                        if count > 0 {
                            Text("\(count)").font(.system(size: 10, weight: .bold)).padding(.horizontal, 5)
                                .background(Theme.brandColor, in: Capsule()).foregroundStyle(Theme.onBrandColor)
                        }
                    }
                    .padding(.leading, 12).padding(.trailing, hovered ? 6 : 12).padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .simultaneousGesture(TapGesture(count: 2).onEnded { beginRename() })
                .help("Double-click to rename")
                .accessibilityIdentifier("workspace-tab-\(workspace.name)")
                if hovered {
                    Button { model.closeWorkspace(workspace.id) } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                            .padding(.trailing, 12).padding(.vertical, 6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("workspace-close-\(workspace.name)")
                }
            }
        }
        .foregroundStyle(active ? Theme.accentColor : Theme.textColor)
        .background(active ? Theme.accentColor.opacity(0.15) : Theme.cardColor, in: Capsule())
        .overlay(Capsule().stroke(active ? Theme.accentColor : Theme.hairlineColor, lineWidth: 1))
        .contentShape(Capsule())
        .onHover { hovered = $0 }
        .contextMenu {
            Button("Rename…") { beginRename() }
            Button("Close") { model.closeWorkspace(workspace.id) }
        }
    }

    private func beginRename() { renaming = true }

    private func commitRename(_ name: String) {
        renaming = false
        model.renameWorkspace(workspace.id, to: name)
    }
}

/// The tab's name while renaming. AppKit, not a SwiftUI TextField: SwiftUI focus does not reliably
/// move off the board canvas (an AppKit first responder), so the field takes the keyboard itself once
/// it is in the window. Return or leaving the field commits, Esc cancels; only the first of them counts.
private struct TabNameField: NSViewRepresentable {
    let initial: String
    let onCommit: (String) -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> Field {
        let field = Field(string: initial)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 12, weight: .medium)
        field.textColor = Theme.text
        field.delegate = context.coordinator
        field.onFocusRefused = { [weak coordinator = context.coordinator] in coordinator?.cancel() }
        field.setAccessibilityIdentifier("workspace-rename-field")
        return field
    }

    func updateNSView(_ field: Field, context: Context) { context.coordinator.parent = self }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Field: NSTextField {
        var onFocusRefused: (() -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // After SwiftUI's update pass: a first-responder change inside it can be undone by it.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                // A responder that will not resign (a terminal mid-IME) would leave a dead field
                // that neither Return nor Esc can reach: give the tab its name back instead.
                guard window.makeFirstResponder(self) else { self.onFocusRefused?(); return }
                self.currentEditor()?.selectAll(nil)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: TabNameField
        private var finished = false

        init(_ parent: TabNameField) { self.parent = parent }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
            cancel()
            return true
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            finish { parent.onCommit(field.stringValue) }
        }

        func cancel() { finish { parent.onCancel() } }

        private func finish(_ action: () -> Void) {
            guard !finished else { return }
            finished = true
            action()
        }
    }
}
