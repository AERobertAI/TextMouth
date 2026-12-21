import CoreGraphics
import XCTest
@testable import TextMouthParsers

/// The order a page's recognized lines are read in, by where they stand alone.
final class RecognizedTextLineTests: XCTestCase {

    /// Lines of small print, nearer to one another than a hundredth of the
    /// page, are read from the top, whichever of them is shorter.
    func testLinesOfSmallPrintKeepTheirOrder() {
        let lines = [("first", 0.500, 0.8), ("second", 0.492, 0.3), ("third", 0.484, 0.8), ("fourth", 0.476, 0.5)].map { text, y, width in
            RecognizedTextLine(text: text, normalizedBounds: CGRect(x: 0.1, y: y, width: width, height: 0.008))
        }
        XCTAssertEqual(RecognizedTextLine.inReadingOrder(lines.reversed()).map(\.text), ["first", "second", "third", "fourth"])
    }

    /// A dish and its price stand on one row though the price is a little
    /// higher, and are read from the left.
    func testADishAndItsPriceAreReadFromTheLeft() {
        let dish = RecognizedTextLine(text: "Soup", normalizedBounds: CGRect(x: 0.1, y: 0.500, width: 0.4, height: 0.02))
        let price = RecognizedTextLine(text: "6.50", normalizedBounds: CGRect(x: 0.8, y: 0.508, width: 0.1, height: 0.02))
        XCTAssertEqual(RecognizedTextLine.inReadingOrder([price, dish]), [dish, price])
        XCTAssertTrue(dish.isOnRow(of: price))
    }
}
