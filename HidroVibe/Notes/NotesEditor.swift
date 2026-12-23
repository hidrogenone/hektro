import AppKit
import SwiftUI

/// The note's editor: an AppKit text view, not a SwiftUI one. SwiftUI focus does not reliably move off the board
/// canvas (an AppKit first responder), so the view takes the keyboard itself when the panel opens (same lesson as
/// the tab rename field). Plain text, its own undo history (⌘Z never reaches into another field's edits).
@MainActor
final class NotesEditorController: NSObject, NSTextViewDelegate {
    let scrollView = NSScrollView()
    let textView: NotesTextView
    var onEdit: ((String) -> Void)?
    /// Set by `NotesModel.open()`: the next time the editor lands in a window it takes the keyboard.
    var focusWhenShown = false
    weak var board: BoardController?
    /// Where the keyboard was before the editor took it; it goes back there when the panel closes.
    fileprivate weak var cameFrom: NSResponder?

    override init() {
        textView = NotesTextView(frame: NSRect(x: 0, y: 0, width: 296, height: 400))
        super.init()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        textView.controller = self
        textView.delegate = self
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: 13)
        textView.textContainerInset = NSSize(width: 0, height: 4)
        // Notes hold commands and paths: what is typed is what is kept. No spelling correction, completion, curly
        // quotes, en dashes, text replacements, links or data detectors.
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 296, height: CGFloat.greatestFiniteMagnitude)
        textView.setAccessibilityIdentifier("notes-editor")
        textView.setAccessibilityLabel("Notes")
        scrollView.documentView = textView
    }

    /// The loaded note. Not an edit: nothing is saved and there is nothing to undo.
    func setText(_ text: String, editable: Bool) {
        textView.string = text
        textView.isEditable = editable
        textView.ownUndoManager.removeAllActions()
    }

    /// The file changed outside Hektro and nothing was waiting to be saved: its text replaces the editor's, the cursor
    /// stays where it was (clamped to the new length). Not an edit: nothing is saved, and the old undo steps go.
    func reload(_ text: String) {
        let selection = textView.selectedRange()
        textView.string = text
        let length = (text as NSString).length
        let location = min(selection.location, length)
        textView.setSelectedRange(NSRange(location: location, length: min(selection.length, length - location)))
        textView.ownUndoManager.removeAllActions()
    }

    func applyTheme(text: NSColor) {
        textView.textColor = text
        textView.insertionPointColor = text
        textView.typingAttributes[.foregroundColor] = text
    }

    func textDidChange(_ notification: Notification) { onEdit?(textView.string) }

    /// Takes the keyboard after SwiftUI's update pass (a responder change inside it can be undone by it).
    fileprivate func didMoveToWindow() {
        guard focusWhenShown, textView.window != nil else { return }
        focusWhenShown = false
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.textView.window else { return }
            let previous = window.firstResponder
            if previous !== self.textView, window.makeFirstResponder(self.textView) { self.cameFrom = previous }
            self.board?.updateFocusIcons()
        }
    }

    /// A click into the editor: remember where the keyboard was.
    fileprivate func willTakeFocusByClick() {
        guard let window = textView.window, window.firstResponder !== textView else { return }
        cameFrom = window.firstResponder
    }

    /// The panel is closing: if the editor has the keyboard, hand it back to where it came from, or to the board.
    func giveFocusBack() {
        guard let window = textView.window, window.firstResponder === textView else { return }
        if let view = cameFrom as? NSView, view !== textView, view.window === window, window.makeFirstResponder(view) {
            // back where it was (a terminal, the canvas, a field)
        } else if let board {
            board.unfocusAll()
        } else {
            _ = window.makeFirstResponder(nil)
        }
        cameFrom = nil
        board?.updateFocusIcons()
    }
}

final class NotesTextView: NSTextView {
    fileprivate weak var controller: NotesEditorController?
    /// The note's own history. On the window's shared one, ⌘Z in a terminal (Edit ▸ Undo goes up the responder chain
    /// to the window) would silently undo note edits while the panel is closed.
    let ownUndoManager = UndoManager()

    override var undoManager: UndoManager? { ownUndoManager }

    // Edit ▸ Undo / Redo send undo: / redo: to the first responder; NSTextView leaves them to the window, whose
    // manager is not this one. Answering them here is what makes ⌘Z and ⌘⇧Z reach the note's history.
    @objc func undo(_ sender: Any?) { ownUndoManager.undo() }
    @objc func redo(_ sender: Any?) { ownUndoManager.redo() }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)):
            (item as? NSMenuItem)?.title = ownUndoManager.undoMenuItemTitle
            return ownUndoManager.canUndo
        case #selector(redo(_:)):
            (item as? NSMenuItem)?.title = ownUndoManager.redoMenuItemTitle
            return ownUndoManager.canRedo
        default:
            return super.validateUserInterfaceItem(item)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        controller?.didMoveToWindow()
    }

    override func mouseDown(with event: NSEvent) {
        controller?.willTakeFocusByClick()
        super.mouseDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        // A click from a focused terminal: its card shows it no longer has the keyboard.
        if became { DispatchQueue.main.async { [weak self] in self?.controller?.board?.updateFocusIcons() } }
        return became
    }
}

/// The persistent editor, placed in the panel. The same scroll view comes back every time the panel opens.
struct NotesEditorView: NSViewRepresentable {
    let controller: NotesEditorController
    /// Passed in (read in the parent's body) so a theme change re-runs `updateNSView`.
    let textColor: NSColor

    func makeNSView(context: Context) -> NSScrollView {
        controller.applyTheme(text: textColor)
        return controller.scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        controller.applyTheme(text: textColor)
    }
}
