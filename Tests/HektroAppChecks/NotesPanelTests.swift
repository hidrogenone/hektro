import AppKit
import Foundation
import HidroVibeKit
import SwiftUI
import Testing
@testable import HektroAppCore

@MainActor
struct NotesPanelTests {
    private static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    private static func source(_ path: String) throws -> String {
        try String(contentsOf: repo.appendingPathComponent(path), encoding: .utf8)
    }

    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hektro-notes-panel-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func suite() -> UserDefaults {
        let name = "hektro-notes-panel-\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// Types into the real editor the way a key press does (insertText runs the delegate, the undo history and all).
    private func type(_ text: String, into notes: NotesModel) {
        let view = notes.editor.textView
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
        view.insertText(text, replacementRange: view.selectedRange())
    }

    @Test func theBoardMenuTogglesNotesWithCommand4() throws {
        let app = try Self.source("HidroVibe/App/HidroVibeApp.swift")
        let board = try #require(app.range(of: #"CommandMenu("Board")"#))
        let menu = app[board.lowerBound...]
        #expect(menu.contains(#"Button("Notes") { notes.toggle() }.keyboardShortcut("4")"#))
        #expect(app.components(separatedBy: #".keyboardShortcut("4")"#).count == 2, "⌘4 is taken twice")
        // Off whenever the panel cannot show: welcome flow, practice board, launcher.
        #expect(menu.contains(".disabled(onboarding.screen != nil || onboarding.practice != nil || model.projectPath == nil)"))
    }

    /// The panel lives in the board branch, between the top bar and the bottom row with the usage and zoom pills.
    @Test func thePanelSitsBetweenTheTopBarAndThePills() throws {
        let root = try Self.source("HidroVibe/Chrome/RootView.swift")
        let top = try #require(root.range(of: "TopBarView(model: model)"))
        let panel = try #require(root.range(of: "NotesPanelRow(notes: notes)"))
        let pills = try #require(root.range(of: "UsagePillView(model: model)"))
        #expect(top.lowerBound < panel.lowerBound && panel.lowerBound < pills.lowerBound)
        let board = try #require(root.range(of: "} else {\n                    BoardRepresentable"))
        #expect(board.lowerBound < panel.lowerBound, "the panel shows only with a project board")
    }

    /// The real row over an AppKit view, laid out the way RootView lays it over the board (a representable under
    /// the chrome in one ZStack): only the panel takes clicks; the rest of the row, and all of it when the panel is
    /// closed, hands them to the view behind.
    /// Closed, the pointer at the right edge brings out a tab; only the tab takes clicks, and a click on it opens Notes.
    @Test func theRightEdgeShowsATabThatOpensNotes() throws {
        _ = NSApplication.shared
        let notes = NotesModel(root: try folder(), autosaveDelay: .seconds(60))
        notes.restore(defaults: suite())
        let behind = NSView()
        let host = NSHostingView(rootView: ZStack { BehindView(view: behind); NotesPanelRow(notes: notes) })
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 500)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        func hit(_ x: CGFloat, _ y: CGFloat) -> NSView? {
            host.layoutSubtreeIfNeeded()
            return host.hitTest(NSPoint(x: x, y: y))
        }
        #expect(hit(890, 250) === behind, "no pointer at the edge: the edge takes no clicks")
        notes.edgeHovered = true
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        #expect(hit(885, 250) !== behind, "the tab takes the click")
        #expect(hit(885, 60) === behind, "above the tab the edge still belongs to the board")
        #expect(hit(840, 250) === behind)
        notes.open()
        #expect(notes.isOpen)
        #expect(!notes.edgeHovered)
    }

    @Test func theEdgeSensorNeverTakesAClick() {
        let sensor = EdgeHoverSensor.Sensor(frame: NSRect(x: 0, y: 0, width: 44, height: 400))
        #expect(sensor.hitTest(NSPoint(x: 10, y: 10)) == nil)
        sensor.updateTrackingAreas()
        sensor.updateTrackingAreas()
        #expect(sensor.trackingAreas.count == 1)
    }

    @Test func clicksOutsideThePanelReachTheBoard() throws {
        _ = NSApplication.shared
        let notes = NotesModel(root: try folder(), autosaveDelay: .seconds(60))
        notes.restore(defaults: suite())
        let behind = NSView()
        let host = NSHostingView(rootView: ZStack { BehindView(view: behind); NotesPanelRow(notes: notes) })
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 500)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        func hit(_ x: CGFloat, _ y: CGFloat) -> NSView? {
            host.layoutSubtreeIfNeeded()
            return host.hitTest(NSPoint(x: x, y: y))
        }
        #expect(hit(450, 250) === behind, "closed: the row is empty")
        #expect(hit(800, 250) === behind)
        notes.open()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        #expect(hit(300, 250) === behind, "left of the panel: the board")
        let inPanel = try #require(hit(900 - 14 - 160, 250))
        #expect(inPanel !== behind, "the panel takes its own clicks")
        #expect(hit(900 - 6, 250) === behind, "the 14 pt gutter right of the panel")
    }

    private struct BehindView: NSViewRepresentable {
        let view: NSView
        func makeNSView(context: Context) -> NSView { view }
        func updateNSView(_ nsView: NSView, context: Context) {}
    }

    /// The real delegate: a note that cannot be saved asks first, and Cancel keeps the app; Quit Anyway goes on to the
    /// consoles' teardown (no board here, so it quits); a saved note never asks. The NSAlert is swapped for a closure.
    @Test func quittingAsksOnlyWhenTheNoteCannotBeSaved() throws {
        _ = NSApplication.shared
        let root = try folder()
        let notes = NotesModel(root: root, autosaveDelay: .seconds(60))
        notes.restore(defaults: suite())
        let delegate = AppDelegate()
        delegate.notes = notes
        var asked: [String] = []
        delegate.askToQuitAnyway = { asked.append($0.localizedDescription); return false }
        notes.open()
        type("saved", into: notes)
        #expect(delegate.applicationShouldTerminate(NSApp) == .terminateNow)
        #expect(asked.isEmpty, "asked with everything saved")

        let dir = root.appendingPathComponent("notes")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }
        type(" and not saved", into: notes)
        #expect(delegate.applicationShouldTerminate(NSApp) == .terminateCancel)
        #expect(asked.count == 1 && asked[0].contains("Couldn't save notes"))
        delegate.askToQuitAnyway = { _ in true }
        #expect(delegate.applicationShouldTerminate(NSApp) == .terminateNow, "Quit Anyway")

        // Still read from the source (an AppModel teardown has nothing a check can observe): the note is asked about
        // before the consoles stop, so a Cancel leaves them running; the alert's words; the last flush.
        let source = try Self.source("HidroVibe/App/AppDelegate.swift")
        let ask = try #require(source.range(of: "notes.quitDecision(askToQuitAnyway: askToQuitAnyway) == .terminateCancel"))
        let consoles = try #require(source.range(of: "model?.prepareToQuit("))
        #expect(ask.lowerBound < consoles.lowerBound)
        #expect(source.contains(#"AppModel.confirmDestructive("Notes could not be saved","#))
        #expect(source.contains(#"ok: "Quit Anyway")"#), "Cancel is confirmDestructive's default button")
        #expect(source.contains("func applicationWillTerminate(_ notification: Notification) {\n        notes?.flush()"))
        #expect(try Self.source("HidroVibe/App/HidroVibeApp.swift").contains("delegate.notes = notes"))
    }

    /// The disk is full (here: a read-only notes folder): closing keeps the panel open with the error, and quitting
    /// asks; Cancel keeps the app. Once the disk takes it, both go through.
    @Test func aFailedSaveKeepsThePanelOpenAndAsksBeforeQuitting() throws {
        let root = try folder()
        let notes = NotesModel(root: root, autosaveDelay: .seconds(60))
        notes.restore(defaults: suite())
        notes.open()
        type("saved", into: notes)
        notes.toggle()
        #expect(!notes.isOpen)
        let dir = root.appendingPathComponent("notes")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }

        notes.open()
        type(" and not saved", into: notes)
        notes.toggle()
        #expect(notes.isOpen, "closed with text that is not on disk")
        #expect(notes.saveError?.contains("Couldn't save notes") == true)

        var asked: [String] = []
        #expect(notes.quitDecision(askToQuitAnyway: { asked.append($0.localizedDescription); return false }) == .terminateCancel)
        #expect(asked.count == 1)
        #expect(notes.quitDecision(askToQuitAnyway: { _ in true }) == .terminateNow, "Quit Anyway")

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        #expect(notes.quitDecision(askToQuitAnyway: { _ in Issue.record("asked with everything saved"); return false }) == .terminateNow)
        #expect(try String(contentsOf: dir.appendingPathComponent("notes.txt"), encoding: .utf8) == "saved and not saved")
        notes.toggle()
        #expect(!notes.isOpen)
        #expect(notes.saveError == nil)
    }

    /// An agent appends to notes.txt while Hektro runs: reopening the panel shows it, with nothing kept in history.
    @Test func anOutsideEditShowsWhenThePanelOpens() throws {
        let root = try folder()
        let notes = NotesModel(root: root, autosaveDelay: .seconds(60))
        notes.restore(defaults: suite())
        notes.open()
        type("A", into: notes)
        notes.toggle()
        let file = root.appendingPathComponent("notes/notes.txt")
        try Data("A\nB from an agent".utf8).write(to: file)
        notes.toggle()
        #expect(notes.editor.textView.string == "A\nB from an agent")
        #expect(notes.notice == nil)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("notes/history").path))
        type("\nC", into: notes)
        notes.toggle()
        #expect(try String(contentsOf: file, encoding: .utf8) == "A\nB from an agent\nC")
    }

    /// The outside change arrives while edits wait to be saved (the app comes back to the front): the edits are saved,
    /// the outside version goes to history, and the panel names that file.
    @Test func anOutsideEditWithPendingEditsNamesTheHistoryFile() throws {
        let root = try folder()
        let notes = NotesModel(root: root, autosaveDelay: .seconds(60))
        notes.restore(defaults: suite())
        notes.open()
        type("A", into: notes)
        notes.flush()
        let file = root.appendingPathComponent("notes/notes.txt")
        try Data("A\nB from an agent".utf8).write(to: file)
        type(" typed", into: notes)
        notes.refreshFromDisk() // what applicationDidBecomeActive runs
        #expect(try String(contentsOf: file, encoding: .utf8) == "A typed")
        let history = root.appendingPathComponent("notes/history")
        let names = try FileManager.default.contentsOfDirectory(atPath: history.path).filter { $0.hasPrefix("notes-") }
        #expect(names.count == 1)
        let name = try #require(names.first)
        #expect(try String(contentsOf: history.appendingPathComponent(name), encoding: .utf8) == "A\nB from an agent")
        #expect(notes.notice?.contains("history/\(name)") == true)
    }

    /// The real delegate's activation: notes.txt changed while Hektro was in the background shows at once.
    @Test func comingBackToTheAppRereadsTheNote() throws {
        let root = try folder()
        let notes = NotesModel(root: root, autosaveDelay: .seconds(60))
        notes.restore(defaults: suite())
        let delegate = AppDelegate()
        delegate.notes = notes
        notes.open()
        type("A", into: notes)
        notes.flush()
        try Data("A\nB from an agent".utf8).write(to: root.appendingPathComponent("notes/notes.txt"))
        delegate.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
        #expect(notes.editor.textView.string == "A\nB from an agent")
    }

    /// The history line stays until the user dismisses it or closes the panel it was shown in. Here it arrives while
    /// the panel is closed (an agent rewrote notes.txt, the app came back to the front): opening shows it.
    @Test func theHistoryLineStaysUntilDismissedOrSeenAndClosed() throws {
        let root = try folder()
        let notes = NotesModel(root: root, autosaveDelay: .seconds(60))
        notes.restore(defaults: suite())
        notes.open()
        type("a long line Hektro wrote", into: notes)
        notes.toggle()
        let file = root.appendingPathComponent("notes/notes.txt")
        try Data("short".utf8).write(to: file)
        notes.refreshFromDisk() // activation, panel closed
        let line = try #require(notes.notice)
        #expect(line.contains("history/notes-"))
        notes.toggle()
        #expect(notes.isOpen)
        #expect(notes.notice == line, "opening the panel cleared the line it was meant to show")
        notes.toggle()
        #expect(notes.notice == nil, "shown, then the panel closed")

        try Data("s".utf8).write(to: file) // removes text again: the panel opening finds it
        notes.toggle()
        #expect(notes.notice?.contains("history/notes-") == true)
        notes.dismissNotice()
        #expect(notes.notice == nil)
        #expect(notes.isOpen, "dismissing the line leaves the panel open")
    }

    /// A reload keeps the cursor where it was and is not an edit (nothing to undo, nothing saved).
    @Test func aReloadKeepsTheCursor() throws {
        let root = try folder()
        let notes = NotesModel(root: root, autosaveDelay: .seconds(60))
        notes.restore(defaults: suite())
        notes.open()
        type("first line", into: notes)
        notes.toggle()
        notes.editor.textView.setSelectedRange(NSRange(location: 5, length: 0))
        try Data("first line\nsecond line".utf8).write(to: root.appendingPathComponent("notes/notes.txt"))
        notes.refreshFromDisk()
        #expect(notes.editor.textView.string == "first line\nsecond line")
        #expect(notes.editor.textView.selectedRange() == NSRange(location: 5, length: 0))
        #expect(notes.editor.textView.undoManager?.canUndo == false)
    }

    /// Notes hold commands and paths: the editor keeps exactly what is typed.
    @Test func theEditorChangesNothingThatIsTyped() {
        let view = NotesModel(root: FileManager.default.temporaryDirectory).editor.textView
        #expect(!view.isAutomaticSpellingCorrectionEnabled)
        #expect(!view.isAutomaticTextCompletionEnabled)
        #expect(!view.isAutomaticQuoteSubstitutionEnabled)
        #expect(!view.isAutomaticDashSubstitutionEnabled)
        #expect(!view.isAutomaticTextReplacementEnabled)
        #expect(!view.isAutomaticLinkDetectionEnabled)
        #expect(!view.isAutomaticDataDetectionEnabled)
        #expect(!view.isRichText)
    }

    /// "Never deleted": the panel offers no clear or delete control. Its one button dismisses the history line.
    @Test func thePanelHasNoDeleteButton() throws {
        let panel = try Self.source("HidroVibe/Notes/NotesPanelView.swift")
        #expect(panel.components(separatedBy: "Button").count == 2, "one button")
        #expect(panel.contains("Button { notes.dismissNotice() }"))
    }

    @Test func openStateIsRemembered() throws {
        let defaults = suite()
        let notes = NotesModel(root: try folder())
        notes.restore(defaults: defaults)
        #expect(!notes.isOpen)
        notes.toggle()
        #expect(notes.isOpen)
        #expect(defaults.bool(forKey: NotesModel.openKey))

        let next = NotesModel(root: try folder())
        next.restore(defaults: defaults)
        #expect(next.isOpen, "a panel left open comes back open")
        next.toggle()
        #expect(!next.isOpen)
        #expect(!defaults.bool(forKey: NotesModel.openKey))
    }

    @Test func typedTextIsSavedWhenThePanelCloses() throws {
        let root = try folder()
        let notes = NotesModel(root: root, autosaveDelay: .seconds(60))
        notes.restore(defaults: suite())
        notes.open()
        #expect(notes.editor.textView.isEditable)
        type("first line\nsecond line", into: notes)
        let file = root.appendingPathComponent("notes/notes.txt")
        #expect(!FileManager.default.fileExists(atPath: file.path), "saved before the delay or the close")
        notes.toggle()
        #expect(try String(contentsOf: file, encoding: .utf8) == "first line\nsecond line")

        // The next launch reads it back, and undo in the editor is its own.
        let next = NotesModel(root: root)
        next.restore(defaults: suite())
        next.open()
        #expect(next.editor.textView.string == "first line\nsecond line")
        #expect(next.editor.textView.undoManager?.canUndo == false, "loading is not an edit")
        type("!", into: next)
        #expect(next.editor.textView.undoManager?.canUndo == true)
        #expect(next.editor.textView.undoManager === next.editor.textView.ownUndoManager)
    }

    /// Edit ▸ Undo sends undo: up the responder chain; the editor answers it from its own history, so ⌘Z works in the
    /// note and ⌘Z elsewhere (a terminal, which falls through to the window) never touches it.
    @Test func undoAndRedoReachTheNotesOwnHistory() throws {
        let notes = NotesModel(root: try folder(), autosaveDelay: .seconds(60))
        notes.restore(defaults: suite())
        notes.open()
        let view = notes.editor.textView
        let undo = NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        #expect(view.responds(to: Selector(("undo:"))) && view.responds(to: Selector(("redo:"))))
        #expect(!view.validateUserInterfaceItem(undo), "nothing to undo yet")
        type("keep me", into: notes)
        #expect(view.validateUserInterfaceItem(undo))
        view.perform(Selector(("undo:")), with: nil)
        #expect(view.string == "")
        #expect(view.validateUserInterfaceItem(redo))
        view.perform(Selector(("redo:")), with: nil)
        #expect(view.string == "keep me")
    }

    @Test func flushWritesWithoutClosing() throws {
        let root = try folder()
        let notes = NotesModel(root: root, autosaveDelay: .seconds(60))
        notes.restore(defaults: suite())
        notes.open()
        type("quit with the panel open", into: notes)
        notes.flush()
        #expect(try String(contentsOf: root.appendingPathComponent("notes/notes.txt"), encoding: .utf8) == "quit with the panel open")
        #expect(notes.isOpen)
    }

    @Test func anUnreadableNoteIsReadOnlyAndKept() throws {
        let root = try folder()
        let dir = root.appendingPathComponent("notes")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let bytes = Data([0x6E, 0xFF, 0xFE])
        try bytes.write(to: dir.appendingPathComponent("notes.txt"))
        let notes = NotesModel(root: root, autosaveDelay: .seconds(60))
        notes.restore(defaults: suite())
        notes.open()
        let error = try #require(notes.loadError)
        #expect(error.contains("will not write over it"))
        #expect(!notes.editor.textView.isEditable)
        notes.toggle()
        notes.flush()
        #expect(try Data(contentsOf: dir.appendingPathComponent("notes.txt")) == bytes)

        // Fixed outside Hektro: reopening reads it and the editor is writable again.
        try Data("fixed".utf8).write(to: dir.appendingPathComponent("notes.txt"))
        notes.toggle()
        #expect(notes.loadError == nil)
        #expect(notes.editor.textView.isEditable)
        #expect(notes.editor.textView.string == "fixed")
    }
}
