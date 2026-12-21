import Carbon.HIToolbox

/// Virtual key code and Carbon modifier mask for RegisterEventHotKey.
public struct HotkeySetting: Codable, Equatable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt32

    public init(keyCode: UInt32 = UInt32(kVK_Space), modifiers: UInt32 = UInt32(optionKey)) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

public struct DockSettings: Codable, Equatable, Sendable {
    public var profiles: [DoriProfile]
    public var selectedProfileId: String?
    public var hotkey: HotkeySetting
    public var speechLocale: String

    public init(
        profiles: [DoriProfile] = [],
        selectedProfileId: String? = nil,
        hotkey: HotkeySetting = HotkeySetting(),
        speechLocale: String = "ko-KR"
    ) {
        self.profiles = profiles
        self.selectedProfileId = selectedProfileId
        self.hotkey = hotkey
        self.speechLocale = speechLocale
    }
}
