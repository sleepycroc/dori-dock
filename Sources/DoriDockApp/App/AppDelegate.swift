import AppKit
import DoriDockCore
import os

/// Owns the app-wide model and the pieces that live outside SwiftUI scenes: the floating panel and the hotkey.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    let speaker = ReplySpeaker()
    private lazy var panel = PanelController(model: model, speaker: speaker)
    private let hotkeys = HotkeyCenter()

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel.show()
        hotkeys.register { [weak self] in
            self?.panel.toggleListening()
        }
        Self.ensurePhone(PhoneAgent(paths: model.paths, bundle: Bundle.main.bundleURL))
    }

    /// Installs the phone daemon's job off the main thread, because launchctl can block.
    @discardableResult
    static func ensurePhone(
        _ agent: PhoneAgent,
        log: @escaping @Sendable (String) -> Void = { message in
            Logger(subsystem: DoriDock.bundleIdentifier, category: "phone").error("\(message, privacy: .public)")
        }
    ) -> Task<Void, Never> {
        Task.detached(priority: .utility) {
            do { try agent.installIfNeeded() }
            catch { log(String(describing: error)) }
        }
    }
}
