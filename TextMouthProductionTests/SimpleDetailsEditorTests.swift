import XCTest
@testable import TextMouth

/// Edit Details for plain text, Markdown, and HTML books
/// (`SimpleDetailsEditor`), whose Save keeps the book titled: a title
/// of spaces alone could be saved until October 6, 2026, leaving a book the
/// library shows without a name, and the spaces typed around a title or an
/// author were kept. What it saves is compared with what it opened with, and
/// the fields it changed are recorded as edited by hand.
@MainActor
final class SimpleDetailsEditorTests: XCTestCase {

    /// Save has nothing to save while the title is empty or only spaces,
    /// and what it saves is the title and author without the spaces around
    /// them, beside what the sheet opened with, trimmed the same way.
    func testSaveKeepsATitleAndTrimsWhatWasTyped() {
        let book = Book(
            title: "Harbour Soundings",
            format: .txt,
            filePath: "/nowhere/Harbour Soundings.tmb/book.txt",
            md5Hash: "info-fixture",
            folderPath: "",
            tmbDirectoryName: "Harbour Soundings.tmb"
        )
        let opened = SimpleBookDetails.values(title: " \(book.title)\n", author: book.author)
        let noDetails: Book.MetadataValues = [.series: "", .seriesNumber: "", .narrator: ""]
        XCTAssertEqual(opened, noDetails.merging([.title: "Harbour Soundings", .author: Book.unknownAuthor]) { $1 })

        XCTAssertNil(SimpleBookDetails.edit(from: opened, title: "", author: "Port Authority"))
        XCTAssertNil(SimpleBookDetails.edit(from: opened, title: " \n\t", author: "Port Authority"))

        let edit = SimpleBookDetails.edit(from: opened, title: "  Tide Tables ", author: " Port Authority\n")
        XCTAssertEqual(edit?.opened, opened)
        XCTAssertEqual(edit?.saved, noDetails.merging([.title: "Tide Tables", .author: "Port Authority"]) { $1 })

        let blankAuthor = SimpleBookDetails.edit(from: opened, title: book.title, author: "")
        XCTAssertEqual(blankAuthor?.changes, [.author: ""], "an author may be left blank")
    }

    /// What Save gives the library records the title and author it
    /// changed as edited by hand; a later save, from the sheet opened
    /// again, that changes only the author adds the author.
    func testSaveRecordsTheTitleAndAuthorItChanged() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        addTeardownBlock { sandbox.restore() }
        // Without a package, so the save writes no record anywhere.
        let book = Book(title: "Harbour Soundings", format: .txt, filePath: "/nowhere/Harbour Soundings.txt", md5Hash: "info-fixture")
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [book])

        let opened = SimpleBookDetails.values(title: book.title, author: book.author)
        let retitled = try XCTUnwrap(SimpleBookDetails.edit(from: opened, title: " Tide Tables ", author: book.author))
        model.updateBookMetadata(retitled, of: book.id)
        XCTAssertEqual(model.bookByID(book.id)?.title, "Tide Tables")
        XCTAssertEqual(model.bookByID(book.id)?.handEdits, Book.HandEdits(fields: [.title], sinceImport: false))

        let row = try XCTUnwrap(model.bookByID(book.id))
        let reopened = SimpleBookDetails.values(title: row.title, author: row.author)
        let attributed = try XCTUnwrap(SimpleBookDetails.edit(from: reopened, title: row.title, author: "Port Authority"))
        model.updateBookMetadata(attributed, of: book.id)
        XCTAssertEqual(model.bookByID(book.id)?.author, "Port Authority")
        XCTAssertEqual(model.bookByID(book.id)?.handEdits, Book.HandEdits(fields: [.title, .author], sinceImport: false))
    }

    /// VoiceOver hears that the details were saved, as it does for an EPUB, or that the book is gone and nothing was. Both the
    /// sheet of a plain text and an audiobook's in the Library said nothing until December 29, 2026.
    func testWhatBecameOfTheDetailsIsSaid() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        addTeardownBlock { sandbox.restore() }
        let text = Book(title: "Harbour Soundings", format: .txt, filePath: "/nowhere/harbour.txt", md5Hash: "said-text")
        let audio = Book(title: "Slipway Hours", format: .audio, filePath: "/nowhere/slipway.m4a", md5Hash: "said-audio")
        let model = LibraryViewModel(initializeServices: false)
        model.library.books = [text, audio]
        let opened = AudioMetadata(title: audio.title)
        var typed = opened
        typed.artist = "Port Authority"
        let settings = SettingsViewModel(notificationCenter: NotificationCenter(), initializeServices: false)
        let audioSettings = BookSettingsModel(book: audio, library: model, settings: settings)

        try withHostedControls(SimpleDetailsEditor(book: text, library: model)) { controls in
            let save = try XCTUnwrap(controls.first { $0.label == CommonWording.save })
            let heard = recordingAnnouncementsAsHeard { recorder in
                XCTAssertTrue(save.element.accessibilityPerformPress())
                XCTAssertTrue(waitUntil { !recorder.recorded.isEmpty }, "Save said nothing")
                audioSettings.save(typed, openedAs: opened)
                XCTAssertEqual(model.bookByID(audio.id)?.author, "Port Authority")
                model.library.books = []
                audioSettings.save(typed, openedAs: opened)
            }
            XCTAssertEqual(heard.announcements.map(\.message), [
                ReaderViewModel.metadataUpdatedAnnouncement, ReaderViewModel.metadataUpdatedAnnouncement,
                MetadataEditorWording.notInLibrary(title: audio.title),
            ])
        }
    }

    /// The sheet's title field is labeled "Book title, edited by hand" for
    /// a book whose title the user typed, and its author field "Book
    /// author" alone, as VoiceOver reads them from the hosted sheet.
    func testTheFieldsSayWhichValuesWereEditedByHand() throws {
        var book = Book(title: "Harbour Soundings", format: .txt, filePath: "/nowhere/Harbour Soundings.txt", md5Hash: "info-fixture")
        book.markEditedByHand([.title])
        let sheet = SimpleDetailsEditor(book: book, library: LibraryViewModel(initializeServices: false))

        try withHostedControls(sheet) { controls in
            let labels = controls.filter { $0.role == .textField }.map(\.label)
            XCTAssertTrue(labels.contains("Book title, edited by hand"), "\(labels)")
            XCTAssertTrue(labels.contains("Book author"), "\(labels)")
        }
    }
}
