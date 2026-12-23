import Foundation
import Testing
@testable import HidroVibeKit

@Suite("StatusModel")
struct StatusModelTests {
    let now = Date(timeIntervalSince1970: 1_760_000_000)

    func ps(_ state: String, _ kind: String? = nil, _ message: String? = nil) -> StatusEvent {
        .programStatus(ProgramStatusUpdate(state: state, kind: kind, message: message))
    }

    func run(_ agent: AgentKind, _ events: [StatusEvent]) -> StatusModel {
        var model = StatusModel(agent: agent, sessionId: nil)
        for event in events { _ = model.apply(event, now: now) }
        return model
    }

    struct Case: Sendable, CustomTestStringConvertible {
        let label: String
        let agent: AgentKind
        let events: [StatusEvent]
        let expected: ConsoleState
        var testDescription: String { label }
    }

    static let cases: [Case] = [
        Case(label: "claude 7501 working", agent: .claude, events: [.processStarted, .programStatus(.init(state: "working", kind: nil, message: nil))], expected: .working),
        Case(label: "claude 7501 blocked permission", agent: .claude, events: [.programStatus(.init(state: "blocked", kind: "permission", message: "approve Bash"))], expected: .needsYou),
        Case(label: "claude 7501 blocked question", agent: .claude, events: [.programStatus(.init(state: "blocked", kind: "question", message: nil))], expected: .needsYou),
        Case(label: "claude 7501 blocked no kind", agent: .claude, events: [.programStatus(.init(state: "blocked", kind: nil, message: nil))], expected: .needsYou),
        Case(label: "claude 7501 done", agent: .claude, events: [.programStatus(.init(state: "working", kind: nil, message: nil)), .programStatus(.init(state: "done", kind: nil, message: nil))], expected: .ready),
        Case(label: "claude 7501 idle after Esc", agent: .claude, events: [.programStatus(.init(state: "working", kind: nil, message: nil)), .programStatus(.init(state: "idle", kind: nil, message: nil))], expected: .ready),
        Case(label: "claude 7501 error", agent: .claude, events: [.programStatus(.init(state: "error", kind: nil, message: "boom"))], expected: .error),
        Case(label: "claude 7501 cleared keeps state", agent: .claude, events: [.programStatus(.init(state: "working", kind: nil, message: nil)), .programStatus(.init(state: "cleared", kind: nil, message: nil))], expected: .working),
        Case(label: "claude hooks only: prompt", agent: .claude, events: [.hook(HookEvent(name: "UserPromptSubmit"))], expected: .working),
        Case(label: "claude hooks only: permission", agent: .claude, events: [.hook(HookEvent(name: "PermissionRequest", toolName: "Bash"))], expected: .needsYou),
        Case(label: "claude hooks only: notification permission", agent: .claude, events: [.hook(HookEvent(name: "Notification", notificationType: "permission_prompt"))], expected: .needsYou),
        Case(label: "claude hooks only: notification idle ignored", agent: .claude, events: [.hook(HookEvent(name: "UserPromptSubmit")), .hook(HookEvent(name: "Notification", notificationType: "idle_prompt"))], expected: .working),
        Case(label: "claude hooks only: stop", agent: .claude, events: [.hook(HookEvent(name: "UserPromptSubmit")), .hook(HookEvent(name: "Stop"))], expected: .ready),
        Case(label: "claude 7501 overrides late async hook", agent: .claude, events: [.programStatus(.init(state: "done", kind: nil, message: nil)), .hook(HookEvent(name: "UserPromptSubmit"))], expected: .ready),
        Case(label: "claude StopFailure is error even with 7501", agent: .claude, events: [.programStatus(.init(state: "working", kind: nil, message: nil)), .hook(HookEvent(name: "StopFailure", error: "rate_limit"))], expected: .error),
        Case(label: "codex task started", agent: .codex, events: [.codexLog(.taskStarted)], expected: .working),
        Case(label: "codex approval via OSC 9", agent: .codex, events: [.codexLog(.taskStarted), .notification(TerminalNotification(code: 9, text: "Approval requested: rm -rf build"))], expected: .needsYou),
        Case(label: "codex approved tool progresses", agent: .codex, events: [.codexLog(.taskStarted), .notification(TerminalNotification(code: 9, text: "Approval requested: x")), .codexLog(.progress)], expected: .working),
        Case(label: "codex progress while working stays working", agent: .codex, events: [.codexLog(.taskStarted), .codexLog(.progress)], expected: .working),
        Case(label: "codex task complete", agent: .codex, events: [.codexLog(.taskStarted), .codexLog(.taskComplete(lastMessage: "ok"))], expected: .ready),
        Case(label: "codex turn aborted", agent: .codex, events: [.codexLog(.taskStarted), .codexLog(.turnAborted)], expected: .ready),
        Case(label: "codex plan mode prompt via OSC 9 needs you", agent: .codex, events: [.codexLog(.taskStarted), .notification(TerminalNotification(code: 9, text: "Plan mode prompt: Implement this plan?"))], expected: .needsYou),
        Case(label: "codex answered plan question progresses", agent: .codex, events: [.codexLog(.taskStarted), .notification(TerminalNotification(code: 9, text: "Plan mode prompt: Which database?")), .codexLog(.progress)], expected: .working),
        Case(label: "codex turn-complete notification", agent: .codex, events: [.codexLog(.taskStarted), .notification(TerminalNotification(code: 9, text: "Finished the refactor"))], expected: .ready),
        Case(label: "codex future 7501", agent: .codex, events: [.programStatus(.init(state: "blocked", kind: "permission", message: nil))], expected: .needsYou),
        Case(label: "zsh ignores agent events", agent: .zsh, events: [.processStarted, .programStatus(.init(state: "working", kind: nil, message: nil)), .programStatus(.init(state: "blocked", kind: "permission", message: "x")), .codexLog(.taskStarted), .hook(HookEvent(name: "UserPromptSubmit")), .notification(TerminalNotification(code: 9, text: "Approval requested: x"))], expected: .ready),
        Case(label: "claude 7501 blocked auth", agent: .claude, events: [.programStatus(.init(state: "blocked", kind: "auth", message: nil))], expected: .needsYou),
        Case(label: "claude hooks only: elicitation dialog", agent: .claude, events: [.hook(HookEvent(name: "Notification", notificationType: "elicitation_dialog"))], expected: .needsYou),
        Case(label: "claude hooks only: SessionEnd changes nothing", agent: .claude, events: [.hook(HookEvent(name: "UserPromptSubmit")), .hook(HookEvent(name: "SessionEnd"))], expected: .working),
        Case(label: "codex edit approval via OSC 9", agent: .codex, events: [.codexLog(.taskStarted), .notification(TerminalNotification(code: 9, text: "Codex wants to edit src/a.swift"))], expected: .needsYou),
        Case(label: "codex turn summary mentioning permission is not an approval", agent: .codex, events: [.codexLog(.taskStarted), .codexLog(.taskComplete(lastMessage: "x")), .notification(TerminalNotification(code: 9, text: "Fixed the permission check in auth.ts"))], expected: .ready),
        Case(label: "exit overrides everything", agent: .claude, events: [.programStatus(.init(state: "working", kind: nil, message: nil)), .processExited(code: 0)], expected: .exited),
        Case(label: "events after exit are ignored", agent: .claude, events: [.processExited(code: 1), .programStatus(.init(state: "working", kind: nil, message: nil))], expected: .exited),
        Case(label: "restart after exit", agent: .claude, events: [.processExited(code: 1), .processStarted], expected: .ready),
    ]

    @Test(arguments: cases)
    func transitions(_ testCase: Case) {
        #expect(run(testCase.agent, testCase.events).state == testCase.expected)
    }

    @Test func sessionStartUpdatesSessionIdWithoutChangingState() {
        var model = StatusModel(agent: .claude, sessionId: "OLD")
        _ = model.apply(ps("working"), now: now)
        let changed = model.apply(.hook(HookEvent(name: "SessionStart", sessionId: "NEW", source: "clear")), now: now)
        #expect(changed)
        #expect(model.sessionId == "NEW")
        #expect(model.state == .working)
    }

    @Test func codexSessionMetaSetsSessionId() {
        var model = StatusModel(agent: .codex, sessionId: nil)
        _ = model.apply(.codexLog(.sessionMeta(id: "T1", cwd: "/p")), now: now)
        #expect(model.sessionId == "T1")
    }

    @Test func detailsAreUseful() {
        #expect(run(.claude, [ps("blocked", "permission", "approve Bash: ls")]).detail == "approve Bash: ls")
        #expect(run(.claude, [ps("working"), .hook(HookEvent(name: "StopFailure", error: "rate_limit"))]).detail == "rate_limit")
        #expect(run(.claude, [.processExited(code: 127)]).detail == "claude not found on PATH")
        #expect(run(.codex, [.processExited(code: 127)]).detail == "codex not found on PATH")
        #expect(run(.claude, [.processExited(code: 3)]).detail == "exited with code 3")
        let stopped = run(.claude, [ps("working"), .hook(HookEvent(name: "Stop", lastAssistantMessage: "All tests pass"))])
        #expect(stopped.lastAssistantMessage == "All tests pass")
    }

    @Test func turnFinishTimeIsRecorded() {
        #expect(run(.claude, [ps("working"), ps("done")]).lastTurnFinishedAt == now)
        #expect(run(.codex, [.codexLog(.taskStarted), .codexLog(.taskComplete(lastMessage: nil))]).lastTurnFinishedAt == now)
    }

    /// Real texts from codex-rs/tui chatwidget notifications (present in the installed 0.155.1 binary).
    @Test func approvalClassifier() {
        #expect(CodexNotification.isApprovalRequest("Approval requested: rm -rf build"))
        #expect(CodexNotification.isApprovalRequest("Approval requested by github-mcp"))
        #expect(CodexNotification.isApprovalRequest("Codex wants to edit src/main.rs"))
        #expect(CodexNotification.isApprovalRequest("Codex wants to edit 3 files"))
        #expect(CodexNotification.needsUser("Plan mode prompt: Implement this plan?"))
        #expect(CodexNotification.needsUser("Approval requested: rm -rf build"))
        #expect(!CodexNotification.needsUser("Updated the plan mode prompt: docs"))
        #expect(!CodexNotification.needsUser("Finished the refactor"))
        #expect(!CodexNotification.isApprovalRequest("Finished the refactor"))
        #expect(!CodexNotification.isApprovalRequest("Fixed the permission check in auth.ts"))
        #expect(!CodexNotification.isApprovalRequest("Updated approval flow docs"))
        #expect(!CodexNotification.isApprovalRequest("approval requested: lowercase is a reply preview"))
    }
}
