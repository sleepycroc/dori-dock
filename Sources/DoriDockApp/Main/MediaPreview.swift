import AppKit
import AVKit
import DoriDockCore
import SwiftUI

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
