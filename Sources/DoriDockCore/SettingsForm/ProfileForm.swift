import Foundation

public struct ProfileForm: Sendable, Equatable {
    public enum Field: Sendable {
        case id, name, workingDirectory, configPath, stateDirOverride, omoThread
    }

    public enum DeliveryChoice: Sendable, CaseIterable {
        case inboundFile, omoThread
    }

    public var id: String
    public var name: String
    public var workingDirectory: String
    public var configPath: String
    public var stateDirOverride: String
    public var runtime: SessionRuntime
    public var leadSession: String
    public var delivery: DeliveryChoice
    public var omoThread: String
    public var sendMode: LeadSendMode

    public init(_ profile: DoriProfile? = nil) {
        id = profile?.id ?? ""
        name = profile?.name ?? ""
        workingDirectory = profile?.workingDirectory ?? ""
        configPath = profile?.configPath ?? DoriProfile.defaultConfigPath
        stateDirOverride = profile?.stateDirOverride ?? ""
        runtime = profile?.runtime ?? .hc
        leadSession = profile?.leadSession ?? ""
        switch profile?.delivery {
        case nil, .inboundFile:
            delivery = .inboundFile
            omoThread = ""
            sendMode = .steer
        case .omoThread(let thread, let mode):
            delivery = .omoThread
            omoThread = thread
            sendMode = mode
        }
    }

    public var profile: DoriProfile {
        let session = leadSession.trimmingCharacters(in: .whitespacesAndNewlines)
        let lead: LeadDelivery = switch delivery {
        case .inboundFile: .inboundFile
        case .omoThread: .omoThread(thread: omoThread.trimmingCharacters(in: .whitespacesAndNewlines), mode: sendMode)
        }
        return DoriProfile(
            id: id, name: name, workingDirectory: workingDirectory,
            configPath: configPath.isEmpty ? DoriProfile.defaultConfigPath : configPath,
            stateDirOverride: stateDirOverride.isEmpty ? nil : stateDirOverride,
            runtime: runtime, leadSession: session.isEmpty ? nil : session, delivery: lead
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
        case .invalidOmoThread: .omoThread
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
