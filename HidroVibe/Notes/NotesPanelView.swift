import SwiftUI

/// The row between the top bar and the bottom pills: the panel on its right edge when open. Everything else in the
/// row is empty space with no hit area, so clicks, scrolls and drags there reach the board (NotesPanelTests).
struct NotesPanelRow: View {
    let notes: NotesModel

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            if notes.isOpen {
                NotesPanelView(notes: notes).padding(.top, 4).padding(.trailing, 14)
            } else {
                // Closed: the pointer at the window's right edge brings out a tab that opens the panel. The sensor
                // takes no clicks; only the tab does, and only while it shows.
                ZStack(alignment: .trailing) {
                    EdgeHoverSensor { notes.edgeHovered = $0 }.allowsHitTesting(false)
                    if notes.edgeHovered {
                        NotesEdgeTab(notes: notes).transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .frame(width: NotesEdgeTab.zone)
                .animation(.easeOut(duration: 0.15), value: notes.edgeHovered)
            }
        }
        .frame(maxHeight: .infinity)
    }
}

/// The right-side Notes panel (⌘4): below the top bar, above the bottom-right pills, over the board's right edge.
/// The board keeps every click outside it. No clear or delete control, on purpose: the note is never deleted (the
/// only button dismisses the history line).
struct NotesPanelView: View {
    let notes: NotesModel
    static let width: CGFloat = 320

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Notes").font(.system(size: 13, weight: .bold))
                Spacer()
                Text("⌘4").font(.system(size: 11)).foregroundStyle(Color(nsColor: Theme.textDim))
            }
            if let message = notes.loadError ?? notes.saveError {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(Color(nsColor: Theme.error))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("notes-error")
            }
            if let notice = notes.notice {
                HStack(alignment: .top, spacing: 6) {
                    Text(notice)
                        .font(.system(size: 11))
                        .foregroundStyle(Color(nsColor: Theme.needsYou))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("notes-notice")
                    Spacer(minLength: 0)
                    // Dismisses the line only; the note and its history are untouched.
                    Button { notes.dismissNotice() } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color(nsColor: Theme.textDim))
                    .help("Dismiss")
                    .accessibilityLabel("Dismiss")
                    .accessibilityIdentifier("notes-notice-dismiss")
                }
            }
            NotesEditorView(controller: notes.editor, textColor: Theme.text)
        }
        .font(.system(size: 12))
        .foregroundStyle(Theme.textColor)
        .padding(12)
        .frame(width: Self.width)
        .frame(maxHeight: .infinity)
        .background(Theme.cardColor, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.hairlineColor, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("notes-panel")
        .accessibilityLabel("Notes")
    }
}
