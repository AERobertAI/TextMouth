import XCTest
import ZIPFoundation
@testable import TextMouthParsers

/// TextMouth's own reader of PowerPoint presentations (FMT33): what it makes
/// of the samples (`pptx/harbour.pptx`, written by
/// `Scripts/make-slide-samples.py`, and `pptx/tides.pptx`, which pandoc
/// wrote), of small decks built here for one rule at a time, and of files
/// built to hurt it. A deck is untrusted input: every read here runs on a
/// thread of its own with a time limit, and must end with a deck or with an
/// error the reader names.
final class PPTXDeckReaderTests: XCTestCase {

    // MARK: - Helpers

    /// The deck of the package at `url`, or nil with the test failed.
    private func deck(at url: URL, file: StaticString = #filePath, line: UInt = #line) -> SlideDeck? {
        guard let outcome = readDeck(at: url, file: file, line: line) else { return nil }
        do {
            return try outcome.get()
        } catch {
            XCTFail("\(url.lastPathComponent) was refused: \(error)", file: file, line: line)
            return nil
        }
    }

    /// The deck of a package whose slides are `slides`.
    private func deck(
        slides: [String], notes: [Int: String] = [:], overrides: [String: String?] = [:],
        file: StaticString = #filePath, line: UInt = #line
    ) throws -> SlideDeck? {
        deck(at: try makePPTXPackage(slides: slides, notes: notes, overrides: overrides), file: file, line: line)
    }

    /// The blocks of the one slide whose shape tree holds `shapes`.
    private func blocks(ofSlideHolding shapes: String, file: StaticString = #filePath, line: UInt = #line) throws -> [SlideBlock]? {
        try deck(slides: [pptxSlideXML(shapes)], file: file, line: line)?.slides.first?.blocks
    }

    // MARK: - Timed Reads

    /// On both platforms `finishing(within:)` reads decks on a worker
    /// started by `startOnMainSizedStack`. It needs at least the priority
    /// of the main thread waiting for the read (B39).
    @MainActor
    func testTimedReaderRunsAtTheWaitingThreadsPriority() throws {
        let priority = qos_class_self().rawValue
        let result = try XCTUnwrap(finishing(within: 10, "the reader's priority") {
            (onMain: Thread.isMainThread, priority: qos_class_self().rawValue)
        })
        let reader = try result.get()
        XCTAssertFalse(reader.onMain)
        XCTAssertGreaterThanOrEqual(reader.priority, priority)
    }

    // MARK: - The Samples

    /// The whole of the sample deck, as its author ordered it: slides in the
    /// order presentation.xml lists them (not their files' names), the title
    /// wherever its placeholder stands, the rest in the shape tree's order.
    func testTheHarbourSampleReadsWhole() throws {
        let expected = SlideDeck(title: "Harbour Pilot Briefing", author: "A. Sample", slides: [
            // The date, footer, and slide number placeholders are not read.
            Slide(number: 1, title: "Harbour Pilot Briefing", blocks: [slideParagraph("Morning tide, berth nine")]),
            Slide(
                number: 2,
                title: "Tide Windows",
                blocks: [
                    slideParagraph("High water at 06:40", list: .bulleted),
                    slideParagraph("Slack lasts twenty minutes", level: 1, list: .bulleted),
                    slideParagraph("Low water at 12:55", list: .bulleted),
                    slideParagraph("Check the gauge before leaving the quay."),
                    // The decorative picture and the hidden text box are passed over.
                    .picture(description: "Chart of the channel with the dredged lane marked"),
                ],
                notes: [slideParagraph("Remind the crew that the gauge reads in metres.")]
            ),
            // A hidden slide keeps its number and title; its text is not read.
            Slide(number: 3, isHidden: true, title: "Old Schedule"),
            Slide(number: 4, title: "Berths", blocks: [
                .picture(description: "Berth table"),
                .table(rows: [
                    ["Berth", "Depth", "Crane"], ["Nine", "11 metres", "Yes"], ["Twelve", "8 metres", ""],
                    ["Closed for dredging"],
                ]),
                slideParagraph("North quay"),
                slideParagraph("South quay"),
                // The diagram's words, from its own data part; a transition's are not read.
                slideParagraph("Signal", list: .bulleted),
                slideParagraph("Approach", list: .bulleted),
                slideParagraph("Moor", list: .bulleted),
                // The choice of the alternate content, and not its fallback as well.
                slideParagraph("Wind limit: 25 knots"),
            ]),
            Slide(number: 5, blocks: [
                slideParagraph("Questions for the harbour master"),
                slideParagraph("Radio channel", list: .numbered, number: 1),
                slideParagraph("Pilot ladder side", list: .numbered, number: 2),
            ]),
        ])
        XCTAssertEqual(deck(at: try copyOfFormatSample("pptx/harbour.pptx")), expected)
    }

    /// A deck pandoc wrote, with its layouts, masters, and theme: the title
    /// slide, a bulleted list, a table in a placeholder frame, and notes.
    func testThePandocSampleReads() throws {
        let read = try XCTUnwrap(deck(at: try copyOfFormatSample("pptx/tides.pptx")))
        XCTAssertEqual(read.title, "Tide Tables for Beginners")
        XCTAssertEqual(read.author, "Odile Banerjee")
        XCTAssertEqual(read.slides.map(\.number), [1, 2, 3, 4])
        XCTAssertEqual(read.slides.map(\.isHidden), [false, false, false, false])
        XCTAssertEqual(
            read.slides.map(\.title), ["Tide Tables for Beginners", "Welcome to the tide tables", "Reading the chart", "Questions"]
        )
        XCTAssertEqual(read.slides[0].blocks, [slideParagraph("Odile Banerjee")])
        XCTAssertEqual(read.slides[1].blocks, [
            slideParagraph("Tides follow the moon", list: .bulleted),
            slideParagraph("Two highs and two lows a day", list: .bulleted),
            slideParagraph("Café opens at nine", list: .bulleted),
        ])
        XCTAssertEqual(read.slides[2].blocks, [
            slideParagraph("Heights are in metres above chart datum."),
            .table(rows: [["Port", "High", "Low"], ["Alder Quay", "4.2", "0.6"], ["Dunmere", "3.8", "0.4"]]),
        ])
        XCTAssertEqual(read.slides[2].notes, [
            slideParagraph("Say that chart datum is not sea level. Mention the Dunmere row has the smaller range."),
        ])
        XCTAssertEqual(read.slides[3].blocks, [slideParagraph("Ask now, or write to the harbour office.")])
        XCTAssertEqual(read.slides.map(\.notes.isEmpty), [true, true, false, true])
    }

    /// A show, a template, and their macro-enabled kinds are the same
    /// package under another name: the bytes are read, whatever the name.
    func testEveryPowerPointNameReadsTheSamePackage() throws {
        let expected = deck(at: try copyOfFormatSample("pptx/harbour.pptx"))
        XCTAssertNotNil(expected)
        for name in ["show.ppsx", "template.potx", "macros.pptm", "show.ppsm", "template.potm", "misnamed.odp"] {
            XCTAssertEqual(deck(at: try copyOfFormatSample("pptx/harbour.pptx", named: name)), expected, name)
        }
    }

    // MARK: - Slide Order and Numbers

    /// The order is the slide list's, through the relationships: slide
    /// parts named against it are read in the list's order.
    func testSlidesAreReadInTheOrderThePresentationListsThem() throws {
        let slides = [pptxSlideXML(pptxTitle("File One")), pptxSlideXML(pptxTitle("File Two")), pptxSlideXML(pptxTitle("File Three"))]
        let presentation = """
            <?xml version="1.0" encoding="UTF-8"?>
            <p:presentation \(Self.pptxNamespaces)><p:sldIdLst><p:sldId id="256" r:id="rId3"/>\
            <p:sldId id="257" r:id="rId1"/><p:sldId id="258" r:id="rId2"/></p:sldIdLst></p:presentation>
            """
        let read = try XCTUnwrap(deck(slides: slides, overrides: ["ppt/presentation.xml": presentation]))
        XCTAssertEqual(read.slides.map(\.title), ["File Three", "File One", "File Two"])
        XCTAssertEqual(read.slides.map(\.number), [1, 2, 3])
    }

    /// A deck that begins at another number (`firstSlideNum`) numbers its
    /// slides as PowerPoint shows them; a number PowerPoint would not write
    /// counts as none.
    func testADeckMayBeginAtAnotherNumber() throws {
        let slides = [pptxSlideXML(pptxTitle("One")), pptxSlideXML(pptxTitle("Two"))]
        for (stored, numbers) in [("5", [5, 6]), ("0", [0, 1]), ("-3", [1, 2]), ("99999999", [1, 2]), ("x", [1, 2])] {
            let presentation = """
                <?xml version="1.0" encoding="UTF-8"?>
                <p:presentation \(Self.pptxNamespaces) firstSlideNum="\(stored)"><p:sldIdLst><p:sldId id="256" r:id="rId1"/>\
                <p:sldId id="257" r:id="rId2"/></p:sldIdLst></p:presentation>
                """
            let read = try XCTUnwrap(deck(slides: slides, overrides: ["ppt/presentation.xml": presentation]))
            XCTAssertEqual(read.slides.map(\.number), numbers, stored)
        }
    }

    /// A slide the list names but the package does not hold is passed over,
    /// and the slides after it keep their numbers.
    func testAMissingSlideKeepsItsNumber() throws {
        let slides = [pptxSlideXML(pptxTitle("One")), pptxSlideXML(pptxTitle("Two")), pptxSlideXML(pptxTitle("Three"))]
        let read = try XCTUnwrap(deck(slides: slides, overrides: ["ppt/slides/slide2.xml": nil]))
        XCTAssertEqual(read.slides.map(\.number), [1, 3])
        XCTAssertEqual(read.slides.map(\.title), ["One", "Three"])
        XCTAssertFalse(read.report.isComplete)
        XCTAssertTrue(read.report.message.contains("ppt/slides/slide2.xml"), read.report.message)
    }

    /// Losing the relationship itself must not turn a missing slide into
    /// an intentional omission. A hidden slide, in contrast, was read.
    func testMissingTargetIsReportedButHiddenSlideIsComplete() throws {
        let slides = [pptxSlideXML(pptxTitle("One")), pptxSlideXML(pptxTitle("Two"), attributes: " show=\"0\"")]
        let full = try XCTUnwrap(deck(slides: slides))
        XCTAssertTrue(full.report.isComplete, full.report.message)
        let relationships = pptxRelationshipsXML([(id: "rId1", kind: "slide", target: "slides/slide1.xml")])
        let broken = try XCTUnwrap(deck(slides: slides, overrides: ["ppt/_rels/presentation.xml.rels": relationships]))
        XCTAssertEqual(broken.slides.map(\.number), [1])
        XCTAssertFalse(broken.report.isComplete)
        XCTAssertTrue(broken.report.message.contains("ppt/_rels/presentation.xml.rels"))
        let wrongPart = try XCTUnwrap(deck(slides: slides, overrides: ["ppt/slides/slide2.xml": "<other/>"]))
        XCTAssertFalse(wrongPart.report.isComplete)
        let blank = try XCTUnwrap(deck(slides: [pptxSlideXML("")]))
        XCTAssertTrue(blank.report.isComplete)
    }

    /// The presentation part is the one the root relationships name, even
    /// under another path; a package without root relationships is read at
    /// the usual path.
    func testThePresentationPartIsFoundThroughTheRootRelationships() throws {
        var parts = pptxParts(slides: [pptxSlideXML(pptxTitle("Moved"))])
        let presentation = parts.removeValue(forKey: "ppt/presentation.xml")
        parts["deck/main.xml"] = presentation
        parts["deck/_rels/main.xml.rels"] = Data(
            pptxRelationshipsXML([(id: "rId1", kind: "slide", target: "/ppt/slides/slide1.xml")]).utf8)
        parts["ppt/_rels/presentation.xml.rels"] = nil
        parts["_rels/.rels"] = Data(pptxRelationshipsXML([(id: "rId7", kind: "officeDocument", target: "deck/main.xml")]).utf8)
        XCTAssertEqual(deck(at: try makeSlidePackage(parts: parts, named: "Moved.pptx"))?.slides.map(\.title), ["Moved"])

        let usual = try deck(slides: [pptxSlideXML(pptxTitle("Usual"))], overrides: ["_rels/.rels": nil, "[Content_Types].xml": nil])
        XCTAssertEqual(usual?.slides.map(\.title), ["Usual"])
    }

    /// The strict form of the format binds other namespaces to the same
    /// names, and a producer may choose any prefixes: both read the same.
    func testStrictNamespacesAndOtherPrefixesReadTheSame() throws {
        let slide = """
            <?xml version="1.0" encoding="UTF-8"?>
            <pres:sld xmlns:d="http://purl.oclc.org/ooxml/drawingml/main" \
            xmlns:pres="http://purl.oclc.org/ooxml/presentationml/main"><pres:cSld><pres:spTree>\
            <pres:sp><pres:nvSpPr><pres:cNvPr id="2" name="T"/><pres:cNvSpPr/><pres:nvPr><pres:ph type="title"/></pres:nvPr>\
            </pres:nvSpPr><pres:txBody><d:bodyPr/><d:p><d:r><d:t>Strict title</d:t></d:r></d:p></pres:txBody></pres:sp>\
            <pres:sp><pres:nvSpPr><pres:cNvPr id="3" name="B"/><pres:cNvSpPr/><pres:nvPr/></pres:nvSpPr>\
            <pres:txBody><d:bodyPr/><d:p><d:r><d:t>Strict text</d:t></d:r></d:p></pres:txBody></pres:sp>\
            </pres:spTree></pres:cSld></pres:sld>
            """
        let read = try XCTUnwrap(deck(slides: [slide]))
        XCTAssertEqual(read.slides, [Slide(number: 1, title: "Strict title", blocks: [slideParagraph("Strict text")])])
    }

    // MARK: - Text

    /// A paragraph says itself whether it is a list item; with no layout or
    /// master, one that says nothing is no item, however many stand beside
    /// it (FU17: the file decides, not a guess).
    func testAParagraphsOwnBulletDecidesAndNothingIsGuessed() throws {
        let explicit = pptxShape(
            pptxParagraph("Plain") + pptxParagraph("Dot", properties: "<a:buChar char=\"•\"/>")
                + pptxParagraph("Step", level: 2, properties: "<a:buAutoNum type=\"arabicPeriod\"/>")
        )
        XCTAssertEqual(try blocks(ofSlideHolding: explicit), [
            slideParagraph("Plain"), slideParagraph("Dot", list: .bulleted),
            slideParagraph("Step", level: 2, list: .numbered, number: 1),
        ])
        let body = pptxShape(pptxParagraph("One") + pptxParagraph("Two", level: 1), placeholder: "idx=\"1\"")
        XCTAssertEqual(try blocks(ofSlideHolding: body), [slideParagraph("One"), slideParagraph("Two", level: 1)])
    }

    // MARK: - What a Paragraph Inherits

    /// The bullet elements the tests of inheritance write.
    private let dot = "<a:buChar char=\"•\"/>"
    private let noBullet = "<a:buNone/>"
    private let count = "<a:buAutoNum type=\"arabicPeriod\"/>"

    /// The blocks of slide 1, holding `shapes`, over the parts `overrides`.
    private func blocks(of shapes: String, over overrides: [String: String?]) throws -> [SlideBlock]? {
        try deck(slides: [pptxSlideXML(shapes)], overrides: overrides)?.slides.first?.blocks
    }

    /// A text box can have a list without any layout. An explicit choice
    /// on the paragraph or master still wins over the deck's default.
    func testATextBoxCanInheritThePresentationDefault() throws {
        let presentation = """
            <p:presentation \(Self.pptxNamespaces)>
            <p:sldIdLst><p:sldId id="256" r:id="rId1"/></p:sldIdLst>
            <p:defaultTextStyle>\(pptxListStyle([0: count, 1: dot]))</p:defaultTextStyle>
            </p:presentation>
            """
        let shapes = pptxShape(pptxParagraph("Top") + pptxParagraph("Under", level: 1)
            + pptxParagraph("Again") + pptxParagraph("Plain", properties: noBullet))
        let main = "ppt/presentation.xml"
        XCTAssertEqual(try blocks(of: shapes, over: [main: presentation]), [
            slideParagraph("Top", list: .numbered, number: 1), slideParagraph("Under", level: 1, list: .bulleted),
            slideParagraph("Again", list: .numbered, number: 2), slideParagraph("Plain"),
        ])
        var parts = pptxInheritance(textStyles: "<p:otherStyle>\(pptxListStyle([0: noBullet]))</p:otherStyle>")
        parts[main] = presentation
        XCTAssertEqual(try blocks(of: shapes, over: parts), [
            slideParagraph("Top"), slideParagraph("Under", level: 1, list: .bulleted),
            slideParagraph("Again"), slideParagraph("Plain"),
        ])
    }

    /// A body placeholder of one paragraph takes its master's body style, at
    /// the paragraph's level; a title style and another style are not its own.
    func testAPlaceholderTakesItsBulletFromTheMastersTextStyles() throws {
        let styles = "<p:titleStyle>\(pptxListStyle([0: noBullet]))</p:titleStyle>"
            + "<p:bodyStyle>\(pptxListStyle([0: dot, 1: count]))</p:bodyStyle>"
            + "<p:otherStyle>\(pptxListStyle([0: count]))</p:otherStyle>"
        let shapes = pptxShape(pptxParagraph("Sole"), placeholder: "idx=\"1\"")
            + pptxShape(pptxParagraph("Deeper", level: 1), placeholder: "type=\"body\" idx=\"2\"")
            + pptxShape(pptxParagraph("In a box"))
        XCTAssertEqual(try blocks(of: shapes, over: pptxInheritance(textStyles: styles)), [
            slideParagraph("Sole", list: .bulleted),
            slideParagraph("Deeper", level: 1, list: .numbered, number: 1),
            slideParagraph("In a box", list: .numbered, number: 1),
        ])
    }

    /// The order: the paragraph, the shape's own list style, the layout's
    /// placeholder, the master's placeholder, the master's text style. "No
    /// bullet" at any of them ends the search.
    func testEachStepOverridesTheOnesAfterIt() throws {
        let textStyles = "<p:bodyStyle>\(pptxListStyle([0: dot, 1: dot, 2: dot, 3: dot, 4: dot]))</p:bodyStyle>"
        // Each level is decided one step earlier than the level before.
        let master = pptxShape("", placeholder: "type=\"body\" idx=\"1\"", listStyle: pptxListStyle(
            [1: noBullet, 2: count, 3: count]
        ))
        let layout = pptxShape("", placeholder: "idx=\"1\"", listStyle: pptxListStyle([2: noBullet, 3: noBullet]))
        let slide = pptxShape(
            pptxParagraph("Style") + pptxParagraph("Master", level: 1) + pptxParagraph("Layout", level: 2)
                + pptxParagraph("Shape", level: 3) + pptxParagraph("Own", level: 4, properties: noBullet),
            placeholder: "idx=\"1\"", listStyle: pptxListStyle([3: dot, 4: dot])
        )
        XCTAssertEqual(try blocks(of: slide, over: pptxInheritance(layout: layout, master: master, textStyles: textStyles)), [
            slideParagraph("Style", list: .bulleted),
            slideParagraph("Master", level: 1),
            slideParagraph("Layout", level: 2),
            slideParagraph("Shape", level: 3, list: .bulleted),
            slideParagraph("Own", level: 4),
        ])
    }

    /// A slide's placeholder takes after the layout's of its index, not the
    /// first of its type; `a:defPPr` speaks for every level.
    func testALayoutsPlaceholderIsFoundByItsIndex() throws {
        let layout = pptxShape("", placeholder: "idx=\"1\"", listStyle: "<a:defPPr>\(noBullet)</a:defPPr>")
            + pptxShape("", placeholder: "idx=\"2\"", listStyle: "<a:defPPr>\(count)</a:defPPr>")
        let shapes = pptxShape(pptxParagraph("Right", level: 3), placeholder: "idx=\"2\"")
        XCTAssertEqual(try blocks(of: shapes, over: pptxInheritance(layout: layout)), [
            slideParagraph("Right", level: 3, list: .numbered, number: 1),
        ])
    }

    /// Changing schemes starts a new list, even if the number follows.
    func testListSchemesReachTheSlidesBook() throws {
        let body = pptxParagraph("First", properties: #"<a:buAutoNum type="alphaLcParenR"/>"#)
            + pptxParagraph("Second", properties: #"<a:buAutoNum type="romanUcPeriod" startAt="2"/>"#)
        let read = try XCTUnwrap(deck(slides: [pptxSlideXML(pptxShape(body))]))
        let html = SlideBookWriter.html(of: read, includesPages: true)
        XCTAssertTrue(html.contains(#"<ol type="a">"#), html)
        XCTAssertTrue(html.contains(#"<ol type="I" start="2">"#), html)
    }

    /// Numbers count as PowerPoint counts them: from `startAt`, on past a
    /// deeper level, anew under each item, after a paragraph of the same
    /// level that has none, at another `startAt`, and in another shape.
    func testNumbersCountAsPowerPointCounts() throws {
        /// A paragraph numbered from `start`.
        func item(_ text: String, level: Int? = nil, start: Int? = nil) -> String {
            let startAt = start.map { " startAt=\"\($0)\"" } ?? ""
            return pptxParagraph(text, level: level, properties: "<a:buAutoNum type=\"arabicPeriod\"\(startAt)/>")
        }
        let first = pptxShape(
            item("Five", start: 5) + item("Deep", level: 1) + item("Deeper still", level: 1) + item("Six", start: 5)
                + item("Again", level: 1) + pptxParagraph("A plain line", properties: noBullet) + item("Anew", start: 5)
                + item("Restart", start: 9)
        )
        let second = pptxShape(item("One"))
        let numbers = try XCTUnwrap(blocks(of: first + second, over: [:])).map { block -> Int? in
            guard case .paragraph(let paragraph) = block else { return -1 }
            return paragraph.number
        }
        XCTAssertEqual(numbers, [5, 1, 2, 6, 1, nil, 5, 9, 1])
    }

    /// PowerPoint shows no number for a paragraph without words. One that
    /// would have one is passed over by the count, and one that would not ends
    /// the list, as a plain line with words does; neither is read.
    func testAnEmptyParagraphIsNotReadAndOnlyAPlainOneEndsTheList() throws {
        let shape = pptxShape(
            pptxParagraph("One", properties: count) + "<a:p><a:pPr>\(count)</a:pPr></a:p>" + pptxParagraph("Two", properties: count)
                + "<a:p/>" + pptxParagraph("Anew", properties: count)
        )
        XCTAssertEqual(try blocks(of: shape, over: [:]), [
            slideParagraph("One", list: .numbered, number: 1), slideParagraph("Two", list: .numbered, number: 2),
            slideParagraph("Anew", list: .numbered, number: 1),
        ])
        // A shape of empty paragraphs has no words, so it is read by its description.
        let wordless = pptxShape("<a:p/><a:p/>", attributes: " descr=\"An arrow to the quay\"")
        XCTAssertEqual(try blocks(of: wordless, over: [:]), [.picture(description: "An arrow to the quay")])
    }

    /// A field, such as a date, may repeat a paragraph's properties
    /// (ECMA-376 part 1, 21.1.2.2.4): the paragraph keeps its own level and bullet.
    func testAFieldsPropertiesAreNotItsParagraphs() throws {
        let field = "<a:fld id=\"{1}\" type=\"datetime1\"><a:rPr/><a:pPr>\(noBullet)</a:pPr><a:t>5 March</a:t></a:fld>"
        let shape = pptxShape("<a:p><a:pPr lvl=\"2\">\(count)</a:pPr><a:r><a:t>Sails </a:t></a:r>\(field)</a:p>")
        XCTAssertEqual(try blocks(of: shape, over: [:]), [slideParagraph("Sails 5 March", level: 2, list: .numbered, number: 1)])
    }

    /// A layout that names itself or its slide as its master ends the search
    /// there: a slide has one layout, and a layout one master.
    func testLayoutsThatNameOneAnotherAreReadOnce() throws {
        let shapes = pptxShape(pptxParagraph("Dotted"), placeholder: "idx=\"1\"")
        for master in ["../slideLayouts/slideLayout1.xml", "../slides/slide1.xml", "../slideLayouts/nowhere.xml"] {
            var overrides = pptxInheritance(layout: pptxShape("", placeholder: "idx=\"1\"", listStyle: pptxListStyle([0: dot])))
            overrides["ppt/slideLayouts/_rels/slideLayout1.xml.rels"] = pptxRelationshipsXML([(id: "rId1", kind: "slideMaster", target: master)])
            XCTAssertEqual(try blocks(of: shapes, over: overrides), [slideParagraph("Dotted", list: .bulleted)], master)
        }
    }

    /// A deck whose every slide has a layout and a master of its own, each of
    /// many placeholders, is read in good time, and its layouts count against
    /// the deck's budget as its slides do: the bytes they unpack to, and, of
    /// one with little in each, the placeholders kept.
    func testThousandsOfLayoutsAreReadInGoodTime() throws {
        let placeholders = (1...40).map { pptxShape("", placeholder: "idx=\"\($0)\"", listStyle: pptxListStyle([0: count, 1: dot])) }.joined()
        let one = pptxInheritance(layout: placeholders, master: placeholders)
        var overrides: [String: String?] = [:]
        let slides = (1...1_000).map { number in
            // Slide 1's parts, under this slide's number.
            for (path, part) in one {
                overrides[path.replacingOccurrences(of: "1.xml", with: "\(number).xml")] = part?.replacingOccurrences(of: "1.xml", with: "\(number).xml")
            }
            return pptxSlideXML(pptxShape(pptxParagraph("Berth \(number)"), placeholder: "idx=\"40\""))
        }
        let many = try makePPTXPackage(slides: slides, overrides: overrides)
        let bare = (41...20_000).map { "<p:sp><p:ph idx=\"\($0)\"/></p:sp>" }.joined()
        let wide = try makePPTXPackage(slides: [slides[0]], overrides: pptxInheritance(layout: placeholders + bare))
        let budgets: [(package: URL, limit: Int64, fits: Bool)] = [
            (many, 100_000_000, true), (many, 1_000_000, false), (wide, 2_000_000, true), (wide, 1_000_000, false),
        ]
        for (package, limit, fits) in budgets {
            let outcome = finishing(within: 60, "\(package.lastPathComponent) in a budget of \(limit)") {
                try DocumentByteLimit.$current.withValue(limit) { try SlideDeckReader.deck(at: package) }
            }
            switch try XCTUnwrap(outcome) {
            case .success(let deck):
                XCTAssertTrue(fits, "read within \(limit) bytes")
                let last = deck.slides.count
                XCTAssertEqual(deck.slides.last?.blocks, [slideParagraph("Berth \(last)", list: .numbered, number: 1)])
            case .failure(let error):
                XCTAssertFalse(fits, "refused within \(limit) bytes: \(error)")
                XCTAssertEqual(error as? DocumentTooLargeError, DocumentTooLargeError(limit: limit))
            }
        }
    }

    /// Notes take their bullets from the notes master.
    func testNotesTakeTheirBulletsFromTheNotesMaster() throws {
        let overrides = pptxInheritance(notesMaster: "", notesStyle: pptxListStyle([0: dot]))
        let slide = try deck(
            slides: [pptxSlideXML(pptxTitle("Tides"))], notes: [1: pptxNotesXML(pptxParagraph("Say this"))],
            overrides: overrides
        )?.slides.first
        XCTAssertEqual(slide?.notes, [slideParagraph("Say this", list: .bulleted)])
    }

    /// A damaged or missing layout or master costs the paragraphs what it
    /// gave them, and nothing else: the other's bullets stay.
    func testADamagedLayoutLosesOnlyWhatItGave() throws {
        let sound = pptxInheritance(
            layout: pptxShape("", placeholder: "idx=\"1\"", listStyle: pptxListStyle([0: count])),
            textStyles: "<p:bodyStyle>\(pptxListStyle([0: dot, 1: dot]))</p:bodyStyle>"
        )
        let shapes = pptxShape(pptxParagraph("First") + pptxParagraph("Under", level: 1), placeholder: "idx=\"1\"")
        let first = slideParagraph("First", list: .numbered, number: 1), under = slideParagraph("Under", level: 1, list: .bulleted)
        XCTAssertEqual(try blocks(of: shapes, over: sound), [first, under])
        for damaged in ["<p:sldLayout", nil] {
            var overrides = sound
            overrides["ppt/slideLayouts/slideLayout1.xml"] = .some(damaged)
            XCTAssertEqual(try blocks(of: shapes, over: overrides), [slideParagraph("First", list: .bulleted), under], "layout")
            overrides = sound
            overrides["ppt/slideMasters/slideMaster1.xml"] = .some(damaged)
            XCTAssertEqual(try blocks(of: shapes, over: overrides), [first, slideParagraph("Under", level: 1)], "master")
        }
    }

    /// MS-ODRAWXML §3.5 puts an a14:m in an ordinary paragraph in a
    /// choice. The picture in its fallback is another copy of the power.
    func testOfficeMathKeepsItsPositionAndSkipsItsPreview() throws {
        let power = """
            <a14:m xmlns:a14="http://schemas.microsoft.com/office/drawing/2010/main"
                xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math">
            <m:oMathPara><m:oMath><m:sSup>
            <m:e><m:r><m:t>y</m:t></m:r></m:e><m:sup><m:r><m:t>2</m:t></m:r></m:sup>
            </m:sSup></m:oMath></m:oMathPara></a14:m>
            """
        let para = "<a:p><a:r><a:t>Here </a:t></a:r>\(power)<a:r><a:t> (3)</a:t></a:r></a:p>"
        let shapes = """
            <mc:AlternateContent xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006"
                xmlns:a14="http://schemas.microsoft.com/office/drawing/2010/main">
            <mc:Choice Requires="a14">\(pptxShape(para + "<a:p>\(power)</a:p>"))</mc:Choice>
            <mc:Fallback><p:pic><p:nvPicPr><p:cNvPr id="8" name="copy" descr="Preview"/></p:nvPicPr></p:pic></mc:Fallback>
            </mc:AlternateContent>
            """
        let deck = try XCTUnwrap(deck(slides: [pptxSlideXML(shapes)]))
        let html = SlideBookWriter.html(of: deck, includesPages: true)
        XCTAssertTrue(html.contains("<msup>"), html)
        let markdown = try HTMLToMarkdownConverter.convert(html)
        let text = try MarkdownDocParser.parseChapter(markdown: markdown).text
        XCTAssertTrue(text.hasSuffix("Here y² (3)\n\ny²"), text)
        XCTAssertFalse(text.contains("Preview"))
        XCTAssertEqual(markdown.components(separatedBy: Equation.markerPrefix).count, 3)
    }

    /// The Andrews University Algebra 2 slides also use a14:m directly
    /// around oMath, with DrawingML run properties and a combining bar.
    func testInlineMathWithoutAnOfficeParagraph() throws {
        let run = """
            <a14:m xmlns:a14="http://schemas.microsoft.com/office/drawing/2010/main">
            <m:oMath xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math">
            <m:acc><m:accPr><m:chr m:val="&#x305;"/><m:ctrlPr><a:rPr><a:latin typeface="Cambria Math"/></a:rPr></m:ctrlPr></m:accPr>
            <m:e><m:r><a:rPr><a:latin typeface="Cambria Math"/></a:rPr><m:t>x</m:t></m:r></m:e></m:acc>
            </m:oMath></a14:m>
            """
        let paragraph = "<a:p><a:r><a:t>Mean </a:t></a:r>\(run)<a:r><a:t>.</a:t></a:r></a:p>"
        let file = try XCTUnwrap(deck(slides: [pptxSlideXML(pptxShape(paragraph))]))
        let html = SlideBookWriter.html(of: file, includesPages: true)
        XCTAssertTrue(html.contains("<mover accent=\"true\">"), html)
        let stored = try HTMLToMarkdownConverter.convert(html)
        let text = try MarkdownDocParser.parseChapter(markdown: stored).text
        XCTAssertTrue(text.hasSuffix("Mean x\u{305}."), text)
    }

    /// Runs join without a space of their own, a line break is a space, a
    /// date field reads the text it last showed, a slide-number field is
    /// not read, and a level past the format's deepest is held to it.
    func testRunsBreaksAndFields() throws {
        let paragraph = "<a:p><a:pPr lvl=\"99\"><a:buChar char=\"-\"/></a:pPr><a:r><a:t>Low wa</a:t></a:r><a:r><a:t>ter</a:t></a:r><a:br/>"
            + "<a:fld id=\"{1}\" type=\"datetime1\"><a:t>1 March</a:t></a:fld>"
            + "<a:fld id=\"{2}\" type=\"slidenum\"><a:t>12</a:t></a:fld><a:endParaRPr/></a:p>"
        XCTAssertEqual(try blocks(ofSlideHolding: pptxShape(paragraph)), [
            slideParagraph("Low water 1 March", level: 8, list: .bulleted),
        ])
    }

    /// Only the first title placeholder is the slide's title; a second is
    /// read as text, and a title with no words leaves the slide untitled.
    func testOnlyTheFirstTitleIsTheTitle() throws {
        let two = try XCTUnwrap(deck(slides: [pptxSlideXML(
            pptxShape(pptxParagraph("Body first")) + pptxTitle("The Title")
                + pptxShape(pptxParagraph("Second title"), placeholder: "type=\"ctrTitle\"")
        )]))
        XCTAssertEqual(two.slides, [
            Slide(number: 1, title: "The Title", blocks: [slideParagraph("Body first"), slideParagraph("Second title")]),
        ])
        let empty = try XCTUnwrap(deck(slides: [pptxSlideXML(pptxShape("<a:p><a:endParaRPr/></a:p>", placeholder: "type=\"title\""))]))
        XCTAssertEqual(empty.slides, [Slide(number: 1)])
    }

    // MARK: - Shapes

    /// A picture is read by its alternative text; a decorative one and a
    /// hidden one say nothing. A shape with words is read by them and not by
    /// its alternative text; one without, by it. A picture with a title only is
    /// read by the title. One without any, or whose description Office wrote
    /// from its file's name, is there without a description (FR62), whatever
    /// automatic name it has.
    func testAlternativeTextIsReadForWordlessShapes() throws {
        let decorative = "<p:pic><p:nvPicPr><p:cNvPr id=\"4\" name=\"P\" descr=\"Swirl\"><a:extLst><a:ext uri=\"{X}\">"
            + "<adec:decorative xmlns:adec=\"http://schemas.microsoft.com/office/drawing/2017/decorative\" val=\"1\"/>"
            + "</a:ext></a:extLst></p:cNvPr><p:cNvPicPr/><p:nvPr/></p:nvPicPr><p:blipFill/><p:spPr/></p:pic>"
        let hidden = "<p:pic><p:nvPicPr><p:cNvPr id=\"5\" name=\"P\" descr=\"Hidden chart\" hidden=\"1\"/><p:cNvPicPr/><p:nvPr/>"
            + "</p:nvPicPr><p:blipFill/><p:spPr/></p:pic>"
        let titled = pptxPicture(description: "").replacingOccurrences(of: " descr=\"\"", with: " title=\"The north mole\"")
        XCTAssertTrue(titled.contains("title="), "the picture has no title")
        let shapes = pptxPicture(description: "A tug beside the quay") + pptxPicture(description: "") + decorative + hidden
            + titled + pptxPicture(description: "IMG_0034.JPG")
            + pptxShape(pptxParagraph("Words win"), attributes: " descr=\"Not read\"")
            + pptxShape("<a:p><a:endParaRPr/></a:p>", attributes: " descr=\"An arrow to berth nine\"")
        XCTAssertEqual(try blocks(ofSlideHolding: shapes), [
            .picture(description: "A tug beside the quay"), .undescribedPicture(in: ""), .picture(description: "The north mole"),
            .undescribedPicture(in: ""), slideParagraph("Words win"), .picture(description: "An arrow to berth nine"),
        ])
    }

    /// A picture without a description is known by the part that holds its
    /// file, which two slides name by relationships of their own; one linked
    /// from outside has no part. What is said of a group holds for the pictures
    /// in it, the still picture of a film is no picture of its own, and an empty
    /// shape is none.
    func testAPictureWithoutADescriptionIsKnownByItsFile() throws {
        /// A picture of relationship `id`, with `recording` among its properties.
        func picture(_ id: String, attribute: String = "embed", recording: String = "") -> String {
            "<p:pic><p:nvPicPr><p:cNvPr id=\"3\" name=\"Picture 3\"/><p:cNvPicPr/><p:nvPr>\(recording)</p:nvPr></p:nvPicPr>"
                + "<p:blipFill><a:blip r:\(attribute)=\"\(id)\"/></p:blipFill>"
                + "<p:spPr><a:blipFill><a:blip r:embed=\"rId8\"/></a:blipFill></p:spPr></p:pic>"
        }
        /// A group of `shapes`, with `properties` in its `p:cNvPr`.
        func group(_ shapes: String, attributes: String = "", properties: String = "") -> String {
            "<p:grpSp><p:nvGrpSpPr><p:cNvPr id=\"9\" name=\"G\"\(attributes)>\(properties)</p:cNvPr><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>"
                + "<p:grpSpPr/>\(shapes)</p:grpSp>"
        }
        let decorative = "<a:extLst><a:ext uri=\"{X}\"><adec:decorative "
            + "xmlns:adec=\"http://schemas.microsoft.com/office/drawing/2017/decorative\" val=\"1\"/></a:ext></a:extLst>"
        let first = pptxTitle("One") + picture("rId2") + picture("rId5", attribute: "link") + group(picture("rId2"))
            + group(picture("rId2"), attributes: " descr=\"Two quays\"") + group(picture("rId2"), properties: decorative)
            + picture("rId2", recording: "<a:videoFile r:link=\"rId6\"/>") + pptxShape("<a:p><a:endParaRPr/></a:p>")
        let relationships = [
            (id: "rId2", kind: "image", target: "../media/image1.png"), (id: "rId7", kind: "image", target: "../media/image1.png"),
            (id: "rId8", kind: "image", target: "../media/frame.png"),
        ]
        let read = try XCTUnwrap(deck(
            slides: [pptxSlideXML(first), pptxSlideXML(pptxTitle("Two") + picture("rId7"))],
            overrides: [
                "ppt/slides/_rels/slide1.xml.rels": pptxRelationshipsXML(relationships),
                "ppt/slides/_rels/slide2.xml.rels": pptxRelationshipsXML(relationships),
            ]
        ))
        let mole = SlideBlock.undescribedPicture(in: "ppt/media/image1.png")
        XCTAssertEqual(read.slides.map(\.blocks), [[mole, .undescribedPicture(in: ""), mole, .picture(description: "Two quays")], [mole]])
    }

    /// A group's shapes are read in the group's place, after its own
    /// alternative text, and a hidden group hides everything in it.
    func testGroupsAreReadInPlace() throws {
        /// A group of `shapes` with `attributes` on its `p:cNvPr`.
        func group(_ shapes: String, attributes: String = "") -> String {
            "<p:grpSp><p:nvGrpSpPr><p:cNvPr id=\"9\" name=\"G\"\(attributes)/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>"
                + shapes + "</p:grpSp>"
        }
        let shapes = pptxShape(pptxParagraph("Before"))
            + group(
                pptxShape(pptxParagraph("Inner one")) + group(pptxShape(pptxParagraph("Nested"))),
                attributes: " descr=\"Two quays\""
            )
            + group(pptxShape(pptxParagraph("Unseen")), attributes: " hidden=\"1\"")
            + pptxShape(pptxParagraph("After"))
        XCTAssertEqual(try blocks(ofSlideHolding: shapes), [
            slideParagraph("Before"), .picture(description: "Two quays"), slideParagraph("Inner one"), slideParagraph("Nested"),
            slideParagraph("After"),
        ])
    }

    /// A table's cell holds its paragraphs' words as one run, and a cell
    /// merged into the one before or above it is left out.
    func testATablesCellsAndMergedCells() throws {
        /// A cell of `paragraphs` with `attributes`.
        func cell(_ paragraphs: String, _ attributes: String = "") -> String {
            "<a:tc\(attributes)><a:txBody><a:bodyPr/>\(paragraphs)</a:txBody><a:tcPr/></a:tc>"
        }
        let table = ["<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id=\"4\" name=\"T\"/><p:cNvGraphicFramePr/><p:nvPr/>",
            "</p:nvGraphicFramePr><a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/table\">",
            "<a:tbl><a:tr>" + cell(pptxParagraph("Two") + pptxParagraph("lines")),
            cell(pptxParagraph("Wide"), " gridSpan=\"2\"") + cell("<a:p/>", " hMerge=\"true\"") + "</a:tr>",
            "<a:tr>" + cell("<a:p/>", " vMerge=\"1\"") + cell("<a:p/>") + cell(pptxParagraph("Last")) + "</a:tr>",
            "</a:tbl></a:graphicData></a:graphic></p:graphicFrame>",
        ].joined()
        XCTAssertEqual(try blocks(ofSlideHolding: table), [.table(rows: [["Two lines", "Wide"], ["", "Last"]])])
    }

    /// A chart is read by its own title, from its own part, unless its
    /// author gave it alternative text; the titles of its axes are not read.
    /// The title is words the slide shows, so the Pictures setting can't silence
    /// it (B257), and a description that only names a file doesn't replace it.
    /// One without a title, or whose part is missing, is a picture without a
    /// description (FR62), unless it is decoration.
    func testAChartIsReadByItsTitle() throws {
        /// A frame holding the chart of relationship `id`, with `attributes` on its `p:cNvPr`.
        func chartFrame(_ id: String, attributes: String = "") -> String {
            ["<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id=\"4\" name=\"Chart\"\(attributes)/><p:cNvGraphicFramePr/><p:nvPr/>",
                "</p:nvGraphicFramePr><a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/chart\">",
                "<c:chart xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" r:id=\"\(id)\"/>",
                "</a:graphicData></a:graphic></p:graphicFrame>",
            ].joined()
        }
        /// A title element holding `text` in two runs of one paragraph.
        func title(_ text: String) -> String {
            "<c:title><c:tx><c:rich><a:bodyPr/><a:p><a:r><a:t>\(text)</a:t></a:r><a:r><a:t> by quay</a:t></a:r></a:p></c:rich></c:tx></c:title>"
        }
        let chart = """
            <?xml version="1.0" encoding="UTF-8"?>
            <c:chartSpace xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" \
            xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><c:chart>\(title("Berth depths"))\
            <c:plotArea><c:valAx>\(title("Metres"))</c:valAx><c:barChart><c:ser><c:tx><c:strRef><c:strCache>\
            <c:pt idx="0"><c:v>Depth</c:v></c:pt></c:strCache></c:strRef></c:tx></c:ser></c:barChart></c:plotArea>\
            </c:chart></c:chartSpace>
            """
        let relationships = pptxRelationshipsXML([
            (id: "rId1", kind: "chart", target: "../charts/chart1.xml"), (id: "rId2", kind: "chart", target: "../charts/missing.xml"),
        ])
        let shapes = pptxTitle("Depths") + chartFrame("rId1") + chartFrame("rId1", attributes: " descr=\"The author's own words\"")
            + chartFrame("rId1", attributes: " descr=\"C:\\Charts\\berths.png\"") + chartFrame("rId2") + chartFrame("rId9")
        let read = try XCTUnwrap(deck(
            slides: [pptxSlideXML(shapes)],
            overrides: ["ppt/charts/chart1.xml": chart, "ppt/slides/_rels/slide1.xml.rels": relationships]
        ))
        XCTAssertEqual(read.slides, [
            Slide(number: 1, title: "Depths", blocks: [
                slideParagraph("Berth depths by quay"), .picture(description: "The author's own words"),
                slideParagraph("Berth depths by quay"), .undescribedPicture(in: "ppt/charts/missing.xml"),
            ]),
        ])
    }

    // MARK: - Notes

    /// The notes are the notes slide's body placeholder alone, and a slide
    /// whose notes slide is missing or damaged is read without them.
    func testNotesAreTheBodyPlaceholderOfTheNotesSlide() throws {
        let slides = [pptxSlideXML(pptxTitle("One")), pptxSlideXML(pptxTitle("Two")), pptxSlideXML(pptxTitle("Three"))]
        let notes = [
            1: pptxNotesXML(pptxParagraph("First note.") + pptxParagraph("Second note.")),
            2: "<p:notes \(Self.pptxNamespaces)><p:cSld><p:spTree><p:sp>",
        ]
        // The third slide names a notes slide the package does not hold.
        let missing = pptxRelationshipsXML([(id: "rId1", kind: "notesSlide", target: "../notesSlides/notesSlide9.xml")])
        let read = try XCTUnwrap(deck(slides: slides, notes: notes, overrides: ["ppt/slides/_rels/slide3.xml.rels": missing]))
        XCTAssertFalse(read.report.isComplete)
        XCTAssertTrue(read.report.message.contains("ppt/notesSlides/notesSlide2.xml"), read.report.message)
        XCTAssertEqual(read.slides.map(\.title), ["One", "Two", "Three"])
        XCTAssertEqual(read.slides[0].notes, [slideParagraph("First note."), slideParagraph("Second note.")])
        XCTAssertEqual(read.slides[1].notes, [])
        XCTAssertEqual(read.slides[2].notes, [])
    }

    // MARK: - Refusals

    /// A Word document, a workbook, or any other package under a deck's
    /// name is no deck, and neither is an archive with nothing of a deck's.
    func testAnotherKindOfPackageIsRefused() throws {
        let word = pptxParts(slides: []).merging([
            "ppt/presentation.xml": Data("<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"/>".utf8),
        ]) { _, new in new }
        assertDeckRefused(try makeSlidePackage(parts: word, named: "Word.pptx"), with: SlideDeckError.unreadable, "a Word root")
        let stray = try makeSlidePackage(parts: ["notes.txt": Data("not a deck".utf8)], named: "Stray.pptx")
        assertDeckRefused(stray, with: SlideDeckError.unreadable, "an archive of other files")
        assertDeckRefused(try makeSlideFile("PK is not enough", named: "Broken.pptx"), with: SlideDeckError.unreadable, "a broken archive")
    }

    /// A damaged presentation part, slide, or relationships part refuses the
    /// deck: one read in part would pass for the whole.
    func testADamagedRequiredPartRefusesTheDeck() throws {
        let slides = [pptxSlideXML(pptxTitle("One")), pptxSlideXML(pptxTitle("Two"))]
        let truncatedSlide = String(pptxSlideXML(pptxTitle("Two")).dropLast(30))
        for (label, overrides) in [
            ("a truncated slide", ["ppt/slides/slide2.xml": truncatedSlide]),
            ("a presentation part that is not XML", ["ppt/presentation.xml": "not markup at all"]),
            ("damaged presentation relationships", ["ppt/_rels/presentation.xml.rels": "<Relationships><Relationship"]),
            ("damaged root relationships", ["_rels/.rels": "<Relationships"]),
            ("damaged slide relationships", ["ppt/slides/_rels/slide1.xml.rels": "<Relationships><"]),
        ] as [(String, [String: String?])] {
            assertDeckRefused(
                try makePPTXPackage(slides: slides, overrides: overrides), with: SlideDeckError.unreadable, label
            )
        }
    }

    /// An empty file names no text to read, and a compound file (PowerPoint
    /// 97-2003's container) that holds no encrypted package is unreadable.
    func testAnEmptyFileAndACompoundFile() throws {
        assertEmptyDeckFileRefused(try makeSlideFile("", named: "Empty.pptx"))
        let compound = try makeSandboxDirectory("SlideFile").appendingPathComponent("Old.pptx")
        try Data(CompoundFile.signature + [UInt8](repeating: 0, count: 600)).write(to: compound)
        assertDeckRefused(compound, with: SlideDeckError.unreadable, "a compound file")
    }

    // MARK: - Hostile Files

    /// A relationship that climbs out of the package, or leads outside it,
    /// names no part: the slide it would name is passed over, and nothing
    /// outside the archive is looked for.
    func testARelationshipOutOfThePackageNamesNoPart() throws {
        XCTAssertNil(OfficePartPaths.resolve("../../etc/passwd", relativeTo: "ppt/presentation.xml"))
        XCTAssertNil(OfficePartPaths.resolve("../..", relativeTo: "ppt/slides/slide1.xml"))
        XCTAssertNil(OfficePartPaths.resolve("", relativeTo: "ppt/presentation.xml"))
        XCTAssertNil(OfficePartPaths.resolve("slides/", relativeTo: "ppt/presentation.xml"))
        XCTAssertEqual(OfficePartPaths.resolve("../notesSlides/n%201.xml#top", relativeTo: "ppt/slides/slide1.xml"), "ppt/notesSlides/n 1.xml")
        XCTAssertEqual(OfficePartPaths.resolve("/ppt/./slides//slide1.xml", relativeTo: "x/y.xml"), "ppt/slides/slide1.xml")
        XCTAssertEqual(OfficePartPaths.relationshipsPath(ofPartAt: "ppt/slides/slide1.xml"), "ppt/slides/_rels/slide1.xml.rels")
        XCTAssertEqual(OfficePartPaths.relationshipsPath(ofPartAt: ""), "_rels/.rels")

        let relationships = """
            <?xml version="1.0" encoding="UTF-8"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
            <Relationship Id="rId1" Type="\(Self.pptxRelationshipKinds)/slide" Target="../../../outside/slide1.xml"/>\
            <Relationship Id="rId2" Type="\(Self.pptxRelationshipKinds)/slide" Target="slides/slide2.xml" TargetMode="External"/>\
            <Relationship Id="rId3" Type="\(Self.pptxRelationshipKinds)/slide" Target="slides/slide3.xml"/></Relationships>
            """
        let slides = [pptxSlideXML(pptxTitle("One")), pptxSlideXML(pptxTitle("Two")), pptxSlideXML(pptxTitle("Three"))]
        let read = try XCTUnwrap(deck(slides: slides, overrides: ["ppt/_rels/presentation.xml.rels": relationships]))
        XCTAssertEqual(read.slides.map(\.title), ["Three"])
        XCTAssertEqual(read.slides.map(\.number), [3])
    }

    /// A deck that lists more slides than TextMouth reads is refused by
    /// name, however small its file: the list is not followed at all.
    func testADeckOfTooManySlidesIsRefused() throws {
        let ids = (0...SlideDeckLimits.maximumSlides).map { "<p:sldId id=\"\(256 + $0)\" r:id=\"rId1\"/>" }.joined()
        let presentation = "<p:presentation \(Self.pptxNamespaces)><p:sldIdLst>\(ids)</p:sldIdLst></p:presentation>"
        let package = try makePPTXPackage(slides: [pptxSlideXML(pptxTitle("Again"))], overrides: ["ppt/presentation.xml": presentation])
        assertDeckRefused(package, with: SlideDeckError.tooManySlides, "10,001 slides")
        XCTAssertEqual(
            SlideDeckError.tooManySlides.localizedDescription,
            "This presentation has more than 10,000 slides, the most TextMouth reads from one presentation."
        )
    }

    /// One slide listed many times is read as many times, until the whole
    /// deck passes what TextMouth reads from one document: the budget is the
    /// deck's, not each part's.
    func testTheDecksTextAndPartsAreHeldToOneBudget() throws {
        let words = String(repeating: "tide ", count: 400)
        let ids = (0..<200).map { "<p:sldId id=\"\(256 + $0)\" r:id=\"rId1\"/>" }.joined()
        let presentation = "<p:presentation \(Self.pptxNamespaces)><p:sldIdLst>\(ids)</p:sldIdLst></p:presentation>"
        let package = try makePPTXPackage(
            slides: [pptxSlideXML(pptxShape(pptxParagraph(words)))], overrides: ["ppt/presentation.xml": presentation]
        )
        // 200 slides of 2,000 bytes of text: within 1 MB, past 100,000 bytes.
        for (limit, fits) in [(Int64(1_000_000), true), (Int64(100_000), false)] {
            let outcome = finishing(within: 20, "a budget of \(limit)") {
                try DocumentByteLimit.$current.withValue(limit) { try SlideDeckReader.deck(at: package) }
            }
            switch try XCTUnwrap(outcome) {
            case .success(let deck):
                XCTAssertTrue(fits, "a deck past \(limit) bytes was read")
                XCTAssertEqual(deck.slides.count, 200)
            case .failure(let error):
                XCTAssertFalse(fits, "a deck within \(limit) bytes was refused: \(error)")
                XCTAssertEqual(error as? DocumentTooLargeError, DocumentTooLargeError(limit: limit))
            }
        }
    }

    /// What the model keeps is counted against the budget, and not only the
    /// words of its paragraphs: thousands of one-letter paragraphs, of empty
    /// cells, and of pictures' descriptions each spend it, so a small part
    /// of very many small things cannot fill memory with the model.
    func testEveryThingTheModelKeepsCountsAgainstTheBudget() throws {
        /// A table of one row of `cells`, in its frame.
        func table(_ cells: String) -> String {
            ["<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id=\"4\" name=\"T\"/><p:cNvGraphicFramePr/><p:nvPr/>",
                "</p:nvGraphicFramePr><a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/table\">",
                "<a:tbl><a:tr>\(cells)</a:tr></a:tbl></a:graphicData></a:graphic></p:graphicFrame>",
            ].joined()
        }
        // Each deck's parts are well within 100,000 bytes, and so are its
        // paragraphs' words; what it makes the model keep is not.
        let letters = String(repeating: "<a:p><a:r><a:t>x</a:t></a:r></a:p>", count: 2_000)
        let pictures = String(repeating: pptxPicture(description: String(repeating: "quay ", count: 400)), count: 30)
        let decks: [(label: String, slides: [String], blocks: Int)] = [
            ("2,000 one-letter paragraphs", [pptxSlideXML(pptxShape(letters))], 2_000),
            ("2,000 empty cells", [pptxSlideXML(table(String(repeating: "<a:tc/>", count: 2_000)))], 1),
            ("60 descriptions of 2,000 bytes", [pptxSlideXML(pictures), pptxSlideXML(pictures)], 60),
        ]
        for deck in decks {
            let package = try makePPTXPackage(slides: deck.slides)
            for (limit, fits) in [(Int64(1_000_000), true), (Int64(100_000), false)] {
                let outcome = finishing(within: 20, "\(deck.label) in a budget of \(limit)") {
                    try DocumentByteLimit.$current.withValue(limit) { try SlideDeckReader.deck(at: package) }
                }
                switch try XCTUnwrap(outcome) {
                case .success(let read):
                    XCTAssertTrue(fits, "\(deck.label) were read within \(limit) bytes")
                    XCTAssertEqual(read.slides.map(\.blocks.count).reduce(0, +), deck.blocks, deck.label)
                case .failure(let error):
                    XCTAssertFalse(fits, "\(deck.label) were refused within \(limit) bytes: \(error)")
                    XCTAssertEqual(error as? DocumentTooLargeError, DocumentTooLargeError(limit: limit), deck.label)
                }
            }
        }
    }

    /// A part that declares a document type could define entities that
    /// expand without end, so it is refused before the parser reads it, and
    /// so is markup nested deeper than any slide's.
    func testEntitiesAndDeepNestingAreRefused() throws {
        let bomb = """
            <?xml version="1.0"?><!DOCTYPE p:sld [<!ENTITY a "aaaaaaaaaa"><!ENTITY b "&a;&a;&a;&a;&a;&a;&a;&a;">]>
            <p:sld \(Self.pptxNamespaces)><p:cSld><p:spTree>\(pptxShape("<a:p><a:r><a:t>&b;&b;&b;</a:t></a:r></a:p>"))</p:spTree></p:cSld></p:sld>
            """
        assertDeckRefused(try makePPTXPackage(slides: [bomb]), with: SlideDeckError.unreadable, "a part with entities")
        let deep = pptxSlideXML(String(repeating: "<p:grpSp>", count: 400) + String(repeating: "</p:grpSp>", count: 400))
        assertDeckRefused(try makePPTXPackage(slides: [deep]), with: SlideDeckError.unreadable, "400 nested groups")
    }

    /// Markup that ends things it never began, or begins a table or a cell
    /// in the wrong place, is read without a trap: what is well formed and
    /// in place is read.
    func testMisplacedMarkupIsReadWithoutATrap() throws {
        let shapes = ["<a:tc><a:txBody><a:p><a:r><a:t>Loose cell</a:t></a:r></a:p></a:txBody></a:tc>",
            "<a:tr/><a:tbl/><a:t>Loose text</a:t><p:cNvPr id=\"1\" name=\"x\" descr=\"Loose\"/><p:ph type=\"title\"/>",
            "<a:p><a:r><a:t>A paragraph in no shape</a:t></a:r></a:p>",
            pptxShape(pptxParagraph("Kept") + "<a:tbl><a:tr><a:tc><a:txBody>" + pptxParagraph("In a shape's table") + "</a:txBody></a:tc></a:tr></a:tbl>"),
        ].joined()
        XCTAssertEqual(try blocks(ofSlideHolding: shapes), [slideParagraph("Kept"), slideParagraph("In a shape's table")])
    }

    /// Every sample part damaged in turn, a byte at a time: each read ends
    /// with a deck or an error the reader names, in good time, and never
    /// with a trap.
    func testDamagedCopiesOfTheSampleNeverTrap() throws {
        let sample = try Data(contentsOf: try formatSampleURL("pptx/harbour.pptx"))
        let folder = try makeSandboxDirectory("SlideFuzz")
        // Seeded, so the damage of one run is the damage of every run.
        var generator = SplitMix64(seed: 0x51DE_DECC)
        for round in 0..<60 {
            var damaged = sample
            // A few bytes changed anywhere: an entry's name, its size, its data.
            for _ in 0..<(1 + round % 4) {
                let index = Int.random(in: 0..<damaged.count, using: &generator)
                damaged[index] = UInt8.random(in: 0...255, using: &generator)
            }
            let file = folder.appendingPathComponent("damaged-\(round).pptx")
            try damaged.write(to: file)
            guard let outcome = readDeck(at: file, within: 20) else { continue }
            if case .failure(let error) = outcome {
                let named = error is SlideDeckError || error is DocumentTooLargeError || error is PasswordProtectedDocument
                    || error is FileImportError
                XCTAssertTrue(named, "round \(round) threw an error the reader does not name: \(error)")
            }
        }
    }
}
