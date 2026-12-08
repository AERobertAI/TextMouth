import Foundation

/// The sentence being spoken in Book content, and when its highlight may move
/// (FR48): the rules the iPhone's plain text (`PhonePassagePolicy`) and the
/// Mac's formatted text (`FormattedTextFollowPolicy`, FR78) share.
///
/// They live outside TextMouth/Phone/, which the Mac compiles but must never
/// reach (`IOSBranchTests`). Pure, so every rule is a test on the Mac.
enum SpokenSentencePolicy {
    /// How long a person's own scroll of the text keeps the highlight from
    /// scrolling it back to the sentence being spoken: a scroll by touch on
    /// the iPhone, and on the Mac any scroll of the person's.
    static let touchQuietInterval: TimeInterval = 5

    /// Whether the highlighted sentence may move, and the text scroll to it:
    /// never under VoiceOver's focus, since a text that scrolls or changes
    /// while VoiceOver reads it can lose the listener's place (unless Follow
    /// in Braille asks the text to follow the book), and not for a few
    /// seconds after the person scrolled the text by hand.
    ///
    /// - Parameters:
    ///   - hasFocus: Whether Book content has VoiceOver's focus.
    ///   - followsInBraille: Whether Settings' Move VoiceOver to the spoken
    ///     paragraph is on, which was Follow in Braille (FR78).
    ///   - secondsSinceScroll: How long ago the person last scrolled the
    ///     text; nil when they haven't since it was shown.
    static func highlightFollows(hasFocus: Bool, followsInBraille: Bool, secondsSinceScroll: TimeInterval?) -> Bool {
        if hasFocus && !followsInBraille { return false }
        return !isTouchScrolling(secondsSinceScroll: secondsSinceScroll)
    }

    /// Whether the person scrolled the text in the last few seconds
    /// (`touchQuietInterval`), so that nothing moves it under their finger
    /// or pointer.
    static func isTouchScrolling(secondsSinceScroll: TimeInterval?) -> Bool {
        guard let secondsSinceScroll else { return false }
        return secondsSinceScroll < touchQuietInterval
    }

    /// The sentence holding the reading place, as a range in the passage
    /// shown, for the highlight: from the start of the sentence that holds
    /// `place` to the start of the next one (or the passage's end). Nil when
    /// the place lies outside the passage, as it does once the speech has
    /// read past it or the place is in another chapter.
    ///
    /// - Parameters:
    ///   - passage: The passage's text.
    ///   - passageStart: Where the passage begins in its chapter, as a UTF-16
    ///     offset.
    ///   - place: The reading place in the chapter, as a UTF-16 offset.
    static func spokenSentence(inPassage passage: String, passageStart: Int, place: Int) -> Range<Int>? {
        let length = passage.utf16Length
        let local = place - passageStart
        guard local >= 0, local < length else { return nil }
        let start = ReaderViewModel.sentenceStart(in: passage, before: local)
        let end = ReaderViewModel.nextSentenceStart(in: passage, after: start) ?? length
        return start..<max(start, end)
    }
}
