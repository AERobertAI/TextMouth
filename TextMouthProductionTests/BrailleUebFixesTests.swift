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

    /// So they are before a note's sign, a bracket, and a number, which no letter begins: "home,*" read "homeea*". After a closing
    /// bracket ⠲ is no "dis" there, and ⠆ no "be".
    func testAMarkBeforeANotesSignIsAMark() throws {
        try assertFixed([
            ("HOME1\"9", "home,*"), ("8 H\\SE2@,?", "his house;†"), ("P1@,]", "p,‡"), ("SO3^S#E", "so:§5"), ("PASS$2.<#BI.>", "passed;[29]"),
            ("2HELD6_<#AE_>", "beheld!{15}"), (",LYDIA1\"<NOTE\">", "Lydia,(note)"), ("DOI3#AJ4AJJG", "doi:10.1007"),
            ("MPH\">4.<#FE.>", "mph).[65]"), ("2L[\">4;9#B", "below).²"), ("\"<SEE 2L[\">2\"9", "(see below);*"),
        ])
        try assertUnchanged([("AT #AJ3#CJ-#AB3#CJ4", "at 10:30-12:30."), ("ID1S\"<#H\">", "ideas(8)"), ("TEA.<#H.>", "tea[8]"), ("HOME4\"9", "home.*")])
    }

    /// No letter begins any other sign either, so a mark before "$", "&", "#", "%" or an ellipsis is a mark (FU146), and so is one
    /// that a closing quotation mark stands before or after. Two lower contractions may follow each other, "caffeate".
    func testAMarkBeforeAnySignIsAMark() throws {
        // A word of letters right up to the boundary has no mark to inspect.
        let boundary = ["home", "home notes", "home.", "home,*"]
        XCTAssertEqual(try readings(written(boundary, curedTable), curedTable).map(\.text), boundary)
        try assertFixed([
            ("MIS.N2@S#E", "mission;$5"), ("B1UTY1@L#E", "beauty,£5"), ("YES6@&", "yes!&"), ("*ILD3_?#E", "child:#5"),
            ("?AT1@AHOME", "that,@home"), ("( E7S2@<B@>", "of eggs;<b>"), ("\"<HOME\">2.0", "(home);%"),
            (",WELL1444Y\\", "Well,…you"), (",NO6444,YES", "No!…Yes"), ("\"<HE SAID6\">S", "(he said!)s"),
            ("HOME10.<#BI.>", "home,\"[29]"), ("WE/1,0'!", "west,''the"), ("8HOME02\"9", "\"home\";*"),
            ("8HOME04.<#C.>", "\"home\".[3]"), ("TRUE.>4,0.<#I.>", "true].'[9]"), (",:AT68\"9", "What!?*"),
            (",OH18NO0", "Oh,\"no\""), ("SO3,8SO,0", "so:'so'"),
        ])
        try assertUnchanged([
            ("CA61TE", "caffeate"), (",C>I21N", "Caribbean"), ("T1\"T", "teatime"), ("IDEA\"<S\">", "idea(s)"), (":OLE40\"<#BBB\">", "whole.\"(222)"),
        ])
    }

    /// The last cells of "+" ⠐⠖ and "%" ⠨⠴ are marks elsewhere, and the letter before such a sign read as a word: "a But+ grade".
    func testALetterBeforeAPlusOrAPercentSignIsALetter() throws {
        try assertFixed([("A ,B\"6 GRADE", "a B+ grade"), (",C\"6\"6 &", "C++ and"), ("8,B\"610", "\"B+,\""), ("B.0 (", "b% of")])
        try assertUnchanged([("A\"6B", "a+b"), ("#EJ.0", "50%"), ("?AT\"6", "that+")])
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

    /// "ed" and "for" are the cells of a circle (11.7), which stands alone: "Bedford" read "B○d".
    func testEdForInsideAWordIsNoCircle() throws {
        try assertFixed([(",B$=D%IRE", "Bedfordshire"), (",,B$=D1 &", "BEDFORD, and")])
        try assertUnchanged([("$= IS", "\u{25CB} is"), ("8$=0", "\"\u{25CB}\"")])
    }

    /// Letters in capitals after ⠰ are all capitals: "CD" read "Cd", and "CD-ROM" "Cd-ROM".
    func testLettersInCapitalsAreAllCapitals() throws {
        try assertFixed([
            ("A ;,,CD PLAY]", "a CD player"), (";,,CD-,,ROM", "CD-ROM"), ("#E-;,,CD SET", "5-CD set"), ("\"<;,,TN\">", "(TN)"), (";,,LLC", "LLC"), (";,,LL4,D4", "LL.D."),
        ])
        try assertUnchanged([(";,B4", "B."), (",,NATO", "NATO")])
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
        try assertReads([
            // `it is ")".` read "it is was).", and is ")"? "is his)?".
            ("X IS 0\">04", "it is \")\"."), ("X IS 0\">0", "it is \")\""), ("X IS 8\">0;8", "it is \")\"?"), ("8\">,7 IS", "\")\" is"), ("TYPE ,7\"<0", "type \"(\""),
            ("8\"<02", "\"(\";"), ("\"<TYPE 8\"<0\">", "(type \"(\")"), ("\"<TYPE 0\">0\">", "(type \")\")"), ("\"<8.>04\">", "(\"]\".)"),
            ("TYPE 8\"<0 & 0\">04", "type \"(\" and \")\"."),
            // The word, with a bracket open before it.
            ("\"<X 0\">0", "(it was)\""), ("8\"<N 8\">0", "\"(not his)\""), ("8X \"<N 8\">0 & 0\">0", "\"it (not his)\" and \")\""), ("8\"<0 S\">0", "\"(was so)\""),
            // A full stop between two brackets is no "dis".
            ("\"<S \"<X\">4\">", "(so (it).)"),
            ("\"<S 8\">0 IS\">", "(so \")\" is)"), ("8\"<0\">0", "\"(was)\""), (";A\"> 8\"<0 & ;B\"> 8\">0", "a) \"(\" and b) \")\""),
        ], "en-ueb-g2.ctb")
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

    /// ⠦ at the beginning of a word opens a quotation (7.6.7), also after a dash or a hyphen, which uncontracted UEB read as a
    /// question mark: "He said—?But I am"". One that ends a word is a question mark still.
    func testAQuotationMarkAfterADashInUncontractedBraille() throws {
        try assertReads([
            (",HE SAID,-8,BUT ,I AM0,-AND LEFT4", "He said—\"But I am\"—and left."), ("THE 8AUTO0-8SELF0 MODE", "the \"auto\"-\"self\" mode"),
            ("SAID--\"<8,BUT ,I0\"> THEN", "said--(\"But I\") then"), ("LEFT,-,8,BUT ,I,0 SO", "left—'But I' so"),
            (",WHAT,-8 SHE ASKED4", "What—? she asked."), ("8,WHAT--80", "\"What--?\""), ("WHO8-WHAT", "who?-what"),
        ], "en-ueb-g1.ctb")
        // Lao and Chinese have a letter in ⠦, and Filipino a contraction in ⠤⠦.
        for table in ["lo-g1.utb", "zhcn-cbs.ctb", "fil-g2.ctb"] {
            XCTAssertEqual(try read("A-8B -8A", table), try read("A-8B -8A", table, liblouisAlone: true), table)
        }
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

    // MARK: - Passages and signs liblouis doesn't read (FU99)

    /// All letters of a passage in capitals, ⠠⠠⠠ to ⠠⠄ (8.5.1 and 8.5.3), are capitals: "THE BBC
    /// AFRICA NEWS" read "The Bbc africa news". The samples are the rule book's (5.8.1, 8.5 and 8.6).
    func testAPassageInCapitalsIsAllInCapitals() throws {
        try assertFixed([
            (",,,! BBC AFRICA NEWS,'", "THE BBC AFRICA NEWS"), (",PL1SE ,,,KEEP (F ! GRASS,' 9 ? >EA4", "Please KEEP OFF THE GRASS in this area."),
            (",,,CAU;N3 WET PA9T6,'", "CAUTION: WET PAINT!"), (",,,PR\\D TO 2 A .F.B.K,'", "PROUD TO BE A ΦΒΚ"),
            (",,,= SALE3 #AIGE FIREBIRD,'", "FOR SALE: 1975 FIREBIRD"), (",,,A4A4 \"<ALAN ALEX&]\"> MILNE,'", "A.A. (ALAN ALEXANDER) MILNE"),
            (",,,/OP RUNN+ N[6,' ,X'S DANG]\\S4", "STOP RUNNING NOW! It's dangerous."), (";,,,T-%IRTS = SALE,'", "T-SHIRTS FOR SALE"),
            (",HE %\\T$ 8,,,I W N6,'0", "He shouted \"I WILL NOT!\""), (",,,X'S A HOAX6 \"<APRIL FOOL6\">,'", "IT'S A HOAX! (APRIL FOOL!)"),
            (",,,9ITIALS ( WRIT],'_/9ITIALS ( SECRET>Y", "INITIALS OF WRITER/initials of secretary"),
            // Each paragraph of a longer passage begins with the sign, and only the last one ends it (8.5.5).
            ("8,,,I SEE HM4 I'LL CUT HM (F F ! O!R SIDE40", "\"I SEE HIM. I'LL CUT HIM OFF FROM THE OTHER SIDE.\""),
            // Letters with accents too; the words are invented.
            (",,,A CAF^/E AT FA^&CADE,'", "A CAFÉ AT FAÇADE"),
        ])
        let print = try read(".7,,,ROMEO & JULIET,'.'", curedTable)
        XCTAssertEqual(BrailleBookReader.markdownLine(of: print), "*ROMEO AND JULIET*")
        XCTAssertEqual(try read(",,,wet paint,' here", "en-ueb-g1.ctb").text, "WET PAINT here")
        // The word's own sign and its end, ⠠⠠ and ⠠⠄, liblouis reads right.
        try assertUnchanged([(",,WALK,'+", "WALKing"), ("UN,,SELF,'I%", "unSELFish"), (",,VII,'B", "VIIb")])
    }

    /// The words of a passage in grade 1, ⠰⠰⠰ to ⠰⠄ (5.4), are letters alone, and ⠰⠄ also ends the
    /// grade 1 of a word (5.5.2) and of a number (5.6.2): "H-o C-h-i" read "H-o Can-have-i", and
    /// ⠰⠄ as an apostrophe.
    func testGrade1EndsAtItsSign() throws {
        try assertFixed([
            (",HE SPELT ;;;,H-O ,C-H-I ,M-I-N-H;' ,C;Y4", "He spelt H-o C-h-i M-i-n-h City."), (";;P-P-P-;'P]I%+", "p-p-p-perishing"),
            ("C3_*P]SONAL_*#BJJI;'F9.ES", "c:\\personal\\2009finances"),
        ])
    }

    /// A raised or lowered number is one in print (3.24.1): "H₂O" read "Hen2O", and "in the Second World
    /// War² 1939–1945.³" ended in "1945.in3".
    func testRaisedAndLoweredNumbersAreRead() throws {
        try assertFixed([
            (",H;5#B,O", "H₂O"), ("VITAM9 ,B;5#AB", "vitamin B₁₂"), ("BORN 9 #AFHB49#C", "born in 1682.³"), ("BORN 9 #AIHB49C", "born in 1982.c"),
            ("! CL>ION;9#A HORN", "the clarion¹ horn"), (";9#A CL>ION3 L\\D", "¹ clarion: loud"), (",W>;9#B #AICI,-#AIDE49#C", "War² 1939—1945.³"),
            ("AN E>?QUAKE ( #F4E,M5,W", "an earthquake of 6.5MW"), (",SMI?;9#EF WE F9D", "Smith⁵⁶ we find"),
            // liblouis has a sign "²" of its own, which took the first digit of these alone: "war²e".
            ("WAR;9#BE4 X", "war²⁵. it"), ("X;9#CJ", "x³⁰"), (";5#IB;9#BCH,U", "₉₂²³⁸U"),
            // "ⁿ" is a character of print, and a raised "m" is none and stays a letter.
            ("X;9N P", "xⁿ people"), (",W;9M X", "Wm it"),
            // The grouping signs hold one of several signs together (11.4.1). Print has no lowered "u" for "sun" (B276).
            ("X;;9<\"-#A> X", "x⁻¹ it"), (",FE;;9<#C\"6>4", "Fe³⁺."), ("X;;9<\"<N\"6#A\">>", "x⁽ⁿ⁺¹⁾"), ("M;;5<SUN> X", "msun it"),
            (";;;9\"-#B \"7;'", "⁻2 ="),
        ])
        try assertUnchanged([(",AM]ICA;9#C", "America³"), ("#C YD;9#C", "3 yd³"), ("#C-9*", "3-inch"), ("@#1BR9G @#'", "bring ")])
        // Nor has a raised fraction, which would read as a part of the number: "81¾".
        try assertUnchanged([("#HA9#C/D", "81in¾")])
        // In uncontracted braille the sign's own print is "9" and "5".
        try assertReads([("WAR;9#ABB X", "war¹²² x"), ("WAR;9#BE X", "war²⁵ x"), (",H;5#B,O", "H₂O"), ("X;9N", "xⁿ")], "en-ueb-g1.ctb")
    }

    /// The cells of the raised and lowered signs, ⠔ and ⠢, are the second ones of "*", "~", "^", and "∃" (3.3, 3.25, 3.6,
    /// and the rule book's list of symbols), which no number or grade 1 before them makes a level.
    func testASignOfTwoCellsIsNoLevel() throws {
        try assertUnchanged([
            ("#C\"9#D", "3*4"), ("PAGE #C@9#E", "page 3~5"), ("#B@5#C", "2^3"), (";;A@9B", "a~b"),
            ("IF A ^5;X", "if a ∃x"), (";;^5X", "∃x"),
        ])
    }

    /// The tables of other languages that take in UEB's read their own signs as before: a second letter sign made a Filipino "x²"
    /// "xatb", and a Thai ellipsis has the three cells that begin a passage in capitals.
    func testTheSignsOfOtherLanguagesAreLeftAlone() throws {
        for (file, braille, expected) in [("fil-g2.ctb", "X;9#B", "x²"), ("fil-g2.ctb", "WAR;9#C", "war³"), ("th-g1.utb", "8,,,0 HE SAID", "\"\" he said")] {
            #if os(macOS)
            let table = "mac:" + file
            #else
            let table = file
            #endif
            guard BrailleTableCatalog.table(withID: table) != nil else { continue }
            XCTAssertEqual(try read(braille, table).text, expected, "\(table): \(braille)")
        }
    }

    /// A decimal point before a number's first digit has the number sign before it (6.4.1): ".375" read "dis375".
    func testANumberMayBeginWithItsPoint() throws {
        try assertFixed([("#C/H \"7 #4CGE", "⅜ = .375"), ("\"<#4E\">", "(.5)"), ("-#4BE", "-.25")])
        try assertUnchanged([(",NO4#AF", "No.16"), (",K4#EDE4", "K.545.")])
    }

    /// Numbers have no signs of their own in a passage of them, ⠼⠼ to ⠼⠄ (6.9), and letters a to j have ⠰.
    /// The rule book shows no sample of it in one line; these are written by its words.
    func testAPassageOfNumbersIsRead() throws {
        try assertFixed([("##AB CD#' A", "12 34 a"), ("##A4E \"6 B1JJJ#' X", "1.5 + 2,000 it"), ("##AB ;C#'", "12 c")])
    }

    /// The sign between two joined letters, ⠘⠖ (4.3), is no letter: "Cœur" read "Co\45/!eur". Of what print joins only
    /// "æ" and "œ" are letters of their own.
    func testJoinedLettersAreRead() throws {
        try assertFixed([
            (",CO^6EUR DE ,LION", "Cœur de Lion"), (",,O^6EDIPUS", "ŒDIPUS"), ("FI^6END T^6HE RO^6ED", "fiend the rœd"),
            ("@-A^6E OR A^6@-E8", "āe or aē?"),
        ])
        // A list of signs shows it with no letter after it.
        try assertUnchanged([(".=^6 LIGATURE", "\\46/for\\45/! ligature"), (".=,^6 LIGATURE", "\\46/for\\45/! ligature")])
        // With two capital signs liblouis reads it (4.3.3), and so does the helper.
        try assertUnchanged([(",A,^6ETNA", "Ætna")])
    }

    /// Rules of UEB (2024), §§3.4, 4.2.5 and 4.3.4. The macron spans both o's
    /// in "spoon" and sits above the joined ae in "Hwǣr". The grouping signs
    /// themselves used to add "gh" and "ar".
    func testOneMarkCanBelongToTwoLetters() throws {
        let both = [
            ("SP@-<OO>N", "spo͞on"), (",HW@-<A^6E>R", "Hwǣr"),
            (",,SP@-<OO>N", "SPO͞ON"), (",,HW@-<A^6E>R", "HWǢR"),
            (",@-<A,^6E>", "Ǣ"), ("#A@-<A^6E>", "1ǣ"),
            // Breve, tilde and circumflex also have a form that spans
            // two letters. On three letters each takes the mark.
            ("@+<EI>", "e͝i"), ("^]<AM>", "a͠m"), ("^%<EA>", "e᷍a"), ("@-<AEI>", "āēī"),
        ]
        try assertFixed(both + [("@-<OO> Z 9 TOOL", "o͞o as in tool")])
        try assertReads(both + [("@-<OO> AS IN TOOL", "o͞o as in tool")], "en-ueb-g1.ctb")
        let spoon = try read(".1SP@-<OO>N", curedTable)
        XCTAssertEqual(BrailleBookReader.markdownLine(of: spoon), "*spo͞on*")
    }

    /// The two-cell quotation marks, ⠘⠦ and ⠘⠴, stand where ⠦ and ⠴ would be a question mark or a
    /// word (7.6.7 and 7.6.8), and the typed one that stands alone has ⠰ (7.6.10); it read as "Were".
    func testQuotationMarksOfTwoCellsAreRead() throws {
        try assertFixed([
            (",FRANC^8E^0S OR ,FRANC^8I^0S", "Franc\"e\"s or Franc\"i\"s"), ("\"<^8 444 T IS ! \"Q4^0\">", "(\" … that is the question.\")"),
            ("\"<^8,TO 2 OR N 444 ^0\">", "(\"To be or not … \")"), ("MAY =GET ! ^0 AT ! 5D", "may forget the \" at the end"),
            (",USE ! ;,7 TO 5CLOSE", "Use the \" to enclose"),
        ])
        // ⠘ before other cells is the sign of bold print.
        XCTAssertEqual(BrailleBookReader.markdownLine(of: try read("^1NO X", curedTable)), "**no** it")
    }

    /// The signs of "sh", "ch", "th", "wh", "ou", and "st" before a letter with a macron or a breve are no words:
    /// "Shāh" read "Shallāh". The sentence is the rule book's (4.2.1), and the other words are invented.
    func testASignBeforeAMacronIsNoWord() throws {
        try assertFixed([
            (",%@-AH ,JAH@-AN BUILT ! ,T@-AJ ,MAHAL4", "Shāh Jahān built the Tāj Mahal."), (":@-ANAU", "whānau"), ("?@-O", "thō"), ("*@-A", "chā"), ("/@-ATE", "stāte"),
        ])
        // A breve, ⠈⠬, liblouis reads right.
        try assertUnchanged([("%@+A", "shă"), ("% N", "shall not"), ("SM@-A", "smā")])
    }

    // MARK: - What stays

    /// Words in grade 1 are letters already, one after ⠰⠰; the word after them is in grade 2 again.
    func testGrade1IsLeftAlone() throws {
        for braille in [";;A4M4", "3 ;;X\"<Y\">"] {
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
