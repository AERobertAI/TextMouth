import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The lines for a book's series and narrator in Book Settings
/// (`BookDetailsFields`; FR110, FR114): which sheet has which, where
/// VoiceOver meets them and what it says for them, and what Save keeps.
@MainActor
final class BookDetailsFieldsTests: XCTestCase {
    /// A book of `format` with `details`, without a package, so that a save
    /// writes no record anywhere.
    private static func book(_ format: BookFormat = .txt, _ details: BookDetails = BookDetails()) -> Book {
        var book = Book(title: "Slipway Hours", author: "Odile Banerjee", format: format, filePath: "/nowhere/Slipway Hours", md5Hash: "details-fields")
        book.details = details
        return book
    }

    /// The labels VoiceOver reads for the text fields of `sheet`, in the
    /// order it meets them.
    private func fieldLabels(of sheet: some View) throws -> [String] {
        var labels: [String] = []
        try withHostedControls(sheet) { controls in
            labels = controls.filter { $0.role == .textField }.map(\.label)
        }
        return labels
    }

    /// The labels of the simple sheet's fields over `book`.
    private func simpleSheetLabels(_ book: Book) throws -> [String] {
        try fieldLabels(of: SimpleDetailsEditor(book: book, library: LibraryViewModel(initializeServices: false)))
    }

    // MARK: - The Lines

    /// Full bylines on both lists have their own editable fields. VoiceOver
    /// hears the position, the hand edit, and the subject of each button.
    func testEveryNameIsEditableInOrder() throws {
        let authors = (1...13).map { "Writer \($0)" }
        let details = NamedDetails(narrators: ["Ng, Anna", "R. Molina"], authors: authors)
        var book = Self.book(.daisy, BookDetails(details))
        book.author = try XCTUnwrap(authors.first)
        book.markEditedByHand([.author])
        let sheet = SimpleDetailsEditor(book: book, library: LibraryViewModel(initializeServices: false))
        try withHostedControls(sheet) { controls in
            let labels = controls.filter { $0.role == .textField }.map(\.label)
            XCTAssertEqual(labels.filter { $0.hasPrefix("Author,") },
                           (1...13).map { "Author, \($0) of 13, edited by hand" })
            XCTAssertTrue(labels.contains("Narrator, 1 of 2"), "\(labels)")
            XCTAssertTrue(labels.contains("Narrator, 2 of 2"), "\(labels)")
            let buttons = controls.filter { $0.role == .button }.map(\.label)
            // The field is where a name is edited, so no button says so again.
            XCTAssertEqual(buttons.filter { $0.hasSuffix(": Author, 3 of 13") }.map { $0.prefix { $0 != ":" } }, ["Move Up", "Move Down", "Remove"])
            // At the ends a button that can't act is dimmed, and keeps its place.
            let dimmed = controls.filter { $0.role == .button && !$0.element.isEnabled }.map(\.label)
            XCTAssertEqual(dimmed.filter { $0.contains("Author") }, ["Move Up: Author, 1 of 13", "Move Down: Author, 13 of 13"])
        }
    }

    /// VoiceOver stays on the button it pressed. Move Down has nothing left
    /// to do for a name that has reached the end, so another press there
    /// changes nothing. Once that press was Remove's.
    func testMoveDownPressedAgainAtTheEndKeepsTheName() throws {
        var names = ["Odile Banerjee", "R. Molina"]
        let list = BookNameFields(name: "Author", label: "Author", field: .author, typed: [], names: names, showsEmptyRow: true) { names = $0 }
        try withHostedView(
            Form { list }.frame(width: 450, height: 600), until: { !accessibleControls(in: $0).isEmpty }
        ) { content in
            let label = "Move Down: Author, 1 of 2"
            let button = try XCTUnwrap(accessibleControls(in: content).first { $0.label == label }?.element, "No button \(label)")
            let heard = recordingAnnouncements {
                button.perform(kAXPressAction)
                XCTAssertTrue(waitUntil { names.first == "R. Molina" }, "\(names)")
                XCTAssertTrue(waitUntil { button.label == "Move Down: Author, 2 of 2" && !button.isEnabled }, button.summary)
                button.perform(kAXPressAction)
                settleHostedView(content)
            }
            XCTAssertEqual(names, ["R. Molina", "Odile Banerjee"])
            XCTAssertEqual(heard.announcements.map(\.message), ["Odile Banerjee, 2 of 2"])
        }
    }

    /// There is one control per entry, with a contributor's role paired
    /// with the right name and a button for every list, including empty ones.
    func testContributorAndSubjectFieldsKeepTheirPositions() throws {
        var named = NamedDetails()
        named.setContributors([.init("F. Das", role: "trl"), .init("D. Berg", role: "ill"), .init("J. Hughes")])
        named.subjects = ["Reference", "Maps, early"]
        var book = Self.book(.txt, BookDetails(named))
        book.markEditedByHand([.translators])
        let sheet = SimpleDetailsEditor(book: book, library: LibraryViewModel(initializeServices: false))
        try withHostedControls(sheet) { controls in
            let labels = controls.filter { $0.role == .textField }.map(\.label)
            XCTAssertTrue(labels.contains("Translator, edited by hand"), "\(labels)")
            XCTAssertTrue(labels.contains("Subject, 2 of 2"), "\(labels)")
            XCTAssertEqual(Array(labels.suffix(4)), ["Contributor, 1 of 2", "Role, 1 of 2", "Contributor, 2 of 2", "Role, 2 of 2"])
            let buttons = controls.filter { $0.role == .button }.map(\.label)
            for name in ["Translator", "Editor", "Subject", "Contributor"] {
                XCTAssertTrue(buttons.contains("Add \(name)"), "\(buttons)")
            }
        }
    }

    /// The sheet of a text book has the series and its number after the
    /// author, and a narrator only for a book that has one or whose narrator
    /// the person cleared. What the person typed says so.
    func testTheSimpleSheetsLines() throws {
        let always = ["Book title", "Book author", "Series", "Number in Series"]
        let publication = ["Publisher", "Publication date", "Language", "ISBN"]
        XCTAssertEqual(try simpleSheetLabels(Self.book()), always + publication)

        let narrated = BookDetails(NamedDetails(narrators: ["Ute Halvorsen"]))
        XCTAssertEqual(try simpleSheetLabels(Self.book(.daisy, narrated)), always + ["Narrator"] + publication)

        var typed = Self.book()
        typed.applyMetadataEdit(Book.MetadataEdit(opened: [.narrator: "Ute Halvorsen"], saved: [.series: "Harbour Notices", .narrator: ""]))
        XCTAssertEqual(
            try simpleSheetLabels(typed),
            ["Book title", "Book author", "Series, edited by hand", "Number in Series", "Narrator, edited by hand"] + publication
        )
    }

    /// The audiobook editor has all three after the artist, whose label no
    /// longer says "narrator"; the EPUB editor has them after the author,
    /// with a narrator only for an EPUB that names one.
    func testTheEditorsLines() throws {
        let audio = AudioMetadataEditor(audioMetadata: AudioMetadata(title: "Slipway Hours"), editedByHand: [.narrator]) { _, _ in }
        XCTAssertEqual(try fieldLabels(of: audio), [
            "Book title", "Artist or author", "Series", "Number in Series", "Narrator, edited by hand",
            "Publisher", "Publication date", "Language", "ISBN", "Album name", "Genre", "Year",
        ])

        for narrator in ["", "Ute Halvorsen"] {
            let metadata = EPUBMetadata(
                title: "Slipway Hours", author: "Odile Banerjee", publisher: "", publicationDate: "", isbn: "", language: "",
                identifier: "", epubVersion: "3.0", details: NamedDetails(narrators: [narrator])
            )
            XCTAssertEqual(
                try fieldLabels(of: EPUBMetadataEditor(metadata: metadata, canWriteToFile: true) { _, _, _ in .success(nil) }),
                ["Book title", "Author", "Series", "Number in Series"] + (narrator.isEmpty ? [] : ["Narrator"])
                    + ["Publisher", "Publication date", "Language", "ISBN"]
            )
        }
    }

    /// The sheet of a book whose file is only in the cloud shows the details
    /// the library keeps, for an EPUB and an audiobook alike.
    func testABookInTheCloudShowsWhatTheLibraryKeeps() {
        let named = NamedDetails(series: "Harbour Notices", number: "2", narrators: ["Ute Halvorsen"])
        XCTAssertEqual(Self.book(.epub, BookDetails(named)).storedEPUBMetadata.details, named)
        XCTAssertEqual(Self.book(.audio, BookDetails(named)).storedAudioMetadata.details, named)
    }

    // MARK: - Save

    /// Save gives the library each detail that was changed, without the
    /// blanks around it, and notes that the person typed it; one that was
    /// cleared stays empty, and one left alone is not theirs. A sheet opened
    /// again and saved as it is changes nothing.
    func testSaveKeepsWhatWasChanged() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        addTeardownBlock { sandbox.restore() }
        let named = NamedDetails(series: "Harbour Notices", number: "2", narrators: ["Ute Halvorsen"])
        let book = Self.book(.daisy, BookDetails(named))
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [book])

        /// What the simple sheet over the library's row gives it once `change` was typed.
        func edit(_ change: (inout NamedDetails) -> Void) throws -> Book.MetadataEdit {
            let row = try XCTUnwrap(model.bookByID(book.id))
            var details = row.namedDetails
            let opened = SimpleBookDetails.values(title: row.title, author: row.author, details: details)
            change(&details)
            return try XCTUnwrap(SimpleBookDetails.edit(from: opened, title: row.title, author: row.author, details: details))
        }
        XCTAssertEqual(try edit { _ in }.changes, [:])

        let typed = try edit { $0.series = " Quay Papers "; $0.narrator = " " }
        XCTAssertEqual(typed.changes, [.series: "Quay Papers", .narrator: ""])
        model.updateBookMetadata(typed, of: book.id)
        let row = try XCTUnwrap(model.bookByID(book.id))
        XCTAssertEqual(row.namedDetails, NamedDetails(series: "Quay Papers", number: "2"))
        XCTAssertEqual(row.fieldsEditedByHand, [.series, .narrator])
        XCTAssertEqual(try edit { _ in }.changes, [:])
    }
}
