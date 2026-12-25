import DoriDockCore
import Foundation
import XCTest

final class MessageFilesTests: XCTestCase {
    func testSpacedPathBeforeCommaAndAnotherFileWinsOverItsPrefix() {
        let files: Set = ["/home/Road Map", "/clip.mp4"]
        for existing in [files, files.union(["/home/Road"])] {
            let parts = MessageFiles.segments(
                in: "See /home/Road Map, /clip.mp4", home: "/home", fileExists: existing.contains
            )
            guard parts.count == 4, case .file(let map) = parts[1], case .file(let clip) = parts[3] else {
                return XCTFail("Expected two files separated by a comma, got \(parts)")
            }
            XCTAssertEqual(parts[0], .text("See "))
            XCTAssertEqual(parts[2], .text(", "))
            XCTAssertEqual([map.path, clip.path], ["/home/Road Map", "/clip.mp4"])
            XCTAssertEqual([map.token, clip.token], ["[file1]", "[video1]"])
        }
    }

    func testCommasWithinImageNameDoNotExhaustLookups() {
        let path = "/home/April, May, June, July, August, September.png"
        let files: Set = [path]
        let parts = MessageFiles.segments(in: path, home: "/home", fileExists: files.contains)
        guard parts.count == 1, case .file(let image) = parts.first else {
            return XCTFail("Expected one image, got \(parts)")
        }
        XCTAssertEqual(image.path, path)
        XCTAssertEqual(image.token, "[image1]")
    }

    func testTenThousandWordsExerciseAllNineEndsAndThreeRemovals() {
        let files = Set<String>()
        let starts = 1_000
        let longest = "/missing...." + String(repeating: " word....", count: 8)
        let chunk = longest + " word.... "
        let line = String(repeating: chunk, count: starts)
        var lookups = 0
        var triedLongest = false
        let parts = MessageFiles.segments(in: line, home: "/home") { path in
            lookups += 1
            if path == longest { triedLongest = true }
            return files.contains(path)
        }
        XCTAssertEqual(parts, [.text(line)])
        XCTAssertTrue(triedLongest)
        XCTAssertLessThanOrEqual(lookups, 9 * 4 * starts)
    }

    func testMissingPathsOn56KiBLineStopAfterThreeRemovals() {
        let files = Set<String>()
        let chunk = "/missing......  "
        let starts = 56 * 1024 / chunk.utf8.count
        let line = String(repeating: chunk, count: starts)
        var lookups = 0
        let parts = MessageFiles.segments(in: line, home: "/home") { path in
            lookups += 1
            return files.contains(path)
        }
        XCTAssertEqual(parts, [.text(line)])
        XCTAssertLessThanOrEqual(lookups, 4 * starts)
    }

    func testAdjacentWrappedFilesKeepBothTokens() {
        for text in ["[a](/x.png)[b](/y.png)", "</x.png></y.png>"] {
            let parts = MessageFiles.segments(in: text, home: "/home") { ["/x.png", "/y.png"].contains($0) }
            guard parts.count == 2, case .file(let first) = parts.first, case .file(let second) = parts.last else {
                XCTFail("Expected two adjacent files, got \(parts)")
                continue
            }
            XCTAssertEqual([first.path, second.path], ["/x.png", "/y.png"])
            XCTAssertEqual([first.token, second.token], ["[image1]", "[image2]"])
        }
    }

    func testPunctuationKeepsTheLongestExistingFilename() {
        let files = ["/home/a (1).png", "/home/wow!", "/home/wow"]
        for (prefix, path, suffix) in [
            ("(see ", files[0], ")."), ("Open ", files[1], ""), ("Open ", files[1], ".)")
        ] {
            let parts = MessageFiles.segments(in: prefix + path + suffix, home: "/home", fileExists: files.contains)
            guard case .file(let file) = parts.dropFirst().first else {
                XCTFail("Missing file in \(parts)")
                continue
            }
            XCTAssertEqual(file.path, path)
            XCTAssertEqual(parts.first, .text(prefix))
            XCTAssertEqual(Array(parts.dropFirst(2)), suffix.isEmpty ? [] : [.text(suffix)])
        }
    }

    func testNextPathDoesNotHidePunctuatedSpacedFilename() {
        let files = ["/home/a (1).png", "/home/wow!", "/home/wow"]
        let parts = MessageFiles.segments(in: "(see /home/a (1).png). /home/wow!", home: "/home", fileExists: files.contains)
        guard case .file(let first) = parts.dropFirst().first, case .file(let second) = parts.last else {
            return XCTFail("Missing file in \(parts)")
        }
        XCTAssertEqual(first.path, files[0])
        XCTAssertEqual(second.path, files[1])
    }

    func testLongLineBoundsLookupsPerPathStart() {
        let starts = 10
        for (prefix, firstWordVariants) in [("/missing ", 1), ("/missing... ", 4)] {
            let chunk = prefix + String(repeating: "word ", count: 999)
            let line = String(repeating: chunk, count: starts)
            var lookups = 0
            let parts = MessageFiles.segments(in: line, home: "/home") { _ in
                lookups += 1
                return false
            }
            XCTAssertEqual(parts, [.text(line)])
            XCTAssertLessThanOrEqual(lookups, (firstWordVariants + 8) * starts)
        }
    }

    func testOversizedUTF8CandidatesNeverReachTheFilesystem() {
        let long = String(repeating: "é", count: 512)
        let line = "/ok \(long) /\(long) `~/\(long)`"
        var checked: [String] = []
        let parts = MessageFiles.segments(in: line, home: "/home") { path in
            checked.append(path)
            return path == "/ok"
        }
        XCTAssertEqual(checked.map { $0.utf8.count }, [3])
        guard case .file(let file) = parts.first else { return XCTFail("Missing short fallback") }
        XCTAssertEqual(file.path, "/ok")
    }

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

    func testMissingPathsOnlyTryExtraVariantsForPunctuatedEnds() {
        let line = "/one two... /three four! ~/five six."
        var lookups = 0
        let parts = MessageFiles.segments(in: line, home: "/home") { _ in
            lookups += 1
            return false
        }
        XCTAssertEqual(parts, [.text(line)])
        // Each start has one raw first word, then a word ending in "...", "!" or ".".
        XCTAssertLessThanOrEqual(lookups, (1 + 4) + (1 + 2) + (1 + 2))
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
