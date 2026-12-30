import XCTest
@testable import TextMouth
@testable import TextMouthExport
@testable import TextMouthParsers

/// Emphasis through braille and back (October 21, 2026): a book whose
/// content.md has italic, bold, and both is exported to BRF through the
/// Export dialog's own writer, then read back as a braille book is imported
/// (`BrailleBookReader.markdown`). The user asked that reading braille keep
/// "all text formatting extractable from the braille", and that exported
/// braille mark italics.
///
/// - **UEB** writes its indicators, and every word of the sample comes back
///   with the Markdown emphasis it went out with, uncontracted and
///   contracted alike. liblouis misreads a contraction just before an
///   emphasis terminator, which the braille helper's UEB pass now cures
///   (October 24, 2026): the review's six cases (E1) come back exactly, in
///   both grades.
/// - **EBAE** adds its own signs where the marked cells give the
///   same reading as the plain ones. A table without safe signs
///   (Norwegian here) continues to write plain braille.
final class BrailleEmphasisRoundTripTests: XCTestCase {
    /// The book's content.md: a heading with an italic word, then italic,
    /// bold, and both, on single words and on passages of two to five words,
    /// two of them ending at punctuation, the review's EBAE cases (a stray
    /// sign before the comma read as ">", a passage before a period).
    private let source = """
    # The *Sea* Chapter

    A plain line with an *italic* word, a **bold** word, and ***both*** at once.

    *Three italic words* and then **four bold words here** and ***two both*** done.

    *one two three four five*, six

    *it was not at all*.
    """

    /// The same book with no emphasis: `source` without its delimiters, which
    /// are its only asterisks.
    private var plainSource: String {
        source.replacingOccurrences(of: "*", with: "")
    }

    /// The content.md of `source` as a braille book's reader writes it, every
    /// punctuation character escaped: what a table that writes emphasis and
    /// reads it back brings back, word for word.
    private let emphasizedReadBack = """
    # The *Sea* Chapter

    A plain line with an *italic* word\\, a **bold** word\\, and ***both*** at once\\.

    *Three italic words* and then **four bold words here** and ***two both*** done\\.

    *one two three four five*\\, six

    *it was not at all*\\.
    """

    /// The content.md of `plainSource` as a braille book's reader writes it,
    /// every punctuation character escaped: what a table that writes no
    /// emphasis brings back, word for word.
    private let plainReadBack = """
    # The Sea Chapter

    A plain line with an italic word\\, a bold word\\, and both at once\\.

    Three italic words and then four bold words here and two both done\\.

    one two three four five\\, six

    it was not at all\\.
    """

    /// The table of this Mac's that the Norwegian test uses: uncontracted
    /// Norwegian, whose emphasis indicators liblouis cannot read back. The
    /// helper written before review E2 wrote them, and 98 of 120 random
    /// emphasized sentences came back changed, with ";" or "\56/" in their
    /// words.
    private let norwegian = "mac:no-no-g0.utb"

    // MARK: - Helpers

    /// `markdown` exported to BRF with `table` through the Export dialog's
    /// own writer: the file's bytes, and the content.md a braille book of
    /// that file would have.
    private func roundTrip(_ markdown: String, _ table: String) throws -> (brf: Data, readBack: String) {
        let document = try ExportDocumentWalker.document(fromMarkdown: markdown, book: ExportBookDetails(title: "The Sea"))
        let folder = try makeSandboxDirectory("BrailleEmphasisRoundTrip")
        let url = folder.appendingPathComponent("sea.brf")
        try BRFExportWriter().write(
            document, options: BrailleExportOptions(table: table), to: url, cancellation: BookExportCancellation()
        )
        return (try Data(contentsOf: url), try BrailleBookReader.markdown(of: url, table: table))
    }

    /// The words of `markdown`'s headings and paragraphs, in order, each
    /// with the emphasis the export model reads on its letters: "italic/i",
    /// "bold/b", "both/ib", "plain/" (`ExportDocumentWalker`, the reader of
    /// content.md every writer starts from). Punctuation beside a word is
    /// part of the word, and its emphasis does not count, as it is not the
    /// word's.
    private func words(_ markdown: String) throws -> [String] {
        let document = try ExportDocumentWalker.document(fromMarkdown: markdown, book: ExportBookDetails(title: ""))
        var words: [String] = []
        for block in document.blocks {
            let runs: [ExportRun]
            switch block {
            case let .heading(heading): runs = heading.runs
            case let .paragraph(paragraphRuns): runs = paragraphRuns
            default: continue
            }
            var word = ""
            var flags = Set<String>()
            // Each character with the run it is in, and a space at the end
            // so that the last word is kept too.
            let characters: [(Character, ExportRun)] = runs.flatMap { run in run.text.map { ($0, run) } }
            for (character, style) in characters + [(Character(" "), ExportRun(""))] {
                if character.isWhitespace {
                    if !word.isEmpty { words.append(word + "/" + flags.sorted().joined()) }
                    word = ""
                    flags = []
                } else {
                    word.append(character)
                    guard character.isLetter || character.isNumber else { continue }
                    if style.isEmphasis { flags.insert("i") }
                    if style.isStrong { flags.insert("b") }
                }
            }
        }
        return words
    }

    /// Asserts that `table` writes no emphasis and loses no word: the BRF of
    /// `source` is the BRF of `plainSource`, byte for byte, so it holds no
    /// emphasis sign, and it reads back as `plainReadBack`.
    private func assertWritesNoEmphasis(_ table: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let emphasized = try roundTrip(source, table)
        let plain = try roundTrip(plainSource, table)
        XCTAssertFalse(emphasized.brf.isEmpty, table, file: file, line: line)
        XCTAssertEqual(emphasized.brf, plain.brf, "\(table): the BRF holds emphasis signs", file: file, line: line)
        XCTAssertEqual(emphasized.readBack, plainReadBack, table, file: file, line: line)
        XCTAssertEqual(try words(emphasized.readBack), try words(plainSource), table, file: file, line: line)
    }

    // MARK: - UEB

    /// UEB, uncontracted and contracted: every word of the sample comes back
    /// with its emphasis, the heading's italic word and the passages that end
    /// at punctuation too, and content.md is exactly the source in the
    /// reader's own form, its punctuation escaped.
    func testUEBBringsEveryWordsEmphasisBack() throws {
        for table in ["en-ueb-g1.ctb", "en-ueb-g2.ctb"] {
            let back = try roundTrip(source, table).readBack
            XCTAssertEqual(try words(back), try words(source), table)
            XCTAssertEqual(back, emphasizedReadBack, table)
        }
    }

    // MARK: - Contracted UEB: A Contraction Before a Terminator

    /// The review's six sentences of contracted UEB (E1, October 21, 2026),
    /// under a plain heading of their own, so the export adds no title
    /// heading. Each ends its emphasis just after a word UEB contracts, so
    /// liblouis writes the contraction with the emphasis terminator after
    /// it, which is valid UEB.
    private let contractionCases = """
    # The Sea Chapter

    for the *people*'s sake

    the *Knowledge*'s keeper

    a *can*'t

    gave them *all of his* things

    *that they were* here

    *It was enough*
    """

    /// Both grades of UEB bring the six sentences back exactly, contracted
    /// UEB, the default table, too. liblouis 3.39.0 alone takes a whole-word
    /// contraction followed by the terminator for the letter or part-word
    /// sign its cell also is, since the terminator is no space: "people" (⠏)
    /// came back "p", "Knowledge" (⠠⠅) "K", and "can" (⠉) "c", before the
    /// apostrophe the terminator stands before, and "his" (⠦) a double
    /// quote, "were" (⠶) a prime (U+2032), and "enough" (⠢) "en", at the end
    /// of a passage. The helper's UEB pass reads such braille again without
    /// its terminators for the words, keeping the emphasis liblouis read,
    /// and splits "people's" and "can't", each one rule, where the italic
    /// ends. Random emphasized sentences of contracted UEB had changed in 1
    /// or 2 of 400 (the review), and in 25 of 549 dense with contractions
    /// (October 24); none of those 549 changes now.
    func testContractedUEBReadsAContractionBeforeAnEmphasisEnd() throws {
        let expected = #"""
        # The Sea Chapter

        for the *people*\'s sake

        the *Knowledge*\'s keeper

        a *can*\'t

        gave them *all of his* things

        *that they were* here

        *It was enough*
        """#
        for table in ["en-ueb-g1.ctb", "en-ueb-g2.ctb"] {
            XCTAssertEqual(try roundTrip(contractionCases, table).readBack, expected, table)
        }
        // Without emphasis, contracted UEB reads the same sentences exactly.
        XCTAssertEqual(try roundTrip(contractionCases.replacingOccurrences(of: "*", with: ""), "en-ueb-g2.ctb").readBack, #"""
        # The Sea Chapter

        for the people\'s sake

        the Knowledge\'s keeper

        a can\'t

        gave them all of his things

        that they were here

        It was enough
        """#)
    }

    // MARK: - EBAE

    /// Whole words in the two grades. The cells in these examples are
    /// transcribed from BANA, English Braille American Edition 1994 (rev.
    /// 2002), II §10a, p. II-4 and §10b, p. II-6. The second column spells
    /// out the contractions for grade one. Keep capitalization, the number
    /// sign and the whole hyphenated date after the italic indicator (§8).
    func testEBAEWritesTheRuleBookExamples() throws {
        let examples = [
            ("President", ".,president", ".,presid5t"),
            ("1914-1918", ".#aiad-aiah", ".#aiad-aiah"),
            ("The House of Representatives", "..,the ,house of .,representatives", #"..,! ,h\se ( .,repres5tatives"#),
            ("It was a sad home-coming.", "..,it was a sad .home-coming4", "..,x 0 a sad .home-com+4"),
        ]
        let work = try makeSandboxDirectory("BrailleSigns")
        // A plain paragraph separates independent examples (§10c).
        let texts = try examples.flatMap { example in
            [try XCTUnwrap(EmphasizedText(example.0, emphasis: Array(repeating: .italic, count: example.0.count))),
             EmphasizedText("Next")]
        }
        for table in ["en-us-g1.ctb", "en_US.tbl"] {
            let cells = try BrailleTranslator.translate(texts, table: table, direction: .printToBraille, workingIn: work)
            let samples = cells.enumerated().compactMap { $0.offset.isMultiple(of: 2) ? $0.element.text : nil }
            XCTAssertEqual(samples, examples.map { brailleCells(table == "en_US.tbl" ? $0.2 : $0.1) }, table)
            let back = try BrailleTranslator.translate(cells, table: table, direction: .brailleToPrint, workingIn: work)
            XCTAssertEqual(back, texts, table)
        }
    }

    /// Braille Formats 2011 §5.4.3b, Example 5-15. Keep the italic
    /// passage open across the word that is also bold. The last word
    /// alone takes the single italic sign.
    func testAmericanBoldWordInsideAnItalicPassage() throws {
        let work = try makeSandboxDirectory("BrailleNested")
        var source = EmphasizedText()
        source.append(contentsOf: "The principal ", .italic)
        source.append(contentsOf: "approved", [.italic, .bold])
        source.append(contentsOf: " the plan for the field trip.", .italic)
        for table in ["en-us-g1.ctb", "en_US.tbl"] {
            let expected = table == "en_US.tbl"
                ? "..,! pr9cipal _.approv$ ! plan =! field .trip4"
                : "..,the principal _.approved the plan for the field .trip4"
            let cells = try BrailleTranslator.translate([source], table: table, direction: .printToBraille, workingIn: work)
            XCTAssertEqual(cells.map(\.text), [brailleCells(expected)], table)
            let back = try BrailleTranslator.translate(cells, table: table, direction: .brailleToPrint, workingIn: work)
            XCTAssertEqual(back, [source], table)
        }
    }

    /// Names marked separately keep their own signs (II §10b). Omit
    /// redundant styling on a whole quotation (§10f) but keep a sign
    /// inside plain quotes (§8). A partial word stays unmarked (§11a).
    func testAmericanSeparateNamesAndQuotedWords() throws {
        let work = try makeSandboxDirectory("BrailleNames")
        var names = EmphasizedText()
        for name in ["March", "April", "July", "June"] {
            if !names.text.isEmpty { names.append(" ", []) }
            names.append(contentsOf: name, .italic)
        }
        var quoted = EmphasizedText()
        quoted.append(contentsOf: #""Stop!""#, .italic)
        var inside = EmphasizedText("\"")
        inside.append(contentsOf: "Stop", .italic)
        inside.append(contentsOf: "!\"", [])
        var partial = EmphasizedText()
        partial.append(contentsOf: "read", .italic)
        partial.append(contentsOf: "ing", [])
        let inputs = [names, quoted, inside, partial]
        for table in ["en-us-g1.ctb", "en_US.tbl"] {
            let cells = try BrailleTranslator.translate(inputs, table: table, direction: .printToBraille, workingIn: work)
            XCTAssertEqual(cells.map { $0.text.filter { $0 == "⠨" }.count }, [4, 0, 1, 0], table)
            let back = try BrailleTranslator.translate(cells, table: table, direction: .brailleToPrint, workingIn: work)
            XCTAssertEqual(back.map(\.text), inputs.map(\.text), table)
        }
    }

    /// EBAE II §10a(2) leaves a fully styled centered heading and word
    /// list plain. Mixed headings and lists still have a distinction to
    /// show. Test the pages shared by BRF and PEF, including list numbers.
    func testAmericanLayoutEmphasisIsOmittedOnlyWhenUniform() throws {
        let work = try makeSandboxDirectory("BrailleLayoutEmphasis")
        var title = EmphasizedText()
        title.append(contentsOf: "Zoo", .italic)
        var march = EmphasizedText()
        march.append(contentsOf: "March", .bold)
        var april = EmphasizedText()
        april.append(contentsOf: "April", .bold)
        let first = BraillePrintBlock.listItem(depth: 1, march)
        let second = BraillePrintBlock.listItem(depth: 1, april)
        let uniform: [BraillePrintBlock] = [
            .heading(level: 1, title), first, second,
            .heading(level: 2, title), first.prefixed(with: "1. "), second.prefixed(with: "2. "),
        ]
        var mixed = EmphasizedText("The ")
        mixed.append(title)
        let distinct: [BraillePrintBlock] = [
            .heading(level: 2, mixed), first, .listItem(depth: 1, EmphasizedText("April")),
        ]
        // The lines of a stanza are no list of words.
        var stanza = march
        stanza.append(contentsOf: "\nApril", .bold)
        for table in ["en-us-g1.ctb", "en_US.tbl", "en-ueb-g1.ctb"] {
            let options = BrailleExportOptions(table: table)
            let plain = try BrailleDocumentWriter.pages(of: uniform.map(\.block), options: options, workingIn: work)
            let actual = try BrailleDocumentWriter.pages(of: uniform, options: options, workingIn: work)
            if table == "en-ueb-g1.ctb" {
                XCTAssertNotEqual(actual, plain, table)
            } else {
                XCTAssertEqual(actual, plain, table)
                let rows = try BrailleDocumentWriter.pages(of: distinct, options: options, workingIn: work).flatMap { $0 }
                XCTAssertTrue(rows.contains { $0.contains(brailleCells(".,zoo")) }, table)
                XCTAssertTrue(rows.contains { $0.contains(brailleCells("_.,m")) }, table)
                let lines = try BrailleDocumentWriter.pages(of: [.paragraph(stanza)], options: options, workingIn: work).joined()
                XCTAssertTrue(lines.contains { $0.contains(brailleCells("_.,m")) }, table)
            }
        }
    }

    /// A heading or a list's item in whose middle a page of the printed book
    /// begins is two blocks (PG15), but one heading and one item: a styled
    /// first part is no uniform heading, and its two parts no list of words.
    func testAmericanLayoutEmphasisIsJudgedOverAPageChange() throws {
        let work = try makeSandboxDirectory("BrailleCutLayoutEmphasis")
        var zoo = EmphasizedText()
        zoo.append(contentsOf: "Zoo", .italic)
        var now = EmphasizedText()
        now.append(contentsOf: "now", .italic)
        /// `first` on page 1, and `rest`, which goes on with it, on page 2.
        func cut(_ first: BraillePrintBlock, _ rest: BraillePrintBlock) -> [BraillePrintBlock] {
            var parts = [first, rest]
            parts[0].pagesBefore = ["1"]
            parts[1].pagesBefore = ["2"]
            parts[1].isContinuation = true
            return parts
        }
        let mixedHeading = cut(.heading(level: 1, zoo), .heading(level: 1, EmphasizedText("now")))
        let uniformHeading = cut(.heading(level: 1, zoo), .heading(level: 1, now))
        let oneItem = cut(.listItem(depth: 1, zoo), .listItem(depth: 1, now))
        for table in ["en-us-g1.ctb", "en_US.tbl"] {
            /// Whether the export of `blocks` marks "Zoo" as italic.
            func marksZoo(_ blocks: [BraillePrintBlock]) throws -> Bool {
                try BrailleDocumentWriter.pages(of: blocks, options: BrailleExportOptions(table: table), workingIn: work)
                    .joined().contains { $0.contains(brailleCells(".,zoo")) }
            }
            XCTAssertTrue(try marksZoo(mixedHeading), table)
            XCTAssertFalse(try marksZoo(uniformHeading), table)
            XCTAssertTrue(try marksZoo(oneItem), table)
        }
    }

    /// The double sign repeats at each paragraph, with only one closing
    /// sign for the whole passage (BANA II §10c). The plain paragraph
    /// immediately afterwards cannot inherit emphasis.
    func testAmericanPassageContinuesOverParagraphs() throws {
        let work = try makeSandboxDirectory("BrailleParagraphs")
        let paragraphs = ["One two three four", "Five six seven eight", "Nine ten eleven twelve"]
        let texts = try paragraphs.map { line in
            try XCTUnwrap(EmphasizedText(line, emphasis: Array(repeating: .italic, count: line.count)))
        } + [EmphasizedText("Next")]
        for table in ["en-us-g1.ctb", "en_US.tbl"] {
            let cells = try BrailleTranslator.translate(texts, table: table, direction: .printToBraille, workingIn: work)
            XCTAssertEqual(cells.map { $0.text.filter { $0 == "⠨" }.count }, [2, 2, 3, 0], table)
            let back = try BrailleTranslator.translate(cells, table: table, direction: .brailleToPrint, workingIn: work)
            XCTAssertEqual(back, texts, table)
        }
    }

    /// A paragraph shorter than four words still takes the double sign
    /// within a longer passage (II §10c). Check each cell, including the
    /// single sign before the final word, and a separate three-word run.
    func testAmericanShortParagraphsCountTogether() throws {
        let work = try makeSandboxDirectory("BrailleShortParagraphs")
        let lines = ["Zoo now", "Zoo", "Zoo now", "Next", "Zoo", "Zoo now"]
        let signs: [(BrailleEmphasis, String)] = [(.italic, "."), (.bold, "_."), ([.italic, .bold], "._.")]
        for table in ["en-us-g1.ctb", "en_US.tbl"] {
            let now = table == "en_US.tbl" ? "n[" : "now"
            for (style, sign) in signs {
                let texts = lines.map { line in
                    var text = EmphasizedText()
                    text.append(contentsOf: line, line == "Next" ? [] : style)
                    return text
                }
                let open = sign + ".,zoo"
                let single = sign + ",zoo"
                let expected = [open + " " + now, open, open + " " + sign + now,
                                ",next", single, single + " " + sign + now]
                let cells = try BrailleTranslator.translate(texts, table: table, direction: .printToBraille, workingIn: work)
                XCTAssertEqual(cells.map(\.text), expected.map { brailleCells($0) }, table)
                let back = try BrailleTranslator.translate(cells, table: table, direction: .brailleToPrint, workingIn: work)
                XCTAssertEqual(back, texts, table)
            }
        }
    }

    /// Read the BRF itself, including a three-word span, a passage before
    /// punctuation, and single words whose signs once cost the paragraph
    /// all its emphasis. The file ending still requires a plain paragraph.
    func testEBAEExportChecksEachParagraphIndependently() throws {
        let book = """
        # The Sea Chapter

        *One two three* now

        **One two three four**, next

        ***One two three four*** next

        *March cat* and *kite*

        *March doc*
        """
        for table in ["en-us-g1.ctb", "en_US.tbl"] {
            let back = try roundTrip(book, table).readBack
            XCTAssertEqual(back, book.replacingOccurrences(of: ",", with: "\\,")
                .replacingOccurrences(of: "*March doc*", with: "March doc"), table)
        }
    }

    // MARK: - The EBAE Samples Both Ways

    /// The print of the EBAE reading tests' samples, most of them examples
    /// from the Library of Congress's transcribing manual (lesson 15), as
    /// content.md holds it, under a plain heading of its own: what each table
    /// must bring back of its own export.
    private let ebaeSamplesPrint = #"""
    # The Sea Chapter

    *March*

    *blue\-eyed*

    *Hold the bus*\!

    *Please\! Hold the bus*\!

    Wow\! *Look at page 3*\.

    She thought\: *Poor Alice Faye really* needs *that job*\.

    This is *his* coat\.

    *Be careful*\!

    *into town*

    Give it to *him\, not to me*\!

    By *default*

    *to* George

    *By George*\!

    *To err is human*\.

    *Hel*lo\!

    \"*Help*\!\" the boy yelled\.

    **cat** sat

    **one two three four five**\.

    ***cat*** sat

    a *can*\'t
    """#

    /// The EBAE samples' print, exported with every bundled table and read
    /// back: through UEB's indicators it comes back as it went out, word for
    /// word and emphasis for emphasis, "can't" before a terminator included;
    /// EBAE retains the signs it can read and preserves every word.
    func testTheEBAESamplesComeBackInEveryTable() throws {
        let plainSamples = ebaeSamplesPrint.replacingOccurrences(of: "*", with: "")
        for table in ["en-ueb-g1.ctb", "en-ueb-g2.ctb"] {
            XCTAssertEqual(try roundTrip(ebaeSamplesPrint, table).readBack, ebaeSamplesPrint, table)
        }
        for table in ["en-us-g1.ctb", "en_US.tbl"] {
            let emphasized = try roundTrip(ebaeSamplesPrint, table)
            XCTAssertNotEqual(emphasized.brf, try roundTrip(plainSamples, table).brf, table)
            XCTAssertTrue(emphasized.readBack.contains("*March*"), table)
            XCTAssertEqual(emphasized.readBack.replacingOccurrences(of: "*", with: ""), plainSamples, table)
        }
    }

    /// The review's EBAE export cases (October 24, 2026), whose emphasis,
    /// once written, came back with other words or other emphasis. Partial
    /// words are left alone. The capital terminator inside ABCs is safe.
    func testEBAEBringsTheReviewsWordsBack() throws {
        let cases = #"""
        # The Sea Chapter

        the \$*3* fee

        a cat\-*one two three four five*\, six

        re\-*read the whole long chapter*\.

        un*believ*able and super*man* and book*keeper* and cat*s*

        *ABCs* here
        """#
        let plainCases = cases.replacingOccurrences(of: "*", with: "")
        for table in ["en-us-g1.ctb", "en_US.tbl"] {
            let emphasized = try roundTrip(cases, table)
            XCTAssertTrue(emphasized.readBack.contains("*ABCs* here"), table)
            XCTAssertEqual(emphasized.readBack.replacingOccurrences(of: "*", with: ""), plainCases, table)
        }
    }

    /// A safe first record followed by an ambiguous italic word cannot
    /// leave half a paragraph styled. The result must be the plain export.
    func testAmericanFallbackCoversAllPiecesOfALongParagraph() throws {
        let work = try makeSandboxDirectory("BraillePieces")
        let source = String(repeating: "zoo ", count: BrailleTranslator.maximumPieceScalars / 4) + "doc"
        var marked = EmphasizedText()
        marked.append(contentsOf: source, .italic)
        for table in ["en-us-g1.ctb", "en_US.tbl"] {
            let cells = try BrailleTranslator.translate([marked], table: table, direction: .printToBraille, workingIn: work)
            let plain = try BrailleTranslator.translate([source], table: table, direction: .printToBraille, workingIn: work)
            XCTAssertEqual(cells.map(\.text), plain, table)
            let back = try BrailleTranslator.translate(plain, table: table, direction: .brailleToPrint, workingIn: work)
            XCTAssertEqual(back, [source], table)
        }
    }

    /// More than one helper record and many BRF pages. Vary the wording
    /// so losing a row or exchanging two paragraphs changes the comparison.
    func testLongEBAEBookKeepsEveryWord() throws {
        let paragraphs = (1...160).map { index in
            "Parcel \(index) left **Room \(index)** with *one red note* for *Mrs Smith*."
        }
        let book = (["# Parcel Room"] + paragraphs).joined(separator: "\n\n")
        let expected = try words(book.replacingOccurrences(of: "*", with: ""))
        for table in ["en-us-g1.ctb", "en_US.tbl"] {
            let back = try roundTrip(book, table).readBack
            XCTAssertTrue(back.contains("**Room 1**"), table)
            XCTAssertEqual(try words(back.replacingOccurrences(of: "*", with: "")), expected, table)
        }
    }

    // MARK: - Every Bundled Table

    /// Lines with numbers, symbols, hyphens, dashes, and bold italic followed
    /// by bold, in content.md's form, for `testNoBundledTableReadsOtherWordsForEmphasis`.
    private let symbolsSample = #"""
    # The Sea Chapter

    the ***cat*** sat on the **mat** today

    it costs *\$3* or **25** dollars

    a *well\-known* fact and *re\-read* it

    *Stop* \-\- **now** \-\- *please*

    x *\>\=* y and *a \= b* here

    5 *µg* of *salt*\, said **Dr\. Lee**\.

    ***one two three four five***\, six

    **bold** and ***both*** then **bold again**

    *1914\-18* was **long**

    see *page 3* and **4**
    """#

    /// Emphasis changes no word in any bundled table: each reads back the
    /// emphasized export of the sample, of the six contraction sentences, and
    /// of lines with numbers, symbols, hyphens, dashes, and bold italic
    /// followed by bold, with the words of their plain export, liblouis's own
    /// readings included, so its content.md is the plain one's with emphasis
    /// added. Before the
    /// reading passes, contracted UEB read "p" where plain braille read
    /// "people".
    func testNoBundledTableReadsOtherWordsForEmphasis() throws {
        for table in ["en-us-g1.ctb", "en_US.tbl", "en-ueb-g1.ctb", "en-ueb-g2.ctb"] {
            for markdown in [source, contractionCases, symbolsSample] {
                let emphasized = try roundTrip(markdown, table).readBack
                let plain = try roundTrip(markdown.replacingOccurrences(of: "*", with: ""), table).readBack
                XCTAssertEqual(emphasized.replacingOccurrences(of: "*", with: ""), plain, table)
            }
        }
    }

    // MARK: - Tables liblouis Cannot Read Back

    // Mac only: this Mac's own tables, which the iPhone does not have.
    #if os(macOS)
    /// One of this Mac's tables liblouis cannot read back, uncontracted
    /// Norwegian, writes no emphasis either, and every word comes back. Skips
    /// on a Mac that does not offer it. The table is checked with verdicts of
    /// the test's own, as a session's first export checks it, so every run
    /// of the test times the table (`MacBrailleTableCheck`): a stall on
    /// GitHub's runner once had the check refuse it (Q59).
    func testAMacTableLiblouisCannotReadBackWritesNoEmphasis() throws {
        try XCTSkipIf(BrailleTableCatalog.table(withID: norwegian) == nil,
                      "This Mac does not offer its uncontracted Norwegian table (\(BrailleTableCatalog.macTablesFolder.path))")
        try MacBrailleTableCheck.$verdicts.withValue(MacBrailleTableCheck.Verdicts()) {
            try assertWritesNoEmphasis(norwegian)
        }
    }
    #endif
}
