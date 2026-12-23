import AppKit
import HidroVibeKit

extension AppModel {
    /// The card's account label: the account's name on a Claude console, only once a token
    /// account exists; never on a practice board.
    func accountLabel(for record: ConsoleRecord) -> String? {
        guard record.agent == .claude, claudeAccounts.hasAccounts, !isPractice else { return nil }
        return claudeAccounts.name(of: record.claudeAccountId)
    }

    /// After the account list changed: every card shows its current account name.
    func refreshAccountLabels() {
        for slot in slots.values { slot.card.setAccountLabel(accountLabel(for: slot.controller.record)) }
    }

    /// Whether `record`'s session has a conversation on disk to resume (else Continue starts fresh).
    func conversationExists(_ record: ConsoleRecord) -> Bool {
        guard let id = record.sessionId else { return false }
        if let override = transcriptExistsOverride { return override(id) }
        return hasTranscript(record.agent, id)
    }

    /// "Continue on <account>": the same conversation on `account` (nil = Main). Nothing
    /// changes when that account's token cannot be used; the card says why. A restored console started
    /// fresh, so while its "Continue where you left off?" offer is pending, that offer IS the conversation:
    /// it is accepted on `account`, never declined.
    func continueOn(_ consoleId: UUID, account: UUID?) {
        guard !isPractice, let slot = slots[consoleId], slot.controller.record.agent == .claude else { return }
        let record = slot.controller.record
        if let account, let problem = ClaudeAccountsModel.problem(claudeAccounts.lookup(account)) {
            slot.card.showNotice(problem, for: 10)
            return
        }
        let target = claudeAccounts.name(of: account)
        let state = slot.controller.status.state
        if (state == .working || state == .needsYou)
            && !confirm("Continue \(record.name) on \(target)? Its current turn will stop.", ok: "Continue") { return }
        slot.card.hideLimitToast()
        if resumeOffers[consoleId] != nil {
            slot.controller.setClaudeAccount(account)
            acceptResume(consoleId) // removes the offer, hides its toast, resumes the offered conversation
        } else {
            declineResume(consoleId)
            slot.controller.continueOn(account: account, resumeConversation: conversationExists(record))
        }
        slot.card.setAccountLabel(accountLabel(for: slot.controller.record))
        slot.card.showNotice("Now on \(target) — type to continue")
    }

    /// The card's reaction to a new StopFailure: the limit toast, or the renew notice.
    func claudeStatusChanged(_ controller: ConsoleController) {
        let id = controller.record.id
        guard !isPractice, controller.record.agent == .claude, let slot = slots[id] else { return }
        let failure = controller.status.lastStopFailure
        guard failure != lastStopFailures[id] else { return }
        lastStopFailures[id] = failure
        switch failure {
        case .usageLimit?:
            let current = controller.record.claudeAccountId
            let others = Array(claudeAccounts.choices(excluding: current).prefix(3))
            guard !others.isEmpty else { return }
            slot.card.showLimitToast(accountName: claudeAccounts.name(of: current), choices: others,
                                     onContinue: { [weak self] account in self?.continueOn(id, account: account) },
                                     onDismiss: { [weak self] in self?.slots[id]?.card.hideLimitToast() })
        case .authentication?:
            if let account = controller.record.claudeAccountId {
                slot.card.showNotice("\(claudeAccounts.name(of: account))'s token no longer works — Settings ▸ Agents ▸ Renew token", for: 12)
            }
        case nil:
            slot.card.hideLimitToast()
        case .other?:
            break
        }
    }
}
