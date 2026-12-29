import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// `FormattedTextFollowPolicy` (FR78): the sentence and the word painted,
/// their cache, the window of a long chapter, when the view may scroll,
/// move its window, or change chapter, and when the spoken paragraph is
/// marked as the current one. Plain rules: no web view, no reader.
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
    /// word the place is. A heading is a sentence of its own (B158).
    func testTheSentenceAndTheWordAtAPlace() {
        XCTAssertEqual(Policy.ranges(in: text, at: 20, cached: nil), Policy.Ranges(sentence: 18..<36, word: 18..<24))
        XCTAssertEqual(Policy.ranges(in: text, at: 18, cached: nil), Policy.Ranges(sentence: 18..<36, word: 18..<24))
        XCTAssertEqual(Policy.ranges(in: text, at: 37, cached: nil), Policy.Ranges(sentence: 36..<39, word: 36..<39))
        XCTAssertEqual(Policy.ranges(in: text, at: 9, cached: nil), Policy.Ranges(sentence: 7..<18, word: 7..<12))
        XCTAssertEqual(Policy.ranges(in: text, at: 2, cached: nil), Policy.Ranges(sentence: 0..<7, word: 0..<5))
    }

    /// A paragraph of a page whose text stands at `range`.
    private func block(_ range: Range<Int>) -> FormattedBlock { FormattedBlock(kind: .paragraph, range: range) }

    /// The block that holds the place bounds its sentence, so a table's cell
    /// without a full stop does not run on into the next cell, nor a
    /// paragraph's last sentence into the blank lines; a block the place is
    /// not in bounds nothing.
    func testTheBlockBoundsTheSentence() {
        XCTAssertEqual(Policy.ranges(in: "Rope, 40 metres", at: 2, cached: nil, block: block(0..<4)).sentence, 0..<4)
        XCTAssertEqual(Policy.ranges(in: text, at: 2, cached: nil, block: block(0..<5)), Policy.Ranges(sentence: 0..<5, word: 0..<5))
        XCTAssertEqual(Policy.ranges(in: text, at: 9, cached: nil, block: block(paragraph)).sentence, 7..<18)
        XCTAssertEqual(Policy.ranges(in: text, at: 20, cached: nil, block: block(paragraph)).sentence, 18..<34)
        XCTAssertEqual(Policy.ranges(in: text, at: 20, cached: nil, block: block(0..<5)).sentence, 18..<36)
        // A block that ends between a carriage return and its line feed, as
        // the writer cuts Windows line ends, keeps its last unit.
        XCTAssertEqual(Policy.ranges(in: "One.\r\n\r\nTwo.", at: 1, cached: nil, block: block(0..<5)).sentence, 0..<5)
    }

    /// While the name of a cell's column is said (FR25), which the page has
    /// in its header row and not in the cell, the cell's first sentence is
    /// painted, and no word. It stays the same sentence as the cell's own
    /// words begin. A place before the name is none of the cell's.
    func testWhileAColumnIsNamedItsCellIsPainted() {
        // "Port: " at 4..<10, "Northquay at noon. " at 10..<29, "Calm" at 29..<33.
        let row = "Bo, Port: Northquay at noon. Calm"
        let cell = FormattedBlock(kind: .cell(isHeader: false), range: 10..<33, spokenStart: 4)
        let naming = Policy.ranges(in: row, at: 4, cached: nil, block: cell)
        XCTAssertEqual(naming, Policy.Ranges(sentence: 10..<29, word: 0..<0))
        XCTAssertEqual(Policy.ranges(in: row, at: 9, cached: naming, block: cell), naming)
        XCTAssertEqual(Policy.ranges(in: row, at: 10, cached: naming, block: cell), Policy.Ranges(sentence: 10..<29, word: 10..<19))
        XCTAssertEqual(Policy.ranges(in: row, at: 30, cached: naming, block: cell).sentence, 29..<33)
        XCTAssertNotEqual(Policy.ranges(in: row, at: 1, cached: nil, block: cell).word, 0..<0, "speech in the cell before was taken for the name")
    }

    /// The sentence is sought in its block's text alone. In a chapter with
    /// no mark that ends a sentence, as a poem may have none, a search of the
    /// whole chapter walked it from end to end each time speech reached a new
    /// block, on the main thread; in the block it costs the block's length.
    func testTheSentenceIsSoughtInItsBlockAlone() {
        // 2,000 paragraphs of 300 characters, parted by blank lines.
        let paragraph = String(repeating: "lines ", count: 49) + "undone"
        let poem = Array(repeating: paragraph, count: 2_000).joined(separator: "\n\n")
        let stride = paragraph.utf16.count + 2
        let started = Date()
        for index in 0..<2_000 {
            let range = (index * stride)..<(index * stride + paragraph.utf16.count)
            let sentence = Policy.ranges(in: poem, at: range.lowerBound + 7, cached: nil, block: block(range)).sentence
            if sentence != range { return XCTFail("block \(index): the sentence is \(sentence)") }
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

    /// A focus that waited for its page stands only in the window the
    /// person works in, and only while no view outside the text took the
    /// keyboard since it was asked for; the keyboard leaving a view for
    /// none is no move (B57).
    func testAPendingFocusStandsOnlyWhileThePersonStayed() {
        let slider = NSObject(), field = NSObject()
        let onSlider = ObjectIdentifier(slider), onField = ObjectIdentifier(field)
        let stands = Policy.pendingFocusStands
        XCTAssertTrue(stands(true, nil, nil))
        XCTAssertTrue(stands(true, onSlider, onSlider), "the keyboard stayed on its control")
        XCTAssertTrue(stands(true, onSlider, nil), "the keyboard left a view for none")
        XCTAssertFalse(stands(true, nil, onField), "a control took the keyboard")
        XCTAssertFalse(stands(true, onSlider, onField), "another control took the keyboard")
        XCTAssertFalse(stands(false, nil, nil), "the person left the window")
        XCTAssertFalse(stands(false, onSlider, onSlider))
    }

    /// With Move VoiceOver to the spoken paragraph on, the view may move
    /// under focus, since VoiceOver moves with it; the person's own scroll
    /// still holds it for five seconds.
    func testTheViewMovesUnderFocusWhenVoiceOverMovesWithIt() {
        XCTAssertTrue(Policy.mayMove(focusIsInView: true, movesVoiceOver: true, secondsSinceScroll: nil))
        XCTAssertTrue(Policy.mayMove(focusIsInView: true, movesVoiceOver: true, secondsSinceScroll: 5))
        XCTAssertFalse(Policy.mayMove(focusIsInView: true, movesVoiceOver: true, secondsSinceScroll: 4.9))
        XCTAssertTrue(Policy.mayMove(focusIsInView: false, movesVoiceOver: true, secondsSinceScroll: nil))
        XCTAssertFalse(Policy.mayMove(focusIsInView: true, movesVoiceOver: false, secondsSinceScroll: nil))
    }

    // MARK: - The Person's Choices

    /// The choices start as Settings starts them: the word highlighted,
    /// VoiceOver never moved, and Play from where speech stopped.
    func testTheChoicesStartWithTheWordHighlightedAndVoiceOverLeftAlone() {
        let following = Policy.Following()
        XCTAssertTrue(following.highlightsEachWord)
        XCTAssertFalse(following.movesVoiceOver)
        XCTAssertFalse(following.playsFromVoiceOverPlace)
    }

    /// Highlight each word off paints the sentence alone; on, both.
    func testTheWordIsPaintedOnlyWhenHighlightEachWordIsOn() {
        let ranges = Policy.Ranges(sentence: 18..<36, word: 25..<28)
        XCTAssertEqual(ranges.painted(highlightingEachWord: true), ranges)
        XCTAssertEqual(ranges.painted(highlightingEachWord: false), Policy.Ranges(sentence: 18..<36, word: 0..<0))
        XCTAssertEqual(Policy.Ranges.none.painted(highlightingEachWord: false), .none)
    }

    /// VoiceOver is moved only with the setting on, only while it is in the
    /// text, and only when speech has come to another paragraph: never from
    /// outside the text, never back to a paragraph speech has not left, and
    /// never to nothing.
    func testVoiceOverMovesOnlyWithTheBookAndOnlyInsideTheText() {
        let moves = Policy.movesVoiceOver
        XCTAssertTrue(moves(4, 3, true, true), "speech came to a new paragraph under VoiceOver")
        XCTAssertTrue(moves(0, nil, true, true), "a new page's first spoken paragraph")
        XCTAssertFalse(moves(4, 4, true, true), "speech stayed in its paragraph: a tick must not pull VoiceOver back")
        XCTAssertFalse(moves(4, 3, true, false), "VoiceOver is outside the text and must stay there")
        XCTAssertFalse(moves(4, 3, false, true), "the setting is off")
        XCTAssertFalse(moves(nil, 3, true, true), "the page does not hold the spoken place")
        XCTAssertFalse(moves(nil, nil, true, true))
    }

    /// Play starts from VoiceOver's paragraph only with the setting on and
    /// VoiceOver on a paragraph of the text other than the one speech
    /// stopped in; everywhere else Play resumes as it always does.
    func testPlayStartsFromVoiceOversParagraphOnlyWhenAsked() {
        let spoken = ReaderSpokenPlace(chapterIndex: 2, offset: 150)
        func start(on: Bool = true, inView: Bool = true, block: Range<Int>? = 400..<520, chapter: Int = 2) -> Int? {
            Policy.playStart(settingIsOn: on, focusIsInView: inView, focusedBlock: block, shownChapter: chapter, spoken: spoken)
        }
        XCTAssertEqual(start(), 400)
        XCTAssertNil(start(on: false), "the setting is off")
        XCTAssertNil(start(inView: false), "VoiceOver is outside the text")
        XCTAssertNil(start(block: nil), "VoiceOver is on no paragraph")
        XCTAssertNil(start(block: 100..<200), "VoiceOver is on the paragraph speech stopped in: the book resumes")
        XCTAssertEqual(start(block: 100..<150), 100, "speech stopped just past VoiceOver's paragraph")
        // The same offsets in another chapter are another paragraph.
        XCTAssertEqual(start(block: 100..<200, chapter: 3), 100)
        // A reader that has given no place plays from VoiceOver's paragraph.
        XCTAssertEqual(
            Policy.playStart(settingIsOn: true, focusIsInView: true, focusedBlock: 7..<9, shownChapter: 0, spoken: nil), 7
        )
    }

    /// The paragraph speech is in is marked as the current one only while
    /// the book rests: paused or stopped, and not held by Where Am I?, whose
    /// end plays it on (B58). While it plays, the mark never changes, so the
    /// iPhone's VoiceOver has no "Current location" to say.
    func testTheSpokenParagraphIsMarkedOnlyWhileTheBookRests() {
        XCTAssertTrue(Policy.marksSpokenBlock(isPaused: true, willPlayOn: false), "a paused book's paragraph is not marked")
        XCTAssertFalse(Policy.marksSpokenBlock(isPaused: false, willPlayOn: false), "marked while the book plays")
        XCTAssertFalse(
            Policy.marksSpokenBlock(isPaused: true, willPlayOn: true),
            "marked while Where Am I? holds the book it paused, which plays on as the announcement ends"
        )
        XCTAssertFalse(Policy.marksSpokenBlock(isPaused: false, willPlayOn: true))
    }

    /// Move VoiceOver to the spoken paragraph is off until it is set, reads
    /// back either way, and is kept under its own key.
    func testMoveVoiceOverIsOffUntilSetAndRoundTrips() {
        let store = makeSandboxedPreferences("movesVoiceOver")
        let preference = Policy.movesVoiceOverPreference
        XCTAssertEqual(preference.key, "movesVoiceOverToSpokenParagraph")
        XCTAssertFalse(preference.read(from: store))
        preference.write(true, to: store)
        XCTAssertTrue(preference.read(from: store))
        XCTAssertEqual(store.object(forKey: "movesVoiceOverToSpokenParagraph") as? Bool, true)
        preference.write(false, to: store)
        XCTAssertFalse(preference.read(from: store))
    }

    /// On the iPhone the setting took Follow in Braille's place: until the
    /// person sets it, it reads what Follow in Braille was left at, and once
    /// they set it, their new choice alone counts. Nothing writes the old key.
    func testMoveVoiceOverStartsFromFollowInBraille() {
        let preference = Policy.movesVoiceOverPreference
        XCTAssertEqual(Policy.carriedKey, "phoneFollowInBraille")

        let wasOn = makeSandboxedPreferences("movesVoiceOver-carried-on")
        wasOn.set(true, forKey: "phoneFollowInBraille")
        XCTAssertTrue(preference.read(from: wasOn), "Follow in Braille's choice was not carried")
        preference.write(false, to: wasOn)
        XCTAssertFalse(preference.read(from: wasOn), "the person's new choice did not replace the carried one")
        XCTAssertEqual(wasOn.object(forKey: "phoneFollowInBraille") as? Bool, true, "the old key was written")

        let wasOff = makeSandboxedPreferences("movesVoiceOver-carried-off")
        wasOff.set(false, forKey: "phoneFollowInBraille")
        XCTAssertFalse(preference.read(from: wasOff))
        preference.write(true, to: wasOff)
        XCTAssertTrue(preference.read(from: wasOff))
    }

    // MARK: - One Page at a Time (FR95)

    /// A chapter whose second page begins in the middle of a paragraph, with
    /// blank lines around its words, as chapter 1 of a book whose other
    /// chapters have pages too. Pages 3 and 4 begin at one word, since page 3
    /// is blank; page 5 begins at the text's end, with none of its words.
    private static let paged = (
        text: "\n\nOne two three.\n\nFour five six. Seven.\n\nEight.\n",
        pages: BookPages(breaks: [
            PageBreak(label: "1", chapterIndex: 0, characterOffset: 6),
            PageBreak(label: "2", chapterIndex: 1, characterOffset: 23),
            PageBreak(label: "3", chapterIndex: 1, characterOffset: 41),
            PageBreak(label: "4", chapterIndex: 1, characterOffset: 41),
            PageBreak(label: "5", chapterIndex: 1, characterOffset: 48),
            PageBreak(label: "6", chapterIndex: 2, characterOffset: 0),
        ])
    )

    /// The window of the page at `offset` of the paged chapter, or of another
    /// chapter of its book with the same text.
    private func page(at offset: Int, chapter: Int = 1) -> Range<Int> {
        Policy.window(in: Self.paged.text, around: offset, chapterIndex: chapter, pages: Self.paged.pages)
    }

    /// A page runs from its first word to the next page's, in the middle of a
    /// paragraph as well; each place in the chapter is on exactly one page,
    /// and none is empty: the blank lines before the first word belong to the
    /// first page and those after the last word to the last. A chapter no
    /// page begins in is one page whole.
    func testAPageRunsFromItsFirstWordToTheNextPages() {
        let text = Self.paged.text
        XCTAssertEqual(text.utf16Length, 48)
        XCTAssertEqual((text as NSString).substring(from: 23).prefix(4), "five", "the fixture's page 2 begins elsewhere")
        let expected = [0..<23, 23..<41, 41..<48]
        for offset in 0...48 {
            let window = page(at: offset)
            XCTAssertEqual(window, expected.first { $0.contains(offset) } ?? expected.last, "offset \(offset)")
        }
        // Chapter 0's only page begins inside it, so what is before it is a
        // page of its own; chapter 2's begins with it; chapter 3 has none.
        XCTAssertEqual(page(at: 0, chapter: 0), 0..<6)
        XCTAssertEqual(page(at: 6, chapter: 0), 6..<48)
        XCTAssertEqual(page(at: 30, chapter: 2), 0..<48)
        XCTAssertEqual(page(at: 30, chapter: 3), 0..<48)
        // No words, and no text.
        XCTAssertEqual(Policy.window(in: " \n ", around: 1, chapterIndex: 1, pages: Self.paged.pages), 0..<3)
        XCTAssertEqual(Policy.window(in: "", around: 0, chapterIndex: 1, pages: Self.paged.pages), 0..<0)
    }

    /// Next page and Previous page go through the chapter's pages one by one
    /// and end at the chapter's ends.
    func testNextPageAndPreviousPageWalkTheChaptersPages() {
        let (text, pages) = Self.paged
        func part(_ direction: Policy.PartDirection, from shown: Range<Int>) -> Range<Int>? {
            Policy.part(direction, of: text, from: shown, chapterIndex: 1, pages: pages)
        }
        XCTAssertEqual(part(.next, from: 0..<23), 23..<41)
        XCTAssertEqual(part(.next, from: 23..<41), 41..<48)
        XCTAssertNil(part(.next, from: 41..<48))
        XCTAssertEqual(part(.previous, from: 41..<48), 23..<41)
        XCTAssertEqual(part(.previous, from: 23..<41), 0..<23)
        XCTAssertNil(part(.previous, from: 0..<23))
    }

    /// The page turns as speech crosses into the next one, and only while the
    /// view may move, as a chapter does; within a page nothing loads. A whole
    /// chapter shown gives way to the page, and a page to the chapter, by the
    /// same rule.
    func testThePageTurnsWithTheSpeechWhenTheViewMayMove() {
        let text = Self.paged.text
        func step(_ offset: Int, shown window: Range<Int>, mayMove: Bool, pages: BookPages? = Self.paged.pages) -> Policy.Step {
            Policy.step(
                for: ReaderSpokenPlace(chapterIndex: 1, offset: offset), in: text,
                shown: Policy.Shown(chapterIndex: 1, window: window, textLength: text.utf16Length),
                mayMove: mayMove, pages: pages
            )
        }
        XCTAssertEqual(step(20, shown: 0..<23, mayMove: true), .paint(scrolls: true))
        XCTAssertEqual(step(22, shown: 0..<23, mayMove: true), .paint(scrolls: true), "a page is not a window to be cut again near its edge")
        XCTAssertEqual(step(23, shown: 0..<23, mayMove: true), .load(window: 23..<41))
        XCTAssertNotEqual(step(23, shown: 0..<23, mayMove: false), .load(window: 23..<41), "the page turned under focus")
        XCTAssertEqual(step(30, shown: 0..<48, mayMove: true), .load(window: 23..<41))
        XCTAssertEqual(step(30, shown: 23..<41, mayMove: true, pages: nil), .load(window: 0..<48))
    }

    /// A page longer than the view shows at once is shown as a long chapter
    /// is: a window around the place, with parts that tile it. Its parts end
    /// where it does, so the short pages beside it are each shown once and
    /// whole, both by Next page and Previous page and as speech goes on.
    func testAPageLongerThanTheLimitIsShownInPartsOfItsOwn() throws {
        let long = (0..<1_000).map { "Paragraph \($0) goes here." }.joined(separator: "\n\n")
        let limit = 400
        /// The pages that begin at the numbered paragraphs.
        func makePages(at paragraphs: [Int]) -> BookPages {
            BookPages(breaks: paragraphs.map {
                PageBreak(label: "\($0)", characterOffset: (long as NSString).range(of: "Paragraph \($0) ").location)
            })
        }
        let only = makePages(at: [0])
        let window = Policy.window(in: long, around: 5_000, pages: only, maximumLength: limit)
        XCTAssertEqual(window, Policy.window(in: long, around: 5_000, maximumLength: limit))
        XCTAssertLessThanOrEqual(window.count, limit)

        // Two short pages, a long one, and two short ones again.
        let pages = makePages(at: [0, 5, 10, 60, 65])
        let starts = pages.breaks.map(\.characterOffset) + [long.utf16Length]
        for direction in [Policy.PartDirection.next, .previous] {
            var shown = Policy.window(
                in: long, around: direction == .next ? 0 : starts[4] - 1, pages: pages, maximumLength: limit
            )
            var parts = [shown]
            while parts.count < 60, direction == .next ? shown.upperBound < starts[4] : shown.lowerBound > 0 {
                shown = try XCTUnwrap(Policy.part(direction, of: long, from: shown, pages: pages, maximumLength: limit))
                XCTAssertLessThanOrEqual(shown.count, limit)
                XCTAssertTrue((long as NSString).substring(with: NSRange(shown)).contains("goes"), "a part at \(shown) has no words")
                parts.append(shown)
            }
            if direction == .previous { parts.reverse() }
            XCTAssertEqual(parts.map(\.lowerBound).dropFirst(), parts.map(\.upperBound).dropLast(), "text left out, or shown twice")
            for start in starts.prefix(4) {
                XCTAssertTrue(parts.contains { $0.lowerBound == start }, "\(direction): no part begins where the page at \(start) does")
            }
        }

        // Speech that comes to the next page finds it whole, not the end of
        // the long page's window; and no window of the long page has any of it.
        let last = Policy.window(in: long, around: starts[3] - 1, pages: pages, maximumLength: limit)
        XCTAssertEqual(last.upperBound, starts[3])
        let step = Policy.step(
            for: ReaderSpokenPlace(chapterIndex: 0, offset: starts[3]), in: long,
            shown: Policy.Shown(chapterIndex: 0, window: last, textLength: long.utf16Length),
            mayMove: true, pages: pages, maximumLength: limit
        )
        XCTAssertEqual(step, .load(window: starts[3]..<starts[4]))
    }

    // MARK: - Previous Part and Next Part

    /// Next part begins where the window shown ends and Previous part ends
    /// where it begins, so no character between two parts is left out or
    /// shown twice; each is at most the limit long; and walking Next part
    /// from the chapter's first window reaches its end, as Previous part
    /// walks back to its start.
    func testThePartsTileALongChapter() {
        let long = (0..<1_000).map { "Paragraph \($0) goes here." }.joined(separator: "\n\n")
        let length = long.utf16Length
        let limit = 400
        var window = Policy.window(in: long, around: 0, maximumLength: limit)
        XCTAssertEqual(window.lowerBound, 0)
        XCTAssertNil(Policy.part(.previous, of: long, from: window, maximumLength: limit), "a part before the chapter's start")

        var steps = 0
        while let next = Policy.part(.next, of: long, from: window, maximumLength: limit) {
            XCTAssertEqual(next.lowerBound, window.upperBound, "text was left out or shown twice between two parts")
            XCTAssertFalse(next.isEmpty)
            XCTAssertLessThanOrEqual(next.count, limit)
            window = next
            steps += 1
            if steps > length { break }
        }
        XCTAssertEqual(window.upperBound, length, "Next part never reached the chapter's end")
        XCTAssertGreaterThan(steps, length / limit - 1)

        while let previous = Policy.part(.previous, of: long, from: window, maximumLength: limit) {
            XCTAssertEqual(previous.upperBound, window.lowerBound)
            XCTAssertFalse(previous.isEmpty)
            XCTAssertLessThanOrEqual(previous.count, limit)
            window = previous
            steps -= 1
            if steps < -length { break }
        }
        XCTAssertEqual(window.lowerBound, 0, "Previous part never reached the chapter's start")
    }

    /// A part's far edge falls on a paragraph break where one is in reach,
    /// as any window's does, and a chapter shown whole has no parts.
    func testAPartEndsOnAParagraphAndAShortChapterHasNone() {
        let long = (0..<1_000).map { "Paragraph \($0) goes here." }.joined(separator: "\n\n")
        let units = Array(long.utf16)
        let limit = 400
        let window = Policy.window(in: long, around: 5_000, maximumLength: limit)
        let next = Policy.part(.next, of: long, from: window, maximumLength: limit)
        let previous = Policy.part(.previous, of: long, from: window, maximumLength: limit)
        // Each edge is read only where the text has a unit there, so a
        // wrong part fails the test and never traps it.
        if let end = next?.upperBound, units.indices.contains(end) {
            XCTAssertEqual(units[end], 0x0A, "Next part's end is not at a paragraph break")
        } else {
            XCTFail("the fixture has no next part that ends inside the chapter")
        }
        if let start = previous?.lowerBound, units.indices.contains(start - 1) {
            XCTAssertEqual(units[start - 1], 0x0A, "Previous part's start is not after a paragraph break")
        } else {
            XCTFail("the fixture has no previous part that begins inside the chapter")
        }
        let whole = 0..<text.utf16Length
        XCTAssertNil(Policy.part(.next, of: text, from: whole))
        XCTAssertNil(Policy.part(.previous, of: text, from: whole))
    }

    /// A paragraph longer than a part is cut between two words at each
    /// part's far edge, and its parts still tile it both ways. A chapter one
    /// character over the limit has a part after its first window, and one
    /// at the limit is shown whole, with none (the app's limit is 200,000
    /// characters; this test's is 400).
    func testAParagraphLongerThanAPartIsCutBetweenWords() {
        let paragraph = (0..<1_000).map { "w\($0)" }.joined(separator: " ")
        let units = Array(paragraph.utf16)
        let limit = 400
        // Whether `edge` falls between two words: at an end of the text, or
        // beside a space. Units are read only where the text has them, so a
        // wrong part fails the test and never traps it.
        func isBetweenWords(_ edge: Int) -> Bool {
            if edge == 0 || edge == units.count { return true }
            return [edge - 1, edge].contains { units.indices.contains($0) && units[$0] == 0x20 }
        }

        var window = Policy.window(in: paragraph, around: 0, maximumLength: limit)
        var steps = 0
        while let next = Policy.part(.next, of: paragraph, from: window, maximumLength: limit) {
            XCTAssertEqual(next.lowerBound, window.upperBound, "text was left out or shown twice between two parts")
            XCTAssertFalse(next.isEmpty)
            XCTAssertLessThanOrEqual(next.count, limit)
            XCTAssertTrue(isBetweenWords(next.upperBound), "Next part ends inside a word, at \(next.upperBound)")
            window = next
            steps += 1
            if steps > units.count { break }
        }
        XCTAssertEqual(window.upperBound, units.count, "Next part never reached the paragraph's end")
        while let previous = Policy.part(.previous, of: paragraph, from: window, maximumLength: limit) {
            XCTAssertEqual(previous.upperBound, window.lowerBound, "text was left out or shown twice between two parts")
            XCTAssertFalse(previous.isEmpty)
            XCTAssertLessThanOrEqual(previous.count, limit)
            XCTAssertTrue(isBetweenWords(previous.lowerBound), "Previous part begins inside a word, at \(previous.lowerBound)")
            window = previous
            steps -= 1
            if steps < -units.count { break }
        }
        XCTAssertEqual(window.lowerBound, 0, "Previous part never reached the paragraph's start")

        let over = String(paragraph.prefix(limit + 1))
        let first = Policy.window(in: over, around: 0, maximumLength: limit)
        XCTAssertLessThan(first.upperBound, limit + 1, "a chapter over the limit was shown whole")
        XCTAssertEqual(Policy.part(.next, of: over, from: first, maximumLength: limit)?.upperBound, limit + 1)
        let atLimit = String(paragraph.prefix(limit))
        XCTAssertEqual(Policy.window(in: atLimit, around: 0, maximumLength: limit), 0..<limit)
        XCTAssertNil(Policy.part(.next, of: atLimit, from: 0..<limit, maximumLength: limit))
    }

    /// After Next part the view holds the part while it may not move (focus
    /// in it, or the seconds after the command), painting nothing of speech
    /// that is elsewhere; once it may move, it goes back to the speech.
    func testAPartIsHeldUntilTheViewMayMove() {
        let long = (0..<1_000).map { "Paragraph \($0) goes here." }.joined(separator: "\n\n")
        let limit = 400
        let spoken = ReaderSpokenPlace(chapterIndex: 0, offset: 5_000)
        let window = Policy.window(in: long, around: spoken.offset, maximumLength: limit)
        guard let part = Policy.part(.next, of: long, from: window, maximumLength: limit) else {
            return XCTFail("the fixture has no next part")
        }
        let shown = Policy.Shown(chapterIndex: 0, window: part, textLength: long.utf16Length)
        XCTAssertEqual(Policy.step(for: spoken, in: long, shown: shown, mayMove: false, maximumLength: limit), .clear)
        XCTAssertEqual(Policy.step(for: spoken, in: long, shown: shown, mayMove: true, maximumLength: limit), .load(window: window))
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

    // MARK: - Where VoiceOver Is, on the iPhone

    /// A web view 300 points wide and 400 tall, 100 points down the screen.
    private let view = CGRect(x: 20, y: 100, width: 300, height: 400)

    /// Where VoiceOver landed, by `view` and nothing over it.
    private func landing(_ focused: CGRect?) -> Policy.VoiceOverLanding {
        Policy.voiceOverLanding(focused: focused, view: view, viewIsCovered: false)
    }

    /// VoiceOver is in the text when the element it focused lies within the
    /// view's width and shares some of its height.
    func testVoiceOverIsInTheTextWhileItsElementIsInTheView() {
        // A paragraph wholly inside.
        XCTAssertEqual(landing(CGRect(x: 36, y: 150, width: 268, height: 60)), .inText)
        // A paragraph taller than the view, scrolled so it runs past both ends.
        XCTAssertEqual(landing(CGRect(x: 36, y: 40, width: 268, height: 900)), .inText)
        // A paragraph half scrolled out at the top: the part still shown.
        XCTAssertEqual(landing(CGRect(x: 36, y: 60, width: 268, height: 80)), .inText)
        // The web area itself.
        XCTAssertEqual(landing(view), .inText)
        // A side a rounding's worth outside still counts.
        XCTAssertEqual(landing(CGRect(x: 19.5, y: 150, width: 301, height: 60)), .inText)
    }

    /// VoiceOver is outside the text on Play, right under the view; on a
    /// control wider than the view; on an element scrolled out of it or
    /// touching it by less than a point; and while the view is not laid out.
    func testVoiceOverIsOutsideTheTextEverywhereElse() {
        // Play's row, 12 points under the view.
        XCTAssertEqual(landing(CGRect(x: 20, y: 512, width: 300, height: 88)), .outside)
        // The title bar above it.
        XCTAssertEqual(landing(CGRect(x: 0, y: 44, width: 340, height: 44)), .outside)
        // Something that overlaps the view's height but is wider than it.
        XCTAssertEqual(landing(CGRect(x: 0, y: 0, width: 340, height: 700)), .outside)
        // A paragraph scrolled wholly out, above and below.
        XCTAssertEqual(landing(CGRect(x: 36, y: 10, width: 268, height: 60)), .outside)
        XCTAssertEqual(landing(CGRect(x: 36, y: 520, width: 268, height: 60)), .outside)
        // One that shares half a point of the view's height.
        XCTAssertEqual(landing(CGRect(x: 36, y: 40, width: 268, height: 60.5)), .outside)
        // A view not laid out yet.
        XCTAssertEqual(
            Policy.voiceOverLanding(focused: CGRect(x: 36, y: 150, width: 268, height: 60), view: .zero, viewIsCovered: false),
            .outside
        )
    }

    /// With no element the app can read, or one with no frame, VoiceOver may
    /// be in the text, on an element of WebKit's own process: the place is
    /// unknown, and the view holds still. Taken for "outside" (phase 1 as
    /// built), the view scrolled under VoiceOver as speech moved.
    func testAnElementTheAppCannotReadLeavesThePlaceUnknown() {
        XCTAssertEqual(landing(nil), .unknown)
        XCTAssertEqual(landing(.zero), .unknown)
        XCTAssertEqual(landing(CGRect(x: 40, y: 150, width: 0, height: 0)), .unknown)
    }

    /// While a screen is presented over the reader (a sheet or an alert),
    /// VoiceOver is on it, not in the text, even where its element's frame
    /// lies over the text, or the app can read none.
    func testAScreenOverTheReaderHoldsVoiceOver() {
        let row = CGRect(x: 36, y: 150, width: 268, height: 44)
        XCTAssertEqual(landing(row), .inText, "the sheet's row lies over the text")
        XCTAssertEqual(Policy.voiceOverLanding(focused: row, view: view, viewIsCovered: true), .outside)
        XCTAssertEqual(Policy.voiceOverLanding(focused: nil, view: view, viewIsCovered: true), .outside)
    }

    /// VoiceOver comes into the text by a landing in it, a landing the app
    /// cannot place, or the page's focus while VoiceOver runs; it leaves by
    /// a landing outside or by turning off. Each change is told once, and
    /// the page's focus without VoiceOver (a finger's tap) changes nothing.
    func testVoiceOverPresenceFollowsEachPieceOfNews() {
        let inside = Policy.VoiceOverLanding.inText
        var presence = Policy.VoiceOverPresence()
        XCTAssertFalse(presence.isInText)

        XCTAssertNil(presence.pageFocused(voiceOverRuns: false), "a tap without VoiceOver moved VoiceOver into the text")
        XCTAssertFalse(presence.isInText)
        XCTAssertEqual(presence.land(inside), .entered)
        XCTAssertNil(presence.land(inside), "a move within the text was told again")
        XCTAssertNil(presence.land(.unknown))
        XCTAssertTrue(presence.isInText)
        XCTAssertEqual(presence.land(.outside), .left)
        XCTAssertNil(presence.land(.outside))
        XCTAssertFalse(presence.isInText)

        // Into the text by a move only the page saw, then out.
        XCTAssertEqual(presence.pageFocused(voiceOverRuns: true), .entered)
        XCTAssertNil(presence.pageFocused(voiceOverRuns: true))
        XCTAssertEqual(presence.land(.outside), .left)

        // A landing the app cannot place holds the view still.
        XCTAssertEqual(presence.land(.unknown), .entered)
        // VoiceOver turned off: no cursor, and the view follows the speech.
        XCTAssertEqual(presence.land(nil), .left)
        XCTAssertNil(presence.land(nil))
    }

    // MARK: - Clicks

    /// On the Mac the page counts a click's taps itself, so a single click
    /// never activates. On the iPhone every click does while VoiceOver runs,
    /// and without it only the second of two on the same paragraph within
    /// the double tap's time.
    func testWhichSingleClicksActivate() {
        let limit = Policy.doubleTapSeconds
        XCTAssertEqual(limit, 0.4)
        // The Mac: no double-tap time, and its VoiceOver presses otherwise.
        XCTAssertFalse(Policy.clickActivates(voiceOverRuns: false, secondsSinceClickOnBlock: nil, doubleTapSeconds: nil))
        XCTAssertFalse(Policy.clickActivates(voiceOverRuns: false, secondsSinceClickOnBlock: 0.1, doubleTapSeconds: nil))
        // The iPhone with VoiceOver: any click.
        XCTAssertTrue(Policy.clickActivates(voiceOverRuns: true, secondsSinceClickOnBlock: nil, doubleTapSeconds: limit))
        XCTAssertTrue(Policy.clickActivates(voiceOverRuns: true, secondsSinceClickOnBlock: 9, doubleTapSeconds: limit))
        // The iPhone without it: a double tap alone.
        XCTAssertFalse(Policy.clickActivates(voiceOverRuns: false, secondsSinceClickOnBlock: nil, doubleTapSeconds: limit))
        XCTAssertTrue(Policy.clickActivates(voiceOverRuns: false, secondsSinceClickOnBlock: 0.2, doubleTapSeconds: limit))
        XCTAssertTrue(Policy.clickActivates(voiceOverRuns: false, secondsSinceClickOnBlock: limit, doubleTapSeconds: limit))
        XCTAssertFalse(Policy.clickActivates(voiceOverRuns: false, secondsSinceClickOnBlock: 0.41, doubleTapSeconds: limit))
        // A clock set back between two clicks makes no double tap.
        XCTAssertFalse(Policy.clickActivates(voiceOverRuns: false, secondsSinceClickOnBlock: -1, doubleTapSeconds: limit))
    }

    /// The window of a chapter no longer than the limit is the whole
    /// chapter, and the app's limit is 200,000 characters.
    func testAChapterWithinTheLimitIsShownWhole() {
        XCTAssertEqual(Policy.window(in: text, around: 20), 0..<text.utf16Length)
        XCTAssertEqual(Policy.window(in: text, around: 20, maximumLength: text.utf16Length), 0..<text.utf16Length)
        XCTAssertEqual(Policy.maximumWindowLength, 200_000)
    }
}
