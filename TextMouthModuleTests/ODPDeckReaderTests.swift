import XCTest
import ZIPFoundation
@testable import TextMouthParsers

/// TextMouth's own reader of OpenDocument presentations (FMT36): what it
/// makes of the samples (`odp/harbour.odp` and `fodp/harbour.fodp`, written
/// by `Scripts/make-slide-samples.py`, and the older `odp/tides.odp`), of
/// small decks built here for one rule at a time, and of files built to hurt
/// it. A deck is untrusted input: every read here runs on a thread of its
/// own with a time limit, and must end with a deck or with an error the
/// reader names.
final class ODPDeckReaderTests: XCTestCase {
    /// Impress can save the same formula object as Writer, or put the
    /// MathML in a frame anchored in a paragraph.
    func testFormulaFramesKeepTheirReadingOrderAndLoseOnlyTheirPreview() throws {
        let formula = "<math xmlns=\"http://www.w3.org/1998/Math/MathML\"><msub><mi>p</mi><mn>1</mn></msub></math>"
        let object = """
            <draw:frame><draw:object xlink:href="./Object 1"><text:p>Preview</text:p></draw:object>
            <draw:image xlink:href="replacement.png"/>
            <svg:desc>Preview</svg:desc></draw:frame>
            """
        let inline = "<draw:frame text:anchor-type=\"as-char\"><draw:object>\(formula)</draw:object></draw:frame>"
        let page = odpPage(object + odpFrame("<text:p>Before \(inline) after.</text:p>"))
        let file = try makeSlidePackage(parts: [
            "content.xml": Data(odpContentXML(page).utf8), "Object 1/content.xml": Data(formula.utf8),
        ], named: "Formulas.odp")
        let html = SlideBookWriter.html(of: try XCTUnwrap(deck(at: file)), includesPages: true)
        XCTAssertFalse(html.contains("Preview"), html)
        let markdown = try HTMLToMarkdownConverter.convert(html)
        let text = try MarkdownDocParser.parseChapter(markdown: markdown).text
        XCTAssertTrue(text.hasSuffix("p₁\n\nBefore p₁ after."), text)
        XCTAssertEqual(markdown.components(separatedBy: Equation.markerPrefix).count, 3)
    }


    // MARK: - Helpers

    /// The deck of the file at `url`, or nil with the test failed.
    private func deck(at url: URL, file: StaticString = #filePath, line: UInt = #line) -> SlideDeck? {
        guard let outcome = readDeck(at: url, file: file, line: line) else { return nil }
        do {
            return try outcome.get()
        } catch {
            XCTFail("\(url.lastPathComponent) was refused: \(error)", file: file, line: line)
            return nil
        }
    }

    /// The slides of a package whose content holds `pages`.
    private func slides(
        _ pages: String, styles: String = "", file: StaticString = #filePath, line: UInt = #line
    ) throws -> [Slide]? {
        deck(at: try makeODPPackage(content: odpContentXML(pages, styles: styles)), file: file, line: line)?.slides
    }

    /// The sample deck as both of its forms hold it.
    private var harbour: SlideDeck {
        SlideDeck(title: "Harbour Pilot Briefing", author: "A. Sample", slides: [
            // The date, footer, and page number frames are not read.
            Slide(number: 1, title: "Harbour Pilot Briefing", blocks: [slideParagraph("Morning tide, berth nine")]),
            Slide(
                number: 2,
                title: "Tide Windows",
                blocks: [
                    slideParagraph("High water at 06:40", list: .bulleted),
                    slideParagraph("Slack lasts twenty minutes", level: 1, list: .bulleted),
                    slideParagraph("Low water at 12:55", list: .bulleted),
                    // The comment anchored in the paragraph is not read.
                    slideParagraph("Check the gauge before leaving the quay."),
                    .picture(description: "Chart of the channel with the dredged lane marked"),
                    // The empty placeholder is passed over.
                ],
                notes: [slideParagraph("Remind the crew that the gauge reads in metres.")]
            ),
            // A hidden page keeps its number and title; its text is not read.
            Slide(number: 3, isHidden: true, title: "Old Schedule"),
            Slide(number: 4, title: "Berths", blocks: [
                .picture(description: "Berth table"),
                .table(rows: [
                    ["Berth", "Depth", "Crane"], ["Nine", "11 metres", "Yes"], ["Twelve", "8 metres", ""],
                    ["Closed for dredging"],
                ]),
                slideParagraph("North quay"),
                slideParagraph("South quay"),
            ]),
            Slide(number: 5, blocks: [
                slideParagraph("Questions for the harbour master"),
                slideParagraph("Radio channel", list: .bulleted),
                slideParagraph("Pilot ladder side", list: .bulleted),
            ]),
        ])
    }

    // MARK: - The Samples

    /// The whole of the sample deck from its package: pages in order, the
    /// title frame's text the title, the rest in the page's own order.
    func testTheHarbourPackageReadsWhole() throws {
        XCTAssertEqual(deck(at: try copyOfFormatSample("odp/harbour.odp")), harbour)
    }

    /// The flat form of the same deck reads the same, its title and author
    /// from its own head.
    func testTheFlatHarbourDocumentReadsTheSame() throws {
        XCTAssertEqual(deck(at: try copyOfFormatSample("fodp/harbour.fodp")), harbour)
    }

    /// The bytes decide, not the name: a package named as a flat document
    /// or as a PowerPoint deck, and a flat document named as a package,
    /// read as what they are.
    func testTheBytesDecideWhateverTheName() throws {
        for name in ["template.otp", "misnamed.fodp", "misnamed.pptx"] {
            XCTAssertEqual(deck(at: try copyOfFormatSample("odp/harbour.odp", named: name)), harbour, name)
        }
        XCTAssertEqual(deck(at: try copyOfFormatSample("fodp/harbour.fodp", named: "misnamed.odp")), harbour)
    }

    /// The older sample, written by hand with no metadata and no media type.
    func testTheTidesSampleReads() throws {
        XCTAssertEqual(deck(at: try copyOfFormatSample("odp/tides.odp")), SlideDeck(slides: [
            Slide(number: 1, title: "Welcome to the tide tables", blocks: [
                slideParagraph("Tides follow the moon", list: .bulleted), slideParagraph("Two highs, two lows", list: .bulleted),
            ]),
            Slide(
                number: 2, title: "Reading the chart", blocks: [slideParagraph("Heights are in metres", list: .bulleted)],
                notes: [slideParagraph("Say that the chart is chart datum, not sea level.")]
            ),
            Slide(number: 3, title: "Questions", blocks: [slideParagraph("Ask now or by email", list: .bulleted)]),
        ]))
    }

    // MARK: - Pages

    /// A page is hidden by its drawing-page style alone: a style of another
    /// family with the same name hides nothing.
    func testAPageIsHiddenByItsDrawingPageStyle() throws {
        let styles = ["<style:style style:name=\"dp9\" style:family=\"drawing-page\">",
            "<style:drawing-page-properties presentation:visibility=\"hidden\"/></style:style>",
            "<style:style style:name=\"gr1\" style:family=\"graphic\">",
            "<style:drawing-page-properties presentation:visibility=\"hidden\"/></style:style>",
            "<style:style style:name=\"dp1\" style:family=\"drawing-page\">",
            "<style:drawing-page-properties presentation:visibility=\"visible\"/></style:style>",
        ].joined()
        let pages = [odpPage(odpFrame("<text:p>Shown</text:p>", class: "title"), style: "dp1"),
            odpPage(odpFrame("<text:p>Hidden</text:p>", class: "title") + odpFrame("<text:p>Its text</text:p>"), style: "dp9"),
            odpPage(odpFrame("<text:p>Graphic style</text:p>", class: "title"), style: "gr1"),
            odpPage(odpFrame("<text:p>No style</text:p>", class: "title")),
        ].joined()
        XCTAssertEqual(try slides(pages, styles: styles), [
            Slide(number: 1, title: "Shown"), Slide(number: 2, isHidden: true, title: "Hidden"),
            Slide(number: 3, title: "Graphic style"), Slide(number: 4, title: "No style"),
        ])
    }

    /// Only the first title frame is the title, and a master page's frames,
    /// which are layout, are not read at all.
    func testTitlesAndMasterPages() throws {
        let pages = odpPage(
            odpFrame("<text:p>Body first</text:p>") + odpFrame("<text:p>The Title</text:p>", class: "title")
                + odpFrame("<text:p>Second title</text:p>", class: "title")
        )
        XCTAssertEqual(try slides(pages), [
            Slide(number: 1, title: "The Title", blocks: [slideParagraph("Body first"), slideParagraph("Second title")]),
        ])

        let flat = """
            <?xml version="1.0" encoding="UTF-8"?>
            <office:document \(Self.odpNamespaces) office:mimetype="\(Self.odpMediaType)">\
            <office:master-styles><style:master-page style:name="Default">\
            \(odpFrame("<text:p>Click to edit the title</text:p>", class: "title"))\
            <presentation:notes>\(odpFrame("<text:p>Click to edit the notes</text:p>", class: "notes"))</presentation:notes>\
            </style:master-page></office:master-styles>\
            <office:body><office:presentation>\(odpPage(odpFrame("<text:p>Real</text:p>", class: "title")))\
            </office:presentation></office:body></office:document>
            """
        XCTAssertEqual(deck(at: try makeSlideFile(flat, named: "Masters.fodp"))?.slides, [Slide(number: 1, title: "Real")])
    }

    // MARK: - Text, Tables, and Shapes

    /// Lists nest to their depth, spaces, tabs, and line breaks keep words
    /// apart, and comments, tracked changes, and ruby text are not read.
    func testListsWhiteSpaceAndUnreadElements() throws {
        let deepList = String(repeating: "<text:list><text:list-item>", count: 12) + "<text:p>Deepest</text:p>"
            + String(repeating: "</text:list-item></text:list>", count: 12)
        let frame = odpFrame(
            ["<text:p>one<text:s text:c=\"4000000000\"/>two<text:tab/>three<text:line-break/>four</text:p>",
                "<text:p>base<text:ruby-text>reading</text:ruby-text><office:annotation><text:p>comment</text:p></office:annotation>",
                "<text:span> and <text:span>more</text:span></text:span></text:p>",
                "<text:tracked-changes><text:p>deleted words</text:p></text:tracked-changes>",
                "<text:p>   </text:p><text:h text:outline-level=\"1\">A heading in a box</text:h>",
                "<text:list><text:list-header><text:p>Header</text:p></text:list-header>",
                "<text:list-item><text:p>Item</text:p></text:list-item></text:list>",
                deepList,
            ].joined()
        )
        XCTAssertEqual(try slides(odpPage(frame))?.first?.blocks, [
            slideParagraph("one two three four"), slideParagraph("base and more"), slideParagraph("A heading in a box"),
            slideParagraph("Header", list: .bulleted), slideParagraph("Item", list: .bulleted),
            slideParagraph("Deepest", level: 8, list: .bulleted),
        ])
    }

    /// A table's cell holds its paragraphs' words as one run; a covered
    /// cell is left out; a row or cell said to repeat is read once; and a
    /// table inside a cell gives its words to that cell.
    func testATablesCells() throws {
        let table = ["<draw:frame><table:table>",
            "<table:table-row><table:table-cell><text:p>Two</text:p><text:p>lines</text:p></table:table-cell>",
            "<table:table-cell table:number-columns-spanned=\"2\"><text:p>Wide</text:p></table:table-cell>",
            "<table:covered-table-cell><text:p>Covered</text:p></table:covered-table-cell></table:table-row>",
            "<table:table-row table:number-rows-repeated=\"1000000\">",
            "<table:table-cell table:number-columns-repeated=\"1000000\"><text:p>Again</text:p></table:table-cell>",
            "<table:table-cell><table:table><table:table-row><table:table-cell><text:p>Inner</text:p></table:table-cell>",
            "</table:table-row></table:table><text:p>after</text:p></table:table-cell></table:table-row>",
            "</table:table></draw:frame>",
        ].joined()
        XCTAssertEqual(try slides(odpPage(table))?.first?.blocks, [
            .table(rows: [["Two lines", "Wide"], ["Again", "Inner after"]]),
        ])
    }

    /// A wordless shape is read by its description, or else its title (also
    /// where the description is only the name of the picture's file); a
    /// shape with words by its words; a group by its description and then
    /// its shapes, in place. A picture or an object with neither is there
    /// without a description, known by its file (FR62), unless it is decoration,
    /// the still picture of a film or a table, or in a group with a description.
    func testDescriptionsAndGroups() throws {
        let page = odpPage(
            ["<draw:frame><draw:image/><svg:title>Short title</svg:title></draw:frame>",
                "<draw:frame><draw:image/><svg:title>Unused</svg:title><svg:desc>A tug beside the quay</svg:desc></draw:frame>",
                "<draw:frame><draw:image xlink:href=\"Pictures/mole.png\"/></draw:frame>",
                "<draw:frame><draw:object xlink:href=\"./Object 1\"/><draw:image xlink:href=\"./ObjectReplacements/Object 1\"/></draw:frame>",
                "<draw:frame draw:decorative=\"true\"><draw:image/></draw:frame>",
                "<draw:frame><draw:plugin/><draw:image/></draw:frame>",
                "<draw:frame><table:table><table:table-row><table:table-cell><text:p>Berth</text:p></table:table-cell></table:table-row></table:table>",
                "<draw:image/></draw:frame>",
                "<draw:g><svg:desc>A quay</svg:desc><draw:frame><draw:image/></draw:frame></draw:g>",
                "<draw:frame draw:name=\"Picture 1\"><draw:image/><svg:title>The mole</svg:title><svg:desc>mole.png</svg:desc></draw:frame>",
                "<draw:custom-shape><svg:desc>Not read</svg:desc><text:p>Words win</text:p></draw:custom-shape>",
                "<draw:g><svg:desc>Two quays</svg:desc><draw:rect><text:p>North</text:p></draw:rect>",
                "<draw:g><draw:ellipse><text:p>Nested</text:p></draw:ellipse></draw:g></draw:g>",
                "<draw:line><svg:desc>An arrow to berth nine</svg:desc></draw:line>",
            ].joined()
        )
        XCTAssertEqual(try slides(page)?.first?.blocks, [
            .picture(description: "Short title"), .picture(description: "A tug beside the quay"),
            .undescribedPicture(in: "Pictures/mole.png"), .undescribedPicture(in: "./Object 1"), .table(rows: [["Berth"]]),
            .picture(description: "A quay"),
            .picture(description: "The mole"), slideParagraph("Words win"),
            .picture(description: "Two quays"), slideParagraph("North"), slideParagraph("Nested"),
            .picture(description: "An arrow to berth nine"),
        ])
    }

    /// Of a page's notes only the notes frame is read; the furniture
    /// frames and empty placeholders of a page are not read.
    func testNotesAndFurniture() throws {
        let page = odpPage(
            [odpFrame("<text:p>Footer words</text:p>", class: "footer") + odpFrame("<text:p>Header words</text:p>", class: "header"),
                odpFrame("<text:p>12</text:p>", class: "page-number") + odpFrame("<text:p>Today</text:p>", class: "date-time"),
                "<draw:frame presentation:class=\"outline\" presentation:placeholder=\"true\"><draw:text-box>",
                "<text:p>Click to add text</text:p></draw:text-box></draw:frame>",
                odpFrame("<text:p>Kept</text:p>", class: "outline"),
                "<presentation:notes><draw:page-thumbnail/>" + odpFrame("<text:p>A thumbnail's caption</text:p>", class: "page"),
                odpFrame("<text:p>First note.</text:p><text:p>Second note.</text:p>", class: "notes") + "</presentation:notes>",
            ].joined()
        )
        XCTAssertEqual(try slides(page), [
            Slide(
                number: 1, blocks: [slideParagraph("Kept")],
                notes: [slideParagraph("First note."), slideParagraph("Second note.")]
            ),
        ])
    }

    /// A producer may bind the namespaces to any prefixes.
    func testOtherPrefixesReadTheSame() throws {
        let content = """
            <?xml version="1.0" encoding="UTF-8"?>
            <o:document-content xmlns:o="urn:oasis:names:tc:opendocument:xmlns:office:1.0" \
            xmlns:t="urn:oasis:names:tc:opendocument:xmlns:text:1.0" xmlns:d="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" \
            xmlns:pr="urn:oasis:names:tc:opendocument:xmlns:presentation:1.0"><o:body><o:presentation><d:page>\
            <d:frame pr:class="title"><d:text-box><t:p>Renamed</t:p></d:text-box></d:frame>\
            <pr:notes><d:frame pr:class="notes"><d:text-box><t:p>Its note</t:p></d:text-box></d:frame></pr:notes>\
            </d:page></o:presentation></o:body></o:document-content>
            """
        XCTAssertEqual(deck(at: try makeODPPackage(content: content))?.slides, [
            Slide(number: 1, title: "Renamed", notes: [slideParagraph("Its note")]),
        ])
    }

    // MARK: - Names

    /// The title and author are the metadata's: the creator, or else who
    /// first made the deck. Damaged metadata loses the names and nothing else.
    func testTheNamesComeFromTheMetadata() throws {
        let content = odpContentXML(odpPage(odpFrame("<text:p>One</text:p>", class: "title")))
        /// A `meta.xml` whose `office:meta` holds `fields`.
        func meta(_ fields: String) -> String {
            "<office:document-meta \(Self.odpNamespaces)><office:meta>\(fields)</office:meta></office:document-meta>"
        }
        let named = try makeODPPackage(
            content: content,
            meta: meta("<dc:title>Tide Tables</dc:title><meta:initial-creator>First</meta:initial-creator><dc:creator>Second</dc:creator>")
        )
        XCTAssertEqual(deck(at: named).map { [$0.title, $0.author] }, ["Tide Tables", "Second"])
        XCTAssertEqual(try SlideDeckReader.names(at: named).map { [$0.title, $0.author] }, ["Tide Tables", "Second"])

        let first = try makeODPPackage(content: content, meta: meta("<meta:initial-creator>First</meta:initial-creator>"))
        XCTAssertEqual(deck(at: first).map { [$0.title, $0.author] }, ["", "First"])

        let damaged = try makeODPPackage(content: content, meta: "<office:document-meta")
        XCTAssertEqual(deck(at: damaged), SlideDeck(slides: [Slide(number: 1, title: "One")]))
    }

    /// A flat document's names are read from its head alone: the reading
    /// for them stops at the body, so a damaged body does not lose them.
    func testAFlatDocumentsNamesAreReadFromItsHead() throws {
        let whole = odpFlatXML(
            odpPage(odpFrame("<text:p>One</text:p>", class: "title")),
            meta: "<dc:title>Flat Deck</dc:title><dc:creator>Ada Quill</dc:creator>"
        )
        XCTAssertEqual(
            try SlideDeckReader.names(at: makeSlideFile(whole, named: "Flat.fodp")).map { [$0.title, $0.author] }, ["Flat Deck", "Ada Quill"]
        )
        let cut = try makeSlideFile(String(whole.dropLast(60)), named: "Cut.fodp")
        XCTAssertEqual(try SlideDeckReader.names(at: cut).map { [$0.title, $0.author] }, ["Flat Deck", "Ada Quill"])
        assertDeckRefused(cut, with: SlideDeckError.unreadable, "a flat document cut short")
    }

    // MARK: - Refusals

    /// A package or a flat document that states another kind of
    /// OpenDocument document is refused; a type that is junk, or missing,
    /// refuses nothing.
    func testAnotherKindOfOpenDocumentIsRefused() throws {
        let content = odpContentXML(odpPage(odpFrame("<text:p>One</text:p>", class: "title")))
        let expected = SlideDeck(slides: [Slide(number: 1, title: "One")])
        let spreadsheet = "application/vnd.oasis.opendocument.spreadsheet"
        assertDeckRefused(
            try makeODPPackage(content: content, mediaType: spreadsheet), with: SlideDeckError.unreadable, "a spreadsheet's type"
        )
        for mediaType in [Self.odpMediaType + "-template", "junk", nil] {
            XCTAssertEqual(deck(at: try makeODPPackage(content: content, mediaType: mediaType)), expected, mediaType ?? "none")
        }

        let page = odpPage(odpFrame("<text:p>One</text:p>", class: "title"))
        assertDeckRefused(
            try makeSlideFile(odpFlatXML(page, mediaType: spreadsheet), named: "Sheet.fodp"),
            with: SlideDeckError.unreadable, "a flat spreadsheet"
        )
        XCTAssertEqual(deck(at: try makeSlideFile(odpFlatXML(page, mediaType: nil), named: "Untyped.fodp")), expected)
    }

    /// A text document's body, a file that is not markup, and a package
    /// whose content is damaged are no deck.
    func testFilesThatAreNoPresentationAreRefused() throws {
        let text = """
            <office:document-content \(Self.odpNamespaces)><office:body><office:text>\
            <draw:page><draw:frame><draw:text-box><text:p>Not slides</text:p></draw:text-box></draw:frame></draw:page>\
            </office:text></office:body></office:document-content>
            """
        assertDeckRefused(try makeODPPackage(content: text, mediaType: nil), with: SlideDeckError.unreadable, "a text body")
        assertDeckRefused(try makeSlideFile("Minutes of the harbour board", named: "Notes.fodp"), with: SlideDeckError.unreadable, "plain text")
        let cut = String(odpContentXML(odpPage(odpFrame("<text:p>One</text:p>", class: "title"))).dropLast(40))
        assertDeckRefused(try makeODPPackage(content: cut), with: SlideDeckError.unreadable, "content cut short")
        assertEmptyDeckFileRefused(try makeSlideFile("", named: "Empty.fodp"))
    }

    // MARK: - Hostile Files

    /// A document type declaration (and so any entity of the file's own),
    /// and markup nested deeper than any deck's, are refused.
    func testEntitiesAndDeepNestingAreRefused() throws {
        let bomb = """
            <?xml version="1.0"?><!DOCTYPE office:document [<!ENTITY a "aaaaaaaaaa"><!ENTITY b "&a;&a;&a;&a;&a;&a;&a;&a;">]>
            <office:document \(Self.odpNamespaces)><office:body><office:presentation>\
            \(odpPage(odpFrame("<text:p>&b;&b;&b;</text:p>")))</office:presentation></office:body></office:document>
            """
        assertDeckRefused(try makeSlideFile(bomb, named: "Bomb.fodp"), with: SlideDeckError.unreadable, "entities")
        let deep = odpPage(String(repeating: "<draw:g>", count: 400) + String(repeating: "</draw:g>", count: 400))
        assertDeckRefused(try makeODPPackage(content: odpContentXML(deep)), with: SlideDeckError.unreadable, "400 nested groups")
    }

    /// A deck of more pages than TextMouth reads is refused by name.
    func testADeckOfTooManyPagesIsRefused() throws {
        let pages = String(repeating: "<draw:page/>", count: SlideDeckLimits.maximumSlides + 1)
        assertDeckRefused(try makeODPPackage(content: odpContentXML(pages)), with: SlideDeckError.tooManySlides, "10,001 pages")
        // Exactly the limit is read.
        let most = String(repeating: "<draw:page/>", count: SlideDeckLimits.maximumSlides)
        XCTAssertEqual(deck(at: try makeODPPackage(content: odpContentXML(most)))?.slides.count, SlideDeckLimits.maximumSlides)
    }

    /// The deck is held to what TextMouth reads from one document: its
    /// content part is refused past the limit, before any of it is parsed.
    func testTheDeckIsHeldToTheDocumentLimit() throws {
        let paragraph = "<text:p>" + String(repeating: "tide ", count: 400) + "</text:p>"
        let package = try makeODPPackage(content: odpContentXML(odpPage(odpFrame(String(repeating: paragraph, count: 100)))))
        // 100 paragraphs of 2,000 bytes: the part is about 200,000 bytes.
        for (limit, fits) in [(Int64(1_000_000), true), (Int64(100_000), false)] {
            let outcome = finishing(within: 20, "a budget of \(limit)") {
                try DocumentByteLimit.$current.withValue(limit) { try SlideDeckReader.deck(at: package) }
            }
            switch try XCTUnwrap(outcome) {
            case .success(let deck):
                XCTAssertTrue(fits, "a deck past \(limit) bytes was read")
                XCTAssertEqual(deck.slides.first?.blocks.count, 100)
            case .failure(let error):
                XCTAssertFalse(fits, "a deck within \(limit) bytes was refused: \(error)")
                XCTAssertEqual(error as? DocumentTooLargeError, DocumentTooLargeError(limit: limit))
            }
        }
    }

    /// The field of the slide's number, and of the deck's count, is not
    /// read in an ordinary text box either: the number is the book's page,
    /// and a program may write only a stand-in for it. Another field (a
    /// date) is read by the text it last showed.
    func testTheSlideNumberFieldIsNotRead() throws {
        let box = odpFrame(
            "<text:p>Slide <text:page-number>&lt;number&gt;</text:page-number> of <text:page-count>9</text:page-count>,"
                + " <text:date>3 May</text:date></text:p>"
        )
        XCTAssertEqual(try slides(odpPage(box))?.first?.blocks, [slideParagraph("Slide of , 3 May")])
    }

    /// What the model keeps is counted against the budget, and not only the
    /// words of its paragraphs: thousands of one-letter paragraphs, or of
    /// empty cells, spend it, so a small content part of very many small
    /// things cannot fill memory with the model.
    func testEveryThingTheModelKeepsCountsAgainstTheBudget() throws {
        // Each content part is well within 100,000 bytes, and so are its
        // paragraphs' words; what it makes the model keep is not.
        let letters = odpFrame(String(repeating: "<text:p>x</text:p>", count: 2_000))
        let cells = "<draw:frame><table:table><table:table-row>" + String(repeating: "<table:table-cell/>", count: 2_000)
            + "</table:table-row></table:table></draw:frame>"
        for (label, shapes, blocks) in [("2,000 one-letter paragraphs", letters, 2_000), ("2,000 empty cells", cells, 1)] {
            let package = try makeODPPackage(content: odpContentXML(odpPage(shapes)))
            for (limit, fits) in [(Int64(1_000_000), true), (Int64(100_000), false)] {
                let outcome = finishing(within: 20, "\(label) in a budget of \(limit)") {
                    try DocumentByteLimit.$current.withValue(limit) { try SlideDeckReader.deck(at: package) }
                }
                switch try XCTUnwrap(outcome) {
                case .success(let deck):
                    XCTAssertTrue(fits, "\(label) were read within \(limit) bytes")
                    XCTAssertEqual(deck.slides.first?.blocks.count, blocks, label)
                case .failure(let error):
                    XCTAssertFalse(fits, "\(label) were refused within \(limit) bytes: \(error)")
                    XCTAssertEqual(error as? DocumentTooLargeError, DocumentTooLargeError(limit: limit), label)
                }
            }
        }
    }

    /// Markup in the wrong place is read without a trap: ends with no
    /// beginning, cells outside rows, text outside paragraphs.
    func testMisplacedMarkupIsReadWithoutATrap() throws {
        let page = odpPage(
            ["<text:p>A paragraph in no shape</text:p><table:table-cell><text:p>A cell in no table</text:p></table:table-cell>",
                "<svg:desc>A description of nothing</svg:desc><text:list-item/><table:table-row/>",
                "<draw:frame>loose words<table:table-row><table:table-cell><text:p>Row in no table</text:p>",
                "</table:table-cell></table:table-row><draw:text-box><text:p>Kept</text:p></draw:text-box></draw:frame>",
                "<presentation:notes><presentation:notes>" + odpFrame("<text:p>Note</text:p>", class: "notes"),
                "</presentation:notes></presentation:notes>",
                odpFrame("<text:p>After the notes</text:p>"),
            ].joined()
        )
        XCTAssertEqual(try slides(page), [
            Slide(
                number: 1, blocks: [slideParagraph("Row in no table"), slideParagraph("Kept"), slideParagraph("After the notes")],
                notes: [slideParagraph("Note")]
            ),
        ])
    }

    /// Both samples damaged a few bytes at a time: each read ends with a
    /// deck or an error the reader names, in good time, never with a trap.
    func testDamagedCopiesOfTheSamplesNeverTrap() throws {
        let folder = try makeSandboxDirectory("SlideFuzz")
        // Seeded, so the damage of one run is the damage of every run.
        var generator = SplitMix64(seed: 0x0D9_F0D9)
        for sample in ["odp/harbour.odp", "fodp/harbour.fodp"] {
            let original = try Data(contentsOf: try formatSampleURL(sample))
            for round in 0..<40 {
                var damaged = original
                for _ in 0..<(1 + round % 4) {
                    let index = Int.random(in: 0..<damaged.count, using: &generator)
                    damaged[index] = UInt8.random(in: 0...255, using: &generator)
                }
                let file = folder.appendingPathComponent("damaged-\(round)-\((sample as NSString).lastPathComponent)")
                try damaged.write(to: file)
                guard let outcome = readDeck(at: file, within: 20) else { continue }
                if case .failure(let error) = outcome {
                    let named = error is SlideDeckError || error is DocumentTooLargeError || error is PasswordProtectedDocument
                        || error is FileImportError
                    XCTAssertTrue(named, "\(sample) round \(round) threw an error the reader does not name: \(error)")
                }
            }
        }
    }
}
