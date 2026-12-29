import DoriDockCore
import SwiftUI

struct PanelHistory: View {
    let profile: DoriProfile
    let controller: PanelController
    @State private var query = ""

    private var model: AppModel { controller.model }

    var body: some View {
        let matches = model.threads.filter { $0.matches(query, slack: model.slackThreads[$0.id]) }
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if model.profiles.count > 1 { ProfileMenu(profile: profile) }
                TextField("Search threads", text: $query)
                    .textFieldStyle(.roundedBorder)
            }
            .padding([.horizontal, .top], 12)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(matches) { thread in
                        Button {
                            controller.show(threadId: thread.id)
                        } label: {
                            ThreadRow(
                                thread: thread,
                                slack: model.slackThreads[thread.id],
                                slackVia: model.slackThreadRoutes[thread.id],
                                openTodoCount: model.slackOpenTodoCounts[thread.id, default: 0],
                                showsSlackBadge: true,
                                isSlackLinked: model.isSlackLinked(thread.id),
                                customStatusName: model.customStatusName(for: thread)
                            )
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(
                                    thread.id == model.selectedThreadId ? Color.accentColor.opacity(0.15) : .clear,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .overlay {
                if model.threads.isEmpty {
                    Text("No threads yet").foregroundStyle(.secondary)
                } else if matches.isEmpty {
                    Text("No threads match “\(query)”").foregroundStyle(.secondary)
                }
            }
        }
    }
}
