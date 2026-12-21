import Dispatch
import notify
import os

public enum StoreNotifier {
    public struct RegistrationError: Error {
        public let status: UInt32
    }

    public final class Token: Sendable {
        private let registration: OSAllocatedUnfairLock<Int32?>

        fileprivate init(_ id: Int32) {
            registration = OSAllocatedUnfairLock(initialState: id)
        }

        public func cancel() {
            registration.withLock { id in
                if let token = id {
                    notify_cancel(token)
                    id = nil
                }
            }
        }

        deinit { cancel() }
    }

    private static func name(_ profileId: String) -> String {
        "\(DoriDock.bundleIdentifier).changed.\(profileId)"
    }

    /// A failed refresh hint does not undo an already committed database write.
    @discardableResult
    public static func post(profileId: String) -> Bool {
        notify_post(name(profileId)) == NOTIFY_STATUS_OK
    }

    /// Retain the token while observing. Reload from the store because Darwin may coalesce posts.
    public static func observe(
        profileId: String, queue: DispatchQueue = .main, handler: @escaping @Sendable () -> Void
    ) throws -> Token {
        var id = NOTIFY_TOKEN_INVALID
        let status = notify_register_dispatch(name(profileId), &id, queue) { _ in handler() }
        guard status == NOTIFY_STATUS_OK else { throw RegistrationError(status: status) }
        return Token(id)
    }
}
