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
        let end = text.index(atUTF16Offset: range.upperBound)
        XCTAssertTrue(end == text.endIndex || text[end].isWhitespace, "The passage ends inside a word")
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

    /// A page ends before a blank line, and the next begins with the words
    /// after it, so Read All speaks no sentence twice. Where only white space
    /// is left, the chapter is over.
    func testTheNextPageBeginsWithNewWords() {
        let text = "He left. “No.”\n\nShe stayed. \n"
        XCTAssertEqual(target([text], chapter: 0, shown: 0..<14, forward: true)?.offset, 16)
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

    /// A chapter longer than a page with no sentence mark in it, as a Thai one
    /// is, still turns its pages: where the sentence begins too far back for
    /// the passage to reach the place, the passage begins at the place.
    func testPagingGoesOnInALongTextWithoutSentences() {
        let text = String(repeating: "word ", count: 50)
        var shown = PhonePassagePolicy.passage(in: text, at: 0, maximumLength: 102)
        var starts = [shown.lowerBound]
        // Bounded, so a page that comes back can't loop forever.
        for _ in 0..<5 {
            guard let next = PhonePassagePolicy.pageTarget(chapters: [text], chapter: 0, shown: shown, forward: true, maximumLength: 102) else { break }
            shown = PhonePassagePolicy.passage(in: text, at: next.offset, maximumLength: 102)
            starts.append(shown.lowerBound)
        }
        XCTAssertEqual(starts, [0, 100, 200])
        XCTAssertEqual(PhonePassagePolicy.passage(in: text, at: 95, maximumLength: 102).lowerBound, 0)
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
        PhonePassagePolicy.pageTarget(chapters: chapters, chapter: chapter, shown: shown, forward: forward, maximumLength: 4)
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
