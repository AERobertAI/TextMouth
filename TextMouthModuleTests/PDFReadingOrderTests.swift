import PDFKit
import XCTest
@testable import TextMouthParsers

/// Read actual text operators on both platforms. No recognizer or file from outside the test is needed.
final class PDFReadingOrderTests: XCTestCase {
    /// A visual line break can fall inside a word, at a genuine compound's hyphen or after a dash.
    /// The next page gives the intact spellings. The dash precedes a separate label.
    func testPrintDistinguishesDivisionsFromCompoundsAndDashes() throws {
        let url = try PDFFixtures.makePDF(for: self, pages: 2) { context, page in
            let lines = page == 0 ? [
                "We print a cata-", "logue of hand-", "made instruments.",
                "A page -", "is missing.", "The price range ends–", "Before tax"
            ] : ["The catalogue lists the original hand-made case."]
            for (index, line) in lines.enumerated() {
                PDFFixtures.drawText(line, size: 12, at: CGPoint(x: 80, y: 710 - 16 * index), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        XCTAssertTrue(text.contains("We print a catalogue of hand-made instruments."), text)
        XCTAssertTrue(text.contains("A page - is missing."), text)
        XCTAssertTrue(text.contains("The price range ends– Before tax"), text)
        XCTAssertTrue(text.contains("The catalogue lists the original hand-made case."), text)
    }

    /// A discretionary hyphen need not be printed even once. For an ordinary
    /// one the text can be genuinely ambiguous, or a conjunction may follow.
    func testDiscretionaryAndSuspendedHyphens() {
        let lines = [
            "A brass instru\u{AD}", "ment can be re-", "covered in short-",
            "and long-term storage. We recovered it and re-covered the case."
        ].map { PDFTextParser.TextLine(text: $0, isHeading: false, headingLevel: 0, fontSize: 12) }
        XCTAssertEqual(
            PDFTextParser.joinLinesIntoParagraphs(lines),
            "A brass instrument can be re-covered in short- and long-term storage. We recovered it and re-covered the case."
        )
    }

    /// Only the font size changes in the middle of "printer". Genuine spaces
    /// before and after the bold word are separate parts of the same string.
    func testATypeChangeDoesNotSplitAWordOrJoinItsNeighbours() throws {
        var pdf = RawPDF()
        let roman = pdf.add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        let bold = pdf.add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>")
        pdf.addPage(
            "BT /F 12 Tf 80 710 Td (The prin) Tj /F 11.8 Tf (ter ) Tj /B 12 Tf (needs) Tj /F 12 Tf ( ink.) Tj ET",
            entries: "/Resources << /Font << /F \(roman) 0 R /B \(bold) 0 R >> >>"
        )
        let url = try PDFFixtures.write(pdf, for: self)
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertEqual(text, "The printer **needs** ink.")
    }

    /// Keep separate labels and superscripts when PDFKit gives their letters
    /// as adjacent runs. An actual space can also be a run of its own.
    func testSeparateLabelsAndSmallSymbolsStaySeparate() throws {
        var pdf = RawPDF()
        let font = pdf.add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        let code = pdf.add("<< /Type /Font /Subtype /Type1 /BaseFont /Courier >>")
        pdf.addPage(
            """
            BT /F 12 Tf 80 710 Td (Basic) Tj /F 11.8 Tf (Seating) Tj /F 12 Tf ( ) Tj
            /F 11.8 Tf (Row) Tj /F 8 Tf (B) Tj /F 12 Tf (left) Tj
            /C 12 Tf ( id) Tj /F 12 Tf (is required. 1/k) Tj 0.5 g (log) Tj ET
            """,
            entries: "/Resources << /Font << /F \(font) 0 R /C \(code) 0 R >> >>"
        )
        let url = try PDFFixtures.write(pdf, for: self)
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertEqual(text, "Basic Seating Row B left id is required. 1/k log")
    }

    /// A large ornament is still printed text. Navigation should pass it by,
    /// while a chapter identified only by its number remains a heading.
    func testLargePunctuationDoesNotMakeAHeading() throws {
        let url = try PDFFixtures.makePDF(for: self) { context, _ in
            for (text, size, y) in [
                ("Open the case", 20, 710), ("The first tray holds a spare reed.", 12, 680),
                ("...", 19, 655), ("A second reed is in the bag.", 12, 630),
                ("2", 18, 600), ("The second tray is empty.", 12, 570)
            ] {
                PDFFixtures.drawText(text, size: CGFloat(size), at: CGPoint(x: 55, y: y), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        let headings = text.split(separator: "\n").filter { $0.hasPrefix("#") }
        XCTAssertEqual(headings, ["## Open the case", "## 2"])
        XCTAssertTrue(text.contains("..."))
    }

    /// A wrapped heading is one stop, but the separate numbered heading
    /// below it, a title across a large gap and a date stay separate.
    func testCloseAlignedHeadingLinesAreOneStop() throws {
        let url = try PDFFixtures.makePDF(for: self) { context, _ in
            for (text, y) in [
                ("1. Joining a reading group", 720), ("for the first time", 698),
                ("2. Requesting a book", 676), ("After the committee meeting", 620), ("March 2, 2021", 598)
            ] {
                PDFFixtures.drawText(text, size: 20, at: CGPoint(x: 72, y: y), in: context)
            }
            for y in [580, 560, 540] {
                PDFFixtures.drawText("The group meets again in the library on Tuesday.", size: 12,
                                     at: CGPoint(x: 72, y: y), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        let headings = text.split(separator: "\n").filter { $0.hasPrefix("#") }
        XCTAssertEqual(headings, [
            "## 1. Joining a reading group for the first time", "## 2. Requesting a book",
            "## After the committee meeting", "## March 2, 2021"
        ])
    }

    /// Setting a page's rotation must not reverse the
    /// printed lines or make plain text into a sequence of headings.
    func testQuarterTurnKeepsTheOrderOfThePrintedInstructions() throws {
        var pdf = RawPDF()
        let font = pdf.add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        let instructions = ["First take a clean sheet.", "Second, draw a rectangle.", "Third, write the date in it."]
        let lines = instructions.enumerated().map { index, text in
            "BT /F 12 Tf 80 \(710 - index * 16) Td (\(text)) Tj ET"
        }
        pdf.addPage(lines.joined(separator: "\n"), entries: "/Rotate 90 /Resources << /Font << /F \(font) 0 R >> >>")
        let url = try PDFFixtures.write(pdf, for: self)
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertEqual(text.split(separator: "\n").map(String.init), instructions)
    }

    /// The earlier substring search mistook "I" and "In" for parts of the
    /// outline. Set them in their own sizes so both stand alone on the page.
    func testOutlineDoesNotSwallowShortBodyLines() throws {
        let outline = PDFFixtures.outline([("Filing instructions", 0)])
        let url = try PDFFixtures.makePDF(for: self, outline: outline) { context, _ in
            PDFFixtures.drawText("I", size: 14, at: CGPoint(x: 60, y: 720), in: context)
            PDFFixtures.drawText("In", size: 11, at: CGPoint(x: 60, y: 690), in: context)
            PDFFixtures.drawText("The first tray is full.", size: 16, at: CGPoint(x: 60, y: 660), in: context)
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertEqual(text.split(separator: "\n"), ["# Filing instructions", "I", "In", "The first tray is full."])
    }

    /// The page starts in one section and has two more, one title wrapping
    /// onto a second line. The body is the same size as the headings.
    func testPrintedOutlineTitlesStayWithTheirParagraphs() throws {
        let outline = PDFFixtures.outline([("Making a copy", 0), ("Filing", 0)])
        let url = try PDFFixtures.makePDF(for: self, outline: outline) { context, _ in
            let lines = [
                "The printer needs ink.", "MAKING A", "COPY", "The copies are bound.",
                "Filing", "Keep these pages.", "Filing"
            ]
            for (index, line) in lines.enumerated() {
                PDFFixtures.drawText(line, size: 12, at: CGPoint(x: 60, y: 710 - 18 * index), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertEqual(text.split(separator: "\n"), [
            "The printer needs ink.", "# Making a copy", "The copies are bound.", "# Filing", "Keep these pages.", "Filing"
        ])
    }

    /// An outline entry can name a destination that has no printed title.
    /// It must not jump ahead of the section that it belongs to.
    func testAnUnprintedBookmarkFollowsItsPrecedingTitle() throws {
        let titles = ["Supplies", "First tray", "Filing"]
        let outline = PDFFixtures.outline(titles.map { ($0, 0) })
        let url = try PDFFixtures.makePDF(for: self, outline: outline) { context, _ in
            let lines = ["Supplies", "Make a note of the contents.", "Filing", "Keep these pages."]
            for (index, line) in lines.enumerated() {
                PDFFixtures.drawText(line, size: 12, at: CGPoint(x: 60, y: 710 - 18 * index), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        let headings = text.split(separator: "\n").filter { $0.hasPrefix("#") }.map(String.init)
        XCTAssertEqual(headings, titles.map { "# " + $0 })
    }
}
