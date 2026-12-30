import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// A rebuild of a book's text moves the book's saved places from the old
/// text to the new one (T06's branch D, TEXT-ANCHORS-ADDENDUM-2026-10-10.md,
/// section 9): the generation copies the old text aside with the places,
/// writes the new text, and moves the places, which the caller commits with
/// the book's analysis.
final class PlaceRelocationAtRebuildTests: CloudMaintenanceTestCase {
    // MARK: - An existing table (B26)

    /// Both places are deliberately unanchored. Only the old reading of
    /// the table can tell a rebuild which words they named.
    private static let afterTable = "All passengers take the lower ramp and collect tickets from the clerk."
    private static let spaced = "Port Fee\n\nAlder Quay 4.2\n\n" + afterTable
    private static let punctuated = "Port, Fee\n\nAlder Quay, 4.2\n\n" + afterTable

    /// Build a package as a previous release did, with a matching index
    /// and, unless `withPlaces` is false, a position and bookmark saved
    /// after the unmarked table.
    private func oldTableBook(html: Bool = false, withPlaces: Bool = true) throws -> Book {
        let source = html
            ? "<table><tr><th>Port</th><th>Fee</th></tr><tr><td>Alder Quay</td><td>4.2</td></tr></table><p>\(Self.afterTable)</p>"
            : "| Port | Fee |\n| --- | --- |\n| Alder Quay | 4.2 |\n\n" + Self.afterTable
        var book = try makePackagedBook(title: "Quay \(UUID().uuidString)", text: source)
        if html { book.format = .html }
        book = try commitCache(of: book)
        guard withPlaces else { return book }
        let offset = (Self.spaced as NSString).range(of: "lower").location
        book.readingPosition = ReadingPosition(characterOffset: offset, globalCharacterOffset: offset)
        book.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: (Self.spaced as NSString).range(of: "tickets").location)]
        let index = try XCTUnwrap(book.storedBookInfo()?.contentIndex)
        try book.saveBookInfoThrowing(contentIndex: index)
        return try recordedBook(like: book)
    }

    /// Opening the book twice and running the launch check must preserve
    /// the original words, bytes and coordinates, including on a cache hit.
    @MainActor
    func testAnExistingTableKeepsItsReadingAndPlacesOnBothOpens() throws {
        let book = try oldTableBook()
        let bytes = try Data(contentsOf: book.bookFileURL)
        let model = makeModel(with: [book])
        XCTAssertTrue(LibraryViewModel.booksNeedingCacheUpdate([book], access: .live).isEmpty)
        for _ in 0..<2 {
            let reader = openReader(on: try XCTUnwrap(model.bookByID(book.id)), in: model)
            waitForReaderToLoad(reader)
            XCTAssertEqual(reader.content?.chapters.first?.text, Self.spaced)
            XCTAssertEqual(reader.currentCharacterOffset, book.readingPosition?.characterOffset)
            XCTAssertEqual(reader.bookmarks.first?.characterOffset, book.bookmarks.first?.characterOffset)
            reader.close()
            XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: book)), bytes)
            let saved = try recordedBook(like: book)
            XCTAssertEqual(saved.readingPosition?.characterOffset, book.readingPosition?.characterOffset)
            XCTAssertEqual(saved.bookmarks.first?.characterOffset, book.bookmarks.first?.characterOffset)
        }
    }

    /// `book` as an older TextMouth left it: `older` changes its row and its
    /// record, which keeps its content index.
    private func olderReading(of book: Book, _ older: (inout Book) -> Void) throws -> Book {
        var book = book
        older(&book)
        try book.saveBookInfoThrowing(contentIndex: try XCTUnwrap(book.storedBookInfo()?.contentIndex))
        return try recordedBook(like: book)
    }

    /// A table book read before B26 reads as it did whatever has the launch's
    /// cache batch read its file again: its content.md lost, written by an
    /// older cache version, or read before its format's page reader was
    /// raised (PG09). Each keeps one space between its cells, its content.md
    /// byte for byte as it was, and its places at their words, and records
    /// no table reading.
    @MainActor
    func testAnExistingTableReadsAsBeforeWhenTheLaunchReadsItAgain() async throws {
        let lost = try oldTableBook()
        let outdated = try olderReading(of: oldTableBook()) { $0.cacheFormatVersion = "3.0.3" }
        let unpaged = try olderReading(of: oldTableBook(html: true)) { $0.pageReaderVersion = "1.0.4" }
        let books = [lost, outdated, unpaged]
        let bytes = try books.map { try Data(contentsOf: MarkdownCacheService.cacheURL(for: $0)) }
        MarkdownCacheService.deleteCache(for: lost)
        XCTAssertEqual(
            LibraryViewModel.booksNeedingCacheUpdate(books, access: cloud.access).map(\.id), books.map(\.id),
            "each book must be read again, or this proves nothing"
        )
        let model = makeModel(with: books)
        let finished = expectation(description: "The cache batch finished")
        finished.assertForOverFulfill = false

        model.extractMissingContentCaches(access: cloud.access) { finished.fulfill() }
        await fulfillment(of: [finished], timeout: 20)

        let lower = (Self.spaced as NSString).range(of: "lower").location
        let tickets = (Self.spaced as NSString).range(of: "tickets").location
        for (book, before) in zip(books, bytes) {
            XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: book)), before, book.title)
            XCTAssertEqual(try MarkdownCacheService.loadFromCache(for: book).chapters.first?.text, Self.spaced, book.title)
            for saved in [try XCTUnwrap(model.bookByID(book.id)), try recordedBook(like: book)] {
                XCTAssertNil(saved.tableReading, book.title)
                XCTAssertEqual(saved.cacheFormatVersion, MarkdownCacheService.currentCacheVersion, book.title)
                XCTAssertFalse(PageReaderVersions.isOutdated(saved), book.title)
                XCTAssertEqual(saved.readingPosition?.characterOffset, lower, book.title)
                XCTAssertEqual(saved.bookmarks.first?.characterOffset, tickets, book.title)
            }
            XCTAssertFalse(snapshotsHoldACopy(of: book), book.title)
        }
    }

    /// What a book's file gives read without pages, which the launch
    /// compares with content.md to tell TextMouth's own text from an edit
    /// (PG09, PG16), is read with the book's own table reading (B26): a
    /// book read before B26 with spaces, and one read since with commas and
    /// the marker, each its content.md byte for byte. Read with spaces, a
    /// book read since whose run for its pages failed would be taken for one
    /// changed by hand at the next launch, and its text copied aside.
    func testAReadingWithoutPagesFollowsTheBooksTableReading() throws {
        var books = [try oldTableBook(withPlaces: false), try oldTableBook(html: true, withPlaces: false)]
        let sources: [(text: String, format: BookFormat)] = [
            ("| Port | Fee |\n| --- | --- |\n| Alder Quay | 4.2 |\n", .markdown),
            ("<table><tr><th>Port</th><th>Fee</th></tr><tr><td>Alder Quay</td><td>4.2</td></tr></table>", .html),
        ]
        for source in sources {
            var new = try makePackagedBook(title: "New Quay \(UUID().uuidString)", text: source.text)
            new.format = source.format
            _ = try XCTUnwrap(MarkdownCacheService.generateReportedCacheAnalyzeAndStamp(for: &new, adoptingTableCommas: true))
            XCTAssertEqual(new.tableReading, .commas, "the book must read as an import reads it, or this proves nothing")
            books.append(new)
        }
        for book in books {
            let written = try Data(contentsOf: MarkdownCacheService.cacheURL(for: book))
            XCTAssertEqual(
                try MarkdownCacheService.extractedText(for: book, includesPages: false)?.bytes, written,
                "\(book.format), \(book.tableReading.map(\.rawValue) ?? "read before B26")"
            )
        }
    }

    /// A change of the comment alone is enough to retain the old bytes.
    /// Snapshot recovery must read each copy with its own rule, even
    /// after the package has already switched to commas.
    func testTableSnapshotReadsTheRuleOfItsOwnCopy() throws {
        let book = try oldTableBook()
        let generated = try XCTUnwrap(MarkdownCacheService.generateReportedCacheContent(for: book, adoptingTableCommas: true))
        let moved = try XCTUnwrap(generated.movedPlaces)
        defer { moved.discardSnapshot() }
        let snapshot = try XCTUnwrap(moved.snapshot)
        XCTAssertEqual(try snapshot.oldText().chapters.first?.text, Self.spaced)
        XCTAssertEqual(try MarkdownCacheService.loadFromCache(for: book).chapters.first?.text, Self.punctuated)
        XCTAssertEqual(moved.moved.position?.characterOffset, (Self.punctuated as NSString).range(of: "lower").location)
    }

    /// The old text is copied aside with the table reading its own record
    /// holds, whatever the book is read in now (B92): none where another
    /// device's commas have so far reached only the book, and commas where
    /// only the record still says so. A book without a record goes by its row.
    func testTheOldTextIsCopiedWithTheTableReadingItsRecordHolds() throws {
        let readings: [(recorded: TableReading?, row: TableReading?)] = [(nil, .commas), (.commas, nil)]
        for (recorded, row) in readings {
            var book = try olderReading(of: oldTableBook()) { $0.tableReading = recorded }
            book.tableReading = row
            let generated = try XCTUnwrap(MarkdownCacheService.generateReportedCacheContent(for: book, adoptingTableCommas: true))
            let moved = try XCTUnwrap(generated.movedPlaces)
            defer { moved.discardSnapshot() }
            XCTAssertEqual(try XCTUnwrap(moved.snapshot).record.tableReading, recorded)
        }
        var bare = Book(title: "Loose Quay", format: .markdown, filePath: "/nonexistent/loose-quay.md", md5Hash: "loose-quay")
        bare.tableReading = .commas
        XCTAssertEqual(bare.tableReadingOfPresentText(), .commas)
    }

    /// Redo changes both a pipe table and an already flattened HTML row.
    /// Keep the previous temporary cache alive to exercise the digest check.
    @MainActor
    func testStorageRedoChangesTableReadingOnceAndKeepsBothPlaces() async throws {
        let books = try [oldTableBook(), oldTableBook(html: true)]
        let model = makeModel(with: books)
        let cache = ReadingTextCache(folder: try makeSandboxDirectory("B26"), minimumContentByteCount: 0)
        defer { ReadingTextCache.waitForBackgroundWork() }
        for book in books {
            let old = try BookContentAnalysisService.load(book: book, readingTexts: cache)
            XCTAssertEqual(old.content.chapters.first?.text, Self.spaced)
            ReadingTextCache.waitForBackgroundWork()
            XCTAssertTrue(try BookContentAnalysisService.load(book: book, readingTexts: cache).readFromReadingTextCache)
        }
        let finished = expectation(description: "Storage finished Redo Text Extraction")
        finished.assertForOverFulfill = false
        guard model.redoAllTextExtraction(completion: { _ in finished.fulfill() }) else {
            return XCTFail("Storage refused Redo Text Extraction")
        }
        await fulfillment(of: [finished], timeout: 20)
        for book in books {
            let row = try XCTUnwrap(model.bookByID(book.id))
            let record = try recordedBook(like: book)
            for saved in [row, record] {
                let offset = (Self.punctuated as NSString).range(of: "lower").location
                XCTAssertEqual(saved.readingPosition?.characterOffset, offset)
                XCTAssertEqual(saved.readingPosition?.globalCharacterOffset, offset)
                XCTAssertEqual(saved.bookmarks.first?.characterOffset, (Self.punctuated as NSString).range(of: "tickets").location)
            }
            let result = try BookContentAnalysisService.load(book: record, readingTexts: cache)
            XCTAssertFalse(result.readFromReadingTextCache)
            XCTAssertTrue(result.usedPersistedIndex)
            XCTAssertEqual(result.content.chapters.first?.text, Self.punctuated)
            XCTAssertEqual(result.index.totalCharacterCount, Self.punctuated.utf16.count)
            ReadingTextCache.waitForBackgroundWork()
            let again = try BookContentAnalysisService.load(book: record, readingTexts: cache)
            XCTAssertTrue(again.readFromReadingTextCache)
            XCTAssertEqual(again.content.chapters.first?.text, Self.punctuated)
            XCTAssertFalse(snapshotsHoldACopy(of: book))
        }
    }

    /// A Markdown book with a place of every kind around its table and in
    /// it: the reading position in the first row's third cell ("water"),
    /// bookmarks before the table ("north"), in the second row's first cell
    /// after its first word ("Point"), and after the table ("tickets"), each
    /// with a label, and the heading after the table skipped.
    private static let tableAmidPlaces = """
        Ferries leave the north pier at dawn.

        | Port | Fee | Crossing |
        | --- | --- | --- |
        | Alder Quay | 4.2 | Calm water |
        | Birch Point | 6.0 | Open sea |

        ## Tickets

        All passengers take the lower ramp and collect tickets from the clerk.
        """

    /// `tableAmidPlaces` packaged as a previous release read it, its cells
    /// joined by spaces, with its places saved there without their words, so
    /// only the old reading of the table can say which words they named; and
    /// that reading.
    private func oldBookWithPlacesAroundATable() throws -> (book: Book, oldText: String) {
        var book = try commitCache(of: try makePackagedBook(title: "Crossings \(UUID().uuidString)", text: Self.tableAmidPlaces))
        let old = try MarkdownCacheService.loadFromCache(for: book)
        XCTAssertEqual(old.chapters.count, 1)
        let text = try XCTUnwrap(old.chapters.first?.text)
        XCTAssertTrue(text.contains("Alder Quay 4.2 Calm water"), "the old reading, or this proves nothing: \(text)")
        let offset = { (word: String) in (text as NSString).range(of: word).location }
        book.readingPosition = ReadingPosition(characterOffset: offset("water"), globalCharacterOffset: offset("water"))
        book.bookmarks = [
            Bookmark(number: 1, chapterIndex: 0, characterOffset: offset("north"), label: "Before the table"),
            Bookmark(number: 2, chapterIndex: 0, characterOffset: offset("Point"), label: "In a cell"),
            Bookmark(number: 3, chapterIndex: 0, characterOffset: offset("tickets"), label: "After the table"),
        ]
        book.setSkippedHeadings([SkippedHeading(try XCTUnwrap(old.allHeadings.first { $0.text == "Tickets" }))])
        try book.saveBookInfoThrowing(contentIndex: try XCTUnwrap(book.storedBookInfo()?.contentIndex))
        return (try recordedBook(like: book), text)
    }

    /// Redo Text Extraction moves a table to commas with every place the
    /// book keeps (B26): the position inside a cell, the bookmarks before
    /// the table, in a cell, and after it, with their labels, and the
    /// skipped heading after it are each at their own words in the new text,
    /// in the row and in the record, and the book records its reading.
    @MainActor
    func testStorageRedoKeepsPlacesBeforeInsideAndAfterATable() async throws {
        let (book, oldText) = try oldBookWithPlacesAroundATable()
        let model = makeModel(with: [book])

        _ = await model.redoAllTextExtractionReturningOutcome()

        let new = try MarkdownCacheService.loadFromCache(for: book)
        let text = try XCTUnwrap(new.chapters.first?.text)
        XCTAssertTrue(text.contains("Port, Fee, Crossing\n\nAlder Quay, 4.2, Calm water\n\nBirch Point, 6.0, Open sea"), text)
        XCTAssertNotEqual(text, oldText)
        let offset = { (word: String) in (text as NSString).range(of: word).location }
        let tickets = try XCTUnwrap(new.allHeadings.first { $0.text == "Tickets" })
        for saved in [try XCTUnwrap(model.bookByID(book.id)), try recordedBook(like: book)] {
            XCTAssertEqual(saved.tableReading, .commas)
            XCTAssertEqual(saved.readingPosition?.characterOffset, offset("water"))
            XCTAssertEqual(saved.readingPosition?.globalCharacterOffset, offset("water"))
            XCTAssertEqual(saved.bookmarks.map(\.characterOffset), [offset("north"), offset("Point"), offset("tickets")])
            XCTAssertEqual(saved.bookmarks.map(\.label), ["Before the table", "In a cell", "After the table"])
            XCTAssertEqual(saved.skippedHeadingIDs, [tickets.id])
        }
        XCTAssertFalse(snapshotsHoldACopy(of: book))
    }

    /// Redo Text Extraction leaves a table book whose content.md is only in
    /// the cloud as it was while the book has places to move (B26): only its
    /// old text can move them, and it is never downloaded for that, so the
    /// book waits, counted with the books left in the cloud, as one whose own
    /// file is there waits. A book with no place to move is read with commas.
    @MainActor
    func testStorageRedoLeavesATableBookWithPlacesWhoseTextIsInTheCloud() async throws {
        let book = try oldTableBook()
        let bare = try oldTableBook(withPlaces: false)
        XCTAssertFalse(bare.holdsPlacesToMove)
        let cacheURL = MarkdownCacheService.cacheURL(for: book)
        let bytes = try Data(contentsOf: cacheURL)
        cloud.markDataless(cacheURL, MarkdownCacheService.cacheURL(for: bare))
        let skipped = skipLine(.textReextraction, count: 1)
        let skipsBefore = logLineCount(skipped)
        let model = makeModel(with: [book, bare])

        _ = await model.redoAllTextExtractionReturningOutcome(access: cloud.access)

        let row = try XCTUnwrap(model.bookByID(book.id))
        XCTAssertNil(row.tableReading)
        XCTAssertEqual(row.relocatablePlaces, book.relocatablePlaces)
        XCTAssertEqual(try Data(contentsOf: cacheURL), bytes)
        XCTAssertEqual(logLineCount(skipped), skipsBefore + 1)
        XCTAssertFalse(snapshotsHoldACopy(of: book))
        XCTAssertEqual(try MarkdownCacheService.loadFromCache(for: bare).chapters.first?.text, Self.punctuated)
        XCTAssertEqual(model.bookByID(bare.id)?.tableReading, .commas)
    }

    /// Redo Text Extraction on another device reaches this one (B26): the
    /// book's table reading travels as a shared value, and a book read here
    /// is read again with commas, quietly, its places moving with their
    /// words as Redo moves them where it ran, so both devices read the same
    /// text with the places at the same words.
    @MainActor
    func testATableReadingFromAnotherDeviceReadsTheBookAgainWithItsPlaces() async throws {
        let book = try oldTableBook()
        let model = makeModel(with: [book])
        let update = SyncSharedValueUpdate(bookID: book.id, name: "tableReading", value: .string("commas"))

        let outcome = await model.syncApplySharedValue(update)

        XCTAssertEqual(outcome, .landed)
        XCTAssertEqual(try MarkdownCacheService.loadFromCache(for: book).chapters.first?.text, Self.punctuated)
        for saved in [try XCTUnwrap(model.bookByID(book.id)), try recordedBook(like: book)] {
            XCTAssertEqual(saved.tableReading, .commas)
            XCTAssertEqual(saved.readingPosition?.characterOffset, (Self.punctuated as NSString).range(of: "lower").location)
            XCTAssertEqual(saved.bookmarks.first?.characterOffset, (Self.punctuated as NSString).range(of: "tickets").location)
        }
        XCTAssertFalse(snapshotsHoldACopy(of: book))
    }

    /// The same file added again and answered Replace Existing is a new
    /// import (B26): the copy taking the book's place reads its table with
    /// commas, records that reading, and the places the book kept follow
    /// their words from the old copy's reading into it.
    @MainActor
    func testReplaceExistingReadsTheCopysTableWithCommasAndCarriesThePlaces() throws {
        keepDeletionsOutOfTheTrash()
        let existing = try oldTableBook()
        var copy = try makePackagedBook(
            title: "Second Quay \(UUID().uuidString)",
            text: "| Port | Fee |\n| --- | --- |\n| Alder Quay | 4.2 |\n\n" + Self.afterTable
        )
        copy.md5Hash = existing.md5Hash
        let generated = try XCTUnwrap(MarkdownCacheService.generateReportedCacheAnalyzeAndStamp(for: &copy, adoptingTableCommas: true))
        try copy.saveBookInfoThrowing(contentIndex: generated.content.contentIndex)
        XCTAssertEqual(copy.tableReading, .commas, "the copy must read as an import reads it, or this proves nothing")
        let model = makeModel(with: [existing])

        XCTAssertFalse(model.addBookCheckingDuplicate(copy), "the copy was not asked about as a duplicate")
        XCTAssertEqual(model.answerCurrentImportDecision(.replaceExisting), .success(nil))

        let row = try XCTUnwrap(model.bookByID(existing.id))
        XCTAssertEqual(row.tmbDirectoryName, copy.tmbDirectoryName, "the copy did not take the book's place")
        XCTAssertEqual(row.tableReading, .commas)
        XCTAssertEqual(try MarkdownCacheService.loadFromCache(for: row).chapters.first?.text, Self.punctuated)
        XCTAssertEqual(row.readingPosition?.characterOffset, (Self.punctuated as NSString).range(of: "lower").location)
        XCTAssertEqual(row.bookmarks.first?.characterOffset, (Self.punctuated as NSString).range(of: "tickets").location)
    }

    /// A web book a reader has open takes its changed copy in place (FR69),
    /// a new reading of a new file as Replace Existing's is: its table, read
    /// before B26, is read with commas from then on (B92), the book records
    /// that, and its places follow their words.
    @MainActor
    func testReloadFromWebReadsAnOpenBooksTableWithCommasAndKeepsThePlaces() async throws {
        let book = try olderReading(of: oldTableBook(html: true)) { $0.webSource = WebSource(address: WebTestPages.address) }
        XCTAssertNil(book.tableReading, "the book must have been read before B26, or this proves nothing")
        let sailing = "A late sailing was added on Sunday."
        let copy = try makeSandboxDirectory("B92").appendingPathComponent("changed.html")
        try Data((String(contentsOf: book.bookFileURL, encoding: .utf8) + "<p>\(sailing)</p>").utf8).write(to: copy)
        let model = makeModel(with: [book])

        let outcome = await model.readTextAgain(bookID: book.id, choosing: .reloadedFile(copy))

        XCTAssertNil(outcome.failureMessage)
        XCTAssertEqual(try MarkdownCacheService.loadFromCache(for: book).chapters.first?.text, Self.punctuated + "\n\n" + sailing)
        for saved in [try XCTUnwrap(model.bookByID(book.id)), try recordedBook(like: book)] {
            XCTAssertEqual(saved.tableReading, .commas)
            XCTAssertEqual(saved.readingPosition?.characterOffset, (Self.punctuated as NSString).range(of: "lower").location)
            XCTAssertEqual(saved.bookmarks.first?.characterOffset, (Self.punctuated as NSString).range(of: "tickets").location)
        }
        XCTAssertFalse(snapshotsHoldACopy(of: book))
    }

    // MARK: Generation

    /// A book with places, rebuilt from an older text, gets its places moved
    /// onto the same words in the new one, and the copy of the old text
    /// stays until the caller discards it.
    func testAGenerationMovesThePlacesAndKeepsTheCopy() throws {
        let fixture = try makeBookInAnOlderText(title: "Moved \(UUID().uuidString)")

        let generated = try XCTUnwrap(MarkdownCacheService.generateReportedCacheContent(for: fixture.book))
        let moved = try XCTUnwrap(generated.movedPlaces)

        XCTAssertEqual(moved.bookID, fixture.book.id)
        XCTAssertEqual(moved.original, fixture.book.relocatablePlaces)
        XCTAssertEqual(moved.moved.position?.chapterIndex, fixture.position.chapter)
        XCTAssertEqual(moved.moved.position?.characterOffset, fixture.position.offset)
        XCTAssertEqual(moved.moved.bookmarks.first?.chapterIndex, fixture.bookmark.chapter)
        XCTAssertEqual(moved.moved.bookmarks.first?.characterOffset, fixture.bookmark.offset)
        XCTAssertEqual(moved.moved.skippedHeadings.map(\.id), [fixture.notes.id])
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: fixture.book)), fixture.newBytes)

        // The copy stays until the book's record holds the places.
        let snapshot = try XCTUnwrap(moved.snapshot)
        XCTAssertTrue(FileManager.default.fileExists(atPath: snapshot.folder.path))
        XCTAssertTrue(snapshotsHoldACopy(of: fixture.book))
        moved.discardSnapshot()
        XCTAssertFalse(FileManager.default.fileExists(atPath: snapshot.folder.path))
        XCTAssertFalse(snapshotsHoldACopy(of: fixture.book))
    }

    /// A book with no place to move has nothing to copy aside.
    func testABookWithoutPlacesLeavesNoCopy() throws {
        let fixture = try makeBookInAnOlderText(title: "No Places \(UUID().uuidString)")
        var bare = fixture.book
        bare.readingPosition = nil
        bare.bookmarks = []
        bare.setSkippedHeadings(nil)
        XCTAssertFalse(bare.holdsPlacesToMove)

        let generated = try XCTUnwrap(MarkdownCacheService.generateReportedCacheContent(for: bare))

        XCTAssertNil(generated.movedPlaces)
        XCTAssertFalse(snapshotsHoldACopy(of: bare))
    }

    /// A rebuild that writes the text already there moves nothing, so it
    /// copies nothing.
    func testAnUnchangedTextLeavesNoCopy() throws {
        let fixture = try makeBookInAnOlderText(title: "Unchanged \(UUID().uuidString)")
        try fixture.newBytes.write(to: MarkdownCacheService.cacheURL(for: fixture.book), options: .atomic)

        let generated = try XCTUnwrap(MarkdownCacheService.generateReportedCacheContent(for: fixture.book))

        XCTAssertNil(generated.movedPlaces)
        XCTAssertFalse(snapshotsHoldACopy(of: fixture.book))
    }

    /// A book held by an Edit Text session is left to its session: the
    /// generation copies nothing (it may refuse to replace the text at all).
    func testABookInAnEditSessionLeavesNoCopy() throws {
        let fixture = try makeBookInAnOlderText(title: "Edited \(UUID().uuidString)")
        holdInAnEditSession(fixture.book)

        _ = try? MarkdownCacheService.generateReportedCacheContent(for: fixture.book)

        XCTAssertFalse(snapshotsHoldACopy(of: fixture.book))
    }

    // MARK: Committing the Moved Places

    /// The cache batch rebuilds the older text and commits the moved places
    /// with the analysis: the row and the record hold them, the copy is
    /// gone, and the debug log says once that the places were moved.
    @MainActor
    func testTheBatchCommitsTheMovedPlacesToTheRowAndTheRecord() async throws {
        let title = "Batch \(UUID().uuidString)"
        let fixture = try makeBookInAnOlderText(title: title)
        let model = makeModel(with: [fixture.book])

        await runCacheBatch(on: model)

        assertPlaces(of: try XCTUnwrap(model.bookByID(fixture.book.id)), areThoseOf: fixture)
        let record = try recordedBook(like: fixture.book)
        assertPlaces(of: record, areThoseOf: fixture)
        XCTAssertEqual(record.cacheFormatVersion, MarkdownCacheService.currentCacheVersion)
        XCTAssertFalse(snapshotsHoldACopy(of: fixture.book))
        XCTAssertEqual(logLineCount("PLACES_RELOCATED: \(title):"), 1)
    }

    /// Redo Text Extraction moves the places the same way.
    @MainActor
    func testRedoTextExtractionCommitsTheMovedPlaces() async throws {
        let fixture = try makeBookInAnOlderText(title: "Redo \(UUID().uuidString)")
        let model = makeModel(with: [fixture.book])
        let finished = expectation(description: "Redo Text Extraction finished")

        XCTAssertTrue(model.redoAllTextExtraction(access: .live) { _ in finished.fulfill() })
        await fulfillment(of: [finished], timeout: 20)

        assertPlaces(of: try XCTUnwrap(model.bookByID(fixture.book.id)), areThoseOf: fixture)
        assertPlaces(of: try recordedBook(like: fixture.book), areThoseOf: fixture)
        XCTAssertFalse(snapshotsHoldACopy(of: fixture.book))
    }

    /// Closing Settings discards the view, not the queue. When the result
    /// arrives both copies of the places must already agree.
    @MainActor
    func testStorageResultFollowsTheCommitOfTheMovedPlaces() async throws {
        let fixture = try makeBookInAnOlderText(title: "Storage \(UUID().uuidString)")
        let model = makeModel(with: [fixture.book])
        var spoken: [String] = []
        await model.textExtraction.redo(in: model) { spoken.append($0) }
        XCTAssertEqual(spoken, ["Done."])
        XCTAssertEqual(model.textExtraction.lastRedo?.message, spoken.first)

        assertPlaces(of: try XCTUnwrap(model.bookByID(fixture.book.id)), areThoseOf: fixture)
        assertPlaces(of: try recordedBook(like: fixture.book), areThoseOf: fixture)
        XCTAssertFalse(snapshotsHoldACopy(of: fixture.book))
    }

    /// A position saved while the batch rebuilds the text is the listener's
    /// newest: it wins over the moved one, in the row and in the record,
    /// while the bookmark and the skip still move.
    @MainActor
    func testAPositionSavedMeanwhileIsKept() async throws {
        let fixture = try makeBookInAnOlderText(title: "Meanwhile \(UUID().uuidString)")
        let model = makeModel(with: [fixture.book])
        let held = holdCacheGeneration(of: fixture.book)
        let finished = expectation(description: "The cache batch finished")

        model.extractMissingContentCaches { finished.fulfill() }
        await fulfillment(of: [held.reached], timeout: 20)
        model.persistReadingPosition(bookID: fixture.book.id, position: ReadingPosition(chapterIndex: 0, characterOffset: 3))
        held.gate.signal()
        await fulfillment(of: [finished], timeout: 20)

        let row = try XCTUnwrap(model.bookByID(fixture.book.id))
        let record = try recordedBook(like: fixture.book)
        for book in [row, record] {
            XCTAssertEqual(book.readingPosition?.chapterIndex, 0)
            XCTAssertEqual(book.readingPosition?.characterOffset, 3)
            XCTAssertEqual(book.bookmarks.first?.chapterIndex, fixture.bookmark.chapter)
            XCTAssertEqual(book.bookmarks.first?.characterOffset, fixture.bookmark.offset)
            XCTAssertEqual(book.skippedHeadingIDs, [fixture.notes.id])
        }
        XCTAssertFalse(snapshotsHoldACopy(of: fixture.book))
    }

    /// Another Mac wrote a newer position into the book's record (not into
    /// this Mac's row) before the batch moved the places: the record refuses
    /// the position's move, and the row must refuse it too, so that it holds
    /// no move its record doesn't. The bookmark and the skipped heading, which
    /// the record took, move in both.
    @MainActor
    func testAMoveNeverWinsOverANewerPositionFromAnotherMac() async throws {
        let fixture = try makeBookInAnOlderText(title: "Newer \(UUID().uuidString)")
        let model = makeModel(with: [fixture.book])
        let rowPosition = try XCTUnwrap(fixture.book.readingPosition)

        // The other Mac's save: another place in the older text, a minute
        // newer, written into the record only, as the fixture writes it.
        var otherMacsPosition = ReadingPosition(chapterIndex: 0, characterOffset: 3)
        otherMacsPosition.lastUpdated = rowPosition.lastUpdated.addingTimeInterval(60)
        var elsewhere = fixture.book
        elsewhere.readingPosition = otherMacsPosition
        try elsewhere.saveBookInfoThrowing()

        await runCacheBatch(on: model)

        // The record keeps the other Mac's position, as the file stores it.
        let record = try recordedBook(like: fixture.book)
        XCTAssertTrue(Book.isAsStored(record.readingPosition, otherMacsPosition), "the record lost the other Mac's position")
        // The row keeps the position it had, and is older than the record's.
        let row = try XCTUnwrap(model.bookByID(fixture.book.id))
        XCTAssertTrue(Book.isAsStored(row.readingPosition, rowPosition), "the row took the refused move")
        let rowDate = try XCTUnwrap(row.readingPosition?.lastUpdated)
        let recordDate = try XCTUnwrap(record.readingPosition?.lastUpdated)
        XCTAssertLessThan(rowDate, recordDate)
        // The moves the record took reach the row too.
        for book in [row, record] {
            XCTAssertEqual(book.bookmarks.count, 1)
            XCTAssertEqual(book.bookmarks.first?.chapterIndex, fixture.bookmark.chapter)
            XCTAssertEqual(book.bookmarks.first?.characterOffset, fixture.bookmark.offset)
            XCTAssertEqual(book.skippedHeadingIDs, [fixture.notes.id])
        }
        XCTAssertFalse(snapshotsHoldACopy(of: fixture.book))
    }

    /// A book whose text is only in the cloud is left alone: its places stay
    /// as they were, and nothing is copied.
    @MainActor
    func testABookInTheCloudKeepsItsPlaces() async throws {
        let fixture = try makeBookInAnOlderText(title: "Cloud \(UUID().uuidString)")
        let model = makeModel(with: [fixture.book])
        cloud.markDataless(MarkdownCacheService.cacheURL(for: fixture.book))

        await runCacheBatch(on: model, access: cloud.access)

        let row = try XCTUnwrap(model.bookByID(fixture.book.id))
        XCTAssertEqual(row.relocatablePlaces, fixture.book.relocatablePlaces)
        XCTAssertFalse(snapshotsHoldACopy(of: fixture.book))
    }

    // MARK: A Stop After the Commit

    /// What a batch that stopped right after committing a book leaves: the
    /// book's package record holds the rebuilt analysis and the moved
    /// places, and the library row (the fixture's book) holds neither.
    /// With `hadNoReader`, that batch ran in a TextMouth from before
    /// Markdown's reader had a version (FMT66).
    private func commitTheBatchAndStop(for fixture: BookInAnOlderText, hadNoReader: Bool = false) throws {
        var updated = fixture.book
        let generated = try XCTUnwrap(MarkdownCacheService.generateReportedCacheAnalyzeAndStamp(for: &updated))
        let moved = try XCTUnwrap(generated.movedPlaces)
        _ = try XCTUnwrap(LibraryPersistenceService.saveContentAnalysis(
            for: updated,
            index: generated.content.contentIndex,
            cacheFormatVersion: MarkdownCacheService.currentCacheVersion,
            movedPlaces: moved,
            pageReaderVersion: .some(hadNoReader ? nil : generated.pageReaderVersion)
        ))
        // The record holds the moved places now.
        assertPlaces(of: try recordedBook(like: fixture.book), areThoseOf: fixture)
    }

    /// Runs the next launch's passes over `model` until they end.
    @MainActor
    private func runTheNextLaunchsPasses(on model: LibraryViewModel) async {
        let finished = expectation(description: "The launch's passes ended")
        model.updateContentCachesAndStatistics(access: .live) { finished.fulfill() }
        await fulfillment(of: [finished], timeout: 60)
    }

    /// TextMouth stopped after the batch committed a book's analysis and
    /// moved places to its record, before the summary reached library.json.
    /// The next launch recovers the analysis from the record, and the row
    /// takes the record's places with it, so a later change of the row does
    /// not write its old places over the moved ones.
    @MainActor
    func testAStopAfterTheCommitStillBringsTheMovedPlacesToTheRow() async throws {
        let fixture = try makeBookInAnOlderText(title: "Stopped \(UUID().uuidString)")
        try commitTheBatchAndStop(for: fixture)

        // The next launch: library.json's row is the book as it was.
        let model = makeModel(with: [fixture.book])
        await runTheNextLaunchsPasses(on: model)

        let row = try XCTUnwrap(model.bookByID(fixture.book.id))
        XCTAssertEqual(row.cacheFormatVersion, MarkdownCacheService.currentCacheVersion)
        assertPlaces(of: row, areThoseOf: fixture)

        // Any change of the row writes its places to the record.
        model.updateEndOfBookBehavior(bookID: fixture.book.id, behavior: "stop")
        assertPlaces(of: try recordedBook(like: fixture.book), areThoseOf: fixture)
        XCTAssertFalse(snapshotsHoldACopy(of: fixture.book))
    }

    /// An update can follow the stop, with a reader that is due to read the
    /// book again. The row still takes the record's places first, and the
    /// launch after that reads the book with them.
    @MainActor
    func testAnUpdateAfterTheStopBringsTheMovedPlacesBeforeItsNewReader() async throws {
        let fixture = try makeBookInAnOlderText(title: "Updated \(UUID().uuidString)")
        try commitTheBatchAndStop(for: fixture, hadNoReader: true)

        let first = makeModel(with: [fixture.book])
        await runTheNextLaunchsPasses(on: first)
        let caughtUp = try XCTUnwrap(first.bookByID(fixture.book.id))
        assertPlaces(of: caughtUp, areThoseOf: fixture)
        XCTAssertTrue(PageReaderVersions.isDueForPages(caughtUp), "the new reader's turn must still come")

        let second = makeModel(with: [caughtUp])
        await runTheNextLaunchsPasses(on: second)
        let read = try XCTUnwrap(second.bookByID(fixture.book.id))
        XCTAssertFalse(PageReaderVersions.isDueForPages(read))
        assertPlaces(of: read, areThoseOf: fixture)
        assertPlaces(of: try recordedBook(like: fixture.book), areThoseOf: fixture)
    }

    /// A row whose position was saved after the move keeps it through the
    /// recovery: the record's moved position is older, and a place saved
    /// meanwhile wins. The bookmark and the skip, which nothing newer
    /// changed, take the record's.
    @MainActor
    func testARecoveryKeepsARowPositionSavedAfterTheMove() async throws {
        let fixture = try makeBookInAnOlderText(title: "Saved After \(UUID().uuidString)")
        try commitTheBatchAndStop(for: fixture)

        // The listener moved on after the move, in a row library.json kept.
        var row = fixture.book
        var later = ReadingPosition(chapterIndex: 0, characterOffset: 3)
        later.lastUpdated = Date().addingTimeInterval(60)
        row.readingPosition = later
        let model = makeModel(with: [row])
        await runTheNextLaunchsPasses(on: model)

        let recovered = try XCTUnwrap(model.bookByID(fixture.book.id))
        // The launch may give the position the words around it (an anchor),
        // so its place and date are compared, not the whole position.
        XCTAssertEqual(recovered.readingPosition?.chapterIndex, later.chapterIndex, "the recovery replaced a newer position")
        XCTAssertEqual(recovered.readingPosition?.characterOffset, later.characterOffset, "the recovery replaced a newer position")
        XCTAssertEqual(recovered.readingPosition?.lastUpdated, later.lastUpdated, "the recovery dated the position afresh")
        XCTAssertEqual(recovered.bookmarks.first?.chapterIndex, fixture.bookmark.chapter)
        XCTAssertEqual(recovered.bookmarks.first?.characterOffset, fixture.bookmark.offset)
        XCTAssertEqual(recovered.skippedHeadingIDs, [fixture.notes.id])
    }

    /// A row bookmark that differs from the record's in more than where it
    /// is (its label was edited) keeps the row's bookmark, at the row's
    /// place; the position and the skip still take the record's.
    @MainActor
    func testARecoveryKeepsARowBookmarkThatWasEdited() async throws {
        let fixture = try makeBookInAnOlderText(title: "Edited Label \(UUID().uuidString)")
        try commitTheBatchAndStop(for: fixture)

        var row = fixture.book
        let before = try XCTUnwrap(row.bookmarks.first)
        var renamed = before
        renamed.label = "Renamed"
        row.bookmarks = [renamed]
        let model = makeModel(with: [row])
        await runTheNextLaunchsPasses(on: model)

        let recovered = try XCTUnwrap(model.bookByID(fixture.book.id))
        XCTAssertEqual(recovered.bookmarks.count, 1)
        XCTAssertEqual(recovered.bookmarks.first?.label, "Renamed")
        XCTAssertEqual(recovered.bookmarks.first?.chapterIndex, before.chapterIndex)
        XCTAssertEqual(recovered.bookmarks.first?.characterOffset, before.characterOffset)
        XCTAssertEqual(recovered.readingPosition?.chapterIndex, fixture.position.chapter)
        XCTAssertEqual(recovered.readingPosition?.characterOffset, fixture.position.offset)
        XCTAssertEqual(recovered.skippedHeadingIDs, [fixture.notes.id])
    }

    // MARK: A Reader's Own Rebuild

    /// A reader that opens a book whose text is outdated rebuilds it and
    /// takes the moved places: its cursor, bookmarks, and skipped headings
    /// are on the same words in the new text, the library's row and the
    /// record hold them, and no copy of the old text is left.
    @MainActor
    func testAReadersRebuildMovesThePlacesItOpensAt() throws {
        let fixture = try makeBookInAnOlderText(title: "Reader \(UUID().uuidString)")
        let model = makeModel(with: [fixture.book])

        let reader = openReader(on: fixture.book, in: model)
        waitForReaderToLoad(reader)

        // What the reader shows and holds.
        XCTAssertEqual(reader.currentChapterIndex, fixture.position.chapter)
        XCTAssertEqual(reader.currentCharacterOffset, fixture.position.offset)
        XCTAssertEqual(reader.bookmarks.count, 1)
        XCTAssertEqual(reader.bookmarks.first?.chapterIndex, fixture.bookmark.chapter)
        XCTAssertEqual(reader.bookmarks.first?.characterOffset, fixture.bookmark.offset)
        XCTAssertTrue(reader.isHeadingSkipped(fixture.notes))
        XCTAssertEqual(reader.skippedHeadingIDs, [fixture.notes.id])

        // The row and the record: the position may carry the date and
        // anchor of the save the load makes, so only its numbers are compared.
        assertPlaces(of: reader.book, areThoseOf: fixture)
        assertPlaces(of: try XCTUnwrap(model.bookByID(fixture.book.id)), areThoseOf: fixture)
        assertPlaces(of: try recordedBook(like: fixture.book), areThoseOf: fixture)
        XCTAssertFalse(snapshotsHoldACopy(of: fixture.book))
    }

    /// A private copy of a listener's book, with the same ID, whose text is
    /// made again as it opens: its reader, its row and its own record take
    /// the moved places. The listener's package keeps every byte, no copy of
    /// a text comes into their folder, and nothing asks the shared writer,
    /// which would refuse, and stop a debug build (FR131).
    @MainActor
    func testAPrivateCopyIsReadAgainWithoutTouchingTheBookOfItsID() throws {
        let fixture = try makeBookInAnOlderText(title: "Twin \(UUID().uuidString)")
        let theirs = fixture.book.tmbDirectory
        let names = try FileManager.default.subpathsOfDirectory(atPath: theirs.path).sorted()
        let before = names.map { contents(of: theirs.appendingPathComponent($0)) }
        let home = try LibraryHome.temporary()
        let directory = try XCTUnwrap(home.directory), package = try XCTUnwrap(home.package)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.removeItem(at: package)
        try FileManager.default.copyItem(at: theirs, to: package)
        /// The private book, as its own record holds it.
        func recorded() throws -> Book {
            Book(
                record: try BookInfo.load(from: package), filePath: fixture.book.filePath, folderPath: fixture.book.folderPath,
                tmbDirectoryName: fixture.book.tmbDirectoryName, home: home
            )
        }
        let twin = try recorded()
        XCTAssertEqual(twin.id, fixture.book.id)
        let refusal = "Refused private data", refused = logLineCount(refusal)
        let model = LibraryViewModel(home: home)
        model.library.books.append(twin)

        let reader = openReader(on: twin, in: model)
        waitForReaderToLoad(reader)
        assertPlaces(of: reader.book, areThoseOf: fixture)
        assertPlaces(of: try XCTUnwrap(model.bookByID(twin.id)), areThoseOf: fixture)
        reader.close()
        try home.waitForSaves()
        assertPlaces(of: try recorded(), areThoseOf: fixture)
        XCTAssertEqual(try MarkdownCacheService.loadFromCache(for: twin).chapters.map(\.text), fixture.newText.chapters.map(\.text))

        LibraryPersistenceService.flushPendingSave()
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: theirs.path).sorted(), names)
        XCTAssertEqual(names.map { contents(of: theirs.appendingPathComponent($0)) }, before)
        XCTAssertFalse(snapshotsHoldACopy(of: fixture.book))
        XCTAssertEqual(logLineCount(refusal), refused)
    }

    /// Places moved for a cursor that is not at the place they were saved at
    /// change nothing: the cursor, the reader's copy, and the library's row
    /// stay as they are, and the row is not saved again.
    @MainActor
    func testMovedPlacesForAPlaceTheReaderLeftAreNotTaken() throws {
        let fixture = try makeBookInAnOlderText(title: "Left \(UUID().uuidString)")
        let model = makeModel(with: [fixture.book])
        let reader = openReader(on: fixture.book, in: model)
        waitForReaderToLoad(reader)
        let oldPosition = try XCTUnwrap(fixture.book.readingPosition)
        let rowPosition = try XCTUnwrap(model.bookByID(fixture.book.id)?.readingPosition)
        let readerPosition = try XCTUnwrap(reader.book.readingPosition)
        let cursor = TextPlace(chapter: reader.currentChapterIndex, offset: reader.currentCharacterOffset)
        XCTAssertNotEqual(
            TextPlace(chapter: oldPosition.chapterIndex, offset: oldPosition.characterOffset),
            cursor,
            "the fixture's old position should differ from where the reader is"
        )

        // The places as saved at the old position, moved to the book's start.
        var moved = fixture.book.relocatablePlaces
        moved.position = ReadingPosition(chapterIndex: 0, characterOffset: 1)
        reader.takeMovedPlaces(MovedPlaces(
            bookID: fixture.book.id,
            original: fixture.book.relocatablePlaces,
            moved: moved,
            snapshot: nil
        ))

        XCTAssertEqual(reader.currentChapterIndex, cursor.chapter)
        XCTAssertEqual(reader.currentCharacterOffset, cursor.offset)
        XCTAssertEqual(reader.book.readingPosition, readerPosition)
        XCTAssertEqual(model.bookByID(fixture.book.id)?.readingPosition, rowPosition)
    }
}
