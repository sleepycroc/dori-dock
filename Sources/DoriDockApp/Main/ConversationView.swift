import AppKit
import DoriDockCore
import SwiftUI

struct ConversationView: View {
    let profile: DoriProfile
    let messages: [DockMessage]
    var compact = false

    private enum Target { case bottom }

    private struct ScrollLayout: Equatable {
        let content: CGSize
        let viewport: CGSize
        let atBottom: Bool
    }

    @State private var previousLayout: ScrollLayout?

    private func row(_ message: DockMessage) -> some View {
        MessageRow(profile: profile, message: message, compact: compact).equatable()
    }

    var body: some View {
        let spacing: CGFloat = compact ? 10 : 14
        ScrollViewReader { proxy in
            ScrollView {
                // A lazy scroll target can reach the bottom before any visible row is realized.
                VStack(spacing: spacing) {
                    if messages.count > 1 {
                        LazyVStack(spacing: spacing) {
                            ForEach(messages.dropLast()) { message in row(message) }
                        }
                    }
                    if let last = messages.last { row(last).id(last.id) }
                }
                .padding(compact ? 12 : 20)
                .id(Target.bottom)
                .onGeometryChange(for: ScrollLayout.self) { geometry in
                    let bounds = geometry.bounds(of: .scrollView) ?? .zero
                    return ScrollLayout(content: geometry.size, viewport: bounds.size,
                                        atBottom: bounds.maxY >= geometry.size.height - 1)
                } action: { layout in
                    // Follow size corrections only if the reader was already at the bottom.
                    defer { previousLayout = layout }
                    if let previousLayout, previousLayout.atBottom, !layout.atBottom,
                       previousLayout.content != layout.content || previousLayout.viewport != layout.viewport {
                        proxy.scrollTo(Target.bottom, anchor: .bottom)
                    }
                }
            }
            .overlay {
                if messages.isEmpty { emptyState }
            }
            .onChange(of: messages.last?.id, initial: true) { _, id in
                if id != nil { proxy.scrollTo(Target.bottom, anchor: .bottom) }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            DoriAvatar(name: profile.name, size: compact ? 36 : 48)
            Text("Ask \(profile.name) anything").font(compact ? .headline : .title3.weight(.semibold))
            Text("Type below and press Return to send, or dictate with the microphone.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
    }
}

/// Equatable so an unchanged message skips its body, which parses markdown and lays out long text.
private struct MessageRow: View, Equatable {
    let profile: DoriProfile
    let message: DockMessage
    let compact: Bool

    var body: some View {
        switch message.role {
        case .owner: ownerBubble
        case .dori: doriBubble
        case .lane: laneCard
        case .system: systemNote
        }
    }

    private var content: some View {
        MessageContent(message: message)
    }

    private var time: some View {
        Text(message.createdAt, style: .time)
            .font(.caption2)
            .foregroundStyle(.tertiary)
    }

    private var ownerBubble: some View {
        HStack {
            Spacer(minLength: compact ? 36 : 80)
            VStack(alignment: .trailing, spacing: 3) {
                content
                    .textSelection(.enabled)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                HStack(spacing: 4) {
                    if message.source == .voice {
                        Image(systemName: "mic.fill").accessibilityLabel("Dictated")
                    }
                    time
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
        }
    }

    private var doriBubble: some View {
        HStack(alignment: .top, spacing: 8) {
            if !compact { DoriAvatar(name: profile.name, size: 26) }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(profile.name).font(.caption.weight(.semibold))
                    time
                    ReplySpeechButton(message: message)
                }
                content
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.secondary.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            Spacer(minLength: compact ? 24 : 80)
        }
    }

    private var laneCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "hammer.fill").foregroundStyle(.secondary)
                Text(message.laneKey ?? "Lane report").font(.caption.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 4)
                time
            }
            content
                .font(.callout)
                .textSelection(.enabled)
            if !message.evidence.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(message.evidence, id: \.self) { evidence in
                        EvidenceLink(profile: profile, value: evidence)
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator))
    }

    private var systemNote: some View {
        Text(verbatim: message.text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }
}

private struct ReplySpeechButton: View {
    @Environment(AppModel.self) private var model
    @Environment(ReplySpeaker.self) private var speaker
    let message: DockMessage

    private var speaking: Bool { speaker.speakingId == message.id }

    var body: some View {
        let title = speaking ? "Stop reading" : "Read reply aloud"
        Button(title, systemImage: speaking ? "stop.fill" : "speaker.wave.2", action: toggle)
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .font(.caption)
            .foregroundStyle(.secondary)
            .help(title)
    }

    private func toggle() {
        if speaking {
            speaker.stop()
        } else {
            speaker.speak(SpokenText.sentences(message.text), locale: model.settings.speechLocale,
                          id: message.id, engine: model.settings.voice.speech)
        }
    }
}

private struct EvidenceLink: View {
    let profile: DoriProfile
    let value: String

    var body: some View {
        if let url = URL(string: value), let scheme = url.scheme, ["https", "http"].contains(scheme.lowercased()) {
            Link(destination: url) { label(systemImage: "link") }
        } else {
            Button(action: reveal) { label(systemImage: "doc") }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .help("Reveal in Finder")
        }
    }

    private func label(systemImage: String) -> some View {
        Label(value, systemImage: systemImage)
            .font(.caption)
            .lineLimit(1)
            .truncationMode(.middle)
    }

    private func reveal() {
        let locations = ProfileLocations()
        let base = URL(fileURLWithPath: locations.expand(profile.workingDirectory), isDirectory: true)
        let url = URL(string: value)
        let file = url?.isFileURL == true ? url : URL(fileURLWithPath: locations.expand(value), relativeTo: base)
        if let file { NSWorkspace.shared.activateFileViewerSelecting([file]) }
    }
}
