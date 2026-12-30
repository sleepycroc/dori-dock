import AppKit
import DoriDockCore
import SwiftUI

struct ConversationView: View {
    let profile: DoriProfile
    let messages: [DockMessage]
    var compact = false
    var slackThread: SlackThread? = nil
    var slackTodos: [SlackTodo] = []
    var onCompleteTodo: ((String) -> Void)? = nil
    var openURL: (URL) -> Void
    /// Opens a file that a message names. Defaults to `openURL`.
    var openFile: ((URL) -> Void)? = nil
    /// Receives the text copied from the history, the general pasteboard when nil.
    var pasteboard: NSPasteboard? = nil

    @State private var selection = HistorySelection()
    @State private var expanded: MessageFileToken?

    var body: some View {
        let _ = selection.sync(messages: messages, pasteboard: pasteboard, openURL: openURL,
                               openFile: openFile ?? openURL, expand: { expanded = $0 })
        VStack(spacing: 0) {
            if let slackThread {
                SlackThreadCard(
                    profile: profile,
                    slackThread: slackThread,
                    messages: messages,
                    todos: slackTodos,
                    compact: compact,
                    onCompleteTodo: onCompleteTodo,
                    openURL: openURL
                )
                Divider()
            }
            history
                .frame(minHeight: compact ? 110 : 140)
        }
        .environment(\.historySelection, selection)
        .sheet(item: $expanded) { token in
            ExpandedMedia(url: token.url, kind: token.kind)
        }
    }

    private var defaultRequesterName: String? {
        slackThread?.origin == .owner ? nil : slackThread?.requesterName
    }

    private var history: some View {
        Group {
            if EagerHistory.fits(messages) {
                EagerHistory(profile: profile, messages: messages, compact: compact,
                             requesterName: defaultRequesterName, openURL: openURL)
            } else {
                LazyHistory(profile: profile, messages: messages, compact: compact,
                            requesterName: defaultRequesterName, openURL: openURL)
            }
        }
        // A lazy stack misplaces rows for a while after its whole content is swapped, so each thread gets its own view.
        .id(messages.first?.threadId)
        .overlay { if messages.isEmpty { emptyState } }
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

/// Summary card at the top of a Slack-linked conversation: requester, channel, permalink, Slack answers, and to-dos.
struct SlackThreadCard: View {
    let profile: DoriProfile
    let slackThread: SlackThread
    let messages: [DockMessage]
    let todos: [SlackTodo]
    var compact = false
    var onCompleteTodo: ((String) -> Void)? = nil
    var openURL: (URL) -> Void

    @State private var showingDoneTodos = false
    @State private var answersContentHeight: CGFloat = 0
    @State private var todosContentHeight: CGFloat = 0

    private var isOwnerOrigin: Bool {
        slackThread.origin == .owner
    }

    private var routedRequest: DockMessage? {
        guard !isOwnerOrigin else { return nil }
        return messages.last { $0.role == .requester && $0.slackVia != .followUp }
    }

    var latestSlackVia: SlackVia {
        if isOwnerOrigin { return .ownerCommand }
        return routedRequest?.slackVia ?? .app
    }

    var latestRequesterName: String {
        if let name = routedRequest?.slackAuthor?.userName
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !name.isEmpty {
            return name
        }
        return slackThread.requesterName
    }

    var showsOwnerMentionBadge: Bool {
        !isOwnerOrigin && (latestSlackVia == .owner || latestSlackVia == .both)
    }

    var headerText: String {
        if isOwnerOrigin {
            return slackThread.isDirectMessage
                ? "From your Slack DM"
                : "From your Slack in \(slackThread.channelLabel)"
        }
        return switch latestSlackVia {
        case .ownerCommand:
            slackThread.isDirectMessage
                ? "From your Slack DM"
                : "From your Slack in \(slackThread.channelLabel)"
        case .app, .followUp:
            "Asked by \(slackThread.requesterName) in \(slackThread.channelLabel)"
        case .owner:
            "\(latestRequesterName) mentioned you in \(slackThread.channelLabel)"
        case .both:
            "Asked \(profile.slackAppName) and mentioned you in \(slackThread.channelLabel)"
        }
    }

    var answerHeaderText: String {
        "Answered on Slack as \(profile.slackAppName)"
    }

    var displayedAnswers: [DockMessage] {
        let answers = messages.filter { $0.role == .dori && $0.source == .slack }
        return Array(answers.suffix(compact ? 1 : 3))
    }

    var openTodos: [SlackTodo] {
        isOwnerOrigin ? [] : todos.filter { $0.status == .open }
    }

    var doneTodos: [SlackTodo] {
        isOwnerOrigin ? [] : todos.filter { $0.status == .done }
    }

    var openTodoCount: Int {
        openTodos.count
    }

    var doneDisclosureTitle: String {
        "\(doneTodos.count) done"
    }

    private var maxAnswersHeight: CGFloat {
        compact ? 42 : 76
    }

    private var maxTodosHeight: CGFloat {
        compact ? 88 : 112
    }

    func todoBinding(for todo: SlackTodo) -> Binding<Bool> {
        let isDone = todo.status == .done
        return Binding(
            get: { isDone },
            set: { checked in
                if checked, !isDone {
                    onCompleteTodo?(todo.id)
                }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                SlackBadge()
                if showsOwnerMentionBadge {
                    SlackOwnerMentionBadge()
                }
                Text(verbatim: headerText)
                    .font((compact ? Font.caption : Font.callout).weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 6)
                if let url = slackThread.permalinkURL {
                    Button {
                        openURL(url)
                    } label: {
                        Label("Open in Slack", systemImage: "arrow.up.right.square")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.link)
                    .fixedSize()
                }
            }

            if !displayedAnswers.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label(answerHeaderText, systemImage: "checkmark.bubble")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    boundedScroll(contentHeight: $answersContentHeight, maxHeight: maxAnswersHeight) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(displayedAnswers) { answer in
                                Text(verbatim: answer.text)
                                    .font(compact ? .caption : .callout)
                                    .foregroundStyle(.primary)
                                    .lineLimit(compact ? 2 : 2)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if !isOwnerOrigin && !todos.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Label("To-dos", systemImage: "checklist")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        if openTodoCount > 0 {
                            SlackTodoCountBadge(count: openTodoCount)
                        }
                        Spacer(minLength: 4)
                        if !doneTodos.isEmpty {
                            Button {
                                showingDoneTodos.toggle()
                            } label: {
                                Label(doneDisclosureTitle, systemImage: showingDoneTodos ? "chevron.down" : "chevron.right")
                                    .font(.caption.weight(.medium).monospacedDigit())
                            }
                            .buttonStyle(.link)
                            .foregroundStyle(.secondary)
                        }
                    }
                    if !openTodos.isEmpty || showingDoneTodos {
                        boundedScroll(contentHeight: $todosContentHeight, maxHeight: maxTodosHeight) {
                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(openTodos) { todo in
                                    todoRow(todo)
                                }
                                if showingDoneTodos {
                                    ForEach(doneTodos) { todo in
                                        todoRow(todo)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(compact ? 10 : 12)
        .background(Color.indigo.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.indigo.opacity(0.18))
        )
        .padding(.horizontal, compact ? 12 : 20)
        .padding(.vertical, compact ? 8 : 10)
    }

    private func todoRow(_ todo: SlackTodo) -> some View {
        let isDone = todo.status == .done
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Toggle(isOn: todoBinding(for: todo)) {
                Text(verbatim: todo.text)
            }
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(isDone || onCompleteTodo == nil)
            Text(verbatim: todo.text)
                .font(compact ? .caption : .callout)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .strikethrough(isDone)
                .foregroundStyle(isDone ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func boundedScroll<Content: View>(
        contentHeight: Binding<CGFloat>,
        maxHeight: CGFloat,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let clampedHeight = contentHeight.wrappedValue > 0
            ? min(contentHeight.wrappedValue, maxHeight)
            : nil
        return ScrollView {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    if abs(contentHeight.wrappedValue - height) > 0.5 {
                        contentHeight.wrappedValue = height
                    }
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: clampedHeight)
        .frame(maxHeight: maxHeight)
    }
}

/// Equatable so an unchanged message skips its body, which parses markdown and lays out long text.
struct MessageRow: View, Equatable {
    let profile: DoriProfile
    let message: DockMessage
    let compact: Bool
    var requesterName: String? = nil
    var openURL: (URL) -> Void

    nonisolated static func == (lhs: MessageRow, rhs: MessageRow) -> Bool {
        lhs.profile == rhs.profile
            && lhs.message == rhs.message
            && lhs.compact == rhs.compact
            && lhs.requesterName == rhs.requesterName
    }

    var body: some View {
        switch message.role {
        case .owner: ownerBubble
        case .requester: requesterBubble
        case .dori: doriBubble
        case .lane: laneCard
        case .system: systemNote
        }
    }

    /// The text fills its bubble, padding included, so a drag can start anywhere on it.
    private var bubbleContent: some View {
        MessageTextView(message: message, inset: NSSize(width: 12, height: 8))
    }

    private var time: some View {
        Text(message.createdAt, style: .time)
            .font(.caption2)
            .foregroundStyle(.tertiary)
    }

    var ownerSourceCaption: String? {
        switch message.source {
        case .slack: "Slack"
        default: nil
        }
    }

    var showsAuthorHeader: Bool {
        message.role == .requester || message.role == .dori
    }

    private var ownerBubble: some View {
        HStack {
            Spacer(minLength: compact ? 36 : 80)
            VStack(alignment: .trailing, spacing: 3) {
                bubbleContent
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                HStack(spacing: 4) {
                    if message.source == .voice {
                        Image(systemName: "mic.fill").accessibilityLabel("Dictated")
                    } else if let ownerSourceCaption {
                        Text(verbatim: ownerSourceCaption)
                    }
                    time
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
        }
    }

    var resolvedRequesterName: String {
        let author = message.slackAuthor?.userName ?? requesterName
        if let name = author?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        return "Slack requester"
    }

    var showsSentToSlackLabel: Bool {
        message.role == .dori && message.source == .slack
    }

    var showsOwnerMentionBadge: Bool {
        message.role == .requester && (message.slackVia == .owner || message.slackVia == .both)
    }

    var ownerMentionKindCaption: String? {
        guard showsOwnerMentionBadge, let mention = message.slackMention else { return nil }
        return mention.captionLabel
    }

    private var requesterBubble: some View {
        HStack(alignment: .top, spacing: 8) {
            if !compact { SlackRequesterAvatar(name: resolvedRequesterName, size: 26) }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(verbatim: resolvedRequesterName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.indigo)
                    SlackBadge()
                    if showsOwnerMentionBadge {
                        SlackOwnerMentionBadge()
                    }
                    time
                }
                bubbleContent
                    .background(Color.indigo.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.indigo.opacity(0.24))
                            .allowsHitTesting(false)
                    )
                if let ownerMentionKindCaption {
                    Text(verbatim: ownerMentionKindCaption)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: compact ? 24 : 80)
        }
    }

    private var doriBubble: some View {
        HStack(alignment: .top, spacing: 8) {
            if !compact { DoriAvatar(name: profile.name, size: 26) }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(profile.name).font(.caption.weight(.semibold))
                    if showsSentToSlackLabel {
                        SentToSlackLabel()
                    }
                    time
                    ReplySpeechButton(message: message)
                }
                bubbleContent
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
            MessageTextView(message: message)
            if !message.evidence.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(message.evidence, id: \.self) { evidence in
                        EvidenceLink(profile: profile, value: evidence, openURL: openURL)
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        // A drag can start anywhere on the card, as on a bubble; the header and evidence links sit above it.
        .background { HistoryDragSurface() }
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator)
            .allowsHitTesting(false))
    }

    private var systemNote: some View {
        Text(verbatim: message.text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }
}

private struct SentToSlackLabel: View {
    var body: some View {
        Text("Sent to Slack")
            .font(.caption2.weight(.medium))
            .foregroundStyle(.indigo)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(.indigo.opacity(0.12), in: Capsule())
            .fixedSize()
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
    let openURL: (URL) -> Void

    var body: some View {
        if let url = URL(string: value), let scheme = url.scheme, ["https", "http"].contains(scheme.lowercased()) {
            Button { openURL(url) } label: { label(systemImage: "link") }
                .buttonStyle(.link)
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
        NSWorkspace.shared.activateFileViewerSelecting([ProfileLocations().evidenceFile(value, for: profile)])
    }
}
