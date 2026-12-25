import AppKit
import AVKit
import DoriDockCore
import SwiftUI

struct FileToken: View {
    let file: FileReference
    @State private var overToken = false
    @State private var overPreview = false
    @State private var preview = false
    @State private var expanded = false

    private var url: URL { URL(fileURLWithPath: file.path, isDirectory: false) }

    var body: some View {
        if file.kind == .file {
            link
        } else {
            link
                .onHover { overToken = $0 }
                .task(id: overToken || overPreview) {
                    do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                    preview = !expanded && (overToken || overPreview)
                }
                .popover(isPresented: $preview) {
                    Button {
                        preview = false
                        expanded = true
                    } label: {
                        MediaPreview(url: url, kind: file.kind, expanded: false)
                            .frame(width: 320, height: 240)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Enlarge \(url.lastPathComponent)")
                    .onHover { overPreview = $0 }
                    .onDisappear { overPreview = false }
                }
                .sheet(isPresented: $expanded) {
                    ExpandedMedia(url: url, kind: file.kind)
                }
        }
    }

    private var link: some View {
        Button {
            preview = false
            NSWorkspace.shared.open(url)
        } label: {
            Text(file.token).underline().fontWeight(.medium)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open \(url.lastPathComponent)")
    }
}

struct ExpandedMedia: View {
    let url: URL
    let kind: AttachmentKind
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack {
            MediaPreview(url: url, kind: kind, expanded: true)
                .frame(minWidth: 480, idealWidth: 900, minHeight: 320, idealHeight: 640)
            Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .padding()
    }
}

struct MediaPreview: View {
    let url: URL
    let kind: AttachmentKind
    let expanded: Bool
    @State private var image: CGImage?
    @State private var player: AVPlayer?
    @State private var failed = false

    var body: some View {
        Group {
            if let player {
                VideoPlayer(player: player)
            } else if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .overlay {
                        if kind == .video {
                            Image(systemName: "play.circle.fill").font(.largeTitle).foregroundStyle(.white)
                        }
                    }
            } else if failed {
                Text("Preview unavailable")
            } else {
                ProgressView()
            }
        }
        .task(id: url) { await load() }
        .onDisappear { player?.pause() }
    }

    private func load() async {
        switch kind {
        case .video where expanded:
            let video = AVPlayer(url: url)
            video.pause()
            player = video
        case .video:
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 640, height: 480)
            do {
                image = try await generator.image(at: .zero).image
            } catch {
                failed = true
            }
        case .image:
            image = await Task.detached { [url] in
                NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            }.value
            failed = image == nil
        case .file:
            failed = true
        }
    }
}
