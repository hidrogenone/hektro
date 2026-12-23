import Darwin
import Foundation
import Testing
@testable import HidroVibeKit

/// True while the kernel reports `pid` as stopped (what `ps` shows as state T).
private func isStopped(_ pid: pid_t) -> Bool {
    var info = kinfo_proc()
    var length = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&mib, u_int(mib.count), &info, &length, nil, 0) == 0, length > 0 else { return false }
    return Int32(info.kp_proc.p_stat) == SSTOP
}

@Suite("PTYProcess", .serialized)
struct PTYProcessTests {
    let size = PTYSize(cols: 80, rows: 24)

    func spec(_ exe: String, _ args: [String], env: [String: String] = ["PATH": "/usr/bin:/bin"], cwd: String = "/tmp") -> LaunchSpec {
        LaunchSpec(executable: exe, arguments: args, environment: env, cwd: cwd)
    }

    @Test func capturesOutputAndExitZero() async throws {
        let out = OutputCollector(), exit = ExitWaiter()
        let p = try PTYProcess.spawn(spec("/bin/echo", ["hello"]), size: size, onOutput: out.append, onExit: exit.fire)
        #expect(try await exit.wait(timeout: 5) == 0)
        #expect(out.string.contains("hello"))
        #expect(!p.isRunning)
    }

    @Test func propagatesExitCode() async throws {
        let exit = ExitWaiter()
        _ = try PTYProcess.spawn(spec("/bin/sh", ["-c", "exit 3"]), size: size, onOutput: { _ in }, onExit: exit.fire)
        #expect(try await exit.wait(timeout: 5) == 3)
    }

    @Test func runsInRequestedDirectory() async throws {
        let dir = try makeTempDir()
        let out = OutputCollector(), exit = ExitWaiter()
        _ = try PTYProcess.spawn(spec("/bin/pwd", [], cwd: dir.path), size: size, onOutput: out.append, onExit: exit.fire)
        _ = try await exit.wait(timeout: 5)
        #expect(out.string.contains(dir.path))
    }

    @Test func usesExactlyTheGivenEnvironment() async throws {
        let out = OutputCollector(), exit = ExitWaiter()
        _ = try PTYProcess.spawn(spec("/usr/bin/env", [], env: ["HV_X": "1"]), size: size, onOutput: out.append, onExit: exit.fire)
        _ = try await exit.wait(timeout: 5)
        #expect(out.string.contains("HV_X=1"))
        #expect(!out.string.contains("PATH="))
    }

    @Test func forwardsInputAndResize() async throws {
        let out = OutputCollector(), exit = ExitWaiter()
        let p = try PTYProcess.spawn(spec("/bin/sh", ["-c", "read line; echo got:$line; stty size"]),
                                     size: size, onOutput: out.append, onExit: exit.fire)
        p.resize(PTYSize(cols: 100, rows: 30))
        p.write(Array("ping\n".utf8))
        _ = try await exit.wait(timeout: 5)
        #expect(out.string.contains("got:ping"))
        #expect(out.string.contains("30 100"))
    }

    @Test func doesNotLeakParentDescriptors() async throws {
        // Plain open(2) without O_CLOEXEC: only our close loop keeps these out of the child.
        let fds = (0..<6).map { _ in open("/etc/hosts", O_RDONLY) }
        defer { fds.forEach { close($0) } }
        let leaked = fds.last!
        #expect(leaked > 3)
        let out = OutputCollector(), exit = ExitWaiter()
        _ = try PTYProcess.spawn(spec("/bin/ls", ["/dev/fd"]), size: size, onOutput: out.append, onExit: exit.fire)
        _ = try await exit.wait(timeout: 5)
        let listed = out.string.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\r" || $0 == "\t" }).map(String.init)
        #expect(!listed.contains(String(leaked)))
    }

    @Test func terminateSendsHangup() async throws {
        let exit = ExitWaiter()
        let p = try PTYProcess.spawn(spec("/bin/sleep", ["100"]), size: size, onOutput: { _ in }, onExit: exit.fire)
        p.terminate()
        #expect(try await exit.wait(timeout: 3) == 128 + SIGHUP)
    }

    @Test func kill9KillsImmediately() async throws {
        let exit = ExitWaiter()
        let p = try PTYProcess.spawn(spec("/bin/sh", ["-c", "trap '' HUP TERM; while :; do sleep 1; done"]),
                                     size: size, onOutput: { _ in }, onExit: exit.fire)
        p.kill9()
        #expect(try await exit.wait(timeout: 2) == 128 + SIGKILL)
    }

    @Test func terminateEscalatesWhenHangupIsIgnored() async throws {
        let out = OutputCollector(), exit = ExitWaiter()
        let p = try PTYProcess.spawn(spec("/bin/sh", ["-c", "trap '' HUP; echo ready; while :; do sleep 1; done"]),
                                     size: size, onOutput: out.append, onExit: exit.fire)
        try await eventually { out.string.contains("ready") } // the trap is installed
        p.terminate()
        let code = try await exit.wait(timeout: 7)
        #expect(code == 128 + SIGTERM || code == 128 + SIGKILL)
        #expect(kill(p.pid, 0) != 0) // reaped, no zombie
    }

    @Test func deliversLargeOutputCompletely() async throws {
        let out = OutputCollector(), exit = ExitWaiter()
        _ = try PTYProcess.spawn(spec("/bin/sh", ["-c", "head -c 20000000 /dev/zero | tr '\\000' a"]),
                                 size: size, onOutput: out.append, onExit: exit.fire)
        _ = try await exit.wait(timeout: 30)
        #expect(out.count >= 20_000_000)
    }

    @Test func reportsMissingExecutableAs127() async throws {
        let exit = ExitWaiter()
        _ = try PTYProcess.spawn(spec("/nonexistent/claude", []), size: size, onOutput: { _ in }, onExit: exit.fire)
        #expect(try await exit.wait(timeout: 5) == 127)
    }

    // Fix round 1, item 1
    @Test func failsWhenWorkingDirectoryIsMissing() async throws {
        let out = OutputCollector(), exit = ExitWaiter()
        _ = try PTYProcess.spawn(spec("/bin/pwd", [], cwd: "/nonexistent/dir"), size: size, onOutput: out.append, onExit: exit.fire)
        #expect(try await exit.wait(timeout: 5) == 126) // 126 = could not start; 127 stays "not found"
        #expect(out.string.isEmpty) // /bin/pwd must not have run in the app's own cwd
    }

    // Fix round 1, item 2: the escalation timers must not wait behind a busy read queue.
    @Test func terminateKillsAFloodingChildThatIgnoresHangup() async throws {
        let out = OutputCollector(), exit = ExitWaiter()
        let collect = out.append
        let slowOutput: @Sendable (ArraySlice<UInt8>) -> Void = { chunk in
            collect(chunk)
            usleep(3_000) // a consumer that is slower than the producer
        }
        let p = try PTYProcess.spawn(spec("/bin/sh", ["-c", "trap '' HUP; echo ready; exec yes"]),
                                     size: size, onOutput: slowOutput, onExit: exit.fire)
        try await eventually { out.string.contains("ready") }
        p.terminate()
        let code = try await exit.wait(timeout: 7)
        #expect(code == 128 + SIGTERM || code == 128 + SIGKILL)
    }

    // Fix round 1, item 4: the last escalation stage (guards against dropping the 5 s SIGKILL).
    @Test func terminateEscalatesToKillWhenTermIsIgnored() async throws {
        let out = OutputCollector(), exit = ExitWaiter()
        let p = try PTYProcess.spawn(spec("/bin/sh", ["-c", "trap '' HUP TERM; echo ready; while :; do sleep 1; done"]),
                                     size: size, onOutput: out.append, onExit: exit.fire)
        try await eventually { out.string.contains("ready") }
        p.terminate()
        #expect(try await exit.wait(timeout: 8) == 128 + SIGKILL)
    }

    // Fix round 1, item 4: terminate() signals the process group, not just the leader.
    // The leader ignores SIGHUP (so it survives the first stage), the background sleep does not:
    // it can only die promptly if the group got the signal. (If the leader died first, the kernel's
    // own hangup of the foreground group would hide a leader-only kill.)
    @Test func terminateReachesTheWholeProcessGroup() async throws {
        let out = OutputCollector(), exit = ExitWaiter()
        let p = try PTYProcess.spawn(spec("/bin/sh", ["-c", "sleep 100 & echo pid:$!; trap '' HUP; wait"]),
                                     size: size, onOutput: out.append, onExit: exit.fire)
        // utf8, not Character: a PTY ends lines with "\r\n", which is a single Character in Swift.
        try await eventually { out.string.contains("pid:") && out.string.utf8.contains(UInt8(ascii: "\n")) }
        let digits = out.string.drop(while: { $0 != ":" }).dropFirst().prefix(while: { $0.isNumber })
        let sleepPid = try #require(pid_t(String(digits)))
        // Let the shell reach `trap`/`wait`: the signal below must find HUP already ignored there.
        try await Task.sleep(for: .milliseconds(300))
        p.terminate()
        try await eventually(timeout: 1) { kill(sleepPid, 0) != 0 } // well before the 2 s SIGTERM stage
        _ = try await exit.wait(timeout: 7)
        #expect(kill(sleepPid, 0) != 0)
    }

    // On macOS, waitid(WEXITED | WNOWAIT) also returns (CLD_STOPPED) for a
    // child that was only SIGSTOPped. The waiter took that for an exit and blocked in waitpid while
    // holding the lock, so the SIGCONT below waited for that lock forever: Pause, then Resume froze
    // the app. Real PTY on purpose: the console pause tests use fake PTYs and could not see this.
    @Test func resumeAfterStopReturnsPromptlyAndTheChildStillExits() async throws {
        let exit = ExitWaiter()
        let p = try PTYProcess.spawn(spec("/bin/sleep", ["5"]), size: size, onOutput: { _ in }, onExit: exit.fire)
        p.sendSignal(SIGSTOP)
        try await eventually(timeout: 2) { isStopped(p.pid) }
        try await Task.sleep(for: .milliseconds(200)) // the exit waiter has seen the stop by now

        let resumed = ExitWaiter() // used as a thread-safe "returned" flag
        Thread { p.sendSignal(SIGCONT); resumed.fire(0) }.start()
        let returned = (try? await resumed.wait(timeout: 1)) != nil
        // A deadlocked SIGCONT must fail the test, not hang the suite: SIGKILL ends the child, the
        // waiter's waitpid returns, releases the lock and frees the blocked thread.
        if !returned { _ = kill(p.pid, SIGKILL) }
        #expect(returned, "sendSignal(SIGCONT) did not return within 1 s (waiter deadlock)")
        guard returned else { _ = try? await exit.wait(timeout: 3); return }

        try await eventually(timeout: 1) { !isStopped(p.pid) } // SIGCONT reached the child
        #expect(p.isRunning)
        p.terminate()
        #expect(try await exit.wait(timeout: 3) == 128 + SIGHUP)
        #expect(kill(p.pid, 0) != 0) // reaped, no zombie
    }

    // The stop is reported again on every waitid call until someone consumes it. Pausing the
    // same console twice must work the same way (no stale "stopped" report left behind).
    @Test func secondStopAndResumeAlsoReturnPromptly() async throws {
        let exit = ExitWaiter()
        let p = try PTYProcess.spawn(spec("/bin/sleep", ["5"]), size: size, onOutput: { _ in }, onExit: exit.fire)
        for round in 1...2 {
            p.sendSignal(SIGSTOP)
            try await eventually(timeout: 2) { isStopped(p.pid) }
            try await Task.sleep(for: .milliseconds(100))
            let resumed = ExitWaiter()
            Thread { p.sendSignal(SIGCONT); resumed.fire(0) }.start()
            let returned = (try? await resumed.wait(timeout: 1)) != nil
            if !returned { _ = kill(p.pid, SIGKILL) }
            #expect(returned, "round \(round): sendSignal(SIGCONT) did not return within 1 s")
            guard returned else { _ = try? await exit.wait(timeout: 3); return }
            try await eventually(timeout: 1) { !isStopped(p.pid) }
        }
        p.terminate()
        #expect(try await exit.wait(timeout: 3) == 128 + SIGHUP)
    }

    // Fix round 1, item 3: once the child is gone the master descriptor number may be recycled
    // (here by pipes); late calls must not reach it.
    @Test func callsAfterExitDoNotTouchRecycledDescriptors() async throws {
        let exit = ExitWaiter()
        let p = try PTYProcess.spawn(spec("/bin/echo", ["hi"]), size: size, onOutput: { _ in }, onExit: exit.fire)
        _ = try await exit.wait(timeout: 5)
        try await Task.sleep(for: .milliseconds(200)) // the cancel handler has closed the master by now
        var pipes: [(read: Int32, write: Int32)] = []
        defer { pipes.forEach { close($0.read); close($0.write) } }
        for _ in 0..<8 {
            var ends: [Int32] = [0, 0]
            #expect(pipe(&ends) == 0)
            _ = fcntl(ends[0], F_SETFL, fcntl(ends[0], F_GETFL) | O_NONBLOCK)
            pipes.append((ends[0], ends[1]))
        }
        p.write(Array("leak".utf8))
        p.resize(PTYSize(cols: 10, rows: 10))
        p.kill9()
        p.terminate()
        try await Task.sleep(for: .milliseconds(200))
        var byte: UInt8 = 0
        for end in pipes { #expect(read(end.read, &byte, 1) < 0) } // EAGAIN: nothing arrived
    }
}
