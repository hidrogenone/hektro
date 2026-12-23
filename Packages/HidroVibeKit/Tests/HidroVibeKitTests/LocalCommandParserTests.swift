// Packages/HidroVibeKit/Tests/HidroVibeKitTests/LocalCommandParserTests.swift
import Testing
@testable import HidroVibeKit

@Suite("Local command parser")
struct LocalCommandParserTests {
    static let names = ["web-api", "Ada", "Kai", "Maya", "Maya 2", "Ștefan", "Backend", "Docs"]

    @Test(arguments: [
        ("spawn 4 claude", [BoardAction.spawn(agent: .claude, count: 4, team: nil)]),
        ("Spawn two Codex", [.spawn(agent: .codex, count: 2, team: nil)]),
        ("launch a claude", [.spawn(agent: .claude, count: 1, team: nil)]),
        ("start 12 claudes", [.spawn(agent: .claude, count: 12, team: nil)]),
        ("pornește 2 codex", [.spawn(agent: .codex, count: 2, team: nil)]),
        ("porneste trei claude", [.spawn(agent: .claude, count: 3, team: nil)]),
        ("lansează un terminal", [.spawn(agent: .zsh, count: 1, team: nil)]),
        ("add 2 codex to team Backend", [.spawn(agent: .codex, count: 2, team: "Backend")]),
        ("adaugă 2 claude în echipa Backend", [.spawn(agent: .claude, count: 2, team: "Backend")]),
        ("spawn 2 codex reviewers", [.createTeam(name: nil, role: .review, agent: .codex, count: 2)]),
        ("pornește 2 revieweri Codex", [.createTeam(name: nil, role: .review, agent: .codex, count: 2)]),
        ("spawn two reviewers", [.createTeam(name: nil, role: .review, agent: .claude, count: 2)]),
        ("make a team of 4 claude", [.createTeam(name: nil, role: .general, agent: .claude, count: 4)]),
        ("fă o echipă de 3 codex pentru docs", [.createTeam(name: nil, role: .docs, agent: .codex, count: 3)]),
        ("create a frontend team of 5 claudes", [.createTeam(name: nil, role: .frontend, agent: .claude, count: 5)]),
        ("pause codex", [.pause(targets: ["codex"])]),
        ("pauză codex", [.pause(targets: ["codex"])]),
        ("pauza tot", [.pause(targets: ["all"])]),
        ("pune pe pauză toți agenții", [.pause(targets: ["all"])]),
        ("pause Ada and Kai", [.pause(targets: ["Ada", "Kai"])]),
        ("pause the Backend team", [.pause(targets: ["Backend"])]),
        ("resume all", [.resume(targets: ["all"])]),
        ("reia tot", [.resume(targets: ["all"])]),
        ("stop all", [.stop(targets: ["all"])]),
        ("oprește tot", [.stop(targets: ["all"])]),
        ("close Maya 2", [.stop(targets: ["Maya 2"])]),
        ("kill codex", [.stop(targets: ["codex"])]),
        ("stop the docs team", [.closeTeam(team: "Docs")]),
        ("închide echipa Docs", [.closeTeam(team: "Docs")]),
        ("open map", [.openMap]),
        ("deschide harta", [.openMap]),
        ("show the loops", [.openLoops]),
        ("deschide buclele", [.openLoops]),
        ("go to Ada", [.focus(target: "Ada")]),
        ("du-mă la Ștefan", [.focus(target: "Ștefan")]),
        ("du-ma la stefan", [.focus(target: "Ștefan")]),
        ("pass this to codex", [.handoff(from: nil, to: .newConsole(.codex))]),
        ("pass this task to claude", [.handoff(from: nil, to: .newConsole(.claude))]),
        ("predă lui codex", [.handoff(from: nil, to: .newConsole(.codex))]),
        ("hand off to Kai", [.handoff(from: nil, to: .console("Kai"))]),
        ("deploy preset Dev HQ", [.deployPreset(name: "dev hq")]),
        ("add 2 claude to Backend", [.spawn(agent: .claude, count: 2, team: "Backend")]),
        ("adaugă 2 claude la Backend", [.spawn(agent: .claude, count: 2, team: "Backend")]),
        ("add 2 claude to the Backend team", [.spawn(agent: .claude, count: 2, team: "Backend")]),
        ("stop web-api", [.stop(targets: ["web-api"])]),
        ("link Backend", [.link(targets: ["Backend"])]),
        ("leagă Ada și Kai", [.link(targets: ["Ada", "Kai"])]),
        ("unlink Kai", [.unlink(targets: ["Kai"])]),
    ])
    func parses(text: String, expected: [BoardAction]) {
        #expect(LocalCommandParser.isCommandCandidate(text, boardNames: Self.names), "not a candidate: \(text)")
        #expect(LocalCommandParser.parse(text, boardNames: Self.names) == expected, "\(text)")
    }

    @Test(arguments: ["add a test for codex integration", "spawn 2 reviewers and have them check auth",
                      "pause codex when it finishes the build", "stop Ada after this file",
                      "spawn 2 claude and 3 codex", "spawn claude and codex"])
    func candidatesItCannotParseGoToTheAI(text: String) {
        #expect(LocalCommandParser.isCommandCandidate(text, boardNames: Self.names))
        #expect(LocalCommandParser.parse(text, boardNames: Self.names) == nil)
    }

    @Test(arguments: ["fix the tests", "create a README", "start the build", "show me the diff", "pause",
                      "close the file you opened", "da", "explain this function",
                      "continue all", "continuă tot", "da, codex"])
    func plainMessagesAreNotCommands(text: String) {
        #expect(!LocalCommandParser.isCommandCandidate(text, boardNames: Self.names), "\(text)")
    }

    @Test(arguments: ["start the backend", "start testing", "add documentation", "create docs", "make a security review",
                      "fă un review", "fă un review de securitate"])
    func roleWordAloneDoesNotCreateATeam(text: String) {
        #expect(!LocalCommandParser.isCommandCandidate(text, boardNames: []) || LocalCommandParser.parse(text, boardNames: []) == nil, "\(text)")
        #expect(LocalCommandParser.parse(text, boardNames: Self.names) == nil, "\(text)")
    }

    @Test(arguments: ["add documentation to backend", "add security to backend", "add testing to backend", "start testing in backend",
                      "fă un review la Backend", "fa review la backend", "fă documentatie la backend",
                      "make a security review in Backend", "make docs in Backend", "add docs to Backend",
                      "add 2 claude to Backend and to Docs", "add 2 claude to Backend and Docs"])
    func joinNeedsAnAgentWordAndOneTarget(text: String) {
        #expect(LocalCommandParser.parse(text, boardNames: Self.names) == nil, "\(text)")
    }

    // Sub-project 2, D1: "Team" is the composer's default team name. A board name that is a single
    // keyword (team word, everything-word, agent word) never matches as a name: the keyword wins.
    static let keywordNames = ["Team", "Docs", "Mila", "All", "Claude", "Echipă", "Team Alpha"]

    @Test(arguments: [
        ("stop the docs team", [BoardAction.closeTeam(team: "Docs")]),
        ("închide echipa Docs", [.closeTeam(team: "Docs")]),
        ("pause the Docs team", [.pause(targets: ["Docs"])]),
        ("stop Mila", [.stop(targets: ["Mila"])]),
        ("pause all", [.pause(targets: ["all"])]),
        ("stop claude", [.stop(targets: ["claude"])]),
        ("add 2 claude to team Docs", [.spawn(agent: .claude, count: 2, team: "Docs")]),
        ("pause Team Alpha", [.pause(targets: ["Team Alpha"])]),
    ])
    func keywordBoardNamesNeverMatchAsNames(text: String, expected: [BoardAction]) {
        #expect(LocalCommandParser.parse(text, boardNames: Self.keywordNames) == expected, "\(text)")
    }

    @Test(arguments: ["pause team", "stop team", "pauză echipa"])
    func aTeamWordAloneHasNoTarget(text: String) {
        #expect(!LocalCommandParser.isCommandCandidate(text, boardNames: Self.keywordNames)
                || LocalCommandParser.parse(text, boardNames: Self.keywordNames) == nil, "\(text)")
    }
}
