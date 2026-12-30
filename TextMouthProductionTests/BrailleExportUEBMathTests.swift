import XCTest
@testable import TextMouth
@testable import TextMouthExport
@testable import TextMouthParsers

/// End-to-end BRF and PEF exports of documents containing equations with UEB
/// tables (`en-ueb-g2.ctb`, `en-ueb-g1.ctb`), non-UEB tables (`en_US.tbl`),
/// long-equation line division (ICEB GTM 1.4.2), byte-for-byte identity for
/// equation-free documents, and re-import through `BrailleBookReader`.
///
/// Shared with the iPhone's unit bundle (`project.yml`).
final class BrailleExportUEBMathTests: XCTestCase {
    /// Builds an `Equation` from stored Presentation MathML.
    private func equation(_ innerMathML: String) throws -> Equation {
        try XCTUnwrap(EquationXML.equation(in: Data("<math>\(innerMathML)</math>".utf8)))
    }

    /// Exports a document covering an inline equation with surrounding emphasis,
    /// a standalone equation, a heading, an ordered list item, a table cell, a
    /// long equation exceeding a 40-cell line, an equation whose cells would be
    /// altered by liblouis's `en-ueb-math.ctb` pass2 if unprotected, and an
    /// unsupported matrix equation falling back to its plain reading.
    func testBRFAndPEFExportWithContractedAndUncontractedUEB() throws {
        let quad = try equation("<mi>x</mi><mo>=</mo><mfrac><mrow><mo>−</mo><mi>b</mi><mo>±</mo><msqrt><mrow><msup><mi>b</mi><mn>2</mn></msup><mo>−</mo><mn>4</mn><mi>a</mi><mi>c</mi></mrow></msqrt></mrow><mrow><mn>2</mn><mi>a</mi></mrow></mfrac>")
        let frac = try equation("<mfrac><mrow><mi>a</mi><mo>+</mo><mi>b</mi></mrow><mrow><mi>c</mi><mo>+</mo><mi>d</mi></mrow></mfrac>")
        let headingEq = try equation("<msup><mi>x</mi><mn>2</mn></msup><mo>+</mo><mn>1</mn>")
        let listEq = try equation("<mi>y</mi><mo>=</mo><mi>x</mi><mo>+</mo><mn>4</mn><mi>c</mi>")
        let tableEq = try equation("<msqrt><mn>25</mn></msqrt><mo>=</mo><mn>5</mn>")
        // Cells contain ⠨⠔⠣⠲⠲⠜, which en-ueb-math.ctb pass2 strips if sent unprotected.
        let doubleDot = try equation("<mover accent=\"true\"><mi>x</mi><mo>¨</mo></mover>")
        // 14-term sum exceeding a 40-cell line: must break before ⠐⠖, never mid-number or mid-indicator.
        let longInner = (1...14).map { "<mn>\($0)</mn>" }.joined(separator: "<mo>+</mo>")
        let longEq = try equation(longInner)
        // Spatial matrix: UEBMathTranslator returns nil, keeping plain reading.
        let matrixEq = try equation("<mo>(</mo><mtable><mtr><mtd><mn>1</mn></mtd><mtd><mn>0</mn></mtd></mtr><mtr><mtd><mn>0</mn></mtd><mtd><mn>1</mn></mtd></mtr></mtable><mo>)</mo>")

        let markdown = """
        # Math Notes

        ## Power \(headingEq.markdown)

        We know *carefully* \(frac.markdown) *holds*, and derivative \(doubleDot.markdown) is clear.

        \(quad.markdown)

        1. Solve \(listEq.markdown) now.

        | Case | Formula |
        | --- | --- |
        | Root | \(tableEq.markdown) |

        \(longEq.markdown)

        Matrix \(matrixEq.markdown) stays plain.
        """
        let document = try ExportDocumentWalker.document(
            fromMarkdown: markdown,
            book: ExportBookDetails(title: "Math Notes", author: "Reader", language: "en"),
            options: .pages
        )

        let expectedByTable: [(table: String, contracted: Bool)] = [
            ("en-ueb-g2.ctb", true),
            ("en-ueb-g1.ctb", false),
        ]
        for (table, contracted) in expectedByTable {
            let folder = try makeSandboxDirectory("UEBMath-\(table)")
            let brfURL = folder.appendingPathComponent("book.brf")
            let pefURL = folder.appendingPathComponent("book.pef")
            let options = BrailleExportOptions(table: table)
            try BRFExportWriter().write(document, options: options, to: brfURL, cancellation: BookExportCancellation())
            try PEFExportWriter().write(document, options: options, to: pefURL, cancellation: BookExportCancellation())

            let brfPages = try BrailleFileReader.read(brfURL, as: .brf, code: .northAmerican)
            let pefPages = try BrailleFileReader.read(pefURL, as: .pef)
            let brfAll = brfPages.pages.flatMap { $0 }.joined(separator: "\n")
            let pefAll = pefPages.pages.flatMap { $0 }.joined(separator: "\n")
            XCTAssertEqual(brfAll, pefAll, "BRF and PEF pages must match cell-for-cell for \(table)")

            // Verify every translated equation passed liblouis unchanged into the pages.
            for eq in [quad, frac, headingEq, listEq, tableEq, doubleDot] {
                let expectedCells = try XCTUnwrap(UEBMathTranslator.braille(Data(eq.mathML.utf8), contracted: contracted))
                XCTAssertTrue(pefAll.contains(expectedCells), "Missing UEB cells for \(eq.reading) in \(table)")
            }

            // Surrounding italic emphasis around the inline fraction must remain intact.
            XCTAssertTrue(pefAll.contains("⠨⠂"), "Expected UEB italic word indicator around inline equation in \(table)")

            // Long equation must wrap across rows with continuation starting at `+` (`⠐⠖`)
            // and never split a number sign `⠼` from its digits.
            let longRows = pefPages.pages.flatMap { $0 }.filter { $0.contains("⠼⠁⠐⠖⠼⠃") || $0.contains("⠐⠖⠼⠁⠙") }
            XCTAssertGreaterThanOrEqual(longRows.count, 2, "Expected long equation to divide across lines in \(table)")
            for row in longRows {
                XCTAssertLessThanOrEqual(row.unicodeScalars.count, options.page.cellsPerLine)
                XCTAssertFalse(row.hasSuffix("⠼"), "Never end a line with a number sign in \(table)")
                XCTAssertFalse(row.hasSuffix("⠐"), "Never split two-cell operation sign in \(table)")
                XCTAssertFalse(row.hasSuffix("⠰"), "Never orphan Grade 1 indicator in \(table)")
            }
            if longRows.count >= 2 {
                XCTAssertTrue(longRows[1].hasPrefix("⠐⠖"), "Continuation line should begin before + (GTM 1.4.2) in \(table)")
            }

            XCTAssertFalse(pefAll.unicodeScalars.contains { BrailleCells.usesEightDots($0) }, "No eight-dot sentinel may leak")

            // Read back the actual files. A braille table can recover the words
            // around an equation even when it cannot reconstruct its MathML.
            let imported = try BrailleBookReader.markdown(of: brfURL, table: table)
            XCTAssertEqual(try BrailleBookReader.markdown(of: pefURL, table: table), imported)
            for word in ["Math Notes", "carefully", "derivative", "Matrix", "stays plain"] {
                XCTAssertTrue(imported.contains(word), "Re-import lost \(word) in \(table)")
            }
        }
    }

    /// Offsets count scalars even in styled text. The list mark moves the
    /// equation, a page starts a new block, and a partial selection stays print.
    func testCompleteEquationsKeepTheirPlace() throws {
        let eq = try equation("<msup><mi>x</mi><mn>2</mn></msup>")
        var whole = ExportRun(eq.reading, isStrong: true)
        whole.equation = eq
        var part = whole
        part.text = "x"
        let label = "e\u{301} "
        let runs = [ExportRun(label, isEmphasis: true), whole]
        let page = ExportPageBreak(label: "2", id: "p2")
        let table = ExportTable(rows: [["a", runs.plainText]], hasHeaderRow: false,
                                pictureCells: [ExportPictureCell(row: 0, column: 1, runs: runs)])
        let item = ExportListItem(number: nil, blocks: [.paragraph(runs)])
        let document = ExportDocument(
            book: ExportBookDetails(title: ""),
            titleHeading: ExportHeading(level: 1, runs: [whole], id: "title"),
            blocks: [
                .pageBreak(ExportPageBreak(label: "1", id: "p1")),
                .list(ExportList(isOrdered: true, start: 3, depth: 0, items: [item], style: nil)),
                .table(table),
                .paragraph([part, ExportRun("", pageBreak: page), whole]),
            ]
        )
        let blocks = BrailleExportBlocks.printBlocks(of: document)
        XCTAssertEqual(blocks.map(\.equations.count), [1, 1, 1, 0, 1])
        XCTAssertEqual(blocks.map { $0.equations.first?.range.lowerBound }, [0, 6, 6, nil, 0])
        XCTAssertEqual(blocks.last?.pagesBefore, ["2"])
        XCTAssertEqual(blocks.last?.isContinuation, true)
        for block in blocks {
            for span in block.equations {
                let text = block.block.text.unicodeScalars.dropFirst(span.range.lowerBound).prefix(span.range.count)
                XCTAssertEqual(String(text), eq.reading)
                XCTAssertEqual(span.mathML, eq.mathML)
            }
        }
        let joined = BrailleExportBlocks.printBlocks(of: document, includesPages: false)
        XCTAssertEqual(joined.last?.equations.first?.range.lowerBound, 1)
    }

    /// Each line keeps its own equations, including after an empty line
    /// and a character made of two scalars. The list also adds a prefix.
    func testEquationsAfterLineBreaks() throws {
        let eq = try equation("<mover><mi>x</mi><mo>¨</mo></mover>")
        var run = ExportRun(eq.reading, isStrong: true)
        run.equation = eq
        let lines = ExportBlock.paragraph([run, ExportRun(" e\u{301}\n\nRead "), run, ExportRun("?\n"), run])
        let item = ExportListItem(number: nil, blocks: [lines])
        let document = ExportDocument(book: ExportBookDetails(title: ""), blocks: [
            lines, .list(ExportList(isOrdered: true, start: 2, depth: 0, items: [item], style: nil)),
        ])
        let blocks = BrailleExportBlocks.printBlocks(of: document)
        let folder = try makeSandboxDirectory("UEBLines")
        for table in BrailleTableCatalog.exportTables where table.englishCode == .unified {
            let format = BraillePageFormat(cellsPerLine: 80, numbersPages: false)
            let options = BrailleExportOptions(page: format, table: table.id)
            let pages = try BrailleDocumentWriter.pages(of: blocks, options: options, workingIn: folder)
            let text = pages.flatMap { $0 }.joined(separator: "\n")
            let cells = (table.contraction == .no ? "" : "⠰⠰") + "⠭⠨⠔⠣⠲⠲⠜"
            XCTAssertEqual(text.components(separatedBy: cells).count - 1, 6, table.id)
        }
    }

    /// A literal marker in the book loses its two high dots before the
    /// writer inserts its own. Its emphasis must survive the cleanup.
    func testLiteralMarkerBesideAnEquationStaysPrint() throws {
        let hidden = String(try XCTUnwrap(Unicode.Scalar(0xFDEF)))
        let eq = try equation("<msup><mi>x</mi><mn>2</mn></msup>")
        var run = ExportRun(eq.reading)
        run.equation = eq
        let document = ExportDocument(book: ExportBookDetails(title: ""), blocks: [
            .paragraph([ExportRun("o⣿ok" + hidden + " ", isStrong: true), run]),
            .paragraph([ExportRun("o⠿ok ", isStrong: true), run]),
        ])
        let blocks = BrailleExportBlocks.printBlocks(of: document)
        let folder = try makeSandboxDirectory("UEBLiteral")
        let options = BrailleExportOptions(page: BraillePageFormat(numbersPages: false), table: "en-ueb-g2.ctb")
        let pages = try BrailleDocumentWriter.pages(of: blocks, options: options, workingIn: folder)
        let rows = pages.flatMap { $0 }.filter { !$0.isEmpty }
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first, rows.last)
        let text = try XCTUnwrap(rows.first)
        XCTAssertTrue(text.contains("⠿"))
        XCTAssertTrue(text.hasSuffix("⠭⠰⠔⠼⠃"))
    }

    /// The table should see a word on either side of punctuation (RUEB 7.5–6).
    /// Only the equation itself should differ from the same text with "oak".
    func testEquationPunctuationAndEmphasisInEveryUEBTable() throws {
        let square = "<msup><mi>x</mi><mn>2</mn></msup>"
        let eq = try equation(square)
        // The lower wordsign for inches depends on the punctuation in
        // the following print run, even under emphasis (RUEB 10.5.3–4).
        let measurement = try equation(square + "<mspace/><mi>in</mi>")
        let marks = ["", ".", ",", ";", ":", "!", "?", "??", "?!", "…", "—", "–", "-", "/", " ?", "-?"]
        let pairs = marks.map { ("", $0) } + [("(", ")?"), ("[", "]"), ("{", "}"), ("“", "?”"),
                                              ("‘", "’"), ("«", "»"), ("\"", "\""), ("'", "'")]
        var words: [ExportBlock] = [], formulas: [ExportBlock] = []
        for style: BrailleEmphasis in [[], .italic, .bold, [.bold, .italic]] {
            /// Keep one continuous style through the equation and its punctuation.
            func styled(_ text: String) -> ExportRun {
                ExportRun(text, isEmphasis: style.contains(.italic), isStrong: style.contains(.bold))
            }
            for (open, close) in pairs {
                for (value, unit) in [(eq, ""), (measurement, " in")] {
                    var power = styled(value.reading)
                    power.equation = value
                    words.append(.paragraph([styled("Read \(open)oak\(unit)\(close) now")]))
                    formulas.append(.paragraph([styled("Read \(open)"), power, styled("\(close) now")]))
                }
            }
        }
        let document = ExportDocument(book: ExportBookDetails(title: ""), blocks: words + formulas)
        let blocks = BrailleExportBlocks.printBlocks(of: document)
        let folder = try makeSandboxDirectory("UEBPunctuation")
        let tables = BrailleTableCatalog.exportTables.filter { $0.englishCode == .unified }
        XCTAssertFalse(tables.isEmpty)
        for table in tables {
            let format = BraillePageFormat(cellsPerLine: 80, numbersPages: false)
            let options = BrailleExportOptions(page: format, table: table.id)
            let pages = try BrailleDocumentWriter.pages(of: blocks, options: options, workingIn: folder)
            let rows = pages.flatMap { $0 }.filter { !$0.isEmpty }
            XCTAssertEqual(rows.count, words.count * 2, table.id)
            let power = table.contraction == .no ? "⠭⠔⠼⠃" : "⠭⠰⠔⠼⠃"
            for (control, result) in zip(rows.prefix(words.count), rows.dropFirst(words.count)) {
                XCTAssertTrue(control.contains("⠕⠁⠅"), table.id)
                XCTAssertEqual(result, control.replacingOccurrences(of: "⠕⠁⠅", with: power), table.id)
            }
        }
    }

    /// A single word indicator would leave the equals sign and right
    /// operand outside the typeform (RUEB 9.3–4).
    func testEmphasisCoversEveryWordOfAnEquation() throws {
        let expression = try equation("<mi>x</mi><mo>=</mo><mn>2</mn>")
        let pair = try equation("<mn>2</mn><mspace/><mn>2</mn>")
        /// Only the equation itself is both bold and italic.
        func styled(_ value: Equation) -> ExportBlock {
            var run = ExportRun(value.reading, isEmphasis: true, isStrong: true)
            run.equation = value
            return .paragraph([run])
        }
        let book = ExportDocument(book: ExportBookDetails(title: ""), blocks: [
            .paragraph([ExportRun("oak oak", isEmphasis: true, isStrong: true)]),
            .paragraph([ExportRun("oak oak oak", isEmphasis: true, isStrong: true)]),
            styled(pair), styled(expression),
        ])
        let folder = try makeSandboxDirectory("UEBTypeforms")
        for table in BrailleTableCatalog.exportTables where table.englishCode == .unified {
            let options = BrailleExportOptions(page: BraillePageFormat(numbersPages: false), table: table.id)
            let pages = try BrailleDocumentWriter.pages(of: BrailleExportBlocks.printBlocks(of: book), options: options, workingIn: folder)
            let rows = pages.flatMap { $0 }.filter { !$0.isEmpty }
            XCTAssertEqual(rows.count, 4, table.id)
            let two = try XCTUnwrap(rows.first), three = try XCTUnwrap(rows.dropFirst().first)
            let x = table.contraction == .no ? "⠭" : "⠰⠭"
            XCTAssertEqual(Array(rows.dropFirst(2)), [
                two.replacingOccurrences(of: "⠕⠁⠅", with: "⠼⠃"),
                three.replacingOccurrences(of: "⠕⠁⠅⠀⠕⠁⠅⠀⠕⠁⠅", with: x + "⠀⠐⠶⠀⠼⠃"),
            ], table.id)
        }
    }

    /// A digit beside print a–j needs an indicator across the run boundary.
    /// Splitting the translation would turn 4cm into 43m (RUEB 6.5.2).
    func testUnspacedPrintAndEquationShareNumericMode() throws {
        var four = ExportRun("4"), unit = ExportRun("cm")
        four.equation = try equation("<mn>4</mn>")
        unit.equation = try equation("<mi>cm</mi>")
        // Export drops noncharacters. Translation drops joiners that do
        // not belong to this script. Neither can end numeric mode.
        let hidden = String(try XCTUnwrap(Unicode.Scalar(0xFDEF)))
        let separators = ["", hidden, "\u{200B}", "\u{2060}", "\u{AD}"]
        var paragraphs: [ExportBlock] = []
        for separator in separators {
            paragraphs.append(.paragraph([four, ExportRun(separator + "cm")]))
            paragraphs.append(.paragraph([ExportRun("4" + separator), unit]))
        }
        var expected = Array(repeating: "⠀⠀⠼⠙⠰⠉⠍", count: paragraphs.count)
        // A decimal point or comma can belong to the next print run.
        // Without the letter sign in 4.cm the c would be read as a 3.
        for (mark, cell) in [(".", "⠲"), (",", "⠂")] {
            paragraphs.append(.paragraph([four, ExportRun(mark + "cm")]))
            paragraphs.append(.paragraph([ExportRun("4" + mark), unit]))
            paragraphs.append(.paragraph([four, ExportRun(mark + "3")]))
            expected += ["⠀⠀⠼⠙" + cell + "⠰⠉⠍", "⠀⠀⠼⠙" + cell + "⠰⠉⠍", "⠀⠀⠼⠙" + cell + "⠉"]
        }
        // An unpaired straight double quote after a number is the
        // inch mark in RUEB 3.15.1, even after a numeric fraction.
        var half = ExportRun("1/2")
        half.equation = try equation("<mfrac><mn>1</mn><mn>2</mn></mfrac>")
        for quantity in [four, half] {
            paragraphs.append(.paragraph([quantity, ExportRun("\"")]))
        }
        // Paired quotes around the same number have known direction.
        paragraphs.append(.paragraph([ExportRun("\""), four, ExportRun("\"")]))
        expected += ["⠀⠀⠼⠙⠠⠶", "⠀⠀⠼⠁⠌⠃⠠⠶", "⠀⠀⠦⠼⠙⠴"]
        let book = ExportDocument(book: ExportBookDetails(title: ""), blocks: paragraphs)
        let blocks = BrailleExportBlocks.printBlocks(of: book)
        let folder = try makeSandboxDirectory("UEBMeasure")
        for table in ["en-ueb-g1.ctb", "en-ueb-g2.ctb"] {
            let options = BrailleExportOptions(page: BraillePageFormat(numbersPages: false), table: table)
            let rows = try BrailleDocumentWriter.pages(of: blocks, options: options, workingIn: folder).flatMap { $0 }
            XCTAssertEqual(rows.filter { !$0.isEmpty }, expected, table)
        }
    }

    /// A closing question mark, bracket or quote belongs before the grade 1
    /// terminator even when it comes from the next print run (GTM 1.7.3).
    func testGrade1PassageEndsAfterOutsidePunctuation() throws {
        let eq = try equation(["a", "b", "c"].map { "<msub><mi>x</mi><mi>\($0)</mi></msub>" }.joined(separator: "<mo>=</mo>"))
        var run = ExportRun(eq.reading)
        run.equation = eq
        let document = ExportDocument(book: ExportBookDetails(title: ""), blocks: [
            .paragraph([ExportRun("“"), run, ExportRun("?” Next.")]),
            .paragraph([ExportRun("("), run, ExportRun(").")]),
            .paragraph([run, ExportRun(" ?")]),
            .paragraph([ExportRun("‘"), run, ExportRun("’ Next.")]),
        ])
        let folder = try makeSandboxDirectory("UEBPassage")
        let options = BrailleExportOptions(page: BraillePageFormat(numbersPages: false), table: "en-ueb-g2.ctb")
        let pages = try BrailleDocumentWriter.pages(of: BrailleExportBlocks.printBlocks(of: document), options: options, workingIn: folder)
        let text = pages.flatMap { $0 }.joined(separator: "\n")
        XCTAssertTrue(text.contains("⠉⠦⠴⠰⠄"))
        XCTAssertTrue(text.contains("⠉⠐⠜⠲⠰⠄"))
        XCTAssertTrue(text.contains("⠉⠰⠄⠀⠰⠦"))
        XCTAssertTrue(text.contains("⠉⠠⠴⠰⠄"))
    }

    /// Non-UEB tables keep the plain reading even when equations are present.
    func testNonUEBTableKeepsPlainReading() throws {
        let frac = try equation("<mfrac><mi>a</mi><mi>b</mi></mfrac>")
        var eqRun = ExportRun(frac.reading)
        eqRun.equation = frac
        let doc = ExportDocument(
            book: ExportBookDetails(title: "T"),
            blocks: [.paragraph([ExportRun("Value "), eqRun, ExportRun(".")])]
        )
        let folder = try makeSandboxDirectory("NonUEBMath")
        let options = BrailleExportOptions(table: "en_US.tbl")
        let withEquation = try BrailleDocumentWriter.brf(
            of: BrailleExportBlocks.printBlocks(of: doc), options: options, workingIn: folder
        )
        let plainDoc = ExportDocument(
            book: ExportBookDetails(title: "T"),
            blocks: [.paragraph([ExportRun("Value \(frac.reading).")])]
        )
        let withoutEquation = try BrailleDocumentWriter.brf(
            of: BrailleExportBlocks.printBlocks(of: plainDoc), options: options, workingIn: folder
        )
        XCTAssertEqual(withEquation, withoutEquation)
    }

    /// The reference rows come from the previous writer and the bundled
    /// tables. Rebuilding the reference from today's blocks could hide a loss.
    func testEquationFreeExportIsByteIdentical() throws {
        let item = ExportListItem(blocks: [.paragraph([ExportRun("First item")])])
        let document = ExportDocument(
            book: ExportBookDetails(title: "Plain Book"),
            titleHeading: ExportHeading(level: 1, runs: [ExportRun("Plain Book")], id: "title"),
            blocks: [
                .paragraph([ExportRun("Read this", isEmphasis: true)]),
                .paragraph([ExportRun("Yes", isStrong: true)]),
                .list(ExportList(isOrdered: true, start: 2, depth: 0, items: [item])),
                .table(ExportTable(rows: [["cell", "42"]], hasHeaderRow: false)),
                .paragraph([ExportRun("One fifth, please?")]),
            ]
        )
        let blocks = BrailleExportBlocks.printBlocks(of: document)
        XCTAssertTrue(blocks.allSatisfy { $0.equations.isEmpty })
        let meta = PEFMetadata(title: "Plain Book", author: "", language: "en", identifier: "sample", date: "2026-12-29")
        let folder = try makeSandboxDirectory("ByteIdentical")
        let format = BraillePageFormat(linesPerPage: 12, numbersPages: false)
        let samples = [
            ("en-ueb-g1.ctb", ",PLAIN", ".1,READ .1THIS", "^1,YES", ",FIRST", ",ONE FIFTH1 PLEASE8"),
            ("en-ueb-g2.ctb", ",PLA9", ".1,R1D .1?", "^1,YES", ",F/", ",\"O FIF?1 PL1SE8"),
            ("en_US.tbl", ",PLA9", ".,R1D .?", "_.,YES", ",F/", ",\"O FIF?1 PL1SE8"),
        ]
        for (table, title, italic, bold, first, question) in samples {
            let options = BrailleExportOptions(page: format, table: table)
            let lines = ["              \(title) ,BOOK", "", "  \(italic)", "  \(bold)", "",
                         "#B4 \(first) ITEM", "", "  CELL2 #DB", "  \(question)", "", "", ""]
            let brf = Data(lines.joined(separator: "\r\n").appending("\r\n").utf8)
            let pages = try BrailleFileReader.pages(fromASCII: brf, kind: .brf)
            let pef = try BrailleFileWriter.pef(pages: pages.pages, metadata: meta, format: format)
            XCTAssertEqual(try BrailleDocumentWriter.brf(of: blocks, options: options, workingIn: folder), brf, table)
            XCTAssertEqual(try BrailleDocumentWriter.pef(of: blocks, metadata: meta, options: options, workingIn: folder), pef, table)
        }
    }

    /// The general-purpose word wrapper must never divide a long numeric
    /// fraction blindly. The same plain path covers spatial equations.
    func testNoSafeDivisionAndMatricesKeepTheReading() throws {
        let expressions = try [
            equation("<mfrac><mn>123456789</mn><mn>987654321</mn></mfrac>"),
            equation("<mtable><mtr><mtd><mi>x</mi></mtd></mtr><mtr><mtd><mi>y</mi></mtd></mtr></mtable>"),
        ]
        let folder = try makeSandboxDirectory("UEBPlain")
        for table in ["en-ueb-g1.ctb", "en-ueb-g2.ctb"] {
            let format = BraillePageFormat(cellsPerLine: 18, numbersPages: false)
            let options = BrailleExportOptions(page: format, table: table)
            let paragraphs = expressions.map { eq -> ExportBlock in
                var run = ExportRun(eq.reading)
                run.equation = eq
                return .paragraph([run])
            }
            let document = ExportDocument(book: ExportBookDetails(title: ""), blocks: paragraphs)
            let actual = BrailleExportBlocks.printBlocks(of: document)
            let plain = expressions.map { BraillePrintBlock(.paragraph(text: $0.reading)) }
            let expected = try BrailleDocumentWriter.pages(of: plain, options: options, workingIn: folder)
            XCTAssertFalse(expected.isEmpty)
            XCTAssertEqual(try BrailleDocumentWriter.pages(of: actual, options: options, workingIn: folder), expected)
        }
    }

    /// Run real MathML through the same wrapper that a page uses. The
    /// previous row can lose a cell to a continuation sign (GTM 1.4.3).
    func testLongEquationLineDivisionRules() throws {
        let folder = try makeSandboxDirectory("UEBDivision")
        /// As a runover paragraph, so the whole line is available.
        func wrap(_ markup: String, width: Int) throws -> [String] {
            let value = try equation(markup)
            var run = ExportRun(value.reading)
            run.equation = value
            let document = ExportDocument(book: ExportBookDetails(title: ""), blocks: [.paragraph([run])])
            var block = try XCTUnwrap(BrailleExportBlocks.printBlocks(of: document).first)
            block.isContinuation = true
            let format = BraillePageFormat(cellsPerLine: width, numbersPages: false)
            let options = BrailleExportOptions(page: format, table: "en-ueb-g2.ctb")
            let pages = try BrailleDocumentWriter.pages(of: [block], options: options, workingIn: folder)
            return pages.flatMap { $0 }.filter { !$0.isEmpty }
        }
        /// Operands in a sum, inside either a parenthesis or a fraction.
        func sum(_ values: String, tag: String) -> String {
            values.map { "<\(tag)>\($0)</\(tag)>" }.joined(separator: "<mo>+</mo>")
        }
        let first = "<mo>(</mo>" + sum("12345", tag: "mn") + "<mo>)</mo>"
        let other = "<mo>(</mo>" + sum("6789", tag: "mn") + "<mo>+</mo><mn>10</mn><mo>)</mo>"
        // GTM 1.4.3 divides the product between the parentheses.
        XCTAssertEqual(try wrap(first + other, width: 35), [
            "⠐⠣⠼⠁⠐⠖⠼⠃⠐⠖⠼⠉⠐⠖⠼⠙⠐⠖⠼⠑⠐⠜⠐",
            "⠐⠣⠼⠋⠐⠖⠼⠛⠐⠖⠼⠓⠐⠖⠼⠊⠐⠖⠼⠁⠚⠐⠜",
        ])
        // The numerator fits. Prefer the fraction line to any of the plus signs.
        let top = sum("abcde", tag: "mi"), bottom = sum("fghij", tag: "mi")
        XCTAssertEqual(try wrap("<mfrac><mrow>\(top)</mrow><mrow>\(bottom)</mrow></mfrac>", width: 22), [
            "⠰⠰⠷⠁⠐⠖⠃⠐⠖⠉⠐⠖⠙⠐⠖⠑⠐",
            "⠨⠌⠋⠐⠖⠛⠐⠖⠓⠐⠖⠊⠐⠖⠚⠾",
        ])
        // Folding several blanks must still move the equals sign with its
        // operand, even though the sign alone would have fit the first line.
        let relation = try equation("<mn>1234567890</mn><mo>=</mo><mn>12345</mn>")
        var run = ExportRun(relation.reading)
        run.equation = relation
        let document = ExportDocument(book: ExportBookDetails(title: ""), blocks: [.paragraph([ExportRun("a    "), run])])
        let options = BrailleExportOptions(page: BraillePageFormat(cellsPerLine: 18, numbersPages: false), table: "en-ueb-g2.ctb")
        let blocks = BrailleExportBlocks.printBlocks(of: document)
        let pages = try BrailleDocumentWriter.pages(of: blocks, options: options, workingIn: folder)
        XCTAssertEqual(pages.flatMap { $0 }.filter { !$0.isEmpty }, ["⠀⠀⠁⠀⠼⠁⠃⠉⠙⠑⠋⠛⠓⠊⠚", "⠐⠶⠀⠼⠁⠃⠉⠙⠑"])

        // A long operand should not strand the equals sign on a line of
        // its own when a division before plus would fit beside it.
        let long = try wrap("<mi>x</mi><mo>=</mo>" + sum("123456789", tag: "mn"), width: 18)
        XCTAssertEqual(Array(long.prefix(2)), ["⠰⠭", "⠐⠶⠀⠼⠁⠐⠖⠼⠃⠐⠖⠼⠉⠐⠖⠼⠙"])

        // No grade 1, superscript or numeric indicator loses its operand.
        let powers = zip("abcde", "23456").map { "<msup><mi>\($0)</mi><mn>\($1)</mn></msup>" }.joined()
        XCTAssertEqual(try wrap(powers, width: 18), [
            "⠁⠰⠔⠼⠃⠰⠃⠔⠼⠉⠰⠉⠔⠼⠙⠐",
            "⠰⠙⠔⠼⠑⠰⠑⠔⠼⠋",
        ])
    }
}
