import DoriDockCore
import SwiftUI

struct ViewsSection: View {
    @Binding var form: ProfileForm
    @Binding var baselineOwnerMention: SlackOwnerMention
    @Binding var state: ViewsEditorState
    let savedProfile: DoriProfile?
    let store: BlocksProfileStore?
    let presentsModals: Bool

    init(
        form: Binding<ProfileForm>,
        baselineOwnerMention: Binding<SlackOwnerMention>,
        state: Binding<ViewsEditorState>,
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

    private var blocks: DockBlocks {
        savedProfile?.blocks ?? form.blocks ?? DockBlocks()
    }

    private var views: [DockView] {
        blocks.effectiveViews
    }

    var body: some View {
        Section("Views") {
            ForEach(Array(views.enumerated()), id: \.element.id) { index, view in
                viewRow(view, index: index, total: views.count)
            }
            HStack {
                Button("Add View") { state.beginAdding() }
                    .accessibilityIdentifier("add-view")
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
                ViewEditorSheet(
                    draft: draftBinding,
                    customStatuses: blocks.statuses,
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

    private var activeDraftBinding: Binding<ViewEditorDraft>? {
        guard state.activeDraft != nil else { return nil }
        return Binding(
            get: { state.activeDraft ?? .blank() },
            set: { state.activeDraft = $0 }
        )
    }

    @ViewBuilder
    private func viewRow(_ view: DockView, index: Int, total: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 8) {
                Text(verbatim: view.name)
                    .font(.subheadline.weight(.medium))
                    .textSelection(.enabled)
                Spacer(minLength: 8)
                Button {
                    _ = state.moveView(
                        id: view.id, offset: -1, in: &form, baselineOwnerMention: &baselineOwnerMention, store: store
                    )
                } label: {
                    Label("Move Up", systemImage: "arrow.up")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .disabled(index == 0)
                .accessibilityLabel("Move \(view.name) up")
                Button {
                    _ = state.moveView(
                        id: view.id, offset: 1, in: &form, baselineOwnerMention: &baselineOwnerMention, store: store
                    )
                } label: {
                    Label("Move Down", systemImage: "arrow.down")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .disabled(index >= total - 1)
                .accessibilityLabel("Move \(view.name) down")
                Button {
                    state.beginEditing(view)
                } label: {
                    Label("Edit…", systemImage: "pencil")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.link)
                .accessibilityIdentifier("edit-view-\(view.id)")
                .fixedSize()
                Button(role: .destructive) {
                    _ = state.deleteView(
                        id: view.id, in: &form, baselineOwnerMention: &baselineOwnerMention, store: store
                    )
                } label: {
                    Label("Delete", systemImage: "trash")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.link)
                .foregroundStyle(.red)
                .accessibilityIdentifier("delete-view-\(view.id)")
                .fixedSize()
            }
            Text(verbatim: ViewsEditorState.filterSummary(for: view, statuses: blocks.statuses))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.vertical, 3)
    }
}

struct ViewEditorSheet: View {
    @Binding var draft: ViewEditorDraft
    let customStatuses: [CustomStatus]
    let onCancel: () -> Void
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(draft.isNew ? "Add View" : "Edit View") {
                    TextField("Name", text: $draft.view.name, prompt: Text("View name"))
                    TextField("Group by label prefix", text: $draft.groupByText, prompt: Text("Optional, e.g. repo:"))
                }
                Section("Filter") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Placement").font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 16) {
                            ForEach(ThreadPlacement.allCases, id: \.self) { placement in
                                Toggle(ViewsEditorState.placementLabel(placement), isOn: setBinding($draft.placements, item: placement))
                                    .toggleStyle(.checkbox)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Status").font(.caption).foregroundStyle(.secondary)
                        ForEach(ThreadStatus.allCases, id: \.self) { status in
                            Toggle(ViewsEditorState.builtinStatusLabel(status), isOn: setBinding($draft.statuses, item: status.rawValue))
                                .toggleStyle(.checkbox)
                        }
                        ForEach(customStatuses) { custom in
                            Toggle(custom.name, isOn: setBinding($draft.statuses, item: "custom:" + custom.id))
                                .toggleStyle(.checkbox)
                        }
                        ForEach(draft.removedStatusKeys(customStatuses: customStatuses), id: \.self) { key in
                            Toggle("Removed status", isOn: setBinding($draft.statuses, item: key))
                                .toggleStyle(.checkbox)
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Source").font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 16) {
                            ForEach(DockSource.allCases, id: \.self) { source in
                                Toggle(ViewsEditorState.sourceLabel(source), isOn: setBinding($draft.sources, item: source))
                                    .toggleStyle(.checkbox)
                            }
                        }
                    }
                    TextField("Labels", text: $draft.labelsText, prompt: Text("Optional, e.g. repo: or channel:dev"))
                    TextField("Last N days", text: $draft.lastDaysText, prompt: Text("Optional, e.g. 7"))
                }
            }
            .formStyle(.grouped)
            .onChange(of: draft.view.name) { _, _ in draft.errorMessage = "" }
            .onChange(of: draft.labelsText) { _, _ in draft.errorMessage = "" }
            .onChange(of: draft.lastDaysText) { _, _ in draft.errorMessage = "" }
            .onChange(of: draft.groupByText) { _, _ in draft.errorMessage = "" }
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
        .frame(width: 480, height: 600)
    }

    private func setBinding<Element: Hashable>(_ set: Binding<Set<Element>>, item: Element) -> Binding<Bool> {
        Binding(
            get: { set.wrappedValue.contains(item) },
            set: { included in
                if included { set.wrappedValue.insert(item) }
                else { set.wrappedValue.remove(item) }
            }
        )
    }
}
