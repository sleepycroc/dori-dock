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
    /// The saved modes as of the last load or refresh; a form field differing from it is the owner's local intent.
    public private(set) var baselineModes: [SlackMode]
    /// Pending activation record IDs per mode as of the last load or refresh. A changed set counts as a disk
    /// change to that mode's `enabled` field, so a replaced activation discards a local enable.
    private var baselineActivationIDs: [String: Set<String>]
    public var baselineOwnerMode: SlackMode {
        baselineModes.first(where: \.builtIn) ?? .ownerDefault
    }

    /// Turning on a mode that is disabled and imported on disk is the owner's confirmation and clears `imported`;
    /// turning it back off restores the saved flag.
    public mutating func settleImportedFlag(forMode id: String) {
        guard let index = slack?.modes.firstIndex(where: { $0.id == id && !$0.builtIn }),
              var mode = slack?.modes[index] else { return }
        if let saved = baselineModes.first(where: { $0.id == id }) {
            mode.imported = saved.imported && !(mode.enabled && !saved.enabled)
        } else if mode.enabled {
            mode.imported = false
        }
        slack?.modes[index] = mode
    }

    /// The saved state behind a mode's `enabled` field. When it changes, disk wins over a local enable or disable,
    /// including when only the pending activation record was replaced.
    public struct SavedEnabledState: Equatable, Sendable {
        let enabled: Bool?
        let imported: Bool?
        let activationIDs: Set<String>
    }

    public func savedEnabledState(forMode id: String) -> SavedEnabledState {
        Self.savedEnabledState(baselineModes.first { $0.id == id }, baselineActivationIDs[id])
    }

    private static func savedEnabledState(_ mode: SlackMode?, _ activationIDs: Set<String>?) -> SavedEnabledState {
        SavedEnabledState(enabled: mode?.enabled, imported: mode?.imported, activationIDs: activationIDs ?? [])
    }

    private static func activationIDsByMode(_ pending: [PendingMode]) -> [String: Set<String>] {
        pending.reduce(into: [:]) { result, record in
            if record.activation { result[record.mode.id, default: []].insert(record.id) }
        }
    }

    /// Applies only the editable fields that differ between `edited` and `editorBaseline` onto `target`.
    /// Unchanged fields never write. With `targetWins`, a field `target` changed against `editorBaseline` keeps
    /// the target value.
    public static func applyEditableFieldDiffs(
        from edited: SlackMode,
        against editorBaseline: SlackMode,
        onto target: SlackMode,
        targetWins: Bool = false
    ) -> SlackMode {
        if edited == editorBaseline { return target }
        var result = target
        func apply<Value: Equatable>(_ keyPath: WritableKeyPath<SlackMode, Value>) {
            if edited[keyPath: keyPath] != editorBaseline[keyPath: keyPath],
               !targetWins || target[keyPath: keyPath] == editorBaseline[keyPath: keyPath] {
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

    /// Merges the latest saved settings into the open form. Per field, the owner's local value survives only if
    /// disk did not change that field since the baseline; otherwise disk wins. Enabling a disabled imported mode
    /// clears `imported` and consumes that mode's pending activation records; other pending records are kept.
    public mutating func reconcileModes(with latest: SlackSettings) {
        guard var current = slack else { return }
        let baselineByID = Dictionary(uniqueKeysWithValues: baselineModes.map { ($0.id, $0) })
        let currentByID = Dictionary(uniqueKeysWithValues: current.modes.map { ($0.id, $0) })
        let latestActivationIDs = Self.activationIDsByMode(latest.pendingModes)
        var confirmedImportIDs = Set<String>()

        var merged: [SlackMode] = []
        var included = Set<String>()
        for savedMode in latest.modes {
            if let localMode = currentByID[savedMode.id] {
                if let baseMode = baselineByID[savedMode.id] {
                    var mergedMode = Self.applyEditableFieldDiffs(
                        from: localMode, against: baseMode, onto: savedMode, targetWins: true
                    )
                    if Self.savedEnabledState(savedMode, latestActivationIDs[savedMode.id])
                        != Self.savedEnabledState(baseMode, baselineActivationIDs[savedMode.id]) {
                        mergedMode.enabled = savedMode.enabled
                    }
                    if mergedMode.enabled, !savedMode.enabled, savedMode.imported, !mergedMode.builtIn {
                        mergedMode.imported = false
                        confirmedImportIDs.insert(savedMode.id)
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
        current.modes = merged
        current.pendingModes = latest.pendingModes.filter {
            !($0.activation && confirmedImportIDs.contains($0.mode.id))
        }
        baselineModes = latest.modes
        baselineActivationIDs = latestActivationIDs
        slack = current
    }

    public mutating func attachSlack() {
        if slack == nil {
            let initial = SlackSettings(appName: name, ownerName: name)
            slack = initial
            baselineModes = initial.modes
            baselineActivationIDs = [:]
        }
    }

    public init(_ profile: DoriProfile? = nil) {
        id = profile?.id ?? ""
        name = profile?.name ?? ""
        slack = profile?.slack
        baselineModes = profile?.slack?.modes ?? [.ownerDefault]
        baselineActivationIDs = Self.activationIDsByMode(profile?.slack?.pendingModes ?? [])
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
