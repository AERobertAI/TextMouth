import XCTest
@testable import TextMouth

/// `PhonePassagePolicy`: when Book content changes, the passage it holds,
/// Listen from Here's place, and the Sentences rotor's steps, by the spec's
/// "Book content".
final class PhonePassagePolicyTests: XCTestCase {
    // MARK: - When It Changes

    /// Loading, focus leaving, and the listener's own request always change
    /// the passage.
    func testTheseEventsAlwaysChangeThePassage() {
        for event in [PhonePassagePolicy.Event.loaded, .focusLeft, .followAsked] {
            for hasFocus in [false, true] {
                XCTAssertTrue(changes(event, hasFocus: hasFocus, isPlaying: true), "\(event)")
            }
        }
    }

    /// A move changes the passage, except while the book plays and Book
    /// content has focus, when only Follow in Braille lets it (the spec, "when
    /// it has focus and the book plays, never, unless the Follow in Braille
    /// switch").
    func testAMoveDoesNotReplaceTheTextUnderAFocusedReaderWhileItPlays() {
        XCTAssertTrue(changes(.movedWhilePaused, hasFocus: false, isPlaying: true))
        XCTAssertTrue(changes(.movedWhilePaused, hasFocus: false, isPlaying: false))
        XCTAssertTrue(changes(.movedWhilePaused, hasFocus: true, isPlaying: false))
        XCTAssertFalse(changes(.movedWhilePaused, hasFocus: true, isPlaying: true))
        XCTAssertTrue(changes(.movedWhilePaused, hasFocus: true, isPlaying: true, follows: true))
    }

    /// A pause changes it unless Book content has focus.
    func testAPauseChangesItUnlessFocused() {
        XCTAssertTrue(changes(.paused, hasFocus: false, isPlaying: false))
        XCTAssertFalse(changes(.paused, hasFocus: true, isPlaying: false))
    }

    /// A text replaced while its book is open, as by a transcription that
    /// ends, waits for VoiceOver to leave Book content, whatever Follow in
    /// Braille says.
    func testAReplacedTextChangesItUnlessFocused() {
        XCTAssertTrue(changes(.replaced, hasFocus: false, isPlaying: false))
        XCTAssertFalse(changes(.replaced, hasFocus: true, isPlaying: false))
        XCTAssertFalse(changes(.replaced, hasFocus: true, isPlaying: true, follows: true))
    }

    /// While the book plays, the tick changes it only without focus, or with
    /// Follow in Braille on; never while paused.
    func testTheTickFollowsTheBookOnlyWithoutFocusOrWithFollowInBraille() {
        XCTAssertTrue(changes(.playingTick, hasFocus: false, isPlaying: true))
        XCTAssertFalse(changes(.playingTick, hasFocus: true, isPlaying: true))
        XCTAssertTrue(changes(.playingTick, hasFocus: true, isPlaying: true, follows: true))
        XCTAssertFalse(changes(.playingTick, hasFocus: false, isPlaying: false))
    }

    /// Coming back from the background changes it, but not under a reader
    /// in the middle of it.
    func testComingBackChangesItUnlessFocused() {
        XCTAssertTrue(changes(.cameBack, hasFocus: false, isPlaying: true))
        XCTAssertFalse(changes(.cameBack, hasFocus: true, isPlaying: true))
    }

    // MARK: - The Passage

    /// The passage starts at the start of the sentence holding the place,
    /// and runs to the chapter's end when that's within the limit.
    func testThePassageStartsAtTheSentenceStart() {
        let text = "One two. Three four five. Six."
        // The place inside "Three four five." starts the passage at "Three".
        XCTAssertEqual(PhonePassagePolicy.passage(in: text, at: 15, maximumLength: 100), 9..<30)
        XCTAssertEqual(PhonePassagePolicy.passage(in: text, at: 9, maximumLength: 100), 9..<30)
        XCTAssertEqual(PhonePassagePolicy.passage(in: text, at: 0, maximumLength: 100), 0..<30)
        // Japanese puts no space between sentences. There it always began at
        // the chapter's start, and the place in a long chapter was never
        // shown (B96).
        XCTAssertEqual(PhonePassagePolicy.passage(in: "一つ目。二つ目。三つ目。", at: 5, maximumLength: 100), 4..<12)
    }

    /// A heading is a sentence of its own (B158). The passage starts with it
    /// while the place is in it, not with another heading right above, and
    /// once the first sentence after it is spoken, with that sentence.
    func testThePassageStartsWithAHeadingOnlyWhileThePlaceIsInIt() {
        let text = "Part One\n\nChapter 1\n\nIt rained. He left."
        let starts = [0, 5, 10, 18, 21, 25, 32].map { PhonePassagePolicy.passage(in: text, at: $0, maximumLength: 100).lowerBound }
        XCTAssertEqual(starts, [0, 0, 10, 10, 21, 21, 32])
    }

    /// A place out of the text's bounds is held to them.
    func testAPlaceOutOfBoundsIsHeldToTheText() {
        let text = "One two. Three."
        XCTAssertEqual(PhonePassagePolicy.passage(in: text, at: -5, maximumLength: 100), 0..<15)
        XCTAssertEqual(PhonePassagePolicy.passage(in: text, at: 999, maximumLength: 100).upperBound, 15)
        XCTAssertEqual(PhonePassagePolicy.passage(in: "", at: 0, maximumLength: 100), 0..<0)
    }

    /// A long passage stops within the limit, on a whole word.
    func testALongPassageEndsOnAWholeWord() {
        let text = "Start here. " + Array(repeating: "alpha", count: 50).joined(separator: " ")
        let range = PhonePassagePolicy.passage(in: text, at: 0, maximumLength: 100)
        XCTAssertEqual(range.lowerBound, 0)
        XCTAssertLessThanOrEqual(range.count, 100)
        XCTAssertEqual(range, 0..<96, "The space after the fourteenth repetition fits")
        let end = text.index(atUTF16Offset: range.upperBound)
        XCTAssertTrue(text[..<end].last?.isWhitespace == true, "The passage ends inside a word")
        XCTAssertGreaterThan(range.count, 60, "The end moved back too far")
    }

    // MARK: - Paging

    /// Paging forward goes on where the passage ends, then to the next
    /// chapter with words in it, passing over a chapter of spaces; nothing
    /// after the last.
    func testPagingForwardCrossesChapters() {
        let chapters = ["0123456789", "   ", "Next words."]
        XCTAssertEqual(target(chapters, chapter: 0, shown: 0..<4, forward: true)?.chapter, 0)
        XCTAssertEqual(target(chapters, chapter: 0, shown: 0..<4, forward: true)?.offset, 4)
        XCTAssertEqual(target(chapters, chapter: 0, shown: 4..<10, forward: true)?.chapter, 2)
        XCTAssertEqual(target(chapters, chapter: 0, shown: 4..<10, forward: true)?.offset, 0)
        XCTAssertNil(target(chapters, chapter: 2, shown: 0..<11, forward: true))
    }

    /// The blank line stays on the first page so Read All speaks no sentence twice.
    func testTheNextPageBeginsWithNewWords() {
        let text = "He left. “No.”\n\nShe stayed. \n"
        let first = PhonePassagePolicy.passage(in: text, at: 0, maximumLength: 16)
        XCTAssertEqual(target([text], chapter: 0, shown: first, forward: true)?.offset, 16)
        XCTAssertEqual(first, 0..<16)
        // A shorter first page has no room for the line breaks. They must
        // then be on the next page, immediately before the same new words.
        let short = PhonePassagePolicy.passage(in: text, at: 0, maximumLength: 14)
        XCTAssertEqual(short, 0..<14)
        XCTAssertEqual(target([text], chapter: 0, shown: short, forward: true)?.offset, 14)
        XCTAssertEqual(PhonePassagePolicy.passage(in: text, at: 16, maximumLength: 100), 16..<29)
        XCTAssertNil(target([text], chapter: 0, shown: 16..<27, forward: true))
    }

    /// Paging back goes a passage's length before the start, then to the
    /// last passage of the chapter with words before; nothing before the
    /// first.
    func testPagingBackCrossesChapters() {
        let chapters = ["0123456789", "   ", "Next words."]
        XCTAssertEqual(target(chapters, chapter: 0, shown: 8..<10, forward: false)?.offset, 4)
        XCTAssertEqual(target(chapters, chapter: 0, shown: 2..<10, forward: false)?.offset, 0)
        let back = target(chapters, chapter: 2, shown: 0..<11, forward: false)
        XCTAssertEqual(back?.chapter, 0)
        XCTAssertEqual(back?.offset, 6)
        XCTAssertNil(target(chapters, chapter: 0, shown: 0..<10, forward: false))
    }

    /// A cut moved back to a space made Previous skip a page in a sentence
    /// longer than two passages, as in text with no sentence marks (B424).
    func testPagingGoesOnInALongTextWithoutSentences() throws {
        let text = String(repeating: "word ", count: 50)
        let starts = try checkTurns(in: text, limit: 102)
        XCTAssertEqual(starts, [0, 100, 200])
        XCTAssertEqual(PhonePassagePolicy.passage(in: text, at: 95, maximumLength: 102).lowerBound, 0)
        let long = String(repeating: "alpha ", count: 10_000)
        XCTAssertEqual(try checkTurns(in: long, limit: 20_000), [0, 19_998, 39_996, 59_994])
    }

    /// Whole graphemes and paragraph separators belong to just one page.
    /// Randomly mix short and long paragraphs, including one exactly at the limit.
    func testEveryCharacterIsOnOnePageAndTurnsUndoEachOther() throws {
        var random = SeededGenerator(state: 424)
        let words = ["Hello. ", "سَلامٌ ", "👨‍👧‍👦", "ยาว", "e\u{301}", " ", "\n\n", "一。"]
        for sample in 0..<24 {
            let limit = sample == 0 ? 20_000 : Int.random(in: 12...103, using: &random)
            var text = sample == 0 ? String(repeating: "ب", count: 20_000) : "First. "
            for _ in 0..<12 {
                text += "\n\n"
                for _ in 0..<Int.random(in: 0...80, using: &random) {
                    text += try XCTUnwrap(words.randomElement(using: &random))
                }
            }
            text = "\n\n" + text + "End." + String(repeating: "\n", count: Int.random(in: 0...3, using: &random))
            _ = try checkTurns(in: text, limit: limit)
            try checkFromEnd(of: text, limit: limit)
        }
    }

    /// A paragraph fills the whole passage and leaves only blank lines.
    /// Keep a word with the breaks so a turn never presents an empty page.
    func testBlankLinesAtTheLimitBelongToAPageWithWords() throws {
        let paragraph = String(repeating: "ب", count: 20_000)
        XCTAssertEqual(try checkTurns(in: paragraph + "\n\n", limit: 20_000), [0, 19_999])
        try checkFromEnd(of: "\n\n" + paragraph, limit: 20_000)
        XCTAssertEqual(try checkTurns(in: "Four words at noon\n\n", limit: 18), [0, 14])
        // Moving the whole word to either page would leave the other blank.
        let onlyWord = "\n\n" + String(repeating: "ب", count: 19_998) + "\n\n"
        XCTAssertEqual(try checkTurns(in: onlyWord, limit: 20_000), [0, 19_999])
        try checkFromEnd(of: onlyWord, limit: 20_000)
        // A single composed character cannot be split across two pages.
        let onlyCharacter = "\n\n👨‍👧‍👦\n\n"
        let limit = onlyCharacter.utf16Length - 2
        let whole = 0..<onlyCharacter.utf16Length
        XCTAssertEqual(PhonePassagePolicy.passage(in: onlyCharacter, at: 0, maximumLength: limit), whole)
        var turns = PhonePassagePolicy.Paging()
        let last = turns.turn(from: .init(chapter: 1, range: 0..<1), forward: false, chapters: [onlyCharacter, "Z"], maximumLength: limit)
        XCTAssertEqual(last?.range, whole)
    }

    /// Nine breaks followed by an eight-unit emoji cannot fit in
    /// fourteen units. A word from the earlier page lets us split
    /// the breaks and keep the ordinary limit in both directions.
    func testBreaksBeforeAComposedCharacterCanShareAWord() throws {
        let beforeEmoji = "سَلامٌ سَلامٌ " + String(repeating: "\n", count: 9) + "👨‍👧‍👦سَلامٌ "
        _ = try checkTurns(in: beforeEmoji, limit: 14)
        try checkFromEnd(of: beforeEmoji, limit: 14)
    }

    /// There is only one word between two runs of breaks, each longer
    /// than a page. Every unit still belongs to the page from either end.
    /// Only the word needs to be put into the text view.
    func testPaddingCannotFillAPageByItself() throws {
        let breaks = String(repeating: "\n", count: 40_000)
        let text = breaks + "👨‍👧‍👦" + breaks
        let limit = 20_000
        let first = PhonePassagePolicy.passage(in: text, at: 0, maximumLength: limit)
        XCTAssertEqual(first, 0..<text.utf16Length)
        var turns = PhonePassagePolicy.Paging()
        let last = try XCTUnwrap(turns.turn(
            from: .init(chapter: 1, range: 0..<1), forward: false, chapters: [text, "Z"], maximumLength: limit
        ))
        XCTAssertEqual(last.range, first)
        let words = last.visibleText(in: text, maximumLength: limit)
        XCTAssertEqual(words, "👨‍👧‍👦")
        XCTAssertEqual(text.utf16Offset(of: words.startIndex), breaks.utf16Length)
    }

    /// A jump to 100 percent can land on the space after a sentence too
    /// long for a single passage. There must still be a word to read.
    func testTheLastSpaceOfALongSentenceShowsItsEnding() {
        let text = String(repeating: "alpha ", count: 10_000)
        for offset in [text.utf16Length - 1, text.utf16Length, Int.max] {
            let range = PhonePassagePolicy.passage(in: text, at: offset, maximumLength: 20_000)
            XCTAssertEqual(range.upperBound, text.utf16Length)
            checkPassage(range, in: text, limit: 20_000)
        }
    }

    /// Both directions must leave words for VoiceOver, with neither edge
    /// of the passage inside a composed character.
    private func checkPassage(_ range: Range<Int>, in text: String, limit: Int) {
        guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= text.utf16Length else {
            return XCTFail("Invalid passage \(range) in \(text.utf16Length) units")
        }
        let start = text.index(atUTF16Offset: range.lowerBound)
        let end = text.index(atUTF16Offset: range.upperBound)
        XCTAssertLessThanOrEqual(range.count, limit)
        XCTAssertEqual(text.utf16Offset(of: start), range.lowerBound)
        XCTAssertEqual(text.utf16Offset(of: end), range.upperBound)
        XCTAssertTrue(ReaderViewModel.hasSpeakableText(text[start..<end]), "Blank passage \(range)")
    }

    /// Enter the chapter from its end, without first learning its edges by
    /// paging forwards. Its pages must touch in this direction too.
    private func checkFromEnd(of text: String, limit: Int) throws {
        var turns = PhonePassagePolicy.Paging()
        var page = PhonePassagePolicy.Page(chapter: 1, range: 0..<4)
        var end = text.utf16Length
        let chapters = [text, "Done"]
        for _ in 0...end {
            guard let prior = turns.turn(from: page, forward: false, chapters: chapters, maximumLength: limit) else { break }
            XCTAssertEqual(prior.chapter, 0)
            XCTAssertEqual(prior.range.upperBound, end)
            checkPassage(prior.range, in: text, limit: limit)
            guard prior.range.lowerBound < end else { return XCTFail("No progress before \(page)") }
            XCTAssertEqual(turns.turn(from: prior, forward: true, chapters: chapters, maximumLength: limit), page)
            page = try XCTUnwrap(turns.turn(from: page, forward: false, chapters: chapters, maximumLength: limit))
            end = page.range.lowerBound
        }
        XCTAssertEqual(end, 0)
    }

    /// Walk from the beginning with a finite bound. Check each range before
    /// slicing, and compare the reverse walk and its return with the same pages.
    private func checkTurns(in text: String, limit: Int) throws -> [Int] {
        var turns = PhonePassagePolicy.Paging()
        var page = PhonePassagePolicy.Page(chapter: 0, range: PhonePassagePolicy.passage(in: text, at: 0, maximumLength: limit))
        XCTAssertEqual(page.range.lowerBound, 0)
        var pages = [page]
        for _ in 0...text.utf16Length {
            guard let next = turns.turn(from: page, forward: true, chapters: [text], maximumLength: limit) else { break }
            XCTAssertEqual(next.chapter, 0)
            XCTAssertEqual(next.range.lowerBound, page.range.upperBound, "After \(page), limit \(limit)")
            guard next.range.upperBound > page.range.upperBound, next.range.upperBound <= text.utf16Length else {
                XCTFail("No progress or out of bounds from \(page) to \(next), limit \(limit)")
                return []
            }
            pages.append(next)
            page = next
        }
        XCTAssertEqual(page.range.upperBound, text.utf16Length)
        for item in pages { checkPassage(item.range, in: text, limit: limit) }
        for expected in pages.dropLast().reversed() {
            let back = try XCTUnwrap(turns.turn(from: page, forward: false, chapters: [text], maximumLength: limit))
            XCTAssertEqual(back, expected)
            let again = turns.turn(from: back, forward: true, chapters: [text], maximumLength: limit)
            XCTAssertEqual(again, page)
            page = try XCTUnwrap(turns.turn(from: page, forward: false, chapters: [text], maximumLength: limit))
        }
        XCTAssertNil(turns.turn(from: page, forward: false, chapters: [text], maximumLength: limit))
        return pages.map { $0.range.lowerBound }
    }

    /// A jump gives the reader a sentence to start at, even where no turn
    /// from the start of the book would have landed. Remember that edge too.
    func testPreviousFromANewPlaceKeepsTheReturnPageAcrossBlankChapters() throws {
        let chapters = ["Longer words in a chapter.", " \n", "", "One. Two. Three."]
        var turns = PhonePassagePolicy.Paging()
        let initial = PhonePassagePolicy.Page(chapter: 3, range: 5..<13)
        let previous = try XCTUnwrap(turns.turn(from: initial, forward: false, chapters: chapters, maximumLength: 8))
        XCTAssertEqual(previous, .init(chapter: 3, range: 0..<5))
        let across = try XCTUnwrap(turns.turn(from: previous, forward: false, chapters: chapters, maximumLength: 8))
        XCTAssertEqual(across.chapter, 0)
        XCTAssertEqual(across.range.upperBound, 26)
        XCTAssertEqual(turns.turn(from: across, forward: true, chapters: chapters, maximumLength: 8), previous)
        XCTAssertEqual(turns.turn(from: previous, forward: true, chapters: chapters, maximumLength: 8), initial)
    }

    /// Once the place is outside a timed entry's first page, showing the
    /// place itself and turning to it must agree, even with no punctuation.
    func testReadAllSplitsOnlyAnEntryThatCannotFit() throws {
        let text = "abc " + String(repeating: "x", count: 25) + " next page"
        // The middle entry has one time but needs three pages.
        func entry(at offset: Int) -> Int? {
            offset < 4 ? 0 : (offset < 30 ? 4 : 30)
        }
        var turns = PhonePassagePolicy.Paging()
        let first = PhonePassagePolicy.passage(in: text, at: 0, maximumLength: 10, transcriptStart: entry)
        XCTAssertEqual(first, 0..<4)
        var page = PhonePassagePolicy.Page(chapter: 0, range: first)
        for expected in [4..<14, 14..<24, 24..<30, 30..<39] {
            page = try XCTUnwrap(turns.turn(from: page, forward: true, chapters: [text], maximumLength: 10) { _, place in
                entry(at: place)
            })
            XCTAssertEqual(page.range, expected)
            XCTAssertEqual(PhonePassagePolicy.passage(in: text, at: expected.lowerBound, maximumLength: 10, transcriptStart: entry), expected)
        }
        XCTAssertNil(turns.turn(from: page, forward: true, chapters: [text], maximumLength: 10))
    }

    // MARK: - Listen from Here

    /// A moved selection wins; then the rotor's sentence; then the start.
    func testListenFromHereFindsVoiceOversCursorInOrder() {
        XCTAssertEqual(
            PhonePassagePolicy.listeningPlace(passageStart: 100, movedSelection: 12, rotorSentence: 40, passageLength: 80),
            112
        )
        XCTAssertEqual(
            PhonePassagePolicy.listeningPlace(passageStart: 100, movedSelection: nil, rotorSentence: 40, passageLength: 80),
            140
        )
        XCTAssertEqual(
            PhonePassagePolicy.listeningPlace(passageStart: 100, movedSelection: nil, rotorSentence: nil, passageLength: 80),
            100
        )
        // A place past the passage is held inside it.
        XCTAssertEqual(
            PhonePassagePolicy.listeningPlace(passageStart: 100, movedSelection: 500, rotorSentence: nil, passageLength: 80),
            179
        )
    }

    // MARK: - The Sentences Rotor

    /// The rotor steps sentence by sentence, each a range of the passage,
    /// and finds nothing past either end.
    func testTheRotorStepsBySentence() {
        let passage = "One two. Three four. Five."
        XCTAssertEqual(PhonePassagePolicy.sentence(in: passage, from: 0, forward: true), 9..<21)
        XCTAssertEqual(PhonePassagePolicy.sentence(in: passage, from: 9, forward: true), 21..<26)
        XCTAssertNil(PhonePassagePolicy.sentence(in: passage, from: 21, forward: true))
        XCTAssertEqual(PhonePassagePolicy.sentence(in: passage, from: 21, forward: false), 9..<21)
        XCTAssertEqual(PhonePassagePolicy.sentence(in: passage, from: 9, forward: false), 0..<9)
        XCTAssertNil(PhonePassagePolicy.sentence(in: passage, from: 0, forward: false))
        // From inside a sentence, back goes to its own start.
        XCTAssertEqual(PhonePassagePolicy.sentence(in: passage, from: 12, forward: false), 9..<21)
    }

    /// The rotor goes back from each sentence to the one before it, also from
    /// the first of a paragraph, where it stopped, to the last of the
    /// paragraph before (B154).
    func testTheRotorGoesBackOverAParagraphBreak() {
        let passage = "One. Two.\n\nThree. Four."
        let back = [20, 18, 11, 5, 0].map { PhonePassagePolicy.sentence(in: passage, from: $0, forward: false) }
        XCTAssertEqual(back, [18..<23, 11..<18, 5..<11, 0..<5, nil])
    }

    /// A heading without a full stop is a step of its own both ways, and is
    /// highlighted alone (B158).
    func testTheRotorAndTheHighlightKeepAHeadingApart() {
        let passage = "Chapter One\n\nIt rained. He left."
        XCTAssertEqual([0, 13, 24].map { PhonePassagePolicy.sentence(in: passage, from: $0, forward: true) }, [13..<24, 24..<32, nil])
        XCTAssertEqual([24, 13, 0].map { PhonePassagePolicy.sentence(in: passage, from: $0, forward: false) }, [13..<24, 0..<13, nil])
        XCTAssertEqual(
            [4, 16].map { SpokenSentencePolicy.spokenSentence(inPassage: passage, passageStart: 0, place: $0) },
            [0..<13, 13..<24]
        )
    }

    /// The rotor steps both ways through sentences with no space between
    /// them, each with the quotation marks that close it (B96).
    func testTheRotorStepsThroughJapanese() {
        let passage = "一つ。「二つ。」三つ。"
        XCTAssertEqual([0, 3, 8].map { PhonePassagePolicy.sentence(in: passage, from: $0, forward: true) }, [3..<8, 8..<11, nil])
        XCTAssertEqual([9, 8, 3, 0].map { PhonePassagePolicy.sentence(in: passage, from: $0, forward: false) }, [8..<11, 3..<8, 0..<3, nil])
    }

    // MARK: - The Place to Show

    /// Whether each of `chapters` has words, by playback's own rule.
    private func place(_ chapters: [String], chapter: Int, offset: Int) -> (chapter: Int, offset: Int)? {
        PhonePassagePolicy.placeToShow(
            chapter: chapter,
            offset: offset,
            chapterCount: chapters.count,
            hasWords: { ReaderViewModel.hasSpeakableText(chapters[$0]) }
        )
    }

    /// A place in a chapter with words stays where it is.
    func testAPlaceInAChapterWithWordsStays() {
        let shown = place(["", "One. Two."], chapter: 1, offset: 5)
        XCTAssertEqual(shown?.chapter, 1)
        XCTAssertEqual(shown?.offset, 5)
    }

    /// A new Project Gutenberg EPUB: the place is the start of a "Cover"
    /// chapter that holds only an image, so Book content shows the first
    /// passage of the next chapter with words, the one Play would read.
    func testAPlaceInAChapterWithNoTextMovesToTheNextWithWords() {
        let shown = place(["", " \n ", "Chapter I. It began.", "More."], chapter: 0, offset: 0)
        XCTAssertEqual(shown?.chapter, 2)
        XCTAssertEqual(shown?.offset, 0)
    }

    /// When no later chapter has words, there's nothing to show, and the
    /// search never goes back or wraps around.
    func testNothingToShowWhenNoLaterChapterHasWords() {
        XCTAssertNil(place(["Words.", "", " "], chapter: 1, offset: 0))
    }

    /// A chapter outside the book gives nothing, however the place got there.
    func testAChapterOutsideTheBookGivesNothing() {
        XCTAssertNil(place(["Words."], chapter: 3, offset: 0))
        XCTAssertNil(place(["Words."], chapter: -1, offset: 0))
        XCTAssertNil(place([], chapter: 0, offset: 0))
    }

    // MARK: - The Sentence Being Spoken (FR48)

    // The sentence and when its highlight moves are `SpokenSentencePolicy`'s,
    // which the Mac's formatted text shares; the iPhone's rules are tested here.

    /// The highlight follows the speech while VoiceOver's focus is elsewhere,
    /// holds still under it unless Follow in Braille is on, and waits five
    /// seconds after the person's own scroll.
    func testTheHighlightFollowsOnlyAwayFromFocusAndAfterAScrollSettles() {
        XCTAssertTrue(SpokenSentencePolicy.highlightFollows(hasFocus: false, followsInBraille: false, secondsSinceScroll: nil))
        XCTAssertFalse(SpokenSentencePolicy.highlightFollows(hasFocus: true, followsInBraille: false, secondsSinceScroll: nil))
        XCTAssertTrue(SpokenSentencePolicy.highlightFollows(hasFocus: true, followsInBraille: true, secondsSinceScroll: nil))
        XCTAssertFalse(SpokenSentencePolicy.highlightFollows(hasFocus: false, followsInBraille: false, secondsSinceScroll: 4.9))
        XCTAssertTrue(SpokenSentencePolicy.highlightFollows(hasFocus: false, followsInBraille: false, secondsSinceScroll: 5))
        XCTAssertFalse(SpokenSentencePolicy.highlightFollows(hasFocus: true, followsInBraille: false, secondsSinceScroll: 60))
    }

    /// The highlighted sentence is the one holding the place, from its start
    /// to the next sentence's, as a range in the passage.
    func testTheSpokenSentenceIsTheOneHoldingThePlace() {
        let passage = "One two. Three four! Five?"
        // The passage starts 100 characters into its chapter.
        XCTAssertEqual(SpokenSentencePolicy.spokenSentence(inPassage: passage, passageStart: 100, place: 100), 0..<9)
        XCTAssertEqual(SpokenSentencePolicy.spokenSentence(inPassage: passage, passageStart: 100, place: 104), 0..<9)
        XCTAssertEqual(SpokenSentencePolicy.spokenSentence(inPassage: passage, passageStart: 100, place: 109), 9..<21)
        XCTAssertEqual(SpokenSentencePolicy.spokenSentence(inPassage: passage, passageStart: 100, place: 115), 9..<21)
        XCTAssertEqual(SpokenSentencePolicy.spokenSentence(inPassage: passage, passageStart: 100, place: 121), 21..<26)
    }

    /// The tick's 10-second refresh waits while a finger scrolls the text, as
    /// the highlight does, so a new passage never pulls the text from under
    /// it; once the five quiet seconds pass, the refresh is asked for again.
    func testTheRefreshWaitsWhileAFingerScrolls() {
        func plan(refreshDue: Bool = true, placeMoved: Bool = true, hasFocus: Bool = false, since: TimeInterval?) -> PhonePassagePolicy.TickPlan {
            PhonePassagePolicy.tickPlan(
                refreshDue: refreshDue, placeMoved: placeMoved, hasFocus: hasFocus,
                followsInBraille: false, secondsSinceScroll: since
            )
        }
        XCTAssertEqual(plan(since: nil), .init(asksRefresh: true, movesHighlight: true))
        XCTAssertEqual(plan(since: 1), .init(asksRefresh: false, movesHighlight: false))
        XCTAssertEqual(plan(since: 4.9), .init(asksRefresh: false, movesHighlight: false))
        XCTAssertEqual(plan(since: 5), .init(asksRefresh: true, movesHighlight: true))
        XCTAssertEqual(plan(refreshDue: false, since: nil), .init(asksRefresh: false, movesHighlight: true))
        // Under VoiceOver's focus the refresh is still asked for: `changesPassage` refuses it.
        XCTAssertEqual(plan(hasFocus: true, since: nil), .init(asksRefresh: true, movesHighlight: false))
    }

    /// A place that hasn't moved since the highlight was placed (a paused
    /// book) leaves the highlight, and the 20,000 characters under it, alone.
    func testAPlaceThatHasNotMovedLeavesTheHighlightAlone() {
        let still = PhonePassagePolicy.tickPlan(
            refreshDue: false, placeMoved: false, hasFocus: false, followsInBraille: false, secondsSinceScroll: nil
        )
        XCTAssertEqual(still, .init(asksRefresh: false, movesHighlight: false))
    }

    /// A place before the passage or past its end lights nothing.
    func testAPlaceOutsideThePassageLightsNothing() {
        XCTAssertNil(SpokenSentencePolicy.spokenSentence(inPassage: "One. Two.", passageStart: 10, place: 9))
        XCTAssertNil(SpokenSentencePolicy.spokenSentence(inPassage: "One. Two.", passageStart: 10, place: 19))
        XCTAssertNil(SpokenSentencePolicy.spokenSentence(inPassage: "", passageStart: 0, place: 0))
    }

    // MARK: - Read All's page turns

    /// Paused, a turn moves the place as well as the text, so stopping Read All
    /// leaves the place at the last page reached.
    func testTurnWhilePausedMovesThePlaceAndTheText() {
        XCTAssertEqual(PhonePassagePolicy.turnEffect(isPlaying: false), .movesPlaceAndText)
    }

    /// Playing, a turn moves only the text; the book plays on.
    func testTurnWhilePlayingMovesOnlyTheText() {
        XCTAssertEqual(PhonePassagePolicy.turnEffect(isPlaying: true), .movesTextOnly)
    }

    /// Ask for the text of just the current chapter and any crossed, even
    /// at either end of a large book. Returning to a known page needs none.
    func testTurnsReadOnlyTheChaptersTheyVisit() throws {
        var visits: [Int] = []
        let chapters = (0..<1_000).lazy.map { chapter -> String in
            visits.append(chapter)
            return chapter == 1 || chapter == 2 ? " \n" : "abcdefgh"
        }
        var turns = PhonePassagePolicy.Paging()
        let first = PhonePassagePolicy.Page(chapter: 0, range: 0..<4)
        XCTAssertNil(turns.turn(from: first, forward: false, chapters: chapters, maximumLength: 4))
        XCTAssertEqual(visits, [0])
        visits.removeAll()
        let next = try XCTUnwrap(turns.turn(from: first, forward: true, chapters: chapters, maximumLength: 4))
        XCTAssertEqual(next, .init(chapter: 0, range: 4..<8))
        XCTAssertEqual(visits, [0])
        visits.removeAll()
        let across = try XCTUnwrap(turns.turn(from: next, forward: true, chapters: chapters, maximumLength: 4))
        XCTAssertEqual(across, .init(chapter: 3, range: 0..<4))
        XCTAssertEqual(visits, [0, 1, 2, 3])
        visits.removeAll()
        XCTAssertEqual(turns.turn(from: across, forward: false, chapters: chapters, maximumLength: 4), next)
        XCTAssertTrue(visits.isEmpty)

        turns = PhonePassagePolicy.Paging()
        XCTAssertEqual(turns.turn(from: across, forward: false, chapters: chapters, maximumLength: 4), next)
        XCTAssertEqual(visits, [3, 2, 1, 0])
        visits.removeAll()
        turns = PhonePassagePolicy.Paging()
        let last = PhonePassagePolicy.Page(chapter: 999, range: 4..<8)
        XCTAssertNil(turns.turn(from: last, forward: true, chapters: chapters, maximumLength: 4))
        XCTAssertEqual(visits, [999])
    }

    /// Read All's chain of `.next` turns walks the whole book, across the
    /// chapter boundary and past a silent chapter, and then ends with nil,
    /// which the view answers with false so VoiceOver stops.
    func testRepeatedForwardTurnsWalkTheBookAndThenEnd() {
        let chapters = ["abcdefghij", "   ", "klmn"]
        var chapter = 0
        var shown = 0..<4
        var places: [[Int]] = []
        // Bounded, so a mistake can't loop forever.
        for _ in 0..<10 {
            guard let next = target(chapters, chapter: chapter, shown: shown, forward: true) else { break }
            guard chapters.indices.contains(next.chapter), next.offset >= 0,
                  next.offset < chapters[next.chapter].utf16Length else { return XCTFail("Page outside the book") }
            places.append([next.chapter, next.offset])
            chapter = next.chapter
            shown = next.offset..<min(next.offset + 4, chapters[next.chapter].utf16Length)
        }
        XCTAssertEqual(places, [[0, 4], [0, 8], [2, 0]])
    }

    // MARK: - Helpers

    /// Where a page from `shown` of chapter `chapter` goes, with passages of
    /// at most four characters.
    private func target(
        _ chapters: [String],
        chapter: Int,
        shown: Range<Int>,
        forward: Bool
    ) -> (chapter: Int, offset: Int)? {
        var turns = PhonePassagePolicy.Paging()
        return turns.turn(from: .init(chapter: chapter, range: shown), forward: forward, chapters: chapters, maximumLength: 4)
            .map { (chapter: $0.chapter, offset: $0.range.lowerBound) }
    }

    /// Whether `event` changes the passage in the state given.
    private func changes(
        _ event: PhonePassagePolicy.Event,
        hasFocus: Bool,
        isPlaying: Bool,
        follows: Bool = false
    ) -> Bool {
        PhonePassagePolicy.changesPassage(on: event, hasFocus: hasFocus, isPlaying: isPlaying, followsInBraille: follows)
    }
}
