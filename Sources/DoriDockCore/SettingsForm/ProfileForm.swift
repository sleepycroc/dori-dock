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
    private var locallyActivatedImportedIDs: Set<String> = []
    public var baselineOwnerMode: SlackMode {
        baselineModes.first(where: \.builtIn) ?? .ownerDefault
    }

    /// Marks an imported mode as explicitly activated by the owner in Settings so saving consumes
    /// only that mode's pending import-activation record.
    public mutating func recordLocalImportActivation(id: String) {
        locallyActivatedImportedIDs.insert(id)
    }

    private static func mergeMode(saved: SlackMode, local: SlackMode, baseline: SlackMode) -> SlackMode {
        if local == baseline { return saved }
        var result = saved
        func apply<Value: Equatable>(_ keyPath: WritableKeyPath<SlackMode, Value>) {
            if local[keyPath: keyPath] != baseline[keyPath: keyPath] {
                result[keyPath: keyPath] = local[keyPath: keyPath]
            }
        }
        apply(\.name)
        apply(\.situation)
        apply(\.when)
        apply(\.does)
        apply(\.enabled)
        apply(\.imported)
        apply(\.channels)
        apply(\.replyMode)
        apply(\.channelReplyModes)
        apply(\.lookup)
        apply(\.handoff)
        apply(\.draftNeedsOwnerOK)
        apply(\.stayOutWhenOwnerReplied)
        apply(\.answerOnceWhenBothMentioned)
        if result.builtIn {
            result.id = SlackMode.ownerDefault.id
            result.situation = .ownerMention
            result.imported = false
        }
        return result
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
                    merged.append(Self.mergeMode(saved: savedMode, local: localMode, baseline: baseMode))
                } else {
                    merged.append(localMode)
                }
                included.insert(savedMode.id)
            } else if baselineByID[savedMode.id] != nil {
                // Locally deleted in the open form: drop non-built-in modes, keep built-in intact.
                if savedMode.builtIn {
                    merged.append(savedMode)
                    included.insert(savedMode.id)
                }
            } else {
                // Added externally since the form opened.
                merged.append(savedMode)
                included.insert(savedMode.id)
            }
        }
        // Append only modes newly added in the open form (`baselineByID[id] == nil`).
        // Modes that existed in baseline but are absent from `latest.modes` were deleted on disk and stay deleted.
        for localMode in current.modes where !included.contains(localMode.id) {
            if baselineByID[localMode.id] == nil || localMode.builtIn {
                merged.append(localMode)
                included.insert(localMode.id)
            }
        }
        if !merged.contains(where: \.builtIn) {
            merged.insert(currentByID[SlackMode.ownerDefault.id] ?? latest.ownerMode, at: 0)
        }
        let mergedByID = Dictionary(uniqueKeysWithValues: merged.map { ($0.id, $0) })
        current.modes = merged
        current.pendingModes = latest.pendingModes.filter { pending in
            if pending.activation,
               locallyActivatedImportedIDs.contains(pending.mode.id),
               let active = mergedByID[pending.mode.id],
               active.enabled,
               !active.imported {
                return false
            }
            return true
        }
        locallyActivatedImportedIDs.subtract(
            merged.filter { !$0.enabled || $0.imported }.map(\.id)
        )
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
