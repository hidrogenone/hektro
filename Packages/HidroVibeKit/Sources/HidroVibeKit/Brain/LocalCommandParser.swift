// Packages/HidroVibeKit/Sources/HidroVibeKit/Brain/LocalCommandParser.swift
import Foundation

/// The commands Hektro understands without an AI, in English and Romanian. Strict:
/// every word must be understood, otherwise `parse` returns nil and the AI gets the text.
public enum LocalCommandParser {
    enum Verb { case spawn, pause, resume, stop, open, focus, handoff, deploy, link, unlink }

    /// Longest first, so "pune pe pauza" wins over "pune".
    static let verbs: [([String], Verb)] = [
        (["pune", "pe", "pauza"], .pause), (["du", "ma", "la"], .focus), (["mergi", "la"], .focus), (["arata", "mi"], .focus),
        (["go", "to"], .focus), (["focus", "on"], .focus), (["hand", "off"], .handoff),
        (["spawn"], .spawn), (["launch"], .spawn), (["start"], .spawn), (["add"], .spawn), (["make"], .spawn), (["create"], .spawn),
        (["porneste"], .spawn), (["lanseaza"], .spawn), (["adauga"], .spawn), (["fa"], .spawn), (["creeaza"], .spawn),
        (["pause"], .pause), (["pauza"], .pause), (["suspend"], .pause),
        (["resume"], .resume), (["unpause"], .resume), (["reia"], .resume),
        (["stop"], .stop), (["close"], .stop), (["kill"], .stop), (["opreste"], .stop), (["inchide"], .stop),
        (["open"], .open), (["show"], .open), (["deschide"], .open), (["arata"], .open),
        (["focus"], .focus), (["handoff"], .handoff), (["pass"], .handoff), (["preda"], .handoff),
        (["deploy"], .deploy), (["load"], .deploy), (["incarca"], .deploy),
        (["unlink"], .unlink), (["disconnect"], .unlink), (["dezleaga"], .unlink), (["deconecteaza"], .unlink),
        (["link"], .link), (["connect"], .link), (["leaga"], .link), (["conecteaza"], .link),
    ].sorted { $0.0.count > $1.0.count }

    static let articles: [String: Int] = ["a": 1, "an": 1, "o": 1, "un": 1, "una": 1]
    static let numbers: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "unu": 1, "doi": 2, "doua": 2, "trei": 3, "patru": 4, "cinci": 5, "sase": 6,
        "sapte": 7, "opt": 8, "noua": 9, "zece": 10, "unsprezece": 11, "doisprezece": 12, "douasprezece": 12,
    ]
    static let agents: [String: AgentKind] = [
        "claude": .claude, "claudes": .claude, "codex": .codex, "codexes": .codex,
        "terminal": .zsh, "terminals": .zsh, "terminale": .zsh, "shell": .zsh, "shells": .zsh,
    ]
    static let collective: Set<String> = ["all", "everyone", "everybody", "everything", "tot", "toti", "toate", "toata"]
    static let teamWords: Set<String> = ["team", "teams", "echipa", "echipe", "echipei", "echipele", "group", "grup"]
    static let roles: [String: TeamRole] = [
        "frontend": .frontend, "backend": .backend, "testers": .testing, "tester": .testing, "testing": .testing,
        "testeri": .testing, "reviewers": .review, "reviewer": .review, "review": .review, "revieweri": .review,
        "design": .design, "designers": .design, "designer": .design, "designeri": .design, "docs": .docs,
        "documentation": .docs, "documentatie": .docs, "security": .security, "securitate": .security,
    ]
    /// Only words naming people count as board nouns for a candidate; "backend"/"docs"/"review" are everyday words.
    static let personRoles: Set<String> = ["reviewer", "reviewers", "revieweri", "tester", "testers", "testeri",
                                           "designer", "designers", "designeri"]
    static let mapWords: Set<String> = ["map", "harta"]
    static let loopWords: Set<String> = ["loop", "loops", "bucla", "bucle", "buclele"]
    static let presetWords: Set<String> = ["preset", "presets", "presetul"]
    static let consoleNouns: Set<String> = ["console", "consoles", "consola", "consolele", "agent", "agents", "agenti", "agentii",
                                            "orchestrator", "instances", "instante"]
    /// Words that carry no meaning in a command.
    static let fillers: Set<String> = Set([
        "the", "of", "more", "new", "please", "for", "me", "and", "with", "this", "these", "task", "my",
        "de", "noi", "nou", "niste", "pe", "cu", "si", "mai", "te", "rog", "pentru", "asta", "treaba", "sarcina",
    ]).union(consoleNouns)
    /// Joining words before a team name or a handoff target.
    static let joiners: Set<String> = ["to", "in", "into", "la", "lui", "catre", "spre"]

    // MARK: Public

    public static func isCommandCandidate(_ text: String, boardNames: [String]) -> Bool {
        let words = tokens(text)
        guard let (_, rest) = verb(of: words), !rest.isEmpty else { return false }
        let nouns = collective.union(teamWords).union(mapWords).union(loopWords).union(presetWords).union(consoleNouns)
        if rest.contains(where: { nouns.contains($0) || agents[$0] != nil || personRoles.contains($0) }) { return true }
        let joined = " " + rest.joined(separator: " ") + " "
        return boardNames.contains { joined.contains(" " + tokens($0).joined(separator: " ") + " ") }
    }

    public static func parse(_ text: String, boardNames: [String]) -> [BoardAction]? {
        let words = tokens(text)
        guard let (verb, rest) = verb(of: words) else { return nil }
        switch verb {
        case .spawn: return parseSpawn(rest, boardNames: boardNames)
        case .pause: return targetsOnly(rest, boardNames: boardNames).map { [.pause(targets: $0)] }
        case .resume: return targetsOnly(rest, boardNames: boardNames).map { [.resume(targets: $0)] }
        case .stop:
            if rest.contains(where: teamWords.contains),
               let names = targetsOnly(rest, boardNames: boardNames), names.count == 1, !collective.contains(TextFold.key(names[0])),
               agents[TextFold.key(names[0])] == nil {
                return [.closeTeam(team: names[0])]
            }
            return targetsOnly(rest, boardNames: boardNames).map { [.stop(targets: $0)] }
        case .open:
            let meaningful = rest.filter { !fillers.contains($0) }
            if meaningful.count == 1, mapWords.contains(meaningful[0]) { return [.openMap] }
            if meaningful.count == 1, loopWords.contains(meaningful[0]) { return [.openLoops] }
            return nil
        case .focus:
            guard let names = namesOnly(rest, boardNames: boardNames), names.count == 1 else { return nil }
            return [.focus(target: names[0])]
        case .handoff:
            let meaningful = rest.filter { !fillers.contains($0) && !joiners.contains($0) }
            if meaningful.count == 1, let agent = agents[meaningful[0]], agent != .zsh { return [.handoff(from: nil, to: .newConsole(agent))] }
            guard let names = namesOnly(rest.filter { !joiners.contains($0) }, boardNames: boardNames), names.count == 1 else { return nil }
            return [.handoff(from: nil, to: .console(names[0]))]
        case .deploy:
            guard let index = rest.firstIndex(where: presetWords.contains) else { return nil }
            let name = rest[(index + 1)...].joined(separator: " ")
            return name.isEmpty ? nil : [.deployPreset(name: name)]
        case .link: return targetsOnly(rest, boardNames: boardNames).map { [.link(targets: $0)] }
        case .unlink: return targetsOnly(rest, boardNames: boardNames).map { [.unlink(targets: $0)] }
        }
    }

    // MARK: Pieces

    /// Folded words; "-" and "," split words ("du-mă" → du ma). Trailing . ! ? dropped.
    static func tokens(_ text: String) -> [String] {
        let cleaned = TextFold.key(text).replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: ",", with: " ")
        return cleaned.split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".!?")) }.filter { !$0.isEmpty }
    }

    static func verb(of words: [String]) -> (Verb, [String])? {
        for (phrase, verb) in verbs where words.starts(with: phrase) { return (verb, Array(words.dropFirst(phrase.count))) }
        return nil
    }

    /// A board name starting at `index` (longest first); returns the name and how many words it spans.
    /// A name that is one keyword ("Team", the composer's default; "All"; "Claude") never matches:
    /// the keyword wins, or "stop the docs team" would also stop the team named Team.
    static func boardName(at index: Int, in words: [String], boardNames: [String]) -> (String, Int)? {
        let candidates = boardNames.map { ($0, tokens($0)) }.filter { !isKeywordName($0.1) }.sorted { $0.1.count > $1.1.count }
        for (name, parts) in candidates where !parts.isEmpty && words.dropFirst(index).starts(with: parts) { return (name, parts.count) }
        return nil
    }

    /// One folded word that is a team word, an everything-word or an agent word.
    static func isKeywordName(_ parts: [String]) -> Bool {
        guard parts.count == 1 else { return false }
        return teamWords.contains(parts[0]) || collective.contains(parts[0]) || agents[parts[0]] != nil
    }

    /// Targets for pause/resume/stop/link: board names, agent words, everything-words; fillers and team
    /// words ignored; anything else → nil.
    static func targetsOnly(_ words: [String], boardNames: [String]) -> [String]? {
        var result: [String] = []
        var i = 0
        while i < words.count {
            if let (name, span) = boardName(at: i, in: words, boardNames: boardNames) { result.append(name); i += span; continue }
            let word = words[i]
            if collective.contains(word) { if !result.contains("all") { result.append("all") } }
            else if let agent = agents[word] { result.append(agent == .zsh ? "terminal" : agent.rawValue) }
            else if !fillers.contains(word) && !teamWords.contains(word) { return nil }
            i += 1
        }
        return result.isEmpty ? nil : result
    }

    /// Board names only (focus, handoff to a console).
    static func namesOnly(_ words: [String], boardNames: [String]) -> [String]? {
        var result: [String] = []
        var i = 0
        while i < words.count {
            if let (name, span) = boardName(at: i, in: words, boardNames: boardNames) { result.append(name); i += span; continue }
            guard fillers.contains(words[i]) else { return nil }
            i += 1
        }
        return result.isEmpty ? nil : result
    }

    static func parseSpawn(_ words: [String], boardNames: [String]) -> [BoardAction]? {
        var count: Int?, articleCount: Int?, agent: AgentKind?, role: TeamRole?, sawTeamWord = false, joinTeam: String?, personRole = false
        var i = 0
        while i < words.count {
            let word = words[i]
            // "… to team Backend" / "… în echipa Backend": join an existing team.
            if teamWords.contains(word), let (name, span) = boardName(at: i + 1, in: words, boardNames: boardNames) {
                if joinTeam != nil { return nil }
                joinTeam = name
                i += 1 + span
                continue
            }
            // "… to Backend" / "… la Backend": a board name after a joiner joins that team.
            if joiners.contains(word) {
                let skip = words.indices.contains(i + 1) && words[i + 1] == "the" ? 1 : 0
                if let (name, span) = boardName(at: i + 1 + skip, in: words, boardNames: boardNames) {
                    if joinTeam != nil { return nil }
                    joinTeam = name
                    i += 1 + skip + span
                    continue
                }
            }
            if let n = Int(word), (1...99).contains(n) { if count != nil { return nil }; count = n }
            else if let n = numbers[word] { if count != nil { return nil }; count = n }
            else if let n = articles[word] { articleCount = articleCount ?? n }
            else if let kind = agents[word] { if let agent, agent != kind { return nil }; agent = kind }
            else if let found = roles[word] { role = role ?? found; personRole = personRole || personRoles.contains(word) }
            else if teamWords.contains(word) { sawTeamWord = true }
            else if !fillers.contains(word) && !joiners.contains(word) { return nil }
            i += 1
        }
        let n = count ?? articleCount ?? 1
        if let joinTeam {
            guard agent != nil, role == nil else { return nil }
            return [.spawn(agent: agent ?? .claude, count: n, team: joinTeam)]
        }
        if role != nil || sawTeamWord {
            guard sawTeamWord || agent != nil || (personRole && count != nil) else { return nil }
            return [.createTeam(name: nil, role: role ?? .general, agent: agent ?? .claude, count: n)] }
        guard let agent else { return nil }
        return [.spawn(agent: agent, count: n, team: nil)]
    }
}
