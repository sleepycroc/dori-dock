import CoreGraphics

/// What `HistoryVisibilityTests` puts a conversation through.
extension HistoryVisibilityTests {
    /// Which messages of a thread are long.
    enum Shape: Hashable {
        /// 65 lines in every seventh message from the second, 15 in every seventh from the fifth.
        case mixed
        /// 65 lines in every third message from the second.
        case everyThird
        /// This many lines in every seventh message from the seventh, so the thread starts with six short ones.
        case shortStart(Int)
        /// One line everywhere, but 65 two messages above the reply and 15 in the reply.
        case tallBeforeReply
        /// The mixed shape, but with 65 lines two messages above the reply and 33 in the reply.
        case mixedTallBeforeReply

        /// How many lines the message at `index` has in a thread that gets its reply at index `reply`.
        func lines(at index: Int, replyAt reply: Int) -> Int {
            switch self {
            case .mixed: index % 7 == 1 ? 65 : (index % 7 == 4 ? 15 : 1)
            case .everyThird: index % 3 == 1 ? 65 : 1
            case .shortStart(let lines): index % 7 == 6 ? lines : 1
            case .tallBeforeReply: index == reply - 2 ? 65 : (index == reply ? 15 : 1)
            case .mixedTallBeforeReply:
                index == reply - 2 ? 65 : (index == reply ? 33 : Shape.mixed.lines(at: index, replyAt: reply))
            }
        }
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
        /// Drags the scroller up a long thread in stages, each to a place the history has not laid out yet.
        case dragged

        static let allCases: [Scenario] = [
            .append, .scroll, .resize, .height, .deepWidth, .tallFirst, .seam, .returnToEnd, .shortAppend, .crossSwitch,
            .shortResize, .reverseAtEnd(2), .reverseAtEnd(3), .climbed(.shortStart(65), 19), .rewrapped, .dragged,
        ] + [12, 13, 14, 15, 18, 20, 25].map { .switched(.mixed, $0) } + [16, 19].map { .switched(.everyThird, $0) }
            + [17, 18, 21].map { .switched(.shortStart(65), $0) }
            + [.mixed, .tallBeforeReply, .mixedTallBeforeReply].map { .climbed($0, 18) }
            + [.climbed(.shortStart(5), 26)]

        var moves: Int {
            switch self {
            case .append, .switched, .shortAppend, .crossSwitch, .rewrapped, .climbed, .dragged: 0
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
            case .returnToEnd, .reverseAtEnd, .dragged: 98...98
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
                 .reverseAtEnd, .climbed, .rewrapped, .dragged: []
            }
        }

        /// How many lines the message at `index` has.
        func lines(at index: Int) -> Int {
            switch self {
            case .tallFirst: index == 0 ? 32 : 1
            case .switched(let shape, let count), .climbed(let shape, let count): shape.lines(at: index, replyAt: count)
            case .append, .scroll, .resize, .height, .deepWidth, .seam, .returnToEnd, .shortAppend, .crossSwitch,
                 .shortResize, .reverseAtEnd, .rewrapped, .dragged:
                Shape.mixed.lines(at: index, replyAt: 0)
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
                 .shortResize, .reverseAtEnd, .rewrapped, .dragged:
                counts.lowerBound
            }
        }

        /// How many times a reader who got a reply scrolls up, at most. With five-line rows that is far enough in
        /// the panel to see the history move its rows and scroll by as much itself, within the content it has.
        var climbs: Int {
            if case .climbed(.shortStart(5), _) = self { 17 } else { 6 }
        }

        /// The parts of the scrollable range that the reader drags the scroller to, one after another.
        var stops: [CGFloat] {
            self == .dragged ? [0.95, 0.8, 0.55, 0.2, 0.05] : []
        }

        /// Whether the last message of that thread arrives only after the switch.
        var replies: Bool {
            if case .climbed = self { true } else { false }
        }
    }
}
