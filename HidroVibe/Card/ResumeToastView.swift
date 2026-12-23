import AppKit
import HidroVibeKit

/// "Continue where you left off?" toast at the top of a card body.
@MainActor
final class ResumeToastView: NSView, ThemeAware {
    var onAccept: (() -> Void)?
    var onDismiss: (() -> Void)?
    private let icon = NSImageView(image: NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil)!)
    private let title = NSTextField(labelWithString: "Continue where you left off?")
    private let subtitle = NSTextField(labelWithString: "Click to continue, or type to begin a new conversation")
    private let close = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Dismiss")!, target: nil, action: nil)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.borderWidth = 1
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityIdentifier("resume-toast")
        setAccessibilityLabel("Continue where you left off?")

        title.font = .systemFont(ofSize: 11, weight: .bold)
        subtitle.font = .systemFont(ofSize: 9)
        close.isBordered = false
        close.target = self
        close.action = #selector(dismissTapped)
        close.setAccessibilityIdentifier("resume-toast-dismiss")

        icon.frame = CGRect(x: 8, y: 10, width: 16, height: 16)
        title.frame = CGRect(x: 30, y: 18, width: 200, height: 14)
        subtitle.frame = CGRect(x: 30, y: 5, width: 230, height: 12)
        close.frame = CGRect(x: 262, y: 12, width: 14, height: 14)
        for view in [icon, title, subtitle, close] as [NSView] { addSubview(view) }
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static let size = CGSize(width: 284, height: 38)

    func applyTheme() {
        layer?.backgroundColor = Theme.card.cgColor
        layer?.borderColor = Theme.hairline.cgColor
        icon.contentTintColor = Theme.accent
        title.textColor = Theme.text
        subtitle.textColor = Theme.textDim
        close.contentTintColor = Theme.textDim
    }

    override func mouseDown(with event: NSEvent) { onAccept?() }
    /// VoiceOver / UI tests press the toast the same way a click does.
    override func accessibilityPerformPress() -> Bool {
        onAccept?()
        return true
    }
    @objc private func dismissTapped() { onDismiss?() }
}
