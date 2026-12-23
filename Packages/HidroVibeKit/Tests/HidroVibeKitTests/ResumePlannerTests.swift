import Foundation
import Testing
@testable import HidroVibeKit

@Suite("ResumePlanner")
struct ResumePlannerTests {
    func console(_ agent: AgentKind, _ session: String?, resume: String? = nil) -> ConsoleRecord {
        ConsoleRecord(id: UUID(), agent: agent, name: "x", colorDot: "#fff", frame: BoardRect(x: 0, y: 0, w: 1, h: 1),
                      cwd: "/p", sessionId: session, permissionMode: nil, createdAt: Date(), lastState: .ready,
                      resumeSessionId: resume)
    }

    /// Sessions S1/T1/OLD have transcripts; fresh sessions F* do not.
    let exists: (AgentKind, String) -> Bool = { _, id in ["S1", "T1", "OLD"].contains(id) }

    @Test func offersOnlyAgentsWithARealTranscript() {
        var ws = Workspace.new(name: "W", projectPath: "/p")
        let claude = console(.claude, "S1"), codex = console(.codex, "T1")
        ws.consoles = [claude, codex, console(.claude, "F-EMPTY"), console(.claude, nil), console(.zsh, nil)]
        #expect(ResumePlanner.offers(for: ws, hasTranscript: exists) == [claude.id: "S1", codex.id: "T1"])
    }

    @Test func thePersistedTargetBeatsTheFreshSession() {
        // After one ignored relaunch: sessionId is the empty fresh one, the offer is still OLD.
        #expect(ResumePlanner.offer(for: console(.claude, "F1", resume: "OLD"), hasTranscript: exists) == "OLD")
        #expect(ResumePlanner.offer(for: console(.codex, nil, resume: "T1"), hasTranscript: exists) == "T1")
    }

    @Test func aTargetWhoseTranscriptIsGoneFallsBackToTheCurrentSession() {
        #expect(ResumePlanner.offer(for: console(.claude, "S1", resume: "PURGED"), hasTranscript: exists) == "S1")
        #expect(ResumePlanner.offer(for: console(.claude, "F1", resume: "PURGED"), hasTranscript: exists) == nil)
    }

    @Test func ignoringTheOfferTwiceStillOffersTheOriginal() {
        // Launch 1: S1 is offered and persisted as the target; the console restarts fresh as F1.
        var record = console(.claude, "S1")
        let first = ResumePlanner.offer(for: record, hasTranscript: exists)
        record.resumeSessionId = first
        record.sessionId = "F1"
        // Launch 2: still S1. Launch 3 after another fresh start: still S1.
        #expect(ResumePlanner.offer(for: record, hasTranscript: exists) == "S1")
        record.sessionId = "F2"
        #expect(ResumePlanner.offer(for: record, hasTranscript: exists) == "S1")
    }

    @Test func bannerCopyIsExact() {
        #expect(ResumePlanner.restoredBanner(for: .claude) == "Starting Claude Code with your conversation…")
        #expect(ResumePlanner.restoredBanner(for: .codex) == "Starting Codex with your conversation…")
        #expect(ResumePlanner.restoredBanner(for: .zsh) == nil)
    }

    /// Typing answers "No" to a visible offer AND to a target left behind by a failed resume (no toast
    /// then): otherwise the failed id outranks the session the user really worked in at the next launch.
    @Test func typingDeclinesAPendingOfferOrALeftoverTarget() {
        #expect(!ResumePlanner.shouldDeclineOnTyping(hasPendingOffer: false, resumeTarget: nil))
        #expect(ResumePlanner.shouldDeclineOnTyping(hasPendingOffer: true, resumeTarget: nil))
        #expect(ResumePlanner.shouldDeclineOnTyping(hasPendingOffer: false, resumeTarget: "FAILED"))
        #expect(ResumePlanner.shouldDeclineOnTyping(hasPendingOffer: true, resumeTarget: "S1"))
    }

    @Test func globalPromptCopy() {
        #expect(ResumePlanner.globalPrompt(count: 8) == "8 consoles can resume their conversation")
        #expect(ResumePlanner.globalPrompt(count: 1) == "1 console can resume its conversation")
    }
}
