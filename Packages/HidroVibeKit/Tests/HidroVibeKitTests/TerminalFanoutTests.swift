import AppKit
import Testing
@testable import HidroVibeKit

/// Settings sliders and steppers must not re-grid every console on every tick.
@MainActor
@Suite("TerminalFanout", .serialized)
struct TerminalFanoutTests {
    func appearance(mode: AppearanceMode = .dark, _ edit: (inout TerminalPrefs) -> Void = { _ in }) -> TerminalAppearance {
        var appearancePrefs = AppearancePrefs()
        appearancePrefs.mode = mode
        var terminalPrefs = TerminalPrefs()
        edit(&terminalPrefs)
        return TerminalAppearance(resolved: ThemeResolver.resolve(appearancePrefs, systemIsDark: true), prefs: terminalPrefs)
    }

    func sizedHost() -> TerminalHost {
        let host = TerminalHost()
        host.view.frame = CGRect(x: 0, y: 0, width: 640, height: 400)
        return host
    }

    @Test func previewFollowsEveryTickConsolesRegridOnceWhenItSettles() async throws {
        let fanout = TerminalFanout(.standard, settle: .milliseconds(120))
        let console = sizedHost(), preview = sizedHost()
        fanout.register(console)
        fanout.register(preview, preview: true)
        let resizes = Box<Int>(0)
        console.onResize = { _ in resizes.value += 1 }
        for size in 13...20 { fanout.apply(appearance { $0.fontSize = Double(size) }) }
        #expect(preview.appearance?.fontSize == 20)
        #expect(console.appearance?.fontSize == 12, "consoles wait until the stepper settles")
        #expect(fanout.isSettling)
        try await eventuallyMain { console.appearance?.fontSize == 20 }
        try await Task.sleep(for: .milliseconds(150))
        #expect(resizes.value == 1, "eight steps, one re-grid")
        #expect(!fanout.isSettling)
        #expect(fanout.consoleAppearance == fanout.latest)
    }

    @Test func coloursAndCursorReachConsolesAtOnce() {
        let fanout = TerminalFanout(.standard)
        let console = sizedHost()
        fanout.register(console)
        let light = appearance(mode: .light) { $0.cursor = .bar }
        fanout.apply(light)
        #expect(console.appearance == light)
        #expect(!fanout.isSettling)
    }

    @Test func aColourChangeDuringASettleRidesAlongWithTheRegrid() async throws {
        let fanout = TerminalFanout(.standard, settle: .milliseconds(120))
        let console = sizedHost()
        fanout.register(console)
        fanout.apply(appearance { $0.lineSpacing = 1.3 })
        let lightAndSpaced = appearance(mode: .light) { $0.lineSpacing = 1.3 }
        fanout.apply(lightAndSpaced)
        #expect(console.appearance == .standard)
        try await eventuallyMain { console.appearance == lightAndSpaced }
    }

    @Test func flushAppliesAtOnce() {
        let fanout = TerminalFanout(.standard)
        let console = sizedHost()
        fanout.register(console)
        let bigger = appearance { $0.fontSize = 18 }
        fanout.apply(bigger)
        #expect(console.appearance == .standard)
        fanout.flush()
        #expect(console.appearance == bigger)
        #expect(!fanout.isSettling)
    }

    @Test func aNewConsoleGetsTheLatestLook() {
        let fanout = TerminalFanout(.standard)
        let bigger = appearance { $0.fontSize = 18 }
        fanout.apply(bigger)
        let console = sizedHost()
        fanout.register(console)
        #expect(console.appearance == bigger)
    }
}
