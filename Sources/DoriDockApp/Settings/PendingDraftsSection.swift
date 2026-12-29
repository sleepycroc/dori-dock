import DoriDockCore
import SwiftUI

struct PendingDraftsSection: View {
    let drafts: [BlockDraft]

    var body: some View {
        Section("Pending drafts") {
            if drafts.isEmpty {
                Text("No pending rule, view, or status drafts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(drafts) { draft in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "Draft \(draft.id): \(draft.summary)")
                            .font(.caption.monospaced())
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }
}
