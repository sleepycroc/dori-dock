import DoriDockCore
import Foundation
import XCTest

final class AttachmentStoreTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var paths: DockPaths { DockPaths(environment: ["DORI_DOCK_HOME": root.path]) }
    private let bytes = Data([0, 1, 2, 3])

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    func testImportPreservesSourceBytesAndNameInUniqueProfileFolder() throws {
        let store = try AttachmentStore(paths: paths, profileId: "work")
        let source = root.appendingPathComponent("project notes.pdf")
        try bytes.write(to: source)
        let copy = try store.importFile(at: source)
        let folder = copy.deletingLastPathComponent()
        XCTAssertNotNil(UUID(uuidString: folder.lastPathComponent))
        XCTAssertEqual(folder.deletingLastPathComponent().path, root.path + "/work/attachments")
        XCTAssertEqual(copy.lastPathComponent, "project notes.pdf")
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testPastedImageStaysInProfileEvenWithASuggestedPath() throws {
        let store = try AttachmentStore(paths: paths, profileId: "work")
        let copy = try store.importImageData(bytes, suggestedName: "../../capture.png")
        XCTAssertEqual(copy.lastPathComponent, "capture.png")
        XCTAssertEqual(copy.deletingLastPathComponent().deletingLastPathComponent().path, root.path + "/work/attachments")
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
    }

    func testCompositionKeepsPathsOnSeparateLines() {
        let urls = ["a b.png", "c.mov"].map { root.appendingPathComponent($0) }
        let lines = "\(root.path)/a b.png\n\(root.path)/c.mov"
        XCTAssertEqual(AttachmentStore.messageText(typed: " look \n", attachments: urls), "look\n" + lines)
        XCTAssertEqual(AttachmentStore.messageText(typed: "\n", attachments: urls), lines)
        XCTAssertEqual(AttachmentStore.messageText(typed: " look ", attachments: []), "look")
    }

    func testInlineCopiesKeepSpacingAndRoundTripInTokenOrder() throws {
        let urls = ["one two.png", "clip.mov", "notes.pdf", "last.jpg"].map { root.appendingPathComponent($0) }
        for url in urls { try bytes.write(to: url) }
        let text = AttachmentStore.messageText(typed: " before\u{FFFC}\u{FFFC}after\n\u{FFFC}\t\u{FFFC} ",
                                               attachments: urls)
        XCTAssertEqual(text, " before <\(urls[0].path)> \(urls[1].path) after\n\(urls[2].path)\t\(urls[3].path) ")
        let files = MessageFiles.segments(in: text, home: root.path).compactMap { segment -> FileReference? in
            guard case .file(let file) = segment else { return nil }
            return file
        }
        XCTAssertEqual(files.map(\.path), urls.map(\.path))
        XCTAssertEqual(files.map(\.token), ["[image1]", "[video1]", "[file1]", "[image2]"])
    }

    private func service() throws -> ThreadService {
        let profile = DoriProfile(id: "work", name: "Work", workingDirectory: root.path)
        return try ThreadService(profile: profile, paths: paths)
    }

    func testWrapperConflictsInDataFolderKeepBothSentImagesInOrder() throws {
        let profile = DoriProfile(id: "work", name: "Work", workingDirectory: root.path)
        let images = [bytes, Data([7])]
        for (folder, quote) in [("Work > Inbox", "\""), ("Work > \"Inbox\"", "'"), ("Work > \"Inbox's\"", "`")] {
            let home = root.appendingPathComponent(folder)
            let paths = DockPaths(environment: ["DORI_DOCK_HOME": home.path])
            let app = try ThreadService(profile: profile, paths: paths)
            let id = try app.send(text: "\u{FFFC} \u{FFFC}", source: .text, attachments: images.map(PendingAttachment.image))
            let line = try String(contentsOf: paths.inboundFile("work"), encoding: .utf8)
            let json = try XCTUnwrap(line.components(separatedBy: " owner ").last)
            let text = try JSONDecoder().decode(String.self, from: Data(json.utf8))
            XCTAssertEqual(try app.store.messages(threadId: id).map(\.text), [text])
            let parts = MessageFiles.segments(in: text, home: home.path)
            guard parts.count == 3, case .file(let first) = parts[0], case .file(let last) = parts[2] else {
                XCTFail("Missing image tokens under \(folder)")
                continue
            }
            XCTAssertEqual([first.token, last.token], ["[image1]", "[image2]"])
            let copies = [first.path, last.path]
            XCTAssertEqual(text, copies.map { quote + $0 + quote }.joined(separator: " "))
            XCTAssertEqual(try copies.map { try Data(contentsOf: URL(fileURLWithPath: $0)) }, images)
        }
    }

    func testWrapperConflictsUseEncodedFileURLWhenEveryDelimiterOccurs() {
        let url = root.appendingPathComponent("Work > \"Inbox's\" `files`/photo.png")
        let text = AttachmentStore.messageText(typed: "\u{FFFC}", attachments: [url])
        XCTAssertEqual(text, url.absoluteString)
        let parts = MessageFiles.segments(in: text, home: root.path) { $0 == url.path }
        guard parts.count == 1, case .file(let file) = parts.first else { return XCTFail("Missing image token") }
        XCTAssertEqual(file.path, url.path)
        XCTAssertEqual(file.token, "[image1]")
    }

    func testAttachmentOnlySendDeliversCopiesAndRecordsTheSamePaths() throws {
        let app = try service()
        let source = root.appendingPathComponent("my file.pdf")
        try bytes.write(to: source)
        let id = try app.send(text: "", source: .text, attachments: [.file(source), .image(Data([7]))])
        let line = try String(contentsOf: paths.inboundFile("work"), encoding: .utf8)
        XCTAssertTrue(line.hasPrefix("INBOUND dock work \(id) "))
        let json = try XCTUnwrap(line.components(separatedBy: " owner ").last)
        let text = try JSONDecoder().decode(String.self, from: Data(json.utf8))
        XCTAssertEqual(try app.store.messages(threadId: id).map(\.text), [text])
        let copies = text.components(separatedBy: "\n").map { URL(fileURLWithPath: $0) }
        XCTAssertEqual(copies.map(\.lastPathComponent), ["my file.pdf", "pasted-image.png"])
        XCTAssertEqual(try copies.map { try Data(contentsOf: $0) }, [bytes, Data([7])])
        for copy in copies {
            XCTAssertTrue(copy.path.hasPrefix(root.path + "/work/attachments/"))
        }
        let segments = MessageFiles.segments(in: text, home: root.path)
        guard case .file(let first) = segments.first, case .file(let last) = segments.last else {
            return XCTFail("The sent copies did not render as files")
        }
        XCTAssertEqual([first.token, last.token], ["[file1]", "[image1]"])
    }

    func testAttachmentNameDoesNotOverrideTypedSkill() throws {
        let app = try service()
        let source = root.appendingPathComponent("wym.pdf")
        try bytes.write(to: source)
        try app.send(text: "wis please", source: .text, attachments: [.file(source)])
        let line = try String(contentsOf: paths.inboundFile("work"), encoding: .utf8)
        XCTAssertTrue(line.hasSuffix("wym.pdf\" skill=wis\n"))
    }

    func testInlineCopiesReachInboundAndHistoryWithoutSplittingTypedSkill() throws {
        let app = try service()
        let source = root.appendingPathComponent("wym.pdf")
        try bytes.write(to: source)
        let id = try app.send(text: "w\u{FFFC}is please\u{FFFC}!", source: .text,
                              attachments: [.file(source), .image(bytes)])
        let line = try String(contentsOf: paths.inboundFile("work"), encoding: .utf8)
        XCTAssertTrue(line.hasSuffix(" skill=wis\n"))
        let json = try XCTUnwrap(line.components(separatedBy: " owner ").last).dropLast(" skill=wis\n".count)
        let body = try JSONDecoder().decode(String.self, from: Data(json.utf8))
        XCTAssertEqual(try app.store.messages(threadId: id).map(\.text), [body])
        let parts = MessageFiles.segments(in: body, home: root.path)
        guard parts.count == 5, case .file(let first) = parts[1], case .file(let second) = parts[3] else {
            return XCTFail("Missing inline copies in \(body)")
        }
        XCTAssertEqual([parts[0], parts[2], parts[4]], [.text("w "), .text(" is please "), .text(" !")])
        XCTAssertTrue(first.path.hasSuffix("/wym.pdf"))
        XCTAssertTrue(second.path.hasSuffix("/pasted-image.png"))
    }

    func testClearingDraftReleasesPastedPNGButKeepsOriginalAndSentCopy() throws {
        let app = try service()
        let original = root.appendingPathComponent("keep.png")
        try bytes.write(to: original)
        var draft = MessageDraft()
        draft.text = "\u{FFFC}\u{FFFC}"
        draft.attachments = [try .pastedImage(bytes), .file(original)]
        let temporary = try XCTUnwrap(draft.attachments.first?.fileURL)
        let id = try app.send(text: draft.text, source: .text, attachments: draft.attachments)
        let text = try XCTUnwrap(app.store.messages(threadId: id).first?.text)
        guard case .file(let sent) = MessageFiles.segments(in: text, home: root.path).first else {
            return XCTFail("Missing pasted image in \(text)")
        }
        XCTAssertEqual(try Data(contentsOf: temporary), bytes)
        draft.cancel()
        XCTAssertFalse(FileManager.default.fileExists(atPath: temporary.path))
        XCTAssertEqual(try Data(contentsOf: original), bytes)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: sent.path)), bytes)
    }

    func testUnsafeNamesAreSanitizedOnlyOnCopiesAndKeepTokenOrder() throws {
        let app = try service()
        let source = root.appendingPathComponent("a >\"b.png")
        let clip = root.appendingPathComponent("<'`\t.mov")
        for url in [source, clip] { try bytes.write(to: url) }
        let id = try app.send(text: "see \u{FFFC} and \u{FFFC} then \u{FFFC}", source: .text,
                              attachments: [.file(source), .image(bytes), .file(clip)])
        let line = try String(contentsOf: paths.inboundFile("work"), encoding: .utf8)
        let json = try XCTUnwrap(line.components(separatedBy: " owner ").last)
        let text = try JSONDecoder().decode(String.self, from: Data(json.utf8))
        XCTAssertEqual(try app.store.messages(threadId: id).map(\.text), [text])
        let files = MessageFiles.segments(in: text, home: root.path).compactMap { segment -> FileReference? in
            guard case .file(let file) = segment else { return nil }
            return file
        }
        XCTAssertEqual(files.map(\.token), ["[image1]", "[image2]", "[video1]"])
        XCTAssertEqual(files.map { ($0.path as NSString).lastPathComponent }, ["a __b.png", "pasted-image.png", "____.mov"])
        let first = try XCTUnwrap(files.first)
        XCTAssertTrue(text.hasPrefix("see <\(first.path)> and "))
        XCTAssertTrue(first.path.hasPrefix(paths.attachmentsDirectory("work").path + "/"))
        for url in [source, clip] { XCTAssertEqual(try Data(contentsOf: url), bytes) }
    }

    func testUnsafeNamesWithLineBreaksKeepTheirExtension() throws {
        let store = try AttachmentStore(paths: paths, profileId: "work")
        let copy = try store.importImageData(bytes, suggestedName: "my\nimage\u{2028}.png")
        XCTAssertEqual(copy.lastPathComponent, "my_image_.png")
    }

    func testFailedDeliveryRemovesOnlyThisSendsCopies() throws {
        let app = try service()
        let store = try AttachmentStore(paths: paths, profileId: "work")
        let previous = try store.importImageData(bytes, suggestedName: "previous.png")
        try FileManager.default.createDirectory(at: paths.inboundFile("work"), withIntermediateDirectories: false)
        XCTAssertThrowsError(try app.send(text: "look", source: .text, attachments: [.file(previous), .image(bytes)])) {
            XCTAssertTrue($0 is InboundError)
        }
        let folders = try FileManager.default.contentsOfDirectory(atPath: paths.attachmentsDirectory("work").path)
        XCTAssertEqual(folders.sorted(), [".index.jsonl", previous.deletingLastPathComponent().lastPathComponent])
        XCTAssertEqual(try Data(contentsOf: previous), bytes)
    }

    func testPartialImportRollsBackBeforeWritingInbound() throws {
        let app = try service()
        XCTAssertThrowsError(try app.send(text: "", source: .text, attachments: [.image(bytes), .file(root)]))
        let remaining = try FileManager.default.contentsOfDirectory(atPath: paths.attachmentsDirectory("work").path)
        XCTAssertEqual(remaining, [".index.jsonl"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.inboundFile("work").path))
    }
}
