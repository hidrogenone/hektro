import AppKit
import HidroVibeKit
import Observation

/// The Notes panel (Board ▸ Notes, ⌘4): one note for every project and workspace, kept by `NotesStore` in
/// `<data folder>/notes/notes.txt`. The note is saved shortly after every edit (off the main thread), when the
/// panel closes and when the app quits; nothing in Hektro deletes it.
@Observable
@MainActor
final class NotesModel {
    /// Whether the panel is open, remembered across launches.
    static let openKey = "notesPanelOpen"

    private(set) var isOpen = false
    /// The pointer is at the window's right edge while the panel is closed: the edge tab shows (NotesPanelRow).
    var edgeHovered = false
    /// Why the note is read-only: its file exists but could not be read. nil once it loaded.
    private(set) var loadError: String?
    /// The last save failed; the text stays in the editor and the next edit, close or quit tries again.
    private(set) var saveError: String?
    /// notes.txt changed outside Hektro and a version went to history: which one, and where. It stays until the user
    /// dismisses it (× on the line) or closes the panel it was shown in; opening the panel never clears it.
    private(set) var notice: String?

    @ObservationIgnored let store: NotesStore
    @ObservationIgnored private let autosave: NotesAutosave
    @ObservationIgnored private var defaults: UserDefaults?
    @ObservationIgnored private var loaded = false
    /// The board the keyboard goes back to when the panel closes and the view it came from is gone.
    @ObservationIgnored weak var board: BoardController? {
        didSet { editor.board = board }
    }
    /// The editor lives as long as the app: closing the panel keeps its text, selection and undo history.
    @ObservationIgnored let editor = NotesEditorController()

    init(root: URL, autosaveDelay: Duration = .milliseconds(500)) {
        store = NotesStore(root: root)
        autosave = NotesAutosave(store: store, delay: autosaveDelay)
        autosave.onResult = { [weak self] result in self?.saveFinished(result) }
        editor.onEdit = { [weak self] text in self?.autosave.edited(text) }
    }

    /// Reads the remembered open state; call once the preferences store is ready (the window's onAppear:
    /// an isolated HV_DATA_DIR run wipes its suite when ThemeStore starts).
    func restore(defaults: UserDefaults) {
        self.defaults = defaults
        if defaults.bool(forKey: Self.openKey) {
            loadIfNeeded()
            isOpen = true
        }
    }

    func toggle() {
        if isOpen { close() } else { open() }
    }

    func open() {
        guard !isOpen else { return }
        if loaded { refreshFromDisk() } else { loadIfNeeded() }
        editor.focusWhenShown = true
        edgeHovered = false // the sensor leaves with the tab; it must not come back shown on the next close
        isOpen = true
        defaults?.set(true, forKey: Self.openKey)
    }

    func close() {
        guard isOpen else { return }
        // A save that fails keeps the panel open with its error: closing would hide text that is not on disk.
        guard flush() == nil else { return }
        // Before SwiftUI takes the editor out of the window: a responder change inside its update pass can be undone.
        editor.giveFocusBack()
        isOpen = false
        notice = nil // it was on screen while the panel was open
        defaults?.set(false, forKey: Self.openKey)
    }

    /// The × on the history line.
    func dismissNotice() { notice = nil }

    /// Saves pending text now (panel closing, app quitting). The error when the text is still not on disk.
    @discardableResult
    func flush() -> Error? { autosave.flush() }

    /// The quit check (applicationShouldTerminate): everything saved quits; a failed save asks first, and the
    /// answer decides (`askToQuitAnyway` returns true for Quit Anyway).
    func quitDecision(askToQuitAnyway: (Error) -> Bool) -> NSApplication.TerminateReply {
        guard let error = flush() else { return .terminateNow }
        return askToQuitAnyway(error) ? .terminateNow : .terminateCancel
    }

    /// notes.txt may have changed outside Hektro (an agent in a console, another editor). Runs when the panel opens
    /// and when the app becomes active. Nothing waiting to be saved: the editor takes the file's text, cursor kept.
    /// Edits waiting: they are saved, the outside version is kept in history first, and the panel names that file.
    func refreshFromDisk() {
        guard loaded else {
            loadIfNeeded() // fixed outside since it failed to load: it loads now
            return
        }
        do {
            switch try autosave.refreshFromDisk() {
            case .unchanged, .savedOver:
                break // savedOver: saveFinished already named the history file
            case .reloaded(let text, let keptAt):
                editor.reload(text)
                if let keptAt { notice = Self.replacedNotice(keptAt) }
            case .unreadable(let message, let keptAt):
                loaded = false
                loadError = message
                editor.setText("", editable: false)
                if let keptAt { notice = Self.replacedNotice(keptAt) }
            }
        } catch {
            saveError = error.localizedDescription
        }
    }

    /// Reads the note once it loads. A file that cannot be read keeps the editor read-only and is read again at the
    /// next open or activation, so fixing the file brings it back.
    func loadIfNeeded() {
        guard !loaded else { return }
        switch autosave.load() {
        case .loaded(let text):
            loaded = true
            loadError = nil
            editor.setText(text, editable: true)
        case .unreadable(let message):
            loadError = message
            editor.setText("", editable: false)
        }
    }

    private func saveFinished(_ result: Result<NotesStore.SaveOutcome, Error>) {
        switch result {
        case .success(let outcome):
            saveError = nil
            if let kept = outcome.outsideVersionKeptAt {
                notice = "notes.txt was changed outside Hektro. That version is kept in "
                    + "\(NotesStore.historyFolderName)/\(kept.lastPathComponent); the text here replaced it."
            }
        case .failure(let error):
            saveError = error.localizedDescription
        }
    }

    private static func replacedNotice(_ kept: URL) -> String {
        "notes.txt was changed outside Hektro. The panel shows the new text; the version before it is kept in "
            + "\(NotesStore.historyFolderName)/\(kept.lastPathComponent)."
    }
}
