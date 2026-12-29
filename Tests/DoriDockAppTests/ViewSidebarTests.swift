import AppKit
@testable import DoriDockApp
@testable import DoriDockCore
import SwiftUI
import Testing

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
        }
    }

    func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    func renderedStrings(in view: NSView) -> [String] {
        var values: [String] = []
        for subview in descendants(of: view) where !subview.isHiddenOrHasHiddenAncestor {
            if let field = subview as? NSTextField, !field.stringValue.isEmpty {
                values.append(field.stringValue)
            }
            if let button = subview as? NSButton, !button.title.isEmpty {
                values.append(button.title)
            }
        }
        return values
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

        model.setThreadCustomStatus("review", threadId: "main-plain")
        #expect(model.customStatus(for: "main-plain") == "review")
        #expect(try store.thread(id: "main-plain")?.customStatus == "review")

        model.setThreadPlacement(.slackDori, threadId: "main-plain")
        #expect(model.placement(for: "main-plain") == .slackDori)
        #expect(try store.thread(id: "main-plain")?.placement == .slackDori)

        model.setThreadCustomStatus(nil, threadId: "main-plain")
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
    }
}
