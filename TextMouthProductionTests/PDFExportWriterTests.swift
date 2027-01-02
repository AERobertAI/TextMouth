import CoreGraphics
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import TextMouth
@testable import TextMouthExport
@testable import TextMouthParsers

/// The PDF writer (FMT49): what a screen reader's user gets from an exported
/// PDF, proven by reading every file back with `PDFStructureReader`, which
/// walks the structure tree with Core Graphics' own object functions and
/// checks the rules of PDF/UA-1 that a program can check.
///
/// The books are made up here, most of them walked from Markdown as an export
/// walks a book's content.md, so the tags are compared with the same document
/// the other writers get.
final class PDFExportWriterTests: XCTestCase {
    private typealias Element = PDFStructureReader.Element

    /// The XMP packet has ordered creator and date sequences. A free-form
    /// date stays in the catalog without making an invalid PDF date.
    func testPublicationAndSeparateCreditsInXMP() {
        var book = ExportBookDetails(title: "Notes")
        book.authors = ["A. Butler", "Vega, C."]
        book.narrators = ["J. & F."]
        book.named.editors = ["G. Palma", "J. & F."]
        book.named.bookDescription = "A <guide>."
        book.named.subjects = ["Docks, old", "Wharves"]
        book.publisher = "Quay <Books>"
        book.publicationDate = "1990-08"
        book.isbn = "9780306406157"
        /// Read only the metadata packet. No graphics context is needed.
        func packet(_ book: ExportBookDetails) -> String {
            String(decoding: PDFDocumentMetadata.packet(for: book, outline: [], everyPictureIsDescribed: true), as: UTF8.self)
        }
        let xml = packet(book)
        XCTAssertTrue(xml.contains("<dc:creator><rdf:Seq><rdf:li>A. Butler</rdf:li><rdf:li>Vega, C.</rdf:li>"))
        XCTAssertTrue(xml.contains("<dc:contributor><rdf:Bag><rdf:li>J. &amp; F.</rdf:li>"))
        XCTAssertTrue(xml.contains("<rdf:li>G. Palma</rdf:li></rdf:Bag></dc:contributor>"))
        XCTAssertTrue(xml.contains("<dc:description><rdf:Alt><rdf:li xml:lang=\"x-default\">A &lt;guide&gt;."))
        XCTAssertTrue(xml.contains("<dc:subject><rdf:Bag><rdf:li>Docks, old</rdf:li><rdf:li>Wharves</rdf:li>"))
        XCTAssertTrue(xml.contains("<dc:publisher><rdf:Bag><rdf:li>Quay &lt;Books&gt;</rdf:li>"))
        XCTAssertTrue(xml.contains("<dc:date><rdf:Seq><rdf:li>1990-08</rdf:li>"))
        XCTAssertTrue(xml.contains("<dc:source>urn:isbn:9780306406157</dc:source>"))
        book.isbn = "0000000000"
        XCTAssertFalse(packet(book).contains("urn:isbn:"))
        for date in ["1990", "1992-02-29", "1992-02-29T19:45Z", "1992-02-29T19:45:00.2+03:00"] {
            book.publicationDate = date
            XCTAssertTrue(packet(book).contains("<dc:date><rdf:Seq><rdf:li>\(date)</rdf:li>"), date)
        }
        for date in ["circa 1900", "1990-02-29", "1990-09-11T", "2000-12-01T04:60Z"] {
            book.publicationDate = date
            XCTAssertFalse(packet(book).contains("<dc:date>"), date)
        }
    }

    // MARK: - Every Kind of Element

    /// A book with every kind of block: the tags are the book's blocks, in the
    /// book's order, with the book's words and nothing else, and no rule of
    /// PDF/UA that a program can check is broken.
    func testEveryKindOfElementIsTaggedInReadingOrder() throws {
        let markdown = """
        # Splicing Rope

        The caf\u{E9} office filed a *final* **affluent** `flag()`; see [the knot index](https://example.org/knots?a=1&b=2)\\
        and write to [the editor](mailto:editor@example.org).

        ## Tools

        3. A fid
        4. A sharp knife

           - with a sheath
           - and a lanyard

        5. Tape

        > Measure twice.
        >
        > Cut once.

        ```
        let strands = 3

            tuck(strands)
        ```

        ---

        | Knot | Use |
        | --- | --- |
        | Bowline | A fixed loop |
        | Sheet bend | Joins two ropes |

        ### Finishing

        Whip the end.
        """
        let book = ExportBookDetails(title: "Splicing Rope", author: "Odalys Brenner", language: "en-GB")
        let document = try ExportDocumentWalker.document(fromMarkdown: markdown, book: book, options: PDFExportWriter().walkOptions)
        let pdf = try export(document).pdf

        XCTAssertEqual(pdf.problems, [])
        XCTAssertEqual(pdf.headingProblems, [])
        XCTAssertEqual(pdf.document.children.map(\.role), ["H1", "P", "H2", "L", "BlockQuote", "P", "Table", "H3", "P"])
        // The words, in order: the book's, and the list's marks, which the other writers leave to the reader.
        XCTAssertEqual(words(textWithoutLabels(pdf.document)), words(document.blocks.map(\.plainText).joined(separator: "\n")))

        // What the document says of itself.
        XCTAssertEqual(pdf.language, "en-GB")
        XCTAssertEqual(pdf.title, "Splicing Rope")
        XCTAssertEqual(pdf.author, "Odalys Brenner")
        XCTAssertTrue(pdf.claimsStandard, "a book with a title, a language, and headings in order says it is PDF/UA-1")
        XCTAssertTrue(pdf.metadata.contains("<rdf:li xml:lang=\"x-default\">Splicing Rope</rdf:li>"), pdf.metadata)

        // Headings at their levels, and the same headings as the outline.
        XCTAssertEqual(pdf.headings.map(\.level), [1, 2, 3])
        XCTAssertEqual(pdf.headings.map(\.text), ["Splicing Rope", "Tools", "Finishing"])
        XCTAssertEqual(pdf.outline.map(\.title), ["Splicing Rope", "Tools", "Finishing"])
        XCTAssertEqual(pdf.outline.map(\.depth), [1, 2, 3])
        XCTAssertEqual(pdf.outline.map(\.page), [1, 1, 1])

        // The links say their words and lead somewhere.
        let links = pdf.document.all.filter { $0.role == "Link" }
        XCTAssertEqual(links.map(\.text), ["the knot index", "the editor"])
        XCTAssertEqual(links.map(\.kids.last), [
            .link(address: "https://example.org/knots?a=1&b=2", contents: "the knot index"),
            .link(address: "mailto:editor@example.org", contents: "the editor"),
        ])

        // A hard break is a line feed in the paragraph's words, so the words on its two sides stay apart.
        let paragraph = try XCTUnwrap(pdf.document.children.dropFirst().first)
        XCTAssertTrue(paragraph.text.hasSuffix("see the knot index\nand write to the editor."), paragraph.text)

        // The list: its numbers are the book's, and the list inside an item is inside its body.
        let list = try XCTUnwrap(pdf.document.children.first { $0.role == "L" })
        XCTAssertEqual(list.listNumbering, "Decimal")
        XCTAssertEqual(list.children.map(\.role), ["LI", "LI", "LI"])
        XCTAssertEqual(list.children.map { $0.children.map(\.role) }, [["Lbl", "LBody"], ["Lbl", "LBody"], ["Lbl", "LBody"]])
        XCTAssertEqual(list.children.compactMap { $0.children.first?.text }, ["3.", "4.", "5."])
        let inner = try XCTUnwrap(list.children.dropFirst().first?.children.last?.children.last)
        XCTAssertEqual(inner.role, "L")
        XCTAssertEqual(inner.listNumbering, "Disc")
        XCTAssertEqual(inner.children.compactMap { $0.children.first?.text }, ["\u{2022}", "\u{2022}"])
        XCTAssertEqual(inner.children.compactMap { $0.children.last?.text }, ["with a sheath", "and a lanyard"])

        // The quote holds its paragraphs; the code keeps its lines and its indent.
        XCTAssertEqual(pdf.document.children.first { $0.role == "BlockQuote" }?.children.map(\.text), ["Measure twice.", "Cut once."])
        let code = try XCTUnwrap(pdf.document.all.first { $0.role == "Code" })
        XCTAssertEqual(code.text, "let strands = 3\n\n    tuck(strands)")

        // The table: rows of cells, the first row's heading their columns.
        let table = try XCTUnwrap(pdf.document.children.first { $0.role == "Table" })
        XCTAssertEqual(table.children.map { $0.children.map(\.role) }, [["TH", "TH"], ["TD", "TD"], ["TD", "TD"]])
        XCTAssertEqual(table.children.map { $0.children.map(\.text) }, [["Knot", "Use"], ["Bowline", "A fixed loop"], ["Sheet bend", "Joins two ropes"]])
        XCTAssertEqual(table.children.first?.children.map(\.scope), ["Column", "Column"])

        // What is seen and not read: each page's number, and nothing of it in an element.
        XCTAssertEqual(pdf.artifactText, ["1"])
    }

    /// A table without a header row has no header cell, and a row with fewer
    /// cells than the widest is filled up. A table longer than a page is a table
    /// on each of its pages, which begins with the header row, so that a reader
    /// who comes to it there meets the names of its columns; the rows under it
    /// are the book's, each once and in order.
    func testATableWithoutAHeaderRowAndOneLongerThanAPage() throws {
        let short = ExportTable(rows: [["a", "b", "c"], ["d"]], hasHeaderRow: false)
        let rows = (1...120).map { ["\($0)", "\($0 * $0)"] }
        let long = ExportTable(rows: [["Number", "Square"]] + rows, hasHeaderRow: true)
        let pdf = try export(ExportDocument(book: ExportBookDetails(title: "Tables", language: "en"), blocks: [.table(short), .table(long)])).pdf

        XCTAssertEqual(pdf.problems, [])
        XCTAssertGreaterThan(pdf.pageCount, 2)
        let first = try XCTUnwrap(pdf.document.children.first)
        XCTAssertEqual(first.children.map { $0.children.map(\.role) }, [["TD", "TD", "TD"], ["TD", "TD", "TD"]])
        XCTAssertEqual(first.children.map { $0.children.map(\.text) }, [["a", "b", "c"], ["d", "", ""]])
        let parts = pdf.document.children.dropFirst()
        XCTAssertEqual(parts.map(\.role), Array(repeating: "Table", count: pdf.pageCount))
        XCTAssertEqual(parts.map(\.pages), (1...pdf.pageCount).map { [$0] })
        for part in parts {
            XCTAssertEqual(part.children.first?.children.map(\.text), ["Number", "Square"])
            XCTAssertEqual(part.children.map { $0.children.map(\.scope) }, [["Column", "Column"]] + Array(repeating: [nil, nil], count: part.children.count - 1))
        }
        XCTAssertEqual(parts.flatMap { $0.children.dropFirst() }.map { $0.children.map(\.text) }, rows)
    }

    /// A row longer than a page goes on as a row of the next page's table,
    /// none of its words lost or said twice. A header row so tall that it would
    /// crowd out the rows is drawn once, and a table of a header row alone is one.
    func testARowLongerThanAPageAndHeaderRowsOfEveryHeight() throws {
        let story = counted(900, "story")
        let table = ExportTable(rows: [["Name", "Story"], ["First", "short"], ["Long", story], ["Last", "end"]], hasHeaderRow: true)
        let pdf = try export(ExportDocument(book: ExportBookDetails(title: "Rows", language: "en"), blocks: [.table(table)])).pdf
        XCTAssertEqual(pdf.problems, [])
        XCTAssertGreaterThan(pdf.pageCount, 1)
        XCTAssertEqual(pdf.document.children.map(\.pages), (1...pdf.pageCount).map { [$0] })
        XCTAssertEqual(pdf.document.children.map { $0.children.first?.children.map(\.text) }, Array(repeating: ["Name", "Story"], count: pdf.pageCount))
        let rows = pdf.document.children.flatMap { $0.children.dropFirst() }.map { $0.children.map(\.text) }
        XCTAssertEqual(rows.compactMap(\.first).filter { !$0.isEmpty }, ["First", "Long", "Last"])
        XCTAssertEqual(words(rows.compactMap(\.last).joined(separator: " ")), words("short \(story) end"))

        let alone = ExportTable(rows: [["Only", "Header"]], hasHeaderRow: true)
        let tall = ExportTable(rows: [[counted(100, "head"), "Use"]] + (1...60).map { ["knot\($0)", "use\($0)"] }, hasHeaderRow: true)
        let heads = try export(ExportDocument(book: ExportBookDetails(title: "Heads", language: "en"), blocks: [.table(alone), .table(tall)]), named: "Heads").pdf
        XCTAssertEqual(heads.problems, [])
        XCTAssertGreaterThan(heads.pageCount, 1)
        XCTAssertEqual(heads.document.children.first?.children.map { $0.children.map(\.role) }, [["TH", "TH"]])
        let headerCells = heads.document.children.dropFirst().flatMap(\.all).filter { $0.role == "TH" }
        XCTAssertEqual(headerCells.map { words($0.text) }, [words(counted(100, "head")), ["Use"]])
        XCTAssertEqual(heads.document.all.last { $0.role == "TR" }?.children.map(\.text), ["knot60", "use60"])
    }

    /// No word of a table is cut in two for the width of its column: that
    /// column is wider, and where the page is too narrow for all, the type is
    /// smaller. Cut words are read as two, by Apple's engine too.
    func testTheWordsOfNarrowColumnsStayWhole() throws {
        let wide = [
            "Population", "Administration", "Approximately", "Neighbourhood", "Circumference", "Understanding", "Responsibility", "Characteristics",
        ]
        let tables = [
            ExportTable(rows: [["a", "b", "c", "d", "Administration", "f", "g"], ["1", "2", "3", "4", "5", "6", "Responsibilities"]], hasHeaderRow: true),
            ExportTable(rows: [wide, wide.reversed()], hasHeaderRow: true),
        ]
        let (url, pdf) = try export(ExportDocument(book: ExportBookDetails(title: "Narrow", language: "en"), blocks: tables.map { .table($0) }))
        XCTAssertEqual(pdf.problems, [])
        XCTAssertEqual(pdf.document.children.map { $0.children.map { $0.children.map(\.text) } }, tables.map(\.rows))
        let copied = words(try XCTUnwrap(PDFDocument(url: url)?.string))
        for word in wide + ["Responsibilities"] {
            XCTAssertTrue(copied.contains(word), "PDFKit copies \(word) out of: \(copied)")
        }
    }

    /// A paragraph that goes on over pages, with a link that does too, is one
    /// paragraph and one link, whose words stand in a span on each page: words
    /// that either held itself would not be read on the pages after the first.
    func testAParagraphAndALinkOverPagesHaveASpanOnEach() throws {
        let linked = counted(1200, "link")
        let paragraph: [ExportRun] = [ExportRun("Before "), ExportRun(linked, link: "https://example.org/long"), ExportRun(" and after.")]
        let blocks: [ExportBlock] = [.paragraph(paragraph), .paragraph([ExportRun("On one page.")])]
        let pdf = try export(ExportDocument(book: ExportBookDetails(title: "Cut", language: "en"), blocks: blocks)).pdf

        XCTAssertEqual(pdf.problems, [])
        XCTAssertEqual(pdf.document.children.map { words($0.text) }, blocks.map { words($0.plainText) })
        let cut = try XCTUnwrap(pdf.document.children.first)
        XCTAssertEqual(cut.children.map(\.role), ["Span", "Link", "Span"])
        let link = try XCTUnwrap(cut.children.dropFirst().first)
        XCTAssertGreaterThan(link.pages.count, 1)
        XCTAssertEqual(link.children.map(\.role), Array(repeating: "Span", count: link.pages.count))
        XCTAssertEqual(link.children.map(\.pages), link.pages.sorted().map { [$0] })
        XCTAssertTrue(link.kids.contains(.link(address: "https://example.org/long", contents: String(linked.prefix(200)))), "each line's annotation is named by the link's first words")
        XCTAssertEqual(pdf.document.children.last?.kids, [.content("On one page.", page: pdf.pageCount)], "a paragraph on one page holds its words itself")
    }

    /// Code longer than a page is one code element whose words are the code,
    /// every line end kept, the one at the page's end too, and an empty line
    /// an empty line.
    func testCodeLongerThanAPageKeepsEveryLineEnd() throws {
        let lines = (1...150).map { $0 % 10 == 0 ? "" : "    step(\($0))" }
        let code = lines.joined(separator: "\n")
        let pdf = try export(ExportDocument(book: ExportBookDetails(title: "Code", language: "en"), blocks: [.codeBlock(code)])).pdf

        XCTAssertEqual(pdf.problems, [])
        XCTAssertGreaterThan(pdf.pageCount, 1)
        XCTAssertEqual(pdf.document.children.map(\.role), ["P"])
        XCTAssertEqual(pdf.document.children.first?.children.map(\.role), ["Code"])
        XCTAssertEqual(pdf.document.children.first?.text, code)
    }

    // MARK: - Headings and the Outline

    /// The outline nests as the headings' levels do, each entry leading to
    /// its heading's page. A book whose text has no level-1 heading opens
    /// with its title as one, in the tags and in the outline alike.
    func testTheOutlineNestsAsTheHeadingsDo() throws {
        var markdown = ""
        for part in 1...3 {
            markdown += "## Part \(part)\n\n"
            for section in 1...2 {
                markdown += "### Section \(part).\(section)\n\n" + String(repeating: "Lay the rope along the deck and count the turns. ", count: 60) + "\n\n"
            }
        }
        let book = ExportBookDetails(title: "Deck Work", language: "en")
        let document = try ExportDocumentWalker.document(fromMarkdown: markdown, book: book, options: PDFExportWriter().walkOptions)
        XCTAssertNotNil(document.titleHeading)
        let pdf = try export(document).pdf

        XCTAssertEqual(pdf.problems, [])
        XCTAssertEqual(pdf.headingProblems, [])
        XCTAssertEqual(pdf.headings.map(\.level), [1] + Array(repeating: [2, 3, 3], count: 3).flatMap { $0 })
        XCTAssertEqual(pdf.outline.map(\.title), pdf.headings.map(\.text))
        XCTAssertEqual(pdf.outline.map(\.depth), pdf.headings.map(\.level))
        XCTAssertEqual(pdf.outline.first, PDFStructureReader.OutlineEntry(depth: 1, title: "Deck Work", page: 1))
        XCTAssertEqual(pdf.outline.map(\.page), pdf.outline.map(\.page).sorted(), "the outline follows the pages")
        XCTAssertGreaterThan(try XCTUnwrap(pdf.outline.last?.page), 1)
    }

    /// The headings keep the levels the book gives them, as every other
    /// writer keeps them. A book that begins below level 1 or goes down two
    /// levels at once is tagged all the same and does not say it is PDF/UA-1,
    /// which forbids both.
    func testHeadingLevelsAreTheBooksAndABookThatSkipsOneMakesNoClaim() throws {
        let blocks: [ExportBlock] = [
            .heading(ExportHeading(level: 1, runs: [ExportRun("Top")], id: "top")),
            .heading(ExportHeading(level: 3, runs: [ExportRun("Deep")], id: "deep")),
            .paragraph([ExportRun("Words.")]),
        ]
        let pdf = try export(ExportDocument(book: ExportBookDetails(title: "Skips", language: "en"), blocks: blocks)).pdf

        XCTAssertEqual(pdf.problems, [])
        XCTAssertEqual(pdf.headings.map(\.level), [1, 3])
        XCTAssertEqual(pdf.headingProblems, ["a level 3 heading follows level 1"])
        XCTAssertFalse(pdf.claimsStandard)
        XCTAssertEqual(pdf.outline.map(\.depth), [1, 2], "an outline has no level to skip")
    }

    /// A book without a heading or a title: paragraphs, no outline, no title
    /// to show, and no claim; and a book with nothing at all is one empty page.
    func testABookWithoutHeadings() throws {
        let plain = ExportDocument(book: ExportBookDetails(title: ""), blocks: [.paragraph([ExportRun("Only words.")]), .paragraph([ExportRun("And more.")])])
        let pdf = try export(plain).pdf
        XCTAssertEqual(pdf.problems, [])
        XCTAssertEqual(pdf.document.children.map(\.role), ["P", "P"])
        XCTAssertEqual(pdf.headings.map(\.text), [])
        XCTAssertEqual(pdf.outline, [])
        XCTAssertNil(pdf.title)
        XCTAssertNil(pdf.language)
        XCTAssertFalse(pdf.claimsStandard)

        let empty = try export(ExportDocument(book: ExportBookDetails(title: "Nothing Yet", language: "en"), blocks: []), named: "Empty").pdf
        XCTAssertEqual(empty.problems, [])
        XCTAssertEqual(empty.pageCount, 1)
        XCTAssertEqual(empty.document.kids, [])
        XCTAssertEqual(empty.title, "Nothing Yet")
    }

    // MARK: - Pictures

    /// A picture with a description is a figure that says it, where it stands
    /// among the words, in a table's cell too; a picture without one is an
    /// artifact, which a screen reader passes in silence; and a picture whose
    /// file is gone is its words.
    func testAPictureSaysItsDescriptionAndAnOrnamentSaysNothing() throws {
        let markdown = """
        Before ![A coil of rope on a deck](coil.png) after.

        ![](flourish.png)

        ![Words of a lost picture](gone.png)

        | Knot | Picture |
        | --- | --- |
        | Reef | ![Two ends crossed twice](reef.png) |
        """
        let pictures: [String: ExportPicture] = [
            "coil.png": ExportPicture(number: 1, kind: .png) { Self.picture(width: 240, height: 120) },
            "flourish.png": ExportPicture(number: 2, kind: .png) { Self.picture(width: 90, height: 20) },
            "gone.png": ExportPicture(number: 3, kind: .png) { nil },
            "reef.png": ExportPicture(number: 4, kind: .png) { Self.picture(width: 2400, height: 3200) },
        ]
        let document = try ExportDocumentWalker.document(
            fromMarkdown: markdown, book: ExportBookDetails(title: "Pictures", language: "en"),
            options: PDFExportWriter().walkOptions, pictures: { pictures[$0.source] }
        )
        XCTAssertEqual(document.pictureRuns.count, 4, "the walk found every picture")
        let pdf = try export(document).pdf

        XCTAssertEqual(pdf.problems, [])
        let figures = pdf.document.all.filter { $0.role == "Figure" }
        XCTAssertEqual(figures.map(\.alternativeText), ["A coil of rope on a deck", "Two ends crossed twice"])
        XCTAssertEqual(figures.map(\.text), ["", ""], "a figure's words are its description alone")
        XCTAssertEqual(pdf.picturesInContent, 2, "two pictures are content; the ornament is not")
        // H1 (the title), the paragraph around the first picture, the lost picture's words, the table.
        XCTAssertEqual(pdf.document.children.map(\.role), ["H1", "P", "P", "Table"])
        let first = try XCTUnwrap(pdf.document.children.dropFirst().first)
        XCTAssertEqual(first.kids.map(\.text), ["Before ", "", " after."])
        XCTAssertEqual(pdf.document.children.dropFirst(2).first?.text, "Words of a lost picture")
        XCTAssertEqual(pdf.document.all.last { $0.role == "TD" }?.children.map(\.role), ["Figure"])
        XCTAssertEqual(pdf.pageCount, 1, "a picture larger than the page is made to fit its cell")
    }

    /// A book says it is PDF/UA-1 when every picture has words that say what it
    /// shows, and not when one has none, or only TextMouth's word that it found
    /// nothing to say of it.
    func testAPictureNobodyDescribedLeavesOutTheClaim() throws {
        func claims(_ words: String, isUndescribed: Bool = false) throws -> Bool {
            let picture = ExportPicture(number: 1, kind: .png, isUndescribed: isUndescribed) { Self.picture(width: 40, height: 40) }
            let blocks: [ExportBlock] = [.paragraph([ExportRun("Before "), ExportRun(words, picture: picture)])]
            let pdf = try export(ExportDocument(book: ExportBookDetails(title: "Claim", language: "en"), blocks: blocks), named: "Claim \(words)").pdf
            XCTAssertEqual(pdf.problems, [])
            return pdf.claimsStandard
        }
        XCTAssertTrue(try claims("A coil of rope"))
        XCTAssertFalse(try claims(""))
        XCTAssertFalse(try claims("Image, no description.", isUndescribed: true))
    }

    /// A photo stays a JPEG in the PDF, and a drawing, whose lines a JPEG
    /// would blur, stays as sharp as it was.
    func testAPhotoStaysAJPEG() throws {
        func file(of kind: ExportPictureKind, _ type: UTType) throws -> Data {
            let picture = ExportPicture(number: 1, kind: kind) { Self.picture(width: 300, height: 200, type: type) }
            let blocks: [ExportBlock] = [.paragraph([ExportRun("A net shed", picture: picture)])]
            let (url, pdf) = try export(ExportDocument(book: ExportBookDetails(title: "Photo", language: "en"), blocks: blocks), named: type.identifier)
            XCTAssertEqual(pdf.problems, [])
            XCTAssertEqual(pdf.document.all.filter { $0.role == "Figure" }.map(\.alternativeText), ["A net shed"])
            return try Data(contentsOf: url)
        }
        XCTAssertNotNil(try file(of: .jpeg, .jpeg).range(of: Data("/DCTDecode".utf8)))
        XCTAssertNil(try file(of: .png, .png).range(of: Data("/DCTDecode".utf8)))
    }

    // MARK: - Links

    /// A link is met once on a line, also with a word of it in bold. One with a
    /// picture in it leads somewhere before, at, and after the picture, and one
    /// of a picture alone is described by what the picture shows.
    func testALinkWithABoldWordOrAPictureInIt() throws {
        let address = "https://example.org/knots"
        let picture = ExportPicture(number: 1, kind: .png) { Self.picture(width: 40, height: 40) }
        let blocks: [ExportBlock] = [
            .paragraph([
                ExportRun("See "), ExportRun("the ", link: address), ExportRun("knot", isStrong: true, link: address),
                ExportRun(" index", link: address), ExportRun("."),
            ]),
            .paragraph([ExportRun("before ", link: address), ExportRun("A coil", link: address, picture: picture), ExportRun("after", link: address)]),
            .paragraph([ExportRun("A coil", link: address, picture: picture)]),
        ]
        let pdf = try export(ExportDocument(book: ExportBookDetails(title: "Links", language: "en"), blocks: blocks)).pdf

        XCTAssertEqual(pdf.problems, [])
        let links = pdf.document.all.filter { $0.role == "Link" }
        XCTAssertEqual(links.map { $0.children.map(\.alternativeText) }, [[], [], ["A coil"], [], ["A coil"]])
        XCTAssertEqual(links.map(\.text), ["the knot index", "before ", "", "after", ""])
        XCTAssertEqual(
            links.map { Array($0.kids.dropFirst()) },
            ["the knot index", "before after", "before after", "before after", "A coil"].map { [.link(address: address, contents: $0)] }
        )
    }

    // MARK: - Language and Direction

    /// Text written from right to left: every paragraph says its exact words
    /// in the order they are read, whatever order its glyphs are drawn in,
    /// with the Latin words and the numbers inside it; and the file names the
    /// book's language.
    func testTextWrittenFromTheRightSaysItsWordsInReadingOrder() throws {
        let hebrew = "\u{5E9}\u{5DC}\u{5D5}\u{5DD} \u{5E2}\u{5D5}\u{5DC}\u{5DD} abc 123 \u{5D8}\u{5D5}\u{5D1}"
        let arabic = "\u{645}\u{631}\u{62D}\u{628}\u{627} \u{628}\u{627}\u{644}\u{639}\u{627}\u{644}\u{645}"
        let long = String(repeating: hebrew + ". ", count: 40)
        let latin = "Left to right, and on to its end."
        let opening = "TextMouth \u{5D4}\u{5D5}\u{5D0} \u{5D8}\u{5D5}\u{5D1}."
        let quoting = "Left to right, then \u{5E2}\u{5D5}\u{5DC}\u{5DD}, then left again."
        let blocks: [ExportBlock] = [
            .heading(ExportHeading(level: 1, runs: [ExportRun("\u{5E9}\u{5DC}\u{5D5}\u{5DD}")], id: "heading")),
            .paragraph([ExportRun(hebrew)]),
            .paragraph([ExportRun(arabic)]),
            .paragraph([ExportRun(long)]),
            .paragraph([ExportRun(latin)]),
            .paragraph([ExportRun(opening)]),
            .paragraph([ExportRun(quoting)]),
        ]
        let (url, pdf) = try export(ExportDocument(book: ExportBookDetails(title: "\u{5E9}\u{5DC}\u{5D5}\u{5DD}", language: "he"), blocks: blocks))

        XCTAssertEqual(pdf.problems, [])
        XCTAssertEqual(pdf.language, "he")
        XCTAssertEqual(pdf.document.children.map(\.role), ["H1", "P", "P", "P", "P", "P", "P"])
        XCTAssertEqual(pdf.document.children.map { words($0.text) }, blocks.map { words($0.plainText) })
        XCTAssertEqual(pdf.document.children.first?.text, "\u{5E9}\u{5DC}\u{5D5}\u{5DD}")
        XCTAssertEqual(pdf.outline.map(\.title), ["\u{5E9}\u{5DC}\u{5D5}\u{5DD}"])
        // The words are said by the element, not left to the order of the glyphs.
        XCTAssertEqual(pdf.document.children.dropFirst().first?.children.first?.actualText, hebrew)
        // Apple's engine asks the glyphs all the same: drawn from left to right, a line is a line to it, and not one for each word.
        let copied = try XCTUnwrap(PDFDocument(url: url)?.string)
        for phrase in ["\u{5E9}\u{5DC}\u{5D5}\u{5DD} \u{5E2}\u{5D5}\u{5DC}\u{5DD}", arabic, latin, opening, quoting] {
            XCTAssertTrue(copied.contains(phrase), "PDFKit copies \(phrase) out of: \(copied)")
        }
    }

    /// A book in a language written from right to left is set from the right: a
    /// paragraph in English too, a list's mark to the right of its item, and a
    /// table's first column the right one. A book in English is set from the left.
    func testABookWrittenFromTheRightIsSetFromTheRight() throws {
        let list = ExportList(isOrdered: true, start: 7, depth: 0, items: [ExportListItem(blocks: [.paragraph([ExportRun("item")])])])
        let blocks: [ExportBlock] = [
            .paragraph([ExportRun("opening")]), .list(list), .table(ExportTable(rows: [["first", "second"]], hasHeaderRow: false)),
        ]
        /// How far from the page's left edge each word stands in the PDF of a book in `language`.
        func places(language: String) throws -> (opening: CGFloat, mark: CGFloat, item: CGFloat, first: CGFloat, second: CGFloat) {
            let document = ExportDocument(book: ExportBookDetails(title: "Sides", language: language), blocks: blocks)
            let (url, pdf) = try export(document, named: language)
            XCTAssertEqual(pdf.problems, [])
            let drawn = try XCTUnwrap(PDFDocument(url: url))
            func place(of word: String) throws -> CGFloat {
                let found = try XCTUnwrap(drawn.findString(word, withOptions: []).first, word)
                return found.bounds(for: try XCTUnwrap(found.pages.first)).minX
            }
            return try (place(of: "opening"), place(of: "7"), place(of: "item"), place(of: "first"), place(of: "second"))
        }
        let english = try places(language: "en")
        XCTAssertEqual(english.opening, 72, accuracy: 2)
        XCTAssertLessThan(english.mark, english.item)
        XCTAssertLessThan(english.first, english.second)
        let hebrew = try places(language: "he")
        XCTAssertGreaterThan(hebrew.opening, 480)
        XCTAssertGreaterThan(hebrew.mark, hebrew.item)
        XCTAssertGreaterThan(hebrew.first, hebrew.second)
    }

    /// Lettered and Roman-numeral lists carry their PDF/UA ListNumbering style,
    /// and an untagged right-to-left book still puts list marks to the right.
    func testLetteredRomanAndUntaggedRightToLeftLists() throws {
        let cases: [(NumberedListParts.Style, String, [String])] = [
            (.lowerLetter, "LowerAlpha", ["e.", "f."]),
            (.upperLetter, "UpperAlpha", ["E.", "F."]),
            (.lowerRoman, "LowerRoman", ["v.", "vi."]),
            (.upperRoman, "UpperRoman", ["V.", "VI."]),
        ]
        for (style, expectedTag, expectedLabels) in cases {
            let list = ExportList(
                isOrdered: true, start: 5, depth: 0,
                items: [
                    ExportListItem(blocks: [.paragraph([ExportRun("First")])]),
                    ExportListItem(blocks: [.paragraph([ExportRun("Second")])]),
                ],
                style: style
            )
            let pdf = try export(ExportDocument(book: ExportBookDetails(title: "Styles", language: "en"), blocks: [.list(list)]), named: expectedTag).pdf
            let listNode = try XCTUnwrap(pdf.document.children.first { $0.role == "L" })
            XCTAssertEqual(listNode.listNumbering, expectedTag)
            XCTAssertEqual(listNode.children.compactMap { $0.children.first?.text }, expectedLabels)
        }

        let arabicItem = "\u{645}\u{631}\u{62D}\u{628}\u{627}"
        let arabicList = ExportList(
            isOrdered: true, start: 5, depth: 0,
            items: [ExportListItem(blocks: [.paragraph([ExportRun(arabicItem)])])],
            style: .lowerLetter
        )
        let (url, pdf) = try export(ExportDocument(book: ExportBookDetails(title: "RTL", language: nil), blocks: [.list(arabicList)]), named: "UntaggedRTL")
        XCTAssertEqual(pdf.problems, [])
        let drawn = try XCTUnwrap(PDFDocument(url: url))
        // Set from the right, the mark's period stands to the left of its letter.
        let mark = try XCTUnwrap(drawn.findString("e", withOptions: []).first)
        let text = try XCTUnwrap(drawn.findString(arabicItem, withOptions: []).first)
        XCTAssertGreaterThan(
            mark.bounds(for: try XCTUnwrap(mark.pages.first)).minX,
            text.bounds(for: try XCTUnwrap(text.pages.first)).minX
        )
    }

    /// The characters copy out right: a ligature's glyph as its letters,
    /// accents, a letter with a combining mark, an emoji, and Chinese and
    /// Japanese. PDFKit, the engine behind Preview and VoiceOver, is asked
    /// too: it reads the Japanese kana that are only in Adobe's tables.
    func testLigaturesAccentsAndOtherScriptsCopyOutRight() throws {
        let latin = "The office filed a final affluent flag at the caf\u{E9}; na\u{EF}ve \u{153}uvre, \u{C5}ngstr\u{F6}m."
        let other = "\u{65E5}\u{672C}\u{8A9E}\u{306E}\u{6587}\u{7AE0} and \u{4E2D}\u{6587} and \u{1F600}"
        let blocks: [ExportBlock] = [.paragraph([ExportRun(latin)]), .paragraph([ExportRun(other)])]
        let (url, pdf) = try export(ExportDocument(book: ExportBookDetails(title: "Letters", language: "en"), blocks: blocks))

        XCTAssertEqual(pdf.problems, [])
        XCTAssertEqual(pdf.document.children.first?.text, latin)
        let copied = try XCTUnwrap(PDFDocument(url: url)?.string)
        for word in words(latin) + words(other).filter({ $0 != "\u{1F600}" }) {
            XCTAssertTrue(copied.contains(word), "PDFKit copies \(word) out of: \(copied)")
        }
        // This reader has no tables for a font of Adobe's character collections, and says how many
        // characters it left out for that; every other one of the eight is there, and the emoji.
        let read = try XCTUnwrap(pdf.document.children.last?.text)
        XCTAssertTrue(read.contains("\u{1F600}") && read.contains(" and "), read)
        let ideographs = read.unicodeScalars.filter { (0x3000..<0xA000).contains($0.value) }.count
        XCTAssertEqual(ideographs + pdf.charactersLeftToCollections, 8, read)
    }

    /// A word with soft hyphens in it, as a publisher marks where it may be
    /// parted, is one word, at a line's end too, in the outline, and in a link;
    /// and words with a tab between them are two.
    func testSoftHyphensPartNoWordAndTabsPartTwo() throws {
        let word = "un\u{AD}fast\u{AD}en\u{AD}able"
        let blocks: [ExportBlock] = [
            .heading(ExportHeading(level: 1, runs: [ExportRun(word)], id: "heading")),
            .paragraph([ExportRun(String(repeating: word + " knots, ", count: 60))]),
            .paragraph([ExportRun(word, link: "https://example.org/")]),
            .paragraph([ExportRun("a tab\tbetween\twords\tof every\tlength\there")]),
        ]
        let (url, pdf) = try export(ExportDocument(book: ExportBookDetails(title: "Soft", language: "en"), blocks: blocks))
        XCTAssertEqual(pdf.problems, [])
        XCTAssertEqual(pdf.outline.map(\.title), ["unfastenable"])
        XCTAssertEqual(pdf.document.all.last { $0.role == "Link" }?.kids.last, .link(address: "https://example.org/", contents: "unfastenable"))
        let copied = words(try XCTUnwrap(PDFDocument(url: url)?.string))
        XCTAssertEqual(copied.filter { $0 == "unfastenable" }.count, 62, "\(copied)")
        XCTAssertEqual(Array(copied.suffix(9)), ["a", "tab", "between", "words", "of", "every", "length", "here", "1"])
    }

    // MARK: - A Very Long Book

    /// A book of some hundred pages: every paragraph is one element, also
    /// those a page's end cuts, the outline leads to every chapter, every
    /// page's number is an artifact, and no rule is broken.
    func testAVeryLongBookKeepsEveryParagraphWhole() throws {
        var blocks: [ExportBlock] = []
        for chapter in 1...120 {
            blocks.append(.heading(ExportHeading(level: 1, runs: [ExportRun("Chapter \(chapter)")], id: "chapter-\(chapter)")))
            for paragraph in 1...25 {
                blocks.append(.paragraph([ExportRun(
                    "Paragraph \(paragraph) of chapter \(chapter). " + String(repeating: "The rope runs through the block and back again. ", count: 10)
                )]))
            }
        }
        let pdf = try export(ExportDocument(book: ExportBookDetails(title: "A Long Haul", language: "en"), blocks: blocks)).pdf

        XCTAssertEqual(pdf.problems, [])
        XCTAssertGreaterThan(pdf.pageCount, 400)
        XCTAssertEqual(pdf.document.children.count, blocks.count)
        XCTAssertEqual(pdf.document.children.map { words($0.text) }, blocks.map { words($0.plainText) })
        XCTAssertEqual(pdf.outline.count, 120)
        XCTAssertEqual(pdf.artifactText, (1...pdf.pageCount).map(String.init))
        let cut = pdf.document.children.filter { $0.role == "P" && $0.kids.count > 1 }
        XCTAssertGreaterThan(cut.count, 100, "paragraphs go on over a page's end, each as one element")
    }

    /// A paragraph as long as a book, as a text without a blank line has one,
    /// is one element with every word once and in order, and its link is one
    /// link, though it is laid out a stretch at a time.
    func testAParagraphAsLongAsABook() throws {
        let runs = [ExportRun(counted(30_000, "word") + " "), ExportRun(counted(6000, "link"), link: "https://example.org/"), ExportRun(" " + counted(9000, "end"))]
        let pdf = try export(ExportDocument(book: ExportBookDetails(title: "One Breath", language: "en"), blocks: [.paragraph(runs)])).pdf
        XCTAssertEqual(pdf.problems, [])
        XCTAssertGreaterThan(pdf.pageCount, 50)
        XCTAssertEqual(pdf.document.children.map(\.role), ["P"])
        XCTAssertEqual(words(pdf.document.text), words(runs.plainText))
        XCTAssertEqual(pdf.document.all.filter { $0.role == "Link" }.count, 1)
    }

    // MARK: - Stopping and Failing

    /// An export stopped before it begins, or while its pages are drawn,
    /// throws `CancellationError` and leaves nothing in the folder.
    func testAStoppedExportLeavesNothing() throws {
        let folder = try makeSandboxDirectory("PDF Export Stopped")
        let stopped = BookExportCancellation()
        stopped.cancel()
        let words = ExportDocument(book: ExportBookDetails(title: "Stopped"), blocks: [.paragraph([ExportRun("Words.")])])
        XCTAssertThrowsError(try PDFExportWriter().write(
            words, options: NoTextExportOptions(), to: folder.appendingPathComponent("Before.pdf"), cancellation: stopped
        )) { XCTAssertTrue($0 is CancellationError) }

        // Stop is pressed while the first picture is read, in the middle of the drawing.
        let midway = BookExportCancellation()
        let picture = ExportPicture(number: 1, kind: .png) {
            midway.cancel()
            return Self.picture(width: 40, height: 40)
        }
        let blocks: [ExportBlock] = [.paragraph([ExportRun("A dot", picture: picture)])]
            + (1...400).map { .paragraph([ExportRun("Paragraph \($0). " + String(repeating: "More rope. ", count: 80))]) }
        XCTAssertThrowsError(try PDFExportWriter().write(
            ExportDocument(book: ExportBookDetails(title: "Stopped"), blocks: blocks), options: NoTextExportOptions(),
            to: folder.appendingPathComponent("Midway.pdf"), cancellation: midway
        )) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    /// The writer never writes over a file: one that is there stays as it
    /// was, the export fails, and no other file is left beside it.
    func testAFileAlreadyThereIsLeftAsItWas() throws {
        let folder = try makeSandboxDirectory("PDF Export Taken")
        let taken = folder.appendingPathComponent("Taken.pdf")
        try Data("mine".utf8).write(to: taken)
        let document = ExportDocument(book: ExportBookDetails(title: "Taken"), blocks: [.paragraph([ExportRun("Words.")])])

        XCTAssertThrowsError(try PDFExportWriter().write(document, options: NoTextExportOptions(), to: taken, cancellation: BookExportCancellation()))
        XCTAssertEqual(try Data(contentsOf: taken), Data("mine".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["Taken.pdf"])
    }

    /// A write that fails while the pages are drawn, as on a full disk, is the
    /// error thrown. Core Graphics says nothing of one: the pages would only
    /// end somewhere, and be refused for their shape.
    func testAWriteThatFailsWhileThePagesAreDrawnIsTheErrorThrown() throws {
        let folder = try makeSandboxDirectory("PDF Export Unwritten")
        let url = folder.appendingPathComponent("Drawn.pdf")
        try Data().write(to: url)
        let document = ExportDocument(book: ExportBookDetails(title: "Unwritten"), blocks: [.paragraph([ExportRun("Words.")])])
        // A file open for reading takes no writes.
        let file = PDFDrawingFile(PDFOutput(to: try FileHandle(forReadingFrom: url)))
        XCTAssertThrowsError(try PDFPageComposer.draw(document, to: file, cancellation: BookExportCancellation())) { error in
            XCTAssertEqual((error as NSError).domain, NSCocoaErrorDomain, "\(error)")
        }
    }

    /// Pages that are not of the shape the tags are written into are refused
    /// with the export's sentence, and no file is made: there is no PDF
    /// without its tags. The log gets what was found, in English.
    func testPagesOfAnotherShapeAreRefusedAndNoFileIsMade() throws {
        let folder = try makeSandboxDirectory("PDF Export Refused")
        let target = folder.appendingPathComponent("Out.pdf")
        let document = ExportDocument(book: ExportBookDetails(title: "Shape"), blocks: [.paragraph([ExportRun("Words.")])])
        let drawn = folder.appendingPathComponent("Drawn.pdf")
        let drawing = try PDFPageComposer.draw(document, to: PDFDrawingFile(PDFOutput(creating: drawn)), cancellation: BookExportCancellation())

        // Not a PDF at all.
        let text = folder.appendingPathComponent("Text.pdf")
        try Data("Not a PDF.".utf8).write(to: text)
        // A structure that says another page was drawn than the file holds.
        var twoPages = drawing.structure
        twoPages.beginPage()
        // A structure that says less was marked on the page than the content holds.
        var fewerMarks = PDFStructure()
        fewerMarks.beginPage()

        for (source, structure) in [(text, drawing.structure), (drawn, twoPages), (drawn, fewerMarks)] {
            XCTAssertThrowsError(try PDFFileRewriter.rewrite(
                source, structure: structure, details: PDFFileRewriter.Details(language: nil), to: target, cancellation: BookExportCancellation()
            )) { error in
                XCTAssertEqual(error.localizedDescription, "The PDF could not be written with its tags for screen readers. Choose EPUB or Word instead.")
                XCTAssertEqual(BookExportFailure.logReason(of: error).hasPrefix("PDF "), true, BookExportFailure.logReason(of: error))
                XCTAssertEqual("\(error)", BookExportFailure.logReason(of: error), "a test that throws it prints why")
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        }
        // The same pages with their own structure are written.
        try PDFFileRewriter.rewrite(
            drawn, structure: drawing.structure, details: PDFFileRewriter.Details(language: "en"), to: target, cancellation: BookExportCancellation()
        )
        XCTAssertEqual(try PDFStructureReader(contentsOf: target).problems, [])
    }

    // MARK: - PDF's Syntax

    /// A text string is written in parentheses when it is ASCII, its
    /// parentheses and backslashes escaped, and else as UTF-16 in hexadecimal.
    func testTextStrings() {
        XCTAssertEqual(PDFSyntax.textString("A (fixed) loop\\"), "(A \\(fixed\\) loop\\\\)")
        XCTAssertEqual(PDFSyntax.textString("caf\u{E9}"), "<FEFF00630061006600E9>")
        XCTAssertEqual(PDFSyntax.textString("\u{1F600}"), "<FEFFD83DDE00>")
        XCTAssertEqual(PDFSyntax.textString("two\nlines"), "<FEFF00740077006F000A006C0069006E00650073>")
    }

    /// The marks of a page's content are found where they are, and not in a
    /// string that spells one, in an inline image's data, or where Core
    /// Graphics names a ligature's letters without a number.
    func testMarkedContentIsFoundOutsideStringsAndImages() throws {
        let content = "q /P << /MCID 1 >> BDC BT (a \\) /P << /MCID 9 >> BDC) Tj ET EMC "
            + "/Span << /ActualText (fi) >> BDC (x) Tj EMC BI /W 1 ID /P << /MCID 8 >> BDC EI "
            + "/P <</MCID 2>> BDC [ (b) -2 <2F50> ] TJ EMC Q"
        let bytes = Array(content.utf8)
        let openings = try PDFSyntax.markedContentOpenings(in: bytes)
        XCTAssertEqual(openings.map { String(decoding: bytes[$0], as: UTF8.self) }, ["/P << /MCID 1 >> BDC", "/P <</MCID 2>> BDC"])
        XCTAssertThrowsError(try PDFSyntax.markedContentOpenings(in: Array("(never closed".utf8)))
    }

    /// Objects are read as they are written, a reference told from two
    /// numbers, and a stream deflated here inflates to what it was.
    func testObjectsAndStreamsRoundTrip() throws {
        let source = "<< /Type /Page /Parent 3 0 R /MediaBox [ 0 0 612 792 ] /Title (a \\(b\\) c) /Flag true /None null /Kids [ 4 0 R 12 5 ] >>"
        let value = try PDFObjectParser.value(in: Array(source.utf8))
        XCTAssertEqual(value.serialized, source)
        XCTAssertEqual(value.dictionary?["Parent"], .reference(number: 3, generation: 0))
        XCTAssertEqual(value.dictionary?["Kids"], .array([.reference(number: 4, generation: 0), .number("12"), .number("5")]))
        XCTAssertThrowsError(try PDFObjectParser.value(in: Array("<< /Open (".utf8)))

        let bytes = Array(String(repeating: "BT (rope) Tj ET ", count: 500).utf8)
        XCTAssertEqual(try PDFSyntax.inflate(PDFSyntax.deflate(bytes)), bytes)
        XCTAssertEqual(try PDFSyntax.inflate(PDFSyntax.deflate([])), [], "a stream of nothing is one too")
        XCTAssertThrowsError(try PDFSyntax.inflate([1, 2, 3, 4]))
    }

    // MARK: - The Picker

    /// PDF is offered after EPUB and before braille, on the Mac and the
    /// iPhone alike, with a hint that says what the file is for; its walk
    /// keeps the pictures and none of the book's page markers.
    func testPDFIsOfferedAfterEPUB() throws {
        let writer = try XCTUnwrap(TextExportWriters.writer(id: "pdf"))
        XCTAssertEqual(writer.name, "PDF")
        XCTAssertEqual(writer.fileExtension, "pdf")
        XCTAssertEqual(
            writer.hint,
            "A tagged PDF for printing and sharing. Screen readers find its headings, lists, tables, links, and picture descriptions, and its headings are its outline."
        )
        var expected = ExportWalkOptions.plain
        expected.keepsPictures = true
        XCTAssertEqual(writer.walkOptions, expected)
        let ids = TextExportWriters.all.map(\.id)
        XCTAssertEqual(Array(ids.suffix(4)), ["epub", "pdf", "brf", "pef"])
        XCTAssertNotEqual(writer.id, TextExportWriters.markdownID)
    }

    // MARK: - Helpers

    /// Writes `document` as a PDF in a new folder of the test's sandbox, and
    /// reads it back. Nothing else is left in the folder.
    private func export(_ document: ExportDocument, named name: String = "Book") throws -> (url: URL, pdf: PDFStructureReader) {
        let folder = try makeSandboxDirectory("PDF Export \(name)")
        let url = folder.appendingPathComponent("\(name).pdf")
        try PDFExportWriter().write(document, options: NoTextExportOptions(), to: url, cancellation: BookExportCancellation())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["\(name).pdf"], "the pages' own file is removed")
        return (url, try PDFStructureReader(contentsOf: url))
    }

    /// `count` words, each `word` and its number, apart by spaces: a text of
    /// which it shows when a word is missing, said twice, or out of its place.
    private func counted(_ count: Int, _ word: String) -> String {
        (1...count).map { "\(word)\($0)" }.joined(separator: " ")
    }

    /// `text` as its words: what is between its white space.
    private func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// The words under `element` without the marks of list items, each block
    /// apart from the next: a link, a span, and code are parts of their line.
    private func textWithoutLabels(_ element: Element) -> String {
        guard element.role != "Lbl" else { return " " }
        if let actual = element.actualText { return actual }
        let isPartOfALine = ["Link", "Span", "Code"].contains(element.role)
        return element.kids.map { kid -> String in
            if case .element(let child) = kid { return textWithoutLabels(child) }
            return kid.text
        }.joined() + (isPartOfALine ? "" : " ")
    }

    /// A picture of one colour, `width` by `height` pixels, as a file of `type`.
    private static func picture(width: Int, height: Int, type: UTType = .png) -> Data? {
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(srgbRed: 0.2, green: 0.5, blue: 0.3, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
