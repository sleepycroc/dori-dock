import SwiftUI

@main
struct DoriDockApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MainWindowScene(model: appDelegate.model) {
            MainWindowView()
                .environment(appDelegate.model)
        }
        Settings {
            SettingsView()
                .environment(appDelegate.model)
        }
    }
}
