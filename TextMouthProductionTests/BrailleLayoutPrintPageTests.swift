import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Where the pages of the printed book show in the braille (PG15), rule by rule of §1.11 of BANA's Braille Formats (2016):
/// what `BrailleLayout` does with `BrailleLayoutBlock.pagesBefore`. Pages here are 20 cells by 6 lines with no braille page
/// numbers unless a test says otherwise, and the text is braille ASCII.
final class BrailleLayoutPrintPageTests: XCTestCase {
    /// A paragraph of `text` that the pages labelled `pages` begin with.
    private func paragraph(_ text: String, pages: [String] = [], isContinuation: Bool = false) -> BrailleLayoutBlock {
        block(.paragraph(text: brailleCells(text)), pages: pages, isContinuation: isContinuation)
    }

    /// `block` with the pages labelled `pages` before it.
    private func block(_ block: BrailleBlock, pages: [String] = [], isContinuation: Bool = false) -> BrailleLayoutBlock {
        BrailleLayoutBlock(
            block: block, pagesBefore: BraillePrintPageNumber.numbers(for: pages, code: .unified), isContinuation: isContinuation
        )
    }

    /// The pages `blocks` make, in braille ASCII, the blank lines at each page's foot left out.
    private func pages(_ blocks: [BrailleLayoutBlock], cells: Int = 20, lines: Int = 6, numbered: Bool = false) -> [[String]] {
        let format = BraillePageFormat(cellsPerLine: cells, linesPerPage: lines, numbersPages: numbered)
        return BrailleLayout.pages(of: blocks, format: format).map { page in
            XCTAssertEqual(page.count, lines)
            XCTAssertTrue(page.allSatisfy { $0.unicodeScalars.count <= cells }, "\(page.map(brailleASCII))")
            var rows = page.map(brailleASCII)
            while rows.last?.isEmpty == true { rows.removeLast() }
            return rows
        }
    }

    // MARK: - Where the Number Stands

    /// A page that begins with the braille page has its number at the right of line 1 (§1.11.2), with the braille page number
    /// still on the last line.
    func testTheFirstPagesNumberEndsLineOne() {
        XCTAssertEqual(pages([paragraph("ABC", pages: ["1"])]), [["  ABC             #A"]])
        XCTAssertEqual(
            pages([paragraph("ABC", pages: ["12"])], numbered: true),
            [["  ABC            #AB", "", "", "", "", "                  #A"]]
        )
    }

    /// A page that begins below other text has a line of dots 3-6 that ends in its number (§1.11.3), with no blank line of
    /// its own around it (§1.11.3a).
    func testAPageThatBeginsBelowTextHasAnIndicator() {
        XCTAssertEqual(
            pages([paragraph("ABC", pages: ["1"]), paragraph("DEF", pages: ["2"])]),
            [["  ABC             #A", "------------------#B", "  DEF"]]
        )
    }

    /// Three blank cells at least stand between the text of line 1 and the number (§1.11.2): the line is filled that much
    /// shorter, and the lines below it take the whole width.
    func testLineOneKeepsThreeBlankCellsBeforeTheNumber() {
        XCTAssertEqual(
            pages([paragraph("ABCDE FGHIJ K LMNOPQRSTU VWXYZABCD", pages: ["1"])]),
            [["  ABCDE FGHIJ K   #A", "LMNOPQRSTU VWXYZABCD"]]
        )
        XCTAssertEqual(
            pages([paragraph("ABCDE FGHIJ KL MNOPQRSTU", pages: ["1"])]),
            [["  ABCDE FGHIJ     #A", "KL MNOPQRSTU"]]
        )
    }

    /// A word that has no room beside the number leaves it line 1 alone, and the paragraph begins below it, the word whole.
    func testAWordTooLongBesideTheNumberGoesBelowIt() {
        XCTAssertEqual(
            pages([paragraph("ABCDEFGHIJKLMNOPQR", pages: ["1"])]), [["                  #A", "  ABCDEFGHIJKLMNOPQR"]]
        )
    }

    /// Each braille page a print page goes on to has its number after a letter, "a" for the first (§1.11.7), and twice the
    /// letter past "z". Past "zz" the rule names no letters, and the page has no number.
    func testContinuedPagesHaveLetters() {
        let blocks = (1...29).map { _ in paragraph("ABC") }
        let made = pages([paragraph("ABC", pages: ["7"])] + blocks, lines: 4)
        XCTAssertEqual(made.compactMap(\.first), [
            "  ABC             #G", "  ABC            A#G", "  ABC            B#G", "  ABC            C#G",
            "  ABC            D#G", "  ABC            E#G", "  ABC            F#G", "  ABC            G#G",
        ])
        let long = pages([paragraph("ABC", pages: ["7"])] + Array(repeating: paragraph("ABC"), count: 4 * 55), lines: 4)
        XCTAssertEqual(long.dropFirst(26).prefix(3).compactMap(\.first), [
            "  ABC            Z#G", "  ABC           AA#G", "  ABC           BB#G",
        ])
        XCTAssertEqual(long.dropFirst(52).prefix(3).compactMap(\.first), ["  ABC           ZZ#G", "  ABC", "  ABC"])
    }

    // MARK: - Pages Without a Number or Text

    /// A page without a number has a whole line of dots 3-6 where it begins (§1.11.6a), and the braille pages it goes on to
    /// have no print page number.
    func testAPageWithoutANumber() {
        XCTAssertEqual(
            pages([paragraph("ABC", pages: ["1"]), paragraph("DEF", pages: ["Plate"])] + (1...4).map { _ in paragraph("GHI") }),
            [["  ABC             #A", "--------------------", "  DEF", "  GHI", "  GHI", "  GHI"], ["  GHI"]]
        )
        // A book that opens with one shows nothing: no page changes there.
        XCTAssertEqual(pages([paragraph("ABC", pages: ["Cover"])]), [["  ABC"]])
    }

    /// Pages with no text are told with the next that has some (§1.11.8d), whose own number alone goes on to the next braille
    /// page (§1.11.8a); pages after the last text, on which there is none, are left out.
    func testPagesWithoutText() {
        XCTAssertEqual(
            pages([paragraph("ABC", pages: ["4", "5"])] + (1...6).map { _ in paragraph("DEF") }).compactMap(\.first),
            ["  ABC          #D-#E", "  DEF            A#E"]
        )
        XCTAssertEqual(
            pages([paragraph("ABC", pages: ["1"]), paragraph("", pages: ["2"]), paragraph("DEF", pages: ["3"]), paragraph("", pages: ["4"])]),
            [["  ABC             #A", "---------------#B-#C", "  DEF"]]
        )
    }

    // MARK: - Page Breaks and Blank Lines

    /// An indicator never ends a braille page: where there is no room for it and a line of text, the page begins on the next
    /// (§1.11.4), and with a heading, which must keep a line of text with it, for that too.
    func testAnIndicatorIsNeverTheLastLine() {
        let five = (1...5).map { _ in paragraph("ABC") }
        XCTAssertEqual(
            pages(five + [paragraph("DEF", pages: ["2"])]),
            [Array(repeating: "  ABC", count: 5), ["  DEF             #B"]]
        )
        XCTAssertEqual(
            pages(five.dropLast() + [paragraph("DEF", pages: ["2"])]),
            [Array(repeating: "  ABC", count: 4) + ["------------------#B", "  DEF"]]
        )
        // The indicator, a blank line, the heading, and a line of text need four lines.
        let heading = block(.heading(level: 3, text: brailleCells("HEAD")), pages: ["2"])
        XCTAssertEqual(
            pages(five.dropLast(2) + [heading, paragraph("DEF")]),
            [Array(repeating: "  ABC", count: 3), ["    HEAD          #B", "  DEF"]]
        )
        XCTAssertEqual(
            pages(five.dropLast(3) + [heading, paragraph("DEF")]),
            [["  ABC", "  ABC", "------------------#B", "", "    HEAD", "  DEF"]]
        )
    }

    /// The indicator "does not affect the use of blank lines" (§1.11.3a): one after the text above stays above it, one before
    /// the text below stays below it, and there is only one where there would be both (§1.11.3d). A list has one after the
    /// indicator (§8.3.2b), also below a heading that no blank line follows otherwise.
    func testBlankLinesAroundAnIndicator() {
        let title = block(.heading(level: 1, text: brailleCells("ABCDEF")))
        let item = block(.listItem(depth: 1, text: brailleCells("ITEM")), pages: ["2"])
        let section = block(.heading(level: 3, text: brailleCells("HEAD")))
        XCTAssertEqual(
            pages([title, paragraph("DEF", pages: ["2"])], lines: 8),
            [["       ABCDEF", "", "------------------#B", "  DEF"]]
        )
        XCTAssertEqual(
            pages([title, block(section.block, pages: ["2"]), paragraph("DEF")], lines: 8),
            [["       ABCDEF", "------------------#B", "", "    HEAD", "  DEF"]]
        )
        XCTAssertEqual(
            pages([paragraph("ABC"), section, item, paragraph("DEF")], lines: 10),
            [["  ABC", "", "    HEAD", "------------------#B", "", "ITEM", "", "  DEF"]]
        )
        // Between two items there is no blank line to keep.
        XCTAssertEqual(
            pages([block(.listItem(depth: 1, text: brailleCells("ITEM"))), item], lines: 8),
            [["ITEM", "------------------#B", "ITEM"]]
        )
    }

    /// A page that begins in the middle of a paragraph parts it, and what follows goes on at the runover lines' margin.
    func testAPageThatBeginsInsideAParagraph() {
        XCTAssertEqual(
            pages([paragraph("ABC DEF", pages: ["1"]), paragraph("GHI JKL", pages: ["2"], isContinuation: true)]),
            [["  ABC DEF         #A", "------------------#B", "GHI JKL"]]
        )
        let item = BrailleBlock.listItem(depth: 1, text: brailleCells("ABC"))
        XCTAssertEqual(
            pages([block(item), block(item, pages: ["2"], isContinuation: true)]), [["ABC", "------------------#B", "  ABC"]]
        )
    }

    /// A centered heading on line 1 stays centered, and is wrapped so that its first line has the three blank cells before
    /// the number too (§4.4.2).
    func testACenteredHeadingBesideTheNumber() {
        let short = block(.heading(level: 1, text: brailleCells("ABCDEF")), pages: ["1"])
        XCTAssertEqual(pages([short]), [["       ABCDEF     #A"]])
        let long = block(.heading(level: 1, text: brailleCells("ABCD EFGH IJKL MNOPQR")), pages: ["1"])
        let made = pages([long], cells: 28).first ?? []
        XCTAssertEqual(made.count, 2, "\(made)")
        XCTAssertTrue(made.first?.hasSuffix("   #A") == true && made.first?.count == 28, "\(made)")
        XCTAssertEqual(made.joined(separator: " ").split(separator: " ").joined(separator: " "), "ABCD EFGH IJKL #A MNOPQR")
    }

    // MARK: - Reading It Back

    /// Passes the laid-out cells through both file formats, including their
    /// form feeds or page elements and blank lines, before reading the text.
    private func readBoth(
        _ pages: [[String]], format: BraillePageFormat, code: EnglishBrailleCode? = .unified,
        file: StaticString = #filePath, line: UInt = #line
    ) throws -> BrailleStructure {
        let metadata = PEFMetadata(title: "Test", author: "", language: "en", identifier: "test", date: "2026-12-26")
        let brf = try BrailleFileReader.pages(fromASCII: BrailleFileWriter.brf(pages: pages), kind: .brf)
        let pef = try BrailleFileReader.pages(fromPEF: BrailleFileWriter.pef(pages: pages, metadata: metadata, format: format))
        let read = BraillePageAnalyzer.structure(of: brf, code: code)
        XCTAssertEqual(read, BraillePageAnalyzer.structure(of: pef, code: code), file: file, line: line)
        return read
    }

    /// A repeated paragraph opening beside a print page number is still
    /// text. Each of these twelve identical paragraphs must survive.
    func testRepeatedParagraphsBesidePrintPageNumbersAreNotRunningHeads() throws {
        let blocks = [paragraph("AGAIN", pages: ["7"])] + Array(repeating: paragraph("AGAIN"), count: 11)
        let format = BraillePageFormat(cellsPerLine: 20, linesPerPage: 4)
        let read = try readBoth(BrailleLayout.pages(of: blocks, format: format), format: format)
        XCTAssertEqual(read.blocks, blocks.map(\.block))
        XCTAssertEqual(read.pages.compactMap(\.printPageNumber).map(brailleASCII), ["#G", "A#G", "B#G", "C#G"])
        XCTAssertEqual(read.pages.compactMap(\.braillePageLabel), ["1", "2", "3", "4"])
    }

    /// Where the indicator and a line of text have no room, the line left at the page's foot is blank (§1.11.4). A paragraph
    /// that the print page cuts there reads back whole, and a list that begins with the page stays apart from the text above.
    func testAParagraphCutAboveABlankLineReadsBackWhole() throws {
        let format = BraillePageFormat(cellsPerLine: 20, linesPerPage: 6)
        let before = [paragraph("NORTH", pages: ["1"]), paragraph("SOUTH"), paragraph("EAST")]
        let cut = before + [paragraph("ABC DEF"), paragraph("GHI JKL", pages: ["2"], isContinuation: true), paragraph("WEST")]
        let laidOut = BrailleLayout.pages(of: cut, format: format)
        XCTAssertEqual(laidOut.map { $0.dropLast().last }, ["", ""])
        XCTAssertEqual(try readBoth(laidOut, format: format).blocks.map { brailleASCII($0.text) }, ["NORTH", "SOUTH", "EAST", "ABC DEF GHI JKL", "WEST"])
        let list = before + [paragraph("ABC DEF3"), block(.listItem(depth: 1, text: brailleCells("ITEM")), pages: ["2"])]
        let apart = try readBoth(BrailleLayout.pages(of: list, format: format), format: format)
        XCTAssertEqual(apart.blocks.map { brailleASCII($0.text) }, ["NORTH", "SOUTH", "EAST", "ABC DEF3", "ITEM"])
    }

    /// Dots 36 can be text. A row with nothing below it but a footer, a
    /// row on its own and a rule in an unpaginated text must all survive.
    func testHyphensNeedTheContextOfAPrintPageChange() throws {
        let format = BraillePageFormat(cellsPerLine: 20, linesPerPage: 4)
        let rule = String(repeating: "-", count: format.cellsPerLine)
        for rows in [
            [rule, "", "", ""],
            ["  NORTH           #A", rule, "", "                  #A"],
            ["NORTH", rule, "SOUTH", ""],
        ] {
            let read = try readBoth([rows.map(brailleCells)], format: format)
            XCTAssertTrue(read.blocks.contains { brailleASCII($0.text).contains(rule) }, "\(rows)")
        }

        // At a page change the same cells have text below them and a
        // print number above them. Only the words are part of the book.
        let blocks = [paragraph("NORTH", pages: ["1"]), paragraph("SOUTH", pages: ["Plate"])]
        let read = try readBoth(BrailleLayout.pages(of: blocks, format: format), format: format)
        XCTAssertEqual(read.blocks, blocks.map(\.block))
        XCTAssertEqual(read.pages.first?.printPageNumber, brailleCells("#A"))
    }

    /// The shortest page with a footer has only three lines of text.
    /// An unnumbered change line must never occupy a page by itself.
    func testUnnumberedIndicatorStaysWithItsTextOnTheShortestPage() throws {
        let first = [paragraph("NORTH", pages: ["1"]), paragraph("SOUTH"), paragraph("WEST")]
        let item = block(.listItem(depth: 1, text: brailleCells("LONG FIRST LIST ITEM HERE")), pages: ["Plate"])
        let format = BraillePageFormat(cellsPerLine: 20, linesPerPage: 4)
        let laidOut = BrailleLayout.pages(of: first + [item], format: format)
        XCTAssertEqual(laidOut.count, 2)
        XCTAssertEqual(laidOut.last?.map(brailleASCII), ["--------------------", "LONG FIRST LIST ITEM", "  HERE", "                  #B"])
        let read = try readBoth(laidOut, format: format)
        XCTAssertEqual(read.blocks.map { brailleASCII($0.text) }.joined(separator: " "), "NORTH SOUTH WEST LONG FIRST LIST ITEM HERE")

        for level in [1, 3] {
            let heading = block(.heading(level: level, text: brailleCells("TITLE")), pages: ["Plate"])
            let result = pages(first + [heading, paragraph("HERE")], lines: 4, numbered: true)
            XCTAssertEqual(result.count, 2)
            XCTAssertEqual(result.last?.first, "--------------------")
            XCTAssertEqual(result.last?.dropFirst(2).first, "  HERE")
        }
    }

    /// A single line of text on a padded last page can still carry the
    /// print page number. No braille footer was requested for this book.
    func testShortFinalPageWithoutABrailleFooterKeepsItsPrintNumber() throws {
        let blocks = [paragraph("ONE", pages: ["1"]), paragraph("TWO", pages: ["Plate"]), paragraph("THREE", pages: ["3"])]
        let format = BraillePageFormat(cellsPerLine: 20, linesPerPage: 4, numbersPages: false)
        let read = try readBoth(BrailleLayout.pages(of: blocks, format: format), format: format)
        XCTAssertEqual(read.blocks, blocks.map(\.block))
        XCTAssertEqual(read.pages.compactMap(\.printPageNumber).map(brailleASCII), ["#A", "#C"])
        XCTAssertTrue(read.pages.compactMap(\.braillePageNumber).isEmpty)
    }

    /// A number after a long hyphenated word is no pair of page numbers.
    /// Neither the first row nor the footer can lose the word.
    func testSectionReferencesAreNotPageRanges() throws {
        let format = BraillePageFormat(cellsPerLine: 20, linesPerPage: 4)
        let rows = ["  WORD    SECTION-#A", "LEFT", "", "  END     SECTION-#B"].map(brailleCells)
        let read = try readBoth([rows], format: format)
        XCTAssertNil(read.pages.first?.printPageNumber)
        XCTAssertNil(read.pages.first?.braillePageNumber)
        XCTAssertEqual(read.blocks.map { brailleASCII($0.text) }, ["WORD SECTION-#A LEFT", "END SECTION-#B"])
    }

    /// A lettered number can take more than eight cells. A pair of
    /// facing pages keeps both numbers on every continuation (§1.12.1).
    func testLongPrintNumbersRoundTrip() throws {
        let format = BraillePageFormat(cellsPerLine: 20, linesPerPage: 4)
        let blocks = [paragraph("NORTH", pages: ["S123456"]), paragraph("SOUTH", pages: ["1000", "1001"])]
        let read = try readBoth(BrailleLayout.pages(of: blocks, format: format), format: format)
        XCTAssertEqual(read.blocks, blocks.map(\.block))
        XCTAssertEqual(read.pages.compactMap(\.printPageNumber).map(brailleASCII), [",S#ABCDEF"])
        XCTAssertEqual(read.pages.flatMap(\.printPageChanges).map(brailleASCII), ["#AJJJ-#AJJA"])

        let facing = [paragraph("NORTH", pages: ["1000-10001"])] + Array(repeating: paragraph("AGAIN"), count: 55)
        let continued = try readBoth(BrailleLayout.pages(of: facing, format: format), format: format)
        let numbers = continued.pages.compactMap(\.printPageNumber).map(brailleASCII)
        XCTAssertEqual(continued.blocks, facing.map(\.block))
        XCTAssertEqual(numbers.count, 28)
        XCTAssertEqual(numbers.last, "AA#AJJJ-#AJJJA")
        XCTAssertEqual(continued.pages.last?.printPageLabel, "aa1000-10001")
    }

    /// Plain words at the margin and a few hyphens before a letter do
    /// not establish a Roman number. Check older English codes as well.
    func testWordsThatCouldBeRomanNumbersStayInTheText() throws {
        let format = BraillePageFormat(cellsPerLine: 20, linesPerPage: 4)
        for code: EnglishBrailleCode? in [.unified, .american, .british, nil] {
            for word in ["I", "XII", "DIV", "FIX", "SIX"] {
                let first = "  WORD".padding(toLength: format.cellsPerLine - word.count, withPad: " ", startingAt: 0) + word
                let rows = [first, "---I", "LEFT", "                  #A"].map(brailleCells)
                let read = try readBoth([rows], format: format, code: code)
                XCTAssertEqual(read.blocks.map { brailleASCII($0.text) }, ["WORD \(word) ---I LEFT"])
                XCTAssertNil(read.pages.first?.printPageNumber, word)
                XCTAssertEqual(read.pages.first?.printPageChanges, [], word)
            }
        }
    }

    /// The same hyphen that joins numbers on a change line can join
    /// Roman numbers at the top of the page (§1.11.8).
    func testCombinedRomanPagesReadBackAtTheTopAndInTheMiddle() throws {
        let blocks = [
            paragraph("NORTH", pages: ["i", "ii"]), paragraph("SOUTH", pages: ["iii", "iv"]),
            paragraph("EAST", pages: ["v"]), paragraph("WEST", pages: ["vi"]),
        ]
        let format = BraillePageFormat(cellsPerLine: 20, linesPerPage: 4)
        let read = try readBoth(BrailleLayout.pages(of: blocks, format: format), format: format)
        XCTAssertEqual(read.blocks, blocks.map(\.block))
        XCTAssertEqual(read.pages.compactMap(\.printPageNumber).map(brailleASCII), ["I-II", ";V"])
        XCTAssertEqual(read.pages.compactMap(\.printPageLabel), ["i-ii", "v"])
        XCTAssertEqual(read.pages.flatMap(\.printPageChanges).map(brailleASCII), ["III-IV", "VI"])
    }

    /// The letters before ix form real words at f and s. The preceding
    /// pages establish the sequence right through z and the double letters.
    func testRomanContinuationLettersAreReadOnlyInSequence() throws {
        let blocks = [paragraph("FIRST", pages: ["ix"])] + Array(repeating: paragraph("AGAIN"), count: 3 * 53 - 1)
        let format = BraillePageFormat(cellsPerLine: 20, linesPerPage: 4)
        let read = try readBoth(BrailleLayout.pages(of: blocks, format: format), format: format)
        XCTAssertEqual(read.blocks, blocks.map(\.block))
        let numbers = read.pages.compactMap(\.printPageNumber).map(brailleASCII)
        XCTAssertEqual(numbers.count, 53)
        XCTAssertEqual(numbers.dropFirst(6).first, "FIX")
        XCTAssertEqual(numbers.dropFirst(19).first, "SIX")
        XCTAssertEqual(numbers.last, "ZZIX")
        XCTAssertEqual(read.pages.last?.printPageLabel, "zzix")
    }

    /// Sample i–v and av of §1.11.8a. The continuation makes the v
    /// part of a word, so it can come without a grade 1 indicator.
    func testContinuedRomanNumberMayLoseItsGradeOneIndicator() throws {
        let format = BraillePageFormat(cellsPerLine: 20, linesPerPage: 4)
        let rows = [
            ["  NORTH         I-;V", "", "", "                  #A"],
            ["  SOUTH           AV", "", "", "                  #B"],
        ].map { $0.map(brailleCells) }
        let read = try readBoth(rows, format: format)
        XCTAssertEqual(read.blocks.map { brailleASCII($0.text) }, ["NORTH", "SOUTH"])
        XCTAssertEqual(read.pages.compactMap(\.printPageNumber).map(brailleASCII), ["I-;V", "AV"])
    }

    /// The layout of a book of several volumes must count the same
    /// Roman print numbers as a volume read on its own.
    func testRomanPagesCountInTheLayoutOfSeveralVolumes() throws {
        let rows = [
            ["  NORTH          III", "", "", "                  #A"],
            ["  SOUTH           IV", "--------------------", "  EAST", "                  #B"],
        ].map { $0.map(brailleCells) }
        var book = BrailleFilePages(kind: .brf)
        try book.append(volume: BrailleFilePages(kind: .brf, pages: rows))
        let next = ["  WEST", "", "", "                  #C"].map(brailleCells)
        try book.append(volume: BrailleFilePages(kind: .brf, pages: [next]))
        let read = BraillePageAnalyzer.structure(of: book, code: .unified)
        XCTAssertEqual(read.blocks.map { brailleASCII($0.text) }, ["NORTH", "SOUTH", "EAST", "WEST"])
        XCTAssertEqual(read.pages.compactMap(\.printPageNumber).map(brailleASCII), ["III", "IV"])
    }

    /// TextMouth's own reader takes the numbers and the lines of dots 3-6 for page numbers and not for text: the paragraphs
    /// read back as they were, and each numbered page is found where it begins, the front matter's Roman numerals and a
    /// number of two pages among them.
    func testTheNumbersReadBackAsPages() throws {
        let starts = [["iv"], ["v"], ["1"], ["2", "3"], ["Plate"], ["5"]]
        let letters = Array("BFGHJKNPQRSTW")
        let blocks = zip(letters, starts).flatMap { section, labels in
            letters.enumerated().map { place, letter in
                paragraph("DELTA \(section)\(letter) EPSILON", pages: place == 0 ? labels : [])
            }
        }
        let format = BraillePageFormat(cellsPerLine: 30, linesPerPage: 10, numbersPages: true)
        let read = try readBoth(BrailleLayout.pages(of: blocks, format: format), format: format)
        XCTAssertEqual(read.blocks.map { brailleASCII($0.text) }, blocks.map { brailleASCII($0.block.text) })

        // Line 1's number is a page that begins there or, after a letter, one that goes on.
        let found = read.pages.flatMap { [$0.printPageNumber].compactMap(\.self) + $0.printPageChanges }.map(brailleASCII)
        XCTAssertEqual(found.filter { ["IV", ";V", "#A", "#B-#C", "#E"].contains($0) }, ["IV", ";V", "#A", "#B-#C", "#E"], "\(found)")
    }
}
