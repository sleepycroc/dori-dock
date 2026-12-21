import AppKit

/// The floating panel. Built in the floating panel issue.
@MainActor
final class PanelController {
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
    }

    func show() {}

    func toggleListening() {}
}
