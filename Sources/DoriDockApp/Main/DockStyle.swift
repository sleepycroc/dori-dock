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

extension SlackThread {
    var isDirectMessage: Bool { channelId.hasPrefix("D") }

    var channelLabel: String {
        if isDirectMessage { return "DM" }
        return channelName.hasPrefix("#") ? channelName : "#\(channelName)"
    }

    var senderSubtitleLabel: String {
        origin == .owner ? "You" : requesterName
    }

    var permalinkURL: URL? {
        guard let url = URL(string: permalink),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty else {
            return nil
        }
        return url
    }
}

extension DoriProfile {
    var slackAppName: String {
        if let configured = slack?.appName.trimmingCharacters(in: .whitespacesAndNewlines), !configured.isEmpty {
            return configured
        }
        return name
    }
}

extension DockThread {
    func matches(_ query: String, slack: SlackThread?) -> Bool {
        if matches(query) { return true }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty, let slack else { return false }
        return slack.senderSubtitleLabel.localizedStandardContains(needle)
            || slack.requesterName.localizedStandardContains(needle)
            || slack.channelLabel.localizedStandardContains(needle)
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

struct SlackRequesterAvatar: View {
    let name: String
    var size: CGFloat = 26

    var body: some View {
        let initial = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1)).uppercased()
        Text(initial.isEmpty ? "S" : initial)
            .font(.system(size: size * 0.44, weight: .semibold, design: .rounded))
            .foregroundStyle(.indigo)
            .frame(width: size, height: size)
            .background(.indigo.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                    .strokeBorder(.indigo.opacity(0.28))
            )
            .accessibilityHidden(true)
    }
}

struct SlackBadge: View {
    var body: some View {
        Text("Slack")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.indigo)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.indigo.opacity(0.14), in: Capsule())
            .fixedSize()
    }
}

struct SlackOwnerMentionBadge: View {
    var text = "Owner mention"

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.teal)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.teal.opacity(0.14), in: Capsule())
            .fixedSize()
    }
}

extension SlackMention {
    var captionLabel: String {
        switch self {
        case .personal: "Personal mention"
        case .here: "@here mention"
        case .channel: "@channel mention"
        case .group: "Group mention"
        }
    }
}

struct SlackTodoCountBadge: View {
    let count: Int

    static func text(for count: Int) -> String? {
        guard count > 0 else { return nil }
        return "\(count) \(count == 1 ? "to-do" : "to-dos")"
    }

    var body: some View {
        if let label = Self.text(for: count) {
            Text(label)
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.indigo)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.indigo.opacity(0.14), in: Capsule())
                .fixedSize()
                .accessibilityLabel("\(count) open \(count == 1 ? "to-do" : "to-dos")")
        }
    }
}

struct SlackLinkedMarker: View {
    static let title = "Slack linked"
    static let symbolName = "link"

    var body: some View {
        Label(Self.title, systemImage: Self.symbolName)
            .font(.caption2.weight(.medium))
            .foregroundStyle(.indigo)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.indigo.opacity(0.12), in: Capsule())
            .fixedSize()
    }
}

struct StatusBadge: View {
    let status: ThreadStatus
    var customStatusName: String? = nil

    var labelText: String {
        customStatusName ?? status.label
    }

    var symbolName: String {
        customStatusName != nil ? "tag.fill" : status.symbol
    }

    var tintColor: Color {
        customStatusName != nil ? .purple : status.tint
    }

    var body: some View {
        Label(labelText, systemImage: symbolName)
            .font(.caption.weight(.medium))
            .foregroundStyle(tintColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tintColor.opacity(0.12), in: Capsule())
    }
}

struct ThreadRow: View {
    let thread: DockThread
    var slack: SlackThread? = nil
    var slackVia: SlackVia? = nil
    var openTodoCount: Int = 0
    var showsSlackBadge = false
    var isSlackLinked = false
    var customStatusName: String? = nil

    var showsBadge: Bool { showsSlackBadge && slack != nil }
    var showsSlackLinkedMarker: Bool { isSlackLinked }
    var statusText: String { customStatusName ?? thread.status.label }
    var statusTint: Color { customStatusName != nil ? .purple : thread.status.tint }
    var showsOwnerMentionMarker: Bool {
        guard let slack, slack.origin != .owner else { return false }
        return slackVia == .owner || slackVia == .both
    }
    var ownerMentionMarkerText: String? {
        showsOwnerMentionMarker ? "@you" : nil
    }
    var slackSubtitle: String? { slack.map { "\($0.senderSubtitleLabel) · \($0.channelLabel)" } }
    var todoBadgeText: String? {
        guard slack?.origin != .owner else { return nil }
        return SlackTodoCountBadge.text(for: openTodoCount)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle()
                .fill(statusTint)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(thread.displayTitle)
                        .fontWeight(thread.hasUnseenFinish ? .semibold : .regular)
                        .lineLimit(1)
                    if showsBadge {
                        SlackBadge()
                    }
                    if let marker = ownerMentionMarkerText {
                        SlackOwnerMentionBadge(text: marker)
                            .accessibilityLabel("Owner mention")
                    }
                }
                if let slackSubtitle {
                    Text(verbatim: slackSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 4) {
                    Text(verbatim: statusText)
                    Text("·")
                    Text(thread.updatedAt, format: .relative(presentation: .named))
                    if showsSlackLinkedMarker {
                        SlackLinkedMarker()
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
            if slack?.origin != .owner, openTodoCount > 0 {
                SlackTodoCountBadge(count: openTodoCount)
            }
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
