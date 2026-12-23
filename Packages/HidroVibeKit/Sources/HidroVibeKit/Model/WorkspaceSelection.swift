import Foundation

/// Which workspace tab a project opens on.
public enum WorkspaceSelection {
    /// The remembered tab when it still exists, else the first one. nil only for no workspaces.
    public static func initial(_ workspaces: [Workspace], remembered: UUID?) -> UUID? {
        if let remembered, workspaces.contains(where: { $0.id == remembered }) { return remembered }
        return workspaces.first?.id
    }

    /// The workspace a duplicated console joins: its source card's, whichever tab is active. nil when
    /// that workspace no longer exists (the copy is not made).
    public static func forDuplicate(sourceWorkspace: UUID, active: UUID?, workspaces: [Workspace]) -> UUID? {
        workspaces.contains { $0.id == sourceWorkspace } ? sourceWorkspace : nil
    }
}
