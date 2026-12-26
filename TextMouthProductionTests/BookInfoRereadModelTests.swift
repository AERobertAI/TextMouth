import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// Book Information's re-read rows as both apps show them (FR33, FR89),
/// through the one model the Mac's sheet and the iPhone's share
/// (`BookInfoRereadModel`): which books have which rows, and in what order;
/// each choice asked about first, Cancel leaving the book as it was, and
/// Read Again reading it again with its reading position and bookmark kept
/// at their words; the iPhone's lists of choices (`PhoneBookRereadChoices`);
/// a Mac's own braille table on a device that has none; a choice another
/// device made; and the hold that keeps the iPhone app running while a book
/// is read again.
///
/// Shared with the iPhone's unit bundle, so GitHub shows that the iPhone
/// reads a book again as the Mac does. Every book is a package in a library
/// folder of this test's own in the hosted test root, removed when the test
/// ends, with the library index put back; nothing is played or fetched.
@MainActor
final class BookInfoRereadModelTests: XCTestCase {

    // MARK: - Fixtures

    /// The library index as it was before the test, put back afterwards.
    private var sandbox: LibraryIndexSandbox?
    /// The library folder this test's packages are in.
    private var folderPath = ""
    /// The wait after a confirmation as it was before the test: the tests
    /// wait for nothing.
    private var settleBefore: Duration = .zero

    /// Uncontracted UEB, and contracted UEB, the table a book that stores
    /// none is read with.
    private static let grade1 = "en-ueb-g1.ctb"
    private static let grade2 = "en-ueb-g2.ctb"
    /// A Mac's table that no device has under any name.
    private static let macOnlyTable = "mac:no-such-table-for-this-test.ctb"
    /// The same table's file name, as the iPhone's row names it.
    private static let macOnlyFile = "no-such-table-for-this-test.ctb"
    /// The grade 2 BRF sample, three sentences in contracted UEB.
    private static let grade2Sample = "brf/grade2-short.brf"
    /// The grade 1 BRF sample, a North American Braille ASCII file.
    private static let grade1Sample = "brf/pride-and-prejudice-ch1-grade1.brf"

    /// Russian prose with an English sentence between its paragraphs, which
    /// every reading of its bytes in a Cyrillic encoding shares, so a place
    /// in it has words to move with.
    private static let russianWithEnglish = """
        Утренний паром отходит от северной пристани ровно в семь, и опоздавшие пассажиры долго машут ему с берега.

        The ferry timetable is posted beside the harbour office door every spring.

        На борту продают горячий чай, булки с маком и вчерашние газеты, а капитан не любит ни спешки, ни громких разговоров.

        """

    override func setUp() async throws {
        try await super.setUp()
        sandbox = try LibraryIndexSandbox.capture()
        folderPath = "Book Info Reread \(UUID().uuidString.prefix(8))"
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

    /// A library model listing `books`, without the app's services, whose
    /// re-reads are its own and never the app's.
    private func makeLibrary(with books: [Book]) -> LibraryViewModel {
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: books)
        library.textRereads = TextRereads()
        return library
    }

    /// A book of `format` that is only a row, with no file, for the tests of
    /// which rows a book has: added from the file `source`, recording
    /// `encoding`, and a feed's item when `isFeedItem`.
    private func row(
        _ format: BookFormat, file: String, source: String? = nil, encoding: String? = nil, isFeedItem: Bool = false
    ) -> Book {
        var book = Book(
            title: "Ledger", format: format, filePath: "/nowhere/\(file)", md5Hash: "book-info-reread-row",
            sourceFilePath: source, textEncoding: encoding
        )
        if isFeedItem {
            book.feedLink = FeedBookLink(feedID: UUID(), itemID: "guid:ledger")
        }
        return book
    }

    /// A plain-text book titled "Ferry" and a suffix of its own, in a
    /// package of its own in this test's folder, whose file holds
    /// `russianWithEnglish` in Windows-1251, recorded as guessed, with its
    /// text cache committed, as a book imported from the listener's own file
    /// is.
    private func makeRussianTextBook() throws -> Book {
        let title = "Ferry \(UUID().uuidString.prefix(8))"
        let packageName = "\(title)-\(UUID().uuidString).tmb"
        let package = TextMouthPaths.tmbPath(folderPath: folderPath, tmbName: packageName)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let source = package.appendingPathComponent("\(title).txt")
        let cyrillic = try XCTUnwrap(TextFileDecoder.encoding(forLabel: "windows-1251"))
        try XCTUnwrap(Self.russianWithEnglish.data(using: cyrillic, allowLossyConversion: false)).write(to: source)
        var book = Book(
            title: title, format: .txt, filePath: source.path, md5Hash: UUID().uuidString, folderPath: folderPath,
            tmbDirectoryName: packageName, sourceFilePath: "/Users/reader/Documents/\(title).txt", cacheFormatVersion: "3.0.3"
        )
        book.textEncodingRecord = TextEncodingRecord(identifier: "windows-1251", source: nil)
        return try cache(book)
    }

    /// Commit the text, index and fingerprints before testing a re-read.
    private func cache(_ original: Book) throws -> Book {
        var book = original
        let index = try XCTUnwrap(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book))
        return try XCTUnwrap(LibraryPersistenceService.saveContentAnalysis(
            for: book, index: index, cacheFormatVersion: book.cacheFormatVersion
        ))
    }

    /// A cached page with a source record, requiring no network access.
    private func webBook() throws -> Book {
        let packageName = "Reports-\(UUID().uuidString).tmb"
        let package = TextMouthPaths.tmbPath(folderPath: folderPath, tmbName: packageName)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let file = package.appendingPathComponent("Reports.html")
        try "<html><body><p>Committee reports and minutes.</p></body></html>".write(to: file, atomically: true, encoding: .utf8)
        let address = try XCTUnwrap(URL(string: "https://example.invalid/reports"))
        return try cache(Book(
            title: "Reports", format: .html, filePath: file.path, md5Hash: UUID().uuidString, folderPath: folderPath,
            tmbDirectoryName: packageName, cacheFormatVersion: "3.0.3", webSource: WebSource(address: address)
        ))
    }

    #if os(iOS)
    /// Simulate a second device changing both values with the lists up.
    /// Choosing the old value explicitly must still apply (or ask first).
    func testWebChoicesFollowTheLibraryWhileOpen() async throws {
        let book = try webBook()
        let library = makeLibrary(with: [book])
        let reading = HTMLReadingChoiceModel(book: book, library: library)
        let reload = WebReloadModel(book: book, library: library)
        library.updateBook(id: book.id) { changed in
            changed.htmlReading = .article
            changed.webSource?.reloadHours = 6
            changed.webSource?.failedReloads = 2
        }
        XCTAssertEqual(reading.selection, .article)
        XCTAssertEqual(reload.source?.reloadHours, 6)
        // Leaving the new value alone must keep its failure count.
        // Returning to the opening value is an edit.
        let otherList = WebReloadModel(book: book, library: library)
        otherList.setReloadChoice(.every6Hours)
        XCTAssertEqual(library.bookByID(book.id)?.webSource?.failedReloads, 2)
        reload.setReloadChoice(.onlyWhenAsked)
        let source = try XCTUnwrap(library.bookByID(book.id)?.webSource)
        XCTAssertNil(source.reloadHours)
        XCTAssertNil(source.failedReloads)
        await reading.choose(.wholePage)
        XCTAssertEqual(reading.pending?.option, .wholePage)
        reading.cancel()
        XCTAssertEqual(library.bookByID(book.id)?.standingHTMLReading, .article)
    }
    #endif

    /// Only confirmation changes Reading. Scheduling never fetches.
    func testWebChoicesKeepReadingAndReloadIndependent() async throws {
        let book = try webBook()
        let library = makeLibrary(with: [book])
        let reading = HTMLReadingChoiceModel(book: book, library: library)
        XCTAssertEqual(reading.items.map(reading.name(of:)), ["Article only", "Whole page"])
        XCTAssertEqual(reading.selection, .wholePage)
        await reading.choose(.article)
        XCTAssertEqual(reading.pending?.option, .article)
        reading.cancel()
        XCTAssertEqual(library.bookByID(book.id)?.standingHTMLReading, .wholePage)
        await reading.choose(.article)
        let choice = try XCTUnwrap(reading.pending?.option)
        _ = await heard { await reading.confirm(choice) }
        XCTAssertEqual(reading.selection, .article)
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.htmlReading, .article)

        let reload = WebReloadModel(book: book, library: library)
        XCTAssertEqual(WebReloadChoice.allCases.map(\.hours), [nil, 1, 6, 12, 24, 168])
        for interval in WebReloadChoice.allCases.reversed() {
            reload.setReloadChoice(interval)
            let saved = try XCTUnwrap(library.bookByID(book.id))
            XCTAssertEqual(try XCTUnwrap(saved.webSource).reloadHours, interval.hours)
            XCTAssertEqual(saved.htmlReading, .article)
        }
    }

    /// The braille file at `url` imported into this test's folder with
    /// `table` and `fileCode` as the Braille settings, bound for the import
    /// and never the user's, and with no guess of its code; titled with a
    /// suffix of its own, in its row and its record. Its package is removed
    /// when the test ends.
    private func importedBraille(_ url: URL, table: String, fileCode: BrailleFileCode = .northAmerican) throws -> Book {
        let folder = folderPath
        var book = try BraillePreferences.$tableForImports.withValue(table) {
            try BraillePreferences.$fileCodeForImports.withValue(fileCode.id) {
                try BraillePreferences.$guessesTableForImports.withValue(false) {
                    try FileImportService.importFileWithReport(from: url, toFolder: folder).book
                }
            }
        }
        let package = book.tmbDirectory
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        book.title = "Ledger \(UUID().uuidString.prefix(8))"
        try book.saveBookInfoThrowing()
        return book
    }

    /// A braille book that is only a row and a record, with `table` stored,
    /// in a package of its own in this test's folder, its file a line of
    /// North American Braille ASCII that nothing here reads.
    private func makeBrailleRow(table: String?, origin: BrailleTableOrigin? = nil) throws -> Book {
        let packageName = "Ledger-\(UUID().uuidString).tmb"
        let package = TextMouthPaths.tmbPath(folderPath: folderPath, tmbName: packageName)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let file = package.appendingPathComponent("Ledger.brf")
        try Data("THE CAT SAT ON THE MAT\n".utf8).write(to: file)
        var book = Book(
            title: "Ledger", format: .braille, filePath: file.path, md5Hash: UUID().uuidString, folderPath: folderPath,
            tmbDirectoryName: packageName, brailleTable: table
        )
        book.brailleTableOrigin = origin
        try book.makeBookInfo().save(to: book.tmbDirectory)
        return book
    }

    /// Where `word` first stands in what the reader shows of `book`: its
    /// chapter, and its offset there as the reader counts it (UTF-16).
    private func place(of word: String, in book: Book) throws -> (chapterIndex: Int, offset: Int) {
        let content = try openedContent(of: book)
        for (index, chapter) in content.chapters.enumerated() {
            let found = (chapter.text as NSString).range(of: word)
            if found.location != NSNotFound {
                return (index, found.location)
            }
        }
        XCTFail("the book's text has no “\(word)”: \(content.allText.prefix(200))")
        throw MissingWord(word: word)
    }

    /// Why a place could not be found: the book's text lacks the word.
    private struct MissingWord: Error {
        let word: String
    }

    /// `book` with its reading position at `position` and a bookmark
    /// labelled `label` at `bookmark`, in its row and its record.
    private func placing(
        _ book: Book, positionAt position: (chapterIndex: Int, offset: Int),
        bookmarkAt bookmark: (chapterIndex: Int, offset: Int), label: String
    ) throws -> Book {
        var placed = book
        placed.readingPosition = ReadingPosition(chapterIndex: position.chapterIndex, characterOffset: position.offset)
        placed.bookmarks = [Bookmark(number: 1, chapterIndex: bookmark.chapterIndex, characterOffset: bookmark.offset, label: label)]
        try placed.saveBookInfoThrowing()
        return placed
    }

    /// Fails unless the row of `book` in `library` has its reading position
    /// at `positionWord` and its one bookmark, still labelled `label`, at
    /// `bookmarkWord`, where each stands in the book's text now, or at
    /// `guessed` for a bookmark whose words the new reading shares too
    /// little to find.
    private func assertPlaces(
        of book: Book, in library: LibraryViewModel, positionAt positionWord: String, bookmarkAt bookmarkWord: String,
        label: String, bookmarkGuessedAt guessed: (chapterIndex: Int, offset: Int)? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let row = try XCTUnwrap(library.bookByID(book.id), file: file, line: line)
        let position = try XCTUnwrap(row.readingPosition, file: file, line: line)
        let positionNow = try place(of: positionWord, in: row)
        XCTAssertEqual(position.chapterIndex, positionNow.chapterIndex, file: file, line: line)
        XCTAssertEqual(position.characterOffset, positionNow.offset, "the reading position left “\(positionWord)”", file: file, line: line)
        let bookmark = try XCTUnwrap(row.bookmarks.first, file: file, line: line)
        // A bookmark the relocator could only guess is expected where it
        // guesses, not at its word.
        let bookmarkNow = try guessed ?? place(of: bookmarkWord, in: row)
        XCTAssertEqual(row.bookmarks.count, 1, file: file, line: line)
        XCTAssertEqual(bookmark.label, label, file: file, line: line)
        XCTAssertEqual(bookmark.chapterIndex, bookmarkNow.chapterIndex, file: file, line: line)
        XCTAssertEqual(bookmark.characterOffset, bookmarkNow.offset, "the bookmark left “\(bookmarkWord)”", file: file, line: line)
        // The record holds the places as the row does.
        let record = try BookInfo.load(from: book.tmbDirectory)
        XCTAssertEqual(record.state.readingPosition?.characterOffset, position.characterOffset, file: file, line: line)
        XCTAssertEqual(record.bookmarks.first?.characterOffset, bookmark.characterOffset, file: file, line: line)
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

    /// The bytes of the content.md in `book`'s package.
    private func contentMD(of book: Book) throws -> Data {
        try Data(contentsOf: MarkdownCacheService.cacheURL(for: book))
    }

    /// The bytes of the record in `book`'s package.
    private func recordBytes(of book: Book) throws -> Data {
        try Data(contentsOf: TextMouthPaths.bookInfoPath(in: book.tmbDirectory))
    }

    // MARK: - Document Switches on Both Devices

    /// A document as it can arrive by sync, with its original file but
    /// no reading yet on this device.
    private func documentSource() throws -> Book {
        let name = "Minutes-\(UUID().uuidString).tmb"
        let package = TextMouthPaths.tmbPath(folderPath: folderPath, tmbName: name)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let file = package.appendingPathComponent("Minutes.rtf")
        let report = #"""
        {\rtf1\ansi\sectd{\header\pard\plain February minutes\par}
        \pard\plain The timetable on the station wall lists all the local trains.\par
        \pard\plain The ticket office opens at six{\cs15{\*\atnid OB}{\*\atnauthor Oda Brandt}\chatn
        {\*\annotation\pard\plain Ask about Saturdays.}}.\par}
        """#
        try Data(report.utf8).write(to: file)
        return Book(
            title: "Minutes", format: .rtf, filePath: file.path, md5Hash: UUID().uuidString, folderPath: folderPath,
            tmbDirectoryName: name, cacheFormatVersion: nil
        )
    }

    /// A document with a saved place, a bookmark with a note, a header
    /// before both places and a comment that follows them when read.
    private func markedDocument() throws -> Book {
        var source = try documentSource()
        source.cacheFormatVersion = MarkdownCacheService.currentCacheVersion
        let book = try cache(source)
        return try placing(
            book, positionAt: place(of: "timetable", in: book), bookmarkAt: place(of: "ticket", in: book),
            label: "Check the opening time before buying a return."
        )
    }

    /// An older device supplied offsets without the words at them. A
    /// synced header can't be put in front of them until we have read the
    /// text those offsets were saved in. The pending update then works.
    func testSyncedMarginsWaitForAnUnopenedBooksUnanchoredPlaces() async throws {
        let original = try markedDocument()
        var arrived = try documentSource()
        arrived.readingPosition = original.readingPosition
        arrived.bookmarks = original.bookmarks
        try arrived.saveBookInfoThrowing()
        XCTAssertTrue(arrived.recordsNoReadingHere)
        XCTAssertEqual(arrived.placesWithoutAnchors, 2)
        let library = makeLibrary(with: [arrived])
        let record = try recordBytes(of: arrived)
        let update = SyncSharedValueUpdate(bookID: arrived.id, name: "marginReading", value: .string("both"))
        let pending = await library.syncApplySharedValue(update)
        XCTAssertEqual(pending, .waits)
        XCTAssertEqual(library.bookByID(arrived.id), arrived)
        XCTAssertEqual(try recordBytes(of: arrived), record)
        XCTAssertFalse(FileManager.default.fileExists(atPath: MarkdownCacheService.cacheURL(for: arrived).path))

        arrived.cacheFormatVersion = MarkdownCacheService.currentCacheVersion
        let first = try cache(arrived)
        let opened = makeLibrary(with: [first])
        let taken = await opened.syncApplySharedValue(update)
        XCTAssertEqual(taken, .landed)
        try assertRecoveredDocument(first, in: opened)
    }

    /// Another device turned both switches off before its first sync.
    /// A document that never had them on takes the explicit value with
    /// no extraction.
    func testSyncRecordsTheExistingReadingWithoutReadingTheFileAgain() async throws {
        let book = try markedDocument()
        XCTAssertNil(book.marginReading)
        let library = makeLibrary(with: [book])
        let before = MarkdownCacheService.extractionObserver
        let cache = try contentMD(of: book)
        let index = try indexBytes(of: book)
        MarkdownCacheService.extractionObserver = { reading in
            if reading.id == book.id { XCTFail("the book was already read as the other device asked") }
        }
        defer { MarkdownCacheService.extractionObserver = before }

        let result = await library.syncApplySharedValue(
            SyncSharedValueUpdate(bookID: book.id, name: "marginReading", value: .string("neither"))
        )
        XCTAssertEqual(result, .landed)
        LibraryPersistenceService.writePendingBookInfoNow(bookID: book.id)
        XCTAssertEqual(library.bookByID(book.id)?.marginReading, .neither)
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.marginReading, .neither)
        XCTAssertEqual(try contentMD(of: book), cache)
        XCTAssertEqual(try indexBytes(of: book), index)
        XCTAssertEqual(library.bookByID(book.id)?.readingPosition, book.readingPosition)
        XCTAssertEqual(library.bookByID(book.id)?.bookmarks, book.bookmarks)
    }

    /// A missing choice in the row is different from a missing one in
    /// both records. Here the text still includes the header and comment.
    func testSyncChecksTheRecordBeforeSkippingADocumentReread() async throws {
        let original = try markedDocument()
        let first = makeLibrary(with: [original])
        let on = await first.syncApplySharedValue(
            SyncSharedValueUpdate(bookID: original.id, name: "marginReading", value: .string("both"))
        )
        XCTAssertEqual(on, .landed)
        var lost = try XCTUnwrap(first.bookByID(original.id))
        XCTAssertEqual(lost.marginReading, .both)
        lost.marginReading = nil
        let library = makeLibrary(with: [lost])
        let off = await library.syncApplySharedValue(
            SyncSharedValueUpdate(bookID: original.id, name: "marginReading", value: .string("neither"))
        )
        XCTAssertEqual(off, .landed)
        let row = try XCTUnwrap(library.bookByID(original.id))
        XCTAssertEqual(row.marginReading, .neither)
        let text = try openedContent(of: row).allText
        XCTAssertTrue(text.hasPrefix("The timetable"))
        XCTAssertFalse(text.contains("Ask about Saturdays"))
        try assertPlaces(
            of: row, in: library, positionAt: "timetable", bookmarkAt: "ticket", label: XCTUnwrap(original.bookmarks.first?.label)
        )
    }

    /// After a switch starts extracting a new text, the editor saves one
    /// more line. Neither a local switch nor sync may put that save aside.
    func testASaveDuringADocumentRereadStaysAtTheSavedPlaces() async throws {
        let book = try markedDocument()
        let library = makeLibrary(with: [book])
        let record = try recordBytes(of: book)
        let index = try indexBytes(of: book)
        let edited = try contentMD(of: book) + Data("\nThe fare has changed.\n".utf8)
        let before = MarkdownCacheService.extractionObserver
        MarkdownCacheService.extractionObserver = { reading in
            guard reading.id == book.id else { return }
            try? edited.write(to: MarkdownCacheService.cacheURL(for: reading), options: .atomic)
        }
        defer { MarkdownCacheService.extractionObserver = before }

        let store = makeSandboxedPreferences("document-save")
        DocumentPreferences.readsHeadersAndFooters.write(true, to: store)
        let said = await heard {
            library.followDocumentSwitches(in: store)
            await library.documentSwitchesPass?.value
        }
        XCTAssertEqual(try contentMD(of: book), edited, "the save must stay in content.md itself")
        XCTAssertEqual(said, [try XCTUnwrap(DocumentWording.outcome(changed: 0, kept: 1, waiting: 0))])
        XCTAssertTrue(DocumentPreferences.progress.read(from: store).waiting.isEmpty)
        MarkdownCacheService.extractionObserver = before
        let synced = await library.syncApplySharedValue(
            SyncSharedValueUpdate(bookID: book.id, name: "marginReading", value: .string("both"))
        )
        XCTAssertEqual(synced, .left)
        XCTAssertEqual(library.bookByID(book.id), book)
        XCTAssertEqual(try recordBytes(of: book), record)
        XCTAssertEqual(try indexBytes(of: book), index)
        XCTAssertEqual(try contentMD(of: book), edited)
        XCTAssertTrue(LibraryIndexQuarantine.existingCopies(
            of: MarkdownCacheService.cacheURL(for: book), marker: TextMouthPaths.keptTextCopyMarker
        ).isEmpty)
    }

    /// An edit taken by Edit Text can reach the record before the row.
    /// A launch with a pending switch and a later sync both keep that edit,
    /// including its note and both places, even with the row's marker lost.
    func testADocumentEditRecordedOnlyInThePackageSurvivesLaunchAndSync() async throws {
        let book = try markedDocument()
        let baseline = try BookTextEditSessions.baseline(of: book, access: .live).get()
        let edited = try contentMD(of: book) + Data("\nSaturday tickets are half price.\n".utf8)
        try edited.write(to: MarkdownCacheService.cacheURL(for: book), options: .atomic)
        let texts = ReadingTextCache(folder: book.tmbDirectory.appendingPathComponent("Test texts", isDirectory: true))
        let checked = BookTextEditSessions.check(book, against: baseline, access: .live, readingTexts: texts)
        guard case .adopted(let edit) = checked.found else { return XCTFail("Edit Text did not take the save") }
        var lagging = edit.committed
        lagging.editedText = nil
        let library = makeLibrary(with: [lagging])
        let record = try recordBytes(of: book)
        let store = makeSandboxedPreferences("document-edited")
        DocumentPreferences.readsComments.write(true, to: store)
        library.followDocumentSwitches(in: store, atLaunch: true)
        await library.documentSwitchesPass?.value
        let synced = await library.syncApplySharedValue(
            SyncSharedValueUpdate(bookID: book.id, name: "marginReading", value: .string("both"))
        )
        XCTAssertEqual(synced, .left)
        XCTAssertEqual(try contentMD(of: book), edited)
        XCTAssertEqual(try recordBytes(of: book), record)
        XCTAssertEqual(library.bookByID(book.id)?.bookmarks.first?.id, book.bookmarks.first?.id)
        try assertPlaces(
            of: book, in: library, positionAt: "timetable", bookmarkAt: "ticket", label: XCTUnwrap(book.bookmarks.first?.label)
        )
    }

    /// Both readings insert the header before the saved places. A check
    /// that only kept the old numbers must fail even if the label survived.
    private func assertRecoveredDocument(
        _ book: Book, in library: LibraryViewModel, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let row = try XCTUnwrap(library.bookByID(book.id), file: file, line: line)
        let record = try BookInfo.load(from: book.tmbDirectory)
        let mark = try XCTUnwrap(book.bookmarks.first)
        XCTAssertEqual(row.marginReading, .both, file: file, line: line)
        XCTAssertEqual(record.metadata.marginReading, .both, file: file, line: line)
        XCTAssertEqual(row.bookmarks.first?.id, mark.id, file: file, line: line)
        XCTAssertEqual(record.bookmarks.first?.id, mark.id, file: file, line: line)
        XCTAssertEqual(record.bookmarks.first?.label, mark.label, file: file, line: line)
        XCTAssertNotEqual(row.readingPosition?.characterOffset, book.readingPosition?.characterOffset, file: file, line: line)
        XCTAssertNotEqual(row.bookmarks.first?.characterOffset, mark.characterOffset, file: file, line: line)
        let text = try openedContent(of: row).allText
        XCTAssertTrue(text.hasPrefix("Header: February minutes"), file: file, line: line)
        XCTAssertTrue(text.hasSuffix("Comment by Oda Brandt: Ask about Saturdays."), file: file, line: line)
        try assertPlaces(of: row, in: library, positionAt: "timetable", bookmarkAt: "ticket", label: mark.label, file: file, line: line)
        try assertTheRecordDescribesTheText(of: row, file: file, line: line)
        XCTAssertEqual(journalCount(of: row), 0, file: file, line: line)
    }

    /// The row once had a reading but lost its analysis. Its package
    /// still holds the text and the unanchored places point into it. A
    /// local switch and sync must move both, not stamp a first reading.
    func testTheRecordCanShowThatAnApparentlyNewBookHasPlacesToMove() async throws {
        let first = try markedDocument()
        let second = try markedDocument()
        let rows = [first, second].map { book in
            var row = book
            row.textCacheFingerprint = nil
            row.cacheFormatVersion = nil
            return row
        }
        XCTAssertTrue(rows.allSatisfy(\.recordsNoReadingHere))
        let library = makeLibrary(with: rows)
        let result = await library.syncApplySharedValue(
            SyncSharedValueUpdate(bookID: first.id, name: "marginReading", value: .string("both"))
        )
        XCTAssertEqual(result, .landed)
        try assertRecoveredDocument(first, in: library)
        let store = makeSandboxedPreferences("document-incomplete-row")
        DocumentPreferences.readsHeadersAndFooters.write(true, to: store)
        DocumentPreferences.readsComments.write(true, to: store)
        library.followDocumentSwitches(in: store, atLaunch: true)
        await library.documentSwitchesPass?.value
        XCTAssertTrue(DocumentPreferences.progress.read(from: store).waiting.isEmpty)
        try assertRecoveredDocument(second, in: library)
    }

    /// A quit before the record changes restores the old words and places.
    /// The unfinished local pass then reads the document once at launch.
    func testDocumentSwitchResumesAfterAStopBeforeTheRecord() async throws {
        let book = try markedDocument()
        let oldText = try contentMD(of: book)
        let record = try recordBytes(of: book)
        let store = makeSandboxedPreferences("document-restart")
        DocumentPreferences.readsHeadersAndFooters.write(true, to: store)
        DocumentPreferences.readsComments.write(true, to: store)
        let library = makeLibrary(with: [book])
        stopRereads(of: book, at: .textWritten)
        _ = await heard {
            library.followDocumentSwitches(in: store)
            await library.documentSwitchesPass?.value
        }
        XCTAssertNotEqual(try contentMD(of: book), oldText)
        XCTAssertEqual(try recordBytes(of: book), record)
        XCTAssertEqual(DocumentPreferences.progress.read(from: store).waiting, [book.id])

        relaunchAfterAStop()
        let relaunched = makeLibrary(with: [book])
        XCTAssertEqual(relaunched.settleStoppedRereads(), [.putBack])
        XCTAssertEqual(try contentMD(of: book), oldText)
        XCTAssertEqual(try recordBytes(of: book), record)
        relaunched.followDocumentSwitches(in: store, atLaunch: true)
        await relaunched.documentSwitchesPass?.value
        XCTAssertEqual(DocumentPreferences.progress.read(from: store), ReadingProgress(reading: .both))
        try assertRecoveredDocument(book, in: relaunched)
    }

    /// Without the text it used to keep, a book cannot move an old
    /// bookmark by its words. A switch and a synced choice both wait.
    /// Once the text returns the pending pass can move both places.
    func testADocumentSwitchWaitsForTheTextThatHoldsThePlaces() async throws {
        let book = try markedDocument()
        let library = makeLibrary(with: [book])
        let url = MarkdownCacheService.cacheURL(for: book)
        let original = try contentMD(of: book)
        let record = try recordBytes(of: book)
        let index = try indexBytes(of: book)
        try FileManager.default.removeItem(at: url)
        let store = makeSandboxedPreferences("document-missing")
        DocumentPreferences.readsHeadersAndFooters.write(true, to: store)
        DocumentPreferences.readsComments.write(true, to: store)
        let messages = await heard {
            library.followDocumentSwitches(in: store)
            await library.documentSwitchesPass?.value
        }
        XCTAssertEqual(messages, [try XCTUnwrap(DocumentWording.outcome(changed: 0, kept: 0, waiting: 1))])
        XCTAssertEqual(DocumentPreferences.progress.read(from: store).waiting, [book.id])
        let remote = await library.syncApplySharedValue(
            SyncSharedValueUpdate(bookID: book.id, name: "marginReading", value: .string("both"))
        )
        XCTAssertEqual(remote, .failed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(library.bookByID(book.id), book)
        XCTAssertEqual(try recordBytes(of: book), record)
        XCTAssertEqual(try indexBytes(of: book), index)
        XCTAssertEqual(journalCount(of: book), 0)

        try original.write(to: url, options: .atomic)
        library.followDocumentSwitches(in: store, atLaunch: true)
        await library.documentSwitchesPass?.value
        try assertRecoveredDocument(book, in: library)
    }

    /// A stop after a synced reading committed leaves an older library row.
    /// Run the launch batch's own recovery with that row, then the local
    /// switches, which have never been turned. The new reading must stand.
    func testSyncedDocumentRecoversItsPlacesAfterAStopAfterTheRecord() async throws {
        let book = try markedDocument()
        let library = makeLibrary(with: [book])
        stopRereads(of: book, at: .committed)
        let result = await library.syncApplySharedValue(
            SyncSharedValueUpdate(bookID: book.id, name: "marginReading", value: .string("both"))
        )
        XCTAssertNotEqual(result, .landed)
        XCTAssertNil(library.bookByID(book.id)?.marginReading)
        let record = try recordBytes(of: book)
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.marginReading, .both)
        relaunchAfterAStop()
        let relaunched = makeLibrary(with: [book])
        XCTAssertEqual(relaunched.settleStoppedRereads(), [.whole])
        let selected = try XCTUnwrap(LibraryViewModel.booksNeedingCacheUpdate([book], access: .live).first)
        let recovered = LibraryViewModel.updateTextCache(
            of: selected, force: false, reading: .all, access: .live, skips: CloudSkips(.textCacheUpdate),
            held: BookTally(), unread: BookTally(), isOpenInReader: { _ in false }
        )
        relaunched.applyTextCacheUpdate(recovered, atOnce: true)
        relaunched.followDocumentSwitches(in: makeSandboxedPreferences("document-synced"), atLaunch: true)
        await relaunched.documentSwitchesPass?.value
        XCTAssertEqual(try recordBytes(of: book), record, "a committed document was read again")
        try assertRecoveredDocument(book, in: relaunched)
    }

    // MARK: - Which Books Have Which Rows

    /// A text book from the listener's own file, or one that records an
    /// encoding, has Text Encoding alone; a BRF or BRL has Braille Code and
    /// then Braille File Characters; a PEF has Braille Code alone; a braille
    /// feed item keeps the plain Braille Code row; and every other book has
    /// none, as on the Mac.
    func testEachBookHasTheMacsRowsInTheMacsOrder() {
        typealias Row = BookInfoRereadModel.Row
        let source = "/Users/reader/Documents/Ledger"
        XCTAssertEqual(BookInfoRereadModel.rows(for: row(.txt, file: "Ledger.txt", source: source)), [Row.textEncoding])
        XCTAssertEqual(BookInfoRereadModel.rows(for: row(.markdown, file: "Ledger.md", source: source)), [Row.textEncoding])
        XCTAssertEqual(BookInfoRereadModel.rows(for: row(.html, file: "Ledger.html", source: source)), [Row.textEncoding])
        // A book that came by sync has no source file here, and has the row when it records an encoding.
        XCTAssertEqual(BookInfoRereadModel.rows(for: row(.txt, file: "Ledger.txt", encoding: "koi8-r")), [Row.textEncoding])
        XCTAssertEqual(BookInfoRereadModel.rows(for: row(.txt, file: "Ledger.txt")), [], "text typed in has no file it came from")
        XCTAssertEqual(
            BookInfoRereadModel.rows(for: row(.html, file: "Ledger.html", source: source, isFeedItem: true)), [],
            "a feed's article is TextMouth's own UTF-8")

        XCTAssertEqual(BookInfoRereadModel.rows(for: row(.braille, file: "Ledger.brf")), [Row.brailleCode, .brailleFileCharacters])
        XCTAssertEqual(BookInfoRereadModel.rows(for: row(.braille, file: "Ledger.brl")), [Row.brailleCode, .brailleFileCharacters])
        XCTAssertEqual(BookInfoRereadModel.rows(for: row(.braille, file: "Ledger.pef")), [Row.brailleCode])
        XCTAssertEqual(
            BookInfoRereadModel.rows(for: row(.braille, file: "Ledger.brf", isFeedItem: true)), [Row.plainBrailleCode],
            "a feed's item keeps the plain row")

        XCTAssertEqual(BookInfoRereadModel.rows(for: row(.epub, file: "Ledger.epub", source: source)), [])
        XCTAssertEqual(BookInfoRereadModel.rows(for: row(.epub, file: "Ledger.epub", encoding: "koi8-r")), [])
    }

    /// The model's own rows are its book's, and `load()` reads only for the
    /// rows shown: a text book's braille models stay as they were made.
    func testLoadReadsOnlyForTheRowsShown() async throws {
        let book = try makeRussianTextBook()
        let reread = BookInfoRereadModel(book: book, library: makeLibrary(with: [book]))
        XCTAssertEqual(reread.rows, [.textEncoding])

        await reread.load()

        XCTAssertEqual(reread.encoding.valueDescription, "Windows-1251 (Cyrillic), guessed")
        XCTAssertFalse(reread.brailleCode.isLoaded, "a text book lists no braille tables")
        XCTAssertFalse(reread.isReadingAgain)
        XCTAssertNil(reread.failureMessage)
    }

    // MARK: - Text Encoding

    /// Another encoding is asked about first, in the Mac's words; Cancel
    /// leaves the book's text, its record, and the row as they were.
    func testAnEncodingIsAskedAboutAndCancelLeavesTheBookAsItWas() async throws {
        let book = try makeRussianTextBook()
        let reread = BookInfoRereadModel(book: book, library: makeLibrary(with: [book]))
        await reread.load()
        let textBefore = try contentMD(of: book)
        let recordBefore = try recordBytes(of: book)
        let shownBefore = reread.encoding.selection

        await reread.encoding.choose(.option(.encoding("koi8-r")))

        let asked = try XCTUnwrap(reread.encoding.pending)
        XCTAssertEqual(asked.option, .encoding("koi8-r"))
        XCTAssertEqual(reread.encoding.confirmTitle(for: asked.option), "Read “\(book.title)” again as KOI8-R (Russian)?")
        XCTAssertTrue(reread.encoding.confirmMessage(for: asked).hasPrefix("Its text is replaced by the new reading."))
        XCTAssertFalse(reread.isReadingAgain, "nothing is read until Read Again")

        reread.encoding.cancel()

        XCTAssertNil(reread.encoding.pending)
        XCTAssertEqual(reread.encoding.selection, shownBefore)
        XCTAssertNil(reread.failureMessage)
        XCTAssertEqual(try contentMD(of: book), textBefore)
        XCTAssertEqual(try recordBytes(of: book), recordBefore)
    }

    /// Read Again reads the book again in the encoding chosen: VoiceOver
    /// hears it once, the row shows the choice, and the reading position and
    /// the bookmark stand at their words in the new text.
    func testAChosenEncodingReadsTheBookAgainAndKeepsItsPlaces() async throws {
        let made = try makeRussianTextBook()
        let book = try placing(
            made, positionAt: place(of: "timetable", in: made), bookmarkAt: place(of: "harbour", in: made), label: "Harbour"
        )
        let library = makeLibrary(with: [book])
        let reread = BookInfoRereadModel(book: book, library: library)
        await reread.load()
        let textBefore = try contentMD(of: book)

        await reread.encoding.choose(.option(.encoding("koi8-r")))
        XCTAssertNotNil(reread.encoding.pending)
        let said = await heard { await reread.encoding.confirm(.encoding("koi8-r")) }

        XCTAssertEqual(said, ["“\(book.title)” is now read as KOI8-R (Russian), chosen."])
        XCTAssertFalse(reread.isReadingAgain)
        XCTAssertNil(reread.failureMessage)
        XCTAssertEqual(reread.encoding.selection, .option(.encoding("koi8-r")))
        XCTAssertEqual(reread.encoding.name(of: reread.encoding.selection), "KOI8-R (Russian), chosen")
        XCTAssertNotEqual(try contentMD(of: book), textBefore, "KOI8-R must read the file otherwise, or this proves nothing")
        XCTAssertEqual(library.bookByID(book.id)?.textEncodingRecord, TextEncodingRecord(identifier: "koi8-r", source: .chosen))
        try assertPlaces(of: book, in: library, positionAt: "timetable", bookmarkAt: "harbour", label: "Harbour")
    }

    /// A book that is busy is refused before anything is asked: the sheet
    /// has the reason, VoiceOver hears it once, and nothing changes.
    func testABusyBookIsRefusedAndAskedNothing() async throws {
        let book = try makeRussianTextBook()
        let library = makeLibrary(with: [book])
        let reread = BookInfoRereadModel(book: book, library: library)
        await reread.load()
        library.booksBeingReadAgain = [book.id]
        defer { library.booksBeingReadAgain = [] }

        let said = await heard { await reread.encoding.choose(.option(.encoding("koi8-r"))) }

        let busy = "TextMouth is reading “\(book.title)” again in another encoding. Try again when that finishes."
        XCTAssertNil(reread.encoding.pending)
        XCTAssertEqual(reread.failureMessage, busy)
        XCTAssertEqual(said, [busy])
    }

    // MARK: - Braille Code

    /// A braille book read with the wrong braille code is read again with
    /// the one chosen: the question names it, VoiceOver hears the new code
    /// once, the row shows it, and the places stand at their words.
    func testAChosenBrailleCodeReadsTheBookAgainAndKeepsItsPlaces() async throws {
        let made = try importedBraille(copyOfFormatSample(Self.grade2Sample), table: Self.grade1)
        XCTAssertEqual(made.brailleTable, Self.grade1, "the book must be read with the other table, or this proves nothing")
        // "boy" and "girl" are spelled letter by letter in both codes.
        let book = try placing(made, positionAt: place(of: "girl", in: made), bookmarkAt: place(of: "boy", in: made), label: "Boy")
        let library = makeLibrary(with: [book])
        let reread = BookInfoRereadModel(book: book, library: library)
        XCTAssertEqual(reread.rows, [.brailleCode, .brailleFileCharacters])
        await reread.load()
        XCTAssertEqual(reread.brailleCode.selection, .table(Self.grade1))
        let contracted = try XCTUnwrap(BrailleTableCatalog.table(withID: Self.grade2))
        let contractedName = "Unified English Braille, contracted (Grade 2)"

        await reread.brailleCode.choose(.table(Self.grade2))
        let asked = try XCTUnwrap(reread.brailleCode.pending)
        XCTAssertEqual(reread.brailleCode.confirmTitle(for: asked.option), "Read “\(book.title)” again as \(contractedName)?")
        let said = await heard { await reread.brailleCode.confirm(contracted) }

        XCTAssertEqual(said, ["“\(book.title)” is now read as \(contractedName)."])
        XCTAssertFalse(reread.isReadingAgain)
        XCTAssertNil(reread.failureMessage)
        XCTAssertEqual(reread.brailleCode.selection, .table(Self.grade2))
        XCTAssertEqual(reread.brailleCode.name(of: reread.brailleCode.selection), contractedName)
        let row = try XCTUnwrap(library.bookByID(book.id))
        XCTAssertEqual(row.brailleTable, Self.grade2)
        XCTAssertTrue(try openedContent(of: row).allText.contains("The boy and girl can go with you."))
        // The bookmark's place is the relocator's silent guess, not its word:
        // the sample is three short lines, the old code garbles all but "boy"
        // and "girl" in them, and no 4 words in a row match, so the diff
        // finds no solid match to carry a place by. The saved words of "boy",
        // the book's first word then, find it only weakly, so it is put at
        // the same share of its chapter (`TextAnchorFinder.Guess.sameShare`),
        // the start of the new text, 4 characters before "boy" (train
        // 1213-0012; a stand-alone run of the relocator on the two readings
        // guessed by the same share for every place in them). A reader meets this only in a book the wrong code
        // garbled nearly all through: a place may then be well off its words.
        try assertPlaces(
            of: book, in: library, positionAt: "girl", bookmarkAt: "boy", label: "Boy", bookmarkGuessedAt: (chapterIndex: 0, offset: 0))
    }

    // MARK: - Braille File Characters

    /// A Eurobraille file read as North American Braille ASCII reads with no
    /// error, and wrongly. Read again with Eurobraille, VoiceOver hears the
    /// characters' name once, the row shows them, and the place stands at
    /// its word. Unicode braille patterns, which the reading checks, are
    /// refused for the same file, and nothing changes.
    func testChosenBrailleFileCharactersReadTheBookAgainAndKeepItsPlaces() async throws {
        let made = try importedBraille(
            copyOfBrailleSample(Self.grade1Sample, writtenIn: .eurobraille), table: Self.grade1, fileCode: .northAmerican
        )
        XCTAssertEqual(made.brailleFileCode, BrailleFileCode.northAmerican.id, "the book must be read wrongly, or this proves nothing")
        // Words only letters spell, which both codes write alike.
        let book = try placing(
            made, positionAt: place(of: "universally", in: made), bookmarkAt: place(of: "possession", in: made), label: "Truth"
        )
        let library = makeLibrary(with: [book])
        let reread = BookInfoRereadModel(book: book, library: library)
        await reread.load()
        XCTAssertEqual(reread.fileCode.selection, .code(.northAmerican))

        // Unicode braille patterns are checked against the file, which is not written in them.
        await reread.fileCode.choose(.code(.unicode))
        XCTAssertNotNil(reread.fileCode.pending)
        let textBefore = try contentMD(of: book)
        let refused = await heard { await reread.fileCode.confirm(.unicode) }
        let refusal = try XCTUnwrap(reread.failureMessage)
        XCTAssertTrue(refusal.hasPrefix("“\(book.title)” can't be read as Unicode braille patterns: "), refusal)
        XCTAssertTrue(refusal.hasSuffix("Nothing was changed."), refusal)
        XCTAssertEqual(refused, [refusal], "VoiceOver hears the refusal once")
        XCTAssertEqual(try contentMD(of: book), textBefore)
        XCTAssertEqual(reread.fileCode.selection, .code(.northAmerican))

        // Eurobraille is the code the file is written in.
        await reread.fileCode.choose(.code(.eurobraille))
        let asked = try XCTUnwrap(reread.fileCode.pending)
        XCTAssertNil(reread.failureMessage, "a new choice clears the last refusal")
        let euroName = "Eurobraille, six-dot (German-speaking countries)"
        XCTAssertEqual(reread.fileCode.confirmTitle(for: asked.option), "Read “\(book.title)” again as \(euroName)?")
        let said = await heard { await reread.fileCode.confirm(.eurobraille) }

        XCTAssertEqual(said, ["“\(book.title)” is now read as \(euroName)."])
        XCTAssertNil(reread.failureMessage)
        XCTAssertFalse(reread.isReadingAgain)
        XCTAssertEqual(reread.fileCode.selection, .code(.eurobraille))
        XCTAssertEqual(library.bookByID(book.id)?.brailleFileCode, BrailleFileCode.eurobraille.id)
        try assertPlaces(of: book, in: library, positionAt: "universally", bookmarkAt: "possession", label: "Truth")
    }

    // MARK: - The iPhone's Lists of Choices

    /// The Text Encoding row's list is the Mac's pop-up's items, in its
    /// order and by its names, in one group with no heading; the item
    /// selected says what decided it, and a book whose file is still being
    /// checked has that last, selected.
    func testTheTextEncodingListIsThePopUpsItems() async throws {
        var guessed = row(.txt, file: "Ledger.txt", source: "/Users/reader/Documents/Ledger.txt", encoding: "windows-1251")
        guessed.textEncodingSource = nil
        let model = TextEncodingChoiceModel(book: guessed, library: makeLibrary(with: [guessed]))

        let groups = PhoneBookRereadChoices.plain(of: model)

        XCTAssertEqual(groups.count, 1)
        XCTAssertNil(groups.first?.title)
        let choices = groups.flatMap(\.choices)
        XCTAssertEqual(choices.map(\.id), model.items)
        XCTAssertEqual(choices.count, TextEncodingChoices.options.count)
        XCTAssertEqual(choices.first?.label, "Automatic")
        XCTAssertEqual(choices.dropFirst().first?.label, "UTF-8")
        XCTAssertEqual(choices.first { $0.id == model.selection }?.label, "Windows-1251 (Cyrillic), guessed")
        XCTAssertEqual(choices.filter { $0.label.hasSuffix(", guessed") }.count, 1, "only the item selected says what decided it")

        // A book that records no encoding is being checked until its file is read.
        let unrecorded = row(.txt, file: "Ledger.txt", source: "/Users/reader/Documents/Ledger.txt")
        let checking = TextEncodingChoiceModel(book: unrecorded, library: makeLibrary(with: [unrecorded]))
        let checkingChoices = PhoneBookRereadChoices.plain(of: checking).flatMap(\.choices)
        XCTAssertEqual(checkingChoices.last?.id, .current)
        XCTAssertEqual(checkingChoices.last?.label, "Checking the file")
        XCTAssertFalse(checking.isEnabled, "the row is dimmed while the file is checked")
    }

    /// The Braille Code row's list is every table the device offers, each
    /// once, under its language's heading as in the iPhone's Settings, with
    /// English first; a guessed table says so; and before the tables are
    /// listed the list is the book's own table alone.
    func testTheBrailleCodeListIsEveryOfferedTableUnderItsLanguage() async throws {
        let book = try makeBrailleRow(table: Self.grade2, origin: .guessed)
        let model = BrailleCodeChoiceModel(book: book, library: makeLibrary(with: [book]))
        let before = PhoneBookRereadChoices.brailleCodes(of: model)
        XCTAssertEqual(before.flatMap(\.choices).map(\.id), [.table(Self.grade2)], "only the book's own table until the tables are listed")

        await model.load()
        let groups = PhoneBookRereadChoices.brailleCodes(of: model)

        let listed = groups.flatMap(\.choices).map(\.id)
        XCTAssertEqual(listed.count, Set(listed).count, "no table is listed twice")
        XCTAssertEqual(Set(listed), Set(model.items), "the list is the pop-up's items")
        XCTAssertFalse(groups.isEmpty)
        for group in groups {
            XCTAssertNotNil(group.title, "every table the device offers stands under its language")
            XCTAssertFalse(group.choices.isEmpty)
        }
        XCTAssertEqual(Set(groups.map(\.id)).count, groups.count, "no two groups share a name")
        let english = try XCTUnwrap(groups.first)
        let selected = try XCTUnwrap(english.choices.first { $0.id == model.selection }, "English is first, and holds the default table")
        XCTAssertEqual(selected.label, "Unified English Braille, contracted (Grade 2), in English, guessed")
        XCTAssertEqual(
            english.choices.first { $0.id == .table(Self.grade1) }?.label, "Unified English Braille, uncontracted (Grade 1), in English")
    }

    /// A row acts on a choice after the app's own wait once a sheet has
    /// closed, with no time of its own, and VoiceOver's focus has been
    /// returned to the row before that wait ends.
    func testARowWaitsTheAppsOwnTimeAfterItsListCloses() {
        XCTAssertEqual(PhoneBookRereadChoices.waitAfterListCloses, .seconds(VoiceOverAnnouncer.afterSheetDelay))
        XCTAssertGreaterThan(
            VoiceOverAnnouncer.afterSheetDelay, PhoneListFocus.settleDelay,
            "the question would come before VoiceOver's focus is back on the row")
    }

    // MARK: - A Mac's Own Table, Where There Is None

    /// A stored value that names no table this device reads with is worded
    /// by what the device is: where there are no Mac tables, a Mac's value
    /// is named by its file and said to be a Mac's; on a Mac, and for any
    /// other value, it is said as stored.
    func testAMacsTableIsNamedAsOneWhereThereAreNone() {
        XCTAssertEqual(
            BrailleTableCatalog.description(ofUnreadStored: Self.macOnlyTable, hasMacTables: false),
            "“\(Self.macOnlyFile)”, one of a Mac's own braille tables")
        XCTAssertEqual(BrailleTableCatalog.description(ofUnreadStored: Self.macOnlyTable, hasMacTables: true), Self.macOnlyTable)
        XCTAssertEqual(BrailleTableCatalog.description(ofUnreadStored: "nothing-like-it.ctb", hasMacTables: false), "nothing-like-it.ctb")
        XCTAssertEqual(
            BrailleCodeWording.macOwnTableNote,
            "A Mac read this book with one of its own braille tables, which TextMouth on iPhone doesn't have. "
                + "To read it again here, choose another braille code.")
    }

    /// A book a Mac read with one of its own tables, on a device without
    /// them: its table stands last in the list, selected, in a group with no
    /// heading; the note under the row says why; choosing it changes
    /// nothing; and a table the device has can be chosen, which is asked
    /// about. A Mac's table the pack has under the same name is that table,
    /// with no note; and a Mac has no such note.
    func testABookReadWithAMacsOwnTableSaysSoAndOffersTheDevicesTables() async throws {
        let book = try makeBrailleRow(table: Self.macOnlyTable)
        let library = makeLibrary(with: [book])
        let model = BrailleCodeChoiceModel(book: book, library: library, hasMacTables: false)
        XCTAssertNil(model.macOwnTableNote, "nothing is said until the tables are listed")

        await model.load()

        XCTAssertEqual(model.selection, .unavailable(Self.macOnlyTable))
        XCTAssertEqual(model.macOwnTableNote, BrailleCodeWording.macOwnTableNote)
        XCTAssertEqual(model.items.last, .unavailable(Self.macOnlyTable))
        let groups = PhoneBookRereadChoices.brailleCodes(of: model)
        let last = try XCTUnwrap(groups.last)
        XCTAssertNil(last.title)
        XCTAssertEqual(last.choices.map(\.id), [.unavailable(Self.macOnlyTable)])
        XCTAssertEqual(last.choices.first?.label, model.name(of: model.selection))

        // Choosing the Mac's table again changes nothing, and asks nothing.
        await model.choose(.unavailable(Self.macOnlyTable))
        XCTAssertNil(model.pending)
        XCTAssertNil(model.failureMessage)
        // A table the device has is asked about.
        await model.choose(.table(Self.grade1))
        XCTAssertEqual(model.pending?.option.id, Self.grade1)
        model.cancel()
        XCTAssertEqual(library.bookByID(book.id)?.brailleTable, Self.macOnlyTable, "Cancel keeps the Mac's table")

        // A Mac's table whose file the pack has is the pack's table.
        let twin = try makeBrailleRow(table: "mac:\(Self.grade1)")
        let twinModel = BrailleCodeChoiceModel(book: twin, library: makeLibrary(with: [twin]), hasMacTables: false)
        await twinModel.load()
        XCTAssertEqual(twinModel.selection, .table(Self.grade1))
        XCTAssertNil(twinModel.macOwnTableNote)

        // On a Mac, such a table is one a macOS update removed, and has no such note.
        let onAMac = BrailleCodeChoiceModel(book: book, library: library, hasMacTables: true)
        await onAMac.load()
        XCTAssertEqual(onAMac.selection, .unavailable(Self.macOnlyTable))
        XCTAssertNil(onAMac.macOwnTableNote)
    }

    // MARK: - A Choice Another Device Made

    /// A choice made in Book Information travels as the book's shared value,
    /// and a device that holds the book reads it again with the value,
    /// quietly, as the choice's own re-read does: the Mac's choice on the
    /// iPhone, and the iPhone's on the Mac, through the same code.
    func testAChoiceTravelsAndAnotherDevicesChoiceIsReadInQuietly() async throws {
        // This device's choice, as the sync projects it.
        var chosen = row(.txt, file: "Ledger.txt", encoding: "koi8-r")
        chosen.textEncodingSource = .chosen
        let value = try XCTUnwrap(BookSharedValues.textEncoding.value(chosen))
        XCTAssertEqual(value["encoding"]?.stringValue, "koi8-r")
        XCTAssertEqual(value["source"]?.stringValue, "chosen")
        XCTAssertTrue(BookSharedValues.textEncoding.isUsableHere(value))
        XCTAssertEqual(BookSharedValues.textEncoding.reread(value), .textEncoding(.encoding("koi8-r")))

        // Another device's choice, read in here.
        let book = try makeRussianTextBook()
        let library = makeLibrary(with: [book])
        let update = SyncSharedValueUpdate(bookID: book.id, name: BookSharedValues.textEncoding.name, value: value)
        var outcome: SyncSharedValueOutcome?
        let said = await heard { outcome = await library.syncApplySharedValue(update) }

        XCTAssertEqual(outcome, .landed)
        XCTAssertEqual(said, [], "nobody asked for it on this device, so nothing is said")
        XCTAssertEqual(library.bookByID(book.id)?.textEncodingRecord, TextEncodingRecord(identifier: "koi8-r", source: .chosen))
        // Book Information then shows the other device's choice.
        let reread = BookInfoRereadModel(book: try XCTUnwrap(library.bookByID(book.id)), library: library)
        await reread.load()
        XCTAssertEqual(reread.encoding.name(of: reread.encoding.selection), "KOI8-R (Russian), chosen")
    }

    /// A braille table chosen on one device travels by its stored value: a
    /// table this device has is one it reads the book again with, and a
    /// Mac's own table that this device has under no name is not usable
    /// here, so the book keeps its own.
    func testABrailleTableThisDeviceLacksIsLeftAndTheBookKeepsItsOwn() async throws {
        var chosen = row(.braille, file: "Ledger.brf")
        chosen.brailleTable = Self.grade1
        let usable = try XCTUnwrap(BookSharedValues.brailleTable.value(chosen))
        XCTAssertEqual(usable["table"]?.stringValue, Self.grade1)
        XCTAssertTrue(BookSharedValues.brailleTable.isUsableHere(usable))
        let uncontracted = try XCTUnwrap(BrailleTableCatalog.table(withID: Self.grade1))
        XCTAssertEqual(BookSharedValues.brailleTable.reread(usable), .brailleTable(uncontracted))

        chosen.brailleTable = Self.macOnlyTable
        let unusable = try XCTUnwrap(BookSharedValues.brailleTable.value(chosen))
        XCTAssertFalse(BookSharedValues.brailleTable.isUsableHere(unusable))
        XCTAssertNil(BookSharedValues.brailleTable.reread(unusable))

        // Handed to the library all the same, it is left, and the book keeps its table.
        let book = try importedBraille(copyOfFormatSample(Self.grade2Sample), table: Self.grade2)
        let library = makeLibrary(with: [book])
        let textBefore = try contentMD(of: book)
        let outcome = await library.syncApplySharedValue(
            SyncSharedValueUpdate(bookID: book.id, name: BookSharedValues.brailleTable.name, value: unusable)
        )
        XCTAssertEqual(outcome, .left)
        XCTAssertEqual(library.bookByID(book.id)?.brailleTable, Self.grade2)
        XCTAssertEqual(try contentMD(of: book), textBefore)
    }

    // MARK: - The Hold While a Book Is Read Again

    /// The re-reads take one hold from the first book being read again
    /// until none is, however many are read at once, and a new one for the
    /// next: what keeps the iPhone app running when it leaves the screen
    /// mid-read.
    func testOneHoldLastsFromTheFirstRereadToTheLast() {
        let rereads = TextRereads()
        var events: [String] = []
        rereads.beginHold = { name in
            events.append("begin \(name)")
            return { events.append("end \(name)") }
        }
        let first = UUID(), second = UUID()

        rereads.begin(first, for: .encoding)
        rereads.begin(second, for: .brailleCode)
        XCTAssertEqual(events, ["begin Reading a book again"])
        rereads.end(first)
        XCTAssertEqual(events, ["begin Reading a book again"], "a book is still being read again")
        rereads.end(second)
        XCTAssertEqual(events, ["begin Reading a book again", "end Reading a book again"])

        rereads.begin(first, for: .brailleFileCode)
        rereads.end(first)
        XCTAssertEqual(events.count, 4, "the next re-read takes a hold of its own")
        XCTAssertEqual(TextRereads.holdName, "Reading a book again")
    }

    /// A re-read from Book Information is held from before the book's file
    /// is read until the row has the new reading.
    func testARereadFromBookInformationIsHeldUntilItEnds() async throws {
        let book = try makeRussianTextBook()
        let library = makeLibrary(with: [book])
        var events: [String] = []
        library.textRereads.beginHold = { _ in
            events.append("begin")
            return {
                // The row has the new reading by the time the hold ends.
                events.append("end, read as \(library.bookByID(book.id)?.textEncodingRecord.identifier ?? "nothing")")
            }
        }
        let reread = BookInfoRereadModel(book: book, library: library)
        await reread.load()

        await reread.encoding.choose(.option(.encoding("koi8-r")))
        XCTAssertEqual(events, [], "asking holds nothing")
        _ = await heard { await reread.encoding.confirm(.encoding("koi8-r")) }

        XCTAssertEqual(events, ["begin", "end, read as koi8-r"])
    }

    // MARK: - A Re-read Stopped Half-way (FR33's review)

    /// Stops the next re-reads at `stage`, as iOS ends an app that left the
    /// screen. The test's end lets re-reads run again and removes what a
    /// stop of `book` left on this device.
    private func stopRereads(of book: Book, at stage: RereadJournal.Stage) {
        RereadJournal.stopForTesting { $0 == stage }
        let bookID = book.id
        addTeardownBlock {
            RereadJournal.stopForTesting(nil)
            RereadJournal.forgetJournalsInUse()
            PlaceSnapshot.forgetCopiesInUse()
            RereadJournal.leftovers().filter { $0.record.bookID == bookID }.forEach { $0.finish() }
            PlaceSnapshot.leftovers().filter { $0.record.bookID == bookID }.forEach { $0.discard() }
        }
    }

    /// Stands for the next launch after a stop: no stage stops any more, and
    /// every journal and every copy of an old text that the stop left is a
    /// leftover of an app that ended.
    private func relaunchAfterAStop() {
        RereadJournal.stopForTesting(nil)
        RereadJournal.forgetJournalsInUse()
        PlaceSnapshot.forgetCopiesInUse()
    }

    /// How many journals a stop left of `book`.
    private func journalCount(of book: Book) -> Int {
        RereadJournal.leftovers().filter { $0.record.bookID == book.id }.count
    }

    /// The bytes of the content index in `book`'s package.
    private func indexBytes(of book: Book) throws -> Data {
        try Data(contentsOf: TextMouthPaths.contentIndexPath(in: book.tmbDirectory))
    }

    /// Fails unless the record of `book` describes the content.md in its
    /// package: its fingerprint has the text's digest and its stamp, so no
    /// launch takes the text for one changed by hand.
    private func assertTheRecordDescribesTheText(of book: Book, file: StaticString = #filePath, line: UInt = #line) throws {
        let cacheURL = MarkdownCacheService.cacheURL(for: book)
        let recorded = try XCTUnwrap(BookInfo.load(from: book.tmbDirectory).state.textCacheFingerprint, file: file, line: line)
        XCTAssertEqual(recorded.cache.digest, try FingerprintHasher.md5.digestOfFile(cacheURL), file: file, line: line)
        XCTAssertEqual(recorded.cache.stamp, FileStamp(of: cacheURL), file: file, line: line)
    }

    /// A re-read in another encoding that is stopped once the new text is
    /// written, and before the record is, leaves new text beside the old
    /// record. The next launch puts the text and its index back, bytes and
    /// dates, so the record describes them again; the reading position and
    /// the bookmark stand where they stood; nothing of the stop is left on
    /// the device; and the book can then be read again as chosen.
    func testARereadStoppedBeforeItsRecordIsPutBackAtTheNextLaunch() async throws {
        let made = try makeRussianTextBook()
        let book = try placing(
            made, positionAt: place(of: "timetable", in: made), bookmarkAt: place(of: "harbour", in: made), label: "Harbour"
        )
        let library = makeLibrary(with: [book])
        let cacheURL = MarkdownCacheService.cacheURL(for: book)
        let textBefore = try contentMD(of: book)
        let stampBefore = try XCTUnwrap(FileStamp(of: cacheURL))
        let indexBefore = try indexBytes(of: book)
        let recordBefore = try recordBytes(of: book)
        try assertTheRecordDescribesTheText(of: book)

        stopRereads(of: book, at: .textWritten)
        let stopped = await library.readTextAgain(bookID: book.id, choosing: .textEncoding(.encoding("koi8-r")))

        // Half-way: the new text is there, and the record never heard of it.
        XCTAssertNotEqual(try contentMD(of: book), textBefore, "the stop must fall after the new text, or this proves nothing")
        XCTAssertEqual(try recordBytes(of: book), recordBefore)
        if case .success = stopped { XCTFail("a stopped re-read reports no success") }
        // The commit writes the index before the record: a stop between the two leaves a new index too.
        try Data("{}".utf8).write(to: TextMouthPaths.contentIndexPath(in: book.tmbDirectory))
        relaunchAfterAStop()
        XCTAssertEqual(journalCount(of: book), 1, "the journal outlives the stop")

        XCTAssertEqual(library.settleStoppedRereads(), [.putBack])

        XCTAssertEqual(try contentMD(of: book), textBefore)
        XCTAssertEqual(FileStamp(of: cacheURL), stampBefore, "the text has its date back, by which the record knows it")
        XCTAssertEqual(try indexBytes(of: book), indexBefore)
        XCTAssertEqual(try recordBytes(of: book), recordBefore)
        try assertTheRecordDescribesTheText(of: book)
        XCTAssertEqual(journalCount(of: book), 0, "the journal is gone")
        XCTAssertFalse(
            PlaceSnapshot.leftovers().contains { $0.record.bookID == book.id },
            "no copy of the old text is left to move the places to a text that is gone")
        XCTAssertEqual(library.bookByID(book.id)?.textEncodingRecord, book.textEncodingRecord)
        try assertPlaces(of: book, in: library, positionAt: "timetable", bookmarkAt: "harbour", label: "Harbour")
        XCTAssertEqual(library.settleStoppedRereads(), [], "a second launch finds nothing to settle")

        // The book is as it was, so the same choice reads it again, whole.
        var outcome: OperationOutcome?
        let said = await heard { outcome = await library.readTextAgain(bookID: book.id, choosing: .textEncoding(.encoding("koi8-r"))) }
        XCTAssertEqual(said, ["“\(book.title)” is now read as KOI8-R (Russian), chosen."])
        if case .failure(let why) = outcome { XCTFail("the re-read after the recovery failed: \(why)") }
        XCTAssertEqual(library.bookByID(book.id)?.textEncodingRecord, TextEncodingRecord(identifier: "koi8-r", source: .chosen))
        try assertTheRecordDescribesTheText(of: book)
        try assertPlaces(of: book, in: library, positionAt: "timetable", bookmarkAt: "harbour", label: "Harbour")
        XCTAssertEqual(journalCount(of: book), 0, "a re-read that ends leaves no journal")
    }

    /// Leave the new reading beside the old record, as a quit before the index write does.
    private func stoppedEncodingChange(_ book: Book, in library: LibraryViewModel) async throws -> RereadJournal {
        let text = try contentMD(of: book)
        let record = try recordBytes(of: book)
        stopRereads(of: book, at: .textWritten)
        _ = await library.readTextAgain(bookID: book.id, choosing: .textEncoding(.encoding("koi8-r")))
        XCTAssertNotEqual(try contentMD(of: book), text)
        XCTAssertEqual(try recordBytes(of: book), record)
        relaunchAfterAStop()
        return try XCTUnwrap(RereadJournal.leftovers().first { $0.record.bookID == book.id })
    }

    /// An editor saved after the stop. Recovery keeps that save in place, names
    /// the earlier text once and leaves the record for normal edit detection.
    func testStoppedRereadKeepsALaterSaveAndNamesTheEarlierText() async throws {
        let book = try makeRussianTextBook()
        let library = makeLibrary(with: [book])
        let cache = MarkdownCacheService.cacheURL(for: book)
        let earlier = try contentMD(of: book)
        let record = try recordBytes(of: book)
        let journal = try await stoppedEncodingChange(book, in: library)
        XCTAssertEqual(journal.record.batchDigest, try FingerprintHasher.md5.digestOfFile(cache))
        let edit = Data("The ferry leaves at half past seven.".utf8)
        try edit.write(to: cache, options: .atomic)

        let said = await heard {
            XCTAssertEqual(library.settleStoppedRereads(), [.whole])
            XCTAssertEqual(library.settleStoppedRereads(), [])
        }
        XCTAssertEqual(try contentMD(of: book), edit)
        XCTAssertEqual(try recordBytes(of: book), record)
        let copies = LibraryIndexQuarantine.existingCopies(of: cache, marker: TextMouthPaths.keptTextCopyMarker)
        XCTAssertEqual(copies.count, 1)
        let copy = try XCTUnwrap(copies.first)
        XCTAssertEqual(try Data(contentsOf: copy), earlier)
        XCTAssertEqual(said, [SentenceWording.labelled(book.title, KeptCopyWording.kept)])
    }

    /// With no digest even the interrupted write might be a later save.
    /// The old journal must decode, and both versions must survive.
    func testStoppedRereadWithoutADigestKeepsBothTexts() async throws {
        let book = try makeRussianTextBook()
        let library = makeLibrary(with: [book])
        let cache = MarkdownCacheService.cacheURL(for: book)
        let earlier = try contentMD(of: book)
        let journal = try await stoppedEncodingChange(book, in: library)
        let unknown = try contentMD(of: book)
        var legacy = journal.record
        legacy.batchDigest = nil
        let file = journal.folder.appendingPathComponent(RereadJournal.recordFileName)
        try JSONEncoder().encode(legacy).write(to: file, options: .atomic)

        _ = await heard { XCTAssertEqual(library.settleStoppedRereads(), [.whole]) }
        XCTAssertEqual(try contentMD(of: book), unknown)
        let copies = LibraryIndexQuarantine.existingCopies(of: cache, marker: TextMouthPaths.keptTextCopyMarker)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(copies.first)), earlier)
        XCTAssertEqual(journalCount(of: book), 0)
    }

    /// A failure putting the index back must leave the interrupted text in
    /// place. Otherwise the next launch sees the old record match and quits.
    func testStoppedRereadCanRetryAnIndexRestore() async throws {
        let book = try makeRussianTextBook()
        let library = makeLibrary(with: [book])
        let earlier = try contentMD(of: book)
        let index = try indexBytes(of: book)
        let journal = try await stoppedEncodingChange(book, in: library)
        let interrupted = try contentMD(of: book)
        try Data("{}".utf8).write(to: TextMouthPaths.contentIndexPath(in: book.tmbDirectory))
        let saved = journal.folder.appendingPathComponent(journal.record.index.name)
        let unavailable = saved.appendingPathExtension("unavailable")
        try FileManager.default.moveItem(at: saved, to: unavailable)
        XCTAssertEqual(library.settleStoppedRereads(), [.left])
        XCTAssertEqual(try contentMD(of: book), interrupted)

        try FileManager.default.moveItem(at: unavailable, to: saved)
        XCTAssertEqual(library.settleStoppedRereads(), [.putBack])
        XCTAssertEqual(try indexBytes(of: book), index)
        XCTAssertEqual(try contentMD(of: book), earlier)
    }

    /// A braille book's re-read with another braille code, stopped half-way,
    /// is put back the same way: the text reads as the old code read it, the
    /// record still names the old code, and the places stand at their words.
    func testABrailleCodeRereadStoppedHalfWayLeavesTheBookAsItWas() async throws {
        let made = try importedBraille(copyOfFormatSample(Self.grade2Sample), table: Self.grade1)
        let book = try placing(made, positionAt: place(of: "girl", in: made), bookmarkAt: place(of: "boy", in: made), label: "Boy")
        let library = makeLibrary(with: [book])
        let textBefore = try contentMD(of: book)
        let recordBefore = try recordBytes(of: book)
        let contracted = try XCTUnwrap(BrailleTableCatalog.table(withID: Self.grade2))

        stopRereads(of: book, at: .textWritten)
        _ = await library.readTextAgain(bookID: book.id, choosing: .brailleTable(contracted))
        XCTAssertNotEqual(try contentMD(of: book), textBefore, "the stop must fall after the new text, or this proves nothing")
        relaunchAfterAStop()

        XCTAssertEqual(library.settleStoppedRereads(), [.putBack])

        XCTAssertEqual(try contentMD(of: book), textBefore)
        XCTAssertEqual(try recordBytes(of: book), recordBefore)
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.brailleTable, Self.grade1)
        XCTAssertEqual(library.bookByID(book.id)?.brailleTable, Self.grade1)
        try assertPlaces(of: book, in: library, positionAt: "girl", bookmarkAt: "boy", label: "Boy")
        XCTAssertEqual(journalCount(of: book), 0)
    }

    /// A re-read stopped once its record is written is whole: the next
    /// launch keeps the new text and the record's choice, and only the
    /// journal goes.
    func testARereadStoppedAfterItsRecordKeepsTheNewReading() async throws {
        let book = try makeRussianTextBook()
        let library = makeLibrary(with: [book])
        let textBefore = try contentMD(of: book)

        stopRereads(of: book, at: .committed)
        _ = await library.readTextAgain(bookID: book.id, choosing: .textEncoding(.encoding("koi8-r")))
        let textRead = try contentMD(of: book)
        let recordRead = try recordBytes(of: book)
        XCTAssertNotEqual(textRead, textBefore)
        XCTAssertEqual(
            try BookInfo.load(from: book.tmbDirectory).metadata.textEncoding, "koi8-r", "the stop must fall after the record, or this proves nothing")
        relaunchAfterAStop()
        XCTAssertEqual(journalCount(of: book), 1)

        XCTAssertEqual(library.settleStoppedRereads(), [.whole])

        XCTAssertEqual(try contentMD(of: book), textRead)
        XCTAssertEqual(try recordBytes(of: book), recordRead)
        try assertTheRecordDescribesTheText(of: book)
        XCTAssertEqual(journalCount(of: book), 0)
    }

    /// A re-read under way is never a leftover, and a journal of a book
    /// this library does not hold is left for the library that does.
    func testARereadUnderWayIsLeftAloneAndAJournalWaitsForItsOwnLibrary() async throws {
        let book = try makeRussianTextBook()
        let library = makeLibrary(with: [book])
        let textBefore = try contentMD(of: book)

        stopRereads(of: book, at: .textWritten)
        _ = await library.readTextAgain(bookID: book.id, choosing: .textEncoding(.encoding("koi8-r")))
        let textRead = try contentMD(of: book)
        RereadJournal.stopForTesting(nil)

        // Still this run's own: a recovery now, as when another library opens, leaves the book alone.
        XCTAssertEqual(library.settleStoppedRereads(), [])
        XCTAssertEqual(try contentMD(of: book), textRead)

        relaunchAfterAStop()
        // Another library, without the book.
        XCTAssertEqual(makeLibrary(with: []).settleStoppedRereads(), [])
        XCTAssertEqual(journalCount(of: book), 1)
        XCTAssertEqual(try contentMD(of: book), textRead)

        XCTAssertEqual(library.settleStoppedRereads(), [.putBack])
        XCTAssertEqual(try contentMD(of: book), textBefore)
    }

    /// A file kept aside comes back as it was after any write over it, its
    /// bytes and its date; one that was not there is removed again; and
    /// putting back twice is harmless.
    func testAFileKeptAsideIsPutBackWithItsBytesAndItsDate() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kept-aside-\(UUID().uuidString)", isDirectory: true)
        let aside = folder.appendingPathComponent("aside", isDirectory: true)
        try FileManager.default.createDirectory(at: aside, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let present = folder.appendingPathComponent("content.md")
        let absent = folder.appendingPathComponent("contentIndex.json")
        try Data("as it was".utf8).write(to: present)
        let stampBefore = try XCTUnwrap(FileStamp(of: present))

        let keptPresent = try PackageFileBeforeInstall(present).keepAside(in: aside)
        let keptAbsent = try PackageFileBeforeInstall(absent).keepAside(in: aside)
        XCTAssertTrue(keptPresent.hadFile)
        XCTAssertFalse(keptAbsent.hadFile)
        // Through its stored form, as a later launch reads it.
        let stored = try JSONDecoder().decode(
            [PackageFileBeforeInstall.Aside].self, from: JSONEncoder().encode([keptPresent, keptAbsent]))
        XCTAssertEqual(stored, [keptPresent, keptAbsent])
        let wasPresent = try PackageFileBeforeInstall(present, from: XCTUnwrap(stored.first), in: aside)
        let wasAbsent = try PackageFileBeforeInstall(absent, from: XCTUnwrap(stored.last), in: aside)
        XCTAssertTrue(wasPresent.isAsItWas)
        XCTAssertTrue(wasAbsent.isAsItWas)

        try Data("a longer reading that was never committed".utf8).write(to: present)
        try Data("{}".utf8).write(to: absent)
        XCTAssertFalse(wasPresent.isAsItWas)
        XCTAssertFalse(wasAbsent.isAsItWas)
        try wasPresent.putBackWhateverIsThere()
        try wasAbsent.putBackWhateverIsThere()

        XCTAssertEqual(try Data(contentsOf: present), Data("as it was".utf8))
        XCTAssertEqual(FileStamp(of: present), stampBefore)
        XCTAssertFalse(FileManager.default.fileExists(atPath: absent.path))
        // Twice is harmless.
        try wasPresent.putBackWhateverIsThere()
        try wasAbsent.putBackWhateverIsThere()
        XCTAssertEqual(FileStamp(of: present), stampBefore)
    }
}
