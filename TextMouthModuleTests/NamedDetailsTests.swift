import XCTest
@testable import TextMouthParsers

/// The details a book's file names beside its title and author
/// (`NamedDetails`; FR110, FR114): how what a format's reader found becomes
/// them, and how two sources of one book fill each other in.
final class NamedDetailsTests: XCTestCase {

    /// Every value stands on one line without the blanks around it, as XML
    /// files break and indent theirs, and one of blanks names nothing.
    func testValuesStandOnOneLineWithoutTheirBlanks() {
        let details = NamedDetails(
            series: "\n   Harbour\n   Almanacs ", number: " 2 ", narrators: ["  Odile\tPrzybylski\n", "  \n "]
        )
        XCTAssertEqual(details.series, "Harbour Almanacs")
        XCTAssertEqual(details.seriesNumber, "2")
        XCTAssertEqual(details.narrator, "Odile Przybylski")
        XCTAssertEqual(NamedDetails(series: " \n ", number: "", narrators: ["", " "]), NamedDetails())
    }

    /// Several narrators are named in the file's order with a comma
    /// between, and one named twice is named once.
    func testSeveralNarratorsAreNamedOnceEach() {
        let details = NamedDetails(narrators: ["Odile Przybylski", "Benedikt Vandersloot", "Odile  Przybylski"])
        XCTAssertEqual(details.narrator, "Odile Przybylski, Benedikt Vandersloot")
    }

    /// A number without a series is dropped; one written with a decimal
    /// point and only zeros after it is the whole number; and any other
    /// keeps the file's form.
    func testANumberIsKeptBesideItsSeriesAndWithoutAnEmptyFraction() {
        XCTAssertEqual(NamedDetails(number: "3"), NamedDetails())
        let written = ["2.0": "2", "12.00": "12", "2.5": "2.5", "2.50": "2.50", "0": "0", "1-3": "1-3", "2.2.0": "2.2.0", ".0": ".0", "4.": "4."]
        for (number, expected) in written {
            XCTAssertEqual(NamedDetails(series: "Harbour Almanacs", number: number).seriesNumber, expected, number)
        }
    }

    /// Filling takes what is empty from the other details: the narrator on
    /// its own, and the series only with its number, so a number never
    /// stands beside another source's series.
    func testFillingTakesASeriesOnlyWithItsOwnNumber() {
        let first = NamedDetails(series: "Harbour Almanacs")
        let second = NamedDetails(series: "Tollgate Papers", number: "7", narrators: ["Odile Przybylski"])

        let filled = first.filling(from: second)
        XCTAssertEqual(filled.series, "Harbour Almanacs")
        XCTAssertEqual(filled.seriesNumber, "", "7 is its place in the other series")
        XCTAssertEqual(filled.narrator, "Odile Przybylski")
        XCTAssertEqual(NamedDetails().filling(from: second), second)
        XCTAssertEqual(second.filling(from: first), second)
    }
}
