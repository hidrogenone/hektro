import Foundation
import Testing
@testable import HidroVibeKit

@Suite("StopFailure kinds and blocked launches")
struct StopFailureTests {
    func model(_ events: [StatusEvent], agent: AgentKind = .claude) -> StatusModel {
        var model = StatusModel(agent: agent, sessionId: "S1")
        for event in events { model.apply(event) }
        return model
    }
    func failure(_ error: String?) -> StatusEvent { .hook(HookEvent(name: "StopFailure", error: error)) }

    @Test func errorValuesMapToKinds() {
        #expect(StopFailureKind(error: "rate_limit") == .usageLimit)
        #expect(StopFailureKind(error: "authentication_failed") == .authentication)
        #expect(StopFailureKind(error: "oauth_org_not_allowed") == .authentication)
        #expect(StopFailureKind(error: "overloaded") == .other("overloaded"))
        #expect(StopFailureKind(error: nil) == .other("unknown"))
    }

    @Test func theLimitIsRememberedAndReportedAsAChange() {
        var status = StatusModel(agent: .claude, sessionId: "S1")
        status.apply(.processStarted)
        status.apply(.hook(HookEvent(name: "UserPromptSubmit")))
        // `let` first: a mutating call inside #expect does not compile (the macro captures an immutable copy).
        let changed = status.apply(failure("rate_limit"))
        #expect(changed)
        #expect(status.lastStopFailure == .usageLimit)
        #expect(status.state == .error)
        #expect(status.detail == "rate_limit")
    }

    @Test func aRepeatedLimitIsNotAChange() {
        var status = model([.processStarted, failure("rate_limit")])
        let changed = status.apply(failure("rate_limit"))
        #expect(changed == false)
    }

    @Test func theNextPromptOrAStartClearsIt() {
        var prompted = model([.processStarted, failure("rate_limit")])
        prompted.apply(.hook(HookEvent(name: "UserPromptSubmit")))
        #expect(prompted.lastStopFailure == nil)
        var restarted = model([.processStarted, failure("rate_limit")])
        restarted.apply(.processStarted)
        #expect(restarted.lastStopFailure == nil)
    }

    @Test func otherErrorsAreNotALimit() {
        #expect(model([.processStarted, failure("overloaded")]).lastStopFailure == .other("overloaded"))
        #expect(model([.processStarted, failure("rate_limit")], agent: .codex).lastStopFailure == nil)
    }

    @Test func aBlockedLaunchIsAnErrorWithItsReason() {
        let status = model([.launchFailed(reason: "Cont 2 has no token on this Mac")])
        #expect(status.state == .error)
        #expect(status.detail == "Cont 2 has no token on this Mac")
    }
}
