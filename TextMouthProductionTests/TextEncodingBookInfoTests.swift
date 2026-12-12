import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Book Information and Speak Info name the encoding a text book's file was
/// guessed to be in (FMT16): "Windows-1251 (Cyrillic), guessed". Both say it
/// from the one expression, `Book.textEncodingDescription`; a book with no
/// guess says nothing of an encoding.
@MainActor
final class TextEncodingBookInfoTests: XCTestCase {

    // MARK: - Fixtures

    /// A book of `format` whose file was guessed to be in `encoding`, nil for none.
    private func book(encoding: String?, format: BookFormat = .txt) -> Book {
        Book(
            title: "Ledger", format: format, filePath: "/nowhere/Ledger.\(format.fileExtensions.first ?? "txt")",
            md5Hash: "text-encoding-info-fixture", textEncoding: encoding
        )
    }

    /// The facts Speak Info makes of `book`, as the Library window makes them
    /// from the row.
    private func facts(of book: Book) -> BookInfoFacts {
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        return BookInfoFacts(
            book,
            library: library,
            wordsPerMinute: 200, defaultAudioSpeed: AudioSpeed.normal,
            cloudStates: BookCloudStates(),
            keptBooks: KeptBooks(file: nil),
            measuresFileSize: false
        )
    }

    /// The full Speak Info summary of `book`, in a fixed calendar and locale.
    private func fullSummary(of book: Book) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return LibraryInfoWording.full(
            .book(facts(of: book)), now: book.dateAdded, calendar: calendar, locale: Locale(identifier: "en_US_POSIX"))
    }

    // MARK: - The Words

    /// The description is the catalog's name for the encoding, then that it
    /// was guessed; an identifier the catalog does not know is said as it is;
    /// a book with no record, and a book of a format that has no use for an
    /// encoding, have none.
    func testTheDescriptionIsTheEncodingsNameAndThatItWasGuessed() {
        XCTAssertEqual(book(encoding: "windows-1251").textEncodingDescription, "Windows-1251 (Cyrillic), guessed")
        XCTAssertEqual(book(encoding: "koi8-r").textEncodingDescription, "KOI8-R (Russian), guessed")
        XCTAssertEqual(book(encoding: "macintosh").textEncodingDescription, "Mac Roman (Western European), guessed")
        XCTAssertEqual(book(encoding: "cp932").textEncodingDescription, "Shift JIS (Japanese), guessed")
        XCTAssertEqual(book(encoding: "x-klingon").textEncodingDescription, "x-klingon, guessed")
        XCTAssertNil(book(encoding: nil).textEncodingDescription)
        // The three formats the text decoder reads can have one; the rest cannot.
        XCTAssertNotNil(book(encoding: "windows-1251", format: .markdown).textEncodingDescription)
        XCTAssertNotNil(book(encoding: "windows-1251", format: .html).textEncodingDescription)
        XCTAssertNil(book(encoding: "windows-1251", format: .epub).textEncodingDescription)
    }

    /// An encoding the listener chose says so (encodingchoice), and UTF-8,
    /// which only a choice records, is named as it is; Automatic's guess is
    /// a guess, and Automatic with nothing to record says nothing, as a book
    /// with no guess says nothing.
    func testTheDescriptionSaysWhenTheListenerChose() {
        func book(_ encoding: String?, _ source: TextEncodingSource?) -> Book {
            var decided = self.book(encoding: encoding)
            decided.textEncodingSource = source
            return decided
        }
        XCTAssertEqual(book("windows-1251", .chosen).textEncodingDescription, "Windows-1251 (Cyrillic), chosen")
        XCTAssertEqual(book("utf-8", .chosen).textEncodingDescription, "UTF-8, chosen")
        XCTAssertEqual(book("cp950", .chosen).textEncodingDescription, "Big5 (Traditional Chinese), chosen")
        XCTAssertEqual(book("koi8-r", .automatic).textEncodingDescription, "KOI8-R (Russian), guessed")
        XCTAssertNil(book(nil, .automatic).textEncodingDescription)
    }

    /// The wording is pinned in one place. The label names the thing and the
    /// value says it was guessed; "Read As" is not used, as it is heard as
    /// "reed as" and sounds like a setting the listener can change.
    func testTheWordsAreThePinnedOnes() {
        XCTAssertEqual(TextEncodingWording.bookInfoLabel, "Text Encoding")
        XCTAssertEqual(TextEncodingWording.guessNote, "guessed")
        XCTAssertEqual(TextEncodingWording.chosenNote, "chosen")
        XCTAssertEqual(
            TextEncodingWording.speakInfoPart("Windows-1251 (Cyrillic), guessed"), "Text encoding: Windows-1251 (Cyrillic), guessed"
        )
    }

    // MARK: - Book Information's Row

    /// Book Information's "Text Encoding" row is a pop-up since the listener
    /// can choose the encoding (encodingchoice): its label, value, and items
    /// are pinned by `TextEncodingPopUpTests`, from a model and the hosted
    /// sheet. Its value for a guessed book is the description Speak Info
    /// says, so the two never differ.
    func testThePopUpsValueIsTheDescriptionSpeakInfoSays() {
        let guessed = book(encoding: "windows-1251")
        let model = TextEncodingChoiceModel(book: guessed, library: LibraryViewModel(initializeServices: false))
        XCTAssertEqual(model.valueDescription, guessed.textEncodingDescription)
        XCTAssertEqual(model.valueDescription, "Windows-1251 (Cyrillic), guessed")
    }

    // MARK: - Speak Info

    /// The full summary of a guessed book says the encoding right after its
    /// bookmarks; the brief summary does not; a book with no guess says none.
    func testTheFullSummaryNamesTheEncodingAfterTheBookmarks() throws {
        let guessed = book(encoding: "windows-1251")
        let full = fullSummary(of: guessed)
        let sentence = "Text encoding: Windows-1251 (Cyrillic), guessed."
        let bookmarks = try XCTUnwrap(full.range(of: "ookmark"), full)
        let encoding = try XCTUnwrap(full.range(of: sentence), full)
        XCTAssertLessThan(bookmarks.lowerBound, encoding.lowerBound, "the encoding comes after the bookmarks: \(full)")

        XCTAssertEqual(facts(of: guessed).textEncoding, "Windows-1251 (Cyrillic), guessed")
        XCTAssertFalse(LibraryInfoWording.brief(.book(facts(of: guessed))).contains("Text encoding"))

        XCTAssertFalse(fullSummary(of: book(encoding: nil)).contains("Text encoding"))

        // A choice is said as one (encodingchoice).
        var chosen = book(encoding: "cp932")
        chosen.textEncodingSource = .chosen
        XCTAssertTrue(fullSummary(of: chosen).contains("Text encoding: Shift JIS (Japanese), chosen."), fullSummary(of: chosen))
    }

    /// The encoding's part sits between the bookmarks and the parts after
    /// them (the file size, the cloud note), in `fullParts`'s own order, and
    /// after a braille book's code.
    func testThePartsPutTheEncodingAfterTheBookmarks() {
        let facts = BookInfoFacts(
            title: "Ledger", author: Book.unknownAuthor, format: "Plain Text", folderPath: "",
            progress: nil, timeRemaining: nil, isUnopened: true, dateAdded: Date(), lastOpened: nil,
            bookmarkCount: 2, fileSize: 2_000, cloudNote: "In Cloud", isKeptOnThisMac: false, isOpenInWindow: false,
            brailleCode: "Unified English Braille, contracted (Grade 2)",
            textEncoding: "Windows-1251 (Cyrillic), guessed"
        )
        let parts = LibraryInfoWording.fullParts(of: facts, now: facts.dateAdded, calendar: .current, locale: Locale(identifier: "en_US_POSIX"))
        let names = parts.filter { $0.hasPrefix("Braille code") || $0.hasPrefix("Text encoding") || $0.hasPrefix("File size") || $0 == "In Cloud" }
        XCTAssertEqual(names.count, 4, "\(parts)")
        XCTAssertEqual(names.first, "Braille code: Unified English Braille, contracted (Grade 2)")
        XCTAssertEqual(names.dropFirst().first, "Text encoding: Windows-1251 (Cyrillic), guessed")
        XCTAssertTrue(names.last == "In Cloud", "\(names)")
    }
}
