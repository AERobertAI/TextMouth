import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// A book's series, its number there, and its narrator (`Book.details`;
/// FR110, FR114): what they hold, which of them the person typed, and how
/// the row, the package record, and the removal marker keep them.
final class BookDetailsTests: XCTestCase {

    // MARK: - Fixtures

    /// What a book's file names: a series, a number in it, and a narrator.
    private static let named = NamedDetails(series: "Harbour Almanacs", number: "4", narrators: ["Odile Przybylski"])

    /// The details of a file that names all three.
    private static let details = BookDetails(named)

    /// A book with `details`, in a package of its own unless told not to be.
    private static func book(_ details: BookDetails = BookDetails()) -> Book {
        var book = HandEditedMetadataTests.makeBook()
        book.details = details
        return book
    }

    /// `value` encoded, as a JSON object.
    private static func object(of value: some Encodable) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }

    /// `object` decoded as a `Value`.
    private static func decode<Value: Decodable>(_ type: Value.Type, from object: [String: Any]) throws -> Value {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: object))
    }

    // MARK: - What They Hold

    /// Non-primary credits and subjects have one value each, with
    /// punctuation inside a name, and a description keeps its paragraphs.
    func testAdditionalDetailsSurviveEditsClearsAndRecordReloads() throws {
        var book = Self.book()
        var named = NamedDetails()
        named.bookDescription = "First paragraph.\n\nSecond paragraph."
        named.subjects = ["Maps, early", "Travel"]
        named.setContributors([
            .init("K. Sharp", role: "trl"), .init("López, Gil", role: "trl"),
            .init("D. Webb", role: "edt"), .init("K. Sharp", role: "ill"),
            .init("P. Duval", role: "additional\tart"), .init("R. Larsen"),
        ])
        let saved = Book.MetadataField.values(in: named)
        book.applyMetadataEdit(.init(opened: [:], saved: saved))
        let fields: Set<Book.MetadataField> = [.translators, .editors, .subjects, .contributors, .bookDescription]
        XCTAssertEqual(book.fieldsEditedByHand, fields)
        let decoded = try Self.decode(Book.self, from: Self.object(of: book))
        XCTAssertEqual(decoded.namedDetails, named)
        XCTAssertEqual(decoded.makeBookInfo().metadata.details?.over(NamedDetails()), named)
        let writing = decoded.mergingEditableEPUBMetadata(Self.book().storedEPUBMetadata)
        XCTAssertEqual(writing.details, named)
        XCTAssertEqual(writing.fieldsToWrite, [.translators, .editors, .subjects, .contributors, .bookDescription])
        book.applyMetadataEdit(.init(opened: saved, saved: saved.mapValues { _ in "" }))
        let reread = book.details.over(named)
        XCTAssertEqual(reread.translators, [])
        XCTAssertEqual(reread.editors, [])
        XCTAssertEqual(reread.contributors, [])
        XCTAssertEqual(reread.subjects, [])
        XCTAssertEqual(reread.bookDescription, "")
        XCTAssertTrue(LibraryViewModel.refreshedValues(of: book, from: MetadataReading(bookID: book.id, named: named.values)).isEmpty)
    }

    /// The one name has no coauthor register. The EPUB writer must still
    /// retire the old sort name when that author changes.
    func testChangingASingleAuthorAsksToUpdateTheBylineInTheFile() {
        var book = Self.book()
        book.author = "A. Bello"
        let opened = book.storedEPUBMetadata
        var saved = opened
        saved.author = "I. Montero"
        book.applyMetadataEdit(.init(opened: opened, saved: saved))
        XCTAssertNil(book.details.authors)
        XCTAssertTrue(book.mergingEditableEPUBMetadata(opened).fieldsToWrite.contains(.author))
    }

    /// Neither the first author nor the comma-joined narrator text changes.
    /// The new boundaries alone still count as hand edits, in every editor.
    func testListOnlyEditsSaveTheBylinesAndMarkThem() throws {
        let before = NamedDetails(narrators: ["Díaz, Ana, B. Poole"], authors: ["P. Lee", "C. Singh"])
        var book = Self.book(BookDetails(before))
        book.author = "P. Lee"
        var after = before
        after.setAuthors(["P. Lee", " ", "López, Al", "C. Singh"])
        after.setNarrators([" Díaz, Ana ", "B. Poole", ""])
        let opened = SimpleBookDetails.values(title: book.title, author: book.author, details: before)
        let simple = try XCTUnwrap(SimpleBookDetails.edit(
            from: opened, title: book.title, author: book.author, details: after, before: before
        ))
        var epub = book.storedEPUBMetadata
        var audio = book.storedAudioMetadata
        epub.details = after
        audio.details = after
        for edit in [simple, Book.MetadataEdit(opened: book.storedEPUBMetadata, saved: epub),
                     Book.MetadataEdit(opened: book.storedAudioMetadata, saved: audio)] {
            XCTAssertTrue(edit.changes.isEmpty)
            XCTAssertEqual(edit.editedFields, [.author, .narrator])
            var saved = book
            saved.applyMetadataEdit(edit)
            XCTAssertEqual(saved.authorNames, ["P. Lee", "López, Al", "C. Singh"])
            XCTAssertEqual(saved.namedDetails.narratorNames, ["Díaz, Ana", "B. Poole"])
            XCTAssertEqual(saved.fieldsEditedByHand, [.author, .narrator])
            XCTAssertEqual(try Self.decode(Book.self, from: Self.object(of: saved)).namedDetails, after)
            XCTAssertEqual(saved.makeBookInfo().metadata.details?.over(NamedDetails()), after)
            XCTAssertEqual(book.namedDetails, before, "the sheet must not mutate its original")
        }
    }

    /// Clearing a list must win over the old record when that record fills
    /// an incomplete row. A stale title-only save must not reinstate it.
    func testRemovingEarlierListsSurvivesReopeningAnOlderRecord() {
        let before = NamedDetails(narrators: ["One", "Two"], authors: ["First", "Second"])
        var book = Self.book(BookDetails(before))
        book.author = "First"
        let opened = book.storedEPUBMetadata
        var edited = opened
        edited.details = NamedDetails()
        book.applyMetadataEdit(.init(opened: opened, saved: edited))
        var stale = opened
        stale.title = "Renamed"
        book.applyMetadataEdit(.init(opened: opened, saved: stale))
        let filled = book.details.filled(from: BookDetails(before))
        XCTAssertEqual(book.authorNames, ["First"])
        XCTAssertEqual(filled.authors, [])
        XCTAssertEqual(filled.over(before).narratorNames, [])
        XCTAssertEqual(book.fieldsEditedByHand, [.title, .author, .narrator])
    }

    /// A peer can send the new name before a list. Do not manufacture an
    /// empty credit for a book that has never had other authors (B395).
    func testNormalizingTheFirstNameKeepsAnAbsentListAbsent() {
        var book = Self.book()
        book.author = "Jo Duval"
        book.normalizeAuthorList()
        XCTAssertNil(book.details.stored)
        book.details.authors = ["J. Duval", "Jo Duval", "Paola Conti"]
        book.normalizeAuthorList()
        XCTAssertEqual(book.details.authors, ["Jo Duval", "Paola Conti"])
    }

    /// A list alone is enough to keep the details. The single author used
    /// by older apps is still the first name and a comma belongs to a name.
    func testAuthorListSurvivesSavingAndEditingTheFirstName() throws {
        let names = ["Duval, Jo", "Paola Conti", "Lars Lund"]
        let named = NamedDetails(authors: names)
        var book = Self.book(BookDetails(named))
        book.author = "Duval, Jo"
        let read = try Self.decode(Book.self, from: Self.object(of: book))
        XCTAssertEqual(read.author, "Duval, Jo")
        XCTAssertEqual(read.authorNames, names)
        XCTAssertEqual(read.namedDetails, named)
        XCTAssertEqual(Self.details.filled(from: read.details).authors, names)
        XCTAssertNil(Self.details.authors)
        book.applyMetadataEdit(Book.MetadataEdit(opened: [.author: book.author], saved: [.author: "Jo Duval"]))
        XCTAssertEqual(book.authorNames, ["Jo Duval", "Paola Conti", "Lars Lund"])
        XCTAssertEqual(read.authorNames, names)
        XCTAssertEqual(book.details.authors, book.authorNames)
        book.applyMetadataEdit(Book.MetadataEdit(opened: [.author: book.author], saved: [.author: Book.unknownAuthor]))
        XCTAssertTrue(book.authorNames.isEmpty)
        XCTAssertEqual(book.details.filled(from: read.details).authors, [])
        book.applyMetadataEdit(Book.MetadataEdit(opened: [.author: book.author], saved: [.author: "New credit"]))
        XCTAssertEqual(book.authorNames, ["New credit"])
    }

    /// What a file names becomes values, and what it leaves empty has none,
    /// so that a later source can still name it. A book nothing has named
    /// anything of stores nothing.
    func testAFilesDetailsHoldOnlyWhatItNames() {
        XCTAssertEqual(Self.details[.series], "Harbour Almanacs")
        XCTAssertEqual(Self.details[.seriesNumber], "4")
        XCTAssertEqual(Self.details[.narrator], "Odile Przybylski")

        let narrated = BookDetails(NamedDetails(narrators: ["Odile Przybylski"]))
        XCTAssertNil(narrated[.series])
        XCTAssertNil(narrated[.seriesNumber])
        XCTAssertNil(BookDetails(NamedDetails()).stored)
        XCTAssertNil(BookDetails().stored)
        XCTAssertNotNil(narrated.stored)
    }

    /// An editor's save changes the details as it changes any field: the
    /// one typed is noted as the person's, beside the details, and the
    /// record of the other fields' hand edits is neither begun nor changed.
    func testAnEditNotesADetailBesideTheDetails() {
        var book = Self.book(Self.details)
        let opened = Book.MetadataField.values(in: Self.named)
        var saved = opened
        saved[.narrator] = " Benedikt Vandersloot "
        book.applyMetadataEdit(Book.MetadataEdit(opened: opened, saved: saved))

        XCTAssertEqual(book.details[.narrator], "Benedikt Vandersloot")
        XCTAssertEqual(book.details[.series], "Harbour Almanacs")
        XCTAssertEqual(book.details.editedByHand, [.narrator])
        XCTAssertNil(book.handEdits, "an older TextMouth would drop a name it doesn't know from this record")
        XCTAssertEqual(book.fieldsEditedByHand, [.narrator])

        book.markEditedByHand([.title, .series])
        XCTAssertEqual(book.handEdits?.fields, [.title])
        XCTAssertEqual(book.details.editedByHand, [.narrator, .series])
        XCTAssertEqual(book.fieldsEditedByHand, [.title, .series, .narrator])
    }

    /// Clearing a detail is an edit whose value is empty: kept, noted as the
    /// person's, and not the same as a detail nothing has named.
    func testAClearedDetailIsAValueOfItsOwn() throws {
        var book = Self.book(Self.details)
        book.applyMetadataEdit(Book.MetadataEdit(opened: [.series: "Harbour Almanacs"], saved: [.series: ""]))
        XCTAssertEqual(book.details[.series], "")
        XCTAssertEqual(book.details.editedByHand, [.series])

        let read = try Self.decode(Book.self, from: Self.object(of: book))
        XCTAssertEqual(read.details, book.details)
        XCTAssertEqual(read.details[.series], "")
    }

    /// Correcting the series alone keeps the number shown beside it, which
    /// the editor had from the file while the row had none; it isn't noted as
    /// typed. A series cleared takes no number, and one the row has stays.
    func testTheNumberShownStaysBesideARetypedSeries() {
        let file = NamedDetails(series: "harbour almanacs", number: "4")
        let opened: Book.MetadataValues = [.series: "harbour almanacs", .seriesNumber: "4"]
        var book = Self.book()
        XCTAssertEqual(book.details.over(file), file, "what the editor shows")
        book.applyMetadataEdit(Book.MetadataEdit(opened: opened, saved: [.series: "Harbour Almanacs", .seriesNumber: "4"]))
        XCTAssertEqual(book.details.over(file), NamedDetails(series: "Harbour Almanacs", number: "4"))
        XCTAssertEqual(book.fieldsEditedByHand, [.series])

        var cleared = Self.book()
        cleared.applyMetadataEdit(Book.MetadataEdit(opened: opened, saved: [.series: "", .seriesNumber: "4"]))
        XCTAssertNil(cleared.details[.seriesNumber])
        var numbered = Self.book(BookDetails(NamedDetails(series: "harbour almanacs", number: "5")))
        numbered.applyMetadataEdit(Book.MetadataEdit(opened: opened, saved: [.series: "Harbour Almanacs", .seriesNumber: "4"]))
        XCTAssertEqual(numbered.details[.seriesNumber], "5", "the row's own, changed while the editor was open")
    }

    // MARK: - Beside What Another Source Has

    /// The details one source lacks are taken from the other with their
    /// notes; one it has, even an empty one, stays; and a number is taken
    /// only for its own series.
    func testDetailsAreFilledFromAnotherSource() {
        var recorded = Self.details
        recorded.markEditedByHand([.narrator, .series])

        XCTAssertEqual(BookDetails().filled(from: recorded), recorded)
        XCTAssertEqual(recorded.filled(from: nil), recorded)

        var cleared = BookDetails()
        cleared[.narrator] = ""
        let filled = cleared.filled(from: recorded)
        XCTAssertEqual(filled[.narrator], "", "a value the person cleared is not filled in again")
        XCTAssertEqual(filled[.series], "Harbour Almanacs")
        XCTAssertEqual(filled[.seriesNumber], "4")
        XCTAssertEqual(filled.editedByHand, [.series])

        var retitled = BookDetails()
        retitled[.series] = "Tollgate Papers"
        XCTAssertNil(retitled.filled(from: recorded)[.seriesNumber], "4 is its place in the other series")
        var same = BookDetails()
        same[.series] = "Harbour Almanacs"
        XCTAssertEqual(same.filled(from: recorded)[.seriesNumber], "4")
    }

    /// An editor shows the book's own details over the file's, an empty one
    /// as empty, and the file's where the book has none: for an EPUB and an
    /// audiobook alike.
    func testAnEditorShowsTheBooksDetailsOverTheFiles() {
        var edited = BookDetails()
        edited[.narrator] = "Benedikt Vandersloot"
        edited[.seriesNumber] = ""
        let shown = edited.over(Self.named)
        XCTAssertEqual(shown.series, "Harbour Almanacs")
        XCTAssertEqual(shown.seriesNumber, "")
        XCTAssertEqual(shown.narrator, "Benedikt Vandersloot")

        let book = Self.book(edited)
        var epub = EPUBMetadata(
            title: "t", author: "a", publisher: "", publicationDate: "", isbn: "", language: "", identifier: "", epubVersion: ""
        )
        epub.details = Self.named
        XCTAssertEqual(book.mergingEditableEPUBMetadata(epub).details, shown)
        XCTAssertEqual(book.mergingEditableAudioMetadata(AudioMetadata(details: Self.named)).details, shown)
    }

    // MARK: - As a File Keeps Them

    /// The form a row and a record keep them in: each detail under its own
    /// name, and the typed ones listed in one order whatever order they were
    /// typed in. A book without any has no key at all, so every row and
    /// record of such a book is what it was before.
    func testTheStoredForm() throws {
        var details = Self.details
        details.markEditedByHand([.seriesNumber])
        details.markEditedByHand([.narrator])
        let row = try Self.object(of: Self.book(details))
        XCTAssertEqual(row["details"] as? NSDictionary, [
            "series": "Harbour Almanacs", "seriesNumber": "4", "narrator": "Odile Przybylski",
            "editedByHand": ["narrator", "seriesNumber"],
        ])
        XCTAssertNil(row["handEdits"])
        XCTAssertNil(try Self.object(of: Self.book())["details"])
        XCTAssertNil(try Self.object(of: Self.book().makeBookInfo().metadata)["details"])
        XCTAssertEqual(try Self.decode(Book.self, from: row).details, details)
    }

    /// A detail a later TextMouth adds, and its note that the person typed
    /// it, stay with the details through an edit here.
    func testALaterVersionsDetailsAreKept() throws {
        var row = try Self.object(of: Self.book())
        row["details"] = [
            "translator": "Ingeborg Quill", "narrator": "Odile Przybylski", "editedByHand": ["translator"],
        ] as [String: Any]
        var book = try Self.decode(Book.self, from: row)
        XCTAssertEqual(book.details[.narrator], "Odile Przybylski")
        XCTAssertEqual(book.details.editedByHand, [])

        book.applyMetadataEdit(Book.MetadataEdit(opened: [:], saved: [.series: "Harbour Almanacs"]))
        XCTAssertEqual(try Self.object(of: book)["details"] as? NSDictionary, [
            "translator": "Ingeborg Quill", "narrator": "Odile Przybylski", "series": "Harbour Almanacs",
            "editedByHand": ["series", "translator"],
        ])
    }

    /// Details that cannot be read, as a later TextMouth's might be, cost
    /// the library neither the row nor their bytes: the book has none, and
    /// is written with them as they were until a detail is changed here.
    func testUnreadableDetailsStayAsTheyWere() throws {
        for unreadable in [["seriesNumber": 4], "Harbour Almanacs", ["editedByHand": "all"]] as [Any] {
            var row = try Self.object(of: Self.book())
            row["details"] = unreadable
            var book = try Self.decode(Book.self, from: row)
            XCTAssertNil(book.details.stored)
            XCTAssertNotNil(book.unreadableFields["details"])

            // Neither one field's change nor all the editors' fields set at once touches them.
            book.title = "Neap Tides"
            book.editableMetadata.author = "Odile Przybylski"
            XCTAssertEqual(book.author, "Odile Przybylski")
            XCTAssertEqual(try Self.object(of: book)["details"] as? NSObject, unreadable as? NSObject)

            book.applyMetadataEdit(Book.MetadataEdit(opened: [:], saved: [.narrator: "Odile Przybylski"]))
            XCTAssertEqual(try Self.decode(Book.self, from: Self.object(of: book)).details[.narrator], "Odile Przybylski")
        }
    }

    // MARK: - The Package Record

    /// The record keeps them and gives them back to a book rebuilt from it;
    /// a save from a row that lost them never erases the record's; and a
    /// record whose details cannot be read is still a record.
    func testThePackageRecordKeepsThem() throws {
        var details = Self.details
        details.markEditedByHand([.series])
        let book = Self.book(details)
        let info = book.makeBookInfo()
        XCTAssertEqual(info.metadata.details, details)
        let rebuilt = Book(record: info, filePath: book.filePath, folderPath: "", tmbDirectoryName: book.tmbDirectoryName)
        XCTAssertEqual(rebuilt.details, details)

        let lost = Self.book()
        let recorded = StoredBookRecord(info: info, keepsContentIndex: false)
        XCTAssertEqual(lost.bookInfo(replacing: recorded, contentIndex: nil).metadata.details, details)
        let older = StoredBookRecord(info: lost.makeBookInfo(), keepsContentIndex: false)
        XCTAssertEqual(book.bookInfo(replacing: older, contentIndex: nil).metadata.details, details)

        var damaged = try Self.object(of: info.metadata)
        damaged["details"] = ["narrator": 3]
        XCTAssertNil(try Self.decode(BookMetadata.self, from: damaged).details)
    }

    // MARK: - The Removal Marker

    /// The marker of a removed book keeps its details with their notes; one
    /// written before they were kept, or whose details cannot be read, has
    /// none and is still a marker.
    func testTheRemovalMarkerKeepsThem() throws {
        var details = Self.details
        details.markEditedByHand([.narrator])
        let marker = RemovedFromLibraryMarker(book: Self.book(details))
        XCTAssertEqual(marker.details, details)
        XCTAssertNil(RemovedFromLibraryMarker(book: Self.book()).details)

        var written = try Self.object(of: marker)
        XCTAssertEqual(try Self.decode(RemovedFromLibraryMarker.self, from: written).details, details)
        written["details"] = "Harbour Almanacs"
        XCTAssertNil(try Self.decode(RemovedFromLibraryMarker.self, from: written).details)
        written.removeValue(forKey: "details")
        XCTAssertNil(try Self.decode(RemovedFromLibraryMarker.self, from: written).details)
    }

    /// A book added back from a package whose record the removal deleted
    /// has the marker's details, with their notes.
    func testABookAddedBackHasTheMarkersDetails() throws {
        let package = FileManager.default.temporaryDirectory
            .appendingPathComponent("Added Back Details \(UUID().uuidString).tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        try Data("Some words.".utf8).write(to: package.appendingPathComponent("tide.txt"))
        var details = Self.details
        details.markEditedByHand([.narrator])
        let rebuilt = try FileImportService.reconstructedBook(
            inPackage: package, marker: RemovedFromLibraryMarker(book: Self.book(details)), folderPath: "", dateAdded: Date()
        )
        XCTAssertEqual(rebuilt.details, details)
    }
}
