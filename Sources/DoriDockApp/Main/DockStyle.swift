import DoriDockCore
import SwiftUI

extension ThreadStatus {
    var label: String {
        switch self {
        case .working: "Working"
        case .waiting: "Waiting for you"
        case .done: "Done"
        }
    }

    var tint: Color {
        switch self {
        case .working: .blue
        case .waiting: .orange
        case .done: .green
        }
    }
}

struct DoriAvatar: View {
    let name: String
    var size: CGFloat = 28

    var body: some View {
        Text(String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased())
            .font(.system(size: size * 0.46, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                LinearGradient(colors: [.accentColor, .accentColor.opacity(0.65)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: Circle()
            )
            .accessibilityHidden(true)
    }
}

struct StatusBadge: View {
    let status: ThreadStatus

    var body: some View {
        Label(status.label, systemImage: status.symbol)
            .font(.caption.weight(.medium))
            .foregroundStyle(status.tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(status.tint.opacity(0.12), in: Capsule())
    }
}

struct ThreadRow: View {
    let thread: DockThread

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle()
                .fill(thread.status.tint)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(thread.displayTitle)
                    .fontWeight(thread.hasUnseenFinish ? .semibold : .regular)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(thread.status.label)
                    Text("·")
                    Text(thread.updatedAt, format: .relative(presentation: .named))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
            if thread.hasUnseenFinish {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 7, height: 7)
                    .accessibilityLabel("New result")
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}
