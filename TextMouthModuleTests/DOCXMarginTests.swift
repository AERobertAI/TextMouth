import XCTest
@testable import TextMouthArchives
@testable import TextMouthParsers

// MARK: - Headers, Footers, and Comments in Word Documents

/// The DOCX reader reads the headers and footers of a document's pages (DR16)
/// and the comments on its words (DR15) only when it is asked to: a header or
/// footer once, before the first words of the section where it first applies
/// or changes, and the comments after the text and its notes. When it is not
/// asked, the Markdown is what it always was, to the byte.
final class DOCXMarginTests: XCTestCase {

    // MARK: - Fixtures

    /// A header or footer part whose content is `content`.
    private func marginXML(_ content: String, root: String = "hdr") -> String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:\(root) \(Self.docxNamespaces)>\(content)</w:\(root)>
        """
    }

    /// A paragraph that ends a section whose properties are `properties`.
    private func endOfSection(_ text: String, _ properties: String) -> String {
        "<w:p><w:pPr><w:sectPr>\(properties)</w:sectPr></w:pPr>\(docxRun(text))</w:p>"
    }

    /// The reference of a section to the header or footer kept in `name`.
    private func reference(_ kind: String, _ name: String, type: String = "default") -> String {
        "<w:\(kind)Reference w:type=\"\(type)\" r:id=\"\(name)\"/>"
    }

    /// The runs of a field with `code` that last showed `result`, as Word
    /// writes one.
    private func field(_ code: String, _ result: String) -> String {
        """
        <w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> \(code) </w:instrText></w:r>\
        <w:r><w:fldChar w:fldCharType="separate"/></w:r>\(docxRun(result))<w:r><w:fldChar w:fldCharType="end"/></w:r>
        """
    }

    /// A run that refers to the comment numbered `id`.
    private func commentReference(_ id: Int, _ properties: String = "") -> String {
        "<w:r><w:rPr>\(properties)</w:rPr><w:commentReference w:id=\"\(id)\"/></w:r>"
    }

    /// The Markdown of a document read as `reading`. `margins` are its header
    /// and footer parts by name, each with the relationship of the same name.
    private func markdown(
        _ body: String, margins: [String: String] = [:], comments: String? = nil, footnotes: String? = nil,
        settings: String? = nil, as reading: MarginReading, includesPages: Bool = false,
        damage: ((DOCXParserError) -> Void)? = nil
    ) throws -> String {
        var parts: [String: String] = [:]
        for (name, content) in margins { parts["word/\(name).xml"] = content }
        let relationships = margins.keys.sorted().map {
            "<Relationship Id=\"\($0)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/header\" Target=\"\($0).xml\"/>"
        }
        parts[DOCXParser.Part.documentRelationships] = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\(relationships.joined())</Relationships>
            """
        if let comments { parts[DOCXParser.Part.comments] = docxNotesXML(root: "comments", comments) }
        if let settings { parts[DOCXParser.Part.settings] = docxNotesXML(root: "settings", settings) }
        let url = try makeDOCXPackage(document: docxDocumentXML(body), footnotes: footnotes, otherParts: parts)
        return try MarginReading.$current.withValue(reading) {
            try DOCXParser.extractMarkdown(
                from: url, includesPages: includesPages, reportIncompleteContent: damage ?? DOCXParser.logIncompleteContent
            )
        }
    }

    /// `markdown`'s paragraphs as they are read, one line each.
    private func heard(_ markdown: String) throws -> [String] {
        try MarkdownDocParser.parseChapter(markdown: markdown).text.components(separatedBy: "\n").filter { !$0.isEmpty }
    }

    // MARK: - Not asked

    /// With neither asked for, the Markdown is that of the same text with no
    /// header, footer, or comment at all, to the byte.
    func testNothingIsReadUnlessAsked() throws {
        let sections = reference("header", "top") + reference("footer", "bottom")
        let text = { (ending: String, mark: String) in
            self.docxParagraph(self.docxRun("First") + mark) + self.endOfSection("Second", ending) + self.docxParagraph(self.docxRun("Third"))
        }
        for includesPages in [false, true] {
            let full = try markdown(
                text(sections, commentReference(1)),
                margins: ["top": marginXML(docxParagraph(docxRun("Harbour Report"))), "bottom": marginXML(docxParagraph(docxRun("Draft")))],
                comments: "<w:comment w:id=\"1\" w:author=\"Oda Brandt\">\(docxParagraph(docxRun("Check")))</w:comment>",
                as: .neither, includesPages: includesPages
            )
            let bare = try markdown(text("", ""), as: .neither, includesPages: includesPages)
            XCTAssertEqual(full, bare)
        }
    }

    /// Each of the two is read without the other.
    func testEachIsAskedForByItself() throws {
        let body = docxParagraph(docxRun("Words") + commentReference(1)) + "<w:sectPr>\(reference("header", "top"))</w:sectPr>"
        let margins = ["top": marginXML(docxParagraph(docxRun("Harbour Report")))]
        let comments = "<w:comment w:id=\"1\" w:author=\"Oda Brandt\">\(docxParagraph(docxRun("Check")))</w:comment>"
        XCTAssertEqual(
            try heard(markdown(body, margins: margins, comments: comments, as: .headersAndFooters)), ["Header: Harbour Report", "Words"]
        )
        XCTAssertEqual(try heard(markdown(body, margins: margins, comments: comments, as: .comments)), ["Words", "Comment by Oda Brandt: Check"])
        XCTAssertEqual(
            try heard(markdown(body, margins: margins, comments: comments, as: .both)),
            ["Header: Harbour Report", "Words", "Comment by Oda Brandt: Check"]
        )
    }

    /// The words of a link in a header stay apart from those beside it, though
    /// the space stands among the link's own (B344).
    func testALinkInAHeaderIsKeptApart() throws {
        let link = "<w:hyperlink w:anchor=\"harbour\">\(docxRun(" the harbour "))</w:hyperlink>"
        let header = marginXML("<w:p>\(docxRun("See"))\(link)\(docxRun("office"))</w:p>")
        let body = docxParagraph(docxRun("Words")) + "<w:sectPr>\(reference("header", "top"))</w:sectPr>"
        XCTAssertEqual(try heard(markdown(body, margins: ["top": header], as: .headersAndFooters)), ["Header: See the harbour office", "Words"])
    }

    // MARK: - Where a header is read

    /// A header that goes on is read once; one that changes is read where the
    /// section that changes it begins, and so is the footer, by itself. A
    /// section that names none has those of the section before.
    func testAHeaderIsReadWhereItFirstAppliesOrChanges() throws {
        let body = endOfSection("One", reference("header", "a") + reference("footer", "f"))
            + endOfSection("Two", "")
            + endOfSection("Three", reference("header", "b"))
            + docxParagraph(docxRun("Four")) + "<w:sectPr>\(reference("header", "a"))</w:sectPr>"
        let margins = [
            "a": marginXML(docxParagraph(docxRun("Tides"))), "b": marginXML(docxParagraph(docxRun("Moorings"))),
            "f": marginXML(docxParagraph(docxRun("Port Authority")), root: "ftr"),
        ]
        XCTAssertEqual(try heard(markdown(body, margins: margins, as: .headersAndFooters)), [
            "Header: Tides", "Footer: Port Authority", "One", "Two", "Header: Moorings", "Three", "Header: Tides", "Four",
        ])
    }

    /// A chapter whose first page has no header of its own, or one that is
    /// empty, doesn't bring the running header back as a new one.
    func testAHeaderThatComesBackIsNotNew() throws {
        let body = endOfSection("One", reference("header", "a")) + endOfSection("Two", reference("header", "blank"))
            + docxParagraph(docxRun("Three")) + "<w:sectPr>\(reference("header", "a"))</w:sectPr>"
        let margins = ["a": marginXML(docxParagraph(docxRun("Tides"))), "blank": marginXML("<w:p/>")]
        XCTAssertEqual(try heard(markdown(body, margins: margins, as: .headersAndFooters)), ["Header: Tides", "One", "Two", "Three"])
    }

    /// The first page's header counts only where the section has a title page,
    /// and the even pages' only where the document's settings say so.
    func testTheHeadersOfTheFirstAndTheEvenPages() throws {
        let references = reference("header", "first", type: "first") + reference("header", "odd") + reference("header", "even", type: "even")
        let margins = Dictionary(uniqueKeysWithValues: ["first", "odd", "even"].map { ($0, marginXML(docxParagraph(docxRun("The \($0)")))) })
        let plain = docxParagraph(docxRun("Words")) + "<w:sectPr>\(references)</w:sectPr>"
        XCTAssertEqual(try heard(markdown(plain, margins: margins, as: .headersAndFooters)), ["Header: The odd", "Words"])
        let titled = docxParagraph(docxRun("Words")) + "<w:sectPr>\(references)<w:titlePg/></w:sectPr>"
        XCTAssertEqual(
            try heard(markdown(titled, margins: margins, settings: "<w:evenAndOddHeaders/>", as: .headersAndFooters)),
            ["Header: The first", "Header: The odd", "Header: The even", "Words"]
        )
    }

    /// A header begins no page: it stands on the page the section begins, after
    /// that page's marker, and the pages are the same with it.
    func testAHeaderStandsOnThePageItsSectionBegins() throws {
        let body = endOfSection("One", reference("header", "a")) + docxParagraph(docxRun("Two"))
            + "<w:sectPr>\(reference("header", "b"))</w:sectPr>"
        let margins = ["a": marginXML(docxParagraph(docxRun("Tides"))), "b": marginXML(docxParagraph(docxRun("Moorings")))]
        let read = try markdown(body, margins: margins, as: .headersAndFooters, includesPages: true)
        XCTAssertEqual(try pageLabels(of: read), ["1", "2"])
        let second = try XCTUnwrap(read.range(of: "<!-- page: 2"))
        let header = try XCTUnwrap(read.range(of: "Header: Moorings"))
        XCTAssertLessThan(second.lowerBound, header.lowerBound, read)
        XCTAssertLessThan(try XCTUnwrap(read.range(of: "One")).lowerBound, second.lowerBound, read)
    }

    /// The first words of a section may be a table's, a text box's, or a list
    /// item's: the header comes before them, and a table stays one table.
    func testAHeaderComesBeforeATableABoxAndAList() throws {
        let margins = ["a": marginXML(docxParagraph(docxRun("Tides")))]
        let end = "<w:sectPr>\(reference("header", "a"))</w:sectPr>"
        let cell = { (text: String) in "<w:tc>\(self.docxParagraph(self.docxRun(text)))</w:tc>" }
        let table = "<w:tbl><w:tr>\(cell("Port"))\(cell("Depth"))</w:tr><w:tr>\(cell("Vik"))\(cell("9"))</w:tr></w:tbl>"
        let read = try markdown(table + end, margins: margins, as: .headersAndFooters)
        XCTAssertEqual(compact(read), "Header: Tides\n\n| Port | Depth |\n| --- | --- |\n| Vik | 9 |")

        let box = "<w:p><w:r><w:pict><v:shape><v:textbox><w:txbxContent>\(docxParagraph(docxRun("Boxed")))</w:txbxContent></v:textbox></v:shape></w:pict></w:r></w:p>"
        XCTAssertEqual(try heard(markdown(box + docxParagraph(docxRun("After")) + end, margins: margins, as: .headersAndFooters)), [
            "Header: Tides", "Boxed", "After",
        ])
    }

    /// Words nobody reads (hidden ones) don't bring the header; the first that
    /// are read do.
    func testAHeaderWaitsForWordsThatAreRead() throws {
        let body = endOfSection("One", "") + docxParagraph(docxRun("secret", "<w:vanish/>")) + docxParagraph("") + docxParagraph(docxRun("Two"))
            + "<w:sectPr>\(reference("header", "a"))</w:sectPr>"
        let margins = ["a": marginXML(docxParagraph(docxRun("Tides")))]
        XCTAssertEqual(try heard(markdown(body, margins: margins, as: .headersAndFooters)), ["One", "Header: Tides", "Two"])
    }

    // MARK: - What is read of one

    /// The words at the left, in the middle, and at the right of a line, its
    /// paragraphs, and the cells of its tables are parted by commas; its bold
    /// is layout, and a picture nobody described is not noted in it.
    func testTheLineOfAHeader() throws {
        let cell = { (text: String) in "<w:tc>\(self.docxParagraph(self.docxRun(text)))</w:tc>" }
        let picture = """
            <w:r><w:drawing><wp:inline><wp:docPr id="1" name="Logo"/><a:graphic><a:graphicData><pic:pic><pic:blipFill>\
            <a:blip r:embed="rId4"/></pic:blipFill></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>
            """
        let header = marginXML(
            docxParagraph(picture + docxRun("Harbour ", "<w:b/>") + docxRun("Report") + "<w:r><w:tab/></w:r>" + docxRun("May 2026"))
                + docxParagraph(docxRun("For the board.")) + docxParagraph(docxRun("Draft"))
                + "<w:tbl><w:tr>\(cell("Vik"))</w:tr><w:tr>\(cell("Oslo"))</w:tr></w:tbl>"
        )
        let body = docxParagraph(docxRun("Words")) + "<w:sectPr>\(reference("header", "a"))</w:sectPr>"
        XCTAssertEqual(try heard(markdown(body, margins: ["a": header], as: .headersAndFooters)), [
            "Header: Harbour Report, May 2026, For the board. Draft, Vik, Oslo", "Words",
        ])
    }

    /// The page's number is that of the page the header is read on, in the
    /// section's own numbering, or what the file last showed when the book has
    /// no pages. Two headers that differ in it alone are one, and a number
    /// repeated in the footer is spoken just once.
    func testThePageNumberOfAHeader() throws {
        let numbered = marginXML(docxParagraph(docxRun("Tides, page ") + field("PAGE \\* MERGEFORMAT", "7")))
        let simple = marginXML(docxParagraph(docxRun("Tides, page ") + "<w:fldSimple w:instr=\" PAGE \">\(docxRun("9"))</w:fldSimple>"))
        let alone = marginXML(docxParagraph(docxRun("- ") + field("PAGE", "7") + docxRun(" -")), root: "ftr")
        let body = endOfSection("One", reference("header", "a") + reference("footer", "f") + "<w:pgNumType w:fmt=\"lowerRoman\" w:start=\"4\"/>")
            + docxParagraph(docxRun("Two")) + "<w:sectPr>\(reference("header", "b"))</w:sectPr>"
        let margins = ["a": numbered, "b": simple, "f": alone]
        XCTAssertEqual(
            try heard(markdown(body, margins: margins, as: .headersAndFooters, includesPages: true)), ["Header: Tides, page iv", "One", "Two"]
        )
        XCTAssertEqual(try heard(markdown(body, margins: margins, as: .headersAndFooters)), ["Header: Tides, page 7", "One", "Two"])
        let only = docxParagraph(docxRun("Words")) + "<w:sectPr>\(reference("footer", "f"))<w:pgNumType w:fmt=\"lowerRoman\" w:start=\"4\"/></w:sectPr>"
        XCTAssertEqual(try heard(markdown(only, margins: margins, as: .neither)), ["Words"])
        XCTAssertEqual(try heard(markdown(only, margins: margins, as: .headersAndFooters)), ["Page 7", "Words"])
        XCTAssertEqual(try heard(markdown(only, margins: margins, as: .headersAndFooters, includesPages: true)), ["Page iv", "Words"])
    }

    /// A date is read as the file last showed it. A heading that the header
    /// repeats from the text is not: the file keeps one of them for all pages.
    /// The code of a field is never read.
    func testTheOtherFieldsOfAHeader() throws {
        let header = marginXML(docxParagraph(
            field("DATE \\@ \"d MMMM yyyy\"", "3 May 2026") + "<w:r><w:tab/></w:r>" + field("STYLEREF \"Heading 1\"", "Chapter 9")
                + "<w:r><w:tab/></w:r>" + docxRun("Tides")
        ))
        let body = docxParagraph(docxRun("Words")) + "<w:sectPr>\(reference("header", "a"))</w:sectPr>"
        XCTAssertEqual(try heard(markdown(body, margins: ["a": header], as: .headersAndFooters)), ["Header: 3 May 2026, Tides", "Words"])
    }

    // MARK: - Damage

    /// The diagnostic itself names the damaged part. String interpolation can
    /// give just the type name where the app ships without reflection metadata.
    private func assertDamage(
        _ reports: [DOCXParserError], in part: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        guard reports.count == 1, case let .malformedXML(path, _)? = reports.first else {
            return XCTFail("Expected one malformed part, got \(reports.map(\.logDescription))", file: file, line: line)
        }
        XCTAssertEqual(path, part, file: file, line: line)
    }

    /// A header that is damaged, or that the package does not hold, is left
    /// out: the book is read, and the damage is reported.
    func testADamagedHeaderNeverRefusesTheBook() throws {
        let body = docxParagraph(docxRun("Words")) + "<w:sectPr>\(reference("header", "a"))\(reference("footer", "missing"))</w:sectPr>"
        var damage: [DOCXParserError] = []
        let read = try markdown(body, margins: ["a": "<w:hdr><w:p>"], as: .headersAndFooters) { damage.append($0) }
        XCTAssertEqual(compact(read), "Words")
        assertDamage(damage, in: "word/a.xml")
    }

    /// A broken footer leaves both the text and a readable header intact.
    func testADamagedFooterKeepsTheHeaderAndTheBook() throws {
        let body = docxParagraph(docxRun("Words")) + "<w:sectPr>\(reference("header", "top"))\(reference("footer", "bottom"))</w:sectPr>"
        let margins = ["top": marginXML(docxParagraph(docxRun("Draft"))), "bottom": "<w:ftr><w:p>"]
        var damage: [DOCXParserError] = []
        let read = try markdown(body, margins: margins, as: .headersAndFooters) { damage.append($0) }
        XCTAssertEqual(try heard(read), ["Header: Draft", "Words"])
        assertDamage(damage, in: "word/bottom.xml")
    }

    /// Several relationships can name the same part. The first actual
    /// use should pay for it once. After the budget is spent the reader
    /// can still inherit it, but must open no more parts.
    func testOneReadPerPartAndNonePastTheBudget() throws {
        var visited: [String] = []
        var decoded: [String] = []
        var reader = DOCXMarginReader(part: { path, limit in
            if path == DOCXParser.Part.settings { return nil }
            visited.append(path)
            XCTAssertEqual(limit, visited.count == 1 ? 6 : 3)
            return Data("abc".utf8)
        }, lines: { _, path in
            decoded.append(path)
            return ([path], nil)
        })
        var first = DOCXSection()
        first.margins.add(.header, ["r:id": "a"])
        first.margins.add(.footer, ["r:id": "b"])
        first.margins.add(.header, ["r:id": "unused", "w:type": "even"])
        var second = DOCXSection()
        second.margins.add(.header, ["r:id": "c"])
        var third = DOCXSection()
        third.margins.add(.header, ["r:id": "d"])
        let targets = ["a": "same.xml", "b": "./same.xml", "c": "next.xml", "d": "past.xml", "unused": "unused.xml"]
        let result = try reader.margins(of: [first, second, third, DOCXSection()], limit: 6) { id in
            targets[id].flatMap { OfficePartPaths.resolve($0, relativeTo: DOCXParser.Part.document) }
        }
        XCTAssertEqual(visited, ["word/same.xml", "word/next.xml"])
        XCTAssertEqual(decoded, visited)
        XCTAssertEqual(result.map { $0.map { $0.line(page: nil) } }, [
            ["Header: word/same.xml", "Footer: word/same.xml"],
            ["Header: word/next.xml", "Footer: word/same.xml"],
            ["Footer: word/same.xml"], ["Footer: word/same.xml"],
        ])
    }

    /// A file made to say two long headers by turns, in hundreds of sections,
    /// adds no more than the most the headers of a book may.
    func testHeadersCannotFillTheBook() throws {
        // Each must fit in a single margin, or none will be read and
        // even a reader with no whole-book bound would pass.
        let long = String(repeating: "tide ", count: 1_500)
        let margins = ["a": marginXML(docxParagraph(docxRun("A \(long)"))), "b": marginXML(docxParagraph(docxRun("B \(long)")))]
        let body = (0..<400).map { endOfSection("Words", reference("header", $0.isMultiple(of: 2) ? "a" : "b")) }.joined()
        let read = try markdown(body, margins: margins, as: .headersAndFooters)
        XCTAssertGreaterThan(read.utf8.count, 900_000)
        XCTAssertLessThan(read.utf8.count, 1_100_000)
        XCTAssertEqual(try heard(read).filter { $0 == "Words" }.count, 400)
    }

    // MARK: - Comments

    /// The comments follow the text and its notes, in the order the file keeps
    /// them, each after the name of who wrote it; one of several paragraphs
    /// says it once.
    func testCommentsFollowTheNotes() throws {
        let comments = """
            <w:comment w:id="1" w:author="Oda  Brandt" w:initials="OB">\(docxParagraph(docxRun("Is this so?")))\(docxParagraph(docxRun("I doubt it.")))</w:comment>
            <w:comment w:id="2">\(docxParagraph(docxRun("Unsigned")))</w:comment>
            <w:comment w:id="3" w:author="A_B*">\(docxParagraph(docxRun("On the note")))</w:comment>
            """
        let footnotes = docxNotesXML(
            root: "footnotes", "<w:footnote w:id=\"1\">\(docxParagraph(docxRun("A note") + commentReference(3)))</w:footnote>"
        )
        let body = docxParagraph(
            docxRun("Words") + commentReference(1) + "<w:r><w:footnoteReference w:id=\"1\"/></w:r>" + docxRun(" go on") + commentReference(2)
        )
        XCTAssertEqual(try heard(markdown(body, comments: comments, footnotes: footnotes, as: .comments)), [
            "Words go on", "A note", "Comment by Oda Brandt: Is this so?", "I doubt it.", "Comment: Unsigned", "Comment by A_B*: On the note",
        ])
    }

    /// A comment on words nobody reads, or on no words at all, is not read,
    /// and one that holds no words says nothing.
    func testACommentOnUnreadWordsIsNotRead() throws {
        let comments = (1...5).map { id in
            "<w:comment w:id=\"\(id)\" w:author=\"Oda\">\(docxParagraph(id == 5 ? "" : docxRun("Comment \(id)")))</w:comment>"
        }.joined()
        let body = docxParagraph(
            docxRun("Words") + commentReference(1, "<w:vanish/>") + "<w:del w:id=\"9\" w:author=\"Oda\">\(commentReference(2))</w:del>"
                + commentReference(3) + commentReference(5)
        )
        XCTAssertEqual(try heard(markdown(body, comments: comments, as: .comments)), ["Words", "Comment by Oda: Comment 3"])
    }

    /// A comment's words are no heading, whatever their style, and a damaged
    /// part loses the comments and not the book.
    func testDamagedComments() throws {
        let body = docxParagraph(docxRun("Words") + commentReference(1))
        var damage: [DOCXParserError] = []
        let read = try markdown(body, comments: "<w:comment w:id=\"1\"><w:p>", as: .comments) { damage.append($0) }
        XCTAssertEqual(compact(read), "Words")
        assertDamage(damage, in: DOCXParser.Part.comments)
    }
}

// MARK: - Which Headers Are Read Where

/// The rules every reader shares: what a header's line is, and when one is new.
final class MarginTrackerTests: XCTestCase {

    /// Each book records only the switches that can affect its own text.
    func testTheReadings() {
        for headers in [false, true] {
            for comments in [false, true] {
                let reading = MarginReading(headersAndFooters: headers, comments: comments)
                XCTAssertEqual(reading.readsHeadersAndFooters, headers)
                XCTAssertEqual(reading.readsComments, comments)
                XCTAssertEqual(MarginReading(rawValue: reading.rawValue), reading)
                XCTAssertEqual(reading.intersection(.headersAndFooters), headers ? .headersAndFooters : .neither)
                XCTAssertEqual(reading.intersection(.both), reading)
                let unnumbered = MarginReading(headersAndFooters: headers, comments: comments, skipSlideNumbers: true)
                XCTAssertEqual(MarginReading(rawValue: unnumbered.rawValue), unnumbered)
                XCTAssertEqual(unnumbered.intersection(.both), reading)
                XCTAssertEqual(unnumbered.intersection(.headersWithoutNumbers), headers ? .headersWithoutNumbers : .skipSlideNumbers)
                XCTAssertEqual(unnumbered.intersection(.skipSlideNumbers), .skipSlideNumbers)
            }
        }
        XCTAssertEqual(MarginReading.current, .neither)
    }

    /// What waited for a section that had no words is forgotten: the next
    /// section's own is read.
    func testASectionWithoutWordsReadsNothing() {
        var tracker = MarginTracker()
        tracker.begin([MarginText(.header, lines: ["Tides"])])
        tracker.begin([MarginText(.header, lines: ["Moorings"])])
        XCTAssertEqual(tracker.take(page: nil), ["Header: Moorings"])
        XCTAssertEqual(tracker.take(page: nil), [])
        // The first was never heard, so it is new.
        tracker.begin([MarginText(.header, lines: ["Tides"])])
        XCTAssertTrue(tracker.isWaiting)
    }

    /// The same words twice in one section, as on its odd and even pages, are
    /// read once; a header and a footer of the same words are two.
    func testTheSameWordsAreReadOnce() {
        var tracker = MarginTracker()
        let page = MarginText.pageNumber("3")
        tracker.begin([
            MarginText(.header, lines: ["Tides\t\(page)"]), MarginText(.header, lines: ["\(page)", "Tides"]), MarginText(.footer, lines: ["Tides"]),
        ])
        XCTAssertEqual(tracker.take(page: "5"), ["Header: Tides", "Footer: Tides", "Page 5"])
        XCTAssertEqual(tracker.take(page: "5"), [])
        tracker.begin([MarginText(.footer, lines: [page])])
        XCTAssertEqual(tracker.take(page: "5"), [], "another margin repeated the page")
        tracker.begin([MarginText(.footer, lines: [page])])
        XCTAssertEqual(tracker.take(page: "6"), ["Page 6"])
    }

    /// A file that holds the marks of the page's number itself can't pretend
    /// one.
    func testTheMarksOfAFileAreTakenOut() {
        let marks = MarginText.pageNumber("3")
        XCTAssertEqual(MarginText.cleaned("a\(marks)b"), "a3b")
        XCTAssertFalse(MarginText(.header, lines: [marks]).hasWords)
        XCTAssertTrue(MarginText(.header, lines: [MarginText.cleaned(marks)]).hasWords)
        XCTAssertEqual(MarginText(.footer, lines: ["Page \(marks) of 9"]).line(page: nil), "Footer: Page 3 of 9")
        XCTAssertEqual(MarginText(.footer, lines: ["Page \(marks) of 9"]).line(page: "iv"), "Footer: Page iv of 9")
    }
}
