import DoriDockCore
import SwiftUI

struct OmoThreadPicker: View {
    @Binding var selection: String
    /// The profile's omo environment, so the list shows the account the lead runs under.
    let environment: [String: String]
    @State private var showing = false
    @State private var threads: [OmoThread] = []
    @State private var loading = false
    @State private var errorMessage = ""

    var body: some View {
        Button("Choose…", action: load)
            .help("Choose an active omo thread")
            .accessibilityLabel("Choose omo thread")
            .popover(isPresented: $showing, arrowEdge: .bottom) { popoverContent }
    }

    private var popoverContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            content
        }
        .frame(width: 420, height: 320)
    }

    private var header: some View {
        HStack {
            Text("omo threads")
                .font(.headline)
            Spacer()
            Button(action: reload) {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .disabled(loading)
            .help("Refresh threads")
            .accessibilityLabel("Refresh threads")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var content: some View {
        if loading {
            loadingState
        } else if !errorMessage.isEmpty {
            errorState
        } else if threads.isEmpty {
            emptyState
        } else {
            threadList
        }
    }

    private var loadingState: some View {
        VStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text("Loading omo threads…")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
    }

    private var errorState: some View {
        VStack(spacing: 10) {
            Label("Could not load threads", systemImage: "exclamationmark.triangle")
                .font(.callout.weight(.medium))
                .foregroundStyle(.orange)
            Text(errorMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
            Button("Retry", action: reload)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No omo threads", systemImage: "bubble.left.and.bubble.right")
        } description: {
            Text("Start an omo session first, then refresh.")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var threadList: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(threads) { thread in
                    threadButton(thread)
                }
            }
            .padding(8)
        }
    }

    private func threadButton(_ thread: OmoThread) -> some View {
        let isSelected = thread.thread == selection.trimmingCharacters(in: .whitespacesAndNewlines)
        return Button {
            choose(thread)
        } label: {
            row(thread, isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(rowAccessibilityLabel(thread, isSelected: isSelected))
    }

    private func row(_ thread: OmoThread, isSelected: Bool) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(thread.name ?? thread.thread)
                        .fontWeight(isSelected ? .semibold : .regular)
                        .lineLimit(1)
                    if let state = thread.state, !state.isEmpty {
                        Text(state)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.12), in: Capsule())
                    }
                }
                Text(subtitle(for: thread))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isSelected ? Color.accentColor.opacity(0.15) : .clear,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .contentShape(Rectangle())
    }

    private func subtitle(for thread: OmoThread) -> String {
        if thread.name != nil {
            return [thread.cwd, thread.thread].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        }
        return thread.cwd ?? thread.thread
    }

    private func rowAccessibilityLabel(_ thread: OmoThread, isSelected: Bool) -> String {
        let parts = [thread.name ?? thread.thread, thread.state, thread.cwd, isSelected ? "Selected" : nil]
        return parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func choose(_ thread: OmoThread) {
        selection = thread.thread
        showing = false
    }

    private func load() {
        showing = true
        reload()
    }

    private func reload() {
        guard !loading else { return }
        loading = true
        errorMessage = ""
        Task {
            do {
                let environment = environment
                threads = try await Task.detached { try OmoClient().threads(environment: environment) }.value
            } catch {
                threads = []
                errorMessage = String(describing: error)
            }
            loading = false
        }
    }
}
