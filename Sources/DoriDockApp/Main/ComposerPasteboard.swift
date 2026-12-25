import AppKit
import DoriDockCore
import UniformTypeIdentifiers

@MainActor
enum ComposerPasteboard {
    static func attachments(from board: NSPasteboard) -> [PendingAttachment] {
        // Finder can advertise both the file and a rendering of it. Prefer the original.
        if board.availableType(from: [.fileURL]) != nil,
           let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            return urls.map(PendingAttachment.file)
        }
        // A copied text selection can also include an image of the selection.
        if board.availableType(from: [.string]) != nil,
           let text = board.string(forType: .string), !text.isEmpty {
            return []
        }
        if let png = board.data(forType: .png) { return [.image(png)] }
        guard let type = board.types?.first(where: { UTType($0.rawValue)?.conforms(to: .image) == true }),
              let data = board.data(forType: type),
              let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) else { return [] }
        return [.image(png)]
    }

    static func droppedFiles(_ providers: [NSItemProvider]) async -> [PendingAttachment] {
        var files: [PendingAttachment] = []
        for provider in providers {
            let data: Data? = await withCheckedContinuation { continuation in
                provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                    continuation.resume(returning: data)
                }
            }
            if let data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL {
                files.append(.file(url))
            }
        }
        return files
    }
}
