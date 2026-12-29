import AppKit
import DoriDockCore
@testable import DoriDockApp
import Foundation
import SwiftUI
import Testing

@MainActor
private final class HostedDefaultModeHarness: ObservableObject {
    @Published var form: ProfileForm
    @Published var state: SlackDefaultModeEditorState
    let store: SlackModesStore?

    init(form: ProfileForm, store: SlackModesStore? = nil) {
        self.form = form
        self.state = SlackDefaultModeEditorState(slack: form.slack)
        self.store = store
    }
}

private struct HostedDefaultModeView: View {
    @ObservedObject var harness: HostedDefaultModeHarness

    var body: some View {
        Form {
            Section("Default mode") {
                SlackDefaultModeBlock(form: $harness.form, state: $harness.state, store: harness.store)
            }
        }
        .formStyle(.grouped)
    }
}

private func makeScratchStore() -> (root: URL, paths: DockPaths, store: SettingsStore) {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("dori-dock-default-mode-\(UUID().uuidString)", isDirectory: true)
    let paths = DockPaths(root: root)
    return (root, paths, SettingsStore(paths: paths, locations: ProfileLocations(homeDirectory: root.path)))
}

private func makeSavedWorkProfile(root: URL) -> DoriProfile {
    DoriProfile(
        id: "work", name: "Work", workingDirectory: root.path,
        configPath: root.appendingPathComponent("work-config.json").path,
        stateDirOverride: root.appendingPathComponent("work-state").path,
        slack: SlackSettings(appName: "Godori", ownerName: "Geonhee")
    )
}

@MainActor
@Suite(.serialized)
struct SlackDefaultModeUITests {
    private static let keepAliveWindow: NSWindow = {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: CGRect(x: -30_000, y: -30_000, width: 1, height: 1),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.animationBehavior = .none
        window.orderFrontRegardless()
        return window
    }()

    private struct Hosted<V: View> {
        let window: NSWindow
        let view: NSHostingView<V>
    }

    private func render<V: View>(_ rootView: V, width: CGFloat = 680, height: CGFloat = 2400) -> Hosted<V> {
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

    private func close<V>(_ hosted: Hosted<V>) {
        hosted.window.contentView = nil
        RunLoop.main.run(mode: .default, before: Date())
    }

    private func settleLayout(_ view: NSView, passes: Int = 8) {
        for _ in 0..<passes {
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(mode: .default, before: Date())
            view.layoutSubtreeIfNeeded()
        }
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func renderedStrings(in view: NSView) -> Set<String> {
        var values = Set<String>()
        for subview in descendants(of: view) where !subview.isHiddenOrHasHiddenAncestor {
            if let field = subview as? NSTextField, !field.stringValue.isEmpty { values.insert(field.stringValue) }
            if let textView = subview as? NSTextView, !textView.string.isEmpty { values.insert(textView.string) }
            if let button = subview as? NSButton, !button.title.isEmpty { values.insert(button.title) }
        }
        return values
    }

    private func renderedStringCounts(in view: NSView) -> [String: Int] {
        var counts: [String: Int] = [:]
        for subview in descendants(of: view) where !subview.isHiddenOrHasHiddenAncestor {
            if let field = subview as? NSTextField, !field.stringValue.isEmpty {
                counts[field.stringValue, default: 0] += 1
            }
            if let textView = subview as? NSTextView, !textView.string.isEmpty {
                counts[textView.string, default: 0] += 1
            }
            if let button = subview as? NSButton, !button.title.isEmpty {
                counts[button.title, default: 0] += 1
            }
        }
        return counts
    }

    private func toggleSwitches(in view: NSView) -> [NSSwitch] {
        descendants(of: view).compactMap { candidate in
            guard let sw = candidate as? NSSwitch, !candidate.isHiddenOrHasHiddenAncestor else { return nil }
            return sw
        }
    }

    @Test func freshProfileDefaultsShowEveryCapabilityAndOwnerLinkState() throws {
        var form = ProfileForm()
        form.id = "fresh"
        form.name = "Fresh"
        form.attachSlack()

        let slack = try #require(form.slack)
        #expect(slack.capabilities.ownerCommands.directMessage == true)
        #expect(slack.capabilities.ownerCommands.appMention == true)
        #expect(slack.capabilities.ownerCommands.untaggedChannel == false)
        #expect(slack.capabilities.postFirst == true)
        #expect(slack.capabilities.editOwnMessages == true)
        #expect(slack.capabilities.receipt == true)
        #expect(slack.capabilities.settingsFromSlack == true)
        #expect(slack.capabilities.requests.defaultAction == .todo)
        #expect(slack.capabilities.requests.people.isEmpty)
        #expect(slack.capabilities.requests.channels.isEmpty)
        #expect(slack.capabilities.requests.workTypes.isEmpty)
        #expect(slack.whoCanAsk == .everyone)
        #expect(slack.readScope == .invitedChannelsAndDirectMessages)
        #expect(slack.sendAsOwner == false)
        #expect(slack.sharing == SlackSharing())

        let harness = HostedDefaultModeHarness(form: form)
        let hosted = render(HostedDefaultModeView(harness: harness))
        defer { close(hosted) }

        let strings = renderedStrings(in: hosted.view)
        #expect(strings.contains("Owner commands"))
        #expect(strings.contains("Needs your linked Slack account (Not linked)"))
        #expect(strings.contains("Includes replies to teammates; commands sent while the Mac was off follow the catch-up setting."))
        #expect(strings.contains("What others can see"))
        #expect(strings.contains("Secrets are never shared."))

        let allButtonTitles = descendants(of: hosted.view).compactMap { ($0 as? NSButton)?.title }.filter { !$0.isEmpty }
        #expect(allButtonTitles.contains("To-do until my OK"))
        #expect(allButtonTitles.contains("Everyone (members, guests, Slack Connect, other bots)"))
        #expect(allButtonTitles.contains("Channels it was invited to and its DMs"))
        #expect(allButtonTitles.contains("Code changes"))

        #expect(SlackRequestPolicy.Action.allCases.map(SlackDefaultModeEditorState.actionLabel) == [
            "Do now", "To-do until my OK", "Decline",
        ])
        #expect(SlackWorkType.allCases.map(SlackDefaultModeEditorState.workTypeLabel) == [
            "Code changes", "Merge or deploy", "Start a lane", "Post a message", "Change settings", "Other",
        ])

        let switches = toggleSwitches(in: hosted.view)
        #expect(switches.count == 14)
        #expect(switches.filter { $0.state == .on }.count == 10)
        #expect(switches.filter { $0.state == .off }.count == 4)

        harness.form.slack?.ownerMention.ownerUserId = "UOWNER"
        harness.form.slack?.ownerMention.ownerUserName = "Geonhee"
        settleLayout(hosted.view)
        #expect(renderedStrings(in: hosted.view).contains("Needs your linked Slack account (Linked: Geonhee, UOWNER)"))
    }

    @Test func defaultLabelsStayVisibleAndChangedMarksAppearWhenSavedProfileDiffersFromCoreDefaults() throws {
        let (root, _, store) = makeScratchStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let initial = makeSavedWorkProfile(root: root)
        try store.add(initial)

        let coreDefaults = SlackSettings(appName: "", ownerName: "")
        let freshForm = ProfileForm(initial)
        let freshHarness = HostedDefaultModeHarness(form: freshForm)
        let freshHosted = render(HostedDefaultModeView(harness: freshHarness), height: 2600)
        defer { close(freshHosted) }

        let freshStrings = renderedStrings(in: freshHosted.view)
        let freshCounts = renderedStringCounts(in: freshHosted.view)
        #expect(freshCounts["Default: On"] == 10)
        #expect(freshCounts["Default: Off"] == 4)
        #expect(freshCounts["Default: \(SlackDefaultModeEditorState.actionLabel(coreDefaults.capabilities.requests.defaultAction))"] == 1)
        #expect(freshCounts["Default: Everyone (members, guests, Slack Connect, other bots)"] == 1)
        #expect(freshCounts["Default: Channels it was invited to and its DMs"] == 1)
        #expect(freshCounts["Default: No overrides"] == 3)
        #expect(!freshStrings.contains { $0.contains("Changed from default") })

        let writeStore = SlackModesStore(profileId: "work", settingsStore: store)
        var editForm = ProfileForm(initial)
        var editState = SlackDefaultModeEditorState(slack: editForm.slack)
        #expect(editState.setCapability(\.receipt, to: false, in: &editForm, store: writeStore))
        #expect(editState.setDefaultRequestAction(.now, in: &editForm, store: writeStore))

        let reloaded = try #require(store.load().profiles.first { $0.id == "work" })
        #expect(reloaded.slack?.capabilities.receipt == false)
        #expect(reloaded.slack?.capabilities.requests.defaultAction == .now)

        let savedHarness = HostedDefaultModeHarness(form: ProfileForm(reloaded), store: writeStore)
        let savedHosted = render(HostedDefaultModeView(harness: savedHarness), height: 2600)
        defer { close(savedHosted) }

        let savedCounts = renderedStringCounts(in: savedHosted.view)
        #expect(savedCounts["Default: On · Changed from default"] == 1)
        #expect(savedCounts["Default: To-do until my OK · Changed from default"] == 1)
        #expect(savedCounts["Default: On"] == 9)
        #expect(savedCounts["Default: Off"] == 4)
        #expect(savedCounts["Default: Everyone (members, guests, Slack Connect, other bots)"] == 1)
        #expect(savedCounts["Default: Channels it was invited to and its DMs"] == 1)
        #expect(savedCounts["Default: No overrides"] == 3)
        #expect(savedCounts.filter { $0.key.contains("Changed from default") }.values.reduce(0, +) == 2)

        let switches = toggleSwitches(in: savedHosted.view)
        #expect(switches.count == 14)
        #expect(switches.filter { $0.state == .on }.count == 9)
        #expect(switches.filter { $0.state == .off }.count == 5)
        // Ordered capability switches: [0] DM, [1] @app, [2] untagged, [3] postFirst, [4] editOwn, [5] receipt, [6] settingsFromSlack, [7] sendAsOwner, [8..13] sharing
        #expect(switches.map(\.state) == [
            .on, .on, .off,
            .on, .on, .off, .on,
            .off,
            .on, .on, .on, .on, .off, .off,
        ])

        let savedButtonTitles = descendants(of: savedHosted.view).compactMap { ($0 as? NSButton)?.title }.filter { !$0.isEmpty }
        #expect(savedButtonTitles.contains("Do now"))
    }

    @Test func savedProfileCapabilityWriteThroughAppliesOnlyTouchedFieldPreservingConcurrentDiskEdits() throws {
        let (root, _, store) = makeScratchStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let initial = makeSavedWorkProfile(root: root)
        try store.add(initial)

        var form = ProfileForm(initial)
        var state = SlackDefaultModeEditorState(slack: form.slack)
        let writeStore = SlackModesStore(profileId: "work", settingsStore: store)

        try store.update(id: "work") { profile in
            var updated = profile
            updated.slack?.capabilities.receipt = false
            updated.slack?.capabilities.requests.defaultAction = .decline
            updated.slack?.whoCanAsk = .membersAndGuests
            updated.slack?.readScope = .publicChannels
            updated.slack?.sendAsOwner = true
            updated.slack?.sharing.conversationText = true
            return updated
        }

        #expect(state.setCapability(\.ownerCommands.untaggedChannel, to: true, in: &form, store: writeStore))

        let saved = try #require(store.load().profiles.first?.slack)
        #expect(saved.capabilities.ownerCommands.untaggedChannel == true)
        #expect(saved.capabilities.receipt == false)
        #expect(saved.capabilities.requests.defaultAction == .decline)
        #expect(saved.whoCanAsk == .membersAndGuests)
        #expect(saved.readScope == .publicChannels)
        #expect(saved.sendAsOwner == true)
        #expect(saved.sharing.conversationText == true)
        #expect(form.slack?.capabilities == saved.capabilities)
        #expect(form.slack?.whoCanAsk == .membersAndGuests)
        #expect(form.slack?.readScope == .publicChannels)
        #expect(form.slack?.sendAsOwner == true)
        #expect(form.slack?.sharing.conversationText == true)
    }

    @Test func profileSaveKeepsInterleavedCLIBlocks() throws {
        let (root, paths, store) = makeScratchStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let initial = makeSavedWorkProfile(root: root)
        try store.add(initial)
        var form = ProfileForm(initial)
        var baseline = try #require(initial.slack?.ownerMention)
        form.name = "Renamed"

        let cli = DockCLI(paths: paths)
        let thread = cli.run(["send", "--dori", "work", "--text", "Rules"])
        try #require(thread.exitCode == 0)
        func run(_ args: [String]) throws {
            let result = cli.run(args + ["--dori", "work", "--thread", thread.stdout])
            try #require(result.exitCode == 0, "\(result.stderr)")
        }
        try run(["rule", "draft", "add", "--when", "slack.appMention", "--action", "notifyOnly"])
        let draft = try #require(store.load().profiles.first?.blocks?.pending.first)
        try run(["send", "--text", "ok"])
        try run(["rule", "confirm", "--draft", draft.id])
        try run(["view", "draft", "add", "--name", "Pending"])
        let latest = try store.update(id: initial.id) { saved in
            var updated = saved
            updated.blocks?.statuses = [.init(name: "Review")]
            updated.blocks?.views = []
            return updated
        }
        try #require(latest.blocks?.rules.count == 1 && latest.blocks?.pending.count == 1)
        try SlackProfileEditorState.saveProfile(form: &form, baselineOwnerMention: &baseline, editing: true, store: store)
        let saved = try #require(store.load().profiles.first)
        #expect(saved.name == "Renamed")
        #expect(saved.blocks == latest.blocks)
    }

    @Test func profileSaveAfterDiskSideCapabilityAndBehaviorChangesPreservesDiskValues() throws {
        let (root, _, store) = makeScratchStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let initial = makeSavedWorkProfile(root: root)
        try store.add(initial)

        var form = ProfileForm(initial)
        var baseline = initial.slack!.ownerMention
        form.name = "Work Renamed"
        form.slack?.appName = "Godori Updated"

        try store.update(id: "work") { profile in
            var updated = profile
            updated.slack?.capabilities.ownerCommands.directMessage = false
            updated.slack?.capabilities.postFirst = false
            updated.slack?.capabilities.editOwnMessages = false
            updated.slack?.capabilities.settingsFromSlack = false
            updated.slack?.capabilities.requests.defaultAction = .now
            updated.slack?.capabilities.requests.people = ["U01ALICE": .decline]
            updated.slack?.whoCanAsk = .members
            updated.slack?.readScope = .publicChannels
            updated.slack?.sendAsOwner = true
            updated.slack?.sharing.customerData = true
            return updated
        }

        try SlackProfileEditorState.saveProfile(form: &form, baselineOwnerMention: &baseline, editing: true, store: store)

        let persisted = try #require(store.load().profiles.first)
        #expect(persisted.name == "Work Renamed")
        #expect(persisted.slack?.appName == "Godori Updated")
        let slack = try #require(persisted.slack)
        #expect(slack.capabilities.ownerCommands.directMessage == false)
        #expect(slack.capabilities.postFirst == false)
        #expect(slack.capabilities.editOwnMessages == false)
        #expect(slack.capabilities.settingsFromSlack == false)
        #expect(slack.capabilities.requests.defaultAction == .now)
        #expect(slack.capabilities.requests.people == ["U01ALICE": .decline])
        #expect(slack.whoCanAsk == .members)
        #expect(slack.readScope == .publicChannels)
        #expect(slack.sendAsOwner == true)
        #expect(slack.sharing.customerData == true)
    }

    @Test func requestOverridesAddUpdateRemovePersistAndRejectInvalidIDsAndUseRawWorkTypeKeys() throws {
        let (root, _, store) = makeScratchStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let initial = makeSavedWorkProfile(root: root)
        try store.add(initial)

        var form = ProfileForm(initial)
        var state = SlackDefaultModeEditorState(slack: form.slack)
        let writeStore = SlackModesStore(profileId: "work", settingsStore: store)

        let beforeInvalid = try Data(contentsOf: DockPaths(root: root).settingsFile)
        for badPerson in ["", "u012abc", "C012ABC", "@alice"] {
            state.personInput = badPerson
            #expect(!state.addPersonOverride(in: &form, store: writeStore))
            #expect(!state.personError.isEmpty)
        }
        for badChannel in ["", "#dev", "c012abc", "U012ABC"] {
            state.channelInput = badChannel
            #expect(!state.addChannelOverride(in: &form, store: writeStore))
            #expect(!state.channelError.isEmpty)
        }
        #expect(try Data(contentsOf: DockPaths(root: root).settingsFile) == beforeInvalid)

        for (id, action) in [(" U01ALICE ", SlackRequestPolicy.Action.now), ("B02BOT", .decline)] {
            state.personInput = id
            state.personAction = action
            #expect(state.addPersonOverride(in: &form, store: writeStore))
            #expect(state.personInput.isEmpty && state.personError.isEmpty)
        }
        for (id, action) in [(" C01DEV ", SlackRequestPolicy.Action.now), ("G02PRIV", .todo), ("D03DM", .decline)] {
            state.channelInput = id
            state.channelAction = action
            #expect(state.addChannelOverride(in: &form, store: writeStore))
            #expect(state.channelInput.isEmpty && state.channelError.isEmpty)
        }
        let expectedActions: [SlackWorkType: SlackRequestPolicy.Action] = [
            .code: .todo, .mergeDeploy: .decline, .lane: .now, .message: .now, .settings: .decline, .other: .todo,
        ]
        for workType in SlackWorkType.allCases {
            state.selectedWorkType = workType
            state.workTypeAction = expectedActions[workType]!
            #expect(state.addWorkTypeOverride(in: &form, store: writeStore))
        }

        let afterAdds = try #require(store.load().profiles.first?.slack?.capabilities.requests)
        #expect(afterAdds.people == ["U01ALICE": .now, "B02BOT": .decline])
        #expect(afterAdds.channels == ["C01DEV": .now, "G02PRIV": .todo, "D03DM": .decline])
        #expect(afterAdds.workTypes == [
            "code": .todo, "merge-deploy": .decline, "lane": .now, "message": .now, "settings": .decline, "other": .todo,
        ])

        #expect(state.setPersonOverrideAction(id: "U01ALICE", action: .todo, in: &form, store: writeStore))
        #expect(state.removePersonOverride(id: "B02BOT", in: &form, store: writeStore))
        #expect(state.removeChannelOverride(id: "G02PRIV", in: &form, store: writeStore))
        #expect(state.removeWorkTypeOverride(key: "merge-deploy", in: &form, store: writeStore))

        let afterUpdates = try #require(store.load().profiles.first?.slack?.capabilities.requests)
        #expect(afterUpdates.people == ["U01ALICE": .todo])
        #expect(afterUpdates.channels == ["C01DEV": .now, "D03DM": .decline])
        #expect(afterUpdates.workTypes["merge-deploy"] == nil && afterUpdates.workTypes["code"] == .todo)
    }

    @Test func unsavedProfileEditsDefaultModeInFormAndPersistsOnSave() throws {
        let (root, _, store) = makeScratchStore()
        defer { try? FileManager.default.removeItem(at: root) }

        var form = ProfileForm()
        form.id = "unsaved"
        form.name = "Unsaved"
        form.workingDirectory = root.path
        form.configPath = root.appendingPathComponent("unsaved-config.json").path
        form.stateDirOverride = root.appendingPathComponent("unsaved-state").path
        form.attachSlack()

        var state = SlackDefaultModeEditorState(slack: form.slack)
        #expect(state.setCapability(\.ownerCommands.untaggedChannel, to: true, in: &form, store: nil))
        #expect(state.setCapability(\.postFirst, to: false, in: &form, store: nil))
        #expect(state.setDefaultRequestAction(.decline, in: &form, store: nil))
        #expect(state.setAudienceChoice(.selectedPeople, in: &form, store: nil))
        #expect(state.setSelectedMemberIDsText("U01ABC, W02DEF", in: &form, store: nil))
        #expect(state.setReadScope(.publicChannels, in: &form, store: nil))
        #expect(state.setSendAsOwner(true, in: &form, store: nil))
        #expect(state.setSharing(\.workInProgress, to: false, in: &form, store: nil))
        state.personInput = "U99TEST"
        state.personAction = .now
        #expect(state.addPersonOverride(in: &form, store: nil))
        state.selectedWorkType = .mergeDeploy
        state.workTypeAction = .decline
        #expect(state.addWorkTypeOverride(in: &form, store: nil))

        #expect(try store.load().profiles.isEmpty)

        var baseline = SlackOwnerMention()
        try SlackProfileEditorState.saveProfile(form: &form, baselineOwnerMention: &baseline, editing: false, store: store)

        let saved = try #require(store.load().profiles.first?.slack)
        #expect(saved.capabilities.ownerCommands.untaggedChannel == true)
        #expect(saved.capabilities.postFirst == false)
        #expect(saved.capabilities.requests.defaultAction == .decline)
        #expect(saved.capabilities.requests.people == ["U99TEST": .now])
        #expect(saved.capabilities.requests.workTypes == ["merge-deploy": .decline])
        #expect(saved.whoCanAsk == .selectedPeople(["U01ABC", "W02DEF"]))
        #expect(saved.readScope == .publicChannels)
        #expect(saved.sendAsOwner == true)
        #expect(saved.sharing.workInProgress == false)
    }
}
