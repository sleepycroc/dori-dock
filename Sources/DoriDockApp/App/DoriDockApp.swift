import SwiftUI

@main
struct DoriDockApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MainWindowScene(model: appDelegate.model) {
            MainWindowView()
                .environment(appDelegate.model)
                .environment(appDelegate.speaker)
        }
        Settings {
            SettingsView()
                .environment(appDelegate.model)
        }
    }
}
