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
        XCTAssertEqual(details.narratorNames, ["Odile Przybylski", "Benedikt Vandersloot"])
    }

    /// The same text can credit one person or two. An old single-line
    /// editor can change the credit while retaining an unknown array.
    func testNarratorBoundariesSurviveCodingAndFilling() throws {
        let names = ["Díaz, Ana", "B. Poole"]
        let read = NamedDetails(narrators: names)
        let one = NamedDetails(narrators: [read.narrator])
        XCTAssertEqual(one.narratorNames, ["Díaz, Ana, B. Poole"])
        var saved = try JSONDecoder().decode(NamedDetails.self, from: JSONEncoder().encode(read))
        XCTAssertEqual(NamedDetails().filling(from: saved).narratorNames, names)
        saved.narrator = "Poole, Bea"
        XCTAssertEqual(saved.narratorNames, ["Poole, Bea"])
        saved.setNarrators([" ", "\n"])
        XCTAssertTrue(saved.isEmpty)
    }

    /// Older details need no authors key. A single name stays in the old
    /// author field, and the complete list survives coding and filling.
    func testOnlyMultipleAuthorsNeedAnotherField() throws {
        let older = Data(#"{"series":"","seriesNumber":"","narrator":""}"#.utf8)
        let empty = try JSONDecoder().decode(NamedDetails.self, from: older)
        XCTAssertTrue(empty.isEmpty)
        let one = NamedDetails(authors: ["Unknown", " ", "  Morin, Claire ", "Morin,\nClaire"])
        XCTAssertEqual(one, empty)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(one), as: UTF8.self).contains("authors"))

        let names = ["Morin, Claire", "V. Abadi", "Duarte and Sons"]
        let several = NamedDetails(authors: names + [" Morin, Claire ", "Unknown"])
        XCTAssertEqual(several.authors, names)
        XCTAssertFalse(several.isEmpty)
        XCTAssertEqual(try JSONDecoder().decode(NamedDetails.self, from: JSONEncoder().encode(several)), several)
        XCTAssertEqual(empty.filling(from: several), several)
        XCTAssertEqual(several.filling(from: NamedDetails(authors: ["A", "B"])), several)
    }

    /// calibre's note on itself is no credit, but stays in the list for the
    /// file. A person can have the same role.
    func testTheProgramThatMadeTheFileIsNoCredit() {
        let person = NamedDetails.Contributor("P. Lund", role: "bkp")
        var details = NamedDetails()
        details.setContributors([.init("calibre (5.36.0) [http://calibre-ebook.com]", role: "bkp"), person])
        XCTAssertEqual(details.creditedContributors, [person])
        XCTAssertEqual(details.contributors?.count, 2)
    }

    /// Kindle books and calibre's EPUBs hold their description in HTML. Its
    /// paragraphs are kept, and plain text stays as the file has it.
    func testADescriptionInHTMLReadsAsText() {
        let written = "<p class=\"description\">Salt &amp; rope.</p><p>A <b>second</b> part,<br>with a line.</p>"
        XCTAssertEqual(NamedDetails.description(written), "Salt & rope.\n\nA second part,\nwith a line.")
        for plain in ["Depths a < b, <3.\n\n  Indented & kept.", "Fish & chips"] {
            XCTAssertEqual(NamedDetails.description(" \(plain)\n"), plain)
        }
        for empty in [nil, " \n", "<p> </p>", "<div><!-- none --></div>"] {
            XCTAssertNil(NamedDetails.description(empty), empty ?? "nil")
        }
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
