import DoriDockCore
import SwiftUI

struct StatusesEditorState: Equatable, Sendable {
    static let removedStatusBannerMessage = "This status was removed. Your changes were not saved."

    var newStatusName = ""
    var renamingStatusId: String?
    var renameInput = ""
    var bannerMessage = ""
    var bannerIsError = false

    private struct StatusRemoved: Error {
        let latest: DoriProfile
    }

    mutating func clearBanner() {
        bannerMessage = ""
        bannerIsError = false
    }

    private mutating func perform(
        _ change: (inout DockBlocks, DoriProfile) throws -> Void,
        form: inout ProfileForm,
        baselineOwnerMention: inout SlackOwnerMention,
        store: BlocksProfileStore?
    ) -> Bool {
        do {
            try BlocksProfileStore.write({ profile in
                var blocks = profile.blocks ?? DockBlocks()
                try change(&blocks, profile)
                profile.blocks = blocks
            }, form: &form, baselineOwnerMention: &baselineOwnerMention, store: store)
            clearBanner()
            return true
        } catch let removed as StatusRemoved {
            form.adoptSavedBlocksProfile(removed.latest, baselineOwnerMention: &baselineOwnerMention)
            renamingStatusId = nil
            renameInput = ""
            bannerMessage = Self.removedStatusBannerMessage
            bannerIsError = true
            return false
        } catch {
            bannerMessage = BlocksProfileStore.errorMessage(error)
            bannerIsError = true
            return false
        }
    }

    @discardableResult
    mutating func addStatus(
        in form: inout ProfileForm,
        baselineOwnerMention: inout SlackOwnerMention,
        store: BlocksProfileStore?
    ) -> CustomStatus? {
        let raw = newStatusName.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        let cleaned: String
        do {
            cleaned = try BlockValidation.cleanTokenFreeField(raw, field: "status name")
        } catch {
            bannerMessage = BlocksProfileStore.errorMessage(error)
            bannerIsError = true
            return nil
        }
        let added = CustomStatus(name: cleaned)
        guard perform({ blocks, _ in
            blocks.statuses.append(added)
        }, form: &form, baselineOwnerMention: &baselineOwnerMention, store: store) else {
            return nil
        }
        newStatusName = ""
        return added
    }

    mutating func beginRenaming(_ status: CustomStatus) {
        renamingStatusId = status.id
        renameInput = status.name
        clearBanner()
    }

    mutating func cancelRenaming() {
        renamingStatusId = nil
        renameInput = ""
    }

    @discardableResult
    mutating func commitRename(
        id: String,
        to rawName: String? = nil,
        in form: inout ProfileForm,
        baselineOwnerMention: inout SlackOwnerMention,
        store: BlocksProfileStore?
    ) -> Bool {
        let candidate = (rawName ?? renameInput)
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        let ok = perform({ blocks, latest in
            let cleaned = try BlockValidation.cleanTokenFreeField(candidate, field: "status name")
            guard let index = blocks.statuses.firstIndex(where: { $0.id == id }) else {
                throw StatusRemoved(latest: latest)
            }
            blocks.statuses[index].name = cleaned
        }, form: &form, baselineOwnerMention: &baselineOwnerMention, store: store)
        if ok {
            renamingStatusId = nil
            renameInput = ""
        }
        return ok
    }

    @discardableResult
    mutating func removeStatus(
        id: String,
        in form: inout ProfileForm,
        baselineOwnerMention: inout SlackOwnerMention,
        store: BlocksProfileStore?
    ) -> Bool {
        let ok = perform({ blocks, latest in
            guard let index = blocks.statuses.firstIndex(where: { $0.id == id }) else {
                throw StatusRemoved(latest: latest)
            }
            blocks.statuses.remove(at: index)
        }, form: &form, baselineOwnerMention: &baselineOwnerMention, store: store)
        if ok, renamingStatusId == id {
            renamingStatusId = nil
            renameInput = ""
        }
        return ok
    }
}

struct StatusesSection: View {
    @Binding var form: ProfileForm
    @Binding var baselineOwnerMention: SlackOwnerMention
    @Binding var state: StatusesEditorState
    let savedProfile: DoriProfile?
    let store: BlocksProfileStore?

    private var statuses: [CustomStatus] {
        (savedProfile?.blocks ?? form.blocks)?.statuses ?? []
    }

    var body: some View {
        Section("Statuses") {
            ForEach(statuses) { status in
                statusRow(status)
            }
            HStack(spacing: 8) {
                TextField("New status", text: $state.newStatusName, prompt: Text("e.g. Review waiting"))
                Button("Add Status") {
                    _ = state.addStatus(in: &form, baselineOwnerMention: &baselineOwnerMention, store: store)
                }
                .disabled(state.newStatusName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("add-status")
            }
            Text("Removing a custom status leaves conversations visible under their built-in status.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !state.bannerMessage.isEmpty {
                Text(verbatim: state.bannerMessage)
                    .font(.caption)
                    .foregroundStyle(state.bannerIsError ? .red : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }

    @ViewBuilder
    private func statusRow(_ status: CustomStatus) -> some View {
        if state.renamingStatusId == status.id {
            HStack(spacing: 8) {
                TextField("Status name", text: $state.renameInput)
                Button("Save") {
                    _ = state.commitRename(
                        id: status.id, in: &form, baselineOwnerMention: &baselineOwnerMention, store: store
                    )
                }
                Button("Cancel") { state.cancelRenaming() }
            }
        } else {
            HStack(spacing: 8) {
                Text(verbatim: status.name)
                    .font(.subheadline.weight(.medium))
                    .textSelection(.enabled)
                Spacer(minLength: 8)
                Button {
                    state.beginRenaming(status)
                } label: {
                    Label("Rename", systemImage: "pencil")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.link)
                .accessibilityIdentifier("rename-status-\(status.id)")
                .fixedSize()
                Button(role: .destructive) {
                    _ = state.removeStatus(
                        id: status.id, in: &form, baselineOwnerMention: &baselineOwnerMention, store: store
                    )
                } label: {
                    Label("Remove", systemImage: "trash")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.link)
                .foregroundStyle(.red)
                .accessibilityIdentifier("remove-status-\(status.id)")
                .fixedSize()
            }
        }
    }
}
