import Foundation
import Testing
@testable import HidroVibeKit

@Suite("ResumeFailureDetector")
struct ResumeFailureDetectorTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let phrase = Array("No conversation found with session ID: S1\r\n".utf8)[...]

    @Test func claudeNeedsBothThePhraseAndANonZeroExitInsideTheWindow() {
        let detector = ResumeFailureDetector(active: true, sessionId: "S1", window: 8, now: t0)
        detector.observe(phrase, now: t0.addingTimeInterval(1))
        #expect(detector.isResumeFailure(agent: .claude, exitCode: 1, now: t0.addingTimeInterval(2)))
        #expect(!detector.isResumeFailure(agent: .claude, exitCode: 1, now: t0.addingTimeInterval(2))) // once
    }

    @Test func phraseWithoutExitOrWithZeroExitIsNotAFailure() {
        let detector = ResumeFailureDetector(active: true, sessionId: "S1", window: 8, now: t0)
        detector.observe(phrase, now: t0.addingTimeInterval(1))
        #expect(!detector.isResumeFailure(agent: .claude, exitCode: 0, now: t0.addingTimeInterval(2)))
    }

    @Test func claudeExitWithoutThePhraseIsNotAFailure() {
        let detector = ResumeFailureDetector(active: true, sessionId: "S1", window: 8, now: t0)
        #expect(!detector.isResumeFailure(agent: .claude, exitCode: 1, now: t0.addingTimeInterval(2)))
    }

    @Test func nothingCountsAfterTheWindow() {
        let detector = ResumeFailureDetector(active: true, sessionId: "S1", window: 8, now: t0)
        detector.observe(phrase, now: t0.addingTimeInterval(9))
        #expect(!detector.isResumeFailure(agent: .claude, exitCode: 1, now: t0.addingTimeInterval(9)))
        #expect(!detector.isResumeFailure(agent: .codex, exitCode: 1, now: t0.addingTimeInterval(9)))
    }

    @Test func phraseSplitAcrossChunksAndWrappedInColourStillMatches() {
        let detector = ResumeFailureDetector(active: true, sessionId: "S1", window: 8, now: t0)
        detector.observe(Array("\u{1b}[31mNo conversat".utf8)[...], now: t0)
        detector.observe(Array("ion found with session ID: S1\u{1b}[0m".utf8)[...], now: t0)
        #expect(detector.isResumeFailure(agent: .claude, exitCode: 1, now: t0.addingTimeInterval(1)))
    }

    @Test func codexRulesIgnoreCtrlCMissingBinaryAndSignals() {
        for code: Int32 in [0, 130, 127, 137] {
            let detector = ResumeFailureDetector(active: true, sessionId: "T1", window: 8, now: t0)
            #expect(!detector.isResumeFailure(agent: .codex, exitCode: code, now: t0.addingTimeInterval(1)), "code \(code)")
        }
        let detector = ResumeFailureDetector(active: true, sessionId: "T1", window: 8, now: t0)
        #expect(detector.isResumeFailure(agent: .codex, exitCode: 1, now: t0.addingTimeInterval(1)))
    }

    @Test func inactiveOrDisarmedNeverFires() {
        let inactive = ResumeFailureDetector(active: false, sessionId: "S1", window: 8, now: t0)
        inactive.observe(phrase, now: t0)
        #expect(!inactive.isResumeFailure(agent: .claude, exitCode: 1, now: t0))
        let disarmed = ResumeFailureDetector(active: true, sessionId: "S1", window: 8, now: t0)
        disarmed.observe(phrase, now: t0)
        disarmed.disarm()
        #expect(!disarmed.isResumeFailure(agent: .claude, exitCode: 1, now: t0))
    }

    // A repainted transcript can quote the phrase about another conversation.
    @Test func phraseNamingAnotherSessionIsNotAFailure() {
        let detector = ResumeFailureDetector(active: true, sessionId: "S1", window: 8, now: t0)
        detector.observe(Array("No conversation found with session ID: X9\r\n".utf8)[...], now: t0.addingTimeInterval(1))
        #expect(!detector.isResumeFailure(agent: .claude, exitCode: 1, now: t0.addingTimeInterval(2)))
    }

    @Test func claudeIgnoresCtrlCMissingBinaryAndSignalsEvenWithThePhrase() {
        for code: Int32 in [130, 127, 128, 134, 137, 143] {
            let detector = ResumeFailureDetector(active: true, sessionId: "S1", window: 8, now: t0)
            detector.observe(phrase, now: t0.addingTimeInterval(1))
            #expect(!detector.isResumeFailure(agent: .claude, exitCode: code, now: t0.addingTimeInterval(2)), "code \(code)")
        }
        let detector = ResumeFailureDetector(active: true, sessionId: "S1", window: 8, now: t0)
        detector.observe(phrase, now: t0.addingTimeInterval(1))
        #expect(detector.isResumeFailure(agent: .claude, exitCode: 126, now: t0.addingTimeInterval(2)))
    }

    func capture(_ name: String) throws -> ArraySlice<UInt8> {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "bin", subdirectory: "Fixtures"))
        return Array(try Data(contentsOf: url))[...]
    }

    static let capturedId = "00000000-0000-0000-0000-000000000000"

    // The real bytes of `claude --resume <id>` in a 53-column card: words are placed with CHA (ESC[<n>G), not spaces, and the id
    // follows a CR CR LF on the next line.
    @Test func realClaudeBytesAt53ColumnsAreAFailure() throws {
        let detector = ResumeFailureDetector(active: true, sessionId: Self.capturedId, window: 8, now: t0)
        detector.observe(try capture("claude-no-conversation-53-cols"), now: t0.addingTimeInterval(1))
        #expect(detector.isResumeFailure(agent: .claude, exitCode: 1, now: t0.addingTimeInterval(2)))
    }

    @Test func realClaudeBytesAt53ColumnsMatchEvenOneByteAtATime() throws {
        let detector = ResumeFailureDetector(active: true, sessionId: Self.capturedId, window: 8, now: t0)
        for byte in try capture("claude-no-conversation-53-cols") { detector.observe([byte][...], now: t0.addingTimeInterval(1)) }
        #expect(detector.isResumeFailure(agent: .claude, exitCode: 1, now: t0.addingTimeInterval(2)))
    }

    @Test func realClaudeBytesAt124ColumnsAreAFailure() throws {
        let detector = ResumeFailureDetector(active: true, sessionId: Self.capturedId, window: 8, now: t0)
        detector.observe(try capture("claude-no-conversation-124-cols"), now: t0.addingTimeInterval(1))
        #expect(detector.isResumeFailure(agent: .claude, exitCode: 1, now: t0.addingTimeInterval(2)))
    }

    // The id rule still holds on the narrow layout: the same bytes do not fail another session's resume.
    @Test func realClaudeBytesAt53ColumnsNamingAnotherIdAreNotAFailure() throws {
        let detector = ResumeFailureDetector(active: true, sessionId: "11111111-1111-1111-1111-111111111111", window: 8, now: t0)
        detector.observe(try capture("claude-no-conversation-53-cols"), now: t0.addingTimeInterval(1))
        #expect(!detector.isResumeFailure(agent: .claude, exitCode: 1, now: t0.addingTimeInterval(2)))
    }

    @Test func normalisedTextTurnsCursorColumnMovesAndLineBreaksIntoOneSpace() {
        #expect(ResumeFailureDetector.normalised("No\u{1b}[4Gconversation\u{1b}[39m\r\r\n\u{1b}[38;2;1;2;3mX") == "No conversation X")
        #expect(ResumeFailureDetector.normalised("a  \r\n  b\u{1b}(Bc") == "a bc")
    }

    @Test func stripsCsiAndOscSequences() {
        #expect(ResumeFailureDetector.normalised("\u{1b}[1;31mred\u{1b}[0m \u{1b}]0;title\u{7}ok") == "red ok")
    }
}
