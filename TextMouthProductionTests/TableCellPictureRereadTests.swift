import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Books already in the library whose tables, read with commas, lost the
/// pictures that stand alone in their cells (B171), as TextMouth 0.6.9 and
/// 0.6.10 read them, and DAISY 3 books, which lost more (B194, B201, B207).
/// The next launch reads such a book's file again and moves its saved places
/// with their words. Real files, and the launch that both apps share.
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
        XCTAssertEqual(row.readingPosition.map { TextPlace(chapter: $0.chapterIndex, offset: $0.characterOffset) }, try place(of: "The flood", in: content))
        XCTAssertEqual(row.bookmarks.map { TextPlace(chapter: $0.chapterIndex, offset: $0.characterOffset) }, [try place(of: "Stow", in: content)])
        XCTAssertEqual(row.skippedHeadingIDs, [try heading("Sources", of: content).id])
        XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .daisy))
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [])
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
