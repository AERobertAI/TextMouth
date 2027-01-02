import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// `BraillePageAnalyzer` (FMT20): the headings, paragraphs, and page numbers
/// a braille book's pages hold. The pages are built here from strings in
/// North American Braille ASCII, which `cells(_:)` turns into the Unicode
/// cells the analyzer reads, so a test row reads like a BRF's line.
final class BraillePageAnalyzerTests: XCTestCase {
    // MARK: Helpers

    /// `ascii` as Unicode braille cells, a space becoming the blank cell.
    private func cells(_ ascii: String) -> String {
        String(String.UnicodeScalarView(ascii.utf8.compactMap { byte in
            byte == 0x20 ? BrailleCells.blank : BrailleCells.cell(forASCII: byte)
        }))
    }

    /// A row of `ascii` with `indent` blank cells before it.
    private func row(_ indent: Int, _ ascii: String) -> String {
        cells(String(repeating: " ", count: indent) + ascii)
    }

    /// A row of `ascii` centered in `width` cells (the extra cell, if any, on the right).
    private func centered(_ ascii: String, width: Int = 40) -> String {
        row((width - ascii.count) / 2, ascii)
    }

    /// A row of `width` cells that ends with `number`, with `text` at its left
    /// and blank cells between them.
    private func rightAligned(_ number: String, text: String = "", width: Int = 40) -> String {
        let gap = max(width - text.count - number.count, 0)
        return cells(text + String(repeating: " ", count: gap) + number)
    }

    /// The structure of one formatted page of `rows`.
    private func formattedStructure(_ rows: [String]) -> BrailleStructure {
        BraillePageAnalyzer.structure(of: [rows], formatted: true)
    }

    /// The paragraph block for `ascii`.
    private func paragraph(_ ascii: String) -> BrailleBlock { .paragraph(text: cells(ascii)) }

    /// A sample's bytes, from a copy of the sample in a folder of the test's own.
    private func sampleBytes(_ relativePath: String) throws -> [UInt8] {
        [UInt8](try Data(contentsOf: copyOfFormatSample(relativePath)))
    }

    /// A BRF sample read into pages of Unicode rows: pages split at form feeds,
    /// rows at CR LF, each byte turned into its cell (a stand-in for the real reader).
    private func sampleBRFPages(_ relativePath: String) throws -> [[String]] {
        let bytes = try sampleBytes(relativePath)
        return bytes.split(separator: 0x0C, omittingEmptySubsequences: false).map { page in
            page.split(separator: 0x0A, omittingEmptySubsequences: false).map { line in
                String(String.UnicodeScalarView(line.compactMap { BrailleCells.cell(forASCII: $0) }))
            }
        }
    }

    // MARK: Samples

    func testPrideAndPrejudiceBRFHasTwoHeadingsAndTwelveParagraphs() throws {
        let pages = try sampleBRFPages("brf/pride-and-prejudice-ch1-grade1.brf")
        let brl = try String(decoding: sampleBytes("brl/pride-and-prejudice-ch1-grade1.brl"), as: UTF8.self)
            .components(separatedBy: "\r\n").filter { !$0.isEmpty }.map(cells)
        XCTAssertEqual(brl.count, 14)
        guard brl.count == 14 else { return }

        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)

        XCTAssertEqual(structure.blocks.count, 14)
        guard structure.blocks.count == 14 else { return }
        XCTAssertEqual(structure.blocks[0], .heading(level: 1, text: brl[0]))
        XCTAssertEqual(structure.blocks[1], .heading(level: 1, text: brl[1]))
        for index in 2..<14 {
            XCTAssertEqual(structure.blocks[index], .paragraph(text: brl[index]), "block \(index)")
        }
        XCTAssertEqual(structure.pages.count, 2)
        guard structure.pages.count == 2 else { return }
        XCTAssertEqual(structure.pages[0].braillePageNumber, "⠼⠁")
        XCTAssertEqual(structure.pages[1].braillePageNumber, "⠼⠃")
        XCTAssertNil(structure.pages[0].printPageNumber)
        XCTAssertNil(structure.pages[1].printPageNumber)
        XCTAssertEqual(structure.pages[0].printPageChanges, [])
        XCTAssertEqual(structure.pages[1].printPageChanges, [])
        // The 7th paragraph (block 8) starts on page 1 and goes on at the top of page 2.
        XCTAssertEqual(structure.pages[0].firstBlockIndex, 0)
        XCTAssertEqual(structure.pages[1].firstBlockIndex, 8)
    }

    /// The analyzer reads the compact pages a reader gives; the pages as text
    /// are only a way to make them, so both give the same structure.
    func testTheCompactPagesAndThePagesAsTextGiveOneStructure() throws {
        for (path, kind) in [("brf/pride-and-prejudice-ch1-grade1.brf", BrailleFileKind.brf),
                             ("brl/pride-and-prejudice-ch1-grade1.brl", .brl),
                             ("brf/grade2-short.brf", .brf)] {
            let file = try BrailleFileReader.read(copyOfFormatSample(path), as: kind)
            let fromCompact = BraillePageAnalyzer.structure(of: file)
            XCTAssertEqual(fromCompact, BraillePageAnalyzer.structure(of: file.pages, formatted: kind != .brl), path)
            XCTAssertFalse(fromCompact.blocks.isEmpty, path)
        }
        // The sample, read as a PEF, gives the BRF's blocks and page numbers.
        let brf = try BrailleFileReader.read(
            copyOfFormatSample("brf/pride-and-prejudice-ch1-grade1.brf"), as: .brf)
        let pef = try BrailleFileReader.read(
            copyOfFormatSample("pef/pride-and-prejudice-ch1-grade1.pef"), as: .pef)
        XCTAssertEqual(BraillePageAnalyzer.structure(of: pef), BraillePageAnalyzer.structure(of: brf))
    }

    func testGrade2SampleIsOneParagraphOfThreeLines() throws {
        let pages = try sampleBRFPages("brf/grade2-short.brf")
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)

        XCTAssertEqual(structure.blocks.count, 1)
        guard case let .paragraph(text) = structure.blocks.first else {
            return XCTFail("expected one paragraph, got \(structure.blocks)")
        }
        // Words are single-spaced, and nothing is left at either end.
        XCTAssertFalse(text.hasPrefix(String(BrailleCells.blank)))
        XCTAssertFalse(text.hasSuffix(String(BrailleCells.blank)))
        XCTAssertFalse(text.contains(String(repeating: String(BrailleCells.blank), count: 2)))
        XCTAssertEqual(structure.pages.count, 1)
        XCTAssertEqual(structure.pages.first?.braillePageNumber, "⠼⠁")
    }

    func testGrade2SampleParagraphJoinsItsLinesWithBlankCells() throws {
        let pages = try sampleBRFPages("brf/grade2-short.brf")
        // The first three rows of the page are the paragraph's lines.
        guard let page = pages.first, page.count >= 3 else { return XCTFail("the sample has no rows") }
        let lines = Array(page[0..<3])
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        XCTAssertEqual(structure.blocks, [.paragraph(text: lines.joined(separator: String(BrailleCells.blank)))])
    }

    // MARK: Page numbers

    func testBraillePageNumberAfterThreeBlanksIsTakenAndTheTextKept() {
        // The last row is 19 cells: 14 of text, 3 blanks, ⠼⠁. It is the longest, so the width is 19.
        let structure = formattedStructure([row(2, "THIS IS TEXT"), rightAligned("#A", text: "SOME TEXT HERE", width: 19)])
        XCTAssertEqual(structure.pages.count, 1)
        XCTAssertEqual(structure.pages.first?.braillePageNumber, "⠼⠁")
        // The text left of the number stays a block (a row of indent 0 after a paragraph is a runover).
        XCTAssertEqual(structure.blocks, [paragraph("THIS IS TEXT SOME TEXT HERE")])
    }

    func testTwoBlanksBeforeTheNumberTakeNothing() {
        // 15 cells of text + 2 blanks + 2 of number = 19; the gap is only 2.
        let last = rightAligned("#A", text: "SOME TEXT HERES", width: 19)
        let structure = formattedStructure([row(2, "TEXT"), last])
        XCTAssertNil(structure.pages.first?.braillePageNumber)
        XCTAssertEqual(structure.blocks, [paragraph("TEXT SOME TEXT HERES #A")])
    }

    func testANumberThatDoesNotEndAtTheLineWidthIsNotTaken() {
        // Two pages are numbered at cell 24, which is the width; the third page's
        // footer ends at 20, so it is a row of text and not a number.
        let text = row(2, String(repeating: "X", count: 22))
        let pages = [[text, rightAligned("#A", width: 24)], [text, rightAligned("#B", width: 24)],
                     [text, rightAligned("#C", width: 20)]]
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        XCTAssertEqual(structure.pages.map(\.braillePageNumber), ["⠼⠁", "⠼⠃", nil])
    }

    func testOneOverlongRowDoesNotMoveThePageNumberColumn() {
        // Pages numbered at cell 40, and one row of 41 cells: the width is the
        // column the numbers stand in, so neither number is left in the text.
        let text = row(2, "A PARAGRAPH")
        let overlong = row(0, String(repeating: "X", count: 41))
        let pages = [[text, overlong, rightAligned("#A")], [row(0, "GOES ON"), rightAligned("#B")]]
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        XCTAssertEqual(structure.pages.map(\.braillePageNumber), ["⠼⠁", "⠼⠃"])
        XCTAssertEqual(structure.blocks, [paragraph("A PARAGRAPH " + String(repeating: "X", count: 41) + " GOES ON")])
    }

    func testTheWidthIsTheMostCommonNumberedLastRowAndTiesTakeTheLonger() {
        let text = row(2, "TEXT")
        // Two pages numbered at 30 and one at 40: the width is 30, so a row of
        // 40 cells is no footer, and the page numbered at 40 keeps its number in the text.
        let common = [[text, rightAligned("#A", width: 30)], [text, rightAligned("#B", width: 30)],
                      [text, rightAligned("#C", width: 40)]]
        XCTAssertEqual(BraillePageAnalyzer.structure(of: common, formatted: true).pages.map(\.braillePageNumber),
                       ["⠼⠁", "⠼⠃", nil])
        // One page each at 30 and 40: the tie goes to the longer, 40.
        let tie = [[text, rightAligned("#A", width: 30)], [text, rightAligned("#B", width: 40)]]
        XCTAssertEqual(BraillePageAnalyzer.structure(of: tie, formatted: true).pages.map(\.braillePageNumber),
                       [nil, "⠼⠃"])
    }

    func testPreliminaryAndContinuationPageNumbersAreTaken() {
        for (ascii, expected) in [("P#A", "⠏⠼⠁"), ("A#A", "⠁⠼⠁")] {
            let structure = formattedStructure([row(2, String(repeating: "X", count: 22)), rightAligned(ascii, width: 24)])
            XCTAssertEqual(structure.pages.first?.braillePageNumber, expected, ascii)
            XCTAssertEqual(structure.blocks.count, 1)
        }
    }

    func testANumberWordOfNineCellsIsNotTaken() {
        // "ABCDEFG#A" is 9 cells.
        let structure = formattedStructure([row(2, "TEXT"), rightAligned("ABCDEFG#A", width: 24)])
        XCTAssertNil(structure.pages.first?.braillePageNumber)
    }

    func testAnEightCellNumberWordIsTaken() {
        let structure = formattedStructure([row(2, "TEXT"), rightAligned("ABCDEF#A", width: 24)])
        XCTAssertEqual(structure.pages.first?.braillePageNumber, cells("ABCDEF#A"))
    }

    func testAPageWhoseLastRowIsTextIsLeftWhole() {
        let structure = formattedStructure([row(2, "FIRST LINE"), "", row(2, "LAST LINE OF THE PAGE")])
        XCTAssertNil(structure.pages.first?.braillePageNumber)
        XCTAssertNil(structure.pages.first?.printPageNumber)
        XCTAssertEqual(structure.blocks, [paragraph("FIRST LINE"), paragraph("LAST LINE OF THE PAGE")])
    }

    func testAFooterAloneOnItsRowDoesNotEndAParagraphThatContinuesOverThePage() {
        let page1 = [row(2, "A PARAGRAPH THAT"), rightAligned("#A")]
        let page2 = [row(0, "GOES ON"), rightAligned("#B")]
        let structure = BraillePageAnalyzer.structure(of: [page1, page2], formatted: true)
        XCTAssertEqual(structure.blocks, [paragraph("A PARAGRAPH THAT GOES ON")])
        XCTAssertEqual(structure.pages.map(\.braillePageNumber), ["⠼⠁", "⠼⠃"])
        XCTAssertEqual(structure.pages.map(\.firstBlockIndex), [0, 0])
    }

    func testEmptyRowsAfterTheBraillePageNumberDoNotEndAParagraph() {
        // A reader that splits a file at its line breaks leaves an empty piece after the last one.
        let page1 = [row(2, "A PARAGRAPH THAT"), rightAligned("#A"), "", cells("  ")]
        let page2 = [row(0, "GOES ON"), rightAligned("#B")]
        let structure = BraillePageAnalyzer.structure(of: [page1, page2], formatted: true)
        XCTAssertEqual(structure.blocks, [paragraph("A PARAGRAPH THAT GOES ON")])
    }

    /// The sample's bytes with every form feed replaced by `replacement`, read
    /// by the real reader and analyzed.
    private func structureOfSample(replacingFormFeedWith replacement: [UInt8]) throws -> BrailleStructure {
        var bytes: [UInt8] = []
        for byte in try sampleBytes("brf/pride-and-prejudice-ch1-grade1.brf") {
            if byte == 0x0C { bytes += replacement } else { bytes.append(byte) }
        }
        let pages = try BrailleFileReader.pages(fromASCII: Data(bytes), kind: .brf).pages
        return BraillePageAnalyzer.structure(of: pages, formatted: true)
    }

    func testABlankRowAtAPagesTopDoesNotEndAParagraphOverThePage() throws {
        // The sample ends page 1 with a line end; a form feed that is followed
        // by a line end, or sits on a line of its own, starts page 2 with a blank row.
        let original = try structureOfSample(replacingFormFeedWith: [0x0C])
        XCTAssertEqual(original.blocks.count, 14)
        for (label, replacement) in [("FF CR LF", [0x0C, 0x0D, 0x0A] as [UInt8]),
                                     ("FF LF", [0x0C, 0x0A]),
                                     ("FF CR", [0x0C, 0x0D]),
                                     ("FF on its own line", [0x0D, 0x0A, 0x0C, 0x0D, 0x0A])] {
            let structure = try structureOfSample(replacingFormFeedWith: replacement)
            XCTAssertEqual(structure.blocks, original.blocks, label)
            XCTAssertEqual(structure.pages.map(\.braillePageNumber), ["⠼⠁", "⠼⠃"], label)
            XCTAssertEqual(structure.pages.map(\.firstBlockIndex), [0, 8], label)
        }
    }

    func testBlankRowsAtAPagesTopAreDroppedBeforeItsFirstRowWithText() {
        // Two blank rows and a print page number alone on a row, then text.
        let page1 = [row(2, "A PARAGRAPH THAT"), rightAligned("#A")]
        let page2 = ["", cells("   "), rightAligned("#C"), "", row(0, "GOES ON"), "", row(2, "NEW"), rightAligned("#B")]
        let structure = BraillePageAnalyzer.structure(of: [page1, page2], formatted: true)
        XCTAssertEqual(structure.blocks, [paragraph("A PARAGRAPH THAT GOES ON"), paragraph("NEW")])
        XCTAssertEqual(structure.pages.map(\.firstBlockIndex), [0, 0])
        // The print page number was taken, and the blank row in the middle of the page still ends a paragraph.
        XCTAssertEqual(structure.pages.last?.printPageNumber, "⠼⠉")
    }

    /// A blank row at a page's foot cuts no sentence: a paragraph from cell 3 that stops within one, on a full row, goes on in
    /// cell 1 of the next page. So does one that stops on a short row where a print page ends, since the next begins on
    /// another braille page when its change line and a line of text have no room (Braille Formats 2016, §1.11.4).
    func testABlankRowAtAPagesFootCutsNoSentence() {
        /// The blocks of a page whose text ends in `last` above a blank row, and of a page that begins with `first`, beside
        /// the print page number `print` when there is one.
        func blocks(_ last: String, _ first: String, print: String = "") -> [BrailleBlock] {
            let pages = [
                [rightAligned(print.isEmpty ? "" : "#D", text: "  ONE"), row(2, last), "", rightAligned("#A")],
                [rightAligned(print, text: first), row(2, "NEW"), rightAligned("#B")],
            ]
            return BraillePageAnalyzer.structure(of: pages, formatted: true).blocks
        }
        let full = "A PARAGRAPH THAT FILLS ALL OF ITS ROW", short = "A SHORT END"
        for (last, print) in [(full, ""), (full, "A#D"), (short, "#E")] {
            XCTAssertEqual(blocks(last, "GOES ON", print: print), [paragraph("ONE"), paragraph(last + " GOES ON"), paragraph("NEW")], "\(last) \(print)")
        }
        // A sentence or an introduction that ends there, and a row with room for more in the middle of a print page.
        for (last, print) in [(full + "4", ""), (full + "3", ""), (short + "4", "#E"), (short + "3", "#E"), (short, ""), (short, "A#D")] {
            XCTAssertEqual(
                blocks(last, "GOES ON", print: print), [paragraph("ONE"), paragraph(last), paragraph("GOES ON"), paragraph("NEW")], "\(last) \(print)"
            )
        }
        // Paragraphs in block style are set apart by such rows.
        let inBlocks = [[row(0, "ONE4"), "", row(0, full), "", rightAligned("#A")], [row(0, "GOES ON"), "", row(0, "NEW"), rightAligned("#B")]]
        XCTAssertEqual(
            BraillePageAnalyzer.structure(of: inBlocks, formatted: true).blocks,
            [paragraph("ONE4"), paragraph(full), paragraph("GOES ON"), paragraph("NEW")]
        )
    }

    // MARK: Block-style paragraphs

    /// A book of block-style paragraphs (the reviewer's `block-style.brf`):
    /// each begins in cell 1 after a blank row, on two numbered pages. The
    /// fourth begins page 2, after the empty row that a form feed followed
    /// by a line end leaves at its top.
    private func blockStylePages() -> [[String]] {
        let blankRows = [String](repeating: "", count: 17)
        let page1 = [
            row(0, "FIRST BLOCK PARAGRAPH ENDS HERE4"), "", row(0, "SECOND BLOCK PARAGRAPH4"),
        ] + blankRows + [
            row(0, "THIRD BLOCK PARAGRAPH ENDS AT THE PAGE4"), row(0, "LAST LINE OF PAGE ONE4"), rightAligned("#A"),
        ]
        let page2 = ["", row(0, "FOURTH BLOCK PARAGRAPH4")] + [String](repeating: "", count: 22) + [rightAligned("#B")]
        return [page1, page2]
    }

    /// A blank row at the top of a page ends the paragraph before it when
    /// the book's paragraphs are set apart by blank rows, as the blank row
    /// before the second paragraph shows. Dropped, it joined the fourth to
    /// the third.
    func testABlankRowAtAPagesTopEndsABlockStyleParagraph() {
        let structure = BraillePageAnalyzer.structure(of: blockStylePages(), formatted: true)
        XCTAssertEqual(structure.blocks, [
            paragraph("FIRST BLOCK PARAGRAPH ENDS HERE4"),
            paragraph("SECOND BLOCK PARAGRAPH4"),
            paragraph("THIRD BLOCK PARAGRAPH ENDS AT THE PAGE4 LAST LINE OF PAGE ONE4"),
            paragraph("FOURTH BLOCK PARAGRAPH4"),
        ])
        XCTAssertEqual(structure.pages.map(\.firstBlockIndex), [0, 3])
    }

    /// Without that blank row at the top of page 2, the fourth paragraph's
    /// first row would go on the third: the style changes nothing else.
    func testABlockStyleParagraphThatGoesOnOverThePageStaysOne() {
        var pages = blockStylePages()
        XCTAssertEqual(pages.count, 2)
        guard pages.count == 2, pages[1].first == "" else { return XCTFail("page 2 should begin with a blank row") }
        pages[1].removeFirst()
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        XCTAssertEqual(structure.blocks.count, 3)
        XCTAssertEqual(structure.blocks.last,
                       paragraph("THIRD BLOCK PARAGRAPH ENDS AT THE PAGE4 LAST LINE OF PAGE ONE4 FOURTH BLOCK PARAGRAPH4"))
    }

    /// BANA's paragraphs outnumber the blocks, so their pages' blank top rows
    /// go: a book of paragraphs in cell 3, one of them (a runover that
    /// follows a blank row, as after a print page change) in cell 1.
    func testBlankRowsAtAPagesTopStillGoInABookOfParagraphsInCellThree() {
        let page1 = [row(2, "ONE"), "", row(2, "TWO"), "", row(0, "RUNOVER"), row(2, "A PARAGRAPH THAT"), rightAligned("#A")]
        let page2 = ["", row(0, "GOES ON"), rightAligned("#B")]
        let structure = BraillePageAnalyzer.structure(of: [page1, page2], formatted: true)
        XCTAssertEqual(structure.blocks, [
            paragraph("ONE"), paragraph("TWO"), paragraph("RUNOVER"), paragraph("A PARAGRAPH THAT GOES ON"),
        ])
    }

    // MARK: Print page numbers and change lines

    func testPrintPageNumberAtTheRightOfTheFirstRowIsTakenAndTheTextKept() {
        let first = rightAligned("#C", text: "  FIRST LINE", width: 40)
        let structure = formattedStructure([first, row(0, "SECOND"), rightAligned("#A")])
        XCTAssertEqual(structure.pages.first?.printPageNumber, "⠼⠉")
        XCTAssertEqual(structure.pages.first?.braillePageNumber, "⠼⠁")
        XCTAssertEqual(structure.blocks, [paragraph("FIRST LINE SECOND")])
    }

    func testASingleRowPageTakesOnlyTheBraillePageNumber() {
        let structure = formattedStructure([rightAligned("#A")])
        XCTAssertEqual(structure.pages.first?.braillePageNumber, "⠼⠁")
        XCTAssertNil(structure.pages.first?.printPageNumber)
        XCTAssertEqual(structure.blocks, [])
    }

    func testAPrintPageChangeLineInTheMiddleOfAParagraphIsTakenOut() {
        let structure = formattedStructure([
            row(2, "ONE TWO"), row(0, "THREE"), row(0, "------#CB"), row(0, "FOUR"), rightAligned("#A"),
        ])
        XCTAssertEqual(structure.blocks, [paragraph("ONE TWO THREE FOUR")])
        XCTAssertFalse(structure.blocks.first?.text.contains("⠤") ?? true)
        XCTAssertEqual(structure.pages.first?.printPageChanges, ["⠼⠉⠃"])
    }

    func testChangeLinesNeedThreeDashesAndNothingElse() {
        // Two dashes, or text after the number, make an ordinary row.
        let structure = formattedStructure([row(2, "ONE"), row(0, "--#C"), row(0, "---#C TEXT"), rightAligned("#A")])
        XCTAssertEqual(structure.pages.first?.printPageChanges, [])
        XCTAssertEqual(structure.blocks.count, 1)
    }

    func testAChangeLineAfterABlankRowDoesNotSeparateAnything() {
        let structure = formattedStructure([row(2, "ONE"), "", row(2, "TWO"), row(8, "---#E"), row(0, "TWO MORE"), rightAligned("#A")])
        XCTAssertEqual(structure.blocks, [paragraph("ONE"), paragraph("TWO TWO MORE")])
        XCTAssertEqual(structure.pages.first?.printPageChanges, [cells("#E")])
    }

    // MARK: Headings

    func testCellFiveAndCellSevenHeadingsFollowBlankRows() {
        let structure = formattedStructure([
            row(2, "ONE"), "", row(4, "HEAD TWO"), row(2, "UNDER TWO"), "", row(6, "HEAD THREE"), row(2, "UNDER THREE"),
            rightAligned("#A"),
        ])
        XCTAssertEqual(structure.blocks, [
            paragraph("ONE"),
            .heading(level: 2, text: cells("HEAD TWO")),
            paragraph("UNDER TWO"),
            .heading(level: 3, text: cells("HEAD THREE")),
            paragraph("UNDER THREE"),
        ])
    }

    func testCellFiveAndSevenHeadingsMayFollowEachOtherAndTakeSameIndentRows() {
        let structure = formattedStructure([
            row(4, "LONG HEADING"), row(4, "CONTINUED"), row(6, "SUB"), row(2, "TEXT"), rightAligned("#A"),
        ])
        XCTAssertEqual(structure.blocks, [
            .heading(level: 2, text: cells("LONG HEADING CONTINUED")),
            .heading(level: 3, text: cells("SUB")),
            paragraph("TEXT"),
        ])
    }

    func testACellFiveRowInTheMiddleOfAParagraphIsAParagraphNotAHeading() {
        let structure = formattedStructure([row(2, "PARA"), row(0, "RUNOVER"), row(4, "FIVE ROW"), row(0, "REST"), rightAligned("#A")])
        XCTAssertEqual(structure.blocks, [paragraph("PARA RUNOVER"), paragraph("FIVE ROW REST")])
    }

    func testTwoCenteredRowsBetweenBlankRowsAreOneLevelOneHeading() {
        let structure = formattedStructure([centered("BOOK"), centered("ONE"), "", row(2, "TEXT"), rightAligned("#A")])
        XCTAssertEqual(structure.blocks, [.heading(level: 1, text: cells("BOOK ONE")), paragraph("TEXT")])
    }

    func testACenteredRowWithTextRightAfterItIsAParagraph() {
        let structure = formattedStructure([centered("TITLE"), row(0, "TEXT"), rightAligned("#A")])
        XCTAssertEqual(structure.blocks, [paragraph("TITLE TEXT")])
    }

    func testACenteredRowAfterTextWithoutABlankRowIsNotAHeading() {
        let structure = formattedStructure([row(2, "TEXT"), centered("TITLE"), "", rightAligned("#A")])
        XCTAssertEqual(structure.blocks, [paragraph("TEXT"), paragraph("TITLE")])
    }

    func testACenteredHeadingAtThePageEndsWithThePage() {
        let page1 = [row(2, "TEXT"), "", centered("HEAD"), rightAligned("#A")]
        let page2 = [row(2, "NEXT"), rightAligned("#B")]
        let structure = BraillePageAnalyzer.structure(of: [page1, page2], formatted: true)
        XCTAssertEqual(structure.blocks, [paragraph("TEXT"), .heading(level: 1, text: cells("HEAD")), paragraph("NEXT")])
        XCTAssertEqual(structure.pages.map(\.firstBlockIndex), [0, 2])
    }

    // MARK: Long cell-5 and cell-7 headings

    /// A numbered 40-cell page: a paragraph, a blank row, `headingRows`, a
    /// blank row, a paragraph, and the page number at cell 40.
    private func pageWithHeading(_ headingRows: [String]) -> BrailleStructure {
        formattedStructure([row(2, "BEFORE"), ""] + headingRows + ["", row(2, "AFTER"), rightAligned("#A")])
    }

    /// The block after the first paragraph, of the page `pageWithHeading` makes
    /// (nil if the page has fewer blocks, so a test never indexes past the end).
    private func headingBlock(_ headingRows: [String]) -> BrailleBlock? {
        pageWithHeading(headingRows).blocks.dropFirst().first
    }

    /// `length` cells of one word.
    private func word(_ length: Int) -> String { String(repeating: "H", count: length) }

    /// A cell-5 heading of 1 to 36 cells is level 2, and a cell-7 heading of
    /// 1 to 34 is level 3, at 40 cells: the right margin does not matter.
    /// The lengths from 30 to 34 (cell 5) and 26 to 30 (cell 7) measured as
    /// centered, since their right margin is within a cell of the indent.
    func testCellFiveAndSevenHeadingsOfEveryLengthAreHeadings() {
        for (indent, level) in [(4, 2), (6, 3)] {
            for length in 1...(40 - indent) {
                let structure = pageWithHeading([row(indent, word(length))])
                XCTAssertEqual(structure.blocks, [
                    paragraph("BEFORE"), .heading(level: level, text: cells(word(length))), paragraph("AFTER"),
                ], "indent \(indent), \(length) cells")
            }
        }
    }

    /// The boundary lengths named, so a failure says where it breaks.
    func testTheLengthsThatMeasuredAsCenteredAreHeadings() {
        for length in 30...34 {
            XCTAssertEqual(headingBlock([row(4, word(length))]),
                           .heading(level: 2, text: cells(word(length))), "cell 5, \(length) cells")
        }
        for length in 26...30 {
            XCTAssertEqual(headingBlock([row(6, word(length))]),
                           .heading(level: 3, text: cells(word(length))), "cell 7, \(length) cells")
        }
    }

    /// A cell-5 heading wrapped to two rows is one heading, whether its first
    /// row reaches the right margin or measures as centered.
    func testAWrappedLongHeadingIsOneHeading() {
        for firstLength in [20, 31, 32, 33] {
            let structure = pageWithHeading([row(4, word(firstLength)), row(4, "SECOND")])
            XCTAssertEqual(structure.blocks, [
                paragraph("BEFORE"),
                .heading(level: 2, text: cells(word(firstLength) + " SECOND")),
                paragraph("AFTER"),
            ], "first row \(firstLength) cells")
        }
        let seven = pageWithHeading([row(6, word(28)), row(6, "SECOND")])
        XCTAssertEqual(seven.blocks.dropFirst().first, .heading(level: 3, text: cells(word(28) + " SECOND")))
    }

    /// A centered heading whose left margin is 4 or 6 cells is read as level
    /// 2 or 3: still a heading, its text whole. Centered rows of every other
    /// margin are still a level-1 heading.
    func testACenteredHeadingWithMarginFourOrSixIsALowerHeadingWithItsTextWhole() {
        // 40 - 31 = 9 and 40 - 32 = 8 give a margin of 4; 27 and 28, 6.
        XCTAssertEqual(headingBlock([centered(word(32))]), .heading(level: 2, text: cells(word(32))))
        XCTAssertEqual(headingBlock([centered(word(28))]), .heading(level: 3, text: cells(word(28))))
        // Margins 3, 5, 7: level 1.
        for length in [34, 30, 26] {
            XCTAssertEqual(headingBlock([centered(word(length))]),
                           .heading(level: 1, text: cells(word(length))), "\(length) cells")
        }
    }

    // MARK: Centered headings of several lines

    /// Every title of the sample `wrapped-titles.brf` (the chapter titles of
    /// Pride and Prejudice, wrapped at 34 cells, as BANA's margins of three
    /// cells allow) is one level-1 heading. A title's row may begin after 4 or 6
    /// blank cells, where a cell-5 or cell-7 heading begins, and Phase A read
    /// all of them whole; a reading that cut such a row off made 98 of the
    /// 233 titles headings of a lower level or paragraphs.
    func testEveryTitleOfTheWrappedTitlesSampleIsOneLevelOneHeading() throws {
        let file = try BrailleFileReader.read(copyOfFormatSample("brf/wrapped-titles.brf"), as: .brf)
        XCTAssertEqual(file.pageCount, 233)
        let blocks = BraillePageAnalyzer.structure(of: file).blocks
        // Each page: a paragraph, the title, a paragraph.
        XCTAssertEqual(blocks.count, 3 * 233)
        guard blocks.count == 3 * 233 else { return }
        let misread = (0..<233).filter { page in
            guard case .heading(level: 1, _) = blocks[3 * page + 1] else { return true }
            guard case .paragraph = blocks[3 * page], case .paragraph = blocks[3 * page + 2] else { return true }
            return false
        }
        XCTAssertEqual(misread, [], "pages (from 0) whose title did not read as one level-1 heading")
    }

    /// A title of two rows, the first with a left margin of 4 cells (the
    /// reviewer's `twoline-title.brf`), is one level-1 heading.
    func testATwoRowTitleWhoseFirstRowHasMarginFourIsOneLevelOneHeading() {
        let first = "PPPPPPP QQQQQQQQ RRRRRRRR SSSSSS"
        let second = "TTTTTTTTT UUUUUUUUUU"
        let structure = formattedStructure([
            row(2, "BEFORE"), "", row(4, first), row(10, second), "", row(2, "AFTER"), rightAligned("#A"),
        ])
        XCTAssertEqual(structure.blocks, [
            paragraph("BEFORE"), .heading(level: 1, text: cells(first + " " + second)), paragraph("AFTER"),
        ])
    }

    /// Centered rows of several margins, 4 and 6 among them, are one level-1
    /// heading, in whatever order the margins come.
    func testCenteredRowsOfMixedMarginsAreOneLevelOneHeading() {
        let rows = [(4, word(32)), (12, word(16)), (6, word(28)), (3, word(34)), (5, word(30))]
        let structure = formattedStructure(
            [row(2, "BEFORE"), ""] + rows.map { row($0.0, $0.1) } + ["", row(2, "AFTER"), rightAligned("#A")])
        XCTAssertEqual(structure.blocks, [
            paragraph("BEFORE"), .heading(level: 1, text: cells(rows.map(\.1).joined(separator: " "))), paragraph("AFTER"),
        ])
    }

    /// The lengths that M2 made level 2 at cell 5 (31 to 33 cells at 40) and
    /// level 3 at cell 7 (27 to 29) still read so, alone or wrapped to the
    /// same margin on a second row.
    func testRowsAllAtMarginFourOrSixStayACellFiveOrCellSevenHeading() {
        for (indent, level, lengths) in [(4, 2, 31...33), (6, 3, 27...29)] {
            for length in lengths {
                XCTAssertEqual(headingBlock([row(indent, word(length))]),
                               .heading(level: level, text: cells(word(length))), "margin \(indent), \(length) cells")
                XCTAssertEqual(headingBlock([row(indent, word(length)), row(indent, word(length))]),
                               .heading(level: level, text: cells(word(length) + " " + word(length))),
                               "margin \(indent), two rows of \(length) cells")
            }
        }
    }

    /// A run of centered rows that goes straight on into a row that is neither
    /// blank nor centered is no heading: its rows are paragraphs, as before.
    func testCenteredRowsThatGoOnIntoTextWithoutABlankRowAreNotAHeading() {
        let structure = formattedStructure([
            row(2, "BEFORE"), "", centered("AAAA"), centered("BBBBBB"), row(0, "RUNS ON"), "", rightAligned("#A"),
        ])
        XCTAssertEqual(structure.blocks, [paragraph("BEFORE"), paragraph("AAAA"), paragraph("BBBBBB RUNS ON")])
    }

    /// A long stretch of rows that all look centered (margins 4 and 6 in turn)
    /// and end in a row that does not is scanned once, not once for each row.
    func testALongStretchOfCenteredRowsWithoutAnEndIsReadInAReasonableTime() {
        let stretch = (0..<40_000).map { row($0 % 2 == 0 ? 4 : 6, word($0 % 2 == 0 ? 32 : 28)) }
        let page = [row(2, "BEFORE"), ""] + stretch + [row(2, "NOT CENTERED"), rightAligned("#A")]
        let structure = BraillePageAnalyzer.structure(of: [page], formatted: true)
        XCTAssertEqual(structure.blocks.first, paragraph("BEFORE"))
        // No heading run: each row is a cell-5 or cell-7 heading, and the last row a paragraph.
        XCTAssertEqual(structure.blocks.count, 1 + 40_000 + 1)
    }

    /// A word of `length` random cells from `generator`, none of them the
    /// number sign, so that no row can pass for a page number.
    private func randomWord(_ length: Int, using generator: inout SplitMix64) -> String {
        String(String.UnicodeScalarView((0..<length).map { _ -> Unicode.Scalar in
            var value: UInt32
            repeat { value = UInt32.random(in: 0x2801...0x283F, using: &generator) } while value == 0x283C
            return Unicode.Scalar(value) ?? "\u{2801}"
        }))
    }

    /// TextMouth's own centered headings read back whole at 18 to 23 cells,
    /// where a line of a heading may have a margin of 4 or 6 cells: as one
    /// level-1 heading, or as one of a lower level when every line has such
    /// a margin, but always with all their text, between paragraphs that
    /// read back as written. A reading that cut such a line off lost 60 to
    /// 74 of 400 random headings per width at 18 to 21 cells.
    func testCenteredHeadingsAtNarrowWidthsReadBackWithTheirWholeText() {
        var generator = SplitMix64(seed: 7)
        let blank = String(BrailleCells.blank)
        let paragraph = BrailleBlock.paragraph(
            text: (0..<30).map { _ in randomWord(5, using: &generator) }.joined(separator: blank))
        var misread: [String] = []
        for width in 18...23 {
            let format = BraillePageFormat(cellsPerLine: width, linesPerPage: 25, numbersPages: true)
            for index in 0..<200 {
                let heading = (0..<Int.random(in: 1...4, using: &generator)).map { _ in
                    randomWord(Int.random(in: 1...9, using: &generator), using: &generator)
                }.joined(separator: blank)
                let pages = BrailleLayout.pages(of: [paragraph, .heading(level: 1, text: heading), paragraph], format: format)
                let blocks = BraillePageAnalyzer.structure(of: pages, formatted: true).blocks
                if blocks.count == 3, blocks[0] == paragraph, blocks[2] == paragraph,
                   case let .heading(_, text) = blocks[1], text == heading { continue }
                misread.append("width \(width), heading \(index)")
            }
        }
        XCTAssertEqual(misread, [], "headings that did not read back whole between their paragraphs")
    }

    // MARK: Width

    func testTheWidthIsTheLongestRowOfTheFile() {
        // A row of 30 cells makes the width 30, so a row with 11 blanks each side is centered.
        let rows = [centered("EIGHTCHR", width: 30), "", row(2, String(repeating: "X", count: 28))]
        XCTAssertEqual(formattedStructure(rows).blocks.first, .heading(level: 1, text: cells("EIGHTCHR")))
        // Against a width of 40 the same row (11 left, 21 right) is no heading.
        let wider = rows + [row(0, String(repeating: "Y", count: 40))]
        XCTAssertEqual(formattedStructure(wider).blocks.first, paragraph("EIGHTCHR"))
    }

    /// A long book's width is the longest line that more than one page in
    /// twenty reaches: a stray line a cell or ten past the layout, on one
    /// page of 25, widens nothing, so the centered heading stays a heading
    /// (FMT56: a BARD volume of the review had one such line).
    func testAStrayLongLineOfALongBookDoesNotWidenIt() {
        var pages = [[centered("EIGHTCHR", width: 30), "", row(2, String(repeating: "X", count: 28))]]
        pages += (2...25).map { _ in [row(2, String(repeating: "X", count: 28))] }
        pages[2].append(row(0, String(repeating: "Y", count: 40)))
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        XCTAssertEqual(structure.blocks.first, .heading(level: 1, text: cells("EIGHTCHR")))
        // The strays left out are the top twentieth of the pages: none in a short book.
        XCTAssertEqual(BraillePageAnalyzer.measuredWidth(of: BrailleFilePages(kind: .brf, pages: pages)), 30)
        XCTAssertEqual(BraillePageAnalyzer.measuredWidth(of: BrailleFilePages(kind: .brf, pages: Array(pages[0..<19]))), 40)
        // With 20 pages one is a twentieth: it is left out too.
        XCTAssertEqual(BraillePageAnalyzer.measuredWidth(of: BrailleFilePages(kind: .brf, pages: Array(pages[0..<20]))), 30)
    }

    func testAFileOfShortRowsIsMeasuredAsEighteenCells() {
        // At 10 cells the row "    AB" would be centered (4 each side); held to 18 it is a cell-5 heading.
        let structure = formattedStructure([row(2, "ABCDEFGH"), "", row(4, "AB"), row(2, "TEXT")])
        XCTAssertEqual(structure.blocks, [paragraph("ABCDEFGH"), .heading(level: 2, text: cells("AB")), paragraph("TEXT")])
    }

    func testAFileOfVeryLongRowsIsMeasuredAsEightyCells() {
        // Held to 80, a row of 10 blanks and 60 cells is centered; at 90 it would not be.
        let structure = formattedStructure([
            centered(String(repeating: "H", count: 60), width: 80), "", row(2, String(repeating: "X", count: 88)),
        ])
        XCTAssertEqual(structure.blocks.first, .heading(level: 1, text: cells(String(repeating: "H", count: 60))))
        XCTAssertEqual(structure.blocks.count, 2)
    }

    // MARK: List items

    /// Text of exactly `length` cells (a length of 4, 9, 14, ... and so on,
    /// one less than a multiple of 5): words of four cells and single blanks.
    private func filler(_ length: Int) -> String {
        String(repeating: "WWWW ", count: (length + 1) / 5).dropLast().description
    }

    /// The row of a list item in `ascii` words, of `length` cells with
    /// `indent` blank cells before it.
    private func fillerRow(_ indent: Int, _ length: Int) -> String { row(indent, filler(length)) }

    /// A row of 39 cells followed by a word of four cannot be a line a layout
    /// filled: the word could not have fitted on it (39 + 1 + 4 > 40). So a
    /// row of cell 3 under a first row of cell 1 is its runover.
    func testARowThatCouldNotHaveFittedOnTheRowAboveIsAListItemsRunover() {
        let structure = formattedStructure([fillerRow(0, 39), row(2, "WWWW"), rightAligned("#A")])
        XCTAssertEqual(structure.blocks, [paragraph(filler(39) + " WWWW")])
    }

    /// A page number takes the end of its line, and three blank cells before
    /// it (Braille Formats 2016, §1.11.2 and §1.15.1g), so a word has less
    /// room on that line, at a page's foot and on its first line. An item had
    /// been two blocks there. A word that did have room still begins another.
    func testARowBesideAPageNumberHasLessRoom() {
        /// The blocks of an item that ends at `last` cells beside the number
        /// of page 1 and goes on at the top of page 2, beside that page's
        /// print number, with a word that its next line begins with.
        func blocks(last: Int) -> [BrailleBlock] {
            let page1 = [fillerRow(0, 39), rightAligned("#A", text: "  " + filler(last))]
            let page2 = [rightAligned("#BB", text: "  " + filler(29)), row(2, "WWWW END"), rightAligned("#B")]
            return BraillePageAnalyzer.structure(of: [page1, page2], formatted: true).blocks
        }
        // 40 cells less "#A" and three blanks are 35, and less "#BB" 34, too few for 31 cells, a blank, and 4 more.
        XCTAssertEqual(blocks(last: 29), [paragraph([filler(39), filler(29), filler(29), "WWWW END"].joined(separator: " "))])
        XCTAssertEqual(blocks(last: 24), [
            paragraph(filler(39) + " " + filler(24)), paragraph(filler(29)), paragraph("WWWW END"),
        ])
    }

    /// The row above the line of a new print page ends where that page did, so
    /// a row in the cell an item ran over in goes on it, though it could have
    /// fitted there. An item that begins there, or in cell 1, still begins.
    func testAPrintPagesLineInsideAnItemDoesNotEndIt() {
        let line = row(0, "------#CB")
        for runover in [2, 4] {
            let item = [fillerRow(0, 39), row(runover, "WWWW ONE"), line, row(runover, "TWO"), row(0, "THREE4"), rightAligned("#A")]
            XCTAssertEqual(formattedStructure(item).blocks, [paragraph(filler(39) + " WWWW ONE TWO"), paragraph("THREE4")], "\(runover)")
        }
        let numbered = [row(0, "#A4 " + filler(34)), row(2, "WWWWW END"), line, row(2, "#A4 INSIDE"), row(0, "#B4 SHORT"), line, row(0, "#C4 LAST")]
        XCTAssertEqual(formattedStructure(numbered + [rightAligned("#A")]).blocks, [
            item(1, "#A4 " + filler(34) + " WWWWW END"), item(2, "#A4 INSIDE"), item(1, "#B4 SHORT"), item(1, "#C4 LAST"),
        ])
    }

    /// The first part of a section begins two cells right of the section's title,
    /// where the title would run over. Its number tells it from that: "1.2" and
    /// "1.2.1" had been one paragraph, and each other row of the part another.
    func testASectionsFirstPartIsNoRunoverOfItsTitle() {
        for (number, part) in [("#A4B", "#A4B4A"), ("#A4", "#A4A4"), ("#A", "#A4A")] {
            let title = "\(number) " + filler(34)
            let rows = [row(0, title), row(2, "\(part) " + filler(29)), row(6, "WWWWWWWW END"), rightAligned("#A")]
            XCTAssertEqual(formattedStructure(rows).blocks.map(\.text), [cells(title), cells("\(part) " + filler(29) + " WWWWWWWW END")], part)
        }
        // Any other number may begin a row that the paragraph runs over into.
        for (number, word) in [("#A4", "#A4E"), ("#A4B", "#A4C4A"), ("#A4B", "#A4BJ"), ("AB", "#A4B")] {
            let title = "\(number) " + filler(34)
            let rows = [row(0, title), row(2, "\(word) MORE"), rightAligned("#A")]
            XCTAssertEqual(formattedStructure(rows).blocks.map(\.text), [cells(title + " \(word) MORE")], word)
        }
    }

    /// One that could have fitted is the first row of another block.
    func testARowThatCouldHaveFittedOnTheRowAboveBeginsAnotherBlock() {
        let structure = formattedStructure([row(0, "ITEM ONE"), row(2, "ITEM TWO"), rightAligned("#A")])
        XCTAssertEqual(structure.blocks, [paragraph("ITEM ONE"), paragraph("ITEM TWO")])
    }

    /// After a row that ends in a hyphen a word may be divided, so the row
    /// below goes on whatever its length.
    func testARowAfterAHyphenGoesOn() {
        let structure = formattedStructure([row(0, "ITEM-"), row(2, "TWO"), rightAligned("#A")])
        XCTAssertEqual(structure.blocks, [paragraph("ITEM- TWO")])
    }

    // MARK: Words divided between two rows (DR07)

    /// A row that ends in a word's hyphen and is followed by a row of its
    /// own block is a division, noted by the block and by the cell the next
    /// row begins at: in a paragraph, in a heading, and over a page break,
    /// where it is the cell the page begins at. A block that ends in a
    /// hyphen has none after it, nor does a row that ends in a dash.
    func testARowThatEndsInAHyphenIsADivisionOfItsBlock() {
        let structure = BraillePageAnalyzer.structure(of: [
            [centered("A LONG HEAD-"), centered("ING"), "", row(2, "ONE AB-"), row(0, "CD"), row(0, "TWO EF-"), rightAligned("#A")],
            [row(0, "GH THREE"), row(2, "FOUR IJ-"), row(2, "FIVE--"), row(0, "SIX,-"), row(0, "SEVEN"), rightAligned("#B")],
        ], formatted: true)
        XCTAssertEqual(structure.blocks, [
            .heading(level: 1, text: cells("A LONG HEAD- ING")), paragraph("ONE AB- CD TWO EF- GH THREE"),
            paragraph("FOUR IJ-"), paragraph("FIVE-- SIX,- SEVEN"),
        ])
        XCTAssertEqual(structure.divisions, [
            BrailleDivision(blockIndex: 0, cellOffset: 13), BrailleDivision(blockIndex: 1, cellOffset: 8),
            BrailleDivision(blockIndex: 1, cellOffset: 19),
        ])
        XCTAssertEqual(structure.pages.map(\.firstCellOffset), [0, 19])
    }

    /// In Unified English Braille ⠐ at a row's end divides a word or a number
    /// where the print has no space, and ⠐⠐ where it has one (Guidelines for
    /// Technical Material 2014, 17.2): the sign goes, and the next row goes on
    /// wherever it begins. In a number the space is the number's own, ⠐
    /// (Rules of Unified English Braille 2024, §6.10, its own examples here).
    func testARowThatEndsInAContinuationSignGoesOnInTheNext() {
        func text(_ first: String, _ second: String, indent: Int = 4) -> [BrailleBlock] {
            BraillePageAnalyzer.structure(of: [[row(2, first), row(indent, second)]], formatted: true, code: .unified).blocks
        }
        for (first, second, whole) in [
            ("at http3_/_/www4iceb4org_/\"", "ueb4html4", "at http3_/_/www4iceb4org_/ueb4html4"),
            ("c3_*program files_*abc\"\"", "corpora;n", "c3_*program files_*abc corpora;n"),
            ("#ajj1jjj1jjj1\"", "jjj1jjj^j,c4", "#ajj1jjj1jjj1jjj1jjj^j,c4"),
            ("#ajj\"jjj\"jjj\"\"", "jjj\"jjj^j,c4", "#ajj\"jjj\"jjj\"jjj\"jjj^j,c4"),
            // A letter after the space ends the number, and so does a word before it.
            ("add #aj\"\"", ";a", "add #aj ;a"), ("#ajk\"\"", "bad", "#ajk bad"),
            // ⠿ is "for" at an address's start, and no sign that is shown.
            ("=um4boat4org_/\"", "ropes", "=um4boat4org_/ropes"),
        ] {
            for indent in [0, 2, 3, 4, 7] {
                XCTAssertEqual(text(first.uppercased(), second.uppercased(), indent: indent), [paragraph(whole.uppercased())], "in cell \(indent + 1)")
            }
        }
        // A sign alone, or shown as a sign (§3.13), divides nothing.
        for shown in ["THE SIGN .=\"", "THE SIGN .=\"\"", "THE SIGN \""] {
            XCTAssertEqual(text(shown, "IS A CELL", indent: 0), [paragraph(shown + " IS A CELL")])
        }
    }

    /// In British braille ⠐ divides computer code where it has no space, and
    /// marks a line of verse that runs over between two words, after the
    /// hyphen of a divided one (British Braille 2004, 5.3.5, whose example
    /// this is, and 9.7.6).
    func testABritishContinuationSignDividesComputerCodeAndVerse() {
        func structure(_ first: String, _ second: String, _ code: EnglishBrailleCode?) -> BrailleStructure {
            BraillePageAnalyzer.structure(of: [[row(0, first), row(2, second)]], formatted: true, code: code)
        }
        let address = ",+HTTP3//WWW4W%4ORG/PUB/,WWW/TR/WD-", itsEnd = "XML-LANG-970331.HTML,+"
        XCTAssertEqual(structure(address + "\"", itsEnd, .british).blocks, [paragraph(address + itsEnd)])
        XCTAssertEqual(structure("AND SO !Y SAIL$\"", "AWAY", .british).blocks, [paragraph("AND SO !Y SAIL$ AWAY")])
        XCTAssertEqual(structure("SEE ,+A!B4UK,+ AND SAIL\"", "AWAY", .british).blocks, [paragraph("SEE ,+A!B4UK,+ AND SAIL AWAY")])
        // A line may break after a word that begins with ⠿; that sign before ⠐ alone shows ⠐.
        XCTAssertEqual(structure("AND SO !Y =GET\"", "X ALL", .british).blocks, [paragraph("AND SO !Y =GET X ALL")])
        XCTAssertEqual(structure("AND THE SIGN IS =\"", "ALONE", .british).blocks, [paragraph("AND THE SIGN IS =\" ALONE")])
        let divided = structure("AND SO !Y SAI-\"", "L$ AWAY", .british)
        XCTAssertEqual(divided.blocks, [paragraph("AND SO !Y SAI- L$ AWAY")])
        XCTAssertEqual(divided.divisions, [BrailleDivision(blockIndex: 0, cellOffset: 15)])
        // The cell is another thing in American braille and in other languages, and stays.
        for code in [EnglishBrailleCode.american, nil] {
            XCTAssertEqual(structure("AND SO !Y SAIL$\"", "AWAY", code).blocks, [paragraph("AND SO !Y SAIL$\" AWAY")])
        }
    }

    /// A page that begins in a word divided by a continuation sign begins at
    /// the word, since no page begins inside one.
    func testAPageThatBeginsAfterAContinuationSignBeginsAtTheWord() {
        let structure = BraillePageAnalyzer.structure(
            of: [[row(2, "AT WWW4\"")], [row(0, "ICEB4\"")], [row(0, "ORG NOW")], [row(0, "AND ON")]], formatted: true, code: .unified
        )
        XCTAssertEqual(structure.blocks, [paragraph("AT WWW4ICEB4ORG NOW AND ON")])
        XCTAssertEqual(structure.pages.map(\.firstCellOffset), [0, 3, 3, 20])
    }

    // MARK: Guide dots

    /// A row of a contents page: `title` from cell `indent + 1`, and `number`
    /// at the end of a line of 40 cells after guide dots, or after blanks
    /// where there is no room for two.
    private func entryRow(_ indent: Int, _ title: String, _ number: String) -> String {
        let gap = 40 - indent - title.count - number.count
        return row(indent, title + (gap < 4 ? String(repeating: " ", count: gap) : " " + String(repeating: "\"", count: gap - 2) + " ") + number)
    }

    /// Each entry of a contents page is an item with its page number, and the
    /// guide dots are gone (Braille Formats 2016, §2.10.7; English Braille
    /// American Edition, Rule III §15.b). A row without a page number ends six
    /// cells early, so the word after it could have fitted; an entry with no
    /// room for dots ends in the others' last cell.
    func testTheEntriesOfAContentsPageAreItems() {
        let rows = [
            row(0, ",*APT]"), entryRow(0, ",PREFACE ,TO ! ,F/ ,$I;N", "XVII"), entryRow(0, ",=E^W TO ! ,SECOND ,$I;N ( ? ,BOOK", "XVIII"),
            row(0, ",PREFACE TO ! ,?IRD ,$I;N ( !"), entryRow(2, ",BOOK", "XXIII"), row(0, ""), row(2, ",PR9CIPLES"),
        ]
        let items = [",PREFACE ,TO ! ,F/ ,$I;N XVII", ",=E^W TO ! ,SECOND ,$I;N ( ? ,BOOK XVIII", ",PREFACE TO ! ,?IRD ,$I;N ( ! ,BOOK XXIII"]
        for code in [EnglishBrailleCode.unified, .american] {
            XCTAssertEqual(
                BraillePageAnalyzer.structure(of: [rows], formatted: true, code: code).blocks,
                [paragraph(",*APT]")] + items.map { .listItem(depth: 1, text: cells($0)) } + [paragraph(",PR9CIPLES")]
            )
        }
    }

    /// Entries inside others begin two cells further in, and all of them run
    /// over in one cell (§2.10.6b), over a page as well; the dots may have a
    /// row of their own.
    func testTheEntriesOfANestedContentsPageAreItemsOfTheirDepth() {
        let structure = BraillePageAnalyzer.structure(of: [[
            row(0, ",SEC;N #A ,BASIC ,PR9CIPLES &"), entryRow(4, ",G5]AL ,=MATS", "#A#A"),
            entryRow(2, "#A4A ,FUNDA;TALS", "#A#A"), row(2, "#A4B ,TE*NICAL & ,SPECIALIZ$"), entryRow(4, ",MAT]IALS", "#A#C"),
        ], [
            row(2, "#A4C ,9TRODUC;N"), row(1, String(repeating: "\"", count: 34) + " #A#D"), entryRow(0, ",SEC;N #B", "#B#A"),
        ]], formatted: true, code: .unified)
        XCTAssertEqual(structure.blocks, [
            .listItem(depth: 1, text: cells(",SEC;N #A ,BASIC ,PR9CIPLES & ,G5]AL ,=MATS #A#A")),
            .listItem(depth: 2, text: cells("#A4A ,FUNDA;TALS #A#A")),
            .listItem(depth: 2, text: cells("#A4B ,TE*NICAL & ,SPECIALIZ$ ,MAT]IALS #A#C")),
            .listItem(depth: 2, text: cells("#A4C ,9TRODUC;N #A#D")), .listItem(depth: 1, text: cells(",SEC;N #B #B#A")),
        ])
    }

    /// Guide dots lead over the gap to a column too (Rules of Unified English
    /// Braille 2024, §16.5.1). Dots within a sentence are a blank to fill in,
    /// and dots alone on a row lead nowhere; both stay, and so does all of it
    /// in another language, where ⠐⠐⠐ is an ellipsis in Chinese.
    func testGuideDotsAreLeftOutWhereTheyLeadOverAGap() {
        func text(_ ascii: String, _ code: EnglishBrailleCode? = .unified) -> [BrailleBlock] {
            BraillePageAnalyzer.structure(of: [[cells(ascii)]], formatted: true, code: code).blocks
        }
        XCTAssertEqual(text("AWAKE \"\"\"  AWOKE   AWOK5"), [paragraph("AWAKE AWOKE AWOK5")])
        XCTAssertEqual(text("LI?IUM \"\"  ,LI \"\"  #C"), [paragraph("LI?IUM ,LI #C")])
        XCTAssertEqual(text("  \"\"\"\"\"\" ,,ANGLO-"), [paragraph(",,ANGLO-")])
        XCTAssertEqual(text(",MON\"D  \"\"\"\"\"\""), [paragraph(",MON\"D")])
        XCTAssertEqual(text(",X IS \"\"\" O'CLOCK4 ,COME"), [paragraph(",X IS \"\"\" O'CLOCK4 ,COME")])
        XCTAssertEqual(text("\"\"\""), [paragraph("\"\"\"")])
        // *British Braille* (2004) has no guide dots either.
        for code in [EnglishBrailleCode.british, nil] {
            XCTAssertEqual(text("AWAKE \"\"\"  AWOKE", code), [paragraph("AWAKE \"\"\" AWOKE")])
        }
        // A word after dots is no page number, and ends no entry: the paragraph goes on.
        let blank = [row(2, ",! KEY ( ! LAMP ROOM IS \"\"\" ="), row(0, "! BOYS4")]
        XCTAssertEqual(
            BraillePageAnalyzer.structure(of: [blank], formatted: true, code: .unified).blocks, [paragraph(",! KEY ( ! LAMP ROOM IS = ! BOYS4")]
        )
    }

    /// A row with guide dots is no heading, centered or in cell 5 or 7, after a blank row either: it is an entry, or a row of a
    /// table. Such a heading kept the dots, each read as "\5/".
    func testARowWithGuideDotsIsNoHeading() {
        let rows = [
            (entryRow(4, ",MAT]IALS", "#A#C"), ",MAT]IALS #A#C"), (entryRow(4, "AWAKE", "AWOKE"), "AWAKE AWOKE"), (entryRow(6, "AWAKE", "AWOKE"), "AWAKE AWOKE"),
            (row(10, "AWAKE  \"\"\"\"\"\"  AWOKE"), "AWAKE AWOKE"),
        ]
        for (row, text) in rows {
            let page = [cells(",A LI/3"), "", row, "", rightAligned("#A")]
            let blocks = BraillePageAnalyzer.structure(of: [page], formatted: true, code: .unified).blocks
            XCTAssertEqual(blocks.map(\.text), [cells(",A LI/3"), cells(text)])
            for case .heading in blocks { XCTFail("\(text) is a heading") }
        }
    }

    // MARK: Paragraphs set in from the left

    /// Two sentences and a bit, whose rows are laid out by `setIn(_:first:margin:)`.
    private let setInText = "! LETT] WAS LEFT TO ! BOYS1 :O KEPT X 9 ! BOX UNDER ! /AIRS UNTIL NOBODY EV] ASK$ = X4 ,X WAS N A GD YE>4"

    /// `text` in rows as full as 40 cells let them be, its first row after
    /// `first` blank cells and the others after `margin`.
    private func setIn(_ text: String, first: Int, margin: Int) -> [String] {
        var rows = [String(repeating: " ", count: first)]
        for word in text.split(separator: " ") {
            let isEmpty = rows[rows.count - 1].allSatisfy { $0 == " " }
            if !isEmpty, rows[rows.count - 1].count + 1 + word.count > 40 { rows.append(String(repeating: " ", count: margin) + word); continue }
            rows[rows.count - 1] += (isEmpty ? "" : " ") + word
        }
        return rows.map(cells)
    }

    /// A paragraph set in from the left is one paragraph: blocked at its
    /// margin, or with its first row two cells further in (Braille Formats
    /// 2016, §9.2.2.d), as a transcriber's note is, "7-5" (§3.1.4). It was a
    /// paragraph for each row, or a heading in cells 5 and 7.
    func testAParagraphSetInFromTheLeftIsOneParagraph() {
        let before = row(2, ",! BOYS WROTE BACK AT ONCE4")
        let after = [row(2, ",NOBODY ANSW]$4"), "", rightAligned("#A")]
        let first = paragraph(",! BOYS WROTE BACK AT ONCE4"), last = paragraph(",NOBODY ANSW]$4")
        for margin in [2, 3, 4, 6, 8] {
            for start in [margin, margin + 2] {
                XCTAssertEqual(
                    formattedStructure([before, ""] + setIn(setInText, first: start, margin: margin) + [""] + after).blocks,
                    [first, paragraph(setInText), last], "cells \(start + 1)-\(margin + 1)"
                )
            }
        }
        // A blank row of as many blanks as the margin is a blank row still, at a book's start too.
        for blankRow in ["", cells("    ")] {
            XCTAssertEqual(
                formattedStructure([blankRow] + setIn(setInText, first: 6, margin: 4) + [""] + after).blocks, [paragraph(setInText), last]
            )
        }
        // A note stands right between two paragraphs, and may have two rows.
        let note = "@.<,! LETT] IS %[N ON ! NEXT PAGE 9 BRL4@.>"
        XCTAssertEqual(setIn(note, first: 6, margin: 4).count, 2)
        XCTAssertEqual(formattedStructure([before] + setIn(note, first: 6, margin: 4) + after).blocks, [first, paragraph(note), last])
    }

    /// A transcriber's note between the speeches of a play leaves the speeches
    /// apart: each is an item in cell 1 that runs over in cell 3.
    func testASetInParagraphIsNoItemOfTheListAroundIt() {
        let speeches = [",WOMAN ,MY P>5TS GET 9TO T[N NEXT WEEK1 S ,I NE$ YR HELP", ",E?AN ,SUP]B4", ",WOMAN ,GD4"]
        let rows = setIn(speeches[0], first: 0, margin: 2) + speeches.dropFirst().map(cells)
        let structure = formattedStructure([row(2, ",S X 2GAN4")] + setIn(setInText, first: 6, margin: 4) + rows + ["", rightAligned("#A")])
        XCTAssertEqual(structure.blocks, [paragraph(",S X 2GAN4"), paragraph(setInText)] + speeches.map(paragraph))
    }

    /// The number of a section in the middle of a page's last line, as BANA's
    /// own books have it, takes nothing from the next page, whose first row is
    /// a title in cell 1. One that ends in full and goes on there still does.
    func testALastLineSetInBesideThePageNumberTakesNoTitleFromTheNextPage() {
        /// The blocks of a page whose last line has `foot` in it, and a page that begins with `top`.
        func blocks(foot: String, top: String) -> [BrailleBlock] {
            let first = setIn(setInText, first: 6, margin: 4) + [rightAligned("#AE", text: foot)]
            let second = [row(0, top), row(2, ",USE ! PROSE PLAY =MAT4"), rightAligned("#AF")]
            return BraillePageAnalyzer.structure(of: [first, second], formatted: true).blocks
        }
        let foot = "#AD4H4B", title = "#AD4I ,9T]VIEWS", blank = String(repeating: " ", count: 16), long = "! ROPES ( ! PI] &"
        XCTAssertEqual(blocks(foot: blank + foot, top: title), [paragraph(setInText), paragraph(foot), paragraph(title), paragraph(",USE ! PROSE PLAY =MAT4")])
        XCTAssertEqual(blocks(foot: blank + long, top: "LADD]S"), [paragraph(setInText), paragraph(long + " LADD]S"), paragraph(",USE ! PROSE PLAY =MAT4")])
    }

    /// It goes on over a page, whose first row then goes on the paragraph.
    func testAParagraphSetInFromTheLeftGoesOnOverAPage() {
        let text = setInText + " " + setInText, rows = setIn(text, first: 4, margin: 4)
        for cut in 3..<rows.count {
            let structure = BraillePageAnalyzer.structure(
                of: [[row(2, ",! BOYS WROTE BACK4"), ""] + rows.prefix(cut), rows.suffix(from: cut) + ["", row(2, ",S4")]], formatted: true
            )
            XCTAssertEqual(structure.blocks, [paragraph(",! BOYS WROTE BACK4"), paragraph(text), paragraph(",S4")], "after \(cut) rows")
            XCTAssertEqual(structure.pages.last?.firstBlockIndex, 1)
        }
    }

    /// Rows of one indent that are not one paragraph stay what they were:
    /// paragraphs of one row that each end a sentence, as talk does, though
    /// each is full; rows with room for the next one's first word; and a long
    /// heading in cell 5, with its text below it. So do an index's items with
    /// smaller ones, rows with columns, and a page's running head. Rows
    /// without end that are none are looked over once, not once for each.
    func testRowsOfOneIndentThatAreNoParagraphStayApart() {
        let talk = ["8,WE LEFT ! ROPES ON ! PI] LA/ NI<T40", "8,!N :O TOOK !M1 AND :]E >E !Y N[80", "8,ASK ! BOYS40"]
        XCTAssertEqual(formattedStructure([row(0, ",S X 2GAN4"), ""] + talk.map { row(2, $0) }).blocks, [paragraph(",S X 2GAN4")] + talk.map(paragraph))
        let short = ["! LI<T", "! KEY ( ! DOOR 2L ! LAMP ROOM /AIR", "! ROPES"]
        XCTAssertEqual(formattedStructure([row(0, ",S X 2GAN4"), ""] + short.map { row(2, $0) }).blocks, [paragraph(",S X 2GAN4")] + short.map(paragraph))
        // Two full rows, a short one, and another of their indent.
        let run = setIn(setInText, first: 2, margin: 2) + [row(2, "! ROPES")]
        XCTAssertEqual(formattedStructure([row(0, ",S X 2GAN4"), ""] + run + ["", rightAligned("#A")]).blocks.count, 1 + run.count)
        let heading = setIn(setInText, first: 4, margin: 4)
        XCTAssertEqual(
            formattedStructure([row(0, ",S X 2GAN4"), ""] + heading + [row(2, ",NOBODY ANSW]$4")]).blocks,
            [paragraph(",S X 2GAN4"), .heading(level: 2, text: cells(setInText)), paragraph(",NOBODY ANSW]$4")]
        )
        // Three rows in cell 5 are a heading still where a blank row ends them and no sentence does.
        let title = String(setInText.dropLast())
        XCTAssertEqual(
            formattedStructure([row(0, ",S X 2GAN4"), ""] + setIn(title, first: 4, margin: 4) + ["", row(2, ",NOBODY ANSW]$4")]).blocks,
            [paragraph(",S X 2GAN4"), .heading(level: 2, text: cells(title)), paragraph(",NOBODY ANSW]$4")]
        )
        // Two rows with text right below them, and rows one cell in, which is no margin of a layout.
        let two = ["! LETT] WAS LEFT TO ! BOYS1 :O KEPT X", "9 ! BOX UNDER ! /AIRS"]
        XCTAssertEqual(
            formattedStructure([row(0, ",S X 2GAN4"), ""] + two.map { row(2, $0) } + [row(0, ",NOBODY ANSW]$4")]).blocks,
            [paragraph(",S X 2GAN4"), paragraph(two[0]), paragraph(two[1] + " ,NOBODY ANSW]$4")]
        )
        let inCellTwo = setIn(setInText, first: 1, margin: 1)
        XCTAssertEqual(formattedStructure([row(0, ",S X 2GAN4"), ""] + inCellTwo + ["", rightAligned("#A")]).blocks.count, 1 + inCellTwo.count)
        /// The text of each block of a page with `rows` between blank rows.
        func texts(_ rows: [String]) -> [String] {
            formattedStructure([row(0, ",S X 2GAN4"), ""] + rows + ["", rightAligned("#A")]).blocks.map(\.text)
        }
        let item = "SEQU;E (1 #H1D1A1 & SIGNS1 #C1C1 9", end = "CAPITAL LRS1 #H1D1B1 & SIGNS"
        XCTAssertEqual(texts([row(4, item), row(6, end), row(4, item), row(6, end)]).filter { $0.contains(cells(end + " " + item)) }, [])
        for fill in ["          ", " -------- "] {
            let entry = "SIGNS ( ! /&>D BRL CODE" + fill + "#AI"
            XCTAssertFalse(texts([row(2, entry), row(2, entry), row(2, entry)]).contains { $0.contains(cells(entry + " " + entry)) }, fill)
        }
        let runningHead = "#AB1F4 ,MISCELLANE\\S NOT,N"
        let pages = [
            [row(2, ",S X 2GAN4"), rightAligned("#A")],
            [rightAligned("#GA", text: "      " + runningHead), row(4, "SEQU;ES 9 A TABLE"), "", rightAligned("#B")],
        ]
        XCTAssertEqual(BraillePageAnalyzer.structure(of: pages, formatted: true).blocks, [
            paragraph(",S X 2GAN4"), .heading(level: 3, text: cells(runningHead)), .heading(level: 2, text: cells("SEQU;ES 9 A TABLE")),
        ])
        let stretch = Array(repeating: row(4, word(36)), count: 40_000)
        XCTAssertEqual(formattedStructure([row(0, ",S X 2GAN4"), ""] + stretch + [row(4, "END1"), row(4, "END1")]).blocks.first, paragraph(",S X 2GAN4"))
    }

    /// In a book of several volumes a division's block is counted from the
    /// book's first, not from its volume's.
    func testTheDivisionsOfALaterVolumeAreInTheBooksBlocks() throws {
        let volume = [[row(2, "ONE"), row(2, "TWO AB-"), row(0, "CD"), rightAligned("#A")]]
        let structure = BraillePageAnalyzer.structure(of: try volumesBook([volume, volume]))
        XCTAssertEqual(structure.blocks.count, 4)
        XCTAssertEqual(structure.divisions, [
            BrailleDivision(blockIndex: 1, cellOffset: 8), BrailleDivision(blockIndex: 3, cellOffset: 8),
        ])
    }

    /// A BRL's rows are whole paragraphs, so none goes on into the next.
    func testABRLHasNoDivisions() {
        let structure = BraillePageAnalyzer.structure(of: [[row(0, "ONE AB-"), row(0, "CD")]], formatted: false)
        XCTAssertEqual(structure.blocks, [paragraph("ONE AB-"), paragraph("CD")])
        XCTAssertEqual(structure.divisions, [])
    }

    /// A list item of `depth` that holds the ASCII braille `text`.
    private func item(_ depth: Int, _ text: String) -> BrailleBlock { .listItem(depth: depth, text: cells(text)) }

    /// Items in cell 1 that run over in cell 3 are the items of a list: a row
    /// in cell 1 after an item's runover is the next item, not a runover.
    func testItemsInCellOneThatRunOverInCellThreeAreAList() {
        let structure = formattedStructure([
            fillerRow(0, 39), row(2, "FIRST END"), fillerRow(0, 39), row(2, "SECOND END"), rightAligned("#A"),
        ])
        XCTAssertEqual(structure.blocks, [item(1, filler(39) + " FIRST END"), item(1, filler(39) + " SECOND END")])
    }

    /// Verse has a list's margins (Braille Formats 2016, §13.3), so items with
    /// no mark of their own are a list only when none of them ends in
    /// punctuation (DR08): here the second line does, in each mark in turn.
    func testLinesThatEndInPunctuationStayParagraphs() {
        for mark in ["1", "'", "2", "3", "6", "-", "8", "4", "0"] {
            let structure = formattedStructure([
                fillerRow(0, 39), row(2, "FIRST END"), fillerRow(0, 39), row(2, "SECOND END" + mark), rightAligned("#A"),
            ])
            XCTAssertEqual(structure.blocks, [
                paragraph(filler(39) + " FIRST END"), paragraph(filler(39) + " SECOND END" + mark),
            ], mark)
        }
    }

    /// Items that begin with a number or a bullet are a list whatever they
    /// end in, in each code's parentheses. A number with nothing after it,
    /// and a mark on only one of the items, say nothing.
    func testItemsWithNumbersOrBulletsAreAListWhateverTheyEndIn() {
        /// Two items that begin with `first` and `second`, each a full row
        /// and a runover that ends in a period.
        func rows(_ first: String, _ second: String) -> [String] {
            [first, second].flatMap { [row(0, $0 + " " + filler(34)), row(2, "WWWWWW END4")] } + [rightAligned("#A")]
        }
        func texts(_ first: String, _ second: String) -> [String] {
            [first, second].map { $0 + " " + filler(34) + " WWWWWW END4" }
        }
        for (first, second) in [("#A4", "#B4"), ("_4", "_4"), ("#I7", "#AJ7"), ("7#A7", "7#B7"), ("#A\">", "#B\">"),
                                ("\"<#A\">", "\"<#B\">")] {
            XCTAssertEqual(formattedStructure(rows(first, second)).blocks, texts(first, second).map { item(1, $0) }, first)
        }
        for (first, second) in [("#A", "#B"), ("#A4", "WW"), ("#4", "#4"), ("#A4B", "#B4B")] {
            XCTAssertEqual(formattedStructure(rows(first, second)).blocks, texts(first, second).map(paragraph), first)
        }
    }

    /// Items of one row after one that ran over are items too, in cell 1 and
    /// further in, as each could have fitted on the row above it (DR08).
    /// Before one that runs over nothing tells them from a paragraph's rows.
    func testShortItemsAfterOneThatRanOverAreItems() {
        let long = [fillerRow(0, 39), row(2, "FIRST END")]
        let short = [row(0, "TWO"), row(0, "THREE"), row(2, "INSIDE"), row(0, "FOUR")]
        XCTAssertEqual(formattedStructure(long + short + [rightAligned("#A")]).blocks, [
            item(1, filler(39) + " FIRST END"), item(1, "TWO"), item(1, "THREE"), item(2, "INSIDE"), item(1, "FOUR"),
        ])
        XCTAssertEqual(formattedStructure(short + [rightAligned("#A")]).blocks, [paragraph("TWO THREE"), paragraph("INSIDE FOUR")])
    }

    /// Numbered items of one row each are a list's items too, with the items
    /// of lists inside them, also after a row that fills its line (DR08). A
    /// paragraph that begins with a number goes on over a row that begins with
    /// any but the next, as a sentence may end in one, and one in cell 3 over
    /// the next as well; and lines of verse under a numbered one go on.
    func testNumberedItemsOfOneRowAreItems() {
        let items = [(1, "#A4 APPLES4"), (1, "#B4 PEARS4"), (2, "#A7 GREEN4"), (3, "SOUR4"), (2, "#B7 RED4"), (1, "#C4 PLUMS4")]
        XCTAssertEqual(formattedStructure(items.map { row(2 * $0.0 - 2, $0.1) } + [rightAligned("#D")]).blocks,
                       items.map { item($0.0, $0.1) })
        XCTAssertEqual(formattedStructure([row(0, "#A4 " + filler(34)), row(0, "#B4 WWWW"), rightAligned("#A")]).blocks,
                       [item(1, "#A4 " + filler(34)), item(1, "#B4 WWWW")])
        for (indent, next) in [(0, "#D4"), (2, "#D4"), (2, "#B4")] {
            XCTAssertEqual(formattedStructure([row(indent, "#A4 AS 9 DOT"), row(0, next + " ,!N"), rightAligned("#A")]).blocks,
                           [paragraph("#A4 AS 9 DOT " + next + " ,!N")])
        }
        XCTAssertEqual(formattedStructure([row(0, "_4 APPLES"), row(0, "_4 PEARS"), rightAligned("#A")]).blocks,
                       [item(1, "_4 APPLES"), item(1, "_4 PEARS")])
        XCTAssertEqual(formattedStructure([row(0, "#A4 A LINE1"), row(0, "ANOTHER4"), rightAligned("#A")]).blocks,
                       [paragraph("#A4 A LINE1 ANOTHER4")])
    }

    /// What is laid out as a list is not one paragraph more: a paragraph that
    /// runs over in cell 1 in the same stretch, a single item, rows none of
    /// which runs over, and an item two levels under the one before it all
    /// leave the stretch paragraphs (DR08). A blank row between two stretches
    /// lets the first be a list on its own.
    func testAStretchWithAnyOtherMarginsStaysParagraphs() {
        let list = [fillerRow(0, 39), row(2, "FIRST END"), fillerRow(0, 39), row(2, "SECOND END")]
        let items = [filler(39) + " FIRST END", filler(39) + " SECOND END"]
        let text = [fillerRow(2, 34), row(0, "WWWW MORE")]
        XCTAssertEqual(formattedStructure(list + text + [rightAligned("#A")]).blocks,
                       (items + [filler(34) + " WWWW MORE"]).map(paragraph))
        XCTAssertEqual(formattedStructure(list + [""] + text + [rightAligned("#A")]).blocks,
                       items.map { item(1, $0) } + [paragraph(filler(34) + " WWWW MORE")])
        XCTAssertEqual(formattedStructure(Array(list.prefix(2)) + [rightAligned("#A")]).blocks, [paragraph(items[0])])
        XCTAssertEqual(formattedStructure([row(0, "ONE"), row(2, "TWO"), row(4, "THREE"), rightAligned("#A")]).blocks,
                       ["ONE", "TWO", "THREE"].map(paragraph))
        XCTAssertEqual(formattedStructure(list + [row(4, "DEEP"), rightAligned("#A")]).blocks, (items + ["DEEP"]).map(paragraph))
    }

    /// In a transcriber's list with lists inside it, every item runs over two
    /// cells right of where the deepest begins, whatever its own depth (Braille
    /// Formats 2016, §8.5.1b). Each row of such an item had been a paragraph.
    /// Items that run over in no such cell stay paragraphs, each of them whole.
    func testTheItemsOfANestedListRunOverInOneCell() {
        for deepest in 2...4 {
            let depths = Array(1...deepest) + [1]
            let runover = row(2 * deepest, "WWWWWW END")
            func rows(_ runover: String) -> [String] { depths.flatMap { [fillerRow(2 * $0 - 2, 34), runover] } + [rightAligned("#A")] }
            XCTAssertEqual(formattedStructure(rows(runover)).blocks, depths.map { item($0, filler(34) + " WWWWWW END") }, "\(deepest) levels")
            // Without the deepest item, nothing says why the others run over there.
            let shallow = [fillerRow(0, 34), runover, fillerRow(0, 34), runover, rightAligned("#A")]
            XCTAssertEqual(formattedStructure(shallow).blocks, [paragraph(filler(34) + " WWWWWW END"), paragraph(filler(34) + " WWWWWW END")])
        }
        let short = [fillerRow(0, 34), row(4, "WWWWWW END"), row(0, "TWO"), row(2, "INSIDE"), row(0, "THREE"), rightAligned("#A")]
        XCTAssertEqual(formattedStructure(short).blocks, [
            item(1, filler(34) + " WWWWWW END"), item(1, "TWO"), item(2, "INSIDE"), item(1, "THREE"),
        ])
        // Runovers in two cells are the export's or none.
        let mixed = [fillerRow(0, 34), row(4, "WWWWWW END"), fillerRow(0, 34), row(2, "WWWWWW END"), row(2, "INSIDE"), rightAligned("#A")]
        XCTAssertEqual(formattedStructure(mixed).blocks, [
            paragraph(filler(34) + " WWWWWW END"), paragraph(filler(34) + " WWWWWW END"), paragraph("INSIDE"),
        ])
    }

    /// Such an item's first runover at a page's top goes on it, as the items
    /// before it ran over in that cell. It is no heading in cell 5.
    func testANestedListsRunoverAtAPagesTopIsNotAHeading() {
        let page1 = [fillerRow(0, 34), row(4, "WWWWWW END"), fillerRow(2, 34), row(4, "WWWWWW END"), fillerRow(0, 39), rightAligned("#A")]
        let page2 = [row(4, "WWWWWW END"), row(2, "INSIDE"), rightAligned("#B")]
        XCTAssertEqual(BraillePageAnalyzer.structure(of: [page1, page2], formatted: true).blocks, [
            item(1, filler(34) + " WWWWWW END"), item(2, filler(34) + " WWWWWW END"), item(1, filler(39) + " WWWWWW END"), item(2, "INSIDE"),
        ])
    }

    /// A list of short items goes on over a page, whose top begins with one
    /// in cell 1 (DR08). A paragraph in block style there, which runs over in
    /// cell 1 too, ends the list on the page before it.
    func testAListOfShortItemsGoesOnOverAPage() {
        let page = [fillerRow(0, 39), row(2, "FIRST END"), row(0, "TWO"), rightAligned("#A")]
        let items = [item(1, filler(39) + " FIRST END"), item(1, "TWO")]
        func blocks(next: [String]) -> [BrailleBlock] {
            BraillePageAnalyzer.structure(of: [page, next + [rightAligned("#B")]], formatted: true).blocks
        }
        XCTAssertEqual(blocks(next: [row(0, "THREE"), row(0, "FOUR"), row(2, "INSIDE")]),
                       items + [item(1, "THREE"), item(1, "FOUR"), item(2, "INSIDE")])
        XCTAssertEqual(blocks(next: [fillerRow(0, 39), row(0, "WWWW MORE")]), items + [paragraph(filler(39) + " WWWW MORE")])
    }

    /// A page's top shows no blank row, so a paragraph there ends the list on
    /// the page before it (DR08): one that runs over in cell 1, and one of a
    /// single row in cell 3, as a nested item's may be too. With a mark, or
    /// a runover of its own, that row is the nested item's.
    func testAParagraphAtAPagesTopIsNoItemOfTheListBeforeIt() {
        let page = [row(0, "#A4 " + filler(34)), row(2, "WWWWWW END4"), row(0, "#B4 " + filler(34)), row(2, "WWWWWW END4"),
                    rightAligned("#A")]
        let items = [item(1, "#A4 " + filler(34) + " WWWWWW END4"), item(1, "#B4 " + filler(34) + " WWWWWW END4")]
        func blocks(top: [String]) -> [BrailleBlock] {
            BraillePageAnalyzer.structure(of: [page, top + [rightAligned("#B")]], formatted: true).blocks
        }
        XCTAssertEqual(blocks(top: [row(2, "HE LEFT4")]), items + [paragraph("HE LEFT4")])
        XCTAssertEqual(blocks(top: [row(2, "HE LEFT"), row(0, "AT TEN4")]), items + [paragraph("HE LEFT AT TEN4")])
        XCTAssertEqual(blocks(top: [row(2, "#A4 HE LEFT4")]), items + [item(2, "#A4 HE LEFT4")])
        XCTAssertEqual(blocks(top: [fillerRow(2, 34), row(4, "WWWWWW END4")]), items + [item(2, filler(34) + " WWWWWW END4")])
    }

    /// BANA's paragraph still runs over in cell 1, whatever the length of the rows.
    func testRowsInCellOneStillGoOnAParagraph() {
        let structure = formattedStructure([row(2, "A PARAGRAPH"), row(0, "WITH SHORT"), row(0, "ROWS"), rightAligned("#A")])
        XCTAssertEqual(structure.blocks, [paragraph("A PARAGRAPH WITH SHORT ROWS")])
    }

    /// The layout's list items, in cells 1 and 3 and in 3 and 5, read back
    /// as they were, after a heading (the blank row after it starts a new
    /// block). The last row of each item is short, so the first word of
    /// the item below could have fitted on it.
    func testTextMouthsOwnListItemsInTwoDepthsReadBackAsItems() {
        let items: [BrailleBlock] = [
            .listItem(depth: 1, text: cells(filler(64))),
            .listItem(depth: 2, text: cells(filler(79))),
            .listItem(depth: 2, text: cells(filler(54))),
            .listItem(depth: 1, text: cells(filler(64))),
            .paragraph(text: cells(filler(64))),
        ]
        let blocks: [BrailleBlock] = [.heading(level: 1, text: cells("LISTS"))] + items
        let pages = BrailleLayout.pages(of: blocks, format: BraillePageFormat())
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        XCTAssertEqual(structure.blocks, blocks)
    }

    /// A list between two paragraphs reads back as it was, as the layout
    /// sets the list apart with a blank row before and after
    /// it. Without the row before, the first item, in cell 1, went on the
    /// paragraph above as its runovers do; without the row after, the
    /// paragraph below, in cell 3 under the last item's runover of 36 cells
    /// that its first word could not have joined, went on the item.
    func testAListBetweenParagraphsFromTheLayoutReadsBackAsItWas() {
        let blocks: [BrailleBlock] = [
            .paragraph(text: cells(filler(64))),
            .listItem(depth: 1, text: cells(filler(64))),
            .listItem(depth: 2, text: cells(filler(79))),
            .listItem(depth: 1, text: cells(filler(74))),
            .paragraph(text: cells(filler(64))),
        ]
        let pages = BrailleLayout.pages(of: blocks, format: BraillePageFormat())
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        XCTAssertEqual(structure.blocks, blocks)
    }

    /// The layout's list items read back as they were wherever a page
    /// break falls in the list: after 0 to 23 paragraphs of one row, a
    /// heading, items of three rows at depths 1 and 2, and a paragraph, so
    /// that the break falls after each of the list's rows in turn. An item's
    /// first row alone at a page's foot left its runover at the next page's
    /// top, where it began a paragraph (and each runover after it another),
    /// or, in cell 5, a heading.
    func testListItemsReadBackAsItemsWhereverAPageBreakFalls() {
        let list: [BrailleBlock] = [
            .listItem(depth: 1, text: cells(filler(99))),
            .listItem(depth: 2, text: cells(filler(99))),
            .listItem(depth: 2, text: cells(filler(99))),
            .listItem(depth: 1, text: cells(filler(99))),
        ]
        for lead in 0..<24 {
            let blocks = [BrailleBlock](repeating: .paragraph(text: cells(filler(29))), count: lead)
                + [.heading(level: 1, text: cells("LISTS"))] + list + [.paragraph(text: cells(filler(64)))]
            let pages = BrailleLayout.pages(of: blocks, format: BraillePageFormat())
            XCTAssertEqual(BraillePageAnalyzer.structure(of: pages, formatted: true).blocks, blocks,
                           "after \(lead) paragraphs")
        }
    }

    /// A nested item's runover at a page's top is not a heading (it begins
    /// in cell 5, where a heading of level 2 does): the item goes on over
    /// the page break as one paragraph.
    func testANestedItemsRunoverAtAPagesTopIsNotAHeading() {
        let page1 = [fillerRow(2, 34), fillerRow(4, 34), rightAligned("#A")]
        let page2 = [row(4, "WWWW"), rightAligned("#B")]
        let structure = BraillePageAnalyzer.structure(of: [page1, page2], formatted: true)
        XCTAssertEqual(structure.blocks, [paragraph(filler(34) + " " + filler(34) + " WWWW")])
    }

    /// The same through the layout: a depth-2 item that runs over a page.
    func testANestedItemOverAPageBreakFromTheLayoutIsOneParagraph() {
        let item = BrailleBlock.listItem(depth: 2, text: cells(filler(199)))
        let blocks: [BrailleBlock] = [.heading(level: 1, text: cells("LISTS")), item, .paragraph(text: cells(filler(49)))]
        let pages = BrailleLayout.pages(of: blocks, format: BraillePageFormat(cellsPerLine: 40, linesPerPage: 6, numbersPages: true))
        XCTAssertGreaterThan(pages.count, 1)
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        XCTAssertEqual(structure.blocks, [
            .heading(level: 1, text: cells("LISTS")), .paragraph(text: item.text), .paragraph(text: cells(filler(49))),
        ])
    }

    /// A heading in cell 5 at a page's top, under a paragraph of one row that
    /// fills the line, is a heading: it could be the runover of a list item
    /// as well, and the page break leaves no blank row to tell which.
    func testAHeadingAtAPagesTopUnderAOneRowParagraphStaysAHeading() {
        let page1 = [fillerRow(2, 34), rightAligned("#A")]
        let page2 = [row(4, "WWWW"), "", row(2, "TEXT"), rightAligned("#B")]
        let structure = BraillePageAnalyzer.structure(of: [page1, page2], formatted: true)
        XCTAssertEqual(structure.blocks, [paragraph(filler(34)), .heading(level: 2, text: cells("WWWW")), paragraph("TEXT")])
    }

    // MARK: Width without page numbers

    /// A short book 40 cells wide with no page numbers: a title centered in
    /// 40 cells (15 blank cells before it, 16 after) and a sentence whose row
    /// is 30 cells, the longest. Against a width of 30 the title is off center.
    private func shortBook() -> [String] {
        [centered("THE TITLE"), "", row(2, "A SENTENCE OF ABOUT THIRTY C")]
    }

    /// A centered title in a short book with no page numbers is a heading,
    /// as the export writes it (decision 15's Grade 2 book at 40 by 25).
    func testACenteredTitleOfAShortBookWithoutPageNumbersIsAHeading() {
        let structure = formattedStructure(shortBook())
        XCTAssertEqual(structure.blocks, [.heading(level: 1, text: cells("THE TITLE")), paragraph("A SENTENCE OF ABOUT THIRTY C")])
    }

    /// The title may be several rows, each centered, and the width they imply
    /// is the same.
    func testAWrappedTitleOfAShortBookWithoutPageNumbersIsOneHeading() {
        let structure = formattedStructure([
            centered("THE LONG TITLE OF"), centered("A SHORT BOOK"), "", row(2, "A SENTENCE OF ABOUT THIRTY C"),
        ])
        XCTAssertEqual(structure.blocks, [
            .heading(level: 1, text: cells("THE LONG TITLE OF A SHORT BOOK")), paragraph("A SENTENCE OF ABOUT THIRTY C"),
        ])
    }

    /// With page numbers to measure, they are the width, and a lone row that
    /// implies a wider one does not move it.
    func testAPageNumberColumnIsTheWidthWhateverALoneRowImplies() {
        let page = [centered("THE TITLE"), "", row(2, "TEXT"), "", row(20, "WIDE"), rightAligned("#A")]
        XCTAssertEqual(formattedStructure(page).blocks.first, .heading(level: 1, text: cells("THE TITLE")))
    }

    /// Two headings centered in 40 cells outvote a lone row that implies 45.
    func testTheWidthTheMostHeadingsImplyWins() {
        let structure = formattedStructure([
            centered("FIRST TITLE"), "", row(2, "A SENTENCE OF ABOUT THIRTY C"), "", centered("SECOND ONE"), "",
            row(20, "WIDE"),
        ])
        XCTAssertEqual(structure.blocks, [
            .heading(level: 1, text: cells("FIRST TITLE")), paragraph("A SENTENCE OF ABOUT THIRTY C"),
            .heading(level: 1, text: cells("SECOND ONE")), paragraph("WIDE"),
        ])
    }

    /// A long heading in cell 5 stands alone too, but it is no vote: its row
    /// implies 44 cells, and the title, centered in 40, keeps the width.
    func testACellFiveHeadingDoesNotMoveTheImpliedWidth() {
        let structure = formattedStructure([
            centered("THE TITLE"), "", row(2, "A SENTENCE OF ABOUT THIRTY C"), "", row(4, word(36)), "", row(2, "TEXT"),
        ])
        XCTAssertEqual(structure.blocks, [
            .heading(level: 1, text: cells("THE TITLE")), paragraph("A SENTENCE OF ABOUT THIRTY C"),
            .heading(level: 2, text: cells(word(36))), paragraph("TEXT"),
        ])
    }

    /// A print page change line stands alone with its dashes at the left, and
    /// is no vote either.
    func testAPrintPageChangeLineIsNoVote() {
        let structure = formattedStructure([
            centered("THE TITLE"), "", row(2, "A SENTENCE OF ABOUT THIRTY C"), "",
            row(5, String(repeating: "-", count: 30) + "#E"),
        ])
        XCTAssertEqual(structure.blocks.first, .heading(level: 1, text: cells("THE TITLE")))
    }

    // MARK: A PEF's declared width

    /// The pages of `rows` as a PEF that declares `width`.
    private func pef(declaring width: Int?, _ rows: [String]) -> BrailleFilePages {
        var pages = BrailleFilePages(kind: .pef, pages: [rows])
        pages.lineWidth = width
        return pages
    }

    /// A declared width is the line width before any other rule: a last row
    /// of 30 cells that ends in a page number is a numbered page when nothing
    /// is declared, and plain text when 40 is.
    func testADeclaredWidthComesBeforeTheRowsThatMeasureOne() {
        let rows = [centered("THE TITLE"), "", row(2, "TEXT"), rightAligned("#A", width: 30)]
        XCTAssertEqual(BraillePageAnalyzer.structure(of: pef(declaring: nil, rows)).pages.first?.braillePageNumber, "⠼⠁")
        let declared = BraillePageAnalyzer.structure(of: pef(declaring: 40, rows))
        XCTAssertNil(declared.pages.first?.braillePageNumber)
        XCTAssertEqual(declared.blocks.first, .heading(level: 1, text: cells("THE TITLE")))
    }

    /// A PEF's `cols` is the width of its page, and its lines may end before it: three page numbers or more in one column, on
    /// the first line or the last, say where. Two are too few to say so.
    func testPageNumbersInAnotherColumnShowWhereAPEFsLinesEnd() {
        /// The structure of pages 40 cells wide whose lines hold 30, numbered `numbers` on the first line or the last.
        func read(_ numbers: [String], onLastLine: Bool) -> BrailleStructure {
            var file = BrailleFilePages(kind: .pef, pages: numbers.map { number in
                let text = [centered("THE TITLE", width: 30), "", row(2, "TEXT")], line = rightAligned(number, width: 30)
                return onLastLine ? text + [line] : [line, ""] + text
            })
            file.lineWidth = 40
            return BraillePageAnalyzer.structure(of: file)
        }
        for onLastLine in [true, false] {
            let structure = read(["#A", "#B", "#C"], onLastLine: onLastLine)
            XCTAssertEqual(structure.pages.map(\.braillePageNumber), ["⠼⠁", "⠼⠃", "⠼⠉"], "\(onLastLine)")
            XCTAssertEqual(structure.blocks.prefix(2), [.heading(level: 1, text: cells("THE TITLE")), paragraph("TEXT")], "\(onLastLine)")
            XCTAssertEqual(structure.blocks.count, 6, "\(onLastLine)")
            XCTAssertEqual(read(["#A", "#B"], onLastLine: onLastLine).pages.map(\.braillePageNumber), [nil, nil], "\(onLastLine)")
        }
    }

    /// The structure of `sections`, each a list of pages, in a PEF whose rows have `front` blank cells before them on the front
    /// of a sheet and `back` on its back.
    private func read(_ sections: [[[String]]], front: Int = 0, back: Int = 0) throws -> BrailleStructure {
        let body = sections.map { pages in
            "<section>" + pages.enumerated().map { number, rows in
                let margin = String(repeating: "\u{2800}", count: number.isMultiple(of: 2) ? front : back)
                return "<page>" + rows.map { "<row>\(margin)\($0)</row>" }.joined() + "</page>"
            }.joined() + "</section>"
        }.joined()
        let text = "<pef version=\"2008-1\" xmlns=\"http://www.daisy.org/ns/2008/pef\"><body>"
            + "<volume cols=\"\(40 + front + back)\" rows=\"25\" rowgap=\"0\" duplex=\"true\">\(body)</volume></body></pef>"
        return BraillePageAnalyzer.structure(of: try BrailleFileReader.pages(fromPEF: Data(text.utf8)))
    }

    /// A book reads the same whatever margin its paper has: with blank cells before every row, each row was a paragraph (FU146).
    /// The two sides of a sheet may have different margins, and each section of a PEF begins on the front of one.
    func testABlankLeftMarginIsNoPartOfTheText() throws {
        let pages = Array(try sampleBRFPages("brf/pride-and-prejudice-ch1-grade1.brf").prefix(2))
        let plain = try read([pages])
        XCTAssertEqual(plain.blocks.count, 14)
        for (front, back) in [(3, 3), (5, 2), (1, 4)] {
            XCTAssertEqual(try read([pages], front: front, back: back), plain, "\(front), \(back)")
        }
        XCTAssertEqual(try read(pages.map { [$0] }, front: 4), plain, "Two sections of a page each: both are fronts")
        let long = pages + pages + pages
        for (front, back) in [(4, 0), (0, 4)] {
            XCTAssertEqual(try read([long], front: front, back: back), try read([long]), "\(front), \(back)")
        }
    }

    /// What a book itself sets in is no margin of its paper: the lines of verse that fills it, or one long quotation on the
    /// back of a sheet.
    func testWhatIsSetInIsNoMargin() throws {
        let lines = [",! TIDE WAS \\", "& E/Y BOAT LAY /ILL", "UPON ! YELL[ S&", "A BELL RANG TWICE BEY ! HILL"]
        let verse = Array(repeating: lines.map { row(2, $0) } + [""] + lines.map { row(2, $0) }, count: 4)
        XCTAssertEqual(try read([verse]).blocks, Array(repeating: lines.map(paragraph), count: 8).flatMap { $0 })

        let pages = try sampleBRFPages("brf/pride-and-prejudice-ch1-grade1.brf")
        let first = try XCTUnwrap(pages.first), second = try XCTUnwrap(pages.dropFirst().first)
        let quoting = try read([[first, setIn(setInText, first: 4, margin: 4), second]])
        XCTAssertTrue(quoting.blocks.contains(paragraph(setInText)), "\(quoting.blocks)")
        XCTAssertEqual(quoting.blocks.prefix(6), try read([pages]).blocks.prefix(6))
    }

    /// A width outside 18 to 80 is ignored, so the rows measure it.
    func testADeclaredWidthOutsideTheRangeIsIgnored() {
        let rows = [centered("THE TITLE"), "", row(2, "TEXT"), rightAligned("#A")]
        let measured = BraillePageAnalyzer.structure(of: pef(declaring: nil, rows))
        for width in [0, 17, 81, 1000, -40] {
            XCTAssertEqual(BraillePageAnalyzer.structure(of: pef(declaring: width, rows)), measured, "\(width)")
        }
        XCTAssertEqual(measured.pages.first?.braillePageNumber, "⠼⠁")
    }

    // MARK: Unformatted files

    func testUnformattedRowsEachBecomeATrimmedParagraph() {
        let rows = [cells("  ONE   TWO  "), "", cells("THREE"), cells("   "), cells(" FOUR  FIVE")]
        let structure = BraillePageAnalyzer.structure(of: [rows], formatted: false)
        XCTAssertEqual(structure.blocks, [paragraph("ONE TWO"), paragraph("THREE"), paragraph("FOUR FIVE")])
        XCTAssertEqual(structure.pages, [BraillePageNumbers(firstBlockIndex: 0, hasText: true)])
    }

    func testUnformattedRowsMakeNoHeadingsOrPageNumbers() {
        let structure = BraillePageAnalyzer.structure(of: [[centered("TITLE"), rightAligned("#A")]], formatted: false)
        XCTAssertEqual(structure.blocks.count, 2)
        XCTAssertEqual(structure.blocks.first, paragraph("TITLE"))
        XCTAssertEqual(structure.pages, [BraillePageNumbers(firstBlockIndex: 0, hasText: true)])
    }

    func testAnUnformattedFileWithNoRowsStillHasOnePage() {
        XCTAssertEqual(BraillePageAnalyzer.structure(of: [], formatted: false),
                       BrailleStructure(blocks: [], pages: [BraillePageNumbers(firstBlockIndex: 0)]))
        XCTAssertEqual(BraillePageAnalyzer.structure(of: [["", ""]], formatted: false).blocks, [])
    }

    // MARK: Empty input

    func testNoPagesGiveNothing() {
        XCTAssertEqual(BraillePageAnalyzer.structure(of: [], formatted: true), BrailleStructure(blocks: [], pages: []))
    }

    func testPagesOfBlankRowsGiveNoBlocksAndAnEntryForEachPage() {
        let blankRow = cells("     ")
        let structure = BraillePageAnalyzer.structure(of: [[blankRow, "", blankRow], [], [""]], formatted: true)
        XCTAssertEqual(structure.blocks, [])
        XCTAssertEqual(structure.pages, Array(repeating: BraillePageNumbers(firstBlockIndex: 0), count: 3))
    }

    func testAPageWithNoTextHasTheIndexOfTheNextBlock() {
        let pages = [[row(2, "ONE"), rightAligned("#A")], ["", ""], [row(2, "TWO"), rightAligned("#C")], [""]]
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        XCTAssertEqual(structure.blocks, [paragraph("ONE"), paragraph("TWO")])
        // The empty page points at "TWO", and the last page, past the end, at the count.
        XCTAssertEqual(structure.pages.map(\.firstBlockIndex), [0, 1, 1, 2])
    }

    // MARK: Where each page begins (PG12)

    /// Where the word `word` begins in `ascii`, counted in cells: each
    /// character of a row written in braille ASCII is one cell (`cells(_:)`),
    /// so a block's text and its ASCII count alike.
    private func offset(of word: String, in ascii: String) -> Int {
        guard let range = ascii.range(of: word) else {
            XCTFail("\"\(word)\" is not in \"\(ascii)\"")
            return -1
        }
        return ascii.distance(from: ascii.startIndex, to: range.lowerBound)
    }

    /// The sample's second page begins inside the paragraph it goes on (the
    /// 7th, block 8), at "taken": the cell after the first page's last word
    /// and the blank cell that joins the paragraph's rows.
    func testTheSamplesSecondPageBeginsInsideTheParagraphItGoesOn() throws {
        let structure = BraillePageAnalyzer.structure(
            of: try sampleBRFPages("brf/pride-and-prejudice-ch1-grade1.brf"), formatted: true)
        let lastRowOfPageOne = "8,DO NOT YOU WANT TO KNOW WHO HAS"
        XCTAssertEqual(structure.pages.map(\.firstBlockIndex), [0, 8])
        XCTAssertEqual(structure.pages.map(\.firstCellOffset), [0, lastRowOfPageOne.count + 1])
        guard structure.blocks.count > 8 else { return XCTFail("the sample has \(structure.blocks.count) blocks") }
        let text = Array(structure.blocks[8].text.unicodeScalars)
        guard text.count > lastRowOfPageOne.count + 5 else { return XCTFail("block 8 has \(text.count) cells") }
        XCTAssertEqual(text[lastRowOfPageOne.count], BrailleCells.blank)
        XCTAssertEqual(String(String.UnicodeScalarView(text[(lastRowOfPageOne.count + 1)...].prefix(5))), cells("TAKEN"))
    }

    /// A paragraph over three pages: the second and third pages each begin
    /// at the first word of their first row, inside it.
    func testAParagraphOverThreePagesNamesWhereEachPageBeginsInIt() {
        let pages = [
            [row(2, "ONE"), "", row(2, "A LONG PARAGRAPH"), rightAligned("#A")],
            [row(0, "GOES ON HERE"), rightAligned("#B")],
            [row(0, "AND ENDS"), "", row(2, "NEXT"), rightAligned("#C")],
        ]
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        let long = "A LONG PARAGRAPH GOES ON HERE AND ENDS"
        XCTAssertEqual(structure.blocks, [paragraph("ONE"), paragraph(long), paragraph("NEXT")])
        XCTAssertEqual(structure.pages.map(\.firstBlockIndex), [0, 1, 1])
        XCTAssertEqual(structure.pages.map(\.firstCellOffset), [0, offset(of: "GOES", in: long), offset(of: "AND", in: long)])
    }

    /// A cell-5 heading that goes on at the top of the next page: that page
    /// begins inside the heading, at its row's first word.
    func testAHeadingThatGoesOnOverAPageNamesWhereThePageBeginsInIt() {
        let pages = [
            [row(2, "TEXT"), "", row(4, "A HEADING IN CELL FIVE"), rightAligned("#A")],
            [row(4, "THAT GOES ON"), "", row(2, "MORE"), rightAligned("#B")],
        ]
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        let heading = "A HEADING IN CELL FIVE THAT GOES ON"
        XCTAssertEqual(structure.blocks, [paragraph("TEXT"), .heading(level: 2, text: cells(heading)), paragraph("MORE")])
        XCTAssertEqual(structure.pages.map(\.firstBlockIndex), [0, 1])
        XCTAssertEqual(structure.pages.map(\.firstCellOffset), [0, offset(of: "THAT", in: heading)])
    }

    /// A page with nothing but its number, in the middle of a paragraph,
    /// begins where the next page does, inside the paragraph.
    func testAPageWithNoTextInsideAParagraphBeginsWhereTheNextPageDoes() {
        let pages = [
            [row(2, "A PARAGRAPH THAT"), rightAligned("#A")],
            [rightAligned("#B")],
            [row(0, "GOES ON"), rightAligned("#C")],
        ]
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        let paragraphText = "A PARAGRAPH THAT GOES ON"
        XCTAssertEqual(structure.blocks, [paragraph(paragraphText)])
        XCTAssertEqual(structure.pages.map(\.braillePageNumber), ["⠼⠁", "⠼⠃", "⠼⠉"])
        XCTAssertEqual(structure.pages.map(\.firstBlockIndex), [0, 0, 0])
        let goesOn = offset(of: "GOES", in: paragraphText)
        XCTAssertEqual(structure.pages.map(\.firstCellOffset), [0, goesOn, goesOn])
    }

    /// Pages that begin a block begin at its first cell, and a page after the
    /// last block (past the end) at 0 too.
    func testAPageThatBeginsABlockOrComesAfterTheLastBeginsAtItsFirstCell() {
        let pages = [[row(2, "ONE"), rightAligned("#A")], ["", ""], [row(2, "TWO"), rightAligned("#C")], [""]]
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        XCTAssertEqual(structure.pages.map(\.firstBlockIndex), [0, 1, 1, 2])
        XCTAssertEqual(structure.pages.map(\.firstCellOffset), [0, 0, 0, 0])
        // The block-style book's fourth paragraph begins page 2.
        XCTAssertEqual(BraillePageAnalyzer.structure(of: blockStylePages(), formatted: true).pages.map(\.firstCellOffset), [0, 0])
    }

    /// Each page says whether it holds text: a page of nothing but blank rows,
    /// or of nothing but its number, holds none, though it begins where the
    /// next page with text does (review of October 24).
    func testEachPageSaysWhetherItHoldsText() {
        let pages = [[row(2, "ONE"), rightAligned("#A")], ["", ""], [rightAligned("#C")], [row(0, "TWO"), rightAligned("#D")]]
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        XCTAssertEqual(structure.blocks, [paragraph("ONE TWO")])
        XCTAssertEqual(structure.pages.map(\.hasText), [true, false, false, true])
        XCTAssertEqual(structure.pages.map(\.braillePageNumber), ["⠼⠁", nil, "⠼⠉", "⠼⠙"])
    }

    // MARK: Large input

    func testALargeBookIsReadInAReasonableTime() {
        // 20,000 pages of 25 rows: a quadratic reader would not finish.
        let page = (0..<24).map { index in index % 6 == 0 ? row(2, "WORD WORD WORD") : row(0, "WORD WORD") } + [rightAligned("#A")]
        let pages = Array(repeating: page, count: 20_000)
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        XCTAssertEqual(structure.pages.count, 20_000)
        XCTAssertEqual(structure.blocks.count, 4 * 20_000)
    }

    // MARK: Page labels (PG12)

    /// A braille page number reads as the print it writes: digits after the
    /// number sign, letters before it or after it, a capital sign's capital.
    func testABraillePageNumberReadsAsPrint() {
        let expectations: [(ascii: String, label: String)] = [
            ("#A", "1"), ("#AB", "12"), ("#AJJ", "100"), ("#J", "0"),
            ("P#A", "p1"), ("T#C", "t3"), ("A#A", "a1"), (",P#A", "P1"),
            ("#A;A", "1a"), ("#AK", "1k"), ("#A,B", "1B"), ("#AB;CD", "12cd"),
        ]
        for (ascii, label) in expectations {
            XCTAssertEqual(BraillePageNumbers.printLabel(of: cells(ascii)), label, ascii)
        }
    }

    /// A word this reading does not know has no label: no number, a second
    /// number, a sign with nothing after it, a cell no page number uses, a
    /// blank cell, an eight-dot cell, or text that is no braille.
    func testAWordThisReadingDoesNotKnowHasNoLabel() {
        let unknown = ["", "#", "P", "P#", "#A#B", "##A", "#,A", "#;A", "#A;", "#A,", ",#A", "#-A", "#A-B", "A1", "#A B", "#K"]
        for ascii in unknown {
            XCTAssertNil(BraillePageNumbers.printLabel(of: cells(ascii)), ascii)
        }
        XCTAssertNil(BraillePageNumbers.printLabel(of: "⠼⣁"))
        XCTAssertNil(BraillePageNumbers.printLabel(of: "#A"))
    }

    /// A page's label is its braille page number read as print, and a page
    /// without one has none; the sample's pages are 1 and 2.
    func testAPagesLabelIsItsBraillePageNumberReadAsPrint() throws {
        XCTAssertNil(BraillePageNumbers(firstBlockIndex: 0).braillePageLabel)
        XCTAssertEqual(BraillePageNumbers(braillePageNumber: cells("#AB"), firstBlockIndex: 0).braillePageLabel, "12")
        let structure = BraillePageAnalyzer.structure(
            of: try sampleBRFPages("brf/pride-and-prejudice-ch1-grade1.brf"), formatted: true)
        XCTAssertEqual(structure.pages.map(\.braillePageLabel), ["1", "2"])
    }
}

// MARK: - Running heads (Life of Pi, November 13)

extension BraillePageAnalyzerTests {
    /// The first row of a page the way an old transcription writes it: a
    /// braille page number at the left, the running head, a print page
    /// number at the right end of a 40-cell line.
    private func headRow(left: String, head: String, right: String) -> String {
        rightAligned(right, text: left + " " + head)
    }

    /// A page of an old-style book: its head row, then a paragraph's rows.
    private func headedPage(left: String, right: String, head: String = ",LIFE ( ,PI4 ,\"P#A", body: [String]) -> [String] {
        [headRow(left: left, head: head, right: right)] + body
    }

    /// A head with a braille page number at its left and a print page number
    /// at its right, repeated on three pages, is taken out whole: the book's
    /// text has none of it, and both numbers are the page's.
    func testARunningHeadThatRepeatsOnThreePagesIsDropped() {
        let pages = [
            headedPage(left: "A#AJ", right: "#CA", body: [row(2, "FIRST PAGE TEXT")]),
            headedPage(left: "A#AA", right: "#CB", body: [row(0, "SECOND PAGE TEXT")]),
            headedPage(left: "A#AB", right: "#CC", body: [row(0, "THIRD PAGE TEXT")]),
        ]
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        XCTAssertEqual(structure.blocks, [paragraph("FIRST PAGE TEXT SECOND PAGE TEXT THIRD PAGE TEXT")])
        // The left word is the braille page number, the right word the print page's.
        XCTAssertEqual(structure.pages.map(\.braillePageNumber), [cells("A#AJ"), cells("A#AA"), cells("A#AB")])
        XCTAssertEqual(structure.pages.map(\.printPageNumber), [cells("#CA"), cells("#CB"), cells("#CC")])
    }

    /// A head on only two pages could be text: it stays, as it did.
    func testAHeadThatRepeatsOnTwoPagesIsKept() {
        let pages = [
            headedPage(left: "A#AJ", right: "#CA", body: [row(2, "ONE")]),
            headedPage(left: "A#AA", right: "#CB", body: [row(0, "TWO")]),
        ]
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        // Each page's head row is text, as before: it stands before the page's paragraph.
        XCTAssertEqual(structure.blocks.count, 2)
        XCTAssertTrue(structure.blocks.first?.text.contains(cells(",LIFE")) ?? false)
        // With no right-hand braille page number the left word is not read as one either.
        XCTAssertEqual(structure.pages.map(\.braillePageNumber), [nil, nil])
    }

    /// A head that alternates between two texts (title, chapter) is dropped
    /// when each text repeats on three pages.
    func testAlternatingHeadsAreBothDropped() {
        /// A letter A to F by index, to make each page's numbers differ.
        func letter(_ index: Int) -> String { String(UnicodeScalar(UInt8(65 + index))) }
        var pages: [[String]] = []
        for index in 0..<6 {
            let head = index % 2 == 0 ? ",TITLE" : ",CHAPTER"
            pages.append(headedPage(left: "#" + letter(index), right: "#A" + letter(index), head: head,
                                    body: [row(index == 0 ? 2 : 0, "TEXT" + letter(index))]))
        }
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        XCTAssertFalse(structure.blocks.contains { $0.text.contains(cells(",TITLE")) || $0.text.contains(cells(",CHAPTER")) })
        XCTAssertEqual(structure.pages.count, 6)
    }

    /// A page whose last row already holds the braille page number keeps it,
    /// and the head's left word is not read as another.
    func testABraillePageNumberAtTheBottomWinsOverTheHeadsLeftWord() {
        func page(_ left: String, _ right: String, _ bottom: String) -> [String] {
            [headRow(left: left, head: ",HEAD", right: right), row(2, "BODY TEXT"), rightAligned(bottom)]
        }
        let structure = BraillePageAnalyzer.structure(
            of: [page("#A", "#CA", "#AA"), page("#B", "#CB", "#AB"), page("#C", "#CC", "#AC")], formatted: true)
        XCTAssertEqual(structure.pages.map(\.braillePageNumber), [cells("#AA"), cells("#AB"), cells("#AC")])
        XCTAssertEqual(structure.pages.map(\.printPageNumber), [cells("#CA"), cells("#CB"), cells("#CC")])
        XCTAssertFalse(structure.blocks.contains { $0.text.contains(cells(",HEAD")) })
    }

    /// A head that differs only by its part number ("part2" among "part1"
    /// pages), even on a single page, is the same running head and is dropped.
    func testAHeadWhoseOnlyDifferenceIsAPartNumberIsDropped() {
        let part1 = ",LIFE ( ,PI4 ,\"P#A"
        let part2 = ",LIFE ( ,PI4 ,\"P#B"
        let pages = [
            headedPage(left: "A#AJ", right: "#CA", head: part1, body: [row(2, "FIRST PAGE TEXT")]),
            headedPage(left: "A#AA", right: "#CB", head: part1, body: [row(0, "SECOND PAGE TEXT")]),
            headedPage(left: "A#AB", right: "#CC", head: part1, body: [row(0, "THIRD PAGE TEXT")]),
            headedPage(left: "A#AC", right: "#CD", head: part2, body: [row(0, "FOURTH PAGE TEXT")]),
        ]
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        XCTAssertEqual(structure.blocks, [paragraph("FIRST PAGE TEXT SECOND PAGE TEXT THIRD PAGE TEXT FOURTH PAGE TEXT")])
        XCTAssertEqual(structure.pages.map(\.braillePageNumber).last, cells("A#AC"))
    }

    /// A head with a part number inside it and a print page number at its
    /// right end, and no left word, is the same head across the parts.
    func testAHeadWithAPartNumberAndOnlyAPrintPageNumberIsDroppedAcrossParts() {
        func page(_ part: String, _ right: String, _ text: String) -> [String] {
            [rightAligned(right, text: ",\"P#" + part), row(2, text)]
        }
        let pages = [page("A", "#CA", "ONE"), page("A", "#CB", "TWO"), page("A", "#CC", "THREE"), page("B", "#CD", "FOUR")]
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        XCTAssertFalse(structure.blocks.contains { $0.text.contains(cells(",\"P")) })
        XCTAssertEqual(structure.pages.count, 4)
    }

    /// A title page whose centered title has the running head's text, with no
    /// number word at either end, is text: it stays.
    func testATitlePageWhoseCenteredTitleEqualsTheRunningHeadStays() {
        var pages = [[centered(",LIFE ( ,PI4"), row(0, "BY AN AUTHOR")]]
        for (left, right) in [("A#AA", "#CA"), ("A#AB", "#CB"), ("A#AC", "#CC")] {
            pages.append(headedPage(left: left, right: right, head: ",LIFE ( ,PI4", body: [row(2, "BODY TEXT")]))
        }
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        XCTAssertTrue(structure.blocks.contains { $0.text.contains(cells(",LIFE")) }, "the title page's row stays")
    }

    /// With heads "Chapter 1", "Chapter 2", "Chapter 3" on three pages, a
    /// later page that opens with a plain "Chapter 7" row (no number word at
    /// its ends) keeps it: it is text.
    func testAChapterSevenOpeningRowStaysWhenTheHeadsAreChapterOneTwoThree() {
        var pages: [[String]] = []
        for (left, right, number) in [("A#AA", "#CA", "#A"), ("A#AB", "#CB", "#B"), ("A#AC", "#CC", "#C")] {
            pages.append(headedPage(left: left, right: right, head: ",CHAPTER " + number, body: [row(2, "BODY TEXT")]))
        }
        pages.append([row(0, ",CHAPTER #G"), row(2, "SEVENTH BODY")])
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        XCTAssertTrue(structure.blocks.contains { $0.text.contains(cells("#G")) }, "the Chapter 7 row stays")
    }

    /// A head whose text is only numbers has an empty key and names no head:
    /// it repeats on three pages and still stays.
    func testAHeadOfNumbersAloneNamesNothing() {
        let pages = [("A#AA", "#CA"), ("A#AB", "#CB"), ("A#AC", "#CC")].map { left, right in
            headedPage(left: left, right: right, head: "#B", body: [row(2, "BODY TEXT")])
        }
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        XCTAssertTrue(structure.blocks.contains { $0.text.contains(cells("#B")) })
    }

    /// A first row of real text that has no number word is never a head,
    /// however often it repeats.
    func testARepeatedFirstRowWithNoNumberWordIsKept() {
        let pages = (0..<4).map { _ in [row(2, "REPEATED OPENING")] }
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        // Four pages, four paragraphs: none is taken for a head.
        XCTAssertEqual(structure.blocks.count, 4)
        XCTAssertTrue(structure.blocks.allSatisfy { $0.text.contains(cells("REPEATED")) })
    }
}

// MARK: - Roman numeral change lines (Life of Pi, November 13)

extension BraillePageAnalyzerTests {
    /// A front matter page's change line (`------;IX`) is taken out like a
    /// numbered one, and its numeral is kept as the page's change.
    func testARomanNumeralChangeLineIsTakenOutOfTheText() {
        let structure = formattedStructure([row(2, "ONE TWO"), row(0, "THREE"), row(0, "------;IX"), row(0, "FOUR"), rightAligned("#A")])
        XCTAssertEqual(structure.blocks, [paragraph("ONE TWO THREE FOUR")])
        XCTAssertEqual(structure.pages.first?.printPageChanges, [cells(";IX")])
    }

    /// A capital sign and every Roman numeral letter are accepted; a numeral
    /// of more than seven letters, or a word with another letter, is no change line.
    func testRomanNumeralChangeLinesTakeCapitalsAndNoOtherLetters() {
        let accepted = formattedStructure([row(2, "ONE"), row(0, "---,XLVIII"), row(0, "TWO"), rightAligned("#A")])
        XCTAssertEqual(accepted.pages.first?.printPageChanges, [cells(",XLVIII")])
        XCTAssertEqual(accepted.blocks, [paragraph("ONE TWO")])
        for ascii in ["---;IXA", "---;", "---;IIIIIIII", "--;IX"] {
            let kept = formattedStructure([row(2, "ONE"), row(0, ascii), row(0, "TWO"), rightAligned("#A")])
            XCTAssertEqual(kept.pages.first?.printPageChanges, [], ascii)
            XCTAssertEqual(kept.blocks.count, 1, ascii)
            XCTAssertTrue(kept.blocks.first?.text.contains(cells(ascii)) ?? false, ascii)
        }
    }
}

// MARK: - Chapter rows that run straight into text (Life of Pi, November 13)

extension BraillePageAnalyzerTests {
    /// "Chapter 1" centered under a rule and followed directly by the
    /// paragraph's indented first row, with no blank row between, is a
    /// heading; the rule is no part of its text.
    func testACenteredChapterRowRunningIntoAnIndentedRowIsAHeadingWithoutItsRule() {
        let structure = formattedStructure([
            row(2, "BEFORE"), "", centered("333333333333"), centered(",*APT] #A"),
            row(2, "THE FIRST ROW"), row(0, "RUNS ON"), rightAligned("#A"),
        ])
        XCTAssertEqual(structure.blocks, [
            paragraph("BEFORE"), .heading(level: 1, text: cells(",*APT] #A")), paragraph("THE FIRST ROW RUNS ON"),
        ])
    }

    /// A part title above the rule is part of the same heading, rule left out.
    func testAPartTitleAndAChapterRowAreOneHeading() {
        let structure = formattedStructure([
            centered(",PART ONE"), centered("333333333333"), centered(",*APT] #A"), row(2, "TEXT"), rightAligned("#A"),
        ])
        XCTAssertEqual(structure.blocks, [.heading(level: 1, text: cells(",PART ONE ,*APT] #A")), paragraph("TEXT")])
    }

    /// A rule row alone, between blank rows, is no heading and no text.
    func testARuleRowAloneMakesNoHeading() {
        // The second ends a section in a British book, and read as a heading of commas.
        for rule in ["333333333333", "111111111111"] {
            let structure = formattedStructure([row(2, "BEFORE"), "", centered(rule), "", row(2, "AFTER"), rightAligned("#A")])
            XCTAssertEqual(structure.blocks, [paragraph("BEFORE"), paragraph("AFTER")], rule)
        }
    }

    /// Letters repeated are not a rule: a centered row of them stays text.
    func testARowOfLettersIsNotARule() {
        let structure = formattedStructure([row(2, "BEFORE"), "", centered("AAAA"), "", rightAligned("#A")])
        XCTAssertEqual(structure.blocks, [paragraph("BEFORE"), .heading(level: 1, text: cells("AAAA"))])
    }

    /// More than three centered rows of text running into an indented row
    /// are not a heading: they are as likely to be a centered verse.
    func testFourCenteredRowsRunningIntoTextAreNotAHeading() {
        let structure = formattedStructure([
            row(2, "BEFORE"), "", centered("ONE"), centered("TWO"), centered("THREE"), centered("FOUR"),
            row(2, "TEXT"), rightAligned("#A"),
        ])
        XCTAssertFalse(structure.blocks.contains { if case .heading(level: 1, text: _) = $0 { return true } else { return false } })
    }

    /// A centered row that runs into a row at cell 1, not cell 3, is not a heading, as before.
    func testACenteredRowRunningIntoACellOneRowIsStillNotAHeading() {
        let structure = formattedStructure([row(2, "BEFORE"), "", centered("AAAA"), row(0, "RUNS ON"), rightAligned("#A")])
        XCTAssertEqual(structure.blocks, [paragraph("BEFORE"), paragraph("AAAA RUNS ON")])
    }
}

// MARK: - The title page (Life of Pi, November 13)

extension BraillePageAnalyzerTests {
    /// The cells of `ascii`, as one braille text with its blanks.
    private func braille(_ ascii: String) -> String { cells(ascii) }

    /// The centered rows of the first page come back one by one, a rule or a
    /// row of another kind parting two stretches with an empty string.
    func testTheCenteredRowsOfTheFirstPageAreGivenRowByRow() {
        let page = [
            rightAligned("#A"), centered(",LIFE ( ,PI"), centered("0,YANN ,M>TEL"), centered("333333333333"),
            centered(",9 #D ,VOLUMES"), "", row(2, "A PARAGRAPH OF TEXT"),
        ]
        let found = BraillePageAnalyzer.centeredRowsOfFirstPage(of: BrailleFilePages(kind: .brf, pages: [page]))
        XCTAssertTrue(found.hasRule)
        XCTAssertEqual(found.lines, [braille(",LIFE ( ,PI"), braille("0,YANN ,M>TEL"), "", braille(",9 #D ,VOLUMES")])
    }

    /// A page with no text before the title page (a form feed at the file's
    /// start) is passed over, and a BRL has no title page.
    func testAnEmptyFirstPageIsPassedOverAndABRLHasNoTitlePage() {
        let pages = [[""], [centered(",TITLE"), centered(",ONE"), centered(",TWO")]]
        XCTAssertEqual(BraillePageAnalyzer.centeredRowsOfFirstPage(of: BrailleFilePages(kind: .brf, pages: pages)).lines.count, 3)
        XCTAssertEqual(BraillePageAnalyzer.centeredRowsOfFirstPage(of: BrailleFilePages(kind: .brl, pages: pages)).lines, [])
    }

    /// English Braille's "by" sign written against the author's capital,
    /// "Title / by Author", the title is the first row and the author the
    /// words after the sign.
    func testTheEnglishBrailleBySignNamesTheAuthor() {
        let names = BrailleTitlePage.names(inRows: [braille(",LIFE ( ,PI"), braille("0,YANN ,M>TEL"), "", braille(",9 #D ,VOLUMES")])
        XCTAssertEqual(names, BrailleTitlePage.Names(title: braille(",LIFE ( ,PI"), author: braille(",YANN ,M>TEL")))
    }

    /// "by" spelled, on a row of its own with the author on the next, or
    /// with the author after it, or inside the title's row, names the author.
    func testASpelledByNamesTheAuthorOnItsOwnRowOrInTheTitlesRow() {
        XCTAssertEqual(
            BrailleTitlePage.names(inRows: [braille(",A ,TITLE"), braille("BY"), braille(",SOME ,ONE")]),
            BrailleTitlePage.Names(title: braille(",A ,TITLE"), author: braille(",SOME ,ONE")))
        XCTAssertEqual(
            BrailleTitlePage.names(inRows: [braille(",A ,TITLE"), braille("BY ,SOME ,ONE")]),
            BrailleTitlePage.Names(title: braille(",A ,TITLE"), author: braille(",SOME ,ONE")))
        XCTAssertEqual(
            BrailleTitlePage.names(inRows: [braille(",A ,TITLE BY ,SOME ,ONE")]),
            BrailleTitlePage.Names(title: braille(",A ,TITLE"), author: braille(",SOME ,ONE")))
        // A "by" inside the title is the title's when the next row begins with "by".
        XCTAssertEqual(
            BrailleTitlePage.names(inRows: [braille(",STAND BY ,ME"), braille("BY ,SOME ,ONE")]),
            BrailleTitlePage.Names(title: braille(",STAND BY ,ME"), author: braille(",SOME ,ONE")))
    }

    /// A title of two rows before the author's is one title, and a
    /// "Published by" row of a later stretch is no author's.
    func testATwoRowTitleIsOneTitleAndALaterPublishedByNamesNoAuthor() {
        XCTAssertEqual(
            BrailleTitlePage.names(inRows: [braille(",ONE"), braille(",TWO"), braille("BY ,A ,B")]),
            BrailleTitlePage.Names(title: braille(",ONE ,TWO"), author: braille(",A ,B")))
        XCTAssertEqual(
            BrailleTitlePage.names(inRows: [braille(",TITLE"), "", braille(",PUBLISHED BY ,X"), braille(",ISBN")], hasRule: true),
            BrailleTitlePage.Names(title: braille(",TITLE"), author: nil))
    }

    /// A page of one or two rows with no "by" is no title page (a chapter
    /// opening with the book's title and its heading is not): nothing is
    /// named, and the file's name stands.
    func testAPageWithNoByAndFewerThanThreeRowsNamesNothing() {
        XCTAssertNil(BrailleTitlePage.names(inRows: []))
        XCTAssertNil(BrailleTitlePage.names(inRows: [braille(",PRIDE"), "", braille(",CHAPTER ,I")]))
    }

    /// Three centered rows with no "by" and no rule (a part title, a chapter
    /// heading, an epigraph) are no title page; with a rule they are.
    func testThreeCenteredRowsWithNoByNeedARuleToBeATitlePage() {
        let rows = [braille(",PART ,ONE"), braille(",CHAPTER ,I"), braille(",AN ,EPIGRAPH")]
        XCTAssertNil(BrailleTitlePage.names(inRows: rows))
        XCTAssertEqual(BrailleTitlePage.names(inRows: rows, hasRule: true)?.title, braille(",PART ,ONE"))
    }
}

/// A BRF's title page, read into the title and author a new book is listed
/// under.
final class BrailleTitlePageImportTests: XCTestCase {
    /// A file named `name` holding `rows` as BRF text (CR LF between rows),
    /// in a folder of this test's own.
    private func brf(named name: String, rows: [String]) throws -> URL {
        let url = try makeSandboxDirectory("BrailleTitlePage").appendingPathComponent(name)
        try Data(rows.joined(separator: "\r\n").utf8).write(to: url)
        return url
    }

    /// `ascii` centered in a 40-cell line.
    private func centered(_ ascii: String) -> String {
        String(repeating: " ", count: (40 - ascii.count) / 2) + ascii
    }

    /// An invented title page: the title, "by" and the author, a rule, a
    /// publisher's line, and a first page of text after it.
    private var titlePageRows: [String] {
        [centered(",A ,QUIET ,HARBOUR"), centered("0,JOHN ,SMITH"), centered("333333333333"),
         centered(",PUBLI%$ BY ,ACME"), centered(",SEATTLE"), "", "\u{0C}" + "  ,THE ,FIRST ,CHAPTER"]
    }

    /// The Braille setting's table, Grade 2 UEB, reads the title page, and
    /// the book is listed under its title and author, not its file's name.
    func testANewBRFIsListedUnderItsTitlePagesTitleAndAuthor() throws {
        let url = try brf(named: "000012345.brf", rows: titlePageRows)
        let metadata = ImportedFileMetadata.read(
            from: url, format: .braille, brailleReading: (table: "en-ueb-g2.ctb", fileCode: nil))
        XCTAssertEqual(metadata.title, "A Quiet Harbour")
        XCTAssertEqual(metadata.author, "John Smith")
    }

    /// A BRF with no title page, such as the sample that opens with a chapter, keeps its file's name.
    func testABRFWithoutATitlePageKeepsItsFileNameAndAnUnknownAuthor() throws {
        let url = try brf(named: "just-a-chapter.brf", rows: [centered(",CHAPTER ,ONE"), "", "  ,SOME ,TEXT"])
        let metadata = ImportedFileMetadata.read(
            from: url, format: .braille, brailleReading: (table: "en-ueb-g2.ctb", fileCode: nil))
        XCTAssertEqual(metadata.title, "just-a-chapter")
        XCTAssertEqual(metadata.author, Book.unknownAuthor)
    }

    /// A table the book cannot be read with leaves the file's name, never a refusal.
    func testAnUnknownTableLeavesTheFileNameAndNeverFails() throws {
        let url = try brf(named: "named.brf", rows: titlePageRows)
        let metadata = ImportedFileMetadata.read(
            from: url, format: .braille, brailleReading: (table: "no-such-table.ctb", fileCode: nil))
        XCTAssertEqual(metadata.title, "named")
        XCTAssertEqual(metadata.author, Book.unknownAuthor)
    }
}

// MARK: - Telling English Braille, American Edition from UEB (Life of Pi, November 13)

extension BraillePageAnalyzerTests {
    /// The detector's count of pages made of `rows` (North American Braille ASCII).
    private func detectorCount(_ rows: [String]) -> BrailleCodeDetector.Count {
        BrailleCodeDetector.count(of: BrailleFilePages(kind: .brf, pages: [rows.map { cells($0) }]))
    }

    /// "to" and "by" joined to the next word, and "ation" and "ally" inside a
    /// word, are the old code's signs; a book full of them looks like it.
    func testWordsWithTheOldCodesSignsAreCountedAndTheBookLooksOld() {
        // Two words with a joined "to" and "by", then "populN" and "reY" (a capital N or Y after a letter).
        let count = detectorCount(["6GO 0,JOHN POPUL,N RE,Y PLAIN"])
        XCTAssertEqual(count.words, 5)
        XCTAssertEqual(count.hits, 4)
        let book = detectorCount(Array(repeating: "6GO 6BE 0THE 6SEE 6DO 6SAY", count: 3))
        XCTAssertEqual(book.hits, 18)
        XCTAssertTrue(book.looksLikeEBAE)
    }

    /// UEB writes none of those signs: its "!" and closing quote stand alone or end a word,
    /// and its capital sign begins a word.
    func testUEBTextDoesNotLookOld() {
        let count = detectorCount(["THE CAT SAT ON THE MAT6 ,HE SAID0 ,MC,NEIL", "6 0 ,NAME ,YES"])
        XCTAssertEqual(count.hits, 1, "only a capital N after a letter, as in a name, shows a sign")
        XCTAssertFalse(count.looksLikeEBAE)
    }

    /// A UEB passage full of -tion and -ity words (the dots 5-6 sign, ASCII
    /// ";N" and ";Y"), "ff" inside words, closing quotes, "was", "!", and
    /// names with a capital inside them, repeated hundreds of times, does not
    /// look old: a name counts once, however often it stands.
    func testAUEBPassageWithTionItyFFAndInternalCapitalNamesDoesNotLookOld() {
        let line = "NA;N ,MC,NEIL ,MAC,YOUNG C;Y O6ER 0 ,\"HELLO0 STOP6"
        let count = detectorCount(Array(repeating: line, count: 400))
        XCTAssertEqual(count.hits, 2, "the two names, once each")
        XCTAssertFalse(count.looksLikeEBAE)
    }

    /// EBAE's "ation" and "ally" words are many different words, and count each.
    func testManyDifferentAtionAndAllyWordsLookOld() {
        let words = ["POPUL,N", "RE,Y", "NA,N", "TOTAL,Y", "ACT,N", "REAL,Y", "NOT,N", "FINAL,Y", "RAT,N", "LOCAL,Y", "MOT,N"]
        let count = detectorCount([words.joined(separator: " ")])
        XCTAssertEqual(count.hits, 11)
        XCTAssertTrue(count.looksLikeEBAE)
    }

    /// A few such words in a long book are not enough, nor are several
    /// words too few of the book's: the book needs at least ten and one in a hundred.
    func testAFewOrAFractionOfAPercentOfOldSignsDoesNotLookOld() {
        var rows = Array(repeating: "6GO", count: 9)
        XCTAssertFalse(detectorCount(rows).looksLikeEBAE, "nine words are too few")
        rows.append("6GO")
        XCTAssertTrue(detectorCount(rows).looksLikeEBAE, "ten of ten words")
        rows += Array(repeating: "THE CAT SAT ON THE MAT", count: 300)
        XCTAssertFalse(detectorCount(rows).looksLikeEBAE, "ten of 1,810 words is under one in a hundred")
    }
}

// MARK: - What a left-hand page number is (review of Life of Pi, November 13)

extension BraillePageAnalyzerTests {
    /// A list item's "1." (number sign, digit, period) at the start of a
    /// first row is no page number, however often its row repeats.
    func testAListItemNumberAtTheLeftOfARepeatedFirstRowIsNoHead() {
        let pages = (0..<4).map { _ in [row(0, "#A4 ,ITEM TEXT"), row(2, "BODY")] }
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        XCTAssertEqual(structure.pages.map(\.braillePageNumber), [nil, nil, nil, nil])
        XCTAssertEqual(structure.blocks.map(\.text).joined().components(separatedBy: cells("#A4")).count - 1, 4)
    }

    /// A letter and up to four digits are a page number: "a10" and "#ABCD".
    func testALetterAndUpToFourDigitsAreALeftPageNumber() {
        let pages = ["A#AJ", "#ABCD", "P#B"].map { left in
            headedPage(left: left, right: "#CA", head: ",HEAD", body: [row(2, "BODY")])
        }
        let structure = BraillePageAnalyzer.structure(of: pages, formatted: true)
        XCTAssertEqual(structure.pages.map(\.braillePageNumber), [cells("A#AJ"), cells("#ABCD"), cells("P#B")])
    }
}

// MARK: - The launch refresh never replaces what the user typed (review of Life of Pi, November 13)

extension BrailleTitlePageImportTests {
    /// What a BRF's title page names, as the refresh reads it.
    private var named: MetadataReading {
        MetadataReading(bookID: UUID(), named: [.title: "Life of Pi", .author: "Yann Martel"])
    }

    /// A braille book listed under the file's name, with `handEdits` as its record.
    private func brfBook(handEdits: Book.HandEdits?, author: String = Book.unknownAuthor) -> Book {
        var book = Book(title: "000058499", author: author, format: .braille, filePath: "/nowhere/000058499.brf", md5Hash: "x")
        book.handEdits = handEdits
        return book
    }

    /// Only braille books are read again for the title page's reader: a row
    /// stamped by the version before it is outdated, a Word document's is
    /// not, and a braille book stamped by the new version is current.
    func testOnlyBrailleBooksAreRefreshedForTheTitlePageReader() {
        var brf = brfBook(handEdits: nil)
        brf.metadataReaderVersion = ImportedFileMetadata.readerVersion
        XCTAssertTrue(LibraryViewModel.needsMetadataRefresh(brf))
        brf.metadataReaderVersion = ImportedFileMetadata.readerVersion(for: .braille)
        XCTAssertFalse(LibraryViewModel.needsMetadataRefresh(brf))
        var document = Book(title: "E", format: .docx, filePath: "/nowhere/e.docx", md5Hash: "y")
        document.metadataReaderVersion = ImportedFileMetadata.readerVersion
        XCTAssertFalse(LibraryViewModel.needsMetadataRefresh(document))
        XCTAssertNotEqual(ImportedFileMetadata.readerVersion(for: .braille), ImportedFileMetadata.readerVersion(for: .docx))
    }

    /// A title or author the user edited stays; the field they did not edit takes the title page's.
    func testTheRefreshKeepsAHandEditedTitleAndAuthor() {
        let edited = brfBook(handEdits: Book.HandEdits(fields: [.title, .author], sinceImport: true), author: "My Author")
        XCTAssertEqual(LibraryViewModel.refreshedValues(of: edited, from: named), [:])
        let titleOnly = brfBook(handEdits: Book.HandEdits(fields: [.title], sinceImport: true))
        XCTAssertEqual(LibraryViewModel.refreshedValues(of: titleOnly, from: named), [.author: "Yann Martel"])
    }

    /// A row with no record of its edits (from before records) gives up only
    /// a placeholder author: a title or an author it holds may be typed, so it stays.
    func testTheRefreshOfARowWithNoRecordKeepsATypedTitleAndAuthor() {
        let typed = brfBook(handEdits: nil, author: "Someone Typed")
        XCTAssertEqual(LibraryViewModel.refreshedValues(of: typed, from: named), [:])
        let placeholder = brfBook(handEdits: nil)
        XCTAssertEqual(LibraryViewModel.refreshedValues(of: placeholder, from: named), [.author: "Yann Martel"])
    }
}

// MARK: - Page numbers where the rules put them (B25)

/// The two layouts of a braille book's page numbers, each read where its
/// rule puts it (research/BRAILLE-PAGE-NUMBERS-2026-11-30.md). The rules:
/// - "BF 2016": BANA, Braille Formats: Principles of Print-to-Braille
///   Transcription, 2016; "BF 2011", its 2011 edition;
/// - "EBAE": BANA, English Braille American Edition, Rule III (Format);
/// - "NLS manual": Library of Congress, Instruction Manual for Braille
///   Transcribing, fifth edition, 2009.
///
/// Every fixture is text written here.
extension BraillePageAnalyzerTests {
    // MARK: Fixtures

    /// A page of a book that shows no print pages: line 1 ends in `number`
    /// (nothing for nil) after `text`, and a second row of text follows.
    private func literaryPage(_ number: String?, _ text: String = "A ROW OF TEXT") -> [String] {
        [number.map { rightAligned($0, text: text) } ?? row(0, text), row(0, "AND ANOTHER ROW")]
    }

    /// A page of a book that shows print pages: line 1 ends in the print
    /// page number `print`, and the last line in the braille page number
    /// `braille`; either may be left off (nil).
    private func formatsPage(print: String?, braille: String?, _ text: String = "A ROW OF TEXT") -> [String] {
        var rows = [print.map { rightAligned($0, text: text) } ?? row(0, text), row(0, "AND ANOTHER ROW")]
        if let braille { rows.append(rightAligned(braille)) }
        return rows
    }

    /// The structure of a formatted book of `pages`.
    private func bookStructure(_ pages: [[String]]) -> BrailleStructure {
        BraillePageAnalyzer.structure(of: pages, formatted: true)
    }

    /// A book of the volumes `volumes`, each a list of pages, as a BARD
    /// package reads its volume files into one book.
    private func volumesBook(_ volumes: [[[String]]]) throws -> BrailleFilePages {
        var book = BrailleFilePages(kind: .brf)
        for (index, pages) in volumes.enumerated() {
            try book.append(volume: BrailleFilePages(kind: .brf, pages: pages), number: index + 1)
        }
        return book
    }

    /// Each of `ascii` as cells, nil kept.
    private func cellsOrNil(_ ascii: [String?]) -> [String?] { ascii.map { $0.map(cells) } }

    // MARK: A book that shows no print pages

    /// NLS manual 17.7a: "consecutive page numbers are placed so that they
    /// end at the right margin of line 1 on every page". Such a book shows
    /// no print page (17.7), so the number is the braille page's, and none
    /// of it is left in the text.
    func testANumberThatEndsLineOneOfEveryPageIsTheBraillePageNumber() {
        let structure = bookStructure(["#A", "#B", "#C", "#D"].map { literaryPage($0) })
        XCTAssertEqual(structure.pages.map(\.braillePageNumber), cellsOrNil(["#A", "#B", "#C", "#D"]))
        XCTAssertEqual(structure.pages.map(\.printPageNumber), [nil, nil, nil, nil])
        XCTAssertEqual(structure.pages.map(\.braillePageLabel), ["1", "2", "3", "4"])
        XCTAssertFalse(structure.blocks.contains { $0.text.contains(cells("#")) })
        XCTAssertEqual(BrailleBookReader.pageStarts(of: structure).map(\.marker.label), ["1", "2", "3", "4"])
    }

    /// The centered year that ends a title page is no page number's column. It
    /// had made a whole book one of 22 cells, which left the page numbers in the
    /// text and read the centered headings as paragraphs.
    func testATitlePagesYearIsNotTheWidthOfABookNumberedOnLineOne() {
        let title = [centered("THE TITLE"), "", centered("#BJJD")]
        let numbers = ["#A", "#B", "#C", "#D", "#E", "#F", "#G", "#H", "#I", "#AJ"]
        let structure = bookStructure([title] + numbers.map { literaryPage($0) })
        XCTAssertEqual(structure.pages.map(\.braillePageNumber), cellsOrNil([nil] + numbers))
        XCTAssertEqual(structure.blocks.first, .heading(level: 1, text: cells("THE TITLE")))
        XCTAssertEqual(structure.blocks.filter { $0.text.contains(cells("#")) }.map(\.text), [cells("#BJJD")])
    }

    /// NLS manual 19.2a: preliminary pages are numbered at the end of line
    /// 1, "each number preceded by the letter p"; 19.3a: Arabic numbering
    /// starts on the first page of text, at the end of line 1.
    func testPreliminaryPagesNumberedWithPOnLineOneAreBraillePages() {
        let structure = bookStructure(["P#A", "P#B", "P#C", "#A", "#B", "#C"].map { literaryPage($0) })
        XCTAssertEqual(structure.pages.map(\.braillePageLabel), ["p1", "p2", "p3", "1", "2", "3"])
        XCTAssertEqual(structure.pages.map(\.printPageNumber), [String?](repeating: nil, count: 6))
    }

    /// NLS manual 17.1d: the running head stands on line 1 of every page,
    /// with the page number after it. The head leaves the text, and the
    /// number is still the braille page's.
    func testARunningHeadBeforeTheLineOneNumberIsDroppedAndTheNumberKept() {
        let pages = ["#A", "#B", "#C", "#D"].map { [rightAligned($0, text: "      ,! ,SALT ,L$G]"), row(0, "A ROW OF TEXT")] }
        let structure = bookStructure(pages)
        XCTAssertEqual(structure.pages.map(\.braillePageLabel), ["1", "2", "3", "4"])
        XCTAssertFalse(structure.blocks.contains { $0.text.contains(cells(",SALT")) })
    }

    /// EBAE Rule III §16: a volume's title page is "counted as Roman numeral
    /// i but should not carry a braille number", the pages after it before
    /// the text are numbered "in uncapitalized Roman numerals", the text
    /// begins at Arabic 1, and its pages are numbered "consecutively
    /// throughout all volumes". BF 2016 §1.15.1f and Appendix E §E.3.4: a
    /// two-sided book may leave the even number off; §E.3.5: every page,
    /// blank ones too, has "an actual or implied" number.
    func testATwoSidedBookOfTwoVolumesNumbersEveryPageAndRunsOn() throws {
        let first: [[String]] = [
            [centered(",! ,SALT ,L$G]")],              // the title page: counted i, not numbered
            literaryPage(nil),                          // ii, the number left off
            literaryPage(";III", ",3T5TS"),             // iii
            literaryPage(nil),                          // iv
            literaryPage("#A"), literaryPage(nil), literaryPage("#C"), literaryPage(nil), literaryPage("#E"),
        ]
        let second: [[String]] = [
            [centered(",! ,SALT ,L$G]")],              // i
            literaryPage(nil),                          // ii
            [rightAligned(";III"), row(0, "A ROW OF TEXT")], // iii, the number alone on its row
            [""],                                       // iv, blank: counted, and no page of the reader
            literaryPage(nil),                          // 7: its number is missing, a slip
            literaryPage(nil),                          // 8
            literaryPage("#I"),                         // 9
            literaryPage(nil),                          // 10
        ]
        let structure = BraillePageAnalyzer.structure(of: try volumesBook([first, second]))
        // Page 6, the blank other side of 5 that ends the first volume, is
        // not in its file; the second volume's text begins at 7.
        XCTAssertEqual(structure.pages.map(\.braillePageLabel),
                       ["i", "ii", "iii", "iv", "1", "2", "3", "4", "5", "i", "ii", "iii", "iv", "7", "8", "9", "10"])
        // Only the numbers the pages write are kept as written.
        XCTAssertEqual(structure.pages.filter { $0.braillePageNumber != nil }.map(\.braillePageLabel),
                       ["iii", "1", "3", "5", "iii", "9"])
        XCTAssertEqual(structure.pages.map(\.printPageNumber), [String?](repeating: nil, count: 17))
        // The Roman numerals are out of the text.
        XCTAssertFalse(structure.blocks.contains { $0.text.contains(cells(";III")) })
        // The reader's pages: the blank page is none, and no label is a count.
        XCTAssertEqual(BrailleBookReader.pageStarts(of: structure).map(\.marker.label),
                       ["i", "ii", "iii", "iv", "1", "2", "3", "4", "5", "i", "ii", "iii", "7", "8", "9", "10"])
    }

    // MARK: A book that shows print pages

    /// BF 2016 §1.11.1: "The print page number is located at the end of
    /// line 1"; §1.11.7: a print page that goes on carries its number again
    /// with an unspaced a, then b, before it; §1.15.1a: the braille page
    /// number stands "at the right margin on the last line". The page is
    /// named by its braille page number, and the print page is kept.
    func testPrintPagesOnLineOneAndBraillePagesOnTheLastLineAreBothKept() {
        let prints = ["#E", "A#E", "B#E", "#F", "A#F"]
        let brailles = ["#A", "#B", "#C", "#D", "#E"]
        let structure = bookStructure(zip(prints, brailles).map { formatsPage(print: $0, braille: $1) })
        XCTAssertEqual(structure.pages.map(\.braillePageNumber), cellsOrNil(brailles))
        XCTAssertEqual(structure.pages.map(\.printPageNumber), cellsOrNil(prints))
        XCTAssertEqual(structure.pages.map(\.printPageLabel), ["5", "a5", "b5", "6", "a6"])
        XCTAssertEqual(structure.pages.map(\.braillePageLabel), ["1", "2", "3", "4", "5"])
        XCTAssertEqual(structure.pages.map(\.impliedBraillePageLabel), [nil, nil, nil, nil, nil])
    }

    /// Line-1 numbers that count the pages are still print page numbers
    /// when the last lines hold numbers too (BF 2016 §1.15.1a): here each
    /// print page fills one braille page.
    func testLineOneNumbersThatCountThePagesArePrintPagesWhenTheLastLinesAreNumbered() {
        let structure = bookStructure((0..<4).map { index in
            formatsPage(print: ["#AJ", "#AA", "#AB", "#AC"][index], braille: ["#A", "#B", "#C", "#D"][index])
        })
        XCTAssertEqual(structure.pages.map(\.printPageNumber), cellsOrNil(["#AJ", "#AA", "#AB", "#AC"]))
        XCTAssertEqual(structure.pages.map(\.braillePageLabel), ["1", "2", "3", "4"])
    }

    /// Print page numbers with continuation letters (BF 2016 §1.11.7) do
    /// not count braille pages, so with no braille page number anywhere they
    /// stay print page numbers, and the pages are named by their places.
    func testLineOneNumbersWithContinuationLettersAreNeverBraillePageNumbers() {
        let prints = ["#E", "A#E", "B#E", "#F", "A#F", "B#F"]
        let structure = bookStructure(prints.map { formatsPage(print: $0, braille: nil) })
        XCTAssertEqual(structure.pages.map(\.printPageNumber), cellsOrNil(prints))
        XCTAssertEqual(structure.pages.map(\.braillePageLabel), [String?](repeating: nil, count: 6))
        XCTAssertEqual(BrailleBookReader.pageStarts(of: structure).map(\.marker.label), ["1", "2", "3", "4", "5", "6"])
    }

    /// BF 2016 §1.15.1b: transcriber-generated pages are t1, t2, with no
    /// print page number (§2.2.1a); §1.15.1c: front matter pages are p1, p2,
    /// and carry their print page number, Roman or Arabic (§2.7.1c);
    /// §1.15.1d: the text begins with braille page 1.
    func testTranscribersAndFrontMatterPagesKeepTheirTAndPNumbers() {
        let structure = bookStructure([
            formatsPage(print: nil, braille: "T#A"), formatsPage(print: nil, braille: "T#B"),
            formatsPage(print: ";III", braille: "P#A"), formatsPage(print: ";IV", braille: "P#B"),
            formatsPage(print: "#A", braille: "#A"), formatsPage(print: "A#A", braille: "#B"),
        ])
        XCTAssertEqual(structure.pages.map(\.braillePageLabel), ["t1", "t2", "p1", "p2", "1", "2"])
        XCTAssertEqual(structure.pages.map(\.printPageNumber), cellsOrNil([nil, nil, ";III", ";IV", "#A", "A#A"]))
        XCTAssertEqual(structure.pages.map(\.printPageLabel), [nil, nil, "iii", "iv", "1", "a1"])
        // The Roman print page numbers are out of the text (§2.7.1c).
        XCTAssertFalse(structure.blocks.contains { $0.text.contains(cells(";I")) })
    }

    /// BF 2016 §1.15.1f: "Some agencies suppress the even braille page
    /// number in interpoint braille"; Appendix E §E.3.3: the print page
    /// number stays on all pages; §E.3.5: the page without a number has an
    /// implied one.
    func testEvenBraillePageNumbersLeftOffTheLastLineAreImplied() {
        let prints = ["#E", "A#E", "B#E", "#F", "A#F", "B#F"]
        let brailles: [String?] = ["#A", nil, "#C", nil, "#E", nil]
        let structure = bookStructure(zip(prints, brailles).map { formatsPage(print: $0, braille: $1) })
        XCTAssertEqual(structure.pages.map(\.braillePageNumber), cellsOrNil(brailles))
        XCTAssertEqual(structure.pages.map(\.impliedBraillePageLabel), [nil, "2", nil, "4", nil, "6"])
        XCTAssertEqual(structure.pages.map(\.braillePageLabel), ["1", "2", "3", "4", "5", "6"])
        XCTAssertEqual(structure.pages.map(\.printPageNumber), cellsOrNil(prints))
    }

    /// BF 2016 §1.15.1d and §2.12.1b: the text of each volume begins with
    /// braille page 1, and the title page of each volume is t1 (§2.2.1b; the
    /// title page of Sample 2-9, any volume's, ends with t1), so a book of
    /// several volumes in this layout numbers each volume from the start.
    func testEachVolumeOfABookThatShowsPrintPagesBeginsAgainAtOne() throws {
        let first = [formatsPage(print: nil, braille: "T#A"), formatsPage(print: "#A", braille: "#A"), formatsPage(print: "A#A", braille: "#B")]
        let second = [formatsPage(print: nil, braille: "T#A"), formatsPage(print: "#B", braille: "#A"), formatsPage(print: "A#B", braille: "#B")]
        let structure = BraillePageAnalyzer.structure(of: try volumesBook([first, second]))
        XCTAssertEqual(structure.pages.map(\.braillePageLabel), ["t1", "1", "2", "t1", "1", "2"])
        XCTAssertEqual(structure.pages.map(\.printPageNumber), cellsOrNil([nil, "#A", "A#A", nil, "#B", "A#B"]))
    }

    // MARK: Numbers that are not guessed

    /// BF 2016 §1.15.2: a braille page number may be repeated or left out,
    /// which a transcriber's note explains. Between two numbers that do not
    /// agree with the pages between them, no number is made up.
    func testAPageBetweenNumbersThatDoNotAgreeGetsNoNumber() {
        let brailles: [String?] = ["#A", nil, "#C", nil, "#F", nil, "#H"]
        let structure = bookStructure(brailles.map { formatsPage(print: nil, braille: $0) })
        XCTAssertEqual(structure.pages.map(\.braillePageLabel), ["1", "2", "3", nil, "6", "7", "8"])
    }

    /// Pages before a book's first number are counted back only to a start
    /// a rule gives, which is 1 (EBAE Rule III §16; BF 2016 §1.15.1d): two
    /// pages before page 3 are 1 and 2, and two pages before page 7 are
    /// not numbered at all.
    func testPagesBeforeTheFirstNumberAreCountedBackOnlyToOne() {
        let toOne = bookStructure([nil, nil, "#C", "#D"].map { formatsPage(print: nil, braille: $0) })
        XCTAssertEqual(toOne.pages.map(\.braillePageLabel), ["1", "2", "3", "4"])
        let toFive = bookStructure([nil, nil, "#G", "#H"].map { formatsPage(print: nil, braille: $0) })
        XCTAssertEqual(toFive.pages.map(\.braillePageLabel), [nil, nil, "7", "8"])
    }

    /// A page after a numbered page is its leaf's other side only in a book
    /// that has shown it leaves numbers off (BF 2016 §1.15.1f): where every
    /// page is numbered, a page without a number keeps none.
    func testAPageAfterTheLastNumberIsNotNumberedWhereEveryPageIs() {
        let structure = bookStructure(["#A", "#B", "#C", nil].map { formatsPage(print: nil, braille: $0) })
        XCTAssertEqual(structure.pages.map(\.braillePageLabel), ["1", "2", "3", nil])
    }

    /// One page whose only number ends its first line says nothing of the
    /// layout, and reads as it always has: a print page number (BF 2016
    /// §1.11.1), and no braille page number.
    func testOneNumberedPageIsReadAsBefore() {
        let structure = bookStructure([literaryPage("#C")])
        XCTAssertEqual(structure.pages.map(\.printPageNumber), cellsOrNil(["#C"]))
        XCTAssertEqual(structure.pages.map(\.braillePageNumber), [nil])
    }

    // MARK: Roman numerals and signs

    /// A front matter page's Roman numeral may have a letter sign (EBAE
    /// Rule III §16) or capital signs. A single unsigned XII followed by
    /// Arabic 2 is ambiguous. Leave it and noncanonical forms in the text.
    func testOnlyAFrontMatterNumeralIsTakenFromTheEndOfLineOne() {
        for (ascii, taken) in [(";XII", true), (",XII", true), (",,XII", true), (";CCCXC", true),
                               ("XII", false), ("FIX", false), ("VX", false),
                               (";IIII", false), (";VX", false), (",,DC", false), (";MIX", false)] {
            let structure = bookStructure([formatsPage(print: ascii, braille: "#A"), formatsPage(print: "#B", braille: "#B")])
            XCTAssertEqual(structure.pages.first?.printPageNumber, taken ? cells(ascii) : nil, ascii)
            XCTAssertEqual(structure.blocks.contains { $0.text.contains(cells(ascii)) }, !taken, ascii)
        }
    }

    /// BF 2016, Sample 2-12, line 1 ends in vii. The following numeral
    /// distinguishes these unsigned UEB page numbers from ordinary text.
    func testConsecutiveUnsignedRomanPrintNumbersAreTakenFromLineOne() {
        for (first, next) in [("VII", "VIII"), ("XII", "XIII")] {
            let structure = bookStructure([formatsPage(print: first, braille: "#A"), formatsPage(print: next, braille: "#B")])
            XCTAssertEqual(structure.pages.map(\.printPageNumber), cellsOrNil([first, next]))
            for number in [first, next] {
                XCTAssertFalse(structure.blocks.contains { $0.text.contains(cells(number)) }, number)
            }
        }
    }

    /// A bare xii still belongs to the text when only two cells separate
    /// it from the previous word. A print page number needs three (BF 2016 §1.11.2).
    func testABareRomanNumeralNeedsThePrintPageGap() {
        /// Fill a 40-cell line up to the chosen gap before its numeral.
        func page(_ number: String, gap: Int, braille: String) -> [String] {
            let words = String(repeating: "A", count: max(0, 40 - gap - number.count))
            return formatsPage(print: number, braille: braille, words)
        }
        let number = "XII"
        let structure = bookStructure([page(number, gap: 2, braille: "#A")])
        XCTAssertNil(structure.pages.first?.printPageNumber)
        XCTAssertTrue(structure.blocks.contains { $0.text.contains(cells(number)) })

        // A lone XII would also stay for lack of a sequence. Establish
        // one first, then vary only the gap before the next number.
        let start = [formatsPage(print: "XII", braille: "#A"), formatsPage(print: "XIII", braille: "#B")]
        let next = "XIV"
        for gap in [2, 3] {
            let book = bookStructure(start + [page(next, gap: gap, braille: "#C")])
            let expected = cellsOrNil(["XII", "XIII", gap == 3 ? next : nil])
            XCTAssertEqual(book.pages.map(\.printPageNumber), expected, "gap \(gap)")
            XCTAssertEqual(book.blocks.contains { $0.text.contains(cells(next)) }, gap == 2, "gap \(gap)")
        }
    }

    /// Without the position on the page to go by, a braille page label
    /// needs a sign: lowercase after a letter sign, capitals after a capital sign.
    func testARomanNumeralPageNumberReadsAsItself() {
        for (ascii, label) in [(";I", "i"), (";III", "iii"), (";XXXIV", "xxxiv"), (",IX", "IX"), (",,IX", "IX"), (";MCMXC", "mcmxc")] {
            XCTAssertEqual(BraillePageNumbers.printLabel(of: cells(ascii)), label, ascii)
        }
        for ascii in ["III", ";", ",", ";IIII", ";IC", ";IXA", ",,,IX", ";;III", ";,V"] {
            XCTAssertNil(BraillePageNumbers.printLabel(of: cells(ascii)), ascii)
        }
    }

    /// BF 2011 §1.14.2 and NLS manual 17.7c and 17.7d: the repetition sign
    /// (dots 5-6) stands unspaced before a repeated braille page number, and
    /// the omission sign (dot 5) before the number after one left out, each
    /// before the p of a front matter number (§1.14.2c). The page is named
    /// by its number.
    func testARepetitionOrOmissionSignBeforeANumberIsPassedOver() {
        for (ascii, label) in [(";#AB", "12"), ("\"#AB", "12"), (";P#C", "p3"), ("\"P#C", "p3")] {
            XCTAssertEqual(BraillePageNumbers.printLabel(of: cells(ascii)), label, ascii)
        }
        // A sign with no number after it, or two signs, is no page number.
        for ascii in [";", "\"", ";\"#A", "\";#A", ";P"] {
            XCTAssertNil(BraillePageNumbers.printLabel(of: cells(ascii)), ascii)
        }
        // The repeated page keeps its number, and the count goes on from it.
        let structure = bookStructure(["#A", nil, "#C", ";#C", nil, "#E"].map { formatsPage(print: nil, braille: $0) })
        XCTAssertEqual(structure.pages.map(\.braillePageLabel), ["1", "2", "3", "3", "4", "5"])
    }

    // MARK: Counting pages

    /// A label counts pages when it is digits, letters and then digits, or
    /// a Roman numeral in one case; any other names its page and counts
    /// nothing. A place gives back its label, and none under 1.
    func testAPageLabelIsAPlaceAmongItsKind() {
        XCTAssertEqual(BraillePageCount(label: "12"), BraillePageCount(kind: .textPage, value: 12))
        XCTAssertEqual(BraillePageCount(label: "p3"), BraillePageCount(kind: .arabic(prefix: "p"), value: 3))
        XCTAssertEqual(BraillePageCount(label: "iv"), BraillePageCount(kind: .roman(capitals: false), value: 4))
        XCTAssertEqual(BraillePageCount(label: "IV"), BraillePageCount(kind: .roman(capitals: true), value: 4))
        for label in ["", "p", "12a", "6-12", "Iv", "iiii", "1234567"] {
            XCTAssertNil(BraillePageCount(label: label), label)
        }
        for label in ["12", "p3", "iv", "IV", "xxxiv"] {
            XCTAssertEqual(BraillePageCount(label: label)?.label, label)
        }
        XCTAssertEqual(BraillePageCount(label: "iii")?.advanced(by: 1).label, "iv")
        XCTAssertEqual(BraillePageCount(label: "t9")?.advanced(by: 1).label, "t10")
        XCTAssertNil(BraillePageCount(label: "2")?.advanced(by: -2).label)
        XCTAssertNil(BraillePageCount(kind: .roman(capitals: true), value: 4000).label)
    }

    /// A run begins at 1 for every kind (EBAE Rule III §16; NLS manual
    /// 19.2a; BF 2016 §2.2.1b and §1.15.1d), and for text also at the one
    /// place it goes on from the last text page of the volume before (EBAE
    /// Rule III §16): the next page, or in a two-sided book the next odd,
    /// right-hand page (BF 2016 Appendix E §E.3.1, §E.3.5). Never two places.
    func testARunOfPagesBeginsOnlyWhereARuleSaysSo() {
        /// Each case: the label, the last text page before, two-sided, and whether a run begins there.
        let cases: [(label: String, after: Int?, twoSided: Bool, begins: Bool)] = [
            ("1", nil, false, true), ("i", 40, false, true), ("p1", 40, true, true), ("t1", nil, true, true),
            // One-sided: the next page, and no other.
            ("41", 40, false, true), ("42", 40, false, false), ("42", 41, false, true), ("43", 41, false, false),
            // Two-sided: after an even page the next; after an odd one, past its blank back.
            ("41", 40, true, true), ("42", 40, true, false), ("43", 41, true, true), ("42", 41, true, false),
            // No page before to go on from, or a kind that begins only at 1.
            ("40", 40, false, false), ("41", nil, false, false), ("ii", nil, false, false), ("p41", 40, false, false),
        ]
        for test in cases {
            let begins = BraillePageCount(label: test.label)?.startsARun(after: test.after, twoSided: test.twoSided)
            XCTAssertEqual(begins, test.begins, "\(test.label) after \(test.after.map { "\($0)" } ?? "none"), two-sided \(test.twoSided)")
        }
    }

    /// Between a number and one of another kind, a two-sided book's gap is
    /// read with the back of the numbered leaf (BF 2016 §1.15.1f), or, when
    /// that page is missing from the file, without it; a volume's text goes
    /// on from the volume before at the next odd, right-hand page (EBAE Rule
    /// III §16; BF 2016 Appendix E §E.3.1, §E.3.5). The first volume here
    /// ends at 6, so the second volume's text begins at 7.
    func testAGapIsNamedOnlyWhenOneReadingExplainsAllOfIt() throws {
        let first: [[String]] = [
            [centered(",! ,SALT ,L$G]")], literaryPage(nil), literaryPage(";III"), literaryPage(nil),
            literaryPage("#A"), literaryPage(nil), literaryPage("#C"), literaryPage(nil), literaryPage("#E"), literaryPage(nil),
        ]
        // The blank back of iii is missing, and page 7 writes no number: the
        // gap reads as 7 and 8 without the back, and as iv and 8 with it,
        // which would put the text's first page on 8, a left-hand page.
        let missingBack: [[String]] = [
            [centered(",! ,SALT ,L$G]")], literaryPage(nil), literaryPage(";III"),
            literaryPage(nil), literaryPage(nil), literaryPage("#I"), literaryPage(nil),
        ]
        let read = BraillePageAnalyzer.structure(of: try volumesBook([first, missingBack]))
        XCTAssertEqual(read.pages.map(\.braillePageLabel),
                       ["i", "ii", "iii", "iv", "1", "2", "3", "4", "5", "6", "i", "ii", "iii", "7", "8", "9", "10"])
        // Three unnumbered pages before 11: with the back the text would
        // begin at 9, and without it at 8, where it goes on at 7. No
        // reading explains the gap, so no page in it is named, the back
        // included.
        let neither: [[String]] = [
            [centered(",! ,SALT ,L$G]")], literaryPage(nil), literaryPage(";III"),
            literaryPage(nil), literaryPage(nil), literaryPage(nil), literaryPage("#AA"),
        ]
        let unread = BraillePageAnalyzer.structure(of: try volumesBook([first, neither]))
        XCTAssertEqual(unread.pages.suffix(7).map(\.braillePageLabel), ["i", "ii", "iii", nil, nil, nil, "11"])
    }

    /// NLS manual 17.1d: line 1 holds the running head and the page number
    /// together, so a page whose only row is line 1 loses its head as every
    /// other page does, and keeps its number.
    func testARunningHeadAloneOnItsPageLeavesTheText() {
        let head = "      ,! ,SALT ,L$G]"
        let pages = ["#A", "#B", "#C", "#D"].enumerated().map { index, number in
            index == 2 ? [rightAligned(number, text: head)] : [rightAligned(number, text: head), row(0, "A ROW OF TEXT")]
        }
        let structure = bookStructure(pages)
        XCTAssertEqual(structure.pages.map(\.braillePageLabel), ["1", "2", "3", "4"])
        XCTAssertFalse(structure.blocks.contains { $0.text.contains(cells(",SALT")) },
                       "blocks: \(structure.blocks.map(\.text))")
    }

    // MARK: A PEF

    /// A PEF's pages go through the same reading: one in each layout.
    func testAPEFsPageNumbersAreReadInBothLayouts() {
        var literary = BrailleFilePages(kind: .pef, pages: ["#A", "#B", "#C"].map { literaryPage($0) })
        literary.lineWidth = 40
        XCTAssertEqual(BraillePageAnalyzer.structure(of: literary).pages.map(\.braillePageLabel), ["1", "2", "3"])
        var formats = BrailleFilePages(kind: .pef, pages: [formatsPage(print: "#E", braille: "#A"), formatsPage(print: "A#E", braille: "#B")])
        formats.lineWidth = 40
        let structure = BraillePageAnalyzer.structure(of: formats)
        XCTAssertEqual(structure.pages.map(\.braillePageLabel), ["1", "2"])
        XCTAssertEqual(structure.pages.map(\.printPageNumber), cellsOrNil(["#E", "A#E"]))
    }
}
