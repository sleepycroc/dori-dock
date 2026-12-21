/// The global hotkey. Built in the speech and hotkey issue.
@MainActor
final class HotkeyCenter {
    func register(_ action: @escaping @MainActor () -> Void) {}
}
