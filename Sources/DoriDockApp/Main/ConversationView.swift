import AppKit
import DoriDockCore
import SwiftUI

struct ConversationView: View {
    let profile: DoriProfile
    let messages: [DockMessage]
    var compact = false

    private enum Target { case bottom }

    private struct Viewport: Equatable {
        let size: CGSize
        let gap: CGFloat
    }

    @State private var previousViewport: Viewport?
    @State private var anchorSize: CGSize = .zero
    @State private var tailHeight: CGFloat = 0
    @State private var resizeAnchor: UnitPoint = .bottom

    // A short bubble with its timestamp and spacing costs about four lines.
    // Keep several screens together without laying out more than 40 rows eagerly.
    private var recentStart: Int {
        var remainingLines = 160
        for index in messages.indices.reversed() {
            remainingLines -= 4
            if remainingLines > 0 {
                for byte in messages[index].text.utf8 where byte == UInt8(ascii: "\n") {
                    remainingLines -= 1
                    if remainingLines == 0 { break }
                }
            }
            if remainingLines <= 0 && messages.count - index >= 3 { return index }
        }
        return messages.startIndex
    }

    private func row(_ message: DockMessage) -> some View {
        MessageRow(profile: profile, message: message, compact: compact).equatable()
    }

    var body: some View {
        let spacing: CGFloat = compact ? 10 : 14
        let padding: CGFloat = compact ? 12 : 20
        let start = recentStart
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: spacing) {
                    if start > 0 {
                        LazyVStack(spacing: spacing) {
                            ForEach(messages[..<start]) { message in row(message) }
                        }
                    }
                    // The target must contribute its measured height, not a lazy estimate.
                    VStack(spacing: spacing) {
                        ForEach(messages[start...]) { message in row(message) }
                    }
                    .padding(.bottom, padding)
                    .onGeometryChange(for: CGFloat.self) { geometry in
                        geometry.size.height
                    } action: { height in
                        tailHeight = height
                    }
                    .id(Target.bottom)
                }
                .padding([.horizontal, .top], padding)
                .onGeometryChange(for: Viewport.self) { geometry in
                    let bounds = geometry.bounds(of: .scrollView) ?? .zero
                    return Viewport(size: bounds.size, gap: geometry.size.height - bounds.maxY)
                } action: { viewport in
                    // Only a viewport resize, never a change in lazy estimates, can move the reader.
                    defer { previousViewport = viewport }
                    guard let previousViewport, previousViewport.size != viewport.size else { return }
                    if previousViewport.gap <= 1 || previousViewport.size.height == 0 {
                        resizeAnchor = .bottom
                    } else if previousViewport.size.width != viewport.size.width,
                              tailHeight >= previousViewport.size.height + previousViewport.gap {
                        // Align the same point in the target and viewport as before reflow.
                        let y = 1 - previousViewport.gap / (tailHeight - previousViewport.size.height)
                        resizeAnchor = UnitPoint(x: 0.5, y: y)
                    } else {
                        return
                    }
                    anchorSize = viewport.size
                }
            }
            // A different thread or wrapping width invalidates estimated row heights.
            .id(messages.first?.threadId)
            .id(anchorSize.width)
            .overlay {
                if messages.isEmpty { emptyState }
            }
            .onChange(of: messages.last?.id, initial: true) { _, id in
                if id != nil { proxy.scrollTo(Target.bottom, anchor: .bottom) }
            }
            .onChange(of: anchorSize) {
                proxy.scrollTo(Target.bottom, anchor: resizeAnchor)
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
