import Foundation

/// When Book content's text changes, what passage it holds, and where Listen
/// from Here plays from (the spec, under "Book content"; the engineering
/// review's F16).
///
/// Pure, so every rule is a test on the Mac: `PhoneBookTextView`, on iOS,
/// tells it what happened and assigns the passage only when it differs.
///
/// The passage starts at the start of the sentence at the reading position,
/// so a person who pauses and moves to it hears the sentence just spoken
/// first. A heading is a sentence of its own (B158): the passage starts with
/// it while the place is in it, and past it with the sentence spoken since.
/// It holds up to the Mac's 20,000 characters, and ends on a whole word by
/// the Mac's own rule (`VisibleTextWindowPolicy`).
enum PhonePassagePolicy {
    /// What happened, that may change the passage.
    enum Event: Equatable, Sendable {
        /// The book has loaded, or its text has come where it had none.
        case loaded
        /// The book's text was replaced while it is open: edited, read again,
        /// or an audiobook's transcript made again, cleaned up, or deleted.
        case replaced
        /// The book paused or stopped: the passage starts at the sentence just
        /// spoken.
        case paused
        /// The place moved: by Play, a skip, a jump, a page. (Named for the
        /// paused case; while the book plays and Book content has focus, it
        /// changes the passage only for Follow in Braille.)
        case movedWhilePaused
        /// The 10-second tick while the book plays.
        case playingTick
        /// VoiceOver's focus left Book content.
        case focusLeft
        /// The app came back from the background.
        case cameBack
        /// The listener activated Book content while the book plays: bring
        /// the text to the sentence being spoken, a Follow in Braille by hand.
        case followAsked
    }

    /// How often the passage may follow the book while it plays and Book
    /// content doesn't have focus.
    static let refreshInterval: TimeInterval = 10

    /// How often the highlighted sentence follows the speech inside the
    /// passage shown (FR48): a second, so the sentence being spoken stays in
    /// sight without the text view being touched at every word.
    static let followInterval: TimeInterval = 1

    // MARK: - The Sentence Being Spoken (FR48)

    // The sentence at the place, and when its highlight may move, are
    // `SpokenSentencePolicy`'s, which the Mac's formatted text shares.

    /// What one tick of Book content's one-second timer does (FR48).
    struct TickPlan: Equatable, Sendable {
        /// Whether it asks for the passage's refresh (`Event.playingTick`),
        /// which `changesPassage` may still refuse.
        var asksRefresh: Bool
        /// Whether it moves the highlight to the sentence being spoken.
        var movesHighlight: Bool
    }

    /// One tick's work. The refresh, every 10 seconds, waits while the person
    /// scrolls by touch, as the highlight does: a new passage starts at the
    /// top and would pull the text from under their finger. The highlight
    /// moves only when the place has moved since it was last lit, so a paused
    /// book costs the tick nothing but this question.
    ///
    /// - Parameters:
    ///   - refreshDue: Whether 10 seconds have passed since the last refresh.
    ///   - placeMoved: Whether the reading place differs from the one the
    ///     highlight was last placed for.
    ///   - hasFocus: Whether Book content has VoiceOver's focus.
    ///   - followsInBraille: Whether Settings' Move VoiceOver to the spoken
    ///     paragraph is on, which was Follow in Braille (FR78).
    ///   - secondsSinceScroll: How long ago the person last scrolled the
    ///     text by touch; nil when they haven't since it was shown.
    static func tickPlan(
        refreshDue: Bool,
        placeMoved: Bool,
        hasFocus: Bool,
        followsInBraille: Bool,
        secondsSinceScroll: TimeInterval?
    ) -> TickPlan {
        TickPlan(
            asksRefresh: refreshDue && !SpokenSentencePolicy.isTouchScrolling(secondsSinceScroll: secondsSinceScroll),
            movesHighlight: placeMoved && SpokenSentencePolicy.highlightFollows(
                hasFocus: hasFocus,
                followsInBraille: followsInBraille,
                secondsSinceScroll: secondsSinceScroll
            )
        )
    }

    /// Whether `event` changes the passage. A focused text view must not
    /// change under a reader, in speech or in braille, so with focus on Book
    /// content only the listener's own requests change it, and the book's
    /// playing does only while Follow in Braille is on.
    ///
    /// - Parameters:
    ///   - event: What happened.
    ///   - hasFocus: Whether Book content has VoiceOver's focus.
    ///   - isPlaying: Whether the book plays.
    ///   - followsInBraille: Whether Settings' Move VoiceOver to the spoken
    ///     paragraph is on, which was Follow in Braille (FR78).
    static func changesPassage(
        on event: Event,
        hasFocus: Bool,
        isPlaying: Bool,
        followsInBraille: Bool
    ) -> Bool {
        switch event {
        case .loaded, .focusLeft, .followAsked:
            return true
        case .movedWhilePaused:
            // A move made while the book plays (an AirPods skip) must not
            // swap the text under a reader who has focus on it; it follows
            // only when Follow in Braille is on. Paused, the move always shows.
            return !(hasFocus && isPlaying) || followsInBraille
        case .paused, .replaced:
            return !hasFocus
        case .playingTick:
            return isPlaying && (!hasFocus || followsInBraille)
        case .cameBack:
            // The spec says always; with focus on the text, a reader in the
            // middle of it keeps it, as everywhere else.
            return !hasFocus || followsInBraille
        }
    }

    /// Where Book content's passage is taken from, given the reading place
    /// `offset` in chapter `chapter`: that place when its chapter has words to
    /// say, and otherwise the start of the next chapter that has, where Play
    /// would begin reading. A book whose first chapter is only an image (a
    /// Project Gutenberg EPUB's "Cover") is placed there when it's new, and
    /// would otherwise open to an empty Book content.
    ///
    /// Nil when no chapter from `chapter` on has words, so Book content has
    /// nothing to show and keeps its stand-in.
    ///
    /// - Parameters:
    ///   - chapter: The chapter of the reading place.
    ///   - offset: The place in that chapter, as a UTF-16 offset.
    ///   - chapterCount: How many chapters the book has.
    ///   - hasWords: Whether chapter `index` has anything to say, by the same
    ///     rule as playback's (`ReaderViewModel.hasSpeakableText`).
    static func placeToShow(
        chapter: Int,
        offset: Int,
        chapterCount: Int,
        hasWords: (Int) -> Bool
    ) -> (chapter: Int, offset: Int)? {
        guard chapter >= 0, chapter < chapterCount else { return nil }
        if hasWords(chapter) { return (chapter: chapter, offset: offset) }
        // The same forward-only search that playback makes over silent
        // chapters, so Book content shows what Play would read.
        return ReaderViewModel.nextSpeakableChapterIndex(
            from: chapter + 1,
            chapterCount: chapterCount,
            isSpeakable: hasWords
        ).map { (chapter: $0, offset: 0) }
    }

    /// The passage of `text` for a reading position at `offset`, as UTF-16
    /// offsets: from the start of the sentence holding `offset`, at most
    /// `maximumLength` long, ending on a whole word. A sentence too long for
    /// the passage to reach `offset` (Thai marks no sentence's end) is shown
    /// from `offset` itself, or a page turn into it would never get further.
    static func passage(in text: String, at offset: Int, maximumLength: Int) -> Range<Int> {
        let length = text.utf16Length
        guard length > 0, maximumLength > 0 else { return 0..<0 }
        let place = min(max(offset, 0), length)
        let shown = passage(in: text, from: ReaderViewModel.sentenceStart(in: text, before: place), maximumLength: maximumLength)
        return place < length && place >= shown.upperBound
            ? passage(in: text, from: place, maximumLength: maximumLength)
            : shown
    }

    /// The passage of `text` that begins at `start`.
    private static func passage(in text: String, from start: Int, maximumLength: Int) -> Range<Int> {
        let length = text.utf16Length
        guard length - start > maximumLength else { return start..<length }
        // The Mac's window, cut from the passage's start: a window around its
        // first character begins there, and its end moves back to a whole
        // word, as the Mac's does. One character past the limit is enough for
        // it to see the cut's two sides.
        let sliceStart = text.index(atUTF16Offset: start)
        let sliceEnd = text.index(atUTF16Offset: start + maximumLength + 1)
        let slice = String(text[sliceStart..<sliceEnd])
        let window = VisibleTextWindowPolicy.bounds(in: slice, around: 0, maximumLength: maximumLength)
        return start..<(start + window.upperBound)
    }

    /// The passage at `offset` of a text that may know its own sentences, as a
    /// transcript does: from `sentenceStart`, where that sentence begins,
    /// whatever marks stand between the sentences. With none given, the marks
    /// say where it begins.
    static func passage(in text: String, at offset: Int, sentenceStart: Int?, maximumLength: Int) -> Range<Int> {
        guard let sentenceStart, maximumLength > 0 else {
            return passage(in: text, at: offset, maximumLength: maximumLength)
        }
        return passage(in: text, from: sentenceStart, maximumLength: maximumLength)
    }

    /// Where the passage after or before one showing `shown` of chapter
    /// `chapter` begins, for paging through Book content across chapters:
    /// the next passage starts at the words after this one, or at the next
    /// chapter with words in it; the previous one a passage's length before this
    /// one's start, or at the last passage of the chapter with words before.
    /// Nil at either end of the book.
    ///
    /// - Parameters:
    ///   - chapters: Every chapter's text, in order.
    ///   - chapter: The chapter shown.
    ///   - shown: The passage shown, as UTF-16 offsets in that chapter.
    ///   - forward: Whether to page forward.
    ///   - maximumLength: The longest a passage is.
    static func pageTarget(
        chapters: [String],
        chapter: Int,
        shown: Range<Int>,
        forward: Bool,
        maximumLength: Int
    ) -> (chapter: Int, offset: Int)? {
        guard chapters.indices.contains(chapter) else { return nil }
        let hasWords: (Int) -> Bool = { !chapters[$0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if forward {
            // Past the blank line this one ends before, which belongs to the
            // sentence above it: that would begin the next passage again.
            let text = chapters[chapter]
            if let words = text[text.index(atUTF16Offset: shown.upperBound)...].firstIndex(where: { !$0.isWhitespace }) {
                return (chapter: chapter, offset: text.utf16Offset(of: words))
            }
            let next = chapters.indices.dropFirst(chapter + 1).first(where: hasWords)
            return next.map { (chapter: $0, offset: 0) }
        }
        if shown.lowerBound > 0 {
            return (chapter: chapter, offset: max(0, shown.lowerBound - maximumLength))
        }
        let before = chapters.indices.prefix(chapter).last(where: hasWords)
        return before.map { (chapter: $0, offset: max(0, chapters[$0].utf16Length - maximumLength)) }
    }

    /// What a page turn does to the reading place and to the text.
    enum TurnEffect: Equatable, Sendable {
        /// Paused: the place moves to the new page, then the text shows it, so
        /// that stopping VoiceOver's Read All leaves the place where the
        /// reading got to.
        case movesPlaceAndText
        /// Playing: the book plays on where it is, and only the text moves.
        case movesTextOnly
    }

    /// What a page turn does, whether it comes from the three-finger swipe or
    /// from VoiceOver's Read All, which turns the page by itself when it
    /// reaches the passage's end (Apple's `UIAccessibilityTraitCausesPageTurn`
    /// header: VoiceOver calls `accessibilityScroll(.next)` and stops when the
    /// content hasn't changed).
    ///
    /// - Parameter isPlaying: Whether the book plays.
    static func turnEffect(isPlaying: Bool) -> TurnEffect {
        isPlaying ? .movesTextOnly : .movesPlaceAndText
    }

    /// Where Listen from Here plays from, as an offset in the chapter:
    /// VoiceOver's cursor in the text, found in the spec's order. First the
    /// text view's selection, if VoiceOver or a braille display's router key
    /// has moved it; then the sentence last reached through the Sentences
    /// rotor; otherwise the passage's start.
    ///
    /// - Parameters:
    ///   - passageStart: Where the passage begins in the chapter.
    ///   - movedSelection: The selection's place in the passage, when it has
    ///     moved since the passage was shown; nil when it hasn't.
    ///   - rotorSentence: The passage offset the Sentences rotor last reached,
    ///     or nil.
    ///   - passageLength: The passage's length, which a place can't pass.
    static func listeningPlace(
        passageStart: Int,
        movedSelection: Int?,
        rotorSentence: Int?,
        passageLength: Int
    ) -> Int {
        let inPassage = movedSelection ?? rotorSentence ?? 0
        return passageStart + min(max(inPassage, 0), max(passageLength - 1, 0))
    }

    /// The sentence before or after the one at `offset` in `passage`, for
    /// the Sentences rotor, as a range in the passage; nil at either end.
    /// Backward from inside a sentence, it is that sentence, as Previous
    /// Sentence goes (`ReaderViewModel.previousStart(in:before:by:)`).
    ///
    /// - Parameters:
    ///   - passage: The passage's text.
    ///   - offset: Where the rotor stands, a UTF-16 offset in the passage.
    ///   - forward: Whether to go to the next sentence, else the previous.
    static func sentence(in passage: String, from offset: Int, forward: Bool) -> Range<Int>? {
        let length = passage.utf16Length
        guard length > 0 else { return nil }
        let place = min(max(offset, 0), length)
        let found = forward
            ? ReaderViewModel.nextSentenceStart(in: passage, after: place)
            : ReaderViewModel.previousStart(in: passage, before: place, by: ReaderViewModel.sentenceStart(in:before:))
        guard let start = found else { return nil }
        let end = ReaderViewModel.nextSentenceStart(in: passage, after: start) ?? length
        return start..<max(start, end)
    }
}
