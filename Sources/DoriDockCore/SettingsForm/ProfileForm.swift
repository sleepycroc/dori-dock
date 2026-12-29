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
    /// Imported modes the owner turned on in this form, keyed by mode ID, with the pending activation
    /// record ID the form showed at that moment (`nil` when the form showed none).
    private var localImportActivations: [String: String?] = [:]
    public var baselineOwnerMode: SlackMode {
        baselineModes.first(where: \.builtIn) ?? .ownerDefault
    }

    /// The pending activation record the form currently shows for a mode, if any.
    public func pendingActivationID(forMode modeID: String) -> String? {
        slack?.pendingModes.first(where: { $0.activation && $0.mode.id == modeID })?.id
    }

    /// Records that the owner turned on an imported mode in Settings while the form showed
    /// `seenRecordID`. Saving consumes only that exact record; if disk holds a different or newer
    /// record (or none where one was seen), the activation is stale and the saved state wins.
    public mutating func recordLocalImportActivation(modeID: String, seenRecordID: String?) {
        localImportActivations[modeID] = .some(seenRecordID)
    }

    /// Withdraws the owner's local activation of an imported mode; returns whether one was recorded.
    @discardableResult
    public mutating func withdrawLocalImportActivation(modeID: String) -> Bool {
        localImportActivations.removeValue(forKey: modeID) != nil
    }

    /// Applies only the editable fields that differ between `edited` and `editorBaseline` onto `target`.
    /// Unchanged fields never write.
    public static func applyEditableFieldDiffs(
        from edited: SlackMode,
        against editorBaseline: SlackMode,
        onto target: SlackMode
    ) -> SlackMode {
        if edited == editorBaseline { return target }
        var result = target
        func apply<Value: Equatable>(_ keyPath: WritableKeyPath<SlackMode, Value>) {
            if edited[keyPath: keyPath] != editorBaseline[keyPath: keyPath] {
                result[keyPath: keyPath] = edited[keyPath: keyPath]
            }
        }
        apply(\.name)
        apply(\.situation)
        apply(\.when)
        apply(\.does)
        apply(\.enabled)
        apply(\.channels)
        apply(\.channelReplyModes)
        apply(\.replyMode)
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
        let latestActivationIDByMode: [String: String] = Dictionary(
            latest.pendingModes.compactMap { $0.activation ? ($0.mode.id, $0.id) : nil },
            uniquingKeysWith: { first, _ in first }
        )

        var consumedActivationRecordIDs = Set<String>()
        var staleActivationModeIDs = Set<String>()
        for (modeID, seenRecordID) in localImportActivations {
            let latestRecordID = latestActivationIDByMode[modeID]
            if let seenRecordID {
                if latestRecordID == seenRecordID {
                    consumedActivationRecordIDs.insert(seenRecordID)
                } else {
                    staleActivationModeIDs.insert(modeID)
                }
            } else if latestRecordID != nil {
                staleActivationModeIDs.insert(modeID)
            }
        }

        var merged: [SlackMode] = []
        var included = Set<String>()
        for savedMode in latest.modes {
            if let localMode = currentByID[savedMode.id] {
                if let baseMode = baselineByID[savedMode.id] {
                    var mergedMode = Self.applyEditableFieldDiffs(from: localMode, against: baseMode, onto: savedMode)
                    // `imported` is cleared only by a live local activation of the exact record the owner saw.
                    if staleActivationModeIDs.contains(savedMode.id) {
                        mergedMode.enabled = savedMode.enabled
                    } else if localImportActivations[savedMode.id] != nil, mergedMode.enabled, !mergedMode.builtIn {
                        mergedMode.imported = false
                    }
                    merged.append(mergedMode)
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
               consumedActivationRecordIDs.contains(pending.id),
               let active = mergedByID[pending.mode.id],
               active.enabled,
               !active.imported {
                return false
            }
            return true
        }
        // Keep consumed entries: a refresh only updates the form, so the record is still on disk until Save.
        localImportActivations = localImportActivations.filter { modeID, _ in
            !staleActivationModeIDs.contains(modeID)
                && mergedByID[modeID].map { $0.enabled && !$0.imported } == true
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
