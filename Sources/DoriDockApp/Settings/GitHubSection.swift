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
    @ObservationIgnored private let attempts = ConnectAttempts()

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
        abandonConnect()
        isChanging = false
        token = ""
        errorMessage = ""
    }

    func connect() async {
        guard canConnect else { return }
        let secret = token
        token = ""
        let attempt = attempts.begin()
        isConnecting = true
        errorMessage = ""
        let result: Result<DoriProfile, Error>
        do {
            result = .success(try await account.connect(
                token: secret,
                expectedLogin: expectedLogin.trimmingCharacters(in: .whitespacesAndNewlines),
                transport: transport,
                isCurrent: { [attempts] in attempts.isCurrent(attempt) }
            ))
        } catch {
            result = .failure(error)
        }
        guard attempts.isCurrent(attempt) else { return }
        isConnecting = false
        switch result {
        case .success(let saved):
            login = saved.github?.login
            isChanging = false
            onSaved(saved)
        case .failure(let error):
            errorMessage = Self.message(for: error, secret: secret)
        }
    }

    func disconnect() {
        abandonConnect()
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

    private func abandonConnect() {
        attempts.invalidate()
        isConnecting = false
    }

    private static func message(for error: Error, secret: String?) -> String {
        let text = BlocksProfileStore.errorMessage(error)
        guard let secret, !secret.isEmpty, text.contains(secret) else { return text }
        return GitHubError.connection.localizedDescription
    }
}

/// Numbers connect attempts so Cancel or Disconnect can retire one that is still waiting on GitHub.
/// Read from the settings-store lock off the main actor, hence the lock.
private final class ConnectAttempts: @unchecked Sendable {
    private let lock = NSLock()
    private var current = 0

    func begin() -> Int {
        lock.withLock {
            current += 1
            return current
        }
    }

    func invalidate() {
        lock.withLock { current += 1 }
    }

    func isCurrent(_ attempt: Int) -> Bool {
        lock.withLock { current == attempt }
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
