import AppKit
import HidroVibeKit

/// "Limit reached on Main" + one button per other account. Stays until a
/// button, ×, the next prompt or a restart.
@MainActor
final class LimitToastView: NSView, ThemeAware {
    var onContinue: ((UUID?) -> Void)?
    var onDismiss: (() -> Void)?
    private let title = NSTextField(labelWithString: "")
    private let close = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Dismiss")!, target: nil, action: nil)
    private var buttons: [NSButton] = []
    private var targets: [UUID?] = []

    init(accountName: String, choices: [ClaudeAccountChoice]) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.borderWidth = 1
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier("limit-toast")
        title.stringValue = "Limit reached on \(accountName)"
        title.font = .systemFont(ofSize: 11, weight: .bold)
        addSubview(title)
        for (index, choice) in choices.prefix(3).enumerated() {
            let button = NSButton(title: "Continue on \(choice.name)", target: self, action: #selector(continueTapped(_:)))
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.font = .systemFont(ofSize: 11)
            button.tag = index
            button.setAccessibilityIdentifier("limit-continue-\(choice.id)")
            buttons.append(button)
            targets.append(choice.accountId)
            addSubview(button)
        }
        close.isBordered = false
        close.target = self
        close.action = #selector(dismissTapped)
        close.setAccessibilityIdentifier("limit-toast-dismiss")
        addSubview(close)
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    var preferredSize: CGSize {
        let buttonsWidth = buttons.map(\.intrinsicContentSize.width).reduce(0, +) + CGFloat(max(buttons.count - 1, 0)) * 6
        return CGSize(width: max(240, buttonsWidth + 16), height: 54)
    }

    override func layout() {
        super.layout()
        title.frame = CGRect(x: 10, y: 6, width: bounds.width - 34, height: 14)
        close.frame = CGRect(x: bounds.width - 20, y: 6, width: 14, height: 14)
        var x: CGFloat = 8
        for button in buttons {
            let width = button.intrinsicContentSize.width
            button.frame = CGRect(x: x, y: 26, width: width, height: 22)
            x += width + 6
        }
    }

    func applyTheme() {
        layer?.backgroundColor = Theme.card.cgColor
        layer?.borderColor = Theme.hairline.cgColor
        title.textColor = Theme.text
        close.contentTintColor = Theme.textDim
    }

    @objc private func continueTapped(_ sender: NSButton) { onContinue?(targets[sender.tag]) }
    @objc private func dismissTapped() { onDismiss?() }
}
