import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Contracted British braille read back to print (B155): the British table
/// writes it, and EBAE's table reads it once its own signs are rewritten
/// (`BritishBraille`).
///
/// Samples are written by liblouis with the British table where it writes the
/// form at all. The rest are the examples that *British Braille* (Braille
/// Authority of the United Kingdom, 2004) prints, in braille ASCII, cited by
/// number: liblouis writes no passages, no number of two print groups, and no
/// part of a word in italics.
final class BritishBrailleTests: XCTestCase {
    /// The folder the helper's hidden files are made in.
    private var work = URL(fileURLWithPath: "/var/empty", isDirectory: true)  // replaced in setUp

    /// The table of contracted British braille: the iPhone's own, and on the
    /// Mac VoiceOver's file of that name.
    private let british = "en_GB.tbl"

    override func setUpWithError() throws {
        #if os(macOS)
        try XCTSkipIf(BrailleTableCatalog.table(withID: british) == nil, "This Mac has no VoiceOver braille tables")
        #endif
        work = try makeSandboxDirectory("BritishBraille")
    }

    // MARK: - Helpers

    /// The braille `paragraphs`, in Unicode cells, read back to print.
    private func readings(_ paragraphs: [String]) throws -> [EmphasizedText] {
        try BrailleTranslator.translate(
            paragraphs.map { EmphasizedText($0) }, table: british, direction: .brailleToPrint, workingIn: work
        )
    }

    /// Asserts that each sample of braille ASCII reads as its print.
    private func assertReads(
        _ samples: [(braille: String, print: String)], file: StaticString = #filePath, line: UInt = #line
    ) throws {
        for (sample, reading) in zip(samples, try readings(samples.map { brailleCells($0.braille) })) {
            XCTAssertEqual(reading.text, sample.print, sample.braille, file: file, line: line)
        }
    }

    /// Asserts that each of `prints`, written by liblouis in British braille,
    /// comes back as itself.
    private func assertComeBack(_ prints: [String], file: StaticString = #filePath, line: UInt = #line) throws {
        let braille = try BrailleTranslator.translate(prints, table: british, direction: .printToBraille, workingIn: work)
        XCTAssertEqual(try readings(braille).map(\.text), prints, file: file, line: line)
    }

    // MARK: - Words

    /// Suppressed letters take an unspaced dash (British 4.3.6).
    /// A shortened double dash before a letter is no "com" (8.4.20).
    func testALetterAfterALongDash() throws {
        try assertReads([(";D----;D", "d --  -- d"), (";D---;D", "d --  -- d"), (";D--;D", "d -- d")])
    }

    /// A dash parts the joined words from their neighbours (British 8.2.7).
    func testJoinedWordsBesideADash() throws {
        try assertReads([("U--)A FR", "us -- with a friend"), ("U--&! DOOR", "us -- and the door"), ("U--,!A", "us -- Thea")])
    }

    /// "His" cannot touch the dash (British 8.4.14).
    func testASingleQuotationMarkCanOpenBeforeADash() throws {
        try assertReads([(",8--,I", "' -- I"), (",HIS--,I", "His -- I")])
    }

    /// A letter sign tells "m's" from "more's" before 's (British 4.1.2,
    /// 5.6.1 and 8.2.3). Older exports gave "as'll" and "z'll" the same
    /// cells. Keep that reading and distinguish them in new exports.
    func testWordsAndLettersBeforeAnApostrophe() throws {
        try assertReads([
            ("M'S", "more's"), (";M'S", "m's"), (",M'S", "More's"), (";,M'S", "M's"),
            ("L'S", "like's"), (";L'S", "l's"), ("@L'S", "£'s"), ("Z'LL", "z'll"),
            (",MR_/M'S", "Mr/m's"), (",,X'S--B", "IT'S -- but"),
            ("'E'S", "'e's"), (":AT'S-X'S-\"N'S", "what's-it's-name's"),
        ])
        try assertComeBack(["as'll", "z'll", "more's", "m's", "More's the pity.", "as'd", "us'll", "but'll", "you's", "it's"])
        // The gap before the ending must not turn "IT'S" into "IT's".
        try assertComeBack(["AS'LL", "MORE'S", "M'S", "IT'S", "THAT'S", "PEOPLE'S", "YOU'S", "YOU's"])
    }

    /// A letter sign for X before a hyphen leaves "but" a word after
    /// the dash (British 5.6.7).
    func testALetterSignDoesNotReachPastACompoundAndADash() throws {
        try assertReads([
            (";,X-,RAY--B", "X-Ray -- but"), (",BA';AL-,ZEBUB--T", "Ba'al-Zebub -- that"),
            (";,X-,RAY--;B", "X-Ray -- b"), (";,X-,RAY--I", "X-Ray -- i"),
        ])
    }

    /// At a final stop a letter needs a sign (5.6.3). Before a name
    /// the same unsigned cell can still be an initial (5.6.2).
    func testAWordSignAfterADashAtTheEndOfASentence() throws {
        try assertReads([
            (";I--,Z4", "i -- As."), (";I--;,Z4", "i -- Z."),
            (";O--,J4", "o -- Just."), (";I--,J4 ,SMI?", "i -- J. Smith"),
            ("M'S--B4", "more's -- but."), ("M'S--;B4", "more's -- b."),
            ("M'S--*4", "more's -- child."), (";I--,,/4", "i -- STILL."),
            (";I--,ST4", "i -- St."), ("--,/4", " -- Still."),
        ])
    }

    /// The dash before "his" and "was" has two cells even when the word
    /// is spelled out (British 8.4.14).
    func testADashBeforeSpelledOutHisAndWasKeepsBothCells() throws {
        try assertReads([("HE--HIS", "he -- his"), ("X--WAS S", "it -- was so"), ("HE--.HIS", "he -- his")])
    }

    /// A letter sign may follow an ampersand (British 7.2.1).
    /// It left "it" as "x" after a dash.
    func testALetterSignAfterAnAmpersandEndsAtADash() throws {
        try assertReads([("@&;C4--X", "&c. -- it"), ("@&;C4--;X", "&c. -- x"), (",A@&;,B--T", "A&B -- that")])
    }

    /// Plain sentences, which liblouis's own British table read as "it1",
    /// "//every", "Miß", and "£14y". TextMouth's own exports are such braille.
    func testWordsAndMarksComeBack() throws {
        try assertComeBack([
            "It is late, and the shops are shut; go by the bridge.",
            "\"Are you the lady of the house?\" said Miss Pettibone.",
            "Looked at from afar, towards the end of a hard year, it was his before.",
            "He went into the garden (with a book) to be alone!",
            "a table, tabled: troubled children enabled the bubble",
        ])
    }

    /// ⠬ and ⠡ raise and lower a number after a number, a unit, a formula, or a letter with its sign alone. The same cells are "ing" and
    /// "ch" with marks after them (B276).
    func testIngAndChBeforeMarksAreNoIndexes() throws {
        try assertReads([
            (",GO+47", "Going.)"), ("L;G+3", "longing:"), (",M*1", "Much,"), (",S*2", "Such;"), (",BA*1", "Bach,"), (",,*UR*1", "CHURCH,"),
            ("M5;N+4", "mentioning."), ("-;T+1", "commenting,"), ("WILL+;S1", "willingness,"), ("ATTA*;T4", "attachment."), (",R+2", "Ring;"),
            ("CM+2", "cm²"), (",B*12", "B₁₂"), (",,CO*2", "CO₂"), (",H*2,O", "H₂O"), ("+14,C", "¹⁴C"), (",FE+3;6", "Fe³⁺"), (";,Y'S", "Y's"),
            (",,ASD#EBG_/#H", "ASD527/8"), (";-#E", "−5"),
        ])
    }

    /// The marks of numbers, as liblouis writes them with the British table.
    func testNumbersComeBack() throws {
        try assertComeBack([
            "4,500", "1,234,567", "3.14", "50%", "60°", "£8.75", "1930s", "In 1936.", "(1)", "1914-18", "A4", "BBC2", "5th", "\"It was 60\", he said.",
        ])
        // An export still writes the British comma, ⠄.
        let comma = try BrailleTranslator.translate(["4,500"], table: british, direction: .printToBraille, workingIn: work)
        XCTAssertEqual(comma, [brailleCells("#D'EJJ")])
        try assertComeBack(["10:30", "At 8:05, or 23:59.", "3:32.68", "John 3:16", "(10:30-11:00)"])
    }

    /// "Where a colon is used as a separator, it is generally best to use a repeated numeral sign only" (7.5.6). A time was read
    /// "10 30" (FU85). What can't be one keeps its space, for the sign parts the groups of dates and telephone numbers too.
    func testATimeHasItsColon() throws {
        try assertReads([
            ("#C#CB1FH", "3:32.68"), ("AT #AJ#CJ ;PM4", "at 10:30 pm."), ("#AF#AE-#AG#CJ", "16:15-17:30"), ("#BD#JJ", "24:00"), ("#JH#CJ", "08:30"),
            ("#H#FE", "8 65"), ("#BE#CJ", "25 30"), ("#H#I", "8 9"), ("#H#AB#CF", "8 12 36"), ("#DEF#CD", "456 34"), ("#A#AE16", "1 15/16"), ("#B#A2", "2 1/2"),
        ])
    }

    // MARK: - Numbers

    /// Numbers as the rule book writes them.
    func testNumbersAsTheRuleBookWritesThem() throws {
        try assertReads([
            // The comma ⠄ (6.5.1), the decimal point and the dot ⠂ (6.3, 6.1.8), also before a unit.
            ("#D'EJJ'JJJ", "4,500,000"), ("#H1IC", "8.93"), ("#1G", ".7"), ("#C1F1A", "3.6.1"), ("L#H1GE", "£8.75"), ("#E1CJ ;PM", "5.30 pm"),
            // Digits left out (6.1.2).
            ("! #'DE", "the '45"), ("#'AD-#'AH", "'14-'18"),
            // The groups of a date (6.1.5) and of a telephone number (6.1.6).
            ("#H#I#CF", "8 9 36"), ("#JAGCC#CGJGGG", "01733 370777"), ("#BCC#AEIG7#H7", "233 1597(8)"),
            // A hyphen ends the number sign (6.1.3), as it did not before 2004.
            ("#AIAD-#AH", "1914-18"), ("#AIAD-AH", "1914-18"), ("#H-CAB TRA9", "8-cab train"), ("#EE-GAG BOOK", "55-gag book"),
            // The separation sign before a mark (6.5.6).
            ("#A,4", "1."), ("#AJFF4", "1066."),
            // Symbols (2.6, 7.5.5).
            ("#CD 3P", "34%"), ("#EJ 3P1", "50%,"), ("#E@9", "5'"), ("#AJ@99", "10\""), ("#HI;P", "89p"), (",A@4#FJ", "A$60"),
            // "ble" is ⠼ too, and ⠴ after it no degree sign, though the quotation it ends began in another paragraph.
            ("TA#D1 STA#1 _U#D4", "tabled, stable, _ubled."), ("TROU#D0 HE SD", "troubled\" he said"), ("TROU#'D0 HE SD", "trouble'd\" he said"),
        ])
    }

    /// ⠠ before a bracket that closes, "(½)." (6.5.6), where ⠠⠶ was read as one that opens (B219).
    func testTheSeparationSignBeforeABracket() throws {
        try assertReads([("7#A2,74", "(1/2)."), ("7#A2,7", "(1/2)"), ("#A2,4", "1/2."), (",7#A7'", "[1]")])
    }

    /// A fraction's denominator is its digits lowered (6.4.1), the cells of
    /// marks: "1." and "¼" are one word. It is a fraction only where a mark
    /// could hardly be.
    func testAFractionIsToldFromAMarkAfterANumber() throws {
        try assertReads([
            ("#A2;P", "1/2p"), ("#A#C16", "1 3/16"), ("#D#E16", "4 5/16"), ("#B#A2,4", "2 1/2."), ("#G#A2;P2", "7 1/2p;"), ("7#A77", "(1/7)"),
            // After a pound sign, and before the separation sign and a mark.
            ("L#B#A2", "£2 1/2"), (",HE SD #A4,4", "He said 1/4."),
            (",X TOOK #C4 ( AN H\\R4", "It took 3/4 of an hour."), (",TAKE #B3 ( X4", "Take 2/3 of it."), ("A #A4-9* GAP", "a 1/4-inch gap"),
        ])
        try assertReads([
            ("#A4 ,LRS & NUMB]S", "1. Letters and numbers"), (",*APT] #A4 ,X 0", "Chapter 1. It was"), (",GR\\P #A3", "Group 1:"),
            (",RULE #B3 G SL[LY", "Rule 2: go slowly"), ("7SEE #C74 ,HE", "(see 3). He"), ("8,X IS #A40", "\"It is 1.\""), (",M#A2 ,,BBC#B2", "M1; BBC2;"),
            // Braille without capitals (5.2.1) shows no sentence, though it has ⠠ in "nation" and before a mark.
            ("! N,N 9 GR\\P #A4 !N #B,4", "the nation in group 1. then 2."),
        ])
    }

    /// TextMouth 0.6.12 exported "$.50" with its point before the number sign, which read "$450", and "£.50" as "l.50". After a blank
    /// the same sign is the dollar's, as in the examples of a braille primer, "$2".
    func testAPointBeforeTheNumberSign() throws {
        try assertReads([("@44#EJ", "$.50"), (",X COST @L4#EJ1 &", "It cost £.50, and"), ("+4#E", "+.5"), ("4#B2 4#H1GE2", "$2; $8.75;"), (",NO4#E", "No.5")])
    }

    // MARK: - Capitals and Italics

    /// ⠠⠠ holds over an apostrophe, and not over a hyphen: the rule's own examples (5.2.3). In EBAE it holds over both.
    func testAWordInCapitals() throws {
        try assertReads([
            (",,H5RY'S ,,H\\SE", "HENRY'S HOUSE"), (",,LEFT-,,H&", "LEFT-HAND"), (",,LEFT-H&", "LEFT-hand"), ("A ,,BBC-FUND$ %[", "a BBC-funded show"),
            (",,SELF-;,B", "SELF-B"), (",,K+--S", "KING -- so"),
            // ⠤ that begins a word is "com", and no hyphen (8.4.19).
            (",,-POSI;N", "COMPOSITION"), (",,-MON ,,LAW", "COMMON LAW"),
        ])
    }

    /// Initials with full stops are one word of capitals (5.2.3, 7.1.6), which was read "B.b.c." (B219).
    func testInitialsInCapitals() throws {
        try assertReads([
            (",,B4B4C4 NEWS", "B.B.C. news"), (",,C4P4E4 ,BA*", "C.P.E. Bach"), (",,S4W4#A", "S.W.1"), ("7,,U4K47", "(U.K.)"), ("! ,,U4S4A4'S", "the U.S.A.'s"),
            (",,R4N4L4I41 HE", "R.N.L.I., he"), (",,B4B4C4-FUND$", "B.B.C.-funded"),
            // ⠲ is "dd" too.
            (",,O4S4", "ODDS."), (",,A4S UP", "ADDS up"), (",,LA4]", "LADDER"),
        ])
    }

    /// ⠠⠠⠠ begins a passage in capitals and ⠠⠄ ends it (5.2.4), where EBAE
    /// writes ⠠⠠ before each word. Its table read only the first word in
    /// capitals.
    func testAPassageInCapitals() throws {
        try assertReads([
            (",PL1SE ,,,KEEP (F ! GRASS,' 9 ? >EA4", "Please KEEP OFF THE GRASS in this area."),
            (",,,5TR.E #F 76! H\\SE7--? WAY4,'", "ENTRANCE 6 (TO THE HOUSE) -- THIS WAY."),
            (",,,WE/ON-SUP]-M>E,'", "WESTON-SUPER-MARE"),
            (",,,EA/ COA/ T[NS4,' ,GR\\P #A3", "EAST COAST TOWNS. Group 1:"),
            // Joined words are parted, and a paragraph may leave the passage open (5.2.5).
            (",,,! 5D (! L9E", "THE END OF THE LINE"),
        ])
    }

    /// Italics are a word's ⠨, a passage's ⠨⠨ up to ⠨⠄ (5.5.1), or before 2004
    /// up to the word after a second ⠨, and a part of a word's ⠨⠂ up to ⠨⠄
    /// (5.5.17). liblouis read the sign before a word of a to j as a full stop.
    func testItalics() throws {
        let samples = [
            (".A .PRIORI", "*a priori*"), (".CAT N[", "*cat* now"), (".HE_/.%E", "*he*\\/*she*"), (".L'.ORANGE", "*l\\'orange*"),
            ("..,! ,H\\SES ( ,P>LIA;T4.' ,HE", "*The Houses of Parliament*\\. He"),
            ("8..,I DON'T NE$ YR HELP01.' HE CRI$4", "\\\"*I don\\'t need your help*\\\"\\, he cried\\."),
            ("..,I AM FEEL+ ,,,ON TOP (! _W6,'.' ,S", "*I am feeling ON TOP OF THE WORLD*\\! So"),
            ("..,A ,TALE ( ,TWO .,CITIES ,HE", "*A Tale of Two Cities* He"),
            ("DOMI.1NE]+.'", "domi*neering*"), (".1GR[.'+", "*grow*ing"), ("!Y'.1RE.'", "they\\'*re*"),
        ]
        let markdown = try readings(samples.map { brailleCells($0.0) }).map { BrailleBookReader.markdownLine(of: $0) }
        for (sample, line) in zip(samples, markdown) {
            XCTAssertEqual(line, sample.1, sample.0)
        }
    }

    // MARK: - The Table

    /// Uncontracted British braille is read in the same way, with EBAE's uncontracted table: liblouis's own read "it1", "£92rary",
    /// "Miß", and "10:cj".
    func testUncontractedBritishBrailleComesBack() throws {
        let table = "en-gb-g1.utb"
        #if os(macOS)
        try XCTSkipIf(BrailleTableCatalog.table(withID: table) == nil, "This Mac has no VoiceOver braille tables")
        #endif
        let prints = [
            "It is late, and the library is shut; ask Miss Lee.", "'Go at 10:30,' she said. \"Why?\"", "It costs £2.50, or $.50 for 1,000 (or 3/4 of it).", "THE END",
            "the bridge at the table's end",
        ]
        let braille = try BrailleTranslator.translate(prints, table: table, direction: .printToBraille, workingIn: work)
        XCTAssertEqual(try BrailleTranslator.translate(braille, table: table, direction: .brailleToPrint, workingIn: work), prints)
        // As TextMouth 0.6.12 wrote it, with the point before the number sign: "+45" was read.
        let point = try BrailleTranslator.translate([brailleCells("+4#E")], table: table, direction: .brailleToPrint, workingIn: work)
        XCTAssertEqual(point, ["+.5"])
    }

    /// A British book is read with EBAE's table, which both apps carry, so it
    /// keeps no liblouis version, and one that kept VoiceOver's is read again
    /// after a macOS update, or on an iPhone.
    func testABritishBookIsReadWhateverLiblouisItsTableIsOf() throws {
        XCTAssertEqual(BrailleTableCatalog.table(withID: british)?.ebaeTableID, "en_US.tbl")
        XCTAssertEqual(BrailleTableCatalog.table(withID: "en-gb-g1.utb")?.ebaeTableID, "en-us-g1.ctb")
        XCTAssertNil(BrailleTableCatalog.table(withID: "en-ueb-g2.ctb")?.ebaeTableID)
        for table in [british, "mac:" + british, "en-gb-g1.utb"] {
            XCTAssertFalse(BrailleTableCatalog.liblouisVersionRead(forTable: table).guarded, table)
            XCTAssertNoThrow(try BrailleBookReader.requireUnchangedTable(table, recordedVersion: "3.1.0"), table)
        }
    }

    // MARK: - Computer Code

    /// Web addresses and file names stand in computer code between ⠠⠬ and ⠠⠬ (5.3), whose digits and marks are its own (2.7). They read
    /// "www.bbc.co.uk" as "+wwwddbbcddcodduk", and an export wrote the 1 of "trade123" as ⠂, a comma there. The braille is the rule
    /// book's own (5.3.2, 5.3.4, 5.3.5, and 5.3.7), but for the last ones.
    func testComputerCode() throws {
        try assertReads([
            (",+99*<%\"/\"/?:,+", "**123\\\\45"), (",+#+.%:,+", "!_%35"), (",+,C3\"/DOCS\"/TEST4TXT,+", "C:\\DOCS\\TEST.TXT"),
            (",+PATRICK!UUSAVE4ORG4UK,+", "patrick@uusave.org.uk"), (",+,ATLAS!;TRADE*<%4CO4UK,+", "ATLAS@trade123.co.uk"),
            (",REF] TO ,+BAUK4ORG4UK,+", "Refer to bauk.org.uk"),
            // A line ends with ⠐, and capitals end with it.
            (",+HTTP3//WWW4W%4ORG/PUB/,WWW/TR/WD-\" XML-LANG-[]=%%*4HTML,+", "http://www.w3.org/pub/WWW/TR/WD-xml-lang-970331.html"),
            ("7,+A4B/C\";(D),+71 &", "(a.b/c#[d]), and"), (",+A\"(B\")\"L\"-+1,,+ IS", "a{b}|~_,, is"),
            // As TextMouth 0.6.12 wrote it, in braille ASCII.
            (",+HTTP://WWW4BBC4CO4UK/NEWS-2_A,,+ %E", "http://www.bbc.co.uk/news-2_a, she"),
        ])
        // Nothing ends it, a blank is at either edge, and ⠐⠁ is no sign.
        for cells in [",+A/B", ",+ AB,+", ",+AB ,+", ",+A\"AB,+"].map({ Array(brailleCells($0).unicodeScalars) }) {
            XCTAssertEqual(BritishBraille.inEBAE(cells), cells)
        }
        let addresses = [
            "ATLAS@trade123.co.uk", "http://www.w3.org/pub/WWW/TR/WD-xml-lang-970331.html",
            "See www.a.org/x_y?z=1&b={c}|~#[d]\\!, or (www.b.org).",
            // The caret had eight dots and the grave accent read as a quotation mark (B349).
            "a^b@c.org", "a`b@c.org",
        ]
        let braille = [
            ",+,ATLAS!;TRADE*<%4CO4UK,+", ",+HTTP3//WWW4W%4ORG/PUB/,WWW/TR/WD-;XML-LANG-[]=%%*4HTML,+",
            ",SEE ,+WWW4A4ORG/X+Y5Z7*&B7\"(C\")\"L\"-\";(D)\"/#1,+ OR ,+^WWW4B4ORG>4,+",
            ",+A\"?B!C4ORG,+", ",+A\"EB!C4ORG,+",
        ]
        let written = try BrailleTranslator.translate(addresses, table: british, direction: .printToBraille, workingIn: work)
        XCTAssertEqual(written, braille.map { brailleCells($0) })
        try assertComeBack(addresses)
    }

    // MARK: - Other Cells

    /// Cells of eight dots, which six-dot British braille has not, are kept, and
    /// so is a text that is no braille.
    func testOtherCellsAreKept() throws {
        let eightDots: [Unicode.Scalar] = ["\u{2873}", "\u{2800}", "\u{283C}", "\u{2801}", "\u{2804}", "\u{2801}"]
        XCTAssertEqual(BritishBraille.inEBAE(eightDots), ["\u{2873}", "\u{2800}", "\u{283C}", "\u{2801}", "\u{2802}", "\u{2801}"])
        // A temporary gap here would be spoken as "\\78/".
        let prefix = "\u{28C2}\u{28C7}" + brailleCells(" M'S C'S 9_/")
        let mixed = Array((prefix + brailleCells("\\")).unicodeScalars)
        XCTAssertEqual(BritishBraille.inEBAE(mixed), Array((prefix + brailleCells(" \\")).unicodeScalars))
        XCTAssertEqual(BritishBraille.inEBAE(Array("no cells".unicodeScalars)), Array("no cells".unicodeScalars))
        XCTAssertEqual(BritishBraille.inEBAE([]), [])
    }

    // MARK: - Signs After a Word

    /// British braille has EBAE's letters in the cells of the marks, and they are marks before a note's sign (FU146). Its
    /// ellipsis has the spaces that print has: a word right before or after one read as letters, "sd. . .t is".
    func testANotesSignOrAnEllipsisAfterAWord() throws {
        try assertReads([
            (",WE CAME HOME199 &", "We came home,* and"), ("! 5D40,7#BI7' ,!N", "the end.\"[29] Then"),
            (",WE SAW T,7#BI7' !N", "We saw that[29] then"), ("( E7S2#E &", "of eggs;5 and"),
            (",HE SD'''T IS", "He said. . .that is"), ("8,S'''0& !N", "\"So. . .\"and then"),
            (",HE SD'''8,WELL0", "He said. . .\"Well\""),
            // A letter said twice, and "ea" and "ble".
            (";,E'''ELEV5", "E. . .eleven"), ("MALL1#IZE", "malleableize"),
        ])
    }
}
