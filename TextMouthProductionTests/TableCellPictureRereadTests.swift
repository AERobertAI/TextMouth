import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Books already in the library whose tables, read with commas, lost the
/// pictures that stand alone in their cells (B171), as TextMouth 0.6.9 and
/// 0.6.10 read them, or have a row that ends at a picture above its caption
/// (B195), and DAISY 3 books, which lost more (B194, B201, B207).
/// The next launch reads such a book's file again and moves its saved places
/// with their words. Kindle books too, which can differ by their page file
/// as well (B82). Real files, and the launch that both apps share.
final class TableCellPictureRereadTests: XCTestCase {
    /// The library index as it was before the test, put back afterwards.
    private var libraryIndex: LibraryIndexSandbox?

    override func setUpWithError() throws {
        try super.setUpWithError()
        libraryIndex = try LibraryIndexSandbox.capture()
    }

    override func tearDownWithError() throws {
        libraryIndex?.restore()
        try super.tearDownWithError()
    }

    // MARK: - The Launch

    /// The pictures are back in the text, and a page that holds nothing but
    /// one is a chapter again, each with the description it was given while
    /// nobody could hear it, if it has one. Every saved place is on its words,
    /// a description or a chapter later. No later launch reads the book.
    @MainActor
    func testTheNextLaunchBringsTheLostPicturesBackAndPlacesStay() async throws {
        for isDescribed in [false, true] {
            let book = try makeBook(tables: .commas, isDescribed: isDescribed)
            let context = isDescribed ? "described" : "not described"

            let row = try await launched(book)

            let content = try MarkdownCacheService.loadFromCache(for: row)
            let texts = content.chapters.map(\.text)
            let figure = isDescribed ? description(of: "berth.png") + "\n\n" : ""
            XCTAssertEqual(texts, [
                "Moorings\n\nThe ferry berths twice a day.\n\n\(figure)Figure 1\n\nThe red buoy marks the shoal.",
                isDescribed ? description(of: "plate.png") : "",
                "Tides\n\nThe flood runs north.",
            ], context)
            let markdown = try String(contentsOf: MarkdownCacheService.cacheURL(for: row), encoding: .utf8)
            XCTAssertEqual(PictureMarkdown.images(in: markdown).map(\.destination), Self.pictures, context)

            let position = try Phrase.place(of: "The red buoy", inChapter: 0, of: texts)
            XCTAssertEqual(row.readingPosition.map { TextPlace(chapter: $0.chapterIndex, offset: $0.characterOffset) }, position, context)
            let bookmark = try Phrase.place(of: "The flood", inChapter: 2, of: texts)
            XCTAssertEqual(row.bookmarks.map { TextPlace(chapter: $0.chapterIndex, offset: $0.characterOffset) }, [bookmark], context)

            // The text was TextMouth's own, so no copy of it is kept.
            let copies = LibraryIndexQuarantine.existingCopies(
                of: MarkdownCacheService.cacheURL(for: row), marker: TextMouthPaths.keptTextCopyMarker
            )
            XCTAssertEqual(copies, [], context)
            XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .epub), context)
            XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [], context)
        }
    }

    /// A DAISY 3 book has its lost words again, whatever it holds: a number
    /// that begins a paragraph and those of a numbered list (B201), and a
    /// producer's note, which is read after its picture (B207). Every saved
    /// place is on its words. No later launch reads the book.
    @MainActor
    func testTheNextLaunchReadsADAISY3BookAgainAndPlacesStay() async throws {
        let empty = try makeEmptyBook(format: .daisy, file: "moorings.xml", tables: nil)
        try Data(Self.daisyBook.utf8).write(to: empty.bookFileURL)
        // Without pages, a DTBook is read as those versions read one that has no page numbers.
        let old = try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: empty, includesPages: false))
        let book = try reading(empty, as: old, byReader: "1.0.1", position: "The flood", bookmark: "Stow", skipping: "Sources")
        XCTAssertEqual(
            try MarkdownCacheService.loadFromCache(for: book).chapters.map(\.text).joined(separator: "\n\n"),
            "Moorings\n\nThe ferry berths twice a day.\n\nA pier\n\nCast off.\n\nStow the red buoy.\n\n"
                + "Tides\n\nThe flood runs north.\n\nSources\n\nAn old almanac."
        )

        let row = try await launched(book)

        let content = try MarkdownCacheService.loadFromCache(for: row)
        XCTAssertEqual(
            content.chapters.map(\.text).joined(separator: "\n\n"),
            "Moorings\n\n2. The ferry berths twice a day.\n\nA pier\n\nThe pier runs north.\n\n1. Cast off.\n\n2. Stow the red buoy.\n\n"
                + "Tides\n\nThe flood runs north.\n\nSources\n\nAn old almanac."
        )
        try assertPlaces(of: row, position: "The flood", bookmark: "Stow", skipped: "Sources")
        XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .daisy))
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [])
    }

    /// A book whose tables are read with spaces kept its pictures and its
    /// rows, so the next launch leaves its text and its stamp alone.
    func testABookReadWithSpacesIsNotReadAgain() throws {
        var book = try makeBook(tables: nil, isDescribed: false)
        for version in ["1.0.3", "1.0.4"] {
            book.pageReaderVersion = version
            XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([book], access: .live), [], version)
        }
    }

    /// A row that ended at a picture above its caption is whole again after
    /// the next launch (B195), in an EPUB, a DAISY 3 book, and a Kindle book. The place, the
    /// bookmark, and the skipped heading are on their words, though the picture
    /// is below the row now. No later launch reads the book.
    @MainActor
    func testTheNextLaunchMakesARowWholeThatEndedAtAPictureAndPlacesStay() async throws {
        for (format, version) in [(BookFormat.epub, "1.0.4"), (.daisy, "1.0.2"), (.mobi, "1.1.3")] {
            let (empty, text) = try makeBerthsBook(pictureInRow: true, format: format)
            let picture = Self.berthPicture(in: format)
            let whole = "Ferry, Berth 2, Daily\n\n![](<\(picture)>)"
            XCTAssertEqual(text.components(separatedBy: whole).count, 2, text)
            let old = text.replacingOccurrences(of: whole, with: "Ferry, ![](<\(picture)>)\n\nBerth 2, Daily")
            let book = try reading(empty, as: old, byReader: version, position: "The red buoy", bookmark: "Berth 2", skipping: "Sources")
            XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: book, access: .live), .readAgain, format.rawValue)

            let row = try await launched(book)

            XCTAssertEqual(try String(contentsOf: MarkdownCacheService.cacheURL(for: row), encoding: .utf8), text)
            try assertPlaces(of: row, position: "The red buoy", bookmark: "Berth 2", skipped: "Sources")
            XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: format))
            XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [], format.rawValue)
        }
    }

    /// A book with tables read with commas and no such row is not read again:
    /// the next launch only raises its stamp, and touches neither its text nor
    /// its places.
    @MainActor
    func testABookWithoutARowThatEndsAtAPictureIsOnlyStamped() async throws {
        for (format, version) in [(BookFormat.epub, "1.0.4"), (.daisy, "1.0.2"), (.mobi, "1.1.3")] {
            let (empty, text) = try makeBerthsBook(pictureInRow: false, format: format)
            // A word of its own tells this text from what a second reading would write.
            let old = text.replacingOccurrences(of: "runs north", with: "ran north")
            XCTAssertNotEqual(old, text)
            let book = try reading(empty, as: old, byReader: version, position: "The red buoy", bookmark: "Berth 2", skipping: "Sources")
            XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: book, access: .live), .writtenWithPages, format.rawValue)

            let row = try await launched(book)

            XCTAssertEqual(try String(contentsOf: MarkdownCacheService.cacheURL(for: row), encoding: .utf8), old)
            XCTAssertEqual(row.readingPosition, book.readingPosition)
            XCTAssertEqual(row.bookmarks, book.bookmarks)
            XCTAssertEqual(row.skippedHeadingIDs, book.skippedHeadingIDs)
            XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: format))
            XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [], format.rawValue)
        }
    }

    /// Of a library of many books, the next launch looks only at those with
    /// tables read with commas, and reads again only the one whose text has a
    /// row that ends at a picture. Every other text stays as it was, and every
    /// place on its words.
    @MainActor
    func testALaunchReadsAgainOnlyTheBrokenOneOfManyBooks() async throws {
        let broken = 7
        var books: [Book] = [], texts: [String] = []
        for number in 0..<30 {
            let (empty, text) = try makeBerthsBook(pictureInRow: true, format: .epub)
            // Words of its own tell this text from what a second reading would write.
            var old = text.replacingOccurrences(of: "runs north", with: "ran north")
            if number == broken {
                old = text.replacingOccurrences(of: "Ferry, Berth 2, Daily\n\n![](<berth.png>)", with: "Ferry, ![](<berth.png>)\n\nBerth 2, Daily")
            }
            XCTAssertNotEqual(old, text)
            var book = try reading(empty, as: old, byReader: "1.0.4", position: "The red buoy", bookmark: "Berth 2", skipping: "Sources")
            if number % 3 != broken % 3 { book.tableReading = nil }
            books.append(book)
            texts.append(number == broken ? text : old)
        }
        XCTAssertEqual(
            LibraryViewModel.booksNeedingCacheUpdate(books, access: .live).map(\.id), books.filter { $0.tableReading == .commas }.map(\.id)
        )

        let rows = try await launched(books)

        XCTAssertEqual(try rows.map { try String(contentsOf: MarkdownCacheService.cacheURL(for: $0), encoding: .utf8) }, texts)
        for row in rows { try assertPlaces(of: row, position: "The red buoy", bookmark: "Berth 2", skipped: "Sources") }
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate(rows, access: .live), [])
    }

    // MARK: - Kindle Books

    /// A Kindle book of a published TextMouth without a page file, and without
    /// tables read with commas, reads as it did, so the next launch only
    /// raises its stamp and touches neither its text nor its places (B82).
    @MainActor
    func testAKindleBookWithoutAPageFileIsOnlyStamped() async throws {
        for version in ["1.1.2", "1.1.3"] {
            let (empty, text) = try makeBerthsBook(pictureInRow: true, format: .mobi, tables: nil)
            // A word of its own tells this text from what a second reading would write.
            let old = text.replacingOccurrences(of: "runs north", with: "ran north")
            XCTAssertNotEqual(old, text)
            let book = try reading(empty, as: old, byReader: version, position: "The red buoy", bookmark: "The flood", skipping: "Sources")
            XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: book, access: .live), .writtenWithPages, version)

            let row = try await launched(book)

            XCTAssertEqual(try String(contentsOf: MarkdownCacheService.cacheURL(for: row), encoding: .utf8), old, version)
            XCTAssertEqual(row.readingPosition, book.readingPosition, version)
            XCTAssertEqual(row.bookmarks, book.bookmarks, version)
            XCTAssertEqual(row.skippedHeadingIDs, book.skippedHeadingIDs, version)
            XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .mobi), version)
            XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [], version)
        }
    }

    /// One with a page file in its package is read again by the next launch:
    /// its page after a no-break space written as a reference began a word too
    /// early (B82). Every saved place stays on its words.
    @MainActor
    func testAKindleBookWithAPageFileIsReadAgainAndPlacesStay() async throws {
        let marker = MarkdownPageMarker(label: "7", ordinal: 1).markdown
        for version in ["1.1.2", "1.1.3"] {
            let (empty, text) = try makeBerthsBook(pictureInRow: true, format: .mobi, tables: nil, hasPageFile: true)
            XCTAssertEqual(text.components(separatedBy: marker + "a day").count, 2, text)
            let old = text.replacingOccurrences(of: marker, with: "").replacingOccurrences(of: "twice", with: marker + "twice")
            let book = try reading(empty, as: old, byReader: version, position: "The red buoy", bookmark: "The flood", skipping: "Sources")
            XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: book, access: .live), .readAgain, version)

            let row = try await launched(book)

            XCTAssertEqual(try String(contentsOf: MarkdownCacheService.cacheURL(for: row), encoding: .utf8), text, version)
            try assertPlaces(of: row, position: "The red buoy", bookmark: "The flood", skipped: "Sources")
            XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .mobi), version)
            XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [], version)
        }
    }

    /// The other Kindle books that are read again whatever their text says: one
    /// of the page reader before B73, which changed books without a page file
    /// too; one with tables read with commas from before B171, whose text does
    /// not tell that a picture is gone; and one with both such tables and a
    /// page file.
    func testAKindleBookWhoseTextCannotTellIsReadAgain() throws {
        for (version, tables, hasPageFile) in [
            ("1.1.0", nil, false), ("1.1.2", .commas, false), ("1.1.3", .commas, true),
        ] as [(String, TableReading?, Bool)] {
            let (empty, text) = try makeBerthsBook(pictureInRow: false, format: .mobi, tables: tables, hasPageFile: hasPageFile)
            let book = try reading(empty, as: text, byReader: version, position: "The red buoy", bookmark: "The flood")
            XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: book, access: .live), .readAgain, "\(version), page file \(hasPageFile)")
        }
    }

    // MARK: - The Versions

    /// The page readers since which only these pictures changed are behind for
    /// a book with tables read with commas alone; an older one is for every
    /// book, and the present one for none. A failure noted beside it is tried
    /// again by the same rule. A Kindle book's page file counts too, so it is
    /// behind for every book, and the launch's check decides (above).
    func testOnlyABookWithCommaTablesIsBehindForItsPictures() throws {
        for (format, before) in [
            (BookFormat.epub, "1.0.3"), (.epub, "1.0.4"), (.html, "1.0.5"), (.html, "1.0.6"), (.daisy, "1.0.2"),
        ] {
            let now = try XCTUnwrap(PageReaderVersions.current(for: format))
            for (stamp, isBehindWithCommas, isBehindWithSpaces) in [
                (before, true, false), (before + "+failed", true, false), (before + "+failed-once", true, true),
                ("1.0.0", true, true), (now, false, false), (now + "+failed", false, false),
            ] {
                var book = Book(title: "Moorings", format: format, filePath: "/Users/reader/Moorings", md5Hash: "", tableReading: .commas)
                book.pageReaderVersion = stamp
                XCTAssertEqual(PageReaderVersions.isOutdated(book), isBehindWithCommas, "\(format.rawValue), \(stamp), commas")
                book.tableReading = nil
                XCTAssertEqual(PageReaderVersions.isOutdated(book), isBehindWithSpaces, "\(format.rawValue), \(stamp), spaces")
            }
            // A file that can't be read when only the text's format is newer is noted beside a stamp that is as good as the present one.
            let refused = Book(title: "Moorings", format: format, filePath: "/Users/reader/Moorings", md5Hash: "", pageReaderVersion: before)
            XCTAssertEqual(PageReaderVersions.refusalStamp(for: refused), now + "+failed", format.rawValue)
        }
    }

    // MARK: - Helpers

    /// The pages of the book: a chapter with a picture above its caption, a
    /// plate that holds nothing but a picture, and a chapter after both. Each
    /// picture stands alone in a table cell.
    private static let pages = [
        "<h1>Moorings</h1><p>The ferry berths twice a day.</p><table><tr><td><img src=\"berth.png\"/></td></tr>"
            + "<tr><td>Figure 1</td></tr></table><p>The red buoy marks the shoal.</p>",
        "<table><tr><td><img src=\"plate.png\"/></td></tr></table>",
        "<h1>Tides</h1><p>The flood runs north.</p>",
    ]

    /// The two chapters of B195's book, in elements that XHTML and a DTBook
    /// share: a row with a picture above its caption in a later cell or, not
    /// `pictureInRow`, that picture above the table.
    private static func berths(pictureInRow: Bool) -> (moorings: String, tides: String) {
        let picture = "<p><img src=\"berth.png\"/></p>"
        return (
            "<h1>Moorings</h1><p>The ferry berths twice a day.</p>\(pictureInRow ? "" : picture)<table><tr><td>Ferry</td>"
                + "<td>\(pictureInRow ? picture : "")<p>Berth 2</p></td><td>Daily</td></tr></table><p>The red buoy marks the shoal.</p>",
            "<h1>Tides</h1><p>The flood runs north.</p>"
        )
    }

    /// The address of the picture of B195's book in `format`: a Kindle book
    /// names a picture by its number.
    private static func berthPicture(in format: BookFormat) -> String {
        format == .mobi ? "kindle:embed:0001?mime=image/png" : "berth.png"
    }

    /// The files of those pictures, in order. The bytes of each are its name's.
    private static let pictures = ["berth.png", "plate.png"]

    /// A DAISY 3 book that holds what those versions lost. It has no page
    /// numbers.
    private static let daisyBook = """
        <?xml version="1.0" encoding="UTF-8"?>
        <dtbook xmlns="http://www.daisy.org/z3986/2005/dtbook/" version="2005-3"><book><bodymatter>
        <level1><h1>Moorings</h1><p>2. The ferry berths twice a day.</p>
        <imggroup><prodnote render="optional">The pier runs north.</prodnote><img src="pier.png" alt="A pier"/></imggroup>
        <list type="ol"><li>Cast off.</li><li>Stow the red buoy.</li></list></level1>
        <level1><h1>Tides</h1><p>The flood runs north.</p>
        <level2><h2>Sources</h2><p>An old almanac.</p></level2></level1>
        </bodymatter></book></dtbook>
        """

    /// The book's file, with the pictures in its pages or without them.
    private func epub(withPictures: Bool) throws -> Data {
        let file = try PictureBookFixtures.makeEPUB(
            documents: Self.pages.enumerated().map { number, page in
                let body = withPictures ? page : page.replacingOccurrences(of: "<img[^>]*>", with: "", options: .regularExpression)
                return (path: "page\(number).xhtml", body: body)
            },
            files: Self.pictures.map { (path: $0, data: Data($0.utf8)) },
            addingWords: false
        )
        defer { try? FileManager.default.removeItem(at: file) }
        return try Data(contentsOf: file)
    }

    /// A library book of that file as TextMouth 0.6.10 left it: its text reads
    /// as if the file had no pictures, with `tables` as its table reading. With
    /// `isDescribed`, Describe Pictures has described both pictures.
    private func makeBook(tables: TableReading?, isDescribed: Bool) throws -> Book {
        let empty = try makeEmptyBook(format: .epub, file: "source.epub", tables: tables)
        try epub(withPictures: false).write(to: empty.bookFileURL)
        let old = try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: empty, includesPages: true))
        XCTAssertEqual(TableReading.recorded(in: old), tables)
        try epub(withPictures: true).write(to: empty.bookFileURL)

        let book = try reading(empty, as: old, byReader: "1.0.3", position: "The red buoy", bookmark: "The flood")
        if isDescribed {
            let descriptions = Self.pictures.map {
                PictureDescription(digest: BookPicture.digest(of: Data($0.utf8)), text: description(of: $0), createdAt: Date(timeIntervalSince1970: 0))
            }
            try PictureDescriptionStore.write(PictureDescriptionRecord(pictures: descriptions), into: book.tmbDirectory)
        }
        return book
    }

    /// A library book of `berths` in `format`, without its text yet, and the
    /// text that the reader of now writes for its file, with `tables` as its
    /// table reading. A Kindle book's page file, with `hasPageFile`, begins
    /// page 7 at the words "a day", after a no-break space written as a reference.
    private func makeBerthsBook(
        pictureInRow: Bool, format: BookFormat, tables: TableReading? = .commas, hasPageFile: Bool = false
    ) throws -> (book: Book, text: String) {
        let (moorings, tides) = Self.berths(pictureInRow: pictureInRow)
        let sources = "<h2>Sources</h2><p>An old almanac.</p>"
        let names: [BookFormat: String] = [.daisy: "moorings.xml", .mobi: "moorings.azw3"]
        let book = try makeEmptyBook(format: format, file: names[format] ?? "source.epub", tables: tables)
        if format == .mobi {
            let body = (moorings + tides + sources)
                .replacingOccurrences(of: "berth.png", with: Self.berthPicture(in: .mobi))
                .replacingOccurrences(of: "twice a day", with: "twice&nbsp;a day")
            let fixture = KF8Fixture(body: body)
            try Data(fixture.data()).write(to: book.bookFileURL)
            if hasPageFile {
                let html = try XCTUnwrap(fixture.documents.first).html
                let page = html.utf8.distance(from: html.startIndex, to: try XCTUnwrap(html.range(of: "a day")).lowerBound)
                try Data(KindlePageFileTests.pageFile(format: "MOBI_8", pageMap: "(1,a,7)", positions: [page]))
                    .write(to: book.bookFileURL.deletingPathExtension().appendingPathExtension(KindlePageFile.fileExtension))
            }
        } else if format == .daisy {
            let dtbook = """
                <?xml version="1.0" encoding="UTF-8"?>
                <dtbook xmlns="http://www.daisy.org/z3986/2005/dtbook/" version="2005-3"><book><bodymatter>
                <level1>\(moorings)</level1><level1>\(tides)<level2>\(sources)</level2></level1>
                </bodymatter></book></dtbook>
                """
            try Data(dtbook.utf8).write(to: book.bookFileURL)
        } else {
            let file = try PictureBookFixtures.makeEPUB(
                documents: [(path: "moorings.xhtml", body: moorings), (path: "tides.xhtml", body: tides + sources)],
                files: [(path: "berth.png", data: Data("berth.png".utf8))],
                addingWords: false
            )
            defer { try? FileManager.default.removeItem(at: file) }
            try Data(contentsOf: file).write(to: book.bookFileURL)
        }
        let text = try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: book, includesPages: true))
        XCTAssertEqual(TableReading.recorded(in: text), tables)
        return (book, text)
    }

    /// Asserts that the saved places of `row` are at these words of its text.
    private func assertPlaces(of row: Book, position: String, bookmark: String, skipped: String, line: UInt = #line) throws {
        let content = try MarkdownCacheService.loadFromCache(for: row)
        XCTAssertEqual(
            row.readingPosition.map { TextPlace(chapter: $0.chapterIndex, offset: $0.characterOffset) }, try place(of: position, in: content), line: line
        )
        XCTAssertEqual(
            row.bookmarks.map { TextPlace(chapter: $0.chapterIndex, offset: $0.characterOffset) }, [try place(of: bookmark, in: content)], line: line
        )
        XCTAssertEqual(row.skippedHeadingIDs, [try heading(skipped, of: content).id], line: line)
    }

    /// A library book that has no text yet and whose file, named `file`, is
    /// still to be written, in a package of its own that is removed when the
    /// test ends.
    private func makeEmptyBook(format: BookFormat, file: String, tables: TableReading?) throws -> Book {
        try TextMouthPaths.ensureDirectoryStructure()
        let name = "TableCellPictures-\(UUID().uuidString).tmb"
        let package = TextMouthPaths.tmbPath(folderPath: "", tmbName: name)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        return Book(
            title: "Moorings \(UUID().uuidString)", format: format, filePath: package.appendingPathComponent(file).path,
            md5Hash: UUID().uuidString, tmbDirectoryName: name, tableReading: tables
        )
    }

    /// `book` as a TextMouth whose page reader was at `version` left it, with
    /// `text` as the text of its file: its position is saved in that text at
    /// the words `position` and a bookmark at `bookmark`, the heading `skipped`
    /// is skipped, and its record says that the text is the file's.
    private func reading(
        _ book: Book, as text: String, byReader version: String, position: String, bookmark: String, skipping skipped: String? = nil
    ) throws -> Book {
        var book = book
        let cache = MarkdownCacheService.cacheURL(for: book)
        try Data(text.utf8).write(to: cache)

        let content = try MarkdownCacheService.loadFromCache(for: book)
        let measure = TextAnchor.measure(ofTextCachedBy: MarkdownCacheService.currentCacheVersion)
        let position = try place(of: position, in: content)
        book.readingPosition = ReadingPosition(
            chapterIndex: position.chapter, characterOffset: position.offset,
            globalCharacterOffset: content.globalOffset(chapterIndex: position.chapter, localOffset: position.offset),
            anchor: content.anchor(at: position, measuredIn: measure)
        )
        let bookmark = try place(of: bookmark, in: content)
        book.bookmarks = [Bookmark(
            number: 1, chapterIndex: bookmark.chapter, characterOffset: bookmark.offset,
            anchor: content.anchor(at: bookmark, measuredIn: measure)
        )]
        if let skipped {
            let passed = try heading(skipped, of: content)
            let start = TextPlace(chapter: passed.chapterIndex, offset: passed.characterOffset)
            book.setSkippedHeadings([SkippedHeading(passed, anchor: content.anchor(at: start, measuredIn: measure))])
        }

        // The package's record says that this text is the file's, as that page reader wrote it.
        var contentIndex = content.contentIndex.replacingFormat(book.format)
        contentIndex.textCacheFingerprint = TextCacheFingerprint(
            source: try XCTUnwrap(FileFingerprint(of: book.bookFileURL, hasher: .md5)),
            cache: try XCTUnwrap(FileFingerprint(of: cache, hasher: .md5))
        )
        book.applyContentAnalysis(contentIndex, cacheFormatVersion: MarkdownCacheService.currentCacheVersion)
        book.pageReaderVersion = version
        try book.saveBookInfoThrowing(contentIndex: contentIndex)
        return book
    }

    /// Where `phrase` first begins in the text of `content`.
    private func place(of phrase: String, in content: DocumentContent) throws -> TextPlace {
        let texts = content.chapters.map(\.text)
        let chapter = try XCTUnwrap(texts.firstIndex { $0.contains(phrase) }, "no chapter holds \"\(phrase)\"")
        return try Phrase.place(of: phrase, inChapter: chapter, of: texts)
    }

    /// The heading of `content` whose words are `label`.
    private func heading(_ label: String, of content: DocumentContent) throws -> Heading {
        try XCTUnwrap(content.allHeadings.first { $0.text == label }, "no heading \"\(label)\"")
    }

    /// What the picture named `name` is heard as once it is described.
    private func description(of name: String) -> String {
        "Image, described by the computer: \(name)"
    }

    /// The row of `book` after a launch that found it alone in the library.
    @MainActor
    private func launched(_ book: Book) async throws -> Book {
        try await launched([book])[0]
    }

    /// The rows of `books` after a launch that found them in the library.
    @MainActor
    private func launched(_ books: [Book]) async throws -> [Book] {
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: books)
        let finished = expectation(description: "The launch has read what it reads again")
        finished.assertForOverFulfill = false
        model.extractMissingContentCaches { finished.fulfill() }
        await fulfillment(of: [finished], timeout: 120)
        LibraryPersistenceService.flushPendingSave()
        return try books.map { try XCTUnwrap(model.bookByID($0.id)) }
    }
}
