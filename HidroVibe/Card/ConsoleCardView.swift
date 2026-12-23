import AppKit
import HidroVibeKit

@MainActor
final class ResizeHandleView: NSView, ThemeAware {
    let handle: ResizeHandle
    var onBegan: (() -> Void)?
    var onDrag: ((CGVector) -> Void)?
    var onEnded: (() -> Void)?
    private var last: NSPoint?
    private var dragged = false

    init(handle: ResizeHandle) {
        self.handle = handle
        super.init(frame: CGRect(x: 0, y: 0, width: CardHitGeometry.handleSide, height: CardHitGeometry.handleSide))
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.cgColor // theme-audit: allow (handle fill is white in every theme)
        layer?.cornerRadius = 6
        layer?.borderWidth = 2
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func applyTheme() { layer?.borderColor = Theme.accent.cgColor }

    override func mouseDown(with event: NSEvent) { last = event.locationInWindow; dragged = false; onBegan?() }

    override func mouseDragged(with event: NSEvent) {
        guard let last, let canvas = superview?.superview else { return }
        let from = canvas.convert(last, from: nil), to = canvas.convert(event.locationInWindow, from: nil)
        dragged = true
        onDrag?(CGVector(dx: to.x - from.x, dy: to.y - from.y))
        self.last = event.locationInWindow
    }

    override func mouseUp(with event: NSEvent) {
        last = nil
        if dragged { onEnded?() } // a plain click on a corner is not a resize
        dragged = false
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }
}

/// A console on the board: title bar on top, terminal below, selection handles.
@MainActor
final class ConsoleCardView: NSView, ThemeAware {
    static let titleBarHeight = CardGeometry.titleBarHeight
    let host: TerminalHost
    let agent: AgentKind
    let titleBar: CardTitleBar
    private var handles: [ResizeHandleView] = []
    private(set) var state: ConsoleState = .ready
    private var resumeToast: ResumeToastView?
    private let notice = CardNoticeView(frame: .zero)
    /// Frame when the current move or resize began, and how far the pointer has gone since: the
    /// card snaps to the board grid from there, so the many tiny drag deltas add up (BoardGrid).
    private var dragStart: CGRect?
    private var dragTotal = CGVector.zero
    /// Settings ▸ Board ▸ "Snap cards to grid", read when the move or resize begins.
    private var dragSnaps = true
    private var hovering = false
    private var hoverArea: NSTrackingArea?

    var onSelect: (() -> Void)?
    var onMoved: ((CGRect) -> Void)?
    var onResized: ((CGRect) -> Void)?
    var onRestart: (() -> Void)?
    var onDuplicate: (() -> Void)?
    var onClose: (() -> Void)?
    var onRename: ((String) -> Void)?
    var onSpawnRequest: ((AgentKind) -> Void)?
    var onPauseToggle: (() -> Void)?
    var isPausedProvider: (() -> Bool)?
    var onHandoff: ((ResolvedHandoffDestination) -> Void)?
    /// With a token account: "New Claude Code on <account>" entries replace "New Claude Code".
    var handoffClaudeAccounts: (() -> [ClaudeAccountChoice])?
    var onHandoffToClaudeAccount: ((UUID?) -> Void)?
    var handoffTargets: (() -> [(UUID, String)])?
    /// "Continue on ▸" choices for this console; empty hides the submenu.
    var continueTargets: (() -> [ClaudeAccountChoice])?
    var onContinueOn: ((UUID?) -> Void)?
    private var limitToast: LimitToastView?
    var isShowingLimitToast: Bool { limitToast != nil }
    var isShowingResumeToast: Bool { resumeToast != nil }

    var boardFrame: CGRect {
        get { BoardGeometry.boardRect(forCanvas: frame) }
        set { frame = BoardGeometry.canvasRect(forBoard: newValue) }
    }

    /// The live board frame, so UI tests can check the restored card itself, not the JSON file.
    override func accessibilityValue() -> Any? {
        let f = boardFrame
        return "\(Int(f.minX.rounded())),\(Int(f.minY.rounded())),\(Int(f.width.rounded())),\(Int(f.height.rounded()))"
    }

    var isSelected = false { didSet { updateBorder(); updateIdleDim(); handles.forEach { $0.isHidden = !isSelected } } }

    var accent: NSColor {
        switch agent {
        case .claude: Theme.claude
        case .codex: Theme.codex
        case .zsh: Theme.shell
        }
    }

    init(host: TerminalHost, name: String, agent: AgentKind, dotColor: NSColor) {
        self.host = host
        self.agent = agent
        titleBar = CardTitleBar(agent: agent, dotColor: dotColor)
        super.init(frame: CGRect(origin: .zero, size: CardGeometry.defaultSize))
        wantsLayer = true
        layer?.masksToBounds = false
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier("console-card")
        setAccessibilityLabel(name)

        titleBar.nameField.stringValue = name
        addSubview(titleBar)
        addSubview(host.view)
        for handle in ResizeHandle.allCases {
            let view = ResizeHandleView(handle: handle)
            view.isHidden = true
            view.onBegan = { [weak self] in self?.beginDrag() }
            view.onDrag = { [weak self] delta in self?.resize(handle, by: delta) }
            view.onEnded = { [weak self] in if let self { self.onResized?(self.clampToBoard()) } }
            handles.append(view)
            addSubview(view)
        }
        wireTitleBar()
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    private var linkOutline: CAShapeLayer?
    /// Dashed outline while an orchestrator in link mode targets this card.
    func setLinkHighlight(_ on: Bool) {
        if on, linkOutline == nil {
            let outline = CAShapeLayer()
            outline.fillColor = nil
            outline.strokeColor = Theme.accent.cgColor
            outline.lineWidth = 2
            outline.lineDashPattern = [6, 4]
            layer?.addSublayer(outline)
            linkOutline = outline
        } else if !on {
            linkOutline?.removeFromSuperlayer()
            linkOutline = nil
        }
        linkOutline?.path = CGPath(roundedRect: bounds.insetBy(dx: -4, dy: -4), cornerWidth: 16, cornerHeight: 16, transform: nil)
    }

    func applyTheme() {
        let board = ThemeStore.shared.prefs.board
        layer?.backgroundColor = Theme.card.cgColor
        layer?.cornerRadius = board.corners.radius
        if board.shadows {
            // AppKit owns a layer-backed view's layer shadow and resets it, so drive NSView.shadow.
            let drop = NSShadow()
            let black = NSColor.black // theme-audit: allow (shadows are black in every theme)
            drop.shadowColor = black.withAlphaComponent(ThemeStore.shared.resolved.chrome.isDark ? 0.45 : 0.16)
            drop.shadowBlurRadius = 14
            drop.shadowOffset = CGSize(width: 0, height: 4) // the board canvas is flipped
            shadow = drop
        } else {
            shadow = nil
        }
        layer?.masksToBounds = false
        linkOutline?.strokeColor = Theme.accent.cgColor
        needsLayout = true // shadowPath follows the corner radius
        updateBorder()
        updateIdleDim()
    }

    /// Dim idle cards: READY and EXITED cards fade to 60 % unless selected or hovered.
    private func updateIdleDim() {
        let idle = state == .ready || state == .exited
        let dim = ThemeStore.shared.prefs.board.dimIdleCards && idle && !isSelected && !hovering
        alphaValue = dim ? 0.6 : 1
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; updateIdleDim() }
    override func mouseExited(with event: NSEvent) { hovering = false; updateIdleDim() }

    /// Cards of another workspace tab are off the view tree and miss theme changes; catch up when
    /// the card comes back.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { ThemeApplier.apply(to: self) }
    }

    /// A resize must re-run layout() so the terminal (and the PTY's rows/cols) follows the card.
    /// Only a real size change: NSView.setFrame calls this on every move too, and a relayout
    /// repaints the whole terminal on each title-bar drag event (board/F4).
    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { needsLayout = true }
    }

    /// Handles straddle the card's edge; their outer half lies outside the card's frame, where
    /// the default hit test would never look. Handles and the title-bar drag band keep a minimum
    /// on-screen size when the board is zoomed out (board/F5); the visual layout does not change.
    /// The card's real controls win over that widened slop (`CardHitGeometry.target`).
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        let local = convert(point, from: superview)
        let magnification = enclosingScrollView?.magnification ?? 1
        let visibleHandles = isSelected ? handles : []
        switch CardHitGeometry.target(at: local, cardSize: bounds.size, magnification: magnification,
                                      handleCenters: visibleHandles.map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) },
                                      controls: controlFrames) {
        case .handle(let index): return visibleHandles[index]
        case .titleBand: return titleBar
        case .control, .none: return super.hitTest(point)
        }
    }

    /// Frames (card coordinates) of the interactive subviews the hit slop must never cover.
    private var controlFrames: [CGRect] {
        var views: [NSView] = [titleBar.chevronButton, titleBar.restartButton, titleBar.duplicateButton, titleBar.closeButton]
        if let resumeToast { views.append(resumeToast) }
        if let limitToast { views.append(limitToast) }
        views.append(notice)
        return views.filter { $0.superview != nil && !$0.isHiddenOrHasHiddenAncestor }
            .map { convert($0.frame, from: $0.superview) }
    }

    // A click in the card's 6 pt gutter (beside and below the terminal) focuses the terminal. It
    // must not fall through the responder chain to the canvas, whose mouseDown deselects the card
    // and whose drag pans the board (board/F2).
    override func mouseDown(with event: NSEvent) {
        onSelect?()
        window?.makeFirstResponder(host.view)
    }

    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}

    /// Pulls the card back fully onto the canvas (board/F1) and returns its board frame.
    @discardableResult
    func clampToBoard() -> CGRect {
        let clamped = BoardBounds.clamp(card: boardFrame)
        if clamped != boardFrame { boardFrame = clamped }
        return clamped
    }

    private func wireTitleBar() {
        titleBar.onClick = { [weak self] in self?.onSelect?() }
        titleBar.onDragBegan = { [weak self] in
            self?.onSelect?()
            self?.beginDrag()
        }
        titleBar.onDrag = { [weak self] delta in
            guard let self, let start = self.dragStart else { return }
            self.dragTotal.dx += delta.dx
            self.dragTotal.dy += delta.dy
            self.boardFrame = BoardGrid.moved(start, by: self.dragTotal, snapping: self.dragSnaps)
        }
        titleBar.onDragEnded = { [weak self] in if let self { self.onMoved?(self.clampToBoard()) } }
        titleBar.onRename = { [weak self] name in
            self?.setAccessibilityLabel(name)
            self?.onRename?(name)
        }
        titleBar.restartButton.target = self
        titleBar.restartButton.action = #selector(restartTapped)
        titleBar.duplicateButton.target = self
        titleBar.duplicateButton.action = #selector(duplicateTapped)
        titleBar.closeButton.target = self
        titleBar.closeButton.action = #selector(closeTapped)
        titleBar.chevronButton.target = self
        titleBar.chevronButton.action = #selector(chevronTapped(_:))
    }

    /// Agent-glyph chevron: the same spawn choices as the left rail.
    @objc private func chevronTapped(_ sender: NSButton) {
        let menu = NSMenu()
        for agent in AgentKind.allCases {
            let item = NSMenuItem(title: agent.displayName, action: #selector(spawnItem(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = agent.rawValue
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let pause = NSMenuItem(title: isPausedProvider?() == true ? "Resume" : "Pause", action: #selector(pauseItem), keyEquivalent: "")
        pause.target = self
        menu.addItem(pause)
        if agent == .claude, let targets = continueTargets?(), !targets.isEmpty {
            let item = NSMenuItem(title: "Continue on", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for target in targets {
                let entry = NSMenuItem(title: target.name, action: #selector(continueItem(_:)), keyEquivalent: "")
                entry.target = self
                entry.representedObject = target.id
                submenu.addItem(entry)
            }
            item.submenu = submenu
            menu.addItem(item)
        }
        if agent != .zsh, onHandoff != nil {
            let handoff = NSMenuItem(title: "Hand off to…", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            let claudeAccounts = handoffClaudeAccounts?() ?? []
            if claudeAccounts.isEmpty {
                let item = NSMenuItem(title: "New Claude Code", action: #selector(handoffItem(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = "new:\(AgentKind.claude.rawValue)"
                submenu.addItem(item)
            } else {
                for choice in claudeAccounts {
                    let item = NSMenuItem(title: "New Claude Code on \(choice.name)", action: #selector(handoffItem(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = "newclaude:\(choice.id)"
                    submenu.addItem(item)
                }
            }
            let codex = NSMenuItem(title: "New Codex", action: #selector(handoffItem(_:)), keyEquivalent: "")
            codex.target = self
            codex.representedObject = "new:\(AgentKind.codex.rawValue)"
            submenu.addItem(codex)
            let others = handoffTargets?() ?? []
            if !others.isEmpty { submenu.addItem(.separator()) }
            for (id, name) in others {
                let item = NSMenuItem(title: name, action: #selector(handoffItem(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = "console:\(id.uuidString)"
                submenu.addItem(item)
            }
            handoff.submenu = submenu
            menu.addItem(handoff)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 2), in: sender)
    }

    @objc private func handoffItem(_ item: NSMenuItem) {
        guard let value = item.representedObject as? String else { return }
        if value.hasPrefix("newclaude:") {
            let account = String(value.dropFirst("newclaude:".count))
            onHandoffToClaudeAccount?(account == "main" ? nil : UUID(uuidString: account))
            return
        }
        if value.hasPrefix("new:"), let agent = AgentKind(rawValue: String(value.dropFirst(4))) { onHandoff?(.newConsole(agent)) }
        if value.hasPrefix("console:"), let id = UUID(uuidString: String(value.dropFirst(8))) { onHandoff?(.console(id)) }
    }

    @objc private func pauseItem() { onPauseToggle?() }

    @objc private func continueItem(_ item: NSMenuItem) {
        guard let value = item.representedObject as? String else { return }
        onContinueOn?(value == "main" ? nil : UUID(uuidString: value))
    }

    @objc private func spawnItem(_ item: NSMenuItem) {
        if let raw = item.representedObject as? String, let agent = AgentKind(rawValue: raw) { onSpawnRequest?(agent) }
    }

    @objc private func restartTapped() { onRestart?() }
    @objc private func duplicateTapped() { onDuplicate?() }
    @objc private func closeTapped() { onClose?() }

    private func beginDrag() {
        dragStart = boardFrame
        dragTotal = .zero
        dragSnaps = ThemeStore.shared.prefs.board.snapToGrid
    }

    private func resize(_ handle: ResizeHandle, by delta: CGVector) {
        guard let start = dragStart else { return }
        dragTotal.dx += delta.dx
        dragTotal.dy += delta.dy
        boardFrame = BoardGrid.resized(start, handle: handle, by: dragTotal, snapping: dragSnaps)
    }

    override func layout() {
        super.layout()
        linkOutline?.path = CGPath(roundedRect: bounds.insetBy(dx: -4, dy: -4), cornerWidth: 16, cornerHeight: 16, transform: nil)
        titleBar.frame = CGRect(x: 0, y: 0, width: bounds.width, height: Self.titleBarHeight)
        // Assigning an equal frame still makes SwiftTerm invalidate and redraw the whole terminal.
        let terminalFrame = CGRect(x: 6, y: Self.titleBarHeight, width: bounds.width - 12,
                                   height: bounds.height - Self.titleBarHeight - 6)
        if host.view.frame != terminalFrame { host.view.frame = terminalFrame }
        let half = CardHitGeometry.handleSide / 2
        for view in handles {
            let point: CGPoint = switch view.handle {
            case .topLeft: CGPoint(x: 0, y: 0)
            case .topRight: CGPoint(x: bounds.width, y: 0)
            case .bottomLeft: CGPoint(x: 0, y: bounds.height)
            case .bottomRight: CGPoint(x: bounds.width, y: bounds.height)
            }
            view.frame = CGRect(x: point.x - half, y: point.y - half, width: half * 2, height: half * 2)
        }
        var top = Self.titleBarHeight + 10
        if let toast = resumeToast {
            toast.frame = CGRect(x: (bounds.width - ResumeToastView.size.width) / 2, y: top,
                                 width: ResumeToastView.size.width, height: ResumeToastView.size.height)
            top = toast.frame.maxY + 6
        }
        if let toast = limitToast {
            let size = toast.preferredSize
            toast.frame = CGRect(x: (bounds.width - size.width) / 2, y: top, width: size.width, height: size.height)
            top = toast.frame.maxY + 6
        }
        let size = notice.preferredSize
        notice.frame = CGRect(x: (bounds.width - size.width) / 2, y: top, width: size.width, height: size.height)
        if (layer?.shadowOpacity ?? 0) > 0 {
            let radius = layer?.cornerRadius ?? 0
            layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
    }

    // MARK: Resume toast and notices

    func showResumeToast(onAccept: @escaping () -> Void, onDismiss: @escaping () -> Void) {
        hideResumeToast()
        let toast = ResumeToastView(frame: CGRect(origin: .zero, size: ResumeToastView.size))
        toast.onAccept = onAccept
        toast.onDismiss = onDismiss
        resumeToast = toast
        addSubview(toast)
        needsLayout = true
    }

    /// The account name after the console name; nil hides it.
    func setAccountLabel(_ text: String?) {
        titleBar.setAccount(text)
        setAccessibilityValue(text)
    }

    /// What the title bar shows after the name ("· Cont 2"); nil when hidden. For checks and accessibility.
    var titleBarAccountText: String? {
        titleBar.hasAccount ? titleBar.accountField.stringValue : nil
    }

    func hideResumeToast() {
        resumeToast?.removeFromSuperview()
        resumeToast = nil
        needsLayout = true
    }

    func showLimitToast(accountName: String, choices: [ClaudeAccountChoice],
                        onContinue: @escaping (UUID?) -> Void, onDismiss: @escaping () -> Void) {
        hideLimitToast()
        let toast = LimitToastView(accountName: accountName, choices: choices)
        toast.onContinue = onContinue
        toast.onDismiss = onDismiss
        limitToast = toast
        addSubview(toast)
        needsLayout = true
    }

    func hideLimitToast() {
        limitToast?.removeFromSuperview()
        limitToast = nil
        needsLayout = true
    }

    func showNotice(_ text: String, for duration: TimeInterval = 6) {
        if notice.superview == nil { addSubview(notice) }
        notice.show(text, for: duration)
    }

    func hideNotice() { notice.hide() }

    func show(state: ConsoleState, detail: String?, paused: Bool = false) {
        self.state = state
        titleBar.pill.show(state, detail: detail, paused: paused)
        titleBar.needsLayout = true
        updateBorder()
        updateIdleDim()
    }

    func setName(_ name: String) {
        titleBar.setName(name)
        setAccessibilityLabel(name)
    }

    func setFocused(_ focused: Bool) {
        titleBar.focusIcon.isHidden = !focused
    }

    private func updateBorder() {
        if isSelected {
            layer?.borderWidth = 1.5
            layer?.borderColor = Theme.accent.cgColor
        } else {
            layer?.borderWidth = 1
            let color = state == .working ? accent : accent.withAlphaComponent(0.6)
            layer?.borderColor = (state == .needsYou ? Theme.needsYou : color).cgColor
        }
    }

    func flashBell() {
        let flash = CABasicAnimation(keyPath: "borderColor")
        flash.fromValue = Theme.needsYou.cgColor
        flash.toValue = layer?.borderColor
        flash.duration = 0.6
        layer?.add(flash, forKey: "bell")
    }

    /// True when keyboard focus is inside this card's terminal.
    var terminalIsFocused: Bool {
        guard let responder = window?.firstResponder as? NSView else { return false }
        return responder === host.view || responder.isDescendant(of: host.view)
    }
}
