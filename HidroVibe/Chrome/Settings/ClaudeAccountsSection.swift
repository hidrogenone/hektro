import HidroVibeKit
import SwiftUI

/// Settings ▸ Agents ▸ Claude accounts. Its one sheet (`ClaudeAccountSheet`) is presented by
/// the Form in `AgentsSettingsView`: a sheet or alert on a Section inside a Form is not reliably shown on macOS.
struct ClaudeAccountsSection: View {
    let accounts: ClaudeAccountsModel
    @Binding var sheet: ClaudeAccountSheet.Step?
    @State private var error: String?

    var body: some View {
        Section("Claude accounts") {
            if accounts.listUnreadable {
                Text("\(ClaudeAccountStore.fileName) can't be read — consoles on a token account won't start until it can.")
                    .font(.footnote).foregroundStyle(Color(nsColor: Theme.error))
                    .accessibilityIdentifier("claude-accounts-unreadable")
            }
            LabeledContent(ClaudeAccountStore.mainName) { Text("Your Claude sign-in").foregroundStyle(.secondary) }
            ForEach(accounts.accounts) { account in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(account.name)
                        Text("Token saved \(account.tokenSavedAt.formatted(date: .abbreviated, time: .omitted)) · renew by \(account.renewBy.formatted(date: .abbreviated, time: .omitted))")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Rename…") { sheet = .rename(account) }
                    Button("Renew token…") {
                        sheet = .signIn(TokenSignInModel(purpose: .renew(account.id), accounts: accounts))
                    }
                    Button("Remove", role: .destructive) { remove(account) }
                }
            }
            Button("Add account…") { sheet = .name }
                .accessibilityIdentifier("claude-account-add")
            if accounts.hasAccounts {
                Picker("New consoles use", selection: Binding(
                    get: { accounts.defaultAccountId?.uuidString ?? "main" },
                    set: { value in
                        do { try accounts.setDefault(UUID(uuidString: value)) } catch { self.error = String(describing: error) }
                    })) {
                    ForEach(accounts.allChoices) { Text($0.name).tag($0.id) }
                }
            }
            Text("Each account has its own usage limit. When a console reaches its limit, its card offers to continue the same conversation on another account; Hektro never switches by itself. Accounts added here can't use claude.ai connectors or Remote Control.")
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error {
                Text(error).font(.footnote).foregroundStyle(Color(nsColor: Theme.error))
            }
        }
    }

    /// Asks first (Cancel is the default): the token is deleted from this Mac.
    private func remove(_ account: ClaudeAccount) {
        do {
            try accounts.remove(account.id, confirm: { message, informative in
                AppModel.confirmDestructive(message, informative: informative, ok: "Remove")
            })
        } catch {
            self.error = String(describing: error)
        }
    }
}

/// The section's one sheet: name → sign-in (both steps in the same sheet), renew, rename.
struct ClaudeAccountSheet: View {
    enum Step {
        case name
        case signIn(TokenSignInModel)
        case rename(ClaudeAccount)
    }

    @Binding var step: Step?
    let accounts: ClaudeAccountsModel
    let searchPath: @MainActor () async -> String
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        switch step {
        case .name?:
            form(title: "Name the account", placeholder: "Cont 2", ok: "Continue", field: "claude-account-name") {
                let name = try accounts.validatedName(text)
                step = .signIn(TokenSignInModel(purpose: .add(name: name), accounts: accounts))
            }
        case .signIn(let model)?:
            TokenSignInSheet(model: model, searchPath: searchPath, onDone: { step = nil })
                .id(model.id)
        case .rename(let account)?:
            form(title: "Rename \(account.name)", placeholder: "Name", ok: "Rename", field: "claude-account-rename") {
                try accounts.rename(account.id, to: text)
                step = nil
            }
            .onAppear { text = account.name }
        case nil:
            EmptyView()
        }
    }

    private func form(title: String, placeholder: String, ok: String, field: String,
                      submit: @escaping () throws -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 15, weight: .bold))
            TextField(placeholder, text: $text).accessibilityIdentifier(field)
            if let error { Text(error).font(.footnote).foregroundStyle(Color(nsColor: Theme.error)) }
            HStack {
                Spacer()
                Button("Cancel") { step = nil }.keyboardShortcut(.cancelAction)
                Button(ok) {
                    do {
                        error = nil
                        try submit()
                    } catch {
                        self.error = String(describing: error)
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 360)
    }
}
