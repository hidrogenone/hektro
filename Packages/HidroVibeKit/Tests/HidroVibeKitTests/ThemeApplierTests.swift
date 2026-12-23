import AppKit
import Testing
@testable import HidroVibeKit

@MainActor
@Suite("ThemeApplier")
struct ThemeApplierTests {
    final class Probe: NSView, ThemeAware {
        let name: String
        let log: Box<[String]>
        init(_ name: String, _ log: Box<[String]>) {
            self.name = name
            self.log = log
            super.init(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        func applyTheme() { log.value.append(name) }
    }

    @Test func callsEveryThemeAwareViewOnceParentsFirst() {
        let log = Box<[String]>([])
        let root = Probe("root", log), plain = NSView(), child = Probe("child", log)
        let grandchild = Probe("grandchild", log), sibling = Probe("sibling", log)
        root.addSubview(plain)
        plain.addSubview(child)
        child.addSubview(grandchild)
        root.addSubview(sibling)
        ThemeApplier.apply(to: root)
        #expect(log.value == ["root", "child", "grandchild", "sibling"])
    }

    @Test func reachesViewsInEveryWindowAndMarksThemForDisplay() {
        let log = Box<[String]>([])
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled],
                              backing: .buffered, defer: true)
        let leaf = Probe("leaf", log)
        window.contentView?.addSubview(leaf)
        leaf.needsDisplay = false
        ThemeApplier.apply(to: [window])
        #expect(log.value == ["leaf"])
        #expect(leaf.needsDisplay)
    }
}
