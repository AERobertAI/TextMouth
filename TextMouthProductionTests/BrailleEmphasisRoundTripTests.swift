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
/// - **EBAE**, and a table of this Mac's that liblouis cannot read back
///   either (Norwegian), write no emphasis at all (review E2, October 21,
///   kept by the review of October 24): liblouis 3.39.0 misreads their
///   signs, and writes a stray sign before punctuation after an EBAE
///   passage, which changed words of TextMouth's own exports when they were
///   read again, by TextMouth or by other braille readers. Their export is
///   the export of the same book plain, byte for byte, and comes back word
///   for word. (The EBAE reading pass reads BANA's signs in books; see
///   `BrailleEmphasisReadingTests`.)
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

    /// EBAE, uncontracted and contracted, writes no emphasis: liblouis 3.39.0
    /// read the italic sign before a word as a period (".italic"), and the
    /// stray sign it wrote before the comma after a passage as ">"
    /// (".five> six"), so the export holds no sign, and every word comes back.
    func testEBAEWritesNoEmphasisAndBringsEveryWordBack() throws {
        for table in ["en-us-g1.ctb", "en_US.tbl"] {
            try assertWritesNoEmphasis(table)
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
    /// EBAE writes it plain, byte for byte the plain samples' braille, and it
    /// comes back word for word without its emphasis.
    func testTheEBAESamplesComeBackInEveryTable() throws {
        let plainSamples = ebaeSamplesPrint.replacingOccurrences(of: "*", with: "")
        for table in ["en-ueb-g1.ctb", "en-ueb-g2.ctb"] {
            XCTAssertEqual(try roundTrip(ebaeSamplesPrint, table).readBack, ebaeSamplesPrint, table)
        }
        for table in ["en-us-g1.ctb", "en_US.tbl"] {
            let emphasized = try roundTrip(ebaeSamplesPrint, table)
            XCTAssertEqual(emphasized.brf, try roundTrip(plainSamples, table).brf, "\(table): the BRF holds emphasis signs")
            XCTAssertEqual(emphasized.readBack, plainSamples, table)
        }
    }

    /// The review's EBAE export cases (October 24, 2026), whose emphasis,
    /// once written, came back with other words or other emphasis: EBAE
    /// writes them plain, byte for byte the plain cases' braille, and they
    /// come back word for word, as on main.
    func testEBAEWritesTheReviewsExportCasesPlain() throws {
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
            XCTAssertEqual(emphasized.brf, try roundTrip(plainCases, table).brf, "\(table): the BRF holds emphasis signs")
            XCTAssertEqual(emphasized.readBack, plainCases, table)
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
    /// added (EBAE's, which writes no emphasis, trivially). Before the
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
