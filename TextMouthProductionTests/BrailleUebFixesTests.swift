import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The braille helper's cures for what liblouis's contracted UEB misreads
/// (`fix_ueb_word` in `TextMouthBraille/TextMouthBrailleLibrary.c`; B202, December 21,
/// 2026). In UEB a cell is a word, a letter, or a mark by whether it "stands alone"
/// (Rules of Unified English Braille, 2024, 2.6), and liblouis judged that by the
/// cells right beside it. Many samples are the rule book's own examples; the others
/// are invented for the test.
final class BrailleUebFixesTests: BrailleReadingTestCase {
    override var curedTable: String { "en-ueb-g2.ctb" }

    // MARK: - Letters and words

    /// A letter after a full stop or another mark does not stand alone (2.6.2), so it is
    /// a letter: "e.g." read "e.go.", "a.m." "a.more.", and "U.S." "U.So.".
    func testALetterAfterAMarkIsALetter() throws {
        try assertFixed([
            ("E4G41 FOR", "e.g., for"), ("I4E4 X", "i.e. it"), ("#G3#CJ A4M4", "7:30 a.m."), ("AT #E P4M42", "at 5 p.m.;"),
            (",U4,S4 ,>MY", "U.S. Army"), (",M4,D4", "M.D."), (",PH4,D4", "Ph.D."), (",J4,K4 ,R[L+", "J.K. Rowling"),
            ("! ,N4,A4,S4,D4,A4,Q4 ,NEWS", "the N.A.S.D.A.Q. News"), (",AN ,M4,P4'S VOTE", "An M.P.'s vote"),
            (",U4,S4-MADE", "U.S.-made"), ("WWW4X4Y", "www.x.y"), ("A4M4,-X IS", "a.m.—it is"), (";X,-X IS", "x—it is"),
        ])
        try assertUnchanged([
            ("\"<E4G4\"> A", "(e.g.) a"), ("41SE", "disease"), ("\"<#C4E\">", "(3.5)"), ("A4B\"<C\">", "a.b(c)"), ("A4B_/C", "a.b/c"),
        ])
    }

    /// Letters after a bracket, a quotation mark, or a colon don't stand alone either:
    /// "(R)AC" read "(R)ACCORDING". A slash parts no word.
    func testLettersAfterABracketAreLetters() throws {
        try assertFixed([("\"<,R\">,,AC", "(R)AC"), ("8NO0S", "\"no\"s"), ("A;3B", "a:b")])
        try assertUnchanged([("^W\"<S\">", "word(s)"), ("^W\"<S\">4", "word(s)."), ("C_/O", "c/o"), ("CH>GE\"<$\">", "charge(ed)")])
    }

    /// In a word in capitals the cells after an apostrophe have a sign of their own
    /// (8.4), and don't stand alone: "DON'T" read "DON'That" and "IT'S" "X'So".
    func testCapitalsAfterAnApostropheAreLetters() throws {
        try assertFixed([
            (",,DON',T G", "DON'T go"), (",,X',S", "IT'S"), (",,T',S", "THAT'S"), (",,C',T", "CAN'T"), (",,%E',,LL", "SHE'LL"), (",,Y',,LL", "YOU'LL"),
            (",,FR',S", "FRIEND'S"), (",,\"M',S ,,\"D", "MOTHER'S DAY"), (",,JACK',S ,,FO',C',S',,LE", "JACK'S FO'C'S'LE"),
            (",,X',S,-X IS", "IT'S—it is"),
        ])
        try assertUnchanged([(",,O',,3NOR", "O'CONNOR"), (",O',3NOR'S", "O'Connor's"), (",O',,SULLIVAN", "O'SULLIVAN"), (",,OK'D", "OK'd")])
        // ⠠⠄ ends the capitals (8.6), and is no apostrophe.
        try assertUnchanged([(",,BBC,',NEWS", "BBCNews"), (",,?IR/,'Y", "THIRSTy"), (",,TV,'S", "TVs")])
    }

    /// One letter after an apostrophe inside a word is a letter too, but for the endings
    /// 's, 't, 'd, and 'm: "li'l" read "li'like", and "didn't've" "didn'that've".
    func testALetterAfterAnApostropheIsALetter() throws {
        try assertFixed([
            (",LI'L ,ABN]", "Li'l Abner"), ("R'N'R", "r'n'r"), ("DIDN'T'VE", "didn't've"), ("\"<%DN'T'VE\">", "(shouldn't've)"),
        ])
        try assertUnchanged([("%DN'T'VE", "shouldn't've"), ("HE'D'VE", "he'd've"), ("X'S", "it's"), ("CAP'N", "cap'n")])
    }

    /// ⠂ ⠆ ⠒ ⠖ are "ea", "bb", "cc", and "ff" between letters alone (10.6.5), so before a
    /// slash they are marks: every "http://" read "httpcc//".
    func testAMarkBeforeASlashIsAMark() throws {
        try assertFixed([
            ("HTTP3_/_/WWW4ICEB4ORG", "http://www.iceb.org"), ("\"<HTTPS3_/_/EN4WIKIP$IA4ORG\">", "(https://en.wikipedia.org)"),
            (",C3_*,FILES", "C:\\Files"), ("FILE3_/_/A", "file://a"), ("YES1_/NO", "yes,/no"),
        ])
        try assertUnchanged([("A3ORD", "accord"), ("&_/OR", "and/or"), ("O6]_/BID", "offer/bid"), ("A3 _/", "a: /")])
    }

    /// A letter beside "−" ⠐⠤, "_" ⠨⠤, or a macron ⠈⠤ stands alone for liblouis, as beside
    /// the hyphen that they end with: "y−x" read "you−x", and "cāke" "canāke".
    func testALetterBesideASignIsALetter() throws {
        try assertFixed([
            ("Y\"-X", "y−x"), ("\"<X\"-Y\">", "(x−y)"), ("C@-AKE", "cāke"), (",M@-A!R", "Māther"), ("X.-Y", "x_y"),
        ])
        try assertUnchanged([("\"<@-A\">", "(ā)"), ("SNAKE.-CASE", "snake_case"), ("#E\"-#C", "5−3"),
                             // The hyphen after a contraction is no sign of these.
                             ("F/-CLASS", "first-class"), ("M*-LOV$", "much-loved"), ("GRT]-?AN", "greater-than")])
    }

    /// "ing" is a sign of its own only inside a word (10.4.3), and with no letter before
    /// it read as a private character, which nothing shows or speaks: "brown()".
    func testIngWithNoLetterBeforeItIsRead() throws {
        try assertFixed([
            ("BR[N\"<+\">", "brown(ing)"), (",*'+ ,DYNA/Y", "Ch'ing Dynasty"), ("8,+RID", "\"Ingrid"), ("\"<+OT\">", "(ingot)"), ("-+", "-ing"),
        ])
        try assertUnchanged([(",SMI?,+E", "SmithInge"), ("BR[N+", "browning")])
        // Alone and in a number it is the visible space (6.2).
        for braille in ["+", "++ x", "#c4++aei", "#i'+"] {
            XCTAssertEqual(try read(braille, curedTable), try read(braille, curedTable, liblouisAlone: true), braille)
        }
    }

    /// Letters in capitals after ⠰ are all capitals: "CD" read "Cd", and "CD-ROM" "Cd-ROM".
    func testLettersInCapitalsAreAllCapitals() throws {
        try assertFixed([
            ("A ;,,CD PLAY]", "a CD player"), (";,,CD-,,ROM", "CD-ROM"), ("#E-;,,CD SET", "5-CD set"), ("\"<;,,TN\">", "(TN)"), (";,,LLC", "LLC"), (";,,LL4,D4", "LL.D."),
        ])
        try assertUnchanged([(";,B4", "B."), (",,NATO", "NATO"), (";,,,T-%IRTS = SALE,'", "T-shirts for sale")])
    }

    /// A word before a closing bracket stands alone (2.6.3): "(it)" read "(x)", "(him)"
    /// "(hm)", and "(it's)" "(x's)", also with marks between.
    func testAWordBeforeAClosingBracketIsAWord() throws {
        try assertFixed([
            ("\"<X\"> IS", "(it) is"), ("\"<HM\">", "(him)"), ("\"<X'S\">", "(it's)"), ("8\"<S\">0", "\"(so)\""), (".<,X.> IS", "[It] is"),
            ("\"<J SAY S\">", "(just say so)"), ("\"<X\">8", "(it)?"), ("8,DID \"<Y\">80", "\"Did (you)?\""), ("@.<X@.>", "it"), ("SD \"<P8\">", "said (people?)"),
            (",SEE 2L4@.>", "See below."), ("\"<.1X\"> IS", "(it) is"),
        ])
        // Transcribers write no ⠰ in "ge-r", and ⠈⠸⠜ and ⠸⠸⠜ are signs of mathematics.
        try assertUnchanged([("\"<;H\"> & \"<I\">", "(h) and (i)"), ("@.<GE-R@.>", "ge-r"), ("@_>", "⊳"), ("__>", "⊵")])
    }

    /// The words of one lower sign stand beside brackets (10.5.1): the signs before
    /// "house" and in "[was]" were quotation marks, and "enough" (10.5.2) read "en"
    /// beside a bracket and a dash.
    func testLowerWordsignsBesideABracketAreWords() throws {
        try assertFixed([
            ("\"<N 8\"> H\\SE", "(not his) house"), (",HE IS .<0.>2 !Y >E .<7.>4", "He is [was]; they are [were]."),
            ("\"<,7 \"! _M8\">", "(Were there many?)"), ("\"<5 = #B\">4", "(enough for 2)."), ("5,-M", "enough—more"), (",7 X S1", "Were it so,"),
            ("\"<0 X \"!8\">", "(was it there?)"), ("8\"<,8 HAT\">0", "\"(His hat)\""), ("8\"<8\">0", "\"(his)\""),
            ("\"<8\">8", "(his)?"), ("\"<8\">0", "(his)\""),
        ])
        // A bracket alone in quotation marks has the other mark beside it, and no word.
        try assertUnchanged([
            ("TYPE 8\"<0 F/", "type \"(\" first"), ("8.<0 & 8.>01", "\"[\" and \"]\","), ("8\"<8", "\"(\""),
            ("\"<8\"<0\">4", "(\"(\")."), ("\"<8\">0\">", "(\")\")"), (",7\"<,7", "\"(\""),
        ])
        // Beside any other mark they are spelled out, and the cells are the marks; and
        // ⠠⠶ in brackets is the mark for inches.
        try assertUnchanged([
            ("8,X 0 5\\<40", "\"It was enough.\""), ("5", "enough"), ("0", "was"), ("8", "his"), ("7", "were"), ("\"<,7\">4", "(\")."), ("\"<2\">", "(be)"),
        ])
    }

    /// `is ")"` and `(it was)"` have the same cells, ⠴⠐⠜⠴, and so have `")"` and `his)"`: the word is the one that closes a
    /// bracket which nothing after it does (10.5.1 and 7.6). liblouis writes the mark before the bracket in three ways (B226).
    func testABracketInQuotationMarksIsToldByTheOthers() throws {
        let samples = [
            // `it is ")".` read "it is was).", and is ")"? "is his)?".
            ("X IS 0\">04", "it is \")\"."), ("X IS 0\">0", "it is \")\""), ("X IS 8\">0;8", "it is \")\"?"), ("8\">,7 IS", "\")\" is"), ("TYPE ,7\"<0", "type \"(\""),
            ("8\"<02", "\"(\";"), ("\"<TYPE 8\"<0\">", "(type \"(\")"), ("\"<TYPE 0\">0\">", "(type \")\")"), ("\"<8.>04\">", "(\"]\".)"),
            ("TYPE 8\"<0 & 0\">04", "type \"(\" and \")\"."),
            // The word, with a bracket open before it.
            ("\"<X 0\">0", "(it was)\""), ("8\"<N 8\">0", "\"(not his)\""), ("8X \"<N 8\">0 & 0\">0", "\"it (not his)\" and \")\""), ("8\"<0 S\">0", "\"(was so)\""),
            // A full stop between two brackets is no "dis".
            ("\"<S \"<X\">4\">", "(so (it).)"),
            ("\"<S 8\">0 IS\">", "(so \")\" is)"), ("8\"<0\">0", "\"(was)\""), (";A\"> 8\"<0 & ;B\"> 8\">0", "a) \"(\" and b) \")\""),
        ]
        for (cells, print) in samples { XCTAssertEqual(try read(cells, "en-ueb-g2.ctb").text, print, cells) }
    }

    // MARK: - Marks

    /// ⠂ ⠆ ⠒ ⠖ before a closing bracket read as the "ea", "bb", "cc", and "ff" that they
    /// are inside a word: "(What a thing!)" ended in "thingff)".
    func testAMarkBeforeAClosingBracketIsAMark() throws {
        try assertFixed([
            ("\"<,:AT A ?+6\">", "(What a thing!)"), ("\"<,? WAY \\6\">", "(This way out!)"),
            ("\"<OLD2\">", "(old;)"), ("\"<OLD3\">", "(old:)"),
        ])
        try assertUnchanged([(".<OLD1 R>E.>", "[old, rare]"), ("\"<#AIAH1\">", "(1918,)"), ("\"<6\">", "(!)")])
    }

    /// ⠆ after a bracket, a quotation mark, or a dash is a semicolon, and never "be",
    /// which no word goes on from (10.5.1): "the country);" read "country)be".
    func testASemicolonAfterAClosingSignIsNotBe() throws {
        try assertFixed([("! C.TRY\">2 &", "the country); and"), ("8MOUSE02 &", "\"mouse\"; and"), ("8,X IS,-02 &", "\"It is—\"; and"), (",X IS,-2 &", "It is—; and")])
        try assertUnchanged([("MOUSE2 &", "mouse; and"), ("2 GD", "be good"), ("2F", "before")])
    }

    /// ⠦ after a dash opens a quotation where letters follow it; it read as a question
    /// mark. After letters and a dash it still is one.
    func testAQuotationMarkAfterADashOpens() throws {
        try assertFixed([("EXPLA9$3,-8,AB 24", "explained:—\"About be."), (",\\R \"M-,89-LAW,0", "Our mother-'in-law'")])
        try assertUnchanged([("EXPLA9$,-8", "explained—?")])
    }

    /// A single quotation mark is an apostrophe in print, not a double one. One that
    /// stands alone has ⠰ (7.6.10), and read "His" or "Was" all the same.
    func testSingleQuotationMarksAreSingle() throws {
        try assertFixed([
            (",8,X IS1,0 HE SD", "'It is,' he said"), ("8,8,X IS1,0 HE SD0", "\"'It is,' he said\""), (";,8 & ,04", "' and '."), ("2 444 ;,0\">", "be … ')"),
            (",0,TIS SN[+", "'Tis snowing"),
        ])
        XCTAssertEqual(try read(";,8 and ;,0 ,8x,0", "en-ueb-g1.ctb").text, "' and ' 'x'")
        // Lao and Chinese take in UEB's marks, and have letters of their own for ⠰ and ⠄.
        for table in ["lo-g1.utb", "zhcn-cbs.ctb"] {
            XCTAssertEqual(try read(";,8a;,0", table), try read(";,8a;,0", table, liblouisAlone: true), table)
        }
    }

    // MARK: - What stays

    /// Words in grade 1 are letters already, one after ⠰⠰ and all of a passage from ⠰⠰⠰
    /// to ⠰⠄; the word after the passage is in grade 2 again.
    func testGrade1IsLeftAlone() throws {
        for braille in [";;A4M4", ";;;A4M4 B4C4;' X", "3 ;;X\"<Y\">"] {
            XCTAssertEqual(try read(braille, curedTable), try read(braille, curedTable, liblouisAlone: true), braille)
        }
        // The words after a passage's end are read with the fixes again.
        XCTAssertTrue(try read(";;;E4G;' E4G4", curedTable).text.hasSuffix(" e.g."))
    }

    /// The words that take a new reading keep their emphasis, and the words around them.
    func testEmphasisStays() throws {
        let print = try read(".7,\\R ,U4,S4 ,>MY.' \"<X\">", curedTable)
        XCTAssertEqual(BrailleBookReader.markdownLine(of: print), #"*Our U\.S\. Army* \(it\)"#)
        // A word's last mark stands outside the emphasis, as in "see *it*\. it".
        XCTAssertEqual(BrailleBookReader.markdownLine(of: try read("SEE .1E4G4 X", curedTable)), #"see *e\.g*\. it"#)
    }

    /// Uncontracted UEB has no wordsigns, and reads as liblouis reads it.
    func testUncontractedUEBIsLeftAlone() throws {
        let braille = ["e4g41 word\"<s\">", "\"<x\"> is", "5 p4m42 \"<what6\">2 on"]
        XCTAssertEqual(try readings(braille, "en-ueb-g1.ctb"), try readings(braille, "en-ueb-g1.ctb", liblouisAlone: true))
    }
}
