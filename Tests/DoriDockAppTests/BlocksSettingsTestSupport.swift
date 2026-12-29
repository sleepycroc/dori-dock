import AppKit
import DoriDockCore
@testable import DoriDockApp
import Foundation
import SwiftUI
import Testing

@MainActor
final class HostedBlocksHarness: ObservableObject {
    @Published var form: ProfileForm
    @Published var baselineOwnerMention: SlackOwnerMention
    @Published var rulesState = RulesEditorState()
    @Published var viewsState = ViewsEditorState()
    @Published var statusesState = StatusesEditorState()
    @Published var savedProfile: DoriProfile?
    let store: BlocksProfileStore?

    init(profile: DoriProfile, store: BlocksProfileStore?) {
        self.form = ProfileForm(profile)
        self.baselineOwnerMention = profile.slack?.ownerMention ?? SlackOwnerMention()
        self.savedProfile = store == nil ? nil : profile
        self.store = store
    }

    var wrappedStore: BlocksProfileStore? {
        store.map { inner in
            BlocksProfileStore(profileId: inner.profileId) { [weak self] id, transform in
                let saved = try inner.updateProfile(id, transform)
                self?.savedProfile = saved
                return saved
            }
        }
    }

    func reload(from settingsStore: SettingsStore) throws {
        if let latest = try settingsStore.load().profiles.first(where: { $0.id == form.id }) {
            savedProfile = latest
            form.adoptSavedBlocksProfile(latest, baselineOwnerMention: &baselineOwnerMention)
        }
    }
}

@MainActor
final class BlocksSettingsFixture {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("dori-dock-blocks-ui-\(UUID().uuidString)", isDirectory: true)
    let paths: DockPaths
    let store: SettingsStore
    let cli: DockCLI

    init() throws {
        paths = DockPaths(root: root)
        store = SettingsStore(paths: paths, locations: ProfileLocations(homeDirectory: root.path))
        var slack = SlackSettings(appName: "Godori", ownerName: "Geonhee")
        slack.ownerMention.ownerUserId = "UOWNER"
        slack.ownerMention.ownerUserName = "Geonhee"
        let work = DoriProfile(
            id: "work",
            name: "Work",
            workingDirectory: root.path,
            configPath: root.appendingPathComponent("work-config.json").path,
            stateDirOverride: root.appendingPathComponent("work-state").path,
            slack: slack
        )
        let other = DoriProfile(
            id: "other",
            name: "Other",
            workingDirectory: root.path,
            configPath: root.appendingPathComponent("other-config.json").path,
            stateDirOverride: root.appendingPathComponent("other-state").path
        )
        cli = DockCLI(paths: paths)
        try store.save(DockSettings(profiles: [work, other], selectedProfileId: "work"))
    }

    var blocksStore: BlocksProfileStore {
        BlocksProfileStore(profileId: "work", settingsStore: store)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    func work() throws -> DoriProfile {
        try #require(store.load().profiles.first { $0.id == "work" })
    }

    func newThread() throws -> String {
        try ThreadService(profile: try work(), paths: paths, now: { .distantPast })
            .send(text: "Start thread", source: .text, threadId: nil)
    }

    func approve(_ thread: String) throws {
        _ = try ThreadService(profile: try work(), paths: paths, now: { .distantFuture })
            .send(text: "ok", source: .text, threadId: thread)
    }

    func runBlock(_ args: [String], thread: String? = nil) throws -> String {
        let full = args + ["--dori", "work"] + (thread.map { ["--thread", $0] } ?? [])
        let result = cli.run(full)
        #expect(result.exitCode == 0, Comment(rawValue: result.stderr))
        return result.stdout
    }
}

@MainActor
enum OffscreenSettingsHost {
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

    static func render<V: View>(_ rootView: V, width: CGFloat = 640, height: CGFloat = 900) -> Hosted<V> {
        _ = keepAliveWindow
        let frame = CGRect(x: -30_000, y: -30_000, width: width, height: height)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        let host = NSHostingView(rootView: rootView)
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: frame.size)
        window.contentView = host
        window.setContentSize(frame.size)
        settleLayout(host, window: window)
        return Hosted(window: window, view: host)
    }

    static func close<V>(_ hosted: Hosted<V>) {
        hosted.window.contentView = nil
        RunLoop.main.run(mode: .default, before: Date())
    }

    static func settleLayout(_ view: NSView, window: NSWindow, passes: Int = 8) {
        for _ in 0..<passes {
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(mode: .default, before: Date())
            view.layoutSubtreeIfNeeded()
            for tableView in descendants(of: view).compactMap({ $0 as? NSTableView }) where tableView.numberOfRows > 0 {
                tableView.scrollRowToVisible(0)
            }
        }
    }

    static func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    static func renderedStrings(in view: NSView) -> Set<String> {
        var values = Set<String>()
        for subview in descendants(of: view) where !subview.isHiddenOrHasHiddenAncestor {
            if let field = subview as? NSTextField, !field.stringValue.isEmpty {
                values.insert(field.stringValue)
            }
            if let textView = subview as? NSTextView, !textView.string.isEmpty {
                values.insert(textView.string)
            }
            if let button = subview as? NSButton, !button.title.isEmpty {
                values.insert(button.title)
            }
            let a11yLabel = subview.accessibilityLabel() ?? ""
            if !a11yLabel.isEmpty {
                values.insert(a11yLabel)
            }
        }
        return values
    }

    static func switches(in view: NSView) -> [NSSwitch] {
        descendants(of: view).compactMap { candidate in
            guard let control = candidate as? NSSwitch, !control.isHiddenOrHasHiddenAncestor else { return nil }
            return control
        }
    }

    /// SwiftUI draws checkbox labels itself, so tests address checkboxes by order instead of title.
    static func checkboxes(in view: NSView) -> [NSButton] {
        descendants(of: view).compactMap { candidate in
            guard let button = candidate as? NSButton, !(button is NSPopUpButton),
                  !button.isHiddenOrHasHiddenAncestor,
                  button.superview.map({ String(describing: type(of: $0)).contains("Checkbox") }) == true
            else { return nil }
            return button
        }
    }

    /// Push and link buttons in layout order; SwiftUI exposes no titles offscreen, so tests index them.
    static func actionButtons(in view: NSView) -> [NSButton] {
        let boxes = Set(checkboxes(in: view).map(ObjectIdentifier.init))
        return descendants(of: view).compactMap { candidate in
            guard let button = candidate as? NSButton, !(button is NSPopUpButton),
                  !button.isHiddenOrHasHiddenAncestor, !boxes.contains(ObjectIdentifier(button)) else { return nil }
            return button
        }
    }

    static func popupButtons(in view: NSView) -> [NSPopUpButton] {
        descendants(of: view).compactMap { candidate in
            guard let popup = candidate as? NSPopUpButton, !popup.isHiddenOrHasHiddenAncestor else { return nil }
            return popup
        }
    }
}
