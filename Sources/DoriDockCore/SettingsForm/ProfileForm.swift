import Foundation

public struct ProfileForm: Sendable, Equatable {
    public enum Field: Sendable {
        case id, name, workingDirectory, configPath, stateDirOverride, omoThread, omoEnvironment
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
    /// KEY=value pairs separated by whitespace.
    public var omoEnvironment: String
    public var slack: SlackSettings?
    public var blocks: DockBlocks?

    /// A saved profile's modes and pending mode records change only through their own atomic writes; the form
    /// shows the saved values, and saving the profile keeps them. Without saved Slack settings there are none to
    /// keep, so Slack starts from the built-in mode alone.
    public mutating func adoptSavedModes(from saved: SlackSettings?) {
        slack?.modes = saved?.modes ?? [.ownerDefault]
        slack?.pendingModes = saved?.pendingModes ?? []
        slack?.pendingSettings = saved?.pendingSettings ?? []
    }

    public mutating func attachSlack() {
        if slack == nil {
            slack = SlackSettings(appName: name, ownerName: name)
        }
    }

    public init(_ profile: DoriProfile? = nil) {
        id = profile?.id ?? ""
        name = profile?.name ?? ""
        slack = profile?.slack
        blocks = profile?.blocks
        workingDirectory = profile?.workingDirectory ?? ""
        configPath = profile?.configPath ?? DoriProfile.defaultConfigPath
        stateDirOverride = profile?.stateDirOverride ?? ""
        runtime = profile?.runtime ?? .hc
        leadSession = profile?.leadSession ?? ""
        switch profile?.delivery {
        case nil, .inboundFile:
            delivery = .inboundFile
            omoThread = ""
            omoEnvironment = ""
        case .omoThread(let thread, let environment):
            delivery = .omoThread
            omoThread = thread
            omoEnvironment = environment.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        }
    }

    public var profile: DoriProfile {
        let session = leadSession.trimmingCharacters(in: .whitespacesAndNewlines)
        let lead: LeadDelivery = switch delivery {
        case .inboundFile: .inboundFile
        case .omoThread:
            .omoThread(
                thread: omoThread.trimmingCharacters(in: .whitespacesAndNewlines),
                environment: parsedEnvironment
            )
        }
        return DoriProfile(
            id: id, name: name, workingDirectory: workingDirectory,
            configPath: configPath.isEmpty ? DoriProfile.defaultConfigPath : configPath,
            stateDirOverride: stateDirOverride.isEmpty ? nil : stateDirOverride,
            runtime: runtime, leadSession: session.isEmpty ? nil : session, delivery: lead, slack: slack, blocks: blocks
        )
    }

    /// A pair without `=` keeps an empty value, which settings validation rejects.
    public var parsedEnvironment: [String: String] {
        var pairs: [String: String] = [:]
        for token in omoEnvironment.split(whereSeparator: \.isWhitespace) {
            let parts = token.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            pairs[String(parts[0])] = parts.count > 1 ? String(parts[1]) : ""
        }
        return pairs
    }
}

extension SettingsValidationError {
    public var formField: ProfileForm.Field? {
        switch self {
        case .invalidGitHubLogin, .sharedGitHubLogin: nil
        case .invalidSlackRequest: nil
        case .invalidSpeechURL, .emptySpeechModel, .invalidSlackNames, .invalidSlackMember, .sharedSlackApp, .invalidSlackMode: nil
        case .missingSlackOwner, .invalidSlackChannel, .invalidSlackGroup, .slackRulesTooLong, .slackTokenInRules: nil
        case .invalidId, .duplicateId, .unknownProfile: .id
        case .emptyName: .name
        case .sharedConfigPath, .unreadableConfig: .configPath
        case .sharedStateDirectory: .stateDirOverride
        case .invalidOmoThread: .omoThread
        case .invalidOmoEnvironment: .omoEnvironment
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
