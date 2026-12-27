import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The number of a print page as braille writes it (PG15), against the examples of BANA's Braille Formats (2016) and of the
/// Rules of Unified English Braille (2024). The braille is North American Braille ASCII here: `#` is the number sign, `,` the
/// capital sign, `;` the grade 1 indicator, and `-` the hyphen.
final class BraillePrintPageNumberTests: XCTestCase {
    /// The numbers of pages labelled `labels`, in braille ASCII; nil for a page with none.
    private func numbers(_ labels: [String], _ code: EnglishBrailleCode? = .unified) -> [String?] {
        BraillePrintPageNumber.numbers(for: labels, code: code).map { $0.map { brailleASCII($0.cells) } }
    }

    /// The examples of Braille Formats §1.13.1 (Example 1-12), a chapter's number before a page's told by the pages beside it.
    func testBrailleFormatsOwnExamples() {
        XCTAssertEqual(numbers(["7", "12", "305"]), ["#G", "#AB", "#CJE"])
        XCTAssertEqual(numbers(["IV49"]), [",,IV#DI"])
        XCTAssertEqual(numbers(["77S"]), ["#GG,S"])
        XCTAssertEqual(numbers(["I\u{2013}65"]), [",I#FE"])
        XCTAssertEqual(numbers(["6-11", "6-12", "6-13"]), ["#F#AA", "#F#AB", "#F#AC"])
        XCTAssertEqual(numbers(["Reference 1", "S1", "A-3"]), [",R#A", ",S#A", ",A#C"])
    }

    /// Read the same print names back from the writer's cells (FR68),
    /// including a chapter prefix, a range and front matter in either case.
    func testPrintLabelsSurviveTheBrailleWriter() {
        let runs = [
            ["IV48", "IV49-51", "IV52"], ["6-11", "6-12", "6-13"], ["IV6-11", "IV6-12"],
            ["iii", "v", "IX"], ["3b", "77S"],
        ]
        for labels in runs {
            let numbers = BraillePrintPageNumber.numbers(for: labels, code: .unified)
            XCTAssertEqual(numbers.map { BraillePageNumbers(printPageNumber: $0?.cells, firstBlockIndex: 0).printPageLabel }, labels)
        }
    }

    /// Two facing pages under one number keep the hyphen between them (§1.12.1), where the same form beside pages of the same
    /// chapter leaves it out.
    func testTwoPagesUnderOneNumberKeepTheirHyphen() {
        XCTAssertEqual(numbers(["43", "44-45", "46"]), ["#DC", "#DD-#DE", "#DF"])
        XCTAssertEqual(numbers(["IV48", "IV49-51", "IV52"]), [",,IV#DH", ",,IV#DI-#EA", ",,IV#EB"])
        XCTAssertEqual(numbers(["12-3"]), ["#AB#C"], "a page before its own first page can only be a chapter's")
    }

    /// Roman numerals, whose letters need the grade 1 indicator in Unified English Braille only where they read as a word
    /// (Rules 2024, §5.7), and which older English braille marks whenever they are lowercase.
    func testRomanNumerals() {
        XCTAssertEqual(numbers(["i", "v", "vii", "xii", "cd"]), ["I", ";V", "VII", "XII", ";CD"])
        XCTAssertEqual(numbers(["V", "VII"]), [";,V", ",,VII"])
        XCTAssertEqual(numbers(["v", "vii", "VII"], .american), [";V", ";VII", ",,VII"])
        XCTAssertEqual(numbers(["v", "vii"], nil), [";V", "VII"], "a table of another language")
    }

    /// A lowercase a to j after a number would read as a digit, so the grade 1 indicator stands before it (Rules of Unified
    /// English Braille 2024, §6.5.2: 3b, 3B, and 3m).
    func testALetterAfterTheNumber() {
        XCTAssertEqual(numbers(["3b", "3B", "3m"]), ["#C;B", "#C,B", "#CM"])
    }

    /// A page whose label is no number has none (§1.11.6), nor has one too long for the shortest line; and the pages beside it
    /// keep theirs.
    func testLabelsThatAreNoNumbers() {
        XCTAssertEqual(numbers(["Cover", "", "1", "A-", "iixx", "1.2.3", "\u{0661}", "123456-654321"]), [nil, nil, "#A", nil, nil, nil, nil, nil])
    }

    /// Pages with no text are told together with the next one (§1.11.8d, Sample 1-3), from the first of them; a page of
    /// another system or with no number ends that, as does an earlier number that isn't earlier.
    func testPagesWithoutTextAreCombinedWithTheNext() throws {
        /// The number of the last of `labels`, combined with those before it.
        func combined(_ labels: [String]) throws -> String {
            let numbers = BraillePrintPageNumber.numbers(for: labels, code: .unified)
            let last = try XCTUnwrap(numbers.last ?? nil)
            return brailleASCII(last.combined(withPagesBefore: numbers.dropLast()).cells)
        }
        XCTAssertEqual(try combined(["4", "5"]), "#D-#E")
        XCTAssertEqual(try combined(["3", "4", "5"]), "#C-#E")
        XCTAssertEqual(try combined(["6-12", "6-13", "6-14"]), "#F#AB-#AD")
        XCTAssertEqual(try combined(["iv", "1"]), "#A")
        XCTAssertEqual(try combined(["3", "Plate", "5"]), "#E")
        XCTAssertEqual(try combined(["9", "5"]), "#E")
        XCTAssertEqual(try combined(["5"]), "#E")
        XCTAssertEqual(try combined(["10001", "10002", "10003"]), "#AJJJC", "the two together are too long for a line")
    }
}
