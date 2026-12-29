import DoriDockCore
import Observation
import SwiftUI

@MainActor
@Observable
final class GitHubConnectionModel {
    var expectedLogin = ""
    var token = ""
    private(set) var login: String?
    private(set) var isChanging = false
    private(set) var isConnecting = false
    private(set) var errorMessage = ""
    @ObservationIgnored private let account: GitHubAccount
    @ObservationIgnored private let transport: (any GitHubTransport)?
    @ObservationIgnored private let onSaved: (DoriProfile) -> Void
    @ObservationIgnored private var uiAttempt = 0

    init(
        account: GitHubAccount,
        login: String?,
        transport: (any GitHubTransport)? = nil,
        onSaved: @escaping (DoriProfile) -> Void = { _ in }
    ) {
        self.account = account
        self.login = login
        self.transport = transport
        self.onSaved = onSaved
    }

    var showsForm: Bool { login == nil || isChanging }

    var canConnect: Bool {
        !isConnecting
            && !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !expectedLogin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Follows a connection change saved elsewhere, such as `dori-dock github connect`.
    func adoptSaved(login saved: String?) {
        guard !isConnecting, saved != login else { return }
        login = saved
        if saved == nil { isChanging = false }
    }

    func beginChange() {
        isChanging = true
        expectedLogin = login ?? ""
        token = ""
        errorMessage = ""
    }

    func cancelChange() {
        uiAttempt += 1
        isConnecting = false
        isChanging = false
        token = ""
        do {
            try account.cancelPendingConnect()
            errorMessage = ""
        } catch {
            errorMessage = Self.message(for: error, secret: nil)
        }
    }

    func connect() async {
        guard canConnect else { return }
        let secret = token
        token = ""
        uiAttempt += 1
        let attempt = uiAttempt
        isConnecting = true
        errorMessage = ""
        let result: Result<DoriProfile, Error>
        do {
            result = .success(try await account.connect(
                token: secret,
                expectedLogin: expectedLogin.trimmingCharacters(in: .whitespacesAndNewlines),
                transport: transport
            ))
        } catch {
            result = .failure(error)
        }
        guard attempt == uiAttempt else { return }
        isConnecting = false
        switch result {
        case .success(let saved):
            login = saved.github?.login
            isChanging = false
            onSaved(saved)
        case .failure(is GitHubAccount.Superseded):
            return
        case .failure(let error):
            errorMessage = Self.message(for: error, secret: secret)
        }
    }

    func disconnect() {
        uiAttempt += 1
        isConnecting = false
        do {
            let saved = try account.disconnect()
            login = nil
            isChanging = false
            expectedLogin = ""
            errorMessage = ""
            onSaved(saved)
        } catch {
            errorMessage = Self.message(for: error, secret: nil)
        }
    }

    private static func message(for error: Error, secret: String?) -> String {
        let text = BlocksProfileStore.errorMessage(error)
        guard let secret, !secret.isEmpty, text.contains(secret) else { return text }
        return GitHubError.connection.localizedDescription
    }
}

struct GitHubSection: View {
    @Bindable var connection: GitHubConnectionModel

    var body: some View {
        Section("GitHub") {
            if let login = connection.login, !connection.isChanging {
                HStack(spacing: 8) {
                    Text(verbatim: "Connected as \(login)")
                        .textSelection(.enabled)
                    Spacer(minLength: 8)
                    Button("Change") { connection.beginChange() }
                    Button("Disconnect", role: .destructive) { connection.disconnect() }
                }
            } else {
                TextField("GitHub login", text: $connection.expectedLogin, prompt: Text("Expected account, e.g. octocat"))
                SecureField("Token", text: $connection.token, prompt: Text("Personal access token"))
                HStack(spacing: 8) {
                    if connection.isConnecting { ProgressView().controlSize(.small) }
                    Spacer()
                    if connection.isChanging {
                        Button("Cancel") { connection.cancelChange() }
                    }
                    Button("Connect") { Task { await connection.connect() } }
                        .disabled(!connection.canConnect)
                }
                Text("Dori Dock checks that the token belongs to this login before storing it. The token is never shown again.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !connection.errorMessage.isEmpty {
                Text(verbatim: connection.errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }
}
