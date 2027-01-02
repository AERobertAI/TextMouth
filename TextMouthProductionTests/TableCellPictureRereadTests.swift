import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthParsers

/// Books already in the library whose tables, read with commas, lost the
/// pictures that stand alone in their cells (B171), as TextMouth 0.6.9 and
/// 0.6.10 read them, or have a row that ends at a picture above its caption
/// (B195), and DAISY 3 books, which lost more (B194, B201, B207); and books
/// whose text doesn't say that a picture has no description (FR62), or gives
/// its file's name for one (FU116).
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
    /// nobody could hear it, or with the note that it has none. Every saved place is on its words,
    /// a description or a chapter later. No later launch reads the book.
    @MainActor
    func testTheNextLaunchBringsTheLostPicturesBackAndPlacesStay() async throws {
        for isDescribed in [false, true] {
            let book = try makeBook(tables: .commas, isDescribed: isDescribed)
            let context = isDescribed ? "described" : "not described"

            let row = try await launched(book)

            let content = try MarkdownCacheService.loadFromCache(for: row)
            let texts = content.chapters.map(\.text)
            let words = Self.pictures.map { isDescribed ? description(of: $0) : PictureWording.noDescription }
            XCTAssertEqual(texts, [
                "Moorings\n\nThe ferry berths twice a day.\n\n\(words[0])\n\nFigure 1\n\nThe red buoy marks the shoal.",
                words[1],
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
    /// rows. Its text shows no picture, so the next launch only raises its stamp.
    func testABookReadWithSpacesIsNotReadAgain() throws {
        var book = try makeBook(tables: nil, isDescribed: false)
        for version in ["1.0.3", "1.0.4"] {
            book.pageReaderVersion = version
            XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: book, access: .live), .writtenWithPages, version)
        }
    }

    /// A text from before the notes gains them at the next launch: at a picture
    /// without words, and at one that had its file's name for a description.
    /// The place, the bookmark, and the skipped heading, all after the
    /// picture, are on their words. No later launch reads the book.
    @MainActor
    func testTheNextLaunchNotesAPictureWithoutADescriptionAndPlacesStay() async throws {
        for (format, version) in [(BookFormat.epub, "1.0.4"), (.epub, "1.0.3"), (.daisy, "1.0.2"), (.mobi, "1.1.2"), (.mobi, "1.1.3")] {
            let picture = Self.berthPicture(in: format), note = Self.notedBerth(in: format)
            for before in ["![](<\(picture)>)", "![berth\\.png](<\(picture)>)"] {
                let (empty, text) = try makeBerthsBook(pictureInRow: false, format: format)
                XCTAssertEqual(text.components(separatedBy: note).count, 2, text)
                let old = text.replacingOccurrences(of: note, with: before)
                var book = try reading(empty, as: old, byReader: version, position: "The red buoy", bookmark: "Berth 2", skipping: "Sources")
                // Read with spaces, so that this change alone is one the text tells of.
                if ["1.0.3", "1.1.2"].contains(version) { book.tableReading = nil }
                XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: book, access: .live), .readAgain, "\(format.rawValue), \(before)")
                book.tableReading = .commas

                let row = try await launched(book)

                XCTAssertEqual(try String(contentsOf: MarkdownCacheService.cacheURL(for: row), encoding: .utf8), text)
                try assertPlaces(of: row, position: "The red buoy", bookmark: "Berth 2", skipped: "Sources")
                XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [], format.rawValue)
            }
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
            let whole = "Ferry, Berth 2, Daily\n\n\(Self.notedBerth(in: format))"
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

    /// Of a library of many books, the next launch reads again only the one
    /// whose text has a row that ends at a picture. Every other text stays as
    /// it was, and every place on its words.
    @MainActor
    func testALaunchReadsAgainOnlyTheBrokenOneOfManyBooks() async throws {
        let broken = 7
        var books: [Book] = [], texts: [String] = []
        for number in 0..<30 {
            let (empty, text) = try makeBerthsBook(pictureInRow: true, format: .epub)
            // Words of its own tell this text from what a second reading would write.
            var old = text.replacingOccurrences(of: "runs north", with: "ran north")
            if number == broken {
                old = text.replacingOccurrences(of: "Ferry, Berth 2, Daily\n\n\(Self.notedBerth(in: .epub))", with: "Ferry, ![](<berth.png>)\n\nBerth 2, Daily")
            }
            XCTAssertNotEqual(old, text)
            var book = try reading(empty, as: old, byReader: "1.0.4", position: "The red buoy", bookmark: "Berth 2", skipping: "Sources")
            if number % 3 != broken % 3 { book.tableReading = nil }
            books.append(book)
            texts.append(number == broken ? text : old)
        }
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate(books, access: .live).map(\.id), books.map(\.id))

        let rows = try await launched(books)

        XCTAssertEqual(try rows.map { try String(contentsOf: MarkdownCacheService.cacheURL(for: $0), encoding: .utf8) }, texts)
        for row in rows { try assertPlaces(of: row, position: "The red buoy", bookmark: "Berth 2", skipped: "Sources") }
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate(rows, access: .live), [])
    }

    // MARK: - Word Books

    /// The next launch writes a Word book's text anew only where its file reads
    /// otherwise now, here at a link that ran together with the words beside it
    /// (B344), and its places stay on their words. A text that holds a link and
    /// stays, and one with nothing that could change, which isn't even compared
    /// and so keeps a word of its own here, only get their stamp. No later
    /// launch reads any of them.
    @MainActor
    func testTheNextLaunchWritesAWordBookAnewOnlyWhereItsFileReadsOtherwise() async throws {
        let whole = "See [the tide tables](https://example.org/tides) here"
        let broken = "See[the tide tables](https://example.org/tides)here"
        for (hasLink, words, stored) in [(true, whole, broken), (true, whole, whole), (false, "marks", "marked")] {
            let empty = try makeEmptyBook(format: .docx, file: "moorings.docx", tables: nil)
            let tables = docxRun(" the tide tables "), link = hasLink ? "<w:hyperlink r:id=\"rId5\">\(tables)</w:hyperlink>" : tables
            let body = docxParagraph(docxRun("See") + link + docxRun("here.")) + docxParagraph(docxRun("The red buoy marks the shoal."))
                + "<w:p><w:pPr><w:outlineLvl w:val=\"1\"/></w:pPr>\(docxRun("Sources"))</w:p>" + docxParagraph(docxRun("An old almanac."))
            let file = try makeDOCXPackage(document: docxDocumentXML(body), otherParts: ["word/_rels/document.xml.rels": """
                <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId5" \
                Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink" Target="https://example.org/tides" \
                TargetMode="External"/></Relationships>
                """])
            try Data(contentsOf: file).write(to: empty.bookFileURL)
            let text = try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: empty, includesPages: true))
            XCTAssertTrue(text.contains(words), text)
            let old = text.replacingOccurrences(of: words, with: stored), isWritten = hasLink && old != text
            let book = try reading(empty, as: old, byReader: "1.5.0", position: "The red buoy", bookmark: "An old almanac", skipping: "Sources")
            let written = FileStamp(of: MarkdownCacheService.cacheURL(for: book))

            let row = try await launched(book)

            let cache = MarkdownCacheService.cacheURL(for: row)
            XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), isWritten ? text : old)
            XCTAssertEqual(FileStamp(of: cache) == written, !isWritten, words)
            try assertPlaces(of: row, position: "The red buoy", bookmark: "An old almanac", skipped: "Sources")
            XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .docx))
            XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [])
        }
    }

    // MARK: - Texts for the Pictures of a Reading Order

    /// Pictures in an EPUB's reading order were left out, without a word,
    /// though its package names a text for each (B442). Only a book that has
    /// such a text is read again, and once (B482). The place, the bookmark, and
    /// the skipped heading are on their words, with pages added before, between,
    /// and after them, in books of chosen pages and of random ones. A text
    /// changed by hand stays as it is.
    @MainActor
    func testTheNextLaunchAddsTheTextsOfPicturesAndPlacesStay() async throws {
        let log = Self.watchLog
        var generator = SeededGenerator(state: 482)
        var books: [(pictures: Set<Int>, edited: Bool)] = [([2], false), ([0, 1, 4], false), ([3, 5], false), ([2, 4], true), ([], false)]
        for _ in 1...12 {
            let count = Int.random(in: 0..<log.count, using: &generator)
            books.append((Set(log.indices.shuffled(using: &generator).prefix(count)), Bool.random(using: &generator)))
        }
        for (pictures, edited) in books {
            let empty = try makeEmptyBook(format: .epub, file: "source.epub", tables: nil)
            try watchBook(pictures: pictures, namingTexts: false).write(to: empty.bookFileURL)
            let old = try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: empty, includesPages: true))
            try watchBook(pictures: pictures, namingTexts: true).write(to: empty.bookFileURL)
            let new = try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: empty, includesPages: true))
            let context = "pictures \(pictures.sorted()), edited \(edited)"
            XCTAssertEqual(log.indices.filter { !old.contains(log[$0]) }, pictures.sorted(), context)
            XCTAssertEqual(log.filter { new.components(separatedBy: $0).count != 2 }, [], context)

            let read = log.indices.filter { !pictures.contains($0) }
            let place = try XCTUnwrap(read.randomElement(using: &generator)), marked = try XCTUnwrap(read.randomElement(using: &generator))
            let skipped = "Watch \(try XCTUnwrap(read.randomElement(using: &generator)))"
            let book = try reading(
                empty, as: old, byReader: "1.0.7", position: log[place], bookmark: log[marked], skipping: skipped, recordingEdit: edited
            )
            if !edited {
                XCTAssertEqual(
                    try LibraryViewModel.pageUpgradeCheck(of: book, access: .live), pictures.isEmpty ? .writtenWithPages : .readAgain, context
                )
            }

            let row = try await launched(book)

            XCTAssertEqual(try String(contentsOf: MarkdownCacheService.cacheURL(for: row), encoding: .utf8), edited ? old : new, context)
            try assertPlaces(of: row, position: log[place], bookmark: log[marked], skipped: skipped)
            XCTAssertEqual(row.editedText != nil, edited, context)
            XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .epub), context)
            XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [], context)
        }
    }

    /// What each page of `watchBook(pictures:namingTexts:)` says.
    private static let watchLog = [
        "The pilot marks a sandbank on her chart", "Fog hides the breakwater until noon", "Two crates of oranges go ashore",
        "A gull steals a sandwich from the clerk", "The tide gauge reads four meters", "Lanterns burn along the quay",
    ]

    /// An EPUB of those pages. The reading order has a picture in the place of
    /// each page in `pictures`, for which the package names the page with
    /// `namingTexts`, and none as an older reader took it.
    private func watchBook(pictures: Set<Int>, namingTexts: Bool) throws -> Data {
        var manifest = "", spine = "", files: [String: String] = [:]
        for (number, entry) in Self.watchLog.enumerated() {
            files["t\(number).xhtml"] = "<html><body><h1>Watch \(number)</h1><p>\(entry).</p></body></html>"
            manifest += "<item id=\"t\(number)\" href=\"t\(number).xhtml\" media-type=\"application/xhtml+xml\"/>"
            guard pictures.contains(number) else { spine += "<itemref idref=\"t\(number)\"/>"; continue }
            files["p\(number).png"] = "picture"
            manifest += "<item id=\"p\(number)\" href=\"p\(number).png\" media-type=\"image/png\"\(namingTexts ? " fallback=\"t\(number)\"" : "")/>"
            spine += "<itemref idref=\"p\(number)\"/>"
        }
        files["META-INF/container.xml"] = "<container><rootfiles><rootfile full-path=\"book.opf\"/></rootfiles></container>"
        files["book.opf"] = "<package version=\"3.0\"><metadata/><manifest>\(manifest)</manifest><spine>\(spine)</spine></package>"
        let file = try makeTemporaryZip(prefix: "WatchBook", entries: files.mapValues { Data($0.utf8) })
        defer { try? FileManager.default.removeItem(at: file) }
        return try Data(contentsOf: file)
    }

    // MARK: - Words No Longer Read

    /// Until FU146 the notes beside Japanese words were read aloud, and so
    /// were the words in place of a film, a recording, a script or a picture.
    /// The next launch takes them out of each book that has them (FU148), in
    /// books of random pages of `logPages`. Every saved place stays at its
    /// words, and one in words that are gone goes to those read next. A book
    /// without them keeps its very bytes, and so does one changed by hand.
    @MainActor
    func testTheNextLaunchTakesOutWordsNoLongerReadAndPlacesStay() async throws {
        var generator = SeededGenerator(state: 148)
        for (format, version) in Self.quietSince {
            for turn in Self.logPages.indices {
                // Each page has its turn to hold the place, beside some others.
                let others = Self.logPages.indices.filter { $0 != turn }.shuffled(using: &generator)
                let pages = ([turn] + others.prefix(Int.random(in: 0...4, using: &generator))).shuffled(using: &generator)
                let edited = turn % 4 == 2, context = "\(format.rawValue), pages \(pages), edited \(edited)"
                let (empty, old, new) = try makeLogBook(pages, format: format)
                XCTAssertEqual(old == new, pages.allSatisfy { Self.logPages[$0].gone == nil }, context)

                let place = Self.logPages[turn], marked = Self.logPages[try XCTUnwrap(pages.randomElement(using: &generator))]
                let skipped = try XCTUnwrap(pages.randomElement(using: &generator))
                let book = try reading(
                    empty, as: old, byReader: version, position: place.gone ?? place.kept, bookmark: marked.kept,
                    skipping: Self.logHeading(skipped, asBefore: true), recordingEdit: edited
                )
                if !edited {
                    XCTAssertEqual(
                        try LibraryViewModel.pageUpgradeCheck(of: book, access: .live), old == new ? .writtenWithPages : .readAgain, context
                    )
                }

                let row = try await launched(book)

                XCTAssertEqual(try String(contentsOf: MarkdownCacheService.cacheURL(for: row), encoding: .utf8), edited ? old : new, context)
                try assertPlaces(
                    of: row, position: edited ? place.gone ?? place.kept : place.next ?? place.kept, bookmark: marked.kept,
                    skipped: Self.logHeading(skipped, asBefore: edited)
                )
                XCTAssertEqual(row.editedText != nil, edited, context)
                XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: format), context)
                XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [], context)
            }
        }
    }

    /// TextMouth stopped when it had read the first book again, and had
    /// written the second one's text but not yet its record. The next start
    /// finishes the second and the third, and every place is at its words. The
    /// third, heard to its end, stays at its end, though its last words are gone.
    @MainActor
    func testAStopBetweenBooksWithWordsNoLongerReadIsTakenUp() async throws {
        let silent = try XCTUnwrap(Self.logPages.first)
        var books: [Book] = [], texts: [String] = []
        for position in [silent.kept, silent.gone, nil] {
            let (empty, old, new) = try makeLogBook([0, 4], format: .epub, ending: "<noscript>Scripts draw the last chart.</noscript>")
            XCTAssertTrue(old.hasSuffix("last chart\\."), old)
            texts.append(new)
            books.append(try reading(
                empty, as: old, byReader: "1.0.7", position: position, bookmark: "hides the", skipping: Self.logHeading(4, asBefore: true)
            ))
        }
        guard books.count == 3 else { return XCTFail("\(books.count) books in place of three") }
        books[0] = try await launched(books[0])
        XCTAssertNotNil(try MarkdownCacheService.generateReportedCacheContent(for: books[1]))
        PlaceSnapshot.forgetCopiesInUse()

        let rows = try await launched(books, everyPass: true)

        for (number, position) in [silent.kept, silent.next, nil].enumerated() {
            let row = rows[number]
            XCTAssertEqual(try String(contentsOf: MarkdownCacheService.cacheURL(for: row), encoding: .utf8), texts[number], "book \(number)")
            try assertPlaces(of: row, position: position, bookmark: "hides the", skipped: Self.logHeading(4, asBefore: false))
            XCTAssertNil(row.editedText, "book \(number)")
            XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [], "book \(number)")
        }
    }

    /// Only the words no longer read may go. A text that would lose one more
    /// sentence stays, and the log says so once: no later start asks again. A
    /// book with a password isn't looked at.
    @MainActor
    func testATextThatWouldLoseMoreAndAProtectedBookStay() async throws {
        for (format, version) in Self.quietSince {
            for isProtected in format == .epub ? [false, true] : [false] {
                let (empty, old, _) = try makeLogBook([0, 2, 6], format: format)
                let longer = old + "\n\nThe file no longer has this sentence\\."
                let book = try reading(empty, as: longer, byReader: version, position: "no longer has", bookmark: "おみ", skipping: "Watch 2")
                if isProtected {
                    try markEncrypted(["t0.xhtml"], in: book.bookFileURL)
                    XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([book], access: .live), [])
                }

                let row = try await launched(book)

                XCTAssertEqual(try String(contentsOf: MarkdownCacheService.cacheURL(for: row), encoding: .utf8), longer, format.rawValue)
                XCTAssertEqual(row.readingPosition, book.readingPosition, format.rawValue)
                XCTAssertEqual(row.bookmarks, book.bookmarks, format.rawValue)
                XCTAssertEqual(row.skippedHeadingIDs, book.skippedHeadingIDs, format.rawValue)
                XCTAssertEqual(row.pageReaderVersion, isProtected ? version : PageReaderVersions.current(for: format), format.rawValue)
                XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [], format.rawValue)
                XCTAssertEqual(debugLogLines(containing: "PAGES_LONGER_TEXT_KEPT: \(row.title);").count, isProtected ? 0 : 1, format.rawValue)
            }
        }
    }

    /// The readers that still read those words aloud, in the last release.
    private static let quietSince: [(format: BookFormat, version: String)] = [
        (.epub, "1.0.7"), (.html, "1.0.9"), (.mobi, "1.1.6"), (.daisy, "1.0.6"),
    ]

    /// Pages for books: words that every reader reads, and, where the page has
    /// them, some that are no longer read, with the words read after those.
    private static let logPages: [(html: String, kept: String, gone: String?, next: String?)] = [
        ("<p>The pilot waits at <ruby>潮見<rp>(</rp><rt>しおみ</rt><rp>)</rp></ruby> until noon.</p>", "pilot waits", "おみ", "until noon"),
        ("<p>船長は<ruby>羅針盤<rt>らしんばん</rt></ruby>を見て、<ruby>舵<rt>かじ</rt></ruby>を取る。</p>", "船長は", "しんばん", "盤を見て"),
        ("<video controls=\"\"><p>This page cannot show the tide.</p></video><p>The flood runs north.</p>", "runs north", "cannot show", "The flood"),
        ("<audio controls=\"\">The bell rings at <a href=\"https://example.org/bell_(2).mp3\">the customs house</a>.</audio>"
            + "<p>Two crates go ashore.</p>", "go ashore", "customs house", "Two crates"),
        ("<noscript>Switch scripts on for the chart.</noscript><p>Fog hides the breakwater.</p>", "hides the", "scripts on", "Fog hides"),
        ("<noscript><img src=\"bay.png\" alt=\"A chart of the bay\"/></noscript><p>Lanterns burn along the quay.</p>",
         "along the quay", "chart of the bay", "Lanterns burn"),
        ("<p>A gull steals a sandwich.</p>", "steals a", nil, nil),
        ("<p>The gauge reads four meters.</p>", "gauge reads", nil, nil),
    ]

    /// The heading of page `number`. The Japanese page's is a word with a
    /// note, which was read `asBefore` FU146.
    private static func logHeading(_ number: Int, asBefore: Bool) -> String {
        number == 1 ? "当直\(asBefore ? "とうちょく" : "")" : "Watch \(number)"
    }

    /// A library book of `pages` of `logPages` in `format`, each a chapter,
    /// and `ending` after the last. Its text isn't written yet: here are the one
    /// that a TextMouth before FU146 wrote, and the one of now. That earlier
    /// reader took these elements for any others, so they are others here.
    private func makeLogBook(_ pages: [Int], format: BookFormat, ending: String = "") throws -> (book: Book, old: String, new: String) {
        let names: [BookFormat: String] = [.html: "log.html", .mobi: "log.azw3", .daisy: "log.zip"]
        let book = try makeEmptyBook(format: format, file: names[format] ?? "log.epub", tables: nil)
        var texts: [String] = []
        for isOld in [true, false] {
            let chapters = pages.map { number in
                let heading = number == 1 ? "<ruby>当直<rt>とうちょく</rt></ruby>" : Self.logHeading(number, asBefore: isOld)
                let html = "<h1>\(heading)</h1>\(Self.logPages[number].html)\(number == pages.last ? ending : "")"
                guard isOld else { return html }
                return html.replacingOccurrences(of: "<(/?)r[tp]\\b", with: "<$1span", options: .regularExpression)
                    .replacingOccurrences(of: "<(/?)(audio|video|noscript)\\b", with: "<$1div", options: .regularExpression)
            }
            try logFile(chapters, format: format).write(to: book.bookFileURL)
            texts.append(try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: book, includesPages: true)))
        }
        return (book, try XCTUnwrap(texts.first), try XCTUnwrap(texts.last))
    }

    /// The bytes of a book in `format` whose chapters hold this markup.
    private func logFile(_ chapters: [String], format: BookFormat) throws -> Data {
        func page(_ body: String) -> String { "<html><body>\(body)</body></html>" }
        /// What `line` makes of each chapter's number.
        func each(_ line: (Int) -> String) -> String { chapters.indices.map(line).joined() }
        var files: [String: String] = [:]
        switch format {
        case .html: return Data(page(chapters.joined()).utf8)
        case .mobi: return Data(KF8Fixture(body: chapters.joined()).data())
        case .daisy:
            files["ncc.html"] = page(each { "<h1><a href=\"log.smil#p\($0)\">Part \($0)</a></h1>" })
            files["log.smil"] = "<smil><body>" + each { "<par id=\"p\($0)\"><text src=\"t\($0).html#d\"/></par>" } + "</body></smil>"
            for (number, chapter) in chapters.enumerated() { files["t\(number).html"] = page("<div id=\"d\">\(chapter)</div>") }
        default:
            files["META-INF/container.xml"] = "<container><rootfiles><rootfile full-path=\"book.opf\"/></rootfiles></container>"
            files["book.opf"] = "<package version=\"3.0\"><metadata/><manifest>"
                + each { "<item id=\"t\($0)\" href=\"t\($0).xhtml\" media-type=\"application/xhtml+xml\"/>" } + "</manifest><spine>"
                + each { "<itemref idref=\"t\($0)\"/>" } + "</spine></package>"
            for (number, chapter) in chapters.enumerated() { files["t\(number).xhtml"] = page(chapter) }
        }
        let file = try makeTemporaryZip(prefix: "LogBook", entries: files.mapValues { Data($0.utf8) })
        defer { try? FileManager.default.removeItem(at: file) }
        return try Data(contentsOf: file)
    }

    // MARK: - Markdown Footnotes

    /// Only the former reading of a note needs a new index. An example
    /// in code, an escape and a broken or missing mark give identical words.
    func testWhichMarkdownBooksNeedAnotherReading() throws {
        var book = Book(title: "Receipts", format: .markdown, filePath: "/Users/reader/bills.md", md5Hash: "m")
        let changed = try XCTUnwrap(PageReaderVersions.changeToldByText(of: book))
        for source in ["Paid.", "Paid.[^", "Paid.[^slip]", "[^slip]: A loose sheet.",
                       "\\[^slip]\n\n[^slip]: An example.", "`[^slip]`\n\n[^slip]: An example.",
                       "~~~\nPaid.[^slip]\n\n[^slip]: An example.\n~~~",
                       "[Paid.[^slip]](https://example.org)\n\n[^slip]: An example."] {
            XCTAssertFalse(changed(source), source)
        }
        XCTAssertTrue(changed("Paid.[^slip]\n\n[^slip]: A loose sheet."))
        XCTAssertTrue(changed("[^slip]: Missing"), "A short definition that used to disappear")
        book.pageReaderVersion = PageReaderVersions.current(for: book.format)
        XCTAssertNil(PageReaderVersions.changeToldByText(of: book))
    }

    /// Before the launch moves places saved without their words it must
    /// recover those words at the offsets that still counted the brackets.
    func testOlderMarkdownPlacesTakeTheirWordsBeforeTheMarksFallSilent() throws {
        let empty = try makeEmptyBook(format: .markdown, file: "tickets.md", tables: nil)
        let text = "Printed[^a] tickets required.\n\n[^a]: Bring two copies of the receipt."
        try Data(text.utf8).write(to: empty.bookFileURL)
        var book = try reading(empty, as: text, byReader: nil, position: "tickets", bookmark: "two copies")
        let places = book.relocatablePlaces
        book.readingPosition?.anchor = nil
        for index in book.bookmarks.indices { book.bookmarks[index].anchor = nil }
        guard case .captured(let words) = LibraryViewModel.readTextForAnchors(of: book, access: .live) else {
            return XCTFail("Could not read the text for the places")
        }
        XCTAssertEqual(book.adoptCapturedAnchors(words).count, 2)
        XCTAssertEqual(book.relocatablePlaces, places)
    }

    /// The older reading counts the brackets. On both apps the position
    /// beyond the mark, a bookmark inside the note and a skipped heading
    /// follow their words. Even an edited copy keeps the exact same file.
    @MainActor
    func testMarkdownNotesMovePlacesOnceWithoutRewritingTheBook() async throws {
        for (notes, edited, fingerprinted) in [(true, false, true), (true, true, true), (false, false, true),
                                               (true, false, false), (false, false, false)] {
            let empty = try makeEmptyBook(format: .markdown, file: "bills.md", tables: nil)
            let mark = notes ? "[^bill]" : "", label = notes ? "[^bill]: " : ""
            let text = "Paid in full\\.\(mark) The receipt was signed on Tuesday.\n\n"
                + "\(label)The line in the ledger says six parcels arrived on Friday.\n\n# Returns\n\nNone recorded.\n"
            let source = edited ? "The earlier draft." : text
            try Data(source.utf8).write(to: empty.bookFileURL)
            let book = try reading(empty, as: text, byReader: nil, position: "signed", bookmark: "six parcels",
                                   skipping: "Returns", recordingEdit: edited, fingerprinted: fingerprinted)
            let cache = MarkdownCacheService.cacheURL(for: book)
            let stamp = try XCTUnwrap(FileStamp(of: cache))
            let before = try BookInfo.load(from: book.tmbDirectory)
            XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: book, access: .live), notes ? .readAgain : .writtenWithPages)

            let row = try await launched(book)

            let saved = try BookInfo.load(from: row.tmbDirectory)
            XCTAssertEqual(FileStamp(of: cache), stamp)
            XCTAssertEqual(try Data(contentsOf: cache), Data(text.utf8))
            XCTAssertEqual(try Data(contentsOf: row.bookFileURL), Data(source.utf8))
            XCTAssertEqual(saved.state.editedText, before.state.editedText)
            XCTAssertEqual(row.editedText != nil, edited)
            XCTAssertNotNil(saved.contentIndex?.textCacheFingerprint)
            XCTAssertEqual(saved.contentIndex != before.contentIndex, notes || !fingerprinted)
            XCTAssertEqual(row.readingPosition?.characterOffset != book.readingPosition?.characterOffset, notes)
            XCTAssertEqual(row.bookmarks.first?.characterOffset != book.bookmarks.first?.characterOffset, notes)
            try assertPlaces(of: row, position: "signed", bookmark: "six parcels", skipped: "Returns")
            XCTAssertTrue(try BookContentAnalysisService.load(book: row).usedPersistedIndex)
            XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .markdown))
            XCTAssertEqual(saved.state.pageReaderVersion, row.pageReaderVersion)
            XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [])
        }
    }

    /// A Markdown book can have its own copy of the text before TextMouth
    /// recorded edits. An edit already taken can outlive a source change.
    /// Neither needs a new extraction to read the same words with notes.
    @MainActor
    func testMarkdownKeepsItsWordsAndPlacesWhenTheOriginalDiffersOrIsGone() async throws {
        for (notes, edited, missing) in [(false, false, false), (true, false, false), (true, true, false), (true, false, true)] {
            let empty = try makeEmptyBook(format: .markdown, file: "counterfoil.md", tables: nil)
            let mark = notes ? "[^slip]" : "", label = notes ? "[^slip]: " : ""
            let text = "Collected.\(mark) The clerk signed the copy.\n\n\(label)Deliver six parcels today.\n\n# Returns\n\nNone."
            if !missing { try Data("Earlier draft.".utf8).write(to: empty.bookFileURL) }
            let book = try reading(empty, as: text, byReader: nil, position: "signed", bookmark: "six parcels",
                                   skipping: "Returns", recordingEdit: edited, fingerprinted: edited)
            if edited { try Data("A later, longer draft.".utf8).write(to: book.bookFileURL) }
            let cache = MarkdownCacheService.cacheURL(for: book)
            let stamp = try XCTUnwrap(FileStamp(of: cache))

            let row = try await launched(book)

            XCTAssertEqual(FileStamp(of: cache), stamp)
            XCTAssertEqual(try Data(contentsOf: cache), Data(text.utf8))
            XCTAssertEqual(row.editedText, book.editedText)
            XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .markdown))
            try assertPlaces(of: row, position: "signed", bookmark: "six parcels", skipped: "Returns")
            XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [])
        }
    }

    /// A file can go back to the cloud after the initial presence check.
    /// Refusing its first digest cannot authorize replacing a legacy copy.
    func testFirstMarkdownFingerprintWaitsForTheText() throws {
        let empty = try makeEmptyBook(format: .markdown, file: "invoice.md", tables: nil)
        let text = "Receipt.[^a] Signed on Tuesday.\n\n[^a]: Shipped on time."
        try Data("Draft".utf8).write(to: empty.bookFileURL)
        let book = try reading(empty, as: text, byReader: nil, position: "Signed", bookmark: "Shipped", fingerprinted: false)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let before = try BookInfo.load(from: book.tmbDirectory)
        let access = MaintenanceFileAccess(isDataless: { _ in false }, refusesRead: { $0 == cache })
        let skips = CloudSkips(.textCacheUpdate)

        let update = LibraryViewModel.updateTextCache(
            of: book, force: false, reading: .all, access: access, skips: skips,
            held: BookTally(), unread: BookTally(), isOpenInReader: { _ in false }
        )

        XCTAssertNil(update.summary)
        XCTAssertEqual(skips.count, 1)
        XCTAssertEqual(try Data(contentsOf: cache), Data(text.utf8))
        let after = try BookInfo.load(from: book.tmbDirectory)
        XCTAssertEqual(after.contentIndex, before.contentIndex)
        XCTAssertNil(after.state.pageReaderVersion)
    }

    /// A save and the first reading of notes can arrive together. The old
    /// copy still counts the brackets. The edit can even keep the same date.
    @MainActor
    func testMarkdownSaveWhileClosedTakesTheFirstNoteStampWithItsPlaces() async throws {
        for sameDate in [true, false] {
            let empty = try makeEmptyBook(format: .markdown, file: "deposit.md", tables: nil)
            let text = "Deposit.[^receipt] The clerk signed on Tuesday.\n\n"
                + "[^receipt]: Deliver six parcels to the office today.\n\n# Returns\n\nNone."
            try Data(text.utf8).write(to: empty.bookFileURL)
            let book = try reading(empty, as: text, byReader: nil, position: "signed", bookmark: "six parcels", skipping: "Returns")
            let copy = try XCTUnwrap(BookTextEditSessions.keepOldText(Data(text.utf8), of: book))
            defer { copy.discard() }
            PlaceSnapshot.forgetCopiesInUse()
            let cache = MarkdownCacheService.cacheURL(for: book)
            let saved = try XCTUnwrap(book.textCacheFingerprint?.cache)
            let edit = Data(text.replacingOccurrences(of: "today", with: "later").utf8)
            try edit.write(to: cache, options: .atomic)
            try setModificationTime(of: cache, nanoseconds: saved.modificationTimeNanoseconds + (sameDate ? 0 : 2_000_000_000))
            XCTAssertEqual(saved.comparison(with: FileStamp(of: cache)) == .same, sameDate)

            let row = try await launched(book)

            XCTAssertEqual(try Data(contentsOf: cache), edit)
            XCTAssertEqual(row.editedText?.cacheDigest, FingerprintHasher.md5.digestOfData(edit))
            XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .markdown))
            try assertPlaces(of: row, position: "signed", bookmark: "six parcels", skipped: "Returns")
            XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [])
        }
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

    /// Every reader before the present one is behind it, for any book; the
    /// present one is not. Where nothing changed since but what a text tells of
    /// itself, the text is asked. For a book with tables read with spaces that
    /// is so of the reader before the pictures in cells (B171) too. A failure
    /// noted beside a version is tried again by the same rule.
    func testWhichReadersAreBehindAndWhichTextsAreAsked() throws {
        for (format, before, isAskedWithCommas) in [
            (BookFormat.epub, "1.0.3", false), (.epub, "1.0.4", true), (.html, "1.0.5", false), (.html, "1.0.6", true),
            (.mobi, "1.1.2", false), (.mobi, "1.1.3", true), (.daisy, "1.0.2", true), (.docx, "1.5.0", true),
            (.doc, "1.4.1", true),
        ] {
            let now = try XCTUnwrap(PageReaderVersions.current(for: format))
            for (stamp, isBehind, askedWithCommas, askedWithSpaces) in [
                (before, true, isAskedWithCommas, true), (before + "+failed", true, false, false), (before + "+failed-once", true, false, false),
                ("1.0.0", true, false, false), (now, false, false, false), (now + "+failed", false, false, false),
            ] {
                for (tables, isAsked) in [(TableReading?.some(.commas), askedWithCommas), (nil, askedWithSpaces)] {
                    let context = "\(format.rawValue), \(stamp), \(tables == nil ? "spaces" : "commas")"
                    var book = Book(title: "Moorings", format: format, filePath: "/Users/reader/Moorings", md5Hash: "", tableReading: tables)
                    book.pageReaderVersion = stamp
                    XCTAssertEqual(PageReaderVersions.isOutdated(book), isBehind, context)
                    XCTAssertEqual(PageReaderVersions.changeToldByText(of: book) != nil, isAsked, context)
                }
            }
            // A file that can't be read when only the text's format is newer is noted beside a stamp that is as good as the present one.
            let refused = Book(title: "Moorings", format: format, filePath: "/Users/reader/Moorings", md5Hash: "", pageReaderVersion: before)
            XCTAssertEqual(PageReaderVersions.refusalStamp(for: refused), now + "+failed", format.rawValue)
        }
    }

    /// Which texts are read again: one with a picture that lacks a note, a
    /// row that ended at a picture, or a numbered list, whose numbers may be
    /// others in its book (FU113). Any other is only stamped. A Word book is
    /// compared with its file where its text has a link, a numbered list, a
    /// table, or a mark without words (B344, B345).
    func testWhatATextTellsOfItself() throws {
        let document = Book(title: "Moorings", format: .docx, filePath: "/Users/reader/Moorings", md5Hash: "", pageReaderVersion: "1.5.0")
        let mayChange = try XCTUnwrap(PageReaderVersions.changeToldByText(of: document))
        for (markdown, expected) in [
            ("# Moorings\n\n- An item\n\n1\\. A paragraph \\(4\\) \\| here\n\n![Pier](<>)\n\n---", false), ("See [the pier](https://example.org/pier)", true),
            ("[![Pier](<>)](https://example.org/pier)", true), ("Words\n\n- An item\n    4) Fourth", true), ("Words\n\n| Pier | Berth |", true),
            ("Words\n\n##\nMoorings", true), ("Words\n\n-\nAn item", true),
        ] {
            XCTAssertEqual(mayChange(markdown), expected, markdown)
        }
        for (format, before) in [(BookFormat.epub, "1.0.4"), (.html, "1.0.6"), (.mobi, "1.1.3"), (.daisy, "1.0.2")] {
            let path = format == .daisy ? try daisyFile() : "/Users/reader/Moorings"
            let book = Book(title: "Moorings", format: format, filePath: path, md5Hash: "", pageReaderVersion: before)
            let isChanged = try XCTUnwrap(PageReaderVersions.changeToldByText(of: book), format.rawValue)
            for (markdown, expected) in [
                ("Words.\n\n- An item\n\n1\\. A paragraph\n\n11. Eleven", false), ("![Pier](<p.png>)", false),
                ("![](<p.png>)", true), ("Words.\n\n1. First\n2. Second", true), ("- An item\n  1. First", true), ("> 1. Quoted", true),
            ] {
                XCTAssertEqual(isChanged(markdown), expected, "\(format.rawValue): \(markdown)")
            }
        }
    }

    /// The old reader recorded a list's numbers, but only the source can
    /// say which were letters or Roman numerals, and one that can't be looked
    /// through, as here, may have them. A plain book needs no read, unless it
    /// may be a DAISY 2.02 book, whose words can be split (B365).
    func testListsBeginningAboveOneCanHaveLettersToo() throws {
        for (format, version) in [(BookFormat.epub, "1.0.5"), (.html, "1.0.7"), (.mobi, "1.1.4"), (.daisy, "1.0.3"), (.slides, "1.1.0")] {
            let book = Book(title: "Talk", format: format, filePath: "/Users/reader/Talk.pptx", md5Hash: "m", pageReaderVersion: version)
            let changed = try XCTUnwrap(PageReaderVersions.changeToldByText(of: book), format.rawValue)
            XCTAssertTrue(changed("# Text\n\n> 4. The fourth"), format.rawValue)
            XCTAssertTrue(changed("- Item\n  20) A part"), format.rawValue)
            XCTAssertEqual(
                changed("A note\n\n4\\. Plain\n\n- Item\n\n1234567890. No list\n\n5.No list"), format == .daisy, format.rawValue
            )
        }
    }

    /// An EPUB with numbered lists is read again only if its file letters
    /// one, in either encoding that EPUB allows. Few do, so any other is
    /// only stamped.
    func testOnlyAFileThatLettersAListIsReadAgainForIt() throws {
        for (list, encoding, isReadAgain) in [
            ("<ol type=\"a\"><li>Rope</li></ol>", String.Encoding.utf8, true), ("<ol type=\"a\"><li>Rope</li></ol>", .utf16, true),
            ("<ol class=\"kit\"\n type = 'I' start=\"4\"><li>Rope</li></ol>", .utf8, true), ("<OL TYPE=i><LI>Rope</LI></OL>", .utf8, true),
            ("<ol type=\"Arabic\"><li>Rope</li></ol>", .utf8, false), ("<ol><li>Rope</li></ol>", .utf16, false),
            ("<ol type=\"1\"><li>Rope <a type=\"a\">coil</a></li></ol>", .utf8, false),
        ] {
            let empty = try makeEmptyBook(format: .epub, file: "source.epub", tables: nil)
            let file = try PictureBookFixtures.makeEPUB(
                documents: [(path: "text.xhtml", body: "<h1>Gear</h1><p>Take both.</p>")],
                files: [(path: "list.xhtml", data: try XCTUnwrap("<html><body>\(list)</body></html>".data(using: encoding)))], addingWords: false
            )
            defer { try? FileManager.default.removeItem(at: file) }
            try FileManager.default.copyItem(at: file, to: empty.bookFileURL)
            let old = "# Gear\n\nTake both\\.\n\n1. Rope"
            let saved = try reading(empty, as: old, byReader: "1.0.5", position: "Take", bookmark: "Rope")
            XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: saved, access: .live), isReadAgain ? .readAgain : .writtenWithPages, list)
        }
    }

    /// A stored `.doc` book at 1.4.1 with a numbered list is read again for B378 so its list keeps
    /// its own starting number while saved places stay on their words; one without numbered lists
    /// is only stamped to 1.4.2 without reopening the file.
    @MainActor
    func testDocListStartUpgradeOnlyRereadsBooksWithNumberedLists() async throws {
        let withList = try ExportDocumentWalker.document(
            fromMarkdown: "Intro.\n\n5. Five\n6. Six", book: ExportBookDetails(title: "Steps")
        )
        let listBook = try makeEmptyBook(format: .doc, file: "steps.doc", tables: nil)
        try WordDocExportWriter.wordData(of: withList).write(to: listBook.bookFileURL)
        let oldListCache = "<!-- page: 1 -->\n\nIntro\\.\n\n1. Five\n2. Six"
        let savedList = try reading(listBook, as: oldListCache, byReader: "1.4.1", position: "Six", bookmark: "Five")
        XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: savedList, access: .live), .readAgain)
        let upgraded = try await launched(savedList)
        XCTAssertEqual(upgraded.pageReaderVersion, PageReaderVersions.current(for: .doc))
        let refreshed = try String(contentsOf: MarkdownCacheService.cacheURL(for: upgraded), encoding: .utf8)
        XCTAssertTrue(refreshed.contains("5. Five\n6. Six"), refreshed)

        let plain = try ExportDocumentWalker.document(
            fromMarkdown: "Harbour notes.\n\n- Anchor\n- Buoy", book: ExportBookDetails(title: "Notes")
        )
        let plainBook = try makeEmptyBook(format: .doc, file: "notes.doc", tables: nil)
        try WordDocExportWriter.wordData(of: plain).write(to: plainBook.bookFileURL)
        let plainCache = "<!-- page: 1 -->\n\nHarbour notes\\.\n\n- Anchor\n- Buoy"
        let savedPlain = try reading(plainBook, as: plainCache, byReader: "1.4.1", position: "Anchor", bookmark: "Buoy")
        XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: savedPlain, access: .live), .writtenWithPages)
    }

    /// Only an old text that may hold such a space goes back to the file.
    /// In an EPUB and a DAISY 3 book (B360) the next paragraph's saved places
    /// follow its words.
    @MainActor
    func testAChineseSourceBreakNeedsTheFileAndKeepsThePlacesAfterIt() async throws {
        for (format, version) in [(BookFormat.epub, "1.0.5"), (.html, "1.0.7"), (.mobi, "1.1.4"), (.daisy, "1.0.3")] {
            let path = format == .daisy ? try daisyFile() : "/Users/reader/Ferry"
            let book = Book(title: "Ferry", format: format, filePath: path, md5Hash: "m", pageReaderVersion: version)
            let change = try XCTUnwrap(PageReaderVersions.changeToldByText(of: book))
            XCTAssertTrue(change("停 车场"), format.rawValue)
            XCTAssertTrue(change("出 *発*"), format.rawValue)
            XCTAssertFalse(change("出発\n\n停車場"), format.rawValue)
            XCTAssertFalse(change("도서관 앞에서"), format.rawValue)
        }
        let body = "<h1>Arrival</h1><p>停\n车场。</p><p>One ticket at the desk.</p>"
        let epub = try PictureBookFixtures.makeEPUB(documents: [(path: "text.xhtml", body: body)], files: [], addingWords: false)
        defer { try? FileManager.default.removeItem(at: epub) }
        let dtbook = Data("<dtbook><book><bodymatter><level1>\(body)</level1></bodymatter></book></dtbook>".utf8)
        for (format, name, version, file) in [
            (BookFormat.epub, "source.epub", "1.0.5", try Data(contentsOf: epub)), (.daisy, "source.xml", "1.0.3", dtbook),
        ] {
            let empty = try makeEmptyBook(format: format, file: name, tables: nil)
            try file.write(to: empty.bookFileURL)
            let new = try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: empty, includesPages: true))
            XCTAssertTrue(new.contains("停车场"), name)
            let old = new.replacingOccurrences(of: "停车场", with: "停 车场")
            let saved = try reading(empty, as: old, byReader: version, position: "ticket", bookmark: "desk", skipping: "Arrival")
            let row = try await launched(saved)
            XCTAssertEqual(try String(contentsOf: MarkdownCacheService.cacheURL(for: row), encoding: .utf8), new, name)
            try assertPlaces(of: row, position: "ticket", bookmark: "desk", skipped: "Arrival")
        }
    }

    /// The two old texts have exactly the same space. Only one was put
    /// there by the printer (B365). Check a direct update and one that
    /// skipped earlier versions, then find the places after the split. While
    /// the book's volume is away, nothing says that its words were whole.
    @MainActor
    func testOnlyAPrintedSpaceMakesADAISYBookReadAgain() async throws {
        for space in ["", " "] {
            let file = try makeTemporaryZip(prefix: "DAISYSplitWord", entries: [
                "ncc.htm": #"<html><body><h1><a href="p.smil#r">Trip</a></h1></body></html>"#,
                "p.smil": #"<smil><body><par id="r"><text src="text.html#d"/></par></body></smil>"#,
                "text.html": """
                <html><body><div id="d"><h1>Arrival</h1>T\(space)<span>he</span> ferry was late.
                Please take a ticket at the desk before boarding.</div></body></html>
                """,
            ].mapValues { Data($0.utf8) })
            defer { try? FileManager.default.removeItem(at: file) }
            let empty = try makeEmptyBook(format: .daisy, file: "trip.zip", tables: nil)
            try FileManager.default.copyItem(at: file, to: empty.bookFileURL)
            let old = try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: empty, includesPages: false))
            XCTAssertTrue(old.contains("T he ferry"))
            var book = try reading(empty, as: old, byReader: "1.0.4", position: "ticket", bookmark: "desk", skipping: "Arrival")
            for version in ["1.0.2", "1.0.3", "1.0.4"] {
                book.pageReaderVersion = version
                XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: book, access: .live), space.isEmpty ? .readAgain : .writtenWithPages, version)
            }
            let away = book.bookFileURL.appendingPathExtension("away")
            try FileManager.default.moveItem(at: book.bookFileURL, to: away)
            XCTAssertThrowsError(try LibraryViewModel.pageUpgradeCheck(of: book, access: .live))
            try FileManager.default.moveItem(at: away, to: book.bookFileURL)
            let row = try await launched(book)
            let expected = old.replacingOccurrences(of: "T he", with: "T\(space)he")
            XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: row)), Data(expected.utf8))
            try assertPlaces(of: row, position: "ticket", bookmark: "desk", skipped: "Arrival")
            XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .daisy))
            XCTAssertFalse(PageReaderVersions.isDueForPages(row))
        }
    }

    /// The same old space before a page can be the writer's own. Only
    /// the other book gets new text. Its bookmark moves with the words.
    @MainActor
    func testOnlyASpaceSuppliedByThePageNeedsNewText() async throws {
        for space in ["", " "] {
            let body = """
            <dtbook><book><bodymatter><level1><h1>Arrival</h1>
            <p>停\(space)<pagenum>12</pagenum>车场。</p>
            <p>One ticket at the desk before boarding.</p></level1></bodymatter></book></dtbook>
            """
            let empty = try makeEmptyBook(format: .daisy, file: "trip.xml", tables: nil)
            try Data(body.utf8).write(to: empty.bookFileURL)
            let current = try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: empty, includesPages: true))
            XCTAssertTrue(current.contains("停\(space)<!-- page: 12 -->车场。"), current)
            let old = current.replacingOccurrences(of: "停<!--", with: "停 <!--")
            let saved = try reading(empty, as: old, byReader: "1.0.4", position: "ticket", bookmark: "desk", skipping: "Arrival")
            XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: saved, access: .live), space.isEmpty ? .readAgain : .writtenWithPages)
            let row = try await launched(saved)
            XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: row)), Data(current.utf8))
            try assertPlaces(of: row, position: "ticket", bookmark: "desk", skipped: "Arrival")
            XCTAssertFalse(PageReaderVersions.isDueForPages(row))
        }
    }

    /// The first article finder always read this page whole. Its 1,200
    /// paragraphs alone cost more than the old million sibling steps.
    /// Nothing in the words stored for it tells where the article ends.
    @MainActor
    func testOnlyTheFirstArticleReaderNeedsThePageAgainForFU23() async throws {
        var book = try makeEmptyBook(format: .html, file: "log.html", tables: nil)
        let paragraphs = (1...1_200).map { "<p>Entry \($0) in the harbour log records an arrival at the east pier.</p>" }.joined()
        let html = """
            <html><head><title>Ferry records</title></head><body>
            <aside class="sidebar"><p>Other reports</p></aside>
            <article><h2>Arrivals</h2>\(paragraphs)</article></body></html>
            """
        try Data(html.utf8).write(to: book.bookFileURL)
        let whole = try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: book, includesPages: true))
        XCTAssertTrue(whole.contains("Other reports"))
        book.htmlReading = .article
        let saved = try reading(book, as: whole, byReader: "1.0.5", position: "Entry 501", bookmark: "Entry 802", skipping: "Arrivals")
        XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: saved, access: .live), .readAgain)
        let row = try await launched(saved)
        let text = try String(contentsOf: MarkdownCacheService.cacheURL(for: row), encoding: .utf8)
        XCTAssertFalse(text.contains("Other reports"))
        XCTAssertTrue(text.contains("Entry 1200"))
        try assertPlaces(of: row, position: "Entry 501", bookmark: "Entry 802", skipped: "Arrivals")
        XCTAssertFalse(PageReaderVersions.isDueForPages(row))

        // The later stamps and the whole-page choice keep the usual
        // text check. No list, picture or line end here needs the file.
        for (version, choice) in [("1.0.5", HTMLReading.wholePage), ("1.0.6", .article), ("1.0.7", .article)] {
            book.pageReaderVersion = version
            book.htmlReading = choice
            let change = try XCTUnwrap(PageReaderVersions.changeToldByText(of: book))
            XCTAssertFalse(change(whole), version)
        }
    }

    /// Three old library copies have the same cached words. Only the
    /// unedited source containing a formula gains the fraction bar and
    /// the marker. Its places and the bookmark's note follow their words.
    @MainActor
    func testEquationUpgradeKeepsWordsNotesAndEdits() async throws {
        let fraction = "<math><mfrac><mi>a</mi><mi>b</mi></mfrac></math>"
        let note = "Check the dimensions."
        for (formula, edited) in [(true, false), (false, false), (true, true)] {
            let empty = try makeEmptyBook(format: .html, file: "source.html", tables: nil)
            // The previous reader put the bare letters side by side.
            let before = "<html><body><h1>Units</h1><p>Ratio ab.</p><p>Compare the measurements with the drawing first.</p></body></html>"
            try Data(before.utf8).write(to: empty.bookFileURL)
            let old = try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: empty, includesPages: true))
            let source = before.replacingOccurrences(of: "ab.", with: (formula ? fraction : "ab<!-- \(fraction) -->") + ".")
            try Data(source.utf8).write(to: empty.bookFileURL)
            let saved = try reading(
                empty, as: old, byReader: "1.0.8", position: "measurements", bookmark: "drawing", skipping: "Units",
                note: note, recordingEdit: edited
            )
            if !edited {
                XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: saved, access: .live), formula ? .readAgain : .writtenWithPages)
            }
            let row = try await launched(saved)
            let bytes = try Data(contentsOf: MarkdownCacheService.cacheURL(for: row))
            let text = try XCTUnwrap(ContentMarkdown.exactText(of: bytes))
            let index = try XCTUnwrap(BookInfo.load(from: row.tmbDirectory).contentIndex)
            let files = try XCTUnwrap(index.textCacheFingerprint)
            XCTAssertEqual(files.cache.digest, FingerprintHasher.md5.digestOfData(bytes))
            XCTAssertEqual(files.source.digest, FingerprintHasher.md5.digestOfData(Data(source.utf8)))
            XCTAssertEqual(row.textCacheFingerprint, files)
            let content = try MarkdownCacheService.loadFromCache(for: row)
            XCTAssertEqual(index.totalWordCount, content.contentIndex.totalWordCount)
            XCTAssertEqual(index.totalCharacterCount, content.contentIndex.totalCharacterCount)
            if !edited {
                // The comparison that distinguishes an edit from a fresh write.
                XCTAssertEqual(try MarkdownCacheService.extractedText(for: row, includesPages: true)?.bytes, bytes)
            }
            if formula && !edited {
                XCTAssertTrue(text.contains("b<!-- math: 1 -->"))
                XCTAssertTrue(text.contains("\n\n<!-- math 1: PG1hdGg"))
                XCTAssertTrue(content.chapters.contains { $0.text.contains("Ratio a/b.") })
                XCTAssertNotEqual(row.readingPosition?.characterOffset, saved.readingPosition?.characterOffset)
            } else {
                XCTAssertEqual(text, old)
            }
            XCTAssertEqual(row.editedText != nil, edited)
            XCTAssertEqual(row.bookmarks.first?.label, note)
            try assertPlaces(of: row, position: "measurements", bookmark: "drawing", skipped: "Units")
            XCTAssertFalse(PageReaderVersions.isDueForPages(row))
            XCTAssertNil(PageReaderVersions.changeToldByText(of: row))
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

    /// The address of `berths`'s picture in `format`: a Kindle book names a
    /// picture by its number.
    private static func berthPicture(in format: BookFormat) -> String {
        format == .mobi ? "kindle:embed:0001?mime=image/png" : "berth.png"
    }

    /// That picture as the text of `format` has it, with the note that it has
    /// no description.
    private static func notedBerth(in format: BookFormat) -> String {
        PictureMarkdown.notingUndescribed(
            "![](<\(berthPicture(in: format))>)", words: PictureWording.noDescription(ofPictures:)
        ).markdown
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

    /// The path of a DAISY 3 book's file, which says that no DAISY 2.02 page
    /// can have split its words (B365).
    private func daisyFile() throws -> String {
        let file = try makeSandboxDirectory("DAISYText").appendingPathComponent("moorings.xml")
        try Data(Self.daisyBook.utf8).write(to: file)
        return file.path
    }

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

    /// Asserts that the saved places of `row` are at these words of its
    /// text, a nil `position` at its end.
    private func assertPlaces(of row: Book, position: String?, bookmark: String, skipped: String, line: UInt = #line) throws {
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
    /// the words `position` (nil: at its end) and a bookmark at `bookmark`, the
    /// heading `skipped` is skipped, and its record says that the text is the
    /// file's.
    private func reading(
        _ book: Book, as text: String, byReader version: String?, position: String?, bookmark: String,
        skipping skipped: String? = nil, note: String = "", recordingEdit: Bool = false, fingerprinted: Bool = true
    ) throws -> Book {
        var book = book
        let cache = MarkdownCacheService.cacheURL(for: book)
        try Data(text.utf8).write(to: cache)

        // An unstamped Markdown book's places predate silent footnote marks.
        let content: DocumentContent
        if book.format == .markdown && version == nil {
            content = ContentMarkdown.parseMultiChapterMarkdown(text, bookTitle: book.title, bookAuthor: book.author, readsFootnotes: false)
        } else {
            content = try MarkdownCacheService.loadFromCache(for: book)
        }
        let measure = TextAnchor.measure(ofTextCachedBy: MarkdownCacheService.currentCacheVersion)
        let position = try place(of: position, in: content)
        book.readingPosition = ReadingPosition(
            chapterIndex: position.chapter, characterOffset: position.offset,
            globalCharacterOffset: content.globalOffset(chapterIndex: position.chapter, localOffset: position.offset),
            anchor: content.anchor(at: position, measuredIn: measure)
        )
        let bookmark = try place(of: bookmark, in: content)
        book.bookmarks = [Bookmark(
            number: 1, chapterIndex: bookmark.chapter, characterOffset: bookmark.offset, label: note,
            anchor: content.anchor(at: bookmark, measuredIn: measure)
        )]
        if let skipped {
            let passed = try heading(skipped, of: content)
            let start = TextPlace(chapter: passed.chapterIndex, offset: passed.characterOffset)
            book.setSkippedHeadings([SkippedHeading(passed, anchor: content.anchor(at: start, measuredIn: measure))])
        }

        // The package's record says that this text is the file's, as that page reader wrote it.
        var contentIndex = content.contentIndex.replacingFormat(book.format)
        if fingerprinted {
            contentIndex.textCacheFingerprint = TextCacheFingerprint(
                source: try XCTUnwrap(FileFingerprint(of: book.bookFileURL, hasher: .md5)),
                cache: try XCTUnwrap(FileFingerprint(of: cache, hasher: .md5))
            )
        }
        book.applyContentAnalysis(contentIndex, cacheFormatVersion: MarkdownCacheService.currentCacheVersion)
        book.pageReaderVersion = version
        if recordingEdit {
            let digest = try XCTUnwrap(contentIndex.textCacheFingerprint?.cache.digest)
            book.editedText = EditedText(cacheDigest: digest, takenAt: Date())
        }
        try book.saveBookInfoThrowing(contentIndex: contentIndex)
        return book
    }

    /// Where `phrase` first begins in the text of `content`; nil is its end.
    private func place(of phrase: String?, in content: DocumentContent) throws -> TextPlace {
        let texts = content.chapters.map(\.text)
        guard let phrase else { return TextPlace(chapter: texts.count - 1, offset: try XCTUnwrap(texts.last).utf16.count) }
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
        let books = try await launched([book])
        return try XCTUnwrap(books.first)
    }

    /// The rows of `books` after a launch that found them in the library. With
    /// `everyPass` it runs all of a launch's passes over texts and places, the
    /// first of which finishes what a stop left, and else only the new readings.
    @MainActor
    private func launched(_ books: [Book], everyPass: Bool = false) async throws -> [Book] {
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: books)
        let finished = expectation(description: "The launch has read what it reads again")
        finished.assertForOverFulfill = false
        if everyPass {
            model.updateContentCachesAndStatistics { finished.fulfill() }
        } else {
            model.extractMissingContentCaches { finished.fulfill() }
        }
        await fulfillment(of: [finished], timeout: 120)
        LibraryPersistenceService.flushPendingSave()
        return try books.map { try XCTUnwrap(model.bookByID($0.id)) }
    }
}
