import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// `FormattedTextFollowPolicy` (FR78): the sentence and the word painted,
/// their cache, the window of a long chapter, and when the view may scroll,
/// move its window, or change chapter. Plain rules: no web view, no reader.
final class FormattedTextFollowTests: XCTestCase {
    private typealias Policy = FormattedTextFollowPolicy

    /// "Title" at 0..<5, "First one. " at 7..<18, "Second one here." at
    /// 18..<34, and "End" at 36..<39, with blank lines between.
    private let text = "Title\n\nFirst one. Second one here.\n\nEnd"
    /// The paragraph block of `text`.
    private let paragraph = 7..<34

    // MARK: - The Ranges

    /// The sentence runs from its first word to the next sentence's, and
    /// the word from its start to the next white space, wherever in the
    /// word the place is.
    func testTheSentenceAndTheWordAtAPlace() {
        XCTAssertEqual(Policy.ranges(in: text, at: 20, cached: nil), Policy.Ranges(sentence: 18..<36, word: 18..<24))
        XCTAssertEqual(Policy.ranges(in: text, at: 18, cached: nil), Policy.Ranges(sentence: 18..<36, word: 18..<24))
        XCTAssertEqual(Policy.ranges(in: text, at: 37, cached: nil), Policy.Ranges(sentence: 36..<39, word: 36..<39))
        XCTAssertEqual(Policy.ranges(in: text, at: 9, cached: nil), Policy.Ranges(sentence: 0..<18, word: 7..<12))
    }

    /// The block that holds the place bounds its sentence, so a heading
    /// without a full stop does not run on into the paragraph after it, nor
    /// a paragraph's last sentence into the blank lines; a block the place
    /// is not in bounds nothing.
    func testTheBlockBoundsTheSentence() {
        XCTAssertEqual(Policy.ranges(in: text, at: 2, cached: nil, block: 0..<5), Policy.Ranges(sentence: 0..<5, word: 0..<5))
        XCTAssertEqual(Policy.ranges(in: text, at: 9, cached: nil, block: paragraph).sentence, 7..<18)
        XCTAssertEqual(Policy.ranges(in: text, at: 20, cached: nil, block: paragraph).sentence, 18..<34)
        XCTAssertEqual(Policy.ranges(in: text, at: 20, cached: nil, block: 0..<5).sentence, 18..<36)
        // A block that ends between a carriage return and its line feed, as
        // the writer cuts Windows line ends, keeps its last unit.
        XCTAssertEqual(Policy.ranges(in: "One.\r\n\r\nTwo.", at: 1, cached: nil, block: 0..<5).sentence, 0..<5)
    }

    /// The sentence is sought in its block's text alone. In a chapter with
    /// none of the reader's sentence marks (Chinese ends a sentence with
    /// "。"), a search of the whole chapter walked it from end to end each
    /// time speech reached a new block, on the main thread; in the block it
    /// costs the block's length.
    func testTheSentenceIsSoughtInItsBlockAlone() {
        // 2,000 paragraphs of 300 characters, parted by blank lines.
        let paragraph = String(repeating: "\u{4E66}", count: 299) + "\u{3002}"
        let chinese = Array(repeating: paragraph, count: 2_000).joined(separator: "\n\n")
        let stride = paragraph.utf16.count + 2
        let started = Date()
        for index in 0..<2_000 {
            let block = (index * stride)..<(index * stride + paragraph.utf16.count)
            let sentence = Policy.ranges(in: chinese, at: block.lowerBound + 7, cached: nil, block: block).sentence
            if sentence != block { return XCTFail("block \(index): the sentence is \(sentence)") }
        }
        let seconds = Date().timeIntervalSince(started)
        XCTAssertLessThan(seconds, TestMachine.allowed(2), "2,000 blocks took \(seconds) seconds: the search left its block")
    }

    /// A place past the text paints nothing, and one on white space after
    /// white space has a sentence and no word.
    func testPlacesWithNothingToPaint() {
        XCTAssertEqual(Policy.ranges(in: text, at: 39, cached: nil), .none)
        XCTAssertEqual(Policy.ranges(in: text, at: 500, cached: nil), .none)
        XCTAssertEqual(Policy.ranges(in: "", at: 0, cached: nil), .none)
        XCTAssertEqual(Policy.ranges(in: text, at: 6, cached: nil).word, 6..<6)
        XCTAssertTrue(Policy.Ranges.none.sentence.isEmpty && Policy.Ranges.none.word.isEmpty)
    }

    /// While the place stays inside the cached sentence, the sentence is the
    /// cached one, not found again (a cached range no search would give
    /// shows it), and only the word moves; a place outside it finds the
    /// sentence anew.
    func testTheSentenceIsCachedWhileThePlaceIsInIt() {
        let cached = Policy.Ranges(sentence: 10..<30, word: 0..<0)
        XCTAssertEqual(Policy.ranges(in: text, at: 25, cached: cached), Policy.Ranges(sentence: 10..<30, word: 25..<28))
        XCTAssertEqual(Policy.ranges(in: text, at: 31, cached: cached).sentence, 18..<36)
        XCTAssertEqual(Policy.ranges(in: text, at: 20, cached: Policy.Ranges.none).sentence, 18..<36)
    }

    // MARK: - When the View May Move

    /// The view moves only with focus outside it, and not within five
    /// seconds of the person's own scroll.
    func testTheViewHoldsStillUnderFocusAndAfterAScroll() {
        XCTAssertTrue(Policy.mayMove(focusIsInView: false, secondsSinceScroll: nil))
        XCTAssertFalse(Policy.mayMove(focusIsInView: true, secondsSinceScroll: nil))
        XCTAssertFalse(Policy.mayMove(focusIsInView: true, secondsSinceScroll: 60))
        XCTAssertFalse(Policy.mayMove(focusIsInView: false, secondsSinceScroll: 0))
        XCTAssertFalse(Policy.mayMove(focusIsInView: false, secondsSinceScroll: 4.9))
        XCTAssertTrue(Policy.mayMove(focusIsInView: false, secondsSinceScroll: 5))
    }

    // MARK: - The Steps

    /// A chapter shown whole: the first place loads it whatever has focus,
    /// later places paint, scrolling only when the view may move, and
    /// nothing loads again.
    func testAShortChapterLoadsOnceAndThenPaints() {
        let whole = 0..<text.utf16Length
        let place = ReaderSpokenPlace(chapterIndex: 0, offset: 20)
        XCTAssertEqual(Policy.step(for: place, in: text, shown: nil, mayMove: false), .load(window: whole))
        XCTAssertEqual(Policy.step(for: place, in: text, shown: nil, mayMove: true), .load(window: whole))

        let shown = Policy.Shown(chapterIndex: 0, window: whole, textLength: text.utf16Length)
        for offset in [0, 20, 38, 39] {
            let next = ReaderSpokenPlace(chapterIndex: 0, offset: offset)
            XCTAssertEqual(Policy.step(for: next, in: text, shown: shown, mayMove: true), .paint(scrolls: true), "\(offset)")
            XCTAssertEqual(Policy.step(for: next, in: text, shown: shown, mayMove: false), .paint(scrolls: false), "\(offset)")
        }
    }

    /// Speech in another chapter, or in a chapter whose text is no longer
    /// the one shown, loads it when the view may move; under focus the page
    /// stays, and nothing is painted on it.
    func testAnotherChapterLoadsOnlyWhenTheViewMayMove() {
        let shown = Policy.Shown(chapterIndex: 0, window: 0..<text.utf16Length, textLength: text.utf16Length)
        let other = "Another chapter. With two sentences."
        let place = ReaderSpokenPlace(chapterIndex: 1, offset: 3)
        XCTAssertEqual(Policy.step(for: place, in: other, shown: shown, mayMove: true), .load(window: 0..<other.utf16Length))
        XCTAssertEqual(Policy.step(for: place, in: other, shown: shown, mayMove: false), .clear)

        // The same chapter number with a text of another length: its edited text.
        let edited = text + " More."
        let same = ReaderSpokenPlace(chapterIndex: 0, offset: 3)
        XCTAssertEqual(Policy.step(for: same, in: edited, shown: shown, mayMove: true), .load(window: 0..<edited.utf16Length))
        XCTAssertEqual(Policy.step(for: same, in: edited, shown: shown, mayMove: false), .clear)
    }

    /// A long chapter shows a window around the place. Speech inside the
    /// window's middle paints; speech near its edge loads a window around
    /// itself when the view may move; under focus the window stays, painting
    /// while it still holds the place and nothing once it does not.
    func testALongChaptersWindowMovesOnlyWhenTheViewMayMove() {
        let long = (0..<1_000).map { "Paragraph \($0) goes here." }.joined(separator: "\n\n")
        let limit = 400
        let middle = 5_000
        let window = Policy.window(in: long, around: middle, maximumLength: limit)
        XCTAssertTrue(window.contains(middle))
        XCTAssertLessThanOrEqual(window.count, limit)
        XCTAssertGreaterThan(window.count, limit / 2)
        let shown = Policy.Shown(chapterIndex: 0, window: window, textLength: long.utf16Length)
        func step(_ offset: Int, mayMove: Bool) -> Policy.Step {
            Policy.step(for: ReaderSpokenPlace(chapterIndex: 0, offset: offset), in: long, shown: shown, mayMove: mayMove, maximumLength: limit)
        }

        XCTAssertEqual(step(middle, mayMove: true), .paint(scrolls: true))
        XCTAssertEqual(step(middle, mayMove: false), .paint(scrolls: false))

        // Near the window's end, still inside it.
        let nearEdge = window.upperBound - 10
        let moved = Policy.window(in: long, around: nearEdge, maximumLength: limit)
        XCTAssertNotEqual(moved, window)
        XCTAssertEqual(step(nearEdge, mayMove: true), .load(window: moved))
        XCTAssertEqual(step(nearEdge, mayMove: false), .paint(scrolls: false))

        // Past the window.
        let past = window.upperBound + 2_000
        XCTAssertEqual(step(past, mayMove: true), .load(window: Policy.window(in: long, around: past, maximumLength: limit)))
        XCTAssertEqual(step(past, mayMove: false), .clear)
    }

    /// At a long chapter's start and end the window cut around the place is
    /// the one already shown, so the page paints and never loads again,
    /// tick after tick.
    func testTheSameWindowIsNeverLoadedAgain() {
        let long = (0..<1_000).map { "Paragraph \($0) goes here." }.joined(separator: "\n\n")
        let limit = 400
        for edge in [0, long.utf16Length - 1] {
            let window = Policy.window(in: long, around: edge, maximumLength: limit)
            let shown = Policy.Shown(chapterIndex: 0, window: window, textLength: long.utf16Length)
            let near = edge == 0 ? 10 : edge - 10
            XCTAssertEqual(Policy.window(in: long, around: near, maximumLength: limit), window, "the fixture: one window at this end")
            let place = ReaderSpokenPlace(chapterIndex: 0, offset: near)
            XCTAssertEqual(
                Policy.step(for: place, in: long, shown: shown, mayMove: true, maximumLength: limit), .paint(scrolls: true), "\(edge)"
            )
        }
    }

    /// The window of a chapter no longer than the limit is the whole
    /// chapter, and the app's limit is 200,000 characters.
    func testAChapterWithinTheLimitIsShownWhole() {
        XCTAssertEqual(Policy.window(in: text, around: 20), 0..<text.utf16Length)
        XCTAssertEqual(Policy.window(in: text, around: 20, maximumLength: text.utf16Length), 0..<text.utf16Length)
        XCTAssertEqual(Policy.maximumWindowLength, 200_000)
    }
}
