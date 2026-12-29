import DoriDockCore
import Foundation

struct BlocksProfileStore {
    let profileId: String
    let updateProfile: (_ id: String, _ transform: (DoriProfile) throws -> DoriProfile) throws -> DoriProfile

    init(
        profileId: String,
        updateProfile: @escaping (_ id: String, _ transform: (DoriProfile) throws -> DoriProfile) throws -> DoriProfile
    ) {
        self.profileId = profileId
        self.updateProfile = updateProfile
    }

    init(profileId: String, settingsStore: SettingsStore) {
        self.init(profileId: profileId) { id, transform in
            try settingsStore.update(id: id, transform: transform)
        }
    }

    static func write(
        _ change: (inout DoriProfile) throws -> Void,
        form: inout ProfileForm,
        baselineOwnerMention: inout SlackOwnerMention,
        store: BlocksProfileStore?
    ) throws {
        guard let store else {
            var draft = form.profile
            try change(&draft)
            form.adoptSavedBlocksProfile(draft, baselineOwnerMention: &baselineOwnerMention)
            return
        }
        let saved = try store.updateProfile(store.profileId) { latest in
            var updated = latest
            try change(&updated)
            return updated
        }
        form.adoptSavedBlocksProfile(saved, baselineOwnerMention: &baselineOwnerMention)
    }

    static func errorMessage(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

extension ProfileForm {
    /// Adopts the latest saved blocks and default-rule-backed Slack settings into the open form.
    mutating func adoptSavedBlocksProfile(_ saved: DoriProfile, baselineOwnerMention: inout SlackOwnerMention) {
        blocks = saved.blocks
        if let savedSlack = saved.slack {
            adoptSavedModes(from: savedSlack)
            adoptSavedBehavior(from: savedSlack)
            if slack != nil,
               savedSlack.ownerMention != baselineOwnerMention,
               slack?.ownerMention == baselineOwnerMention {
                slack?.ownerMention = savedSlack.ownerMention
                baselineOwnerMention = savedSlack.ownerMention
            }
            adoptSavedOwnerMentionEnabled(savedSlack.ownerMention, baseline: &baselineOwnerMention)
        }
    }

    /// The Owner mention rule writes `ownerMention.enabled` straight to disk. Keep that saved value even while
    /// other owner-mention edits are pending, unless this form changed `enabled` itself.
    mutating func adoptSavedOwnerMentionEnabled(_ saved: SlackOwnerMention, baseline: inout SlackOwnerMention) {
        guard slack != nil, saved.enabled != baseline.enabled,
              slack?.ownerMention.enabled == baseline.enabled else { return }
        slack?.ownerMention.enabled = saved.enabled
        baseline.enabled = saved.enabled
    }
}
