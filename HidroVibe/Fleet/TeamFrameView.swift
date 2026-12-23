// HidroVibe/Fleet/TeamFrameView.swift
import AppKit
import HidroVibeKit

/// A team's tinted frame on the canvas, behind its cards. Only the header chip takes
/// clicks; everywhere else the canvas and the cards get them.
@MainActor
final class TeamFrameView: NSView, ThemeAware {
    enum MenuAction { case rename, addClaude, addCodex, fit, pause, resume, ungroup, close }

    var onDrag: ((CGVector) -> Void)?
    var onDragEnded: (() -> Void)?
    var onMenu: ((MenuAction) -> Void)?
    var onChipClick: (() -> Void)?

    private let chip = TeamChipView()
    private let dot = CALayer()
    private let label = NSTextField(labelWithString: "")
    private let menuButton = CardTitleBar.iconButton("chevron.down", label: "Team menu")
    private var dragOrigin: NSPoint?
    private var dragged = false

    var boardFrame: CGRect {
        get { BoardGeometry.boardRect(forCanvas: frame) }
        set { frame = BoardGeometry.canvasRect(forBoard: newValue) }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 18
        layer?.borderWidth = 1.5
        chip.wantsLayer = true
        chip.layer?.cornerRadius = 11
        dot.cornerRadius = 4
        chip.layer?.addSublayer(dot)
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        menuButton.target = self
        menuButton.action = #selector(showMenu(_:))
        chip.addSubview(label)
        addSubview(chip)
        // A sibling drawn over the chip, not its child: the chip is an AX button of its own.
        addSubview(menuButton)
        // VoiceOver and Accessibility clients press the chip like a click on it (link mode).
        chip.onPress = { [weak self] in
            guard let action = self?.onChipClick else { return false }
            action()
            return true
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier("team-frame")
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    func applyTheme() {
        chip.layer?.backgroundColor = Theme.card.cgColor
        label.textColor = Theme.text
        menuButton.contentTintColor = Theme.textDim
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { applyTheme() }
    }

    func update(tint: NSColor, chip text: String) {
        layer?.borderColor = tint.withAlphaComponent(0.75).cgColor
        layer?.backgroundColor = tint.withAlphaComponent(0.05).cgColor
        dot.backgroundColor = tint.cgColor
        updateChip(text)
    }

    func setLinkHighlight(_ on: Bool) { layer?.borderWidth = on ? 3 : 1.5 }

    func updateChip(_ text: String) {
        label.stringValue = text
        setAccessibilityLabel(text)
        chip.setAccessibilityLabel(text)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = min(label.intrinsicContentSize.width + 50, bounds.width - 24)
        chip.frame = CGRect(x: 12, y: 6, width: max(width, 60), height: 22)
        dot.frame = CGRect(x: 9, y: 7, width: 8, height: 8)
        label.frame = CGRect(x: 22, y: 3, width: chip.bounds.width - 46, height: 16)
        menuButton.frame = CGRect(x: chip.frame.maxX - 20, y: chip.frame.minY + 4, width: 14, height: 14)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        let local = convert(point, from: superview)
        guard chip.frame.contains(local) else { return nil }
        return menuButton.frame.contains(local) ? menuButton : self
    }

    // Header drag moves the whole team (AppModel moves the members).
    override func mouseDown(with event: NSEvent) {
        dragOrigin = event.locationInWindow
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin = dragOrigin, let canvas = superview else { return }
        let from = canvas.convert(origin, from: nil), to = canvas.convert(event.locationInWindow, from: nil)
        dragged = true
        onDrag?(CGVector(dx: to.x - from.x, dy: to.y - from.y))
        dragOrigin = event.locationInWindow
    }

    override func mouseUp(with event: NSEvent) {
        if dragged { onDragEnded?() } else { onChipClick?() }
        dragOrigin = nil
    }

    @objc private func showMenu(_ sender: NSButton) {
        let menu = NSMenu()
        let items: [(String, MenuAction)] = [
            ("Rename…", .rename), ("Add Claude Code", .addClaude), ("Add Codex", .addCodex), ("Show whole team", .fit),
            ("Pause team", .pause), ("Resume team", .resume), ("Ungroup (keep consoles)", .ungroup), ("Close team…", .close),
        ]
        for (index, (title, action)) in items.enumerated() {
            if index == 4 || index == 6 { menu.addItem(.separator()) }
            let item = NSMenuItem(title: title, action: #selector(menuItem(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = MenuBox(action)
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 2), in: sender)
    }

    @objc private func menuItem(_ item: NSMenuItem) {
        if let box = item.representedObject as? MenuBox { onMenu?(box.action) }
    }

    private final class MenuBox: NSObject {
        let action: MenuAction
        init(_ action: MenuAction) { self.action = action }
    }
}

/// The team frame's header chip. Pointer clicks never reach it (TeamFrameView.hitTest takes them);
/// it exists for Accessibility: a button named after the chip text that can be pressed.
@MainActor
private final class TeamChipView: NSView {
    /// Returns false when a press does nothing (outside link mode).
    var onPress: (() -> Bool)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityIdentifier("team-chip")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func accessibilityPerformPress() -> Bool { onPress?() ?? false }
}
