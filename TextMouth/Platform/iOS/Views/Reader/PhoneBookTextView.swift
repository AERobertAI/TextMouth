import SwiftUI
import TextMouthParsers
import UIKit

/// Book content: the book's text, as the Mac's reader has it above the
/// playback controls, and how a braille reader reads the book (the spec,
/// under "Book content"; the engineering review's F16).
///
/// A read-only text view, so VoiceOver gives it Lines, Words, and Characters
/// on the rotor, a cursor on a braille display, and panning, without further
/// code. Its passage starts at the sentence at the reading position; what
/// changes it, and when, is `PhonePassagePolicy`'s.
///
/// One scrollable text area, as Voice Dream Reader has (FR48): one element
/// for VoiceOver, never one per paragraph, so a swipe passes the whole text
/// at once. The sentence at the reading place is highlighted for sight, and
/// while the book plays the highlight moves with the speech once a second
/// and the text scrolls to keep it in view, but only while VoiceOver's focus
/// is elsewhere (or Follow in Braille is on): nothing is posted to VoiceOver
/// and no focus moves, so a person reading the text by speech or braille
/// keeps their place. Where the speech is reaches VoiceOver as the passage's
/// start, which is the sentence at the place whenever focus arrives (within
/// the 10-second refresh), and as Where Am I?'s value.
///
/// An audiobook with a transcript shows the transcript, as the Mac's reader
/// does (`ReaderViewModel.shownText`). Its reading place counts time, so a
/// place in the text is turned into the time its sentence was heard, and
/// back (`cursor(atTextOffset:chapterIndex:of:in:)`, `cursorInShownText`).
///
/// Nothing here has run on iOS. Unverified, and on the hand-check list:
/// whether a selectable text view's selection follows VoiceOver's cursor or a
/// router key; how the Sentences rotor behaves; paging by three-finger swipe.
struct PhoneBookContent: UIViewRepresentable {
    /// The reader's model, whose reader the text is read from.
    let model: PhoneReaderModel
    /// What the screen shows of the book now, from the session's snapshot:
    /// a change of book, of loading, or of playing reaches the text here.
    let snapshot: PhoneReaderSnapshot?
    /// Whether Settings' Move VoiceOver to the spoken paragraph is on, which
    /// was Follow in Braille (FR78), asked at each tick.
    let followsInBraille: @MainActor () -> Bool

    func makeUIView(context: Context) -> PhoneBookTextView {
        let view = PhoneBookTextView()
        // Known by its kind, so a landing here ends the arrival's pull to Play. Only as it is made: an update that comes as the
        // view goes would take the name back from the formatted page (B389).
        PhoneFocusRegistry.shared.register(view, as: .bookContent)
        view.attach(model: model, followsInBraille: followsInBraille)
        view.snapshotChanged(to: snapshot)
        return view
    }

    func updateUIView(_ view: PhoneBookTextView, context: Context) {
        view.attach(model: model, followsInBraille: followsInBraille)
        view.snapshotChanged(to: snapshot)
    }

    /// Stops the tick and the observers as the view goes.
    static func dismantleUIView(_ view: PhoneBookTextView, coordinator: ()) {
        view.detach()
    }
}

/// The text view under Book content.
final class PhoneBookTextView: UITextView {
    /// The reader's model.
    private weak var model: PhoneReaderModel?
    /// Whether Follow in Braille is on.
    private var followsInBraille: @MainActor () -> Bool = { false }

    /// What the text shows: the passage of a chapter, or a stand-in such as
    /// "Loading Moby-Dick".
    private struct Shown: Equatable {
        /// The book shown.
        let bookID: UUID
        /// Both edges for the next turn, or nil for a stand-in.
        let page: PhonePassagePolicy.Page?
        /// The first displayed character in the chapter, past any padding
        /// longer than a page. Selection and highlighting count from here.
        let start: Int
        /// The words shown.
        let text: String
    }

    /// What the text shows now.
    private var shown: Shown?
    /// The edges of pages turned since the passage last followed the book.
    private var paging = PhonePassagePolicy.Paging()

    /// Snapshot only the selected part of this reader's displayed passage.
    /// A cursor, a loading message or another reader's view cannot supply it.
    func selectionForExport(of reader: ReaderViewModel) -> String? {
        guard model?.reader === reader, let shown, shown.bookID == reader.book.id, shown.page != nil else { return nil }
        return ReaderViewModel.selectedPassage(selectedRange, in: text, showing: shown.text)
    }

    /// The book's text the passage shown is from, which its places are counted
    /// in: the reader's, or, while VoiceOver is in a passage whose text has
    /// been replaced, the one from before.
    private var shownContent: DocumentContent?
    /// Whether VoiceOver's focus is on the text.
    private(set) var hasFocus = false
    /// The snapshot last seen, to tell a load's end and a pause.
    private var lastSnapshot: PhoneReaderSnapshot?
    /// The passage offset the Sentences rotor last reached, for Listen from
    /// Here; forgotten when the passage changes.
    private var rotorSentence: Int?
    /// Whether this view turned off the screen's sleep, which it puts back.
    private var endScreenHold: (@MainActor () -> Void)?
    /// The one-second tick while the app is active and the view on screen:
    /// it moves the highlight each time, and asks for the passage's
    /// 10-second refresh when that is due.
    private var tick: Timer?
    /// When the tick last asked for the passage's refresh.
    private var lastRefresh = Date.distantPast
    /// The highlighted sentence, as a range in the passage; nil for none.
    private var highlighted: Range<Int>?
    /// The reading place the highlight was last placed for; nil since the
    /// passage changed. The tick does nothing more while the place stays here.
    private var highlightedPlace: TextPlace?
    /// When the person last scrolled the text by touch; nil since it was shown.
    private var lastTouchScroll: Date?
    /// The highlight's color: the system's yellow, faint enough to read
    /// through in light and dark appearance.
    private static let highlightColor = UIColor.systemYellow.withAlphaComponent(0.35)
    /// The app's activity observers.
    private var observers: [NSObjectProtocol] = []
    /// Whether the app went to the background since it was last active, so
    /// that a return from Control Center isn't taken for one.
    private var wasInBackground = false

    /// A read-only, selectable text view that scrolls inside a fixed height
    /// and follows the text size.
    init() {
        super.init(frame: .zero, textContainer: nil)
        isEditable = false
        isSelectable = true
        isScrollEnabled = true
        font = UIFont.preferredFont(forTextStyle: .body)
        adjustsFontForContentSizeCategory = true
        backgroundColor = .secondarySystemBackground
        layer.cornerRadius = 8
        textContainerInset = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        accessibilityTextualContext = .narrative
        // One element, so VoiceOver never splits the text by paragraph and a
        // single swipe passes it (FR48); its rotor still moves through it by
        // line, word, and character, as for the Mac's twin `ReadOnlyTextArea`.
        isAccessibilityElement = true
        // Told of the person's own scrolls, which hold the highlight back.
        delegate = self
    }

    /// Not made from a storyboard.
    required init?(coder: NSCoder) {
        return nil
    }

    /// Takes the model and the switch, and starts following the app's
    /// activity once.
    func attach(model: PhoneReaderModel, followsInBraille: @escaping @MainActor () -> Bool) {
        self.model = model
        self.followsInBraille = followsInBraille
        model.placeDidMove = { [weak self] in
            self?.passageEvent(.movedWhilePaused)
        }
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        // Each observer is told on the main queue, then claims the main actor.
        observers.append(center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.wasInBackground = true
                self?.stopTick()
            }
        })
        observers.append(center.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.startTick()
                if self.wasInBackground {
                    self.wasInBackground = false
                    self.passageEvent(.cameBack)
                }
            }
        })
        startTick()
    }

    /// Stops the tick and the observers, and gives back the screen's sleep.
    func detach() {
        stopTick()
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers = []
        allowScreenSleep()
    }

    // MARK: - What Changes the Text

    /// A new snapshot: the book loaded, paused, or changed to the next one, or
    /// its text was replaced.
    func snapshotChanged(to snapshot: PhoneReaderSnapshot?) {
        let previous = lastSnapshot
        lastSnapshot = snapshot
        guard let snapshot else { return }
        if previous?.bookID != snapshot.bookID || previous?.isLoading != snapshot.isLoading || shown == nil {
            passageEvent(.loaded)
        } else if previous?.textDigest != snapshot.textDigest {
            // Nobody is in the middle of a stand-in, which the text follows at once.
            passageEvent(shown?.page == nil ? .loaded : .replaced)
        } else if previous?.isPlaying == true, !snapshot.isPlaying {
            passageEvent(.paused)
        }
    }

    /// Asks the policy whether `event` changes the text, and shows the
    /// passage at the reading position if it does.
    func passageEvent(_ event: PhonePassagePolicy.Event) {
        guard let model, let reader = model.reader else { return }
        let isPlaying = reader.isPlaybackUnderWay
        guard PhonePassagePolicy.changesPassage(
            on: event,
            hasFocus: hasFocus,
            isPlaying: isPlaying,
            followsInBraille: followsInBraille()
        ) else { return }
        showPlace(of: reader)
    }

    /// The text shown of chapter `index` of `content`: its own, or, for an
    /// audiobook with a transcript, the transcript's.
    private static func text(of content: DocumentContent, chapter index: Int) -> String {
        ReaderViewModel.shownText(of: content, chapterIndex: index, cursorOffset: 0).text
    }

    /// Following the reader starts a new run of pages at the sentence being
    /// read, or shows the stand-in while there's no text to show.
    private func showPlace(of reader: ReaderViewModel) {
        let content = reader.content
        let next: Shown
        if let state = model?.state, let standIn = PhoneReaderControls.bookContentStandIn(in: state) {
            next = Shown(bookID: reader.book.id, page: nil, start: 0, text: standIn)
        } else if let content,
                  // A place in a chapter with no text (a cover that is only an
                  // image) shows the next chapter's first passage, as Play
                  // would read it, rather than an empty Book content.
                  let place = PhonePassagePolicy.placeToShow(
                      chapter: reader.currentChapterIndex,
                      offset: reader.cursorInShownText,
                      chapterCount: content.chapters.count,
                      hasWords: { ReaderViewModel.hasSpeakableText(Self.text(of: content, chapter: $0)) }
                  ) {
            let text = Self.text(of: content, chapter: place.chapter)
            let range = PhonePassagePolicy.passage(in: text, at: place.offset, maximumLength: ReaderViewModel.maxDisplayChars) {
                ReaderViewModel.transcriptSentenceStart(in: content, chapterIndex: place.chapter, textOffset: $0)
            }
            next = Self.showing(.init(chapter: place.chapter, range: range), in: text, bookID: reader.book.id)
        } else {
            return
        }
        paging = PhonePassagePolicy.Paging()
        show(next, in: content, of: reader)
    }

    /// Install a passage only if it changed. A turned page already has
    /// both edges, so don't take it back to a sentence on the page before.
    private func show(_ next: Shown, in content: DocumentContent?, of reader: ReaderViewModel) {
        shownContent = content
        guard next != shown else { return }
        shown = next
        rotorSentence = nil
        highlighted = nil
        highlightedPlace = nil
        lastTouchScroll = nil
        text = next.text
        selectedRange = NSRange(location: 0, length: 0)
        setContentOffset(.zero, animated: false)
        // The new passage starts at the place: its first sentence is lit.
        moveHighlight(of: reader, scrolls: false)
    }

    // MARK: - The Highlighted Sentence (FR48)

    /// Lights the sentence at `reader`'s place in the passage shown, and, when
    /// `scrolls`, brings it into view. Only the text's background changes,
    /// never its characters, and nothing is posted to VoiceOver.
    private func moveHighlight(of reader: ReaderViewModel, scrolls: Bool) {
        guard let shown, let content = shownContent, let chapter = shown.page?.chapter else { return }
        highlightedPlace = reader.cursorPlace
        // The words that the cursor names (FR113) are counted in the
        // reader's own text; a text from before it has only their time.
        let passage = content.transcript === reader.content?.transcript ? reader.passageCursor : nil
        let sentence = reader.currentChapterIndex == chapter
            ? SpokenSentencePolicy.spokenSentence(
                inPassage: shown.text,
                passageStart: shown.start,
                place: ReaderViewModel.shownText(
                    of: content, chapterIndex: chapter, cursorOffset: reader.currentCharacterOffset, passage: passage
                ).offset
            )
            : nil
        guard sentence != highlighted else { return }
        let storage = textStorage
        let length = storage.length
        if let old = highlighted, old.upperBound <= length {
            storage.removeAttribute(.backgroundColor, range: NSRange(location: old.lowerBound, length: old.count))
        }
        highlighted = sentence
        guard let sentence, sentence.upperBound <= length, !sentence.isEmpty else { return }
        let range = NSRange(location: sentence.lowerBound, length: sentence.count)
        storage.addAttribute(.backgroundColor, value: Self.highlightColor, range: range)
        if scrolls { scrollToShow(range) }
    }

    /// Scrolls so the sentence in `range` is in view, near the area's top,
    /// when any of it is out of view; a sentence in view leaves the text still.
    private func scrollToShow(_ range: NSRange) {
        guard let start = position(from: beginningOfDocument, offset: range.location),
              let end = position(from: start, offset: range.length),
              let textRange = textRange(from: start, to: end) else { return }
        let rect = firstRect(for: textRange)
        guard !rect.isNull, !rect.isInfinite else { return }
        let visible = CGRect(origin: contentOffset, size: bounds.size)
        guard !visible.contains(rect) else { return }
        let highest = max(0, contentSize.height - bounds.height)
        let top = min(max(0, rect.minY - textContainerInset.top), highest)
        setContentOffset(CGPoint(x: 0, y: top), animated: true)
    }

    /// The text view and the reading place use the very same slice.
    private static func showing(_ page: PhonePassagePolicy.Page, in text: String, bookID: UUID) -> Shown {
        let words = page.visibleText(in: text, maximumLength: ReaderViewModel.maxDisplayChars)
        return Shown(bookID: bookID, page: page, start: text.utf16Offset(of: words.startIndex), text: String(words))
    }

    // MARK: - The Tick

    /// Starts the one-second tick: each time it moves the highlight with the
    /// speech, and every 10 seconds it asks for the passage's refresh, which
    /// follows the book while it plays and the text doesn't have focus. It
    /// runs on the main run loop, and only while the app is active and the
    /// view is on screen.
    private func startTick() {
        guard tick == nil, window != nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: PhonePassagePolicy.followInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.ticked()
            }
        }
        // A fifth of a second's leeway lets the system group the wake-ups,
        // which saves battery; the highlight needs no finer timing.
        timer.tolerance = PhonePassagePolicy.followInterval / 5
        tick = timer
    }

    /// One tick, as `PhonePassagePolicy.tickPlan` says: the passage's refresh
    /// when 10 seconds have passed since the last and no finger is scrolling,
    /// then the highlight, when the place has moved and the policy lets it.
    private func ticked() {
        guard let reader = model?.reader else { return }
        let now = Date()
        let plan = PhonePassagePolicy.tickPlan(
            refreshDue: now.timeIntervalSince(lastRefresh) >= PhonePassagePolicy.refreshInterval,
            placeMoved: highlightedPlace != reader.cursorPlace,
            hasFocus: hasFocus,
            followsInBraille: followsInBraille(),
            secondsSinceScroll: lastTouchScroll.map { now.timeIntervalSince($0) }
        )
        if plan.asksRefresh {
            lastRefresh = now
            passageEvent(.playingTick)
        }
        // A refresh that showed a new passage has lit its first sentence and
        // noted the place already, so the place is asked about again here.
        if plan.movesHighlight, highlightedPlace != reader.cursorPlace {
            moveHighlight(of: reader, scrolls: true)
        }
    }

    /// Stops the tick.
    private func stopTick() {
        tick?.invalidate()
        tick = nil
    }

    /// Starts or stops the tick as the view comes on or leaves the screen.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stopTick()
            allowScreenSleep()
        } else if UIApplication.shared.applicationState == .active {
            startTick()
        }
    }

    // MARK: - What VoiceOver Reads

    override var accessibilityLabel: String? {
        get { ReaderTextArea.accessibilityLabel }
        set {}
    }

    /// The text view's own traits with the page-turn trait added: at the end
    /// of the passage, VoiceOver's Read All (a two-finger swipe down) calls
    /// `accessibilityScroll(.next)` and reads on from the next passage, and
    /// stops when the content doesn't change (UIKit's
    /// `UIAccessibilityTraitCausesPageTurn`). At the book's end the scroll
    /// returns false, which ends the reading.
    override var accessibilityTraits: UIAccessibilityTraits {
        get { super.accessibilityTraits.union(.causesPageTurn) }
        set { super.accessibilityTraits = newValue }
    }

    /// While paused, "Plays from here."; while playing, "Brings the text to
    /// the sentence being spoken.", computed when asked.
    override var accessibilityHint: String? {
        get { model?.description(of: .bookContent)?.hint }
        set {}
    }

    /// Focus arrived: the text stays as it is, the screen stays awake, since
    /// a person reading by braille may not touch the phone for minutes, and
    /// the book counts as opened, as reading it has.
    override func accessibilityElementDidBecomeFocused() {
        super.accessibilityElementDidBecomeFocused()
        hasFocus = true
        keepScreenAwake()
        model?.noteReading()
    }

    /// Focus left: the screen may sleep again, and the text catches up.
    override func accessibilityElementDidLoseFocus() {
        super.accessibilityElementDidLoseFocus()
        hasFocus = false
        allowScreenSleep()
        passageEvent(.focusLeft)
    }

    /// Activating: while paused, Listen from Here; while playing, the text
    /// comes to the sentence being spoken, and the book plays on. Apple's
    /// documentation: return true when the element handled the activation.
    override func accessibilityActivate() -> Bool {
        guard let model, let reader = model.reader else { return false }
        if reader.isPlaybackUnderWay {
            showPlace(of: reader)
            return true
        }
        guard let current = reader.content, let content = shownContent, let shown, let chapter = shown.page?.chapter else { return true }
        let moved = selectedRange.location > 0 ? selectedRange.location : nil
        let offset = PhonePassagePolicy.listeningPlace(
            passageStart: shown.start,
            movedSelection: moved,
            rotorSentence: rotorSentence,
            passageLength: shown.text.utf16.count
        )
        let place = ReaderViewModel.cursor(atTextOffset: offset, chapterIndex: chapter, of: content, in: current)
        model.listen(fromChapter: place.chapter, offset: place.offset, passage: place.passage)
        return true
    }

    // MARK: - Paging

    /// Apple's "Scroll down one page" and "up" (a three-finger swipe, or
    /// Dots 1-4-5-6 and 3-4-5-6 with Space): the next or previous passage,
    /// across chapters. While paused, a page moves the place; while playing,
    /// only the text. Each says the new place by the page-scrolled status,
    /// the Mac's page or percent words. Returns false at either end, which
    /// is VoiceOver's boundary sound. The pages are those of the text VoiceOver
    /// is in, so reading on loses and repeats nothing when it is replaced.
    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        // VoiceOver can page without delivering any touches to the app.
        VoiceOverLanding.shared.listenerActed()
        let forward: Bool
        switch direction {
        case .down, .next: forward = true
        case .up, .previous: forward = false
        default: return false
        }
        guard let model, let reader = model.reader, let current = reader.content,
              let content = shownContent, let page = shown?.page,
              let target = paging.turn(
                  from: page, forward: forward,
                  chapters: content.chapters.indices.lazy.map { Self.text(of: content, chapter: $0) },
                  maximumLength: ReaderViewModel.maxDisplayChars,
                  transcriptStart: {
                      ReaderViewModel.transcriptSentenceStart(in: content, chapterIndex: $0, textOffset: $1, afterPartialEntry: !forward)
                  }
              ) else { return false }
        // The new page's place, as the reader counts places.
        let next = Self.showing(target, in: Self.text(of: content, chapter: target.chapter), bookID: reader.book.id)
        let place = ReaderViewModel.cursor(atTextOffset: next.start, chapterIndex: target.chapter, of: content, in: current)
        // What the turn does is the policy's: paused, it moves the place too.
        if PhonePassagePolicy.turnEffect(isPlaying: reader.isPlaybackUnderWay) == .movesPlaceAndText {
            model.turnPage(toChapter: place.chapter, offset: place.offset, passage: place.passage)
        }
        show(next, in: content, of: reader)
        UIAccessibility.post(
            notification: .pageScrolled, argument: pageStatus(of: reader, chapter: place.chapter, offset: place.offset)
        )
        return true
    }

    /// The page-scrolled status for the place `offset` in `chapter`: the
    /// Mac's "Page 12 of 300" in a book of pages, else its percent words.
    private func pageStatus(of reader: ReaderViewModel, chapter: Int, offset: Int) -> String {
        if reader.hasSeveralPages {
            let position = reader.bookPages.position(atChapter: chapter, offset: offset)
            if !position.label.isEmpty { return position.label }
        }
        let global = reader.content?.globalOffset(chapterIndex: chapter, localOffset: offset) ?? 0
        let percent = reader.content?.percentComplete(globalOffset: global) ?? 0
        return PhoneReaderVocabulary.percent(percent)
    }

    // MARK: - The Sentences Rotor

    /// The Sentences rotor, on this element alone: it moves by sentence within
    /// the passage, returning a range in the text, as Apple's WWDC20 session
    /// on custom rotors shows. Each result is remembered for Listen from Here.
    override var accessibilityCustomRotors: [UIAccessibilityCustomRotor]? {
        get {
            [UIAccessibilityCustomRotor(name: PhoneReaderWording.sentencesRotor) { [weak self] predicate in
                self?.sentence(for: predicate)
            }]
        }
        set {}
    }

    /// The sentence the rotor reaches from where it stands, or nil at either
    /// end of the passage.
    private func sentence(for predicate: UIAccessibilityCustomRotorSearchPredicate) -> UIAccessibilityCustomRotorItemResult? {
        let forward = predicate.searchDirection == .next
        let from: Int
        if let current = predicate.currentItem.targetRange, predicate.currentItem.targetElement === self {
            from = offset(from: beginningOfDocument, to: current.start)
        } else {
            from = rotorSentence ?? selectedRange.location
        }
        guard let found = PhonePassagePolicy.sentence(in: text ?? "", from: from, forward: forward),
              let start = position(from: beginningOfDocument, offset: found.lowerBound),
              let end = position(from: beginningOfDocument, offset: found.upperBound),
              let range = textRange(from: start, to: end) else { return nil }
        // Moving inside the same text element need not generate a focus notification.
        VoiceOverLanding.shared.listenerActed()
        rotorSentence = found.lowerBound
        return UIAccessibilityCustomRotorItemResult(targetElement: self, targetRange: range)
    }

    // MARK: - The Screen's Sleep

    /// Keeps the screen awake while the text has focus, by a hold on the
    /// app's one keeper of the screen's sleep (`PhoneScreenSleep`).
    private func keepScreenAwake() {
        guard endScreenHold == nil else { return }
        endScreenHold = PhoneScreenSleep.hold()
    }

    /// Lets the screen sleep again, if this view kept it awake. Only this
    /// view's hold is let go: another owner's (the import's) stays.
    private func allowScreenSleep() {
        endScreenHold?()
        endScreenHold = nil
    }
}

// MARK: - The Person's Own Scrolls

extension PhoneBookTextView: UITextViewDelegate {
    /// A finger began to scroll the text: the highlight holds still for a few
    /// seconds rather than pull the text back (`SpokenSentencePolicy.touchQuietInterval`).
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        lastTouchScroll = Date()
    }

    /// The finger let go: the quiet seconds count from here.
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        lastTouchScroll = Date()
    }
}
