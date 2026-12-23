import Foundation

/// What the wizard and the tips remember, in `<data folder>/onboarding.json`.
public struct OnboardingState: Codable, Equatable, Sendable {
    public var v: Int
    public var welcomeDone: Bool
    public var doneAt: Date?
    public var tipsEnabled: Bool
    public var tipsShown: [String]

    public init(v: Int = 1, welcomeDone: Bool, doneAt: Date? = nil, tipsEnabled: Bool = true, tipsShown: [String] = []) {
        self.v = v; self.welcomeDone = welcomeDone; self.doneAt = doneAt
        self.tipsEnabled = tipsEnabled; self.tipsShown = tipsShown
    }

    /// Nothing in the data folder yet: the wizard shows.
    public static let newUser = OnboardingState(welcomeDone: false)
    /// Someone who used Hektro before onboarding existed, or a file we can't read: never nag.
    public static let existingUser = OnboardingState(welcomeDone: true, tipsShown: Tip.allCases.map(\.rawValue))
}

public final class OnboardingStore: @unchecked Sendable {
    public enum LoadOutcome: Equatable, Sendable { case read, newUser, migratedExistingUser, unreadable }

    public let root: URL
    private let fileManager = FileManager.default

    public init(root: URL) { self.root = root }

    public var fileURL: URL { root.appendingPathComponent("onboarding.json") }

    /// A missing file is a new user, unless the folder already holds Hektro data: then the user is
    /// written as done, so someone who used Hektro before onboarding existed never sees the wizard.
    /// A file that can't be read or decoded counts as done with every tip shown, and is left as it is.
    public func load() -> (state: OnboardingState, outcome: LoadOutcome) {
        if fileManager.fileExists(atPath: fileURL.path) {
            guard let data = try? Data(contentsOf: fileURL),
                  let state = try? WorkspaceStore.decoder.decode(OnboardingState.self, from: data) else {
                return (.existingUser, .unreadable)
            }
            return (state, .read)
        }
        guard hasHektroData() else { return (.newUser, .newUser) }
        try? save(.existingUser)
        return (.existingUser, .migratedExistingUser)
    }

    public func save(_ state: OnboardingState) throws {
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        try WorkspaceStore.encoder.encode(state).write(to: fileURL, options: .atomic)
    }

    /// `projects.json` or any workspace folder: what every Hektro since the board's first build writes.
    func hasHektroData() -> Bool {
        if fileManager.fileExists(atPath: root.appendingPathComponent("projects.json").path) { return true }
        let workspaces = root.appendingPathComponent("workspaces", isDirectory: true).path
        return !((try? fileManager.contentsOfDirectory(atPath: workspaces)) ?? []).isEmpty
    }
}
