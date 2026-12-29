import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The column names of the tables in books that are no spreadsheets (FR25), in
/// a book's text and in what it records of that text: a book added with "Say
/// column names before cells" on says them, and one read again for them stays
/// as it is when its tables name none. What becomes of saved places is
/// `SpreadsheetColumnNamesTests`', and how the library follows the switch is
/// `BookTableNamesSwitchTests`'.
@MainActor
final class BookTableNamesTests: CloudMaintenanceTestCase {

    // MARK: - Fixtures

    /// A table that names its columns, and one whose first row only looks so.
    private static let declared = "<table><tr><th>Item</th><th>Amount</th></tr><tr><td>Linen</td><td>40 metres</td></tr></table>"
    private static let undeclared = "<table><tr><td><b>Item</b></td><td><b>Amount</b></td></tr><tr><td>Linen</td><td>40 metres</td></tr></table>"

    /// The bytes of a web page of `body`.
    private func page(_ body: String) -> Data { Data("<html><head><title>Goods</title></head><body>\(body)</body></html>".utf8) }

    /// A web page of `body` as a book of the library, recorded as read in
    /// `reading`, nil as a book from before the commas (B26).
    private func makePage(_ body: String, reading: TableReading?) throws -> Book {
        var book = try makePackagedFile("Page", format: .html, fileExtension: "html") { try page(body).write(to: $0) }
        book.tableReading = reading
        return try commitCache(of: book)
    }

    /// The content.md of `book`.
    private func markdown(of book: Book) throws -> Data { try Data(contentsOf: MarkdownCacheService.cacheURL(for: book)) }

    // MARK: - A Book Added Now

    /// With the switch on, each kind of book added now reads its cells after
    /// their columns' names, and records that; with it off, with commas alone,
    /// and records what it did before there were names. A table that declares
    /// none has commas either way, and a book without a table records nothing.
    func testABookIsAddedAsTheSwitchSays() throws {
        let store = preservedColumnNamesSwitch()
        for names in [true, false] {
            SpreadsheetPreferences.namesColumns.write(names, to: store)
            for kind in GoodsFile.books {
                let recorded = names ? .columnNames : kind.readingBefore
                let file = try makeSandboxDirectory("Goods").appendingPathComponent("Goods.\(kind.fileExtension)")
                try writeGoods(as: kind, to: file)
                let book = try importedForTest(file).book

                XCTAssertEqual(try openedContent(of: book).chapters.map(\.text), [kind.text(names ? .columnNames : .commas)], "\(kind)")
                XCTAssertEqual(book.tableReading, recorded, "\(kind)")
                XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.tableReading, recorded, "\(kind)")
                XCTAssertEqual(book.saysColumnNames, names, "\(kind)")
            }
            let undeclared = try importBookFile(page(Self.undeclared), named: "Undeclared.html")
            XCTAssertEqual(try openedContent(of: undeclared).chapters.map(\.text), ["Item, Amount\n\nLinen, 40 metres"])
            XCTAssertEqual(undeclared.tableReading, .commas)
            XCTAssertNil(try importBookFile(page("<p>Linen, 40 metres</p>"), named: "Goods Notes.html").tableReading)
        }
    }

    /// Redo Text Extraction reads a book as one added now where the switch is
    /// on. Where it is off, a book keeps its names, which another device's
    /// switch may have given it, as a spreadsheet does.
    func testRedoGivesABookItsNamesAndTakesNone() throws {
        let store = preservedColumnNamesSwitch()
        for kind in GoodsFile.books {
            var book = try makeGoods(kind)
            for (names, reading) in [(false, TableReading.commas), (true, .columnNames), (false, .columnNames)] {
                SpreadsheetPreferences.namesColumns.write(names, to: store)
                let redone = try XCTUnwrap(MarkdownCacheService.generateReportedCacheAnalyzeAndStamp(
                    for: &book, replacingEditedText: true, adoptingTableCommas: true
                ))
                XCTAssertEqual(redone.content.chapters.map(\.text), [kind.text(reading)], "\(kind), the switch \(names)")
                XCTAssertEqual(book.tableReading, reading == .commas ? kind.readingBefore : reading, "\(kind), the switch \(names)")
            }
        }
    }

    // MARK: - The Text and the Record

    /// Whatever becomes of a book's content.md, its file is read with the names
    /// again, byte for byte, as the book records. A row that lost its reading
    /// finds it in the text itself.
    func testNamesOutliveTheTextAndTheRow() throws {
        for kind in GoodsFile.books {
            let book = try makeGoods(kind, reading: .columnNames)
            let written = try markdown(of: book)

            MarkdownCacheService.deleteCache(for: book)
            XCTAssertTrue(book.saysColumnNames, "\(kind): without its text")
            let rebuilt = try XCTUnwrap(MarkdownCacheService.generateCacheContent(for: book))
            XCTAssertEqual(rebuilt.content.chapters.map(\.text), [kind.text(.columnNames)], "\(kind)")
            XCTAssertEqual(try markdown(of: book), written, "\(kind): lost")
            try Data().write(to: MarkdownCacheService.cacheURL(for: book))
            _ = try XCTUnwrap(MarkdownCacheService.generateCacheContent(for: book))
            XCTAssertEqual(try markdown(of: book), written, "\(kind): emptied")

            var lost = book
            lost.tableReading = nil
            XCTAssertTrue(lost.saysColumnNames, "\(kind): the text says so itself")
            _ = try XCTUnwrap(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &lost))
            XCTAssertEqual(lost.tableReading, .columnNames, "\(kind)")
            XCTAssertEqual(try markdown(of: book), written, "\(kind): read again for a row without its reading")
        }
    }

    /// A text without names never counts as one that says them, whatever its
    /// row records, as when an older TextMouth read the book again.
    func testATextWithoutNamesSaysNone() throws {
        for kind in GoodsFile.books {
            var book = try makeGoods(kind)
            book.tableReading = .columnNames
            XCTAssertFalse(book.saysColumnNames, "\(kind)")
            let read = try MarkdownCacheService.loadFromCache(for: book)
            XCTAssertEqual(read.chapters.map(\.text), [kind.text(.commas)], "\(kind)")
            XCTAssertFalse(read.saysColumnNames, "\(kind)")
        }
    }

    /// Once its file names no columns any more, because it was replaced by
    /// another, a book reads with commas, and records them in the names' place.
    func testNamesThatLeaveTheFileLeaveTheRecord() throws {
        for body in [Self.undeclared, "<p>Sold out.</p>"] {
            var book = try makePage(Self.declared, reading: .columnNames)
            XCTAssertEqual(try MarkdownCacheService.loadFromCache(for: book).chapters.map(\.text), ["Item, Amount\n\nItem: Linen, Amount: 40 metres"])
            try page(body).write(to: book.bookFileURL)

            _ = try XCTUnwrap(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book))

            XCTAssertEqual(book.tableReading, .commas, body)
            XCTAssertFalse(book.saysColumnNames, body)
        }
    }

    // MARK: - Read Again for the Names

    /// A book whose tables name no columns, or that has none, stays byte for
    /// byte as it is when it is read again for them, with the spaces between
    /// the cells of a book from before the commas too: its text, its row and
    /// its record. The caller hears why, and what another device's switch
    /// asked for is let go.
    func testABookWithoutColumnNamesStaysAsItIs() async throws {
        let books: [(what: String, body: String, reading: TableReading?)] = [
            ("a first row that only looks so", Self.undeclared, .commas),
            ("from before the commas", Self.undeclared, nil),
            ("one column", "<table><tr><th>Item</th></tr><tr><td>Linen</td></tr></table>", .commas),
            ("no table", "<p>Linen, 40 metres</p>", nil),
        ]
        for (what, body, reading) in books {
            let book = try makePage(body, reading: reading)
            let text = try markdown(of: book), record = try recordedBook(like: book)
            let model = makeModel(with: [book])
            var timesToldOfNoNames = 0

            let outcome = await model.readTextAgain(
                bookID: book.id, choosing: .tableReading(.columnNames), quietly: true, notingNoColumnNames: { timesToldOfNoNames += 1 }
            )
            let synced = await model.syncApplySharedValue(
                SyncSharedValueUpdate(bookID: book.id, name: "tableReading", value: .string("tableColumnNames"))
            )

            XCTAssertFalse(outcome.succeeded, what)
            XCTAssertEqual(timesToldOfNoNames, 1, what)
            XCTAssertEqual(synced, .left, what)
            XCTAssertEqual(try markdown(of: book), text, what)
            XCTAssertEqual(model.bookByID(book.id), book, what)
            XCTAssertEqual(try recordedBook(like: book), record, what)
        }
    }

    /// A web page stays in the encoding on record when it is read again for
    /// its names. It isn't guessed at once more, and the listener's own choice
    /// of one stays theirs.
    func testAWebPageKeepsItsEncoding() async throws {
        let table = "<table><tr><th>Товар</th><th>Мера</th></tr><tr><td>Лён</td><td>40 м</td></tr></table>"
        let bytes = try XCTUnwrap("<html><body>\(table)</body></html>".data(using: .windowsCP1251))
        var book = try makePackagedFile("Page", format: .html, fileExtension: "html") { try bytes.write(to: $0) }
        book.tableReading = .commas
        book.textEncoding = "windows-1251"
        book.textEncodingSource = .chosen
        book = try commitCache(of: book)
        XCTAssertEqual(try MarkdownCacheService.loadFromCache(for: book).chapters.map(\.text), ["Товар, Мера\n\nЛён, 40 м"])
        let model = makeModel(with: [book])

        let outcome = await model.readTextAgain(bookID: book.id, choosing: .tableReading(.columnNames), quietly: true)

        XCTAssertTrue(outcome.succeeded, "\(outcome)")
        let row = try XCTUnwrap(model.bookByID(book.id))
        XCTAssertEqual(try MarkdownCacheService.loadFromCache(for: row).chapters.map(\.text), ["Товар, Мера\n\nТовар: Лён, Мера: 40 м"])
        XCTAssertEqual(row.textEncoding, "windows-1251")
        XCTAssertEqual(row.textEncodingSource, .chosen)
    }
}
