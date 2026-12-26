import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// What the tests of the braille library's cures share (`BrailleEbaeFixesTests`,
/// `BrailleUebFixesTests`): braille read back to print by the helper, and also by
/// liblouis alone (the helper's `back-liblouis`), where a sample that a cure is for
/// reads wrong, so that a test that passes with the cure removed would be caught.
class BrailleReadingTestCase: XCTestCase {
    /// The folder the helper's hidden files are made in.
    private(set) var work = URL(fileURLWithPath: "/var/empty", isDirectory: true)  // replaced in setUp

    /// The table that the class's cures are for: contracted EBAE, unless the class
    /// says otherwise.
    var curedTable: String { "en_US.tbl" }

    override func setUpWithError() throws {
        work = try makeSandboxDirectory("BrailleReading")
    }

    /// The braille `ascii` (braille ASCII, a space for the blank cell) read
    /// back to print with `table`, by the helper, as a braille book's paragraph.
    func read(_ ascii: String, _ table: String, liblouisAlone: Bool = false) throws -> EmphasizedText {
        try XCTUnwrap(readings([ascii], table, liblouisAlone: liblouisAlone).first, "\(table): \(ascii)")
    }

    /// Each of `paragraphs` as `read` reads it, all in one run of the helper.
    func readings(
        _ paragraphs: [String], _ table: String, liblouisAlone: Bool = false,
        file: StaticString = #filePath, line: UInt = #line
    ) throws -> [EmphasizedText] {
        let reading = {
            try BrailleTranslator.translate(
                paragraphs.map { EmphasizedText(self.brailleCells($0)) }, table: table, direction: .brailleToPrint, workingIn: self.work
            )
        }
        #if os(iOS)
        // The iPhone's library reads by liblouis alone when a test asks; it
        // runs no helper for a stand-in tool to change (DR34).
        let result = try BrailleTranslator.$readsByLiblouisAlone.withValue(liblouisAlone, operation: reading)
        #else
        let helper = BrailleTranslator.Tool.helper
        var tool = helper
        tool.command = { mode, table, input, output in
            try helper.command(liblouisAlone && mode == "back" ? "back-liblouis" : mode, table, input, output)
        }
        let result = try BrailleTranslator.$tool.withValue(tool, operation: reading)
        #endif
        // A short result can vanish in zip or compare equal to another
        // short result. Check both translation paths at their common exit.
        XCTAssertEqual(
            result.count, paragraphs.count,
            "\(table)\(liblouisAlone ? " by liblouis alone" : ""): \(paragraphs)", file: file, line: line
        )
        return result
    }

    /// Asserts that each braille sample reads as its print with the
    /// class's table, and that liblouis alone reads it as something else.
    func assertFixed(
        _ samples: [(braille: String, print: String)], file: StaticString = #filePath, line: UInt = #line
    ) throws {
        try assertReads(samples, curedTable, file: file, line: line)
        for (sample, reading) in zip(samples, try byLiblouis(samples, file: file, line: line)) {
            XCTAssertNotEqual(reading, sample.print, "liblouis alone: \(sample.braille)", file: file, line: line)
        }
    }

    /// Asserts that each braille sample reads as its print with the class's
    /// table as liblouis reads it too: the fix leaves it alone.
    func assertUnchanged(
        _ samples: [(braille: String, print: String)], file: StaticString = #filePath, line: UInt = #line
    ) throws {
        try assertReads(samples, curedTable, file: file, line: line)
        for (sample, reading) in zip(samples, try byLiblouis(samples, file: file, line: line)) {
            XCTAssertEqual(reading, sample.print, "liblouis alone: \(sample.braille)", file: file, line: line)
        }
    }

    /// Asserts that each braille sample reads as its print with `table`. All
    /// are read in one run, as a book's paragraphs are: a run compiles the
    /// table anew, which takes far longer than the reading.
    func assertReads(
        _ samples: [(braille: String, print: String)], _ table: String, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let read = try readings(samples.map(\.braille), table, file: file, line: line).map(\.text)
        for (sample, reading) in zip(samples, read) {
            XCTAssertEqual(reading, sample.print, "\(table): \(sample.braille)", file: file, line: line)
        }
    }

    /// What liblouis alone reads of each sample with the class's table.
    private func byLiblouis(
        _ samples: [(braille: String, print: String)], file: StaticString, line: UInt
    ) throws -> [String] {
        try readings(samples.map(\.braille), curedTable, liblouisAlone: true, file: file, line: line).map(\.text)
    }

    /// The braille ASCII liblouis writes for each of `prints` with `table`,
    /// which the tests of numbers read back.
    func written(_ prints: [String], _ table: String) throws -> [String] {
        try BrailleTranslator.translate(prints, table: table, direction: .printToBraille, workingIn: work).map(brailleASCII)
    }

    /// Asserts that each of `prints`, written by liblouis with `table`, reads
    /// back as itself, and that liblouis alone does (`alone`) or does not read
    /// it so.
    func assertComeBack(
        _ prints: [String], _ table: String, alone: Bool, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let braille = try written(prints, table)
        let read = try readings(braille, table).map(\.text)
        let byLiblouis = try readings(braille, table, liblouisAlone: true).map(\.text)
        XCTAssertEqual(read, prints, table, file: file, line: line)
        XCTAssertEqual(byLiblouis.count, prints.count, table, file: file, line: line)
        for (print, reading) in zip(prints, byLiblouis) {
            XCTAssertEqual(reading == print, alone, "\(table): liblouis alone reads \(print) as \(reading)", file: file, line: line)
        }
    }
}
