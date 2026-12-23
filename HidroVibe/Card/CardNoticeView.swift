import AppKit
import HidroVibeKit

/// One-line notice over the card body ("Starting Claude Code with your conversation…", "Couldn't resume —
/// started fresh", …). The same line is printed in the terminal, but an agent's alternate screen
/// hides it, so the card shows it too. Fades out after 6 s.
@MainActor
final class CardNoticeView: NSView, ThemeAware {
    private let label = NSTextField(labelWithString: "")
    private var hideTask: Task<Void, Never>?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        label.font = .systemFont(ofSize: 10, weight: .medium)
        addSubview(label)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityIdentifier("card-notice")
        isHidden = true
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func applyTheme() {
        layer?.backgroundColor = Theme.card.cgColor
        layer?.borderColor = Theme.hairline.cgColor
        label.textColor = Theme.textDim
    }

    func show(_ text: String, for duration: TimeInterval = 6) {
        label.stringValue = text
        setAccessibilityValue(text)
        isHidden = false
        alphaValue = 1
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.isHidden = true
        }
        superview?.needsLayout = true
    }

    /// Hides the line now (a click on the card or typing into it dismisses a tip).
    func hide() {
        hideTask?.cancel()
        isHidden = true
        superview?.needsLayout = true
    }

    var preferredSize: CGSize { CGSize(width: label.intrinsicContentSize.width + 20, height: 22) }

    override func layout() {
        super.layout()
        label.frame = bounds.insetBy(dx: 10, dy: 4)
    }
}
