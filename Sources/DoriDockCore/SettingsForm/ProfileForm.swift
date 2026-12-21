import Foundation

public struct ProfileForm: Sendable, Equatable {
    public enum Field: Sendable {
        case id, name, workingDirectory, configPath, stateDirOverride
    }

    public var id: String
    public var name: String
    public var workingDirectory: String
    public var configPath: String
    public var stateDirOverride: String
    public var runtime: SessionRuntime
    public var leadSession: String

    public init(_ profile: DoriProfile? = nil) {
        id = profile?.id ?? ""
        name = profile?.name ?? ""
        workingDirectory = profile?.workingDirectory ?? ""
        configPath = profile?.configPath ?? DoriProfile.defaultConfigPath
        stateDirOverride = profile?.stateDirOverride ?? ""
        runtime = profile?.runtime ?? .hc
        leadSession = profile?.leadSession ?? ""
    }

    public var profile: DoriProfile {
        let session = leadSession.trimmingCharacters(in: .whitespacesAndNewlines)
        return DoriProfile(
            id: id, name: name, workingDirectory: workingDirectory,
            configPath: configPath.isEmpty ? DoriProfile.defaultConfigPath : configPath,
            stateDirOverride: stateDirOverride.isEmpty ? nil : stateDirOverride,
            runtime: runtime, leadSession: session.isEmpty ? nil : session
        )
    }
}

extension SettingsValidationError {
    public var formField: ProfileForm.Field? {
        switch self {
        case .invalidSpeechURL, .emptySpeechModel: nil
        case .invalidId, .duplicateId, .unknownProfile: .id
        case .emptyName: .name
        case .sharedConfigPath, .unreadableConfig: .configPath
        case .sharedStateDirectory: .stateDirOverride
        case .relativePath(_, let field):
            switch field {
            case "working directory": .workingDirectory
            case "config file": .configPath
            case "state directory", "state directory override": .stateDirOverride
            default: nil
            }
        }
    }
}
