import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// A book that says each column's name before its tables' cells, in the app:
/// every saved place goes to the same place in its own cell, however the book
/// comes to read the other way. It may be read again as the switch says, be
/// opened with places another device saved in the other reading, or be
/// replaced by a copy that reads otherwise. That holds of a spreadsheet
/// (FR58) and of every other kind of book whose tables can name their columns
/// (FR25), so the tests of it go over them all (`GoodsFile`). Each book is a
/// package in this test's own library folder (`CloudMaintenanceTestCase`).
@MainActor
final class SpreadsheetColumnNamesTests: CloudMaintenanceTestCase {

    // MARK: - Reading a Book Again

    /// The document setting changes only printed margins. With the margin
    /// present the column switch still carries repeated words by their cells.
    /// Turning both back restores the original bytes, places and notes.
    func testPrintedHeadersAndColumnNamesKeepTheirOwnPlaces() async throws {
        let store = makeSandboxedPreferences("print-columns")
        let kind = GoodsFile.workbook
        let places = try kind.spots()
        let book = try saving(places, in: .commas, wordless: 4, on: makeGoods(kind, printsHeader: true), of: kind)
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
            let text = kind.text(reading).replacingOccurrences(of: "Shed\n\n", with: "Shed\n\n" + added)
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
        try assertPlaces(of: XCTUnwrap(model.bookByID(book.id)), of: kind, are: places, in: .commas, "row")
        try assertPlaces(of: recordedBook(like: book), of: kind, are: places, in: .commas, "record")
    }

    /// The package still records a local reading even if the row lost
    /// its analysis. A switch from another device can move these places,
    /// including one without words, instead of waiting for a first opening.
    func testSyncMovesPlacesInAWorkbookReadHereDespiteItsRow() async throws {
        let kind = GoodsFile.workbook
        let places = try kind.spots()
        var book = try saving(places, in: .commas, wordless: 4, on: makeGoods(kind, printsHeader: true), of: kind)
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
        let book = try makeGoods(.workbook, printsHeader: true)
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
        let expected = GoodsFile.workbook.text(.columnNames).replacingOccurrences(of: "Shed\n\n", with: "Shed\n\nHeader: Storage\n\n")
        XCTAssertEqual(try MarkdownCacheService.loadFromCache(for: row).chapters.map(\.text), [expected])
        XCTAssertEqual(row.marginReading, .headersAndFooters)
        XCTAssertEqual(row.tableReading, .columnNames)
        XCTAssertTrue(DocumentPreferences.progress.read(from: store).waiting.isEmpty)
        XCTAssertTrue(SpreadsheetPreferences.progress.read(from: store).waiting.isEmpty)
    }

    /// A book of the library read again with its column names, and then
    /// without them: the text, the row, and the record say so, and every
    /// place goes with its cell and comes back to where it was, the one saved
    /// without words around it too.
    func testEveryPlaceGoesWithItsCellAndComesBack() async throws {
        for kind in GoodsFile.allCases {
            let spots = try kind.spots()
            let book = try saving(spots, in: .commas, wordless: 4, on: makeGoods(kind), of: kind)
            let model = makeModel(with: [book])
            let before = try Data(contentsOf: MarkdownCacheService.cacheURL(for: book))

            for (reading, times) in [(TableReading.columnNames, 1), (.commas, 2)] {
                let outcome = await model.readTextAgain(bookID: book.id, choosing: .tableReading(reading), quietly: true)

                XCTAssertTrue(outcome.succeeded, "\(kind), \(reading): \(outcome)")
                let row = try XCTUnwrap(model.bookByID(book.id))
                let record = try recordedBook(like: book)
                XCTAssertEqual(
                    try MarkdownCacheService.loadFromCache(for: record).chapters.map(\.text), [kind.text(reading)], "\(kind), \(reading)"
                )
                for (whose, held) in [("row", row), ("record", record)] {
                    XCTAssertEqual(held.tableReading, reading, "\(kind), \(whose)")
                    try assertPlaces(of: held, of: kind, are: spots, in: reading, "\(whose), \(reading)")
                }
                XCTAssertEqual(timesAllPlacesFollowedTheirCells(of: book), times, "\(kind), \(reading)")
            }
            XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: book)), before, "\(kind): the text came back otherwise")
        }
    }

    /// A reader that has the book open shows the new text at once, its cursor
    /// at the same character of the same cell, and so its bookmarks and its
    /// skipped heading, there and back.
    func testAnOpenReaderStaysInItsCell() async throws {
        for kind in GoodsFile.allCases {
            let spots = try kind.spots()
            let book = try saving(spots, in: .commas, on: makeGoods(kind), of: kind)
            let model = makeModel(with: [book])
            let reader = openReader(on: book, in: model)
            await waitForReaderToLoadYielding(reader)
            XCTAssertEqual(reader.content?.chapters.map(\.text), [kind.text(.commas)], "\(kind)")
            XCTAssertEqual(reader.currentCharacterOffset, spots.first?[.commas], "\(kind)")

            for reading in [TableReading.columnNames, .commas] {
                let outcome = await model.readTextAgain(bookID: book.id, choosing: .tableReading(reading), quietly: true)

                XCTAssertTrue(outcome.succeeded, "\(kind), \(reading): \(outcome)")
                XCTAssertEqual(reader.content?.chapters.map(\.text), [kind.text(reading)], "\(kind)")
                XCTAssertNil(reader.content?.tableCells, "\(kind): the reader keeps the map it no longer needs")
                XCTAssertEqual(reader.currentCharacterOffset, spots.first?[reading], "\(kind), \(reading)")
                try assertPlaces(of: reader.book, of: kind, are: spots, in: reading, "the reader")
            }
        }
    }

    /// The book's file may have changed since its text was read. Each place
    /// is then found by its words in what the new file reads as without the
    /// change, and goes to its cell from there.
    func testPlacesInAChangedFileAreFoundByTheirWordsAndThenTheirCells() async throws {
        for kind in GoodsFile.allCases {
            for (before, after) in [(TableReading.commas, TableReading.columnNames), (.columnNames, .commas)] {
                let book = try saving(kind.spots(), in: before, on: makeGoods(kind, reading: before), of: kind)
                try writeGoods(GoodsFile.restocked, as: kind, to: book.bookFileURL)
                let model = makeModel(with: [book])

                let outcome = await model.readTextAgain(bookID: book.id, choosing: .tableReading(after), quietly: true)

                XCTAssertTrue(outcome.succeeded, "\(kind), \(after): \(outcome)")
                let row = try XCTUnwrap(model.bookByID(book.id))
                XCTAssertEqual(
                    try MarkdownCacheService.loadFromCache(for: row).chapters.map(\.text), [kind.text(after, restocked: true)], "\(kind), \(after)"
                )
                let expected = try kind.spots(restocked: true).compactMap { $0[after] }
                XCTAssertEqual(row.readingPosition?.characterOffset, expected.first, "\(kind), \(after)")
                XCTAssertEqual(row.bookmarks.map(\.characterOffset), Array(expected.dropFirst()), "\(kind), \(after)")
            }
        }
    }

    // MARK: - Places Saved in the Other Reading

    /// Another device may say the column names where this one doesn't yet, or
    /// the other way round. A place it saved opens here in the same cell,
    /// though its numbers are another row's in this text, and is saved so.
    func testPlacesSavedInTheOtherReadingOpenInTheirCells() async throws {
        for kind in GoodsFile.allCases {
            let spots = try kind.spots()
            for (here, there) in [(TableReading.columnNames, TableReading.commas), (.commas, .columnNames)] {
                let book = try saving(spots, in: there, on: makeGoods(kind, reading: here), of: kind)
                let model = makeModel(with: [book])

                let reader = openReader(on: book, in: model)
                await waitForReaderToLoadYielding(reader)

                XCTAssertEqual(reader.content?.chapters.map(\.text), [kind.text(here)], "\(kind): the text itself never changes")
                XCTAssertEqual(reader.currentCharacterOffset, spots.first?[here], "\(kind), \(there) to \(here)")
                try assertPlaces(of: reader.book, of: kind, are: spots, in: here, "the reader, \(there) to \(here)")
                try assertPlaces(of: XCTUnwrap(model.bookByID(book.id)), of: kind, are: spots, in: here, "the row, \(there) to \(here)")
                try assertPlaces(of: recordedBook(like: book), of: kind, are: spots, in: here, "the record, \(there) to \(here)")
                XCTAssertEqual(timesAllPlacesFollowedTheirCells(of: book), 1, "\(kind), \(there) to \(here)")
            }
        }
    }

    /// A first download brings the text the other device read, too, whose
    /// rows may read the other way. The first reading here, as the book is
    /// opened or in the launch's batch, finds each place in its own cell. A
    /// spreadsheet's text doesn't tell which cells its places are in, so the
    /// batch leaves them as they came, and the opening finds them.
    func testTheFirstReadingOverAnotherDevicesTextKeepsEveryPlaceInItsCell() async throws {
        for kind in GoodsFile.allCases {
            let spots = try kind.spots()
            for (here, there, atLaunch) in [(TableReading.columnNames, TableReading.commas, false), (.commas, .columnNames, true)] {
                var arrived = try makePackagedFile("Goods", format: kind.format, fileExtension: kind.fileExtension) { try writeGoods(as: kind, to: $0) }
                arrived.cacheFormatVersion = nil
                arrived.tableReading = there
                let fetched = try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: arrived, includesPages: true))
                try Data(fetched.utf8).write(to: MarkdownCacheService.cacheURL(for: arrived))
                arrived.tableReading = here
                let book = try saving(spots, in: there, on: arrived, of: kind)
                XCTAssertTrue(book.recordsNoReadingHere, "\(kind): the book counts as read here")
                let model = makeModel(with: [book])

                if atLaunch {
                    await runCacheBatch(on: model)
                    try assertPlaces(
                        of: XCTUnwrap(model.bookByID(book.id)), of: kind, are: spots, in: kind.format.isSpreadsheet ? there : here,
                        "the row before the book is opened"
                    )
                }
                let reader = openReader(on: try XCTUnwrap(model.bookByID(book.id)), in: model)
                await waitForReaderToLoadYielding(reader)

                XCTAssertEqual(reader.content?.chapters.map(\.text), [kind.text(here)], "\(kind), \(there) to \(here)")
                XCTAssertEqual(reader.currentCharacterOffset, spots.first?[here], "\(kind), \(there) to \(here)")
                try assertPlaces(of: reader.book, of: kind, are: spots, in: here, "the reader, \(there) to \(here)")
                try assertPlaces(of: recordedBook(like: book), of: kind, are: spots, in: here, "the record, \(there) to \(here)")
                XCTAssertEqual(timesAllPlacesFollowedTheirCells(of: book), 1, "\(kind), \(there) to \(here)")
            }
        }
    }

    /// A place that arrives from such a device while the book is open here
    /// never moves the reader, whose text has other words at its numbers. The
    /// library keeps it, a close saves nothing over it, and the next opening
    /// finds its cell.
    func testAnOpenReaderLeavesAPlaceOfTheOtherReadingToTheNextOpening() async throws {
        for kind in GoodsFile.allCases {
            let spots = try kind.spots()
            let book = try saving(spots, in: .commas, on: makeGoods(kind), of: kind)
            let model = makeModel(with: [book])
            let reader = openReader(on: book, in: model)
            await waitForReaderToLoadYielding(reader)

            // Read on, with the names, on another device: the merge gives the row
            // the place, and then tells the reader.
            let later = try kind.spot("Linen", 3, plus: 1)
            var state = try XCTUnwrap(model.bookByID(book.id))
            var place = try XCTUnwrap(saving([later], in: .columnNames, on: makeGoods(kind), of: kind).readingPosition)
            place.lastUpdated = Date(timeIntervalSinceNow: 60)
            state.readingPosition = place
            let recorder = recordingAnnouncements {
                model.updateBook(id: book.id) { $0.readingPosition = place }
                model.syncedReadingStates.send(SyncedReadingState(bookID: book.id, state: state.readingState, device: "iPhone"))
            }
            XCTAssertEqual(reader.currentCharacterOffset, spots.first?[.commas], "\(kind)")
            XCTAssertEqual(recorder.announcements.map(\.message), [], "\(kind)")
            reader.close()
            XCTAssertEqual(
                model.bookByID(book.id)?.readingPosition?.characterOffset, later[.columnNames], "\(kind): the close saved over the later place"
            )

            let next = openReader(on: try XCTUnwrap(model.bookByID(book.id)), in: model)
            await waitForReaderToLoadYielding(next)
            XCTAssertEqual(next.currentCharacterOffset, later[.commas], "\(kind)")
        }
    }

    // MARK: - Another Copy of the Book

    /// Replace Existing with a copy added after the switch was turned on, or
    /// off: the old copy's places go to their cells in the new one, which
    /// keeps its own reading.
    func testReplaceExistingCarriesThePlacesIntoTheNewReading() throws {
        keepDeletionsOutOfTheTrash()
        for kind in GoodsFile.allCases {
            let spots = try kind.spots()
            for (before, after) in [(TableReading.commas, TableReading.columnNames), (.columnNames, .commas)] {
                let hash = UUID().uuidString
                let existing = try saving(spots, in: before, on: makeGoods(kind, reading: before, hash: hash), of: kind)
                let copy = try makeGoods(kind, reading: after, hash: hash)
                let model = makeModel(with: [existing])

                XCTAssertFalse(model.addBookCheckingDuplicate(copy), "\(kind): the copy was not asked about as a duplicate")
                XCTAssertEqual(model.answerCurrentImportDecision(.replaceExisting), .success(nil), "\(kind)")

                let row = try XCTUnwrap(model.bookByID(existing.id))
                XCTAssertEqual(row.tmbDirectoryName, copy.tmbDirectoryName, "\(kind): the copy did not take the book's place")
                XCTAssertEqual(row.tableReading, after, "\(kind)")
                try assertPlaces(of: row, of: kind, are: spots, in: after, "the row")
            }
        }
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
            let toAlone = try XCTUnwrap(MarkdownCacheService.tableCells(of: book, in: alone), path)
            var named = book
            named.tableReading = .columnNames
            let written = try XCTUnwrap(MarkdownCacheService.generateCacheContent(for: named), path).content
            let toNamed = try XCTUnwrap(written.tableCells, path)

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
