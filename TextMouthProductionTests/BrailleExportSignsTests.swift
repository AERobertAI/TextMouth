import XCTest
@testable import TextMouth
@testable import TextMouthParsers

extension XCTestCase {
    /// The device's table for the cell and file tests. A Mac needs its
    /// VoiceOver copy. The iPhone carries the table in its pack.
    func tableOfThisDevice(_ name: String) throws -> String {
        #if os(macOS)
        let table = "mac:" + name
        try XCTSkipIf(BrailleTableCatalog.table(withID: table) == nil, "This Mac has no VoiceOver braille tables")
        return table
        #else
        return name
        #endif
    }
}

/// What TextMouth puts right in the braille that liblouis writes with the American (EBAE), British, and UEB tables, for
/// the books it exports (B169 and B219, December 2026; `mend_cells` and `mend_ueb_cells` in
/// `TextMouthBraille/TextMouthBrailleLibrary.c`).
///
/// The samples are braille ASCII, and most are the rule books' own examples, cited by number: English Braille, American
/// Edition (BANA, 1994), called by its rules; the Library of Congress's Instruction Manual for Braille Transcribing
/// (2009), "the manual"; British Braille (Braille Authority of the United Kingdom, 2004); and the Rules of Unified
/// English Braille (International Council on English Braille, third edition, 2024). Each sample is also read back to its
/// print, as a listener who adds the exported file to TextMouth would hear it.
///
/// Shared with the iPhone's unit bundle (project.yml): the iPhone translates in its own process, with the same code.
final class BrailleExportSignsTests: XCTestCase {
    /// The folder the helper's hidden files are made in.
    private var work = URL(fileURLWithPath: "/var/empty", isDirectory: true)  // replaced in setUp

    /// American braille contracted and uncontracted, and British braille contracted: on the Mac this one is VoiceOver's.
    private let contracted = "en_US.tbl"
    private let uncontracted = "en-us-g1.ctb"
    private let british = "en_GB.tbl"

    /// Arabic braille: VoiceOver's table on the Mac, and the pack's on the iPhone.
    #if os(macOS)
    private let arabic = "mac:ar-ar-g1.utb"
    #else
    private let arabic = "ar-ar-g1.utb"
    #endif

    override func setUpWithError() throws {
        work = try makeSandboxDirectory("BrailleExportSigns")
    }

    // MARK: - Helpers

    /// Each of `prints` as an export writes it with `table`, in braille ASCII.
    private func written(_ prints: [String], _ table: String) throws -> [String] {
        try BrailleTranslator.translate(prints, table: table, direction: .printToBraille, workingIn: work).map(brailleASCII)
    }

    /// `print` as braille reads back, with typed apostrophes and quotation marks.
    private func typed(_ print: String) -> String {
        [("\u{2018}", "'"), ("\u{2019}", "'"), ("\u{201C}", "\""), ("\u{201D}", "\"")]
            .reduce(print) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    /// Asserts that an export writes each sample's print as its braille with `table`, and that the braille reads back as
    /// that print (`typed`), or `reading` where a mark changes, as a dash does.
    private func assertWrites(
        _ samples: [(print: String, braille: String)], _ table: String, readsAs reading: [String]? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let prints = samples.map(\.print)
        let braille = try written(prints, table)
        XCTAssertEqual(braille, samples.map(\.braille), table, file: file, line: line)
        let read = try BrailleTranslator.translate(
            braille.map(brailleCells), table: table, direction: .brailleToPrint, workingIn: work
        )
        XCTAssertEqual(read, reading ?? prints.map(typed), table, file: file, line: line)
    }

    /// Skips a test on a Mac without VoiceOver's braille tables, where contracted British braille is.
    private func skipWithoutBritishTables() throws {
        #if os(macOS)
        try XCTSkipIf(BrailleTableCatalog.table(withID: british) == nil, "This Mac has no VoiceOver braille tables")
        #endif
    }

    // MARK: - The Mac and the iPhone

    /// The same words in the English codes and in Arabic, whose cells a rule settles: whichever platform runs this, with its
    /// own tables, writes them so. The Mac's helper has a table by its name, and the iPhone's library by its path, in which
    /// UEB and Arabic were not told by the name: the iPhone wrote "(ingot)" with the sign of "ing", ’ after an s as an
    /// apostrophe, and the code of ٪ (B172, B219).
    func testBothPlatformsWriteTheseWordsAlike() throws {
        try skipWithoutBritishTables()
        let prints = ["(ingot)", "the dogs\u{2019} tails", "a \u{2018}yes\u{2019} or two", "\u{201C}SELF-MADE\u{201D}"]
        let records = [
            ("en-ueb-g2.ctb", ["\"<9GOT\">", "! DOGS' TAILS", "A ,8YES,0 OR TWO", "8,,SELF-,,MADE0"]),
            ("en-ueb-g1.ctb", ["\"<INGOT\">", "THE DOGS' TAILS", "A ,8YES,0 OR TWO", "8,,SELF-,,MADE0"]),
            (contracted, ["79GOT7", "! DOGS' TAILS", "A ,8YES0' OR TWO", "8,,SELF-MADE0"]),
            (uncontracted, ["7INGOT7", "THE DOGS' TAILS", "A ,8YES0' OR TWO", "8,,SELF-MADE0"]),
            (british, ["79GOT7", "! DOGS' TAILS", "A ,8YES0' OR TWO", "8,,SELF-,,MADE0"]),
            ("en-gb-g1.utb", ["7INGOT7", "THE DOGS' TAILS", "A ,8YES0' OR TWO", "8,,SELF-,,MADE0"]),
        ]
        for (table, braille) in records { XCTAssertEqual(try written(prints, table), braille, table) }
        try XCTSkipIf(BrailleTableCatalog.table(withID: arabic) == nil, "No Arabic braille table here")
        XCTAssertEqual(try written(["\u{665}\u{660}\u{66A}"], arabic), ["#EJ3P"])
    }

    // MARK: - Other Languages

    /// The Arabic percent sign, decimal mark, and mark of thousands have the signs of % . and , (Mada's Unified Arabic Braille:
    /// ⠒⠏, ⠲, and ⠂), and the marks of direction beside them none. liblouis wrote the code of each, `'\x066a'` (B172).
    func testArabicNumbersHaveNoCodes() throws {
        try XCTSkipIf(BrailleTableCatalog.table(withID: arabic) == nil, "No Arabic braille table here")
        let samples = [
            ("\u{665}\u{660}\u{66A}\u{61C}", "50%"), ("50\u{200E}%\u{200E}", "50%"), ("\u{661}\u{66B}\u{662}\u{665}", "1.25"),
            ("\u{661}\u{662}\u{66C}\u{663}\u{664}\u{665}", "12,345"), ("31\u{200F}/12", "31/12"),
        ]
        let written = try written(samples.map(\.0), arabic)
        XCTAssertEqual(written, try self.written(samples.map(\.1), arabic))
        XCTAssertEqual(written.prefix(4), ["#EJ3P", "#EJ3P", "#A4BE", "#AB1CDE"])
    }

    /// A word with a hyphen that shows only at a line's end is written whole, and so is one with a mark of direction (B172).
    func testInvisibleCharactersAreNotWritten() throws {
        for table in [contracted, uncontracted, "en-ueb-g2.ctb"] {
            XCTAssertEqual(
                try written(["The co\u{AD}oper\u{AD}a\u{AD}tion\u{200E} of\u{2060} both"], table), try written(["The cooperation of both"], table), table
            )
        }
    }

    // MARK: - The Letter Sign in American Braille

    /// Letters have the letter sign right after a number, and after its hyphen, slash, comma, or colon, for the number
    /// sign holds over those marks: as liblouis wrote it, "2-cab" read "2-312".
    func testLettersAfterAnAmericanNumberHaveTheLetterSign() throws {
        for table in [contracted, uncontracted] {
            try assertWrites([
                // Rule II.12.a(1).
                ("22B", "#BB;,B"), ("4-H", "#D-;,H"), ("2-cab", "#B-;CAB"), ("2-t", "#B-;T"), ("3-R", "#C-;,R"),
                // The manual, 12.3a and 12.3b: any letters, and groups of letters that are no word.
                ("1890s", "#AHIJ;S"), ("1890's", "#AHIJ'S"), ("3-c", "#C-;C"), ("3-C", "#C-;,C"), ("3c", "#C;C"),
                ("3/c", "#C_/;C"), ("46T", "#DF;,T"), ("78stp", "#GH;STP"), ("46-TH", "#DF-;,,TH"), ("78-stp", "#GH-;STP"),
                ("7/A", "#G_/;,A"), ("35-mm", "#CE-;MM"),
                // 12.1d(3), after a slash; 12.3d, between letters; and 13.2, units.
                ("100/d", "#AJJ_/;D"), ("24/DPS", "#BD_/;,,DPS"), ("W-2GS", ";,W-#B;,,GS"),
                ("5mL", "#E;M,L"), ("2yds, 4ft", "#B;YDS1 #D;FT"), ("6in", "#F;IN"),
                // 17.5a, in references.
                ("13.2b", "#AC.B;B"), ("2:B", "#B3;,B"), ("6-a", "#F-;A"), ("6-c", "#F-;C"), ("5,he", "#E1;HE"),
            ], table)
        }
    }

    /// A word after a number's hyphen has the sign only when all its letters could be digits (the manual, 12.3c), and
    /// a wordsign that would be one is spelled out: ⠼⠁⠃⠤⠉ would be "12-3", and ⠼⠁⠃⠤⠰⠉ "12-c".
    func testAWordAfterAnAmericanNumbersHyphen() throws {
        for table in [contracted, uncontracted] {
            try assertWrites([("300-cab", "#CJJ-;CAB"), ("40-acre", "#DJ-ACRE"), ("12-can", "#AB-CAN")], table)
        }
        try assertWrites([("8-like", "#H-L"), ("6-friend", "#F-FR"), ("4-Hers", "#D-,H]S"), ("4-H'ers", "#D-,H']S")], contracted)
    }

    /// The words that liblouis gave no sign, "10am" and "5I", and those of which it took the first letters for an
    /// ordinal's ending, so that "3stage" was "3/175". A word is spelled out after the sign, which precludes
    /// contractions (the manual, 6.1g and 12.3b).
    func testAWordRightAfterAnAmericanNumber() throws {
        for table in [contracted, uncontracted] {
            try assertWrites([
                ("5a", "#E;A"), ("5I", "#E;,I"), ("5AD", "#E;,,AD"), ("10am", "#AJ;AM"), ("7Are", "#G;,ARE"),
                ("1This", "#A;,THIS"), ("3stage", "#C;STAGE"), ("20something", "#BJ;SOMETHING"), ("5can't", "#E;CAN'T"),
            ], table)
        }
    }

    /// Ordinals have no letter sign and keep their contractions (Rule VII.29), in capitals too, where liblouis wrote
    /// "5Th" for "5TH".
    func testOrdinalsHaveNoLetterSign() throws {
        for table in [contracted, uncontracted] {
            try assertWrites([
                ("1st", "#A/"), ("2nd", "#BND"), ("3rd", "#CRD"), ("4th", "#D?"), ("17-18th", "#AG-AH?"), ("5th-grade", "#E?-GRADE"),
                ("21ST", "#BA,,/"), ("2ND", "#B,,ND"), ("5TH", "#E,,?"),
            ], table)
        }
    }

    // MARK: - The Letter Sign in British Braille

    /// British braille has the sign before letters after a number, but not before a capital sign (5.6.8) or the s of a
    /// plural (4.1.2), and before a single letter after a hyphen or a slash, a capital too (5.6.7, "T-shirt", and 5.6.2,
    /// "I/O"). Its number sign holds over no hyphen (6.1.3), and a word there is signed only where it could be read as a
    /// number, since older books wrote numbers so.
    func testLettersAfterABritishNumber() throws {
        try skipWithoutBritishTables()
        try assertWrites([
            ("22a.", "#BB;A4"), ("25B", "#BE,B"), ("Folio 60b-d", ",FOLIO #FJ;B-;D"), ("526G", "#EBF,G"), ("13/m", "#AC_/;M"),
            ("10h25", "#AJ;H#BE"), ("1930s", "#AICJS"), ("1914-18", "#AIAD-#AH"), ("8-cab", "#H-CAB"), ("55-gag", "#EE-GAG"),
            ("5a", "#E;A"), ("10am", "#AJ;AM"), ("8oz", "#H;OZ"), ("10sec", "#AJ;SEC"), ("5A", "#E,A"), ("5TH", "#E,,?"),
            ("300-cab", "#CJJ-;CAB"), ("3-D", "#C-;,D"), ("4-H", "#D-;,H"), ("7/A", "#G_/;,A"),
        ], british)
    }

    // MARK: - Words

    /// liblouis's American table writes "hafnium" `FAFN3UM`, a typing error (B277).
    func testHafniumIsWrittenInItsOwnLetters() throws {
        try assertWrites([("hafnium", "HAFNIUM"), ("Hafnium", ",HAFNIUM")], contracted)
    }

    /// The contraction for "ch" is the abbreviation of "chapter" before a full stop alone, for ⠡ is "child" (the manual, 13.2c;
    /// B277).
    func testTheAbbreviationOfChapter() throws {
        try assertWrites([("Ch. 5", ",*4 #E"), ("Ch 5", ",CH #E"), ("A child. A child", ",A *4 ,A *")], contracted)
        // A single ⠡ after a dash means "child" (EBAE XI §36). Keep
        // both letters when the print actually has "ch" there.
        try assertWrites([
            ("X-Ray--ch", ";,X-,RAY--CH"), ("X-Ray--child", ";,X-,RAY--*"), ("X-Ray--Ch. 5", ";,X-,RAY--,*4 #E"),
        ], contracted, readsAs: ["X-Ray -- ch", "X-Ray -- child", "X-Ray -- Ch. 5"])
    }

    // MARK: - Sections, Paragraphs, and Arithmetic

    /// § is ⠎⠄ and ¶ ⠏⠜ in both codes (the manual, 13.1; British 2.6): liblouis wrote "ß" and a code in American braille, and in
    /// both they came back as "s'" and "par" (B277).
    func testSectionsAndParagraphs() throws {
        try skipWithoutBritishTables()
        for table in [contracted, british] {
            try assertWrites([("§ 5", "S' #E"), ("§12", "S'#AB"), ("see §VII", "SEE S',,VII"), ("§§ 3", "S'S' #C"), ("¶3", "P>#C"), ("par 3", "P> #C")], table)
        }
    }

    /// American braille "uses words to express common mathematical signs", and "by" for the × between measurements (the manual,
    /// 14.5), which liblouis wrote as "child", and − as a code (B277).
    func testAmericanSignsOfArithmeticAreWords() throws {
        let samples = [
            ("4 × 6 = 24", "4 times 6 = 24"), ("a 9×12 rug", "a 9 by 12 rug"), ("a 10× lens", "a 10 times lens"), ("7 \u{2212} 3", "7 minus 3"),
            ("\u{2212}5", "-5"),
        ]
        for table in [contracted, uncontracted] {
            XCTAssertEqual(try written(samples.map(\.0), table), try written(samples.map(\.1), table), table)
        }
    }

    /// The British ones have signs of their own, with "a space … before" and none after (2.5 and 6.5.3), which came back as ⟨2 "3 {6⟩;
    /// unspaced in print they were written as ⠬ and ⠿ and came back as "Cinging" and "Eformc" (B277).
    func testBritishSignsOfArithmetic() throws {
        try skipWithoutBritishTables()
        try assertWrites(
            [
                ("2 × 3 = 6", "#B ;8#C ;7#F"), ("6 ÷ 2 + 1", "#F ;4#B ;6#A"), ("Collie × Alsatian", ",COLLIE ;8,ALSATIAN"),
                ("7 \u{2212} 3", "#G ;-#C"), ("It was \u{2212}5.", ",X 0 ;-#E4"), ("C++", ";,C;6;6"), ("15 days+;", "#AE \"DS;6,2"),
                ("(=in)", "7;7IN7"), ("a + being", "A ;6BE+"),
            ], british
        )
        // "1+2−3=0" is an example of 6.5.3.
        XCTAssertEqual(try written(["1+2\u{2212}3=0", "9×12", "x=5"], british), ["#A ;6#B ;-#C ;7#J", "#I ;8#AB", ";X ;7#E"])
    }

    // MARK: - Braille in the Print

    /// A braille cell in the print is written as itself, with a table too that has no rules for them: Akkadian's wrote "'\x280f'",
    /// cell for cell (B283).
    func testABrailleCellIsWrittenAsItselfWithEveryTable() throws {
        let akkadian = try tableOfThisDevice("akk.utb")
        let cells = (0x2801...0x283F).compactMap(Unicode.Scalar.init).map(String.init)
        XCTAssertEqual(try BrailleTranslator.translate(cells, table: akkadian, direction: .printToBraille, workingIn: work), cells)
    }

    /// The rules that write such cells are for writing alone. While a table that is read had them too, liblouis took each cell
    /// for a sign, and read the Welsh "llyfr" as "£ly6r".
    func testABrailleBookIsReadWithoutTheRulesForWriting() throws {
        let welsh = try tableOfThisDevice("cy-cy-g1.utb")
        let print = ["llyfr", "ty mawr"]
        let braille = try BrailleTranslator.translate(print, table: welsh, direction: .printToBraille, workingIn: work)
        XCTAssertEqual(try BrailleTranslator.translate(braille, table: welsh, direction: .brailleToPrint, workingIn: work), print)
    }

    /// The two cells for "csakis" also spell "csi" in a longer word. The same happens with
    /// other pairs of one-cell words in the Hungarian shorthand rules (B317). Read the actual
    /// export, including the real short forms and the article which joins the word after it.
    func testHungarianShortFormsInsideWordsReadAsLetters() throws {
        let table = try tableOfThisDevice("hu-hu-g2.ctb")
        let words = [
            "kicsi", "kocsiban", "csiga", "kacsint", "bácsi", "csicsi", "KICSI", "a kocsi is kicsi",
            "csík", "csúcs", "nincs", "kincs", "kíváncsi", "mondta", "rend", "adhat", "NINCS",
            "csak", "is", "csakis", "csakis.", "(csakis)", "CSAKIS", "csakilyen", "csakígy", "csakúgy",
            "nemcsak", "nemde", "dehogy", "dehogyis", "dehogynem", "csakis a kicsi",
            // A final l is one cell, a written -BAN several. Keep the real suffixes too.
            "hal", "száll", "kicsinél", "csinál", "jól jön a hal", "JÓL", "DŐL", "FUTBALL", "KICSINÉL",
            "lesz", "házban", "házból", "házról", "háztól", "hal-ban", "szó-BAN", "USA-BAN",
            // The same cells can end words with different vowels. The stem decides when it can.
            "kicsiben", "kicsivel", "kicsihez", "kicsiből", "kicsitől", "kicsiről", "KICSIBEN", "KICSIRŐL",
            "kocsival", "kocsihoz", "kocsiból", "kocsitól", "kocsiról", "KOCSIBAN", "kicsivel rendben",
            "kerthez", "könyvhöz", "könyvben", "könyvből", "tükörből", "fülben", "csőben", "életben",
            "rendben!", "kicsihez,", "a könyvről olvas", "jól a kicsiben", "kicsiben és kocsiban",
            // Some stems with front vowels really do take a back ending.
            "hídban", "sírban", "férfiban", "derékban",
        ]
        let cells = try BrailleTranslator.translate(words, table: table, direction: .printToBraille, workingIn: work)
        XCTAssertEqual(cells.first, "⠅⠊⠩⠊")
        XCTAssertEqual(zip(words, cells).first { $0.0 == "csakis" }?.1, "⠩⠊")
        XCTAssertEqual(try BrailleTranslator.translate(cells, table: table, direction: .brailleToPrint, workingIn: work), words)
    }

    /// A literal spelling takes precedence even if the ending would sound
    /// different in the short form. Get its cells from uncontracted Hungarian.
    func testHungarianKeepsEndingsWrittenOutInFull() throws {
        let plain = try tableOfThisDevice("hu-hu-g1.ctb")
        let short = try tableOfThisDevice("hu-hu-g2.ctb")
        let words = ["kicsiban", "kicsival", "kicsihoz", "kicsiból", "kicsiról", "kicsitól"]
        let cells = try BrailleTranslator.translate(words, table: plain, direction: .printToBraille, workingIn: work)
        XCTAssertEqual(try BrailleTranslator.translate(cells, table: short, direction: .brailleToPrint, workingIn: work), words)
    }

    // MARK: - Eight Dots

    /// Asserts that `table` writes each sample's print as its cells.
    private func assertCells(
        _ samples: [(print: String, cells: String)], _ table: String, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let cells = try BrailleTranslator.translate(samples.map(\.print), table: table, direction: .printToBraille, workingIn: work)
        XCTAssertEqual(cells, samples.map(\.cells), table, file: file, line: line)
    }

    /// One eight-dot cell fails the export of a whole book. Check the entire
    /// pack and the Mac's copies of the tables that wrote eight dots.
    func testEveryTableWritesTheMarksOfPrintInSixDots() throws {
        let marks = "!\"#$%&'()*+,-./:;<=>?@[]^_`{|}~\u{A1}\u{A7}\u{AB}\u{B0}\u{B7}\u{B9}\u{BB}\u{BF}\u{D7}"
            + "\u{2010}\u{2011}\u{2013}\u{2014}\u{2018}\u{2019}\u{201A}\u{201C}\u{201D}\u{201E}\u{2020}\u{2022}\u{2026}\u{2032}"
            + "\u{2039}\u{203A}\u{20AC}\u{2610}\u{1F642}"
        let prints = marks.flatMap { mark in ["\(mark)", "a\(mark)b", "a \(mark) b", "1\(mark)", "\(mark)1", "(\(mark))", "a\(mark)\u{2013}b"] }
            + ["info@example.org", "Reader_1@example.org", "www.example.org/Q"]
        var tables = BrailleTableCatalog.bundledAll.map(\.id)
        #if os(macOS)
        let names = [
            // B317. Eight dots in prose.
            "fa-ir-g1.utb", "gez.tbl", "zh-hk.ctb", "zh-tw.ctb", "zh_CHN.tbl", "zh_HK.tbl", "zh_TW.tbl",
            // B349. Twenty tables use American computer braille for an address.
            "as.tbl", "awa.tbl", "bn.tbl", "bra.tbl", "grc-international-en.utb", "gu.tbl", "hi.tbl", "kha.tbl", "kn.tbl",
            "ko-2006-g1.ctb", "ko-g1.ctb", "ml.tbl", "mni.tbl", "mr.tbl", "ne.tbl", "or.tbl", "pa.tbl", "sa.tbl", "sd.tbl", "te.tbl",
            // Three use British computer braille.
            "cy-cy-g1.utb", "cy.tbl", "en-g3.ctb",
        ]
        tables += names.map { "mac:" + $0 }.filter { BrailleTableCatalog.table(withID: $0) != nil }
        #endif
        for table in tables {
            let cells = try BrailleTranslator.translate(prints, table: table, direction: .printToBraille, workingIn: work)
            XCTAssertEqual(cells.count, prints.count, table)
            if let (text, row) = zip(prints, cells).first(where: { BrailleCells.firstEightDotCell(in: $0.1) != nil }) {
                XCTFail("\(table) wrote eight dots for \(text) in \(row)")
            }
        }
    }

    /// With ".org" liblouis uses computer braille, where these tables gave @ and
    /// capitals dot 7. Keep the indicators even when @ is first or last, and the
    /// literary sign outside them (B349). Test the caps lock across a number
    /// and all three hyphens even in Grade 3 (CBC §§2, 4 and British §§2.7, 5.3).
    func testAddressesUseTheSixDotSignsOfTheirComputerCode() throws {
        let print = [
            "info@example.org @", "@site.org", "site.org@", "Reader_1@example.org", "a@b.org/1?q=a",
            "A2B@a.org", "A---a@b.org", "x@a.org @ b@c.org",
        ]
        for name in ["hi.tbl", "ko-g1.ctb", "grc-international-en.utb"] {
            XCTAssertEqual(try written(print, tableOfThisDevice(name)), [
                "_+INFO@EXAMPLE.ORG_: @A", "_+@SITE.ORG_:", "_+SITE.ORG@_:", "_+_READER__1@EXAMPLE.ORG_:", "_+A@B.ORG/1?Q=A_:",
                "_+_>A2B@_<A.ORG_:", "_+_A---A@B.ORG_:", "_+X@A.ORG_: @A _+B@C.ORG_:",
            ], name)
        }
        for name in ["cy-cy-g1.utb", "cy.tbl", "en-g3.ctb"] {
            XCTAssertEqual(try written(print, tableOfThisDevice(name)), [
                ",+INFO!EXAMPLE4ORG,+ !", ",+!SITE4ORG,+", ",+SITE4ORG!,+", ",+,R;EADER+*!EXAMPLE4ORG,+", ",+A!B4ORG/*5Q7A,+",
                ",+,A<B!;A4ORG,+", ",+,A---;A!B4ORG,+", ",+X!A4ORG,+ ! ,+B!C4ORG,+",
            ], name)
        }
        // Grade 3 puts the word before this address inside the same pair of indicators.
        XCTAssertEqual(try written(["one A-b@c.org"], tableOfThisDevice("en-g3.ctb")), [",+ONE ,A-;B!C4ORG,+"])
    }

    /// Only ASCII signs in a failed address change. Keep the table's multiple
    /// cells for a Korean syllable and a literal eight-dot cell in the print.
    func testAddressKeepsTheTablesOtherLettersAndTheReadersCells() throws {
        try assertCells([
            ("한글@cd.org", brailleCells("_+J<3@[1@CD.ORG_:")),
            ("x@b.org⡈", brailleCells("_+X@B.ORG") + "⡈" + brailleCells("_:")),
        ], tableOfThisDevice("ko-g1.ctb"))
    }

    /// These tables gave @ and ^ eight dots. Keep the same code liblouis writes for
    /// a character it lacks, including the lowered digits in Mainland Chinese (B317).
    func testEthiopicAndChineseKeepTheWordsAroundACode() throws {
        let at = "⠄⡳⠭⠴⠴⠲⠴⠄", caret = "⠄⡳⠭⠴⠴⠢⠑⠄"
        let marks = ("a@b^c", "⠁" + at + "⠃" + caret + "⠉")
        try assertCells([marks, ("መላ@ሀሁ", "⠍⠢⠇⠁" + at + "⠓⠢⠓⠥")], tableOfThisDevice("gez.tbl"))
        try assertCells([marks, ("中文@中文", "⠌⠲⠒" + at + "⠌⠲⠒")], tableOfThisDevice("zh_CHN.tbl"))
        try assertCells([marks, ("你@好", "⠝⠓⠠" + at + "⠓⠧⠁")], tableOfThisDevice("zh-hk.ctb"))
        try assertCells([marks, ("你@好", "⠝⠡⠈" + at + "⠗⠩⠈")], tableOfThisDevice("zh-tw.ctb"))
    }

    /// World Braille Usage, third edition, Ethiopia, pp. 40 and 41. The table has no rule for letters such as these, and
    /// wrote each as a code of eight cells.
    func testEthiopicBracketsAndLettersHaveTheirSigns() throws {
        XCTAssertEqual(
            try written(["[መላ]", "[abc]", "ኋላ", "ጐጕ", "ኰኵ"], tableOfThisDevice("gez.tbl")),
            [",7M5LA7'", ",7ABC7'", ":XLA", "GW5GWU", "KW5KWU"]
        )
    }

    /// World Braille Usage, third edition, p. 171. The table has "？" and "‧", but wrote the code of "！", of "·" and of "・".
    func testCantoneseExclamationAndSeparationMarks() throws {
        XCTAssertEqual(
            try written(["你好！我", "你好？我", "你·好", "你・好", "你‧好"], tableOfThisDevice("zh-hk.ctb")),
            ["NH,HVA! GO,", "NH,HVA8 GO,", "NH,;2HVA", "NH,;2HVA", "NH,;2HVA"]
        )
    }

    /// Single capitals, a run and the terminator before lower case (UEB 8.3, 8.4, 8.6).
    private let latinCapitals: [(print: String, braille: String)] = [
        ("Hello", ",HELLO"), ("WHO", ",,WHO"), ("AbCD", ",AB,,CD"), ("ABc", ",,AB,'C"),
        ("ABCDEFGHIJKLMNOPQRSTUVWXYZ", ",,ABCDEFGHIJKLMNOPQRSTUVWXYZ"),
    ]

    /// Latin capitals had eight dots, and so no Cantonese book with "Hong Kong" in it was exported (B317).
    func testCantoneseWritesEnglishCapitalsWithDotSix() throws {
        let samples = latinCapitals + [
            ("你好", "NH,HVA"), ("Hello World", ",HELLO ,WORLD"), ("你好 HK", "NH,HVA ,,HK"), ("iPhone", "I,PHONE"), ("macOS", "MAC,,OS"),
            ("Hello, world!", ",HELLO, WORLD!"), ("(HK)", "(,,HK)"), ("U.S.", ",U.,S."), ("MP3", ",,MP3"),
        ]
        XCTAssertEqual(try written(samples.map(\.print), tableOfThisDevice("zh-hk.ctb")), samples.map(\.braille))
    }

    /// World Braille Usage, third edition, p. 171. Leave exactly one blank outside
    /// each bracket, including when a closing and an opening bracket meet.
    func testCantoneseBracketsKeepTheirOutsideSpace() throws {
        let table = try tableOfThisDevice("zh-hk.ctb")
        let spaced = "NH, ,7HVA7' GO,"
        XCTAssertEqual(
            try written(["[你好]", "你[好]我", "你 [好] 我", "[a][b]", "a[BC]d"], table),
            [",7NH,HVA7'", spaced, spaced, ",7A7' ,7B7'", "A ,7,,BC7' D"]
        )
        // The table reads the two signs as the Chinese square brackets.
        try assertWrites([("【你好】", ",7NH,HVA7'")], table)
    }

    /// The National Taiwan Library's Mandarin brackets and em dash differ
    /// from the ones in English. An en dash in a range takes two hyphens.
    func testTaiwanBracketsDashesAndCapitals() throws {
        let table = try tableOfThisDevice("zh-tw.ctb")
        try assertCells(
            [
                ("[你好]我", "⠯⠝⠡⠈⠗⠩⠈⠽⠀⠒⠈"), ("[你]，妳", "⠯⠝⠡⠈⠽⠆⠀⠝⠡⠈"),
                ("1–2", "⠂⠤⠤⠆"), ("我—你", "⠒⠈⠐⠂⠝⠡⠈"), ("Taiwan", "⠠⠞⠁⠊⠺⠁⠝"),
                // Copying a Latin run must leave the next Chinese spelling rule and bracket spacing intact.
                ("ABC斗别气ABC", "⠠⠠⠁⠃⠉⠙⠷⠐⠕⠬⠐⠚⠡⠐⠠⠠⠁⠃⠉"), ("[WHO]台湾", "⠯⠠⠠⠺⠓⠕⠽⠀⠋⠺⠂⠻⠄"),
            ], table
        )
        XCTAssertEqual(try written(latinCapitals.map(\.print), table), latinCapitals.map(\.braille))
    }

    /// A letter or a digit as wide as a Chinese character is the same one in braille. The mainland's table wrote the code of
    /// each. Taiwan's put a blank after each, so that a word fell into its letters and a year into four numbers.
    func testFullWidthLettersAndDigitsAreTheOrdinaryOnes() throws {
        try assertCells([("ＤＮＡ", "⠠⠙⠠⠝⠠⠁"), ("１５６４年", "⠼⠁⠼⠑⠼⠋⠼⠙⠝⠩")], tableOfThisDevice("zh_CHN.tbl"))
        try assertCells(
            [
                ("ＡＢＣ", "⠠⠠⠁⠃⠉"), ("Ｈｅｌｌｏ", "⠠⠓⠑⠇⠇⠕"), ("你ＡＢｃ好", "⠝⠡⠈⠠⠠⠁⠃⠠⠄⠉⠗⠩⠈"),
                ("１５６４年", "⠂⠢⠖⠲⠝⠞⠂"), ("［中文］", "⠯⠁⠯⠄⠿⠂⠽"),
            ], tableOfThisDevice("zh-tw.ctb")
        )
    }

    /// The Taiwan table writes braille only. Its computer signs distinguish
    /// the pronouns by gender. The six-dot code spells the syllable and tone.
    func testTaiwanPronounsUseTheirSpokenSyllables() throws {
        let table = try tableOfThisDevice("zh-tw.ctb")
        try assertCells(
            [
                ("你好", "⠝⠡⠈⠗⠩⠈"), ("妳好", "⠝⠡⠈⠗⠩⠈"), ("你們", "⠝⠡⠈⠍⠥⠁"),
                ("他她牠祂它", "⠋⠜⠄⠋⠜⠄⠋⠜⠄⠋⠜⠄⠋⠜⠄"), ("她們", "⠋⠜⠄⠍⠥⠁"),
            ], table
        )
    }

    /// Taiwan's phonetic letters (Zhuyin) and tones also had dots 7 and 8.
    /// The sounds printed beside 你, 他們 and 中文 must agree with the words.
    func testTaiwanPhoneticLettersAndToneMarks() throws {
        try assertCells(
            [
                ("ㄋㄧˇ", "⠝⠡⠈"), ("ㄊㄚ˙ㄇㄣ", "⠋⠜⠄⠍⠥⠁"), ("ㄓㄨㄥㄨㄣˊ", "⠁⠯⠄⠿⠂"),
                ("ㄉㄧㄢˇ", "⠙⠞⠈"), ("ㄏㄨㄟˊ", "⠗⠫⠂"), ("ㄌㄩㄝˋ", "⠉⠦⠐"), ("ㄧㄥˉ", "⠽⠄"),
                ("ㄓˋ", "⠁⠱⠐"), ("˙ㄗ", "⠓⠱⠁"), ("ㄓ", "⠁"),
                // The 37 letters and 22 combined finals on the chart. Mark each pair in the third tone.
                ("ㄅ ㄆ ㄇ ㄈ ㄉ ㄊ ㄋ ㄌ ㄍ ㄎ ㄏ ㄐ ㄑ ㄒ ㄓ ㄔ ㄕ ㄖ ㄗ ㄘ ㄙ", "⠕⠀⠏⠀⠍⠀⠟⠀⠙⠀⠋⠀⠝⠀⠉⠀⠅⠀⠇⠀⠗⠀⠅⠀⠚⠀⠑⠀⠁⠀⠃⠀⠊⠀⠛⠀⠓⠀⠚⠀⠑"),
                ("ㄚ ㄛ ㄜ ㄝ ㄞ ㄟ ㄠ ㄡ ㄢ ㄣ ㄤ ㄥ ㄦ ㄧ ㄨ ㄩ", "⠜⠀⠣⠀⠮⠀⠢⠀⠺⠀⠴⠀⠩⠀⠷⠀⠧⠀⠥⠀⠭⠀⠵⠀⠱⠀⠡⠀⠌⠀⠳"),
                ("ㄧㄚˇ ㄧㄛˇ ㄧㄝˇ ㄧㄞˇ ㄧㄠˇ ㄧㄡˇ ㄧㄢˇ ㄧㄣˇ ㄧㄤˇ ㄧㄥˇ", "⠾⠈⠀⠴⠈⠀⠬⠈⠀⠢⠈⠀⠪⠈⠀⠎⠈⠀⠞⠈⠀⠹⠈⠀⠨⠈⠀⠽⠈"),
                ("ㄨㄚˇ ㄨㄛˇ ㄨㄞˇ ㄨㄟˇ ㄨㄢˇ ㄨㄣˇ ㄨㄤˇ ㄨㄥˇ", "⠔⠈⠀⠒⠈⠀⠶⠈⠀⠫⠈⠀⠻⠈⠀⠿⠈⠀⠸⠈⠀⠯⠈"),
                ("ㄩㄝˇ ㄩㄢˇ ㄩㄣˇ ㄩㄥˇ", "⠦⠈⠀⠘⠈⠀⠲⠈⠀⠖⠈"),
                ("ˉ ˊ ˇ ˋ ˙", "⠄⠀⠂⠀⠈⠀⠐⠀⠁"),
            ], tableOfThisDevice("zh-tw.ctb")
        )
    }

    /// Taiwan's checkbox takes three eight-dot cells. Its superscript 1 takes an
    /// eight-dot cell and a six-dot one. Each must leave exactly one whole code.
    func testOneCodePerCharacterEvenWhenItTookSeveralCells() throws {
        let box = "⠄⡳⠭⠆⠖⠂⠴⠄", raised = "⠄⡳⠭⠴⠴⠃⠔⠄"
        try assertCells(
            [("a☐☐b", "⠁" + box + box + "⠃"), ("a¹b", "⠁" + raised + "⠃"), ("☐¹", box + raised)],
            tableOfThisDevice("zh-tw.ctb")
        )
    }

    /// Iran's 1393 manual, pp. 46 and 102-103. Dots 25 surround a whole
    /// uncontracted Latin passage, including its enclosing quotes or parentheses.
    func testPersianSetsOffTheLatinPassageOnlyOnce() throws {
        let table = try tableOfThisDevice("fa-ir-g1.utb")
        let words = latinCapitals + [(print: "abcdefghijklmnopqrstuvwxyz", braille: "ABCDEFGHIJKLMNOPQRSTUVWXYZ")]
        XCTAssertEqual(try written(words.map(\.print), table), words.map { "3" + $0.braille + "3" })
        try assertCells(
            [
                ("بABCت", "⠃⠒⠠⠠⠁⠃⠉⠒⠞"), ("ب(ABC)ت", "⠃⠒⠶⠠⠠⠁⠃⠉⠶⠒⠞"),
                ("سلام ABC فارسی", "⠎⠇⠁⠍⠀⠒⠠⠠⠁⠃⠉⠒⠀⠋⠁⠗⠎⠊"),
                ("«Hello World»", "⠒⠦⠠⠓⠑⠇⠇⠕⠀⠠⠺⠕⠗⠇⠙⠴⠒"),
                ("سلام \"Hi\" دنیا", "⠎⠇⠁⠍⠀⠒⠦⠠⠓⠊⠴⠒⠀⠙⠝⠊⠁"),
                ("O'Neill", "⠒⠠⠕⠄⠠⠝⠑⠊⠇⠇⠒"),
            ], table
        )
    }

    /// The pieces of a Persian word are joined, and a blank parts them after a silent heh, before alef, between two equal letters,
    /// and after a closing quotation mark: most are the manual's own words, pp. 53-62. The half-space itself has no sign.
    func testPersianHalfSpacesFollowTheManual() throws {
        try assertCells(
            [
                ("می\u{200C}روم", "⠍⠊⠗⠺⠍"), ("نمی\u{200C}روم", "⠝⠍⠊⠗⠺⠍"), ("کتاب\u{200C}ها", "⠅⠞⠁⠃⠓⠁"), ("درشت\u{200C}تر", "⠙⠗⠩⠞⠞⠗"),
                ("می\u{200C}افتد", "⠍⠊⠀⠁⠋⠞⠙"), ("می\u{200C}آید", "⠍⠊⠜⠊⠙"), ("هم\u{200C}معنی", "⠓⠍⠀⠍⠷⠝⠊"),
                ("«ایرانی»\u{200C}ها", "⠦⠁⠊⠗⠁⠝⠊⠴⠀⠓⠁"), ("CD\u{200C}ها", "⠒⠠⠠⠉⠙⠒⠀⠓⠁"), ("10\u{200C}ها", "⠼⠁⠚⠀⠓⠁"),
                // The heh of خانه is silent, and those of راه, کوه and گروه are spoken.
                ("خانه\u{200C}ها", "⠭⠁⠝⠓⠀⠓⠁"), ("مساله\u{200C}ها", "⠍⠎⠁⠇⠓⠀⠓⠁"), ("راه\u{200C}ها", "⠗⠁⠓⠓⠁"),
                ("کوه\u{200C}ها", "⠅⠺⠓⠓⠁"), ("گروه\u{200C}ها", "⠛⠗⠺⠓⠓⠁"),
                // One beside a blank, at an end, or inside a Latin word parts nothing.
                ("\u{200C}می\u{200C}شود. \u{200C}", "⠍⠊⠩⠺⠙⠲⠀"), ("CD\u{200C}ROM", "⠒⠠⠠⠉⠙⠗⠕⠍⠒"),
            ], tableOfThisDevice("fa-ir-g1.utb")
        )
    }

    /// The ezafe after a silent heh is a yeh of its own (the manual, p. 57), whichever way the print has it.
    func testPersianEzafeAfterASilentHeh() throws {
        let braille = "⠭⠁⠝⠓⠀⠊⠀⠍⠁"
        try assertCells(
            [("خانه\u{200C}ی ما", braille), ("خانه\u{654} ما", braille), ("خان\u{6C0} ما", braille)], tableOfThisDevice("fa-ir-g1.utb")
        )
    }

    /// The six-dot escape alphabet of en-us-comp6.ctb keeps the last digit of
    /// \x0026 distinct from the letter f in \x002f. A numeric slash has its own sign.
    func testPersianQuotesFractionsAndCodes() throws {
        try assertCells(
            [
                ("\"سلام\"", "⠦⠎⠇⠁⠍⠴"), ("'۱'", "⠦⠼⠁⠴"), ("۶۰°", "⠼⠋⠚⠴"), ("—", "⠤⠤"),
                ("1/2", "⠼⠁⠌⠃"), ("١/٢", "⠼⠁⠌⠃"), ("۱۲/۳۴", "⠼⠁⠃⠌⠉⠙"),
                ("&", "⠄⡳⠭⠴⠴⠆⠖⠄"), ("/", "⠄⡳⠭⠴⠴⠆⠋⠄"),
                ("ب|ت", "⠃⠄⡳⠭⠴⠴⠶⠉⠄⠞"), ("ب☐ت", "⠃⠄⡳⠭⠆⠖⠂⠴⠄⠞"),
            ], tableOfThisDevice("fa-ir-g1.utb")
        )
    }

    #if os(iOS)
    /// Greek's table has six-dot cells for a bracket or a quotation mark that opens or closes a word, and had eight dots for any
    /// other, so that no book with "f(x)" or "(...)" was exported. macOS's table doesn't load in TextMouth.
    func testGreekMarksThatOpenOrCloseNoWord() throws {
        try assertCells(
            [
                ("(α)", "⠶⠁⠶"), ("f(x)", "⠰⠋⠶⠰⠭⠶"), ("μαθητής(τρια)", "⠍⠁⠹⠜⠞⠐⠜⠎⠶⠞⠗⠊⠁⠶"), ("(%)", "⠶⠈⠴⠶"), ("(...)", "⠶⠲⠲⠲⠶"),
                ("«α»", "⠦⠁⠴"), ("« α »", "⠦⠀⠁⠀⠴"), ("[α]", "⠷⠁⠾"), ("[...]", "⠷⠲⠲⠲⠾"), ("{α}", "⠯⠁⠽"), ("α{β}", "⠁⠯⠃⠽"),
                ("\"α\"", "⠠⠦⠁⠴⠄"), ("\"...α\"", "⠠⠦⠲⠲⠲⠁⠴⠄"), ("(\"€5\")", "⠶⠠⠦⠈⠑⠼⠑⠴⠄⠶"),
            ], "el.ctb"
        )
    }

    /// el.ctb's prepunc and postpunc signs for a double quote, as in "α". A symbol with
    /// no letter or punctuation class used to get two closing signs, or the pair reversed.
    func testGreekQuotesAroundASymbolOpenAndClose() throws {
        try assertCells(
            [
                ("\"+\"", "⠠⠦⠬⠴⠄"), ("\"☐\"!", "⠠⠦⠄⡳⠰⠭⠃⠋⠁⠚⠄⠴⠄⠖"),
                ("(\" δ \")", "⠶⠠⠦⠀⠙⠀⠴⠄⠶"), ("\"(\" και \"+\"", "⠠⠦⠶⠴⠄⠀⠅⠣⠀⠠⠦⠬⠴⠄"),
            ], "el.ctb"
        )
    }

    /// Greek's question mark, semicolon, dash and curled quotation marks as books type them were written as codes: "Τι;" ended
    /// in '\x003b', cell for cell.
    func testGreekMarksAsBooksTypeThem() throws {
        try assertCells(
            [("τι;", "⠞⠊⠢"), ("α\u{B7} β", "⠁⠆⠀⠃"), ("— α — β", "⠠⠤⠀⠁⠀⠠⠤⠀⠃"), ("α – β", "⠁⠀⠠⠤⠀⠃"), ("\u{201C}α;\u{201D}", "⠠⠦⠁⠢⠴⠄")], "el.ctb"
        )
    }
    #endif

    /// en-gb-g1.utb spells out "com" after a hyphen. With the nonbreaking hyphen
    /// the reader used to lose all three letters, reading "e − merce" (B316).
    func testBritishNonbreakingHyphenKeepsComInTheWord() throws {
        let table = try tableOfThisDevice(british)
        let words = ["e-commerce", "non-commercial", "self-composed"]
        let firm = words.map { $0.replacingOccurrences(of: "-", with: "\u{2011}") }
        let cells = try BrailleTranslator.translate(firm, table: table, direction: .printToBraille, workingIn: work)
        XCTAssertEqual(cells, try BrailleTranslator.translate(words, table: table, direction: .printToBraille, workingIn: work))
        XCTAssertEqual(try BrailleTranslator.translate(cells, table: table, direction: .brailleToPrint, workingIn: work), words)
    }

    /// The capitals of Bashkir's own letters are written as the small ones, as its table writes all others, and Hungarian's "ź" as
    /// its "ž". With eight dots for them, a book with one of them wasn't exported (B316).
    func testLettersThatATableHadInEightDots() throws {
        let bashkir = try tableOfThisDevice("ba.utb"), own = "ӘӨҠҒҪҘҺҮҢ"
        let cells = try BrailleTranslator.translate(
            [own, own.lowercased(), "Һәм Өфө", "БАШҠОРТ", "5 Ҡ"], table: bashkir, direction: .printToBraille, workingIn: work
        )
        XCTAssertEqual(cells, ["⠜⠣⠩⠻⠌⠬⠧⠽⠹", "⠜⠣⠩⠻⠌⠬⠧⠽⠹", "⠧⠜⠍⠀⠣⠋⠣", "⠃⠁⠱⠩⠕⠗⠞", "⠼⠑⠀⠩"])
        try assertCells(
            [("Łódź", "⠇⠪⠙⠣"), ("Łódź–Warszawa", "⠇⠪⠙⠣⠤⠤⠺⠁⠗⠱⠁⠺⠁"), ("\u{2512}\u{2571}", "⠶⠢")], tableOfThisDevice("hu-hu-g2.ctb")
        )
    }

    /// The other tables with eight dots for a mark in some places, or everywhere: Hungarian's "’" that closes no word, Hebrew's
    /// "[" that opens none, the hyphen at which no line ends, Swedish's "«", and Norwegian's "¹".
    func testMarksOfOtherLanguagesInSixDots() throws {
        try assertCells([("O’Neill", "⠕⠠⠄⠝⠑⠊⠇⠇"), ("a „ b", "⠁⠀⠦⠀⠃"), ("a[–b]", "⠁⠨⠮⠤⠤⠃⠨⠵"), ("a’–b", "⠁⠠⠄⠤⠤⠃")], tableOfThisDevice("hu-hu-g2.ctb"))
        try assertCells([("[...]", "⠠⠶⠨⠨⠨⠶⠄"), ("אב[גד]", "⠁⠧⠠⠶⠛⠙⠶⠄")], tableOfThisDevice("he-IL.utb"))
        try assertCells([("10\u{2011}letnica", "⠼⠁⠚⠤⠇⠑⠞⠝⠊⠉⠁")], tableOfThisDevice("sl.tbl"))
        try assertCells([("a\u{2011}b", "⠁⠤⠃")], tableOfThisDevice("ckb.tbl"))
        try assertCells([("well\u{2011}known", "⠺⠑⠇⠇⠤⠐⠅⠝")], tableOfThisDevice(british))
        try assertCells([("«Hej», ‹du›", "⠰⠠⠓⠑⠚⠶⠃⠂⠀⠐⠙⠥⠐")], tableOfThisDevice("sv-g1.ctb"))
        try assertCells([("ord¹", "⠕⠗⠙⠨⠼⠁"), ("1¹", "⠼⠁⠨⠁")], tableOfThisDevice("no-no-g1.ctb"))
    }

    /// Italian's accented capitals are the small letters after the capital sign, and all of print's quotation marks are ⠦ and ⠴
    /// (Codice Braille Italiano, 2022, signs 1, 3, 6, and 22). The tables wrote a blank for each, and for a dash inside a word.
    func testItalianCapitalsAndMarks() throws {
        try assertWrites([
            ("Scrive: “Buongiorno” e va.", ".SCRIVE3 8.BUONGIORNO0 E VA4"), ("«Sì», rispose.", "8.S/01 RISPOSE4"),
            ("CITTÀ PERCHÉ GIOVENTÙ", "..CITT( ..PERCH= ..GIOVENT)"), ("È vero, l’amico.", ".! VERO1 L'AMICO4"),
            ("casa—e poi", "CASA--E POI"), ("a — b", "A _- B"),
        ], tableOfThisDevice("it-it-comp6.utb"), readsAs: [
            "Scrive: \"Buongiorno\" e va.", "\"Sì\", rispose.", "CITTÀ PERCHÉ GIOVENTÙ", "È vero, l'amico.", "casa―e poi", "a — b",
        ])
    }

    /// The pack's table read "così" right in the first word of a paragraph alone, and "cos/" in any other, and "un po 'di" for
    /// "un po' di"; macOS's table read "disse" as "di§e" (FU146).
    func testItalianWordsComeBack() throws {
        let table = try tableOfThisDevice("it-it-comp6.utb")
        let prints = [
            "è così, sì.", "di lì a un po' di tempo", "un po'", "disse (così) adesso", "l'amico di mercoledì",
            "COSÌ", "È LÌ IL CAFFÈ", "DÌ, dì", "Ì", "vai a https://example.org/docs/", "il sito example.it/",
            "il file /tmp/", "il sentiero audio/libri/", "www.italia.it/ e così",
            // The older Mac table wrote slashes as full stops. Dots 3 and
            // 4 can also stand for the final letter of the word before one.
            "rispondi sì/no", "il giorno 12/09", "1/2", "lunedì/martedì",
        ]
        let braille = try BrailleTranslator.translate(prints, table: table, direction: .printToBraille, workingIn: work)
        XCTAssertEqual(try BrailleTranslator.translate(braille, table: table, direction: .brailleToPrint, workingIn: work), prints)
    }

    // MARK: - The Marks of Typeset Books

    /// liblouis writes the code of a character that a table doesn't know. "well‐known", with the hyphen of typeset books, was
    /// "well'\x2010'known" in American and German braille, and with 60 other tables of the pack's 181 (B336).
    func testTypesetHyphensDashesAndQuotationMarksHaveCells() throws {
        let samples = [
            ("well\u{2010}known", "WELL-\"KN"), ("E\u{2010}COMMERCE", ";,,E-COMM]CE"), ("1914\u{2012}1918", "#AIAD-AIAH"),
            ("now\u{2015}come", "N[--COME"), ("«Oui», he said", "8,\\I01 HE SD"),
        ]
        XCTAssertEqual(try written(samples.map(\.0), contracted), samples.map(\.1))
        // American braille has a word for the minus sign.
        XCTAssertEqual(try written(["3\u{2212}2"], contracted), ["#C M9US #B"])
        XCTAssertEqual(try written(["well\u{2010}known", "«Oui»"], uncontracted), ["WELL-KNOWN", "8,OUI0"])
        XCTAssertEqual(try written(["1914\u{2012}1918", "now\u{2015}come", "«Oui»"], "en-ueb-g2.ctb"), ["#AIAD-#AIAH", "N[\",-COME", "_8,\\I_0"])
        try assertCells([("Nord\u{2010}Süd", "⠝⠕⠗⠙⠤⠎⠳⠙"), ("E\u{2011}Mail", "⠑⠤⠍⠁⠊⠇")], tableOfThisDevice("de-g0.utb"))
        try assertCells([("“Jes”", "⠦⠨⠚⠑⠎⠴"), ("l’amo", "⠇⠄⠁⠍⠕")], tableOfThisDevice("eo.tbl"))
        // These tables write a blank for a character that they don't know, and wrote one for each of these marks (FU146).
        try assertCells([("‹a›", "⠶⠁⠶")], tableOfThisDevice("fr-bfu-comp6.utb"))
        try assertCells([("‹a›", "⠐⠁⠐")], tableOfThisDevice("no-no-g0.utb"))
        try skipWithoutBritishTables()
        XCTAssertEqual(try written(["1914\u{2012}1918", "now\u{2015}come", "«Oui»"], british), ["#AIAD-#AIAH", "N[--COME", "8,\\I0"])
    }

    /// No table of the pack writes the code of such a mark, eight cells or more, if it has cells for the typed one.
    func testNoTableWritesACodeWhereTheTypedMarkHasCells() throws {
        let kinds = [("-", "\u{2010}\u{2011}\u{2012}\u{2013}\u{2014}\u{2015}\u{2212}"), ("'", "‘’‚‹›"), ("\"", "“”„«»")]
        for table in BrailleTableCatalog.bundledAll.map(\.id) {
            for (typed, marks) in kinds {
                let cells = try BrailleTranslator.translate(
                    [typed] + marks.map(String.init), table: table, direction: .printToBraille, workingIn: work
                )
                guard cells[0].count < 8 else { continue }
                let codes = zip(marks, cells.dropFirst()).filter { $0.1.count >= 8 }.map(\.0)
                XCTAssertEqual(codes, [], table)
            }
        }
    }

    /// Liblouis 3.39 with only the eight-dot undefined rule omitted. The apostrophe around the code is
    /// dot 3 in lt-6dot.utb and dot 5 in sv-6common.uti. Swedish also signs an isolated a and b, as
    /// lou_translate does with the unchanged table, but leaves the pairs ab and cd unmarked.
    func testACharacterTheTableDoesNotKnowIsWrittenAsItsCode() throws {
        for (name, quote, a, b) in [("lt-6dot.utb", "⠄", "⠁", "⠃"), ("sv-g1.ctb", "⠐", "⠒⠁", "⠒⠃")] {
            let box = quote + "⡳⠭⠃⠋⠁⠚" + quote
            let faces = "\(quote)⡳⠽⠁⠋⠋⠙⠃\(quote)\(quote)⡳⠽⠁⠋⠋⠙⠉\(quote)"
            try assertCells(
                [("a\u{2610}b", a + box + b), ("ab\u{2610}cd", "⠁⠃" + box + "⠉⠙"), ("\u{1F642}\u{1F643}", faces)],
                tableOfThisDevice(name)
            )
        }
        // lt-6dot.utb explicitly gives the replacement character the very same eight-dot sign.
        try assertCells([("\u{FFFD}", "⠄⡳⠭⠋⠋⠋⠙⠄")], tableOfThisDevice("lt-6dot.utb"))
    }

    /// Every other table that includes sv-6common.uti uses its punctuation too. The longest escape
    /// is liblouis 3.39's '\z0010fffd' with that file's undefined rule omitted.
    func testSwedishEscapePunctuationInEveryTableThatUsesIt() throws {
        var tables = ["sv-g0.utb", "sv-g1.ctb", "sv-g2.ctb"]
        #if os(iOS)
        tables += ["ovd-6g0.utb", "smi-6g0.utb", "sv-6g0d.utb", "sv-6g0p.utb", "sv-6g1d.ctb", "sv-6g2d.ctb"]
        #endif
        for name in tables {
            try assertCells([("\u{10FFFD}", "⠐⡳⠵⠚⠚⠁⠚⠋⠋⠋⠙⠐")], tableOfThisDevice(name))
        }
    }

    // MARK: - Raised and Lowered Figures

    /// UEB puts ⠰⠔ before a superscript and ⠰⠢ before a subscript, and the grouping signs round one that is no single number or
    /// letter (3.24 and 11.4). All but ² and ³ were written as codes, "'\x00b9'" cell for cell (B276).
    func testRaisedAndLoweredFiguresInUEB() throws {
        try assertWrites(
            [
                ("H₂O", ",H;5#B,O"), ("CO₂", ",,CO;5#B"), ("10²⁵", "#AJ;9#BE"), ("m²", "M;9#B"), ("s⁻¹", "S;;9<\"-#A>"), ("Fe³⁺", ",FE;;9<#C\"6>"),
                ("xⁿ", "X;9N"), ("aₙ", "A;5N"), ("x²a", "X;9#B;A"), ("²³⁵U", ";9#BCE,U"), ("word¹", "^W;9#A"), ("word,⁵ and", "^W1;9#E &"), ("Here.¹²", ",\"H4;9#AB"),
            ], "en-ueb-g2.ctb"
        )
    }

    /// "Contractions may not follow a number" (6.5.3): "¹The" was written with the sign of "the", and the end of "x²ing" was lost
    /// on its way back.
    func testLettersAfterARaisedNumberInUEB() throws {
        try assertWrites([("¹The end", ";9#A,THE 5D"), ("x²ing", "X;9#B;ING"), ("a₁b", "A;5#A;B")], "en-ueb-g2.ctb")
    }

    /// A mark and what closes a quotation or a bracket stand before a note's number: "“So,”⁵" read "Soea", and with other marks
    /// "Sobb", "Socc", and "Soff".
    func testMarksBeforeANoteAreMarksInUEB() throws {
        try assertWrites(
            [("“So,”⁵ he", "8,SO10;9#E HE"), ("(so;)⁵ he", "\"<SO2\">;9#E HE"), ("“So:”⁵ he", "8,SO30;9#E HE"), ("“So!”⁵ He", "8,SO60;9#E ,HE")], "en-ueb-g2.ctb"
        )
    }

    /// British braille has ⠬ and ⠡ with "lower numbers without the numeral sign", and the separation sign before a mark (6.5.7 and
    /// 7.5.14; most of these are its examples), which are "ing" and "ch" in a word (B276).
    func testRaisedAndLoweredFiguresInBritishBraille() throws {
        try skipWithoutBritishTables()
        try assertWrites(
            [
                ("m²", ";M+2"), ("cm³", "CM+3"), ("x⁻⁵", ";X+;-5"), ("H₂O", ";,H*2,O"), ("CO₂", ",,CO*2"), ("H₂SO₄", ";,H*2,,SO*4"), ("vitamin B₁₂", "VITAM9 ;,B*12"),
                ("3 m²; 5mm².", "#C ;M+2,2 #E;MM+2,4"), ("10⁸", "#AJ+8"), ("xⁿ", ";X+;N"), ("aₙ", ";A*;N"), ("A₁, a²", ";,A*1,1 ;A+2"), ("Fe³⁺", ",FE+3;6"), ("(a + b)²", "7A ;6;B7+2"),
                ("the ring, much; bring:", "! R+1 M*2 BR+3"), ("a² + b²", ";A+2 ;6;B+2"), ("5 m/s²", "#E ;M_/;S+2"), ("10 persons/km²", "#AJ P]SONS_/KM+2"),
                ("3 in²", "#C 9+2"), ("CH₄", ",,**4"), ("Ca(OH)₂", ",CA7,,OH7*2"), ("PM₁₀", ",,PM*10"), ("(child) (Bach)", "7*7 7,BA*7"),
            ], british
        )
    }

    /// American braille puts them "in parentheses" in their place (the manual, 14.6), and so they come back.
    func testRaisedAndLoweredFiguresInAmericanBraille() throws {
        let samples = [("H₂O", "H(2)O"), ("CO₂", "CO(2)"), ("10²⁵", "10(25)"), ("x⁻¹", "x(-1)"), ("25 m²; 3 cm³.", "25 m(2); 3 cm(3)."), ("xⁿ and aₙ", "x(n) and a(n)"), ("(a + b)² = c²", "(a + b)(2) = c(2)")]
        for table in [contracted, uncontracted] {
            let braille = try BrailleTranslator.translate(samples.map(\.0), table: table, direction: .printToBraille, workingIn: work)
            XCTAssertEqual(try BrailleTranslator.translate(braille, table: table, direction: .brailleToPrint, workingIn: work), samples.map(\.1), table)
        }
        XCTAssertEqual(try written(["H₂O", "(a+b)²"], contracted), [";,H7#B7,O", "7A@+;B77#B7"])
    }

    /// The number of a note stands after an asterisk in American and British braille, with a space before the two and after (the
    /// manual, 17.3; British 7.2.3 to 7.2.5). American braille writes the mark that follows it before it.
    func testNumbersOfNotes() throws {
        try skipWithoutBritishTables()
        let samples = [("a note¹ and", "A NOTE 99#A &"), ("The end.²", ",! 5D4 99#B"), ("“So.”¹² He", "8,S40 99#AB ,HE"), ("³ The note", "99#C ,! NOTE"), ("in 1945⁴", "9 #AIDE 99#D"), ("(in 1945)³", "7IN #AIDE7 99#C")]
        for table in [contracted, british] { XCTAssertEqual(try written(samples.map(\.0), table), samples.map(\.1), table) }
        // No year, range, decade, amount of money, or king's numeral is raised to a power, and inches are.
        let notes = ["(1914-1918)²", "(p. 12)²", "pp. 12-15²", "the 1990s²", "World War I²", "£500²", "wait in²"]
        for table in [contracted, british] {
            let read = try BrailleTranslator.translate(
                try written(notes, table).map(brailleCells), table: table, direction: .brailleToPrint, workingIn: work
            )
            XCTAssertEqual(read, notes.map { $0.replacingOccurrences(of: "²", with: " *2") }, table)
        }
        XCTAssertEqual(try written(["said¹⁻³", "3 in²", "(x-1)²"], contracted), ["SD 99#A-C", "#C 97#B7", "7;X-#A77#B7"])
        XCTAssertEqual(try written(["word⁵, and"], contracted), ["^W1 99#E &"])
        XCTAssertEqual(try written(["word⁵, and"], british), ["^W 99#E1 &"])
    }

    /// British braille has word signs beside a stroke, "in/out" (4.6.5), which came back as "in/ou", and a word sign joined to
    /// "and/or" stands apart from it in print in both codes: "a and/or" read "aand/or" (B277).
    func testWordSignsBesideAStroke() throws {
        try skipWithoutBritishTables()
        try assertWrites(
            [("in/out", "IN_/\\"), ("Out/in,", ",\\_/IN1"), ("do/don't", "D_/DON'T"), ("you's", "Y'S"), ("either/or", "EI_/OR"), ("typist/stenographer", "TYPI/_//5OGRAPH]")],
            british
        )
        for table in [contracted, british] { try assertWrites([("the and/or rule", "!&_/OR RULE"), ("and with/without", "&)_/)\\T")], table) }
    }

    // MARK: - British Shortforms

    /// A shortform keeps its cells with an addition before or after it, "goodies", "greatest", and "lettered" (8.7.2), on
    /// both platforms. The iPhone's table, liblouis 3.39's, has 33 of them for whole words alone, and wrote "letters"
    /// `LETT]S` and "received" `RECEIV$` (B282).
    func testBritishShortformsTakeAdditions() throws {
        try skipWithoutBritishTables()
        try assertWrites(
            [
                ("goodies", "GDIES"), ("greatest", "GRTE/"), ("lettered", "LR$"), ("letters", "LRS"), ("received", "RCVD"),
                ("immediately", "IMMLY"), ("quickly", "QKLY"), ("friendly", "FRLY"), ("firstly", "F/LY"), ("unnecessary", "UNNEC"),
                ("blindfold", "BLFOLD"), ("afterwards", "AFWS"), ("aftermath", "AFMA?"), ("an \u{201C}afterthought\u{201D}", "AN 8AF?\"\\0"),
                ("roundabouts", "R.DABS"), ("hereinafter", "\"H9AF"), ("hereafter", "\"HAF"), ("midafternoon", "MIDAFN"),
            ], british
        )
    }

    /// It isn't used where the word is another, "drafter" and "lacrosse" (8.7.2), nor are "after", "blind", and "friend"
    /// before a vowel, "aftereffects", "befriended", and "blinding" (8.7.3). The Mac's table, of an older liblouis, wrote
    /// "lacrosse" `LACRE`.
    func testBritishShortformsAreNotUsedForOtherWords() throws {
        try skipWithoutBritishTables()
        try assertWrites(
            [
                ("aftereffects", "AFT]E6ECTS"), ("befriended", "2FRI5D$"), ("blinding", "BL9D+"), ("blindingly", "BL9D+LY"),
                ("unfriended", "UNFRI5D$"), ("drafter", "DRAFT]"), ("rafters", "RAFT]S"), ("lacrosse", "LACROSSE"),
                ("muchacho", "MU*A*O"), ("furbelow", "FURBEL["), ("mustard", "MU/>D"), ("shoulder", "%\\LD]"),
            ], british
        )
    }

    /// The rule book's own list of words, Appendix III, against which the additions are measured: "acrosses" and "perhapses" are
    /// spelled out, since `ACRES` is "acres", and so is the name "Goodge"; "musty", "suchlike", and "somesuch" are not. Each is
    /// read back, as "afterword" is, which came back as "afword" (B282).
    func testBritishShortformsFollowTheRuleBooksList() throws {
        try skipWithoutBritishTables()
        try assertWrites(
            [
                ("acrosses", "ACROSSES"), ("perhapses", "P]HAPSES"), ("Goodge", ",GOODGE"), ("Livingood", ",LIV9GD"), ("Hapgood", ",HAPGD"),
                ("Osgood", ",OSGD"), ("belittle", "2LL"), ("belittled", "2LLD"), ("befriends", "2FRS"), ("befriended", "2FRI5D$"),
                ("musts", "M/S"), ("musty", "M/Y"), ("mustiness", "M/I;S"), ("mustang", "MU/ANG"), ("muster", "MU/]"),
                ("suchlike", "S*LIKE"), ("somesuch", "\"SS*"), ("nonesuch", "N\"OS*"), ("Afterword", ",AF^W"), ("colourblind", "COL\\RBL"),
            ], british
        )
    }

    // MARK: - The Pound Sign

    /// £ is ⠇ right before a number, and ⠈⠇ alone or beside a word (the manual, 13.1b, 13.1e, and 13.1g). liblouis
    /// wrote a number sign: "£5" was "##5", and "the £" ended in "ble".
    func testTheAmericanPoundSign() throws {
        for table in [contracted, uncontracted] {
            try assertWrites([
                ("£25", "L#BE"), ("£1.13", "L#A.AC"), ("£6-0-5", "L#F-J-E"), ("£1,000", "L#A1JJJ"), ("(£5)", "7L#E7"), ("£5m", "L#E;M"),
                ("£5-£10", "L#E-L#AJ"), ("US£5", ",,US@L#E"), ("5£", "#E@L"), ("£", "@L"),
            ], table)
        }
        try assertWrites([("The US$ and the £ fell", ",! ,,US@4 &! @L FELL")], contracted)
    }

    /// British braille's own £ is as liblouis writes it: ⠇ before a number, and ⠈⠇ alone (7.5.9).
    func testTheBritishPoundSign() throws {
        try skipWithoutBritishTables()
        try assertWrites([("£5", "L#E"), ("£8.75", "L#H1GE"), ("The £ rose", ",! @L ROSE")], british)
    }

    // MARK: - Marks Inside a Word

    /// A mark has one cell wherever it stands (Rule I): in abbreviations and initials (the manual, 13.2 to 13.2d), and in
    /// references, where a dot is a decimal point only between digits (17.5a). liblouis wrote computer braille's cells
    /// before a letter, so uncontracted "a.m." read "aµ.".
    func testMarksInsideAnAmericanWord() throws {
        for table in [contracted, uncontracted] {
            try assertWrites([
                ("a.m.", "A4M4"), ("7a.m.", "#G;A4M4"), ("U.S.", ",U4,S4"), ("Y.W.C.A.", ",Y4,W4,C4,A4"), ("Ph.D.", ",PH4,D4"),
                ("B.Sc.", ",B4,SC4"), ("q.i.d.", "Q4I4D4"), ("II.7", ",,II4#G"), ("p.12", "P4#AB"), ("9.1.a.", "#I.A4A4"),
                ("30.a.-f.", "#CJ4A4-F4"), ("VI.30a-f", ",,VI4#CJ;A-;F"), ("LA.E.2.4.1", ",,LA4,E4#B.D.A"), ("c.1850", "C4#AHEJ"),
            ], table)
        }
        // Without contractions no word has the marks' cells, so words run together read back too.
        try assertWrites(
            [("said,then", "SAID1THEN"), ("yes;no", "YES2NO"), ("yes:no", "YES3NO"), ("yes!no", "YES6NO"), ("yes?no", "YES8NO")], uncontracted
        )
    }

    /// The letter sign of a single letter comes after the mark before it, where liblouis put it before the mark.
    func testTheLetterSignAfterAMark() throws {
        for table in [contracted, uncontracted] {
            try assertWrites([("(x,y)", "7;X1;Y7"), ("X,Y", ";,X1;,Y")], table)
        }
        // liblouis has one ⠰ for the semicolon and the sign. Without contractions the letter needs none.
        XCTAssertEqual(try written(["x;y"], contracted), [";X2;Y"])
        XCTAssertEqual(try written(["x;y"], uncontracted), [";X2Y"])
    }

    /// "For punctuation which is adjacent to, but is not part of, the electronic address or file name, use literary braille punctuation
    /// marks. Place such marks outside the Computer Braille Code indicators" (Appendix C, section 3.j). liblouis wrote them inside, with
    /// ⠨ for the full stop, and curly quotation marks as 8 and 0 (B219).
    func testMarksBesideAWebAddressAreLiterary() throws {
        let samples = [
            // The document's own.
            ("website http://www.the_web.com?", "WEBSITE _+HTTP://WWW.THE__WEB.COM_:8"), ("to 1074.2986@compserve.com, or", "TO _+1074.2986@COMPSERVE.COM_:1 OR"),
            ("as \"first.txt.\"", "Z 8_+FIRST.TXT_:40"),
            ("See www.a.org.", ",SEE _+WWW.A.ORG_:4"), ("(www.a.org).", "7_+WWW.A.ORG_:74"), ("“www.a.org”;", "8_+WWW.A.ORG_:02"),
            ("‘www.a.org’ and", ",8_+WWW.A.ORG_:0' &"), ("[www.a.org]: he", ",7_+WWW.A.ORG_:7'3 HE"),
            // What belongs to the address.
            ("www.a.org/Tea_(meal).", "_+WWW.A.ORG/_TEA__(MEAL)_:4"), ("www.a.org/x?y=z", "_+WWW.A.ORG/X?Y=Z_:"), ("www.a.org/...", "_+WWW.A.ORG/..._:"),
        ]
        try assertWrites(samples, contracted)
        try assertWrites([("See www.a.org, (www.b.org).", ",SEE _+WWW.A.ORG_:1 7_+WWW.B.ORG_:74")], uncontracted)
    }

    /// Keep punctuation inside a literal name in computer braille (EBAE
    /// Appendix C §3d). Ending it at an apostrophe turned ".cat's" into
    /// ".cat'so", and the letter sign in ".a_b" reached across a dash.
    func testAmericanLiteralNamesKeepTheirOwnPunctuation() throws {
        for table in [contracted, uncontracted] {
            try assertWrites([
                (".cat’s", "_+.CAT'S_:"), ("(.exe's)", "7_+.EXE'S_:7"),
                (".a_b-like", "_+.A__B-LIKE_:"), (".git_config", "_+.GIT__CONFIG_:"),
                (".a-b-c", "_+.A-B-C_:"), ("=c++", "_+=C++_:"),
                // A query stays inside the name. A final question mark is literary.
                (".cat?x-like", "_+.CAT?X-LIKE_:"), (".cat?", "_+.CAT_:8"),
                // An apostrophe or two before a bracket mustn't turn it into 7.
                ("=f'(x)", "_+=F_:'7;X7"), ("=f''(x)", "_+=F_:''7;X7"),
            ], table)
            // A trailing ellipsis stays outside the name.
            try assertWrites([(".a_b...", "_+.A__B_:'''")], table, readsAs: [".a_b. . ."])
        }
        try assertWrites([
            (".a_b--again", "_+.A__B_:--AG"), ("(=c++)-thing", "7_+=C++_:7-?+"),
            ("(.a')-thing", "7_+.A_:'7-?+"), (".cat?x--again", "_+.CAT?X_:--AG"),
        ], contracted, readsAs: [".a_b -- again", "(=c++)-thing", "(.a')-thing", ".cat?x -- again"])
    }

    /// Join the two codes where computer braille ends with a capital.
    /// The next letter sign used to turn "g" into "ong" or leave a
    /// semicolon before "ç". The cents sign has no letter sign.
    func testALetterSignAfterAComputerCapitalStartsALetter() throws {
        for table in [contracted, uncontracted] {
            let name = try XCTUnwrap(written([".aF"], table).first)
            let letters = try written(["g", "ç", "¢"], table)
            let read = try BrailleTranslator.translate(
                letters.map { brailleCells(name + $0) }, table: table, direction: .brailleToPrint, workingIn: work
            )
            XCTAssertEqual(read, [".aFg", ".aFç", ".aF¢"], table)
        }
    }

    /// The last letter of these names needs the literary accent sign.
    /// Alone it would read as a currency sign. Keep the real ones too.
    func testAnAccentedEndingOutsideComputerBrailleStaysALetter() throws {
        for table in [contracted, uncontracted] {
            try assertWrites([
                (".aç", "_+.A_:;@C"), ("=itemç", "_+=ITEM_:;@C"), (".aý", "_+.A_:;@Y"),
                ("(.aFç)", "7_+.A_F_:;@C7"), (".a.cà", "_+.A.C_:;@A"), (".aça", "_+.A_:@CA"),
                (".a1ç", "_+.A1_:;@C"), (".a¢", "_+.A_:@C"), ("=a¥", "_+=A_:@Y"),
                // The apostrophe pass must keep the letter sign too.
                (".a_ç’s", "_+.A___:;@C'S"), ("=x+ç's", "_+=X+_:;@C'S"),
                // Even where a number makes a currency sign likely.
                (".aç1", "_+.A_:;@C#A"), (".a¢1", "_+.A_:@C#A"),
                (".aè2", "_+.A_:;@E#B"), (".a€2", "_+.A_:@E#B"),
            ], table)
        }
        // The letter before the bracket also rules out the contraction "gg".
        try assertWrites([("(.aç)-thing", "7_+.A_:;@C7-?+")], contracted)
    }

    /// Unlike the contractions for "to", "by" and "into", a literal
    /// file ending stands apart from the word or number after it
    /// (EBAE Appendix C §3h). A mid-sentence dash still touches it.
    func testAmericanFileEndingsKeepTheFollowingSpace() throws {
        try assertWrites([
            (".to go", "_+.TO_: G"), (".to Go", "_+.TO_: ,G"), (".to 4", "_+.TO_: #D"),
            (".by him", "_+.BY_: HM"), (".into town", "_+.INTO_: T[N"),
            (".a go", "_+.A_: G"),
        ], contracted)
        try assertWrites([
            (".to  go", "_+.TO_: G"), (".to — this", "_+.TO_:--?"),
        ], contracted, readsAs: [".to go", ".to -- this"])
    }

    /// A lowercase file name or expression whose cells could be an italic
    /// word takes computer braille like an address (EBAE Appendix C §3).
    /// A single hyphen keeps the word together. Capitals and numbers have
    /// their own signs, so ".NET" and ".5" keep their literary cells.
    func testWebAddressesAndAMarkBeforeAWordStay() throws {
        let prints = ["www.boat.org", "See www.x.org/a.b for p.12.", ".NET"]
        XCTAssertEqual(try written(prints, contracted), ["_+WWW.BOAT.ORG_:", ",SEE _+WWW.X.ORG/A.B_: = P4#AB4", "4,,NET"])
        XCTAssertEqual(try written(prints, uncontracted), ["_+WWW.BOAT.ORG_:", ",SEE _+WWW.X.ORG/A.B_: FOR P4#AB4", "4,,NET"])
        try assertWrites([(".a and now", "_+.A_: & N["), ("(.exe)-test", "7_+.EXE_:7-TE/")], contracted)
        for table in [contracted, uncontracted] {
            try assertWrites([
                (".cat", "_+.CAT_:"), ("=it", "_+=IT_:"), ("(.dog)", "7_+.DOG_:7"),
                (".iPhone", "_+.I_PHONE_:"), (".iOS", "_+.I_>OS_:"), (".a.m.", "_+.A.M_:4"),
                (".aBCde12", "_+.A_>BC_<DE12_:"), ("(.cat)/notes", "7_+.CAT_:7_/NOTES"),
                ("on -- .hello", "ON--_+.HELLO_:"), ("x/.hello", ";X_/_+.HELLO_:"),
                ("cat-.dog", "CAT-.DOG"), ("to .hello", "TO _+.HELLO_:"), ("on -- .5", "ON--#.E"),
            ], table)
        }
    }

    // MARK: - Word Signs Written Together

    /// "And", "for", "of", "the", "with", and the word "a" have no blank between them (Rule XI.37, whose own examples are the
    /// first five). liblouis joined them to any "a" that begins what comes next, so that "the a.m. train" read back as
    /// "theaddm. train" (B219).
    func testAmericanWordSignsStandApartFromWhatIsNoWord() throws {
        try assertWrites([
            ("He is with the officer of the watch.", ",HE IS )! (FIC] (! WAT*4"),
            ("And of course you are right.", ",&( C\\RSE Y >E \"R4"), ("And, of course, you are right.", ",&1 ( C\\RSE1 Y >E \"R4"),
            ("Him we think of and love.", ",HM WE ?9K (& LOVE4"), ("GONE WITH THE WIND", ",,G\"O ,,) ,,! ,,W9D"),
            ("the a.m. train", "! A4M4 TRA9"), ("of a.m.", "( A4M4"), ("for a.k.a.", "= A4K4A4"), ("with a.c. power", ") A4C4 P[]"),
            ("the a's", "! ;A'S"), ("the a-b", "! ;A-;B"), ("the a/b", "! A_/B"), ("the a(n)", "! A7;N7"), ("the a1 road", "! A#A ROAD"),
            ("into the a.m. of the day", "96! A4M4 (! \"D"), ("THE a.m.", ",,! A4M4"),
            // The word "a", whatever mark follows it, and "to" and "by", which join anything but a mark (Rule XIII.41.a).
            ("of a cat", "(A CAT"), ("with a!", ")A6"), ("What for a?", ",:AT =A8"), ("to a.m. and by a.m.", "6A4M4 & 0A4M4"),
        ], contracted)
        // A dash or an ellipsis ends the word "a" too.
        XCTAssertEqual(try written(["with a--well", "with a\u{2014}well", "of a... pause"], contracted), [")A--WELL", ")A--WELL", "(A ''' PAUSE"])
    }

    /// Each letter of a range needs its own sign (EBAE II §12a(4)).
    /// Without them "A–Z." has the very cells of "A—As."
    func testLettersJoinedByADashKeepTheirSignsBeforeAStop() throws {
        XCTAssertEqual(try written(["A–Z.", "a--z."], uncontracted), [";,A--;,Z4", ";A--;Z4"])
        try assertWrites([
            ("A–Z.", ";,A--;,Z4"), ("A—Z.", ";,A--;,Z4"), ("A--Z.", ";,A--;,Z4"), ("a--z.", ";A--;Z4"),
            ("A—As.", ",A--,Z4"), ("I—I", ",I--,I"), ("A-Z.", ";,A-,Z4"),
        ], contracted, readsAs: ["A -- Z.", "A -- Z.", "A -- Z.", "a -- z.", "A -- As.", "I -- I", "A-Z."])
        // An ending is no first letter of a range. A letter sign in
        // front of the word "I" made the preceding s a capital too.
        try assertWrites([
            ("ABC's—I.", ",,ABC'S--,I4"), ("BBC's—a", ",,BBC,''S--A"), ("CD's——I", ";,,CD,''S----,I"),
        ], contracted, readsAs: ["ABC's -- I.", "BBC's -- a", "CD's --  -- I"])
    }

    /// The British letter sign (5.6.2) distinguishes a lowercase i
    /// or o from the words I and O on either side of a dash.
    func testSmallLettersBesideABritishDashStaySmall() throws {
        try skipWithoutBritishTables()
        try assertWrites([
            ("i—o", ";I--;O"), ("USA——i", ",,USA----;I"), ("a—o.", "A--;O4"), ("USA—I", ",,USA--,I"), ("USA—O", ",,USA--,O"),
        ], british, readsAs: ["i -- o", "USA --  -- i", "a -- o.", "USA -- I", "USA -- O"])
    }

    /// Two dashes need four cells (EBAE I §6). Contracted American
    /// braille gave them three and the next letter began with "com".
    func testAmericanDoubleDashKeepsAllFourCells() throws {
        for table in [contracted, uncontracted] {
            XCTAssertEqual(
                try written(["d——d", "d——n", "d—d", "d----d"], table),
                [";D----;D", ";D----;N", ";D--;D", ";D----;D"], table
            )
        }
        XCTAssertEqual(try written(["----shire"], contracted), ["----%IRE"])
    }

    /// Even with an extra space, "His" takes its letters beside
    /// a dash (EBAE XIII §39). The word sign would open a quote.
    func testHisBeforeADashWithAnExtraBlank() throws {
        try assertWrites([
            ("His --  there", ",HIS-- \"!"), ("his —  it", "HIS-- X"), ("was --  he", "WAS-- HE"),
        ], contracted, readsAs: ["His --  there", "his --  it", "was --  he"])
    }

    /// A lower word sign cannot touch a dash (EBAE XIII §39). The
    /// table dropped the spaces next to an address after choosing
    /// those signs, so "his" read as "?" and "were" as "(".
    func testLowerWordsAcrossADashFromAnAddress() throws {
        try assertWrites([
            ("be -- www.a.org", "BE--_+WWW.A.ORG_:"),
            ("enough -- www.a.org", "5\\<--_+WWW.A.ORG_:"),
            ("were -- www.a.org", "W]E--_+WWW.A.ORG_:"),
            ("www.a.org -- his", "_+WWW.A.ORG_:--HIS"),
            ("www.a.org -- in", "_+WWW.A.ORG_:--IN"),
            ("www.a.org -- was", "_+WWW.A.ORG_:--WAS"),
        ], contracted)
    }

    /// A typed dash of three hyphens lost its last cell to "com" in
    /// "them---eh". British 4.3.6 and 8.4.20 distinguish the two dashes.
    func testBritishTypedDashDoesNotBeginTheNextWord() throws {
        try skipWithoutBritishTables()
        XCTAssertEqual(try written(["them---eh", "d---d", "d----d"], british), ["!M--EH", ";D--;D", ";D----;D"])
        // A blank only on the left made liblouis write "his -- comthere".
        // British 4.3.2 gives a dash inside a sentence no blanks.
        try assertWrites([
            ("his --there", "HIS--\"!"), ("his--there", "HIS--\"!"), ("his -- there", "HIS--\"!"), ("his——there", "HIS----\"!"),
        ], british, readsAs: ["his -- there", "his -- there", "his -- there", "his --  -- there"])
    }

    /// "No space is left between a mid-sentence dash and the words that immediately precede and follow it, regardless of print
    /// spacing" (the manual, 2.5a, whose own example the first is; British 4.3.2), and "his", "was", and the like are spelled
    /// beside it (Rule XIII.39). liblouis wrote their signs, "--8", which is a question mark there.
    func testADashInsideASentenceHasNoBlanks() throws {
        // The dash reads back with blanks, as a listener needs it.
        let samples = [
            ("He is tall \u{2014} six feet anyway.", ",HE IS TALL--SIX FEET ANYWAY4"), ("the King \u{2013} his Majesty", "! ,K+--HIS ,MAJE/Y"),
            ("it -- was so", "X--WAS S"), ("we \u{2014} were in", "WE--W]E 9"), ("it was \u{2013} Ann knew", "X WAS--,ANN KNEW"),
            // No sentence goes on there.
            ("Oh, my\u{2014} Jessica", ",OH1 MY-- ,JESSICA"), ("\u{2014} his", "-- 8"),
        ]
        XCTAssertEqual(try written(samples.map(\.0), contracted), samples.map(\.1))
        // The dash is no part of an address beside it.
        XCTAssertEqual(try written(["at www.a.org \u{2013} it is"], contracted), ["AT _+WWW.A.ORG_:--X IS"])
        // "When a dash represents a pause and separates complete sentences", it keeps them (the manual, 2.5a).
        XCTAssertEqual(
            try written(["tall \u{2014} six", "We won. \u{2014} Oh, boy!", "so \u{2013} I"], uncontracted), ["TALL--SIX", ",WE WON4 -- ,OH1 BOY6", "SO--,I"]
        )
        try skipWithoutBritishTables()
        XCTAssertEqual(try written(["the King \u{2013} his Majesty", "the King \u{2014} his"], british), ["! ,K+--HIS ,MAJE/Y", "! ,K+--HIS"])
    }

    /// The quotation mark after a number or a sign closes before a dash, as it does after a letter. liblouis wrote a typed one's ⠦, which
    /// opens a quotation: "5" -- a" came back as "5? -- a" once the dash lost its blanks.
    func testAQuotationMarkBeforeADashCloses() throws {
        let samples = [
            ("say \"5\" -- a", "SAY 8#E0--A"), ("(\"5\") -- so", "78#E07--S"), ("\"no\" -- a", "8NO0--A"), ("so -- \"no\"", "S--8NO0"),
        ]
        try assertWrites(samples, contracted)
        XCTAssertEqual(try written(["\"5\"\u{2014}a", "\"5\"--a"], contracted), ["8#E0--A", "8#E0--A"])
        try skipWithoutBritishTables()
        try assertWrites(samples, british)
    }

    /// "An unspaced hyphen is substituted for a dash" between "inclusive numbers" (the manual, 2.6c, whose own the first two
    /// are; British 4.3.1). liblouis wrote a dash in American braille, and in British braille wrote the short dash between
    /// words as a minus sign, ⠰⠤: "London–Paris" came back as "London;comParis".
    func testAShortDashIsAHyphenBetweenNumbersAndADashBetweenWords() throws {
        for table in [contracted, uncontracted] {
            XCTAssertEqual(
                try written(["1970\u{2013}1980", "1,258\u{2013}895", "6:15\u{2013}7:45", "\u{BD}\u{2013}\u{BE}"], table),
                ["#AIGJ-AIHJ", "#A1BEH-HIE", "#F3AE-#G3DE", "#A/B-#C/D"], table
            )
        }
        XCTAssertEqual(try written(["8:00\u{2014}8:30 is late"], contracted), ["#H3JJ--#H3CJ IS LATE"])
        try skipWithoutBritishTables()
        let samples = [
            ("1970\u{2013}1980", "#AIGJ-#AIHJ"), ("\u{BD}\u{2013}\u{BE}", "#A2-#C4"), ("London\u{2013}Paris", ",LONDON--,P>IS"), ("word \u{2013}word", "^W --^W"),
        ]
        XCTAssertEqual(try written(samples.map(\.0), british), samples.map(\.1))
    }

    /// The sign for "com" "must never be used in contact with a hyphen, a dash, or an apostrophe, even when a composition sign
    /// intervenes" (English Braille American Edition, XIII.44, whose own examples most of these are). After a dash it was a third
    /// ⠤ in a row, which was taken away: "will—come" came back as "will -- every" (B324).
    func testAmericanComHasNoSignAfterADash() throws {
        let examples = [
            ("I will\u{2014}come what may.", ",I W--COME :AT MAY4"), ("Will \u{2019}e \u{2019}commodate me?", ",W 'E 'COMMODATE ME8"),
            ("The book\u{2014}comparatively\u{2014}is not good.", ",! BOOK--COMP>ATIVELY--IS N GD4"), ("anti-Communist", "ANTI-,COMMUNI/"),
            ("commerce", "-M]CE"), ("coming", "-+"), ("Company", ",-PANY"), ("Com\u{2019}ere", ",COM']E"), ("3\u{2014}commas", "#C--COMMAS"),
            ("\u{201C}Come\u{201D} (coming) [comma]", "8,-E0 7-+7 ,7-MA7'"), ("O\u{2019}Comb", ",O',COMB"), ("\u{2019}Commodate me", "',COMMODATE ME"),
            ("e\u{2011}commerce", ";E-COMM]CE"), ("E\u{2011}COMMERCE", ";,,E-COMM]CE"),
        ]
        XCTAssertEqual(try written(examples.map(\.0), contracted), examples.map(\.1))
        // However the dash is typed. It reads back with blanks, as a listener needs it.
        let dashes = ["\u{2014}", "\u{2013}", " \u{2014} ", " \u{2013} ", " - ", "--", "---"]
        for (word, braille) in [("come", "COME"), ("Company", ",COMPANY"), ("COMMAS", ",,COMMAS")] {
            let cells = try written(dashes.map { "telecom\($0)\(word)" }, contracted)
            XCTAssertEqual(cells, dashes.map { _ in "TELECOM--" + braille })
            XCTAssertEqual(
                try BrailleTranslator.translate(cells.map(brailleCells), table: contracted, direction: .brailleToPrint, workingIn: work),
                dashes.map { _ in "telecom -- " + word }
            )
        }
    }

    /// "The contraction for com must not be used in contact with the apostrophe, hyphen or dash. Examples: com'st; in-comer;
    /// most–comely" (British Braille, 8.4.20), nor with a capital sign between, which "does not affect the use of adjacent
    /// contractions" (5.2.15). "most–comely" was ⠍⠕⠌⠤⠤⠤⠑⠇⠽, a longer dash and "ely".
    func testBritishComHasNoSignAfterADash() throws {
        try skipWithoutBritishTables()
        let samples = [
            ("in-comer", "9-COM]"), ("anti-Communist", "ANTI-,COMMUNI/"), ("O\u{2019}Comb", ",O',COMB"), ("O\u{2019}COMB", ",,O'COMB"), ("coming to come", "-+ 6-E"),
            ("\u{201C}Come\u{201D} (coming)", "8,-E0 7-+7"),
        ]
        try assertWrites(samples, british)
        let dashes = ["\u{2014}", "\u{2013}", " \u{2014} ", " \u{2013} ", " - ", "--"]
        for (word, braille) in [("comely", "COMELY"), ("Company", ",COMPANY"), ("COMMAS", ",,COMMAS")] {
            let cells = try written(dashes.map { "most\($0)\(word)" }, british)
            XCTAssertEqual(cells, dashes.map { _ in "MO/--" + braille })
            XCTAssertEqual(
                try BrailleTranslator.translate(cells.map(brailleCells), table: british, direction: .brailleToPrint, workingIn: work),
                dashes.map { _ in "most -- " + word }
            )
        }
    }

    /// Korean has American braille's contractions for its English words, and lost "com" too.
    func testEnglishComAfterADashInKorean() throws {
        for table in ["ko-g2.ctb", "ko-2006-g2.ctb"] {
            try assertCells(
                [
                    ("now\u{2013}come", "⠝⠪⠤⠤⠉⠕⠍⠑"), ("now \u{2014} come", "⠝⠪⠤⠤⠉⠕⠍⠑"), ("now - come", "⠝⠪⠤⠤⠉⠕⠍⠑"),
                    ("now -- come", "⠝⠪⠤⠤⠉⠕⠍⠑"), ("e\u{2011}commerce", "⠰⠑⠤⠉⠕⠍⠍⠻⠉⠑"),
                ], table
            )
        }
    }

    /// British braille joins the same words, but leaves "a space ... between such words when one of them is part of a
    /// hyphenated compound word" (8.2.7, whose own examples these are).
    func testBritishWordSignsStandApartFromACompound() throws {
        try skipWithoutBritishTables()
        try assertWrites([
            ("of- and for-organisations", "(- & =-ORGANIS,NS"), ("uncalled-for and out of order", "UNCALL$-= & \\ ( ORD]"),
            ("the with-profits scheme", "! )-PR(ITS S*EME"), ("the a's", "! ;A'S"), ("the a-b", "! ;A-;B"),
            ("He is with the officer of the watch.", ",HE IS )! (FIC] (! WAT*4"), ("Him we think of and love.", ",HM WE ?9K (& LOVE4"),
        ], british)
    }

    // MARK: - Apostrophes and Single Quotation Marks

    /// The apostrophe is ⠄ wherever it stands, and a single quotation mark has two cells, ⠠⠦ or ⠴⠄ (Rules I.2 and I.4; British
    /// 4.1 and 4.7). Print has one character for the apostrophe and the closing mark. liblouis wrote British "1890’s" and
    /// "’Twas" with a quotation mark, and typed "rock 'n' roll" in both codes, and American “‘Hello,’” with an apostrophe (B219).
    func testApostrophesAndQuotationMarksAreToldApart() throws {
        let samples = [
            // The manual, 3.2 and 3.2a, and British Braille, 4.1.1 and 5.2.6.
            ("rock 'n' roll", "ROCK 'N' ROLL"), ("rock ’n’ roll", "ROCK 'N' ROLL"), ("rock’n’roll", "ROCK'N'ROLL"), ("’Twas", "',TWAS"),
            ("'Twas", "',TWAS"),
            ("goin’ home", "GO9' HOME"), ("the dogs’ tails", "! DOGS' TAILS"), ("the dogs' tails", "! DOGS' TAILS"),
            ("fo’c’s’le", "FO'C'S'LE"), ("will-o’-the-wisp", "W-O'-!-WISP"), ("D’Artagnan", ",D',>TAGNAN"), ("Y’all", ",Y'ALL"), ("o’clock", "O'C"),
            // Marks of quotations, also around words that end like "dogs’" and "goin’", and after a mark.
            ("‘Hello,’ he said.", ",8,HELLO10' HE SD4"), ("'Hello,' he said.", ",8,HELLO10' HE SD4"), ("he said ‘no’.", "HE SD ,8NO0'4"),
            ("“She said ‘go.’”", "8,%E SD ,8G40'0"), ("a ‘new’ and ‘old’ world", "A ,8NEW0' & ,8OLD0' _W"), ("(‘yes’)", "7,8YES0'7"),
            ("‘the dogs’ tails,’ he said", ",8! DOGS' TAILS10' HE SD"), ("‘the dogs’ ran", ",8! DOGS0' RAN"),
            // A paragraph may leave a quotation open, which another one ends.
            ("‘he let all the dogs’ tails go", ",8HE LET ALL ! DOGS' TAILS G"),
            ("“’Twas so,” he said", "8',TWAS S10 HE SD"),
            // The mark after punctuation ends the quotation, and one before it is a dropped letter's: that one ended it (B338).
            ("‘You might ha’ been there,’ he said.", ",8,Y MI<T HA' BE5 \"!10' HE SD4"), ("‘A kind creetur’,’ he said.", ",8,A K9D CREETUR'10' HE SD4"),
            // Inside another quotation the mark after punctuation ends the outer one.
            ("‘I knew ‘Boz’ well,’ he said.", ",8,I KNEW ,8,BOZ0' WELL10' HE SD4"), ("‘‘Boz’ went.’ ‘He ha’ gone.’", ",8,8,BOZ0' W5T40' ,8,HE HA' G\"O40'"),
            ("'Is it 'yes' or 'no'?' he said.", ",8,IS X ,8YES0' OR ,8NO0'80' HE SD4"),
            // A typed mark before an apostrophe opens a quotation. It was an apostrophe too, or ended the quotation before it (B324).
            ("he said, ''Twas nothing,' and", "HE SD1 ,8',TWAS NO?+10' &"), ("\"''Twill do,'\" he said", "8,8',TWILL D10'0 HE SD"),
            ("'Come on, he says. ''Ere yer are!'", ",8,-E ON1 HE SAYS4 ,8',]E Y] >E60'"),
        ]
        try assertWrites(samples, contracted)
        // A number's sign goes before its apostrophe (the manual, 3.2b; British 6.1.2).
        try assertWrites([("1990’s", "#AIIJ'S"), ("’59", "#'EI"), ("'59", "#'EI"), ("the ’90s", "! #'IJ;S")], contracted)
        // A typed mark before a longer number than a year's two digits opens a quotation.
        try assertWrites([("'10:30 is fine,' he said", ",8#AJ3CJ IS F9E10' HE SD"), ("'1990,' he said", ",8#AIIJ10' HE SD")], contracted)
        try assertWrites([("rock ’n’ roll", "ROCK 'N' ROLL"), ("I’LL", ",,I'LL"), ("o’clock", "O'CLOCK"), ("goin' home", "GOIN' HOME")], uncontracted)
        try skipWithoutBritishTables()
        // British braille has no "in" in "goin'".
        try assertWrites(samples.map { ($0.0, $0.1.replacingOccurrences(of: "GO9'", with: "GOIN'")) }, british)
        try assertWrites([("the ’45", "! #'DE"), ("1890’s", "#AHIJ'S"), ("1890's", "#AHIJ'S"), ("the ’90s", "! #'IJS")], british)
    }

    /// The British tables took the letter after the apostrophe of "O'D", "O'L", and "HA'P" along, and its capital sign came after it:
    /// "O'Dowd" was "O'dOwd" (B346). "be, con and dis may not be contracted before or after the apostrophe" (8.4.17), "O'Connor" (8.10.5).
    func testBritishNamesAfterAnApostropheKeepTheirCapital() throws {
        try skipWithoutBritishTables()
        try assertWrites([
            ("Mrs O'Dowd", ",MRS ,O',D[D"), ("John O’Leary’s", ",JOHN ,O',LE>Y'S"), ("Smith-O'Donnell", ",SMI?-,O',DONNELL"), ("O'DAY", ",,O'\"D"),
            ("HA'PENNY", ",,HA'P5NY"), ("O'Connor", ",O',CONNOR"), ("O'BEHAN", ",,O'BEHAN"), ("O'Disney", ",O',DISNEY"), ("t'believe", "T'BELIEVE"),
            ("o'clock", "O'C"), ("o'er", "O']"),
        ], british)
        XCTAssertEqual(try written(["O'Dowd", "O'LEARY", "HA'PENNY"], "en-gb-g1.utb"), [",O',DOWD", ",,O'LEARY", ",,HA'PENNY"])
    }

    /// "One-cell whole-word contractions may be used when followed by the apostrophe only in the familiar word combinations" and "should not
    /// be used after the apostrophe" (Rule XI.36.b, and the manual's list of words; British 8.2.3): "do'" came back as "d'".
    func testAWordSignBesideAnApostropheIsSpelledOut() throws {
        let samples = [
            ("d'you know", "D'Y\\ \"K"), ("D’you", ",D'Y\\"), ("the do' was", "! DO' 0"), ("cur'us", "CUR'US"),
            ("it's", "X'S"), ("you'll", "Y'LL"), ("can't", "C'T"), ("the child's", "! *'S"), ("‘Can you do’ so", ",8,C Y D0' S"),
            ("this'n", "?IS'N"), ("out'n", "\\T'N"), ("more'n", "MORE'N"), ("you'm", "Y\\'M"),
        ]
        try assertWrites(samples, contracted)
        try assertWrites([("which'll", ":I*'LL"), ("You's", ",Y\\'S"), ("it'd've", "IT'D'VE")], contracted)
        // In capitals, too, a rare form has its letters (EBAE XI §36b).
        // "AS'LL" and "MORE'S" came back as "Z'll" and "M's".
        try assertWrites([("AS'LL", ",,AS'LL"), ("MORE'S", ",,MORE'S"), ("YOU'S", ",,Y\\'S")], contracted)
        try skipWithoutBritishTables()
        try assertWrites(samples, british)
        try assertWrites([("this'll", "?'LL"), ("which'll", ":'LL")], british)
        // British 8.2.3 spells rare colloquial forms out. "as'll" had
        // the very same cells as the letter and its ending in "z'll".
        try assertWrites([
            ("as'll", "AS'LL"), ("As’ll", ",AS'LL"), ("AS'LL", ",,AS'LL"), ("z'll", "Z'LL"),
            ("us'll", "US'LL"), ("more's", "M'S"), ("m's", ";M'S"),
            // A capital terminator before the apostrophe ends the
            // capitals of "YOU" (5.2.2–3). Keep a letter sign in 'al.
            ("YOU's", ",,Y\\,''S"), ("YOU'S", ",,Y'S"), ("but'al", "BUT';AL"),
        ], british)
        // British 5.2.12 allows the case of the s to be shown.
        // The letter sign for CD at a dash used to make both CD'S.
        try assertWrites([
            ("CD's—it", ";,,CD,''S--X"), ("CD'S—it", ";,,CD'S--X"),
            ("CD's——he", ";,,CD,''S----HE"), ("BBC's—ch", ",,BBC,''S--CH"),
        ], british, readsAs: ["CD's -- it", "CD'S -- it", "CD's --  -- he", "BBC's -- ch"])
        // The reader must not give a hyphen another terminator.
        // It would leave the word "it" as the letter x.
        try assertWrites([("BBC's-it", ",,BBC,''S-X"), ("ABC's-ch", ",,ABC,''S-CH")], british)
        // End the capitals before 's even when a hyphen follows.
        // The old cells still read "CD'S-it". In the new ones a word
        // sign is a word and spelled letters stay letters.
        try assertWrites([
            ("CD's-it", ";,,CD,''S-X"), ("CD'S-it", ";,,CD'S-X"),
            ("CD's-Children", ";,,CD,''S-,*N"), ("CD's-so", ";,,CD,''S-S"),
            ("CD's-x", ";,,CD,''S-;X"), ("CD's-H-H", ";,,CD,''S-,H-,H"),
        ], british)
    }

    /// "The letter sign is placed before a letter or letters to distinguish between the letter meaning and a number, a word, a
    /// whole-word contraction or a short-form word" (Rule II.12; British 5.6.1 and 8.7.5). Without it "ha'af" came back as
    /// "ha'after", and "y'll" as "you'll" (B334).
    func testLettersBesideAnApostropheThatLookLikeAWordHaveTheLetterSign() throws {
        let samples = [
            ("ha'af", "HA';AF"), ("Ha’af on the town", ",HA';AF ON ! T[N"), ("“Ba'al”", "8,BA';AL0"), ("ha'af-and-ha'af", "HA';AF-&-HA';AF"),
            ("y'll", ";Y'LL"), ("Y’ll see", ";,Y'LL SEE"), ("t'll", ";T'LL"), ("HA'AF", ",,HA';AF"), ("Y'LL", ";,,Y'LL"),
            // Nothing that these cells could be else.
            ("a've", "A'VE"), ("o't", "O'T"), ("y'see", "Y'SEE"), ("d'y'all", "D'Y'ALL"),
        ]
        try assertWrites(samples, contracted)
        try assertWrites([("HA'AF-PLAN", ",,HA';AF-PLAN")], contracted)
        // Uncontracted braille has no signs for words.
        try assertWrites([("ha'af", "HA'AF"), ("y'll", "Y'LL")], uncontracted)
        try skipWithoutBritishTables()
        try assertWrites(samples, british)
        try assertWrites([("HA'AF-PLAN", ",,HA';AF-,,PLAN")], british)
    }

    /// "The letter sign is required when a single letter which means a letter is followed by an apostrophe "s"" (Rule
    /// II.12.a(4), whose own examples the first two are; the manual, 12.1d(2), the third; British 4.1.2). liblouis left it out
    /// after a typed apostrophe, so that contracted "P'S" read back as "PEOPLE'S" (B219).
    func testALetterWithSHasTheLetterSign() throws {
        let samples = [
            ("Mind your p's and q's.", ",M9D YR ;P'S & ;Q'S4"), ("3 C's.", "#C ;,C'S4"), ("w's for v's", ";W'S = ;V'S"), ("p’s and q’s", ";P'S & ;Q'S"),
            ("P'S AND Q'S", ";,,P'S ,,& ;,,Q'S"), ("dot your i's", "DOT YR ;I'S"), ("“the o's”", "8! ;O'S0"),
            // No letter: "I is", and what is no more than a word's end.
            ("I's going", ",I'S GO+"), ("Will's hat", ",W'S HAT"), ("Mr/s's", ",MR_/S'S"),
        ]
        try assertWrites(samples, contracted)
        try assertWrites([("p's and q's", ";P'S AND ;Q'S"), ("THE A'S", ",,THE ;,,A'S")], uncontracted)
        try skipWithoutBritishTables()
        try assertWrites(samples, british)
    }

    /// A letter that "stands alone and is not followed by a period indicating an abbreviation" has the letter sign (Rule II.12.a(2)).
    /// Print tells at a paragraph's end alone: "Vitamin C." came back as "Vitamin Can."
    func testALetterThatEndsAParagraphHasTheLetterSign() throws {
        try assertWrites([
            ("Eat vitamin C.", ",EAT VITAM9 ;,C4"), ("(see Plan B.)", "7SEE ,PLAN ;,B47"), ("So am I.", ",S AM ,I4"),
            // A numeral has none (Rule VII.30).
            ("Chapter V.", ",*APT] ,V4"), ("Act X.", ",ACT ,X4"),
            ("Mr. J. Lee", ",MR4 ,J4 ,LEE"), ("the U.S.", "! ,U4,S4"),
        ], contracted)
    }

    /// "Do not use the letter indicator before the words a, I, and O" (the manual, 12.1b), as liblouis did before each of them in
    /// uncontracted American braille: "a cat" was ⠰⠁⠀⠉⠁⠞ (B219).
    func testTheWordsAIAndOHaveNoLetterSign() throws {
        let samples = [
            ("a cat", "A CAT"), ("I am", ",I AM"), ("“A cat,” he said", "8,A CAT10 HE SAID"), ("O Lord", ",O ,LORD"), ("(I see)", "7,I SEE7"),
            ("three-a-day", "THREE-A-DAY"), ("x and y", ";X AND ;Y"),
        ]
        try assertWrites(samples, uncontracted)
        try skipWithoutBritishTables()
        XCTAssertEqual(try written(samples.map(\.0), "en-gb-g1.utb"), samples.map(\.1))
    }

    /// "When Latin letters of such abbreviations immediately follow the non-Latin letter(s), insert a letter sign before the first
    /// Latin letter" (Rule VIII.31.c, whose own example is the first). "µg/mL" came back as "mg/mL" without.
    func testLatinLettersAfterAGreekOneHaveTheLetterSign() throws {
        // The Greek letter and the sign of a unit, two characters.
        XCTAssertEqual(try written(["3 \u{3BC}sec", "3 \u{B5}sec"], contracted), ["#C .M;SEC", "#C .M;SEC"])
        let units = [("5 µsec is", "#E .M;SEC IS"), ("5 µg/mL", "#E .M;G_/M,L"), ("10 µL", "#AJ .M;,L"), ("µm", ".M;M")]
        try assertWrites(units, contracted)
        try assertWrites(units, uncontracted)
    }

    /// The table wrote some marks beside µ as computer symbols. That
    /// dropped the period in "µ." and read the question mark as "th".
    func testPunctuationBesideABareMicroSign() throws {
        for table in [contracted, uncontracted] {
            try assertWrites([
                ("µ.", ".M4"), ("µ,", ".M1"), ("µ;", ".M2"), ("µ:", ".M3"),
                ("µ!", ".M6"), ("µ?", ".M8"), ("5 µ.", "#E .M4"),
            ], table)
        }
    }

    /// Letters that a hyphen joins have letter signs, a, i, and o too, which liblouis gave none: "the letters a-j" and "t-square"
    /// (Rule II.12.a(4)), "Triple-A" (the manual, 12.1d(1)), "A-team" (British 5.6.7). Beside a slash American braille has none,
    /// "c/o" (Rule II.12.b(1); the manual, 12.1d(3)), and British braille one, "a/c", and in brackets (5.6.2) (B219).
    func testLettersBesideAHyphenOrASlash() throws {
        let joined = [
            ("t-square", ";T-SQU>E"), ("Triple-A", ",TRIPLE-;,A"), ("A-team", ";,A-T1M"), ("X-ray", ";,X-RAY"), ("A-Z", ";,A-;,Z"), ("O-rings", ";,O-R+S"),
            // Words.
            ("three-a-day", "?REE-A-\"D"), ("A-hunting", ",A-HUNT+"), ("I-told-you-so", ",I-TOLD-Y-S"),
            // ⠙ after a letter sign is a "d", and ⠡ is "ch". "A-LIKE" was "A-L" (B324).
            ("Much A-do", ",M* ,A-D"), ("A-child", ",A-*"),
        ]
        try assertWrites(joined + [("the letters a-j", "! LRS ;A-;J"), ("b-1", ";B-#A"), ("a-1", ";A-#A"), ("A-LIKE", ",,A-L")], contracted)
        try assertWrites([("c/o", "C_/O"), ("Mr/s", ",MR_/S"), ("s/he", "S_/HE"), ("I/O", ",I_/,O"), ("item (a)", "ITEM 7A7")], contracted)
        try skipWithoutBritishTables()
        // The rule's own example (5.6.7): macOS's table and liblouis 3.39's differ over "letters", ⠇⠗⠎ (8.7.2) and spelled out.
        try assertWrites(joined + [("Folio 60 b-d", ",FOLIO #FJ ;B-;D"), ("a/c", ";A_/;C"), ("I/O", ";,I_/;,O"), ("(a)", "7;A7"), ("(I)", "7;,I7"), ("A-LIKE", ",A-,,L")], british)
    }

    // MARK: - Ellipses and Fractions

    /// "The ellipsis should be spaced and punctuated as a word" (Rule I.7), and of four dots one is a full stop: before the ellipsis after
    /// a word, and after it after a space (the manual, 15.3a). liblouis wrote four dots as two blanks, and joined three to the words (B219).
    func testAnAmericanEllipsisIsAWord() throws {
        let samples = [
            // The documents' own.
            ("“...life's only sign.”", "8''' LIFE'S ONLY SIGN40"), ("In . . . and out", ",9 ''' & \\"), ("career. . . . As", "C>E]4 ''' ,Z"),
            ("own . . . . Well", "[N '''4 ,WELL"), ("d..n", "D''N"), ("N.. Y...", ",N'' ,Y'''"),
            ("He stopped.... Then", ",HE /OPP$4 ''' ,!N"), ("stop... it", "/OP ''' X"), ("stop\u{2026}it", "/OP ''' X"), ("stop\u{2026}, he", "/OP '''1 HE"),
            ("stop...?", "/OP '''8"), ("“Yes...” he", "8,YES '''0 HE"), ("\"Yes...\" he", "8,YES '''0 HE"), ("‘...and so’", ",8''' & S0'"),
            ("(...)", "7'''7"), ("to... go", "TO ''' G"), ("yes...--no", "YES '''--NO"), ("1...5", "#A ''' #E"), ("STOP... NOW", ",,/OP ''' ,,N["),
        ]
        XCTAssertEqual(try written(samples.map(\.0), contracted), samples.map(\.1))
        XCTAssertEqual(try written(["He stopped.... Then", "wait...so"], uncontracted), [",HE STOPPED4 ''' ,THEN", "WAIT ''' SO"])
        // The leaders of a table of contents.
        XCTAssertEqual(try written(["One.............5"], uncontracted).map { $0.contains("'''") }, [false])
        try skipWithoutBritishTables()
        // "Following print's spacing" (British 4.4.3).
        XCTAssertEqual(try written(["stop... it", "Say pl..."], british), ["/OP''' X", ",SAY PL'''"])
    }

    /// "In a mixed number, the fraction is joined to the whole number by a hyphen, and the number sign is not repeated", with a space in
    /// print too, but it is between two numbers (Rule VII.28.c and d). liblouis wrote "½" in Nemeth code, ⠹⠂⠌⠆⠼, and knew no "⅓" (B219).
    func testAmericanFractions() throws {
        let samples = [
            // The documents' own.
            ("¼", "#A/D"), ("⅓-⅔", "#A/C-#B/C"), ("⅝—¾", "#E/H--#C/D"), ("½-1", "#A/B-#A"), ("2½", "#B-A/B"), ("2⅝-3⅜", "#B-E/H-#C-C/H"),
            ("4-4⅜", "#D-#D-C/H"), ("16 3/8", "#AF-C/H"), ("3½-4½", "#C-A/B-#D-A/B"),
            ("2 ½ cups", "#B-A/B CUPS"), ("(½)", "7#A/B7"), ("“½,”", "8#A/B10"), ("½.", "#A/B4"), ("£2½", "L#B-A/B"), ("⅒", "#A/AJ"),
            // No mixed numbers.
            ("3/4 cup", "#C/D CUP"), ("on 5 12/6/20", "ON #E #AB/F/BJ"), ("B2 ½", ";,B#B #A/B"),
        ]
        XCTAssertEqual(try written(samples.map(\.0), contracted), samples.map(\.1))
        XCTAssertEqual(try written(["2½ cups"], uncontracted), ["#B-A/B CUPS"])
        try assertWrites([("3 1/2 miles", "#C-A/B MILES")], contracted)
    }

    /// "The number sign must be repeated after the hyphen" beside a decimal, and where "minutes are followed by hours" (Rule
    /// VII.28.f(2) and i; the manual, 14.4a and 14.7b). liblouis repeated none.
    func testAmericanDecimalsAndTimesHaveANumberSignEach() throws {
        let samples = [
            // The documents' own.
            ("3-4.5", "#C-#D.E"), (".125-.625", "#.ABE-#.FBE"), ("6:15-7:45", "#F3AE-#G3DE"),
            ("7.25-8", "#G.BE-#H"), ("4:15-5:00", "#D3AE-#E3JJ"), ("6-7 a.m.", "#F-G A4M4"), ("6-7:12", "#F-G3AB"),
            // The verses of a chapter are no times.
            ("John 3:16-17", ",JOHN #C3AF-AG"), ("1960-62", "#AIFJ-FB"),
        ]
        try assertWrites(samples, contracted)
        try assertWrites([("3-4.5", "#C-#D.E")], uncontracted)
    }

    /// "The diphthongs "æ" and "œ" should be written as separate letters", with no contraction of a part of them (Rule V.25, whose own
    /// examples the first two are); British braille has contractions there (8.9.7, whose own is "phoenix"). liblouis wrote an accented
    /// a, "Càsar", and an escape, "Ph'\\x0153'nix".
    func testLigaturesAreTwoLetters() throws {
        let samples = [
            ("Ph\u{153}nix", ",PHOENIX"), ("m\u{E6}nad", "MAENAD"), ("C\u{E6}sar’s", ",CAES>'S"), ("\u{152}dipus", ",OEDIPUS"),
            ("MAN\u{152}UVRE", ",,MANOEUVRE"), ("\u{C6}NEAS", ",,AEN1S"),
        ]
        XCTAssertEqual(try written(samples.map(\.0), contracted), samples.map(\.1))
        try skipWithoutBritishTables()
        XCTAssertEqual(try written(["Ph\u{153}nix", "C\u{E6}sar"], british), [",PHO5IX", ",CAES>"])
    }

    /// "When the decimal point precedes the digits, the numeral sign is placed before ... the decimal point" (British
    /// 6.3.1, whose own example is the first). liblouis wrote ⠲⠼⠛, which reads "$7".
    func testABritishDecimalMayBeginWithItsPoint() throws {
        try skipWithoutBritishTables()
        try assertWrites([(".7", "#1G"), ("0.7", "#J1G"), ("a .22 rifle", "A #1BB RIFLE"), (".75-1.5", "#1GE-#A1E"), ("he.", "HE4"), ("+.5", ";6#1E"), ("$.50", "@4#1EJ")], british)
        XCTAssertEqual(try written(["a .22 rifle"], "en-gb-g1.utb"), ["A #1BB RIFLE"])
    }

    /// The numerator and the denominator "as upper and lower signs" (British 6.4.1), with ⠠ before a mark, and in a whole number whose
    /// mark "could reasonably be misread as the denominator", "1." (6.5.6). liblouis knew ½ and ¼ alone, and no such sign (B219).
    func testBritishFractionsAndTheSeparationSign() throws {
        try skipWithoutBritishTables()
        let samples = [
            // The rule book's own.
            ("¼", "#A4"), ("⅜", "#C8"), ("7½p", "#G#A2;P"), ("½p", "#A2;P"), ("1.", "#A,4"), ("2½", "#B#A2"), ("2½.", "#B#A2,4"), ("3¾", "#C#C4"),
            ("3½-5", "#C#A2-#E"), ("1066.", "#AJFF4"),
            ("2 ½ cups", "#B#A2 CUPS"), ("(½)", "7#A2,7"), ("“½”", "8#A2,0"), ("⅒", "#A10"), ("only 3?", "ONLY #C,8"), ("5.", "#E4"), ("1.5", "#A1E"),
            ("BBC2.", ",,BBC#B4"), ("(1)", "7#A7"),
        ]
        XCTAssertEqual(try written(samples.map(\.0), british), samples.map(\.1))
    }

    // MARK: - Stammers

    /// "Stammered words should not be preceded by the letter sign ... Whole-word signs should not be used, and the letter(s) or
    /// contraction preceding and following the hyphen in stammered words should be identical" (Rule II.13.a; the manual, 12.5a;
    /// British 8.13). liblouis wrote "w-will" ⠰⠺⠤⠺, "w-w" (B219). The first samples are the documents' own.
    func testStammeredAndSpelledWordsAreWrittenInLetters() throws {
        let samples = [
            ("w-will", "W-WILL"), ("g-go", "G-GO"), ("s-s-s-super", "S-S-S-SUP]"), ("th-these", "?-?ESE"), ("g-ghost", "G-GHO/"), ("th-this", "?-?IS"),
            ("wh-where", ":-:]E"), ("wh-which", ":-:I*"), ("m-m-m-mine", "M-M-M-M9E"), ("f-f-father", "F-F-FA!R"), ("st-st-stop", "/-/-/OP"),
            ("th-the way", "?-?E WAY"), ("c-c-can", "C-C-CAN"), ("d-d-do", "D-D-DO"), ("c-can't", "C-CAN'T"), ("w-was", "W-WAS"), ("g-good", "G-GD"),
            ("“W-what is it?”", "8,W-WHAT IS X80"), ("N-not I-I", ",N-NOT ,I-,I"), ("i-it's", "I-IT'S"), ("t-to work", "T-TO \"W"), ("i-into it", "I-INTO X"),
            ("‘Y-you?’", ",8,Y-Y\\80'"), ("c-come", "C-COME"), ("C-c-company", ",C-C-COMPANY"),
            // Speech hesitation and spelling (Rule II.13.b; British 5.6.11).
            ("we-e-ek", "WE-E-EK"), ("br-r-r", "BR-R-R"), ("c-h-e-e-s-e", "C-H-E-E-S-E"), ("S-T-O-P", ",S-,T-,O-,P"), ("w-i-n-d-o-w", "W-I-N-D-O-W"),
            // Compounds.
            ("D-day", ";,D-\"D"), ("so-so", "S-S"), ("co-conspirator", "CO-3SPIRATOR"), ("Command-Shift-T", ",-M&-,%IFT-;,T"), ("s-s-s", ";S-;S-;S"),
        ]
        try assertWrites(samples + [("W-WHY", ",,W-WHY"), ("V-VI", ";,V-,,VI")], contracted)
        XCTAssertEqual(try written(["so--w-will"], contracted), ["S--W-WILL"])
        try assertWrites([("w-will", "W-WILL"), ("th-these", "TH-THESE"), ("W-what", ",W-WHAT"), ("s-t-o-p", "S-T-O-P")], uncontracted)
        try skipWithoutBritishTables()
        try assertWrites(samples, british)
        // The British tables begin "sheart" with an f, a typing error, so that this read "d-difheartened" (B324).
        try assertWrites([("d-disheartened", "D-DISHE>T5$"), ("D-Disheartening", ",D-,DISHE>T5+"), ("disheartened", "4HE>T5$")], british)
    }

    /// In "Sh-sh!", no stammer before a word, the sign for "sh" "must not be used alone", since it is "shall" (Rule XII.38.d; British
    /// 8.3.3). Letters that could be a short form keep their letter sign after a stammer, "f-fr" (Rule II.12.a(3); British 8.7.5), but the
    /// stammered word has none, only its capital sign, "Bl-blood". "Hm" keeps its apostrophe (Rule XVI.47.h). These came back as
    /// "Shall-sh!", "f-friend", and "H-him"; "Bl-blood" had lost its capital sign, and the British "I-IN-INSIDE" a hyphen (B324).
    /// "Bl-blood" and "fr-from" then came back as "Blind-blood" and "friend-from" (B338).
    func testHushesAndUnfinishedStammersKeepTheirLetters() throws {
        let samples = [
            ("Sh-sh!", ",SH-SH6"), ("“Sh-sh-sh,” he said", "8,SH-SH-SH10 HE SD"), ("Sh-shh!", ",SH-%H6"), ("th-th", "TH-TH"),
            ("sh-sh-she", "%-%-%E"), ("Wh-why", ",:-:Y"), ("f-fr", "F-;FR"), ("a-ab", "A-;AB"), ("H-hm", ",H-H'M"),
            ("Bl-blood", ",BL-BLOOD"), ("bl-bl-blue", "BL-BL-BLUE"), ("“Fr-from”", "8,FR-FROM0"),
        ]
        try assertWrites(samples + [("SH-SH!", ",,SH-SH6"), ("I-IN-INSIDE", ",,I-IN-9SIDE")], contracted)
        try skipWithoutBritishTables()
        try assertWrites(samples + [("SH-SH!", ",,SH-,,SH6"), ("I-IN-INSIDE", ",I-,,IN-,,9SIDE")], british)
    }

    /// A word drawn out at its end, "so-o-o", has no whole-word sign, as a stammered one has none (Rule II.13.a; British 8.13.3): its
    /// single letters have no letter sign (Rule II.13.b), and with them the sign for "so" came back as "s-o-o" (B324). After a
    /// contraction they were read as words, "you-us-us" and "most-that-that" (B338).
    func testAWordDrawnOutHasNoWordSign() throws {
        let samples = [
            ("so-o-o", "SO-O-O"), ("“Let me go-o-o-o!”", "8,LET ME GO-O-O-O60"), ("that-t-t", "?AT-T-T"), ("s-so-o-o", "S-SO-O-O"), ("So-o-o big", ",SO-O-O BIG"),
            ("no-o-o", "NO-O-O"), ("you-u-u", "Y\\-U-U"), ("most-t-t", "MO/-T-T"), ("the-e-e", "!-E-E"), ("seen-n-n", "SE5-N-N"), ("now-w-w", "N[-W-W"),
        ]
        // One letter alone may mean a letter.
        try assertWrites(samples + [("SO-O-O", ",,SO-O-O"), ("so-o", "S-;O")], contracted)
        try skipWithoutBritishTables()
        try assertWrites(samples + [("SO-O-O", ",,SO-,O-,O")], british)
    }

    /// "Com" after a hyphen in a word in capitals, in one with "'s", and in a stammer. Since no capital sign is repeated after the
    /// hyphen (`testAnAmericanWordInCapitalsHasOneSign`), "THE HOME-COMING" had the hyphen and the sign for "com" side by side, the
    /// cells of a dash, and came back as "THE HOME -- ing"; the others had the letters twice, "new-comcomer's" and "c-comcome" (B324).
    func testComAfterAHyphenHasItsLettersOnce() throws {
        let samples = [
            ("the new-comer\u{2019}s horse", "! NEW-COM]'S HORSE"), ("a late-comer's seat", "A LATE-COM]'S S1T"), ("an all-comer's race", "AN ALL-COM]'S RACE"),
            ("The Home-Coming", ",! ,HOME-,COM+"), ("C-c-come here", ",C-C-COME \"H"), ("C-company", ",C-COMPANY"), ("O'COMB", ",,O'COMB"),
        ]
        try assertWrites(samples + [
            ("THE HOME-COMING", ",,! ,,HOME-COM+"), ("THE VICE-COMMODORE", ",,! ,,VICE-COMMODORE"), ("ANTI-COMMUNIST", ",,ANTI-COMMUNI/"),
            ("NON-COMMISSIONED OFFICERS", ",,NON-COMMIS.N$ ,,(FIC]S"), ("THE HOME-COMING'S END", ",,! ,,HOME-COM+'S ,,5D"),
        ], contracted)
        try skipWithoutBritishTables()
        try assertWrites(samples + [
            ("THE HOME-COMING", ",,! ,,HOME-,,COM+"), ("THE VICE-COMMODORE", ",,! ,,VICE-,,COMMODORE"), ("ANTI-COMMUNIST", ",,ANTI-,,COMMUNI/"),
            ("NON-COMMISSIONED OFFICERS", ",,NON-,,COMMIS.N$ ,,(FIC]S"), ("THE HOME-COMING'S END", ",,! ,,HOME-,,COM+'S ,,5D"),
        ], british)
    }

    /// UEB's word in letters needs its grade 1 indicator, "w-will" ⠰⠺⠤⠺, since a letter beside a hyphen stands alone (2.6 and 5.2).
    func testUEBStammersStay() throws {
        XCTAssertEqual(try written(["w-will", "s-s-super"], "en-ueb-g2.ctb"), [";W-W", ";S-;S-SUP]"])
    }

    // MARK: - Capitals

    /// One double capital sign stands for a whole word in capitals, and "should not be repeated after the hyphen or
    /// apostrophe" (Rule II.9.b); "do not repeat a capital indicator following an apostrophe in a fully capitalized word" (the
    /// manual, 3.2a). liblouis repeated it (B219).
    func testAnAmericanWordInCapitalsHasOneSign() throws {
        try assertWrites([
            // Rule II.9.b, and the manual, 3.2a and 13.2a.
            ("O'CONNOR", ",,O'3NOR"), ("A SELF-MADE MAN", ",A ,,SELF-MADE ,,MAN"), ("AAIB-AAWB", ",,AAIB-AAWB"),
            ("McGRAW-HILL", ",MC,,GRAW-HILL"), ("O'NEIL'S PUB", ",,O'NEIL'S ,,PUB"), ("AFL-CIO", ",,AFL-CIO"),
            // "The appropriate capital" comes back where a part has only one capital letter, and after a full stop.
            ("NYU-Albany", ",,NYU-,ALBANY"), ("R.A.F.", ",R4,A4,F4"),
            ("KING'S CROSS", ",,K+'S ,,CROSS"), ("I DON'T KNOW", ",I ,,DON'T ,,\"K"), ("I'LL GO", ",,I'LL ,,G"),
            // Numerals have a sign each, "V-VI" (Rule VII.30.a), and so has what a dash or a slash parts (the manual, 15.9).
            ("V-VI", ";,V-,,VI"), ("ATC/CN", ",,ATC_/,,CN"), ("Smith-JONES", ",SMI?-,,J\"OS"),
            // The ⠰ of "tion" and the ⠠ of "ation" are no signs: "O'PORTION" was "O'PORN", and "INFORMATION" after a stammer "INFORMN" (B324).
            ("O'PORTION", ",,O'POR;N"), ("I-I-INFORMATION", ",,I-I-IN=M,N"), ("THE DENATIONALIZATION", ",,! ,,DEN,NALIZ,N"),
        ], contracted)
        try assertWrites([
            ("O'CONNOR", ",,O'CONNOR"), ("SELF-MADE MEN", ",,SELF-MADE ,,MEN"), ("O'NEIL'S PUB", ",,O'NEIL'S ,,PUB"),
            ("NYU-Albany", ",,NYU-,ALBANY"), ("McGRAW-HILL", ",MC,,GRAW-HILL"),
        ], uncontracted)
    }

    /// "When in print a hyphen follows [a] capitalized portion of a word, the termination sign must be inserted before the
    /// hyphen" (Rule II.11, whose own example is "DO-ing"): the capitals would go on after it. The manual writes none in
    /// "OK'd" and "GI's" standing alone (15.8a–b).
    func testAmericanCapitalsThatEndAtAHyphenHaveTheTerminationSign() throws {
        try assertWrites([
            ("DO-ing", ",,DO,'-ING"), ("BBC-funded", ",,BBC,'-FUNDED"), ("US-led", ",,US,'-LED"), ("CD-ROM-based", ",,CD-ROM,'-BASED"),
            ("He OK'd the GI's hat", ",HE ,,OK'D THE ,,GI'S HAT"),
        ], uncontracted)
        try assertWrites([
            ("BBC-funded", ",,BBC,'-FUND$"), ("US-led", ",,U,'-L$"), ("Self-made", ",SELF-MADE"),
            ("He OK'd the GI's hat", ",HE ,,OK'D ! ,,GI'S HAT"),
        ], contracted)
    }

    /// The manual allows a terminator before a suffix where it helps
    /// the reader (15.8a). Without it "friend" came back as "FR".
    func testAmericanAbbreviationEndingsBeforeAWordAfterADash() throws {
        try assertWrites([
            ("CD's-friend", ";,,CD,''S-FR"), ("CD'd-children", ";,,CD,''D-*N"),
            ("GI's-shirt", ",,GI,''S-%IRT"), ("OK'd-it", ",,OK,''D-X"),
            ("CD's-X.", ";,,CD'S-,X4"), ("CD'S-it", ";,,CD'S,'-X"),
        ], contracted)
        try assertWrites([("BBC's—still", ",,BBC,''S--/")], contracted, readsAs: ["BBC's -- still"])
        // A chapter abbreviation still needs its own reading (13.2c).
        XCTAssertEqual(try written(["GI's—ch."], contracted), [",,GI'S--*4"])
        try assertWrites([("CD's-friend", ",,CD,''S-FRIEND"), ("OK'd-it", ",,OK,''D-IT")], uncontracted)
    }

    /// In British braille the sign holds over an apostrophe, and not over a hyphen: the rule's own examples (5.2.3).
    func testABritishWordInCapitalsHasOneSignForEachPart() throws {
        try skipWithoutBritishTables()
        try assertWrites([
            ("HENRY'S", ",,H5RY'S"), ("LEFT-HAND", ",,LEFT-,,H&"), ("LEFT-hand", ",,LEFT-H&"), ("I'M HERE", ",,I'M ,,\"H"),
            ("BBC-funded", ",,BBC-FUND$"), ("KING'S CROSS", ",,K+'S ,,CROSS"),
            ("D'REVERENCE", ",,D'R\"E;E"), ("I-I-INFORMATION", ",I-,I-,,IN=M,N"),
        ], british)
    }

    /// British initials have one ⠠⠠, "B.B.C." ⠠⠠⠃⠲⠃⠲⠉⠲ (5.2.3, 7.1.6), and a letter with "an abbreviation point" no letter sign (5.6.2);
    /// liblouis wrote ⠰⠠⠃⠲⠰⠠⠃⠲⠰⠠⠉⠲, and "p.m." with ⠰ (B219). The first samples are the rule book's own.
    func testBritishInitialsAndAbbreviations() throws {
        try skipWithoutBritishTables()
        try assertWrites([
            ("B.B.C.", ",,B4B4C4"), ("C.P.E. Bach", ",,C4P4E4 ,BA*"), ("G.B.S.", ",,G4B4S4"), ("S.W.1", ",,S4W4#A"), ("B.Sc.", ",B4,SC4"),
            ("at 9 a.m. or p.m.", "AT #I A4M4 OR P4M4"), ("e.g. this", "E4G4 ?"), ("(U.K.)", "7,,U4K47"), ("the U.S.A.'s", "! ,,U4S4A4'S"),
            ("THE B.B.C. NEWS", ",,! ,,B4B4C4 ,,NEWS"), ("Ph.D.", ",PH4,D4"), ("M.P.s", ",M4,P4S"), ("B.B.C.-funded", ",,B4B4C4-FUND$"),
            // It "could be read as" a word, "ODDS" (7.1.5).
            ("O.S. maps", ",O4,S4 MAPS"),
            // The end of a sentence (5.6.3).
            ("to see J.", "6SEE ;,J4"),
        ], british)
        // American braille has a sign before each letter (the manual, 13.2).
        try assertWrites([("B.B.C.", ",B4,B4,C4"), ("9 a.m.", "#I A4M4")], contracted)
    }

    // MARK: - Emphasis

    /// Each sample's three parts as one paragraph with the middle one underlined.
    private func underlined(_ samples: [(before: String, inside: String, after: String)]) throws -> [EmphasizedText] {
        try samples.map { before, inside, after in
            try XCTUnwrap(EmphasizedText(
                before + inside + after,
                emphasis: Array(repeating: [], count: before.unicodeScalars.count)
                    + Array(repeating: .underline, count: inside.unicodeScalars.count)
                    + Array(repeating: [], count: after.unicodeScalars.count)
            ))
        }
    }

    /// Underlining, the one emphasis these tables carry, keeps its signs beside what is mended, and every letter.
    func testUnderliningBesideWhatIsMended() throws {
        let whole = [
            ("", "5a", " and b"), ("the ", "22B", " and"), ("", "£25", " a.m."), ("at ", "a.m.", " too"),
            ("a ", "SELF-MADE", " man"), ("a SELF-", "MADE", " man"), ("a ", "BBC", "-funded man"), ("", "O'NEIL'S PUB", " too"),
        ]
        // The signs stand between blanks, so a part of a word is a word of its own there, and contracted "m" is "more".
        let parts = [("5", "abc", ""), ("22", "B", " and"), ("£", "25", " a.m."), ("a.", "m", ".")]
        for (table, samples) in [(contracted, whole), (uncontracted, whole + parts)] {
            let underlined = try underlined(samples)
            let braille = try BrailleTranslator.translate(underlined, table: table, direction: .printToBraille, workingIn: work)
            let read = try BrailleTranslator.translate(braille, table: table, direction: .brailleToPrint, workingIn: work)
            XCTAssertEqual(read.map { $0.text.filter { !$0.isWhitespace } }, underlined.map { $0.text.filter { !$0.isWhitespace } }, table)
            XCTAssertTrue(read.allSatisfy { $0.emphasis.contains(.underline) }, table)
        }
    }

    // MARK: - UEB

    /// "Ing" has its sign ⠬ "except at the beginning of a word", which opening brackets, quotation marks, and apostrophes may
    /// come before (10.4.3 and 2.6.2). The first samples are the rule's own. liblouis wrote the sign after a mark (B219).
    func testIngAtTheBeginningOfAUEBWordHasNoSign() throws {
        try assertWrites([
            ("finger", "F+]"), ("brown(ing)", "BR[N\"<+\">"), ("SmithInge", ",SMI?,+E"), ("Ch'ing Dynasty", ",*'+ ,DYNA/Y"),
            ("ingot", "9GOT"), ("Ingoldsby", ",9GOLDSBY"), ("to-ing and fro-ing", "TO-9G & FRO-9G"),
            ("\"Ingrid\"", "8,9GRID0"), ("(ingot)", "\"<9GOT\">"), ("[ingot]", ".<9GOT.>"), ("'Inge'", "',9GE'"), ("(\"INGOT\")", "\"<8,,9GOT0\">"),
            ("\"inging\"", "89G+0"), ("re/ingest", "RE_/+E/"),
        ], "en-ueb-g2.ctb")
        XCTAssertEqual(try written(["\u{201C}Ingrid\u{201D}", "\"Ingrid\""], "en-ueb-g1.ctb"), ["8,INGRID0", "8,INGRID0"])
    }

    /// A typed quotation mark right after an ellipsis opens a quotation before a word, and after a mark one closes it, also where a
    /// note's number follows (FU146). liblouis's British tables closed a quotation in "..."Well"", and all four opened one in
    /// "the end."[9]".
    func testTypedQuotationMarksAfterAnEllipsisAndBeforeANote() throws {
        let noted = [
            ("the end.\"[9] Then", "! 5D40,7#I7' ,!N"), ("the end,\"9 and", "! 5D10#I &"), ("\"It is so!\"(5)", "8,X IS S607#E7"),
        ]
        try assertWrites(noted, contracted)
        try assertWrites(noted, british)
        try assertWrites([
            ("...\"Well,\" he said.", "'''8,WELL10 HE SD4"), ("He said...\"Well\"", ",HE SD'''8,WELL0"), ("(...\"Well\")", "7'''8,WELL07"),
            ("\"So...\" and", "8,S'''0 &"), ("\"So...\"and then", "8,S'''0& !N"),
        ], british, readsAs: [
            ". . .\"Well,\" he said.", "He said. . .\"Well\"", "(. . .\"Well\")", "\"So. . .\" and", "\"So. . .\"and then",
        ])
        try assertWrites([
            ("...\"Well,\" he said.", "''' 8,WELL10 HE SD4"), ("\"So...\" and", "8,S '''0 &"),
        ], contracted, readsAs: [". . . \"Well,\" he said.", "\"So . . .\" and"])
    }

    /// UEB writes a typed double quotation mark as a typeset one, ⠦ or ⠴, wherever its place shows which (7.6.1, 7.6.5). liblouis
    /// closed "But I--" with ⠦, a question mark after the dash (7.6.7), and wrote the two cells ⠠⠶ before a comma in uncontracted
    /// braille. They stay for inches (3.15) and code.
    func testTypedQuotationMarksOpenAndCloseInUEB() throws {
        try assertWrites([
            ("\"But I--\" she said.", "8,B ,I--0 %E SD4"), ("He said \"if-\" and left.", ",HE SD 8IF-0 & LEFT4"),
            ("\"No!--\"--she left.", "8,NO6--0--%E LEFT4"), ("\"He left.\"[2]", "8,HE LEFT40.<#B.>"),
            ("\"Yes,\" he said--\"yes!\"", "8,YES10 HE SD--8YES60"), ("<input type=\"text\">", "@<9PUT TYPE\"7,7TEXT,7@>"),
        ], "en-ueb-g2.ctb")
        try assertWrites([
            ("\"Yes\", he said.", "8,YES01 HE SAID4"), ("He (\"Tom\") left--\"so.\"", ",HE \"<8,TOM0\"> LEFT--8SO40"),
            ("\"Oh\"--\"no\"; \"well\".", "8,OH0--8NO02 8WELL04"), ("He is 6'2\", a giant.", ",HE IS #F'#B,71 A GIANT4"),
        ], "en-ueb-g1.ctb")
    }

    /// "Use ⠄ for the apostrophe", and not the closing single quotation mark ⠠⠴ of the same print character: 7.6.6, whose own
    /// examples the first six are. liblouis wrote ⠠⠴ but between letters, and ⠄ for any mark after an s (B219).
    func testUEBApostrophesAndQuotationMarksAreToldApart() throws {
        try assertWrites([
            ("don’t", "DON'T"), ("Jones’", ",J\"OS'"), ("the ’90s", "! '#IJS"), ("rock ’n’ roll", "ROCK ';N' ROLL"), ("“’Tis late.”", "8',TIS LATE40"),
            ("It's done.", ",X'S D\"O4"),
            ("goin’ home", "GO9' HOME"), ("1890’s", "#AHIJ'S"), ("will-o’-the-wisp", "W-O'-!-WISP"),
            ("‘Hello,’ he said.", ",8,HELLO1,0 HE SD4"), ("(‘yes’)", "\"<,8YES,0\">"), ("‘the dogs’ tails,’ he said", ",8! DOGS' TAILS1,0 HE SD"),
            ("‘the dogs’ ran", ",8! DOGS,0 RAN"), ("‘he let all the dogs’ tails go", ",8HE LET ALL ! DOGS' TAILS G"),
        ], "en-ueb-g2.ctb")
        // The end of underlining, ⠸⠄, is no apostrophe.
        let braille = try BrailleTranslator.translate(
            underlined([("a ‘", "yes", "’ he"), ("a ", "red yes", " he")]), table: "en-ueb-g2.ctb", direction: .printToBraille, workingIn: work
        )
        XCTAssertEqual(braille.map(\.text), [brailleCells("A ,8_1YES,0_' HE"), brailleCells("A _1R$ _1YES HE")])
        try assertWrites([("the ’90s", "THE '#IJS"), ("rock ’n’ roll", "ROCK 'N' ROLL"), ("he said ‘yes’.", "HE SAID ,8YES,04")], "en-ueb-g1.ctb")
    }

    /// The rest of UEB stays as liblouis writes it, which is right: each sample's braille from before B169.
    func testTheRestOfUEBIsAsLiblouisWritesIt() throws {
        let samples = [
            ("5a", "#E;A"), ("22B", "#BB,B"), ("300-cab", "#CJJ-CAB"), ("24/DPS", "#BD_/,,DPS"), ("5TH", "#E,,TH"), ("5,he", "#E1;HE"),
            ("£25", "@L#BE"), ("US£5", ",,US@L#E"), ("a.m.", "A4M4"), ("Ph.D.", ",PH4,D4"), ("x,y", "X;1Y"), ("p.12", "P4#AB"),
        ]
        for table in ["en-ueb-g2.ctb", "en-ueb-g1.ctb"] {
            XCTAssertEqual(try written(samples.map(\.0), table), samples.map(\.1), table)
        }
        XCTAssertEqual(try written(["12-can", "said,then"], "en-ueb-g2.ctb"), ["#AB-C", "SAID;1!N"])
    }
}
