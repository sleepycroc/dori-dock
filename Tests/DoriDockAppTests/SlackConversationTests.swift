import AppKit
@testable import DoriDockApp
@testable import DoriDockCore
import SwiftUI
import Testing

@MainActor
struct SlackConversationTests {
    private struct Hosted<V: View> {
        let window: NSWindow
        let view: NSHostingView<V>
    }

    private func render<V: View>(_ rootView: V, width: CGFloat = 560, height: CGFloat = 440) -> Hosted<V> {
        _ = NSApplication.shared
        let frame = CGRect(x: -30_000, y: -30_000, width: width, height: height)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.ignoresMouseEvents = true
        let host = NSHostingView(rootView: rootView)
        host.sizingOptions = []
        window.contentView = host
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(mode: .default, before: Date())
        host.layoutSubtreeIfNeeded()
        return Hosted(window: window, view: host)
    }

    private func close<V>(_ hosted: Hosted<V>) {
        hosted.window.orderOut(nil)
        hosted.window.contentView = nil
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func buttons(in view: NSView) -> [NSButton] {
        descendants(of: view).compactMap { candidate in
            guard let button = candidate as? NSButton, !button.isHiddenOrHasHiddenAncestor else { return nil }
            return button
        }
    }

    private func textFields(in view: NSView) -> [NSTextField] {
        descendants(of: view).compactMap { candidate in
            guard let field = candidate as? NSTextField, !field.isHiddenOrHasHiddenAncestor else { return nil }
            return field
        }
    }

    private func scrollViews(in view: NSView) -> [NSScrollView] {
        descendants(of: view).compactMap { candidate in
            guard let scroll = candidate as? NSScrollView, !scroll.isHiddenOrHasHiddenAncestor else { return nil }
            return scroll
        }
    }

    private func settleLayout<V>(_ hosted: Hosted<V>, passes: Int = 10) {
        for _ in 0..<passes {
            hosted.view.layoutSubtreeIfNeeded()
            RunLoop.main.run(mode: .default, before: Date())
            hosted.view.layoutSubtreeIfNeeded()
        }
    }

    @Test func slackCardStaysBoundedWithManyTodosSoHistoryAndOpenTodoStayVisible() throws {
        let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.root) }

        let profile = DoriProfile(id: "work", name: "Work", workingDirectory: "~",
                                  slack: SlackSettings(appName: "Godori", ownerName: "Geonhee"))
        try SettingsStore(paths: paths, locations: ProfileLocations())
            .save(DockSettings(profiles: [profile], selectedProfileId: profile.id))

        let store = try ThreadStore(profileId: profile.id, paths: paths)
        let now = Date(timeIntervalSinceReferenceDate: 6_000)
        let link = SlackThread(threadId: "slack-many", teamId: "T1", channelId: "C1", channelName: "deployments",
                               threadTs: "20.1", requesterId: "U1", requesterName: "Sam",
                               permalink: "https://example.slack.com/archives/C1/p20", createdAt: now)
        try store.recordSlackRequest(.init(link: link, ts: "20.1", text: "Can we roll out all services?")) { _ in }

        for index in 1...20 {
            try store.recordSlackReply(
                DockMessage(
                    id: "reply-\(index)",
                    threadId: link.threadId,
                    role: .dori,
                    text: "Queued release step \(index) with details for the deployment checklist.",
                    source: .slack,
                    createdAt: now.addingTimeInterval(TimeInterval(index))
                ),
                todo: "Deploy release \(index)"
            )
        }

        let initialTodos = try store.slackTodos(threadId: link.threadId)
        #expect(initialTodos.count == 20)
        for todo in initialTodos.prefix(19) {
            try store.completeSlackTodo(threadId: link.threadId, todoId: todo.id)
        }

        let model = AppModel(paths: paths, runsPeriodicSync: false)
        model.selectThread(link.threadId)
        #expect(model.selectedSlackTodos.count == 20)
        #expect(model.slackOpenTodoCounts[link.threadId] == 1)

        var openedURLs: [URL] = []
        let recordURL: (URL) -> Void = { openedURLs.append($0) }

        for (compact, size, minHistoryHeight) in [
            (false, CGSize(width: 720, height: 446), CGFloat(140)),
            (true, CGSize(width: 380, height: 393), CGFloat(110)),
        ] {
            let hosted = render(
                ConversationView(
                    profile: profile,
                    messages: model.messages,
                    compact: compact,
                    slackThread: model.selectedSlackThread,
                    slackTodos: model.selectedSlackTodos,
                    onCompleteTodo: { model.completeSlackTodo($0, threadId: link.threadId) },
                    openURL: recordURL
                )
                .environment(model)
                .environment(ReplySpeaker()),
                width: size.width,
                height: size.height
            )
            defer { close(hosted) }
            settleLayout(hosted)

            let hostBounds = hosted.view.bounds
            let scrolls = scrollViews(in: hosted.view)
            let historyScroll = try #require(scrolls.max {
                $0.convert($0.bounds, to: hosted.view).height < $1.convert($1.bounds, to: hosted.view).height
            })
            let historyFrame = historyScroll.convert(historyScroll.bounds, to: hosted.view)
            #expect(historyFrame.height >= minHistoryHeight)
            #expect(hostBounds.contains(historyFrame.insetBy(dx: 0.5, dy: 0.5)))

            let enabledCheckboxes = buttons(in: hosted.view).filter { button in
                button.isEnabled && button.state == .off && (button.cell as? NSButtonCell)?.showsStateBy.contains(.contentsCellMask) == true
            }
            let openCheckbox = try #require(enabledCheckboxes.first)
            let checkboxFrame = openCheckbox.convert(openCheckbox.bounds, to: hosted.view)
            #expect(checkboxFrame.width > 0 && checkboxFrame.height > 0)
            #expect(hostBounds.contains(checkboxFrame.insetBy(dx: 0.5, dy: 0.5)))
            #expect(checkboxFrame.maxY <= historyFrame.minY)

            // Also verify when all 20 to-dos are open simultaneously: history stays bounded and open items scroll inside the card.
            let allOpenTodos = model.selectedSlackTodos.map {
                SlackTodo(id: $0.id, threadId: $0.threadId, text: $0.text, status: .open, createdAt: $0.createdAt, doneAt: nil)
            }
            let allOpenHosted = render(
                ConversationView(
                    profile: profile,
                    messages: model.messages,
                    compact: compact,
                    slackThread: model.selectedSlackThread,
                    slackTodos: allOpenTodos,
                    onCompleteTodo: { _ in },
                    openURL: recordURL
                )
                .environment(model)
                .environment(ReplySpeaker()),
                width: size.width,
                height: size.height
            )
            defer { close(allOpenHosted) }
            settleLayout(allOpenHosted)

            let allOpenScrolls = scrollViews(in: allOpenHosted.view)
            let allOpenHistory = try #require(allOpenScrolls.max {
                $0.convert($0.bounds, to: allOpenHosted.view).height < $1.convert($1.bounds, to: allOpenHosted.view).height
            })
            let allOpenHistoryFrame = allOpenHistory.convert(allOpenHistory.bounds, to: allOpenHosted.view)
            #expect(allOpenHistoryFrame.height >= minHistoryHeight)
            #expect(allOpenHosted.view.bounds.contains(allOpenHistoryFrame.insetBy(dx: 0.5, dy: 0.5)))

            let allOpenCheckboxes = buttons(in: allOpenHosted.view).filter { button in
                button.isEnabled && button.state == .off && (button.cell as? NSButtonCell)?.showsStateBy.contains(.contentsCellMask) == true
            }
            #expect(allOpenCheckboxes.count == 20)
            let firstOpenCheckbox = try #require(allOpenCheckboxes.min {
                $0.convert($0.bounds, to: allOpenHosted.view).minY < $1.convert($1.bounds, to: allOpenHosted.view).minY
            })
            let firstOpenFrame = firstOpenCheckbox.convert(firstOpenCheckbox.bounds, to: allOpenHosted.view)
            #expect(allOpenHosted.view.bounds.contains(firstOpenFrame.insetBy(dx: 0.5, dy: 0.5)))

            // Confirm the 20th open checkbox lives inside a scrollable to-do region inside the card.
            let todoScroll = try #require(allOpenScrolls.first { scroll in
                scroll !== allOpenHistory && allOpenCheckboxes.allSatisfy { $0.isDescendant(of: scroll) }
            })
            let todoScrollFrame = todoScroll.convert(todoScroll.bounds, to: allOpenHosted.view)
            #expect(allOpenHosted.view.bounds.contains(todoScrollFrame.insetBy(dx: 0.5, dy: 0.5)))
            if let doc = todoScroll.documentView {
                #expect(doc.bounds.height > todoScroll.contentView.bounds.height)
            }
        }
        #expect(openedURLs.isEmpty)
    }

    @Test func slackCardShowsEachMultilineTodoInFullInsideTheBoundedTodoList() throws {
        let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.root) }

        let profile = DoriProfile(id: "work", name: "Work", workingDirectory: "~",
                                  slack: SlackSettings(appName: "Godori", ownerName: "Geonhee"))
        let store = try ThreadStore(profileId: profile.id, paths: paths)
        let now = Date(timeIntervalSinceReferenceDate: 7_000)
        let link = SlackThread(threadId: "slack-multiline", teamId: "T1", channelId: "C1", channelName: "deployments",
                               threadTs: "30.1", requesterId: "U1", requesterName: "Sam",
                               permalink: "https://example.slack.com/archives/C1/p30", createdAt: now)
        try store.recordSlackRequest(.init(link: link, ts: "30.1", text: "Can you handle these deployments?")) { _ in }
        let thirdLines = ["Staging only", "Production only"]
        for (index, thirdLine) in thirdLines.enumerated() {
            try store.recordSlackReply(
                DockMessage(id: "reply-\(index)", threadId: link.threadId, role: .dori, text: "Passed it on.",
                            source: .slack, createdAt: now.addingTimeInterval(TimeInterval(index + 1))),
                todo: "Deploy release 20\nAfter the freeze lifts\n\(thirdLine)"
            )
        }
        let messages = try store.messages(threadId: link.threadId)
        let todos = try store.slackTodos(threadId: link.threadId)
        #expect(todos.count == 2)

        var openedURLs: [URL] = []
        for (compact, size, minHistoryHeight) in [
            (false, CGSize(width: 720, height: 446), CGFloat(140)),
            (true, CGSize(width: 380, height: 393), CGFloat(110)),
        ] {
            let hosted = render(
                ConversationView(profile: profile, messages: messages, compact: compact, slackThread: link,
                                 slackTodos: todos, onCompleteTodo: { _ in }, openURL: { openedURLs.append($0) })
                    .environment(AppModel(paths: paths, runsPeriodicSync: false))
                    .environment(ReplySpeaker()),
                width: size.width,
                height: size.height
            )
            defer { close(hosted) }
            settleLayout(hosted)

            let scrolls = scrollViews(in: hosted.view)
            let historyScroll = try #require(scrolls.max {
                $0.convert($0.bounds, to: hosted.view).height < $1.convert($1.bounds, to: hosted.view).height
            })
            let historyFrame = historyScroll.convert(historyScroll.bounds, to: hosted.view)
            #expect(historyFrame.height >= minHistoryHeight)
            #expect(hosted.view.bounds.contains(historyFrame.insetBy(dx: 0.5, dy: 0.5)))

            let todoFields = textFields(in: hosted.view).filter { $0.stringValue.hasPrefix("Deploy release 20") }
            #expect(todoFields.count == 2)
            let todoScroll = try #require(scrolls.first { scroll in
                scroll !== historyScroll && todoFields.allSatisfy { $0.isDescendant(of: scroll) }
            })
            let document = try #require(todoScroll.documentView)
            for thirdLine in thirdLines {
                let field = try #require(todoFields.first { $0.stringValue.hasSuffix(thirdLine) })
                // The field must be tall enough for every line of its text at its laid-out width, not cut off after line two.
                let fullHeight = field.attributedStringValue.boundingRect(
                    with: CGSize(width: field.bounds.width, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading]
                ).height
                #expect(field.bounds.height >= fullHeight - 0.5, "\(thirdLine) clipped at compact=\(compact)")
                // Every line sits inside the scrollable to-do document, so scrolling reaches it.
                let inDocument = field.convert(field.bounds, to: document)
                #expect(document.bounds.contains(inDocument.insetBy(dx: 0.5, dy: 0.5)))
            }
        }
        #expect(openedURLs.isEmpty)
    }

    @Test func sidebarSeparatesSlackSectionAboveInProgressAndMatchesRequesterOrChannel() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        let slackActive = DockThread(id: "s1", title: "Release inquiry", status: .working,
                                     createdAt: now, updatedAt: now)
        let slackDone = DockThread(id: "s2", title: "Earlier DM", status: .done,
                                   createdAt: now, updatedAt: now, finishedAt: now)
        let active = DockThread(id: "t1", title: "Refactor parser", status: .working,
                                createdAt: now, updatedAt: now)
        let done = DockThread(id: "t2", title: "Ship v1", status: .done,
                              createdAt: now, updatedAt: now, finishedAt: now)
        let links: [String: SlackThread] = [
            "s1": SlackThread(threadId: "s1", teamId: "T1", channelId: "C1", channelName: "deployments",
                              threadTs: "1.0", requesterId: "U1", requesterName: "Mina",
                              permalink: "https://example.slack.com/archives/C1/p1", createdAt: now),
            "s2": SlackThread(threadId: "s2", teamId: "T1", channelId: "D1", channelName: "DM",
                              threadTs: "2.0", requesterId: "U2", requesterName: "Alex",
                              permalink: "https://example.slack.com/archives/D1/p2", createdAt: now),
        ]

        let browse = SidebarSections(threads: [slackActive, slackDone, active, done],
                                     slackThreads: links, query: "")
        #expect(!browse.isSearching)
        #expect(browse.slack.map(\.id) == ["s1", "s2"])
        #expect(browse.active.map(\.id) == ["t1"])
        #expect(browse.done.map(\.id) == ["t2"])

        let byRequester = SidebarSections(threads: [slackActive, slackDone, active, done],
                                          slackThreads: links, query: "Mina")
        #expect(byRequester.isSearching)
        #expect(byRequester.slack.map(\.id) == ["s1"])
        #expect(byRequester.active.isEmpty)
        #expect(byRequester.done.isEmpty)

        let byChannel = SidebarSections(threads: [slackActive, slackDone, active, done],
                                        slackThreads: links, query: "#deployments")
        #expect(byChannel.slack.map(\.id) == ["s1"])
    }

    @Test func threadRowFormatsRequesterChannelOpenTodoCountAndSearchBadge() {
        let now = Date(timeIntervalSinceReferenceDate: 2_000)
        let thread = DockThread(id: "s1", title: "Deploy question", status: .waiting,
                                createdAt: now, updatedAt: now)
        let channelLink = SlackThread(threadId: "s1", teamId: "T1", channelId: "C1", channelName: "eng",
                                      threadTs: "1.0", requesterId: "U1", requesterName: "Sam",
                                      permalink: "https://example.slack.com/archives/C1/p1", createdAt: now)
        let dmLink = SlackThread(threadId: "s2", teamId: "T1", channelId: "D1", channelName: "DM",
                                 threadTs: "2.0", requesterId: "U2", requesterName: "Alex",
                                 permalink: "https://example.slack.com/archives/D1/p2", createdAt: now)

        let sidebarRow = ThreadRow(thread: thread, slack: channelLink, openTodoCount: 2, showsSlackBadge: false)
        #expect(sidebarRow.slackSubtitle == "Sam · #eng")
        #expect(sidebarRow.todoBadgeText == "2 to-dos")
        #expect(!sidebarRow.showsBadge)

        let searchRow = ThreadRow(thread: thread, slack: dmLink, openTodoCount: 1, showsSlackBadge: true)
        #expect(searchRow.slackSubtitle == "Alex · DM")
        #expect(searchRow.todoBadgeText == "1 to-do")
        #expect(searchRow.showsBadge)

        let regularRow = ThreadRow(thread: thread, slack: nil, openTodoCount: 0, showsSlackBadge: true)
        #expect(regularRow.slackSubtitle == nil)
        #expect(regularRow.todoBadgeText == nil)
        #expect(!regularRow.showsBadge)
    }

    @Test func appModelLoadsSlackConversationCardAndCheckboxCompletesTodoInCoreStore() throws {
        let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.root) }

        let profile = DoriProfile(id: "work", name: "Work", workingDirectory: "~",
                                  slack: SlackSettings(appName: "Godori", ownerName: "Geonhee"))
        try SettingsStore(paths: paths, locations: ProfileLocations())
            .save(DockSettings(profiles: [profile], selectedProfileId: profile.id))

        let store = try ThreadStore(profileId: profile.id, paths: paths)
        let now = Date(timeIntervalSinceReferenceDate: 3_000)
        let link = SlackThread(threadId: "slack-thread-1", teamId: "T1", channelId: "C1", channelName: "dev",
                               threadTs: "10.1", requesterId: "U1", requesterName: "Sam",
                               permalink: "https://example.slack.com/archives/C1/p10", createdAt: now)
        try store.recordSlackRequest(.init(link: link, ts: "10.1", text: "Can we deploy today?")) { _ in }
        try store.recordSlackReply(
            DockMessage(id: "reply-1", threadId: link.threadId, role: .dori,
                        text: "Passed your request to Geonhee.", source: .slack,
                        createdAt: now.addingTimeInterval(5)),
            todo: "Deploy release branch"
        )
        try store.appendMessage(
            DockMessage(id: "internal-1", threadId: link.threadId, role: .dori,
                        text: "Owner-only note", source: .cli,
                        createdAt: now.addingTimeInterval(10))
        )

        let model = AppModel(paths: paths, runsPeriodicSync: false)
        #expect(model.slackThreads[link.threadId] == link)
        #expect(model.slackOpenTodoCounts[link.threadId] == 1)

        model.selectThread(link.threadId)
        let selectedLink = try #require(model.selectedSlackThread)
        let todo = try #require(model.selectedSlackTodos.first)
        #expect(todo.status == .open)

        var openedURLs: [URL] = []
        let recordURL: (URL) -> Void = { openedURLs.append($0) }

        let card = SlackThreadCard(
            profile: profile,
            slackThread: selectedLink,
            messages: model.messages,
            todos: model.selectedSlackTodos,
            onCompleteTodo: { model.completeSlackTodo($0, threadId: link.threadId) },
            openURL: recordURL
        )
        #expect(card.headerText == "Asked by Sam in #dev")
        #expect(card.answerHeaderText == "Answered on Slack as Godori")
        #expect(card.displayedAnswers.map(\.text) == ["Passed your request to Geonhee."])
        #expect(card.openTodoCount == 1)
        #expect(selectedLink.permalinkURL?.absoluteString == "https://example.slack.com/archives/C1/p10")

        let hosted = render(
            ConversationView(
                profile: profile,
                messages: model.messages,
                slackThread: model.selectedSlackThread,
                slackTodos: model.selectedSlackTodos,
                onCompleteTodo: { model.completeSlackTodo($0, threadId: link.threadId) },
                openURL: recordURL
            )
            .environment(model)
            .environment(ReplySpeaker()),
            width: 640, height: 480
        )
        defer { close(hosted) }

        let values = textFields(in: hosted.view).map(\.stringValue)
        #expect(values.contains("Can we deploy today?"))
        #expect(values.contains("Passed your request to Geonhee."))
        #expect(values.contains("Owner-only note"))

        // Verify the rendered "Open in Slack" button records the permalink via openURL, and the checkbox starts unchecked and enabled.
        let cardOnly = render(card, width: 560, height: 220)
        defer { close(cardOnly) }
        let cardButtons = buttons(in: cardOnly.view)
        // One "Open in Slack" button and one enabled checkbox NSButton for the open to-do.
        #expect(cardButtons.count == 2)
        let openInSlackButton = try #require(cardButtons.first)
        let checkbox = try #require(cardButtons.last)
        #expect(openInSlackButton !== checkbox)
        #expect(checkbox.isEnabled)
        #expect(checkbox.state == .off)
        #expect(openedURLs.isEmpty)
        openInSlackButton.performClick(nil)
        #expect(openedURLs == [try #require(URL(string: "https://example.slack.com/archives/C1/p10"))])
        #expect(checkbox.state == .off)

        card.todoBinding(for: todo).wrappedValue = true
        #expect(model.slackOpenTodoCounts[link.threadId] == nil)
        #expect(model.selectedSlackTodos.first?.status == .done)
        #expect(try store.slackTodos(threadId: link.threadId).first?.status == .done)

        let updatedCard = render(
            SlackThreadCard(
                profile: profile,
                slackThread: selectedLink,
                messages: model.messages,
                todos: model.selectedSlackTodos,
                onCompleteTodo: { model.completeSlackTodo($0, threadId: link.threadId) },
                openURL: recordURL
            ),
            width: 560, height: 220
        )
        defer { close(updatedCard) }
        settleLayout(updatedCard)
        let collapsedButtons = buttons(in: updatedCard.view)
        // Only "Open in Slack" (top) and the "1 done" disclosure button (below) are rendered while collapsed.
        #expect(collapsedButtons.count == 2)
        let disclosureButton = try #require(collapsedButtons.max {
            $0.convert($0.bounds, to: updatedCard.view).minY < $1.convert($1.bounds, to: updatedCard.view).minY
        })
        disclosureButton.performClick(nil)
        settleLayout(updatedCard)
        let expandedButtons = buttons(in: updatedCard.view)
        #expect(expandedButtons.count == 3)
        let doneCheckbox = try #require(expandedButtons.first { !$0.isEnabled })
        #expect(doneCheckbox.state == .on)
        #expect(!doneCheckbox.isEnabled)
        #expect(openedURLs.count == 1)
    }

    @Test func requesterRowsShowEachSlackAuthorInOneThread() throws {
        let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let profile = DoriProfile(id: "work", name: "Work", workingDirectory: "~")
        let store = try ThreadStore(profileId: profile.id, paths: paths)
        for (index, name) in ["Sam", "Taylor"].enumerated() {
            let link = SlackThread(threadId: "t\(index)", teamId: "T1", channelId: "C1", channelName: "dev",
                                   threadTs: "10.1", requesterId: "U\(index + 1)", requesterName: name,
                                   permalink: "", createdAt: Date(timeIntervalSinceReferenceDate: Double(index)))
            try store.recordSlackRequest(.init(link: link, ts: "10.\(index + 1)", text: "Question \(index)")) { _ in }
        }
        let thread = try #require(try store.slackThread(threadId: "t0"))
        var openedURLs: [URL] = []
        let names = try store.messages(threadId: thread.threadId).map { message in
            let hosted = render(MessageRow(profile: profile, message: message, compact: false,
                                           requesterName: thread.requesterName, openURL: { openedURLs.append($0) }))
            defer { close(hosted) }
            #expect(textFields(in: hosted.view).map(\.stringValue).contains(message.text))
            return hosted.view.rootView.resolvedRequesterName
        }
        #expect(names == ["Sam", "Taylor"])
        #expect(openedURLs.isEmpty)
    }

    @Test func requesterMessagesRenderDistinctFromOwnerAndDoNotResolveLocalFilesOrLinks() throws {
        let profile = DoriProfile(id: "work", name: "Work", workingDirectory: "~",
                                  slack: SlackSettings(appName: "Godori", ownerName: "Geonhee"))
        let now = Date(timeIntervalSinceReferenceDate: 4_000)
        let requesterText = "Check \(#filePath) and [link](https://example.com)"
        let requesterMessage = DockMessage(
            id: "req-1", threadId: "t1", role: .requester,
            text: requesterText, source: .slack, createdAt: now
        )
        let ownerMessage = DockMessage(
            id: "own-1", threadId: "t1", role: .owner,
            text: "Owner follow-up note", source: .text, createdAt: now.addingTimeInterval(1)
        )
        let slackDoriReply = DockMessage(
            id: "dori-slack", threadId: "t1", role: .dori,
            text: "Shared status on Slack", source: .slack, createdAt: now.addingTimeInterval(2)
        )
        let cliDoriReply = DockMessage(
            id: "dori-cli", threadId: "t1", role: .dori,
            text: "Internal summary for owner", source: .cli, createdAt: now.addingTimeInterval(3)
        )

        var openedURLs: [URL] = []
        let recordURL: (URL) -> Void = { openedURLs.append($0) }
        let evidenceMessage = DockMessage(
            id: "lane-1", threadId: "t1", role: .lane,
            text: "Lane verified output", source: .cli, createdAt: now.addingTimeInterval(4),
            laneKey: "build", evidence: ["https://example.com/build/42"]
        )
        let requesterRow = MessageRow(profile: profile, message: requesterMessage, compact: false,
                                      requesterName: "Jordan", openURL: recordURL)
        let slackReplyRow = MessageRow(profile: profile, message: slackDoriReply, compact: false,
                                       requesterName: "Jordan", openURL: recordURL)
        let cliReplyRow = MessageRow(profile: profile, message: cliDoriReply, compact: false,
                                     requesterName: "Jordan", openURL: recordURL)
        let laneRow = MessageRow(profile: profile, message: evidenceMessage, compact: false,
                                 requesterName: "Jordan", openURL: recordURL)
        #expect(requesterRow.resolvedRequesterName == "Jordan")
        #expect(!requesterRow.showsSentToSlackLabel)
        #expect(slackReplyRow.showsSentToSlackLabel)
        #expect(!cliReplyRow.showsSentToSlackLabel)

        let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let model = AppModel(paths: paths, runsPeriodicSync: false)

        let hosted = render(
            VStack(spacing: 12) {
                requesterRow
                MessageRow(profile: profile, message: ownerMessage, compact: false,
                           requesterName: "Jordan", openURL: recordURL)
                slackReplyRow
                cliReplyRow
                laneRow
            }
            .environment(model)
            .environment(ReplySpeaker()),
            width: 600, height: 420
        )
        defer { close(hosted) }
        #expect(openedURLs.isEmpty)
        let evidenceCard = render(laneRow, width: 420, height: 120)
        defer { close(evidenceCard) }
        let evidenceButton = try #require(buttons(in: evidenceCard.view).first)
        evidenceButton.performClick(nil)
        #expect(openedURLs == [try #require(URL(string: "https://example.com/build/42"))])

        let fields = textFields(in: hosted.view)
        let values = fields.map(\.stringValue)
        // Untrusted requester text stays literal: neither local [file1] tokens nor markdown link stripping.
        #expect(values.contains(requesterText))
        #expect(!values.contains("[file1]"))

        let requesterField = try #require(fields.first { $0.stringValue == requesterText })
        let ownerField = try #require(fields.first { $0.stringValue == "Owner follow-up note" })
        let requesterX = requesterField.convert(requesterField.bounds, to: hosted.view).minX
        let ownerX = ownerField.convert(ownerField.bounds, to: hosted.view).minX
        // Requester messages align on the leading side while owner messages align on the trailing side.
        #expect(requesterX + 120 < ownerX)
    }

    @Test func panelShowsSlackBadgeOnlyOnSlackThreadsAndRejectsUnsafePermalinks() throws {
        let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.root) }

        let profile = DoriProfile(id: "work", name: "Work", workingDirectory: "~",
                                  slack: SlackSettings(appName: "Godori", ownerName: "Geonhee"))
        try SettingsStore(paths: paths, locations: ProfileLocations())
            .save(DockSettings(profiles: [profile], selectedProfileId: profile.id))

        let store = try ThreadStore(profileId: profile.id, paths: paths)
        let now = Date(timeIntervalSinceReferenceDate: 5_000)
        try store.createThread(DockThread(id: "regular", title: "Local task", status: .working,
                                          createdAt: now, updatedAt: now))
        let unsafeLink = SlackThread(threadId: "slack-dm", teamId: "T1", channelId: "D9", channelName: "DM",
                                     threadTs: "9.0", requesterId: "U9", requesterName: "Taylor",
                                     permalink: "javascript:alert(1)", createdAt: now.addingTimeInterval(10))
        try store.recordSlackRequest(.init(link: unsafeLink, ts: "9.0", text: "Quick question")) { _ in }

        var openedURLs: [URL] = []
        #expect(unsafeLink.permalinkURL == nil)
        let unsafeCard = render(
            SlackThreadCard(profile: profile, slackThread: unsafeLink, messages: [], todos: [],
                            openURL: { openedURLs.append($0) }),
            width: 380, height: 120
        )
        defer { close(unsafeCard) }
        // Unsafe non-http(s) permalinks must not create a clickable button.
        #expect(buttons(in: unsafeCard.view).isEmpty)
        #expect(openedURLs.isEmpty)

        let model = AppModel(paths: paths, runsPeriodicSync: false)
        let speaker = ReplySpeaker()
        let controller = PanelController(model: model, speaker: speaker)
        controller.expandLatest()
        #expect(model.selectedThreadId == "slack-dm")

        let panelView = PanelView(controller: controller)
        #expect(panelView.headerTitle == "Taylor (DM)")
        #expect(panelView.showsHeaderSlackBadge)

        model.selectThread("regular")
        #expect(panelView.headerTitle == "Local task")
        #expect(!panelView.showsHeaderSlackBadge)

        model.selectThread("slack-dm")
        controller.showingHistory = true
        #expect(panelView.headerTitle == "History")
        #expect(!panelView.showsHeaderSlackBadge)

        let historyRows = model.threads.map { thread in
            ThreadRow(
                thread: thread,
                slack: model.slackThreads[thread.id],
                openTodoCount: model.slackOpenTodoCounts[thread.id, default: 0],
                showsSlackBadge: true
            )
        }
        #expect(historyRows.filter(\.showsBadge).map(\.thread.id) == ["slack-dm"])
    }

    @Test func ownerMentionThreadsShowDistinctCardSidebarMarkerAndMentionCaptionsWhileAppThreadsStayUnchanged() throws {
        let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.root) }

        let profile = DoriProfile(id: "work", name: "Work", workingDirectory: "~",
                                  slack: SlackSettings(appName: "Godori", ownerName: "Geonhee"))
        try SettingsStore(paths: paths, locations: ProfileLocations())
            .save(DockSettings(profiles: [profile], selectedProfileId: profile.id))

        let store = try ThreadStore(profileId: profile.id, paths: paths)
        let now = Date(timeIntervalSinceReferenceDate: 8_000)

        let appLink = SlackThread(threadId: "t-app", teamId: "T1", channelId: "C1", channelName: "dev",
                                  threadTs: "10.1", requesterId: "U1", requesterName: "Sam",
                                  permalink: "https://example.slack.com/archives/C1/p10", createdAt: now)
        try store.recordSlackRequest(.init(link: appLink, ts: "10.1", text: "App question", via: .app)) { _ in }

        let ownerLink = SlackThread(threadId: "t-owner", teamId: "T1", channelId: "C1", channelName: "dev",
                                    threadTs: "20.1", requesterId: "U2", requesterName: "Mina",
                                    permalink: "https://example.slack.com/archives/C1/p20",
                                    createdAt: now.addingTimeInterval(10))
        try store.recordSlackRequest(
            .init(link: ownerLink, ts: "20.1", text: "@Geonhee when is release?", via: .owner,
                  mention: .personal, ownerName: "Geonhee")
        ) { _ in }
        try store.recordSlackRequest(
            .init(link: ownerLink, ts: "20.2", text: "Urgent ping", via: .owner,
                  mention: .here, ownerName: "Geonhee")
        ) { _ in }
        try store.recordSlackRequest(
            .init(link: ownerLink, ts: "20.3", text: "Broadcast ping", via: .owner,
                  mention: .channel, ownerName: "Geonhee")
        ) { _ in }
        try store.recordSlackRequest(
            .init(link: ownerLink, ts: "20.4", text: "Team ping", via: .owner,
                  mention: .group, ownerName: "Geonhee")
        ) { _ in }

        let bothLink = SlackThread(threadId: "t-both", teamId: "T1", channelId: "C2", channelName: "releases",
                                   threadTs: "30.1", requesterId: "U3", requesterName: "Alex",
                                   permalink: "https://example.slack.com/archives/C2/p30",
                                   createdAt: now.addingTimeInterval(20))
        try store.recordSlackRequest(
            .init(link: bothLink, ts: "30.1", text: "@Geonhee status?", via: .both,
                  mention: .personal, ownerName: "Geonhee")
        ) { _ in }

        let model = AppModel(paths: paths, runsPeriodicSync: false)
        #expect(model.slackThreadRoutes["t-app"] == .app)
        #expect(model.slackThreadRoutes["t-owner"] == .owner)
        #expect(model.slackThreadRoutes["t-both"] == .both)

        var openedURLs: [URL] = []
        let recordURL: (URL) -> Void = { openedURLs.append($0) }

        // 1. App-mention thread looks exactly as before: no owner-mention badge, marker, or caption.
        let appMessages = try store.messages(threadId: "t-app")
        let appCard = SlackThreadCard(profile: profile, slackThread: appLink, messages: appMessages,
                                      todos: [], openURL: recordURL)
        #expect(appCard.latestSlackVia == .app)
        #expect(appCard.headerText == "Asked by Sam in #dev")
        #expect(appCard.showsOwnerMentionBadge == false)

        let appMessageRow = MessageRow(profile: profile, message: try #require(appMessages.first), compact: false,
                                       requesterName: appLink.requesterName, openURL: recordURL)
        #expect(appMessageRow.showsOwnerMentionBadge == false)
        #expect(appMessageRow.ownerMentionKindCaption == nil)

        let hostedApp = render(
            ConversationView(profile: profile, messages: appMessages, slackThread: appLink, openURL: recordURL)
                .environment(model)
                .environment(ReplySpeaker()),
            width: 600, height: 320
        )
        defer { close(hostedApp) }
        #expect(textFields(in: hostedApp.view).map(\.stringValue).contains("App question"))

        let appThread = try #require(model.threads.first { $0.id == "t-app" })
        let appSidebarRow = ThreadRow(thread: appThread, slack: appLink,
                                      slackVia: model.slackThreadRoutes["t-app"], showsSlackBadge: false)
        #expect(appSidebarRow.showsOwnerMentionMarker == false)
        #expect(appSidebarRow.ownerMentionMarkerText == nil)

        // 2. Owner-mention thread shows "<name> mentioned you in #channel", "Owner mention" badge,
        //    sidebar marker, and mention kind captions for personal, @here, @channel, and group.
        let ownerMessages = try store.messages(threadId: "t-owner")
        let ownerCard = SlackThreadCard(profile: profile, slackThread: ownerLink, messages: ownerMessages,
                                        todos: [], openURL: recordURL)
        #expect(ownerCard.latestSlackVia == .owner)
        #expect(ownerCard.headerText == "Mina mentioned you in #dev")
        #expect(ownerCard.showsOwnerMentionBadge == true)

        let ownerRows = ownerMessages.map {
            MessageRow(profile: profile, message: $0, compact: false,
                       requesterName: ownerLink.requesterName, openURL: recordURL)
        }
        #expect(ownerRows.allSatisfy { $0.showsOwnerMentionBadge })
        #expect(ownerRows.map(\.ownerMentionKindCaption) == [
            "Personal mention", "@here mention", "@channel mention", "Group mention",
        ])

        let hostedOwner = render(
            ConversationView(profile: profile, messages: ownerMessages, slackThread: ownerLink, openURL: recordURL)
                .environment(model)
                .environment(ReplySpeaker()),
            width: 640, height: 520
        )
        defer { close(hostedOwner) }
        let ownerMessageValues = textFields(in: hostedOwner.view).map(\.stringValue)
        #expect(ownerMessageValues.contains("@Geonhee when is release?"))
        #expect(ownerMessageValues.contains("Urgent ping"))
        #expect(ownerMessageValues.contains("Broadcast ping"))
        #expect(ownerMessageValues.contains("Team ping"))

        let ownerThread = try #require(model.threads.first { $0.id == "t-owner" })
        let ownerSidebarRow = ThreadRow(thread: ownerThread, slack: ownerLink,
                                        slackVia: model.slackThreadRoutes["t-owner"], showsSlackBadge: false)
        #expect(ownerSidebarRow.showsOwnerMentionMarker == true)
        #expect(ownerSidebarRow.ownerMentionMarkerText == "@you")
        let hostedOwnerRow = render(ownerSidebarRow, width: 320, height: 80)
        defer { close(hostedOwnerRow) }
        #expect(hostedOwnerRow.view.bounds.height > 0)

        // 3. Combined (.both) mention shows "Asked <App> and mentioned you in #channel" and sidebar marker.
        let bothMessages = try store.messages(threadId: "t-both")
        let bothCard = SlackThreadCard(profile: profile, slackThread: bothLink, messages: bothMessages,
                                       todos: [], openURL: recordURL)
        #expect(bothCard.latestSlackVia == .both)
        #expect(bothCard.headerText == "Asked Godori and mentioned you in #releases")
        #expect(bothCard.showsOwnerMentionBadge == true)
        let bothRow = MessageRow(profile: profile, message: try #require(bothMessages.first), compact: false,
                                 requesterName: bothLink.requesterName, openURL: recordURL)
        #expect(bothRow.showsOwnerMentionBadge == true)
        #expect(bothRow.ownerMentionKindCaption == "Personal mention")
        let bothThread = try #require(model.threads.first { $0.id == "t-both" })
        let bothSidebarRow = ThreadRow(thread: bothThread, slack: bothLink,
                                       slackVia: model.slackThreadRoutes["t-both"], showsSlackBadge: false)
        #expect(bothSidebarRow.showsOwnerMentionMarker == true)
        #expect(bothSidebarRow.ownerMentionMarkerText == "@you")
        #expect(openedURLs.isEmpty)
    }
}
