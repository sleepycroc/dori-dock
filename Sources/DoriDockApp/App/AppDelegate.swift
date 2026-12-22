import AppKit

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
    }
}
