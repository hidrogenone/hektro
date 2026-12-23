import AppKit
import HidroVibeKit

#if DEBUG

/// HV_SPIKE_COUNT=20 HV_SPIKE_CMD=claude HV_SPIKE_CWD=~/myproject open -n Hektro.app
/// lays out N live consoles in a grid. Used for the day-1 gate and later perf regressions.
/// HV_SPIKE_ZOOM=1.25 (optional) sets that zoom after the fit and centres on the first card,
/// because pinch cannot be driven by automation. HV_SPIKE_RENDER_HIDDEN=1 keeps the terminals
/// drawing while the window is covered, so a measurement does not depend on window stacking.
@MainActor
enum SpikeHarness {
    static var processes: [PTYProcess] = []

    /// True when the harness will lay out cards (the app then shows the bare board, not the launcher).
    static var isActive: Bool {
        (ProcessInfo.processInfo.environment["HV_SPIKE_COUNT"].flatMap(Int.init) ?? 0) > 0
    }

    static func run(on board: BoardController, environment: [String: String] = ProcessInfo.processInfo.environment) {
        guard let count = environment["HV_SPIKE_COUNT"].flatMap(Int.init), count > 0 else { return }
        let command = environment["HV_SPIKE_CMD"] ?? "claude"
        let cwd = (environment["HV_SPIKE_CWD"] ?? NSHomeDirectory() + "/myproject") as NSString
        var env = environment
        for key in ["CLAUDECODE", "CLAUDE_CODE_CHILD_SESSION", "CLAUDE_CODE_SESSION_ID", "CLAUDE_CODE_ENTRYPOINT", "ANTHROPIC_API_KEY"] {
            env.removeValue(forKey: key)
        }
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        let columns = 5
        let renderHidden = environment["HV_SPIKE_RENDER_HIDDEN"] == "1"
        for index in 0..<count {
            let host = ThemeStore.shared.makeTerminalHost()
            // SwiftTerm stops drawing while the window is occluded; a measurement taken behind
            // another window would then describe a board that renders nothing.
            if renderHidden { host.view.suspendsRenderingWhenNotVisible = false }
            let card = ConsoleCardView(host: host, name: "Spike \(index + 1)", agent: .claude, dotColor: Theme.accent)
            // Without it a title-bar click could not select.
            card.onSelect = { [weak board, weak card] in if let card { board?.select(card) } }
            card.boardFrame = CGRect(x: CGFloat(index % columns) * 680, y: CGFloat(index / columns) * 460, width: 640, height: 420)
            board.add(card)
            // -l -i: read ~/.zshrc too (claude lives in ~/.local/bin, added there). zsh execs a
            // single simple command itself, so HV_SPIKE_CMD must be one command (use sh -c '…' for loops).
            let spec = LaunchSpec(executable: "/bin/zsh", arguments: ["-l", "-i", "-c", command],
                                  environment: env, cwd: cwd.expandingTildeInPath)
            do {
                let process = try PTYProcess.spawn(spec, size: PTYSize(cols: 88, rows: 26),
                                                   onOutput: { [host] bytes in host.feed(bytes) },
                                                   onExit: { [host] code in host.printNotice("exited \(code)") })
                host.onInput = { process.write($0) }
                host.onResize = { process.resize($0) }
                processes.append(process)
            } catch {
                host.printNotice("spawn failed: \(error)")
            }
        }
        let zoom = environment["HV_SPIKE_ZOOM"].flatMap(Double.init)
        // onAppear can run while SwiftUI still has the board at 0×0 (seen when the window state is
        // restored); fitAll derives its zoom from the board's size, so wait for a real one.
        Task { @MainActor in
            var waits = 0
            while board.scrollView.bounds.isEmpty, waits < 250 {
                try? await Task.sleep(for: .milliseconds(20))
                waits += 1
            }
            board.scrollView.fitAll(boardRects: board.cards.map(\.boardFrame))
            if let zoom, let first = board.cards.first {
                board.scrollView.zoom = CGFloat(zoom)
                board.scrollView.boardCenter = CGPoint(x: first.boardFrame.midX, y: first.boardFrame.midY)
            }
        }
    }
}
#else
/// Release: the perf harness is compiled out.
@MainActor
enum SpikeHarness {
    static var isActive: Bool { false }
    static func run(on board: BoardController) {}
}
#endif
