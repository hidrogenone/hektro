import AppKit
import HidroVibeKit

/// READY / WORKING / NEEDS YOU / ERROR / EXITED pill.
@MainActor
final class StatusPillView: NSView, ThemeAware {
    private let label = NSTextField(labelWithString: "READY")
    private let dot = CALayer()
    private var blink: Timer?
    private var state: ConsoleState = .ready
    private var paused = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        label.font = .monospacedSystemFont(ofSize: 9, weight: .bold)
        addSubview(label)
        layer?.addSublayer(dot)
        dot.cornerRadius = 3
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityIdentifier("card-status")
        show(.ready, detail: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static func text(for state: ConsoleState) -> String {
        switch state {
        case .ready: "READY"
        case .working: "WORKING"
        case .needsYou: "NEEDS YOU"
        case .error: "ERROR"
        case .exited: "EXITED"
        }
    }

    func show(_ state: ConsoleState, detail: String?, paused: Bool = false) {
        self.state = state
        self.paused = paused
        label.stringValue = paused ? "PAUSED" : Self.text(for: state)
        applyTheme()
        dot.isHidden = paused || state == .ready || state == .exited
        toolTip = paused ? "Paused — Resume from the card menu" : detail
        setAccessibilityValue(label.stringValue)
        blink?.invalidate()
        blink = nil
        if state == .needsYou && !paused {
            blink = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] timer in
                // A closed card must not leave its repeating timer behind.
                guard let self else { timer.invalidate(); return }
                MainActor.assumeIsolated { self.dot.opacity = self.dot.opacity == 1 ? 0.2 : 1 }
            }
        } else {
            dot.opacity = 1
        }
        needsLayout = true
    }

    func applyTheme() {
        let stateColor: NSColor = switch state {
        case .ready: Theme.textDim
        case .working: Theme.accent
        case .needsYou: Theme.needsYou
        case .error: Theme.error
        case .exited: Theme.textDim.withAlphaComponent(0.35)
        }
        let color = paused ? Theme.textDim : stateColor
        label.textColor = color
        layer?.borderColor = color.withAlphaComponent(0.8).cgColor
        layer?.backgroundColor = state == .needsYou && !paused ? Theme.needsYou.withAlphaComponent(0.12).cgColor : NSColor.clear.cgColor
        dot.backgroundColor = color.cgColor
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: label.intrinsicContentSize.width + (dot.isHidden ? 14 : 24), height: 16)
    }

    override func layout() {
        super.layout()
        let inset: CGFloat = dot.isHidden ? 7 : 16
        dot.frame = CGRect(x: 6, y: (bounds.height - 6) / 2, width: 6, height: 6)
        label.frame = CGRect(x: inset, y: (bounds.height - 12) / 2 - 1, width: bounds.width - inset - 4, height: 12)
    }
}
