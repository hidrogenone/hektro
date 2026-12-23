// Packages/HidroVibeKit/Sources/HidroVibeKit/Orchestrator/OrchestratorRouter.swift
import Foundation

public enum OrchestratorInput: Equatable, Sendable {
    case empty
    /// To every linked console.
    case broadcast(String)
    /// `@Ada @Backend text`: to the named consoles or teams only.
    case direct(names: [String], text: String)
    /// For the brain.
    case command(String)
}

public struct DeliveryPlan: Equatable, Sendable {
    public struct Skip: Equatable, Sendable {
        public var member: FleetMember
        public var reason: SendEligibility
    }
    public var recipients: [FleetMember]
    public var skipped: [Skip]
    /// "Sent to 4 of 5 — Maya is working".
    public var summary: String
}

/// What the orchestrator card's text box means, and who receives it.
public enum OrchestratorRouter {
    /// `>` forces a message, `/` forces a command, leading `@names` direct it, else `isCommand` decides.
    public static func classify(_ raw: String, knownNames: [String], isCommand: (String) -> Bool) -> OrchestratorInput {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .empty }
        if text.hasPrefix(">") { return .broadcast(String(text.dropFirst()).trimmingCharacters(in: .whitespaces)) }
        if text.hasPrefix("/") { return .command(String(text.dropFirst()).trimmingCharacters(in: .whitespaces)) }
        if text.hasPrefix("@") {
            var rest = Substring(text)
            var names: [String] = []
            // Longest first, so "@Maya 2" is not read as "@Maya" + "2 …".
            let sorted = knownNames.sorted { TextFold.key($0).count > TextFold.key($1).count }
            while rest.hasPrefix("@") {
                rest = rest.dropFirst()
                if let match = sorted.lazy.compactMap({ name in nameEnd(in: rest, name).map { (name: name, end: $0) } }).first {
                    let name = match.name
                    rest = rest[match.end...]
                    if let numbered = bareNumber(after: rest) {
                        // "@Maya 2 …" with no "Maya 2" on the board (closed, or never there): the number
                        // belongs to the name asked for. Reported as unknown; "2 …" never reaches Maya.
                        names.append("\(name) \(numbered.number)")
                        rest = numbered.rest
                    } else {
                        names.append(name)
                    }
                } else {
                    let word = rest.prefix { !$0.isWhitespace && $0 != "," }
                    names.append(String(word))
                    rest = rest.dropFirst(word.count)
                }
                rest = rest.drop { $0.isWhitespace || $0 == "," }
            }
            return .direct(names: names, text: String(rest).trimmingCharacters(in: .whitespaces))
        }
        return isCommand(text) ? .command(text) : .broadcast(text)
    }

    /// Where `name` ends when `text` starts with it, followed by the end, a space or a comma. Case,
    /// diacritics and runs of spaces are ignored ("@maya  2" is "Maya 2"); the message after it is untouched.
    private static func nameEnd(in text: Substring, _ name: String) -> Substring.Index? {
        let target = TextFold.key(name)
        guard !target.isEmpty, let first = text.first, !first.isWhitespace else { return nil }
        var index = text.startIndex
        while index < text.endIndex {
            index = text.index(after: index)
            guard index == text.endIndex || text[index].isWhitespace || text[index] == "," else { continue }
            let key = TextFold.key(String(text[text.startIndex..<index]))
            if key == target { return index }
            if key.count > target.count { return nil } // only grows from here
        }
        return nil
    }

    /// Spaces, then digits only, then the end, a space or a comma: the digits and what follows them.
    private static func bareNumber(after text: Substring) -> (number: Substring, rest: Substring)? {
        let gap = text.prefix { $0.isWhitespace }
        guard !gap.isEmpty else { return nil }
        let number = text.dropFirst(gap.count).prefix { $0.isASCII && $0.isWholeNumber }
        guard !number.isEmpty else { return nil }
        let rest = text.dropFirst(gap.count + number.count)
        guard rest.first.map({ $0.isWhitespace || $0 == "," }) ?? true else { return nil }
        return (number, rest)
    }

    /// Linked consoles and members of linked teams, in board order, only in `workspaceId`, never Terminals.
    public static func linkedMembers(_ orchestrator: OrchestratorRecord, workspaceId: UUID, fleet: [FleetMember]) -> [FleetMember] {
        let consoles = Set(orchestrator.linkedConsoleIds), teams = Set(orchestrator.linkedTeamIds)
        return fleet.filter { member in
            member.workspaceId == workspaceId && member.agent != .zsh
                && (consoles.contains(member.id) || member.teamId.map(teams.contains) == true)
        }
    }

    /// Names → members: a console name first, then a team name (all its members). Order kept, no duplicates.
    public static func resolve(names: [String], in members: [FleetMember], teams: [TeamRecord]) -> (members: [FleetMember], unknown: [String]) {
        var found: [FleetMember] = [], unknown: [String] = [], seen = Set<UUID>()
        for name in names {
            let key = TextFold.key(name)
            if let console = members.first(where: { TextFold.key($0.name) == key }) {
                if seen.insert(console.id).inserted { found.append(console) }
            } else if let team = teams.first(where: { TextFold.key($0.name) == key }) {
                for member in members where member.teamId == team.id && seen.insert(member.id).inserted { found.append(member) }
            } else {
                unknown.append(name)
            }
        }
        return (found, unknown)
    }

    public static func deliveryPlan(to members: [FleetMember]) -> DeliveryPlan {
        guard !members.isEmpty else { return DeliveryPlan(recipients: [], skipped: [], summary: "Nothing linked yet") }
        var recipients: [FleetMember] = [], skipped: [DeliveryPlan.Skip] = []
        for member in members {
            let eligibility = member.eligibility
            if eligibility == .eligible { recipients.append(member) } else { skipped.append(.init(member: member, reason: eligibility)) }
        }
        let reasons = skipped.prefix(3).map { "\($0.member.name) \($0.reason.reason ?? "")" }
            + (skipped.count > 3 ? ["+\(skipped.count - 3) more"] : [])
        let summary: String
        if skipped.isEmpty {
            summary = recipients.count == 1 ? "Sent to \(recipients[0].name)" : "Sent to \(recipients.count)"
        } else if recipients.isEmpty {
            summary = "Sent to nobody — " + reasons.joined(separator: "; ")
        } else {
            summary = "Sent to \(recipients.count) of \(members.count) — " + reasons.joined(separator: "; ")
        }
        return DeliveryPlan(recipients: recipients, skipped: skipped, summary: summary)
    }
}
