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

    /// A transcript of the sentences, naming `place`, whose text has the digest `digest`.
    private func transcript(place: String = "harbour", digest: String = "first") -> TranscriptText {
        var text = ""
        let sentences = (0..<Self.sentenceCount).map { second in
            let words = sentence(second, place: place)
            defer { text += words + " " }
            return BookContentSentenceIndex(
                characterOffset: text.utf16.count, characterCount: words.utf16.count,
                startMilliseconds: second * 1_000, endMilliseconds: (second + 1) * 1_000
            )
        }
        let chapters = [Chapter(title: "Harbour Survey", text: text)]
        let reading = BookContentIndex.build(fromChapters: chapters, format: .markdown)
        let file = FileFingerprint(stamp: FileStamp(byteCount: 1, modificationTimeNanoseconds: 1), digest: digest)
        return TranscriptText(chapters: chapters, index: BookContentTranscriptIndex(
            version: BookContentTranscriptIndex.currentVersion,
            transcript: TranscriptNote(version: 1, locale: "en-US", createdAt: Date(timeIntervalSince1970: 1_790_000_000)),
            textCacheFingerprint: TextCacheFingerprint(source: file, cache: file),
            audioFiles: [],
            totalWordCount: reading.totalWordCount,
            totalCharacterCount: reading.totalCharacterCount,
            chapters: [BookContentTranscriptChapterIndex(text: reading.chapters[0], sentences: sentences)]
        ))
    }

    /// Book content over plain text or a stopped audiobook with a transcript.
    private func makeView(plain: String? = nil) -> (view: PhoneBookTextView, reader: ReaderViewModel) {
        let book = Book(
            title: "Harbour Survey", format: plain == nil ? .audio : .txt,
            filePath: plain == nil ? "/Users/reader/Harbour Survey.wav" : "/Users/reader/Harbour Survey.txt", md5Hash: UUID().uuidString
        )
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let reader = ReaderViewModel(
            book: book, libraryViewModel: library, settingsViewModel: SettingsViewModel(initializeServices: false),
            sleepTimer: SleepTimerService(userDefaults: makeSandboxedPreferences("BookContent"), registry: SleepTimerRegistry())
        )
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

    /// A page turned while the book is paused, as VoiceOver's Read All turns it, takes the book to the time the page's
    /// first sentence was heard.
    func testATurnedPageTakesTheBookToTheTimeOfItsFirstSentence() {
        let (view, reader) = makeView()

        XCTAssertTrue(view.accessibilityScroll(.next), "there is no page to turn")

        let second = reader.currentCharacterOffset / Self.unitsPerSecond
        XCTAssertGreaterThan(second, 100, "the page turned moved the book by less than a page")
        assertBegins(view, with: sentence(second))
    }

    /// Listen from Here plays from the time the sentence under VoiceOver's cursor was heard.
    func testListenFromHerePlaysFromTheTimeOfTheSentence() throws {
        let (view, reader) = makeView()

        try listen(from: 7, in: view)

        XCTAssertEqual(reader.currentCharacterOffset, 7 * Self.unitsPerSecond)
        XCTAssertEqual(plays, 1)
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
