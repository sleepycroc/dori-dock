import CoreGraphics

/// What `HistoryVisibilityTests` puts a conversation through.
extension HistoryVisibilityTests {
    /// Which messages of a thread are long.
    enum Shape {
        /// 65 lines in every seventh message from the second, 15 in every seventh from the fifth.
        case mixed
        /// 65 lines in every third message from the second.
        case everyThird
        /// 65 lines in every seventh message from the seventh, so the thread starts with six short ones.
        case shortStart
    }

    enum Scenario: Hashable, CaseIterable {
        case append, scroll, resize, height, deepWidth, tallFirst, seam, returnToEnd
        /// Opens a thread of this shape and length, then switches to another one like it.
        case switched(Shape, Int)
        /// Opens a short thread and adds to it until it is no longer laid out whole.
        case shortAppend
        /// Switches from a short thread to a long one and back.
        case crossSwitch
        /// Scrolls up in a short thread, then changes the window's width and its height.
        case shortResize
        /// Returns to the end of a long thread, then scrolls back up after this many layout passes.
        case reverseAtEnd(Int)
        /// Switches to a thread of this shape and length, gets a reply there, then scrolls up past rows the history
        /// has not measured yet.
        case climbed(Shape, Int)
        /// Scrolls up in a thread whose lines wrap in the panel, then widens the window so that they no longer do.
        case rewrapped

        static let allCases: [Scenario] = [
            .append, .scroll, .resize, .height, .deepWidth, .tallFirst, .seam, .returnToEnd, .shortAppend, .crossSwitch,
            .shortResize, .reverseAtEnd(2), .reverseAtEnd(3), .climbed(.shortStart, 19), .rewrapped,
        ] + [12, 13, 14, 15, 18, 20, 25].map { .switched(.mixed, $0) } + [16, 19].map { .switched(.everyThird, $0) }
            + [17, 18, 21].map { .switched(.shortStart, $0) }

        var moves: Int {
            switch self {
            case .append, .switched, .shortAppend, .crossSwitch, .rewrapped, .climbed: 0
            case .returnToEnd, .reverseAtEnd: 15
            case .scroll: 40
            case .resize, .height, .shortResize: 3
            case .deepWidth: 28
            case .tallFirst: 12
            case .seam: 80
            }
        }

        var counts: ClosedRange<Int> {
            switch self {
            case .tallFirst: 110...112
            case .seam: 300...301
            case .switched(_, let count), .climbed(_, let count): count...count
            case .rewrapped: 18...18
            case .shortAppend: 13...15
            case .crossSwitch, .shortResize: 12...12
            case .returnToEnd, .reverseAtEnd: 98...98
            case .append, .scroll, .resize, .height, .deepWidth: 98...101
            }
        }

        /// The sizes the window takes in turn, each followed by a return to `size`.
        func resizes(of size: CGSize) -> [CGSize] {
            let wider = CGSize(width: size.width + 100, height: size.height)
            let lower = CGSize(width: size.width, height: size.height - 16)
            return switch self {
            case .resize: [wider]
            case .height: [lower]
            case .shortResize: [wider, lower]
            case .deepWidth: [CGSize(width: size.width + 5, height: size.height)]
            case .append, .scroll, .tallFirst, .seam, .returnToEnd, .switched, .shortAppend, .crossSwitch,
                 .reverseAtEnd, .climbed, .rewrapped: []
            }
        }

        /// How many lines the message at `index` has.
        func lines(at index: Int) -> Int {
            switch self {
            case .tallFirst: index == 0 ? 32 : 1
            case .switched(.everyThird, _), .climbed(.everyThird, _): index % 3 == 1 ? 65 : 1
            case .switched(.shortStart, _), .climbed(.shortStart, _): index % 7 == 6 ? 65 : 1
            case .append, .scroll, .resize, .height, .deepWidth, .seam, .returnToEnd, .switched(.mixed, _), .shortAppend,
                 .crossSwitch, .shortResize, .reverseAtEnd, .climbed(.mixed, _), .rewrapped:
                index % 7 == 1 ? 65 : (index % 7 == 4 ? 15 : 1)
            }
        }

        /// How many layout passes a return to the end gets before the reader scrolls back up.
        var reversal: Int? {
            if case .reverseAtEnd(let passes) = self { passes } else { nil }
        }

        /// How many messages the thread that the test switches to at the end has.
        var otherCount: Int {
            switch self {
            case .crossSwitch: 98
            case .climbed: counts.lowerBound + 1
            case .append, .scroll, .resize, .height, .deepWidth, .tallFirst, .seam, .returnToEnd, .switched, .shortAppend,
                 .shortResize, .reverseAtEnd, .rewrapped:
                counts.lowerBound
            }
        }

        /// Whether the last message of that thread arrives only after the switch.
        var replies: Bool {
            if case .climbed = self { true } else { false }
        }
    }
}
