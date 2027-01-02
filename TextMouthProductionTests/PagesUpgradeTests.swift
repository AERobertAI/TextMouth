import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// Books that were read before their format had pages gain them at the next
/// launch (PG09, `PageReaderVersions`): every EPUB, HTML, PDF, Word, DAISY,
/// braille, and plain text book whose content.md was written by no page reader, or an older
/// one, is read again, with the saved places, bookmarks, and skipped
/// headings moved onto the same words. A book whose text an edit record
/// names is left as it is, without pages, and its row is stamped so that the
/// check runs once (`PAGES_SKIPPED_CHANGED_TEXT: <title>`); a book whose text
/// differs from its file's but no record names is read again once a copy of
/// that text is kept beside it (`PAGES_REPLACED_TEXT`).
///
/// Every book here is imported from a copy of a sample, then put back into
/// the state before pages: content.md as the book's file gives it without
/// page markers, committed to a record that names no page reader. The V05
/// tests put it into the state an earlier page reader left instead, or a
/// stamp noting a failure: content.md as that reader wrote it, committed to
/// a record that names it.
///
/// The app ships with the re-read switched on since PG16 made it safe
/// (`PageReaderVersions.launchRereadIsOn`), and every test runs it so, as
/// the app does; one test switches it off and finds no book read again,
/// and each test leaves the switch as the app has it.
@MainActor
final class PagesUpgradeTests: XCTestCase {
    override func tearDown() async throws {
        PageReaderVersions._setLaunchRereadForTesting(PageReaderVersions.launchRereadIsOn)
    }

    // MARK: - The Versions

    /// OnDiskContractTests pins each version. Here each format with pages
    /// must need a first reading and accept its current stamp thereafter.
    func testOnlyTheFormatsWithPagesHaveAPageReader() {
        // Pictures of pages and comic book archives (FMT34) have their pages from their first reading.
        let withPages: Set<BookFormat> = [
            .epub, .html, .pdf, .docx, .daisy, .rtf, .rtfd, .doc, .odt, .wordml, .braille, .txt, .kfx, .mobi, .picture, .comic,
            // A slide deck's slides are its pages from its first reading (FMT33, FMT36).
            .slides,
            // A Keynote presentation's slides are its pages (FR63).
            .iworkKeynote,
            // Pages and Numbers documents and sheets have no pages; their version has them read again (FU16, B258).
            .iworkPages, .iworkNumbers, .spreadsheet,
            // Markdown's first version distinguishes old places across footnotes (FMT66).
            .markdown,
        ]
        for format in BookFormat.allCases {
            let current = PageReaderVersions.current(for: format)
            XCTAssertEqual(current != nil, withPages.contains(format), format.rawValue)
            XCTAssertEqual(PageReaderVersions.isOutdated(format: format, stored: nil, tables: nil),
                           withPages.contains(format), format.rawValue)
            XCTAssertFalse(PageReaderVersions.isOutdated(format: format, stored: current, tables: nil), format.rawValue)
        }
    }

    /// Plain text 1.1.0 kept every source line. An already marked heading
    /// needs no work, while even a colon escaped by the cache can start a title.
    func testOnlyUnmarkedNumberedChaptersNeedThePlainTextFile() throws {
        let book = Book(title: "Ferry", format: .txt, filePath: "/Users/reader/Ferry.txt", md5Hash: "m", pageReaderVersion: "1.1.0")
        let change = try XCTUnwrap(PageReaderVersions.changeToldByText(of: book))
        for text in ["第一章", "前文\n第2話\n本文", "제 3 장", "第4章\\: Stop", "第一章<!-- page: 2 -->"] {
            XCTAssertTrue(change(text), text)
        }
        for text in ["Books", "## 第一章", "前文\n第一章里说过。", "제2장에서는", "下一章"] {
            XCTAssertFalse(change(text), text)
        }
    }

    /// Only a bullet in a legacy PowerPoint file might stand for a number.
    func testLegacyPowerPointNumbersOnlyRevisitDecksWithBullets() throws {
        for ext in ["ppt", "PPS", "pot", "odp"] {
            let book = Book(title: "Talk", format: .slides, filePath: "/Users/reader/Talk.\(ext)", md5Hash: "m", pageReaderVersion: "1.1.0")
            let changed = try XCTUnwrap(PageReaderVersions.changeToldByText(of: book))
            XCTAssertEqual(changed("# Start\n\n  - An item"), ext != "odp", ext)
            XCTAssertFalse(changed("# Start\n\nLine - text"), ext)
        }
    }

    /// In a sheet without hidden groups the old writer's Latin digits
    /// warrant a new reading only in a region that writes other digits.
    func testOnlySheetsThatCanHaveDifferentDigitsNeedTheirFiles() throws {
        let sheet = try makeODSPackage(content: odsContentXML(odsTable("Prices", odsRow(odsCell("Total")))))
        for format in [BookFormat.spreadsheet, .iworkNumbers, .iworkPages, .iworkKeynote] {
            let path = format == .spreadsheet ? sheet.path : "/Users/reader/Prices"
            let book = Book(title: "Prices", format: format, filePath: path, md5Hash: "m", pageReaderVersion: "1.1.0")
            try InterfaceLanguage.withScope(language: "fa", region: "US") {
                let changed = try XCTUnwrap(PageReaderVersions.changeToldByText(of: book))
                XCTAssertFalse(changed("Total, 29"))
                if format == .spreadsheet {
                    XCTAssertTrue(PageReaderVersions.isOutdated(book), "The old text cannot say if a group was hidden.")
                } else {
                    XCTAssertTrue(changed(PictureMarkdown.image("Port Description générée automatiquement.", source: "")))
                }
            }
            try InterfaceLanguage.withScope(language: "fa", region: "IR") {
                XCTAssertTrue(PageReaderVersions.isOutdated(book))
                let changed = try XCTUnwrap(PageReaderVersions.changeToldByText(of: book))
                XCTAssertTrue(changed("# Sheet 1\n\nTotal, 29"))
                XCTAssertFalse(changed("# Sheet 1\n\nTotal, ۲۹"))
            }
        }
    }

    /// The text of an OpenDocument book can't say whether a table hid a row or
    /// a column, so its file is asked once, and only one that did is read again
    /// (B506).
    func testOnlyOpenDocumentTextsThatHideCellsAreReadAgain() throws {
        for (isHidden, attribute) in [(false, ""), (true, #"table:visibility="collapse""#)] {
            let cells = "<table:table><table:table-row \(attribute)><table:table-cell><text:p>Cost</text:p></table:table-cell></table:table-row></table:table>"
            let file = try makeODT(body: cells + "<text:p>Finished length</text:p>")
            for stamp in ["1.3.0", "1.3.1", "1.3.2"] {
                let book = Book(title: "Stock", format: .odt, filePath: file.path, md5Hash: "m", pageReaderVersion: stamp)
                XCTAssertTrue(PageReaderVersions.isOutdated(book))
                XCTAssertEqual(try XCTUnwrap(PageReaderVersions.changeToldByText(of: book))("Cost\n\nFinished length"), isHidden, stamp)
            }
        }
    }

    /// The words must be part of a picture and end its description.
    /// Neither the same words in prose nor another picture is a reason
    /// to open a file again for Office's automatic descriptions.
    func testOnlyOfficeNotesInPicturesRequireTheSource() throws {
        let note = "Description générée automatiquement."
        for (format, stamp) in [
            (BookFormat.docx, "1.5.0"), (.docx, "1.6.0"), (.doc, "1.4.0"), (.wordml, "1.4.0"),
            (.rtfd, "1.5.0"), (.rtf, "1.4.0"), (.odt, "1.3.0"), (.slides, "1.1.0"),
        ] {
            let book = Book(title: "Port", format: format, filePath: "/Users/reader/Port", md5Hash: "m", pageReaderVersion: stamp)
            let changed = try XCTUnwrap(PageReaderVersions.changeToldByText(of: book), format.rawValue)
            XCTAssertTrue(changed(PictureMarkdown.image("Quai " + note, source: "")))
            XCTAssertFalse(changed(note + "\n\n" + PictureMarkdown.image("Quai", source: "")))
            XCTAssertFalse(changed(PictureMarkdown.image(note + " Suite", source: "")))
        }
    }

    /// A Word 97-2003 book at 1.4.1 only needs its file again for B378 when its stored text holds
    /// a numbered list; one at 1.4.0 needs it for either a localized Office note or a numbered list;
    /// an older stamp rereads unconditionally.
    func testOnlyDocBooksWithNumberedListsNeedTheirFilesForB378() throws {
        let note = "Description générée automatiquement."
        let at141 = Book(title: "Harbour", format: .doc, filePath: "/Users/reader/Harbour.doc", md5Hash: "m", pageReaderVersion: "1.4.1")
        let change141 = try XCTUnwrap(PageReaderVersions.changeToldByText(of: at141))
        XCTAssertTrue(change141("Intro\n\n1. First\n2. Second"))
        XCTAssertTrue(change141("- Outer\n  1. Inner"))
        XCTAssertFalse(change141("Plain prose\n\n- Bullet\n\n1\\. Literal"))
        XCTAssertFalse(change141(PictureMarkdown.image("Quai " + note, source: "")))

        let at140 = Book(title: "Harbour", format: .doc, filePath: "/Users/reader/Harbour.doc", md5Hash: "m", pageReaderVersion: "1.4.0")
        let change140 = try XCTUnwrap(PageReaderVersions.changeToldByText(of: at140))
        XCTAssertTrue(change140("1. First"))
        XCTAssertTrue(change140(PictureMarkdown.image("Quai " + note, source: "")))
        XCTAssertFalse(change140("Plain prose\n\n- Bullet"))

        let older = Book(title: "Harbour", format: .doc, filePath: "/Users/reader/Harbour.doc", md5Hash: "m", pageReaderVersion: "1.3.0")
        XCTAssertTrue(PageReaderVersions.isOutdated(older))
        XCTAssertNil(PageReaderVersions.changeToldByText(of: older))

        let current = Book(title: "Harbour", format: .doc, filePath: "/Users/reader/Harbour.doc", md5Hash: "m", pageReaderVersion: "1.4.2")
        XCTAssertFalse(PageReaderVersions.isOutdated(current))
        XCTAssertNil(PageReaderVersions.changeToldByText(of: current))
    }

    /// A book is outdated when its format has a page reader and the book
    /// recorded none or an older one; never for a format without pages.
    func testABookIsOutdatedOnlyWhenItsFormatHasANewerPageReader() {
        // Only printed text is due at 1.1.1. The 1.0.0 offer stays the
        // listener's choice (FU98). An exhausted retry stays exhausted.
        let pdf = Book(title: "Outdated", format: .pdf, filePath: "/tmp/outdated.pdf", md5Hash: "m", folderPath: "")
        XCTAssertTrue(PageReaderVersions.isOutdated(pdf), "no page reader recorded")
        for (stored, outdated) in [
            ("0.9.0", true), ("1.0.0", false), ("1.1.0", true), ("1.1.0+failed", false), ("1.1.0+unread-kept", false),
            ("1.1.0+failed-once", true), ("1.1.0+pages-unread", true), ("1.1.1", false), ("1.2.0", false), ("", true),
        ] {
            var book = pdf
            book.pageReaderVersion = stored
            XCTAssertEqual(PageReaderVersions.isOutdated(book), outdated, "stored \"\(stored)\"")
        }
        for previous in ["1.1.0+failed-once", "1.1.0+pages-unread"] {
            XCTAssertEqual(PageReaderVersions.stamp(for: .pdf, pageRunFailed: true, previous: previous), "1.1.1+failed")
        }
        // An EPUB's is 1.0.8. Its text, the markup of its pages and its package
        // tell whether versions 1.0.3 to 1.0.7 need a new reading or just the new stamp.
        let epub = Book(title: "Outdated", format: .epub, filePath: "/tmp/outdated.epub", md5Hash: "m", folderPath: "")
        XCTAssertTrue(PageReaderVersions.isOutdated(epub), "no page reader recorded")
        for (stored, outdated) in [
            ("0.9.0", true), ("1", true), ("1.0.0", true), ("1.0.1", true), ("1.0.2", true), ("1.0.3", true),
            ("1.0.4", true), ("1.0.5", true), ("1.0.6", true), ("1.0.7", true), ("1.0.8", false), ("1.2.0", false),
        ] {
            var book = epub
            book.pageReaderVersion = stored
            XCTAssertEqual(PageReaderVersions.isOutdated(book), outdated, "stored \"\(stored)\" of an EPUB")
        }
        // Through 1.5.1 braille saved only one name per page (FR68).
        let braille = Book(title: "Outdated", format: .braille, filePath: "/tmp/outdated.brf", md5Hash: "m", folderPath: "")
        XCTAssertTrue(PageReaderVersions.isOutdated(braille), "no page reader recorded")
        for (stored, outdated) in [("1.0.0", true), ("1.1.0", true), ("1.1.1", true), ("1.1.2", true), ("1.2.0", true), ("1.3.0", true), ("1.4.0", true), ("9.0.0", false)] {
            var book = braille
            book.pageReaderVersion = stored
            XCTAssertEqual(PageReaderVersions.isOutdated(book), outdated, "stored \"\(stored)\" of a braille book")
        }
        var notes = Book(title: "Notes", format: .markdown, filePath: "/tmp/notes.md", md5Hash: "m", folderPath: "")
        XCTAssertTrue(PageReaderVersions.isOutdated(notes))
        notes.pageReaderVersion = "1.0.0"
        XCTAssertFalse(PageReaderVersions.isOutdated(notes))
        let letter = Book(title: "Letter", format: .email, filePath: "/Users/reader/letter.eml", md5Hash: "m")
        XCTAssertFalse(PageReaderVersions.isOutdated(letter))
    }

    /// A book from 1.5.0 that needs new words (B338, B317) is still read in
    /// full. Otherwise only paginated braille needs its source again (FR68).
    func testOnlyBrailleWithPagesOrNewWordsNeedsItsSourceAgain() {
        let current = PageReaderVersions.current(for: .braille)
        // eBraille already prefers the print names kept in its own page list.
        let digital = Book(title: "Index", format: .braille, filePath: "/Users/reader/Index.ebrl", md5Hash: "m", pageReaderVersion: "1.5.1")
        XCTAssertEqual(PageReaderVersions.changeToldByText(of: digital)?("<!-- page: 1 -->\n\nText."), false)
        for (table, isReadBetter) in [
            ("en_US.tbl", true), ("mac:en_US.tbl", true), ("en_GB.tbl", true), ("mac:en_GB.tbl", true),
            ("hu-hu-g2.ctb", true), ("mac:hu-hu-g2.ctb", true),
            // A book that records no table is read with the default one, contracted UEB.
            (nil, false), ("en-ueb-g2.ctb", false), ("mac:en-ueb-g2.ctb", false),
            // Other tables of the same three languages.
            ("en-us-g1.ctb", false), ("mac:en-gb-g1.utb", false), ("hu-hu-g1.ctb", false), ("mac:hu.tbl", false),
            // TextMouth writes these otherwise than in 0.6.14, but reads them the same (B317).
            ("zh-hk.ctb", false), ("mac:zh_HK.tbl", false), ("zh-tw.ctb", false), ("gez.tbl", false), ("fa-ir-g1.utb", false),
        ] as [(String?, Bool)] {
            for (stamp, isDue) in [
                ("1.6.1", true), ("1.6.0", true), ("1.5.1", true), ("1.5.0", true), ("1.5.0+failed", true), ("1.5.0+failed-once", true),
                ("1.4.0", true), (nil, true), (current, false),
            ] as [(String?, Bool)] {
                let book = Book(
                    title: "Outdated", format: .braille, filePath: "/tmp/outdated.brf", md5Hash: "m", folderPath: "",
                    pageReaderVersion: stamp, brailleTable: table
                )
                let context = "stored \"\(stamp ?? "none")\", in \(table ?? "no table")"
                XCTAssertEqual(PageReaderVersions.isOutdated(book), isDue, context)
                XCTAssertEqual(PageReaderVersions.isDueForPages(book), isDue, context)
                let keepsPrintNames = stamp == "1.6.0" || stamp == "1.6.1"
                let mayCheck = keepsPrintNames || stamp == "1.5.1" || (stamp == "1.5.0" && !isReadBetter)
                let check = PageReaderVersions.changeToldByText(of: book)
                XCTAssertEqual(check != nil, mayCheck, context)
                if let check {
                    XCTAssertFalse(check("No pages."), context)
                    XCTAssertEqual(check("<!-- page: 1 -->\n\nText."), !keepsPrintNames, context)
                }
            }
        }
    }

    /// Reader 1.6.0 cut a sentence in two at a blank row at a page's foot, which its text shows. A PEF's text doesn't show
    /// whether a number in it was a page's, and eBraille's paragraphs come from its HTML. It and 1.6.1 read a mark before a sign
    /// as letters, "ha." as "hadd", and each row beside a left margin as a paragraph.
    func testBrailleFromEarlierReadersShowsWhatTheyMisread() throws {
        /// Whether a book in `file` that `reader` made `text` of, as the library stores it, is read again.
        func isReadAgain(_ text: String, in file: String = "Novel.brf", by reader: String = "1.6.0") throws -> Bool {
            let book = Book(title: "Novel", format: .braille, filePath: "/Users/reader/\(file)", md5Hash: "m", pageReaderVersion: reader)
            return try XCTUnwrap(PageReaderVersions.changeToldByText(of: book))(text)
        }
        let cut = "They rowed past the\n\n<!-- page: 2 -->\n\nmill before noon."
        let whole = "They rowed past the mill.\n\n<!-- page: 2 -->\n\nIt was\n<!-- page: 3 -->\nnoon."
        XCTAssertTrue(try isReadAgain(cut))
        XCTAssertFalse(try isReadAgain(whole))
        XCTAssertTrue(try isReadAgain(whole, in: "Novel.pef"))
        XCTAssertFalse(try isReadAgain(cut, in: "Novel.ebrl"))
        for reader in ["1.5.1", "1.6.0", "1.6.1"] {
            for misread in ["He rowed homeea*", "It passedbb[8]", "He rowed homedd0*", "Is it t[29]", "Lydiaea(note)", "(oz)dis²", "doicc10",
                            "He paidea$5", "He said—?But I am\"", "They saw Omahadd", "A But+ it was"] {
                let text = MarkdownLiteral.escaped(misread)
                XCTAssertTrue(try isReadAgain(text, by: reader), misread)
                XCTAssertTrue(try isReadAgain(text, in: "Novel.ebrl", by: reader), misread)
            }
            XCTAssertTrue(try isReadAgain("They rowed past\n\nthe old mill\\,\n\nand on to\n\nthe weir\\.", by: reader))
            let right = MarkdownLiteral.escaped("\"He rowed home,* past the tea house--what?--and the cliff.\"[2] He had 50% of 7 eggs.")
            XCTAssertFalse(try isReadAgain("\(right)\n\nIt was *the sea*\\.\n\nand so on\n\nA word", by: reader))
        }
        // 1.6.1 found a PEF's page numbers, and no sentence of its is cut.
        XCTAssertFalse(try isReadAgain(whole, in: "Novel.pef", by: "1.6.1"))
        // Nearly every Italian book has "così" or "disse".
        let italian = Book(title: "Romanzo", format: .braille, filePath: "/Users/reader/Romanzo.brf", md5Hash: "m",
                           pageReaderVersion: "1.6.1", brailleTable: "mac:it-it-comp6.utb")
        XCTAssertNil(PageReaderVersions.changeToldByText(of: italian))
        XCTAssertTrue(PageReaderVersions.isDueForPages(italian))
    }

    /// A stamp's failure note is read with its version (PG16): a first
    /// failure is read once more, by this page reader or a newer one, never
    /// an older; a second is not, until a newer reader comes. A failed run
    /// stamps the first note, then the second, and a run that reads the
    /// pages stamps the version alone.
    func testAFailureNoteIsReadWithItsVersion() {
        // A failure of the old KFX reader is due again after FR83.
        for (stored, outdated) in [
            ("1.0.1+failed-once", true), ("1.0.1+failed", false), ("1.0.0+failed", true),
            ("9.0.0+failed-once", false), ("0.9.0+failed", true),
        ] {
            XCTAssertEqual(PageReaderVersions.isOutdated(format: .kfx, stored: stored, tables: nil), outdated, "stored \"\(stored)\"")
        }
        XCTAssertEqual(PageReaderVersions.stamp(for: .kfx, pageRunFailed: true, previous: nil), "1.0.1+failed-once")
        XCTAssertEqual(PageReaderVersions.stamp(for: .kfx, pageRunFailed: true, previous: "1.0.1+failed-once"), "1.0.1+failed")
        XCTAssertEqual(PageReaderVersions.stamp(for: .kfx, pageRunFailed: false, previous: "1.0.1+failed-once"), "1.0.1")
        XCTAssertEqual(PageReaderVersions.stamp(for: .markdown, pageRunFailed: true, previous: nil), "1.0.0+failed-once")
        XCTAssertNil(PageReaderVersions.stamp(for: .email, pageRunFailed: true, previous: nil))
        XCTAssertTrue(PageReaderVersions.notesFailure("1.0.0+failed"))
        XCTAssertFalse(PageReaderVersions.notesFailure("1.0.0"))
    }

    // MARK: - The Record

    /// The page reader is an analysis field: it is read and written with the
    /// row and the package record, older ones decode with none, and an
    /// unreadable one counts as none instead of failing the book.
    func testThePageReaderRoundTripsAndOlderRecordsDecodeWithNone() throws {
        var book = Book(title: "Round Trip", format: .epub, filePath: "/tmp/round-trip.epub", md5Hash: "m", folderPath: "")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        var row = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(book)) as? [String: Any])
        XCTAssertNil(row["pageReaderVersion"])
        XCTAssertNil(try decoder.decode(Book.self, from: JSONSerialization.data(withJSONObject: row)).pageReaderVersion)

        book.pageReaderVersion = "1.0.0"
        XCTAssertEqual(try decoder.decode(Book.self, from: encoder.encode(book)).pageReaderVersion, "1.0.0")
        let info = try decoder.decode(BookInfo.self, from: encoder.encode(book.makeBookInfo()))
        XCTAssertEqual(info.state.pageReaderVersion, "1.0.0")
        XCTAssertEqual(info.state.contentAnalysisFields.pageReaderVersion, "1.0.0")
        XCTAssertEqual(Book(record: info, filePath: book.filePath, folderPath: "", tmbDirectoryName: "").pageReaderVersion, "1.0.0")

        row = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(book)) as? [String: Any])
        row["pageReaderVersion"] = 17
        let damaged = try decoder.decode(Book.self, from: JSONSerialization.data(withJSONObject: row))
        XCTAssertNil(damaged.pageReaderVersion)
        XCTAssertEqual(damaged.title, "Round Trip")
    }

    /// An analysis committed with no page reader keeps the record's own,
    /// with a version sets it, and with `.some(nil)` clears it.
    func testAnAnalysisKeepsSetsOrClearsThePageReader() throws {
        let world = try makeIntegrationWorld("Pages Upgrade Stamp")
        let fixture = try makeBookBeforePages(sample: Self.epubSample, in: world)
        let index = try XCTUnwrap(BookInfo.load(from: fixture.book.tmbDirectory).contentIndex)

        func stamped(_ version: String??) throws -> String? {
            let committed = try LibraryPersistenceService.saveContentAnalysis(
                for: fixture.book, index: index, cacheFormatVersion: nil, pageReaderVersion: version
            )
            return try XCTUnwrap(committed).pageReaderVersion
        }

        XCTAssertNil(try stamped(nil), "the record had none")
        XCTAssertEqual(try stamped(.some("1.0.0")), "1.0.0")
        XCTAssertEqual(try stamped(nil), "1.0.0", "nil keeps the record's own")
        XCTAssertNil(try stamped(.some(nil)))
        XCTAssertNil(try BookInfo.load(from: fixture.book.tmbDirectory).state.pageReaderVersion)
    }

    /// A record from before pages is not recovered, so the batch reads its
    /// book again; stamped with the page reader it is recovered as before.
    func testARecordFromBeforePagesIsNotRecovered() throws {
        let world = try makeIntegrationWorld("Pages Upgrade Recovery")
        let fixture = try makeBookBeforePages(sample: Self.epubSample, in: world)
        func recovered() throws -> BookContentAnalysisService.RecoveredTextCache? {
            try BookContentAnalysisService.recoveredTextCache(for: fixture.book, hasher: .md5, isDataless: { _ in false })
        }

        XCTAssertNil(try recovered())

        let index = try XCTUnwrap(BookInfo.load(from: fixture.book.tmbDirectory).contentIndex)
        _ = try LibraryPersistenceService.saveContentAnalysis(
            for: fixture.book, index: index, cacheFormatVersion: nil, pageReaderVersion: .some(Self.epubReader)
        )
        XCTAssertNotNil(try recovered())
    }

    // MARK: - The Launch Batch

    /// An EPUB read before pages is chosen by the batch and read again: its
    /// pages appear, its page reader is recorded, and its position,
    /// bookmark, and skipped heading are on the same words in the text with
    /// pages, in the row and the record, none lost.
    func testAnEPUBBeforePagesIsReadAgainAndItsPlacesFollowTheirWords() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade EPUB")
        let fixture = try makeBookBeforePages(sample: Self.epubSample, in: world)
        XCTAssertTrue(PageReaderVersions.isOutdated(fixture.book))
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([fixture.book], access: .live).map(\.id), [fixture.book.id])
        XCTAssertTrue(fixture.oldText.pages.isEmpty, "the fixture should start without pages")

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        let record = Book(
            record: try BookInfo.load(from: fixture.book.tmbDirectory),
            filePath: fixture.book.filePath,
            folderPath: fixture.book.folderPath,
            tmbDirectoryName: fixture.book.tmbDirectoryName
        )
        let content = try MarkdownCacheService.loadFromCache(for: row)
        XCTAssertFalse(content.pages.isEmpty, "the book gained no pages")
        for book in [row, record] {
            XCTAssertEqual(book.pageReaderVersion, Self.epubReader)
            XCTAssertEqual(book.cacheFormatVersion, MarkdownCacheService.currentCacheVersion)
            assertPlaces(of: book, areAt: Self.epubPlaces, in: content)
        }
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [], "the next launch would read it again")
    }

    /// A book whose text differs from its file's (a word replaced), which no
    /// edit record names, could hold an edit made before B12 or an older
    /// extraction, and nothing tells which (PG16 review): a copy of its
    /// content.md is kept as content.md.edited-<time>, and the book is read
    /// again with its pages, its places following their words. The log says
    /// so once, and a second pass picks nothing.
    func testAHybridKindleBookStoredFromItsMOBI6HalfIsReadAgainWithoutACopyAndItsPlacesFollow() async throws {
        // A Kindle book stored before .mobi had a page reader holds the MOBI 6 half's reading of a hybrid file. Read
        // from its KF8 half now, the same words are in other chapters with other headings: that is TextMouth's own
        // earlier text, not an edit, so no copy of it is kept (S6), and the places follow their words across the
        // two halves' different chapters.
        let world = try makeIntegrationWorld("Pages Upgrade Hybrid")
        let fixture = try makeBookBeforePages(
            sample: "mobi/pg8121-ghosts-hybrid.mobi", places: Self.ghostsPlaces, kindleHalf: .mobi6, in: world)
        XCTAssertEqual(fixture.oldText.chapters.count, 9, "the fixture holds the MOBI 6 half's chapters")
        XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: fixture.book, access: .live), .readAgain)

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        XCTAssertTrue(keptCopies(of: row).isEmpty, "a copy of text nobody edited was kept")
        XCTAssertTrue(debugLogLines(containing: "PAGES_REPLACED_TEXT: \(row.title)").isEmpty)
        XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .mobi))
        let content = try MarkdownCacheService.loadFromCache(for: row)
        // Four: the license piece at the end has no heading and repeats the title before it, so it goes on with ACT THIRD (S4).
        XCTAssertEqual(content.chapters.count, 4, "the book is read from its KF8 half now")
        assertPlaces(of: row, areAt: Self.ghostsPlaces, in: content)
    }

    /// The previous Kindle reader already used the KF8 half. A change to
    /// page boundaries must not snap a saved place or a bookmark inside a
    /// word to that word's start when the text itself is unchanged.
    func testKindleWordUpgradeKeepsBothPlacesInsideTheirWords() async throws {
        let world = try makeIntegrationWorld("Kindle Word Upgrade")
        let places = FixturePlaces(position: "ist still lies heavy over the landscape", bookmark: "éâtre Libre", skippedHeading: nil)
        let fixture = try makeBookBeforePages(
            sample: "mobi/pg8121-ghosts-hybrid.mobi", places: places, withPages: true, stamp: "1.1.1", in: world)
        XCTAssertTrue(PageReaderVersions.isOutdated(fixture.book))

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .mobi))
        XCTAssertEqual(row.readingPosition?.characterOffset, fixture.book.readingPosition?.characterOffset)
        XCTAssertEqual(row.bookmarks.first?.characterOffset, fixture.book.bookmarks.first?.characterOffset)
        assertPlaces(of: row, areAt: places, in: try MarkdownCacheService.loadFromCache(for: row))
        XCTAssertTrue(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live).isEmpty)
    }

    func testAHybridKindleBookWhoseTextWasEditedIsStillCopied() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Hybrid Edited")
        let fixture = try makeBookBeforePages(
            sample: "mobi/pg8121-ghosts-hybrid.mobi", places: Self.ghostsPlaces,
            changingText: { $0.replacingOccurrences(of: "Th\u{E9}\u{E2}tre Libre", with: "Th\u{E9}\u{E2}tre Libre!") },
            kindleHalf: .mobi6, in: world)
        XCTAssertNotEqual(try LibraryViewModel.pageUpgradeCheck(of: fixture.book, access: .live), .readAgain)
    }

    func testChangedTextIsReadAgainWithPagesKeepingACopyOnce() async throws {
        let replaced = try await assertReplacedKeepingACopy("Pages Upgrade Changed") {
            $0.replacingOccurrences(of: "crate", with: "carton")
        }
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([replaced.row], access: .live), [])

        await runBatch(in: replaced.world)

        XCTAssertEqual(debugLogLines(containing: "PAGES_REPLACED_TEXT: \(replaced.row.title);").count, 1, "the second pass looked again")
        XCTAssertEqual(keptCopies(of: replaced.row).count, 1)
    }

    /// When no copy of differing text can be kept, the text is kept as it
    /// is, without pages, and recorded as edited (PG16), so a later automatic
    /// re-read keeps it as well: after a cache-format bump, which reads every
    /// other book's file again, it is still byte for byte what it was, and
    /// the bump says it kept it.
    func testDifferingTextNoCopyCanBeMadeOfIsKeptAndSurvivesABump() async throws {
        let copiesFailedBefore = PageUpgradeCopies._setCopiesFailForTesting(true)
        defer { PageUpgradeCopies._setCopiesFailForTesting(copiesFailedBefore) }
        let world = try makeIntegrationWorld("Pages Upgrade Kept Then Bumped")
        let fixture = try makeBookBeforePages(
            sample: Self.epubSample, changingText: { $0.replacingOccurrences(of: "crate", with: "carton") }, in: world
        )
        await runBatch(in: world)
        let kept = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: kept)), fixture.bytes, "the text was read over")
        XCTAssertTrue(try MarkdownCacheService.loadFromCache(for: kept).pages.isEmpty)
        XCTAssertEqual(kept.pageReaderVersion, Self.epubReader, "the row was not stamped")
        XCTAssertEqual(keptCopies(of: kept), [])
        XCTAssertEqual(debugLogLines(containing: "PAGES_SKIPPED_CHANGED_TEXT: \(kept.title)").count, 1)
        try assertRecordedAsEdited(kept, holding: fixture.bytes)

        // A later release's cache format: the row and its record both name
        // an older one, as every book's do after a bump.
        var bumped = kept
        bumped.cacheFormatVersion = "3.0.3"
        try bumped.saveBookInfoThrowing(contentIndex: XCTUnwrap(BookInfo.load(from: kept.tmbDirectory).contentIndex))
        LibraryPersistenceService.flushPendingSave()
        world.library.library.books = [bumped]
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([bumped], access: .live).map(\.id), [bumped.id])

        await runBatch(in: world)

        let cacheURL = MarkdownCacheService.cacheURL(for: bumped)
        XCTAssertEqual(try Data(contentsOf: cacheURL), fixture.bytes, "the bump read the book's file over the kept text")
        XCTAssertEqual(debugLogLines(containing: "TEXT_EDIT_KEPT: \(bumped.title):").count, 1)
        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        XCTAssertEqual(row.cacheFormatVersion, MarkdownCacheService.currentCacheVersion)
        try assertRecordedAsEdited(row, holding: fixture.bytes)
    }

    /// A paragraph made a heading by hand changes no word, and is found: the
    /// whole content.md is compared, not only its reading text (PG16), and
    /// the text is copied before the book is read again.
    func testAParagraphMadeAHeadingIsCopiedBeforeTheReRead() async throws {
        try await assertReplacedKeepingACopy("Pages Upgrade Heading") {
            $0.replacingOccurrences(
                of: "(?m)^The coil was wound tight", with: "# The coil was wound tight", options: .regularExpression
            )
        }
    }

    /// A heading whose level was changed by hand is found and copied.
    func testAHeadingWithAnotherLevelIsCopiedBeforeTheReRead() async throws {
        try await assertReplacedKeepingACopy("Pages Upgrade Level") {
            $0.replacingOccurrences(of: "(?m)^## Opening the Crate", with: "### Opening the Crate", options: .regularExpression)
        }
    }

    /// A chapter renamed by hand in its `<!-- chapter: -->` line is found
    /// and copied.
    func testARenamedChapterIsCopiedBeforeTheReRead() async throws {
        try await assertReplacedKeepingACopy("Pages Upgrade Chapter") {
            $0.replacingOccurrences(
                of: MarkdownCacheService.chapterMarker(title: "Second Delivery"),
                with: MarkdownCacheService.chapterMarker(title: "The Second Delivery")
            )
        }
    }

    /// A book with a recorded edit (Edit Text took it) is kept the same way,
    /// whether or not its text still equals its file's: its page reader is
    /// stamped, and the log says both that the edit was kept and that pages
    /// were skipped.
    func testARecordedEditIsKeptWithoutPages() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Edit")
        // The edit changes nothing the file's reading text would not give,
        // so only the record protects it.
        let fixture = try makeBookBeforePages(sample: Self.epubSample, recordingEdit: true, in: world)
        let title = fixture.book.title
        XCTAssertNotNil(fixture.book.editedText)

        await runBatch(in: world)

        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: fixture.book)), fixture.bytes, "the edit was read over")
        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        XCTAssertEqual(row.pageReaderVersion, Self.epubReader)
        XCTAssertEqual(row.editedText?.cacheDigest, fixture.book.editedText?.cacheDigest)
        XCTAssertTrue(try MarkdownCacheService.loadFromCache(for: row).pages.isEmpty)
        XCTAssertEqual(debugLogLines(containing: "PAGES_SKIPPED_CHANGED_TEXT: \(title)").count, 1)
        XCTAssertEqual(debugLogLines(containing: "TEXT_EDIT_KEPT: \(title):").count, 1)
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [])
    }

    /// Settling an edited scan at launch must leave the edit and the
    /// warning in both the library row and the package (FU112).
    func testAnEditKeepsTheNoteAboutUnreadPages() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Edited Scan")
        let fixture = try makeBookBeforePages(
            sample: "pdf/labelled-pages.pdf", places: Self.pdfPlaces, withPages: true,
            changingText: { $0 + "\nMy correction.\n" }, recordingEdit: true,
            stamp: PageReaderVersions.stamp(
                for: .pdf, pageRunFailed: true, previous: nil, stop: TextRecognitionStop(freeBytes: nil), leavesPagesUnread: true
            ), in: world
        )

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: row)), fixture.bytes)
        XCTAssertEqual(row.editedText, fixture.book.editedText)
        XCTAssertEqual(try BookInfo.load(from: row.tmbDirectory).state.pageReaderVersion, row.pageReaderVersion)
        XCTAssertEqual(MissingBookFiles.pageNote(for: row), .pagesNeedRedo)
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [])
        assertPlaces(of: row, areAt: Self.pdfPlaces, in: try MarkdownCacheService.loadFromCache(for: row))
    }

    /// The saved text of a 1.1.0 PDF. On page one a line break divided
    /// "catalogue". The second page is either printed or read by the script.
    private func catalogue(in world: IntegrationWorld, scannedPage: Bool = false) throws -> BookBeforePages {
        let second = "The order form lists every item in stock."
        let url = try PDFFixtures.makePDF(for: self, pages: 2, named: "Orders.pdf") { context, index in
            if index == 1, scannedPage { return }
            let lines = index == 0 ? [
                "We publish a cata-", "logue in March.", "Send corrections for the catalogue to our shop."
            ] : [second]
            for (row, text) in lines.enumerated() {
                PDFFixtures.drawText(text, size: 12, at: CGPoint(x: 60, y: 710 - 16 * row), in: context)
            }
        }
        let recognizer = ScriptedTextRecognizer { [second] request in
            [PDFFixtures.line(second, at: request.region)]
        }
        let fixture = try PDFFixtures.withDefaultRecognizer(recognizer) {
            try makeBookBeforePages(
                file: url, places: Self.cataloguePlaces, withPages: true,
                changingText: { $0.replacingOccurrences(of: "We publish a catalogue", with: "We publish a cata- logue") },
                stamp: "1.1.0", in: world
            )
        }
        XCTAssertEqual(Set(recognizer.requests.map(\.pageNumber)), scannedPage ? [2] : [])
        return fixture
    }

    /// Both offsets follow the divided word. One is on the next page.
    private static let cataloguePlaces = FixturePlaces(position: "Send corrections", bookmark: "every item", skippedHeading: nil)

    /// A changed print reading goes through the ordinary relocation and
    /// commit. No earlier text was edited, and the next launch is idle.
    func testPrintedPDFUpgradeMovesBothPlacesToTheirWords() async throws {
        let world = try makeIntegrationWorld("Printed PDF")
        let fixture = try catalogue(in: world)
        guard case .printedPDF(let reading, _) = try LibraryViewModel.pageUpgradeCheck(of: fixture.book, access: .live) else {
            return XCTFail("no printed reading")
        }
        XCTAssertTrue(reading.whole.contains("We publish a catalogue in March."))
        XCTAssertEqual(reading.pageCount, 2)

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .pdf))
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: row)), Data(reading.whole.utf8))
        let content = try MarkdownCacheService.loadFromCache(for: row)
        XCTAssertEqual(content.pages.breaks.map(\.label), ["1", "2"])
        XCTAssertNotEqual(row.readingPosition?.characterOffset, fixture.book.readingPosition?.characterOffset)
        XCTAssertNotEqual(row.bookmarks.first?.characterOffset, fixture.book.bookmarks.first?.characterOffset)
        assertPlaces(of: row, areAt: Self.cataloguePlaces, in: content)
        XCTAssertTrue(keptCopies(of: row).isEmpty)
        XCTAssertTrue(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live).isEmpty)
    }

    /// A reader open during the check receives the new text and the
    /// cursor together. Both the cursor and the bookmark follow the join.
    func testOpenPrintedPDFKeepsItsWordsWhenTheUpdateArrives() async throws {
        let world = try makeIntegrationWorld("Open printed PDF")
        let fixture = try catalogue(in: world)
        let reader = world.openReader(for: fixture.book)
        await waitForReaderToLoadYielding(reader)
        await waitForMainQueueTurnAsync()
        XCTAssertTrue(world.library.openBookIDs.contains(fixture.book.id))
        let oldOffset = reader.currentCharacterOffset
        XCTAssertTrue(try XCTUnwrap(reader.content?.chapters.first).text.contains("cata- logue"))

        await runBatch(in: world)

        // The refresh reaches the main queue after the batch reports.
        let current = PageReaderVersions.current(for: .pdf)
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, reader.book.pageReaderVersion != current || reader.currentCharacterOffset == oldOffset {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        let content = try XCTUnwrap(reader.content)
        XCTAssertEqual(reader.book.pageReaderVersion, current)
        XCTAssertTrue(try XCTUnwrap(content.chapters.first).text.contains("catalogue in March"))
        XCTAssertNotEqual(reader.currentCharacterOffset, oldOffset)
        assertText(
            in: content, chapter: reader.currentChapterIndex, offset: reader.currentCharacterOffset,
            begins: Self.cataloguePlaces.position, "cursor", file: #filePath, line: #line
        )
        assertPlaces(of: reader.book, areAt: Self.cataloguePlaces, in: content)
    }

    /// A quit between the text exchange and the record commit leaves
    /// the old offsets on disk. Recovery must put their text back first.
    func testStoppedPrintedPDFUpgradeRestoresTheTextUnderItsMarks() throws {
        let world = try makeIntegrationWorld("Stopped printed PDF")
        let fixture = try catalogue(in: world)
        let book = fixture.book
        guard case .printedPDF(let reading, let report) = try LibraryViewModel.pageUpgradeCheck(of: book, access: .live) else {
            return XCTFail("no printed reading")
        }
        let batch = MarkdownCacheService.BatchWrite(access: .live, checksPDFPlaces: true)
        defer { batch.finish(book, committed: false) }
        let generated = try MarkdownCacheService.generateReportedCacheContent(
            for: book, from: .reading(reading, .whole, report: report), batch: batch
        )
        defer { generated?.movedPlaces?.discardSnapshot() }
        let cacheURL = MarkdownCacheService.cacheURL(for: book)
        XCTAssertNotNil(generated?.movedPlaces)
        XCTAssertNotEqual(try Data(contentsOf: cacheURL), fixture.bytes)
        RereadJournal.forgetJournalsInUse()

        XCTAssertEqual(world.library.settleStoppedRereads(), [.putBack])
        XCTAssertEqual(try Data(contentsOf: cacheURL), fixture.bytes)
        let record = try BookInfo.load(from: book.tmbDirectory)
        XCTAssertEqual(record.state.pageReaderVersion, "1.1.0")
        XCTAssertTrue(Book.isAsStored(record.bookmarks, book.bookmarks))
        assertPlaces(of: book, areAt: Self.cataloguePlaces, in: try MarkdownCacheService.loadFromCache(for: book))
    }

    /// The book was queued without a bookmark. While a previous PDF was
    /// being read the listener marked the second page in the old text.
    /// Keeping the bookmark's old offset under the new text would lose it.
    func testPrintedPDFUpgradeWaitsForABookmarkSavedAfterQueuing() async throws {
        let world = try makeIntegrationWorld("PDF marked during the batch")
        let fixture = try catalogue(in: world)
        var queued = fixture.book
        queued.bookmarks = []

        let update = LibraryViewModel.updateTextCache(
            of: queued, force: false, reading: .all, access: .live, skips: CloudSkips(.textCacheUpdate),
            held: BookTally(), unread: BookTally(), isOpenInReader: { _ in false }
        )
        XCTAssertNil(update.summary)
        let book = fixture.book
        let record = try BookInfo.load(from: book.tmbDirectory)
        XCTAssertEqual(record.state.pageReaderVersion, "1.1.0")
        XCTAssertTrue(Book.isAsStored(record.bookmarks, book.bookmarks))
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: book)), fixture.bytes)

        // A later pass has the bookmark and can move both places together.
        await runBatch(in: world)
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .pdf))
        XCTAssertNotEqual(row.bookmarks.first?.characterOffset, book.bookmarks.first?.characterOffset)
        assertPlaces(of: row, areAt: Self.cataloguePlaces, in: try MarkdownCacheService.loadFromCache(for: row))
    }

    /// The Library can hold a measure of a skipped section that the package's record lacks (FU143). The listener changed
    /// nothing, so it doesn't put the new text off, which would happen again at every launch.
    func testPrintedPDFUpgradeTakesABookWhoseSkipWasMeasured() async throws {
        let world = try makeIntegrationWorld("PDF with a measured skip")
        let url = try PDFFixtures.makePDF(for: self, named: "Orders.pdf") { context, _ in
            PDFFixtures.drawText("Returns", size: 24, at: CGPoint(x: 60, y: 740), in: context)
            for (row, text) in ["We publish a cata-", "logue in March.", "Send corrections for the catalogue to our shop."].enumerated() {
                PDFFixtures.drawText(text, size: 12, at: CGPoint(x: 60, y: 690 - 16 * row), in: context)
            }
        }
        let places = FixturePlaces(position: "Send corrections", bookmark: "our shop", skippedHeading: "Returns")
        let fixture = try makeBookBeforePages(
            file: url, places: places, withPages: true,
            changingText: { $0.replacingOccurrences(of: "We publish a catalogue", with: "We publish a cata- logue") },
            stamp: "1.1.0", in: world
        )
        var measured = fixture.book
        var skip = try XCTUnwrap(measured.skippedHeadings?.first)
        skip.length = 7_000
        measured.setSkippedHeadings([skip])
        XCTAssertFalse(Book.isAsStored(measured.relocatablePlaces, fixture.book.relocatablePlaces))

        let update = LibraryViewModel.updateTextCache(
            of: measured, force: false, reading: .all, access: .live, skips: CloudSkips(.textCacheUpdate),
            held: BookTally(), unread: BookTally(), isOpenInReader: { _ in false }
        )

        XCTAssertNotNil(update.summary)
        let record = try BookInfo.load(from: measured.tmbDirectory)
        XCTAssertEqual(record.state.pageReaderVersion, PageReaderVersions.current(for: .pdf))
        XCTAssertNotEqual(record.bookmarks.first?.characterOffset, fixture.book.bookmarks.first?.characterOffset)
        XCTAssertNotEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: measured)), fixture.bytes)
    }

    /// Within a divided word, keep a position on the second half and a
    /// bookmark on the last letter of the first half. The same letter
    /// begins the sentence, too little context for a word diff alone.
    func testPrintedPDFUpgradeFollowsBothHalvesOfTheOpeningWord() async throws {
        let world = try makeIntegrationWorld("Printed division")
        let url = try PDFFixtures.makePDF(for: self, pages: 2, named: "List.pdf") { context, page in
            let lines = page == 0 ? ["A cata-", "logue in March."] : ["The printed catalogue lists prices."]
            for (row, text) in lines.enumerated() {
                PDFFixtures.drawText(text, size: 12, at: CGPoint(x: 60, y: 710 - row * 16), in: context)
            }
        }
        let fixture = try makeBookBeforePages(
            file: url, places: FixturePlaces(position: "ogue in March", bookmark: "a- logue", skippedHeading: nil),
            withPages: true, changingText: { $0.replacingOccurrences(of: "A catalogue", with: "A cata- logue") },
            stamp: "1.1.0", in: world
        )
        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        XCTAssertNotEqual(row.readingPosition?.characterOffset, fixture.book.readingPosition?.characterOffset)
        let expected = FixturePlaces(position: "ogue in March", bookmark: "alogue in March", skippedHeading: nil)
        assertPlaces(of: row, areAt: expected, in: try MarkdownCacheService.loadFromCache(for: row))
    }

    /// Require both parts of a divided word, or the marked word in
    /// context. Shared letters alone cannot justify replacing a saved PDF.
    func testPrintedPDFUpgradeRequiresTheMarkedWordInContext() {
        /// The bookmark lies between these two quotes.
        func marked(_ before: String, _ after: String) -> PlaceRelocator.Places {
            let anchor = TextAnchor(before: before, after: after, fraction: 0.5)
            return PlaceRelocator.Places(bookmarks: [
                Bookmark(number: 1, chapterIndex: 0, characterOffset: before.utf16.count, anchor: anchor)
            ])
        }
        /// These pairs all refer to a single printed page.
        func kept(_ new: PlaceRelocator.Places, from old: PlaceRelocator.Places) -> Bool {
            let page = BookPages(breaks: [PageBreak(label: "1", characterOffset: 0)])
            return new.keepsPrintedWords(of: old, from: page, to: page)
        }
        let moved = marked("a ", "catalogue in March.")
        XCTAssertTrue(kept(moved, from: marked("a ", "cata- logue in March.")))
        XCTAssertTrue(kept(moved, from: marked("a cata- lo", "gue in March.")))
        XCTAssertTrue(kept(moved, from: marked("a cata‐ ", "logue in March.")))
        XCTAssertFalse(kept(moved, from: marked("a ", "cata- comb in March.")))
        XCTAssertFalse(kept(marked("", "Start here."), from: marked("", "Art\n\nStart here.")))
        // A suffix is not its own word. The final letter of the first
        // half cannot move to the article at the start of the sentence.
        let inside = marked("a cat", "a‐ logue in March.")
        XCTAssertFalse(kept(marked("", "a catalogue in March."), from: inside))
        XCTAssertTrue(kept(marked("a cat", "alogue in March."), from: inside))
        XCTAssertFalse(kept(marked("", "Start here."), from: marked("Last ", "art here.")))

        // A word from a running head or a folio may still occur in the
        // body of the same page. Keep the old reading at those marks.
        XCTAssertFalse(kept(marked("\n\n", "HTTP provides a uniform interface."),
                            from: marked("RFC 9110 ", "HTTP Semantics June 2022")))
        XCTAssertFalse(kept(marked("1 2 3 4 5 ", "6\n\nAdjust page"),
                            from: marked("1 2 3 4 5 6\n\n", "6\n\nAdjust page")))
        XCTAssertTrue(kept(marked("Overview\n\n", "HTTP provides a uniform interface."),
                           from: marked("June 2022 ", "HTTP provides a uniform interface.")))
        XCTAssertTrue(kept(marked("\n\n", "Preface\n\nRead this first."),
                           from: marked("\n\n", "Preface Read this first.")))
        XCTAssertTrue(kept(marked("Page 2\n\n", "Contents\n\nPart one"),
                           from: marked("\n\n", "Contents\n\nPart two")))
    }

    /// The former outline put all three headings at the top of the page
    /// and read their words again below. A place on a heading belongs to
    /// that same heading, even when its old neighbours have all changed.
    func testPrintedPDFUpgradeKeepsPlacesInTheOutlineOnTheirTitles() async throws {
        let world = try makeIntegrationWorld("Printed titles")
        let titles = ["Orders by mail", "Collecting a parcel", "Returns and refunds"]
        let paragraphs = [
            "Allow ten days for delivery.", "Give your order number at the desk.",
            "Keep the packaging until you have tried the goods."
        ]
        let lines = zip(titles, paragraphs).flatMap { [$0, $1] }
        let outline = PDFFixtures.outline(titles.map { ($0, 0) })
        let file = try PDFFixtures.makePDF(for: self, named: "Post.pdf", outline: outline) { context, _ in
            for (row, line) in lines.enumerated() {
                PDFFixtures.drawText(line, size: 12, at: CGPoint(x: 60, y: 710 - 28 * row), in: context)
            }
        }
        let places = FixturePlaces(position: "parcel", bookmark: "Returns and refunds", skippedHeading: nil)
        let fixture = try makeBookBeforePages(
            file: file, places: places, withPages: true,
            changingText: { _ in
                let headings = titles.map { "# " + $0 }
                return (["<!-- page: 1 -->"] + headings + lines).joined(separator: "\n\n")
            },
            stamp: "1.1.0", in: world
        )
        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        let content = try MarkdownCacheService.loadFromCache(for: row)
        XCTAssertEqual(content.allHeadings.map(\.text), titles)
        XCTAssertNotEqual(row.readingPosition?.characterOffset, fixture.book.readingPosition?.characterOffset)
        XCTAssertNotEqual(row.bookmarks.first?.characterOffset, fixture.book.bookmarks.first?.characterOffset)
        assertPlaces(of: row, areAt: places, in: content)
    }

    /// When a sentence moves ahead of a note and a caption, its last
    /// words and the caption's own words still need to carry their places.
    func testPrintedPDFUpgradeFollowsTheEndOfAMovedSentence() async throws {
        let world = try makeIntegrationWorld("Two columns")
        let file = try PDFFixtures.twoColumns(for: self, leftTop: 175, withCaption: true)
        let places = FixturePlaces(position: "Sunday in May", bookmark: "Public meeting rooms", skippedHeading: nil)
        let fixture = try makeBookBeforePages(
            file: file, places: places, withPages: true,
            changingText: { text in
                // The old reader put the note and diagram between
                // "will meet" and "on the first Sunday".
                let date = "on the first Sunday in May."
                let caption = "Diagram 2. Public meeting rooms."
                return text.replacingOccurrences(of: "meet " + date, with: "meet")
                    .replacingOccurrences(of: caption + "\n\n", with: "")
                    .replacingOccurrences(of: "Enquiries can", with: caption + "\n\n" + date + "\n\nEnquiries can")
            },
            stamp: "1.1.0", in: world
        )
        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        let content = try MarkdownCacheService.loadFromCache(for: row)
        let text = try XCTUnwrap(content.chapters.first?.text)
        XCTAssertTrue(text.contains("will meet on the first Sunday"))
        XCTAssertNotEqual(row.bookmarks.first?.characterOffset, fixture.book.bookmarks.first?.characterOffset)
        assertPlaces(of: row, areAt: places, in: content)
    }

    /// A listener may have chosen to mark the repeated line itself.
    /// Keep the old text in that case, even when other lines would improve.
    func testPrintedPDFUpgradeKeepsABookmarkOnARunningHead() async throws {
        let world = try makeIntegrationWorld("Marked header")
        let file = try PDFFixtures.makePDF(for: self, pages: 3, named: "Ledger.pdf") { context, index in
            PDFFixtures.drawText("Dispatch ledger", size: 9, at: CGPoint(x: 70, y: 765), in: context)
            PDFFixtures.drawText("Close the door of van \(index + 1).", size: 12, at: CGPoint(x: 70, y: 680), in: context)
            PDFFixtures.drawText("File the docket.", size: 12, at: CGPoint(x: 70, y: 660), in: context)
        }
        let places = FixturePlaces(position: "van 2", bookmark: "ledger", skippedHeading: nil)
        let fixture = try makeBookBeforePages(
            file: file, places: places, withPages: true,
            changingText: { $0.replacingOccurrences(of: "Close the door", with: "Dispatch ledger\n\nClose the door") },
            stamp: "1.1.0", in: world
        )
        guard case .printedPDF(let reading, _) = try LibraryViewModel.pageUpgradeCheck(of: fixture.book, access: .live) else {
            return XCTFail("no new reading to check")
        }
        XCTAssertFalse(reading.whole.contains("Dispatch ledger"))
        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: row)), fixture.bytes)
        XCTAssertTrue(Book.isAsStored(row.bookmarks, fixture.book.bookmarks))
        XCTAssertTrue(Book.isAsStored(row.readingPosition, fixture.book.readingPosition))
        XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .pdf))
        XCTAssertNil(row.editedText)
        assertPlaces(of: row, areAt: places, in: try MarkdownCacheService.loadFromCache(for: row))
    }

    /// A prominent sentence in the old reading was a heading the listener
    /// skipped. Turning it back into prose would make the section play.
    func testPrintedPDFUpgradeKeepsASkippedSectionInTheHeadings() async throws {
        let world = try makeIntegrationWorld("Skipped PDF instruction")
        let instruction = "Put the receipt in the top drawer."
        let file = try PDFFixtures.makePDF(for: self, named: "Parcels.pdf") { context, _ in
            PDFFixtures.drawText("Checking parcels", size: 24, at: CGPoint(x: 68, y: 725), in: context)
            PDFFixtures.drawText(instruction, size: 18, at: CGPoint(x: 68, y: 674), in: context)
            for (row, label) in ["Number", "Weight", "Postage"].enumerated() {
                PDFFixtures.drawText("\(label) appears on the receipt.", size: 12,
                                     at: CGPoint(x: 68, y: 620 - row * 16), in: context)
            }
        }
        let places = FixturePlaces(position: "Weight", bookmark: "Postage", skippedHeading: instruction)
        let fixture = try makeBookBeforePages(
            file: file, places: places, withPages: true,
            changingText: { $0.replacingOccurrences(of: instruction, with: "## " + instruction) },
            stamp: "1.1.0", in: world
        )
        guard case .printedPDF(let proposed, _) = try LibraryViewModel.pageUpgradeCheck(of: fixture.book, access: .live) else {
            return XCTFail("The print should be eligible before checking the skip.")
        }
        XCTAssertFalse(proposed.whole.contains("## " + instruction))
        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .pdf))
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: row)), fixture.bytes)
        XCTAssertEqual(row.skippedHeadings, fixture.book.skippedHeadings)
        XCTAssertNil(row.waitingSkippedHeadings)
        assertPlaces(of: row, areAt: places, in: try MarkdownCacheService.loadFromCache(for: row))
    }

    /// The first folio and the first numbered instruction both say "1".
    /// Following the number onto the next page would mark another line.
    func testPrintedPDFUpgradeKeepsAMarkedFolioOnItsPage() async throws {
        try await checkMarkedFolio("1 of 3")
    }

    /// The third receipt and the final page share a number. The diff
    /// can only guess which surviving number would carry the bookmark.
    func testPrintedPDFUpgradeKeepsTheTextWhenTheFolioMoveIsAGuess() async throws {
        try await checkMarkedFolio("3 of 3")
    }

    /// A place on the printed number should keep this earlier reading.
    private func checkMarkedFolio(_ mark: String) async throws {
        let world = try makeIntegrationWorld("Marked page number")
        let file = try PDFFixtures.makePDF(for: self, pages: 3, named: "Receipts.pdf") { context, index in
            let line = index == 0 ? "Before the sale." : "\(index)) Check the till."
            PDFFixtures.drawText(line, size: 12, at: CGPoint(x: 70, y: 680), in: context)
            PDFFixtures.drawText("File receipt \(index + 1).", size: 12, at: CGPoint(x: 70, y: 660), in: context)
            PDFFixtures.drawText("Page \(index + 1) of 3", size: 9, at: CGPoint(x: 270, y: 26), in: context)
        }
        let places = FixturePlaces(position: "the sale.", bookmark: mark, skippedHeading: nil)
        let fixture = try makeBookBeforePages(
            file: file, places: places, withPages: true,
            changingText: { text in
                (1...3).reduce(text) { earlier, page in
                    let last = "File receipt \(page)."
                    return earlier.replacingOccurrences(of: last, with: last + "\n\nPage \(page) of 3")
                }
            },
            stamp: "1.1.0", in: world
        )
        guard case .printedPDF(let reading, _) = try LibraryViewModel.pageUpgradeCheck(of: fixture.book, access: .live) else {
            return XCTFail("no new reading to check")
        }
        XCTAssertFalse(reading.whole.contains(mark))
        // The stored text escapes the sign, or the number would begin a list.
        XCTAssertTrue(reading.whole.contains("1\\) Check the till."), reading.whole)
        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: row)), fixture.bytes)
        XCTAssertTrue(Book.isAsStored(row.bookmarks, fixture.book.bookmarks))
        XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .pdf))
        assertPlaces(of: row, areAt: places, in: try MarkdownCacheService.loadFromCache(for: row))
    }

    /// A recognized page rules out a change to a different, printed page.
    /// Plain text with nothing to repair is also left byte for byte in place.
    func testPrintedPDFUpgradeLeavesScansAndUnchangedTextInPlace() async throws {
        let world = try makeIntegrationWorld("PDFs to leave alone")
        let mixed = try catalogue(in: world, scannedPage: true)
        let plain = try makeBookBeforePages(
            sample: "pdf/labelled-pages.pdf", places: Self.pdfPlaces, withPages: true, stamp: "1.1.0", in: world
        )
        let fixtures = [(mixed, Self.cataloguePlaces), (plain, Self.pdfPlaces)]
        world.library.library.books = fixtures.map { $0.0.book }
        let watch = ScriptedTextRecognizer.findingNothing()
        let previous = PDFTextParser.defaultRecognizer
        PDFTextParser.defaultRecognizer = watch
        defer { PDFTextParser.defaultRecognizer = previous }
        for (fixture, _) in fixtures {
            XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: fixture.book, access: .live), .writtenWithPages)
        }

        await runBatch(in: world)

        XCTAssertTrue(watch.requests.isEmpty)
        for (fixture, places) in fixtures {
            let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
            let url = MarkdownCacheService.cacheURL(for: row)
            XCTAssertEqual(try Data(contentsOf: url), fixture.bytes)
            XCTAssertEqual(FileStamp(of: url), fixture.book.textCacheFingerprint?.cache.stamp)
            XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .pdf))
            assertPlaces(of: row, areAt: places, in: try MarkdownCacheService.loadFromCache(for: row))
        }
    }

    /// The scan was going to keep its text. A save after that decision
    /// belongs to the editor and must reach the usual edit check.
    func testPrintedPDFUpgradeLeavesALateSaveForTheEditCheck() async throws {
        let world = try makeIntegrationWorld("Last-minute PDF edit")
        let fixture = try catalogue(in: world, scannedPage: true)
        let book = fixture.book
        XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: book, access: .live), .writtenWithPages)
        let url = MarkdownCacheService.cacheURL(for: book)
        // As long as the word it replaces: the places of another length move only as a reader opens the book.
        let edited = Data(String(decoding: fixture.bytes, as: UTF8.self).replacingOccurrences(of: "March", with: "April").utf8)
        XCTAssertNotEqual(edited, fixture.bytes)
        try edited.write(to: url, options: .atomic)

        let summary = LibraryViewModel.settledText(
            of: book, pageReaderVersion: .some(PageReaderVersions.current(for: .pdf)), access: .live
        )
        XCTAssertNil(summary)
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).state.pageReaderVersion, "1.1.0")
        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertEqual(try Data(contentsOf: url), edited)
        try assertRecordedAsEdited(row, holding: edited)
        assertPlaces(of: row, areAt: Self.cataloguePlaces, in: try MarkdownCacheService.loadFromCache(for: row))
    }

    /// The PDF itself may also have changed while its print was checked.
    /// Recording the new fingerprint here would leave the old text in use.
    func testPrintedPDFUpgradeDoesNotStampAReplacementSource() throws {
        let world = try makeIntegrationWorld("Replacement PDF")
        let fixture = try catalogue(in: world, scannedPage: true)
        let book = fixture.book
        XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: book, access: .live), .writtenWithPages)
        let replacement = try PDFFixtures.makePDF(for: self) { context, _ in
            PDFFixtures.drawText("The form has moved.", size: 12, at: CGPoint(x: 60, y: 710), in: context)
        }
        try Data(contentsOf: replacement).write(to: book.bookFileURL, options: .atomic)

        XCTAssertNil(LibraryViewModel.settledText(
            of: book, pageReaderVersion: .some(PageReaderVersions.current(for: .pdf)), access: .live
        ))
        let record = try BookInfo.load(from: book.tmbDirectory)
        XCTAssertEqual(record.state.textCacheFingerprint?.source.digest, book.textCacheFingerprint?.source.digest)
        XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: book, access: .live), .stale)
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: book)), fixture.bytes)
    }

    /// An edit can keep the file size and date. Once a comparison finds
    /// different bytes, the edit check must see them too.
    func testPrintedPDFUpgradeTakesAnEditWithTheSameSizeAndDate() async throws {
        let world = try makeIntegrationWorld("Edited PDF")
        let fixture = try catalogue(in: world)
        let url = MarkdownCacheService.cacheURL(for: fixture.book)
        let stamp = try XCTUnwrap(fixture.book.textCacheFingerprint?.cache)
        let edited = Data(String(decoding: fixture.bytes, as: UTF8.self).replacingOccurrences(of: "March", with: "April").utf8)
        XCTAssertNotEqual(edited, fixture.bytes)
        try edited.write(to: url, options: .atomic)
        try setModificationTime(of: url, nanoseconds: stamp.modificationTimeNanoseconds)
        XCTAssertEqual(stamp.comparison(with: FileStamp(of: url)), .same)
        XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: fixture.book, access: .live), .stale)

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        XCTAssertEqual(try Data(contentsOf: url), edited)
        XCTAssertEqual(row.editedText?.cacheDigest, FingerprintHasher.md5.digestOfData(edited))
        XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .pdf))
        assertPlaces(of: row, areAt: Self.cataloguePlaces, in: try MarkdownCacheService.loadFromCache(for: row))
    }

    /// A PDF read before pages is read again with every place exactly where
    /// it was, since its pages add only markers, and gains its five labelled
    /// pages. The comparison with the file read without pages is timed for
    /// each PDF in TestData and printed.
    func testAPDFKeepsItsPlacesExactlyAndGainsItsPages() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade PDF")
        let fixture = try makeBookBeforePages(sample: "pdf/labelled-pages.pdf", places: Self.pdfPlaces, in: world)
        let before = try XCTUnwrap(fixture.book.readingPosition)
        let bookmarkBefore = try XCTUnwrap(fixture.book.bookmarks.first)

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        let content = try MarkdownCacheService.loadFromCache(for: row)
        XCTAssertEqual(content.pages.breaks.map(\.label), ["i", "ii", "1", "2", "A-1"])
        XCTAssertEqual(row.pageReaderVersion, try XCTUnwrap(PageReaderVersions.current(for: .pdf)))
        // Not a number moved.
        XCTAssertEqual(row.readingPosition?.chapterIndex, before.chapterIndex)
        XCTAssertEqual(row.readingPosition?.characterOffset, before.characterOffset)
        XCTAssertEqual(row.bookmarks.first?.chapterIndex, bookmarkBefore.chapterIndex)
        XCTAssertEqual(row.bookmarks.first?.characterOffset, bookmarkBefore.characterOffset)
        assertPlaces(of: row, areAt: Self.pdfPlaces, in: content)

        // How long the comparison with the file takes, for the report.
        for name in ["test_formatted.pdf", "test_with_outline.pdf"] {
            let copy = try makeSandboxDirectory("Pages Upgrade Timing").appendingPathComponent(name)
            try FileManager.default.copyItem(at: requireFile(name), to: copy)
            let book = try world.importBook(from: copy)
            let started = Date()
            _ = try MarkdownCacheService.extractedMarkdown(for: book, includesPages: false)
            print("PAGES_COMPARISON_SECONDS: \(name): \(Date().timeIntervalSince(started))")
        }
    }

    /// A braille book read before pages is read again at the next launch,
    /// with every place where it was, since its pages add only markers, and
    /// gains its braille pages (PG12, V07): the Grade 1 sample's two, the
    /// second inside the paragraph it goes on. Its content.md is the file's
    /// text without pages, so no copy of it is kept, and it keeps its table.
    func testABrailleBookKeepsItsPlacesExactlyAndGainsItsBraillePages() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Braille")
        let fixture = try makeBrailleBookBeforePages(in: world)
        let before = try XCTUnwrap(fixture.book.readingPosition)
        let bookmarkBefore = try XCTUnwrap(fixture.book.bookmarks.first)

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        let content = try MarkdownCacheService.loadFromCache(for: row)
        XCTAssertEqual(content.pages.breaks.map(\.label), ["1", "2"])
        XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .braille))
        XCTAssertEqual(row.brailleTable, Self.brailleTable)
        // Not a number moved.
        XCTAssertEqual(row.readingPosition?.characterOffset, before.characterOffset)
        XCTAssertEqual(row.bookmarks.first?.characterOffset, bookmarkBefore.characterOffset)
        assertPlaces(of: row, areAt: Self.braillePlaces, in: content)
        XCTAssertEqual(keptCopies(of: row), [])
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [])
    }

    /// Recover a missing print number from a BRF once. Both places and
    /// every word stay where they were, and the next pass has no work.
    func testAnEarlierBrailleReadingGainsPrintNamesOnce() async throws {
        let world = try makeIntegrationWorld("Print names")
        let file = try copyOfFormatSample("brf/pride-and-prejudice-ch1-grade1.brf")
        let original = try String(contentsOf: file, encoding: .utf8)
        let first = String(try XCTUnwrap(original.split(whereSeparator: \.isNewline).first))
        let number = try XCTUnwrap(BraillePrintPageNumber.numbers(for: ["47"], code: .unified).first ?? nil)
        let label = brailleASCII(number.cells)
        let top = first.padding(toLength: 40 - label.count, withPad: " ", startingAt: 0) + label
        try original.replacingOccurrences(of: first, with: top).write(to: file, atomically: true, encoding: .utf8)
        let fixture = try BraillePreferences.$tableForImports.withValue(Self.brailleTable) {
            try makeBookBeforePages(
                file: file, places: Self.braillePlaces, withPages: true,
                changingText: { $0.replacingOccurrences(of: MarkdownMarker.printPageComment("47"), with: "") },
                stamp: "1.5.1", in: world
            )
        }
        XCTAssertNil(fixture.oldText.printPages)
        await runBatch(in: world)
        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        let content = try MarkdownCacheService.loadFromCache(for: row)
        XCTAssertEqual(content.pages.breaks.map(\.label), ["1", "2"])
        XCTAssertEqual(content.printPages?.breaks.map(\.label), ["47", "2"])
        XCTAssertEqual(allText(of: content), allText(of: fixture.oldText))
        XCTAssertEqual(row.readingPosition?.characterOffset, fixture.book.readingPosition?.characterOffset)
        XCTAssertEqual(row.bookmarks.first?.characterOffset, fixture.book.bookmarks.first?.characterOffset)
        assertPlaces(of: row, areAt: Self.braillePlaces, in: content)
        XCTAssertEqual(keptCopies(of: row), [])
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [])
    }

    /// A paged book from 0.6.13 is due once even if its words happen
    /// to read the same. Both the row and the record must keep the stamp.
    func testBrailleFromReader140IsUpdatedOnce() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Braille 140")
        let fixture = try BraillePreferences.$tableForImports.withValue(Self.brailleTable) {
            try makeBookBeforePages(
                sample: "brf/pride-and-prejudice-ch1-grade1.brf", places: Self.braillePlaces,
                withPages: true, stamp: "1.4.0", in: world
            )
        }
        XCTAssertTrue(PageReaderVersions.isDueForPages(fixture.book))

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        let current = try XCTUnwrap(PageReaderVersions.current(for: .braille))
        XCTAssertEqual(row.pageReaderVersion, current)
        XCTAssertEqual(try BookInfo.load(from: row.tmbDirectory).state.pageReaderVersion, current)
        assertPlaces(of: row, areAt: Self.braillePlaces, in: try MarkdownCacheService.loadFromCache(for: row))
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [])
    }

    /// A BRL, which has no pages, shares braille's page reader (V07): read
    /// before pages, it is read again once at the next launch, keeps its
    /// content.md byte for byte, gains no pages, keeps no copy, and is
    /// stamped, so no later launch reads it.
    func testABRLIsReadAgainOnceKeepingItsTextAndIsStamped() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade BRL")
        let places = FixturePlaces(position: "taken it", bookmark: "Netherfield is taken", skippedHeading: nil)
        let fixture = try makeBrailleBookBeforePages(sample: "brl/pride-and-prejudice-ch1-grade1.brl", places: places, in: world)
        XCTAssertTrue(PageReaderVersions.isDueForPages(fixture.book))

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: row)), fixture.bytes)
        XCTAssertTrue(try MarkdownCacheService.loadFromCache(for: row).pages.isEmpty)
        XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .braille))
        XCTAssertEqual(keptCopies(of: row), [])
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [])
    }

    /// A braille book that cannot be read for its pages, because one of this
    /// Mac's tables it was read with has changed since (review R2: reading it
    /// again could move its text), keeps its text and is stamped "+failed" at
    /// once, since the table stays changed (B79); no later launch reads it.
    func testABrailleBookWhoseTableChangedIsStampedForGood() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Braille Failure")
        let fixture = try makeBrailleBookBeforePages(adjustingBook: { book in
            book.brailleTable = "mac:fixture-changed.ctb"
            book.brailleTableVersion = "0.0.1-not-this-mac"
        }, in: world)
        XCTAssertTrue(PageReaderVersions.isDueForPages(fixture.book))
        let current = try XCTUnwrap(PageReaderVersions.current(for: .braille))

        await runBatch(in: world)
        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        XCTAssertEqual(row.pageReaderVersion, current + "+failed")
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: row)), fixture.bytes)
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [])
    }

    /// A contracted British book, which liblouis's British table read badly
    /// ("bridge1" for "bridge,"), is read again at the next launch, and its
    /// places follow their words through all that changes round them (B155).
    /// TextMouth's own export writes its file.
    func testABritishBrailleBookIsReadAgainAndItsPlacesFollowTheirWords() async throws {
        let table = "en_GB.tbl"
        try XCTSkipIf(BrailleTableCatalog.table(withID: table) == nil, "This Mac has no VoiceOver braille tables")
        let world = try makeIntegrationWorld("Pages Upgrade British Braille")
        let folder = try makeSandboxDirectory("British BRF")
        let file = folder.appendingPathComponent("tea-shop.brf")
        try BrailleDocumentWriter.brf(
            of: Self.teaShop.map { BrailleBlock.paragraph(text: $0) }, options: BrailleExportOptions(table: table), workingIn: folder
        ).write(to: file)
        let places = FixturePlaces(position: "went over to the window", bookmark: "The shop had nineteen", skippedHeading: nil)
        let fixture = try BraillePreferences.$tableForImports.withValue(table) {
            try makeBookBeforePages(
                file: file, places: places, withPages: true, changingText: Self.asLiblouisReadBritishBraille, stamp: "1.2.0", in: world
            )
        }

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        let content = try MarkdownCacheService.loadFromCache(for: row)
        XCTAssertEqual(allText(of: content).components(separatedBy: .newlines).filter { !$0.isEmpty }, Self.teaShop)
        XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .braille))
        XCTAssertEqual(row.brailleTable, table)
        XCTAssertEqual(keptCopies(of: row), [])
        assertPlaces(of: row, areAt: places, in: content)
    }

    /// A plain text book read before pages is read again at the next launch
    /// and gains the pages its form feeds begin (PG13, V07), the sample's
    /// four, with every place where it was, since pages add only markers to
    /// plain text, and no copy of its text kept.
    func testAPlainTextBookGainsTheFormFeedPagesItHolds() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Form Feeds")
        let fixture = try makeBookBeforePages(sample: "txt-pages/form-feeds.txt", places: Self.formFeedPlaces, in: world)
        let before = try XCTUnwrap(fixture.book.readingPosition)

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        let content = try MarkdownCacheService.loadFromCache(for: row)
        XCTAssertEqual(content.pages.breaks.map(\.label), ["1", "2", "3", "4"])
        XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .txt))
        XCTAssertEqual(row.readingPosition?.characterOffset, before.characterOffset)
        assertPlaces(of: row, areAt: Self.formFeedPlaces, in: content)
        XCTAssertEqual(keptCopies(of: row), [])
    }

    /// A plain text book with no form feed between words, as most are, is
    /// read again once at the next launch, keeps its content.md byte for
    /// byte, gains no pages, and is stamped, so no later launch reads it.
    func testAPlainTextBookWithoutFormFeedsIsReadOnceAndKeepsItsText() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Plain Text")
        let places = FixturePlaces(position: "Mr. Bennet replied", bookmark: "Bingley.", skippedHeading: nil)
        let fixture = try makeBookBeforePages(sample: "brf/pride-and-prejudice-ch1.txt", places: places, in: world)
        XCTAssertTrue(PageReaderVersions.isDueForPages(fixture.book))

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: row)), fixture.bytes)
        XCTAssertTrue(try MarkdownCacheService.loadFromCache(for: row).pages.isEmpty)
        XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .txt))
        XCTAssertEqual(keptCopies(of: row), [])
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [])
    }

    /// A Japanese plain text book that page reader 1.0.1 read with a heading
    /// at nearly every line (B198) is read again at the next launch, as the
    /// paragraphs it has, without a space at their lines' ends (B159). Its
    /// position and bookmark stay on their words, and the skip of a line that
    /// is no heading now waits.
    func testAJapaneseTextOfFalseHeadingsIsReadAgainWithItsPlacesOnTheirWords() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade False Headings")
        let file = try makeSandboxDirectory("Japanese Text").appendingPathComponent("ferry.txt")
        try Data(FerryStory.text(joiningLinesBy: "\n").utf8).write(to: file)
        let skipped = "見上げた。風が強ければ船は出ない。"
        let fixture = try makeBookBeforePages(
            file: file, places: FixturePlaces(position: "荷物の一つを", bookmark: "子どもたちは", skippedHeading: skipped),
            withPages: true, changingText: Self.asAHeadingAtEachLine, stamp: "1.0.1", in: world
        )
        XCTAssertEqual(fixture.oldText.allHeadings.count, FerryStory.blocks.joined().count { $0.count >= 3 })

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        let content = try MarkdownCacheService.loadFromCache(for: row)
        XCTAssertEqual(content.chapters.map(\.text), [FerryStory.text(joiningLinesBy: "")])
        XCTAssertEqual(content.allHeadings, [])
        XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .txt))
        assertPlaces(of: row, areAt: FixturePlaces(position: "荷物の一つを", bookmark: "子どもたちは", skippedHeading: nil), in: content)
        XCTAssertEqual(row.skippedHeadings ?? [], [])
        XCTAssertEqual(row.waitingSkippedHeadings?.map(\.label), [skipped])
        XCTAssertEqual(keptCopies(of: row), [])
    }

    /// A Japanese Word document whose line breaks page reader 1.3.0 wrote as
    /// the ends of wrapped lines, which would run together now (B159), is
    /// read again at the next launch, and each line is a line. Its position
    /// and bookmark, saved while such an end was read as a space, stay on
    /// their words, and no copy of its text is kept.
    func testAWordDocumentWhoseLinesWouldRunTogetherIsReadAgain() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Word Lines")
        let places = FixturePlaces(position: "荷物の一つを", bookmark: "子どもたちは", skippedHeading: nil)
        let textThen = [FerryStory.text(joiningLinesBy: " ")]
        let (position, bookmark) = (try Self.place(of: places.position, in: textThen), try Self.place(of: places.bookmark, in: textThen))
        let (positionWords, bookmarkWords) = (try SavedPlace.anchor(at: position, in: textThen), try SavedPlace.anchor(at: bookmark, in: textThen))
        let fixture = try makeBookBeforePages(
            file: wordDocument(of: FerryStory.blocks), places: places, withPages: true, changingText: Self.withPlainLineEnds, stamp: "1.3.0",
            adjustingBook: { book in
                book.readingPosition = ReadingPosition(
                    characterOffset: position.offset, globalCharacterOffset: position.offset, anchor: positionWords
                )
                book.bookmarks = [Bookmark(
                    number: 1, chapterIndex: bookmark.chapter, characterOffset: bookmark.offset, label: "Marked", anchor: bookmarkWords
                )]
            },
            in: world
        )
        XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: fixture.book, access: .live), .readAgain)

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        let content = try MarkdownCacheService.loadFromCache(for: row)
        XCTAssertEqual(content.chapters.map(\.text), [FerryStory.text(joiningLinesBy: "\n")])
        XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .docx))
        assertPlaces(of: row, areAt: places, in: content)
        XCTAssertEqual(keptCopies(of: row), [])
    }

    /// Word 1.6.2 never saw a footnote under another filename. Upgrade
    /// just these packages once, preserving both places and a taken edit.
    func testOnlyRenamedWordPartsNeedAReadingAfterEquations() async throws {
        let body = docxDocumentXML(docxParagraph(docxRun("Fit the bolt before tightening the nut")
            + #"<w:r><w:footnoteReference w:id="1"/></w:r>"#))
        let notes = docxNotesXML(root: "footnotes", docxNote("footnote", id: 1, text: "Use a lock washer"))
        let ordinary = try makeDOCXPackage(document: body, footnotes: notes)
        XCTAssertFalse(DOCXParser.usesRenamedParts(at: ordinary))
        let links = pptxRelationshipsXML([("notes", "footnotes", "../notes.xml")])
        for edited in [false, true] {
            let world = try makeIntegrationWorld("Pages Upgrade Named Word Notes \(edited)")
            let file = try makeDOCXPackage(document: body, otherParts: [
                DOCXParser.Part.documentRelationships: links, "notes.xml": notes
            ])
            let places = FixturePlaces(position: "bolt before", bookmark: "the nut", skippedHeading: nil)
            let fixture = try makeBookBeforePages(
                file: file, places: places, withPages: true,
                changingText: { $0.replacingOccurrences(of: "\n\nUse a lock washer", with: "") },
                recordingEdit: edited, stamp: "1.6.2", in: world
            )
            XCTAssertTrue(PageReaderVersions.isDueForPages(fixture.book))
            await runBatch(in: world)
            let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
            let content = try MarkdownCacheService.loadFromCache(for: row)
            XCTAssertEqual(content.chapters.contains { $0.text.contains("Use a lock washer") }, !edited)
            if edited { XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: row)), fixture.bytes) }
            assertPlaces(of: row, areAt: places, in: content)
            XCTAssertFalse(PageReaderVersions.isDueForPages(row))
        }
    }

    /// A damaged part first discovered by the upgrade is no reason to
    /// replace text the older reading already supplied, nor to read the
    /// file again at every launch.
    func testNewlyNamedButBrokenNotesLeaveTheInstalledTextAlone() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Broken Word Notes")
        let story = docxParagraph(docxRun("Fit the bolt before tightening the nut")
            + #"<w:r><w:footnoteReference w:id="1"/></w:r>"#)
        let file = try makeDOCXPackage(document: docxDocumentXML(story), otherParts: [
            DOCXParser.Part.documentRelationships: pptxRelationshipsXML([("notes", "footnotes", "/notes.xml")]),
            "notes.xml": "<w:footnotes>"
        ])
        let places = FixturePlaces(position: "bolt before", bookmark: "the nut", skippedHeading: nil)
        let earlier = try makeBookBeforePages(
            file: file, places: places, withPages: true, changingText: { $0 + "\n\nUse a lock washer" }, stamp: "1.6.2", in: world
        )
        await runBatch(in: world)
        let row = try XCTUnwrap(world.library.bookByID(earlier.book.id))
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: row)), earlier.bytes)
        assertPlaces(of: row, areAt: places, in: try MarkdownCacheService.loadFromCache(for: row))
        XCTAssertFalse(PageReaderVersions.isDueForPages(row))
    }

    /// A Word document whose pictures page reader 1.4.0 left out is read again
    /// at the next launch with their descriptions (DR35). Its places stay on
    /// their words: one in a paragraph that got a description, a bookmark at the
    /// very start, before which the cover's words now stand, and a skipped
    /// heading. The cover's page counts now, as Word counts it. A text the user
    /// edited stays as it is.
    func testAWordDocumentWhosePicturesAreReadNowKeepsItsPlaces() async throws {
        let withoutPictures: @Sendable (String) -> String = {
            $0.replacingOccurrences(of: "!\\[[^\\]]*\\]\\(<>\\)", with: "", options: .regularExpression)
        }
        for isEdited in [false, true] {
            let world = try makeIntegrationWorld("Pages Upgrade Word Pictures \(isEdited)")
            let places = FixturePlaces(position: "with a level", bookmark: "The Mill Report", skippedHeading: "The Stones")
            let fixture = try makeBookBeforePages(
                file: makeDOCXPackage(document: docxDocumentXML(MillReport.body())), places: places, withPages: true,
                changingText: withoutPictures, recordingEdit: isEdited, stamp: "1.4.0", in: world
            )
            XCTAssertEqual(fixture.book.bookmarks.map(\.characterOffset), [0])

            await runBatch(in: world)

            let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
            let content = try MarkdownCacheService.loadFromCache(for: row)
            XCTAssertEqual(content.chapters.map { $0.text.hasPrefix(isEdited ? "The Mill Report" : "Cover\n\nThe Mill Report") }, [true])
            assertPlaces(of: row, areAt: places, in: content)
            XCTAssertEqual(keptCopies(of: row), [])
            if isEdited {
                XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: row)), fixture.bytes)
            } else {
                XCTAssertEqual(content.pages.breaks.map(\.label), ["1", "2"])
                XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: .docx))
            }
        }
    }

    /// An OpenDocument text and a slide deck from before their pictures were
    /// marked (B257) are read again at the next launch. The words, and so every
    /// place and page, are what they were, but for a description that is only the
    /// name of a picture's file, in whose place a note says that the picture has
    /// none (FR62): a position within a description, a bookmark after the file's
    /// name, and a skipped heading stay on their words. A text the user edited
    /// stays as it is.
    func testBooksWhosePicturesAreMarkedNowKeepTheirPlaces() async throws {
        func picture(_ words: String) -> String { "<draw:frame><draw:image/><svg:desc>\(words)</svg:desc></draw:frame>" }
        let document = "<text:h text:outline-level=\"1\">The Quay</text:h><text:p>Low water.\(picture("A crane over the quay"))</text:p>"
            + "<text:h text:outline-level=\"1\">The Mole</text:h><text:p>Mind the steps\(picture("mole.png"))</text:p><text:p>Berth nine is dry.</text:p>"
        let slides = [
            pptxTitle("The Quay") + pptxShape(pptxParagraph("Low water.")) + pptxPicture(description: "A crane over the quay"),
            pptxTitle("The Mole") + pptxShape(pptxParagraph("Mind the steps")) + pptxPicture(description: "mole.png")
                + pptxShape(pptxParagraph("Berth nine is dry.")),
        ].map { pptxSlideXML($0) }
        /// The document under a name an import takes for one: it goes by the extension, and `makeODT` names its packages as archives.
        func makeNamedDocument() throws -> URL {
            let file = try makeSandboxDirectory("Marked Pictures").appendingPathComponent("Quay.odt")
            try FileManager.default.moveItem(at: makeODT(body: document), to: file)
            return file
        }
        // What the readers wrote before: each description a plain paragraph, and the file's name where the note stands now.
        let unmarked: @Sendable (String) -> String = {
            $0.replacingOccurrences(of: "!\\[[^\\]]*\\]\\(<>\\)<!-- picture: none [^>]*-->", with: "mole.png", options: .regularExpression)
                .replacingOccurrences(of: "!\\[([^\\]]*)\\]\\(<>\\)", with: "$1", options: .regularExpression)
        }
        for (format, earlier, heading) in [(BookFormat.odt, "1.1.0", "The Mole"), (.slides, "1.0.0", "Slide 2: The Mole")] {
            let places = FixturePlaces(position: "over the quay", bookmark: "nine is dry", skippedHeading: heading)
            for isEdited in [false, true] {
                let what = "\(format), edited: \(isEdited)"
                let world = try makeIntegrationWorld("Pages Upgrade Marked Pictures \(format) \(isEdited)")
                let fixture = try makeBookBeforePages(
                    file: format == .odt ? makeNamedDocument() : makePPTXPackage(slides: slides), places: places,
                    withPages: true, changingText: unmarked, recordingEdit: isEdited, stamp: earlier, in: world
                )
                XCTAssertEqual(fixture.book.format, format)
                XCTAssertEqual(fixture.oldText.chapters.flatMap(\.pictures), [], what)
                XCTAssertTrue(fixture.oldText.chapters.contains { $0.text.contains("steps\n\nmole.png\n\nBerth") }, what)

                await runBatch(in: world)

                let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
                let content = try MarkdownCacheService.loadFromCache(for: row)
                assertPlaces(of: row, areAt: places, in: content)
                XCTAssertEqual(keptCopies(of: row), [], what)
                XCTAssertEqual(content.pages.breaks.map(\.label), fixture.oldText.pages.breaks.map(\.label), what)
                if isEdited {
                    XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: row)), fixture.bytes, what)
                } else {
                    let note = PictureWording.noDescription + "\n\n"
                    XCTAssertEqual(
                        content.chapters.map(\.text),
                        fixture.oldText.chapters.map { $0.text.replacingOccurrences(of: "mole.png\n\n", with: note) }, what
                    )
                    XCTAssertEqual(content.chapters.flatMap(\.pictures).count, 2, what)
                    XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: format), what)
                }
            }
        }
    }

    /// A rich text and an OpenDocument book from before their links, tables, and
    /// lists' numbers were kept (FR125) are read again at the next launch. The
    /// words are what they were, but the cells of a row, each a paragraph then,
    /// are one now: a position in a cell, a bookmark in a later row, and a
    /// skipped heading after the table stay on their words. A book from before
    /// commas stood between cells (B26) gets them too, or nothing would keep its
    /// cells apart, but doesn't record them, which would have the listener's
    /// other devices read it again.
    func testBooksWhoseLinksAndTablesAreKeptNowKeepTheirPlaces() async throws {
        let table = [["Knot", "Use"], ["Bowline", "A loop that holds"], ["Reef", "Bundles of twine"]]
        let heading = #"\pard\s1\outlinelevel0 "#
        let rich = #"{\rtf1\ansi{\stylesheet{\s1\outlinelevel0 heading 1;}}"# + heading + #"Rope Work\par\pard See "#
            + #"{\field{\*\fldinst HYPERLINK "https://example.org/index"}{\fldrslt the index}}.\par"#
            + table.map { #"\trowd\cellx3000\cellx6000\pard\intbl "# + $0.joined(separator: #"\cell "#) + #"\cell\row"# + "\n" }.joined()
            + #"\pard{\pntext 3.\tab}{\*\pn\pnlvlbody\pndec\pnstart3}Dress the end\par"# + heading + #"Splices\par\pard Tuck each strand.\par}"#
        let rows = table.map { row in
            "<table:table-row>" + row.map { "<table:table-cell><text:p>\($0)</text:p></table:table-cell>" }.joined() + "</table:table-row>"
        }
        let open = "<text:h text:outline-level=\"1\">Rope Work</text:h><text:p xmlns:xlink=\"http://www.w3.org/1999/xlink\">See "
            + "<text:a xlink:href=\"https://example.org/index\">the index</text:a>.</text:p><table:table>\(rows.joined())</table:table>"
            + "<text:ordered-list><text:list-item text:start-value=\"3\"><text:p>Dress the end</text:p></text:list-item></text:ordered-list>"
            + "<text:h text:outline-level=\"1\">Splices</text:h><text:p>Tuck each strand.</text:p>"
        let folder = try makeSandboxDirectory("Rope Work")
        let files: [(format: BookFormat, earlier: String, url: URL)] = [
            (.rtf, "1.3.0", folder.appendingPathComponent("Ropes.rtf")), (.odt, "1.2.0", folder.appendingPathComponent("Ropes.odt")),
        ]
        try Data(rich.utf8).write(to: files[0].url)
        try FileManager.default.moveItem(at: makeODT(body: open), to: files[1].url)
        // What the readers wrote before: a link's words, a paragraph for each cell, and a list numbered from 1.
        let flattened: @Sendable (String) -> String = {
            $0.replacingOccurrences(of: ContentMarkdown.tableMarker, with: "")
                .replacingOccurrences(of: "\\[([^\\]]*)\\]\\([^)]*\\)", with: "$1", options: .regularExpression)
                .replacingOccurrences(of: "\n| --- | --- |", with: "")
                .replacingOccurrences(of: "\\| ([^|\n]*) \\| ([^|\n]*) \\|\n", with: "$1\n\n$2\n\n", options: .regularExpression)
                .replacingOccurrences(of: "3. ", with: "1. ")
        }
        let places = FixturePlaces(position: "loop that holds", bookmark: "Bundles of twine", skippedHeading: "Splices")
        for (format, earlier, url) in files {
            let world = try makeIntegrationWorld("Pages Upgrade Links And Tables \(format)")
            let fixture = try makeBookBeforePages(
                file: url, places: places, withPages: true, changingText: flattened, stamp: earlier, beforeTableCommas: true, in: world
            )
            XCTAssertEqual(fixture.book.format, format)
            XCTAssertNil(fixture.book.tableReading, "the book must be one from before B26")
            XCTAssertTrue(fixture.oldText.chapters.contains { $0.text.contains("Bowline\n\nA loop that holds\n\nReef") }, "\(format)")

            await runBatch(in: world)

            let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
            let content = try MarkdownCacheService.loadFromCache(for: row)
            XCTAssertTrue(content.chapters.contains { $0.text.contains("Bowline, A loop that holds\n\nReef, Bundles of twine") }, "\(format)")
            XCTAssertNil(row.tableReading, "\(format)")
            let markdown = try String(contentsOf: MarkdownCacheService.cacheURL(for: row), encoding: .utf8)
            for markup in ["[the index](<https://example.org/index>)", "| Bowline | A loop that holds |", "3. Dress the end"] {
                XCTAssertTrue(markdown.contains(markup), "\(format): \(markdown)")
            }
            assertPlaces(of: row, areAt: places, in: content)
            XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: format))
            XCTAssertEqual(keptCopies(of: row), [])
        }
    }

    /// Spreadsheets, Pages and Numbers documents, whose books had no stamp, and
    /// Keynote presentations are read again once for their new readers (FU16,
    /// B258): each place stays on its words around what changed, no copy of the
    /// old text is kept, since TextMouth wrote it, and no later launch reads the
    /// book again, one whose text is as before included. So is an OpenDocument
    /// text whose table hides a row (B506).
    func testSheetsAndIWorkDocumentsReadAgainKeepTheirPlaces() async throws {
        let card = "<row r=\"1\">\(xlsxText("A1", "Card"))\(xlsxText("B1", "Holder"))</row>"
            + "<row r=\"2\">\(xlsxNumber("A2", "4111111111111111"))\(xlsxText("B2", "Odile Marchetti"))</row>"
            + "<row r=\"3\">\(xlsxNumber("A3", "12"))\(xlsxText("B3", "Per Lindqvist"))</row>"
        let workbook = try makeSheetPackage(named: "Cards.xlsx", parts: xlsxParts(sheets: [XLSXTestSheet(name: "Cards", rows: card)]))
        /// What the earlier iWork reader wrote for a picture and for the notes.
        let earlierWords: @Sendable (String) -> String = {
            $0.replacingOccurrences(of: "!\\[([^\\]]*)\\]\\(<>\\)", with: "Picture: $1", options: .regularExpression)
                .replacingOccurrences(of: "Speaker notes:\\s+", with: "Notes: ", options: .regularExpression)
        }
        // A place follows its words for certain where four or more in a row are as before; in a text of six words it would be guessed.
        let stock = odsRow(odsCell("Cut length of every board"))
            + #"<table:table-row-group table:display="false">"# + odsRow(odsCell("Cost")) + "</table:table-row-group>"
            + odsRow(odsCell("Finished length of every board"))
        let outline = try makeODSPackage(content: odsContentXML(odsTable("Stock", stock)))
        let letterText = odfContent(body: """
            <text:h text:outline-level="1">Stock</text:h><text:p>Cut length of every board</text:p>\
            <table:table><table:table-row table:visibility="collapse"><table:table-cell><text:p>Cost</text:p></table:table-cell></table:table-row>\
            </table:table><text:p>Finished length of every board</text:p>
            """)
        // An import goes by the file's name, so the letter needs one of its own.
        let letter = try makeSheetPackage(
            named: "Letter.odt", parts: ["mimetype": "application/vnd.oasis.opendocument.text", "content.xml": letterText]
        )
        /// What the earlier readers wrote of the hidden row.
        let earlierCost: @Sendable (String) -> String = { $0.replacingOccurrences(of: "Finished length", with: "Cost\n\nFinished length") }
        let stockPlaces = FixturePlaces(position: "Cut length", bookmark: "Finished length", skippedHeading: "Stock")
        let cases: [(file: URL, stamp: String?, places: FixturePlaces, earlier: (@Sendable (String) -> String)?)] = [
            (outline, "1.1.1", stockPlaces, earlierCost), (letter, "1.3.2", stockPlaces, earlierCost),
            (workbook, nil, FixturePlaces(position: "Marchetti", bookmark: "Lindqvist", skippedHeading: "Cards"),
             { $0.replacingOccurrences(of: "4111111111111111", with: "4.111111111E+15") }),
            (try copyOfFormatSample("pages/allotment-minutes.pages"), nil,
             FixturePlaces(position: "numbered one to thirty", bookmark: "bring labelled", skippedHeading: "Rota"), earlierWords),
            (try copyOfFormatSample("numbers/plant-sale.numbers"), nil,
             FixturePlaces(position: "Runner beans", bookmark: "Odile and Per", skippedHeading: "Trays"), nil),
            (try copyOfFormatSample("keynote/tide-table-talk.key"), "1.0.0",
             FixturePlaces(position: "the harbour photograph", bookmark: "two troughs", skippedHeading: "Slide 2"), earlierWords),
        ]
        for (file, stamp, places, earlier) in cases {
            let what = file.lastPathComponent
            let world = try makeIntegrationWorld("Pages Upgrade \(file.pathExtension)")
            let fixture = try makeBookBeforePages(file: file, places: places, withPages: true, changingText: earlier, stamp: stamp, in: world)
            XCTAssertTrue(PageReaderVersions.isDueForPages(fixture.book), what)

            await runBatch(in: world)

            let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
            assertPlaces(of: row, areAt: places, in: try MarkdownCacheService.loadFromCache(for: row))
            let bytes = try Data(contentsOf: MarkdownCacheService.cacheURL(for: row))
            XCTAssertEqual(bytes == fixture.bytes, earlier == nil, "\(what): read by the new reader")
            XCTAssertEqual(
                bytes, Data(try XCTUnwrap(MarkdownCacheService.extractedText(for: row, includesPages: true)?.markdown).utf8), what)
            XCTAssertEqual(keptCopies(of: row), [], what)
            XCTAssertNil(row.editedText, what)
            XCTAssertEqual(row.pageReaderVersion, PageReaderVersions.current(for: row.format), what)
            XCTAssertFalse(PageReaderVersions.isDueForPages(row), what)
        }
    }

    /// A book whose file is missing, or no longer extracts, gives nothing to
    /// compare its text with, nor pages to read (PG16). It keeps content.md
    /// byte for byte, is stamped with a failure note, not recorded as
    /// edited, and logged, once (B79). No later launch chooses either book,
    /// where before each failed at every launch. What may have failed only
    /// for a moment (PG16 review, finding 5) is `RefusedRereadTests`'.
    func testABookWhoseFileIsMissingOrUnreadableIsStampedAndThenLeftAlone() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Unreadable")
        let missing = try makeBookBeforePages(sample: Self.epubSample, in: world)
        try FileManager.default.removeItem(at: missing.book.bookFileURL)
        let damaged = try makeBookBeforePages(
            sample: "pdf/labelled-pages.pdf", places: Self.pdfPlaces, damagingSource: true, in: world
        )
        world.library.library.books = [missing.book, damaged.book]

        await runBatch(in: world)
        // The next launch chooses neither book.
        await runBatch(in: world)

        // Each book and its stamp: "+failed" after the version of its own
        // format's page reader, which differs for the EPUB and the PDF.
        let pdfReader = try XCTUnwrap(PageReaderVersions.current(for: .pdf))
        for (fixture, stamp) in [(missing, Self.epubReader + "+failed"), (damaged, pdfReader + "+failed")] {
            let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
            XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: row)), fixture.bytes)
            XCTAssertEqual(row.pageReaderVersion, stamp)
            XCTAssertEqual(try BookInfo.load(from: row.tmbDirectory).state.pageReaderVersion, stamp)
            XCTAssertNil(row.editedText, "a book that could not be compared was recorded as edited")
            XCTAssertEqual(debugLogLines(containing: "TEXT_CACHE_FAILED: \(row.title):").count, 1)
            XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [])
        }
    }

    /// Text changed since its record, beside a file that is gone or no
    /// longer extracts, may be an edit saved while TextMouth was closed,
    /// which that file can't tell. The check for such an edit decides, so it
    /// is recorded as one, and stays once a file is there again (B79).
    func testAnEditBesideAFileThatCannotBeReadIsKept() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Edit Beside No File")
        let gone = try makeBookBeforePages(sample: Self.epubSample, in: world)
        let sample = try Data(contentsOf: gone.book.bookFileURL)
        let damaged = try makeBookBeforePages(sample: Self.epubSample, damagingSource: true, in: world)
        let edited = Data(String(decoding: gone.bytes, as: UTF8.self).replacingOccurrences(of: "crate", with: "carton").utf8)
        XCTAssertNotEqual(edited, gone.bytes, "the edit should change the text")
        for book in [gone.book, damaged.book] {
            try edited.write(to: MarkdownCacheService.cacheURL(for: book), options: .atomic)
        }
        try FileManager.default.removeItem(at: gone.book.bookFileURL)
        world.library.library.books = [gone.book, damaged.book]

        await runBatch(in: world)
        for book in [gone.book, damaged.book] {
            try assertRecordedAsEdited(XCTUnwrap(world.library.bookByID(book.id)), holding: edited)
            try sample.write(to: book.bookFileURL, options: .atomic)
        }
        await runBatch(in: world)

        for book in [gone.book, damaged.book] {
            let row = try XCTUnwrap(world.library.bookByID(book.id))
            XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: row)), edited, "the edit was read over")
            try assertRecordedAsEdited(row, holding: edited)
        }
    }

    /// The batch ends with one line in the debug log that sums up its
    /// re-read for pages (PG16), which no listener hears: here one book
    /// given its pages, one kept as changed, and one skipped with its file
    /// missing. A batch that chooses no book for its pages says nothing of
    /// them.
    func testTheBatchSumsUpItsReReadForPagesInOneLine() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Summary")
        let plain = try makeBookBeforePages(sample: Self.epubSample, in: world)
        let changed = try makeBookBeforePages(
            sample: Self.epubSample, changingText: { $0.replacingOccurrences(of: "crate", with: "carton") }, in: world
        )
        let missing = try makeBookBeforePages(sample: "pdf/labelled-pages.pdf", places: Self.pdfPlaces, in: world)
        try FileManager.default.removeItem(at: missing.book.bookFileURL)
        world.library.library.books = [plain.book, changed.book, missing.book]
        let summary = "PAGES_UPGRADE_SUMMARY: 1 given pages, 1 replaced keeping a copy, 0 kept as changed, "
            + "1 skipped (0 in the cloud, 1 missing), 0 failed"
        let summariesBefore = debugLogLines(containing: summary).count

        await runBatch(in: world)

        XCTAssertEqual(debugLogLines(containing: summary).count, summariesBefore + 1)
        let anySummary = "PAGES_UPGRADE_SUMMARY:"
        let afterFirst = debugLogLines(containing: anySummary).count
        await runBatch(in: world)
        XCTAssertEqual(debugLogLines(containing: anySummary).count, afterFirst, "a batch that chose no book summed up pages")
    }

    /// A batch that wrote a book's content.md with its pages and stopped
    /// before it committed the record, as a quit leaves it, is finished at
    /// the next launch (PG16): content.md is exactly what the file gives
    /// with pages, so it is TextMouth's own text. Only the row and the
    /// record are stamped; the text is not read again, nor taken for an
    /// edit saved while TextMouth was closed, and the places stay.
    func testTextWrittenWithPagesBeforeAStopIsOnlyStamped() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Stopped")
        let fixture = try makeBookBeforePages(sample: "pdf/labelled-pages.pdf", places: Self.pdfPlaces, in: world)
        // What the stopped batch wrote, while the record still describes the
        // text from before pages.
        let cacheURL = MarkdownCacheService.cacheURL(for: fixture.book)
        let withPages = Data(try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: fixture.book, includesPages: true)).utf8)
        XCTAssertNotEqual(withPages, fixture.bytes, "the pages should change content.md")
        try withPages.write(to: cacheURL, options: .atomic)

        await runBatch(in: world)

        XCTAssertEqual(try Data(contentsOf: cacheURL), withPages, "the text was written again")
        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        let record = try BookInfo.load(from: fixture.book.tmbDirectory).state
        let pdfReader = try XCTUnwrap(PageReaderVersions.current(for: .pdf))
        XCTAssertEqual(row.pageReaderVersion, pdfReader, "the row was not stamped")
        XCTAssertEqual(record.pageReaderVersion, pdfReader, "the record was not stamped")
        XCTAssertNil(row.editedText, "TextMouth's own text was taken for an edit")
        XCTAssertNil(record.editedText, "TextMouth's own text was taken for an edit")
        XCTAssertEqual(row.readingPosition?.characterOffset, fixture.book.readingPosition?.characterOffset)
        XCTAssertEqual(row.bookmarks.first?.characterOffset, fixture.book.bookmarks.first?.characterOffset)
        let content = try MarkdownCacheService.loadFromCache(for: row)
        XCTAssertEqual(content.pages.breaks.map(\.label), ["i", "ii", "1", "2", "A-1"])
        assertPlaces(of: row, areAt: Self.pdfPlaces, in: content)
        XCTAssertEqual(debugLogLines(containing: "PAGES_SKIPPED_CHANGED_TEXT: \(row.title)").count, 0)
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [], "the next launch would look again")
    }

    // MARK: - Text an Earlier Page Reader Wrote (V05)

    /// A book an earlier page reader wrote, whose stamp notes no failure
    /// and whose content.md is as its record describes it, is read again
    /// with the newer reader, its places following their words, and no copy
    /// of its text is kept (V05). Compared, it would have been copied: it
    /// matches neither reading of its file, as after any change of a page
    /// reader, which would copy every book of the format.
    func testTextAnEarlierPageReaderWroteIsReadAgainWithoutACopy() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Earlier Reader")
        let fixture = try makeBookBeforePages(
            sample: Self.epubSample, withPages: true, changingText: Self.asAnEarlierReaderWroteIt,
            stamp: Self.earlierReader, in: world
        )
        let withPages = Data(try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: fixture.book, includesPages: true)).utf8)
        let withoutPages = Data(try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: fixture.book, includesPages: false)).utf8)
        XCTAssertNotEqual(fixture.bytes, withPages, "the text should differ from what the reader writes now")
        XCTAssertNotEqual(fixture.bytes, withoutPages, "the text should differ from the file's without pages")
        XCTAssertTrue(PageReaderVersions.isOutdated(fixture.book))
        XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: fixture.book, access: .live), .readAgain)

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: row)), withPages, "the book was not read again")
        XCTAssertEqual(keptCopies(of: row), [], "a copy was kept of text an earlier reader wrote")
        XCTAssertEqual(debugLogLines(containing: "PAGES_REPLACED_TEXT: \(row.title);").count, 0)
        XCTAssertEqual(row.pageReaderVersion, Self.epubReader, "the row was not stamped")
        XCTAssertEqual(try BookInfo.load(from: row.tmbDirectory).state.pageReaderVersion, Self.epubReader, "the record was not stamped")
        XCTAssertNil(row.editedText, "the text read again was recorded as an edit")
        assertPlaces(of: row, areAt: Self.epubPlaces, in: try MarkdownCacheService.loadFromCache(for: row))
    }

    /// The same text, when it is an edit Edit Text took (B12), is kept as it
    /// is: a stamp that notes no failure never reads over an edit.
    func testAnEditOfTextAnEarlierPageReaderWroteIsKept() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Earlier Reader Edit")
        let fixture = try makeBookBeforePages(
            sample: Self.epubSample, withPages: true, changingText: Self.asAnEarlierReaderWroteIt,
            recordingEdit: true, stamp: Self.earlierReader, in: world
        )

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: row)), fixture.bytes, "the edit was read over")
        XCTAssertEqual(keptCopies(of: row), [])
        try assertRecordedAsEdited(row, holding: fixture.bytes)
    }

    /// Text an earlier page reader wrote that changed since its record, as
    /// an edit saved while TextMouth was closed, is not read again without a
    /// look: the check for such an edit decides, as before V05, and takes it
    /// as the book's text.
    func testTextChangedSinceItsRecordIsLeftToTheEditCheck() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Earlier Reader Changed")
        let fixture = try makeBookBeforePages(
            sample: Self.epubSample, withPages: true, changingText: Self.asAnEarlierReaderWroteIt,
            stamp: Self.earlierReader, in: world
        )
        let cacheURL = MarkdownCacheService.cacheURL(for: fixture.book)
        let edited = Data(String(decoding: fixture.bytes, as: UTF8.self).replacingOccurrences(of: "crate", with: "carton").utf8)
        XCTAssertNotEqual(edited, fixture.bytes, "the edit should change the text")
        try edited.write(to: cacheURL, options: .atomic)
        XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: fixture.book, access: .live), .stale)

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        XCTAssertEqual(try Data(contentsOf: cacheURL), edited, "the edit saved while TextMouth was closed was read over")
        try assertRecordedAsEdited(row, holding: edited)
    }

    /// A batch that wrote a stamped book's content.md with the newer reader,
    /// then stopped before it committed the record, leaves text its record
    /// does not describe. The check still finds it the newer reader's own
    /// and only stamps the record (PG16), never taking it for an edit saved
    /// while TextMouth was closed, the risk the TODO's V06 names for a
    /// re-read without the compare.
    func testAStoppedBatchsTextForAStampedBookIsOnlyStamped() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Earlier Reader Stopped")
        let fixture = try makeBookBeforePages(
            sample: Self.epubSample, withPages: true, changingText: Self.asAnEarlierReaderWroteIt,
            stamp: Self.earlierReader, in: world
        )
        let cacheURL = MarkdownCacheService.cacheURL(for: fixture.book)
        let withPages = Data(try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: fixture.book, includesPages: true)).utf8)
        try withPages.write(to: cacheURL, options: .atomic)
        XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: fixture.book, access: .live), .writtenWithPages)

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        XCTAssertEqual(try Data(contentsOf: cacheURL), withPages)
        XCTAssertEqual(row.pageReaderVersion, Self.epubReader, "the row was not stamped")
        XCTAssertNil(row.editedText, "TextMouth's own text was taken for an edit")
        XCTAssertEqual(keptCopies(of: row), [])
    }

    /// The same text with no stamp, as from before pages, is compared as
    /// ever (PG16): it matches neither reading of its file, so a copy of it
    /// is kept before the book is read again.
    func testUnstampedTextIsComparedAsBefore() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Unstamped")
        let fixture = try makeBookBeforePages(
            sample: Self.epubSample, withPages: true, changingText: Self.asAnEarlierReaderWroteIt, in: world
        )

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        let copies = keptCopies(of: row)
        XCTAssertEqual(copies.count, 1, "the text without a stamp was not compared")
        XCTAssertEqual(try copies.first.map { try Data(contentsOf: $0) }, fixture.bytes)
        XCTAssertEqual(row.pageReaderVersion, Self.epubReader, "the row was not stamped")
    }

    /// A book stamped "+failed" by an earlier reader, while its file was
    /// missing, keeps its old text. Once its file is back and the reader has
    /// changed, the book is chosen again and compared, its stamp noting a
    /// failure: text changed by hand is copied before the book is read
    /// again, and text that is the file's own is read again with no copy.
    func testAFailedStampIsComparedOnceItsFileIsBack() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Failed Stamp")
        let failed = Self.earlierReader + "+failed"
        let changed = try makeBookBeforePages(
            sample: Self.epubSample, changingText: { $0.replacingOccurrences(of: "crate", with: "carton") },
            stamp: failed, in: world
        )
        let same = try makeBookBeforePages(sample: Self.epubSample, stamp: failed, in: world)
        world.library.library.books = [changed.book, same.book]
        XCTAssertTrue(PageReaderVersions.isOutdated(changed.book), "a newer reader should choose the book again")

        await runBatch(in: world)

        let changedRow = try XCTUnwrap(world.library.bookByID(changed.book.id))
        let copies = keptCopies(of: changedRow)
        XCTAssertEqual(copies.count, 1, "the text was not compared")
        XCTAssertEqual(try copies.first.map { try Data(contentsOf: $0) }, changed.bytes)
        let sameRow = try XCTUnwrap(world.library.bookByID(same.book.id))
        XCTAssertEqual(keptCopies(of: sameRow), [])
        for row in [changedRow, sameRow] {
            XCTAssertEqual(row.pageReaderVersion, Self.epubReader, "the row was not stamped")
            XCTAssertFalse(try MarkdownCacheService.loadFromCache(for: row).pages.isEmpty, "the book gained no pages")
        }
    }

    /// A "+failed-once" stamp keeps its meaning (PG16): the book is read once
    /// more, even at the current reader's version, and, its stamp noting a
    /// failure, its text is compared first.
    func testAFailedOnceStampIsReadOnceMoreAndCompared() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Failed Once")
        let fixture = try makeBookBeforePages(
            sample: Self.epubSample, changingText: { $0.replacingOccurrences(of: "crate", with: "carton") },
            stamp: Self.epubReader + "+failed-once", in: world
        )
        XCTAssertTrue(PageReaderVersions.isOutdated(fixture.book), "the book is not read once more")

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        XCTAssertEqual(keptCopies(of: row).count, 1, "the text was not compared")
        XCTAssertEqual(row.pageReaderVersion, Self.epubReader, "the row was not stamped")
    }

    /// Edit Text shortens a book's Markdown before an editor opens it (V06).
    /// The text can still be waiting to be compared: its file was in the
    /// cloud at every launch, the run for its pages failed, or its stamp was
    /// lost in an older TextMouth. Shortened, it is still the file's own
    /// text, so nothing is kept as if the listener had changed it.
    func testTextThatEditTextShortenedIsStillTheFilesOwn() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Shortened")
        let kinds: [(stamp: String?, withPages: Bool)] = [(nil, false), (Self.epubReader + "+failed-once", false), (nil, true)]
        let fixtures = try kinds.map {
            try makeBookBeforePages(sample: Self.epubSample, withPages: $0.withPages, stamp: $0.stamp, in: world)
        }
        world.library.library.books = fixtures.map(\.book)
        for fixture in fixtures {
            _ = try await world.library.textEditBaseline(of: fixture.book, access: .live).get()
            let shortened = try Data(contentsOf: MarkdownCacheService.cacheURL(for: fixture.book))
            XCTAssertLessThan(shortened.count, fixture.bytes.count, "nothing was shortened")
        }

        await runBatch(in: world)

        for fixture in fixtures {
            let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
            XCTAssertEqual(keptCopies(of: row), [], "a copy was kept of text nobody changed")
            XCTAssertNil(row.editedText, "TextMouth's own text was taken for an edit")
            XCTAssertEqual(row.pageReaderVersion, Self.epubReader, "the row was not stamped")
            let content = try MarkdownCacheService.loadFromCache(for: row)
            XCTAssertFalse(content.pages.isEmpty, "the book gained no pages")
            assertPlaces(of: row, areAt: Self.epubPlaces, in: content)
        }
    }

    // MARK: - Books open in a reader (ST01)

    /// A book a reader has open, which the batch reads again for its pages,
    /// shows its pages once the batch has: the reader takes the new text in
    /// place of the one it loaded, silently, with its cursor on the same
    /// words and the book's page reader recorded.
    func testABookOpenInAReaderShowsItsPagesOnceTheBatchReadsIt() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Open Reader")
        let fixture = try makeBookBeforePages(sample: Self.epubSample, in: world)
        let reader = world.openReader(for: fixture.book)
        // This test is async, so the load, which ends on the main queue, is
        // waited for by yielding the main actor.
        await waitForReaderToLoadYielding(reader)
        // The reader registers its book as open as it loads.
        await waitForMainQueueTurnAsync() // the published set follows a turn after the registry (B22)
        XCTAssertTrue(world.library.openBookIDs.contains(fixture.book.id))
        let noted = TextPlace(chapter: reader.currentChapterIndex, offset: reader.currentCharacterOffset)
        XCTAssertTrue(try XCTUnwrap(reader.content).pages.isEmpty, "the reader should start without pages")

        await runBatch(in: world)

        // The new text reaches the reader through the main queue, a moment
        // after the batch reports.
        let deadline = Date().addingTimeInterval(10)
        while reader.content?.chapters.contains(where: { !$0.pages.isEmpty }) != true && Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(
            reader.content?.chapters.contains { !$0.pages.isEmpty } == true,
            "the reader never showed the book's pages"
        )
        let content = try XCTUnwrap(reader.content)
        XCTAssertEqual(reader.book.pageReaderVersion, Self.epubReader)
        // The cursor follows its words, in the same chapter. Its offset is
        // judged by the words there, not by the number: the second reading
        // removes the page number after a page break from the text.
        assertText(
            in: content, chapter: reader.currentChapterIndex, offset: reader.currentCharacterOffset,
            begins: Self.epubPlaces.position, "cursor", file: #filePath, line: #line
        )
        XCTAssertEqual(reader.currentChapterIndex, noted.chapter, "the cursor changed chapter")
    }

    /// A book no reader has open keeps no text for a reader: the batch reads
    /// it again as before, and its row and record gain the pages.
    func testABookNotOpenKeepsNoTextForAReader() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade No Reader")
        let fixture = try makeBookBeforePages(sample: Self.epubSample, in: world)
        XCTAssertFalse(world.library.openBookIDs.contains(fixture.book.id))
        XCTAssertFalse(world.library.audioEditActivity.isOpenInReader(fixture.book.id))

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        let content = try MarkdownCacheService.loadFromCache(for: row)
        XCTAssertFalse(content.pages.isEmpty, "the book gained no pages")
        XCTAssertEqual(row.pageReaderVersion, Self.epubReader)
        assertPlaces(of: row, areAt: Self.epubPlaces, in: content)
    }

    /// The batch reaches the books open in readers first, and keeps every
    /// other order as it was.
    func testOpenBooksComeFirstInTheBatch() {
        // One book per name, made apart so no subscript is needed.
        func book(_ name: String) -> Book { Book(title: name, format: .txt, filePath: "/\(name).txt", md5Hash: name) }
        let (a, b, c, d) = (book("a"), book("b"), book("c"), book("d"))
        let books = [a, b, c, d]

        XCTAssertEqual(LibraryViewModel.openBooksFirst(books, open: [c.id, a.id]).map(\.id), [a.id, c.id, b.id, d.id])
        XCTAssertEqual(LibraryViewModel.openBooksFirst(books, open: []).map(\.id), books.map(\.id))
        XCTAssertEqual(LibraryViewModel.openBooksFirst(books, open: [d.id]).map(\.id), [d.id, a.id, b.id, c.id])
    }

    // MARK: - The Switch

    /// The app ships with the launch re-read switched on (PG16): a book of a
    /// format with pages, from before pages, is due for them without the
    /// test seam.
    func testTheReReadIsSwitchedOnAsTheAppShipsIt() {
        XCTAssertTrue(PageReaderVersions.launchRereadIsOn)
        let epub = Book(title: "Before Pages", format: .epub, filePath: "/tmp/before-pages.epub", md5Hash: "m", folderPath: "")
        XCTAssertTrue(PageReaderVersions.isDueForPages(epub), "a book from before pages is not due for them")
    }

    /// With the launch re-read switched off, as a build may set it, the batch
    /// reads no book again for its pages. An EPUB from before pages is not
    /// chosen at all; a PDF from before pages whose row lags its record (as
    /// a crash leaves it) is chosen for its cache format and recovered from
    /// its record, as before PG09. Both keep content.md byte for byte, with
    /// no pages, no page reader, and their places, and the log names
    /// neither. A book read from its file now still gains its pages and
    /// records its page reader.
    func testWithTheSwitchOffTheBatchReadsNoBookAgainForPages() async throws {
        PageReaderVersions._setLaunchRereadForTesting(false)
        let world = try makeIntegrationWorld("Pages Upgrade Switched Off")
        let untouched = try makeBookBeforePages(sample: Self.epubSample, in: world)
        let behind = try makeBookBeforePages(sample: "pdf/labelled-pages.pdf", places: Self.pdfPlaces, in: world)
        var behindRow = behind.book
        behindRow.cacheFormatVersion = "3.0.3"
        XCTAssertTrue(MarkdownCacheService.isCacheOutdated(stored: behindRow.cacheFormatVersion))
        world.library.library.books = [untouched.book, behindRow]
        XCTAssertEqual(
            LibraryViewModel.booksNeedingCacheUpdate([untouched.book, behindRow], access: .live).map(\.id),
            [behindRow.id],
            "only the row behind its record is chosen"
        )

        await runBatch(in: world)

        for fixture in [untouched, behind] {
            let row = try XCTUnwrap(world.library.bookByID(fixture.book.id))
            let cacheURL = MarkdownCacheService.cacheURL(for: row)
            XCTAssertEqual(try Data(contentsOf: cacheURL), fixture.bytes, "\(row.format) was read again for pages")
            XCTAssertTrue(try MarkdownCacheService.loadFromCache(for: row).pages.isEmpty, "\(row.format)")
            XCTAssertNil(row.pageReaderVersion, "\(row.format)")
            XCTAssertNil(try BookInfo.load(from: row.tmbDirectory).state.pageReaderVersion, "\(row.format)")
            XCTAssertEqual(row.cacheFormatVersion, MarkdownCacheService.currentCacheVersion, "\(row.format)")
            XCTAssertEqual(row.readingPosition?.characterOffset, fixture.book.readingPosition?.characterOffset, "\(row.format)")
            XCTAssertEqual(debugLogLines(containing: "PAGES_SKIPPED_CHANGED_TEXT: \(row.title)").count, 0)
            XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [], "\(row.format)")
        }

        let readNow = try world.importBook(from: copyOfFormatSample(Self.epubSample, named: "Read Now.epub"))
        XCTAssertEqual(readNow.pageReaderVersion, PageReaderVersions.current(for: .epub))
        XCTAssertFalse(try MarkdownCacheService.loadFromCache(for: readNow).pages.isEmpty, "a book read now gained no pages")
    }

    /// A format with no reader version still needs no launch update.
    func testABookWithoutPagesIsNeverChosen() throws {
        let world = try makeIntegrationWorld("Pages Upgrade Email")
        let source = try makeSandboxDirectory("Pages Upgrade Email Source").appendingPathComponent("Order.eml")
        try Data("From: shop@example.org\r\nSubject: Order\r\n\r\nWe posted the order today.\r\n".utf8).write(to: source)
        let book = try world.importBook(from: source)

        XCTAssertEqual(book.format, .email)
        XCTAssertNil(book.pageReaderVersion)
        XCTAssertFalse(PageReaderVersions.isOutdated(book))
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([book], access: .live), [])
    }

    /// A newly imported Markdown file has the footnote reader's stamp
    /// even when it holds no notes, so it needs no work at launch.
    func testNewMarkdownWithoutNotesIsAlreadyCurrent() throws {
        let world = try makeIntegrationWorld("Pages Upgrade Text")
        let source = try makeSandboxDirectory("Pages Upgrade Text Source").appendingPathComponent("Plain Notes.md")
        try Data("Lamps were lit along the quay.\n".utf8).write(to: source)
        let book = try world.importBook(from: source)

        XCTAssertEqual(book.format, .markdown)
        XCTAssertEqual(book.pageReaderVersion, "1.0.0")
        XCTAssertFalse(PageReaderVersions.isOutdated(book))
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([book], access: .live), [])
    }

    /// A book open in Edit Text is left alone by the automatic launch upgrade:
    /// content.md, its page reader stamp, and its saved places stay untouched
    /// while the session is active, and upgrade cleanly once the session ends.
    func testLaunchUpgradeLeavesBookOpenInEditTextAlone() async throws {
        let world = try makeIntegrationWorld("Pages Upgrade Edit Text Open")
        let fixture = try makeBookBeforePages(sample: Self.epubSample, in: world)
        let baseline = try BookTextEditSessions.baseline(of: fixture.book, access: .live).get()
        BookTextEditSessions.shared.begin(fixture.book.id, BookTextEditSessions.Session(baseline: baseline, report: { _, _ in }))
        addTeardownBlock { BookTextEditSessions.shared.end(fixture.book.id) }

        await runBatch(in: world)

        let during = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: during)), fixture.bytes)
        XCTAssertEqual(keptCopies(of: during), [])
        XCTAssertEqual(during.pageReaderVersion, fixture.book.pageReaderVersion)
        XCTAssertEqual(during.readingPosition, fixture.book.readingPosition)
        XCTAssertEqual(during.bookmarks, fixture.book.bookmarks)

        BookTextEditSessions.shared.end(fixture.book.id)
        await runBatch(in: world)

        let after = try XCTUnwrap(world.library.bookByID(fixture.book.id))
        XCTAssertEqual(after.pageReaderVersion, Self.epubReader)
        assertPlaces(of: after, areAt: Self.epubPlaces, in: try MarkdownCacheService.loadFromCache(for: after))
    }

    // MARK: - Fixtures

    /// The EPUB sample with page-break elements, a TOC, and a page list.
    private static let epubSample = "epub3-pages/page-list.epub"

    /// The version of the EPUB page reader now, which every EPUB read by
    /// this TextMouth is stamped with.
    private static let epubReader = PageReaderVersions.current(for: .epub) ?? "none"

    /// The places the EPUB fixture saves, each by the words it begins at:
    /// after the page break "1", where the batch's second reading removes
    /// that number from the text.
    private static let epubPlaces = FixturePlaces(position: "somebody signed", bookmark: "coil of cable", skippedHeading: "Opening the Crate")

    /// The places the Ghosts fixture saves, which are in the MOBI 6 half's chapters (nine) and in the KF8 half's (five).
    private static let ghostsPlaces = FixturePlaces(
        position: "The mist still lies heavy over the landscape", bookmark: "Th\u{E9}\u{E2}tre Libre", skippedHeading: "ACT THIRD.")

    /// The places the PDF fixture saves.
    private static let pdfPlaces = FixturePlaces(position: "This is page four.", bookmark: "This is page five.", skippedHeading: nil)

    /// The table the braille fixture is imported with: the Grade 1 UEB its
    /// sample is written in.
    private static let brailleTable = "en-ueb-g1.ctb"

    /// The places the braille fixture saves: one on the second braille page,
    /// at its first words, inside the paragraph that goes on there.
    private static let braillePlaces = FixturePlaces(
        position: "taken it", bookmark: "Netherfield is taken", skippedHeading: "Chapter I"
    )

    /// The paragraphs of the British braille fixture.
    private static let teaShop = [
        "Odette kept the tea shop by the bridge, and every morning she swept the step before the first bus came.",
        "One Tuesday a letter lay on the mat. It had no stamp, no name, and a great deal of glue.",
        "She read it twice, went over to the window, and laughed until the kettle boiled.",
        "\"Is it bad news?\" said the postman, who had seen the light and come in to get warm.",
        "\"It is from my brother,\" she said. \"He wants 4,500 spoons by Friday, and he will not say why.\"",
        "The shop had nineteen spoons, if you counted the one with no handle.",
    ]

    /// The text of `teaShop` as TextMouth 0.6.10 read its British braille,
    /// with liblouis's own table, made from the Markdown it reads now.
    private static let asLiblouisReadBritishBraille: @Sendable (String) -> String = { markdown in
        [
            ("4\\,500", "4;ejj"), ("\\,", "1"), ("4;ejj", "4\\,ejj"), ("lay", "£1y"), ("and a", "anda"), ("laughed", "£1ughed"),
            ("light", "£9ght"), ("warm", "w//more"), ("It is from", "X is from"),
        ].reduce(markdown) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    /// The text of `FerryStory` as TextMouth 0.6.10 wrote it from a plain
    /// text file: each line of three characters or more a heading.
    private static let asAHeadingAtEachLine: @Sendable (String) -> String = { _ in
        FerryStory.blocks.joined().map { $0.count < 3 ? $0 : "## " + $0 }.joined(separator: "\n\n")
    }

    /// A Word document of `paragraphs`, each given as its lines, with a line
    /// break between them.
    private func wordDocument(of paragraphs: [[String]]) throws -> URL {
        let body = paragraphs.map { lines in
            docxParagraph(lines.map { docxRun($0) }.joined(separator: "<w:r><w:br/></w:r>"))
        }
        return try makeDOCXPackage(document: docxDocumentXML(body.joined()))
    }

    /// A Word document's text as page reader 1.3.0 wrote it: each line break
    /// a plain line feed.
    private static let withPlainLineEnds: @Sendable (String) -> String = {
        $0.replacingOccurrences(of: "  \n", with: "\n")
    }

    /// The places the form feed fixture saves: one at page 2's first words,
    /// inside a paragraph, one at page 4's, and the heading before it.
    private static let formFeedPlaces = FixturePlaces(
        position: "before it crosses", bookmark: "In winter the evening", skippedHeading: "WINTER SERVICE"
    )

    /// The braille sample `sample` (the Grade 1 BRF unless named) as
    /// `makeBookBeforePages` leaves a book from before pages, with `places`
    /// and `adjustingBook` as it takes them, imported with the Grade 1 table
    /// the samples are written in.
    private func makeBrailleBookBeforePages(
        sample: String = "brf/pride-and-prejudice-ch1-grade1.brf",
        places: FixturePlaces = PagesUpgradeTests.braillePlaces,
        adjustingBook: ((inout Book) -> Void)? = nil,
        in world: IntegrationWorld
    ) throws -> BookBeforePages {
        try BraillePreferences.$tableForImports.withValue(Self.brailleTable) {
            try makeBookBeforePages(sample: sample, places: places, adjustingBook: adjustingBook, in: world)
        }
    }

    /// The stamp of a page reader earlier than any format's now, as a book
    /// carries once its format's reader has changed (V05): "0.9.0" stands
    /// for "1.0.3" once the reader is "1.0.4".
    private static let earlierReader = "0.9.0"

    /// The EPUB sample's text with pages as an earlier page reader wrote
    /// it, for V05: its first page is labelled otherwise than this reader
    /// labels it, so the text matches neither reading of the book's file,
    /// with pages or without, while its words are the same.
    private static let asAnEarlierReaderWroteIt: @Sendable (String) -> String = {
        $0.replacingOccurrences(of: "<!-- page: 1 -->", with: "<!-- page: one -->")
    }

    /// Where a fixture saves its position, its bookmark, and, when it has
    /// one, the heading it skips, each by the words there.
    private struct FixturePlaces {
        let position: String
        let bookmark: String
        let skippedHeading: String?
    }

    /// A book as it was before its format had pages, or, for V05, as an
    /// earlier page reader left it.
    private struct BookBeforePages {
        /// The book as its record holds it: no page reader (or the stamp the
        /// fixture gave), content.md without pages (or with them), and
        /// places saved in that text.
        let book: Book
        /// The text content.md holds.
        let oldText: DocumentContent
        /// The bytes of content.md.
        let bytes: Data
    }

    /// Imports a copy of `sample`, or `file`, and puts the book back into the
    /// state before pages: content.md is what the file gives without page markers
    /// (with `changingText` applied, for a text changed by hand), committed
    /// to a record that names no page reader (and, with `recordingEdit`,
    /// names the content.md as an edit Edit Text took), with a position, a
    /// bookmark, and a skipped heading saved at `places` in that text. With
    /// `damagingSource`, the book's file is then replaced by bytes no reader
    /// can read, which the record's fingerprint describes, as a file this
    /// build no longer extracts. With `withPages`, content.md is what the
    /// file gives with its page markers, which `changingText` can make an
    /// earlier page reader's (`asAnEarlierReaderWroteIt`), and `stamp` is
    /// the page reader the record names (V05). With `adjustingBook`, the row
    /// is changed as it says before its record is written. With
    /// `beforeTableCommas`, the book is one read before B26, whose text and
    /// record know nothing of commas. The book's title is made unique so that
    /// its log lines can be counted.
    private func makeBookBeforePages(
        sample: String = PagesUpgradeTests.epubSample,
        file: URL? = nil,
        places: FixturePlaces? = nil,
        withPages: Bool = false,
        changingText: ((String) -> String)? = nil,
        recordingEdit: Bool = false,
        damagingSource: Bool = false,
        stamp: String? = nil,
        beforeTableCommas: Bool = false,
        adjustingBook: ((inout Book) -> Void)? = nil,
        kindleHalf: MOBIBook.HybridChoice? = nil,
        in world: IntegrationWorld
    ) throws -> BookBeforePages {
        let places = places ?? Self.epubPlaces
        var book = try world.importBook(from: file ?? copyOfFormatSample(sample))
        book.title = "Pages Upgrade \(UUID().uuidString)"
        let cacheURL = MarkdownCacheService.cacheURL(for: book)
        if beforeTableCommas {
            // A record keeps the reading that its row has lost, so the import's goes.
            try FileManager.default.removeItem(at: book.tmbDirectory.appendingPathComponent(PackageFileNames.bookInfoFileName))
            book = try TextPipelineFixtures.asReadBeforeB26(book)
        }

        // The text as it was written before pages, or with them.
        var markdown = try XCTUnwrap(
            MarkdownCacheService.extractedText(for: book, includesPages: withPages, kindleHalf: kindleHalf)?.markdown)
        if let changingText {
            let changed = changingText(markdown)
            XCTAssertNotEqual(changed, markdown, "the change should alter the text")
            markdown = changed
        }
        let bytes = Data(markdown.utf8)
        try bytes.write(to: cacheURL, options: .atomic)
        let oldText = try MarkdownCacheService.loadFromCache(for: book)
        let chapters = oldText.chapters.map(\.text)

        // The places, saved in that text with their words.
        let measure = TextAnchor.measure(ofTextCachedBy: MarkdownCacheService.currentCacheVersion)
        let position = try Self.place(of: places.position, in: chapters)
        let bookmark = try Self.place(of: places.bookmark, in: chapters)
        book.readingPosition = ReadingPosition(
            chapterIndex: position.chapter,
            characterOffset: position.offset,
            globalCharacterOffset: oldText.globalOffset(chapterIndex: position.chapter, localOffset: position.offset),
            anchor: oldText.anchor(at: position, measuredIn: measure)
        )
        book.bookmarks = [Bookmark(
            number: 1, chapterIndex: bookmark.chapter, characterOffset: bookmark.offset,
            label: "Marked", anchor: oldText.anchor(at: bookmark, measuredIn: measure)
        )]
        if let label = places.skippedHeading {
            let heading = try XCTUnwrap(oldText.allHeadings.first { $0.text == label }, "no heading \"\(label)\"")
            let start = TextPlace(chapter: heading.chapterIndex, offset: heading.characterOffset)
            book.setSkippedHeadings([SkippedHeading(heading, anchor: oldText.anchor(at: start, measuredIn: measure))])
        }

        if damagingSource {
            try Data("These bytes are no book at all.".utf8).write(to: book.bookFileURL, options: .atomic)
        }

        // The record describes that content.md as current, written by no
        // page reader, or by the one `stamp` names.
        var index = oldText.contentIndex.replacingFormat(book.format)
        index.textCacheFingerprint = TextCacheFingerprint(
            source: try XCTUnwrap(FileFingerprint(of: book.bookFileURL, hasher: .md5)),
            cache: try XCTUnwrap(FileFingerprint(of: cacheURL, hasher: .md5))
        )
        book.applyContentAnalysis(index, cacheFormatVersion: MarkdownCacheService.currentCacheVersion)
        book.pageReaderVersion = stamp
        adjustingBook?(&book)
        book.editedText = recordingEdit
            ? index.textCacheFingerprint.map { EditedText(cacheDigest: $0.cache.digest, takenAt: Date()) }
            : nil
        try book.saveBookInfoThrowing(contentIndex: index)
        LibraryPersistenceService.flushPendingSave()

        // The book as the record holds it, which is the library's row.
        let recorded = Book(
            record: try BookInfo.load(from: book.tmbDirectory),
            filePath: book.filePath,
            folderPath: book.folderPath,
            tmbDirectoryName: book.tmbDirectoryName
        )
        world.library.library.books = [recorded]
        return BookBeforePages(book: recorded, oldText: oldText, bytes: bytes)
    }

    /// Asserts that the batch, given an EPUB from before pages whose
    /// content.md `change` altered, keeps one copy of that content.md beside
    /// it holding its bytes, logs `PAGES_REPLACED_TEXT` naming the copy once,
    /// and reads the book again with its pages, its places on their words,
    /// stamped and recorded as no edit. The world is named `worldName`.
    /// - Returns: The world, the fixture, and the book's row after the batch.
    @discardableResult
    private func assertReplacedKeepingACopy(
        _ worldName: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        change: @escaping (String) -> String
    ) async throws -> (world: IntegrationWorld, fixture: BookBeforePages, row: Book) {
        let world = try makeIntegrationWorld(worldName)
        let fixture = try makeBookBeforePages(sample: Self.epubSample, changingText: change, in: world)

        await runBatch(in: world)

        let row = try XCTUnwrap(world.library.bookByID(fixture.book.id), file: file, line: line)
        let copies = keptCopies(of: row)
        XCTAssertEqual(copies.count, 1, "no copy of the text was kept", file: file, line: line)
        let copy = try XCTUnwrap(copies.first, file: file, line: line)
        XCTAssertEqual(try Data(contentsOf: copy), fixture.bytes, "the copy does not hold the text read over", file: file, line: line)
        XCTAssertEqual(
            debugLogLines(containing: "PAGES_REPLACED_TEXT: \(row.title); kept as \(copy.lastPathComponent)").count, 1,
            file: file, line: line
        )
        let content = try MarkdownCacheService.loadFromCache(for: row)
        XCTAssertFalse(content.pages.isEmpty, "the book gained no pages", file: file, line: line)
        XCTAssertEqual(row.pageReaderVersion, Self.epubReader, "the row was not stamped", file: file, line: line)
        XCTAssertNil(row.editedText, "the text read again was recorded as an edit", file: file, line: line)
        assertPlaces(of: row, areAt: Self.epubPlaces, in: content, file: file, line: line)
        return (world, fixture, row)
    }

    /// The copies of text kept beside `book`'s content.md, as
    /// content.md.edited- and a time (`BookTextEditSessions.keepCopy`).
    private func keptCopies(of book: Book) -> [URL] {
        LibraryIndexQuarantine.existingCopies(
            of: MarkdownCacheService.cacheURL(for: book),
            marker: TextMouthPaths.keptTextCopyMarker
        )
    }

    /// Asserts that `row` and its package record both record content.md,
    /// whose bytes are `bytes`, as an edit (`Book.editedText`, B12), which
    /// no automatic re-read replaces.
    private func assertRecordedAsEdited(
        _ row: Book, holding bytes: Data, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let digest = MaintenanceFileAccess.live.hasher.digestOfData(bytes)
        XCTAssertEqual(row.editedText?.cacheDigest, digest, "the row records no edit", file: file, line: line)
        XCTAssertEqual(
            try BookInfo.load(from: row.tmbDirectory).state.editedText?.cacheDigest, digest,
            "the record records no edit", file: file, line: line
        )
    }

    /// Where `phrase` begins in the first chapter of `chapters` that holds it.
    private static func place(of phrase: String, in chapters: [String]) throws -> TextPlace {
        let chapter = try XCTUnwrap(chapters.firstIndex { $0.contains(phrase) }, "no chapter holds \"\(phrase)\"")
        return try Phrase.place(of: phrase, inChapter: chapter, of: chapters)
    }

    /// Asserts that `book`'s position and bookmark begin at the words of
    /// `places` in `content`, and that it skips the heading it names, there.
    private func assertPlaces(
        of book: Book, areAt places: FixturePlaces, in content: DocumentContent,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        assertText(
            in: content, chapter: book.readingPosition?.chapterIndex, offset: book.readingPosition?.characterOffset,
            begins: places.position, "position", file: file, line: line
        )
        XCTAssertEqual(book.bookmarks.count, 1, "the bookmark was lost", file: file, line: line)
        assertText(
            in: content, chapter: book.bookmarks.first?.chapterIndex, offset: book.bookmarks.first?.characterOffset,
            begins: places.bookmark, "bookmark", file: file, line: line
        )
        if let label = places.skippedHeading {
            let heading = content.allHeadings.first { $0.text == label }
            XCTAssertNotNil(heading, "no heading \"\(label)\"", file: file, line: line)
            XCTAssertEqual(book.skippedHeadings?.count, 1, "the skipped heading was lost", file: file, line: line)
            XCTAssertEqual(book.skippedHeadings?.first?.chapterIndex, heading?.chapterIndex, "skipped heading's chapter", file: file, line: line)
            XCTAssertEqual(book.skippedHeadings?.first?.characterOffset, heading?.characterOffset, "skipped heading's offset", file: file, line: line)
        }
    }

    /// Asserts that `content`'s chapter `chapter` holds `phrase` at `offset`
    /// (UTF-16), checked without a subscript that could trap.
    private func assertText(
        in content: DocumentContent, chapter: Int?, offset: Int?, begins phrase: String, _ what: String,
        file: StaticString, line: UInt
    ) {
        guard let chapter, let offset, content.chapters.indices.contains(chapter) else {
            XCTFail("the \(what) is gone", file: file, line: line)
            return
        }
        let text = content.chapters[chapter].text as NSString
        guard offset >= 0, offset + phrase.utf16.count <= text.length else {
            XCTFail("the \(what) is past the end of its chapter", file: file, line: line)
            return
        }
        XCTAssertEqual(
            text.substring(with: NSRange(location: offset, length: phrase.utf16.count)), phrase,
            "the \(what) is not on its words", file: file, line: line
        )
    }

    /// Runs the launch's cache batch over the world's library until it ends,
    /// then writes every pending save.
    private func runBatch(in world: IntegrationWorld) async {
        let finished = expectation(description: "The cache batch finished")
        // The batch reports once; a second report must not abort the host.
        finished.assertForOverFulfill = false
        world.library.extractMissingContentCaches { finished.fulfill() }
        await fulfillment(of: [finished], timeout: 120)
        LibraryPersistenceService.flushPendingSave()
    }
}
