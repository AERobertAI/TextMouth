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
}
