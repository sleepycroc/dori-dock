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
    var requesterName: String? = nil
    let openURL: (URL) -> Void

    /// The longest thread that is laid out whole.
    private static let longest = 14
    /// Limits the number of lines laid out in one pass so even a few messages with many short lines stay cheap.
    private static let lineBudget = 300
    /// Limits total UTF-8 bytes across the thread. Multibyte scripts such as Korean count more,
    /// reflecting their higher layout cost. The 16 KiB limit keeps the short-thread fixtures from #71 eager.
    private static let byteBudget = 16 * 1024

    /// Whether `messages` are few and short enough to lay out whole.
    static func fits(_ messages: [DockMessage]) -> Bool {
        guard messages.count <= longest else { return false }
        var lines = 0
        var bytes = 0
        for message in messages {
            bytes += message.text.utf8.count
            if bytes > byteBudget { return false }
            lines += message.text.utf8.reduce(1) { $1 == UInt8(ascii: "\n") ? $0 + 1 : $0 }
            if lines > lineBudget { return false }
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
                        MessageRow(profile: profile, message: message, compact: compact,
                                   requesterName: requesterName, openURL: openURL)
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
                .background { HistoryDragSurface() }
            }
            .onChange(of: newest, initial: true) { _, newest in
                if let newest { proxy.scrollTo(newest, anchor: .bottom) }
            }
        }
    }
}
