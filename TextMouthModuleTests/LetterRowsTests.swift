import CoreGraphics
import XCTest
@testable import TextMouthParsers

/// The rows of letters found in a page's ink, however close they stand (B56),
/// before anything is read. The pages are drawn, so no test here needs Vision.
final class LetterRowsTests: XCTestCase {

    /// Lines whose letters touch are a row each, though some of their letters
    /// are one piece of ink with a letter of the line below.
    func testLinesWhoseLettersTouchAreARowEach() throws {
        let print = try XCTUnwrap(PagePrint(on: DrawnPage.ofNotice()))

        XCTAssertTrue(print.pieces.pieces.contains { $0.height > 40 }, "no letters of two lines touch on the page drawn")
        XCTAssertEqual(print.rows.count, 4)
        for (index, row) in print.rows.enumerated() {
            XCTAssertEqual(row.middle(at: row.left), 100 + CGFloat(index) * 34 - row.letterHeight / 2, accuracy: 2)
            XCTAssertEqual(row.left, 60, accuracy: 6)
        }
    }

    /// The rows of a page photographed askew lean with it.
    func testALeaningPagesRowsAreFound() throws {
        let print = try XCTUnwrap(PagePrint(on: DrawnPage.ofNotice(turnedBy: 3)))

        XCTAssertEqual(print.rows.count, 4)
        for row in print.rows {
            // Turned counterclockwise, a row climbs towards the right.
            XCTAssertEqual(row.slope, -tan(3 * .pi / 180), accuracy: 0.01)
        }
    }

    /// Light print on a dark ground, and print on a page that grows darker to
    /// one side, are found as black print on white is.
    func testLightPrintAndAShadedPageAreRead() throws {
        let dark = try DrawnPage(width: 900, height: 400, paper: 0.15)
        dark.write(DrawnPage.notice, x: 60, baseline: 100, size: 40, pitch: 0.85, ink: 0.95)
        XCTAssertEqual(try XCTUnwrap(PagePrint(on: dark.picture())).rows.count, 4)

        let shaded = try DrawnPage(width: 900, height: 400)
        shaded.shade(from: 1, to: 0.35)
        shaded.write(DrawnPage.notice, x: 60, baseline: 100, size: 40, pitch: 0.85)
        XCTAssertEqual(try XCTUnwrap(PagePrint(on: shaded.picture())).rows.count, 4)
    }

    /// Two columns are rows of their own, and a line's quotation marks and
    /// commas are none.
    func testColumnsAndMarksMakeNoRowsOfTheirOwn() throws {
        let page = try DrawnPage(width: 900, height: 400)
        page.write(["“Yes,” “no,” “yes,” “no,”", "“or,” she said, “so”"], x: 60, baseline: 100, size: 30, pitch: 1)
        page.write(["the other column", "is beside it"], x: 560, baseline: 100, size: 30, pitch: 1)
        let rows = try XCTUnwrap(PagePrint(on: page.picture())).rows

        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(rows.filter { $0.left > 500 }.count, 2)
        XCTAssertTrue(rows.allSatisfy { $0.right < 520 || $0.left > 500 }, "a row runs across the gap between the columns")
    }

    /// A tall initial beside two lines is a letter of neither.
    func testATallInitialJoinsNoRowBesideIt() throws {
        let page = try DrawnPage(width: 900, height: 600)
        page.write("T", x: 60, baseline: 140, size: 120)
        page.write(["he ferry leaves at half past nine", "from the quay below the office"], x: 140, baseline: 100, size: 40, pitch: 1)
        let rows = try XCTUnwrap(PagePrint(on: page.picture())).rows

        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.allSatisfy { $0.letters.allSatisfy { $0.height < 60 } }, "the initial is in a row")
    }

    /// The outlines of a comic's balloons, side by side and about as high as
    /// each other, are no letters of a row: only the print in them is.
    func testBalloonsAroundPrintAreNoLetters() throws {
        let page = try DrawnPage(width: 900, height: 600)
        for x in [150, 450, 750] as [CGFloat] { _ = page.balloon(["WHERE IS", "THE FERRY"], x: x, y: 150, size: 30) }
        let rows = try XCTUnwrap(PagePrint(on: page.picture())).rows

        XCTAssertEqual(rows.count, 6)
        XCTAssertTrue(rows.allSatisfy { $0.letters.allSatisfy { $0.height < 30 } }, "a balloon's outline is in a row")
    }

    /// The dots of a pattern, all of one size, are no row of letters.
    func testADrawnPatternIsNoRow() throws {
        let page = try DrawnPage(width: 900, height: 400)
        page.drawDots(from: CGPoint(x: 60, y: 100), count: 20)
        page.drawDots(from: CGPoint(x: 60, y: 160), count: 20)
        XCTAssertEqual(try XCTUnwrap(PagePrint(on: page.picture())).rows.count, 0)
    }

    /// An empty page, and one that is all ink, have no rows.
    func testAPageWithoutPrintHasNoRows() throws {
        XCTAssertEqual(try XCTUnwrap(PagePrint(on: DrawnPage(width: 300, height: 200).picture())).rows.count, 0)
        XCTAssertEqual(try XCTUnwrap(PagePrint(on: DrawnPage(width: 300, height: 200, paper: 0).picture())).rows.count, 0)
    }
}
