import CoreGraphics
import XCTest
@testable import TextMouthParsers

/// The order a page's recognized lines are read in, by where they stand alone.
final class RecognizedTextLineTests: XCTestCase {

    /// A line of print from `left` to `right`, as text recognition finds it on
    /// a page where it rises by `lean` for each step to the right, and would
    /// cross the middle of the page's width at the height `level`.
    private func line(
        _ text: String, from left: CGFloat, to right: CGFloat, at level: CGFloat, leaning lean: CGFloat, height: CGFloat = 0.012
    ) -> RecognizedTextLine {
        /// The corner at `x`, on the line's `side`: above its middle or under it.
        func corner(_ x: CGFloat, _ side: CGFloat) -> CGPoint { CGPoint(x: x, y: level + lean * (x - 0.5) + side * height / 2) }
        let corners = LineCorners(topLeft: corner(left, 1), topRight: corner(right, 1), bottomRight: corner(right, -1), bottomLeft: corner(left, -1))
        return RecognizedTextLine(text: text, normalizedBounds: corners.bounds, corners: corners)
    }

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

    /// On an Arabic page the two are read from the right, though the price is
    /// in figures, and an Arabic name in an English list changes nothing.
    func testAnArabicRowIsReadFromTheRight() {
        let price = RecognizedTextLine(text: "6.50", normalizedBounds: CGRect(x: 0.1, y: 0.508, width: 0.1, height: 0.02))
        let dish = RecognizedTextLine(text: "شوربة العدس", normalizedBounds: CGRect(x: 0.5, y: 0.500, width: 0.4, height: 0.02))
        let title = RecognizedTextLine(text: "Lunch at the harbour cafe", normalizedBounds: CGRect(x: 0.1, y: 0.7, width: 0.8, height: 0.02))
        XCTAssertEqual(RecognizedTextLine.inReadingOrder([price, dish]), [dish, price])
        XCTAssertEqual(RecognizedTextLine.inReadingOrder([dish, price, title]), [title, price, dish])
    }

    /// Each price is read after its own dish on a page that leans in the
    /// picture, however it was photographed: level, nearly level, askew, or
    /// from the side, where the rows at the top lean one way and those at the
    /// foot the other. A slanted title doesn't pull the rows beside it along.
    func testARowIsReadWholeOnAPagePhotographedAskew() {
        let nearlyLevel = (-10...10).map { (0.002 * CGFloat($0), CGFloat(0)) }
        for (lean, fromTheSide) in nearlyLevel + [(0.03, 0), (-0.1, 0), (0, 0.1), (0.02, -0.06)] {
            let title = line("SUMMER MENU", from: 0.2, to: 0.6, at: 0.95, leaning: lean + 0.2)
            let rows = (0..<50).flatMap { number in
                let level = 0.9 - 0.016 * CGFloat(number), lean = lean + fromTheSide * (level - 0.5)
                return [line("Dish \(number)", from: 0.1, to: 0.4, at: level, leaning: lean),
                        line("\(number).50", from: 0.85, to: 0.9, at: level, leaning: lean)]
            }
            XCTAssertEqual(
                RecognizedTextLine.inReadingOrder([title] + rows.reversed()).map(\.text), [title.text] + rows.map(\.text),
                "leaning by \(lean), and by \(fromTheSide) more from the foot to the top"
            )
        }
    }

    /// So is each price of a long receipt, whose rows are nearer to each other
    /// than a dish and its price may be on a page of larger print.
    func testARowOfSmallPrintIsReadWhole() {
        let rows = (0..<100).flatMap { number in
            let level = 0.95 - 0.009 * CGFloat(number)
            return [line("Item \(number)", from: 0.1, to: 0.4, at: level, leaning: 0, height: 0.007),
                    line("\(number).50", from: 0.85, to: 0.9, at: level - 0.001, leaning: 0, height: 0.006)]
        }
        XCTAssertEqual(RecognizedTextLine.inReadingOrder(rows.reversed()).map(\.text), rows.map(\.text))
    }

    /// A long slanted line on a level page doesn't change the order of the
    /// few short lines beside it, which aren't printed the way it leans.
    func testASlantedStickerDoesNotReorderThePrintBesideIt() {
        let poster = (0..<6).map { line("Stall \($0)", from: 0.1, to: 0.4, at: 0.9 - 0.02 * CGFloat($0), leaning: 0) } + [
            line("EVERYTHING MUST GO", from: 0.2, to: 0.8, at: 0.33, leaning: 0.3),
            line("Open until six", from: 0.7, to: 0.85, at: 0.3, leaning: 0), line("on market days", from: 0.1, to: 0.25, at: 0.28, leaning: 0),
        ]
        XCTAssertEqual(RecognizedTextLine.inReadingOrder(poster.reversed()).map(\.text), poster.map(\.text))
    }

    /// The paragraphs of a page photographed askew are those of the page: the
    /// space between two of them is measured along the way it leans, however
    /// little that is.
    func testParagraphsAreFoundOnAPagePhotographedAskew() {
        let texts = [["Dear neighbour,"], ["the well is dry again,", "so please bring water", "when you come over."], ["Yours, R."]]
        for lean in (-10...10).map({ 0.002 * CGFloat($0) }) + [0.05, -0.08] {
            var level: CGFloat = 0.8
            let lines = texts.flatMap { paragraph in
                level -= 0.016
                return paragraph.map { text in
                    level -= 0.015
                    return line(text, from: 0.1, to: 0.1 + 0.03 * CGFloat(text.count), at: level, leaning: lean)
                }
            }
            XCTAssertEqual(PageImageText.paragraphs(of: RecognizedTextLine.inReadingOrder(lines.reversed())), texts, "leaning by \(lean)")
        }
    }

    /// Short lines whose corners were found a little off make no paragraphs,
    /// on a level page or on one photographed askew.
    func testCornersThatAreALittleOffMakeNoParagraphs() {
        for lean in [0, 0.05, -0.08] as [CGFloat] {
            let rows = (0..<12).map { number in
                let off = 0.02 * CGFloat(number % 3 - 1)
                // On a level page each box would be 0.012 high, whatever the line in it does.
                return line("Item \(number)", from: 0.45, to: 0.55, at: 0.9 - 0.02 * CGFloat(number), leaning: lean + off, height: 0.012 - abs(off) * 0.1)
            }
            XCTAssertEqual(PageImageText.paragraphs(of: rows), [rows.map(\.text)], "leaning by \(lean)")
        }
    }

    /// A page that leans by less than would bring two rows together is read
    /// as it is: the corners of a level page's short lines may all be found a
    /// little off the same way.
    func testAPageAsGoodAsLevelIsReadAsItIs() {
        let menu = (0..<20).flatMap { number in
            let level = 0.9 - 0.02 * CGFloat(number)
            return [line("Dish \(number)", from: 0.1, to: 0.3, at: level, leaning: -0.005), line("\(number).50", from: 0.8, to: 0.9, at: level, leaning: 0)]
        }
        XCTAssertEqual(RecognizedTextLine.levelled(menu), menu)
    }
}
