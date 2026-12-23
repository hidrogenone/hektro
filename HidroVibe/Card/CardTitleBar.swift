import AppKit
import HidroVibeKit

/// Title bar: glyph · dot · name … focus icon · status pill · restart · duplicate · close.
/// Drag it to move the card.
@MainActor
final class CardTitleBar: NSView, ThemeAware {
    let glyph = NSImageView()
    let chevronButton = CardTitleBar.iconButton("chevron.down", label: "New console")
    let dot = CALayer()
    let nameField = NSTextField(labelWithString: "")
    /// "· Cont 2" after the name, only while a token account exists.
    let accountField = NSTextField(labelWithString: "")
    let focusIcon = NSImageView()
    let pill = StatusPillView(frame: .zero)
    let restartButton = CardTitleBar.iconButton("arrow.clockwise", label: "Restart")
    let duplicateButton = CardTitleBar.iconButton("plus.square.on.square", label: "Duplicate")
    let closeButton = CardTitleBar.iconButton("xmark", label: "Close")

    var onDragBegan: (() -> Void)?
    var onDrag: ((CGVector) -> Void)?
    var onDragEnded: (() -> Void)?
    var onClick: (() -> Void)?
    var onRename: ((String) -> Void)?
    private var dragOrigin: NSPoint?
    private var dragged = false
    private var nameBeforeRename = ""
    private let agent: AgentKind

    static func iconButton(_ symbol: String, label: String) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label)!, target: nil, action: nil)
        button.isBordered = false
        button.setAccessibilityLabel(label)
        return button
    }

    init(agent: AgentKind, dotColor: NSColor) {
        self.agent = agent
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier("card-titlebar")

        let symbol = switch agent {
        case .claude: "sun.max.fill"
        case .codex: "chevron.left.forwardslash.chevron.right"
        case .zsh: "terminal"
        }
        glyph.image = NSImage(systemSymbolName: symbol, accessibilityDescription: agent.displayName)
        dot.backgroundColor = dotColor.cgColor
        dot.cornerRadius = 4
        layer?.addSublayer(dot)

        nameField.font = .systemFont(ofSize: 12, weight: .semibold)
        nameField.setAccessibilityIdentifier("card-name")
        nameField.target = self
        nameField.action = #selector(commitRename)
        // Clicking away also ends the rename (otherwise the field stays editable).
        nameField.cell?.sendsActionOnEndEditing = true

        focusIcon.image = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "Focused")
        focusIcon.isHidden = true

        chevronButton.setAccessibilityIdentifier("card-chevron")
        accountField.font = .systemFont(ofSize: 11)
        accountField.isHidden = true
        accountField.setAccessibilityIdentifier("card-account")
        addSubview(accountField)
        for view in [glyph, chevronButton, nameField, focusIcon, pill, restartButton, duplicateButton, closeButton] as [NSView] {
            addSubview(view)
        }
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func applyTheme() {
        glyph.contentTintColor = switch agent {
        case .claude: Theme.claude
        case .codex: Theme.codex
        case .zsh: Theme.textDim
        }
        for button in [chevronButton, restartButton, duplicateButton, closeButton] { button.contentTintColor = Theme.textDim }
        nameField.textColor = Theme.text
        accountField.textColor = Theme.textDim
        if nameField.drawsBackground { nameField.backgroundColor = Theme.card }
        focusIcon.contentTintColor = Theme.accent
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let midY = bounds.height / 2
        glyph.frame = CGRect(x: 10, y: midY - 7, width: 14, height: 14)
        chevronButton.frame = CGRect(x: 25, y: midY - 5, width: 10, height: 10)
        dot.frame = CGRect(x: 40, y: midY - 4, width: 8, height: 8)
        var right = bounds.width - 8
        for button in [closeButton, duplicateButton, restartButton] {
            button.frame = CGRect(x: right - 18, y: midY - 9, width: 18, height: 18)
            right -= 22
        }
        let pillSize = pill.intrinsicContentSize
        pill.frame = CGRect(x: right - pillSize.width - 4, y: midY - 8, width: pillSize.width, height: 16)
        right = pill.frame.minX - 6
        focusIcon.frame = CGRect(x: right - 14, y: midY - 7, width: 14, height: 14)
        let available = max(40, focusIcon.frame.minX - 60)
        // While the name is edited it gets the whole width and the account label steps aside.
        let editing = nameField.isEditable
        accountField.isHidden = !hasAccount || editing
        if accountField.isHidden {
            nameField.frame = CGRect(x: 54, y: midY - 8, width: available, height: 16)
        } else {
            let accountWidth = min(accountField.intrinsicContentSize.width, available / 2)
            let nameWidth = max(40, min(nameField.intrinsicContentSize.width + 4, available - accountWidth - 4))
            nameField.frame = CGRect(x: 54, y: midY - 8, width: nameWidth, height: 16)
            accountField.frame = CGRect(x: nameField.frame.maxX + 4, y: midY - 7, width: accountWidth, height: 14)
        }
    }

    /// True while an account label is set, even if editing hides it for a moment.
    private(set) var hasAccount = false

    /// Name changes re-run the layout: the name field is sized to its text while the account label shows.
    func setName(_ name: String) {
        nameField.stringValue = name
        needsLayout = true
    }

    func setAccount(_ text: String?) {
        accountField.stringValue = text.map { "· \($0)" } ?? ""
        hasAccount = text != nil
        accountField.isHidden = text == nil
        needsLayout = true
    }

    // MARK: Drag, click, rename

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, nameField.frame.contains(convert(event.locationInWindow, from: nil)) {
            beginRename()
            return
        }
        dragOrigin = event.locationInWindow
        dragged = false
        onDragBegan?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin = dragOrigin, let canvas = superview?.superview else { return }
        let from = canvas.convert(origin, from: nil)
        let to = canvas.convert(event.locationInWindow, from: nil)
        dragged = true
        onDrag?(CGVector(dx: to.x - from.x, dy: to.y - from.y))
        dragOrigin = event.locationInWindow
    }

    override func mouseUp(with event: NSEvent) {
        if dragged { onDragEnded?() } else { onClick?() }
        dragOrigin = nil
    }

    private func beginRename() {
        nameBeforeRename = nameField.stringValue
        nameField.isEditable = true
        nameField.isBezeled = false
        nameField.drawsBackground = true
        nameField.backgroundColor = Theme.card
        window?.makeFirstResponder(nameField)
        nameField.currentEditor()?.selectAll(nil)
        needsLayout = true
    }

    @objc private func commitRename() {
        // Return and end-of-editing can both deliver the action; only the first one commits.
        guard nameField.isEditable else { return }
        defer { needsLayout = true }
        nameField.isEditable = false
        // isEditable = true also made it selectable; a selectable label would swallow title-bar drags.
        nameField.isSelectable = false
        nameField.drawsBackground = false
        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        // An emptied field keeps the old name instead of leaving the card unnamed.
        guard !name.isEmpty else { nameField.stringValue = nameBeforeRename; return }
        nameField.stringValue = name
        if name != nameBeforeRename { onRename?(name) }
    }
}
