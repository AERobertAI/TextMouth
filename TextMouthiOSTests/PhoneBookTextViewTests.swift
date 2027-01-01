import Combine
import UIKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// Book content's text view on an audiobook with a transcript, over a reader held in memory: it shows the transcript at
/// the sentence heard, and a turned page and Listen from Here take the book to the time of a sentence, since an
/// audiobook's place counts time, not characters. No sentence ends in a full stop, as many captions have none, so only
/// the transcript tells one from the next. Nothing is read from disk, played, or said. What the text holds of a text
/// book, and when it changes, is the shared tests' (`PhonePassagePolicyTests`).
@MainActor
final class PhoneBookTextViewTests: XCTestCase {
    /// How many sentences the transcript has, each heard for one second: more text than one passage holds.
    private static let sentenceCount = 1_000
    /// How far an audiobook's cursor moves in one second.
    private static let unitsPerSecond = Int(ReaderViewModel.audioCharsPerSecond)

    /// The model over the reader under test, which the text view holds weakly.
    private var model: PhoneReaderModel?
    /// How many times the model asked the session to play.
    private var plays = 0

    /// The sentence heard `second` seconds into the recording. `place` is a word the tests change.
    private func sentence(_ second: Int, place: String = "harbour") -> String {
        "Boat \(1_000 + second) is back in the \(place)"
    }

    /// A transcript of the sentences, naming `place`, whose text has the digest `digest`. Nobody recorded the words of
    /// the sentences in `unrecorded` (FR113). Those sentences share a time.
    private func transcript(
        place: String = "harbour", digest: String = "first", unrecorded: ClosedRange<Int>? = nil, edits: [Int: String] = [:]
    ) -> TranscriptText {
        var text = ""
        let sentences = (0..<Self.sentenceCount).map { second in
            let words = edits[second] ?? sentence(second, place: place)
            let printed = unrecorded.flatMap { $0.contains(second) ? $0.lowerBound : nil }
            defer { text += words + " " }
            return BookContentSentenceIndex(
                characterOffset: text.utf16.count, characterCount: words.utf16.count,
                startMilliseconds: (printed ?? second) * 1_000, endMilliseconds: (printed ?? (second + 1)) * 1_000,
                unrecorded: printed == nil ? nil : .text
            )
        }
        let chapters = [Chapter(title: "Harbour Survey", text: text)]
        let reading = BookContentIndex.build(fromChapters: chapters, format: .markdown)
        let file = FileFingerprint(stamp: FileStamp(byteCount: 1, modificationTimeNanoseconds: 1), digest: digest)
        // Only a publisher's transcript offers the voice a turn.
        var note = TranscriptNote(version: 1, locale: "en-US", createdAt: Date(timeIntervalSince1970: 1_790_000_000))
        if let unrecorded {
            note.source = .narration
            note.source?.passages = unrecorded.count
        }
        return TranscriptText(chapters: chapters, index: BookContentTranscriptIndex(
            version: BookContentTranscriptIndex.currentVersion,
            transcript: note,
            textCacheFingerprint: TextCacheFingerprint(source: file, cache: file),
            audioFiles: [],
            totalWordCount: reading.totalWordCount,
            totalCharacterCount: reading.totalCharacterCount,
            chapters: reading.chapters.map { BookContentTranscriptChapterIndex(text: $0, sentences: sentences) }
        ))
    }

    /// Book content over plain text or a stopped audiobook with a transcript.
    private func makeView(
        plain: String? = nil, systemNowPlaying: ((NowPlayingItem?) -> Void)? = nil
    ) -> (view: PhoneBookTextView, reader: ReaderViewModel) {
        let book = Book(
            title: "Harbour Survey", format: plain == nil ? .audio : .txt,
            filePath: plain == nil ? "/Users/reader/Harbour Survey.wav" : "/Users/reader/Harbour Survey.txt", md5Hash: UUID().uuidString
        )
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let reader = ReaderViewModel(
            book: book, libraryViewModel: library, settingsViewModel: SettingsViewModel(initializeServices: false),
            nowPlaying: NowPlayingService(installsSystemIntegrations: false, systemNowPlaying: systemNowPlaying),
            sleepTimer: SleepTimerService(userDefaults: makeSandboxedPreferences("BookContent"), registry: SleepTimerRegistry())
        )
        reader.silenceSpeechForTesting()
        // An audiobook's own chapters hold only spaces, which stand for its time.
        let silence = String(repeating: " ", count: Self.sentenceCount * Self.unitsPerSecond)
        var content = DocumentContent(title: book.title, author: book.author, chapters: [Chapter(title: book.title, text: plain ?? silence)])
        if plain == nil { content.transcript = transcript() }
        reader.content = content
        reader.isLoading = false
        reader.currentCharacterOffset = plain == nil ? 3 * Self.unitsPerSecond : 0
        let model = PhoneReaderModel(
            currentReader: { reader }, readers: Empty().eraseToAnyPublisher(),
            playOrPause: {}, play: { [weak self] in self?.plays += 1 },
            post: { _ in }, schedule: { _, work in work() }
        )
        self.model = model
        let view = PhoneBookTextView()
        view.attach(model: model, followsInBraille: { false })
        view.snapshotChanged(to: PhoneReaderSnapshot(of: reader))
        addTeardownBlock { @MainActor [weak self] in
            view.detach()
            reader.close()
            self?.model = nil
        }
        return (view, reader)
    }

    /// A real UIKit selection supplies just the highlighted words and a
    /// caret supplies nothing. Opening Export does not move that selection.
    func testExportUsesThePlainTextSelection() throws {
        let passage = "the 8:15 ferry ⛴️"
        let (view, reader) = makeView(plain: "Take \(passage) home.")
        XCTAssertNil(view.selectionForExport(of: reader))
        let range = try XCTUnwrap(view.text.range(of: passage))
        let selected = NSRange(range, in: view.text)
        view.selectedRange = selected
        var snapshot: String?
        reader.selectionForExport(showing: .plain, plain: { view.selectionForExport(of: reader) }) { snapshot = $0 }
        XCTAssertEqual(snapshot, passage)
        XCTAssertEqual(view.selectedRange, selected)
        view.selectedRange = NSRange(location: selected.location, length: 0)
        XCTAssertNil(view.selectionForExport(of: reader))
    }

    /// UIKit counts the selection in its own copy of the text. A combining
    /// accent there must never shift a selection to the following digit.
    func testExportUsesTheSpellingInTheTextView() throws {
        let visible = "Café 12 is open."
        let (view, reader) = makeView(plain: visible)
        view.text = visible.decomposedStringWithCanonicalMapping
        let text = try XCTUnwrap(view.text)
        view.selectedRange = NSRange(try XCTUnwrap(text.range(of: "1")), in: text)
        XCTAssertEqual(view.selectionForExport(of: reader), "1")
        view.text = "Another passage"
        view.selectedRange = NSRange(location: 0, length: 1)
        XCTAssertNil(view.selectionForExport(of: reader))
    }

    /// Gives `reader` the transcript `text`, or none, and tells `view` as the session does a turn of the main queue
    /// later, by when the model has forgotten what the controls said before.
    private func replaceTranscript(of reader: ReaderViewModel, with text: TranscriptText?, in view: PhoneBookTextView) {
        reader.showTranscript(text)
        model?.invalidate()
        view.snapshotChanged(to: PhoneReaderSnapshot(of: reader))
    }

    /// Listens from here with VoiceOver's cursor inside the sentence heard `second` seconds in, in `view`.
    private func listen(from second: Int, in view: PhoneBookTextView) throws {
        let found = try XCTUnwrap(view.text.range(of: sentence(second)), "Book content does not hold the sentence")
        view.selectedRange = NSRange(location: NSRange(found, in: view.text).location + 5, length: 0)
        XCTAssertTrue(view.accessibilityActivate())
    }

    /// Fails unless the text shown begins with `words`, and says how it begins.
    private func assertBegins(_ view: PhoneBookTextView, with words: String, line: UInt = #line) {
        XCTAssertTrue(view.text.hasPrefix(words), "Book content begins \"\(view.text.prefix(60))\"", line: line)
    }

    /// The text begins at the sentence heard, and a transcript that takes the place of another, as a cleanup's does, is
    /// shown at once, at the same sentence.
    func testItShowsTheTranscriptAtTheSentenceHeardAndThenTheNewOne() {
        let (view, reader) = makeView()

        assertBegins(view, with: sentence(3))

        replaceTranscript(of: reader, with: transcript(place: "marina", digest: "second"), in: view)

        assertBegins(view, with: sentence(3, place: "marina"))
    }

    /// Once it has its password, a short book can load before the screen draws again. The view then goes from the book that
    /// asks to the book that has loaded, neither of them loading, and an unlocked book's text has no file to tell them apart.
    func testTheTextComesAfterThePasswordThoughTheLoadWasNotSeen() {
        let (view, reader) = makeView(plain: "Boat 7 is back")
        /// Tells the view what the reader shows, a turn of the main queue later, and returns it.
        func tell() -> PhoneReaderSnapshot {
            model?.invalidate()
            let snapshot = PhoneReaderSnapshot(of: reader)
            view.snapshotChanged(to: snapshot)
            return snapshot
        }
        let content = reader.content
        reader.content = nil
        reader.isLoading = true
        _ = tell()
        reader.unlockPrompt = UnlockPromptState()
        reader.isLoading = false
        let asking = tell()

        assertBegins(view, with: "Loading Harbour Survey")

        reader.unlockPrompt = nil
        reader.content = content

        XCTAssertNotEqual(tell(), asking, "SwiftUI gives the view only a snapshot that differs")
        assertBegins(view, with: "Boat 7 is back")
    }

    /// A transcript replaced while VoiceOver is in the text, as by a transcription that ends, waits for VoiceOver to
    /// leave it, so that a person reading keeps their place. One made while VoiceOver is on the words that say the book
    /// has none shows at once.
    func testATranscriptReplacedUnderVoiceOverWaitsForItToLeave() {
        let (view, reader) = makeView()
        view.accessibilityElementDidBecomeFocused()

        replaceTranscript(of: reader, with: transcript(place: "marina", digest: "second"), in: view)

        assertBegins(view, with: sentence(3))

        view.accessibilityElementDidLoseFocus()

        assertBegins(view, with: sentence(3, place: "marina"))

        replaceTranscript(of: reader, with: nil, in: view)
        view.accessibilityElementDidBecomeFocused()

        assertBegins(view, with: "This audiobook has no text.")

        replaceTranscript(of: reader, with: transcript(), in: view)

        assertBegins(view, with: sentence(3))
    }

    /// Word boundaries shorten these pages. Previous must restore the second
    /// page and its paused reading place, even in one unbroken sentence.
    func testPreviousReversesOnePlainTextTurn() {
        let (view, reader) = makeView(plain: String(repeating: "alpha ", count: 10_000))
        for (direction, expected) in [(UIAccessibilityScrollDirection.next, 19_998), (.next, 39_996),
                                      (.previous, 19_998), (.next, 39_996), (.previous, 19_998), (.previous, 0)] {
            XCTAssertTrue(view.accessibilityScroll(direction))
            XCTAssertEqual(reader.currentCharacterOffset, expected)
            XCTAssertEqual(view.text.utf16.count, 19_998)
        }
        XCTAssertFalse(view.accessibilityScroll(.previous))
    }

    /// The displayed words and Listen from Here both start after the
    /// surplus spaces, while Previous still returns the exact page.
    func testReadAllCrossesMoreThanAPageOfSpaces() {
        let lead = "First." + String(repeating: " ", count: 3 * ReaderViewModel.maxDisplayChars)
        let (view, reader) = makeView(plain: lead + "Next.")
        let first = view.text
        assertBegins(view, with: "First.")
        XCTAssertTrue(view.accessibilityScroll(.next))
        XCTAssertEqual(view.text, "Next.")
        XCTAssertEqual(reader.currentCharacterOffset, lead.utf16.count)
        XCTAssertTrue(view.accessibilityScroll(.previous))
        XCTAssertEqual(view.text, first)
        XCTAssertTrue(view.accessibilityScroll(.next))
        XCTAssertTrue(view.accessibilityActivate())
        XCTAssertEqual(reader.currentCharacterOffset, lead.utf16.count)
        XCTAssertEqual(plays, 1)
    }

    /// A page turned while the book is paused, as VoiceOver's Read All turns it, takes the book to the time the page's
    /// first sentence was heard.
    func testATurnedPageTakesTheBookToTheTimeOfItsFirstSentence() {
        let (view, reader) = makeView()

        XCTAssertTrue(view.accessibilityScroll(.next), "there is no page to turn")

        let second = reader.currentCharacterOffset / Self.unitsPerSecond
        XCTAssertGreaterThan(second, 100, "the page turned moved the book by less than a page")
        assertBegins(view, with: sentence(second))
    }

    /// Editing doesn't limit an entry to one page (B425). Its words move
    /// on while the clock stays at that entry, then the next entry's own
    /// time applies. Previous reverses the turn across that time change.
    func testReadAllContinuesThroughAnEditedTimedEntry() {
        let (view, reader) = makeView()
        let pages = ["a", "b", "c"].map { String(repeating: $0, count: ReaderViewModel.maxDisplayChars) }
        let after = String(repeating: "d", count: ReaderViewModel.maxDisplayChars)
        let edited = transcript(digest: "edited", edits: [3: pages.joined() + "rest", 4: after + "ends"])
        replaceTranscript(of: reader, with: edited, in: view)

        for expected in pages + ["rest "] {
            XCTAssertEqual(view.text, expected)
            XCTAssertEqual(reader.currentCharacterOffset, 3 * Self.unitsPerSecond)
            XCTAssertTrue(view.accessibilityScroll(.next))
        }
        XCTAssertEqual(view.text, after)
        XCTAssertEqual(reader.currentCharacterOffset, 4 * Self.unitsPerSecond)
        XCTAssertTrue(view.accessibilityScroll(.previous))
        XCTAssertEqual(view.text, "rest ")
        XCTAssertEqual(reader.currentCharacterOffset, 3 * Self.unitsPerSecond)
        XCTAssertTrue(view.accessibilityScroll(.next))
        XCTAssertEqual(view.text, after)
        XCTAssertEqual(reader.currentCharacterOffset, 4 * Self.unitsPerSecond)
    }

    /// One entry fills its page exactly. The space before the next long
    /// entry has that entry's time but must never become a page by itself.
    func testReadAllCarriesTheSpaceBeforeALongEntryWithItsWords() {
        let (view, reader) = makeView()
        let limit = ReaderViewModel.maxDisplayChars
        let first = String(repeating: "a", count: limit)
        let second = String(repeating: "ب", count: limit + 1)
        replaceTranscript(of: reader, with: transcript(digest: "at-limit", edits: [3: first, 4: second]), in: view)
        XCTAssertEqual(view.text, first)
        XCTAssertTrue(view.accessibilityScroll(.next))
        let following = " " + String(second.prefix(limit - 1))
        XCTAssertEqual(view.text, following)
        XCTAssertEqual(reader.currentCharacterOffset, 4 * Self.unitsPerSecond)
        XCTAssertTrue(view.accessibilityScroll(.next))
        assertBegins(view, with: "بب " + sentence(5))
        XCTAssertEqual(reader.currentCharacterOffset, 4 * Self.unitsPerSecond)
        XCTAssertTrue(view.accessibilityScroll(.previous))
        XCTAssertEqual(view.text, following)
        XCTAssertTrue(view.accessibilityScroll(.previous))
        XCTAssertEqual(view.text, first)
        XCTAssertEqual(reader.currentCharacterOffset, 3 * Self.unitsPerSecond)
    }

    /// Previous from a fresh reading place has no page to reuse. Two
    /// short entries do not fit together, so leave the first one whole
    /// for the following Previous and use the second one's time.
    func testPreviousFromANewPlaceKeepsATimedEntryTogether() {
        let (view, reader) = makeView()
        let size = ReaderViewModel.maxDisplayChars / 2 + 1
        let first = String(repeating: "a", count: size)
        let second = String(repeating: "b", count: size)
        replaceTranscript(of: reader, with: transcript(digest: "before", edits: [1: first, 2: second]), in: view)
        assertBegins(view, with: sentence(3))
        XCTAssertTrue(view.accessibilityScroll(.previous))
        XCTAssertEqual(view.text, second + " ")
        XCTAssertEqual(reader.currentCharacterOffset, 2 * Self.unitsPerSecond)
        XCTAssertTrue(view.accessibilityScroll(.previous))
        XCTAssertEqual(view.text, sentence(0) + " " + first + " ")
        XCTAssertEqual(reader.currentCharacterOffset, 0)
        XCTAssertTrue(view.accessibilityScroll(.next))
        XCTAssertEqual(view.text, second + " ")
        XCTAssertEqual(reader.currentCharacterOffset, 2 * Self.unitsPerSecond)
    }

    /// The lock screen counts on by itself from what it was last given, so a change of speed gives it the new speed and
    /// the time heard by then. A reader without the media controls gives it nothing.
    func testAChangeOfSpeedSetsTheLockScreensClock() throws {
        var shown: [NowPlayingItem] = []
        let (_, reader) = makeView(systemNowPlaying: { if let item = $0 { shown.append(item) } })
        let session = reader.nowPlayingService
        session.installPhoneHandlers(.init(
            onInterruptionPause: {},
            nowPlayingDetails: { [weak reader] in reader?.phoneNowPlayingDetails ?? .none },
            remoteCommandPolicy: { .noBook },
            prepareForDeactivation: {}
        ))
        reader.isCurrentlyPlaying = true
        defer { reader.isCurrentlyPlaying = false }
        session.updateNowPlayingInfo(title: reader.book.title, author: "", isPlaying: true)
        reader.audioPlaybackService.onPositionUpdate?(7.5)
        shown.removeAll()

        reader.setAudioSpeed(1.5)
        let item = try XCTUnwrap(shown.last, "the lock screen heard nothing of the new speed")
        XCTAssertTrue(item.isPlaying)
        XCTAssertEqual(item.phoneDetails.speed, 1.5)
        XCTAssertEqual(item.phoneDetails.chapterTime?.elapsed, 7.5)

        session.releaseMediaControls()
        shown.removeAll()
        reader.setAudioSpeed(2)
        XCTAssertEqual(shown.count, 0)
        XCTAssertFalse(session.holdsMediaControls)
    }

    /// Listen from Here plays from the time the sentence under VoiceOver's cursor was heard.
    func testListenFromHerePlaysFromTheTimeOfTheSentence() throws {
        let (view, reader) = makeView()

        try listen(from: 7, in: view)

        XCTAssertEqual(reader.currentCharacterOffset, 7 * Self.unitsPerSecond)
        XCTAssertEqual(plays, 1)
    }

    /// Listen from Here in words that nobody recorded starts with them, though their time alone means the words after
    /// them.
    func testListenFromHereStartsWithWordsThatNobodyRecorded() throws {
        let (view, reader) = makeView()
        replaceTranscript(of: reader, with: transcript(digest: "second", unrecorded: 7...7), in: view)

        try listen(from: 7, in: view)

        XCTAssertEqual(reader.cursorPlace, TextPlace(
            chapter: 0, offset: 7 * Self.unitsPerSecond, passage: TranscriptPassagePlace(entry: 7, offset: 0)
        ))
        XCTAssertEqual(plays, 1)
    }

    /// Two choices under the VoiceOver cursor have the same recording time.
    /// Go Back has to move the text between them even with no change of time.
    func testListenAndGoBackDistinguishTwoParagraphsAtTheSameTime() throws {
        let (view, reader) = makeView()
        replaceTranscript(of: reader, with: transcript(digest: "second", unrecorded: 7...8), in: view)
        try listen(from: 7, in: view)
        let first = reader.cursorPlace
        try listen(from: 8, in: view)
        XCTAssertEqual(reader.currentCharacterOffset, 7 * Self.unitsPerSecond)
        XCTAssertEqual(reader.passageCursor, .init(entry: 8, offset: 0))
        XCTAssertEqual(plays, 2)
        try XCTUnwrap(model).returnToPreviousPlace()
        XCTAssertEqual(reader.cursorPlace, first)
        assertBegins(view, with: sentence(7))
        XCTAssertEqual(plays, 2)
    }

    /// A call interrupts the voice just as it would finish the second note.
    /// The recording must stay stopped even if Play arrives during the call.
    func testACallWhileListeningToAPrintedNoteKeepsItsPlace() throws {
        let (view, reader) = makeView()
        replaceTranscript(of: reader, with: transcript(digest: "second", unrecorded: 7...8), in: view)
        try listen(from: 8, in: view)
        let place = reader.cursorPlace
        XCTAssertEqual(place.passage, .init(entry: 8, offset: 0))
        XCTAssertEqual(try XCTUnwrap(reader.narrationSpeech).text, sentence(8))
        reader.playAudioChapter()
        let late = try XCTUnwrap(reader.speechService.onUtteranceFinished)
        XCTAssertTrue(reader.speechService.isSpeaking)

        reader.phoneHooks.audioMayStart = { false }
        reader.pauseForAudioInterruption()
        late()
        reader.playOrResume()
        XCTAssertTrue(reader.speechService.isPaused)
        XCTAssertTrue(reader.restartPlaybackBackendOnNextResume)
        XCTAssertNil(reader.audioPlaybackService.loadedURL)
        XCTAssertEqual(reader.cursorPlace, place)
        reader.stop()
        late()
        XCTAssertFalse(reader.isPlaybackUnderWay)
    }

    /// While VoiceOver is in a transcript that has been replaced, by one whose sentences are a letter shorter, its places
    /// are still that transcript's: Listen from Here plays the sentence VoiceOver is on, and the pages go on in the same
    /// text. The new one shows, at the page's first sentence, once VoiceOver leaves.
    func testPlacesAreCountedInTheTextVoiceOverIsIn() throws {
        let (view, reader) = makeView()
        view.accessibilityElementDidBecomeFocused()
        replaceTranscript(of: reader, with: transcript(place: "marina", digest: "second"), in: view)

        try listen(from: 107, in: view)

        XCTAssertEqual(reader.currentCharacterOffset, 107 * Self.unitsPerSecond)

        XCTAssertTrue(view.accessibilityScroll(.next), "there is no page to turn")

        let second = reader.currentCharacterOffset / Self.unitsPerSecond
        XCTAssertGreaterThan(second, 200, "the page turned moved the book by less than a page")
        assertBegins(view, with: sentence(second))

        view.accessibilityElementDidLoseFocus()

        assertBegins(view, with: sentence(second, place: "marina"))
    }
}
