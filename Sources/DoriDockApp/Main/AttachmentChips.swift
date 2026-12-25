import DoriDockCore
import SwiftUI

struct AttachmentChips: View {
    @Binding var attachments: [PendingAttachment]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(attachments.indices, id: \.self) { index in
                    chip(attachments[index].name, at: index)
                }
            }
        }
        .scrollIndicators(.hidden)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func chip(_ name: String, at index: Int) -> some View {
        HStack(spacing: 4) {
            Text(verbatim: name)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 160)
            Button {
                attachments.remove(at: index)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(name)")
            .help("Remove \(name)")
        }
        .font(.caption)
        .padding(.leading, 10)
        .background(.secondary.opacity(0.12), in: Capsule())
        .help(name)
    }
}
