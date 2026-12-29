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
    public private(set) var baselineModes: [SlackMode]
    public var baselineOwnerMode: SlackMode {
        baselineModes.first(where: \.builtIn) ?? .ownerDefault
    }

    public mutating func reconcileModes(with latest: SlackSettings) {
        guard var current = slack else { return }
        let baselineByID = Dictionary(uniqueKeysWithValues: baselineModes.map { ($0.id, $0) })
        let currentByID = Dictionary(uniqueKeysWithValues: current.modes.map { ($0.id, $0) })

        var merged: [SlackMode] = []
        var included = Set<String>()
        for savedMode in latest.modes {
            if let localMode = currentByID[savedMode.id] {
                if let baseMode = baselineByID[savedMode.id] {
                    merged.append(localMode != baseMode ? localMode : savedMode)
                } else {
                    merged.append(localMode)
                }
                included.insert(savedMode.id)
            } else if baselineByID[savedMode.id] != nil {
                if savedMode.builtIn {
                    merged.append(savedMode)
                    included.insert(savedMode.id)
                }
            } else {
                merged.append(savedMode)
                included.insert(savedMode.id)
            }
        }
        for localMode in current.modes where !included.contains(localMode.id) {
            if baselineByID[localMode.id] == nil || localMode != baselineByID[localMode.id] || localMode.builtIn {
                merged.append(localMode)
                included.insert(localMode.id)
            }
        }
        if !merged.contains(where: \.builtIn) {
            merged.insert(currentByID[SlackMode.ownerDefault.id] ?? latest.ownerMode, at: 0)
        }
        let activeIDs = Set(merged.map(\.id))
        current.modes = merged
        current.pendingModes = latest.pendingModes.filter { pending in
            if !activeIDs.contains(pending.mode.id) && baselineByID[pending.mode.id] != nil {
                return false
            }
            if pending.activation, let active = merged.first(where: { $0.id == pending.mode.id }), active.enabled || !active.imported {
                return false
            }
            return true
        }
        baselineModes = latest.modes
        slack = current
    }

    public mutating func attachSlack() {
        if slack == nil {
            let initial = SlackSettings(appName: name, ownerName: name)
            slack = initial
            baselineModes = initial.modes
        }
    }

    public init(_ profile: DoriProfile? = nil) {
        id = profile?.id ?? ""
        name = profile?.name ?? ""
        slack = profile?.slack
        baselineModes = profile?.slack?.modes ?? [.ownerDefault]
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
            runtime: runtime, leadSession: session.isEmpty ? nil : session, delivery: lead, slack: slack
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
