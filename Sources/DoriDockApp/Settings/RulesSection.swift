import DoriDockCore
import SwiftUI

struct RulesSection: View {
    @Binding var form: ProfileForm
    @Binding var baselineOwnerMention: SlackOwnerMention
    @Binding var state: RulesEditorState
    let savedProfile: DoriProfile?
    let store: BlocksProfileStore?
    let presentsModals: Bool

    init(
        form: Binding<ProfileForm>,
        baselineOwnerMention: Binding<SlackOwnerMention>,
        state: Binding<RulesEditorState>,
        savedProfile: DoriProfile? = nil,
        store: BlocksProfileStore?,
        presentsModals: Bool = true
    ) {
        _form = form
        _baselineOwnerMention = baselineOwnerMention
        _state = state
        self.savedProfile = savedProfile
        self.store = store
        self.presentsModals = presentsModals
    }

    private var effectiveProfile: DoriProfile { savedProfile ?? form.profile }
    private var defaultRules: [DockRule] { effectiveProfile.defaultRules }
    private var userRules: [DockRule] { (savedProfile?.blocks ?? form.blocks)?.rules ?? [] }

    var body: some View {
        Section("Rules") {
            ForEach(defaultRules) { rule in
                defaultRuleRow(rule)
            }
            if !userRules.isEmpty {
                Divider()
            }
            ForEach(userRules) { rule in
                userRuleRow(rule)
            }
            HStack {
                Button("Add Rule") { state.beginAdding() }
                    .accessibilityIdentifier("add-rule")
                Spacer()
            }
            if !state.bannerMessage.isEmpty {
                Text(verbatim: state.bannerMessage)
                    .font(.caption)
                    .foregroundStyle(state.bannerIsError ? .red : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .sheet(isPresented: Binding(
            get: { presentsModals && state.activeDraft != nil },
            set: { if !$0 { state.cancelActiveDraft() } }
        )) {
            if let draftBinding = activeDraftBinding {
                RuleEditorSheet(
                    draft: draftBinding,
                    onCancel: { state.cancelActiveDraft() },
                    onDone: {
                        _ = state.commitActiveDraft(
                            into: &form,
                            baselineOwnerMention: &baselineOwnerMention,
                            store: store
                        )
                    }
                )
            }
        }
    }

    private var activeDraftBinding: Binding<RuleEditorDraft>? {
        guard state.activeDraft != nil else { return nil }
        return Binding(
            get: { state.activeDraft ?? .blank() },
            set: { state.activeDraft = $0 }
        )
    }

    @ViewBuilder
    private func defaultRuleRow(_ rule: DockRule) -> some View {
        let key = DefaultRule(rawValue: rule.id)
        let choices = key.map(RulesEditorState.defaultActionChoices) ?? []
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Text(verbatim: rule.name)
                    .font(.subheadline.weight(.medium))
                    .textSelection(.enabled)
                Text("Default")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.14), in: Capsule())
                Spacer(minLength: 8)
                if let key, !choices.isEmpty {
                    Picker("Action", selection: defaultActionBinding(for: key, current: rule.actionName)) {
                        ForEach(choices, id: \.value) { choice in
                            Text(choice.label).tag(choice.value)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 140)
                    .accessibilityLabel("\(rule.name) action")
                } else {
                    Text(RulesEditorState.actionLabel(rule.actionName))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                if let key {
                    Picker("Placement", selection: defaultPlacementBinding(for: key, current: rule.placement)) {
                        ForEach(DockPlacement.allCases, id: \.self) { placement in
                            Text(RulesEditorState.placementLabel(placement)).tag(placement)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 155)
                    .accessibilityLabel("\(rule.name) placement")
                    Toggle("Enabled", isOn: defaultEnabledBinding(for: key, current: rule.enabled))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .accessibilityLabel("Enable \(rule.name)")
                }
            }
            Text(verbatim: rule.summary)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private func userRuleRow(_ rule: DockRule) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Text(verbatim: rule.name)
                    .font(.subheadline.weight(.medium))
                    .textSelection(.enabled)
                Spacer(minLength: 8)
                Button {
                    state.beginEditing(rule)
                } label: {
                    Label("Edit…", systemImage: "pencil")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.link)
                .accessibilityIdentifier("edit-rule-\(rule.id)")
                .fixedSize()
                Button(role: .destructive) {
                    _ = state.removeUserRule(
                        id: rule.id, in: &form, baselineOwnerMention: &baselineOwnerMention, store: store
                    )
                } label: {
                    Label("Remove", systemImage: "trash")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.link)
                .foregroundStyle(.red)
                .accessibilityIdentifier("remove-rule-\(rule.id)")
                .fixedSize()
                Toggle("Enabled", isOn: userEnabledBinding(for: rule.id, current: rule.enabled))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .accessibilityLabel("Enable \(rule.name)")
            }
            Text(verbatim: rule.summary)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.vertical, 3)
    }

    private func defaultEnabledBinding(for key: DefaultRule, current: Bool) -> Binding<Bool> {
        Binding(
            get: { current },
            set: { _ = state.setDefaultRule(key, enabled: $0, in: &form, baselineOwnerMention: &baselineOwnerMention, store: store) }
        )
    }

    private func defaultActionBinding(for key: DefaultRule, current: String) -> Binding<String> {
        Binding(
            get: { current },
            set: { _ = state.setDefaultRule(key, action: $0, in: &form, baselineOwnerMention: &baselineOwnerMention, store: store) }
        )
    }

    private func defaultPlacementBinding(for key: DefaultRule, current: DockPlacement) -> Binding<DockPlacement> {
        Binding(
            get: { current },
            set: { _ = state.setDefaultRule(key, placement: $0, in: &form, baselineOwnerMention: &baselineOwnerMention, store: store) }
        )
    }

    private func userEnabledBinding(for id: String, current: Bool) -> Binding<Bool> {
        Binding(
            get: { current },
            set: { _ = state.setUserRuleEnabled($0, id: id, in: &form, baselineOwnerMention: &baselineOwnerMention, store: store) }
        )
    }
}
