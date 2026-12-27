import XCTest
@testable import TextMouthParsers

// MARK: - Text Boxes in Word Documents

/// The DOCX reader reads a text box once even though Word writes it twice,
/// in a `mc:Choice` and again in the `mc:Fallback` for older readers, and
/// loses no word of the paragraph that holds the box's anchor: the box's
/// paragraphs are paragraphs in the middle of another, whose words are set
/// aside while the box is read and are there when it goes on. A picture, chart,
/// or shape with no words of its own is read by its description (DR35).
final class DOCXTextBoxTests: XCTestCase {

    // MARK: - Picture descriptions

    /// A run holding a drawing: an inline picture (`wp:inline`) or a floating
    /// one (`wp:anchor`), described on the drawing (`wp:docPr`) and, when
    /// `pictureAttributes` are given, on the picture too (`pic:cNvPr`).
    private func drawing(
        _ attributes: String, floating: Bool = false, pictureAttributes: String? = nil, extensions: String = ""
    ) -> String {
        let element = floating ? "wp:anchor" : "wp:inline"
        let picture = pictureAttributes ?? attributes
        return "<w:r><w:drawing><\(element)><wp:docPr id=\"1\" name=\"Picture 1\" \(attributes)>\(extensions)</wp:docPr>"
            + "<a:graphic><a:graphicData><pic:pic><pic:nvPicPr><pic:cNvPr id=\"0\" name=\"image1.png\" \(picture)/>"
            + "</pic:nvPicPr></pic:pic></a:graphicData></a:graphic></\(element)></w:drawing></w:r>"
    }

    /// A picture in the line is read where it stands, once, though the file
    /// describes it twice, and the words around it stay apart from its own.
    func testAPictureInTheLineIsReadWhereItStands() throws {
        let body = docxParagraph(docxRun("See") + drawing("descr=\"A red boat.\"") + docxRun("below."))
        XCTAssertEqual(try docxReadingText(body: body), "See A red boat. below.")
        XCTAssertEqual(occurrences(of: "A red boat", in: try docxReadingText(body: body)), 1)
    }

    /// A picture's words are a picture's: the Pictures setting can leave them
    /// unspoken, as it does a web page's.
    func testAPicturesDescriptionIsMarkedAsOne() throws {
        let markdown = try docxMarkdown(body: docxParagraph(drawing("descr=\"A red boat\"")))
        let chapter = try MarkdownDocParser.parseChapter(markdown: markdown)
        XCTAssertEqual(chapter.text, "A red boat")
        XCTAssertEqual(chapter.pictures.map(\.source), [.author])
    }

    /// A decorative picture, a hidden one, a line across the page, and a shape
    /// that shows no picture and has no description: what is silent leaves the
    /// text as it is without it, letter for letter.
    func testWhatIsSilentLeavesTheTextAsItWas() throws {
        let plain = try docxMarkdown(body: docxParagraph(docxRun("One ") + docxRun("two.")))
        let decorative = "<a:extLst><a:ext><adec:decorative val=\"1\"/></a:ext></a:extLst>"
        let silent = [
            drawing("", extensions: decorative),
            "<w:r><w:drawing><wp:inline><wp:docPr id=\"1\" name=\"Arrow 1\"/></wp:inline></w:drawing></w:r>",
            "<w:r><w:pict><v:rect o:hr=\"t\"><v:imagedata r:id=\"rId5\"/></v:rect></w:pict></w:r>",
            drawing("descr=\"A line\"", pictureAttributes: "descr=\"A line\"", extensions: decorative),
            drawing("descr=\"A line\" hidden=\"1\""),
            "<w:r><w:rPr><w:vanish/></w:rPr><w:drawing><wp:inline><wp:docPr id=\"1\" descr=\"Unseen\"/></wp:inline></w:drawing></w:r>",
        ]
        for picture in silent {
            XCTAssertEqual(try docxMarkdown(body: docxParagraph(docxRun("One ") + picture + docxRun("two."))), plain, picture)
        }
    }

    /// A picture with no description, or with nothing but the note Office adds
    /// or its file's name, is a picture without one, known by its file where
    /// one is named: a photograph, a chart, and an older form's. A decoration's
    /// mark on the drawing silences the picture in it too.
    func testAPictureWithNoDescriptionIsOneStill() throws {
        let blip = "<w:r><w:drawing><wp:inline><wp:docPr id=\"1\" name=\"Picture 1\"/><a:graphic><a:graphicData><pic:pic>"
            + "<pic:nvPicPr><pic:cNvPr id=\"0\" name=\"a.png\"/></pic:nvPicPr><pic:blipFill><a:blip r:embed=\"rId7\"/></pic:blipFill>"
            + "</pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>"
        let chart = "<w:r><w:drawing><wp:inline><wp:docPr id=\"1\" name=\"Chart 1\"/><a:graphic><a:graphicData>"
            + "<c:chart r:id=\"rId8\"/></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>"
        let older = "<w:r><w:pict><v:shape id=\"s\"><v:imagedata r:id=\"rId9\" o:title=\"\"/></v:shape></w:pict></w:r>"
        for (picture, file) in [
            (drawing(""), ""), (drawing("descr=\"  \""), ""), (drawing("descr=\"Description automatically generated\""), ""),
            (drawing("descr=\"harbor.png\""), ""), (blip, "rId7"), (chart, ""), (older, "rId9"),
        ] {
            let markdown = try docxMarkdown(body: docxParagraph(docxRun("One ") + picture + docxRun("two.")))
            XCTAssertTrue(markdown.contains("One ![](<\(file)>)two\\."), markdown)
        }
    }

    /// A page that holds nothing but a picture without a description is a page
    /// with something to read, so it is counted (FU117).
    func testAPageOfOnePictureWithoutADescriptionIsCounted() throws {
        let markdown = try docxMarkdown(
            body: docxParagraph(docxRun("One.")) + docxParagraph("<w:r><w:br w:type=\"page\"/></w:r>" + drawing(""))
                + docxParagraph("<w:r><w:br w:type=\"page\"/></w:r>" + docxRun("Three.")),
            includesPages: true
        )
        let noted = PictureMarkdown.notingUndescribed(markdown) { _ in "Image, no description." }.markdown
        let chapter = try MarkdownDocParser.parseChapter(markdown: noted, title: "", includeNavigationHeadings: true)
        XCTAssertEqual(chapter.text, "One.\n\nImage, no description.\n\nThree.", noted)
        XCTAssertEqual(chapter.pages.map(\.label), ["1", "2", "3"], noted)
        XCTAssertEqual(chapter.pages.map(\.characterOffset), [0, 6, 30], noted)
    }

    /// A page that begins at a picture in the middle of a paragraph begins with
    /// its description, not with the words after it, and one space parts it from
    /// the words before: at a page break the author wrote, and at one that Word
    /// recorded, after a word or a space. So it is when the picture is a link.
    func testAPageBeginsAtThePictureThatStandsFirstOnIt() throws {
        let written = "<w:br w:type=\"page\"/>", recorded = "<w:lastRenderedPageBreak/>"
        let picture = drawing("descr=\"A red boat\"")
        for picture in [picture, linked(picture)] {
            for (words, pageBreak) in [("One", written), ("One ", written), ("One", recorded), ("One ", recorded)] {
                let markdown = try docxMarkdown(
                    body: docxParagraph(docxRun(words) + "<w:r>\(pageBreak)</w:r>" + picture + docxRun(" sails.")),
                    includesPages: true
                )
                let chapter = try MarkdownDocParser.parseChapter(markdown: markdown, title: "", includeNavigationHeadings: true)
                XCTAssertEqual(chapter.text, "One A red boat sails.", markdown)
                XCTAssertEqual(chapter.pages.map(\.label), ["1", "2"], markdown)
                XCTAssertEqual(chapter.pages.map(\.characterOffset), [0, 4], markdown)
            }
        }
    }

    /// `runs` as the words of a link to a place in the document.
    private func linked(_ runs: String) -> String {
        "<w:hyperlink w:anchor=\"harbor\">\(runs)</w:hyperlink>"
    }

    /// A picture that is a link is kept apart from the words that touch the
    /// link, as one in the line is; a link of words is not.
    func testALinkedPictureIsKeptApartFromTheWordsBesideIt() throws {
        for (link, text) in [
            (drawing("descr=\"A red boat\""), "See A red boat now."), (docxRun("saw"), "Seesawnow."),
        ] {
            let markdown = try docxMarkdown(body: docxParagraph(docxRun("See") + linked(link) + docxRun("now.")))
            XCTAssertEqual(try MarkdownDocParser.parseChapter(markdown: markdown).text, text, markdown)
        }
    }

    /// The title stands for a missing description, the picture's own for a
    /// drawing that has none, and Office's note is left out of one that holds more.
    func testTheTitleAndThePicturesOwnDescriptionAreRead() throws {
        XCTAssertEqual(try docxReadingText(body: docxParagraph(drawing("title=\"Harbor map\""))), "Harbor map")
        XCTAssertEqual(
            try docxReadingText(body: docxParagraph(drawing("", pictureAttributes: "descr=\"Inner words\""))), "Inner words"
        )
        XCTAssertEqual(
            try docxReadingText(body: docxParagraph(drawing("descr=\"A dog&#10;&#10;Description automatically generated\""))),
            "A dog"
        )
        XCTAssertEqual(
            try docxReadingText(body: docxParagraph(drawing("descr=\"Un chien&#10;&#10;Description générée automatiquement.\""))),
            "Un chien"
        )
        XCTAssertEqual(
            try docxReadingText(body: docxParagraph(drawing("descr=\"自动生成的说明\" title=\"路线图\""))),
            "路线图"
        )
    }

    /// What Office writes by itself says nothing and is left out: the name or
    /// path of the picture's file, and the labels of a description kept in the
    /// title's place. The title is read where the description is only a name.
    func testWhatOfficeWritesByItselfIsNotRead() {
        let read = { (description: String, title: String?) in PictureMarkdown.words(description: description, title: title) }
        for name in ["harbor.png", "Blue hills.jpg", "C:\\Users\\a\\Pictures\\IMG_0034.JPG", "file:///tmp/a%20b.jpeg", "Description: image001.gif"] {
            XCTAssertEqual(read(name, nil), "", name)
            XCTAssertEqual(read(name, "Harbor map"), "Harbor map", name)
        }
        for (written, words) in [
            ("Title: A ball - Description: A red ball - on a lawn", "A red ball - on a lawn"), ("Title: A ball", "A ball"),
            ("Title: A ball - Description: ball.png", "A ball"), ("Description: Description: A red ball", "A red ball"),
            ("Description:", ""), ("Title:", ""),
            // The author's own words that only look a little like those.
            ("Titles on a shelf", "Titles on a shelf"), ("The logo of example.com", "The logo of example.com"),
            ("The files a.png and b.png.", "The files a.png and b.png."), ("Description of a boat", "Description of a boat"),
        ] {
            XCTAssertEqual(read(written, nil), words, written)
        }
    }

    /// A floating picture is read right after the paragraph that holds its
    /// anchor, as a text box is, so the sentence stays whole.
    func testAFloatingPictureIsReadAfterItsParagraph() throws {
        let body = docxParagraph(docxRun("The crew ") + drawing("descr=\"A crew\"", floating: true) + docxRun("sailed."))
            + docxParagraph(docxRun("Next."))
        XCTAssertEqual(try docxReadingText(body: body), "The crew sailed.\n\nA crew\n\nNext.")
    }

    /// A group is read by its own description and then by each shape's, and a
    /// chart or diagram by the drawing's.
    func testAGroupAndAChartAreRead() throws {
        let shape = { (words: String) in
            "<pic:pic><pic:nvPicPr><pic:cNvPr id=\"2\" name=\"p\" descr=\"\(words)\"/></pic:nvPicPr></pic:pic>"
        }
        let group = "<w:r><w:drawing><wp:inline><wp:docPr id=\"1\" name=\"Group 1\" descr=\"Two signs\"/><a:graphic>"
            + "<a:graphicData><wpg:wgp>\(shape("Left sign"))\(shape("Right sign"))</wpg:wgp></a:graphicData></a:graphic>"
            + "</wp:inline></w:drawing></w:r>"
        XCTAssertEqual(try docxReadingText(body: docxParagraph(group)), "Two signs Left sign Right sign")
        let chart = "<w:r><w:drawing><wp:inline><wp:docPr id=\"1\" name=\"Chart 1\" descr=\"Sales by year\"/>"
            + "<a:graphic><a:graphicData/></a:graphic></wp:inline></w:drawing></w:r>"
        XCTAssertEqual(try docxReadingText(body: docxParagraph(chart)), "Sales by year")
    }

    /// A shape with words of its own is read by them, not by its description.
    func testAShapeWithWordsIsNotAlsoDescribed() throws {
        let box = "<w:r><w:drawing><wp:anchor><wp:docPr id=\"1\" name=\"Text Box 1\" descr=\"Repeats the box\"/>"
            + "<wps:wsp><wps:txbx><w:txbxContent>\(docxParagraph(docxRun("Box words")))</w:txbxContent></wps:txbx></wps:wsp>"
            + "</wp:anchor></w:drawing></w:r>"
        let text = try docxReadingText(body: docxParagraph(docxRun("Lead") + box))
        XCTAssertEqual(text, "Lead\n\nBox words")
    }

    /// The older form (VML) describes a picture in `alt`, and a picture written
    /// in both forms is read once.
    func testAnOlderPictureAndACopyInBothForms() throws {
        let older = "<w:r><w:pict><v:shape id=\"s\" alt=\"Old map\"><v:imagedata o:title=\"image1\"/></v:shape></w:pict></w:r>"
        XCTAssertEqual(try docxReadingText(body: docxParagraph(older)), "Old map")
        let both = "<w:r><mc:AlternateContent><mc:Choice Requires=\"wps\">"
            + "<w:drawing><wp:inline><wp:docPr id=\"1\" descr=\"Old map\"/></wp:inline></w:drawing></mc:Choice>"
            + "<mc:Fallback><w:pict><v:shape alt=\"Old map\"/></w:pict></mc:Fallback></mc:AlternateContent></w:r>"
        XCTAssertEqual(try docxReadingText(body: docxParagraph(both)), "Old map")
    }

    /// Pictures in a table's cell and in a footnote are read too.
    func testPicturesInACellAndAFootnoteAreRead() throws {
        let cell = { (runs: String) in "<w:tc>\(self.docxParagraph(runs))</w:tc>" }
        let table = "<w:tbl><w:tr>\(cell(docxRun("Port")))\(cell(drawing("descr=\"Anchor sign\"", floating: true)))</w:tr></w:tbl>"
        XCTAssertTrue(try docxReadingText(body: table).contains("Anchor sign"))
        let reference = "<w:r><w:footnoteReference w:id=\"1\"/></w:r>"
        let note = "<w:footnote w:id=\"1\">\(docxParagraph(drawing("descr=\"Note picture\"")))</w:footnote>"
        let text = try docxReadingText(
            body: docxParagraph(docxRun("Words") + reference), footnotes: docxNotesXML(root: "footnotes", note)
        )
        XCTAssertTrue(text.contains("Note picture"), text)
    }

    // MARK: - Text boxes

    /// A text box as Word writes it: in a `mc:Choice` for current Word and
    /// again in the `mc:Fallback` for older readers.
    private func textBoxAlternate(_ words: String) -> String {
        """
        <w:r><mc:AlternateContent>
        <mc:Choice Requires="wps"><w:drawing><wps:wsp><wps:txbx><w:txbxContent>\(docxParagraph(docxRun(words)))</w:txbxContent></wps:txbx></wps:wsp></w:drawing></mc:Choice>
        <mc:Fallback><w:pict><v:shape><v:textbox><w:txbxContent>\(docxParagraph(docxRun(words)))</w:txbxContent></v:textbox></v:shape></w:pict></mc:Fallback>
        </mc:AlternateContent></w:r>
        """
    }

    /// A text box written in both the choice and the fallback is read once,
    /// and the words of the paragraph around its anchor are all there.
    func testATextBoxInAlternateContentIsReadOnce() throws {
        let body = docxParagraph(docxRun("Before the box ") + textBoxAlternate("Box words") + docxRun("after the box"))
        let result = try docxMarkdown(body: body)
        XCTAssertEqual(occurrences(of: "Box words", in: result), 1, result)
        XCTAssertTrue(result.contains("Before the box after the box"), result)
    }

    /// Only the first choice is read when there are several, and a fallback
    /// is read when no choice came before it.
    func testOnlyTheFirstChoiceIsReadAndALoneFallbackIs() throws {
        let twoChoices = """
            <w:r><mc:AlternateContent>
            <mc:Choice Requires="wps"><w:txbxContent>\(docxParagraph(docxRun("First choice")))</w:txbxContent></mc:Choice>
            <mc:Choice Requires="wpg"><w:txbxContent>\(docxParagraph(docxRun("Second choice")))</w:txbxContent></mc:Choice>
            <mc:Fallback><w:txbxContent>\(docxParagraph(docxRun("Fallback")))</w:txbxContent></mc:Fallback>
            </mc:AlternateContent></w:r>
            """
        let result = try docxMarkdown(body: docxParagraph(docxRun("Anchor ") + twoChoices))
        XCTAssertTrue(result.contains("First choice"), result)
        XCTAssertFalse(result.contains("Second choice"), result)
        XCTAssertFalse(result.contains("Fallback"), result)

        let loneFallback = """
            <w:r><mc:AlternateContent>
            <mc:Fallback><w:txbxContent>\(docxParagraph(docxRun("Only fallback")))</w:txbxContent></mc:Fallback>
            </mc:AlternateContent></w:r>
            """
        XCTAssertTrue(try docxMarkdown(body: docxParagraph(docxRun("x") + loneFallback)).contains("Only fallback"))
    }

    /// A text box outside any alternate content (the VML Word 2007 writes)
    /// is read once too, and two boxes in a row are two.
    func testATextBoxWithNoAlternateIsReadOnce() throws {
        let box = { (words: String) in
            "<w:r><w:pict><v:shape><v:textbox><w:txbxContent>\(self.docxParagraph(self.docxRun(words)))</w:txbxContent></v:textbox></v:shape></w:pict></w:r>"
        }
        let body = docxParagraph(docxRun("Lead ") + box("Box one") + box("Box two") + docxRun("tail"))
        let result = try docxMarkdown(body: body)
        XCTAssertEqual(occurrences(of: "Box one", in: result), 1, result)
        XCTAssertEqual(occurrences(of: "Box two", in: result), 1, result)
        XCTAssertTrue(result.contains("Lead tail"), result)
    }

    /// A text box inside a heading paragraph does not take the heading's
    /// words away, nor turn its own into a heading.
    func testATextBoxInAHeadingKeepsTheHeading() throws {
        let styles = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
            <w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:pPr><w:outlineLvl w:val="0"/></w:pPr></w:style>
            </w:styles>
            """
        let body = docxParagraph(docxRun("Chapter ") + textBoxAlternate("Side words") + docxRun("Nine"), style: "Heading1")
        let result = compact(try docxMarkdown(body: body, styles: styles))
        XCTAssertEqual(occurrences(of: "Side words", in: result), 1, result)
        XCTAssertTrue(result.contains("# Chapter Nine"), result)
        XCTAssertFalse(result.contains("# Side words"), result)
    }

    /// An alternate content element that the damage cut off is closed with
    /// the rest: the text before the damage stands.
    func testDamageInsideAlternateContentKeepsTheTextBefore() throws {
        let intact = docxDocumentXML(docxParagraph(docxRun("Before ") + textBoxAlternate("Box words") + docxRun("after")))
        let cut = try XCTUnwrap(intact.range(of: "<mc:Fallback>"))
        let broken = String(intact[..<cut.lowerBound])
        let docx = try makeDOCXPackage(document: broken)
        var diagnostics: [DOCXParserError] = []
        let result = try DOCXParser.extractMarkdown(from: docx, includesPages: false) { diagnostics.append($0) }
        XCTAssertTrue(result.contains("Box words"), result)
        XCTAssertEqual(diagnostics.count, 1)
    }

    // MARK: - Which choice is read

    /// A typed emoji as Word writes it: a `w16se:symEx` choice the reader cannot
    /// read, and the character itself in the fallback. The fallback is read.
    func testATypedEmojiIsRead() throws {
        let emoji = """
            <w:r><mc:AlternateContent><mc:Choice Requires="w16se"><w16se:symEx w16se:font="Segoe UI Emoji" w16se:char="1F600"/></mc:Choice>\
            <mc:Fallback><w:t>\u{1F600}</w:t></mc:Fallback></mc:AlternateContent></w:r>
            """
        let body = docxParagraph(docxRun("Smile ") + emoji + docxRun(" now"))
        XCTAssertEqual(try docxReadingText(body: body), "Smile \u{1F600} now")
    }

    /// A choice that requires a prefix the reader does not know is passed over
    /// for the next one it does, and the fallback is read only when none
    /// is: here the later `wps` choice.
    func testAChoiceWithAnUnknownPrefixGivesWayToTheNextChoice() throws {
        let alternate = """
            <w:r><mc:AlternateContent>\
            <mc:Choice Requires="w99"><w:t>Future</w:t></mc:Choice>\
            <mc:Choice Requires="wps w99"><w:t>Half known</w:t></mc:Choice>\
            <mc:Choice Requires="wps"><w:t>Known</w:t></mc:Choice>\
            <mc:Fallback><w:t>Fallback</w:t></mc:Fallback></mc:AlternateContent></w:r>
            """
        XCTAssertEqual(try docxReadingText(body: docxParagraph(docxRun("A ") + alternate)), "A Known")
        let unknownOnly = """
            <w:r><mc:AlternateContent><mc:Choice Requires="w99"><w:t>Future</w:t></mc:Choice>\
            <mc:Fallback><w:t>Fallback</w:t></mc:Fallback></mc:AlternateContent></w:r>
            """
        XCTAssertEqual(try docxReadingText(body: docxParagraph(docxRun("A ") + unknownOnly)), "A Fallback")
    }

    // MARK: - Where the box is read

    /// A text box is read right after the paragraph that holds its anchor, so
    /// that the sentence is whole.
    func testATextBoxIsReadRightAfterItsAnchorParagraph() throws {
        let body = docxParagraph(docxRun("Before ") + textBoxAlternate("Boxed words") + docxRun("after."))
            + docxParagraph(docxRun("Next paragraph."))
        XCTAssertEqual(
            try docxReadingText(body: body),
            "Before after.\n\nBoxed words\n\nNext paragraph."
        )
    }

    /// A page break before the box keeps its page and the words after it: the
    /// box has no pages of its own and takes none of the document's.
    func testAPageBreakBeforeABoxKeepsItsPageAndItsWords() throws {
        let body = docxParagraph(
            docxRun("A") + "<w:r><w:br w:type=\"page\"/></w:r>" + textBoxAlternate("B") + docxRun("C")
        )
        let markdown = try docxMarkdown(body: body, includesPages: true)
        XCTAssertEqual(try pageLabels(of: markdown), ["1", "2"])
        let reading = try MarkdownDocParser.parseChapter(markdown: markdown).text
        XCTAssertEqual(reading, "A C\n\nB")
    }

    /// The numbering of a document whose list 1 is numbered.
    private let numbering = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
        <w:abstractNum w:abstractNumId="0"><w:lvl w:ilvl="0"><w:numFmt w:val="decimal"/></w:lvl></w:abstractNum>
        <w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num></w:numbering>
        """

    /// An item of list 1 that holds the runs `content`.
    private func item(_ content: String) -> String {
        "<w:p><w:pPr><w:numPr><w:ilvl w:val=\"0\"/><w:numId w:val=\"1\"/></w:numPr></w:pPr>\(content)</w:p>"
    }

    /// A paragraph of pictures alone, as a screenshot between the steps of a
    /// guide, doesn't start the numbers again, with a description or without,
    /// nor when a page begins at it. Words beside the picture did in the text
    /// of before pages; now nothing does (B345).
    func testAPictureBetweenItemsKeepsTheNumbers() throws {
        let page = "<w:r><w:lastRenderedPageBreak/></w:r>", described = drawing("descr=\"A window\""), words = docxRun(" It opens.")
        for (paragraph, includesPages, next) in [
            (drawing(""), true, "\n\n2. Press"), (described, true, "\n\n2. Press"), (page + drawing(""), true, "\n\n2. Press"),
            (drawing("") + words, true, "\n2. Press"), (described, false, "\n2. Press"), (described + words, false, "\n1. Press"),
        ] {
            let markdown = try docxMarkdown(
                body: item(docxRun("Open")) + docxParagraph(paragraph) + item(docxRun("Press")), numbering: numbering, includesPages: includesPages
            )
            XCTAssertTrue(markdown.contains("1. Open\n"), markdown)
            XCTAssertTrue(markdown.contains(next), markdown)
        }
    }

    /// A heading's label is its words, wherever in it a picture without a
    /// description stands: the note comes after the heading, and a heading of
    /// such a picture alone is none. A description is part of the label.
    func testAPictureInAHeadingIsNoWordOfItsLabel() throws {
        func heading(_ content: String) -> String { "<w:p><w:pPr><w:outlineLvl w:val=\"0\"/></w:pPr>\(content)</w:p>" }
        let note = "Image, no description."
        for (content, label, text) in [
            (drawing("") + docxRun(" Moorings"), "Moorings", "Moorings\n\n\(note)\n\nWords."),
            (docxRun("Moor") + drawing("") + docxRun("ings") + drawing(""), "Moorings", "Moorings\n\n2 images\n\nWords."),
            (drawing("") + "<w:r><w:br/></w:r>" + docxRun("Moorings"), "Moorings", "Moorings\n\n\(note)\n\nWords."),
            (drawing(""), "", "\(note)\n\nWords."),
            (drawing("descr=\"A pier\"") + docxRun(" Moorings"), "A pier Moorings", "A pier Moorings\n\nWords."),
        ] {
            let markdown = try docxMarkdown(body: heading(content) + docxParagraph(docxRun("Words.")), includesPages: true)
            let noted = PictureMarkdown.notingUndescribed(markdown) { $0 == 1 ? note : "\($0) images" }.markdown
            let chapter = try MarkdownDocParser.parseChapter(markdown: noted, title: "", includeNavigationHeadings: true)
            XCTAssertEqual(chapter.headings.map(\.text), label.isEmpty ? [] : [label], noted)
            XCTAssertEqual(chapter.text, text, noted)
        }
    }

    /// A box in a list item does not end the numbering of the list.
    func testABoxInAListItemKeepsTheListWhole() throws {
        let body = item(docxRun("One")) + item(docxRun("Two") + textBoxAlternate("Side")) + item(docxRun("Three"))
        let markdown = try docxMarkdown(body: body, numbering: numbering)
        XCTAssertEqual(compact(markdown), "1. One\n2. Two\n\nSide\n\n3. Three")
    }

    /// A box that begins with an item is a list of its own, whatever its first
    /// number: no number is read as a word of the paragraph before it.
    func testABoxThatBeginsWithAnItemIsAList() throws {
        let box = "<w:r><w:pict><w:txbxContent>\(item(docxRun("Two")))</w:txbxContent></w:pict></w:r>"
        for (body, expected) in [
            (item(docxRun("One")) + docxParagraph(docxRun("Words") + box), "One\n\nWords\n\nTwo"),
            (item(docxRun("One") + box) + docxParagraph(docxRun("Words")), "One\n\nTwo\n\nWords"),
        ] {
            let markdown = try docxMarkdown(body: body, numbering: numbering, includesPages: true)
            XCTAssertEqual(try MarkdownDocParser.parseChapter(markdown: markdown).text, expected, markdown)
        }
    }

    /// A box anchored in a table cell is read in the cell, after the words of
    /// the paragraph that holds it.
    func testABoxInACellStaysInTheCell() throws {
        let table = "<w:tbl><w:tr><w:tc>"
            + docxParagraph(docxRun("Left ") + textBoxAlternate("In box") + docxRun("right"))
            + "</w:tc><w:tc>" + docxParagraph(docxRun("Other")) + "</w:tc></w:tr></w:tbl>"
        let markdown = try docxMarkdown(body: table)
        XCTAssertTrue(markdown.contains("| Left right In box | Other |"), markdown)
    }

    /// A box inside a box is read after the paragraph of the box that holds it.
    func testNestedBoxesAreReadAfterTheirAnchors() throws {
        let inner = "<w:r><w:pict><w:txbxContent>"
            + docxParagraph(docxRun("Mid ") + textBoxAlternate("Inner") + docxRun("end"))
            + "</w:txbxContent></w:pict></w:r>"
        let body = docxParagraph(docxRun("Outer ") + inner + docxRun("tail"))
        XCTAssertEqual(try docxReadingText(body: body), "Outer tail\n\nMid end\n\nInner")
    }

    // MARK: - Boxes nobody sees

    /// A box anchored in hidden text, or in text a tracked change deleted or
    /// moved away, is not read; one in visible text is.
    func testABoxAnchoredInHiddenOrDeletedTextIsNotRead() throws {
        let box = "<w:pict><w:txbxContent>\(docxParagraph(docxRun("Boxed words")))</w:txbxContent></w:pict>"
        let hidden = "<w:r><w:rPr><w:vanish/></w:rPr>\(box)</w:r>"
        let deleted = "<w:del w:id=\"1\" w:author=\"A\"><w:r>\(box)</w:r></w:del>"
        let moved = "<w:moveFrom w:id=\"2\" w:author=\"A\"><w:r>\(box)</w:r></w:moveFrom>"
        let visible = "<w:r>\(box)</w:r>"
        for (name, anchor) in [("hidden", hidden), ("deleted", deleted), ("moved", moved)] {
            let result = try docxReadingText(body: docxParagraph(docxRun("A") + anchor + docxRun("B")))
            XCTAssertEqual(result, "AB", name)
        }
        XCTAssertEqual(
            try docxReadingText(body: docxParagraph(docxRun("A") + visible + docxRun("B"))), "AB\n\nBoxed words"
        )
    }

    /// The damage cut inside the box: the box's words and the anchor paragraph's
    /// words are both kept.
    func testDamageInsideABoxKeepsBothParagraphs() throws {
        let intact = docxDocumentXML(docxParagraph(docxRun("Before ") + textBoxAlternate("Box words here") + docxRun("after")))
        let cut = try XCTUnwrap(intact.range(of: "words here"))
        let docx = try makeDOCXPackage(document: String(intact[..<cut.lowerBound]) + "words")
        var diagnostics: [DOCXParserError] = []
        let result = try DOCXParser.extractMarkdown(from: docx, includesPages: false) { diagnostics.append($0) }
        XCTAssertTrue(result.contains("Before"), result)
        XCTAssertTrue(result.contains("Box words"), result)
        XCTAssertEqual(diagnostics.count, 1)
    }
}
