import DoriDockCore
import SwiftUI

extension LeadSendMode {
    var title: String {
        switch self {
        case .steer: "Steer"
        case .followUp: "Follow-up"
        }
    }

    var symbol: String {
        switch self {
        case .steer: "bolt.fill"
        case .followUp: "text.append"
        }
    }

    var summary: String {
        switch self {
        case .steer: "Reaches Dori now, even in the middle of a task"
        case .followUp: "Waits until Dori finishes its current task"
        }
    }
}

/// Chooses the send mode of the message being written; the profile's mode stays the default.
struct SendModeMenu: View {
    let defaultMode: LeadSendMode
    @Binding var choice: LeadSendMode?
    @Environment(AppModel.self) private var model

    private var mode: LeadSendMode { choice ?? defaultMode }
    private var overridden: Bool { mode != defaultMode }

    var body: some View {
        Menu {
            Picker("This message", selection: selection) {
                ForEach(LeadSendMode.allCases, id: \.self) { option in
                    menuOption(option).tag(option)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Button("Use \(mode.title) by default", action: makeDefault)
                .disabled(!overridden)
        } label: {
            menuLabel
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("This message: \(mode.title). \(mode.summary). Command-Return sends as \(mode.other.title).")
        .accessibilityLabel("Send mode for this message: \(mode.title)")
    }

    private var selection: Binding<LeadSendMode> {
        Binding(get: { mode }, set: { choice = $0 == defaultMode ? nil : $0 })
    }

    private func makeDefault() {
        let chosen = mode
        choice = nil
        model.setSendMode(chosen)
    }

    private func menuOption(_ option: LeadSendMode) -> some View {
        Label("\(option.title) — \(option.summary)", systemImage: option.symbol)
    }

    private var menuLabel: some View {
        HStack(spacing: 2) {
            Image(systemName: mode.symbol)
                .font(.system(size: 14))
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .semibold))
        }
        .foregroundStyle(overridden ? Color.accentColor : Color.secondary)
        .frame(minWidth: 26, minHeight: 24)
        .contentShape(Rectangle())
    }
}
