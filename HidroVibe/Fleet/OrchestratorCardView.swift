// HidroVibe/Fleet/OrchestratorCardView.swift
import AppKit
import HidroVibeKit
import SwiftUI

/// The orchestrator card: a drag strip (AppKit, like a console title bar) over a SwiftUI body.
@MainActor
final class OrchestratorCardView: NSView, ThemeAware {
    static let size = CGSize(width: 340, height: 460)
    static let stripHeight: CGFloat = 26
    var onMoved: ((CGRect) -> Void)?
    private let strip = DragStrip()
    private let body: BoardHostingView<OrchestratorCardBody>

    var boardFrame: CGRect {
        get { BoardGeometry.boardRect(forCanvas: frame) }
        set { frame = BoardGeometry.canvasRect(forBoard: newValue) }
    }

    init(model: AppModel, id: UUID) {
        body = BoardHostingView(rootView: OrchestratorCardBody(model: model, id: id))
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.borderWidth = 1
        strip.onDrag = { [weak self] delta in self?.frame = self?.frame.offsetBy(dx: delta.dx, dy: delta.dy) ?? .zero }
        strip.onDragEnded = { [weak self] in
            guard let self else { return }
            let clamped = BoardBounds.clamp(card: self.boardFrame)
            self.boardFrame = clamped
            self.onMoved?(clamped)
        }
        addSubview(strip)
        addSubview(body)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier("orchestrator-card")
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    func applyTheme() {
        layer?.backgroundColor = Theme.card.cgColor
        layer?.borderColor = Theme.accent.withAlphaComponent(0.6).cgColor
        strip.needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { applyTheme() }
    }

    override func layout() {
        super.layout()
        strip.frame = CGRect(x: 0, y: 0, width: bounds.width, height: Self.stripHeight)
        body.frame = CGRect(x: 0, y: Self.stripHeight, width: bounds.width, height: bounds.height - Self.stripHeight)
    }

    /// The drag handle along the card's top edge.
    final class DragStrip: NSView {
        var onDrag: ((CGVector) -> Void)?
        var onDragEnded: (() -> Void)?
        private var origin: NSPoint?
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            Theme.hairline.setFill()
            NSBezierPath(roundedRect: CGRect(x: bounds.midX - 18, y: 10, width: 36, height: 4), xRadius: 2, yRadius: 2).fill()
        }
        override func mouseDown(with event: NSEvent) { origin = event.locationInWindow }
        override func mouseDragged(with event: NSEvent) {
            guard let origin, let canvas = superview?.superview else { return }
            let from = canvas.convert(origin, from: nil), to = canvas.convert(event.locationInWindow, from: nil)
            onDrag?(CGVector(dx: to.x - from.x, dy: to.y - from.y))
            self.origin = event.locationInWindow
        }
        override func mouseUp(with event: NSEvent) { if origin != nil { onDragEnded?() }; origin = nil }
    }
}

/// What the card shows.
struct OrchestratorCardBody: View {
    let model: AppModel
    let id: UUID
    @State private var text = ""

    var body: some View {
        let _ = model.fleet.revision
        if let location = model.orchestratorLocation(id) {
            let workspace = model.workspaces[location.workspace]
            let record = workspace.orchestrators[location.position]
            let linked = OrchestratorRouter.linkedMembers(record, workspaceId: workspace.id,
                                                          fleet: model.fleetMembers(in: workspace.id))
            let working = linked.filter { $0.state == .working }.count
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ZStack {
                        Circle().stroke(Theme.hairlineColor, lineWidth: 3)
                        Circle().trim(from: 0, to: linked.isEmpty ? 0 : CGFloat(working) / CGFloat(linked.count))
                            .stroke(Theme.accentColor, lineWidth: 3).rotationEffect(.degrees(-90))
                    }
                    .frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(record.name).font(.system(size: 13, weight: .semibold))
                        Text("\(working)/\(linked.count) working").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    // Every control on the card is AppKit-backed: SwiftUI misses clicks on the zoomed board (BoardHostingView).
                    let linking = model.fleet.linkingOrchestrator == id
                    BoardButton(title: linking ? "Done" : "Link consoles", small: true, identifier: "orchestrator-link") {
                        linking ? model.endLinking() : model.beginLinking(id)
                    }
                    BoardButton(title: "Close", look: .icon("xmark", size: 12, tint: Theme.text),
                                help: "Remove this orchestrator (consoles keep running)", identifier: "orchestrator-remove") {
                        model.removeOrchestrator(id)
                    }
                }
                if model.fleet.linkingOrchestrator == id {
                    Text("Click consoles or team labels on the board to link or unlink them. Click Done when finished.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if linked.isEmpty {
                    Text("Nothing linked yet — link consoles or a team, or ask me to spawn some.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).frame(maxHeight: .infinity, alignment: .top)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(linked) { member in
                                HStack(spacing: 6) {
                                    Circle().fill(color(member)).frame(width: 7, height: 7)
                                    Text(member.name).font(.system(size: 12, weight: .semibold))
                                    Text(member.agent.displayName).font(.system(size: 10)).foregroundStyle(.secondary)
                                    Spacer()
                                    Text(member.isPaused ? "paused" : FleetSummary.category(member).title.lowercased())
                                        .font(.system(size: 10)).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
                Divider()
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(record.log.suffix(5).enumerated()), id: \.offset) { _, line in
                        Text(prefix(line.kind) + line.text).font(.system(size: 10.5))
                            .foregroundStyle(line.kind == .error ? Color(nsColor: Theme.error) : .secondary).lineLimit(2)
                    }
                }
                if model.fleet.thinking[id] != nil {
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Thinking…").font(.system(size: 11)).foregroundStyle(.secondary) }
                }
                if let pending = model.fleet.pendingConfirms[id] {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(pending.summary).font(.system(size: 11, weight: .semibold))
                        HStack {
                            BoardButton(title: "Cancel", keyEquivalent: "\u{1b}", identifier: "orchestrator-cancel") { model.cancelPending(id) }
                            BoardButton(title: "Confirm · \(pending.actions.count)", look: .prominent(Theme.error),
                                        identifier: "orchestrator-confirm") { model.confirmPending(id) }
                        }
                    }
                    .padding(8)
                    .background(Color(nsColor: Theme.error).opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                }
                HStack(spacing: 6) {
                    TextField("Message all · @ for one · or give a command", text: $text)
                        .textFieldStyle(.roundedBorder).font(.system(size: 12))
                        .accessibilityIdentifier("orchestrator-input")
                        .onSubmit(submit)
                    // For mouse users and Accessibility clients: Return is not reachable through AX.
                    let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    BoardButton(title: "Send", look: .icon("arrow.up.circle.fill", size: 18, tint: empty ? Theme.textDim : Theme.accent),
                                enabled: !empty, help: "Send", identifier: "orchestrator-send", action: submit)
                }
            }
            .padding(12)
            .foregroundStyle(Theme.textColor)
        }
    }

    /// Return in the field and the Send button do the same.
    private func submit() {
        let sent = text
        text = ""
        model.submitOrchestrator(id, text: sent)
    }

    private func prefix(_ kind: OrchestratorLogLine.Kind) -> String {
        switch kind {
        case .you: "You: "
        case .sent: "→ "
        case .ai: "AI: "
        case .error: "! "
        case .info: ""
        }
    }

    private func color(_ member: FleetMember) -> Color {
        switch FleetSummary.category(member) {
        case .working: Theme.accentColor
        case .waiting: Color(nsColor: Theme.needsYou)
        case .idle: Color(nsColor: Theme.textDim)
        case .finished: Color(nsColor: Theme.live)
        }
    }
}
