import CryptoKit
import Foundation
import Security
import UserNotifications

/// What a push is about. The Mac encrypts it for one pairing.
struct PushContent: Decodable, Equatable {
  let title: String
  let profile: String
  let thread: String
  let seq: Int
}

/// The pairing whose pushes this phone accepts, shared by the app and its notification service
/// extension. Without one, for example after unpairing, every push is foreign.
struct PushPairing {
  enum Push: Equatable {
    /// For another pairing, or not readable with this pairing's key.
    case foreign
    /// For this pairing, from before it had a key. It says only that something finished.
    case generic
    case opened(PushContent)
  }

  struct KeychainError: LocalizedError {
    let status: OSStatus
    var errorDescription: String? { "Keychain status \(status)" }
  }

  static let appGroup = "group.io.github.sleepycroc.dori-dock"
  static let hiddenBody = "A notification from another connection was hidden."
  private static let pairingKey = "dori_dock.push.pairing"

  private let defaults: UserDefaults?
  private let keychainService: String

  init(
    defaults: UserDefaults? = UserDefaults(suiteName: appGroup),
    keychainService: String = "dori_dock.push.key"
  ) {
    self.defaults = defaults
    self.keychainService = keychainService
  }

  var current: String? { defaults?.string(forKey: Self.pairingKey) }

  func set(pairing: String, key: Data?) throws {
    try replaceKey(with: key)
    defaults?.set(pairing, forKey: Self.pairingKey)
  }

  func clear() throws {
    defaults?.removeObject(forKey: Self.pairingKey)
    try replaceKey(with: nil)
  }

  func read(_ userInfo: [AnyHashable: Any]) -> Push {
    guard let doriDock = userInfo["doriDock"] as? [String: Any],
      let pairing = doriDock["pairing"] as? String,
      pairing == current
    else { return .foreign }
    let key = storedKey
    if key == nil, doriDock["sealed"] == nil { return .generic }
    guard let key, let sealed = doriDock["sealed"] as? String,
      let data = Data(base64Encoded: sealed),
      let box = try? AES.GCM.SealedBox(combined: data),
      let plaintext = try? AES.GCM.open(
        box, using: SymmetricKey(data: key), authenticating: Data(pairing.utf8)),
      let content = try? JSONDecoder().decode(PushContent.self, from: plaintext)
    else { return .foreign }
    return .opened(content)
  }

  /// What iOS may show for a push: the thread it is about, or a silent notice when it is foreign.
  ///
  /// The notice must have text. Without the `com.apple.developer.usernotifications.filtering`
  /// entitlement, iOS answers empty content by showing the original push.
  func visibleContent(of content: UNNotificationContent) -> UNNotificationContent {
    switch read(content.userInfo) {
    case .generic:
      return content
    case .opened(let push):
      let visible = content.mutableCopy() as! UNMutableNotificationContent
      visible.body = push.title
      return visible
    case .foreign:
      let notice = UNMutableNotificationContent()
      notice.body = Self.hiddenBody
      notice.interruptionLevel = .passive
      return notice
    }
  }

  /// An app group is also a keychain access group, so the extension can read the key.
  private var keyQuery: [CFString: Any] {
    [
      kSecClass: kSecClassGenericPassword,
      kSecAttrService: keychainService,
      kSecAttrAccount: "current",
      kSecAttrAccessGroup: Self.appGroup,
    ]
  }

  private var storedKey: Data? {
    var query = keyQuery
    query[kSecReturnData] = true
    var item: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
    return item as? Data
  }

  private func replaceKey(with key: Data?) throws {
    // The app registers on every resume. Rewriting the same key would hide a push that arrives meanwhile.
    if let key, key == storedKey { return }
    let deleted = SecItemDelete(keyQuery as CFDictionary)
    guard deleted == errSecSuccess || deleted == errSecItemNotFound else {
      throw KeychainError(status: deleted)
    }
    guard let key else { return }
    var item = keyQuery
    item[kSecValueData] = key
    // Pushes also arrive while the phone is locked.
    item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    let added = SecItemAdd(item as CFDictionary, nil)
    guard added == errSecSuccess else { throw KeychainError(status: added) }
  }
}
