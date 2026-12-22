import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Books already in the library whose tables, read with commas, lost the
/// pictures that stand alone in their cells (B171), as TextMouth 0.6.9 and
/// 0.6.10 read them. The next launch reads such a book's file again and moves
/// its saved places with their words. Real files, and the launch that both
/// apps share.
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

    /// A book whose tables are read with spaces kept its pictures, so the
    /// next launch leaves its text and its stamp alone.
    func testABookReadWithSpacesIsNotReadAgain() throws {
        let book = try makeBook(tables: nil, isDescribed: false)

        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([book], access: .live), [])
    }

    // MARK: - The Versions

    /// The page reader before the one that keeps these pictures is behind for
    /// a book with tables read with commas alone, in every format whose text
    /// changed in nothing else; an older one is for every book, and the
    /// present one for none. A failure noted beside it is tried again by the
    /// same rule. A DAISY book's text changed elsewhere too (B194), so every
    /// one is behind.
    func testOnlyABookWithCommaTablesIsBehindForItsPictures() throws {
        for (format, before) in [(BookFormat.epub, "1.0.3"), (.html, "1.0.5"), (.mobi, "1.1.2")] {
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
        for tables in [TableReading.commas, nil] {
            XCTAssertTrue(PageReaderVersions.isOutdated(format: .daisy, stored: "1.0.1", tables: tables))
            XCTAssertFalse(PageReaderVersions.isOutdated(format: .daisy, stored: "1.0.2", tables: tables))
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

    /// The files of those pictures, in order. The bytes of each are its name's.
    private static let pictures = ["berth.png", "plate.png"]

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

    /// A library book of that file, in a package of its own that is removed
    /// when the test ends, as TextMouth 0.6.10 left it: its text reads as if
    /// the file had no pictures, with `tables` as its table reading, and its
    /// position and a bookmark are saved in that text. With `isDescribed`,
    /// Describe Pictures has described both pictures.
    private func makeBook(tables: TableReading?, isDescribed: Bool) throws -> Book {
        try TextMouthPaths.ensureDirectoryStructure()
        let name = "TableCellPictures-\(UUID().uuidString).tmb"
        let package = TextMouthPaths.tmbPath(folderPath: "", tmbName: name)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        var book = Book(
            title: "Moorings \(UUID().uuidString)", format: .epub, filePath: package.appendingPathComponent("source.epub").path,
            md5Hash: UUID().uuidString, tmbDirectoryName: name, tableReading: tables
        )
        let cache = MarkdownCacheService.cacheURL(for: book)

        try epub(withPictures: false).write(to: book.bookFileURL)
        let old = try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: book, includesPages: true))
        XCTAssertEqual(TableReading.recorded(in: old), tables)
        try Data(old.utf8).write(to: cache)
        try epub(withPictures: true).write(to: book.bookFileURL)

        let content = try MarkdownCacheService.loadFromCache(for: book)
        let texts = content.chapters.map(\.text)
        let measure = TextAnchor.measure(ofTextCachedBy: MarkdownCacheService.currentCacheVersion)
        let position = try Phrase.place(of: "The red buoy", inChapter: 0, of: texts)
        book.readingPosition = ReadingPosition(
            chapterIndex: position.chapter, characterOffset: position.offset,
            globalCharacterOffset: content.globalOffset(chapterIndex: position.chapter, localOffset: position.offset),
            anchor: content.anchor(at: position, measuredIn: measure)
        )
        let bookmark = try Phrase.place(of: "The flood", inChapter: 1, of: texts)
        book.bookmarks = [Bookmark(
            number: 1, chapterIndex: bookmark.chapter, characterOffset: bookmark.offset,
            anchor: content.anchor(at: bookmark, measuredIn: measure)
        )]

        // The package's record says that this text is the file's, as the page reader before wrote it.
        var contentIndex = content.contentIndex.replacingFormat(.epub)
        contentIndex.textCacheFingerprint = TextCacheFingerprint(
            source: try XCTUnwrap(FileFingerprint(of: book.bookFileURL, hasher: .md5)),
            cache: try XCTUnwrap(FileFingerprint(of: cache, hasher: .md5))
        )
        book.applyContentAnalysis(contentIndex, cacheFormatVersion: MarkdownCacheService.currentCacheVersion)
        book.pageReaderVersion = "1.0.3"
        try book.saveBookInfoThrowing(contentIndex: contentIndex)
        if isDescribed {
            let descriptions = Self.pictures.map {
                PictureDescription(digest: BookPicture.digest(of: Data($0.utf8)), text: description(of: $0), createdAt: Date(timeIntervalSince1970: 0))
            }
            try PictureDescriptionStore.write(PictureDescriptionRecord(pictures: descriptions), into: package)
        }
        return book
    }

    /// What the picture named `name` is heard as once it is described.
    private func description(of name: String) -> String {
        "Image, described by the computer: \(name)"
    }

    /// The row of `book` after a launch that found it alone in the library.
    @MainActor
    private func launched(_ book: Book) async throws -> Book {
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [book])
        let finished = expectation(description: "The launch has read what it reads again")
        finished.assertForOverFulfill = false
        model.extractMissingContentCaches { finished.fulfill() }
        await fulfillment(of: [finished], timeout: 120)
        LibraryPersistenceService.flushPendingSave()
        return try XCTUnwrap(model.bookByID(book.id))
    }
}
