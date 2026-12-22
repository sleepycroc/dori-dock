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
    public var voice: VoiceSettings

    public init(
        profiles: [DoriProfile] = [],
        selectedProfileId: String? = nil,
        hotkey: HotkeySetting = HotkeySetting(),
        speechLocale: String = "ko-KR",
        voice: VoiceSettings = VoiceSettings()
    ) {
        self.profiles = profiles
        self.selectedProfileId = selectedProfileId
        self.hotkey = hotkey
        self.speechLocale = speechLocale
        self.voice = voice
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        profiles = try values.decode([DoriProfile].self, forKey: .profiles)
        selectedProfileId = try values.decodeIfPresent(String.self, forKey: .selectedProfileId)
        hotkey = try values.decode(HotkeySetting.self, forKey: .hotkey)
        speechLocale = try values.decode(String.self, forKey: .speechLocale)
        voice = try values.decodeIfPresent(VoiceSettings.self, forKey: .voice) ?? VoiceSettings()
    }
}
