import DoriDockCore
import SwiftUI

struct ConversationStrip: View {
    let controller: ConversationController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(label).font(.headline)
                Spacer()
                if case .confirming = controller.state {
                    Button("Undo", action: controller.cancel)
                        .buttonStyle(.borderedProminent)
                }
                Button("End", action: controller.cancel)
            }
            if !caption.isEmpty {
                Text(verbatim: caption)
                    .lineLimit(3)
                    .truncationMode(.head)
            }
        }
    }

    private var label: String {
        switch controller.state {
        case .listening: "Listening…"
        case .confirming: "Sending…"
        case .waiting: "Thinking…"
        case .speaking: "Speaking…"
        case .off, .ended: ""
        }
    }

    private var caption: String {
        if case .confirming(let text, _, _) = controller.state { return text }
        return controller.caption
    }
}
