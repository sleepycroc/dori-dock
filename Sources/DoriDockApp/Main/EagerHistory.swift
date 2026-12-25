import DoriDockCore
import SwiftUI

/// A history short enough to lay out whole.
///
/// Every row then has its real frame, so one request puts the newest message at the bottom, with nothing to
/// estimate and nothing to correct afterwards.
struct EagerHistory: View {
    let profile: DoriProfile
    let messages: [DockMessage]
    let compact: Bool

    /// The longest thread that is laid out whole. A new lazy history reaches the newest row of a thread this short
    /// only by paging through every row, which takes as long as laying them all out.
    private static let longest = HistoryLanding.reach + 2
    /// The most lines of text that are laid out in one pass. A row costs more per line the longer it is, and
    /// this much text in a few long rows takes up to 0.4 seconds at the panel's width.
    private static let budget = 300

    /// Whether `messages` are few and short enough to lay out whole.
    static func fits(_ messages: [DockMessage]) -> Bool {
        guard messages.count <= longest else { return false }
        var lines = 0
        for message in messages {
            lines += message.text.utf8.reduce(1) { $1 == UInt8(ascii: "\n") ? $0 + 1 : $0 }
            if lines > budget { return false }
        }
        return true
    }

    var body: some View {
        let padding: CGFloat = compact ? 12 : 20
        let newest = messages.last?.id
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: compact ? 10 : 14) {
                    ForEach(messages) { message in
                        MessageRow(profile: profile, message: message, compact: compact)
                            .equatable()
                            // The newest row carries the bottom padding, so its own end is the end of the history.
                            .padding(.bottom, message.id == newest ? padding : 0)
                            .id(message.id)
                    }
                }
                // A stack with no rows has no width, and the scroll view would shrink to it.
                .frame(maxWidth: .infinity)
                .padding([.horizontal, .top], padding)
                .padding(.bottom, messages.isEmpty ? padding : 0)
            }
            .onChange(of: newest, initial: true) { _, newest in
                if let newest { proxy.scrollTo(newest, anchor: .bottom) }
            }
        }
        .id(messages.first?.threadId)
    }
}
