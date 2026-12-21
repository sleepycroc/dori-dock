import SwiftUI

@main
struct DoriDockApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("dori-dock", id: MainWindowView.windowId) {
            MainWindowView()
                .environment(appDelegate.model)
        }
        Settings {
            SettingsView()
                .environment(appDelegate.model)
        }
    }
}
