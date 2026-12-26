import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// A spreadsheet that says each column's name before its cells (FR58), in the
/// app: every saved place goes to the same place in its own cell, however the
/// book comes to read the other way. It may be read again as the switch says,
/// be opened with places another device saved in the other reading, or be
/// replaced by a copy that reads otherwise. Each book is a package in this
/// test's own library folder (`CloudMaintenanceTestCase`).
@MainActor
final class SpreadsheetColumnNamesTests: CloudMaintenanceTestCase {

    // MARK: - The Workbook

    /// The rows of each of the workbook's three sheets: the same few words
    /// again and again, so that nothing but its cell tells where a place is.
    private static let goods = [
        ["Item", "Finish", "Amount"],
        ["Linen", "plain", "40 metres"],
        ["Linen", "plain", "40 metres"],
        ["Linen", "", "40 metres"],
        ["Linen", "plain", "40 metres"],
    ]

    /// A row that a later version of the file puts first in every sheet.
    private static let restocked = ["Rope", "tarred", "9 coils"]

    /// What a sheet's rows read as, each way, written out by hand.
    private static func lines(_ reading: TableReading, restocked: Bool) -> [String] {
        switch reading {
        case .commas:
            return ["Item, Finish, Amount"] + (restocked ? ["Rope, tarred, 9 coils"] : [])
                + ["Linen, plain, 40 metres", "Linen, plain, 40 metres", "Linen, , 40 metres", "Linen, plain, 40 metres"]
        case .columnNames:
            return ["Item, Finish, Amount"] + (restocked ? ["Item: Rope, Finish: tarred, Amount: 9 coils"] : []) + [
                "Item: Linen, Finish: plain, Amount: 40 metres", "Item: Linen, Finish: plain, Amount: 40 metres",
                "Item: Linen, Amount: 40 metres", "Item: Linen, Finish: plain, Amount: 40 metres",
            ]
        }
    }

    /// The workbook's text as its reader shows it, each way.
    private static func text(_ reading: TableReading, restocked: Bool = false) -> String {
        ["Shed", "Attic", "Loft"].flatMap { [$0] + lines(reading, restocked: restocked) }.joined(separator: "\n\n")
    }

    /// The same text with its sheets' headings, for places to be saved in.
    private func content(_ reading: TableReading) throws -> DocumentContent {
        let text = Self.text(reading)
        let headings = try ["Shed", "Attic", "Loft"].map { name in
            Heading(level: 1, text: name, chapterIndex: 0, characterOffset: try Phrase.offset(of: name, in: text))
        }
        return DocumentContent(title: "Goods", author: "", chapters: [Chapter(title: "Goods", text: text, headings: headings)])
    }

    /// An Excel file of the three sheets, each holding `rows`, in place of
    /// whatever is at `url`.
    private func writeWorkbook(of rows: [[String]], to url: URL, withHeader: Bool = false) throws {
        let elements = rows.enumerated().map { index, texts -> String in
            let number = index + 1
            let cells = zip(["A", "B", "C"], texts).filter { !$0.1.isEmpty }.map { xlsxText("\($0.0)\(number)", $0.1) }
            return "<row r=\"\(number)\">\(cells.joined())</row>"
        }
        let printed = withHeader ? "<headerFooter><oddHeader>Storage</oddHeader></headerFooter>" : ""
        let sheets = ["Shed", "Attic", "Loft"].map { XLSXTestSheet(name: $0, rows: elements.joined(), after: printed) }
        let package = try makeSheetPackage(named: "Goods.xlsx", parts: xlsxParts(sheets: sheets))
        try Data(contentsOf: package).write(to: url)
    }

    /// The workbook in a package of its own in this test's folder, recorded
    /// as read in `reading`, nil as every spreadsheet was before the switch,
    /// with its text cache committed.
    private func makeWorkbook(reading: TableReading? = nil, hash: String = UUID().uuidString, withHeader: Bool = false) throws -> Book {
        var book = try makePackagedFile("Goods", format: .spreadsheet, fileExtension: "xlsx") {
            try writeWorkbook(of: Self.goods, to: $0, withHeader: withHeader)
        }
        book.md5Hash = hash
        book.tableReading = reading
        return try commitCache(of: book)
    }

    // MARK: - The Places

    /// One place, by its offset in each reading's text.
    private typealias Spot = [TableReading: Int]

    /// The place `units` into the `occurrence`-th `words` (from 0) of the last
    /// sheet, which its text with column names has as `named`, when given.
    private func spot(_ words: String, _ occurrence: Int, plus units: Int = 0, named: String? = nil, restocked: Bool = false) throws -> Spot {
        /// Where `words` begin in the text read as `reading` says, which the
        /// last sheet's rows end.
        func offset(of words: String, _ reading: TableReading) throws -> Int {
            let sheet = Self.lines(reading, restocked: restocked).joined(separator: "\n\n")
            let start = Self.text(reading, restocked: restocked).utf16.count - sheet.utf16.count
            return start + (try Phrase.offset(of: words, in: sheet, occurrence: occurrence)) + units
        }
        return [.commas: try offset(of: words, .commas), .columnNames: try offset(of: named ?? words, .columnNames)]
    }

    /// A place of every kind, all in the last sheet: first the reading
    /// position, in the middle of a cell; then the bookmarks, in the order of
    /// the text: in the row of names, at a cell's start (with names, its
    /// column's), in a cell after an empty one, in a row's first cell, and at
    /// the end.
    private func spots(restocked: Bool = false) throws -> [Spot] {
        [
            try spot("40 metres", 1, plus: 3, restocked: restocked),
            try spot("Finish, Amount", 0, plus: 2, restocked: restocked),
            try spot("plain", 1, named: "Finish: plain", restocked: restocked),
            try spot("40 metres", 2, plus: 1, restocked: restocked),
            try spot("Linen", 3, plus: 2, restocked: restocked),
            [
                .commas: Self.text(.commas, restocked: restocked).utf16.count,
                .columnNames: Self.text(.columnNames, restocked: restocked).utf16.count,
            ],
        ]
    }

    /// `book` with a place saved at each of `spots` in the text read as
    /// `reading` says, and its middle sheet skipped, in its record too. Each
    /// place has the words around it, but for the one numbered `wordless`
    /// (from 0), as one saved before places kept them.
    private func saving(_ spots: [Spot], in reading: TableReading, wordless: Int? = nil, on book: Book) throws -> Book {
        let text = try content(reading)
        let measure = TextAnchor.measure(ofTextCachedBy: MarkdownCacheService.currentCacheVersion)
        /// The words around `offset`.
        func anchor(at offset: Int) -> TextAnchor? { text.anchor(at: TextPlace(chapter: 0, offset: offset), measuredIn: measure) }

        var saved = book
        saved.bookmarks = []
        for (number, spot) in spots.enumerated() {
            let offset = try XCTUnwrap(spot[reading])
            let words = number == wordless ? nil : anchor(at: offset)
            if number == 0 {
                saved.readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: offset, globalCharacterOffset: offset, anchor: words)
            } else {
                saved.bookmarks.append(
                    Bookmark(number: number, chapterIndex: 0, characterOffset: offset, label: "Place \(number)", anchor: words)
                )
            }
        }
        let attic = try skippedSheet(reading)
        saved.setSkippedHeadings([SkippedHeading(attic, anchor: anchor(at: attic.characterOffset))])
        try saved.saveBookInfoThrowing()
        return saved
    }

    /// The heading of the sheet the listener skips.
    private func skippedSheet(_ reading: TableReading) throws -> Heading {
        try XCTUnwrap(content(reading).allHeadings.first { $0.text == "Attic" })
    }

    /// Asserts that `book` holds `spots` as the text read as `reading` says
    /// has them, and skips the same sheet there.
    private func assertPlaces(
        of book: Book, are spots: [Spot], in reading: TableReading, _ whose: String, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        XCTAssertEqual(book.readingPosition?.characterOffset, spots.first?[reading], "\(whose): position", file: file, line: line)
        XCTAssertEqual(
            book.bookmarks.map(\.characterOffset), spots.dropFirst().compactMap { $0[reading] }, "\(whose): bookmarks", file: file, line: line
        )
        XCTAssertEqual(book.skippedHeadingIDs, [try skippedSheet(reading).id], "\(whose): skipped sheet", file: file, line: line)
    }

    /// How often the debug log says that all seven places of `book` went with
    /// their cells: the position, five bookmarks, and the skipped sheet.
    private func timesAllPlacesFollowedTheirCells(of book: Book) -> Int {
        logLineCount(
            "PLACES_RELOCATED: \(book.title): unchanged 0, moved by the diff 0, by the saved words 0, guessed 0, with their cells 7"
        )
    }

    // MARK: - Reading a Book Again

    /// The document setting changes only printed margins. With the margin
    /// present the column switch still carries repeated words by their cells.
    /// Turning both back restores the original bytes, places and notes.
    func testPrintedHeadersAndColumnNamesKeepTheirOwnPlaces() async throws {
        let store = makeSandboxedPreferences("print-columns")
        let places = try spots()
        let book = try saving(places, in: .commas, wordless: 4, on: makeWorkbook(withHeader: true))
        let model = makeModel(with: [book])
        let file = MarkdownCacheService.cacheURL(for: book)
        let original = try Data(contentsOf: file)
        DocumentPreferences.readsHeadersAndFooters.write(true, to: store)
        model.followDocumentSwitches(in: store, atLaunch: true)
        await model.documentSwitchesPass?.value

        let added = "Header: Storage\n\n"
        for reading in [TableReading.columnNames, .commas] {
            SpreadsheetPreferences.namesColumns.write(reading == .columnNames, to: store)
            model.followColumnNamesSwitch(in: store, atLaunch: true)
            await model.columnNamesPass?.value
            let row = try XCTUnwrap(model.bookByID(book.id))
            let text = Self.text(reading).replacingOccurrences(of: "Shed\n\n", with: "Shed\n\n" + added)
            XCTAssertEqual(try MarkdownCacheService.loadFromCache(for: row).chapters.map(\.text), [text])
            XCTAssertEqual(row.marginReading, .headersAndFooters)
            XCTAssertEqual(row.tableReading, reading)
            let offsets = places.compactMap { $0[reading] }.map { $0 + added.utf16.count }
            XCTAssertEqual(row.readingPosition?.characterOffset, offsets.first)
            XCTAssertEqual(row.bookmarks.map(\.characterOffset), Array(offsets.dropFirst()))
            XCTAssertEqual(row.bookmarks.map(\.label), book.bookmarks.map(\.label))
        }
        DocumentPreferences.readsHeadersAndFooters.write(false, to: store)
        model.followDocumentSwitches(in: store, atLaunch: true)
        await model.documentSwitchesPass?.value
        XCTAssertEqual(try Data(contentsOf: file), original)
        try assertPlaces(of: XCTUnwrap(model.bookByID(book.id)), are: places, in: .commas, "row")
        try assertPlaces(of: recordedBook(like: book), are: places, in: .commas, "record")
    }

    /// The package still records a local reading even if the row lost
    /// its analysis. A switch from another device can move these places,
    /// including one without words, instead of waiting for a first opening.
    func testSyncMovesPlacesInAWorkbookReadHereDespiteItsRow() async throws {
        let places = try spots()
        var book = try saving(places, in: .commas, wordless: 4, on: makeWorkbook(withHeader: true))
        book.cacheFormatVersion = nil
        book.textCacheFingerprint = nil
        XCTAssertTrue(book.recordsNoReadingHere)
        XCTAssertNotNil(book.ownStoredRecord()?.state.textCacheFingerprint)

        let model = makeModel(with: [book])
        let result = await model.syncApplySharedValue(
            SyncSharedValueUpdate(bookID: book.id, name: "marginReading", value: .string("headersAndFooters"))
        )
        XCTAssertEqual(result, .landed)
        let added = "Header: Storage\n\n"
        let expected = places.compactMap { $0[.commas] }.map { $0 + added.utf16.count }
        for saved in [try XCTUnwrap(model.bookByID(book.id)), try recordedBook(like: book)] {
            XCTAssertEqual(saved.marginReading, .headersAndFooters)
            XCTAssertEqual(saved.readingPosition?.characterOffset, expected.first)
            XCTAssertEqual(saved.bookmarks.map(\.characterOffset), Array(expected.dropFirst()))
            XCTAssertEqual(saved.bookmarks.map(\.label), book.bookmarks.map(\.label))
        }
    }

    /// Both settings reach the same workbook. Even if the listener turns
    /// both before the first pass starts, each one finishes in order and
    /// neither is postponed to the next launch.
    func testWorkbookSwitchesFinishInTheOrderChosen() async throws {
        let store = makeSandboxedPreferences("print-and-columns")
        let book = try makeWorkbook(withHeader: true)
        let model = makeModel(with: [book])
        DocumentPreferences.readsHeadersAndFooters.write(true, to: store)
        SpreadsheetPreferences.namesColumns.write(true, to: store)
        let heard = await recordingAnnouncementsWhileAwaiting {
            model.followDocumentSwitches(in: store)
            model.followColumnNamesSwitch(in: store)
            await model.columnNamesPass?.value
            await model.documentSwitchesPass?.value
        }
        XCTAssertEqual(heard.announcements.map(\.message), [
            "TextMouth has read 1 document again.", "1 spreadsheet now says its column names."
        ])
        let row = try XCTUnwrap(model.bookByID(book.id))
        let expected = Self.text(.columnNames).replacingOccurrences(of: "Shed\n\n", with: "Shed\n\nHeader: Storage\n\n")
        XCTAssertEqual(try MarkdownCacheService.loadFromCache(for: row).chapters.map(\.text), [expected])
        XCTAssertEqual(row.marginReading, .headersAndFooters)
        XCTAssertEqual(row.tableReading, .columnNames)
        XCTAssertTrue(DocumentPreferences.progress.read(from: store).waiting.isEmpty)
        XCTAssertTrue(SpreadsheetPreferences.progress.read(from: store).waiting.isEmpty)
    }

    /// A spreadsheet of the library read again with its column names, and
    /// then without them: the text, the row, and the record say so, and every
    /// place goes with its cell and comes back to where it was, the one saved
    /// without words around it too.
    func testEveryPlaceGoesWithItsCellAndComesBack() async throws {
        let spots = try spots()
        let book = try saving(spots, in: .commas, wordless: 4, on: makeWorkbook())
        let model = makeModel(with: [book])

        for (reading, times) in [(TableReading.columnNames, 1), (.commas, 2)] {
            let outcome = await model.readTextAgain(bookID: book.id, choosing: .tableReading(reading), quietly: true)

            XCTAssertTrue(outcome.succeeded, "\(reading): \(outcome)")
            let row = try XCTUnwrap(model.bookByID(book.id))
            let record = try recordedBook(like: book)
            XCTAssertEqual(try MarkdownCacheService.loadFromCache(for: record).chapters.map(\.text), [Self.text(reading)], "\(reading)")
            for (whose, held) in [("row", row), ("record", record)] {
                XCTAssertEqual(held.tableReading, reading, whose)
                try assertPlaces(of: held, are: spots, in: reading, "\(whose), \(reading)")
            }
            XCTAssertEqual(timesAllPlacesFollowedTheirCells(of: book), times, "\(reading)")
        }
    }

    /// A reader that has the book open shows the new text at once, its cursor
    /// at the same character of the same cell, and so its bookmarks and its
    /// skipped sheet.
    func testAnOpenReaderStaysInItsCell() async throws {
        let spots = try spots()
        let book = try saving(spots, in: .commas, on: makeWorkbook())
        let model = makeModel(with: [book])
        let reader = openReader(on: book, in: model)
        await waitForReaderToLoadYielding(reader)
        XCTAssertEqual(reader.content?.chapters.map(\.text), [Self.text(.commas)])
        XCTAssertEqual(reader.currentCharacterOffset, spots.first?[.commas])

        let outcome = await model.readTextAgain(bookID: book.id, choosing: .tableReading(.columnNames), quietly: true)

        XCTAssertTrue(outcome.succeeded, "\(outcome)")
        XCTAssertEqual(reader.content?.chapters.map(\.text), [Self.text(.columnNames)])
        XCTAssertNil(reader.content?.sheetCells, "the reader keeps the map it no longer needs")
        XCTAssertEqual(reader.currentCharacterOffset, spots.first?[.columnNames])
        try assertPlaces(of: reader.book, are: spots, in: .columnNames, "the reader")
    }

    /// The book's file may have changed since its text was read. Each place
    /// is then found by its words in what the new file reads as without the
    /// change, and goes to its cell from there.
    func testPlacesInAChangedFileAreFoundByTheirWordsAndThenTheirCells() async throws {
        let book = try saving(spots(), in: .commas, on: makeWorkbook())
        var rows = Self.goods
        rows.insert(Self.restocked, at: 1)
        try writeWorkbook(of: rows, to: book.bookFileURL)
        let model = makeModel(with: [book])

        let outcome = await model.readTextAgain(bookID: book.id, choosing: .tableReading(.columnNames), quietly: true)

        XCTAssertTrue(outcome.succeeded, "\(outcome)")
        let row = try XCTUnwrap(model.bookByID(book.id))
        XCTAssertEqual(try MarkdownCacheService.loadFromCache(for: row).chapters.map(\.text), [Self.text(.columnNames, restocked: true)])
        XCTAssertEqual(row.readingPosition?.characterOffset, try spots(restocked: true).first?[.columnNames])
        XCTAssertEqual(row.bookmarks.map(\.characterOffset), try spots(restocked: true).dropFirst().compactMap { $0[.columnNames] })
    }

    // MARK: - Places Saved in the Other Reading

    /// Another device may say the column names where this one doesn't yet, or
    /// the other way round. A place it saved opens here in the same cell,
    /// though its numbers are another row's in this text, and is saved so.
    func testPlacesSavedInTheOtherReadingOpenInTheirCells() async throws {
        let spots = try spots()
        for (here, there) in [(TableReading.columnNames, TableReading.commas), (.commas, .columnNames)] {
            let book = try saving(spots, in: there, on: makeWorkbook(reading: here))
            let model = makeModel(with: [book])

            let reader = openReader(on: book, in: model)
            await waitForReaderToLoadYielding(reader)

            XCTAssertEqual(reader.content?.chapters.map(\.text), [Self.text(here)], "the text itself never changes")
            XCTAssertEqual(reader.currentCharacterOffset, spots.first?[here], "\(there) to \(here)")
            try assertPlaces(of: reader.book, are: spots, in: here, "the reader, \(there) to \(here)")
            try assertPlaces(of: XCTUnwrap(model.bookByID(book.id)), are: spots, in: here, "the row, \(there) to \(here)")
            try assertPlaces(of: recordedBook(like: book), are: spots, in: here, "the record, \(there) to \(here)")
            XCTAssertEqual(timesAllPlacesFollowedTheirCells(of: book), 1, "\(there) to \(here)")
        }
    }

    /// A first download brings the text the other device read, too, whose
    /// rows may read the other way. The first reading here, as the book is
    /// opened or in the launch's batch, leaves that device's places as they
    /// came, since lining the two texts up would guess between cells that say
    /// the same, and the book opens with each place in its own cell.
    func testTheFirstReadingOverAnotherDevicesTextKeepsEveryPlaceInItsCell() async throws {
        let spots = try spots()
        for (here, there, atLaunch) in [(TableReading.columnNames, TableReading.commas, false), (.commas, .columnNames, true)] {
            var arrived = try makePackagedFile("Goods", format: .spreadsheet, fileExtension: "xlsx") { try writeWorkbook(of: Self.goods, to: $0) }
            arrived.cacheFormatVersion = nil
            arrived.tableReading = there
            let fetched = try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: arrived, includesPages: true))
            try Data(fetched.utf8).write(to: MarkdownCacheService.cacheURL(for: arrived))
            arrived.tableReading = here
            let book = try saving(spots, in: there, on: arrived)
            XCTAssertTrue(book.recordsNoReadingHere, "the workbook counts as read here")
            let model = makeModel(with: [book])

            if atLaunch {
                await runCacheBatch(on: model)
                try assertPlaces(of: XCTUnwrap(model.bookByID(book.id)), are: spots, in: there, "the row before the book is opened")
            }
            let reader = openReader(on: try XCTUnwrap(model.bookByID(book.id)), in: model)
            await waitForReaderToLoadYielding(reader)

            XCTAssertEqual(reader.content?.chapters.map(\.text), [Self.text(here)], "\(there) to \(here)")
            XCTAssertEqual(reader.currentCharacterOffset, spots.first?[here], "\(there) to \(here)")
            try assertPlaces(of: reader.book, are: spots, in: here, "the reader, \(there) to \(here)")
            try assertPlaces(of: recordedBook(like: book), are: spots, in: here, "the record, \(there) to \(here)")
            XCTAssertEqual(timesAllPlacesFollowedTheirCells(of: book), 1, "\(there) to \(here)")
        }
    }

    /// A place that arrives from such a device while the book is open here
    /// never moves the reader, whose text has other words at its numbers. The
    /// library keeps it, a close saves nothing over it, and the next opening
    /// finds its cell.
    func testAnOpenReaderLeavesAPlaceOfTheOtherReadingToTheNextOpening() async throws {
        let spots = try spots()
        let book = try saving(spots, in: .commas, on: makeWorkbook())
        let model = makeModel(with: [book])
        let reader = openReader(on: book, in: model)
        await waitForReaderToLoadYielding(reader)

        // Read on, with the names, on another device: the merge gives the row
        // the place, and then tells the reader.
        let later = try spot("Linen", 3, plus: 1)
        var state = try XCTUnwrap(model.bookByID(book.id))
        var place = try XCTUnwrap(saving([later], in: .columnNames, on: makeWorkbook()).readingPosition)
        place.lastUpdated = Date(timeIntervalSinceNow: 60)
        state.readingPosition = place
        let recorder = recordingAnnouncements {
            model.updateBook(id: book.id) { $0.readingPosition = place }
            model.syncedReadingStates.send(SyncedReadingState(bookID: book.id, state: state.readingState, device: "iPhone"))
        }
        XCTAssertEqual(reader.currentCharacterOffset, spots.first?[.commas])
        XCTAssertEqual(recorder.announcements.map(\.message), [])
        reader.close()
        XCTAssertEqual(model.bookByID(book.id)?.readingPosition?.characterOffset, later[.columnNames], "the close saved over the later place")

        let next = openReader(on: try XCTUnwrap(model.bookByID(book.id)), in: model)
        await waitForReaderToLoadYielding(next)
        XCTAssertEqual(next.currentCharacterOffset, later[.commas])
    }

    // MARK: - Another Copy of the Book

    /// Replace Existing with a copy added after the switch was turned on: the
    /// old copy's places go to their cells in the new one, which keeps its
    /// own reading.
    func testReplaceExistingCarriesThePlacesIntoTheNewReading() throws {
        keepDeletionsOutOfTheTrash()
        let spots = try spots()
        let hash = UUID().uuidString
        let existing = try saving(spots, in: .commas, on: makeWorkbook(hash: hash))
        let copy = try makeWorkbook(reading: .columnNames, hash: hash)
        let model = makeModel(with: [existing])

        XCTAssertFalse(model.addBookCheckingDuplicate(copy), "the copy was not asked about as a duplicate")
        XCTAssertEqual(model.answerCurrentImportDecision(.replaceExisting), .success(nil))

        let row = try XCTUnwrap(model.bookByID(existing.id))
        XCTAssertEqual(row.tmbDirectoryName, copy.tmbDirectoryName, "the copy did not take the book's place")
        XCTAssertEqual(row.tableReading, .columnNames)
        try assertPlaces(of: row, are: spots, in: .columnNames, "the row")
    }

    // MARK: - Every Reader of Spreadsheets

    /// Each format's own reader keeps its rows both ways: what every sample
    /// would read as the other way is, letter for letter, what its file gives
    /// when it is read so, headings and all.
    func testEverySampleKnowsItsOtherReading() throws {
        for path in [
            "csv/books.csv", "csv/latin1.csv", "csv/pipes.csv", "csv/semicolons.csv", "tsv/books.tsv",
            "xlsx/inventory.xlsx", "xlsx/ledger.xlsx", "xlsm/ledger.xlsm", "xltx/ledger.xltx",
            "ods/inventory.ods", "ods/ledger.ods", "fods/ledger.fods",
            "xls/excel95-ledger.xls", "xls/harbour-log.xls", "numbers/plant-sale.numbers",
        ] {
            let book = try importedForTest(copyOfFormatSample(path)).book
            XCTAssertNil(book.tableReading, "\(path) was read otherwise with the switch off")
            let alone = try openedContent(of: book)
            let toAlone = try XCTUnwrap(MarkdownCacheService.sheetCells(of: book, in: alone), path)
            var named = book
            named.tableReading = .columnNames
            let written = try XCTUnwrap(MarkdownCacheService.generateCacheContent(for: named), path).content
            let toNamed = try XCTUnwrap(written.sheetCells, path)

            XCTAssertNotEqual(written.chapters.map(\.text), alone.chapters.map(\.text), "\(path) says no column's name")
            XCTAssertEqual(toAlone.former.chapters.map(\.text), written.chapters.map(\.text), path)
            XCTAssertEqual(toAlone.former.allHeadings.map(\.id), written.allHeadings.map(\.id), path)
            XCTAssertEqual(toNamed.former.chapters.map(\.text), alone.chapters.map(\.text), path)
            XCTAssertEqual(toNamed.former.allHeadings.map(\.id), alone.allHeadings.map(\.id), path)
        }
    }

    /// A spreadsheet locked with a password keeps no text here: it is read
    /// anew each time it is opened, as its book records.
    func testAProtectedSpreadsheetReadsAsItsBookRecords() throws {
        var book = try makeLockedBook(of: copyOfFormatSample("xlsx/inventory.xlsx"), format: .spreadsheet)
        try UnlockedSources.unlock(fileAt: book.bookFileURL, format: .spreadsheet, password: Secret("secret"))
        defer { UnlockedSources.release(book.bookFileURL) }

        let cases: [(reading: TableReading?, row: String)] = [
            (nil, "Pens, 12, true"), (.columnNames, "Item: Pens, Count: 12, Needs a refill: true"),
        ]
        for (reading, row) in cases {
            book.tableReading = reading
            let text = allText(of: try openedContent(of: book))
            XCTAssertTrue(text.components(separatedBy: "\n").contains(row), text)
        }
    }
}
