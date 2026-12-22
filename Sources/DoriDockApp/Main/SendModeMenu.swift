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

/// The composer's send mode switch; the choice is saved with the selected Dori.
struct SendModeMenu: View {
    let mode: LeadSendMode
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            Picker("Send mode", selection: selection) {
                ForEach(LeadSendMode.allCases, id: \.self) { option in
                    menuOption(option).tag(option)
                }
            }
            .pickerStyle(.inline)
        } label: {
            menuLabel
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Send mode: \(mode.title). \(mode.summary).")
        .accessibilityLabel("Send mode: \(mode.title)")
    }

    private var selection: Binding<LeadSendMode> {
        Binding(get: { mode }, set: { model.setSendMode($0) })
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
        .foregroundStyle(.secondary)
        .frame(minWidth: 26, minHeight: 24)
        .contentShape(Rectangle())
    }
}
