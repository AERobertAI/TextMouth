import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The braille helper's fixes of what EBAE's tables misread (`fix_ebae_cells` in
/// `TextMouthBraille/TextMouthBrailleLibrary.c`): the words of contracted EBAE
/// (November 13, 2026), found reading a 2003 transcription of a novel in the old
/// code with liblouis's tables, and the numbers of both (B147, December 21, 2026). Every
/// sample is braille ASCII invented for the test, not a line of any book.
final class BrailleEbaeFixesTests: BrailleReadingTestCase {
    /// Contracted EBAE, the table the fixes are for, and uncontracted EBAE
    /// and UEB, which they leave as liblouis reads them.
    private var contracted: String { curedTable }
    private let uncontracted = "en-us-g1.ctb"
    private let ueb = "en-ueb-g2.ctb"

    // MARK: - Wordsigns written together

    /// EBAE writes "of the", "and the", "of a", "with a", "for the", and
    /// "with the" as one unit of cells; the table read "ofthe". A run of
    /// those cells alone is spaced into words, also after an opening quotation
    /// mark, before a comma, and after a capital sign.
    func testRunTogetherWordsignsReadAsWords() throws {
        try assertFixed([
            ("(!", "of the"), ("&!", "and the"), (")A", "with a"), ("=!", "for the"), (")!", "with the"), ("(A", "of a"),
            ("8(!0", "\"of the\""), ("(!1", "of the,"), (",(!", "Of the"), ("(!(A", "of the of a"),
        ])
    }

    /// Joined words need their spaces on either side of a dash or between
    /// two of them (EBAE XI §37). "Thea" and "andrew" still make one word.
    func testJoinedWordsBesideADash() throws {
        try assertFixed([
            ("U--)A FR", "us -- with a friend"), (")A--WELL", "with a -- well"),
            ("U--)A--(! PLACE", "us -- with a -- of the place"), ("W5T--&=A \"T", "went -- and for a time"),
            ("U--,8)A FR0'", "us -- 'with a friend'"),
        ])
        try assertUnchanged([("U--,!A", "us -- Thea"), ("U--&REW", "us -- andrew")])
    }

    /// The name "Thea" is a capitalized "the" and "a" in braille (⠠⠮⠁), and
    /// is not split into "The a".
    func testTheaIsNotSplit() throws {
        // Cells liblouis wrote for "Thea", "Thea's", and "I am Thea".
        try assertUnchanged([(",!a", "Thea"), (",!a's", "Thea's"), (",i am ,!a", "I am Thea")])
    }

    /// A lone wordsign, a run of "a" cells, and every table that is not
    /// contracted EBAE read as liblouis reads them.
    func testWordsignsAloneAndOtherTablesAreLeftAlone() throws {
        try assertUnchanged([("(", "of"), ("!", "the"), ("A", "a"), ("AA", "aa")])
        for table in [uncontracted, ueb] {
            XCTAssertEqual(
                try read("(!", table).text, try read("(!", table, liblouisAlone: true).text, table
            )
        }
    }

    // MARK: - "ing" before a hyphen

    /// Computer braille, between ⠸⠬ and ⠸⠱, holds no contraction: "+-" there is a
    /// plus sign and a hyphen, before and after a blank.
    func testComputerBrailleKeepsPlusAndHyphen() throws {
        for (inside, print) in [("_+a+-b_:", "a+-b"), ("_+a+-b x+-y_:", "a+-b x+-y")] {
            XCTAssertEqual(try read(inside, contracted).text, print)
            // A word after the computer braille is fixed again.
            XCTAssertEqual(try read(inside + " MOV+-IN", contracted).text, print + " moving-in")
        }
    }

    /// The literary dash can touch either end of a computer passage.
    /// Only the text outside it has word signs or a letter sign.
    func testDashBesideComputerBrailleKeepsTheWordsOutsideIt() throws {
        try assertFixed([
            ("_+WWW.A.ORG_:--)A FR", "www.a.org -- with a friend"),
            ("_+EXAMPLE_:--;,X-,RAY--B", "example -- X-Ray -- but"),
            (";,X-,RAY--B--_+.A_:", "X-Ray -- but -- .a"),
            ("_+ABC DEF_:--HIS FR", "abc def -- his friend"),
            ("_+;D---;D_:--&!", ";d---;d -- and the"),
            ("_+IGN_:--;D---;D", "ign -- d --  -- d"),
            // Keep closing and opening punctuation next to the address.
            ("7_+WWW.A.ORG_:7--)A FR", "(www.a.org) -- with a friend"),
            ("8_+WWW.A.ORG_:0--WAS", #""www.a.org" -- was"#),
            (";,X-,RAY--B--7_+WWW.A.ORG_:7", "X-Ray -- but -- (www.a.org)"),
            // An ellipsis after a file name leaves the initials alone.
            ("_+.A_:''',B4,C4", ".a. . .B.C."),
        ])
    }

    /// In computer braille each cell is the character that braille ASCII has for it,
    /// and ⠸ makes it a capital, or its second sign. The samples in contracted EBAE are
    /// BANA's (Computer Braille Code, 2000, examples 2.3.6, 4.3.2, 4.4.1, 6.3.2, and
    /// 10.1.2). liblouis read words in them: "is _redbbñetcom.ca." (B220).
    func testComputerBrailleIsReadSignBySign() throws {
        try assertFixed([
            ("IS _+_red2@netcom.ca_:4", "is Red2@netcom.ca."),
            ("_+_>vfun _>pst_<msg_to_vec(ipc_msg_:", "VFUN PSTmsgToVec(ipcMsg"),
            // A line divided by ⠸⠯ goes on without a blank.
            ("_+www.cnn.com/_>showbiz/tv_</9805/_& 28/hartman.obit/phil.hartman.43.3.8._& mov_:4",
             "www.cnn.com/SHOWBIZ/TV/9805/28/hartman.obit/phil.hartman.43.3.8.mov."),
            ("_+&_h_*dddd_/ WHERE _*dddd_/_: IS A #A 6#D DIGIT SEQU;E", "&Hdddd where dddd is a 1 to 4 digit sequence"),
        ])
        try assertUnchanged([("H1D TO _+www.castles-of-britain.com_:4", "head to www.castles-of-britain.com.")])
        let marked = [
            ("7_+info@aph.org_:7", "(info@aph.org)"), ("8_+www.loc.gov/nls_:40", #""www.loc.gov/nls.""#),
            ("_+a_@b_[c_\\d_]e_^f__g_:", "a`b{c|d}e~f_g"), ("_+do _0 x _;_:", "do 0 x ;"), ("_+a.b_:--_+c.d_:", "a.b -- c.d"),
            ("_+_>abc def_:", "ABC def"), ("_+a__:b_:", "a_:b"),
        ]
        for table in [contracted, uncontracted] {
            XCTAssertEqual(try readings(marked.map(\.0), table).map(\.text), marked.map(\.1), table)
        }
    }

    /// BANA's Computer Braille Code (2000), examples 3.6.1, 3.6.2, 3.6.4, 11.2.2
    /// and 10.1.1. The caps lock and emphasis signs can open the passage themselves.
    func testComputerBrailleCanBeginWithCapitalsOrEmphasis() throws {
        let samples = [
            ("_>ACCOUNTS_:1", "ACCOUNTS,"), ("_>ROM TO _>RAM_:4", "ROM to RAM."),
            ("_>ADD _>SALES-AMT _>TO _>TOTAL-AREA_:4", "ADD SALES-AMT TO TOTAL-AREA."),
            ("IS _>ROGERJ_<@EAST.CNIB.CA_:4", "is ROGERJ@east.cnib.ca."),
            ("_*CHKDSK A:*.* /V_/_:", "chkdsk a:*.* /v"),
            // Lock survives a continued line (§4.3). A shifted underscore
            // before a colon is text, so the capitals continue through it.
            ("_>ABC_& DEF TO _>YZ_:", "ABCDEF to YZ"), ("_>FOO__:BAR_:", "FOO_:BAR"),
        ]
        try assertFixed(samples)
        try assertReads(samples, uncontracted)
    }

    /// BANA examples 13.1.2, 13.2.1 and 16.1.1. One end sign closes a picture,
    /// another the passage. A key has a label, other pictures have the transcriber's letters.
    func testComputerBrailleReadsTheLabelOnAKey() throws {
        let samples = [
            ("_$CL_:_:", "cl"), (",HIT _$K_>ENTER_:_: KEY4", "Hit ENTER key."),
            ("_+GET SANDY,D2 _$K_RETURN_:_:4", "get sandy,d2 Return."),
        ]
        try assertFixed(samples)
        try assertReads(samples, uncontracted)
    }

    /// ⠸⠬ begins computer braille only where ⠸⠱ ends it before another begins: else a
    /// missing sign would turn the rest of a paragraph into braille ASCII. Nor does it in a
    /// list of special symbols, where a blank follows it or stands before ⠸⠱, nor before
    /// "whose", the same two cells.
    func testComputerBrailleWithoutItsEndIsNoComputerBraille() throws {
        let withoutEnd = ["_+a.b ! BOY", "_+a.b ! BOY _+", "! BOY_: _+a.b", "_+a.b ! BOY _: HAT"]
        let listOfSigns = ["_+ 2G9 ,-PUT] ,BRL ,CODE _: 5D", "_+1 : 2G9S1 & _: 5D"]
        // An emphasis sign must have its end and a shape must have both.
        let incomplete = ["_>ABC ! BOY", "_>ROM ! BOY _: HAT", "_*CHKDSK_:", ",HIT _$K_>ENTER_: KEY4"]
        let samples = withoutEnd + listOfSigns + incomplete
        let readingsWithFixes = try readings(samples, contracted)
        let byLiblouis = try readings(samples, contracted, liblouisAlone: true)
        for (sample, (reading, unchanged)) in zip(samples, zip(readingsWithFixes, byLiblouis)) {
            XCTAssertEqual(reading.text, unchanged.text, sample)
        }
        XCTAssertTrue(try read("_+a.b ! BOY _+c.d_:4", contracted).text.hasSuffix("the boy c.d."))
    }

    /// Web and mail addresses, and names of files, that TextMouth's own export
    /// writes in computer braille come back as they were.
    func testAddressesComeBackAsTheyWereWritten() throws {
        let prints = [
            "Visit www.iceb.org today.", "See http://www.gutenberg.org/ebooks/84 for more.", "Write to info@aph.org or call.",
            "www.loc.gov/nls", "https://en.wikipedia.org/wiki/Braille", #"C:\Files\new.txt"#, "(www.a-b.org/x_y/~z?q=1&r=20%)",
        ]
        for table in [contracted, uncontracted] { try assertComeBack(prints, table, alone: false) }
    }

    /// "ing" (⠬) before a hyphen (⠤) read "±" with the table; it reads "ing".
    func testIngBeforeAHyphenIsNotPlusMinus() throws {
        try assertFixed([("MOV+-IN", "moving-in"), ("SMIL+-", "smiling-"), ("-+-\\T", "coming-out")])
        try assertUnchanged([("MOV+", "moving"), ("MOV+ IN", "moving in")])
    }

    // MARK: - Marks between letters

    /// A full stop (⠲) between letters read "dd" in contracted EBAE. It is one in
    /// initials, before a capital sign or an apostrophe, which "dd" is never beside
    /// (Instruction Manual for Braille Transcribing, 2009, 8.2a), after a letter
    /// sign, and after consonants alone.
    func testAFullStopBetweenLettersIsNotDD() throws {
        try assertFixed([
            ("P4B4U4H4", "p.b.u.h."), (",L4,A4", "L.A."), ("E4G41", "e.g.,"), ("#AJ3CJ A4M4", "10:30 a.m."), (",E4G41 NO", "E.g., no"),
            ("A4S4A4P4", "a.s.a.p."), ("P4O4S4", "p.o.s."), (",PH4,D4", "Ph.D."), (",B4,SC4", "B.Sc."), (",J4,P4,MORGAN", "J.P.Morgan"),
            (",M4,P4'S", "M.P.'s"), ("#BG SQ4FT4", "27 sq.ft."), ("#G;A4M4", "7a.m."), ("A4M4-P4M4", "a.m.-p.m."), ("7,U4,S4,A47", "(U.S.A.)"),
        ])
        // liblouis reads it right between a contraction and a capital "com" or "con".
        try assertUnchanged([(",(F]4,-M&", "Offer.Command"), (",LI/4,3T5TS", "List.Contents")])
    }

    /// Words with "dd" between letters are not initials, also when one letter
    /// and a full stop follow it: "against all odds." had read "o. s.".
    func testDDInsideWordsStays() throws {
        try assertUnchanged([
            ("A4RESS", "address"), (",A4Y", "Addy"), ("LA4ER", "ladder"), ("AG/ ALL O4S4", "against all odds."), (",HE A4S4", "He adds."),
            ("AN E4Y4", "an eddy."), ("8,E4Y40", "\"Eddy.\""), (",E4A4", "Edda."), (",I4O4", "Iddo."), ("KI4O4", "kiddo."), ("O4;S4", "oddness."),
            ("W94OG", "winddog"),
        ])
    }

    /// The other marks between letters are the signs for "ea", "bb", "cc",
    /// and "ff" in contracted EBAE, but for a word with a letter sign, where
    /// nothing is contracted: "x,y" had read "xeaity".
    func testMarksAfterALetterSignAreMarks() throws {
        try assertFixed([(";X1;Y", "x,y"), (";X3;Y", "x:y"), (";A6;B", "a!b")])
        try assertUnchanged([("T1SE", "tease"), ("RU2+", "rubbing"), ("O3UPY", "occupy"), ("PU6Y", "puffy"), ("/I6;S", "stiffness")])
        // The "st" of an ordinal and liblouis's "ff" are contractions after one.
        try assertUnchanged([("#BA;/4--! S", "21st. -- the so"), (";,U@+,,F6D1", "U+FFFD,")])
    }

    /// "¾" in Nemeth code, as liblouis writes it and TextMouth 0.6.12 did: its ⠒ and ⠲ are digits, not a colon
    /// and a full stop, "th:st.".
    func testNemethFractionsAreNoMarks() throws {
        let fractions = [("A ?3/4# MILE", "a ¾ mile"), ("#C?3/4#", "3¾"), ("7?3/4#7", "(¾)"), ("?1/4#4", "¼."), ("#B?1/2#1 S", "2½, so")]
        XCTAssertEqual(try readings(fractions.map(\.0), contracted).map(\.text), fractions.map(\.1))
    }

    /// Uncontracted EBAE has no "ea" or "gg", and every number has its sign, so
    /// a mark between letters is always the mark (EBAE, Rule I). liblouis read
    /// the lowered digit there: "a4m.", "word7s)", "yes1no".
    func testMarksBetweenLettersInUncontractedBraille() throws {
        let samples = [
            ("A4M4", "a.m."), (",U4,S4", "U.S."), (",J4,K4 ,ROWLING", "J.K. Rowling"), (",PH4,D4'S", "Ph.D.'s"), ("#E;A4M4", "5a.m."),
            ("YES1NO", "yes,no"), (";X2;Y", "x;y"), ("X3Y", "x:y"), ("NO6YES", "no!yes"), ("WHAT8HE", "what?he"), ("WHAT68NO", "what!?no"),
            ("WORD7S7", "word(s)"), ("U7NI7FORM", "u(ni)form"), ("7UN7HAPPY", "(un)happy"), ("7OLD WORD7S77", "(old word(s))"),
            ("7OLD WORD7--OLD", "(old word) -- old"), ("7OLD WORD7_/OLD", "(old word)/old"), ("WORD7S7-OLD", "word(s)-old"),
        ]
        XCTAssertEqual(try readings(samples.map(\.0), uncontracted).map(\.text), samples.map(\.1))
        let byLiblouis = try readings(samples.map(\.0), uncontracted, liblouisAlone: true).map(\.text)
        for ((braille, print), reading) in zip(samples, byLiblouis) where !braille.contains(" ") {
            XCTAssertNotEqual(reading, print, "liblouis alone: \(braille)")
        }
        // "½" stays as liblouis reads it: its cells look like marks after the "th" ⠹.
        let others = ["?1/2#1--THE", "7?1/2#7@1", "87?1/2#7--THE"]
        XCTAssertEqual(try readings(others, uncontracted).map(\.text), try readings(others, uncontracted, liblouisAlone: true).map(\.text))
    }

    /// ⠶ between letters is "gg" in contracted EBAE, and a bracket where the
    /// word has one more to close than earlier words opened: "u(ni)form", as
    /// EBAE itself writes it (Rule I.3.a), had read "uggniggform".
    func testBracketsAmongLettersAreNotGG() throws {
        try assertFixed([
            ("U7NI7=M", "u(ni)form"), ("CEM757T", "cem(en)t"), ("DECI7SION7", "deci(sion)"), ("! LR7S7 9", "the letter(s) in"),
            ("7! LR7S77", "(the letter(s))"), ("7! 5D7 ! LR7S71", "(the end) the letter(s),"), ("^W7S7-LI/", "word(s)-list"),
            ("LU7AGE7S7", "luggage(s)"), ("797JURY", "(in)jury"), (",7! LR7S77'", "[the letter(s)]"), ("7! LR7S7 & X7", "(the letter(s) and it)"),
            ("7! U7NI7=M7", "(the u(ni)form)"), ("7UN7HAPPY", "(un)happy"), ("7UN7HAPPY ,7SIC7'", "(un)happy [sic]"),
            ("7X 7N X7 LR7S77", "(it (not it) letter(s))"),
            ("WI7LE-WA7LE7S7", "wiggle-waggle(s)"), ("7! LR7S7-TYPE7", "(the letter(s)-type)"), ("SK7I4+L7;Y", "sk(iddingl)y"),
            // "gg" never touches a hyphen.
            ("7PRE-7W>", "(pre-)war"), ("A 7RE-7R1D+", "a (re-)reading"), ("7! PRE-7W>", "(the pre-)war"), ("CAT-7DOG7", "cat-(dog)"),
            ("CAT-7DOG & X7", "cat-(dog and it)"), ("7! CAT-7DOG77", "(the cat-(dog))"), ("PRO-7ANTI-7SLAV]Y", "pro-(anti-)slavery"),
            ("-7E7S", "-(e)s"),
        ])
        try assertUnchanged([
            ("7TWO E7S7", "(two eggs)"), ("7E7S7", "(eggs)"), (",7TWO E7S7'", "[two eggs]"), ("7SEE ! E7S & ! BI7] E7S7", "(see the eggs and the bigger eggs)"),
            ("WI7LE-WA7LE", "wiggle-waggle"), ("7? 7 E7S7", "(this were eggs)"), ("E7S1 7LU7AGE & S7", "eggs, (luggage and so)"),
            ("7TWO E7S7 & 7HAM7", "(two eggs) and (ham)"), ("7E7S & HAM7", "(eggs and ham)"), ("7E7S 7N HAM7 & A7", "(eggs (not ham) and a)"),
            ("7PRE-7 W>", "(pre-) war"), ("CAT--7DOG7", "cat -- (dog)"), ("7E7S-&-HAM7", "(eggs-and-ham)"), ("7WI7LE-WA7LE7", "(wiggle-waggle)"),
            // liblouis writes ⠈ before a mark that it takes for a word.
            ("7?1/2#7@1", "(½),"), ("7?1/2#7@1--! S", "(½), -- the so"),
        ])
        let afterHyphens = ["(pre-)war", "a (re-)reading", "(the pre-)war", "cat-(dog)", "pro-(anti-)slavery", "-(e)s"]
        XCTAssertEqual(try readings(try written(afterHyphens, uncontracted), uncontracted).map(\.text), afterHyphens)
    }

    /// liblouis has a brace of its own in the two cells of ");" and of "(be",
    /// "the country} and" and "}can it". It stays where one was opened.
    func testABracketWithASemicolonOrBeAfterItIsNoBrace() throws {
        try assertFixed([
            ("! C.TRY72 &", "the country); and"), ("7#A72", "(1);"), ("7A72", "(a);"), ("8,YES 7N[720", "\"Yes (now);\""), ("7YES72--&", "(yes); -- and"),
            ("72C X", "(because it"), ("72F7", "(before)"), ("72H1", "(behind,"), ("72L4", "(below."), ("72N X", "(beneath it"), ("72S X", "(beside it"),
            ("72SS", "(besides"), ("872T !M70", "\"(between them)\""), ("72Y7", "(beyond)"), ("72G9N+7", "(beginning)"), ("72LOV$", "(beloved"),
            ("72FUDDL$", "(befuddled"), ("72FH&", "(beforehand"), ("72F-MADE", "(before-made"), ("YES--72C X", "yes -- (because it"),
            (";7X72 & 7YES72", "{it} and (yes);"),
        ])
        for (braille, print) in [("THE COUNTRY72 AND", "the country); and"), ("7YES72 7NO72", "(yes); (no);")] {
            XCTAssertEqual(try read(braille, uncontracted).text, print)
            XCTAssertNotEqual(try read(braille, uncontracted, liblouisAlone: true).text, print, "liblouis alone: \(braille)")
        }
        try assertUnchanged([
            (";7A72", "{a}"), ("7,2F7", "(Before)"), ("2F1", "before,"), ("7BE X", "(be it"), (",72F X7'", "[before it]"), (",7YES7'2", "[yes];"),
            ("@72", "}"), ("@8@72@4", "\"}."),
        ])
    }

    /// "com" (⠤) only begins a word, so ⠤ after a mark inside one is a hyphen;
    /// after the mark that opens a word it is "com".
    func testAHyphenAfterAMarkIsNotCom() throws {
        try assertFixed([
            ("7^W7-^W", "(word)-word"), ("7! ^W7-^W", "(the word)-word"), ("7UN7-HAPPY", "(un)-happy"), ("7YES7-9", "(yes)-in"),
            ("8YES0-MAN", "\"yes\"-man"), ("8YES60-MAN", "\"yes!\"-man"), ("7YES76-MAN", "(yes)!-man"),
            ("#CJ4A4-F4", "30.a.-f."), ("BOYS'-CLUB", "boys'-club"), ("WORD70-0", "word)\"-\""),
        ])
        try assertUnchanged([("7-PLETE7", "(complete)"), ("8,-E1", "\"Come,"), ("^W--^W", "word -- word"), ("7^W7--^W", "(word) -- word")])
        // "to", "into", and "by" joined to the word, and to each other, are no marks (8.1).
        try assertUnchanged([
            ("6-E", "to come"), ("6-PLETE4", "to complete."), ("8,6-PREH5D", "\"To comprehend"), ("96-PANY", "into company"),
            ("0-=T", "by comfort"), ("X--6-E", "it -- to come"), ("/OP 06-P>E", "stop by to compare"), ("096-PANY", "by into company"),
        ])
    }

    /// After a word's letters the marks alone are cells of TextMouth's own, and the hyphen
    /// after them stays ⠤: liblouis reads a short word before them as a word then, as it
    /// does before a blank. With a cell of its own for the hyphen too it read ""x"-girl".
    func testAShortWordBeforeAMarkAndAHyphenIsAWord() throws {
        try assertFixed([
            ("! 8X0-GIRL", "the \"it\"-girl"), ("8S0-CALL$", "\"so\"-called"), ("7AF7-!", "(after)-the"), ("8D40-GO", "\"do.\"-go"),
            ("78X607-MAN", "(\"it!\")-man"),
            // Letters with a full stop are initials there.
            (",J4-,P4 ,S>TRE", "J.-P. Sartre"), ("A4-B4", "a.-b."), (",N4-,Y4 ,TIMES", "N.-Y. Times"),
        ])
    }

    /// The signs of money alone have dot 4 before them (the manual, 13.1b and
    /// 13.1e); liblouis read "the £" as "the `like". Beside a letter ⠈ is that
    /// letter's accent.
    func testSignsOfMoneyAlone() throws {
        for table in [contracted, uncontracted] {
            let samples = [
                ("@L", "£"), ("7@L7", "(£)"), ("@L'S", "£'s"), ("@L1", "£,"), (",,US@L", "US£"), (",,US@4", "US$"), ("@Y", "¥"), ("8@C0", "\"¢\""),
                ("CAF@E", "cafè"), ("@A LA", "à la"), (",@C", "ç"),
            ]
            XCTAssertEqual(try readings(samples.map(\.0), table).map(\.text), samples.map(\.1), table)
        }
        XCTAssertEqual(try read(",! ,,US@4 &! @L FELL", contracted).text, "The US$ and the £ fell")
        XCTAssertEqual(try read(",PAWE@L", contracted).text, try read(",PAWE@L", contracted, liblouisAlone: true).text)
    }

    // MARK: - Still and St.

    /// ⠌⠲ read "St." always. It reads "Still." unless a capital sign and a
    /// capitalized word make it "St.".
    func testStillIsNotAlwaysSt() throws {
        try assertFixed([(",/4", "Still."), ("/4", "still."), (",/4 ,/4", "St. Still.")])
        try assertUnchanged([(",/4 ,P", "St. People")])
    }

    /// "Main St." at the end of a record stays "St." (cells liblouis wrote for
    /// the print), and "Still." after a sentence's end or alone reads "Still.".
    func testStAtTheEndOfARecordStaysSt() throws {
        try assertUnchanged([(",ma9 ,/4", "Main St."), ("a ,ma9 ,/4 &", "a Main St. and")])
        try assertFixed([(",d\"o4 ,/4", "Done. Still."), (",/4", "Still.")])
    }

    // MARK: - Before inside a word

    /// ⠆⠋ inside a word read "before"; it reads "bef", except in the compounds of
    /// "before", also after a hyphen and a joined "to". "befriend" has a shortform in it.
    func testBeforeInsideAWordIsBef() throws {
        try assertFixed([
            ("2FU4LED", "befuddled"), ("2FELL", "befell"), (",2FELL", "Befell"), ("2F1!R", "befeather"), ("#E-2FALL", "5-befall"),
            ("62FALL", "to befall"), ("0,2FELL", "by Befell"), ("W5T--962FALL", "went -- into befall"),
            (",,6,,2FALL ,,X", "TO BEFALL IT"), ("2FR$ !M", "befriended them"), ("62FR ME", "to befriend me"), ("2FRI5D", "befriend"),
            ("2F+]", "befinger"), ("2FR+E", "befringe"), ("2FR+", "befriending"), ("2F\"\\", "befought"),
        ])
        try assertUnchanged([("2F", "before"), ("2F1", "before,"), ("2FH&", "beforehand"), ("2FTIME", "beforetime"), ("2FM5;N$", "beforementioned"),
                           // The cells liblouis wrote for "beforehand", "beforetime", and "beforetimes".
                           ("2fh&", "beforehand"), ("2f\"t", "beforetime"), ("2f\"ts", "beforetimes")])
    }

    /// ⠆⠎ at a word's start read "beside", so "besieged" came back "besideieged"
    /// (DR12). "besides" ⠆⠎⠎ is a shortform of its own.
    func testBesideInsideAWordIsBes() throws {
        try assertFixed([
            ("2SIEG$ !M", "besieged them"), ("2SET", "beset"), (",2SPOKE1", "Bespoke,"), ("7UN-2SET7", "(un-beset)"), ("72SET7", "(beset)"), ("2F72", "before);"),
            ("7IN OR 2S7-! ROAD", "(in or beside)-the road"),
        ])
        try assertUnchanged([("2S", "beside"), ("2S1", "beside,"), ("2SS", "besides"), (",2SS1", "Besides,"), ("2S-! ROAD", "beside-the road")])
    }

    // MARK: - Contractions before an apostrophe

    /// The contractions that stand before an apostrophe (the NLS manual, 4.2a, 5.2a, and
    /// 11) read as their letters, "fr's" (DR12). A letter that means a letter has a
    /// letter sign (12.1d), so "p's" stays "p's" after one.
    func testAContractionBeforeAnApostropheIsItsWord() throws {
        try assertFixed([
            ("HER FR'S C>", "her friend's car"), (",P'S ,*OICE", "People's Choice"), ("A *'S PLAY1", "a child's play,"), ("*N'S", "children's"),
            ("TD'S NEWS4", "today's news."), ("8TM'S0", "\"tomorrow's\""), (",W'S HAT", "Will's hat"), ("T'LL D", "that'll do"), ("T'D 2 GD", "that'd be good"),
            ("NEI'S & EI'S", "neither's and either's"), ("Y M/N'T G", "you mustn't go"), ("*'S-PLAY", "child's-play"),
            ("N--8,FR'S C>0", "not -- \"Friend's car\""), ("P'VE D", "people've do"), ("P'RE", "people're"),
            (",HE M/'VE G\"O4", "He must've gone."), ("8,,M/',,VE0", "\"MUST'VE\""), ("S'S ,I C SEE", "so's I can see"), (",?'LL D4", "This'll do."),
            (",:'LL X 2", "Which'll it be"),
        ])
        try assertUnchanged([
            (";P'S & ;Q'S", "p's and q's"), ("C'S & ;S'S", "c's and s's"), ("9*'S", "inch's"), ("X'S T'S", "it's that's"), ("C'T", "can't"), ("LR'S", "letter's"), ("T'O!R", "t'other"), ("_W'S", "world's"), ("P'RAPS", "p'raps"),
            (";K,W'H", "kW'h"),
            // Chinese and other names have an apostrophe with no English ending after it.
            (",*'AN", "Ch'an"), ("8,*'UN04", "\"Ch'un\"."), (",T'AI *I", "T'ai chi"),
        ])
        // Grade 3 has other words in these letters, and no letter sign.
        for braille in ["/'S A4M4", ",,K+',S", "V4 IY"] {
            XCTAssertEqual(try read(braille, "en-g3.ctb"), try read(braille, "en-g3.ctb", liblouisAlone: true), braille)
        }
    }

    /// liblouis writes a capital sign after the apostrophe of a word in capitals, where
    /// the manual has none (3.2a), and read the ending after it as a word: "KING'S" came
    /// back "KING'So", so in every book that TextMouth exported (DR12).
    func testCapitalsAfterAnApostropheAreLetters() throws {
        try assertFixed([
            (",,K+',S ,,H1D", "KING'S HEAD"), ("8,,DON',T0", "\"DON'T\""), (",I',M", "I'M"), (",,%E',,LL G", "SHE'LL go"), (",,X',S", "IT'S"),
            (",,Y',,RE", "YOU'RE"), (",,P',S1", "PEOPLE'S,"), (",O',,NEIL',S", "O'NEIL'S"),
            // The two letters "ch" are no word sign. They leave the
            // capitals before the dash alone.
            (",,DON'T--CH", "DON'T -- ch"), (",,I'M--CH", "I'M -- ch"), ("O',T--CH", "o'T -- ch"),
            // The final letter of the capital word needs a letter sign,
            // but the word across the dash must still be a word.
            (",,MORE'S--*N", "MORE'S -- children"), (",,I'M--*", "I'M -- child"),
            (",,DON'T--/", "DON'T -- still"), (",,DON'T--%", "DON'T -- shall"), (",,DON'T--:", "DON'T -- which"),
            (",,DON'T--*4", "DON'T -- ch."),
            // A letter sign would reach over the dash, to the "It" after it.
            (",,DON',T--,X IS", "DON't -- It is"),
        ])
        try assertUnchanged([(",,X'S", "IT'S"), (",O',BRI5", "O'Brien"), (",D',>TAGNAN", "D'Artagnan"), (",,TV,''S", "TV's")])
        // ⠠⠄ is no apostrophe: a transcriber's note begins with it.
        try assertUnchanged([(",',N ALL,'", "Not all"), (",',X IS", "It is")])
    }

    /// "The double capital sign ... indicates that all of the letters of the word, hyphenated compound word, or letter-group
    /// are capitalized. It should not be repeated after the hyphen or apostrophe" (Rule II.9.b), and liblouis read the
    /// rule's own "SELF-MADE" as "SELF-made" (B219). Another capital sign or ⠠⠄ ends it.
    func testCapitalsHoldOverHyphensAndApostrophes() throws {
        try assertFixed([
            // Rule II.9.b, and the manual, 3.2a and 13.2a.
            (",A ,,SELF-MADE ,,MAN", "A SELF-MADE MAN"), (",,O'3NOR", "O'CONNOR"), (",,AAIB-AAWB", "AAIB-AAWB"), (",MC,,GRAW-HILL", "McGRAW-HILL"),
            (",,AFL-CIO", "AFL-CIO"), (",,O'NEIL'S ,,PUB", "O'NEIL'S PUB"),
            (",,DON'T", "DON'T"), (";,,X-RAY", "X-RAY"), (",,S-S", "SO-SO"),
        ])
        try assertUnchanged([
            (",,NYU-,ALBANY", "NYU-Albany"), (",,PLAN-;,B", "PLAN-B"), (",,BBC,'-FUND$", "BBC-funded"), (",,U,'-L$", "US-led"), (",,Y'RE", "YOU'RE"),
        ])
    }

    /// An ending in lowercase has no sign of its own, "OK'd" and "GI's" (the manual, 15.8b), and so the same cells as one in
    /// capitals: it is one beside words in lowercase, unless the word has a contraction, as no letter-group has.
    func testAnEndingAfterCapitalsIsReadByWhatStandsAroundIt() throws {
        try assertReads([
            (",HE ,,OK'D ! ,,GI'S HAT", "He OK'd the GI's hat"), ("! ,,BBC'S ,,CEO", "the BBC's CEO"), ("! ,,AFL-CIO'S PLAN", "the AFL-CIO's plan"),
            (",,! ,,BBC'S ,,CEO", "THE BBC'S CEO"), (",,MAN'S ,,_W", "MAN'S WORLD"), ("! ,,K+'S HAT", "the KING'S hat"),
        ], contracted)
        try assertReads([(",,KING'S ,,CROSS", "KING'S CROSS"), ("THE ,,GI'S HAT", "the GI's hat")], uncontracted)
    }

    /// A letter between two apostrophes is a letter, "rock 'n' roll" (the manual, 3.2), where liblouis read a word.
    func testALetterBetweenApostrophesIsALetter() throws {
        try assertFixed([("ROCK 'N' ROLL", "rock 'n' roll"), ("BR1D 'N' BUTT],", "bread 'n' butter")])
        try assertUnchanged([("ROCK ';N' ROLL", "rock 'n' roll"), ("N '", "not '")])
    }

    /// So is one beside an apostrophe: "Did 'e 'n' Ma get t' it?" (Rule II.12.b(4)'s own; XI.36.b), where liblouis read "'every" and
    /// "that'", and "O' course". The apostrophe may end a quotation in what TextMouth 0.6.12 exported, unless a ⠴⠄ ends it.
    func testALetterBesideAnApostropheIsALetter() throws {
        try assertFixed([
            (",DID 'E 'N' ,MA GET T' X8", "Did 'e 'n' Ma get t' it?"), ("9 T' MILL", "in t' mill"), ("6T' MILL", "to t' mill"), ("MAN O' W>", "man o' war"),
            ("I' ! H\\SE", "i' the house"), (",8O' C\\RSE10' HE SD", "'o' course,' he said"), (",8,9 T' MILL10' HE SD", "'In t' mill,' he said"),
            (",8,YES10' HE SD4 ,T' MILL", "'Yes,' he said. T' mill"), ("CAPT'N1 &", "capt'n, and"), ("! G5'L'M'N4", "the gen'l'm'n."),
            ("?'N IS", "this'n is"), ("YR'N1 &", "your'n, and"), ("CAPT'N--HE", "capt'n -- he"), (",SH6--D' Y", "Sh! -- d' you"),
            ("MOV+--8,G5'L'M'N1", "moving -- \"Gen'l'm'n,"), ("Y'R 9", "y'r in"), (",W'Y1 &", "W'y, and"),
        ])
        try assertUnchanged([
            ("',LET ME HAVE X' HE SD", "'Let me have it' he said"), ("_H' &", "had' and"), ("9 O'C1 S", "in o'clock, so"), ("Y'D & C'T", "you'd and can't"),
            // As TextMouth 0.6.12 wrote them.
            ("D'Y \"K", "d'you know"), ("CUR'U", "cur'us"),
        ])
        XCTAssertEqual(try read(",8LET ME HAVE X' HE SD", contracted).text, "'let me have it' he said")
        XCTAssertEqual(try read("F.D ,8X' ADVISABLE", contracted).text, "found 'it' advisable")
        // ⠠⠦ opens a word as ⠦ does: an initial, and a numeral.
        try assertFixed([(",8,J4 ,SMI? SD", "'J. Smith said"), (",8,MR4 ,J4 ,SMI?1 SIR", "'Mr. J. Smith, sir")])
        try assertUnchanged([(",84 ,!", "His. The")])
    }

    /// 's after a mark is the ending, where liblouis read the word "so", and "egg's" has no bracket.
    func testAnEndingAfterAMarkAndAfterDoubleG() throws {
        try assertFixed([
            ("! A4M4'S TRA9", "the a.m.'s train"), ("7,,UK7'S PLAN", "(UK)'s plan"), ("! E7'S %ELL", "the egg's shell"), (",GRE7'S CAT", "Gregg's cat"),
        ])
        try assertUnchanged([(",,ID,'S", "IDs"), ("! HAT'S BR9K", "the hat's brink")])
    }

    // MARK: - Stammers

    /// A stammer, a hesitation, and a spelled word have no letter signs (Rule II.13; the manual, 12.5), and liblouis read their
    /// letters as words: "w-will" as "will-will" (B219).
    func testStammeredAndSpelledWordsAreReadAsLetters() throws {
        try assertFixed([
            ("W-WILL Y", "w-will you"), ("8,W-WHAT IS X80", "\"W-what is it?\""), ("G-GO", "g-go"), ("S-S-S-SUP]", "s-s-s-super"), ("?-?ESE", "th-these"),
            (",?-?E \"W", "Th-the work"), (":-:]E", "wh-where"), ("/-/-/OP", "st-st-stop"), ("C-CD", "c-could"), ("Y-Y\\'RE", "y-you're"),
            ("S--W-WILL", "so -- w-will"), (",8N-NOT0'", "'n-not'"), ("7D-DO7", "(d-do)"), ("WE-E-EK", "we-e-ek"), ("BR-R-R", "br-r-r"), ("%-H-H6", "sh-h-h!"),
            (",S-,T-,O-,P", "S-T-O-P"), ("C-H-E-E-S-E", "c-h-e-e-s-e"), ("A-B-C", "a-b-c"), ("0A-B-C", "by a-b-c"),
            // Without a vowel too: "T-H-G" is Rule II.13.b's own.
            (",T-,H-,G", "T-H-G"), (",N-,B-,C NEWS", "N-B-C news"), (",H-M-M1", "H-m-m,"), ("R-S-V-P", "r-s-v-p"), ("/-/ILL", "st-still"),
            // The letters of a short form, which a word with a vowel goes on with: liblouis read "blind-blood" and "friend-from" (B338).
            ("BL-BLOOD", "bl-blood"), ("8,BL-BL-BLUE1", "\"Bl-bl-blue,"), ("FR-FROM", "fr-from"), (",8FR-FROM0'", "'fr-from'"), (",,BL-,,BLOOD", "BL-BLOOD"),
        ])
        // Compounds of words, and letters with their letter signs.
        try assertUnchanged([
            ("S-S", "so-so"), ("G-GETT]", "go-getter"), ("P-PL1S]", "people-pleaser"), ("D-X-YRF", "do-it-yourself"), ("Z-Y-L-X", "as-you-like-it"),
            ("_W-WIDE WEB", "world-wide web"), ("_M-M9D$ M5", "many-minded men"), ("H-HIS-C>CASE", "have-his-carcase"),
            ("J-L-T", "just-like-that"), (",W-,I-D", "Will-I-do"),
            ("/-/&+", "still-standing"), ("TAKEN-F-FILES", "taken-from-files"), (";X-RAY", "x-ray"), ("N-?ELESS", "not-theless"),
            // Short forms beside each other, and inside a compound.
            ("FR-FRLY", "friend-friendly"), ("HM-HMF", "him-himself"), ("FR-F-HELL", "friend-from-hell"),
        ])
    }

    /// A stammer in italics is italic, also at the beginning of a quotation. The cells of its letters are TextMouth's own, and the
    /// sign for italics before them was read as none (B338).
    func testAnItalicStammerIsItalic() throws {
        let samples: [(braille: String, print: String, italic: String)] = [
            (".W-WILL Y", "w-will you", "w-will"), (".BL-BLOOD &", "bl-blood and", "bl-blood"), (",8.C-CD Y0'", "'c-could you'", "c-could"),
        ]
        for (sample, reading) in zip(samples, try readings(samples.map(\.braille), contracted)) {
            XCTAssertEqual(reading.text, sample.print, sample.braille)
            let italic = zip(reading.text.unicodeScalars, reading.emphasis).filter { $0.1 == .italic }.map(\.0)
            XCTAssertEqual(String(String.UnicodeScalarView(italic)), sample.italic, sample.braille)
        }
    }

    /// Older exports wrote only three cells for the double dash. The
    /// third cannot be "com" (EBAE XIII §44). The letter after it has
    /// its own sign even when it looks like the ending "tion".
    func testALetterAfterAShortenedDoubleDash() throws {
        try assertFixed([(";D---;D", "d --  -- d"), (";D---;N4", "d --  -- n.")])
        try assertUnchanged([(";D----;D", "d --  -- d"), (";D--;D", "d -- d")])
    }

    /// A letter sign holds up to a hyphen or a dash with a word after it (British 5.6.7), for letters that go on there have a sign of
    /// their own (Rule II.12.a(4)). liblouis took it on to the blank: "vitamin C -- t is" (B338).
    func testALetterSignEndsBeforeTheNextWord() throws {
        try assertFixed([
            (";X-B", "x-but"), (";,AL-AL", "Al-also"), (";AL-ALW", "al-always"), ("VITAM9 ;,C--T IS", "vitamin C -- that is"),
            ("HA';AF--B N", "ha'af -- but not"), (",8;,AL0'--T IS", "'Al' -- that is"), ("8;,AL10--B M", "\"Al,\" -- but more"),
            (",,*APT] ;,V--,,:", "CHAPTER V -- WHICH"), (";,N--N S", "N -- not so"), ("'N--;N--N A", "'n -- n -- not a"),
            (";,W--,W Y", "W -- Will you"), (",MR4 ;,C--,T M", "Mr. C -- That more"),
            // An apostrophe among the letters parts them from no dash (B334).
            (";Y'LL--B N", "y'll -- but not"), (";,,Y'LL--,,B ,,N", "Y'LL -- BUT NOT"), (",,HA';AF--,,B", "HA'AF -- BUT"), ("! ;P'S--T", "the p's -- that"),
        ])
        // Letters drawn out have no sign of their own (Rule II.13.b), and TextMouth signs capitals after a hyphen. ⠰ begins "-tion" too.
        try assertUnchanged([
            // An older export without a terminator before the lowercase s.
            (",,BBC'S--A", "BBC's -- a"),
            ("WE-;L-L", "we-l-l"), ("SU-;U-*", "su-u-ch"), ("FR5-;N-*", "fren-n-ch"), (";,V-,X", "V-X"), (";,X--;Y", "X -- y"), ("M5;N--AT", "mention -- at"),
            // liblouis writes a letter with a full stop without the sign (Rule II.12.b(1)).
            ("! ;X-Y4", "the x-y."), (";,A-B4", "A-b."), (";,F--,J4", "F -- J."), ("8;,L--,Z40", "\"L -- Z.\""),
            // The hyphen that begins a word is "com".
            ("-;TS--& M", "comments -- and more"), ("8,-;T-B", "\"Comment-but"), (",,-;TATOR--,,&", "COMMENTATOR -- AND"), ("-;Y--N", "comity -- not"),
        ])
    }

    /// A letter sign before the hyphen cannot make a letter of the
    /// word after the dash, even when the second part has a capital.
    func testALetterSignDoesNotReachPastACompoundAndADash() throws {
        try assertFixed([
            (";,X-,RAY--B", "X-Ray -- but"), (";,X-,RAY--,B", "X-Ray -- But"),
            (",BA';AL-,ZEBUB--T", "Ba'al-Zebub -- that"), (";,X-,,RAY,'S--*1", "X-RAYs -- child,"),
        ])
        try assertUnchanged([(";,X-,RAY--;B", "X-Ray -- b"), (";,X-,RAY--;,B", "X-Ray -- B"), (";,X-,RAY--,J4", "X-Ray -- J.")])
    }

    /// The gap that ends a letter sign is an eight-dot cell. If the
    /// record or table uses those dots itself, the reader cannot remove
    /// it again and liblouis would spell it out as "\\78/".
    func testDashGapsStayOutOfEightDotRecordsAndGradeThree() throws {
        let paragraphs = [";D----;D", ";,X-,RAY--B", "ME--HIS FR"]
        let eightDots = paragraphs.map { EmphasizedText(brailleCells($0 + " ") + "\u{28C2}\u{28C7}") }
        let print = try BrailleTranslator.translate(eightDots, table: contracted, direction: .brailleToPrint, workingIn: work)
        XCTAssertEqual(print.map(\.text), ["d --  -- d", "X-Ray -- b", "me - his friend"].map { $0 + " \\278/\\12378/" })
        let gradeThree = "en-g3.ctb"
        XCTAssertEqual(try readings(paragraphs, gradeThree), try readings(paragraphs, gradeThree, liblouisAlone: true))
    }

    /// The letter after an ampersand can have a letter sign. It ends
    /// before the dash. The same sign within "portion" means "tion".
    func testALetterSignAfterAnAmpersandEndsAtADash() throws {
        try assertFixed([(",A@&;,B--T", "A&B -- that"), (",A@&;,B--,X", "A&B -- It")])
        try assertUnchanged([(",A@&;,B--;T", "A&B -- t"), ("POR;N4--X", "portion. -- it")])
    }

    /// Keep the letter sign on an accented letter without carrying it
    /// through the next word. A spelling still reads letter by letter.
    func testAnAccentedLetterBeforeAHyphenKeepsTheNextWord() throws {
        try assertFixed([
            (";@C-L", "ç-like"), (";@C-*N", "ç-children"),
            ("_+.A'_:;@C-L", ".a'ç-like"),
        ])
        try assertUnchanged([(";@C-;L", "ç-l"), (";@C-L-L", "ç-l-l"), ("A-;@C-L", "a-ç-l")])
    }

    // MARK: - Ellipses

    /// The marks beside an ellipsis, which liblouis read as letters or as other marks (B219).
    func testMarksBesideAnEllipsis() throws {
        try assertFixed([
            ("YES '''8", "yes . . .?"), ("7'''7", "(. . .)"), (",8YES '''0'", "'yes . . .'"), (",8''' & S0'", "'. . . and so'"), ("'''70", ". . .)\""),
        ])
        try assertUnchanged([
            ("YES '''0", "yes . . .\""), ("8''' &", "\". . . and"), ("/OPP$4 ''' ,!N", "stopped. . . . Then"), (",7,FE$ '''7'", "[Feed . . .]"),
            ("[N '''4", "own . . .."), ("S'''", "so. . ."),
        ])
    }

    /// A mark of two words with no space between, and a full stop before capitals: "yesccno", "yes8no", and "disNET" (B219).
    func testAColonAndAQuestionMarkBetweenWords() throws {
        try assertFixed([
            ("YES3NO", "yes:no"), ("8YES3NO0", "\"yes:no\""), ("YES8,NO4", "yes?No."), ("DC3CR1TOR1", "dc:creator,"), ("4,,NET", ".NET"), ("74,,NET7", "(.NET)"),
            ("-4,,NET", "-.NET"), ("_/4,,NET", "/.NET"),
        ])
        try assertUnchanged([("A3\\NT", "account"), ("SO3]", "soccer"), ("SU3E/", "succest"), ("4COV]", "discover"), ("@4,,TMP", "$TMP")])
    }

    /// No capital sign comes after "com", so ⠤ before one is a hyphen: "-John Smith" under a quotation read "comJohn Smith" (B324).
    /// liblouis's own "-Come", with the sign for "com" after the hyphen, reads as before, and so does "BY COMPANY".
    func testAHyphenBeforeANameIsNotCom() throws {
        try assertFixed([
            ("-,JOHN ,SMI?", "-John Smith"), ("8,NO40 -,ANNE", "\"No.\" -Anne"), ("7-,,NASA7", "(-NASA)"), ("-,COME", "-Come"),
            (",,N[---,,JOHN", "NOW -- -JOHN"),
        ])
        try assertUnchanged([("-,-E", "-Come"), ("-MON", "common"), (",-PANY", "Company"), ("--,JOHN", " -- John"), (",,0-PANY", "BY COMPANY")])
    }

    // MARK: - Initials

    /// EBAE writes an initial without a letter sign (Rule II.12.b), so "M." and "More."
    /// are the same cells, and liblouis read the word (DR12): "to More. Waldman". What
    /// stands around it tells: a name or a word in lowercase after it, a comma, a number,
    /// or a sentence that has not ended.
    func testAnInitialIsNoWord() throws {
        try assertFixed([
            ("6,M4 ,WALDMAN", "to M. Waldman"), (",M4 ,KREMPE 0 A LL MAN", "M. Krempe was a little man"), ("8,J4 ,MORGAN CAME40", "\"J. Morgan came.\""),
            (",J4 ,R4 ,R4 ,TOLKI5", "J. R. R. Tolkien"), (",GEORGE ,W4 ,BU% WON", "George W. Bush won"), (",MR4 ,K4 SD", "Mr. K. said"), (",MR4 ,K4 0 9", "Mr. K. was in"),
            ("VITAM9 ,C4 ,! RE/", "vitamin C. The rest"), (",SMI?1 ,J41 &", "Smith, J., and"), (",SMI?1 ,J4 ,!", "Smith, J. The"),
            (",T4 ,S4 ,ELIOT WROTE", "T. S. Eliot wrote"), ("X 0 ,R4 ,WALTON", "it was R. Walton"),
            (",GEORGE ,W41 :O", "George W., who"), (",MR4 ,K4 ,HE SD", "Mr. K. He said"), ("8,J4 0 9", "\"J. was in"), (",ROME 6,C4 ,HE", "Rome to C. He"),
        ])
    }

    /// An outline's letter begins its paragraph, and an abbreviation stands before a
    /// number, after a bracket, or beside another one; "b. A tree" read "but. A tree".
    func testAnOutlinesLetterIsNoWord() throws {
        try assertFixed([
            ("B4 ,A TREE", "b. A tree"), ("C4 A TREE", "c. a tree"), ("SEE P4 #AB", "see p. 12"), ("7C4 #AHEJ7", "(c. 1850)"), ("CATS1 E4 G4 L[NS", "cats, e. g. lowns"),
            ("X 7C4 ,A7", "it (c. A)"),
        ])
    }

    /// A Roman numeral in capitals has no letter sign (VII.30), so "Chapter V" read
    /// "Chapter Very", and "Chapter X" "Chapter It" (DR12).
    func testARomanNumeralAfterAChapterIsNoWord() throws {
        try assertFixed([
            (",*APT] ,V", "Chapter V"), (",,*APT] ,X4", "CHAPTER X."), (",*APT] ,L3 ,! ,5D", "Chapter L: The End"), (",*APT] ,X ,9 :", "Chapter X In which"),
            ("7SEE *APT] ,V7", "(see chapter V)"), (",*APT] ,V--,! ,/ORM", "Chapter V -- The Storm"), (",\"P ,X", "Part X"),
            ("9 ,BOOK ,X ( !", "in Book X of the"), (",ACT ,V1 ,SC5E ,,II", "Act V, Scene II"), (",ACT ,V ,SC5E ,X3", "Act V Scene X:"),
            (",SEC;N ,V 9 ,VOLUME ,X4", "Section V in Volume X."), (",*APT]S ,V-,X", "Chapters V-X"),
        ])
        // "I" is the same cell either way, and "It" may stand in a title.
        try assertUnchanged([
            (",\"P ,I", "Part I"), (",*APT] ;,V", "Chapter V"), (",*APT] ,,XV4", "Chapter XV."), ("! \"P X PLAY$", "the part it played"),
            (",! ,\"P ,X ,PLAY$", "The Part It Played"), (",ACT ,L A ,LADY", "Act Like a Lady"), (",SC5E ,X8", "Scene It?"),
            (",! *APT]4 ,X IS", "The chapter. It is"), (",! ,WAY ,X", "The Way It"), (",*APT] ,V--,X IS", "Chapter Very -- It is"),
        ])
    }

    /// The same cells are the word where a sentence ends with it, or it is a sentence.
    func testAWordsignBeforeAFullStopIsStillAWord() throws {
        try assertUnchanged([
            (",HE WANT$ M4 ,HE CD4", "He wanted more. He could."), (",I SAW ,W4 ,! MAN", "I saw Will. The man"), ("SIR ,?OMAS ,M4 ,HE", "sir Thomas More. He"),
            ("8,S40 HE SD", "\"So.\" he said"), (",G4 ,G4 ,G4", "Go. Go. Go."), (",IF Y C4", "If you can."), ("GD Z Y4 #C M5", "good as you. 3 men"),
            (",! ,WAY ,Y ,L4 ,X", "The Way You Like. It"), ("!Y 7 N4 ,X", "they were not. It"), (",G4 ,L1VE ME4", "Go. Leave me."), (",Q4 ,% WE8", "Quite. Shall we?"),
            (",G4 #C M5", "Go. 3 men"), ("S ,M4 ,HE", "so More. He"), ("8X IS F40 N4 ,X", "\"it is from.\" not. It"),
        ])
    }

    /// After a king's or a pope's name V and X are numerals, for a transcriber spells the word out where a
    /// numeral could be meant (the manual, 14.1f): "George V was" read "George Very was" (FU99).
    func testANumeralAfterARulersNameIsANumeral() throws {
        try assertFixed([
            (",K+ ,GEORGE ,V 0", "King George V was"), (",H5RY ,V4", "Henry V."), (",*>LES ,V1 KING", "Charles V, king"), (",L\\IS ,X 0", "Louis X was"),
        ])
        try assertUnchanged([
            // A play's speaker, and a king who has no tenth.
            (",,GEORGE ,V WELL4", "GEORGE Very well."), (",,*>LES ,X RA9S4", "CHARLES It rains."), (",GEORGE ,X 0 HE", "George It was he"),
            (",*>LES ,V]Y WROTE", "Charles Very wrote"), (",HE IS ,V GD", "He is Very good"), (",! ,V ,HUNGRY", "The Very Hungry"),
        ])
    }

    /// "f" and "st" inside a word are no "first", and "friend" keeps its shortform there (EBAE XVI.47.d and f):
    /// "beefsteak" read "beefirsteak", and "girlfriend" "girlfr" (FU99).
    func testShortformsInsideAWord() throws {
        try assertFixed([
            ("BEEF/1K", "beefsteak"), ("(F/AGE", "offstage"), ("HALF/>V$", "halfstarved"), ("GIRLFR4", "girlfriend."), ("BOYFRS", "boyfriends"),
            ("GIRLFR'S", "girlfriend's"), ("UNFRLY", "unfriendly"), ("P5FR", "penfriend"), (",GIRLFR%IP", "Girlfriendship"),
        ])
        try assertUnchanged([
            ("H1DF/", "headfirst"), ("H1DF/1", "headfirst,"), ("F/H&", "firsthand"), ("FRLY", "friendly"), (",,CFR", "CFR"), (",CFR4", "Cfr."),
        ])
        // liblouis alone reads its first full stop as "dd".
        XCTAssertEqual(try read(",S4,AFR4", contracted).text, "S.Afr.")
    }

    /// A longer word with a shortform is read whole (the manual, 11.3 to 11.5), and its letters stay letters where other
    /// words begin or end with them (B282).
    func testLongerWordsWithAShortform() throws {
        try assertFixed([
            ("AF?\"\\", "afterthought"), (",AFMA?", "Aftermath"), (",,AFMA?", "AFTERMATH"), ("AFLIFE1", "afterlife,"),
            ("AF%OCKS", "aftershocks"), ("AFTA/E", "aftertaste"), ("R.DABS4", "roundabouts."), ("\"H9AF", "hereinafter"), ("2HH&", "behindhand"), ("R.DAB'S", "roundabout's"),
            (",AF^W", "Afterword"), ("AFLIVES", "afterlives"), ("AFS*OOL", "afterschool"), ("SN[BL", "snowblind"), (",HAPGD'S", "Hapgood's"),
            ("M/S", "musts"), ("M/I;S", "mustiness"), ("S*LIKE", "suchlike"), ("\"SS*4", "somesuch."),
        ])
        try assertUnchanged([
            ("AFT]E6ECTS", "aftereffects"), (",AF<AN", "Afghan"), ("AFT", "aft"), ("AFLAME", "aflame"), ("SCAB", "scab"), (",,AFL", "AFL"),
        ])
    }

    /// Letters inside a longer word that a shortform has too are letters: "armchair" read "armuchair", "Lloyd" "Littleoyd",
    /// and "broadcloth" "broadeclareoth" (B277).
    func testLettersThatLookLikeAShortform() throws {
        try assertFixed([
            (">M*AIR", "armchair"), (",LLOYD", "Lloyd"), (",LLEWELLYN", "Llewellyn"), ("LLAMAS", "llamas"), ("BROADCLO?", "broadcloth"),
            ("COPP]H1D", "copperhead"), ("KNOTGRASS", "knotgrass"), ("RETURNABIL;Y", "returnability"),
            ("L1F/ALK", "leafstalk"), ("TRA99'", "trainin'"), (",*4 #E", "Ch. 5"),
        ])
        try assertUnchanged([
            ("9SOM*", "insomuch"), ("LLR", "littler"), (",LLOV]", "Littleover"), ("LL/", "littlest"), ("P]H4", "perhaps."), ("P]H1", "perhaps,"), ("DCLD", "declared"), ("TGR", "together"),
        ])
    }

    /// The full stop after "ha" is no "dd", which never ends a word (Rule XIII §42): "Omaha." read "Omahadd", for "haddock".
    func testAFullStopAfterHaIsNoLetters() throws {
        try assertFixed([
            (",WE SAW ,OMAHA4 ,!N", "We saw Omaha. Then"), ("8,HA-HA40", "\"Ha-ha.\""), (",,HA4 ,,ALOHA4", "HA. ALOHA."),
            ("ALPHA40", "alpha.\""), ("! ,MAHA4'S", "the Maha.'s"),
        ])
        try assertUnchanged([("A HA4OCK4 ,HA4ON", "a haddock. Haddon"), (",HA4AD4", "Haddad."), ("HA4A", "hadda")])
    }

    /// A word between two asterisks or underscores, plain text's italics, is read as if it stood alone, a shortform too: "*gd*" and
    /// "manych_" (B277).
    func testAWordBetweenAsterisksOrUnderscores() throws {
        try assertFixed([("99GD99", "*good*"), ("_M*_", "_much_"), ("_CD_1", "_could_,"), ("99,XS994", "*Its*.")])
        try assertUnchanged([("99#A", "*1"), ("_C", "cannot"), ("GD 99", "good *")])
    }

    /// "be" and its shortforms after a parenthesis, in one that a hyphen follows: "(before)-man" read "(bef)-man" (FU99).
    func testAShortformInParenthesesBeforeAHyphen() throws {
        try assertFixed([("72F7-MAN", "(before)-man"), ("72C7-MAN", "(because)-man"), ("72H7-MAN", "(behind)-man")])
    }

    // MARK: - Marks that end a word

    /// No word of one lower sign touches a dash (the NLS manual, 7.2a), so what stands
    /// after one at a word's end is a mark: `"But I--"` ended in "was" (DR12).
    func testAMarkAfterADashIsAMark() throws {
        try assertFixed([
            ("8,B ,I--0 ,HE", "\"But I -- \" He"), ("HE--8,B ,I--0 SD", "he -- \"But I -- \" said"), ("7,OR S--7 X", "(Or so -- ) it"),
            (",\\ ,*--8", "Out Child -- ?"), (",!N--2", "Then -- ;"),
            ("8,WAIT--60 HE", "\"Wait -- !\" he"), ("8,WAIT--407 HE", "\"Wait -- .\") he"),
        ])
        // liblouis writes the words of these cells beside a dash with blanks around it in print.
        try assertUnchanged([
            ("T--8 *ILD", "that -- his child"), ("8,X--0 X80", "\"It -- was it?\""), ("S--2 GD", "so -- be good"),
            ("7! M5--7 !Y87", "(the men -- were they?)"), ("7OR S7--& !Y--7", "(or so) -- and they -- were"),
        ])
        try assertUnchanged([(",WAIT--6 HE", "Wait -- ! he"), (",WAIT--7' HE", "Wait -- ] he"), ("X IS--! CAT", "it is -- the cat"), ("I--0,Y", "I -- by You")])
    }

    /// "A space is necessary after a dash if it ends an incomplete sentence" (EBAE I.6), so ⠦ after a dash
    /// is a question mark before a word that begins a sentence: "What did you--? He" read "you -- his He" (FU99).
    func testAQuestionMarkAfterADashEndsItsSentence() throws {
        try assertFixed([(",:AT DID Y--8 ,HE", "What did you -- ? He"), ("Y--8 8,NO0", "you -- ? \"No\"")])
        // Braille programs write "his" so where print has blanks around the dash.
        try assertFixed([("! ,K+--8 ,MAJE/Y", "the King -- his Majesty")])
        try assertUnchanged([("TWO M5--8 ,UNCLE", "two men -- his Uncle")])
    }

    /// A quotation after a hyphen opens there, and one before it closes: "stop"-"go" read "stop"-8go", and
    /// 'smiley'-face 'smiley"'-face (FU99).
    func testQuotationMarksBesideAHyphenAreRead() throws {
        try assertFixed([
            ("8/OP0-8G0", "\"stop\"-\"go\""), ("8S0-8S0", "\"so\"-\"so\""), ("MAN-8NO0 X", "man-\"no\" it"), ("7MAN-8NO07", "(man-\"no\")"),
            (",8SMILEY0'-FACE", "'smiley'-face"), (",8,I0'-^W", "'I'-word"), ("MAN-,8NO0'", "man-'no'"), ("#B-8G0", "2-\"go\""),
        ])
        try assertUnchanged([("8NO0--8YES0", "\"no\" -- \"yes\""), ("WORD-8", "word-?")])
        XCTAssertEqual(try read(",8NO0'--,8YES0'", contracted).text, "'no' -- 'yes'")
        // The sign of italics holds for the whole word.
        XCTAssertEqual(BrailleBookReader.markdownLine(of: try read(".MAN-8NO0 X", contracted)), #"*man\-\"no*\" it"#)
    }

    /// In "‘—I" the opening quote touches a dash. "His" must be spelled
    /// there (EBAE XIII §39). A double quote already reads correctly.
    func testASingleQuotationMarkCanOpenBeforeADash() throws {
        try assertFixed([
            (",8--,I", "' -- I"), (",8--,I ?9K S40'", "' -- I think so.'"),
            ("8,8--,I W10' SD ,JOHN40", "\"' -- I will,' said John.\""),
        ])
        try assertUnchanged([("8--,I", "\" -- I"), (",HIS--,I", "His -- I")])
    }

    /// "His" and "was" are spelled out next to a dash (EBAE XIII §39).
    /// liblouis took the second cell of the dash into the word.
    func testADashBeforeSpelledOutHisAndWasKeepsBothCells() throws {
        try assertFixed([("HE--HIS", "he -- his"), ("X--WAS S", "it -- was so"), ("HE--HISS+", "he -- hissing")])
        try assertUnchanged([("HE--,HIS", "he -- His")])
    }

    /// A closing single quotation mark before a dash, after another mark or, uncontracted, after a letter: "to-day."' -- It".
    func testASingleQuotationMarkBeforeADashCloses() throws {
        try assertFixed([(",8,GO TO-\"D40'--,X IS", "'Go to-day.' -- It is"), (",8,Y80'--SO", "'You?' -- so")])
        XCTAssertEqual(try read(",8:I/0'--A GAME", contracted).text, "'whist' -- a game")
        XCTAssertEqual(try read(",8WHIST0'--A GAME", uncontracted).text, "'whist' -- a game")
    }

    /// "to" and "by" never come before a mark (8.1c), so ⠖ and ⠴ between two others are
    /// marks: `mouse!")` read "mouse!by (".
    func testAMarkBetweenTwoMarksIsAMark() throws {
        try assertFixed([
            ("7A 8M\\SE607 &", "(a \"mouse!\") and"), ("8P801 HE", "\"people?\", he"), ("8,G0'60", "\"Go'!\""), ("7A 8FR067 &", "(a \"friend\"!) and"),
        ])
        try assertUnchanged([("8M\\SE60 &", "\"mouse!\" and"), ("8M\\SE070 &", "\"mouse\")\" and")])
    }

    /// The opening single quotation mark ⠠⠦ read as a backtick, which Markdown takes for
    /// the start of code; it is an apostrophe, as the closing one is.
    func testASingleQuotationMarkIsAnApostrophe() throws {
        for table in [contracted, uncontracted] {
            XCTAssertEqual(try read("8,8,NO10' HE", table).text, "\"'No,' he", table)
            XCTAssertEqual(try read(",8,NO60' HE", table).text, "'No!' he", table)
        }
        try assertFixed([
            (",8,Y >E1 SIR0'", "'You are, sir'"), (",8,-E ) ME", "'Come with me"), ("8,8,-E", "\"'Come"), (",86-E", "'to come"),
        ])
    }

    // MARK: - Emphasized words that begin with m

    /// ⠨⠍ read "µ" before a word of letters; it is the emphasis sign, with
    /// its emphasis. A lone "µ", a unit after a number, and a sign inside a
    /// word stay "µ".
    func testItalicWordsBeginningWithMAreNotMicro() throws {
        let mama = try read(".MAMA", contracted)
        XCTAssertEqual(mama.text, "mama")
        XCTAssertTrue(mama.hasEmphasis)
        XCTAssertEqual(try read(".MAMA", contracted, liblouisAlone: true).text, "µama")
        XCTAssertEqual(try read(".ME", contracted).text, "me")
        XCTAssertEqual(try read("..,ONE .MAMA TWO THREE .MAMA1", contracted).text, "One mama two three mama,")
        // "a µzoo" is written ⠨⠍⠵⠕⠕, and is an emphasized "mzoo" for contracted EBAE.
        XCTAssertEqual(try read("A .MZOO", contracted).text, "a mzoo")
        XCTAssertTrue(try read("A .MZOO", contracted).hasEmphasis)
    }

    /// Micro as liblouis writes it (cells from its forward translation of
    /// the print on the right, on this table) stays micro: before a unit's
    /// letter sign ⠰, before a capital letter, before "mol", and after a
    /// number or a slash.
    func testMicroAsLiblouisWritesItStaysMicro() throws {
        try assertReads([
            ("7.m;m7", "(µm)"), (".m;g_/m,l", "µg/mL"), ("a few .m;m", "a few µm"), (".m;,l", "µL"),
            (".m,hz", "µHz"), (".m,a", "µA"), (".m;,v", "µV"), (".mmol", "µmol"), ("#e .mmol", "5 µmol"),
            ("km_/.m;s", "km/µs"), ("#e .m;g ( salt", "5 µg of salt"), (".M", "µ"),
        ], contracted)
    }

    /// The same distinction holds without contractions. Keep the letter,
    /// capital and unit exceptions and the number before a micro sign.
    func testUncontractedEBAEReadsItalicMAndKeepsMicroUnits() throws {
        XCTAssertEqual(try read(".me", uncontracted, liblouisAlone: true).text, "µe")
        try assertReads([
            (";a .mzoo", "a mzoo"), (".me", "me"), (".m", "µ"), (".m;g", "µg"),
            (".m,hz", "µHz"), (".mmol", "µmol"), ("#e .mm", "5 µm"),
            ("7.m7--now", "(µ) -- now"), ("8.m0--now", "\"µ\" -- now"),
            ("#e .m;g of salt", "5 µg of salt"), ("km_/.m;s", "km/µs"),
        ], uncontracted)
    }

    // MARK: - Numbers

    /// A number goes on through its marks with one number sign (EBAE, Rule
    /// VII.28.a), and liblouis read the digits after each mark as letters:
    /// "4,ejj", "1960-fb", "10:cj", "3.ad", "1/b", and "$4,ejj.be".
    func testMarksInsideANumberDoNotEndIt() throws {
        for table in [contracted, uncontracted] {
            try assertComeBack(
                ["4,500", "1,234,567", "10:30", "3.14", "0.5", "1/2", "12/25/98", "1960-62", "1-1-98", "1-800-555-1234", "$4,500.25", "4,500-5,000",
                 "$4.50-$5.50"],
                table, alone: false
            )
        }
    }

    /// "In a mixed number, the fraction is joined to the whole number by a hyphen, and the number sign is not repeated"
    /// (Rule VII.28.d(1)), so 2½ is ⠼⠃⠤⠁⠌⠃. It read "2-1/2"; two numbers have a sign each.
    func testAMixedNumberHasASpace() throws {
        let samples = [
            // The rule's own (d(1) and (2)).
            ("#B-A/B", "2 1/2"), ("#HE-E/AF", "85 5/16"), ("#A-A/B--#A/D", "1 1/2 -- 1/4"), ("#D-#D-C/H", "4-4 3/8"), ("#A/B-#A", "1/2-1"),
            ("4#AE.BB-A/B", "$15.22-1/2"), ("#AIFJ-FA/FB", "1960-61/62"),
        ]
        for table in [contracted, uncontracted] {
            XCTAssertEqual(try readings(samples.map(\.0), table).map(\.text), samples.map(\.1), table)
        }
    }

    /// The marks after a number stay marks, and the numbers around them read
    /// whole, also at the end of a paragraph.
    func testNumbersBesideTheMarksOfASentence() throws {
        for table in [contracted, uncontracted] {
            try assertComeBack(["(1960-62)", "1998-99.", "\"4,500,\" he said", "At 10:30, 1/2 of 3,000."], table, alone: false)
            try assertComeBack(["June 5, 1998.", "5; 6: 7? 8! (9)", "$5 or .5", "3, 4"], table, alone: true)
        }
    }

    /// After a number and a hyphen, a word is a word: one that holds a letter
    /// that is no digit, "a" between hyphens, and contracted EBAE's "head",
    /// whose "ea" is the comma's cell. An ordinal is a number there, and a word
    /// that only ends like one is not.
    func testAWordAfterANumbersHyphenStaysAWord() throws {
        for table in [contracted, uncontracted] {
            try assertComeBack(["40-acre", "10-year-old", "5-a-day", "4-H", "5-bath", "40-best", "5th-grade"], table, alone: true)
            try assertComeBack(["5-6th", "17-18th", "20-21st", "2-3rd", "21-22nd"], table, alone: false)
        }
        try assertComeBack(["40-head", "40-and-a-half", "3-festival"], contracted, alone: true)
        try assertFixed([("#AJ-A/B99", "10 1/2*"), ("7#AJ-A/B7'''& S ON", "(10 1/2). . .and so on"), ("#E-A/AF?", "5 1/16th")])
    }

    /// The letters after a number, with a letter sign or as an ordinal's
    /// ending, stay letters.
    func testLettersAfterANumberStayLetters() throws {
        for table in [contracted, uncontracted] {
            try assertComeBack(["5b", "5cm", "1st", "2nd", "4th", "1960s", "1960's"], table, alone: true)
            try assertComeBack(["1960-70s", "3:15pm", "4,500th", "1,002nd", "2,001st"], table, alone: false)
        }
    }

    /// Numbers as the rule books write them and liblouis does not, each cited.
    func testNumbersAsTheRuleBooksWriteThem() throws {
        for table in [contracted, uncontracted] {
            let samples = [
                // A slash is ⠸⠌ (Instruction Manual for Braille Transcribing, 2009, 14.2b), and the older
                // stroke ⠌ takes the number sign again (EBAE, Rule VII.28.e).
                ("#AE_/CJ", "15/30"), ("#JI/#EB", "09/52"),
                // The letter sign before a letter after the mark (the manual, 17.5a).
                ("#AC.B;B", "13.2b"), ("#E.;B", "5.b"), ("#B3;,B", "2:B"), ("#F.D.E", "6.4.5"),
                // The letter sign tells a word of the letters a to j from a number (EBAE, Rule II.12.a(1)).
                ("#B-;CAB", "2-cab"), ("#C-;EGG", "3-egg"),
                // A decimal may have no zero (EBAE, Rule VII.28.f).
                ("#.GE-A.E", ".75-1.5"),
            ]
            XCTAssertEqual(try readings(samples.map(\.0), table).map(\.text), samples.map(\.1), table)
        }
    }

    /// ⠼ after letters is "ble" in contracted EBAE, and liblouis read it so
    /// before a number too: "Bbleab" for "B12". The words that have only digits'
    /// cells after it, "-bled", "-bledness", and "-blebee", stay words.
    func testANumberAfterLettersIsNotBle() throws {
        // A year that an apostrophe shortens (the manual, 3.2b), and "table's".
        try assertFixed([(",SEPT4#'IC", "Sept.'93"), (",JUNE#'IC1 &", "June'93, and"), ("#'AJ3CJ", "'10:30")])
        try assertUnchanged([("TA#'S", "table's")])
        try assertComeBack(
            ["A4", "(A4-sized)", "B12", "p12-14", "page5", "MP3", "MP4", "AK47", "H2O", "R2D2", "5x4", "MI5's", "double-1,234", "a table of 1,234"],
            contracted, alone: false
        )
        // A textbook's page "a6-12", which braille writes without the hyphen (BANA,
        // Braille Formats, 2011, 1.12.1), and "a1-1".
        try assertFixed([("A#F#AB", "a6:12"), ("A#F#AB-AD", "a6:12-14"), ("A#A#A", "a1:1"), ("P#A#B1", "p1:2,")])
        try assertComeBack(
            ["tabled", "\"Enabled,\"", "ABLED", "troubledness", "bumblebee", "BUMBLEBEES", "Bible-reading", "tableau"], contracted, alone: true
        )
    }

    /// Capitals after a letter sign are all capitals, as the manual writes
    /// them (12.1g, 12.3b, and 12.3d); liblouis read only the first so in
    /// contracted EBAE: "46-Th".
    func testCapitalsAfterALetterSignAreAllCapitals() throws {
        try assertFixed([
            ("#DF-;,,TH", "46-TH"), (";,W-#B;,,GS", "W-2GS"), ("#G;,,UP", "7UP"), (";,,PD", "PD"), ("A ;,,CD1", "a CD,"), (";,,LL4,D4", "LL.D."),
            (";,,CD'S", "CD's"), (";,,AB-CD", "AB-CD"),
        ])
        try assertUnchanged([(";,E", "E")])
    }

    /// The symbols that braille writes as letters beside a number, in the
    /// manual's own examples (13.1b, 13.1g, and 14.4b); liblouis read "£25"
    /// ⠇⠼⠃⠑ as "lblebe" and "l25".
    func testSymbolsBesideANumber() throws {
        let samples = [
            ("L#BE", "£25"), ("L#A.AC", "£1.13"), ("L#F_/J_/E", "£6/0/5"), ("L#F-J-E", "£6-0-5"), ("@E#AF", "€16"), ("@E#J.AJ", "€0.10"),
            ("#F.GE-#G.EJ@E", "6.75-7.50€"), ("#AF@C", "16¢"), ("#BA@Y", "21¥"), ("#F@9", "6\""),
        ]
        for table in [contracted, uncontracted] {
            XCTAssertEqual(try readings(samples.map(\.0), table).map(\.text), samples.map(\.1), table)
        }
        // An accented letter after a number, and the letter l under a letter sign or a capital sign, stay letters.
        try assertReads([("#G@EME", "7ème"), (";L#E", "l5"), (",L#E", "L5")], contracted)
    }

    /// References as the manual writes them: a dot beside letters is a full
    /// stop (17.5a), a chapter and its verse are two numbers joined (17.5b), and
    /// a raised or lowered figure is in brackets (14.6). liblouis read "II.7" as
    /// "IIDD7" and "Hebrews 6:9" as "Hebrews 69".
    func testReferencesAsTheManualWritesThem() throws {
        let samples = [
            (",,II4#G", "II.7"), ("#I.A4A4", "9.1.a."), (",V4#C4,A7#E77C7", "V.3.A(5)(c)"), (",,VI4#CJ;A-;F", "VI.30a-f"),
            (",HEBREWS #F#I", "Hebrews 6:9"), (",HEBREWS #I#C-F", "Hebrews 9:3-6"), (",HEB4#F#I-AA", "Heb.6:9-11"),
            ("#B#B--#D#F", "2:2 -- 4:6"), ("#C#B1 #C1 #D1 #F", "3:2, 3, 4, 6"), (",H7#B7,O", "H(2)O"),
        ]
        for table in [contracted, uncontracted] {
            XCTAssertEqual(try readings(samples.map(\.0), table).map(\.text), samples.map(\.1), table)
        }
    }

    /// The brackets and marks beside a number, which liblouis read as "gg" and
    /// "com" or as lowered digits: "47(1)" as "4771)" and "-5" as "comblee".
    func testBracketsAndMarksBesideANumber() throws {
        let brackets = [
            "47(1)", "3(b)", "12(3)(a)", "5(a)(i)", "1(2)(3)", "(020)8868", "(1)2", "(e)(1)", "(1990)-1995", "(1)-(6)", "5(A)-6(B)", "Smith(1)", "x(1)",
        ]
        let marks = ["1910?-1917", "5!-6", "5.-6", "1,-2", "3:4;6:7", "-5", "(-5)", "-$5", "it is -10 in Alaska"]
        try assertComeBack(brackets + marks, contracted, alone: false)
        XCTAssertEqual(try readings(try written(brackets + marks, uncontracted), uncontracted).map(\.text), brackets + marks)
        // "gg" and "com" stay in words, and a word's last marks as they were.
        try assertComeBack(
            ["eggs", "(egg-shaped)", "bigger", "compel", "well-known", "(5),", "5).", "\"5?\"", "$5-$6", "US$5", "from 5 to 10"], contracted, alone: true
        )
    }

    /// A bracket after a number closes the one an earlier word opened,
    /// whatever follows it: "(old 1847) -- old" had read "1847( -- old". One
    /// that opens before the word's first number or letter doesn't close
    /// another, and ⠶⠄ is no "]" before a decade.
    func testABracketAfterANumberClosesAnEarlierWords() throws {
        let samples = [
            ("7OLD #AHDG7--OLD", "(old 1847) -- old"), ("7OLD #AHDG7-OLD", "(old 1847)-old"), ("7OLD #AHDG71--OLD", "(old 1847), -- old"),
            ("7OLD #AHDG78--OLD", "(old 1847)? -- old"), ("7OLD #AHDG7'''OLD", "(old 1847). . .old"), ("7OLD #AHDG7_/OLD", "(old 1847)/old"),
            ("7OLD #E799", "(old 5)*"), ("7OLD #DG7#A77--OLD", "(old 47(1)) -- old"), ("77#E7-OLD", "((5)-old"), ("787#JBJ7", "(\"(020)"),
            ("7'#FJ;S OLD7", "('60s old)"), ("7OLD #DG7#A77-OLD", "(old 47(1))-old"), ("77;X77-OLD", "((x))-old"),
        ]
        for table in [contracted, uncontracted] {
            XCTAssertEqual(try readings(samples.map(\.0), table).map(\.text), samples.map(\.1), table)
        }
    }

    /// Square brackets beside a number, a note's mark or a year, are read as
    /// liblouis reads them, "[12]" and not "(12]", with round ones inside and
    /// around them; and the dollar sign after a bracket is no full stop.
    func testSquareBracketsAndDollarsBesideANumber() throws {
        // A price starts inside a bracket. A note can follow one (FU146).
        let prices = ["old($5)", "cost[$1-$3]", "old[$5] and new[$7]", "(old).5"]
        XCTAssertEqual(try readings(written(prices, contracted), contracted).map(\.text), prices)
        for table in [contracted, uncontracted] {
            try assertComeBack(["[12]", "old[4]", "[1960] old", "[6]old", "old[6]old", "(old[6])", "old[$5]", "\"($5)\""], table, alone: true)
            let samples = [
                (",7OLD #F7'--OLD", "[old 6] -- old"), (",7#DG7#A77'", "[47(1)]"), (",77#E77'--OLD", "[(5)] -- old"), ("OLD74#E7", "old($5)"),
                ("7#A7,7#B7'", "(1)[2]"),
            ]
            XCTAssertEqual(try readings(samples.map(\.0), table).map(\.text), samples.map(\.1), table)
        }
    }

    /// A word may follow a number and a slash, as it may follow a hyphen: only
    /// what `reads_as_number` takes for one is a number there.
    func testAWordAfterANumbersSlashStaysAWord() throws {
        for table in [contracted, uncontracted] {
            try assertComeBack(["$20/hour", "60/hour", "14/current"], table, alone: true)
            let samples = [("#BD_/G_/CFE", "24/7/365"), ("#G_/G_/;PP", "7/7/pp"), ("#AIFJ-FB_/FC", "1960-62/63"), ("#AB_/BE_/IH4", "12/25/98.")]
            XCTAssertEqual(try readings(samples.map(\.0), table).map(\.text), samples.map(\.1), table)
        }
        try assertComeBack(["$5/head", "enabled/easy"], contracted, alone: true)
        XCTAssertEqual(try read("A##D_/E", contracted).text, "able4/5")
    }

    /// 'S is in capitals where the word's sentence is, before others that are not, and where the word is all of a text: "A WOMAN'S VOICE. Say
    /// yes" in a play read "WOMAN's".
    func testAnEndingIsInCapitalsWithItsSentence() throws {
        try assertReads([
            (",A ,,WOMAN'S ,,VOICE4 ,SAY YES4", "A WOMAN'S VOICE. Say yes."), (",,GULLIV]'S", "GULLIVER'S"), (",! ,,BBC'S ,,CEO SD S4", "The BBC's CEO said so."),
        ], contracted)
    }

    /// An ordinal in capitals has the "st" and "th" contractions too, in both
    /// grades (Rule VII.29); "21ST" had read "21/", and "5TH" "5?" uncontracted.
    func testOrdinalsInCapitals() throws {
        let samples = [
            (",,! #BA,,/ ,,C5TURY", ",,THE #BA,,/ ,,CENTURY", "THE 21ST CENTURY"), ("#A,,/", "#A,,/", "1ST"),
            ("7#CA,,/7", "7#CA,,/7", "(31ST)"), ("#BA,,/-,,C5TURY", "#BA,,/-,,CENTURY", "21ST-CENTURY"),
            ("#AI,,?1 S", "#AI,,?1 SO", "19TH, so"), ("#B,,ND", "#B,,ND", "2ND"), ("#BC,,RD4", "#BC,,RD4", "23RD."),
        ]
        XCTAssertEqual(try readings(samples.map(\.0), contracted).map(\.text), samples.map(\.2))
        XCTAssertEqual(try readings(samples.map(\.1), uncontracted).map(\.text), samples.map(\.2))
        for table in [contracted, uncontracted] {
            XCTAssertNotEqual(try read("#BA,,/", table, liblouisAlone: true).text, "21ST", "liblouis alone, \(table)")
        }
        XCTAssertNotEqual(try read("#E,,?", uncontracted, liblouisAlone: true).text, "5TH", "liblouis alone")
    }

    /// The number after a hyphen is one before a symbol too (the manual, 13.1b).
    /// "café" ⠉⠁⠋⠈⠑ is a word, though its other letters could be digits.
    func testANumberAfterAHyphenHasItsSymbol() throws {
        for table in [contracted, uncontracted] {
            try assertComeBack(["5-10%", "(10-20%)", "5-10%, or"], table, alone: false)
            let samples = [("#E-AJ@C", "5-10¢"), ("#F-H@94", "6-8\"."), ("#DJ-CAF@E", "40-cafè")]
            XCTAssertEqual(try readings(samples.map(\.0), table).map(\.text), samples.map(\.1), table)
        }
    }

    /// A number in italics keeps them over all of it.
    func testAnItalicNumberIsItalicThroughout() throws {
        for table in [contracted, uncontracted] {
            let number = try read(".#D1EJJ.BE OR", table)
            XCTAssertEqual(number.text, "4,500.25 or")
            XCTAssertEqual(number.emphasis, Array(repeating: .italic, count: 8) + Array(repeating: [], count: 3), table)
        }
    }

    /// UEB's numbers, and those of the tables that read ⠼ otherwise, grade 3
    /// and Tamil, are read as liblouis reads them; and so is a record whose own
    /// cells have dots 7 and 8, which TextMouth's marks for liblouis have too.
    func testNumbersOfOtherTablesAreLeftAlone() throws {
        for table in [ueb, "en-ueb-g1.ctb", "en-g3.ctb", "ta-ta-g1.ctb"] {
            let braille = try written(["4,500.25", "1960-62", "10:30", "1/2"], table)
            XCTAssertEqual(try readings(braille, table), try readings(braille, table, liblouisAlone: true), table)
        }
        let eightDots = [EmphasizedText(brailleCells("#D1EJJ ") + "\u{28C2}\u{28C7}")]
        let print = try BrailleTranslator.translate(eightDots, table: contracted, direction: .brailleToPrint, workingIn: work)
        XCTAssertEqual(print.first?.text, "4,ejj \\278/\\12378/")
    }

    /// A dash after a number, and a letter from a to j after it, which liblouis took for more of the number: "1883–a letter".
    func testADashAfterANumber() throws {
        try assertFixed([
            ("9 #AHHC--A LR", "in 1883 -- a letter"), ("#AHHC--HE CAME", "1883 -- he came"), ("8#F3CJ--BUS0", "\"6:30 -- bus\""),
        ])
        try assertUnchanged([("#AHHC--! LR", "1883 -- the letter"), ("#AHHC--#AHHD", "1883 -- 1884")])
    }

    // MARK: - Signs After a Word

    /// "ea", "bb", "cc", "dd", "ff", and "gg" stand "between letters and/or contractions within a word" alone (Rule XIII §42),
    /// so their cells are marks before a note's sign, a bracket, and a number: "home,*" read "homeea*" (FU146). EBAE has the
    /// asterisk ⠔⠔ for every reference mark (Rule IV §21).
    func testMarksBeforeANotesSignAreNoLetters() throws {
        try assertFixed([
            (",WE CAME HOME199 &", "We came home,* and"), ("! 5D4,7#BI7' ,!N", "the end.[29] Then"),
            ("! 5D40,7#BI7' ,!N", "the end.\"[29] Then"), ("(! E7S60',7A7' &", "of the eggs!'[a] and"),
            (",IS X S899 ,!N", "Is it so?* Then"), (",X 0 S4,7#C7' ,!N", "It was so.[3] Then"),
            ("( E7S2#E &", "of eggs;5 and"), (",HE SD4#E ,!N", "He said.5 Then"), ("HOME3#AB", "home:12"),
            ("! CO/14#E", "the cost,$5"), ("! *47,SEE X7 ,!N", "the child.(See it) Then"),
            ("7! E7S4799 ,!N", "(the eggs.)* Then"), ("7! E7S677TWO7 ,!N", "(the eggs!)(two) Then"), ("7T799", "(that)*"),
            (",U4,S4,7#E7'", "U.S.[5]"), ("#E1,7#B7'", "5,[2]"), ("#'IJ;S1,7#B7' &", "'90s,[2] and"),
        ])
    }

    /// A note's sign may stand right after the letters, and the word before it is one.
    func testANotesSignAfterTheLettersEndsTheWord() throws {
        try assertFixed([
            (",WE SAW T,7#BI7' !N", "We saw that[29] then"), (",WE W5T HOME9999 &", "We went home** and"),
            ("HOME99#A &", "home*1 and"), (")99999 &", "within** and"),
        ])
    }

    /// The same cells are letters within a word, and a word, a sign or an abbreviation before a number.
    func testTheCellsOfNoteSignsWithinWords() throws {
        try assertUnchanged([
            ("FEM99E", "feminine"), (";S,7HE7' SANG", "s[he] sang"), ("UP 6#E & 0#F", "up to 5 and by 6"),
            ("9999999999", "*****"), ("HA4OCK", "haddock"), ("2#D", "bebled"), ("84#E10 HE SD", "\"$5,\" he said"),
            ("! E7S 7TWO7 &", "the eggs (two) and"), (",WELL 7SEE #E7 &", "Well (see 5) and"), ("EGG,7#B7'", "egg[2]"),
        ])
        try assertFixed([("P4#E & *4#E", "p.5 and ch.5"), ("! S'#E", "the §5"), (",HE 7! EGG7#EC77 0", "He (the egg(53)) was")])
    }
}
