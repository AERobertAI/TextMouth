#if os(macOS)
import AppKit
#endif
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthExport
@testable import TextMouthParsers

/// The BRF and PEF writers of the Export dialog (FMT22, Phase B) with the
/// real liblouis helper: the braille blocks the export model makes, the two
/// writers' files, their options and the options view, the writers'
/// registration and cancellation, and the round trips through the dialog's
/// own path (a book exported, then the file imported again).
@MainActor
final class BrailleExportWriterTests: XCTestCase {

    // MARK: - Blocks

    /// A document with a title heading, headings of levels 1 to 3, a
    /// paragraph with emphasis and a link, an ordered list from 3 with an
    /// unordered list inside it, a quote, a two-line code block, a table, and
    /// a thematic break gives exactly the blocks the rules say, depths
    /// included: the paragraph's plain text only, the ordered items numbered,
    /// the unordered items not, and nothing for the break.
    func testBlocksOfAHandBuiltDocument() {
        let inner = ExportList(
            isOrdered: false, start: 1, depth: 1,
            items: [ExportListItem(blocks: [.paragraph([ExportRun("Xray")])]), ExportListItem(blocks: [.paragraph([ExportRun("Yankee")])])]
        )
        let outer = ExportList(
            isOrdered: true, start: 3, depth: 0,
            items: [
                ExportListItem(blocks: [.paragraph([ExportRun("Alpha")]), .list(inner)]),
                ExportListItem(blocks: [.paragraph([ExportRun("Bravo")])]),
            ]
        )
        let document = ExportDocument(
            book: ExportBookDetails(title: "Harbour Notes"),
            titleHeading: heading(1, "Harbour Notes"),
            blocks: [
                .heading(heading(1, "Part One")),
                .heading(heading(2, "Chapter")),
                .heading(heading(3, "Section")),
                .paragraph([
                    ExportRun("A "), ExportRun("sharp", isEmphasis: true), ExportRun(" turn, see "),
                    ExportRun("the chart", link: "https://example.org/chart"), ExportRun("."),
                ]),
                .list(outer),
                .blockQuote([.paragraph([ExportRun("Quoted words")])]),
                .codeBlock("first line\n\nsecond line"),
                .table(ExportTable(rows: [["Name", "Depth"], ["Pier", "4"]], hasHeaderRow: true)),
                .thematicBreak,
            ]
        )

        XCTAssertEqual(BrailleExportBlocks.blocks(of: document), [
            .heading(level: 1, text: "Harbour Notes"),
            .heading(level: 1, text: "Part One"),
            .heading(level: 2, text: "Chapter"),
            .heading(level: 3, text: "Section"),
            .paragraph(text: "A sharp turn, see the chart."),
            .listItem(depth: 1, text: "3. Alpha"),
            .listItem(depth: 2, text: "Xray"),
            .listItem(depth: 2, text: "Yankee"),
            .listItem(depth: 1, text: "4. Bravo"),
            .paragraph(text: "Quoted words"),
            .paragraph(text: "first line"),
            .paragraph(text: "second line"),
            .paragraph(text: "Name; Depth"),
            .paragraph(text: "Pier; 4"),
        ])
    }

    /// An empty document has no blocks. A numbered item that begins with a
    /// list or a heading keeps its number on a line of its own, a list in a
    /// numbered list is numbered from its own start at its own depth, and the
    /// text of a quote or a code block inside an item is the item's.
    func testNumbersAndTheTextInsideAnItem() {
        XCTAssertEqual(BrailleExportBlocks.blocks(of: ExportDocument(book: ExportBookDetails(title: "x"), blocks: [])), [])

        let nested = ExportList(
            isOrdered: true, start: 7, depth: 1,
            items: [ExportListItem(blocks: [.paragraph([ExportRun("Deep")])])]
        )
        let quoteInside = ExportListItem(blocks: [
            .blockQuote([.paragraph([ExportRun("Said")])]), .codeBlock("code one\ncode two"),
        ])
        let list = ExportList(
            isOrdered: true, start: 1, depth: 0,
            items: [
                ExportListItem(blocks: [.list(nested)]),
                ExportListItem(blocks: [.heading(heading(2, "Inside")), .paragraph([ExportRun("After")])]),
                quoteInside,
            ]
        )
        let document = ExportDocument(book: ExportBookDetails(title: "x"), blocks: [.list(list)])

        XCTAssertEqual(BrailleExportBlocks.blocks(of: document), [
            .listItem(depth: 1, text: "1."),
            .listItem(depth: 2, text: "7. Deep"),
            .listItem(depth: 1, text: "2."),
            .heading(level: 2, text: "Inside"),
            .listItem(depth: 1, text: "After"),
            .listItem(depth: 1, text: "3. Said"),
            .listItem(depth: 1, text: "code one"),
            .listItem(depth: 1, text: "code two"),
        ])
    }

    // MARK: - The Writers

    /// The BRF of the Pride and Prejudice sample, walked from Markdown, is
    /// exactly what `BrailleDocumentWriter` writes for the print blocks of
    /// the document, at 40 by 25 with the Grade 1 table, and leaves the
    /// working folder holding that one file. The book's one italic word,
    /// Markdown's reading of _You_, is written with UEB's italic word
    /// indicator before it (".1" in braille ASCII, after the opening quote
    /// "8" and the capital sign ","), as the sample BRF writes it, where the
    /// same blocks without their emphasis have none.
    func testTheBRFWriterWritesWhatTheDocumentWriterWrites() throws {
        let document = try prideDocument()
        let printBlocks = BrailleExportBlocks.printBlocks(of: document)
        // The title, the chapter heading, and 12 paragraphs, with the
        // sample's text but for Markdown's reading of _You_ as emphasis.
        let texts = try prideTexts().map { $0.replacingOccurrences(of: "_You_", with: "You") }
        XCTAssertEqual(printBlocks.map(\.block.text), texts)
        XCTAssertEqual(printBlocks.first?.block, .heading(level: 1, text: "Pride and Prejudice"))
        XCTAssertEqual(printBlocks.dropFirst().first?.block, .heading(level: 2, text: "Chapter I"))
        // One block has emphasis, on exactly the three letters of "You".
        let emphasized = printBlocks.filter { !$0.emphasis.isEmpty }
        XCTAssertEqual(emphasized.count, 1)
        let italicLetters = emphasized.first.map { block in
            String(String.UnicodeScalarView(zip(block.block.text.unicodeScalars, block.emphasis).filter { $0.1 == .italic }.map(\.0)))
        }
        XCTAssertEqual(italicLetters, "You")
        XCTAssertEqual(emphasized.first?.emphasis.filter { !$0.isEmpty && $0 != .italic }, [])

        let options = BrailleExportOptions(table: "en-ueb-g1.ctb")
        let folder = try makeSandboxDirectory("BrailleExportBRF")
        let url = folder.appendingPathComponent("book.brf")
        try BRFExportWriter().write(document, options: options, to: url, cancellation: BookExportCancellation())

        let expected = try BrailleDocumentWriter.brf(of: printBlocks, options: options, workingIn: folder)
        let written = try Data(contentsOf: url)
        XCTAssertFalse(written.isEmpty)
        XCTAssertEqual(written, expected)
        XCTAssertTrue(String(decoding: written, as: UTF8.self).contains("8.1,YOU"))
        let plain = try BrailleDocumentWriter.brf(of: printBlocks.map(\.block), options: options, workingIn: folder)
        XCTAssertFalse(String(decoding: plain, as: UTF8.self).contains(".1,YOU"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["book.brf"])
    }

    /// Each print block carries its runs' emphasis: emphasis as italic,
    /// strong as bold, both as both, in a heading, a paragraph, and a list
    /// item alike; code keeps the emphasis it stands in and no more; an
    /// ordered item's number, a code block, a table's cells, and the title
    /// are plain. Each block is the kind, level or depth, and text the walk
    /// makes of its part of the document.
    func testPrintBlocksCarryTheirRunsEmphasis() {
        let list = ExportList(
            isOrdered: true, start: 1, depth: 0,
            items: [ExportListItem(blocks: [.paragraph([ExportRun("Item", isStrong: true), ExportRun(" one")])])]
        )
        let document = ExportDocument(
            book: ExportBookDetails(title: "Harbour Notes"),
            titleHeading: heading(1, "Harbour Notes"),
            blocks: [
                .heading(ExportHeading(level: 2, runs: [ExportRun("The "), ExportRun("Pier", isEmphasis: true)], id: "the-pier")),
                .paragraph([
                    ExportRun("A "), ExportRun("sharp", isEmphasis: true), ExportRun(" and "), ExportRun("bold", isStrong: true),
                    ExportRun(" "), ExportRun("both", isEmphasis: true, isStrong: true), ExportRun(" "),
                    ExportRun("code", isEmphasis: true, isCode: true), ExportRun(" "), ExportRun("call", isCode: true), ExportRun("."),
                ]),
                .list(list),
                .codeBlock("x = 1"),
                .table(ExportTable(rows: [["Name", "Depth"]], hasHeaderRow: true)),
            ]
        )
        let printBlocks = BrailleExportBlocks.printBlocks(of: document)
        XCTAssertEqual(printBlocks.map(\.block), [
            .heading(level: 1, text: "Harbour Notes"),
            .heading(level: 2, text: "The Pier"),
            .paragraph(text: "A sharp and bold both code call."),
            .listItem(depth: 1, text: "1. Item one"),
            .paragraph(text: "x = 1"),
            .paragraph(text: "Name; Depth"),
        ])
        // One letter for each scalar's emphasis: "." none, "i" italic, "b" bold, "x" both.
        let marks = printBlocks.map { block in
            block.emphasis.isEmpty ? "" : String(block.emphasis.map { flags -> Character in
                switch flags {
                case [.italic, .bold]: return "x"
                case .italic: return "i"
                case .bold: return "b"
                default: return "."
                }
            })
        }
        XCTAssertEqual(marks, ["", "....iiii", "..iiiii.....bbbb.xxxx.iiii......", "...bbbb....", "", ""])
    }

    /// Discarding a sole page label must leave the original emphasis
    /// and space, whether the label stood before the title or mid-run.
    func testASolePageStartLeavesTheOriginalBraillePrintBlocks() {
        let page = ExportPageBreak(label: "1", id: "page_1")
        let before = ExportRun("Before ", isEmphasis: true), after = ExportRun("after", isStrong: true)
        var document = ExportDocument(
            book: ExportBookDetails(title: "Notes"), titleHeading: heading(1, "Notes"),
            blocks: [.paragraph([before, after])]
        )
        let expected = BrailleExportBlocks.printBlocks(of: document)
        document.blocks.insert(.pageBreak(page), at: 0)
        XCTAssertEqual(BrailleExportBlocks.printBlocks(of: document), expected)
        document.blocks = [.paragraph([before, ExportRun("", pageBreak: page), after])]
        XCTAssertEqual(BrailleExportBlocks.printBlocks(of: document), expected)
    }

    /// The PEF has the book's title, author, and language, a `urn:uuid:`
    /// identifier, and today's date, and holds the pages the BRF's blocks
    /// make.
    func testThePEFWriterWritesTheBooksMetadataAndPages() throws {
        let document = try prideDocument(language: "en-GB")
        let options = BrailleExportOptions(table: "en-ueb-g1.ctb")
        let folder = try makeSandboxDirectory("BrailleExportPEF")
        let url = folder.appendingPathComponent("book.pef")
        // The day the file was made lies between these two, so a write at
        // midnight cannot fail the test.
        let before = PEFExportWriter.dayString(of: Date())
        try PEFExportWriter().write(document, options: options, to: url, cancellation: BookExportCancellation())
        let after = PEFExportWriter.dayString(of: Date())

        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("<dc:title>Pride and Prejudice</dc:title>"))
        XCTAssertTrue(text.contains("<dc:creator>Jane Austen</dc:creator>"))
        XCTAssertTrue(text.contains("<dc:language>en-GB</dc:language>"))
        XCTAssertTrue(
            text.contains("<dc:date>\(before)</dc:date>") || text.contains("<dc:date>\(after)</dc:date>"),
            "no date of \(before) in the file"
        )
        let identifierPattern = #"<dc:identifier>urn:uuid:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}</dc:identifier>"#
        XCTAssertNotNil(text.range(of: identifierPattern, options: .regularExpression))
        let pages = try BrailleDocumentWriter.pef(
            of: BrailleExportBlocks.printBlocks(of: document),
            metadata: PEFExportWriter.metadata(of: document.book), options: options, workingIn: folder
        )
        // The same pages, whatever the identifier and date.
        XCTAssertEqual(
            text.components(separatedBy: "<page>").count, String(decoding: pages, as: UTF8.self).components(separatedBy: "<page>").count
        )
        XCTAssertTrue(text.contains(#"cols="40" rows="25""#))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["book.pef"])
    }

    /// A book's page numbers are in the braille where its pages begin (PG15):
    /// at the right of line 1, and after a line of dots 3-6 below other text.
    /// With the option off, and for a book made from braille, whose pages are
    /// braille pages already, the file is the one a book with no pages makes.
    func testPrintPageNumbersAreWrittenWhenAskedFor() throws {
        let markdown = "<!-- page: 11 -->\n\nThe first page.\n\n<!-- page: 12 -->\n\nThe second page."
        let folder = try makeSandboxDirectory("BrailleExportPages")

        /// The lines of the BRF of `markdown`, the blank ones left out.
        func lines(_ markdown: String, showsPages: Bool = true, isMadeFromBraille: Bool = false) throws -> [String] {
            var book = ExportBookDetails(title: "")
            book.isMadeFromBraille = isMadeFromBraille
            var options = BrailleExportOptions(table: "en-ueb-g1.ctb")
            options.showsPrintPages = showsPages
            let writer = BRFExportWriter()
            let document = try ExportDocumentWalker.document(fromMarkdown: markdown, book: book, options: writer.walkOptions)
            let url = folder.appendingPathComponent("\(UUID().uuidString).brf")
            try writer.write(document, options: options, to: url, cancellation: BookExportCancellation())
            return try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\r\n").filter { !$0.isEmpty && $0 != "\u{0C}" }
        }

        /// `text`, then blank cells, then `number` at the right of 40 cells.
        func row(_ text: String, _ number: String) -> String {
            text + String(repeating: " ", count: 40 - text.count - number.count) + number
        }
        let first = "  ,THE FIRST PAGE4", second = "  ,THE SECOND PAGE4", footer = row("", "#A")
        let plain = [first, second, footer]
        XCTAssertEqual(try lines(markdown), [
            row(first, "#AA"), String(repeating: "-", count: 37) + "#AB", second, footer,
        ])
        XCTAssertEqual(try lines(markdown, showsPages: false), plain)
        XCTAssertEqual(try lines(markdown, isMadeFromBraille: true), plain)
        XCTAssertEqual(try lines("The first page.\n\nThe second page."), plain)
    }

    /// Both real writers must carry the same words and pages all the
    /// way from Markdown through contracted UEB into the braille reader.
    /// The expected cells come from en-ueb-g2.ctb in the bundled tables.
    func testPrintPagesAndTheirWordsSurviveBothWriters() throws {
        let markers = [("iv", "alpha"), ("v", "again"), ("1", "title"), ("Plate", "item"), ("3", "gamma")]
        let markdown = markers.map { "<!-- page: \($0.0) -->\n\n\($0.1)" }.joined(separator: "\n\n")
        let folder = try makeSandboxDirectory("PrintPageRoundTrip")
        let brf = folder.appendingPathComponent("book.brf"), pef = folder.appendingPathComponent("book.pef")
        let options = BrailleExportOptions(page: BraillePageFormat(cellsPerLine: 20, linesPerPage: 4), table: "en-ueb-g2.ctb")
        let book = ExportBookDetails(title: "", language: "en")
        let first = BRFExportWriter(), second = PEFExportWriter()
        let document = try ExportDocumentWalker.document(fromMarkdown: markdown, book: book, options: first.walkOptions)
        let other = try ExportDocumentWalker.document(fromMarkdown: markdown, book: book, options: second.walkOptions)
        try first.write(document, options: options, to: brf, cancellation: BookExportCancellation())
        try second.write(other, options: options, to: pef, cancellation: BookExportCancellation())

        let ascii = try BrailleFileReader.pages(fromASCII: Data(contentsOf: brf), kind: .brf)
        let xml = try BrailleFileReader.pages(fromPEF: Data(contentsOf: pef))
        let read = BraillePageAnalyzer.structure(of: ascii, code: .unified)
        XCTAssertEqual(read, BraillePageAnalyzer.structure(of: xml, code: .unified))
        XCTAssertEqual(read.blocks.map { brailleASCII($0.text) }, ["ALPHA", "AG", "TITLE", "ITEM", "GAMMA"])
        XCTAssertEqual(read.pages.compactMap(\.printPageNumber).map(brailleASCII), ["IV", "#A", "#C"])
        XCTAssertEqual(read.pages.flatMap(\.printPageChanges).map(brailleASCII), [";V"])
        XCTAssertEqual(read.pages.compactMap(\.braillePageLabel), ["1", "2", "3"])
    }

    /// The metadata omits an unknown author and an unknown language,
    /// makes a new identifier each time, and writes the
    /// date as yyyy-MM-dd in the Gregorian calendar.
    func testThePEFMetadataDefaultsAndDate() throws {
        let book = ExportBookDetails(title: "Harbour Pilots")
        let first = PEFExportWriter.metadata(of: book)
        let second = PEFExportWriter.metadata(of: book)
        XCTAssertEqual(first.title, "Harbour Pilots")
        XCTAssertEqual(first.author, "")
        XCTAssertEqual(first.language, "")
        for language in [nil, "und", "not a tag"] as [String?] {
            let details = ExportBookDetails(title: "Travel", language: language)
            let bytes = try BrailleFileWriter.pef(
                pages: [[""]], metadata: PEFExportWriter.metadata(of: details),
                format: BraillePageFormat(cellsPerLine: 30, linesPerPage: 25)
            )
            XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("dc:language"))
        }
        XCTAssertTrue(first.identifier.hasPrefix("urn:uuid:"))
        XCTAssertNotEqual(first.identifier, second.identifier)
        XCTAssertNotNil(UUID(uuidString: String(first.identifier.dropFirst("urn:uuid:".count))))

        // A fixed day, made in the Mac's own time zone so it reads the same.
        let gregorian = Calendar(identifier: .gregorian)
        let day = try XCTUnwrap(gregorian.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 12)))
        XCTAssertEqual(PEFExportWriter.dayString(of: day), "2026-03-09")
        XCTAssertEqual(first.date.count, 10)
    }

    /// The PEF head names the publication and the individuals, including
    /// when a name contains the punctuation that joins a display credit.
    func testSeparatePEFCreditsAndPublication() throws {
        var book = ExportBookDetails(title: "Notes", language: "es")
        book.authors = ["Díaz, Ana", "C. Aoki"]
        book.narrators = ["N. Ruiz"]
        book.named.translators = ["S. Pardo"]
        book.named.subjects = ["Maps, early", "Travel"]
        book.named.bookDescription = "A & B"
        book.publisher = "C & R"
        book.publicationDate = "1991-04-02"
        let bytes = try BrailleFileWriter.pef(
            pages: [[""]], metadata: PEFExportWriter.metadata(of: book),
            format: BraillePageFormat(cellsPerLine: 30, linesPerPage: 25)
        )
        let head = String(decoding: bytes, as: UTF8.self)
        XCTAssertTrue(head.contains("<dc:creator>Díaz, Ana</dc:creator>"))
        XCTAssertTrue(head.contains("<dc:creator>C. Aoki</dc:creator>"))
        XCTAssertTrue(head.contains("<dc:contributor>N. Ruiz</dc:contributor>"))
        XCTAssertTrue(head.contains("<dc:contributor>S. Pardo</dc:contributor>"))
        XCTAssertTrue(head.contains("<dc:subject>Maps, early</dc:subject>"))
        XCTAssertTrue(head.contains("<dc:subject>Travel</dc:subject>"))
        XCTAssertTrue(head.contains("<dc:description>A &amp; B</dc:description>"))
        XCTAssertTrue(head.contains("<dc:publisher>C &amp; R</dc:publisher>"))
        XCTAssertTrue(head.contains("<dc:date>1991-04-02</dc:date>"))
        XCTAssertTrue(head.contains("<dc:language>es</dc:language>"))
    }

    /// An unknown table fails with the translator's sentence as a
    /// `TextExportError`, so the dialog says what stopped it, and leaves no
    /// file and no hidden file behind.
    func testATranslatorFailureBecomesTheExportsSentence() throws {
        let document = try prideDocument()
        let folder = try makeSandboxDirectory("BrailleExportFailure")
        let options = BrailleExportOptions(table: "en-xx.ctb")
        for (writer, name) in [(AnyBrailleWriter(BRFExportWriter()), "book.brf"), (AnyBrailleWriter(PEFExportWriter()), "book.pef")] {
            XCTAssertThrowsError(
                try writer.write(document, options, folder.appendingPathComponent(name), BookExportCancellation())
            ) {
                XCTAssertEqual(
                    $0 as? TextExportError,
                    TextExportError("TextMouth has no braille table named \u{201C}en-xx.ctb\u{201D}.")
                )
            }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    /// A file already at the planned place is an error and is left as it
    /// was.
    func testAnExistingFileIsNeverReplaced() throws {
        let document = try prideDocument()
        let folder = try makeSandboxDirectory("BrailleExportExisting")
        let url = folder.appendingPathComponent("book.brf")
        try Data("mine".utf8).write(to: url)
        XCTAssertThrowsError(
            try BRFExportWriter().write(
                document, options: BrailleExportOptions(table: "en-ueb-g1.ctb"), to: url, cancellation: BookExportCancellation()
            )
        )
        XCTAssertEqual(try Data(contentsOf: url), Data("mine".utf8))
    }

    /// A cancelled export makes the writers throw `CancellationError` and
    /// write nothing.
    func testACancelledExportWritesNothing() throws {
        let document = try prideDocument()
        let folder = try makeSandboxDirectory("BrailleExportCancelled")
        let cancellation = BookExportCancellation()
        cancellation.cancel()
        let options = BrailleExportOptions(table: "en-ueb-g1.ctb")
        for (writer, name) in [(AnyBrailleWriter(BRFExportWriter()), "book.brf"), (AnyBrailleWriter(PEFExportWriter()), "book.pef")] {
            XCTAssertThrowsError(try writer.write(document, options, folder.appendingPathComponent(name), cancellation)) {
                XCTAssertTrue($0 is CancellationError, "\($0)")
            }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    // MARK: - Registration and Wording

    /// The registry lists BRF and PEF last, after Word 97-2003, EPUB, and PDF, and
    /// finds both by their ids, with the names, hints, and extensions the
    /// picker shows.
    func testTheWritersAreRegisteredAfterWord() throws {
        let ids = TextExportWriters.all.map(\.id)
        XCTAssertEqual(Array(ids.suffix(6)), ["doc", "odt", "epub", "pdf", "brf", "pef"], "braille comes last, on both apps")
        let brf = try XCTUnwrap(TextExportWriters.writer(id: "brf"))
        let pef = try XCTUnwrap(TextExportWriters.writer(id: "pef"))
        XCTAssertEqual([brf.name, pef.name], ["BRF", "PEF"])
        XCTAssertEqual([brf.fileExtension, pef.fileExtension], ["brf", "pef"])
        // "braille", not "braille ASCII": a BRF may be written in other
        // braille file characters (braillecodes).
        XCTAssertEqual(brf.hint, "Braille Ready Format: pages of braille, for braille displays and embossers.")
        XCTAssertEqual(pef.hint, "Portable Embosser Format: pages of Unicode braille in XML, for embossers.")
        // Both take braille options, which the dialog keeps and draws.
        XCTAssertTrue(TextExportWriters.optionsState(for: brf).hasOptions)
        XCTAssertTrue(TextExportWriters.optionsState(for: pef).hasOptions)
    }

    /// Each sentence the options view shows or speaks, pinned exactly.
    func testEveryWordingConstantIsPinned() {
        XCTAssertEqual(BrailleExportWording.languageHint, "The language of the braille code the book is written in.")
        XCTAssertEqual(BrailleExportWording.codeHint, "The braille code the book is written in.")
        XCTAssertEqual(BrailleExportWording.contractionHint, "Whether that code's braille is contracted.")
        XCTAssertEqual(BrailleExportWording.cellsLabel, "Cells per line")
        XCTAssertEqual(BrailleExportWording.cellsHint, "How many braille cells each line holds, from 18 to 80.")
        XCTAssertEqual(BrailleExportWording.cellsValue(40), "40 cells")
        XCTAssertEqual(BrailleExportWording.linesLabel, "Lines per page")
        XCTAssertEqual(BrailleExportWording.linesHint, "How many lines each braille page holds, from 4 to 50.")
        XCTAssertEqual(BrailleExportWording.linesValue(25), "25 lines")
        XCTAssertEqual(BrailleExportWording.numbersLabel, "Braille page numbers")
        XCTAssertEqual(BrailleExportWording.numbersHint, "Whether each page's last line carries its braille page number.")
        XCTAssertEqual(BrailleExportWording.printPagesLabel, "Print page numbers")
        XCTAssertEqual(
            BrailleExportWording.printPagesHint,
            "Whether the braille shows where each page of the printed book begins, for a book that has page numbers."
        )
        XCTAssertEqual(BrailleExportWording.lineEndsLabel, "Line ends")
        XCTAssertEqual(BrailleExportWording.lineEndsHint, "CR LF suits most braille displays and embossers.")
        XCTAssertEqual(BrailleExportWording.name(of: .crlf), "CR LF")
        XCTAssertEqual(BrailleExportWording.name(of: .lf), "LF")
        XCTAssertEqual(BrailleSettingsWording.fileCodeLabel, "Braille file characters")
        XCTAssertEqual(
            BrailleExportWording.fileCodeHint,
            "How the BRF writes each braille cell. Most braille displays and embossers read North American "
                + "Braille ASCII; those set up for German read Eurobraille. To share with a reader "
                + "elsewhere, export a PEF."
        )
        // The ranges the hints state are the layout's.
        XCTAssertEqual(BraillePageFormat.cellsPerLineRange, 18...80)
        XCTAssertEqual(BraillePageFormat.linesPerPageRange, 4...50)
    }

    /// The Export dialog's two buttons say what they do now that Export
    /// converts as well as copies, and that Stop keeps no part of the file
    /// being made.
    func testTheExportAndStopHintsAreCurrent() {
        XCTAssertEqual(BookExportWording.exportHint, "Exports the checked items to the folder.")
        XCTAssertEqual(
            BookExportWording.exportWaitsHint,
            "Exports the checked items once the braille table just chosen is checked."
        )
        XCTAssertEqual(BookExportWording.stopHint, "Stops the export. The file being made is not kept.")
    }

    // MARK: - Options

    /// The writers start from the user's October 17 defaults with the
    /// Braille setting's table.
    func testDefaultOptionsTakeTheSettingsTable() {
        BraillePreferences.$tableForImports.withValue("en-us-g1.ctb") {
            for options in [BRFExportWriter().defaultOptions(), PEFExportWriter().defaultOptions()] {
                XCTAssertEqual(options.table, "en-us-g1.ctb")
                XCTAssertEqual(options.page, BraillePageFormat(cellsPerLine: 40, linesPerPage: 25, numbersPages: true))
                XCTAssertEqual(options.lineEnd, .crlf)
            }
        }
    }

    /// The writers start from the braille file characters the Braille tab
    /// chose (braillecodes): a bound code, Eurobraille, for a BRF and a PEF
    /// alike, which is kept when one of this Mac's tables that no Mac has
    /// makes the options start from the default table (review R4). Unicode
    /// braille patterns are never the setting (review finding 4), so a bound
    /// one starts from North American Braille ASCII, as an unknown id does;
    /// Export's own pop-up still offers it.
    /// An id that names no code starts from North American Braille ASCII,
    /// as does nothing bound: then the setting is read from the runtime's
    /// preferences store, the hosted tests' sandboxed one, where no test
    /// stores a code.
    func testDefaultOptionsTakeTheSettingsBrailleFileCharacters() {
        let gone = "mac:no-such-table-on-any-mac.ctb"
        for code in [BrailleFileCode.eurobraille] {
            BraillePreferences.$fileCodeForImports.withValue(code.id) {
                for options in [BRFExportWriter().defaultOptions(), PEFExportWriter().defaultOptions()] {
                    XCTAssertEqual(options.fileCode, code)
                }
                BraillePreferences.$tableForImports.withValue(gone) {
                    let options = BrailleExportOptions.standard()
                    XCTAssertEqual(options.table, BrailleTableCatalog.defaultTableID)
                    XCTAssertEqual(options.replacedTable, gone)
                    XCTAssertEqual(options.fileCode, code, "the default table's options lost \(code.name)")
                }
            }
        }
        for unknown in ["", "ascii-future", BrailleFileCode.unicode.id] {
            BraillePreferences.$fileCodeForImports.withValue(unknown) {
                XCTAssertEqual(BrailleExportOptions.standard().fileCode, .northAmerican, "for \"\(unknown)\"")
            }
        }
        XCTAssertEqual(BrailleExportOptions.standard().fileCode, .northAmerican)
    }

    // Mac only: the dialog's options view is AppKit's, and the round trips use the Mac's library world;
    // the iPhone's rows are read by ExportUITests.
    #if os(macOS)
    // MARK: - The Options View

    /// A BRF's options view has the three table pop-ups, the line ends pop-up,
    /// the two steppers saying their numbers with units, and the checkboxes
    /// for the braille and the print page numbers, each by its label with its
    /// hint exactly.
    func testTheBRFOptionsViewIsLabelledAndHinted() throws {
        let box = OptionsBox(BrailleExportOptions(table: "en-ueb-g2.ctb"))
        try withOptionsView(box, choosesLineEnds: true, popUps: 5) { hosting in
            let controls = accessibleControls(in: hosting)
            XCTAssertEqual(try control(labelled: "Language", in: controls).hint, "The language of the braille code the book is written in.")
            XCTAssertEqual(try control(labelled: "Braille code", in: controls).hint, "The braille code the book is written in.")
            XCTAssertEqual(try control(labelled: "Contraction", in: controls).hint, "Whether that code's braille is contracted.")
            let cells = try control(labelled: "Cells per line", in: controls)
            XCTAssertEqual(cells.role, .incrementor)
            XCTAssertEqual(cells.valueDescription, "40 cells")
            XCTAssertEqual(cells.hint, "How many braille cells each line holds, from 18 to 80.")
            let lines = try control(labelled: "Lines per page", in: controls)
            XCTAssertEqual(lines.role, .incrementor)
            XCTAssertEqual(lines.valueDescription, "25 lines")
            XCTAssertEqual(lines.hint, "How many lines each braille page holds, from 4 to 50.")
            XCTAssertEqual(try control(labelled: "Line ends", in: controls).hint, "CR LF suits most braille displays and embossers.")
            // The check boxes must be there, found as VoiceOver finds them: a
            // check box missing from the view fails the test, and its words
            // are checked too (the wording itself is pinned by the wording
            // test above).
            let checkBoxes = clientCheckboxes(in: hosting)
            XCTAssertEqual(checkBoxes.count, 2, "the view should draw two check boxes: \(checkBoxes.map(\.label))")
            // Both kinds of page numbers are on by default.
            for (label, hint) in [
                ("Braille page numbers", "Whether each page's last line carries its braille page number."),
                (
                    "Print page numbers",
                    "Whether the braille shows where each page of the printed book begins, for a book that has page numbers."
                ),
            ] {
                XCTAssertEqual(checkBoxes.first { $0.label == label }?.state, .on, label)
                let numbers = try XCTUnwrap(
                    controls.first { $0.role == .checkBox && $0.label == label }, "\(controls.map(\.label))"
                )
                XCTAssertEqual(numbers.hint, hint)
                XCTAssertEqual((numbers.element.accessibilityValue() as? NSNumber)?.boolValue, true, label)
            }
        }
    }

    /// A BRF's braille file characters pop-up (braillecodes) is found by its
    /// label with its hint exactly, says the chosen code's name as its
    /// value, as in "North American Braille ASCII, Braille file characters,
    /// pop-up button", and comes after the line ends, so every other pop-up
    /// keeps its place in the reading order.
    func testTheBrailleFileCharactersPopUpIsLabelledAndHinted() throws {
        let box = OptionsBox(BrailleExportOptions(table: "en-ueb-g2.ctb"))
        try withOptionsView(box, choosesLineEnds: true, popUps: 5) { hosting in
            let controls = accessibleControls(in: hosting)
            let fileCode = try control(labelled: "Braille file characters", in: controls)
            XCTAssertEqual(
                fileCode.hint,
                "How the BRF writes each braille cell. Most braille displays and embossers read North American "
                    + "Braille ASCII; those set up for German read Eurobraille. To share with a reader "
                    + "elsewhere, export a PEF."
            )
            XCTAssertEqual(fileCode.role, .popUpButton)
            XCTAssertEqual(fileCode.element.accessibilityValue() as? String, "North American Braille ASCII")
            let popUps = controls.filter { $0.role == .popUpButton }.map(\.label)
            XCTAssertEqual(popUps, ["Language", "Braille code", "Contraction", "Line ends", "Braille file characters"])
        }
    }

    /// A PEF's options view has everything but the line ends and braille
    /// file characters pop-ups: only the language, code, and contraction
    /// pop-ups.
    func testThePEFOptionsViewHasNoLineEnds() throws {
        let box = OptionsBox(BrailleExportOptions(table: "en-ueb-g2.ctb"))
        try withOptionsView(box, choosesLineEnds: false, popUps: 3) { hosting in
            let controls = accessibleControls(in: hosting)
            XCTAssertFalse(controls.contains { $0.label == "Line ends" }, "\(controls.map(\.label))")
            XCTAssertFalse(controls.contains { $0.label == "Braille file characters" }, "\(controls.map(\.label))")
            _ = try control(labelled: "Braille code", in: controls)
            _ = try control(labelled: "Cells per line", in: controls)
            XCTAssertEqual(clientPopUps(in: hosting).count, 3)
        }
    }

    /// The pop-ups show the table's code and contraction and offer what the
    /// bundle has; choosing a code, a contraction, a line end, or the
    /// braille file characters sets the options, as the Braille tab does.
    /// It opens the pop-ups' menus, as VoiceOver does, so it runs on a GitHub
    /// runner only.
    func testThePopUpsSetTheOptions() throws {
        try skipUnlessMenusMayOpen()
        let box = OptionsBox(BrailleExportOptions(table: "en-ueb-g2.ctb"))
        try withOptionsView(box, choosesLineEnds: true, popUps: 5) { hosting in
            let found = clientPopUps(in: hosting)
            XCTAssertEqual(found.count, 5)
            guard found.count == 5 else { return }
            // In reading order: language, code, contraction, line ends, and
            // braille file characters.
            let (language, code, contraction, lineEnds) = (found[0], found[1], found[2], found[3])
            XCTAssertEqual(language.itemTitles, [Locale.current.localizedString(forIdentifier: "en") ?? "en"])
            XCTAssertEqual(code.titleOfSelectedItem, "Unified English Braille")
            XCTAssertEqual(code.itemTitles, ["English Braille, American Edition", "Unified English Braille"])
            XCTAssertEqual(contraction.titleOfSelectedItem, "Contracted (Grade 2)")
            XCTAssertEqual(contraction.itemTitles, ["Uncontracted (Grade 1)", "Contracted (Grade 2)"])
            XCTAssertEqual(lineEnds.itemTitles, ["CR LF", "LF"])
            XCTAssertEqual(lineEnds.titleOfSelectedItem, "CR LF")
            // The last, the braille file characters: every code, in the
            // catalog's order, North American Braille ASCII chosen.
            XCTAssertEqual(found.last?.itemTitles, BrailleFileCode.all.map(\.name))
            XCTAssertEqual(found.last?.titleOfSelectedItem, "North American Braille ASCII")

            // The American code, keeping the contraction.
            code.menu?.performActionForItem(at: 0)
            XCTAssertTrue(waitUntil { box.options.table == "en_US.tbl" }, "the table is \(box.options.table)")
            // The pop-ups follow: the code is the American one, still contracted.
            XCTAssertTrue(waitUntil {
                hosting.layoutSubtreeIfNeeded()
                let now = self.clientPopUps(in: hosting)
                return now.count == 5 && now[1].titleOfSelectedItem == "English Braille, American Edition"
                    && now[2].titleOfSelectedItem == "Contracted (Grade 2)"
            })
            // Then its Grade 1 table.
            let next = clientPopUps(in: hosting)
            guard next.count == 5 else { return XCTFail("\(next.count) pop-ups") }
            next[2].menu?.performActionForItem(at: 0)
            XCTAssertTrue(waitUntil { box.options.table == "en-us-g1.ctb" }, "the table is \(box.options.table)")

            // The line end.
            let again = clientPopUps(in: hosting)
            guard again.count == 5 else { return XCTFail("\(again.count) pop-ups") }
            again[3].menu?.performActionForItem(at: 1)
            XCTAssertTrue(waitUntil { box.options.lineEnd == .lf })

            // The braille file characters: the second code, Eurobraille.
            let last = clientPopUps(in: hosting)
            guard last.count == 5 else { return XCTFail("\(last.count) pop-ups") }
            last[4].menu?.performActionForItem(at: 1)
            XCTAssertTrue(waitUntil { box.options.fileCode == .eurobraille }, "the code is \(box.options.fileCode.name)")
        }
    }

    /// A stepper raised as VoiceOver raises it sets its number, and the value
    /// spoken follows the number.
    func testTheSteppersSetTheCellsAndLines() throws {
        let box = OptionsBox(BrailleExportOptions(table: "en-ueb-g2.ctb"))
        try withOptionsView(box, choosesLineEnds: true, popUps: 5) { hosting in
            // The steppers, raised once each, as VoiceOver raises them.
            let controls = accessibleControls(in: hosting)
            XCTAssertFalse(controls.isEmpty)
            _ = try control(labelled: "Cells per line", in: controls).element.accessibilityPerformIncrement()
            _ = try control(labelled: "Lines per page", in: controls).element.accessibilityPerformIncrement()
            XCTAssertTrue(waitUntil { box.options.page.cellsPerLine == 41 && box.options.page.linesPerPage == 26 })
            // The value spoken follows the number.
            XCTAssertTrue(waitUntil {
                let now = self.accessibleControls(in: hosting)
                return now.first { $0.label == "Cells per line" }?.valueDescription == "41 cells"
                    && now.first { $0.label == "Lines per page" }?.valueDescription == "26 lines"
            })
        }
    }

    // MARK: - Round Trips

    /// Decision 15: a book of the Grade 2 sample's three sentences, each its
    /// own paragraph, exported to BRF through the dialog's own path (the
    /// export service with the writer chosen and its options) and imported
    /// again, reads as its heading and the three sentences. Liblouis reads
    /// the contractions back as the print it was given (the table is the one
    /// the sample was written with).
    func testTheGrade2BookSurvivesTheRoundTrip() throws {
        let sentences = try String(contentsOf: formatSampleURL("brf/grade2-short.txt"), encoding: .utf8)
            .components(separatedBy: "\n").filter { !$0.isEmpty }
        XCTAssertEqual(sentences.count, 3)
        let markdown = "# Grade Two Sample\n\n" + sentences.joined(separator: "\n\n") + "\n"
        let table = "en-ueb-g2.ctb"
        let conversion = BookExportConversion.text(
            TextExportConversion(BRFExportWriter(), options: BrailleExportOptions(table: table))
        )
        let imported = try roundTrip(markdown: markdown, conversion: conversion, table: table)
        XCTAssertEqual(imported, ["Grade Two Sample"] + sentences)
    }

    /// M6 through the dialog's path: a book whose paragraphs are Москва,
    /// 中文, and a smiling face, which the table has no braille for, exports
    /// to BRF and to PEF and imports again from each: neither import is
    /// refused (the eight-dot cell of liblouis's escape backslash is written
    /// as six dots), and both read as the heading and what these three read
    /// as (`BrailleDocumentWriterTests.escapesReadBack`).
    func testTextTheTableCannotWriteSurvivesTheRoundTrip() throws {
        let markdown = "# Odd Scripts\n\nМосква\n\n中文\n\n\u{1F642}\n"
        let table = "en-ueb-g2.ctb"
        // The widest page, so that no paragraph wraps: a wrapped row would
        // be read back with a break in it.
        var options = BrailleExportOptions(table: table)
        options.page = BraillePageFormat(cellsPerLine: BraillePageFormat.cellsPerLineRange.upperBound)
        let expected = ["Odd Scripts"] + BrailleDocumentWriterTests.escapesReadBack
        let conversions: [(name: String, conversion: BookExportConversion)] = [
            ("BRF", .text(TextExportConversion(BRFExportWriter(), options: options))),
            ("PEF", .text(TextExportConversion(PEFExportWriter(), options: options))),
        ]
        for (name, conversion) in conversions {
            XCTAssertEqual(try roundTrip(markdown: markdown, conversion: conversion, table: table), expected, name)
        }
    }
    #endif

    // MARK: - Helpers

    /// A heading of `level` and `text` for a hand-built document.
    private func heading(_ level: Int, _ text: String) -> ExportHeading {
        ExportHeading(level: level, runs: [ExportRun(text)], id: "h-\(level)-\(text.count)")
    }

    /// The 14 print blocks of the Pride and Prejudice sample: the title, the
    /// heading, and 12 paragraphs, split at blank lines.
    private func prideTexts() throws -> [String] {
        let texts = try String(contentsOf: formatSampleURL("brf/pride-and-prejudice-ch1.txt"), encoding: .utf8)
            .trimmingCharacters(in: .newlines)
            .components(separatedBy: "\n\n")
        XCTAssertEqual(texts.count, 14)
        return texts
    }

    /// The sample as the walker makes it from Markdown: `# title`, `##
    /// chapter`, then the 12 paragraphs, of a book by Jane Austen.
    private func prideDocument(language: String? = nil) throws -> ExportDocument {
        let texts = try prideTexts()
        guard texts.count >= 2 else { throw XCTSkip("the sample has too few blocks") }
        let markdown = "# \(texts[0])\n\n## \(texts[1])\n\n" + texts.dropFirst(2).joined(separator: "\n\n") + "\n"
        return try ExportDocumentWalker.document(
            fromMarkdown: markdown,
            book: ExportBookDetails(title: texts[0], author: "Jane Austen", language: language)
        )
    }

    #if os(macOS)
    /// The text blocks of the book `markdown` makes, exported to a file
    /// through the export service with `conversion` chosen, then imported
    /// again with `table` as the Braille setting: the blocks the reader shows
    /// (blank lines left out).
    private func roundTrip(markdown: String, conversion: BookExportConversion, table: String) throws -> [String] {
        let world = try makeIntegrationWorld("Braille Export Round Trip")
        let source = try makeSandboxDirectory("Braille Export Source").appendingPathComponent("Round Trip.md")
        try Data(markdown.utf8).write(to: source)
        let book = try world.importBook(from: source)
        let destination = try makeSandboxDirectory("Braille Export Destination")

        let outcome = BookExportService.export(
            [BookExportService.offer(for: book)], kinds: [.markdown], conversions: [.markdown: conversion], to: destination
        )
        XCTAssertEqual(outcome.failures, [])
        XCTAssertEqual(outcome.exported.count, 1)
        guard let file = outcome.exported.first else { return [] }
        XCTAssertEqual(file.pathExtension, conversion.fileExtension)

        let reimported = try BraillePreferences.$tableForImports.withValue(table) {
            try importedForTest(file).book
        }
        XCTAssertEqual(reimported.format, .braille)
        return allText(of: try openedContent(of: reimported))
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Hosts the options view at the dialog's width until VoiceOver finds
    /// `popUps` pop-up buttons in it, and passes the hosting view to `body`.
    private func withOptionsView(
        _ box: OptionsBox, choosesLineEnds: Bool, popUps: Int, _ body: (NSView) throws -> Void
    ) throws {
        let size = NSSize(width: 520, height: 320)
        let view = OptionsHarness(box: box, choosesLineEnds: choosesLineEnds).frame(width: size.width, height: size.height)
        try withHostedView(
            view, size: size,
            until: { self.clientPopUps(in: $0).count == popUps }
        ) { hosting in
            try body(hosting)
        }
    }
    #endif
}

// MARK: - Test Support

#if os(macOS)
/// The options a hosted options view sets, observable so the view redraws.
@MainActor
private final class OptionsBox: ObservableObject {
    /// The options as the view last set them.
    @Published var options: BrailleExportOptions

    init(_ options: BrailleExportOptions) {
        self.options = options
    }
}

/// The options view bound to a box, offering only the bundled codes, so
/// the pop-ups list the same items on any Mac, whatever tables it has.
private struct OptionsHarness: View {
    @ObservedObject var box: OptionsBox
    let choosesLineEnds: Bool

    var body: some View {
        BrailleExportOptionsView(options: $box.options, choosesLineEnds: choosesLineEnds, codes: BrailleTableCatalog.bundledCodes)
    }
}
#endif

/// A BRF or PEF writer, its type forgotten so a test loops over both.
private struct AnyBrailleWriter {
    /// The writer's `write`, with the arguments in the order the writers take them.
    let write: (ExportDocument, BrailleExportOptions, URL, BookExportCancellation) throws -> Void

    init<Writer: TextExportWriter>(_ writer: Writer) where Writer.Options == BrailleExportOptions {
        write = { document, options, url, cancellation in
            try writer.write(document, options: options, to: url, cancellation: cancellation)
        }
    }
}
