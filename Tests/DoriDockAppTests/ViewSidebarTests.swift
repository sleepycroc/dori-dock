import AppKit
@testable import DoriDockApp
@testable import DoriDockCore
import os
import SwiftUI
import Testing

@MainActor
private final class HostedSidebarViewsHarness: ObservableObject {
    @Published var viewsState = SidebarViewsEditorState()
}

private struct HostedSidebarWithViewsHarness: View {
    let profile: DoriProfile
    @ObservedObject var harness: HostedSidebarViewsHarness

    var body: some View {
        ThreadSidebar(
            profile: profile,
            viewsState: $harness.viewsState,
            presentsModals: false
        )
    }
}

private struct HostedAddViewEditor: View {
    @ObservedObject var harness: HostedSidebarViewsHarness
    let model: AppModel
    var onCreated: ((DockView) -> Void)? = nil

    var body: some View {
        if let current = harness.viewsState.addDraft {
            AddViewSheet(
                draft: Binding(
                    get: { harness.viewsState.addDraft ?? current },
                    set: { harness.viewsState.addDraft = $0 }
                ),
                customStatuses: model.customStatuses,
                onCancel: { harness.viewsState.cancelAdding() },
                onAdd: {
                    if let created = harness.viewsState.commitAdd(in: model) {
                        onCreated?(created)
                    }
                }
            )
        }
    }
}

private struct HostedRenameViewEditor: View {
    @ObservedObject var harness: HostedSidebarViewsHarness
    let model: AppModel

    var body: some View {
        if let current = harness.viewsState.renameDraft {
            RenameViewSheet(
                draft: Binding(
                    get: { harness.viewsState.renameDraft ?? current },
                    set: { harness.viewsState.renameDraft = $0 }
                ),
                onCancel: { harness.viewsState.cancelRenaming() },
                onSave: { _ = harness.viewsState.commitRename(in: model) }
            )
        }
    }
}

private struct HostedSelectedProfileSidebar: View {
    @Environment(AppModel.self) private var model
    @ObservedObject var harness: HostedSidebarViewsHarness

    var body: some View {
        if let profile = model.selectedProfile {
            ThreadSidebar(profile: profile, viewsState: $harness.viewsState, presentsModals: false)
        }
    }
}

@MainActor
@Suite(.serialized)
struct ViewSidebarTests {
    private static let keepAliveWindow: NSWindow = {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: CGRect(x: -30_000, y: -30_000, width: 1, height: 1),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.animationBehavior = .none
        window.orderFrontRegardless()
        return window
    }()

    struct Hosted<V: View> {
        let window: NSWindow
        let view: NSHostingView<V>
    }

    func render<V: View>(_ rootView: V, width: CGFloat = 320, height: CGFloat = 680) -> Hosted<V> {
        _ = Self.keepAliveWindow
        let frame = CGRect(x: -30_000, y: -30_000, width: width, height: height)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        let host = NSHostingView(rootView: rootView)
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: frame.size)
        window.contentView = host
        window.setContentSize(frame.size)
        settleLayout(host)
        return Hosted(window: window, view: host)
    }

    func close<V>(_ hosted: Hosted<V>) {
        hosted.window.contentView = nil
        RunLoop.main.run(mode: .default, before: Date())
    }

    func settleLayout(_ view: NSView, passes: Int = 8) {
        for _ in 0..<passes {
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(mode: .default, before: Date())
            view.layoutSubtreeIfNeeded()
            for tableView in descendants(of: view).compactMap({ $0 as? NSTableView }) where tableView.numberOfRows > 0 {
                for row in 0..<min(tableView.numberOfRows, 50) {
                    if tableView.numberOfColumns > 0 {
                        _ = tableView.view(atColumn: 0, row: row, makeIfNecessary: true)
                    }
                }
            }
            view.layoutSubtreeIfNeeded()
        }
    }

    func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    func buttons(in view: NSView) -> [NSButton] {
        descendants(of: view).compactMap { candidate in
            guard let button = candidate as? NSButton, !button.isHiddenOrHasHiddenAncestor else { return nil }
            return button
        }
    }

    func outlineView(in view: NSView) -> NSOutlineView? {
        descendants(of: view).compactMap { $0 as? NSOutlineView }.first
    }

    /// Selects every non-group row in the hosted outline view in top-to-bottom order and returns the thread IDs
    /// bound to those rows, plus the row indices of section group headers.
    func renderedOutlineStructure(in view: NSView, model: AppModel) throws -> (groupRows: [Int], threadIds: [String]) {
        let outline = try #require(outlineView(in: view))
        var groupRows: [Int] = []
        var threadIds: [String] = []
        let previousSelection = model.selectedThreadId
        for row in 0..<outline.numberOfRows {
            let item = outline.item(atRow: row)
            let isGroup = outline.rowView(atRow: row, makeIfNecessary: true)?.isGroupRowStyle == true
                || (item.flatMap { outline.delegate?.outlineView?(outline, isGroupItem: $0) } == true)
            if isGroup {
                groupRows.append(row)
            } else {
                outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                settleLayout(view, passes: 3)
                if let id = model.selectedThreadId {
                    threadIds.append(id)
                }
            }
        }
        model.selectThread(previousSelection)
        settleLayout(view, passes: 2)
        return (groupRows, threadIds)
    }

    func sidebarViewButtons(in view: NSView) -> [NSButton] {
        buttons(in: view)
            .filter { $0.title != "Add View" && $0.convert($0.bounds, to: view).minX < 120 }
            .sorted { $0.convert($0.bounds, to: view).minY < $1.convert($1.bounds, to: view).minY }
    }

    func sidebarAddViewButton(in view: NSView) -> NSButton? {
        if let byTitle = buttons(in: view).first(where: { $0.title == "Add View" }) {
            return byTitle
        }
        let trailing = buttons(in: view)
            .filter { $0.convert($0.bounds, to: view).minX >= 120 }
            .sorted { $0.convert($0.bounds, to: view).minY < $1.convert($1.bounds, to: view).minY }
        return trailing.count >= 2 ? trailing[1] : nil
    }

    func textFields(in view: NSView) -> [NSTextField] {
        descendants(of: view).compactMap { candidate in
            guard let field = candidate as? NSTextField, !field.isHiddenOrHasHiddenAncestor else { return nil }
            return field
        }
    }

    @Test func appModelExposesBlocksLabelsPlacementCustomStatusAndSlackLinked() throws {
        let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.root) }

        var blocks = DockBlocks()
        blocks.statuses = [CustomStatus(id: "review", name: "Review waiting")]
        let profile = DoriProfile(
            id: "work",
            name: "Work",
            workingDirectory: paths.root.path,
            configPath: paths.root.appendingPathComponent("config.json").path,
            stateDirOverride: paths.root.appendingPathComponent("state").path,
            slack: SlackSettings(appName: "Godori", ownerName: "Geonhee"),
            blocks: blocks
        )
        let settingsStore = SettingsStore(paths: paths, locations: ProfileLocations())
        try settingsStore.save(DockSettings(profiles: [profile], selectedProfileId: profile.id))

        let store = try ThreadStore(profileId: profile.id, paths: paths)
        let now = Date()
        try store.createThread(
            DockThread(
                id: "main-linked",
                title: "Ask dev channel",
                status: .working,
                createdAt: now,
                updatedAt: now,
                placement: .main,
                source: .dock,
                labels: ["repo:dori-dock", "channel:dev"]
            )
        )
        try store.recordPublication(
            DockMessage(
                id: "pub-1",
                threadId: "main-linked",
                role: .dori,
                text: "Posted question",
                source: .slack,
                createdAt: now
            ),
            destination: .init(target: "#dev", channel: "C1"),
            post: .init(timestamp: "100.1", asOwner: false)
        )
        try store.createThread(
            DockThread(
                id: "main-plain",
                title: "Local refactor",
                status: .working,
                createdAt: now,
                updatedAt: now.addingTimeInterval(-10),
                placement: .main,
                source: .dock
            )
        )
        let slackLink = SlackThread(
            threadId: "slack-1",
            teamId: "T1",
            channelId: "C1",
            channelName: "dev",
            threadTs: "200.1",
            requesterId: "U1",
            requesterName: "Sam",
            permalink: "https://example.slack.com/archives/C1/p200",
            createdAt: now.addingTimeInterval(-20)
        )
        try store.recordSlackRequest(.init(link: slackLink, ts: "200.1", text: "Need review")) { _ in }
        try store.setPlacement(threadId: "slack-1", .slackDori)

        let model = AppModel(paths: paths, runsPeriodicSync: false)
        #expect(model.blocks.statuses == [CustomStatus(id: "review", name: "Review waiting")])
        #expect(model.effectiveViews == DockBlocks.defaultViews)
        #expect(model.labels(for: "main-linked") == ["channel:dev", "repo:dori-dock"])
        #expect(model.threadLabels["main-linked"] == ["channel:dev", "repo:dori-dock"])
        #expect(model.labels(for: "slack-1") == ["channel:dev", "source:slack"])
        #expect(model.availableLabelPrefixes == ["channel:", "repo:", "source:"])
        #expect(model.placement(for: "main-linked") == .main)
        #expect(model.placement(for: "slack-1") == .slackDori)
        #expect(model.isSlackLinked("main-linked"))
        #expect(model.isSlackLinked("slack-1"))
        #expect(!model.isSlackLinked("main-plain"))

        model.setThreadCustomStatus("review", threadId: "main-plain", profileId: profile.id)
        #expect(model.customStatus(for: "main-plain") == "review")
        #expect(try store.thread(id: "main-plain")?.customStatus == "review")

        model.setThreadPlacement(.slackDori, threadId: "main-plain", profileId: profile.id)
        #expect(model.placement(for: "main-plain") == .slackDori)
        #expect(try store.thread(id: "main-plain")?.placement == .slackDori)

        model.setThreadCustomStatus(nil, threadId: "main-plain", profileId: profile.id)
        #expect(model.customStatus(for: "main-plain") == nil)

        // Updating settings externally and reloading refreshes blocks in AppModel.
        try settingsStore.update(id: profile.id) { current in
            var next = current
            var nextBlocks = next.blocks ?? DockBlocks()
            nextBlocks.statuses.append(CustomStatus(id: "blocked", name: "Blocked"))
            next.blocks = nextBlocks
            return next
        }
        model.reloadSettings()
        #expect(model.customStatuses.map(\.id) == ["review", "blocked"])

        // Unrelated thread selection (markSeen) does not invalidate stored blocks/labels/placements/slackLinked observations.
        let invalidated = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = model.blocks
            _ = model.threadLabels
            _ = model.threadPlacements
            _ = model.threadCustomStatuses
            _ = model.slackLinkedThreadIds
        } onChange: {
            invalidated.withLock { $0 = true }
        }
        model.selectThread("main-linked")
        #expect(!invalidated.withLock { $0 })
    }

    private func makeFixture() throws -> (paths: DockPaths, profile: DoriProfile, store: ThreadStore, model: AppModel) {
        let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var blocks = DockBlocks()
        blocks.statuses = [CustomStatus(id: "review", name: "Review waiting")]
        let profile = DoriProfile(
            id: "work",
            name: "Work",
            workingDirectory: paths.root.path,
            configPath: paths.root.appendingPathComponent("config.json").path,
            stateDirOverride: paths.root.appendingPathComponent("state").path,
            slack: SlackSettings(appName: "Godori", ownerName: "Geonhee"),
            blocks: blocks
        )
        try SettingsStore(paths: paths, locations: ProfileLocations())
            .save(DockSettings(profiles: [profile], selectedProfileId: profile.id))

        let store = try ThreadStore(profileId: profile.id, paths: paths)
        let now = Date()
        // 1. Main working thread with recent Slack post (Slack linked) + repo:alpha
        try store.createThread(
            DockThread(
                id: "t-main-working",
                title: "Alpha feature",
                status: .working,
                createdAt: now,
                updatedAt: now,
                placement: .main,
                source: .dock,
                labels: ["repo:alpha"]
            )
        )
        try store.recordPublication(
            DockMessage(id: "pub-alpha", threadId: "t-main-working", role: .dori,
                        text: "Asked #dev", source: .slack, createdAt: now),
            destination: .init(target: "#dev", channel: "C1"),
            post: .init(timestamp: "10.1", asOwner: false)
        )
        // 2. Main waiting thread + repo:beta (not Slack linked)
        try store.createThread(
            DockThread(
                id: "t-main-waiting",
                title: "Beta question",
                status: .waiting,
                createdAt: now,
                updatedAt: now.addingTimeInterval(-10),
                placement: .main,
                source: .github,
                labels: ["repo:beta"]
            )
        )
        // 3. Main done thread without repo label (unlabeled for repo:)
        try store.createThread(
            DockThread(
                id: "t-main-done",
                title: "Shipped release",
                status: .done,
                createdAt: now,
                updatedAt: now.addingTimeInterval(-20),
                finishedAt: now.addingTimeInterval(-20),
                placement: .main,
                source: .dock
            )
        )
        // 4. Main thread in custom status "review" (underlying status .working) + repo:alpha
        try store.createThread(
            DockThread(
                id: "t-main-custom",
                title: "PR review check",
                status: .working,
                createdAt: now,
                updatedAt: now.addingTimeInterval(-30),
                placement: .main,
                source: .github,
                customStatus: "review",
                labels: ["repo:alpha"]
            )
        )
        // 5. Slack Dori thread (Slack linked via slack_threads)
        let slackLink = SlackThread(
            threadId: "t-slack-dori",
            teamId: "T1",
            channelId: "C1",
            channelName: "ops",
            threadTs: "20.1",
            requesterId: "U1",
            requesterName: "Mina",
            permalink: "https://example.slack.com/archives/C1/p20",
            createdAt: now.addingTimeInterval(-40)
        )
        try store.recordSlackRequest(.init(link: slackLink, ts: "20.1", text: "Deploy status?")) { _ in }
        try store.updateTitle(id: "t-slack-dori", title: "Ops deploy inquiry", at: now.addingTimeInterval(-40))
        try store.setPlacement(threadId: "t-slack-dori", .slackDori)

        let model = AppModel(paths: paths, runsPeriodicSync: false)
        return (paths, profile, store, model)
    }

    @Test func defaultFiveViewsRenderWithCountsDefaultToMainAndSelectSlackDori() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.paths.root) }
        let model = fixture.model
        let profile = try #require(model.selectedProfile)

        let hosted = render(
            ThreadSidebar(profile: profile)
                .environment(model),
            width: 320,
            height: 780
        )
        defer { close(hosted) }

        let sections = SidebarSections(
            threads: model.threads,
            slackThreads: model.slackThreads,
            blocks: model.blocks,
            query: ""
        )
        #expect(sections.views.map(\.view.name) == [
            "My conversations", "Slack Dori", "In progress", "Waiting", "Done",
        ])
        #expect(sections.views.map(\.count) == [4, 1, 1, 1, 1])
        #expect(sections.selectedView?.id == "main")

        let viewRows = sections.views.map { entry in
            SidebarViewRow(entry: entry, isSelected: entry.view.id == sections.selectedView?.id, action: {})
        }
        #expect(viewRows.map { "\($0.titleText): \($0.countText)" } == [
            "My conversations: 4",
            "Slack Dori: 1",
            "In progress: 1",
            "Waiting: 1",
            "Done: 1",
        ])

        let viewButtons = sidebarViewButtons(in: hosted.view)
        #expect(viewButtons.count == 5)

        // Default selection "My conversations" renders 1 section header + the 4 main threads (and NOT Slack Dori).
        let initialOutline = try renderedOutlineStructure(in: hosted.view, model: model)
        #expect(initialOutline.groupRows == [0])
        #expect(initialOutline.threadIds == ["t-main-working", "t-main-waiting", "t-main-done", "t-main-custom"])

        // Click the "Slack Dori" view button (index 1) in the hosted sidebar and verify only slackDori threads appear.
        viewButtons[1].performClick(nil)
        settleLayout(hosted.view)

        let slackOutline = try renderedOutlineStructure(in: hosted.view, model: model)
        #expect(slackOutline.groupRows == [0])
        #expect(slackOutline.threadIds == ["t-slack-dori"])

        // Verify clicking In progress (index 2), Waiting (index 3), and Done (index 4) filters accordingly.
        viewButtons[2].performClick(nil)
        settleLayout(hosted.view)
        #expect(try renderedOutlineStructure(in: hosted.view, model: model).threadIds == ["t-main-working"])

        viewButtons[3].performClick(nil)
        settleLayout(hosted.view)
        #expect(try renderedOutlineStructure(in: hosted.view, model: model).threadIds == ["t-main-waiting"])

        viewButtons[4].performClick(nil)
        settleLayout(hosted.view)
        #expect(try renderedOutlineStructure(in: hosted.view, model: model).threadIds == ["t-main-done"])
    }

    @Test func groupByRepoPrefixRendersOneSectionPerRepoAndOtherForUnlabeled() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.paths.root) }
        let model = fixture.model

        #expect(model.updateBlocks { blocks in
            var views = blocks.effectiveViews
            views[0].groupByLabelPrefix = "repo:"
            blocks.views = views
        })
        let profile = try #require(model.selectedProfile)

        let sections = SidebarSections(
            threads: model.threads,
            slackThreads: model.slackThreads,
            blocks: model.blocks,
            selectedViewId: "main",
            query: ""
        )
        #expect(sections.groups.map(\.title) == ["alpha", "beta", "Other"])
        #expect(sections.groups[0].threads.map(\.id) == ["t-main-working", "t-main-custom"])
        #expect(sections.groups[1].threads.map(\.id) == ["t-main-waiting"])
        #expect(sections.groups[2].threads.map(\.id) == ["t-main-done"])

        let hosted = render(
            ThreadSidebar(profile: profile, initialViewId: "main")
                .environment(model),
            width: 320,
            height: 820
        )
        defer { close(hosted) }

        // Group rows at 0 ("alpha" -> 2 threads), 3 ("beta" -> 1 thread), 5 ("Other" -> 1 thread).
        let outline = try renderedOutlineStructure(in: hosted.view, model: model)
        #expect(outline.groupRows == [0, 3, 5])
        #expect(outline.threadIds == ["t-main-working", "t-main-custom", "t-main-waiting", "t-main-done"])
    }

    @Test func slackLinkedMarkerRendersTextAndSymbolOnlyForLinkedThreads() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.paths.root) }
        let model = fixture.model

        let linkedThread = try #require(model.threads.first { $0.id == "t-main-working" })
        let unlinkedThread = try #require(model.threads.first { $0.id == "t-main-waiting" })
        let slackDoriThread = try #require(model.threads.first { $0.id == "t-slack-dori" })

        #expect(model.isSlackLinked(linkedThread.id))
        #expect(!model.isSlackLinked(unlinkedThread.id))
        #expect(model.isSlackLinked(slackDoriThread.id))

        let linkedView = ThreadRow(thread: linkedThread, isSlackLinked: model.isSlackLinked(linkedThread.id))
        let sameThreadUnlinkedView = ThreadRow(thread: linkedThread, isSlackLinked: false)
        let unlinkedView = ThreadRow(thread: unlinkedThread, isSlackLinked: model.isSlackLinked(unlinkedThread.id))

        #expect(linkedView.showsSlackLinkedMarker)
        #expect(!sameThreadUnlinkedView.showsSlackLinkedMarker)
        #expect(!unlinkedView.showsSlackLinkedMarker)
        #expect(SlackLinkedMarker.title == "Slack linked")
        #expect(SlackLinkedMarker.symbolName == "link")
        #expect(NSImage(systemSymbolName: SlackLinkedMarker.symbolName, accessibilityDescription: nil) != nil)

        let linkedHost = NSHostingView(rootView: linkedView.fixedSize())
        let unlinkedSameHost = NSHostingView(rootView: sameThreadUnlinkedView.fixedSize())
        linkedHost.layoutSubtreeIfNeeded()
        unlinkedSameHost.layoutSubtreeIfNeeded()
        // Rendering the "Slack linked" label + link SF Symbol widens the row's intrinsic status line.
        #expect(linkedHost.fittingSize.width > unlinkedSameHost.fittingSize.width + 40)

        let hostedLinked = render(linkedView, width: 320, height: 70)
        defer { close(hostedLinked) }
        let hostedUnlinked = render(unlinkedView, width: 320, height: 70)
        defer { close(hostedUnlinked) }
        #expect(hostedLinked.view.bounds.height > 0)
        #expect(hostedUnlinked.view.bounds.height > 0)
    }

    @Test func searchFindsThreadOutsideSelectedView() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.paths.root) }
        let model = fixture.model
        let profile = try #require(model.selectedProfile)

        // Selected view is "Done" (which only contains "Shipped release"), but query searches for a Slack Dori thread.
        let hosted = render(
            ThreadSidebar(profile: profile, initialViewId: "done", initialQuery: "Ops deploy")
                .environment(model),
            width: 320,
            height: 760
        )
        defer { close(hosted) }

        let searchOutline = try renderedOutlineStructure(in: hosted.view, model: model)
        #expect(searchOutline.groupRows == [0])
        #expect(searchOutline.threadIds == ["t-slack-dori"])

        // Also search by Slack requester name while on "My conversations".
        let byRequesterHosted = render(
            ThreadSidebar(profile: profile, initialViewId: "main", initialQuery: "Mina")
                .environment(model),
            width: 320,
            height: 760
        )
        defer { close(byRequesterHosted) }
        let requesterOutline = try renderedOutlineStructure(in: byRequesterHosted.view, model: model)
        #expect(requesterOutline.threadIds == ["t-slack-dori"])
    }

    @Test func movingThreadToCustomStatusAndPlacementUpdatesViewsImmediatelyAndSurvivesDeletedStatus() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.paths.root) }
        let model = fixture.model

        // Add a view that filters by custom:review so we can verify the thread moves into it.
        #expect(model.updateBlocks { blocks in
            var views = blocks.effectiveViews
            views.append(DockView(id: "review-view", name: "Review queue", filter: .init(statuses: ["custom:review"])))
            blocks.views = views
        })
        let profile = try #require(model.selectedProfile)

        let hosted = render(
            ThreadSidebar(profile: profile, initialViewId: "working")
                .environment(model),
            width: 320,
            height: 820
        )
        defer { close(hosted) }

        // Initially "In progress" contains t-main-working.
        #expect(try renderedOutlineStructure(in: hosted.view, model: model).threadIds == ["t-main-working"])

        let workingThread = try #require(model.threads.first { $0.id == "t-main-working" })
        let initialMenu = ThreadContextMenuModel(thread: workingThread, statuses: model.customStatuses, profileId: profile.id)
        #expect(initialMenu.statusOptions == [
            .init(statusId: nil, title: "Automatic", isSelected: true),
            .init(statusId: "review", title: "Review waiting", isSelected: false),
        ])
        #expect(initialMenu.placementActionTitle == "Move to Slack Dori")
        #expect(initialMenu.targetPlacement == .slackDori)

        // Move t-main-working to custom status "review": direct owner action (no draft), leaves In progress, enters Review queue.
        initialMenu.applyStatus("review", in: model)
        settleLayout(hosted.view)
        #expect(model.blocks.pending.isEmpty)
        #expect(outlineView(in: hosted.view)?.numberOfRows == 0)

        // Click the "Review queue" view button (index 5) and confirm both t-main-working and t-main-custom appear.
        let viewButtons = sidebarViewButtons(in: hosted.view)
        #expect(viewButtons.count == 6)
        viewButtons[5].performClick(nil)
        settleLayout(hosted.view)
        #expect(try renderedOutlineStructure(in: hosted.view, model: model).threadIds == ["t-main-working", "t-main-custom"])

        // Clear back to Automatic, verify it returns to In progress, then move back to custom:review to test deleted status fallback.
        let reviewMenu = ThreadContextMenuModel(
            thread: try #require(model.threads.first { $0.id == "t-main-working" }),
            statuses: model.customStatuses,
            profileId: profile.id
        )
        #expect(reviewMenu.statusOptions == [
            .init(statusId: nil, title: "Automatic", isSelected: false),
            .init(statusId: "review", title: "Review waiting", isSelected: true),
        ])
        reviewMenu.applyStatus(nil, in: model)
        viewButtons[2].performClick(nil)
        settleLayout(hosted.view)
        #expect(try renderedOutlineStructure(in: hosted.view, model: model).threadIds == ["t-main-working"])

        // Re-apply custom status "review", then delete the custom status from settings: both threads fall back to builtin .working.
        initialMenu.applyStatus("review", in: model)
        settleLayout(hosted.view)
        #expect(outlineView(in: hosted.view)?.numberOfRows == 0)

        #expect(model.updateBlocks { blocks in
            blocks.statuses.removeAll { $0.id == "review" }
        })
        settleLayout(hosted.view)
        #expect(try renderedOutlineStructure(in: hosted.view, model: model).threadIds == ["t-main-working", "t-main-custom"])

        // Test placement context action: Move to Slack Dori, then Move to main list.
        initialMenu.applyPlacementMove(in: model)
        settleLayout(hosted.view)
        #expect(model.placement(for: "t-main-working") == .slackDori)
        #expect(try renderedOutlineStructure(in: hosted.view, model: model).threadIds == ["t-main-custom"])

        let movedThread = try #require(model.threads.first { $0.id == "t-main-working" })
        let slackDoriMenu = ThreadContextMenuModel(thread: movedThread, statuses: model.customStatuses, profileId: profile.id)
        #expect(slackDoriMenu.placementActionTitle == "Move to main list")
        #expect(slackDoriMenu.targetPlacement == .main)
        slackDoriMenu.applyPlacementMove(in: model)
        settleLayout(hosted.view)
        #expect(model.placement(for: "t-main-working") == .main)
        #expect(try renderedOutlineStructure(in: hosted.view, model: model).threadIds == ["t-main-working", "t-main-custom"])
    }

    @Test func viewRenameDeleteGroupByAndAddPersistToSettingsJsonOnLatestDiskStateAndSurviveReload() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.paths.root) }
        let model = fixture.model
        let settingsStore = SettingsStore(paths: fixture.paths, locations: ProfileLocations())
        let profile = try #require(model.selectedProfile)

        // Initially blocks.views is nil on disk (defaults are computed).
        #expect(try settingsStore.load().profiles.first?.blocks?.views == nil)

        let harness = HostedSidebarViewsHarness()
        let hostedSidebar = render(
            HostedSidebarWithViewsHarness(profile: profile, harness: harness)
                .environment(model),
            width: 320,
            height: 860
        )
        defer { close(hostedSidebar) }

        // 1. Delete a default view ("Waiting", id: "waiting") -> first edit persists the full remaining list (4 views),
        //    and deleting a default keeps it deleted across store and AppModel reloads.
        #expect(harness.viewsState.deleteView(id: "waiting", profileId: profile.id, in: model))
        settleLayout(hostedSidebar.view)

        let persistedAfterDelete = try #require(try settingsStore.load().profiles.first?.blocks?.views)
        #expect(persistedAfterDelete.map(\.id) == ["main", "slackDori", "working", "done"])
        #expect(sidebarViewButtons(in: hostedSidebar.view).count == 4)

        let reloadedAfterDelete = AppModel(paths: fixture.paths, runsPeriodicSync: false)
        #expect(reloadedAfterDelete.effectiveViews.map(\.id) == ["main", "slackDori", "working", "done"])

        // 2. Rename "My conversations" via RenameViewSheet -> blank rejected inline, valid name persists to disk.
        let mainView = try #require(model.effectiveViews.first { $0.id == "main" })
        harness.viewsState.beginRenaming(mainView, profileId: profile.id)
        do {
            let hostedRename = render(HostedRenameViewEditor(harness: harness, model: model), width: 380, height: 200)
            defer { close(hostedRename) }

            let nameField = try #require(textFields(in: hostedRename.view).first { $0.isEditable })
            #expect(nameField.stringValue == "My conversations")

            harness.viewsState.renameDraft?.name = "   "
            #expect(harness.viewsState.commitRename(in: model) == false)
            settleLayout(hostedRename.view)
            #expect(harness.viewsState.renameDraft?.errorMessage == "Enter a view name.")
            #expect(textFields(in: hostedRename.view).map(\.stringValue).contains("Enter a view name."))

            harness.viewsState.renameDraft?.name = "Direct threads"
            #expect(harness.viewsState.commitRename(in: model) == true)
            settleLayout(hostedRename.view)
            #expect(harness.viewsState.renameDraft == nil)
        }
        #expect(try settingsStore.load().profiles.first?.blocks?.views?.first?.name == "Direct threads")

        // 3. Group by label submenu exposes "None" plus dynamic prefixes from threads ("channel:", "repo:", "source:").
        let renamedMain = try #require(model.effectiveViews.first { $0.id == "main" })
        let viewMenu = ViewContextMenuModel(view: renamedMain, availablePrefixes: model.availableLabelPrefixes)
        #expect(viewMenu.groupOptions == [
            .init(prefix: nil, title: "None", isSelected: true),
            .init(prefix: "channel:", title: "channel:", isSelected: false),
            .init(prefix: "repo:", title: "repo:", isSelected: false),
            .init(prefix: "source:", title: "source:", isSelected: false),
        ])
        #expect(harness.viewsState.setGroupBy(id: "main", prefix: "repo:", profileId: profile.id, in: model))
        settleLayout(hostedSidebar.view)
        #expect(try settingsStore.load().profiles.first?.blocks?.views?.first?.groupByLabelPrefix == "repo:")
        #expect(try renderedOutlineStructure(in: hostedSidebar.view, model: model).groupRows == [0, 3, 5])

        let groupedMenu = ViewContextMenuModel(
            view: try #require(model.effectiveViews.first { $0.id == "main" }),
            availablePrefixes: model.availableLabelPrefixes
        )
        #expect(groupedMenu.groupOptions.first { $0.prefix == "repo:" }?.isSelected == true)
        #expect(harness.viewsState.setGroupBy(id: "main", prefix: nil, profileId: profile.id, in: model))
        settleLayout(hostedSidebar.view)
        #expect(try settingsStore.load().profiles.first?.blocks?.views?.first?.groupByLabelPrefix == nil)

        // 4. Concurrent external settings write (e.g. CLI adding a rule) before clicking "Add View" and submitting:
        //    Add View writes through SettingsStore.update on the latest disk state without clobbering the rule.
        let concurrentRule = DockRule(
            id: "cli-rule",
            name: "CLI PR rule",
            when: .prOpened,
            conditions: .init(origins: ["sleepycroc/dori-dock"]),
            action: .workNow,
            placement: .newConversation
        )
        try settingsStore.update(id: profile.id) { latest in
            var next = latest
            var blocks = next.blocks ?? DockBlocks()
            blocks.rules.append(concurrentRule)
            next.blocks = blocks
            return next
        }

        let addViewTrigger = try #require(sidebarAddViewButton(in: hostedSidebar.view))
        addViewTrigger.performClick(nil)
        #expect(harness.viewsState.addDraft != nil)

        var createdView: DockView?
        do {
            let hostedAdd = render(
                HostedAddViewEditor(harness: harness, model: model) { createdView = $0 },
                width: 440,
                height: 560
            )
            defer { close(hostedAdd) }

            // Verify the hosted AddViewSheet renders editable Name, Labels, and Last N days fields plus filter toggles.
            let editableFields = textFields(in: hostedAdd.view).filter(\.isEditable)
            #expect(editableFields.count == 3)

            // Invalid days validation check renders inline error in the hosted sheet.
            harness.viewsState.addDraft?.name = "Alpha GitHub Reviews"
            harness.viewsState.addDraft?.lastDaysText = "0"
            #expect(harness.viewsState.commitAdd(in: model) == nil)
            settleLayout(hostedAdd.view)
            #expect(harness.viewsState.addDraft?.errorMessage == "Enter a positive number of days, or leave it blank.")
            #expect(textFields(in: hostedAdd.view).map(\.stringValue)
                .contains("Enter a positive number of days, or leave it blank."))

            // Set placement (.main), status (custom:review), source (.github), label (repo:alpha), last N days (7).
            harness.viewsState.addDraft?.placements = [.main]
            harness.viewsState.addDraft?.statuses = ["custom:review"]
            harness.viewsState.addDraft?.sources = [.github]
            harness.viewsState.addDraft?.labelsText = "repo:alpha"
            harness.viewsState.addDraft?.lastDaysText = "7"
            createdView = harness.viewsState.commitAdd(in: model)
            settleLayout(hostedAdd.view)
            #expect(harness.viewsState.addDraft == nil)
        }

        let added = try #require(createdView)
        #expect(added.name == "Alpha GitHub Reviews")
        #expect(added.filter == DockView.Filter(
            placements: [.main],
            statuses: ["custom:review"],
            sources: [.github],
            labels: ["repo:alpha"],
            lastDays: 7
        ))

        settleLayout(hostedSidebar.view)
        let updatedViewButtons = sidebarViewButtons(in: hostedSidebar.view)
        #expect(updatedViewButtons.count == 5)
        // Select the newly added view in the hosted sidebar and confirm it shows only t-main-custom.
        updatedViewButtons[4].performClick(nil)
        settleLayout(hostedSidebar.view)
        #expect(try renderedOutlineStructure(in: hostedSidebar.view, model: model).threadIds == ["t-main-custom"])

        // Reload from disk in a fresh SettingsStore and fresh AppModel: rename, delete, add, AND concurrent CLI rule all survived.
        let diskProfile = try #require(try settingsStore.load().profiles.first)
        #expect(diskProfile.blocks?.rules == [concurrentRule])
        #expect(diskProfile.blocks?.views?.map(\.name) == [
            "Direct threads", "Slack Dori", "In progress", "Done", "Alpha GitHub Reviews",
        ])

        let reloadedModel = AppModel(paths: fixture.paths, runsPeriodicSync: false)
        #expect(reloadedModel.effectiveViews.map(\.name) == [
            "Direct threads", "Slack Dori", "In progress", "Done", "Alpha GitHub Reviews",
        ])
        #expect(reloadedModel.blocks.rules == [concurrentRule])
    }

    private func makeTwoProfileFixture() throws -> (paths: DockPaths, model: AppModel, stores: [String: ThreadStore]) {
        let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var blocks = DockBlocks()
        blocks.statuses = [CustomStatus(id: "review", name: "Review waiting")]
        let profiles = [("work", "Work"), ("personal", "Personal")].map { id, name in
            DoriProfile(
                id: id,
                name: name,
                workingDirectory: paths.root.path,
                configPath: paths.root.appendingPathComponent("config-\(id).json").path,
                stateDirOverride: paths.root.appendingPathComponent("state-\(id)").path,
                slack: SlackSettings(appName: "Godori", ownerName: "Geonhee"),
                blocks: blocks
            )
        }
        try SettingsStore(paths: paths, locations: ProfileLocations())
            .save(DockSettings(profiles: profiles, selectedProfileId: "work"))
        var stores: [String: ThreadStore] = [:]
        let now = Date()
        for profile in profiles {
            let store = try ThreadStore(profileId: profile.id, paths: paths)
            // Both stores hold the same bare thread ID, like the shared default view IDs.
            try store.createThread(
                DockThread(id: "shared", title: "\(profile.name) thread", status: .working,
                           createdAt: now, updatedAt: now, placement: .main, source: .dock)
            )
            stores[profile.id] = store
        }
        return (paths, AppModel(paths: paths, runsPeriodicSync: false), stores)
    }

    @Test func pendingViewEditsAndThreadMenusNeverWriteIntoAProfileSelectedLater() throws {
        let fixture = try makeTwoProfileFixture()
        defer { try? FileManager.default.removeItem(at: fixture.paths.root) }
        let model = fixture.model
        let settingsStore = SettingsStore(paths: fixture.paths, locations: ProfileLocations())
        func savedViewNames(_ id: String) throws -> [String] {
            let profile = try #require(try settingsStore.load().profiles.first { $0.id == id })
            return (profile.blocks ?? DockBlocks()).effectiveViews.map(\.name)
        }
        let defaultNames = DockBlocks.defaultViews.map(\.name)
        let mainView = try #require(model.effectiveViews.first { $0.id == "main" })

        let harness = HostedSidebarViewsHarness()
        let hosted = render(HostedSelectedProfileSidebar(harness: harness).environment(model), height: 860)
        defer { close(hosted) }

        // A rename draft opened in work is dismissed when personal becomes active.
        harness.viewsState.beginRenaming(mainView, profileId: "work")
        harness.viewsState.renameDraft?.name = "Work renamed"
        model.select("personal")
        settleLayout(hosted.view)
        #expect(harness.viewsState.renameDraft == nil)
        #expect(harness.viewsState.commitRename(in: model) == false)

        // An Add View draft opened from the work sidebar button is dismissed the same way.
        model.select("work")
        settleLayout(hosted.view)
        try #require(sidebarAddViewButton(in: hosted.view)).performClick(nil)
        harness.viewsState.addDraft?.name = "Work added"
        model.select("personal")
        settleLayout(hosted.view)
        #expect(harness.viewsState.addDraft == nil)
        #expect(harness.viewsState.commitAdd(in: model) == nil)
        #expect(try savedViewNames("work") == defaultNames)
        #expect(try savedViewNames("personal") == defaultNames)

        // Drafts that outlive the switch keep writing to the profile they were opened for.
        model.select("work")
        var detached = SidebarViewsEditorState()
        detached.beginRenaming(mainView, profileId: "work")
        detached.beginAdding(profileId: "work")
        model.select("personal")
        detached.renameDraft?.name = "Work renamed"
        detached.addDraft?.name = "Work added"
        let renamed = detached.commitRename(in: model)
        let added = detached.commitAdd(in: model)
        #expect(renamed)
        #expect(added != nil)
        #expect(try savedViewNames("work") == ["Work renamed"] + defaultNames.dropFirst() + ["Work added"])
        #expect(try savedViewNames("personal") == defaultNames)

        // A thread menu built in work moves the work thread, never personal's thread with the same ID.
        model.select("work")
        let workThread = try #require(model.threads.first { $0.id == "shared" })
        let menu = ThreadContextMenuModel(thread: workThread, statuses: model.customStatuses, profileId: "work")
        model.select("personal")
        menu.applyPlacementMove(in: model)
        menu.applyStatus("review", in: model)
        let work = try #require(try fixture.stores["work"]?.thread(id: "shared"))
        let personal = try #require(try fixture.stores["personal"]?.thread(id: "shared"))
        #expect(work.placement == .slackDori)
        #expect(work.customStatus == "review")
        #expect(personal.placement == .main)
        #expect(personal.customStatus == nil)
        #expect(model.selectedProfile?.id == "personal")
        #expect(model.placement(for: "shared") == .main)
    }

    @Test func threadMovesAreCheckedAgainstTheLatestSavedProfile() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.paths.root) }
        let model = fixture.model
        let settingsStore = SettingsStore(paths: fixture.paths, locations: ProfileLocations())
        let thread = try #require(model.threads.first { $0.id == "t-main-working" })
        let menu = ThreadContextMenuModel(thread: thread, statuses: model.customStatuses, profileId: "work")
        #expect(menu.statusOptions.map(\.statusId) == [nil, "review"])

        // Another writer deletes the status before this model reloads; the stale menu must not assign it.
        try settingsStore.update(id: "work") { latest in
            var next = latest
            next.blocks?.statuses = []
            return next
        }
        menu.applyStatus("review", in: model)
        #expect(try fixture.store.thread(id: "t-main-working")?.customStatus == nil)
        #expect(model.lastError == "This status was removed.")

        // A placement move for a Dori removed on disk is refused with an error instead of writing its store.
        model.lastError = nil
        try settingsStore.remove("work")
        menu.applyPlacementMove(in: model)
        #expect(try fixture.store.thread(id: "t-main-working")?.placement == .main)
        #expect(model.lastError != nil)
    }

    @Test func addViewWhoseSelectedStatusWasDeletedNeverSavesAnUnrestrictedFilter() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.paths.root) }
        let model = fixture.model
        let settingsStore = SettingsStore(paths: fixture.paths, locations: ProfileLocations())
        let profile = try #require(model.selectedProfile)
        let harness = HostedSidebarViewsHarness()
        let hosted = render(HostedSidebarWithViewsHarness(profile: profile, harness: harness).environment(model), height: 860)
        defer { close(hosted) }

        try #require(sidebarAddViewButton(in: hosted.view)).performClick(nil)
        harness.viewsState.addDraft?.name = "Review only"
        harness.viewsState.addDraft?.statuses = ["custom:review"]
        try settingsStore.update(id: profile.id) { latest in
            var next = latest
            next.blocks?.statuses = []
            return next
        }
        model.reloadSettings()

        #expect(harness.viewsState.commitAdd(in: model) == nil)
        #expect(harness.viewsState.addDraft?.errorMessage
            == "The selected status was removed. Choose another status or clear the status filter.")
        #expect(try settingsStore.load().profiles.first?.blocks?.views == nil)

        // A selection that still has a valid status keeps only that restriction.
        harness.viewsState.addDraft?.statuses = ["custom:review", "waiting"]
        let created = harness.viewsState.commitAdd(in: model)
        #expect(created?.filter.statuses == ["waiting"])
    }
}
