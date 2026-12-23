import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Hook relay", .serialized)
struct HookRelayTests {
    let consoleId = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!

    /// Short socket path: sun_path is limited to 104 bytes.
    func socketPath() -> String { "/tmp/hv-\(UUID().uuidString.prefix(8)).sock" }

    struct HookRun { var exitCode: Int32; var stdout: String; var stderr: String; var seconds: Double }

    func runHook(stdin: String, env: [String: String], args: [String] = ["claude"]) throws -> HookRun {
        let process = Process()
        process.executableURL = try productsDirectory().appendingPathComponent("hv-hook")
        process.arguments = args
        process.environment = env
        let input = Pipe(), output = Pipe(), error = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = error
        let start = Date()
        try process.run()
        input.fileHandleForWriting.write(Data(stdin.utf8))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        return HookRun(exitCode: process.terminationStatus,
                       stdout: String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
                       stderr: String(decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
                       seconds: Date().timeIntervalSince(start))
    }

    /// Like `runHook`, but the stdin pipe is never closed (a hook whose parent keeps stdin open).
    /// Gives up after `limit` seconds and kills the helper so a broken helper fails instead of hanging the suite.
    func runHookKeepingStdinOpen(stdin: String, env: [String: String], args: [String] = ["claude"], limit: TimeInterval = 3) throws -> (run: HookRun, timedOut: Bool) {
        let process = Process()
        process.executableURL = try productsDirectory().appendingPathComponent("hv-hook")
        process.arguments = args
        process.environment = env
        let input = Pipe(), output = Pipe(), error = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = error
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        let start = Date()
        try process.run()
        input.fileHandleForWriting.write(Data(stdin.utf8))
        let timedOut = exited.wait(timeout: .now() + limit) == .timedOut
        let seconds = Date().timeIntervalSince(start)
        if timedOut { process.terminate(); process.waitUntilExit() }
        try? input.fileHandleForWriting.close()
        return (HookRun(exitCode: process.terminationStatus,
                        stdout: String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
                        stderr: String(decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
                        seconds: seconds), timedOut)
    }

    /// Like `runHook` (stdin written then closed), but gives up after `limit` seconds and kills the helper,
    /// so a helper that loops fails the test instead of hanging the suite.
    func runHookBounded(stdin: String, env: [String: String], args: [String] = ["claude"], limit: TimeInterval = 3) throws -> (run: HookRun, timedOut: Bool) {
        let process = Process()
        process.executableURL = try productsDirectory().appendingPathComponent("hv-hook")
        process.arguments = args
        process.environment = env
        let input = Pipe(), output = Pipe(), error = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = error
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        let start = Date()
        try process.run()
        input.fileHandleForWriting.write(Data(stdin.utf8))
        try input.fileHandleForWriting.close()
        let timedOut = exited.wait(timeout: .now() + limit) == .timedOut
        let seconds = Date().timeIntervalSince(start)
        if timedOut { process.terminate(); process.waitUntilExit() }
        return (HookRun(exitCode: process.terminationStatus,
                        stdout: String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
                        stderr: String(decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
                        seconds: seconds), timedOut)
    }

    /// A bare client connection (no hv-hook): lets a test misbehave on the wire.
    func connectRaw(_ path: String) -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return -1 }
        var noSigpipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigpipe, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in raw.copyBytes(from: bytes); raw[bytes.count] = 0 }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        if result != 0 { close(fd); return -1 }
        return fd
    }

    @discardableResult
    func writeAll(_ fd: Int32, _ bytes: [UInt8]) -> Bool {
        var offset = 0
        while offset < bytes.count {
            let n = bytes[offset...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            if n <= 0 { return false }
            offset += n
        }
        return true
    }

    func frame(_ json: String) -> [UInt8] {
        let body = Array(json.utf8)
        return withUnsafeBytes(of: UInt32(body.count).bigEndian) { Array($0) } + body
    }

    func stopEnvelope(name: String = "Stop") -> String {
        #"{"v":1,"consoleId":"6F9619FF-8B86-D011-B42D-00C04FC964FF","agent":"claude","payload":{"hook_event_name":"\#(name)"}}"#
    }

    /// True once the peer has closed its end (read returns 0).
    func peerClosed(_ fd: Int32) -> Bool {
        var pollFd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&pollFd, 1, 0) > 0 else { return false }
        var byte: UInt8 = 0
        return read(fd, &byte, 1) == 0
    }

    @Test func forwardsPayloadToServer() async throws {
        let path = socketPath()
        let received = Box<[HookMessage]>([])
        let lock = NSLock()
        let server = HookRelayServer(socketPath: path) { message in lock.withLock { received.value.append(message) } }
        try server.start()
        defer { server.stop() }

        let payload = #"{"hook_event_name":"Notification","session_id":"S1","notification_type":"permission_prompt","message":"Claude needs your permission"}"#
        let run = try runHook(stdin: payload + "\n", env: ["HIDROVIBE_CONSOLE_ID": consoleId.uuidString, "HIDROVIBE_SOCKET": path])
        #expect(run.exitCode == 0)
        #expect(run.stdout.isEmpty && run.stderr.isEmpty)
        try await eventually { lock.withLock { !received.value.isEmpty } }
        let message = lock.withLock { received.value[0] }
        #expect(message.consoleId == consoleId)
        #expect(message.agent == "claude")
        #expect(message.event == HookEvent(name: "Notification", sessionId: "S1", notificationType: "permission_prompt",
                                           toolName: nil, lastAssistantMessage: nil, error: nil, source: nil,
                                           message: "Claude needs your permission"))
    }

    @Test func hookHelperIsSilentOnBadInput() async throws {
        let path = socketPath()
        let received = Box<Int>(0)
        let lock = NSLock()
        let server = HookRelayServer(socketPath: path) { _ in lock.withLock { received.value += 1 } }
        try server.start()
        defer { server.stop() }
        let env = ["HIDROVIBE_CONSOLE_ID": consoleId.uuidString, "HIDROVIBE_SOCKET": path]

        for (stdin, environment, args) in [
            ("not json at all", env, ["claude"]),
            ("", env, ["claude"]),
            (#"{"hook_event_name":"Stop"}"#, [String: String](), ["claude"]),                 // no env
            // Injection: a valid UUID followed by JSON that would still parse if the helper spliced it into the envelope.
            (#"{"hook_event_name":"Stop"}"#, ["HIDROVIBE_CONSOLE_ID": #"6F9619FF-8B86-D011-B42D-00C04FC964FF","x":""#, "HIDROVIBE_SOCKET": path], ["claude"]),
            (#"{"hook_event_name":"Stop"}"#, env, ["CLAUDE"]),                                 // bad agent arg
        ] {
            let run = try runHook(stdin: stdin, env: environment, args: args)
            #expect(run.exitCode == 0)
            #expect(run.stdout.isEmpty)
            #expect(run.stderr.isEmpty)
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(lock.withLock { received.value } == 0)
    }

    // S3 defence in depth: a console of an instance without a relay has no (or an empty) socket.
    @Test func hookHelperIsSilentWithoutASocket() throws {
        for env in [["HIDROVIBE_CONSOLE_ID": consoleId.uuidString],
                    ["HIDROVIBE_CONSOLE_ID": consoleId.uuidString, "HIDROVIBE_SOCKET": ""]] {
            let run = try runHook(stdin: #"{"hook_event_name":"SessionStart","session_id":"S1"}"#, env: env)
            #expect(run.exitCode == 0)
            #expect(run.stdout.isEmpty && run.stderr.isEmpty)
            #expect(run.seconds < 0.3)
        }
    }

    @Test func helperExitsFastWhenAppIsNotRunning() throws {
        var times: [Double] = []
        for _ in 0..<5 {
            let run = try runHook(stdin: #"{"hook_event_name":"Stop"}"#,
                                  env: ["HIDROVIBE_CONSOLE_ID": consoleId.uuidString, "HIDROVIBE_SOCKET": "/tmp/hv-missing.sock"])
            #expect(run.exitCode == 0)
            #expect(run.stdout.isEmpty && run.stderr.isEmpty)
            times.append(run.seconds)
        }
        // Process launch included; the helper itself must not wait for anything.
        #expect(times.sorted()[2] < 0.05)
    }

    @Test func hookHelperIsBuiltNextToTheTests() throws {
        let helper = try productsDirectory().appendingPathComponent("hv-hook").path
        #expect(FileManager.default.isExecutableFile(atPath: helper), "missing \(helper)")
    }

    @Test func decoderReadsEveryFieldWeUse() throws {
        let json = #"{"v":1,"consoleId":"6F9619FF-8B86-D011-B42D-00C04FC964FF","agent":"claude","payload":{"hook_event_name":"StopFailure","session_id":"S2","error":"rate_limit","last_assistant_message":"done","tool_name":"Bash","source":"clear"}}"#
        let message = try #require(HookMessageDecoder.decode(Data(json.utf8)))
        #expect(message.event.name == "StopFailure")
        #expect(message.event.error == "rate_limit")
        #expect(message.event.lastAssistantMessage == "done")
        #expect(message.event.toolName == "Bash")
        #expect(message.event.source == "clear")
        #expect(HookMessageDecoder.decode(Data(#"{"v":1,"consoleId":"6F9619FF-8B86-D011-B42D-00C04FC964FF","agent":"claude","payload":null}"#.utf8)) == nil)
    }

    @Test func decoderOnlyAcceptsWireVersionOne() {
        let payload = #""consoleId":"6F9619FF-8B86-D011-B42D-00C04FC964FF","agent":"claude","payload":{"hook_event_name":"Stop"}"#
        #expect(HookMessageDecoder.decode(Data(#"{"v":1,\#(payload)}"#.utf8)) != nil)
        #expect(HookMessageDecoder.decode(Data(#"{"v":2,\#(payload)}"#.utf8)) == nil)
        #expect(HookMessageDecoder.decode(Data(#"{"v":"1",\#(payload)}"#.utf8)) == nil)
        #expect(HookMessageDecoder.decode(Data(#"{\#(payload)}"#.utf8)) == nil)
    }

    @Test func settingsFileHasHooksAndTheStatusLine() throws {
        let data = try ClaudeHookSettings.json(hookBinaryPath: "/Apps/Hidro Vibe.app/Contents/Helpers/hv-hook",
                                               ownerStatusLine: OwnerStatusLine(command: "claude-hud", padding: 0, refreshInterval: 30))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        // Hooks plus statusLine, nothing else (any other key would override the user's settings).
        #expect(Set(object.keys) == ["hooks", "statusLine"])
        let statusLine = try #require(object["statusLine"] as? [String: Any])
        #expect(statusLine["command"] as? String == "'/Apps/Hidro Vibe.app/Contents/Helpers/hv-hook' claude statusline")
        #expect(statusLine["type"] as? String == "command")
        #expect(statusLine["padding"] as? Int == 0)
        #expect(statusLine["refreshInterval"] as? Int == 30)
        // The user's command never goes in the shared file: it reaches each console in its environment.
        #expect(!String(decoding: data, as: UTF8.self).contains("claude-hud"))
        let hooks = try #require(object["hooks"] as? [String: Any])
        // A literal list, not the production constant.
        #expect(Set(hooks.keys) == ["SessionStart", "UserPromptSubmit", "PermissionRequest", "Notification",
                                    "Stop", "StopFailure", "SessionEnd"])
        func handler(_ event: String) throws -> [String: Any] {
            let groups = try #require(hooks[event] as? [[String: Any]])
            let inner = try #require(groups.first?["hooks"] as? [[String: Any]])
            return try #require(inner.first)
        }
        #expect(try handler("Stop")["command"] as? String == "'/Apps/Hidro Vibe.app/Contents/Helpers/hv-hook' claude")
        #expect(try handler("Stop")["async"] as? Bool == true)
        #expect(try handler("SessionStart")["async"] == nil)
        for event in ["SessionStart", "UserPromptSubmit", "PermissionRequest", "Notification", "Stop", "StopFailure", "SessionEnd"] {
            let entry = try handler(event)
            #expect(entry["type"] as? String == "command", "\(event)")
            #expect(entry["command"] as? String == "'/Apps/Hidro Vibe.app/Contents/Helpers/hv-hook' claude", "\(event)")
            if event == "SessionStart" {
                #expect(entry["async"] == nil, "\(event) must stay synchronous to deliver the session id")
            } else {
                #expect(entry["async"] as? Bool == true, "\(event)")
            }
        }
    }

    @Test func settingsFileIsWrittenWithItsParentFolders() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("a/b/Application Support/claude-settings.json")
        let binary = "/Apps/Hidro Vibe.app/Contents/Helpers/hv-hook"
        try ClaudeHookSettings.write(to: url, hookBinaryPath: binary)
        #expect(try Data(contentsOf: url) == ClaudeHookSettings.json(hookBinaryPath: binary))
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(Set(object.keys) == ["hooks", "statusLine"])
        // Writing again replaces the file (the path changes when the app moves).
        try ClaudeHookSettings.write(to: url, hookBinaryPath: "/other/hv-hook")
        let rewritten = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let stop = try #require((((rewritten["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]])?.first?["hooks"] as? [[String: Any]])?.first)
        #expect(stop["command"] as? String == "'/other/hv-hook' claude")
    }

    // Fix round 1, I2: a client that never finishes its frame must not delay real hooks.
    @Test func silentClientsDoNotDelayRealEvents() async throws {
        let path = socketPath()
        let arrival = Box<Date?>(nil)
        let lock = NSLock()
        let server = HookRelayServer(socketPath: path) { _ in lock.withLock { arrival.value = Date() } }
        try server.start()
        defer { server.stop() }
        let silent = (0..<3).map { _ in connectRaw(path) }
        defer { silent.forEach { if $0 >= 0 { close($0) } } }
        #expect(silent.allSatisfy { $0 >= 0 })

        let start = Date()
        let run = try runHook(stdin: #"{"hook_event_name":"Stop"}"#,
                              env: ["HIDROVIBE_CONSOLE_ID": consoleId.uuidString, "HIDROVIBE_SOCKET": path])
        #expect(run.exitCode == 0)
        try await eventually(timeout: 2) { lock.withLock { arrival.value != nil } }
        let delay = try #require(lock.withLock { arrival.value }).timeIntervalSince(start)
        #expect(delay < 0.3, "real event took \(delay) s behind silent clients")
    }

    // Fix round 1, I2: the deadline covers the whole frame, so trickling bytes cannot keep a connection alive.
    @Test func trickleClientIsCutOffAtTheFrameDeadline() async throws {
        let path = socketPath()
        let server = HookRelayServer(socketPath: path) { _ in }
        try server.start()
        defer { server.stop() }
        let fd = connectRaw(path)
        try #require(fd >= 0)
        defer { close(fd) }
        writeAll(fd, [0, 0, 1, 0]) // header: a 256-byte frame that never completes
        let start = Date()
        var closedAfter: Double?
        while Date().timeIntervalSince(start) < 1.5 {
            if peerClosed(fd) { closedAfter = Date().timeIntervalSince(start); break }
            writeAll(fd, [0x20]) // one byte every 50 ms
            try await Task.sleep(for: .milliseconds(50))
        }
        let seconds = try #require(closedAfter, "server never hung up on a trickling client")
        #expect(seconds < 0.6)
    }

    // Fix round 1, I3: no deadline on stdin let a hook with stdin left open live forever.
    @Test func helperExitsEvenIfStdinStaysOpen() throws {
        let (run, timedOut) = try runHookKeepingStdinOpen(
            stdin: #"{"hook_event_name":"Stop"}"#,
            env: ["HIDROVIBE_CONSOLE_ID": consoleId.uuidString, "HIDROVIBE_SOCKET": "/tmp/hv-missing.sock"])
        #expect(!timedOut, "helper still running after 3 s with stdin open")
        #expect(run.exitCode == 0)
        #expect(run.stdout.isEmpty && run.stderr.isEmpty)
        #expect(run.seconds < 0.4, "took \(run.seconds) s")
    }

    // Fix round 1, I3: one write() was cut short and the frame dropped when the reader was slow.
    @Test func largePayloadReachesABusyButReadingServer() async throws {
        let path = socketPath()
        let received = Box<[HookMessage]>([])
        let lock = NSLock()
        let server = HookRelayServer(socketPath: path) { message in
            lock.withLock { received.value.append(message) }
            Thread.sleep(forTimeInterval: 0.1) // a slow consumer
        }
        try server.start()
        defer { server.stop() }
        let idle = (0..<2).map { _ in connectRaw(path) } // clients that connect and say nothing
        defer { idle.forEach { if $0 >= 0 { close($0) } } }
        let env = ["HIDROVIBE_CONSOLE_ID": consoleId.uuidString, "HIDROVIBE_SOCKET": path]

        let filler = String(repeating: "x", count: 64 * 1024)
        _ = try runHook(stdin: #"{"hook_event_name":"Stop"}"#, env: env)
        let run = try runHook(stdin: #"{"hook_event_name":"Notification","message":"\#(filler)"}"#, env: env)
        #expect(run.exitCode == 0)
        try await eventually(timeout: 3) { lock.withLock { received.value.count == 2 } }
        let big = lock.withLock { received.value[1] }
        #expect(big.event.name == "Notification")
        #expect(big.event.message == filler)
    }

    // Fix round 1, I4
    @Test func secondServerOnTheSamePathIsRefused() async throws {
        let path = socketPath()
        let first = Box<Int>(0)
        let lock = NSLock()
        let a = HookRelayServer(socketPath: path) { _ in lock.withLock { first.value += 1 } }
        try a.start()
        let b = HookRelayServer(socketPath: path) { _ in }
        #expect(throws: HookRelayServer.ServerError.alreadyRunning) { try b.start() }
        b.stop() // never started: must leave A's socket alone
        #expect(FileManager.default.fileExists(atPath: path))
        let run = try runHook(stdin: #"{"hook_event_name":"Stop"}"#,
                              env: ["HIDROVIBE_CONSOLE_ID": consoleId.uuidString, "HIDROVIBE_SOCKET": path])
        #expect(run.exitCode == 0)
        try await eventually { lock.withLock { first.value == 1 } }
        a.stop()
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test func staleSocketFileIsReplaced() async throws {
        let path = socketPath()
        // A socket file nobody listens on, as left behind by a crashed run.
        let stale = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in raw.copyBytes(from: bytes); raw[bytes.count] = 0 }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(stale, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        close(stale)
        try #require(bound == 0)
        #expect(FileManager.default.fileExists(atPath: path))

        let got = Box<Int>(0)
        let lock = NSLock()
        let server = HookRelayServer(socketPath: path) { _ in lock.withLock { got.value += 1 } }
        try server.start()
        defer { server.stop() }
        _ = try runHook(stdin: #"{"hook_event_name":"Stop"}"#,
                        env: ["HIDROVIBE_CONSOLE_ID": consoleId.uuidString, "HIDROVIBE_SOCKET": path])
        try await eventually { lock.withLock { got.value == 1 } }
    }

    @Test func stoppingAnOldServerLeavesTheSocketOfItsReplacement() async throws {
        let path = socketPath()
        let a = HookRelayServer(socketPath: path) { _ in }
        try a.start()
        unlink(path) // the file is replaced behind A's back
        let got = Box<Int>(0)
        let lock = NSLock()
        let d = HookRelayServer(socketPath: path) { _ in lock.withLock { got.value += 1 } }
        try d.start()
        a.stop()
        #expect(FileManager.default.fileExists(atPath: path), "A.stop() deleted D's socket")
        _ = try runHook(stdin: #"{"hook_event_name":"Stop"}"#,
                        env: ["HIDROVIBE_CONSOLE_ID": consoleId.uuidString, "HIDROVIBE_SOCKET": path])
        try await eventually { lock.withLock { got.value == 1 } }
        d.stop()
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    // Fix round 1, I1: nothing is delivered once stop() has returned.
    @Test func nothingIsDeliveredAfterStopReturns() async throws {
        let path = socketPath()
        let delivered = Box<Int>(0)
        let lock = NSLock()
        let server = HookRelayServer(socketPath: path) { _ in
            Thread.sleep(forTimeInterval: 0.1)
            lock.withLock { delivered.value += 1 }
        }
        try server.start()
        for _ in 0..<5 {
            let fd = connectRaw(path)
            try #require(fd >= 0)
            writeAll(fd, frame(stopEnvelope()))
            close(fd)
        }
        try await eventually { lock.withLock { delivered.value >= 1 } }
        server.stop()
        let atStop = lock.withLock { delivered.value }
        try await Task.sleep(for: .milliseconds(700))
        #expect(lock.withLock { delivered.value } == atStop, "onMessage ran after stop() returned")
    }

    @Test func statusLineModeForwardsAndRunsTheOwnersLine() async throws {
        let path = socketPath()
        let lock = NSLock()
        let statuses = Box<[StatusLineMessage]>([])
        let hooks = Box<Int>(0)
        let server = HookRelayServer(socketPath: path, onMessage: { _ in lock.withLock { hooks.value += 1 } },
                                     onStatus: { message in lock.withLock { statuses.value.append(message) } })
        try server.start()
        defer { server.stop() }
        let payload = #"{"session_id":"S1","rate_limits":{"five_hour":{"used_percentage":42,"resets_at":1792100400}}}"#
        let run = try runHook(stdin: payload, env: ["PATH": "/usr/bin:/bin", "HIDROVIBE_CONSOLE_ID": consoleId.uuidString,
                                                    "HIDROVIBE_SOCKET": path, "HIDROVIBE_STATUSLINE_COMMAND": "printf 'owner:'; cat"],
                              args: ["claude", "statusline"])
        #expect(run.exitCode == 0)
        #expect(run.stdout == "owner:" + payload)
        try await eventually { lock.withLock { !statuses.value.isEmpty } }
        let message = lock.withLock { statuses.value[0] }
        #expect(message.consoleId == consoleId)
        #expect(message.snapshot.fiveHour?.percent == 42)
        #expect(lock.withLock { hooks.value } == 0)
    }

    @Test func statusLineModeWithoutARelayStillRunsTheOwnersLine() throws {
        let payload = #"{"session_id":"S1"}"#
        let bare = try runHook(stdin: payload, env: ["PATH": "/usr/bin:/bin", "HIDROVIBE_STATUSLINE_COMMAND": "cat"],
                               args: ["claude", "statusline"])
        #expect(bare.exitCode == 0)
        #expect(bare.stdout == payload)
        let dead = try runHook(stdin: payload, env: ["PATH": "/usr/bin:/bin", "HIDROVIBE_CONSOLE_ID": consoleId.uuidString,
                                                     "HIDROVIBE_SOCKET": socketPath(), "HIDROVIBE_STATUSLINE_COMMAND": "cat"],
                               args: ["claude", "statusline"])
        #expect(dead.stdout == payload)
        #expect(dead.exitCode == 0)
    }

    @Test func statusLineModeWithoutAnOwnerCommandPrintsNothing() throws {
        let run = try runHook(stdin: #"{"a":1}"#, env: ["PATH": "/usr/bin:/bin"], args: ["claude", "statusline"])
        #expect(run.exitCode == 0)
        #expect(run.stdout.isEmpty && run.stderr.isEmpty)
    }

    @Test func theOwnersLineMayOutliveTheHookBudget() throws {
        let run = try runHook(stdin: "{}", env: ["PATH": "/usr/bin:/bin", "HIDROVIBE_STATUSLINE_COMMAND": "sleep 0.6; printf done"],
                              args: ["claude", "statusline"])
        #expect(run.exitCode == 0)
        #expect(run.stdout == "done")
        #expect(run.seconds >= 0.6)
    }

    @Test func theOwnersLineSeesTheConsoleEnvironmentAndItsOwnExitCode() throws {
        let run = try runHook(stdin: "{}", env: ["PATH": "/usr/bin:/bin", "HIDROVIBE_CONSOLE_ID": consoleId.uuidString,
                                                 "HIDROVIBE_STATUSLINE_COMMAND": #"printf "%s" "$HIDROVIBE_CONSOLE_ID"; exit 3"#],
                              args: ["claude", "statusline"])
        #expect(run.stdout == consoleId.uuidString)
        #expect(run.exitCode == 3) // exec: Claude sees the owner's command's own status
    }

    @Test func bigPayloadReachesTheOwnersLineWhole() throws {
        let payload = #"{"pad":""# + String(repeating: "x", count: 300_000) + #""}"#
        let run = try runHook(stdin: payload, env: ["PATH": "/usr/bin:/bin", "HIDROVIBE_STATUSLINE_COMMAND": "wc -c | tr -d ' '"],
                              args: ["claude", "statusline"])
        #expect(run.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == String(payload.utf8.count))
    }

    @Test func hookModeNeverRunsTheOwnersLine() async throws {
        let path = socketPath()
        let lock = NSLock()
        let hooks = Box<Int>(0)
        let server = HookRelayServer(socketPath: path) { _ in lock.withLock { hooks.value += 1 } }
        try server.start()
        defer { server.stop() }
        let run = try runHook(stdin: #"{"hook_event_name":"Stop"}"#,
                              env: ["PATH": "/usr/bin:/bin", "HIDROVIBE_CONSOLE_ID": consoleId.uuidString,
                                    "HIDROVIBE_SOCKET": path, "HIDROVIBE_STATUSLINE_COMMAND": "printf leaked"])
        #expect(run.exitCode == 0)
        #expect(run.stdout.isEmpty)
        try await eventually { lock.withLock { hooks.value == 1 } }
    }

    @Test func statusLineModeGivesUpWhenStdinStaysOpen() throws {
        for _ in 0..<5 {
            let (run, timedOut) = try runHookKeepingStdinOpen(
                stdin: #"{"a":1}"#, env: ["PATH": "/usr/bin:/bin", "HIDROVIBE_STATUSLINE_COMMAND": "printf ran"],
                args: ["claude", "statusline"])
            #expect(!timedOut)
            #expect(run.exitCode == 0)
            #expect(run.stdout.isEmpty)
            #expect(run.seconds < 1)
        }
    }

    // Final review: the user's command inherits HIDROVIBE_STATUSLINE_COMMAND, so a status line that calls hv-hook
    // itself re-ran forever (~4000 passes/s). The command is removed from the environment before the exec.
    @Test func aStatusLineThatCallsHvHookItselfEnds() throws {
        let helper = try productsDirectory().appendingPathComponent("hv-hook").path
        let (run, timedOut) = try runHookBounded(
            stdin: "{}",
            env: ["PATH": "/usr/bin:/bin",
                  "HIDROVIBE_STATUSLINE_COMMAND": "\(AgentLauncher.shellQuote(helper)) claude statusline; printf after"],
            args: ["claude", "statusline"])
        #expect(!timedOut, "the status line is still looping after 3 s")
        #expect(run.exitCode == 0)
        #expect(run.stdout == "after")
        #expect(run.seconds < 2)
    }
}
