import Foundation
import TextMouthBase
import TextMouthParsers

/// A place speech has reached: a chapter, and a UTF-16 offset in its reading
/// text. What the reader tells the formatted Book content each time its
/// place is refreshed (`ReaderViewModel.spokenPlace`).
struct ReaderSpokenPlace: Equatable, Sendable {
    /// The chapter being read.
    var chapterIndex: Int
    /// The offset in the chapter's reading text, in UTF-16 units.
    var offset: Int
}

/// How the formatted Book content follows speech (FR78): what it paints, how
/// much of a long chapter it shows, and when it may move. Plain rules with no
/// web view, so each is a test; `FormattedTextCoordinator` asks them and acts.
///
/// The rule under all of them, which the user asked for: nothing moves the
/// text under VoiceOver. While focus is in the view it neither scrolls nor
/// loads another chapter or window; the highlights still move, since they
/// change nothing VoiceOver reads.
enum FormattedTextFollowPolicy {
    /// The most of a chapter the view shows at once, in UTF-16 units: a
    /// longer chapter shows a window of whole paragraphs around the place.
    /// An estimate from the design's probe (a page of 200,000 characters
    /// loaded in under 50 ms and took 57 MB); phase 0's measurements on
    /// GitHub (`FORMATTED_MEASURE`) are to confirm or move it.
    static let maximumWindowLength: Int = {
        #if os(iOS)
        #if DEBUG
        // An interface test times VoiceOver in longer pages (FR95).
        if let asked = PhoneLaunchRequest.formattedWindow(ProcessInfo.processInfo.environment) { return asked }
        #endif
        #endif
        return 200_000
    }()

    // MARK: - The Person's Choices

    /// How the person has the text follow the speech (FR78's phase 2), from
    /// Settings: the Formatted Text section of the Mac's Playback tab, and
    /// the Reading section of the iPhone's Settings.
    struct Following: Equatable, Sendable {
        /// Highlight each word: whether the word being spoken is painted as
        /// well as its sentence.
        var highlightsEachWord = true
        /// Move VoiceOver to the spoken paragraph: whether VoiceOver, while
        /// it is in the text, is moved to each new paragraph speech reaches.
        var movesVoiceOver = false
        /// Play from VoiceOver's place: whether Play, asked for by a key or
        /// VoiceOver's own gesture while the book is paused and VoiceOver is
        /// in the text, starts from VoiceOver's paragraph.
        var playsFromVoiceOverPlace = false
    }

    /// The preference that keeps Move VoiceOver to the spoken paragraph, on
    /// each device alone (`ConfigService.AppConfig.Portability.localStoreKeys`),
    /// as how the text is shown is: off until the person turns it on.
    ///
    /// On the iPhone it took the place of Follow in Braille, the plain
    /// text's switch for the same wish, so until the person sets it, it
    /// reads what Follow in Braille was left at (`carriedKey`), and their
    /// choice is kept.
    static let movesVoiceOverPreference = StoredPreference<Bool>(
        key: "movesVoiceOverToSpokenParagraph", // l10n: no (a preferences key)
        read: { store, key in
            store.object(forKey: key) as? Bool ?? store.bool(forKey: carriedKey)
        },
        write: { value, store, key in store.set(value, forKey: key) }
    )

    /// The key the iPhone's Follow in Braille was kept under, whose value
    /// Move VoiceOver to the spoken paragraph starts from. Nothing writes it
    /// any more.
    static let carriedKey = "phoneFollowInBraille" // l10n: no (a preferences key)

    // MARK: - What Is Painted

    /// The two ranges the view paints, in UTF-16 offsets of the chapter's
    /// reading text; an empty range paints nothing.
    struct Ranges: Equatable, Sendable {
        /// The sentence being spoken.
        var sentence: Range<Int>
        /// The word being spoken.
        var word: Range<Int>

        /// Nothing painted.
        static let none = Ranges(sentence: 0..<0, word: 0..<0)

        /// These ranges as the person has them painted: without the word
        /// when Highlight each word is off.
        func painted(highlightingEachWord: Bool) -> Ranges {
            highlightingEachWord ? self : Ranges(sentence: sentence, word: 0..<0)
        }
    }

    /// The sentence and the word at `offset` in `text`.
    ///
    /// The sentence is the one the iPhone's plain text highlights
    /// (`SpokenSentencePolicy.spokenSentence`), kept inside `block`, the block
    /// of the page that holds the place. No blank line stands between the
    /// cells of a table's row, so a cell's words without a mark that ends a
    /// sentence would otherwise run on into the next cell's, and the first
    /// cell would stay marked as the spoken block while the next is read.
    /// Only the block's own text is searched.
    /// It is found again only when the place has left `cached`'s sentence,
    /// so a tick inside a sentence costs the word alone.
    ///
    /// The word is the one that holds the place (`String.wordRange(at:within:)`);
    /// a place on the white space just after a word paints that word, and
    /// one with white space before it too paints none. A place at or past
    /// the text's end paints nothing.
    ///
    /// While the name of a cell's column is said, which stands in the page's
    /// header row and not in the cell (`FormattedBlock.spokenStart`), the
    /// cell's first sentence is painted, and no word of it.
    ///
    /// - Parameters:
    ///   - text: The chapter's reading text.
    ///   - offset: The place, in UTF-16 units.
    ///   - cached: The ranges last found, or nil.
    ///   - block: The block that holds the place; nil, or a block the
    ///     place is not in, leaves the sentence as it is.
    static func ranges(in text: String, at offset: Int, cached: Ranges?, block: FormattedBlock? = nil) -> Ranges {
        if let block, block.spokenRange.contains(offset), offset < block.range.lowerBound {
            let start = ranges(in: text, at: block.range.lowerBound, cached: cached, block: block)
            return Ranges(sentence: start.sentence, word: 0..<0)
        }
        let sentence: Range<Int>
        if let cached, cached.sentence.contains(offset) {
            sentence = cached.sentence
        } else if let found = spokenSentence(in: text, at: offset, block: block?.range) {
            sentence = found
        } else {
            return .none
        }
        let word = text.wordRange(at: text.index(atUTF16Offset: offset))
        return Ranges(sentence: sentence, word: text.utf16Offset(of: word.lowerBound)..<text.utf16Offset(of: word.upperBound))
    }

    /// The sentence at `offset`, sought in `block`'s text alone when the
    /// block holds the place, which keeps it inside the block; in all of
    /// `text` otherwise.
    private static func spokenSentence(in text: String, at offset: Int, block: Range<Int>?) -> Range<Int>? {
        guard let block = block?.clamped(to: 0..<text.utf16Length), block.contains(offset) else {
            return SpokenSentencePolicy.spokenSentence(inPassage: text, passageStart: 0, place: offset)
        }
        return SpokenSentencePolicy.spokenSentence(inPassage: stretch(block, of: text), passageStart: block.lowerBound, place: offset)
            .map { ($0.lowerBound + block.lowerBound)..<($0.upperBound + block.lowerBound) }
    }

    // MARK: - The Window

    /// The part of `text`, the reading text of chapter `chapterIndex`, to
    /// show for a place at `offset`: all of it up to `maximumLength`, and
    /// otherwise the reader's own window around the place, which keeps whole
    /// paragraphs where it can (`VisibleTextWindowPolicy.bounds`). With
    /// `pages`, the book's pages, it is the page the place is on (FR95), or a
    /// window of a page that is longer than that.
    static func window(
        in text: String,
        around offset: Int,
        chapterIndex: Int = 0,
        pages: BookPages? = nil,
        maximumLength: Int = maximumWindowLength
    ) -> Range<Int> {
        let span = span(in: text, around: offset, chapterIndex: chapterIndex, pages: pages)
        guard span.count > maximumLength else { return span }
        return cut(in: text, around: offset, within: span, maximumLength: maximumLength)
    }

    /// The reader's own window of `text` around `offset`, cut from `span`
    /// alone, a page or the whole chapter, so that a page's window ends where
    /// the page does and holds none of the next one.
    private static func cut(in text: String, around offset: Int, within span: Range<Int>, maximumLength: Int) -> Range<Int> {
        guard span.count < text.utf16Length else {
            return VisibleTextWindowPolicy.bounds(in: text, around: offset, maximumLength: maximumLength)
        }
        let start = span.lowerBound
        let window = VisibleTextWindowPolicy.bounds(in: stretch(span, of: text), around: offset - start, maximumLength: maximumLength)
        return (window.lowerBound + start)..<(window.upperBound + start)
    }

    /// The part of `text` at `range`, its units decoded as they are, so that
    /// it is as long as the range (one may end between a carriage return and
    /// its line feed, which a Character holds whole).
    private static func stretch(_ range: Range<Int>, of text: String) -> String {
        let units = text.utf16
        let start = units.index(units.startIndex, offsetBy: range.lowerBound)
        return String(decoding: units[start..<units.index(start, offsetBy: range.count)], as: UTF16.self)
    }

    /// What the view shows at once around `offset` of `text`, the reading
    /// text of chapter `chapterIndex`, unless it is too long: the whole
    /// chapter, or, with `pages`, the page there (FR95).
    ///
    /// A page runs from where it begins, which is always a word
    /// (`PageBreak.firstWordStart`), to where the next one does, wherever in
    /// a paragraph, a list, or a table that is, and never past the chapter.
    /// White space at the chapter's start or end is part of its first or
    /// last page, so no page is empty.
    private static func span(in text: String, around offset: Int, chapterIndex: Int, pages: BookPages?) -> Range<Int> {
        let units = text.utf16
        let whole = 0..<units.count
        guard let pages,
              let first = units.firstIndex(where: { !FormattedChapterWriter.isBlank($0) }),
              let last = units.lastIndex(where: { !FormattedChapterWriter.isBlank($0) }) else { return whole }
        let words = text.utf16Offset(of: first)...text.utf16Offset(of: last)
        /// Where page `index` begins in this chapter; nil for a page that
        /// begins in another, or with none of the chapter's words before it.
        func start(ofPage index: Int) -> Int? {
            guard pages.breaks.indices.contains(index), pages.breaks[index].chapterIndex == chapterIndex else { return nil }
            let start = pages.breaks[index].characterOffset
            return start > words.lowerBound && start <= words.upperBound ? start : nil
        }
        let place = min(max(offset, words.lowerBound), words.upperBound)
        let index = pages.index(ofPageAtChapter: chapterIndex, offset: place) ?? -1
        return (start(ofPage: index) ?? 0)..<(start(ofPage: index + 1) ?? whole.upperBound)
    }

    /// The page breaks that `window`, a page of chapter `chapterIndex` whose
    /// reading text is `length` units long, is written with (FR95): the
    /// chapter's, but for the next page's, which begins where the window ends
    /// and is announced there. They are the book's own (`DocumentContent.pages`),
    /// in which a page that begins after a chapter's last word begins the next
    /// chapter.
    static func breaks(
        of pages: BookPages, inChapter chapterIndex: Int, writtenIn window: Range<Int>, ofLength length: Int
    ) -> [PageBreak] {
        pages.breaks.filter {
            $0.chapterIndex == chapterIndex && ($0.characterOffset < window.upperBound || window.upperBound == length)
        }
    }

    /// Which of a long chapter's parts, or of the book's pages, a part
    /// button asks for.
    enum PartDirection: Equatable, Sendable {
        /// Previous part, or Previous page: the text just before the window
        /// shown.
        case previous
        /// Next part, or Next page: the text just after it.
        case next
    }

    /// The window Previous part or Next part shows, for a chapter whose
    /// window shown is `shown`: the text that follows it, or comes before
    /// it, up to `maximumLength`, with not a character between the two left
    /// out or shown twice. Its far edge is cut as any window's is, on a
    /// paragraph where it can be (`VisibleTextWindowPolicy.bounds`). With
    /// `pages`, the book's pages, it is the whole page there (FR95), or the
    /// next part of a page longer than that. Nil when the window shown
    /// already reaches that end of the chapter.
    static func part(
        _ direction: PartDirection,
        of text: String,
        from shown: Range<Int>,
        chapterIndex: Int = 0,
        pages: BookPages? = nil,
        maximumLength: Int = maximumWindowLength
    ) -> Range<Int>? {
        let length = text.utf16Length
        let half = maximumLength / 2
        let next = direction == .next
        guard next ? shown.upperBound < length : shown.lowerBound > 0 else { return nil }
        let span = span(
            in: text, around: next ? shown.upperBound : shown.lowerBound - 1, chapterIndex: chapterIndex, pages: pages
        )
        guard span.count > maximumLength else { return span }
        switch direction {
        case .next:
            // A window cut around the middle of the part, begun where the
            // window shown ends.
            let cut = cut(in: text, around: shown.upperBound + half, within: span, maximumLength: maximumLength)
            return shown.upperBound..<max(cut.upperBound, shown.upperBound)
        case .previous:
            let cut = cut(in: text, around: shown.lowerBound - half, within: span, maximumLength: maximumLength)
            return min(cut.lowerBound, shown.lowerBound)..<shown.lowerBound
        }
    }

    /// What the view shows: a window of a chapter.
    struct Shown: Equatable, Sendable {
        /// The chapter shown.
        var chapterIndex: Int
        /// The part of it shown, in UTF-16 offsets.
        var window: Range<Int>
        /// The length of the chapter's whole reading text.
        var textLength: Int
    }

    // MARK: - When the View Moves

    /// Whether the view may scroll, move its window, or change chapter: only
    /// while focus is outside it, unless the person has VoiceOver move with
    /// the speech, and not within a few seconds of the person's own scroll,
    /// as the iPhone's plain text holds still
    /// (`SpokenSentencePolicy.highlightFollows`).
    ///
    /// - Parameters:
    ///   - focusIsInView: Whether keyboard focus, and so VoiceOver's cursor,
    ///     is in the formatted text.
    ///   - movesVoiceOver: Whether Move VoiceOver to the spoken paragraph is
    ///     on, so the text may move under VoiceOver, which moves with it.
    ///   - secondsSinceScroll: How long ago the person last scrolled the
    ///     view, or used Previous part or Next part; nil when they have not
    ///     since it was shown.
    static func mayMove(focusIsInView: Bool, movesVoiceOver: Bool = false, secondsSinceScroll: TimeInterval?) -> Bool {
        SpokenSentencePolicy.highlightFollows(
            hasFocus: focusIsInView,
            followsInBraille: movesVoiceOver,
            secondsSinceScroll: secondsSinceScroll
        )
    }

    // MARK: - Following VoiceOver

    /// Whether VoiceOver is moved to the paragraph speech has reached (Move
    /// VoiceOver to the spoken paragraph): only while the setting is on and
    /// VoiceOver is in the text, and only when speech has come to another
    /// paragraph than the one it was last seen in. So VoiceOver is never
    /// brought into the text from outside it, a person who reads elsewhere
    /// in the text while the book is paused is left there, and no timer
    /// brings VoiceOver back: only the book's own move does.
    ///
    /// - Parameters:
    ///   - spokenBlock: The block of the page shown that holds the spoken
    ///     place; nil when the page does not hold it.
    ///   - lastSpokenBlock: The block speech was in when this was last
    ///     asked of the page shown; nil when it was in none, or the page is
    ///     new.
    ///   - settingIsOn: Whether Move VoiceOver to the spoken paragraph is on.
    ///   - focusIsInView: Whether VoiceOver is in the formatted text.
    static func movesVoiceOver(
        to spokenBlock: Int?,
        from lastSpokenBlock: Int?,
        settingIsOn: Bool,
        focusIsInView: Bool
    ) -> Bool {
        settingIsOn && focusIsInView && spokenBlock != nil && spokenBlock != lastSpokenBlock
    }

    /// Where Play starts when it is asked for from VoiceOver's place (Play
    /// from VoiceOver's place): the start of VoiceOver's paragraph, as an
    /// offset in the chapter shown. Nil, which plays as Play always does
    /// (from where speech stopped), when the setting is off, VoiceOver is
    /// not in the text or is on no paragraph of it, or VoiceOver's paragraph
    /// is the one speech stopped in.
    ///
    /// - Parameters:
    ///   - settingIsOn: Whether Play from VoiceOver's place is on.
    ///   - focusIsInView: Whether VoiceOver is in the formatted text.
    ///   - focusedBlock: Where the paragraph VoiceOver is on stands in the
    ///     chapter shown; nil when VoiceOver is on none.
    ///   - shownChapter: The chapter the page shows.
    ///   - spoken: Where speech stopped; nil when the reader has given no
    ///     place.
    static func playStart(
        settingIsOn: Bool,
        focusIsInView: Bool,
        focusedBlock: Range<Int>?,
        shownChapter: Int,
        spoken: ReaderSpokenPlace?
    ) -> Int? {
        guard settingIsOn, focusIsInView, let focusedBlock else { return nil }
        if let spoken, spoken.chapterIndex == shownChapter, focusedBlock.contains(spoken.offset) { return nil }
        return focusedBlock.lowerBound
    }

    /// Whether the page marks the paragraph speech is in as the current one
    /// (`aria-current="location"`), which VoiceOver names on that paragraph:
    /// only while the book rests there, paused or stopped, and nothing will
    /// play it on by itself (question 83's answer a, B58).
    ///
    /// The iPhone's VoiceOver says "Current location" by itself at each
    /// change of the mark, wherever it is, so a mark that went with the
    /// speech had it speak at every paragraph while the book played. So the
    /// mark never changes while the book plays, and a person who pauses to
    /// read finds it on the paragraph speech stopped in. A book Where Am I?
    /// paused as it played counts as playing, since the announcement's end
    /// plays it on: marked, it would have VoiceOver talk over the
    /// announcement, and unmarked again a few seconds later.
    ///
    /// - Parameters:
    ///   - isPaused: Whether the book is paused or stopped.
    ///   - willPlayOn: Whether it will play on by itself: Where Am I? paused
    ///     it as it played, and plays it again as the announcement ends.
    static func marksSpokenBlock(isPaused: Bool, willPlayOn: Bool) -> Bool {
        isPaused && !willPlayOn
    }

    // MARK: - VoiceOver Goes Along with a Command

    /// How long after the listener's latest skip or jump the text and
    /// VoiceOver go to the new place (`FormattedTextCoordinator
    /// .commandMoved(to:)`): longer than the skip keys pass a press over
    /// (`ReaderViewModel.skipDebounceWindow`), so that quick presses make one
    /// landing, at the last one's place.
    static let landingDelay: TimeInterval = 0.5

    // MARK: - A Focus That Waits for Its Page

    /// Whether a focus asked for while a page loaded is still given once
    /// the page is ready (B57): only if the person has not moved elsewhere
    /// in between, since giving it then would pull the keyboard, and
    /// VoiceOver with it, back into the text.
    ///
    /// They moved elsewhere when the view's window is no longer the one
    /// they work in, or when a view outside the text holds the keyboard that
    /// did not hold it when the focus was asked for. A keyboard that went
    /// from a view to no view moved nowhere: the text a switch replaced
    /// gives the keyboard up as it goes.
    ///
    /// - Parameters:
    ///   - windowIsActive: Whether the view's window is the key window.
    ///   - keyboardHolderAtRequest: The view outside the text that held the
    ///     keyboard when the focus was asked for, or nil.
    ///   - keyboardHolderNow: The view outside the text that holds it now,
    ///     or nil.
    static func pendingFocusStands(
        windowIsActive: Bool,
        keyboardHolderAtRequest: ObjectIdentifier?,
        keyboardHolderNow: ObjectIdentifier?
    ) -> Bool {
        windowIsActive && (keyboardHolderNow == nil || keyboardHolderNow == keyboardHolderAtRequest)
    }

    // MARK: - Where VoiceOver Is, on the iPhone

    /// Where an element VoiceOver landed on stands, for the iPhone's formatted
    /// text (`voiceOverLanding(focused:view:viewIsCovered:)`).
    enum VoiceOverLanding: Equatable, Sendable {
        /// On the text. Not where in it: the iPhone names the web view's
        /// element for every one in the page (docs: Focus and VoiceOver).
        case inText
        /// Off the text: on another control, or on a screen over the reader.
        case outside
        /// Somewhere the app cannot place: VoiceOver runs, but no element the
        /// app can read a frame of is focused, as when VoiceOver is on an
        /// element of WebKit's own process. The view holds still, as with
        /// VoiceOver in the text, since it may be.
        case unknown
    }

    /// Where the element VoiceOver focused stands, by its frame.
    ///
    /// The iPhone's VoiceOver moves no keyboard focus, so the app is told
    /// which element VoiceOver focused
    /// (`UIAccessibility.elementFocusedNotification`) and compares frames.
    /// - While a screen covers the reader (a sheet or an alert), VoiceOver
    ///   is on that screen, not in the text, wherever its element lies.
    /// - With no element, or one with no frame, the place is unknown, and
    ///   the view holds still: VoiceOver may be in the text, on an element
    ///   the app cannot read. (Taken for "outside", as before, the view
    ///   would scroll under VoiceOver as speech moved.)
    /// - The element is in the text when its frame lies within the view's
    ///   width and shares some of its height: a paragraph taller than the
    ///   view, or scrolled half out of it, is still in it, while Play, right
    ///   under the view, is not.
    ///
    /// - Parameters:
    ///   - focused: The frame of the element VoiceOver focused, in screen
    ///     coordinates; nil when there is none the app can read.
    ///   - view: The web view's frame, in screen coordinates.
    ///   - viewIsCovered: Whether a screen is presented over the reader.
    static func voiceOverLanding(focused: CGRect?, view: CGRect, viewIsCovered: Bool) -> VoiceOverLanding {
        guard !viewIsCovered else { return .outside }
        guard let focused, !focused.isEmpty else { return .unknown }
        guard !view.isEmpty, focused.minX >= view.minX - frameSlack, focused.maxX <= view.maxX + frameSlack else {
            return .outside
        }
        let shared = focused.intersection(view)
        return shared.isNull || shared.height < 1 ? .outside : .inText
    }

    /// Whether the iPhone's VoiceOver is in the formatted text, from the two
    /// kinds of news the app gets of it: VoiceOver's landings, read by
    /// `voiceOverLanding(focused:view:viewIsCovered:)`, and the focus the
    /// page reports. The page's focus is how a move of VoiceOver's inside
    /// web content reaches the app if WebKit gives the paragraph VoiceOver
    /// lands on the page's focus, as the Mac's probe saw (unverified on an
    /// iPhone). Each piece of news replaces the last.
    struct VoiceOverPresence: Equatable, Sendable {
        /// A change of place, which the platform's view acts on.
        enum Change: Equatable, Sendable {
            /// VoiceOver came into the text.
            case entered
            /// VoiceOver left the text.
            case left
        }

        /// Whether VoiceOver is in the text, as far as the app can tell.
        private(set) var isInText = false

        /// VoiceOver landed: in the text, or where the app cannot tell, it is
        /// in; elsewhere it is out. Nil says VoiceOver is off, so out.
        /// Returns the change, if the place changed.
        mutating func land(_ landing: VoiceOverLanding?) -> Change? {
            switch landing {
            case .inText?, .unknown?: return set(true)
            case .outside?, nil: return set(false)
            }
        }

        /// The page reported focus on one of its elements: VoiceOver is in
        /// the text, while it runs. Without VoiceOver it says nothing, since
        /// a finger's tap gives a paragraph the page's focus too.
        mutating func pageFocused(voiceOverRuns: Bool) -> Change? {
            voiceOverRuns ? set(true) : nil
        }

        /// Puts VoiceOver in or out of the text, and returns the change.
        private mutating func set(_ inText: Bool) -> Change? {
            guard inText != isInText else { return nil }
            isInText = inText
            return inText ? .entered : .left
        }
    }

    /// The longest time, in seconds, from the page's focus to VoiceOver's
    /// landing on it, measured at 0 to 0.17 on GitHub's simulator. A later one
    /// is a move of the listener's, and none means VoiceOver was there already.
    static let landingAfterFocus: TimeInterval = 0.5

    /// The same on a page that has just come in, where VoiceOver can't have
    /// been already. After a press of the page's button it is still busy with
    /// the press: measured at 0.10 to 0.77, in 25 presses.
    static let landingOnNewPage: TimeInterval = 1.5

    /// How far, in points, a focused element's sides may stand outside the
    /// view's and still count as within its width: a rounding's worth.
    static let frameSlack: CGFloat = 1

    // MARK: - Clicks

    /// How long after a tap on a paragraph a second tap on it makes a double
    /// tap, on the iPhone, where the page gets each tap as a click of its
    /// own. An estimate: UIKit does not publish its own double-tap time.
    static let doubleTapSeconds: TimeInterval = 0.4

    /// Whether a single click on a paragraph counts as activating it.
    ///
    /// - While VoiceOver runs where its press comes as a plain click (the
    ///   iPhone), every click does: a touch's click and VoiceOver's look
    ///   alike, and with VoiceOver on, a click is its double tap.
    /// - Otherwise only a second click on the same paragraph within
    ///   `doubleTapSeconds` does, where the page cannot count taps itself;
    ///   where it can (the Mac, by the click's `detail`), none does.
    ///
    /// - Parameters:
    ///   - voiceOverRuns: Whether VoiceOver runs and presses by plain clicks.
    ///   - secondsSinceClickOnBlock: How long ago the same paragraph was
    ///     last clicked once; nil when the last click was elsewhere, or
    ///     there was none.
    ///   - doubleTapSeconds: The double tap's time, or nil where the page
    ///     counts taps itself.
    static func clickActivates(
        voiceOverRuns: Bool,
        secondsSinceClickOnBlock: TimeInterval?,
        doubleTapSeconds: TimeInterval?
    ) -> Bool {
        if voiceOverRuns { return true }
        guard let doubleTapSeconds, let secondsSinceClickOnBlock else { return false }
        return secondsSinceClickOnBlock >= 0 && secondsSinceClickOnBlock <= doubleTapSeconds
    }

    /// What the view does about a place.
    enum Step: Equatable, Sendable {
        /// Write and load `window` of the place's chapter.
        case load(window: Range<Int>)
        /// Paint the place in the page shown, scrolling to it or not.
        case paint(scrolls: Bool)
        /// Paint nothing: speech is somewhere the page shown does not hold,
        /// and the view may not move there yet.
        case clear
    }

    /// What the view does about `place`, in the chapter whose reading text
    /// is `text`.
    ///
    /// - With nothing shown it loads, whatever has focus: there is nothing
    ///   to hold still.
    /// - When the page shown is the wrong one, it loads the right one if it
    ///   may move. The page is wrong when it shows another chapter, or a
    ///   window the place has left or come to the edge of
    ///   (`VisibleTextWindowPolicy.shouldRefresh`) while a window cut around
    ///   the place would be a different one; near a long chapter's ends the
    ///   same window comes back, and nothing loads. With `pages`, the book's
    ///   pages, it is wrong when it is not the page the place is on (FR95).
    /// - When it may not move, it keeps the page: it paints the place where
    ///   the page still holds it, and paints nothing where it does not.
    /// - Otherwise it paints, scrolling only if it may move.
    static func step(
        for place: ReaderSpokenPlace,
        in text: String,
        shown: Shown?,
        mayMove: Bool,
        pages: BookPages? = nil,
        maximumLength: Int = maximumWindowLength
    ) -> Step {
        let textLength = text.utf16Length
        // The window a load would show, cut only when it is asked for.
        let cut = {
            window(in: text, around: place.offset, chapterIndex: place.chapterIndex, pages: pages, maximumLength: maximumLength)
        }
        guard let shown else { return .load(window: cut()) }

        let sameChapter = shown.chapterIndex == place.chapterIndex && shown.textLength == textLength
        // The chapter, or the page, the place is in.
        let span = span(in: text, around: place.offset, chapterIndex: place.chapterIndex, pages: pages)
        // The window to load, when the page shown is the wrong one.
        var target: Range<Int>?
        if !sameChapter {
            target = cut()
        } else if shown.window != span, VisibleTextWindowPolicy.shouldRefresh(
            chapterTextLength: span.count,
            maximumDisplayLength: maximumLength,
            cachedChapterIndex: shown.chapterIndex,
            windowStart: shown.window.lowerBound,
            windowEnd: shown.window.upperBound,
            chapterIndex: place.chapterIndex,
            offset: place.offset,
            guardFraction: ReaderViewModel.visibleTextWindowGuardFraction
        ) {
            let candidate = cut()
            target = candidate == shown.window ? nil : candidate
        }

        guard let target else { return .paint(scrolls: mayMove) }
        if mayMove { return .load(window: target) }
        return sameChapter && shown.window.contains(place.offset) ? .paint(scrolls: false) : .clear
    }
}
