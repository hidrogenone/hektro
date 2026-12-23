import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Onboarding store and flow")
struct OnboardingStoreTests {
    @Test func emptyFolderIsANewUserAndWritesNothing() throws {
        let root = try makeTempDir()
        let store = OnboardingStore(root: root)
        let loaded = store.load()
        #expect(loaded.state == .newUser)
        #expect(loaded.outcome == .newUser)
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
    }

    @Test func folderWithProjectsIsAnExistingUserAndIsWrittenDone() throws {
        let root = try makeTempDir()
        try "[]".write(to: root.appendingPathComponent("projects.json"), atomically: true, encoding: .utf8)
        let store = OnboardingStore(root: root)
        let loaded = store.load()
        #expect(loaded.outcome == .migratedExistingUser)
        #expect(loaded.state.welcomeDone)
        #expect(Set(loaded.state.tipsShown) == Set(Tip.allCases.map(\.rawValue)))
        #expect(store.load().state == loaded.state)
        #expect(store.load().outcome == .read)
    }

    @Test func folderWithAWorkspaceIsAnExistingUser() throws {
        let root = try makeTempDir()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("workspaces/0123abcd", isDirectory: true),
                                                withIntermediateDirectories: true)
        #expect(OnboardingStore(root: root).load().state.welcomeDone)
    }

    @Test func corruptFileCountsAsDoneAndIsLeftAlone() throws {
        let root = try makeTempDir()
        let store = OnboardingStore(root: root)
        try "{not json".write(to: store.fileURL, atomically: true, encoding: .utf8)
        let loaded = store.load()
        #expect(loaded.outcome == .unreadable)
        #expect(loaded.state == .existingUser)
        #expect(try String(contentsOf: store.fileURL, encoding: .utf8) == "{not json")
    }

    @Test func saveAndLoadRoundTrip() throws {
        let store = OnboardingStore(root: try makeTempDir())
        let state = OnboardingState(welcomeDone: true, doneAt: Date(timeIntervalSince1970: 1_760_000_000),
                                    tipsEnabled: false, tipsShown: ["fit-all"])
        try store.save(state)
        #expect(store.load().state == state)
    }

    @Test func tipRawValuesNeverChange() {
        // Stored in onboarding.json: renaming one would show that tip again to everyone.
        #expect(Tip.allCases.map(\.rawValue) == ["focus-esc", "needs-you", "fit-all", "resume"])
    }

    @Test func theWizardGoesFromWelcomeToAgentsToThePracticeOffer() {
        #expect(OnboardingFlow.next(after: .welcome) == .agents)
        #expect(OnboardingFlow.next(after: .agents) == .practiceOffer)
        #expect(OnboardingFlow.next(after: .practiceOffer) == nil)
    }

    @Test func wizardStartsOnlyForANewUserWithoutAForcedProject() {
        #expect(OnboardingFlow.shouldStart(state: .newUser, environment: [:]))
        #expect(!OnboardingFlow.shouldStart(state: .existingUser, environment: [:]))
        #expect(!OnboardingFlow.shouldStart(state: .newUser, environment: ["HV_OPEN_PROJECT": "/tmp"]))
        #expect(!OnboardingFlow.shouldStart(state: .newUser, environment: ["HV_SPIKE_COUNT": "12"]))
        #expect(OnboardingFlow.shouldStart(state: .newUser, environment: ["HV_OPEN_PROJECT": ""]))
    }
}
