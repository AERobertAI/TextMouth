import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// How the Markdown reader reads a table (a finding of TODO T05): the way an
/// HTML table is read (`HTMLReadingText`, TODO T03). Each row, the header row
/// included, is a paragraph of its own, which speech pauses after; within a
/// row, each cell's words are kept apart from the words of the cell before
/// them, by a comma and a space in a book imported since B26 or read again
/// by Redo Text Extraction, and by one space in a book read before; and the
/// table stands apart from the paragraphs before and after it. The reader
/// used to write no boundary anywhere in a table or before it, so the DOCX
/// fixture's table was heard as "Reading (hPa)TrendExpected
/// Conditions1013-1023Steady…".
///
/// DOCX books keep their tables as Markdown tables in content.md, and
/// Markdown books are cached as written, so the reading is decided where
/// content.md is read: a content.md that begins with the table marker
/// (`ContentMarkdown.tableMarker`) reads its tables with commas, and the
/// book records that reading (`Book.tableReading`), so a content.md written
/// again reads them alike. An index saved from an older reading no longer
/// matches the text, so the next load replaces it.
///
/// A DAISY 3 (DTBook) table reaches the reader as the same paragraphs, but
/// through its content.md: the DTBook converter writes each row as a
/// paragraph of its cells' words, with no Markdown table syntax. It used to
/// write `| cell | cell |` rows with no delimiter row, which the reader took
/// for one paragraph and read with its bars.
final class MarkdownTableReadingTests: XCTestCase {

    // MARK: - Rows and Cells

    /// Each row is a paragraph of its cells' words, one space between cells,
    /// and the table is a block of its own between the paragraphs around it.
    func testRowsAreParagraphsOfTheirCellsWords() throws {
        let reading = try read("""
        Barometer notes.

        | Reading (hPa) | Trend |
        | --- | --- |
        | 1013-1023 | Steady |
        | 1003-1013 | Falling |

        Check twice daily.
        """)

        XCTAssertEqual(reading, """
        Barometer notes.

        Reading (hPa) Trend

        1013-1023 Steady

        1003-1013 Falling

        Check twice daily.
        """)
    }

    /// A table that starts on the line right after a paragraph, with no
    /// blank line between, still begins a paragraph of its own.
    func testATableRightBelowAParagraphStillStandsApartFromIt() throws {
        let reading = try read("""
        Pressure chart:
        | Reading | Trend |
        | --- | --- |
        | 1013 | Steady |
        """)

        XCTAssertEqual(reading, "Pressure chart:\n\nReading Trend\n\n1013 Steady")
    }

    /// An empty cell adds nothing: no doubled space where it sits between
    /// two cells, no space after the last words of a row, and no blank
    /// paragraph for a row of empty cells. A row with fewer cells than the
    /// header reads the cells it has.
    func testEmptyCellsAddNoSpacesAndEmptyRowsNoParagraphs() throws {
        let reading = try read("""
        | Gauge | | Notes |
        | --- | --- | --- |
        | Aneroid | | Calibrate monthly |
        | | Mercury | |
        | | | |
        | Last |
        """)

        XCTAssertEqual(reading, "Gauge Notes\n\nAneroid Calibrate monthly\n\nMercury\n\nLast")
    }

    /// A cell's words are read without their formatting, as in a paragraph:
    /// emphasis, code, a link, an image's alternative text, and
    /// strikethrough. An escaped vertical bar is a word of its cell.
    func testCellsKeepTheirWordsWithoutTheirFormatting() throws {
        let reading = try read("""
        | **Bold** words | `inline code` | [a link](https://example.org) | ![alt text](gauge.png) |
        | --- | --- | --- | --- |
        | *one* | two | a \\| b | ~~four~~ |
        """)

        XCTAssertEqual(reading, "Bold words inline code a link alt text\n\none two a | b four")
    }

    /// A table that opens and closes its chapter leaves no space or blank
    /// line at either end of the chapter's text.
    func testATableFillingAChapterLeavesNothingAtItsEnds() throws {
        XCTAssertEqual(try read("| A | B |\n| --- | --- |\n| 1 | 2 |"), "A B\n\n1 2")
    }

    /// Two tables in a row stay two blocks: the last row of the first and
    /// the header row of the second are paragraphs of their own.
    func testTablesBackToBackStayApart() throws {
        let reading = try read("""
        | Morning |
        | --- |
        | 1013 |

        | Evening |
        | --- |
        | 1009 |
        """)

        XCTAssertEqual(reading, "Morning\n\n1013\n\nEvening\n\n1009")
    }

    /// A heading after a table is found where its label begins in the text
    /// that holds the table's separators, so heading navigation lands on it.
    func testHeadingsAfterATableAreFoundWhereTheirLabelsBegin() throws {
        let chapter = try MarkdownDocParser.parseChapter(markdown: """
        # Pressure

        | Reading | Trend |
        | --- | --- |
        | 1013 | Steady |

        ## Wind

        Light winds.
        """)

        XCTAssertEqual(chapter.text, "Pressure\n\nReading Trend\n\n1013 Steady\n\nWind\n\nLight winds.")
        XCTAssertEqual(chapter.headings.map(\.text), ["Pressure", "Wind"])
        XCTAssertEqual(chapter.headings.map(\.characterOffset), [0, utf16Offset(of: "Wind", in: chapter.text)])
    }

    /// A table reads exactly alike whether it reaches the cache as HTML, as
    /// an EPUB or HTML book's does (`HTMLToMarkdownConverter`, TODO T03),
    /// or as a Markdown table, as a DOCX or Markdown book's does: the same
    /// rows as paragraphs, the same cells as words, an empty cell adding
    /// nothing, and the same separation from the paragraphs around it.
    func testATableReadsAsTheSameTableInHTMLReads() throws {
        let markdown = """
        Barometer notes.

        | Reading (hPa) | Trend |
        | --- | --- |
        | 1013-1023 | Steady |
        | | Falling |

        Check twice daily.
        """

        let fromHTML = try read(HTMLToMarkdownConverter.convert(Self.barometerHTML))

        XCTAssertEqual(fromHTML, Self.barometerReading)
        XCTAssertEqual(try read(markdown), fromHTML)
    }

    // MARK: - DAISY 3 (DTBook) Tables

    /// A DTBook table reads exactly as the same table in HTML reads, from a
    /// file laid out as DTBook files are, with line breaks and indentation
    /// between its rows and cells: each row a paragraph of its cells' words,
    /// an empty cell adding nothing, and the table apart from the paragraphs
    /// around it. No Markdown table syntax reaches content.md.
    func testADTBookTableReadsAsTheSameTableInHTMLReads() throws {
        let markdown = try dtbookMarkdown(body: """
            <p>Barometer notes.</p>
            <table>
              <tr>
                <th>Reading (hPa)</th>
                <th>Trend</th>
              </tr>
              <tr>
                <td>1013-1023</td>
                <td>Steady</td>
              </tr>
              <tr>
                <td></td>
                <td>Falling</td>
              </tr>
            </table>
            <p>Check twice daily.</p>
            """)

        XCTAssertFalse(markdown.contains("|"), markdown)
        XCTAssertEqual(try read(markdown), Self.barometerReading)
        XCTAssertEqual(try read(markdown), try read(HTMLToMarkdownConverter.convert(Self.barometerHTML)))
    }

    /// A DTBook table's caption is a paragraph of its own before its rows.
    /// A cell's words are read without their formatting, and words that
    /// would begin Markdown structure where a row begins its line (a
    /// heading's number sign, a list's number or dash, a quotation's angle
    /// bracket) are read as written.
    func testDTBookCaptionsAndCellWordsReadAsWritten() throws {
        let markdown = try dtbookMarkdown(body: """
            <table>
              <caption>Sailings</caption>
              <tr><td># of crossings</td><td><strong>12</strong></td></tr>
              <tr><td>1.</td><td>Harbour <em>to</em> island</td></tr>
              <tr><td>- 5%</td><td>&gt; noon</td></tr>
            </table>
            """)

        XCTAssertEqual(try read(markdown), "Sailings\n\n# of crossings 12\n\n1. Harbour to island\n\n- 5% > noon")
    }

    /// A table in a DTBook cell is a block of its own, as in HTML: its rows
    /// are paragraphs between the words of the row holding it, which come
    /// before and after it in reading order.
    func testADTBookTableInACellReadsBetweenTheWordsOfItsRow() throws {
        let markdown = try dtbookMarkdown(body: """
            <table>
              <tr>
                <td>Ferry</td>
                <td>
                  <table>
                    <tr><td>Monday</td><td>9:00</td></tr>
                    <tr><td>Friday</td><td>17:30</td></tr>
                  </table>
                </td>
                <td>Weather permitting</td>
              </tr>
            </table>
            """)
        let html = "<table><tr><td>Ferry</td><td><table>"
            + "<tr><td>Monday</td><td>9:00</td></tr><tr><td>Friday</td><td>17:30</td></tr>"
            + "</table></td><td>Weather permitting</td></tr></table>"

        XCTAssertEqual(try read(markdown), "Ferry\n\nMonday 9:00\n\nFriday 17:30\n\nWeather permitting")
        XCTAssertEqual(try read(markdown), try read(HTMLToMarkdownConverter.convert(html)))
    }

    // MARK: - Through the Cache

    /// A new Markdown file remains a pipe table in the package. Its
    /// first reading and an ordinary regeneration use the same rule.
    func testNewMarkdownImportKeepsCommasAcrossRebuilds() throws {
        let source = """
        | Port | Fee | Time |
        | --- | --- | --- |
        | Alder Quay | | 4.2! |
        | | Closed | |
        """
        let book = try importBook(writingMarkdown: source)
        let expected = "Port, Fee, Time\n\nAlder Quay, 4.2!\n\nClosed"
        let first = try BookContentAnalysisService.load(book: book)
        XCTAssertEqual(first.content.chapters.first?.text, expected)
        XCTAssertTrue(first.usedPersistedIndex)
        let bytes = try Data(contentsOf: MarkdownCacheService.cacheURL(for: book))
        XCTAssertEqual(bytes, Data((ContentMarkdown.tableMarker + source).utf8))
        let rebuilt = try XCTUnwrap(MarkdownCacheService.generateReportedCacheContent(for: book))
        XCTAssertEqual(rebuilt.content.chapters.first?.text, expected)
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: book)), bytes)
    }

    /// A Markdown file that begins with the marker, as a copy of another
    /// book's content.md does, says nothing by it (B92): a new import reads
    /// its table with commas and is marked once, a book read before B26 keeps
    /// its spaces, and a book with no table records no reading.
    func testAMarkdownFilesOwnMarkerDoesNotDecideItsReading() throws {
        let table = "| Port | Fee |\n| --- | --- |\n| Alder Quay | 4.2 |\n"
        let book = try importBook(writingMarkdown: ContentMarkdown.tableMarker + table)
        let cacheURL = MarkdownCacheService.cacheURL(for: book)
        XCTAssertEqual(book.tableReading, .commas)
        XCTAssertEqual(try String(contentsOf: cacheURL, encoding: .utf8), ContentMarkdown.tableMarker + table)

        let old = try TextPipelineFixtures.asReadBeforeB26(book)
        let rebuilt = try XCTUnwrap(MarkdownCacheService.generateReportedCacheContent(for: old))
        XCTAssertEqual(rebuilt.content.chapters.first?.text, "Port Fee\n\nAlder Quay 4.2")
        XCTAssertEqual(try String(contentsOf: cacheURL, encoding: .utf8), table)

        let plain = try importBook(writingMarkdown: ContentMarkdown.tableMarker + "Ferries leave the north pier at dawn.\n")
        XCTAssertNil(plain.tableReading)
    }

    /// A new import's tables read with commas whatever becomes of its
    /// content.md (B26): lost or emptied, the text is read again from the
    /// book's file with commas, byte for byte as before, since the book
    /// records its reading, as a lost cache of a text file is read again in
    /// its recorded encoding (FMT16). A Markdown book keeps its pipe table,
    /// and an HTML book's rows are flattened; both read alike.
    func testANewImportsCommasOutliveItsContentMarkdown() throws {
        let markdown = try importBook(writingMarkdown: "| Port | Fee |\n| --- | --- |\n| Alder Quay | 4.2 |\n")
        let html = try importBookFile(
            Data("<table><tr><td>Port</td><td>Fee</td></tr><tr><td>Alder Quay</td><td>4.2</td></tr></table>".utf8),
            named: "Quays \(UUID().uuidString.prefix(8)).html"
        )
        for book in [markdown, html] {
            let cacheURL = MarkdownCacheService.cacheURL(for: book)
            let written = try Data(contentsOf: cacheURL)
            XCTAssertTrue(written.starts(with: Data(ContentMarkdown.tableMarker.utf8)), "\(book.format)")
            // Lost, as a content.md deleted, or never brought, is.
            MarkdownCacheService.deleteCache(for: book)
            let rebuilt = try XCTUnwrap(MarkdownCacheService.generateReportedCacheContent(for: book))
            XCTAssertEqual(rebuilt.content.chapters.first?.text, "Port, Fee\n\nAlder Quay, 4.2", "\(book.format)")
            XCTAssertEqual(try Data(contentsOf: cacheURL), written, "\(book.format)")
            // Emptied, as a failed write can leave it.
            try Data().write(to: cacheURL)
            let refilled = try XCTUnwrap(MarkdownCacheService.generateReportedCacheContent(for: book))
            XCTAssertEqual(refilled.content.chapters.first?.text, "Port, Fee\n\nAlder Quay, 4.2", "\(book.format)")
            XCTAssertEqual(try Data(contentsOf: cacheURL), written, "\(book.format)")
        }
    }

    /// A book read straight from its file, as a book is while its content.md
    /// is gone and cannot be written again, reads its tables as its
    /// content.md did (B26): with commas, for a book that records them, so
    /// the places made in that text keep their words. A Markdown book and a
    /// Word book, whose tables stay Markdown tables, and an HTML book, which
    /// the direct reader reads as running text, a space at every boundary.
    func testABookReadStraightFromItsFileReadsItsTablesAsItRecords() throws {
        let books = [
            (try importBook(writingMarkdown: "| Port | Fee |\n| --- | --- |\n| Alder Quay | 4.2 |\n"), "Port, Fee\n\nAlder Quay, 4.2"),
            (try importBookFile(
                Data("<table><tr><td>Port</td><td>Fee</td></tr><tr><td>Alder Quay</td><td>4.2</td></tr></table>".utf8),
                named: "Quays \(UUID().uuidString.prefix(8)).html"
            ), "Port, Fee Alder Quay, 4.2"),
            (try importBook(requireFile("test_book.docx")),
             "Reading (hPa), Trend, Expected Conditions\n\n1013-1023, Steady, Fair weather, light winds"),
        ]
        for (book, rows) in books {
            XCTAssertEqual(book.tableReading, .commas, "\(book.format)")
            MarkdownCacheService.deleteCache(for: book)
            // The package cannot be written, so no content.md is written again.
            let restore = makeReadOnly(book.tmbDirectory)
            let read = try BookContentAnalysisService.load(book: book)
            restore()
            XCTAssertFalse(MarkdownCacheService.cacheExists(for: book), "\(book.format) was not read from its file")
            let text = read.content.chapters.map(\.text).joined(separator: "\n\n")
            XCTAssertTrue(text.contains(rows), "\(book.format): \(text)")
        }
    }

    /// A table read inline, as the words of a heading that holds it are, is
    /// read with commas too, and the book records that it was (B26), as for
    /// a table of its own: its content.md is marked, and lost, it is read
    /// again byte for byte, the heading's words with their commas.
    func testATableInAHeadingIsRecordedAsReadWithCommas() throws {
        let book = try importBookFile(
            Data("<h2>Fares<table><tr><td>Port</td><td>Fee</td></tr></table></h2><p>Ferries leave at dawn.</p>".utf8),
            named: "Fares \(UUID().uuidString.prefix(8)).html"
        )
        let cacheURL = MarkdownCacheService.cacheURL(for: book)
        let written = try Data(contentsOf: cacheURL)
        let opened = try BookContentAnalysisService.load(book: book)
        XCTAssertTrue(opened.content.chapters.first?.text.contains("Port, Fee") == true, "\(opened.content.chapters)")
        XCTAssertTrue(written.starts(with: Data(ContentMarkdown.tableMarker.utf8)))
        XCTAssertEqual(book.tableReading, .commas)

        MarkdownCacheService.deleteCache(for: book)
        _ = try XCTUnwrap(MarkdownCacheService.generateReportedCacheContent(for: book))
        XCTAssertEqual(try Data(contentsOf: cacheURL), written)
    }

    /// A feed's new article is a new book (B26): its table is read with
    /// commas, as a file the listener adds is, with its columns' names too
    /// where their switch is on (FR25), and the book records that it was.
    func testAFeedsNewArticleReadsItsTableAsABookAddedNow() throws {
        let store = preservedColumnNamesSwitch()
        let feed = Feed(
            feedURL: try XCTUnwrap(URL(string: "https://example.com/harbour-notices.xml")),
            folderID: UUID(),
            subscribedDate: Date(timeIntervalSince1970: 1_790_000_000)
        )
        // A feed's downloads go to a folder of the feed's own (FR11).
        addTeardownBlock { try? FileManager.default.removeItem(at: FeedPaths.itemsFolder(of: feed.id, in: TextMouthPaths.root)) }
        let table = "<table><tr><th>Port</th><th>Fee</th></tr><tr><td>Alder Quay</td><td>4.2</td></tr></table>"

        for (names, reading, row) in [(false, TableReading.commas, "Alder Quay, 4.2"), (true, .columnNames, "Port: Alder Quay, Fee: 4.2")] {
            SpreadsheetPreferences.namesColumns.write(names, to: store)
            let item = FeedItem(id: "fares-\(reading)", title: "Winter Fares", firstSeen: Date(timeIntervalSince1970: 1_790_000_000))
            let article = try FeedEpisodeImporter.importArticle(
                html: FeedEpisodeImporter.articleHTML(for: item, of: feed, body: table),
                item: item,
                of: feed,
                dateAdded: Date()
            ).book

            XCTAssertEqual(article.tableReading, reading)
            let text = try MarkdownCacheService.loadFromCache(for: article).chapters.map(\.text).joined(separator: "\n\n")
            XCTAssertTrue(text.contains("Port, Fee\n\n\(row)"), text)
        }
    }

    /// The reading a new import records (B26): in its row and its record,
    /// written only for a book whose text held a table, so every other row
    /// and record is exactly as before. A row that lost it takes the
    /// record's back, a row made from the record has it, and a value a later
    /// TextMouth wrote reads as none without failing the row.
    func testANewImportRecordsItsTableReadingInItsRowAndRecord() throws {
        let book = try importBook(writingMarkdown: "| Port | Fee |\n| --- | --- |\n| Alder Quay | 4.2 |\n")
        let plain = try importBook(writingMarkdown: "Ferries leave the north pier at dawn.\n")
        XCTAssertEqual(book.tableReading, .commas)
        XCTAssertNil(plain.tableReading, "a book with no table records a reading")
        let info = try BookInfo.load(from: book.tmbDirectory)
        XCTAssertEqual(info.metadata.tableReading, .commas)
        XCTAssertNil(try BookInfo.load(from: plain.tmbDirectory).metadata.tableReading)

        var lost = book
        lost.tableReading = nil
        let stored = StoredBookRecord(info: info, keepsContentIndex: true)
        XCTAssertEqual(lost.bookInfo(replacing: stored, contentIndex: nil).metadata.tableReading, .commas)
        let fromRecord = Book(record: info, filePath: book.filePath, folderPath: "", tmbDirectoryName: book.tmbDirectoryName)
        XCTAssertEqual(fromRecord.tableReading, .commas)
        var caughtUp = lost
        ContentAnalysisSummary(recovered: lost, record: fromRecord).apply(to: &caughtUp)
        XCTAssertEqual(caughtUp.tableReading, .commas)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var row = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(book)) as? [String: Any])
        XCTAssertEqual(row["tableReading"] as? String, "commas")
        XCTAssertNil(try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(plain)) as? [String: Any])["tableReading"])
        row["tableReading"] = "tabs"
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let later = try decoder.decode(Book.self, from: JSONSerialization.data(withJSONObject: row))
        XCTAssertNil(later.tableReading)
        XCTAssertEqual(later.title, book.title)
    }

    /// A new HTML import flattens cells once. Empty cells and the
    /// paragraph wrappers used by rich text do not add separators.
    func testNewHTMLImportSeparatesOnlyCellsThatHaveWords() throws {
        let html = "<table><tr><td><p>Alder Quay</p></td><td></td><td>4.2!</td><td hidden>5</td></tr>"
            + "<tr><td>Closed</td></tr></table>"
        let book = try importBookFile(Data(html.utf8), named: "Quays.html")
        let opened = try BookContentAnalysisService.load(book: book)
        XCTAssertEqual(opened.content.chapters.first?.text, "Alder Quay, 4.2!\n\nClosed")
        XCTAssertTrue(opened.usedPersistedIndex)
    }

    // MARK: - Joining Cells With Commas

    /// A cell holding a block that needs lines of its own (a heading, a
    /// list) stands apart from its row's words before and after it (B26,
    /// `TableRowMarkdown`), as every cell's blocks did before B26, so the
    /// row reads as it did then. Joined to the row with commas, a heading in
    /// a middle cell was read "Ferry, ### Timetable" and left the list of
    /// headings, a heading in a first cell took the rest of its row into its
    /// label ("Kit, Oilskins"), and a list's first dash was read as a word.
    /// The direct reading of the table agrees.
    func testACellHoldingABlockOfItsOwnStandsApartFromItsRow() throws {
        let html = "<table>"
            + "<tr><td>Ferry</td><td><h3>Timetable</h3><p>Daily</p></td><td>Weather permitting</td></tr>"
            + "<tr><td><h4>Kit</h4></td><td>Oilskins</td></tr>"
            + "<tr><td>Bring</td><td><ul><li>Boots</li><li>Rope</li></ul></td><td>Always</td></tr>"
            + "</table>"

        let markdown = try commaMarkdown(html)
        let cached = try MarkdownDocParser.parseChapter(markdown: markdown, title: "", includeNavigationHeadings: true)

        XCTAssertEqual(cached.text, """
            Ferry

            Timetable

            Daily

            Weather permitting

            Kit

            Oilskins

            Bring

            Boots

            Rope

            Always
            """, markdown)
        XCTAssertEqual(cached.headings.map(\.text), ["Timetable", "Kit"])
        XCTAssertEqual(
            cached.headings.map(\.characterOffset), ["Timetable", "Kit"].map { utf16Offset(of: $0, in: cached.text) }
        )
        XCTAssertEqual(cached.text, try read(HTMLToMarkdownConverter.convert(html)), "as before B26")
        let direct = try commaDirectReading(html)
        assertSameHTMLReading(cached: cached, direct: direct)
    }

    /// A table in a heading's label is read as the label's plain words, one
    /// line with no paragraph for a cell to stand apart in, so a cell holding
    /// a block of its own (a list) joins its row with a comma there (B26), as
    /// the direct reading of the heading joins it. Set apart, the label read
    /// "Fares Port Fee" where the direct reading's words were "Port, Fee".
    func testACellHoldingABlockInAHeadingsTableJoinsItsRow() throws {
        let html = "<h2>Fares<table><tr><td>Port</td><td><ul><li>Fee</li></ul></td></tr></table></h2><p>Ferries leave at dawn.</p>"

        let markdown = try commaMarkdown(html)
        let cached = try MarkdownDocParser.parseChapter(markdown: markdown, title: "", includeNavigationHeadings: true)

        XCTAssertEqual(cached.text, "Fares Port, Fee\n\nFerries leave at dawn.", markdown)
        XCTAssertEqual(cached.headings.map(\.text), ["Fares Port, Fee"])
        assertSameHTMLReading(cached: cached, direct: try commaDirectReading(html))
    }

    /// A page that begins at a cell's first word, and a destination that a
    /// cell holds alone, keep their row one paragraph, with one comma
    /// between each two cells (B26). A cell's Markdown is written apart, so
    /// a marker it begins with was a block of its own, which ended the row's
    /// paragraph ("Alder Quay," and then "4.2, Open"), and a destination
    /// alone counted as a cell's words ("Birch Quay, , Closed"). The page
    /// begins at the cell's words, and the destination at the next cell's.
    func testAPageOrDestinationInACellKeepsItsRowOneParagraph() throws {
        let html = "<table>"
            + "<tr><td>Alder Quay</td><td><span epub:type=\"pagebreak\" title=\"7\"></span>4.2</td><td>Open</td></tr>"
            + "<tr><td>Birch Quay</td><td id=\"dock\"></td><td>Closed</td></tr>"
            + "</table>"

        let markdown = try TableExtraction.$current.withValue(TableExtraction()) {
            try HTMLToMarkdownConverter.convert(
                html, headingTargets: ["dock": MarkdownHeadingAnnotation(level: 2, text: "Dock")]
            )
        }
        let chapter = try MarkdownDocParser.parseChapter(markdown: markdown, title: "", includeNavigationHeadings: true)

        XCTAssertEqual(chapter.text, "Alder Quay, 4.2, Open\n\nBirch Quay, Closed", markdown)
        XCTAssertEqual(chapter.pages.map(\.label), ["7"])
        XCTAssertEqual(chapter.pages.map(\.characterOffset), [utf16Offset(of: "4.2", in: chapter.text)])
        XCTAssertEqual(chapter.headings.map(\.text), ["Dock"])
        XCTAssertEqual(chapter.headings.map(\.characterOffset), [utf16Offset(of: "Closed", in: chapter.text)])
    }

    /// A cell of an HTML book's table that reads as no words, one holding
    /// only a no-break space or a picture with no description, is no cell
    /// (B26): it added a second comma ("Alder Quay, , 4.2"). The direct
    /// reading of the HTML agrees.
    func testAnHTMLCellReadingAsNoWordsAddsNoComma() throws {
        let html = "<table><tr><td>Alder Quay</td><td>&nbsp;</td><td><img src=\"gull.png\"/></td><td>4.2</td></tr></table>"

        let cached = try MarkdownDocParser.parseChapter(markdown: commaMarkdown(html), title: "")

        XCTAssertEqual(cached.text, "Alder Quay, 4.2")
        XCTAssertEqual(try commaDirectReading(html).text, "Alder Quay, 4.2")
    }

    /// What a cell of an HTML book's table holds is counted while its
    /// Markdown is written (B92). A picture's description and inline code are
    /// words; a no-break space, whatever stands around it, and hidden words
    /// are none; and a block that needs lines of its own stands apart, unless
    /// it is inside inline code, which is read as one line. The direct
    /// reading of the HTML agrees.
    func testEachKindOfCellIsJoinedToItsRowByWhatItHolds() throws {
        let readings = [
            ("<img src=\"gull.png\" alt=\"A gull\"/>", "Ferry, A gull, Daily"),
            ("<img src=\"gull.png\" alt=\"&nbsp;\"/>", "Ferry, Daily"),
            ("<code>run</code>", "Ferry, run, Daily"),
            ("<code>&nbsp;</code>", "Ferry, Daily"),
            ("<code>run<ul><li>fast</li></ul></code>", "Ferry, run fast, Daily"),
            ("<em>&nbsp;</em>", "Ferry, Daily"),
            ("<p hidden>5</p><h3 hidden>Fee</h3>", "Ferry, Daily"),
            ("<h3>Fee</h3>", "Ferry\n\nFee\n\nDaily"),
            ("<hr/>", "Ferry\n\nDaily"),
            ("<table><tr><td>Fee</td><td>5</td></tr></table>", "Ferry\n\nFee, 5\n\nDaily"),
        ]
        for (cell, reading) in readings {
            let html = "<table><tr><td>Ferry</td><td>\(cell)</td><td>Daily</td></tr></table>"

            let cached = try MarkdownDocParser.parseChapter(markdown: commaMarkdown(html), title: "", includeNavigationHeadings: true)

            XCTAssertEqual(cached.text, reading, cell)
            assertSameHTMLReading(cached: cached, direct: try commaDirectReading(html), context: cell)
        }
    }

    /// A page's own number is the page's and no word of the cell it stands
    /// in (PG05), so a cell holding one beside a picture with no description
    /// is no cell: it added a second comma ("Ferry, , Daily", B92). The page
    /// begins at the next cell's words.
    func testAPageNumberBesideAPictureWithNoDescriptionAddsNoComma() throws {
        let html = "<table><tr><td>Ferry</td>"
            + "<td><img src=\"gull.png\"/><span epub:type=\"pagebreak\" title=\"7\">7</span></td><td>Daily</td></tr></table>"

        let chapter = try MarkdownDocParser.parseChapter(markdown: commaMarkdown(html), title: "", includeNavigationHeadings: true)

        XCTAssertEqual(chapter.text, "Ferry, Daily")
        XCTAssertEqual(chapter.pages.map(\.label), ["7"])
        XCTAssertEqual(chapter.pages.map(\.characterOffset), [utf16Offset(of: "Daily", in: chapter.text)])
    }

    /// The parser for XHTML keeps a row that stands in a cell with no table
    /// of its own around it. What the inner row's cells hold, the outer cell
    /// holds too (B92): its words are read, and a heading among them sets it
    /// apart, where it was read "Ferry, ### Fee".
    func testARowStandingRightInACellIsPartOfThatCell() throws {
        let readings = [
            ("<td>Fee</td><td>5</td>", "Ferry, Fee, 5, Daily"),
            ("<td><h3>Fee</h3></td><td>5</td>", "Ferry\n\nFee\n\n5\n\nDaily"),
        ]
        for (cells, reading) in readings {
            let xhtml = "<?xml version=\"1.0\"?><html><body><table><tr><td>Ferry</td><td><tr>\(cells)</tr></td>"
                + "<td>Daily</td></tr></table></body></html>"

            let cached = try MarkdownDocParser.parseChapter(markdown: commaMarkdown(xhtml), title: "", includeNavigationHeadings: true)

            XCTAssertEqual(cached.text, reading, cells)
            assertSameHTMLReading(cached: cached, direct: try commaDirectReading(xhtml), context: cells)
        }
    }

    /// A cell of a Markdown book's table that holds only a no-break space
    /// is no cell when the table is read with commas (B26), as in an HTML
    /// book's table: it added a second comma ("Alder Quay, , 4.2").
    func testAPipeTableCellOfOnlyANoBreakSpaceAddsNoComma() throws {
        let pipes = "| Port | Space | Fee |\n| --- | --- | --- |\n| Alder Quay | &nbsp; | 4.2 |"

        let chapter = try MarkdownDocParser.parseChapter(markdown: pipes, tables: .commas)

        XCTAssertEqual(chapter.text, "Port, Space, Fee\n\nAlder Quay, 4.2")
    }

    /// A DTBook table read with commas joins its cells as an HTML table's
    /// are (B26, `TableRowMarkdown`): a page number at a cell's first word
    /// keeps its row one paragraph, and a list or a table in a cell stands
    /// apart from its row's words before and after it, so no list's dash is
    /// read and the table's rows stay rows of their own.
    func testADTBookTableReadWithCommasJoinsItsCellsAsHTMLDoes() throws {
        let markdown = try TableExtraction.$current.withValue(TableExtraction()) {
            try dtbookMarkdown(body: """
                <table>
                  <tr><td>Alder Quay</td><td><pagenum>7</pagenum>4.2</td><td>Open</td></tr>
                  <tr><td>Bring</td><td><list type="ul"><li>Boots</li><li>Rope</li></list></td><td>Always</td></tr>
                  <tr><td>Ferry</td><td><table><tr><td>Monday</td><td>9:00</td></tr></table></td><td>Weather permitting</td></tr>
                </table>
                """)
        }
        let chapter = try MarkdownDocParser.parseChapter(markdown: markdown, title: "", includeNavigationHeadings: true)

        XCTAssertEqual(chapter.text, """
            Alder Quay, 4.2, Open

            Bring

            Boots

            Rope

            Always

            Ferry

            Monday, 9:00

            Weather permitting
            """, markdown)
        XCTAssertEqual(chapter.pages.map(\.label), ["7"])
        XCTAssertEqual(chapter.pages.map(\.characterOffset), [utf16Offset(of: "4.2", in: chapter.text)])
    }

    /// The DOCX fixture's table, read through its cache as the reader reads
    /// it, is heard row by row: the header row and each reading are
    /// paragraphs of their own, between the heading before the table and
    /// the chapter heading after it. content.md keeps the Markdown table the
    /// DOCX converter writes, so only the reading of it changed.
    func testDOCXFixtureTableIsReadRowByRowThroughItsCache() throws {
        let book = try importBook(requireFile("test_book.docx"))

        let chapters = try BookContentAnalysisService.load(book: book).content.chapters
        let cache = try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)

        XCTAssertTrue(
            cache.contains("| Reading \\(hPa\\) | Trend | Expected Conditions |\n| --- | --- | --- |\n"),
            cache
        )
        XCTAssertEqual(chapters.count, 1)
        let reading = chapters.map(\.text).joined(separator: "\n\n")
        XCTAssertTrue(reading.contains("""
        Barometer Readings Reference

        Reading (hPa), Trend, Expected Conditions

        1013-1023, Steady, Fair weather, light winds

        1003-1013, Falling, Clouds increasing, rain likely

        993-1003, Falling rapidly, Storm approaching, high winds

        Below 993, Very low, Severe storm, seek shelter

        Chapter 3: Communication
        """), reading)
    }

    /// A DAISY 3 book's table, imported and read through its cache as the
    /// reader reads it, is heard row by row between the paragraph before it
    /// and the section heading after it, and its content.md holds the rows
    /// as paragraphs, with no bars.
    func testDAISY3BookTableIsReadRowByRowThroughItsCache() throws {
        let fixtures = DAISYPackageFixtures.self
        let original = fixtures.packageBook["content/timetables.xml", default: ""]
        let paragraph = "<p>The first ferry leaves the north pier at ten past six.</p>"
        let dtbook = original.replacingOccurrences(
            of: paragraph,
            with: paragraph + "\n<table>\n<tr><th>Pier</th><th>Departs</th></tr>\n"
                + "<tr><td>North</td><td>6:10</td></tr>\n</table>"
        )
        XCTAssertNotEqual(dtbook, original, "the table was not added")
        let folder = try fixtures.writeFolder(
            fixtures.files(fixtures.packageBook, changing: ["content/timetables.xml": dtbook]),
            named: "Ferry Timetables",
            in: makeSandboxDirectory("dtbook-tables")
        )
        let book = try importBook(folder.appendingPathComponent("book.opf"))

        let chapters = try BookContentAnalysisService.load(book: book).content.chapters
        let cache = try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)

        XCTAssertFalse(cache.contains("|"), cache)
        let reading = chapters.map(\.text).joined(separator: "\n\n")
        XCTAssertTrue(reading.contains("""
        The first ferry leaves the north pier at ten past six.

        Pier, Departs

        North, 6:10

        The Evening Return
        """), reading)
    }

    /// A book whose index was saved from the old, fused reading of its table
    /// needs no rebuild: content.md is unchanged, and the next load finds
    /// that the saved index no longer matches the reading text, reports it,
    /// and indexes the text afresh.
    func testAnIndexSavedFromTheFusedReadingIsReplacedOnTheNextLoad() throws {
        let book = try importBook(writingMarkdown: """
        Before the table.

        | Reading | Trend |
        | --- | --- |
        | 1013 | Steady |

        After the table.
        """)
        let fused = "Before the table.ReadingTrend1013Steady\n\nAfter the table."
        let separated = "Before the table.\n\nReading, Trend\n\n1013, Steady\n\nAfter the table."
        let imported = try XCTUnwrap(book.storedBookInfo()?.contentIndex)
        var fusedIndex = BookContentIndex.build(
            fromChapters: [Chapter(title: book.title, text: fused, headings: [])],
            format: book.format
        )
        fusedIndex.textCacheFingerprint = imported.textCacheFingerprint
        try book.saveBookInfoThrowing(contentIndex: fusedIndex)

        let result = try BookContentAnalysisService.load(book: book)

        XCTAssertFalse(result.usedPersistedIndex)
        XCTAssertEqual(result.content.chapters.map(\.text), [separated])
        XCTAssertEqual(result.index.totalCharacterCount, separated.utf16.count)
        XCTAssertEqual(rejections(of: book), [
            "CONTENT_INDEX_REJECTED: \(book.title): chapters[0].characterCount is \(fused.utf16.count), "
                + "but the reading text holds \(separated.utf16.count)",
        ])
    }

    // MARK: - Helpers

    /// The cross-format barometer table in HTML, between a paragraph before
    /// it and one after it; its last row's first cell is empty.
    private static let barometerHTML = "<p>Barometer notes.</p><table>"
        + "<tr><th>Reading (hPa)</th><th>Trend</th></tr>"
        + "<tr><td>1013-1023</td><td>Steady</td></tr>"
        + "<tr><td></td><td>Falling</td></tr>"
        + "</table><p>Check twice daily.</p>"

    /// How the barometer table reads, whatever format it arrives in.
    private static let barometerReading =
        "Barometer notes.\n\nReading (hPa) Trend\n\n1013-1023 Steady\n\nFalling\n\nCheck twice daily."

    /// The reading text of `markdown` as one chapter.
    private func read(_ markdown: String) throws -> String {
        try MarkdownDocParser.parseChapter(markdown: markdown).text
    }

    /// The Markdown the HTML converter writes for `html` in an extraction
    /// that reads tables with commas (B26), as a new import's does.
    private func commaMarkdown(_ html: String) throws -> String {
        try TableExtraction.$current.withValue(TableExtraction()) {
            try HTMLToMarkdownConverter.convert(html)
        }
    }

    /// The direct reading of `html` (`HTMLParser`), as one chapter, in an
    /// extraction that reads tables with commas.
    private func commaDirectReading(_ html: String) throws -> Chapter {
        try TableExtraction.$current.withValue(TableExtraction()) {
            try XCTUnwrap(HTMLParser.parse(html: html).chapters.first)
        }
    }

    /// The Markdown the DAISY 3 converter writes for a DTBook file whose one
    /// section holds `body`, failing the test if it finds the file damaged.
    private func dtbookMarkdown(body: String) throws -> String {
        try convertDTBookSnippet("""
            <?xml version="1.0" encoding="UTF-8"?>
            <dtbook xmlns="http://www.daisy.org/z3986/2005/dtbook/" version="2005-3">
            <book><bodymatter><level1>
            \(body)
            </level1></bodymatter></book></dtbook>
            """)
    }

    /// Where `needle` first begins in `text`, in UTF-16 code units, the
    /// coordinates of heading offsets.
    private func utf16Offset(of needle: String, in text: String) -> Int {
        (text as NSString).range(of: needle).location
    }

    /// Imports the file at `url` as a user imports it, removing its package
    /// when the test ends.
    private func importBook(_ url: URL) throws -> Book {
        let book = try FileImportService.importFile(from: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        return book
    }

    /// Imports a Markdown book holding `markdown`, titled by a file name of
    /// its own so that its log lines are told from any other book's.
    private func importBook(writingMarkdown markdown: String) throws -> Book {
        let source = try makeSandboxDirectory("markdown-tables")
            .appendingPathComponent("Pressure Log \(UUID().uuidString.prefix(8)).md")
        try Data(markdown.utf8).write(to: source)
        return try importBook(source)
    }

    /// The debug log's reports of an index rejected for `book`, each from
    /// its tag onwards (without the timestamp).
    private func rejections(of book: Book) -> [String] {
        debugLogLines(containing: "CONTENT_INDEX_REJECTED: \(book.title):").compactMap { line in
            line.range(of: "CONTENT_INDEX_REJECTED:").map { String(line[$0.lowerBound...]) }
        }
    }
}
