// Packages/HidroVibeKit/Sources/HidroVibeKit/Loops/LoopTemplates.swift
import Foundation

public struct LoopTemplate: Sendable, Identifiable {
    public var id: String
    public var title: String
    public var blurb: String
    let instruction: String
    let trigger: LoopTrigger

    public func draft(now: Date) -> LoopRecord {
        LoopRecord(id: UUID(), name: title, instruction: instruction, trigger: trigger, target: .allConsoles,
                   stop: LoopStop(afterRuns: nil, afterMinutes: nil, goal: nil), keepRunningInOtherTabs: false,
                   enabled: false, runs: 0, startedAt: nil, lastRunAt: nil, lastResult: nil,
                   consecutiveCheckFailures: 0, createdAt: now)
    }
}

/// Starting points in the Loops panel.
public enum LoopTemplates {
    public static let all: [LoopTemplate] = [
        LoopTemplate(id: "status", title: "Status check", blurb: "Every 15 min: a short progress note.",
                     instruction: "Give a short status: what you finished, what you will do next, and anything blocking you.",
                     trigger: .schedule(minutes: 15)),
        LoopTemplate(id: "keep-going", title: "Keep going", blurb: "When an agent finishes: take the next task.",
                     instruction: "If your current task is done, pick the next most useful task and continue. If you are blocked, say what you need.",
                     trigger: .agentFinished),
        LoopTemplate(id: "fix-build", title: "Fix the build", blurb: "When output mentions FAILED or error: find and fix it.",
                     instruction: "The last command failed. Find the cause, fix it, and run it again.",
                     trigger: .outputContains(text: "FAILED|error:", isRegex: true)),
        LoopTemplate(id: "test-guard", title: "Test guard", blurb: "Every 30 min: run the tests and fix failures.",
                     instruction: "Run the test suite and fix any failures you find.",
                     trigger: .schedule(minutes: 30)),
        LoopTemplate(id: "checkpoint", title: "Checkpoint commit", blurb: "Every 20 min: commit working changes.",
                     instruction: "If you have working changes, commit them with a clear message. Do not push.",
                     trigger: .schedule(minutes: 20)),
        LoopTemplate(id: "review", title: "Review pass", blurb: "Every 30 min: review recent changes.",
                     instruction: "Review the changes made since your last review. List bugs or risky spots, most serious first.",
                     trigger: .schedule(minutes: 30)),
        LoopTemplate(id: "standup", title: "Standup", blurb: "Every hour: done, doing, blocked.",
                     instruction: "Standup: what is done, what is in progress, what is blocked.",
                     trigger: .schedule(minutes: 60)),
    ]
}
