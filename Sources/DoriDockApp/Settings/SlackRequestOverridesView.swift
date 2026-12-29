import DoriDockCore
import SwiftUI

struct SlackRequestOverridesView: View {
    @Binding var form: ProfileForm
    @Binding var state: SlackDefaultModeEditorState
    let store: SlackModesStore?

    private var requests: SlackRequestPolicy {
        form.slack?.capabilities.requests ?? SlackDefaultModeEditorState.coreDefaultRequestPolicy
    }

    var body: some View {
        personOverridesEditor
        channelOverridesEditor
        workTypeOverridesEditor
    }

    @ViewBuilder
    private var personOverridesEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Per-person overrides")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            defaultCaption(SlackDefaultModeEditorState.overridesStatusText(
                current: requests.people,
                defaultMap: SlackDefaultModeEditorState.coreDefaultRequestPolicy.people
            ))
            ForEach(requests.people.keys.sorted(), id: \.self) { id in
                overrideRow(
                    id: id,
                    label: id,
                    monospaced: true,
                    selection: Binding(
                        get: { requests.people[id] ?? .todo },
                        set: { _ = state.setPersonOverrideAction(id: id, action: $0, in: &form, store: store) }
                    ),
                    onRemove: { _ = state.removePersonOverride(id: id, in: &form, store: store) }
                )
            }
            HStack(spacing: 8) {
                TextField("Member or bot ID", text: personInputBinding, prompt: Text("U012ABCDEF or B012ABCDEF"))
                actionPicker(selection: $state.personAction)
                addButton("Add person override") { _ = state.addPersonOverride(in: &form, store: store) }
            }
            if !state.personError.isEmpty {
                inlineError(state.personError)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var channelOverridesEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Per-channel overrides")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            defaultCaption(SlackDefaultModeEditorState.overridesStatusText(
                current: requests.channels,
                defaultMap: SlackDefaultModeEditorState.coreDefaultRequestPolicy.channels
            ))
            ForEach(requests.channels.keys.sorted(), id: \.self) { id in
                overrideRow(
                    id: id,
                    label: id,
                    monospaced: true,
                    selection: Binding(
                        get: { requests.channels[id] ?? .todo },
                        set: { _ = state.setChannelOverrideAction(id: id, action: $0, in: &form, store: store) }
                    ),
                    onRemove: { _ = state.removeChannelOverride(id: id, in: &form, store: store) }
                )
            }
            HStack(spacing: 8) {
                TextField("Channel ID", text: channelInputBinding, prompt: Text("C012ABCDEF, G012ABCDEF, or D012ABCDEF"))
                actionPicker(selection: $state.channelAction)
                addButton("Add channel override") { _ = state.addChannelOverride(in: &form, store: store) }
            }
            if !state.channelError.isEmpty {
                inlineError(state.channelError)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var workTypeOverridesEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Per-work-type overrides")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            defaultCaption(SlackDefaultModeEditorState.overridesStatusText(
                current: requests.workTypes,
                defaultMap: SlackDefaultModeEditorState.coreDefaultRequestPolicy.workTypes
            ))
            ForEach(sortedWorkTypeKeys, id: \.self) { key in
                let label = SlackDefaultModeEditorState.workTypeRowLabel(for: key)
                overrideRow(
                    id: key,
                    label: label,
                    monospaced: false,
                    selection: Binding(
                        get: { requests.workTypes[key] ?? .todo },
                        set: { _ = state.setWorkTypeOverrideAction(key: key, action: $0, in: &form, store: store) }
                    ),
                    onRemove: { _ = state.removeWorkTypeOverride(key: key, in: &form, store: store) }
                )
            }
            HStack(spacing: 8) {
                Picker("Work type", selection: $state.selectedWorkType) {
                    ForEach(SlackWorkType.allCases, id: \.self) { workType in
                        Text(SlackDefaultModeEditorState.workTypeLabel(workType)).tag(workType)
                    }
                }
                .labelsHidden()
                actionPicker(selection: $state.workTypeAction)
                addButton("Add work type override") { _ = state.addWorkTypeOverride(in: &form, store: store) }
            }
        }
        .padding(.vertical, 2)
    }

    private var sortedWorkTypeKeys: [String] {
        let map = requests.workTypes
        let knownOrder = SlackWorkType.allCases.map(\.rawValue).filter { map[$0] != nil }
        let extra = map.keys.filter { SlackWorkType(rawValue: $0) == nil }.sorted()
        return knownOrder + extra
    }

    private func overrideRow(
        id: String,
        label: String,
        monospaced: Bool,
        selection: Binding<SlackRequestPolicy.Action>,
        onRemove: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: label)
                .font(monospaced ? .caption.monospaced() : .caption)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            actionPicker(selection: selection)
            Button("Remove", role: .destructive, action: onRemove)
                .buttonStyle(.link)
                .foregroundStyle(.red)
                .font(.caption)
                .accessibilityLabel("Remove override for \(label)")
        }
    }

    private func addButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button("Add", action: action)
            .buttonStyle(.link)
            .font(.caption.weight(.medium))
            .accessibilityLabel(label)
            .fixedSize()
    }

    private func actionPicker(selection: Binding<SlackRequestPolicy.Action>) -> some View {
        Picker("Action", selection: selection) {
            ForEach(SlackRequestPolicy.Action.allCases, id: \.self) { action in
                Text(SlackDefaultModeEditorState.actionLabel(action)).tag(action)
            }
        }
        .labelsHidden()
        .frame(width: 170)
    }

    private var personInputBinding: Binding<String> {
        Binding(
            get: { state.personInput },
            set: {
                state.personInput = $0
                state.personError = ""
            }
        )
    }

    private var channelInputBinding: Binding<String> {
        Binding(
            get: { state.channelInput },
            set: {
                state.channelInput = $0
                state.channelError = ""
            }
        )
    }

    private func defaultCaption(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    private func inlineError(_ text: String) -> some View {
        Text(verbatim: text).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }
}
