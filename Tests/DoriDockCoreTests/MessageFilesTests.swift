import DoriDockCore
import Foundation
import XCTest

final class MessageFilesTests: XCTestCase {
    func testAudioUsesPlainFileTokensAndMoviesUseVideoTokens() {
        for ext in ["mp3", "m4a", "wav", "aiff", "mov", "mp4"] {
            let path = "/clip.\(ext)"
            let parts = MessageFiles.segments(in: path, home: "/home") { $0 == path }
            guard case .file(let file) = parts.first else { return XCTFail(path) }
            let movie = ext == "mov" || ext == "mp4"
            XCTAssertEqual(file.kind, movie ? .video : .file, path)
            XCTAssertEqual(file.token, movie ? "[video1]" : "[file1]", path)
        }
    }

    func testNumberingRestartsForEachKindAndMessage() {
        for _ in 0..<2 {
            let paths = ["/a.png", "/b.mov", "/c.pdf", "/d.jpg", "/e.mp4"]
            let parts = MessageFiles.segments(in: paths.joined(separator: " "), home: "/home", fileExists: paths.contains)
            let files = parts.compactMap { part -> FileReference? in
                guard case .file(let file) = part else { return nil }
                return file
            }
            XCTAssertEqual(files.map(\.kind), [.image, .video, .file, .image, .video])
            XCTAssertEqual(files.map(\.token), ["[image1]", "[video1]", "[file1]", "[image2]", "[video2]"])
        }
    }

    func testPathsWithSpacesAndSurroundingProse() throws {
        let path = "/home/a (1).png"
        for spelling in [
            path, "`~/a (1).png`", "\"\(path)\"", "'\(path)'", "<\(path)>", "(\(path))",
            "[label](\(path))", "![alt](\(path))", "file:///home/a%20(1).png",
        ] {
            let parts = MessageFiles.segments(in: "before\n\(spelling)\nafter", home: "/home") { $0 == path }
            XCTAssertEqual(parts.count, 3, spelling)
            XCTAssertEqual(parts.first, .text("before\n"))
            XCTAssertEqual(parts.last, .text("\nafter"))
            guard case .file(let file) = parts.dropFirst().first else { return XCTFail(spelling) }
            XCTAssertEqual(file.path, path)
        }
    }

    func testLongestUnquotedFileInProsePreservesFollowingText() {
        let path = "/home/My Shots/IMG 1.heic"
        for (spelling, suffix) in [
            (path, " for you"), ("~/My Shots/IMG 1.heic", "."), ("file:///home/My Shots/IMG 1.heic", ". Next")
        ] {
            let parts = MessageFiles.segments(in: "Saved it to \(spelling)\(suffix)", home: "/home") {
                $0 == "/home/My" || $0 == path
            }
            XCTAssertEqual(parts.first, .text("Saved it to "))
            XCTAssertEqual(parts.last, .text(suffix))
            guard case .file(let file) = parts.dropFirst().first else { return XCTFail(spelling) }
            XCTAssertEqual(file.path, path)
        }
    }

    func testShorterFileWinsWhenLongerCandidatesAreMissing() {
        let parts = MessageFiles.segments(in: "Open /home/My Notes now.", home: "/home") { $0 == "/home/My" }
        guard case .file(let file) = parts.dropFirst().first else { return XCTFail("Missing short path") }
        XCTAssertEqual(file.path, "/home/My")
        XCTAssertEqual(parts.last, .text(" Notes now."))
    }

    func testMissingPathsCostAtMostOneLookupPerWord() {
        let line = "/one two... /three four! ~/five six."
        var lookups = 0
        let parts = MessageFiles.segments(in: line, home: "/home") { _ in
            lookups += 1
            return false
        }
        XCTAssertEqual(parts, [.text(line)])
        XCTAssertLessThanOrEqual(lookups, 6)
    }

    func testTrailingPunctuationStaysInText() {
        let parts = MessageFiles.segments(in: "See ~/a.png.", home: "/home") { $0 == "/home/a.png" }
        XCTAssertEqual(parts.first, .text("See "))
        XCTAssertEqual(parts.last, .text("."))
        guard case .file(let file) = parts.dropFirst().first else { return XCTFail("Missing file") }
        XCTAssertEqual(file.path, "/home/a.png")
    }

    func testDirectoriesMissingFilesAndWebLinksStayText() {
        let home = FileManager.default.temporaryDirectory.path
        let text = "\(home)\n\(home)/\(UUID()).png and/or https://example.org/path"
        XCTAssertEqual(MessageFiles.segments(in: text, home: home), [.text(text)])
        let web = "[label](https://example.org/a) http://example.org/a"
        XCTAssertEqual(MessageFiles.segments(in: web, home: home) { _ in true }, [.text(web)])
    }
}
