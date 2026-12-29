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
}
