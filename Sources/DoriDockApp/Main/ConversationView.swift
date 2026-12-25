import AppKit
import DoriDockCore
import SwiftUI

struct ConversationView: View {
    let profile: DoriProfile
    let messages: [DockMessage]
    var compact = false

    private enum Space { case history }

    @State private var landing = HistoryLanding()
    /// Bottom edge of the newest row within the history, while that row is displayed.
    @State private var end: CGFloat?
    /// Counts the scroll views built for this thread.
    @State private var generation = 0
    /// Counts the updates a landing has asked for, which change nothing else in the view.
    @State private var refreshes = 0

    var body: some View {
        let padding: CGFloat = compact ? 12 : 20
        let newest = messages.last?.id
        let identity = HistoryLanding.Identity(thread: messages.first?.threadId, generation: generation)
        ScrollViewReader { proxy in
            let site = HistoryLanding.Site(identity: identity, messages: messages, proxy: proxy,
                                           renew: { generation += 1 }, refresh: { refreshes += 1 })
            ScrollView {
                StableWidth(end: end) {
                    LazyVStack(alignment: .leading, spacing: compact ? 10 : 14) {
                        ForEach(messages) { message in
                            MessageRow(profile: profile, message: message, compact: compact)
                                .equatable()
                                .containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in
                                    width - 2 * padding
                                }
                                // The newest row carries the bottom padding, so its own end is the end of the history.
                                .padding(.bottom, message.id == newest ? padding : 0)
                                .onGeometryChange(for: HistoryLanding.Row.self) { geometry in
                                    var row = HistoryLanding.Row(id: message.id, height: geometry.size.height)
                                    if message.id == newest {
                                        row.end = geometry.frame(in: .named(Space.history)).maxY
                                        row.gap = geometry.bounds(of: .scrollView).map { $0.maxY - row.height }
                                    }
                                    return row
                                } action: { row in
                                    landing.rowMeasured(row, at: site)
                                    // Only a report of the displayed rows can say when this edge stops being current.
                                    if #available(macOS 15, *), let edge = row.end, landing.isCurrent(site) { end = edge }
                                }
                                .id(message.id)
                                .onAppear { landing.appeared(message.id, at: site) }
                        }
                    }
                    .scrollTargetLayout()
                    .coordinateSpace(.named(Space.history))
                }
                .padding([.horizontal, .top], padding)
                .padding(.bottom, messages.isEmpty ? padding : 0)
            }
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { landing.viewport = $0 }
            .onHistoryChange { rows in
                if let newest, !rows.contains(newest) { end = nil }
                landing.rowsDisplayed(rows, at: site)
            } scroll: { offset, atEnd in
                landing.scrolled(to: offset, atEnd: atEnd, at: site)
            }
            .onChange(of: refreshes) { landing.refreshed(at: site) }
            .overlay { if messages.isEmpty { emptyState } }
            .onChange(of: newest, initial: true) { previous, newest in
                end = nil
                // The first call reports the value the view appeared with as both of its arguments.
                landing.land(on: newest, fresh: previous == newest, at: site)
            }
        }
        // A lazy stack misplaces rows for a while after its whole content is swapped, so each thread gets its own.
        .id(identity)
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
