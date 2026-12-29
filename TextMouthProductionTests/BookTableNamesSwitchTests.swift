import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// "Say column names before cells" and the books that are no spreadsheets
/// (FR25). The library's follow the switch as its spreadsheets do
/// (`SpreadsheetSwitchTests`), but only those whose files declare a table's
/// header are read again, and only of those is the listener told. What a
/// single book does is `BookTableNamesTests`', and what becomes of its places
/// `SpreadsheetColumnNamesTests`'.
@MainActor
final class BookTableNamesSwitchTests: CloudMaintenanceTestCase {

    // MARK: - Fixtures

    /// A web page of `body` as a book of the library, read with commas.
    private func makePage(_ name: String, _ body: String) throws -> Book {
        var book = try makePackagedFile(name, format: .html, fileExtension: "html") {
            try Data("<html><body>\(body)</body></html>".utf8).write(to: $0)
        }
        book.tableReading = .commas
        return try commitCache(of: book)
    }

    /// The books that still wait for the switch in `store`.
    private func waiting(in store: UserDefaults) -> Set<UUID> { Set(BookTableReading.progress.read(from: store).waiting) }

    /// How often the debug log says that `book` was read again as its tables
    /// are to be read.
    private func timesReadAgain(_ book: Book) -> Int {
        logLineCount("\(LibraryViewModel.tableReadingChangedLogTag): \(book.title)")
    }

    // MARK: - The Library Follows

    /// Turning the switch on reads each book again whose tables name their
    /// columns, and turning it off takes the names away. VoiceOver says what
    /// that came to once, of the spreadsheets and the others together. A book
    /// whose table names nothing, and one without any, are never read again.
    func testTheLibrarysBooksFollowTheSwitch() async throws {
        let store = makeSandboxedPreferences("book-tables-library")
        let books = try GoodsFile.books.map { ($0, try makeGoods($0)) }
        let sheet = try makeGoods(.workbook)
        let untouched = [
            try makePage("Plain", "<table><tr><td>Linen</td><td>40 metres</td></tr></table>"), try commitCache(of: makePackagedBook()),
        ]
        let model = makeModel(with: [sheet] + untouched + books.map(\.1))

        let turnedOn = await followColumnNames(store, turnedTo: true, in: model)
        XCTAssertEqual(turnedOn, ["1 spreadsheet now says its column names. \(books.count) books now say their tables' column names."])
        for (kind, book) in books + [(.workbook, sheet)] { try assertReads(book, of: kind, in: model, .columnNames) }

        let again = await followColumnNames(store, in: model)
        XCTAssertEqual(again, [], "a switch that didn't change was followed again")

        let turnedOff = await followColumnNames(store, turnedTo: false, in: model)
        XCTAssertEqual(turnedOff, ["1 spreadsheet no longer says its column names. \(books.count) books no longer say their tables' column names."])
        for (kind, book) in books + [(.workbook, sheet)] { try assertReads(book, of: kind, in: model, .commas) }
        for book in untouched {
            XCTAssertEqual(model.bookByID(book.id), book, book.title)
            XCTAssertEqual(timesReadAgain(book), 0, book.title)
        }
        XCTAssertEqual(BookTableReading.progress.read(from: store), ReadingProgress(reading: BookTableReading(tables: .commas)))
    }

    /// A book whose file has a header's cell but no column to name is read
    /// once and stays as it was. The listener hears nothing of it, and no
    /// launch reads it again.
    func testABookThatNamesNothingAfterAllIsNotToldOf() async throws {
        let store = makeSandboxedPreferences("book-tables-nothing")
        let book = try makePage("One Column", "<table><tr><th>Item</th></tr><tr><td>Linen</td></tr></table>")
        let text = MarkdownCacheService.cacheURL(for: book)
        let before = contents(of: text)
        let model = makeModel(with: [book])

        let said = await followColumnNames(store, turnedTo: true, in: model)

        XCTAssertEqual(said, [])
        XCTAssertEqual(contents(of: text), before)
        XCTAssertEqual(model.bookByID(book.id), book)
        XCTAssertEqual(waiting(in: store), [])
    }

    /// Text the listener edited is never read over, and a document with a
    /// password can't be read without it. A book only in the cloud waits: the
    /// listener is told of one that is known to have a table, while one that
    /// may have none is looked at again without a word. The next launch reads
    /// both, once their files are here.
    func testWhatStaysAndWhatWaitsIsSaid() async throws {
        let store = makeSandboxedPreferences("book-tables-left")
        let here = try makeGoods(.webPage), edited = try makeGoods(.epub), away = try makeGoods(.kindle)
        var unknown = try makeGoods(.epub)
        unknown.tableReading = nil
        let own = try addOwnLine(to: edited)
        let locked = try makeLockedBook(of: makeGoods(.document(.word)).bookFileURL, format: .docx)
        for book in [away, unknown] { cloud.markDataless(book.bookFileURL) }
        let model = makeModel(with: [here, edited, locked, away, unknown])

        let said = await followColumnNames(store, turnedTo: true, in: model, access: cloud.access)

        XCTAssertEqual(said, [
            "1 book now says its tables' column names. "
                + "2 books stay as they were, because you edited their text or they have a password. "
                + "1 book couldn't be read now. The next time TextMouth opens, it will try again.",
        ])
        XCTAssertEqual(model.bookByID(locked.id), locked)
        try assertReads(here, of: .webPage, in: model, .columnNames)
        try assertReads(away, of: .kindle, in: model, .commas)
        try assertReads(unknown, of: .epub, in: model, .commas)
        XCTAssertEqual(waiting(in: store), [away.id, unknown.id])

        let atLaunch = await followColumnNames(store, in: model, atLaunch: true)

        XCTAssertEqual(atLaunch, [], "a launch says nothing of what nobody just asked for")
        try assertReads(away, of: .kindle, in: model, .columnNames)
        try assertReads(unknown, of: .epub, in: model, .columnNames)
        XCTAssertEqual(contents(of: MarkdownCacheService.cacheURL(for: edited)), own, "the listener's own text was changed")
        XCTAssertEqual(waiting(in: store), [])
    }

    /// A book whose text the listener is editing waits, and the edit goes on.
    func testABookBeingEditedWaits() async throws {
        let store = makeSandboxedPreferences("book-tables-edit")
        let editing = try makeGoods(.epub)
        let model = makeModel(with: [editing])
        holdInAnEditSession(editing)

        _ = await followColumnNames(store, turnedTo: true, in: model)

        XCTAssertTrue(model.textEditSessions.isEditing(editing.id), "the edit was ended")
        try assertReads(editing, of: .epub, in: model, .commas)
        XCTAssertEqual(waiting(in: store), [editing.id])
    }

    /// Turned back while the library's other books follow it, the switch is
    /// followed to where it ended, by the spreadsheets that were done too.
    func testASwitchTurnedBackMeanwhileIsFollowedToWhereItEnds() async throws {
        let store = makeSandboxedPreferences("book-tables-back")
        let sheet = try makeGoods(.workbook), first = try makeGoods(.epub), second = try makeGoods(.webPage)
        let model = makeModel(with: [sheet, first, second])
        let held = holdCacheGeneration(of: first)
        SpreadsheetPreferences.namesColumns.write(true, to: store)

        let heard = await recordingAnnouncementsWhileAwaiting {
            model.followColumnNamesSwitch(in: store)
            await fulfillment(of: [held.reached], timeout: 20)
            SpreadsheetPreferences.namesColumns.write(false, to: store)
            held.gate.signal()
            await model.columnNamesPass?.value
        }

        XCTAssertEqual(heard.announcements.map(\.message), [
            "1 spreadsheet no longer says its column names. 1 book no longer says its tables' column names.",
        ])
        for (kind, book) in [(GoodsFile.workbook, sheet), (.epub, first), (.webPage, second)] { try assertReads(book, of: kind, in: model, .commas) }
        XCTAssertEqual(BookTableReading.progress.read(from: store), ReadingProgress(reading: BookTableReading(tables: .commas)))
    }

    /// A book that came by sync and was never opened here takes the names for
    /// its first opening, with nothing read now, when its file declares a
    /// header; one whose file declares none records nothing.
    func testABookNeverReadHereIsReadSoWhenItIsOpened() async throws {
        let store = makeSandboxedPreferences("book-tables-unread")
        var arrived = try makePackagedFile("Goods", format: .epub, fileExtension: "epub") { try writeGoods(as: .epub, to: $0) }
        var plain = try makePackagedFile("Plain", format: .html, fileExtension: "html") {
            try Data("<html><body><table><tr><td>Linen</td><td>40 metres</td></tr></table></body></html>".utf8).write(to: $0)
        }
        arrived.cacheFormatVersion = nil
        plain.cacheFormatVersion = nil
        for book in [arrived, plain] { try book.saveBookInfoThrowing() }
        let model = makeModel(with: [arrived, plain])

        _ = await followColumnNames(store, turnedTo: true, in: model)

        XCTAssertNil(contents(of: MarkdownCacheService.cacheURL(for: arrived)), "the book was read now")
        let row = try XCTUnwrap(model.bookByID(arrived.id))
        XCTAssertEqual(row.tableReading, .columnNames)
        XCTAssertEqual(try openedContent(of: row).chapters.map(\.text), [GoodsFile.epub.text(.columnNames)])
        XCTAssertEqual(model.bookByID(plain.id), plain)
    }

    // MARK: - At a Launch

    /// Where the switch was on before TextMouth could name the columns of
    /// other books, the first launch that can reads them again, without a
    /// word and once.
    func testTheFirstLaunchFollowsASwitchThatWasOnAlready() async throws {
        let store = makeSandboxedPreferences("book-tables-update")
        let book = try makeGoods(.epub), sheet = try makeGoods(.workbook, reading: .columnNames)
        let model = makeModel(with: [book, sheet])
        SpreadsheetPreferences.namesColumns.write(true, to: store)
        SpreadsheetPreferences.progress.write(ColumnNamesProgress(names: true), to: store)

        for _ in 1...2 {
            let heard = await followColumnNames(store, in: model, atLaunch: true)
            XCTAssertEqual(heard, [])
            try assertReads(book, of: .epub, in: model, .columnNames)
            XCTAssertEqual(timesReadAgain(book), 1)
        }
        XCTAssertEqual(timesReadAgain(sheet), 0)
    }

    /// A quit in the middle leaves what was not read again yet to the next
    /// launch, which passes over what was.
    func testTheLaunchGoesOnWithWhatAQuitLeft() async throws {
        let store = preservedColumnNamesSwitch()
        let done = try makeGoods(.epub, reading: .columnNames), left = try makeGoods(.webPage)
        let model = makeModel(with: [done, left])
        SpreadsheetPreferences.namesColumns.write(true, to: store)
        SpreadsheetPreferences.progress.write(ColumnNamesProgress(names: true), to: store)
        BookTableReading.progress.write(ReadingProgress(reading: BookTableReading(tables: .columnNames), waiting: [done.id, left.id]), to: store)

        let heard = await recordingAnnouncementsWhileAwaiting {
            model.startupMaintenanceDidEnd()
            await model.columnNamesPass?.value
        }

        XCTAssertEqual(heard.announcements.map(\.message), [])
        try assertReads(done, of: .epub, in: model, .columnNames)
        try assertReads(left, of: .webPage, in: model, .columnNames)
        XCTAssertEqual([timesReadAgain(done), timesReadAgain(left)], [0, 1])
        XCTAssertEqual(waiting(in: store), [])
    }

    /// How far the library's books have followed the switch is kept, and
    /// taken for the start when it can't be read. It is this device's state,
    /// so config.json never carries it.
    func testHowFarTheBooksFollowedIsKeptOnThisDeviceOnly() {
        let store = makeSandboxedPreferences("book-tables-progress")
        let start = ReadingProgress(reading: BookTableReading(tables: .commas))
        XCTAssertEqual(BookTableReading.progress.read(from: store), start)
        let progress = ReadingProgress(reading: BookTableReading(tables: .columnNames), waiting: [UUID(), UUID()])
        BookTableReading.progress.write(progress, to: store)
        XCTAssertEqual(BookTableReading.progress.read(from: store), progress)
        XCTAssertEqual(SpreadsheetPreferences.progress.read(from: store), ColumnNamesProgress(), "the spreadsheets' progress was written over")
        store.set("further along", forKey: BookTableReading.progress.key)
        XCTAssertEqual(BookTableReading.progress.read(from: store), start)
        XCTAssertTrue(ConfigService.AppConfig.Portability.localStoreKeys.contains(BookTableReading.progress.key))
    }

    // MARK: - Two Devices

    /// The names another device's switch gave a book stay here at every
    /// launch, though this one's switch says otherwise and always has. Turned
    /// on here, the switch finds them already, and turned off takes them away.
    func testAnotherDevicesNamesStayThoughTheSwitchHereSaysOtherwise() async throws {
        let store = makeSandboxedPreferences("book-tables-devices")
        for kind in GoodsFile.books {
            SpreadsheetPreferences.namesColumns.write(false, to: store)
            let book = try makeGoods(kind)
            let model = makeModel(with: [book])

            let outcome = await syncColumnNames(to: book, in: model)
            XCTAssertEqual(outcome, .landed, "\(kind)")
            try assertReads(book, of: kind, in: model, .columnNames)
            XCTAssertEqual(try recordedBook(like: book).tableReading, .columnNames, "\(kind)")

            let atLaunch = await followColumnNames(store, in: model, atLaunch: true)
            XCTAssertEqual(atLaunch, [], "\(kind)")
            try assertReads(book, of: kind, in: model, .columnNames)

            let turnedOn = await followColumnNames(store, turnedTo: true, in: model)
            XCTAssertEqual(turnedOn, [], "\(kind)")
            let turnedOff = await followColumnNames(store, turnedTo: false, in: model)
            XCTAssertEqual(turnedOff, ["1 book no longer says its tables' column names."], "\(kind)")
            try assertReads(book, of: kind, in: model, .commas)
        }
    }

    /// Another device's switch never replaces text the listener edited here,
    /// whether it gives the names or takes them, and waits while the text is
    /// being edited, that edit going on.
    func testAnotherDevicesSwitchLeavesTextEditedHere() async throws {
        let edited = try makeGoods(.epub), editing = try makeGoods(.webPage), named = try makeGoods(.webPage, reading: .columnNames)
        let own = try addOwnLine(to: edited), ownWithNames = try addOwnLine(to: named)
        let model = makeModel(with: [edited, editing, named])
        holdInAnEditSession(editing)

        let outcomes = [await syncColumnNames(to: edited, in: model), await syncColumnNames(to: editing, in: model)]
        let taken = await model.syncApplySharedValue(SyncSharedValueUpdate(bookID: named.id, name: "tableReading", value: .string("commas")))

        XCTAssertEqual(outcomes, [.left, .waits])
        XCTAssertEqual(taken, .left)
        XCTAssertEqual(contents(of: MarkdownCacheService.cacheURL(for: edited)), own, "the listener's own text was replaced")
        XCTAssertEqual(contents(of: MarkdownCacheService.cacheURL(for: named)), ownWithNames, "the listener's own text was replaced")
        XCTAssertTrue(model.textEditSessions.isEditing(editing.id), "the edit was ended")
        try assertReads(editing, of: .webPage, in: model, .commas)
    }
}
