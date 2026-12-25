import AppKit
import DoriDockCore
import UniformTypeIdentifiers

extension ComposerNSTextView {
    func insertAttachments(from board: NSPasteboard) -> Bool {
        do {
            let files = try ComposerPasteboard.attachments(from: board)
            if files.isEmpty {
                guard let text = board.string(forType: .string), text.contains(MessageDraft.marker) else { return false }
                let plain = text.replacingOccurrences(of: MessageDraft.marker, with: "")
                if !plain.isEmpty { insertText(plain, replacementRange: selectedRange()) }
                return true
            }
            insertAttachments(files)
        } catch {
            onError?("Could not save the pasted image: \(error.localizedDescription)")
        }
        return true
    }
}

@MainActor
enum ComposerPasteboard {
    static func attachments(from board: NSPasteboard) throws -> [PendingAttachment] {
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
        if let png = board.data(forType: .png) { return [try .pastedImage(png)] }
        guard let type = board.types?.first(where: { UTType($0.rawValue)?.conforms(to: .image) == true }),
              let data = board.data(forType: type),
              let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) else { return [] }
        return [try .pastedImage(png)]
    }

    static func droppedFiles(_ providers: [NSItemProvider]) async -> [URL] {
        var files: [URL] = []
        for provider in providers {
            let data: Data? = await withCheckedContinuation { continuation in
                provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                    continuation.resume(returning: data)
                }
            }
            if let data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL {
                files.append(url)
            }
        }
        return files
    }
}
