import HidroVibeKit
import SwiftUI

/// One practice board: its sandbox, its own AppModel and the coach.
@Observable
@MainActor
final class PracticeSession {
    let origin: OnboardingModel.PracticeOrigin
    let model: AppModel
    private(set) var coach: PracticeCoach?
    @ObservationIgnored private let sandbox: PracticeSandbox

    init(origin: OnboardingModel.PracticeOrigin) throws {
        self.origin = origin
        sandbox = try PracticeSandbox.create(in: PracticeSandbox.parentDirectory())
        model = AppModel.practiceModel(sandbox)
        precondition(model.isPractice && model.practiceSpawner != nil, "a practice board must never get the real spawner")
    }

    func start() {
        model.bootstrap()
        let started = model.startPractice()
        // Isolation tripwire: the three consoles must have gone through the scripted spawner.
        // AppModel.makeSlot once hard-coded RealPTYSpawner(), and other branches rebase over AppModel.swift.
        guard let roles = started, model.practiceSpawner?.spawnedSpecs.count == 3 else {
            model.endPractice()
            assertionFailure("practice consoles did not go through the scripted spawner")
            return
        }
        coach = PracticeCoach(roles: roles)
        model.onSignal = { [weak self] signal in self?.handle(signal) }
    }

    func skipStep() {
        guard var coach else { return }
        coach.skip()
        self.coach = coach
        entered(coach.current)
    }

    private func handle(_ signal: BoardSignal) {
        guard var coach else { return }
        let advanced = coach.handle(signal)
        self.coach = coach
        if advanced { entered(coach.current) }
    }

    /// What starting an exercise does by itself: the Codex request and the relaunch come from the
    /// script, not from the user.
    private func entered(_ exercise: PracticeExercise?) {
        guard let coach else { return }
        let codex = coach.roles.codex
        // Deferred: this runs inside AppModel's signal call, which must finish before the script acts.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch exercise {
            case .answer: model.practiceRequestApproval(codex)
            case .resume: model.practiceRelaunch()
            default: break
            }
        }
    }

    func close() {
        model.endPractice()
        sandbox.remove()
    }
}
