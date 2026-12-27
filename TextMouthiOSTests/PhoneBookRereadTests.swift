import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// What is the iPhone's own of Book Settings' Braille Code row (FR33): the
/// tables it lists are the ones TextMouth carries, since iOS has none of a
/// Mac's; and a book a Mac read with one of its own tables says so in the
/// row and under it, is refused in the phone's words if it is read with that
/// table, and reads again with a table the iPhone has once one is chosen.
///
/// The rows' model is the Mac's, and its shared tests run here too
/// (`BookInfoRereadModelTests`); these test what only an iPhone can show,
/// with the platform's own tables and no stand-in. Every book is the Mac's
/// grade 2 sample, imported into the unit tests' library, which is put back
/// after each test.
@MainActor
final class PhoneBookRereadTests: XCTestCase {
    /// The unit tests' library index, put back after each test.
    private var sandbox: LibraryIndexSandbox?
    /// The library folder this test imports into.
    private var folderPath = ""
    /// The wait after a confirmation as it was before the test: the tests
    /// wait for nothing.
    private var settleBefore: Duration = .zero

    /// A table of a Mac's that the iPhone's pack has no table of the same file name for.
    private let macOnlyTable = "mac:no-such-table.ctb"
    /// The same table's file name, as the row names it.
    private let macOnlyFile = "no-such-table.ctb"
    /// Uncontracted and contracted UEB, which every pack has.
    private let grade1 = "en-ueb-g1.ctb"
    private let grade2 = "en-ueb-g2.ctb"
    /// A table only the iPhone's pack has, which a Mac reads from VoiceOver's folder.
    private let french = "fr-bfu-g2.ctb"

    override func setUp() async throws {
        try await super.setUp()
        sandbox = try LibraryIndexSandbox.capture()
        folderPath = "Phone Book Reread \(UUID().uuidString.prefix(8))"
        try TextMouthPaths.ensureLibrarySubfolder(folderPath)
        settleBefore = RereadSettle.afterConfirmation
        RereadSettle.afterConfirmation = .zero
    }

    override func tearDown() async throws {
        RereadSettle.afterConfirmation = settleBefore
        // Optional: tear-down also runs when set-up failed partway.
        sandbox?.restore()
        if !folderPath.isEmpty {
            try? FileManager.default.removeItem(at: TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true))
        }
        try await super.tearDown()
    }

    // MARK: - Helpers

    /// The grade 2 sample (three sentences in contracted UEB) imported with
    /// the uncontracted table, then recorded, in its row and its package, as
    /// read with `stored`: a book as another device's reading left it.
    private func sampleBook(storedTable stored: String) throws -> Book {
        let folder = folderPath
        let copy = try copyOfFormatSample("brf/grade2-short.brf")
        var book = try BraillePreferences.$tableForImports.withValue(grade1) {
            try BraillePreferences.$fileCodeForImports.withValue(BrailleFileCode.northAmerican.id) {
                try BraillePreferences.$guessesTableForImports.withValue(false) {
                    try FileImportService.importFileWithReport(from: copy, toFolder: folder).book
                }
            }
        }
        let package = book.tmbDirectory
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        book.title = "Ledger \(UUID().uuidString.prefix(8))"
        book.brailleTable = stored
        try book.saveBookInfoThrowing()
        return book
    }

    /// A library model listing `books`, without the app's services, whose
    /// re-reads are its own and never the app's.
    private func makeLibrary(with books: [Book]) -> LibraryViewModel {
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: books)
        library.textRereads = TextRereads()
        return library
    }

    /// The messages VoiceOver was asked to announce while `body` ran, kept
    /// and never spoken; the poster before is put back afterwards.
    private func heard(during body: () async -> Void) async -> [String] {
        var announced: [String] = []
        let previous = VoiceOverAnnouncer.poster
        VoiceOverAnnouncer.poster = { announcement, _ in announced.append(announcement.message) }
        defer { VoiceOverAnnouncer.poster = previous }
        await body()
        return announced
    }

    // MARK: - The Tables the iPhone Lists

    /// The iPhone has none of a Mac's tables, so the row lists only tables
    /// of TextMouth's own pack, each one that reads braille back, in more
    /// languages than the Mac's four English tables.
    func testTheRowListsOnlyTheTablesTextMouthCarries() async throws {
        XCTAssertFalse(BrailleTableCatalog.hasMacTables)
        XCTAssertNil(BrailleTableCatalog.mac)
        let book = try sampleBook(storedTable: grade2)
        let model = BrailleCodeChoiceModel(book: book, library: makeLibrary(with: [book]))

        await model.load()

        XCTAssertGreaterThan(model.items.count, 100, "the pack holds every table TextMouth may ship")
        for item in model.items {
            guard case .table(let id) = item else {
                XCTFail("the book's own table is the pack's, so nothing stands outside the tables: \(item)")
                continue
            }
            XCTAssertEqual(BrailleTableSource.parse(id).source, .bundled, id)
            let table = BrailleTableCatalog.bundled.first { $0.id == id }
            XCTAssertNotNil(table, "\(id) is not a table of the pack that reads braille")
        }
        // The list groups them by language, English first, the book's own selected.
        let groups = PhoneBookRereadChoices.brailleCodes(of: model)
        XCTAssertGreaterThan(groups.count, 20)
        XCTAssertEqual(groups.first?.choices.first { $0.id == model.selection }?.label, "Unified English Braille, contracted (Grade 2), in English")
        XCTAssertNil(model.macOwnTableNote)
    }

    /// A Mac's value for a table the pack has under the same file name is
    /// the pack's row, selected, with no note: the iPhone reads it with its
    /// own table.
    func testAMacsTableThePackHasSelectsThePacksRow() async throws {
        let book = try sampleBook(storedTable: "mac:\(french)")
        let model = BrailleCodeChoiceModel(book: book, library: makeLibrary(with: [book]))

        await model.load()

        XCTAssertEqual(model.selection, .table(french))
        XCTAssertNil(model.macOwnTableNote)
        XCTAssertEqual(model.name(of: model.selection), BrailleTableCatalog.description(ofTableID: french))
        let listed = PhoneBookRereadChoices.brailleCodes(of: model).flatMap(\.choices).filter { $0.id == model.selection }
        XCTAssertEqual(listed.count, 1, "the Mac's value marks one row of the list")
    }

    // MARK: - A Mac's Own Table the iPhone Lacks

    /// A book a Mac read with a table only a Mac has: the row names the
    /// table as a Mac's, and so does the book's own description; the note
    /// under the row says why and what to do; reading the file with that
    /// table is refused in the phone's words; and a table the iPhone has,
    /// once chosen and confirmed, reads the book again, after which the row
    /// shows it and the note has gone.
    func testABookAMacReadWithItsOwnTableSaysSoAndReadsAgainWithAnIPhoneTable() async throws {
        let book = try sampleBook(storedTable: macOnlyTable)
        let library = makeLibrary(with: [book])
        let reread = BookInfoRereadModel(book: book, library: library)
        await reread.load()
        let model = reread.brailleCode
        let macName = "“\(macOnlyFile)”, one of a Mac's own braille tables"

        XCTAssertEqual(model.selection, .unavailable(macOnlyTable))
        XCTAssertEqual(model.name(of: model.selection), macName)
        XCTAssertEqual(book.brailleCodeDescription, macName, "the row and the book's description never differ")
        XCTAssertEqual(model.macOwnTableNote, BrailleCodeWording.macOwnTableNote)
        XCTAssertTrue(model.isEnabled, "another code can be chosen")

        // The Mac's table itself is refused, in the phone's words, before anything is read.
        XCTAssertThrowsError(try BrailleBookReader.markdown(of: book.bookFileURL, table: macOnlyTable)) { error in
            XCTAssertEqual(error as? PhoneImportRefusal, .macBrailleTable(macOnlyFile))
            XCTAssertEqual(
                (error as? LocalizedError)?.errorDescription,
                "This file needs “\(macOnlyFile)”, one of a Mac's own braille tables, which TextMouth on iPhone doesn't have. "
                    + "Add it on your Mac, then send the book here.")
        }

        // A table the iPhone has is asked about, and reads the book again.
        let contracted = try XCTUnwrap(BrailleTableCatalog.table(withID: grade2))
        let contractedName = "Unified English Braille, contracted (Grade 2)"
        await model.choose(.table(grade2))
        XCTAssertEqual(model.pending?.option, contracted)
        let said = await heard { await model.confirm(contracted) }

        XCTAssertEqual(said, ["“\(book.title)” is now read as \(contractedName)."])
        XCTAssertNil(reread.failureMessage)
        XCTAssertFalse(reread.isReadingAgain)
        XCTAssertEqual(model.selection, .table(grade2))
        XCTAssertNil(model.macOwnTableNote)
        let row = try XCTUnwrap(library.bookByID(book.id))
        XCTAssertEqual(row.brailleTable, grade2, "the iPhone's own value, which a Mac reads too")
        XCTAssertTrue(try openedContent(of: row).allText.contains("The boy and girl can go with you."))
    }
}
