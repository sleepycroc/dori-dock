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

    private func service() throws -> ThreadService {
        let profile = DoriProfile(id: "work", name: "Work", workingDirectory: root.path)
        return try ThreadService(profile: profile, paths: paths)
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

    func testFailedDeliveryRemovesOnlyThisSendsCopies() throws {
        let app = try service()
        let store = try AttachmentStore(paths: paths, profileId: "work")
        let previous = try store.importImageData(bytes, suggestedName: "previous.png")
        try FileManager.default.createDirectory(at: paths.inboundFile("work"), withIntermediateDirectories: false)
        XCTAssertThrowsError(try app.send(text: "look", source: .text, attachments: [.file(previous), .image(bytes)])) {
            XCTAssertTrue($0 is InboundError)
        }
        let folders = try FileManager.default.contentsOfDirectory(atPath: paths.attachmentsDirectory("work").path)
        XCTAssertEqual(folders, [previous.deletingLastPathComponent().lastPathComponent])
        XCTAssertEqual(try Data(contentsOf: previous), bytes)
    }

    func testPartialImportRollsBackBeforeWritingInbound() throws {
        let app = try service()
        XCTAssertThrowsError(try app.send(text: "", source: .text, attachments: [.image(bytes), .file(root)]))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: paths.attachmentsDirectory("work").path), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.inboundFile("work").path))
    }
}
