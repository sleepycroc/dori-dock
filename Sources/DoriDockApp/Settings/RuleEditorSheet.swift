import DoriDockCore
import SwiftUI

struct RuleEditorSheet: View {
    @Binding var draft: RuleEditorDraft
    let onCancel: () -> Void
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(draft.isNew ? "Add Rule" : "Edit Rule") {
                    TextField("Name", text: $draft.rule.name, prompt: Text("Optional; defaults to event kind"))
                    Picker("When", selection: whenBinding) {
                        ForEach(DockEventKind.allCases, id: \.self) { kind in
                            Text(verbatim: kind.rawValue).tag(kind)
                        }
                    }
                    TextField("Senders", text: $draft.sendersText, prompt: Text("Optional, e.g. U012ABC, octocat"))
                    TextField("Origins", text: $draft.originsText, prompt: Text("Optional, e.g. C012ABC or owner/repo"))
                    Picker("Requester", selection: $draft.requesterChoice) {
                        ForEach(RuleRequesterChoice.allCases, id: \.self) { choice in
                            Text(RulesEditorState.requesterLabel(choice)).tag(choice)
                        }
                    }
                    Picker("Action", selection: $draft.rule.action) {
                        ForEach(DockRuleAction.allCases, id: \.self) { action in
                            Text(RulesEditorState.actionLabel(action.rawValue)).tag(action)
                        }
                    }
                    Picker("Placement", selection: $draft.rule.placement) {
                        ForEach(DockPlacement.allCases, id: \.self) { placement in
                            Text(RulesEditorState.placementLabel(placement)).tag(placement)
                        }
                    }
                    doesEditor
                }
            }
            .formStyle(.grouped)
            .onChange(of: draft.rule) { _, _ in draft.errorMessage = "" }
            .onChange(of: draft.sendersText) { _, _ in draft.errorMessage = "" }
            .onChange(of: draft.originsText) { _, _ in draft.errorMessage = "" }
            .onChange(of: draft.doesInput) { _, _ in draft.errorMessage = "" }
            Divider()
            HStack {
                if !draft.errorMessage.isEmpty {
                    Text(verbatim: draft.errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                Spacer()
                Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction)
                Button(draft.isNew ? "Add" : "Done", action: onDone).keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 500, height: 480)
    }

    private var whenBinding: Binding<DockEventKind> {
        Binding(
            get: { draft.rule.when },
            set: { next in
                let wasGitHub = draft.rule.when.rawValue.hasPrefix("github.")
                let isGitHub = next.rawValue.hasPrefix("github.")
                draft.rule.when = next
                if draft.isNew && wasGitHub != isGitHub {
                    draft.rule.placement = isGitHub ? .newConversation : .slackDori
                }
            }
        )
    }

    private var doesEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Does")
                Spacer()
                Text("\(draft.doesInput.count)/\(RuleEditorDraft.maxDoesLength)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            TextField(
                "Does",
                text: Binding(
                    get: { draft.doesInput },
                    set: { draft.doesInput = RuleEditorDraft.clampDoes($0) }
                ),
                prompt: Text("What Dori should do (optional)"),
                axis: .vertical
            )
            .labelsHidden()
            .lineLimit(3...6)
        }
        .padding(.vertical, 2)
    }
}
