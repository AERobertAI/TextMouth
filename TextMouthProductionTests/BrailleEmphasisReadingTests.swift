import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The braille helper's reading passes (October 24, 2026,
/// `TextMouthBraille/TextMouthBrailleLibrary.c`): emphasis signs read before liblouis reads the
/// braille back.
///
/// **EBAE.** liblouis 3.39.0 reads EBAE's emphasis sign ⠨ before a word as a
/// period before the letters a to j (".cat"), as "=" before k, and as "µ"
/// before m, and drops it silently before the other letters, which loses
/// the emphasis. Those readings are its own EBAE's too: it writes a period
/// before a word, "=", ">", and "µ" with ⠨, so where ⠨ could be one of them
/// the braille alone cannot tell a sign from print. TextMouth recognizes
/// single italic words and the end of a passage by context (II §10a–b).
/// Leaving a sign out can still change how liblouis reads the cells around
/// it, so a paragraph the pass would read with any other character reads
/// as liblouis reads it alone, without its emphasis (the safety net,
/// verifier, October 24, 2026).
/// Most contracted samples are the examples of the Library of Congress's
/// Instruction Manual for Braille Transcribing, fifth edition, lesson 15,
/// as BANA writes them; content.md holds the emphasis as Markdown's
/// (`BrailleBookReader.markdownLine(of:)`, every punctuation character
/// escaped).
///
/// **UEB.** liblouis reads UEB's indicators, but reads the contraction just
/// before a terminator as if no space could follow it: "people" (⠏) came
/// back as "p", "his" (⠦) as a double quote. The helper reads braille with a
/// terminator again without its terminators, for the words, keeping the
/// emphasis liblouis read; what else it mends in UEB's words is
/// `BrailleUebFixesTests`'s.
final class BrailleEmphasisReadingTests: XCTestCase {
    /// The folder the helper's hidden files are made in.
    private var work = URL(fileURLWithPath: "/var/empty", isDirectory: true)  // replaced in setUp

    /// The bundled EBAE tables: uncontracted and contracted.
    private let ebaeUncontracted = "en-us-g1.ctb"
    private let ebaeContracted = "en_US.tbl"

    /// The bundled contracted UEB table, the app's default.
    private let uebContracted = "en-ueb-g2.ctb"

    override func setUpWithError() throws {
        work = try makeSandboxDirectory("BrailleEmphasisReading")
    }

    // MARK: - Helpers

    /// The braille `ascii` (braille ASCII, a space for the blank cell, in
    /// either case) read back to print with `table`, as a braille book's
    /// paragraph is.
    private func read(_ ascii: String, _ table: String) throws -> EmphasizedText {
        let print = try BrailleTranslator.translate(
            [EmphasizedText(brailleCells(ascii))], table: table, direction: .brailleToPrint, workingIn: work
        )
        return try XCTUnwrap(print.first, "\(table): \(ascii)")
    }

    /// Asserts that each of `samples`, braille ASCII and the Markdown line
    /// content.md holds for it, reads back as that line with `table`: the
    /// print, its emphasis as Markdown's, and every punctuation character
    /// escaped.
    private func assertReads(
        _ samples: [(braille: String, markdown: String)], _ table: String,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        for sample in samples {
            let print = try read(sample.braille, table)
            XCTAssertEqual(BrailleBookReader.markdownLine(of: print), sample.markdown, "\(table): \(sample.braille)", file: file, line: line)
        }
    }

    // Mac only: the helper run by a stand-in tool on a table file the catalog lacks; the iPhone compiles only the catalog's tables.
    #if os(macOS)
    /// What `body` returns with the bundled helper reading braille back by
    /// liblouis alone, without the reading passes, when `liblouisAlone`
    /// (its test-only `back-liblouis`), and loading the table file `file`,
    /// when given, in place of the table named: en_US.tbl's own
    /// en-us-g2.ctb, which TextMouth does not offer.
    private func withHelper<T>(liblouisAlone: Bool, file: String?, _ body: () throws -> T) throws -> T {
        let helper = BrailleTranslator.Tool.helper
        var tool = helper
        tool.command = { mode, table, input, output in
            guard var command = try helper.command(liblouisAlone && mode == "back" ? "back-liblouis" : mode, table, input, output) else {
                return nil
            }
            if let file { command.arguments = command.arguments.map { $0 == table ? file : $0 } }
            return command
        }
        return try BrailleTranslator.$tool.withValue(tool, operation: body)
    }
    #endif

    /// What `body` returns with braille read back by liblouis alone, without
    /// the reading passes, when `liblouisAlone`: on the Mac by the helper's
    /// test-only `back-liblouis` (`withHelper`, which also loads `file`, when
    /// given, in place of the table named); on the iPhone by its library's
    /// (`BrailleTranslator.readsByLiblouisAlone`), which compiles only the
    /// catalog's tables, so no `file` is given there.
    private func readingByLiblouis<T>(alone liblouisAlone: Bool, file: String? = nil, _ body: () throws -> T) throws -> T {
        #if os(iOS)
        XCTAssertNil(file, "the iPhone loads no table file in place of the table named")
        return try BrailleTranslator.$readsByLiblouisAlone.withValue(liblouisAlone, operation: body)
        #else
        return try withHelper(liblouisAlone: liblouisAlone, file: file, body)
        #endif
    }

    /// Asserts that each of `samples`, braille ASCII and the print it holds,
    /// reads back as that print with `table`, whatever its emphasis.
    private func assertReadsWords(
        _ samples: [(braille: String, print: String)], _ table: String,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        for sample in samples {
            XCTAssertEqual(try read(sample.braille, table).text, sample.print, "\(table): \(sample.braille)", file: file, line: line)
        }
    }

    // MARK: - EBAE

    /// EBAE II §10a. These are the word cells from each forward table
    /// with the single italic sign, even where liblouis reads a print mark.
    /// The last sign of a passage must not take in the next italic word.
    func testAmericanSingleItalicWordsAndPassage() throws {
        for table in [ebaeUncontracted, ebaeContracted] {
            try assertReads([
                (".cat", "*cat*"), (".kite", "*kite*"), (".me", "*me*"),
                ("..cat sat on .dog now .kite", "*cat sat on dog* now *kite*"),
                // A dash starts a word, but the number before a dash
                // is still evidence for a unit of measure.
                ("dog--.mama", #"dog \-\- *mama*"#),
                ("..he saw his--.mom run .home", #"*he saw his \-\- mom* run *home*"#),
                ("#e--.me", #"5 \-\- µe"#), ("#e--.m;g", #"5 \-\- µg"#),
                ("dog--.m@6", #"dog \-\- µ\!"#), ("dog--.m@3", #"dog \-\- µ\:"#),
                (".k", #"\="#), (".k#b", #"\=2"#), ("#c.e", #"3\.5"#),
                ("7.k7_/notes", #"\(\=\)\/notes"#),
            ], table)
        }
        // A single cell can be a whole word. The second cell of "kind"
        // is "in", and that of "king" is "ing".
        try assertReads([(".c .d", "*can do*"), (".k9d .k+", "*kind king*")], ebaeContracted)
    }

    /// File endings sometimes lack the computer braille indicators.
    /// Match the entire ending, including before literary punctuation.
    func testAmericanInitialPeriodsInFileEndings() throws {
        for table in [ebaeUncontracted, ebaeContracted] {
            try assertReads([
                (".com", #"\.com"#), (".edu", #"\.edu"#), (".doc", #"\.doc"#),
                (".exe", #"\.exe"#), (".htm", #"\.htm"#), (".html4", #"\.html\."#),
                ("7.docx7", #"\(\.docx\)"#), (".dock", "*dock*"),
                ("..cat sat on .doc now", "*cat sat on doc* now"),
                ("_+.com_: .cat", #"\.com *cat*"#),
            ], table)
        }
    }

    /// EBAE XIII §39 gives "These were his books" with "his" in
    /// italics. Only the italic and capital signs may touch these
    /// contractions. A following period rules out the lower word.
    func testAnItalicLowerWordStandsAlone() throws {
        try assertReads([
            (",^! 7 .8 books4", #"These were *his* books\."#),
            (".2 .5 .7 .8 .9 .0", "*be enough were his in was*"),
            ("..cat sat on .8 mat", "*cat sat on his* mat"),
            ("in4", #"in\."#), ("#.h", #"\.8"#),
        ], ebaeContracted)
        try readingByLiblouis(alone: true) {
            try assertReadsWords([(",? is .8 coat4", "This is .\" coat.")], ebaeContracted)
        }
    }

    /// Contracted EBAE as BANA writes it reads with
    /// the emphasis of each sign the pass can tell from print: a word's sign,
    /// a passage's (⠨⠨, then ⠨ before its last word, which ends it), bold's
    /// (⠸⠨, ⠸⠨⠨), a sign after opening punctuation, after a dash or a slash
    /// (which end a word's emphasis), and after a joined "to", "into", or "by",
    /// and the termination sign ⠠⠄. A single sign marks "bus" on its
    /// own and as the last word of a passage.
    func testContractedEBAEReadsItsWordsAsBeforeWithTheEmphasisItCanTell() throws {
        try assertReads([
            (".,m>*", "*March*"),
            (".blue-ey$", #"*blue\-eyed*"#),
            (".,hold .! .bus6", #"*Hold the bus*\!"#),
            ("..,pl1se6 ,hold ! .bus6", #"*Please\! Hold the bus*\!"#),
            (",w[6 ..,look at page .#c4", #"Wow\! *Look at page 3*\."#),
            (#",%e ?"\3 ..,poor ,alice ,faye .re,y ne$s .t .job4"#, #"She thought\: *Poor Alice Faye really* needs *that job*\."#),
            (",? is .8 coat4", #"This is *his* coat\."#),
            (".,2 .c>e;l6", #"*Be careful*\!"#),
            (".96.t[n", #"\.into town"#),
            (",give x 6..hm1 n 6.me6", #"Give it to *him\, not to me*\!"#),
            (",0.default", #"By *default*"#),
            (".,0.,george6", #"*By George*\!"#),
            // Joined "To err" makes "human" the fourth word (II §10b).
            ("..,6]r is .human4", #"*To err is human*\."#),
            (".,hel,'lo6", #"*Hel*lo\!"#),
            ("8.,help60 ! boy yell$4", #"\"*Help*\!\" the boy yelled\."#),
            (".,/op--.,n[6", #"*Stop* \-\- *Now*\!"#),
            ("HE--.HIS", #"he \-\- *his*"#),
            (".&_/or", #"*and*\/or"#),
            (".&_/.or", #"*and*\/*or*"#),
            ("_.cat sat", "**cat** sat"),
            (#"_..one two ?ree f\r _.five4"#, #"**one two three four five**\."#),
            (".zoo sat", "*zoo* sat"),
            ("_.zoo sat", "**zoo** sat"),
            (".,zoo is", "*Zoo* is"),
            // liblouis's own signs before punctuation: the termination sign,
            // read, and ⠨, which before a comma it reads as ">", left.
            (".s.d,'1 ;x", #"*sound*\, x"#),
            (#".."o two ?ree f\r .five.1 six"#, #"*one two three four five*\> six"#),
        ], ebaeContracted)
    }

    /// Uncontracted EBAE reads the single italic sign before "cat"
    /// and "kite" too. A passage's last sign before "five"
    /// or "all" ends it. A bold word in an italic passage, and
    /// "*ABCs*", whose termination sign ends only the capitals, keep theirs.
    func testUncontractedEBAEReadsItsWordsAsBeforeWithTheEmphasisItCanTell() throws {
        try assertReads([
            (";a .cat sat", "a *cat* sat"),
            ("..one two three four .five1 six", #"*one two three four five*\, six"#),
            ("..it was not at .all4", #"*it was not at all*\."#),
            (".one .two .three four", "*one two three* four"),
            (".,march", "*March*"),
            ("8.,help60 the boy yelled4", #"\"*Help*\!\" the boy yelled\."#),
            (".cat,''s", #"*cat*\'s"#),
            ("_..one two three four _.five4", #"**one two three four five**\."#),
            (".kite flew", "*kite* flew"),
            ("..one _.two three four .five six", #"*one* ***two*** *three four five* six"#),
            ("..no more of the .zoo4", #"*no more of the zoo*\."#),
            (".,,abc,'s", "*ABCs*"),
        ], ebaeUncontracted)
    }

    /// BANA Braille Formats 2011 §5.1.4 gives italic followed by bold
    /// for the two together. Neither sign extends to the next word.
    func testAmericanBoldItalicOrderAndPassage() throws {
        for table in [ebaeUncontracted, ebaeContracted] {
            try assertReads([
                ("._.cat sat", "***cat*** sat"),
                ("._..cat sat on ._.mat now", "***cat sat on mat*** now"),
                ("..cat sat .dog", #"*cat sat \.dog*"#),
                ("..cat sat on .dog now", "*cat sat on dog* now"),
            ], table)
        }
    }

    /// Count words for II §10b. A dash alone adds no word, but the
    /// words on either side still count when there are no blanks.
    func testAmericanClosingItalicCountsWordsInsteadOfSpaces() throws {
        for table in [ebaeUncontracted, ebaeContracted] {
            try assertReads([
                ("..old cat--old .doc sat", #"*old cat \-\- old doc* sat"#),
                ("..he saw his--.dog run", #"*he saw his \-\- dog* run"#),
                ("..cat_/dog food .guide", #"*cat\/dog food guide*"#),
                ("..old dog toy_/.kit", #"*old dog toy\/kit*"#),
            ], table)
            try assertReadsWords([
                ("..one -- two .cat", "one  --  two .cat"),
                ("..one ''' two .cat", "one . . . two .cat"),
            ], table)
        }
        try assertReads([("..6! r$ .coat n[", "*to the red coat* now")], ebaeContracted)
    }

    /// liblouis's bold sign before italic's is not read as bold italic.
    /// ⠸⠨⠨ is a bold passage's sign,
    /// and more ⠨ than that are left to liblouis. Its words read as before,
    /// whatever the emphasis.
    func testLiblouisBoldItalicSignsKeepTheirWords() throws {
        try assertReadsWords([
            ("_..cat sat", "cat sat"),
            ("_..one _..two three", "one two three"),
            ("_....one two three four _..five._.1 six", "one two three four five, six"),
        ], ebaeUncontracted)
    }

    /// EBAE XIII §41c lets a sign follow any of the three joined words.
    /// It can mark "me" or "my" there, including at the end of a passage.
    func testItalicMWordAfterToIntoOrBy() throws {
        try assertReads([
            ("give x 6.me", "give it to *me*"), ("96.my coat", "into *my* coat"),
            ("0.my side", "by *my* side"), ("..give x 6.me n[", "*give it to me* now"),
        ], ebaeContracted)
        try readingByLiblouis(alone: true) {
            try assertReadsWords([(",give x 6..hm1 n 6.me6", "Give it to him, not to µe!")], ebaeContracted)
        }
    }

    /// Contracted EBAE joins words that print spaces apart. "into" joined
    /// to "into" before "mother" (⠔⠖⠔⠖⠐⠍) reads as before, ".into", since ⠨
    /// before "in" is liblouis's period; a bold passage of joined words
    /// ("to the", "into out") reads as one; and ⠨⠅, which liblouis writes
    /// both for "=" and for "knowledge" emphasized, reads "=", ending a
    /// passage open before it.
    func testContractedEBAEReadsJoinedWordsAndTheKnowledgeSign() throws {
        try assertReads([
            (#".9696"m"#, #"\.into into mother"#),
            ("_..g 6! _./ore n[", "**go to the store** now"),
            (#"_.."n 96\ _.d "y"#, "**name into out do** young"),
            (#".."o two ?ree .k n["#, #"*one two three* \= now"#),
            (".k n[", #"\= now"#),
        ], ebaeContracted)
    }

    /// The verifier's cases (October 24, 2026), which the pass read with
    /// other words than main (e110d985), read main's words. A: contracted
    /// EBAE reads "(" ⠶ and "be" ⠆ together as "}" once a passage or bold
    /// sign between them is gone ("}from the old one went)", "}can)"), so
    /// the safety net reads them as liblouis does alone, without their
    /// emphasis. B: double capitals begun inside a word end at their
    /// termination sign, which the pass had taken for emphasis's ("X-RAYS").
    /// C: a termination sign left out had joined a word's parts into one
    /// contraction ("perhapsaps", "besideide"), and turned main's "c't"
    /// into "can't"; it is kept for liblouis now. B and C keep their
    /// emphasis.
    func testTheVerifiersCasesReadMainsWords() throws {
        try assertReads([
            (#"7..2f ! old "o .w5t7"#, #"\(before the old one went\)"#),
            ("7_.2c7", #"\(because\)"#),
            (#"7_..2f ! old "o _.w5t7"#, #"\(before the old one went\)"#),
            (".;,x-,,ray,'s", #"*X\-RAYs*"#),
            (".,mc,,donald,'s", "*McDONALDs*"),
            (".p],'haps", "*per*haps"),
            ("_.2,'side", "**be**side"),
            ("a _.c,''t", #"a **c**\'t"#),
        ], ebaeContracted)
        try assertReads([
            (".;,x-,,ray,'s", #"*X\-RAYs*"#),
            (".,mc,,donald,'s", "*McDONALDs*"),
            (".per,'haps", "*per*haps"),
            ("_.be,'side", "**be**side"),
        ], ebaeUncontracted)
    }

    /// The safety net takes only its own paragraph's emphasis: a paragraph
    /// whose words the pass would change reads as liblouis reads it alone,
    /// with no emphasis, while the next one, whose signs the pass leaves out
    /// without changing a word, keeps the emphasis they mark.
    func testTheSafetyNetTakesOnlyItsOwnParagraphsEmphasis() throws {
        let paragraphs = [#"7..2f ! old "o .w5t7"#, ".,mc,,donald,'s is"].map { EmphasizedText(brailleCells($0)) }
        let print = try BrailleTranslator.translate(paragraphs, table: ebaeContracted, direction: .brailleToPrint, workingIn: work)
        XCTAssertEqual(print.map(BrailleBookReader.markdownLine(of:)), [#"\(before the old one went\)"#, "*McDONALDs* is"])
        XCTAssertFalse(print.first?.hasEmphasis ?? true)
    }

    /// Compare 3,000 seeded BANA sentences in each EBAE table against
    /// liblouis alone, allowing only known differences in spelling and
    /// punctuation where the pass corrects a sign. At least two in three
    /// must keep emphasis. Before the safety net, the verifier's 24,000 such
    /// sentences read other words in 52 (October 24, 2026). On the Mac a third
    /// table is read too: en-us-g2.ctb, which en_US.tbl includes and
    /// TextMouth does not offer, through the bundled helper by its file name.
    func testBANAEmphasisReadsLiblouissOwnWords() throws {
        var tables: [(name: String, file: String?)] = [(ebaeUncontracted, nil), (ebaeContracted, nil)]
        // Mac only: en-us-g2.ctb by its file name through the helper (withHelper); the iPhone compiles only the catalog's tables.
        #if os(macOS)
        tables.append((ebaeContracted, "en-us-g2.ctb"))
        #endif
        for table in tables {
            let label = table.file ?? table.name
            let pieces = BANASentenceGenerator.pieces
            let braille = try readingByLiblouis(alone: false, file: table.file) {
                try BrailleTranslator.translate(pieces, table: table.name, direction: .printToBraille, workingIn: work)
            }
            var generator = BANASentenceGenerator(
                seed: 20_261_024, braille: Dictionary(zip(pieces, braille), uniquingKeysWith: { first, _ in first }),
                contracted: table.name == ebaeContracted
            )
            let sentences = (0..<3_000).map { _ in EmphasizedText(generator.sentence()) }
            let read = try readingByLiblouis(alone: false, file: table.file) {
                try BrailleTranslator.translate(sentences, table: table.name, direction: .brailleToPrint, workingIn: work)
            }
            let alone = try readingByLiblouis(alone: true, file: table.file) {
                try BrailleTranslator.translate(sentences, table: table.name, direction: .brailleToPrint, workingIn: work)
            }
            // liblouis alone reads an emphasized word that begins with m as
            // "µ" and the rest (the sentences hold no print "µ"); the pass
            // reads the sign, except after a number, where a unit is likelier
            // (November 13, 2026, `is_sign_before_m_word`). So "µ" is "m" in
            // both readings.
            let micro = { (text: String) in text.replacingOccurrences(of: "\u{B5}", with: "m") }
            // It reads the dash between a number and a letter from a to j as a
            // short one, "100–aunt", which the helper reads as it does after a
            // word, "100 -- aunt" (December 25, 2026); so both are one dash.
            let dash = { (text: String) in text.replacingOccurrences(of: "\u{2013}", with: " -- ") }
            // liblouis alone also reads "ing" and a hyphen before another hyphen
            // as "±" and a hyphen ("someth±-aunt"), which the helper's own fix
            // reads as "ing" and a dash, spaced ("something -- aunt")
            // (November 13, 2026); so "±-" is "ing -- " in the alone reading.
            let plusMinus = { (text: String) in
                text.replacingOccurrences(of: "\u{B1}-", with: "ing -- ").replacingOccurrences(of: "\u{B1}", with: "ing-")
            }
            // liblouis alone reads the two cells of ");" and those of "(be" as
            // its own "}", which no sentence holds, "}you)" for "(beyond)". The
            // helper's own fix reads what they are (December 21, 2026), so such a
            // word has to hold no brace, and every other word has to be the same.
            // The generator writes no leading periods or equals signs.
            // Each word can lose one such period or recover k in "kite"
            // or "knowledge". The three lower words have their own
            // exact readings. Everything else, including case, must agree.
            func sameWord(_ word: Substring, _ old: Substring) -> Bool {
                if word == old || (old.contains("}") && !word.contains("}")) { return true }
                // Only these three lower words occur in the generator.
                if table.name == ebaeContracted &&
                    ((old == ".\"" && word == "his") || (old == ".(" && word == "were") ||
                     (old == ".en" && word == "enough")) { return true }
                // The generator has "child" and no abbreviation "ch".
                // A letter sign before the dash in "X-RAYs--child"
                // makes liblouis read "ch". Keep all punctuation.
                if old.hasPrefix("ch"), old.dropFirst(2).first?.isLetter != true,
                   word == "child" + String(old.dropFirst(2)) { return true }
                let prefix = String(old).commonPrefix(with: String(word))
                let rest = old.dropFirst(prefix.count)
                if rest.first == ".", let letter = rest.dropFirst().first, "abcdefghij".contains(letter) {
                    return word == prefix + String(rest.dropFirst())
                }
                return (rest.hasPrefix("=ite") || rest.hasPrefix("=nowledge")) && word == prefix + "k" + String(rest.dropFirst())
            }
            let changed = zip(read, alone).compactMap { reading, uncorrected -> (String, String)? in
                let actual = micro(dash(reading.text))
                // The generator always uses two cells for a dash. Only
                // liblouis's reading drops one before spelled-out "his".
                let original = micro(dash(plusMinus(uncorrected.text)))
                    .replacingOccurrences(of: " - his", with: " -- his")
                guard actual != original else { return nil }
                let words = actual.split(separator: " ")
                let old = original.split(separator: " ")
                if words.count == old.count && zip(words, old).allSatisfy(sameWord) { return nil }
                return (actual, original)
            }
            XCTAssertEqual(read.count, sentences.count, label)
            XCTAssertEqual(alone.count, sentences.count, label)
            XCTAssertEqual(changed.count, 0, "\(label): \(changed.prefix(5))")
            XCTAssertGreaterThan(read.filter(\.hasEmphasis).count, sentences.count * 2 / 3, label)
        }
    }

    /// What is no sign is read as none. ⠨ inside a number is its decimal
    /// point (BANA's Rule VII.28.f: 8.93 is ⠼⠓⠨⠊⠉), so 3.5 is in italics only
    /// with a sign before the whole number (Rule II.10.a); liblouis alone
    /// reads it as "3.e" (B147). ⠨ beginning a contraction inside a word
    /// ("sound", "bound") stays part of the contraction. A standalone
    /// ⠨⠅ stays liblouis's "=".
    func testEBAELeavesWhatIsNoSign() throws {
        try assertReads([(".#c.e", #"*3\.5*"#), ("#c.e", #"3\.5"#)], ebaeUncontracted)
        try assertReads([("! .#c.e cats", #"the *3\.5* cats"#), ("! #c.e cats", #"the 3\.5 cats"#)], ebaeContracted)
        try assertReadsWords([(";a .k ;b", "a = b")], ebaeUncontracted)
        try assertReads([(".s.d is", "*sound* is"), ("a .b.d book", "a *bound* book"), ("a .k ;b", #"a \= b"#)], ebaeContracted)
    }

    /// The review's plain sentences (October 24, 2026), each written and
    /// read back in both EBAE tables, read back as their print, as main read
    /// them; the pass had read "5 µg" as "5 *m;g*", "x >= y" as "x *1=* y",
    /// and "(=)" as "(*knowledge*)".
    func testTheReviewsSymbolSentencesReadBackAsTheirPrint() throws {
        let sentences = ["5 \u{B5}g", "x >= y", "x == y", "(=)", ">quoted", "a->b", "km/\u{B5}s", "\u{B5}", "[=]", "a -- =b",
                         "go to =x", "into >y", "by \u{B5}",
                         // Micro before a unit, as liblouis writes it (⠨⠍⠰⠍, ⠨⠍⠰⠛, ⠨⠍⠰⠠⠇, ⠨⠍⠍⠕⠇).
                         "(\u{B5}m)", "\u{B5}g/mL", "a few \u{B5}m", "\u{B5}L", "5 \u{B5}mol"]
        for table in [ebaeUncontracted, ebaeContracted] {
            let braille = try BrailleTranslator.translate(sentences, table: table, direction: .printToBraille, workingIn: work)
            XCTAssertEqual(try BrailleTranslator.translate(braille, table: table, direction: .brailleToPrint, workingIn: work), sentences, table)
        }
    }

    /// An italic passage across `BrailleTranslator`'s cut of a paragraph of
    /// more than 4,000 cells, as BANA writes it (⠨⠨ before its first word,
    /// ⠨ before its last), reads its words exactly: the piece after the cut
    /// has no opening sign, so its words come back plain but for the last,
    /// whose sign is read alone, and no sign is read as print.
    func testAPassageAcrossTheCutReadsItsWords() throws {
        let passage = "one two three four five six seven eight nine ten eleven twelve"
        let braille = String(repeating: "zoo ", count: 985) + ".." + passage + " .zebra1 six"
        let expected = String(repeating: "zoo ", count: 985) + passage + " zebra, six"
        XCTAssertGreaterThan(braille.count, BrailleTranslator.maximumPieceScalars)
        for table in [ebaeUncontracted, ebaeContracted] {
            let print = try read(braille, table)
            XCTAssertEqual(print.text, expected, table)
            XCTAssertTrue(print.hasEmphasis, table)
        }
    }

    /// Plain print with the signs liblouis's EBAE writes with ⠨ (a period
    /// before a word, "=", ">", "µ") at a word's start, after "(", "[", a
    /// quotation mark, a dash, a hyphen, or a slash, and after a joined
    /// "to", "into", or "by", with numbers and hyphens, written and read
    /// back, reads back as its print: 3,000 seeded sentences in each EBAE
    /// table, every one of which main (e110d985) read back exactly too. The
    /// pass read only 175 of them back exactly before the review's fix
    /// (October 24, 2026), taking the signs for emphasis.
    func testPlainEBAEWithSymbolsReadsBackAsItsPrint() throws {
        var generator = SymbolSentenceGenerator(seed: 20_261_024)
        let sentences = (0..<3_000).map { _ in generator.sentence() }
        for table in [ebaeUncontracted, ebaeContracted] {
            let braille = try BrailleTranslator.translate(sentences, table: table, direction: .printToBraille, workingIn: work)
            let print = try BrailleTranslator.translate(braille, table: table, direction: .brailleToPrint, workingIn: work)
            let changed = zip(sentences, print).filter { $0 != $1 }
            XCTAssertEqual(print.count, sentences.count, table)
            XCTAssertEqual(changed.count, 0, "\(table): \(changed.prefix(5).map { "\($0.0) → \($0.1)" })")
        }
    }

    /// Computer braille, between EBAE's indicators ⠸⠬ and ⠸⠱ (liblouis's
    /// around a web or mail address), holds no emphasis sign: its ⠨ is a
    /// period, kept even where the address is a passage's last word, whose
    /// periods had been taken for liblouis's end sign ("a*b.com").
    func testEBAELeavesComputerBrailleAsItIs() throws {
        try assertReads([
            (#".."o two ?ree ._+a.b.com_: n["#, #"*one two three a\.b\.com* now"#),
            ("see _+a.b.com_: n[", #"see a\.b\.com now"#),
        ], ebaeContracted)
        try assertReads([("..one two three ._+a.b.com_: now", #"*one two three a\.b\.com* now"#)], ebaeUncontracted)
    }

    // Mac only: this Mac's own tables, which the iPhone does not have.
    #if os(macOS)
    /// The EBAE pass runs only where EBAE's signs mean emphasis. This Mac's
    /// Bharati tables also write italic as ⠨ before a word, but read ⠨ as
    /// the letter "kh", which the pass dropped from every word it began
    /// (review, October 24, 2026): Punjabi "ਖਾਣਾ ਖਾਓ" came back "ਆਣਾ ਆਓ".
    /// Each word, written and read back, reads as main read it: the Punjabi
    /// exactly, and Hindi "खेल" as liblouis itself reads it with this Mac's
    /// table. Skips a table this Mac does not offer.
    func testTheEBAEPassLeavesTheBharatiTablesAlone() throws {
        // liblouis's own reading of Hindi "खेल" changed with macOS's tables:
        // those of macOS 26 (liblouis 3.34.0) read it back as ".एल", those of
        // macOS 27 (liblouis 3.37.0) as it is written (TL33).
        let hindiReadBack = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 ? "खेल" : ".एल"
        let cases: [(table: String, print: String, readBack: String)] = [
            ("mac:pa.tbl", "ਖਾਣਾ ਖਾਓ", "ਖਾਣਾ ਖਾਓ"),
            ("mac:pa.tbl", "ਖੇਡ", "ਖੇਡ"),
            ("mac:pa.tbl", "ਖਿੜਕੀ ਖੋਲ੍ਹੋ", "ਖਿੜਕੀ ਖੋਲ੍ਹੋ"),
            ("mac:hi.tbl", "खेल", hindiReadBack),
        ]
        let offered = cases.filter { BrailleTableCatalog.table(withID: $0.table) != nil }
        try XCTSkipIf(offered.isEmpty, "This Mac offers neither pa.tbl nor hi.tbl (\(BrailleTableCatalog.macTablesFolder.path))")
        for sample in offered {
            let braille = try BrailleTranslator.translate([sample.print], table: sample.table, direction: .printToBraille, workingIn: work)
            let print = try BrailleTranslator.translate(braille, table: sample.table, direction: .brailleToPrint, workingIn: work)
            XCTAssertEqual(print, [sample.readBack], sample.table)
        }
    }
    #endif

    // MARK: - UEB

    /// Contracted UEB reads the contraction before a terminator as the word
    /// it is: the review's six cases (E1), as liblouis writes them, which
    /// read "p", "K", "c", a double quote, a prime, and "en" before; bold's
    /// terminator ⠘⠄ as italic's ⠨⠄, and both in a row for bold italic
    /// (which read "***p***"). "people's" and "can't", each one rule, are
    /// split where the emphasis ends. A terminator inside a word ("*the*n",
    /// "un*believ*able") ends the emphasis there, as it did.
    func testContractedUEBReadsTheContractionBeforeATerminator() throws {
        try assertReads([
            (".1p.''s sake", #"*people*\'s sake"#),
            ("! .1,k.''s keep]", #"the *Knowledge*\'s keeper"#),
            ("a .1c.''t", #"a *can*\'t"#),
            ("gave !m .7all ( 8.' ?+s", "gave them *all of his* things"),
            (#".7t !y 7.' "h"#, "*that they were* here"),
            (".7,x 0 5.'", "*It was enough*"),
            ("!y .1w]e.'1 &", #"they *were*\, and"#),
            ("^1p^''s sake", #"**people**\'s sake"#),
            ("gave !m ^7all ( 8^' ?+s", "gave them **all of his** things"),
            ("! ^1.1p.'^''s sake", #"the ***people***\'s sake"#),
            (".1!.'n", "*the*n"),
            ("un.1believ.'able", "un*believ*able"),
        ], uebContracted)
    }

    /// UEB braille without a terminator reads as liblouis reads it, where its
    /// words need no cure: a word indicator (⠨⠂) and a symbol indicator (⠨⠆) mark
    /// their word and letter, and plain braille reads plain.
    func testUEBWithoutATerminatorReadsAsBefore() throws {
        try assertReads([
            (".1p is", "*people* is"),
            (".2a ;b", "*a* b"),
            ("= ! p's sake", #"for the people\'s sake"#),
        ], uebContracted)
    }
}

/// The seeded plain sentences of
/// `BrailleEmphasisReadingTests.testPlainEBAEWithSymbolsReadsBackAsItsPrint`:
/// words, numbers, hyphenated pairs, and the signs liblouis's EBAE writes
/// with ⠨ ("=", ">", "µ", and a period before a word) where a word begins,
/// after opening punctuation, a slash, a dash, or a joined "to", "into", or
/// "by". The tokens are those liblouis reads back exactly on main: a period
/// stands only before a word beginning a to j (before other letters liblouis
/// drops it), and numbers never stand beside a dash (liblouis reads "10 --"
/// as an en dash). No compound's words begin alike: "more-milk" is a stammered
/// "m-milk", which has no letter sign (Rule II.13.a). Seeded, so the sentences
/// are the same on every run.
private struct SymbolSentenceGenerator {
    private var random: SeededRandom

    private static let words = [
        "cat", "sat", "on", "mat", "kite", "more", "mom", "zoo", "dog", "ice", "hello", "jam", "bad", "fig",
        "good", "egg", "aunt", "city", "day", "here", "there", "under", "young", "town", "go", "said", "milk",
    ]
    private static let wordsFromAToJ = ["cat", "dog", "ice", "hello", "jam", "bad", "fig", "good", "egg", "aunt", "city"]
    private static let symbols = ["=", ">", "\u{B5}"]
    private static let openers = ["(", "[", "\""]
    private static let closers = [")", "]", "\""]
    private static let joined = ["to", "into", "by"]
    private static let numbers = [3, 5, 10, 25, 100, 2024]

    init(seed: UInt64) {
        random = SeededRandom(seed: seed)
    }

    /// `symbol` glued to `word`; a micro sign stands before no word of
    /// letters ("µzoo"), where braille cannot tell it from an emphasized word
    /// beginning with m, which the pass reads as emphasis, and before a unit
    /// ("µL") liblouis's own reading of the words after it in the same record
    /// is not exact (it read "good" after a dash as "gd"), so the micro signs
    /// before units are in `testTheReviewsSymbolSentencesReadBackAsTheirPrint`.
    private func attached(_ symbol: String, _ word: String) -> String {
        symbol == "\u{B5}" ? ">" + word : symbol + word
    }

    /// One token; a number is a word in a sentence with dashes.
    private mutating func token(dashes: Bool) -> String {
        let kind = random.pick(10)
        let word = random.element(of: Self.words)
        let symbol = random.element(of: Self.symbols)
        switch kind {
        case 0...2:
            return word
        case 3:
            let number = String(random.element(of: Self.numbers))
            return dashes ? word : number
        case 4:
            let second = random.element(of: Self.words)
            return word.prefix(1) == second.prefix(1) ? word : word + "-" + second
        case 5:
            return attached(symbol, word)
        case 6:
            let k = random.pick(Self.openers.count)
            return Self.openers[k] + symbol + Self.closers[k]
        case 7:
            return random.element(of: Self.joined) + " " + attached(symbol, word)
        case 8:
            return "." + random.element(of: Self.wordsFromAToJ)
        default:
            return word + "/" + attached(symbol, random.element(of: Self.words))
        }
    }

    /// One sentence of three to seven tokens, a quarter of them joined by
    /// dashes.
    mutating func sentence() -> String {
        let dashes = random.pick(4) == 0
        let count = 3 + random.pick(5)
        return (0..<count).map { _ in token(dashes: dashes) }.joined(separator: dashes ? " -- " : " ")
    }
}

/// A 64-bit linear congruential generator (Knuth's MMIX constants), so that
/// seeded sentences are the same on every run.
private struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    /// A number from 0 to `count` less 1, from the next state's top 31 bits
    /// (0 when `count` is less than 1, rather than a trap).
    mutating func pick(_ count: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 33) % UInt64(max(count, 1)))
    }

    /// One of `items`, which is never empty here.
    mutating func element<Item>(of items: [Item]) -> Item {
        items[pick(items.count)]
    }
}

/// Seeded braille sentences with emphasis signs as BANA writes them, for
/// `BrailleEmphasisReadingTests.testBANAEmphasisReadsLiblouissOwnWords`
/// (verifier, October 24, 2026). Each has three to nine words: words that
/// begin with every kind of letter and contraction (among them the "be"
/// words, whose ⠆ contracted EBAE reads with a "(" before it as "}"),
/// capitals, whole and begun inside a word, numbers, and hyphenated words,
/// each liblouis's braille of the word alone in the table read
/// (`braille`); with parentheses, brackets, quotation marks, dashes, and
/// punctuation; in contracted braille, a "to", "into", or "by" joined to
/// its word; and italic and bold as BANA's EBAE writes them (Instruction
/// Manual for Braille Transcribing, lesson 15; Braille Formats, 2011): ⠨ or
/// ⠸⠨ before a word, after its opening punctuation, a dash, or a joined word
/// (or before the joined word, which marks it alone); ⠨⠨ or ⠸⠨⠨ before a
/// passage of four words or more, and ⠨ or ⠸⠨ before its last; and the
/// termination sign ⠠⠄ where emphasis ends inside a word.
private struct BANASentenceGenerator {
    /// The words, each translated alone.
    static let words = [
        "cat", "dog", "egg", "fig", "good", "hello", "ice", "jam", "bad", "city", "aunt", "kite", "knowledge",
        "more", "mother", "March", "lamp", "nest", "open", "people", "quiet", "rose", "sun", "tree", "under",
        "very", "wide", "yes", "zoo", "before", "because", "beside", "between", "below", "beyond", "behind",
        "the", "and", "for", "with", "of", "child", "can", "that", "his", "were", "enough", "perhaps",
        "little", "friend", "today", "Alice", "George", "NASA", "McDONALDs", "X-RAYs", "ABCs", "3", "25",
        "100", "blue-eyed", "well-known",
    ]

    /// Words emphasized in part: the part emphasized, then the rest, each
    /// translated alone, which the termination sign parts, as BANA writes
    /// "*per*haps".
    static let partWords: [(part: String, rest: String)] = [
        ("per", "haps"), ("be", "side"), ("be", "fore"), ("un", "done"), ("zoo", "keeper"), ("some", "thing"),
        ("ABC", "def"), ("over", "due"), ("re", "read"),
    ]

    /// Every piece of print whose braille the generator takes.
    static let pieces = words + partWords.flatMap { [$0.part, $0.rest] }

    /// The cells the generator writes itself, as EBAE writes them.
    private enum Cells {
        static let blank = "\u{2800}"
        static let sign = "⠨"
        static let boldPrefix = "⠸"
        static let termination = "⠠⠄"
        static let dash = "⠤⠤"
        /// Parentheses, brackets, and quotation marks: opening, closing.
        static let enclosures = [("⠶", "⠶"), ("⠠⠶", "⠶⠄"), ("⠦", "⠴")]
        /// A comma, a period, an exclamation mark, a question mark, and a
        /// semicolon.
        static let punctuation = ["⠂", "⠲", "⠖", "⠦", "⠆"]
        /// Contracted EBAE's "to", "into", and "by", joined to the next word.
        static let joinedWords = ["⠖", "⠔⠖", "⠴"]
        /// Contracted EBAE's words of one lower sign, "his", "were", and "enough",
        /// spelled out, as they are wherever they touch a mark, a dash, or another
        /// word (the NLS manual, 7.2a).
        static let spelledOut = ["⠦": "⠓⠊⠎", "⠶": "⠺⠻⠑", "⠢": "⠢⠳⠣"]
    }

    /// One word of a sentence, with its cells in the order they stand.
    private struct Word {
        /// Whether a dash, rather than a blank cell, joins it to the word
        /// before.
        var afterDash = false
        var opening = ""
        /// The sign before a joined word, which marks the joined word alone.
        var joinedSign = ""
        var joined = ""
        var sign = ""
        var cells: String
        var closing = ""
        /// Whether an emphasis already marks it, or a passage holds it.
        var marked = false

        /// All its cells.
        var braille: String { opening + joinedSign + joined + sign + cells + closing }
    }

    private var random: SeededRandom
    /// liblouis's braille of each of `pieces`, in the table read.
    private let braille: [String: String]
    /// Whether the table is contracted, so that "to", "into", and "by" join
    /// the words after them.
    private let contracted: Bool

    init(seed: UInt64, braille: [String: String], contracted: Bool) {
        random = SeededRandom(seed: seed)
        self.braille = braille
        self.contracted = contracted
    }

    /// One sentence, in braille.
    mutating func sentence() -> String {
        var words: [Word] = []
        for _ in 0..<(3 + random.pick(7)) {
            let word = random.element(of: Self.words)
            words.append(Word(cells: braille[word, default: ""]))
        }
        let count = words.count
        // Parentheses, brackets, or quotation marks around one to three words.
        if random.pick(2) == 0 {
            let first = random.pick(count)
            let (opening, closing) = random.element(of: Cells.enclosures)
            words[first].opening = opening
            words[min(count - 1, first + random.pick(3))].closing = closing
        }
        // A dash between two words, punctuation after one, and, contracted,
        // a joined word before one.
        if random.pick(4) == 0 { words[1 + random.pick(count - 1)].afterDash = true }
        if random.pick(3) == 0 { words[random.pick(count)].closing += random.element(of: Cells.punctuation) }
        if contracted && random.pick(3) == 0 { words[random.pick(count)].joined = random.element(of: Cells.joinedWords) }
        for index in words.indices where touchesAnotherSign(words, index) {
            words[index].cells = Cells.spelledOut[words[index].cells, default: words[index].cells]
        }
        // A letter before a full stop may be an initial or an outline's letter, "m.", and
        // no word (DR12): such a word gets a comma.
        for index in words.indices where words[index].cells.count == 1 && words[index].closing.hasPrefix("⠲") {
            words[index].closing = "⠂" + words[index].closing.dropFirst()
        }
        emphasize(&words)
        if random.pick(3) == 0 { emphasize(&words) }
        return words.enumerated().map { index, word in
            (index == 0 ? "" : word.afterDash ? Cells.dash : Cells.blank) + word.braille
        }.joined()
    }

    /// Whether a mark, a dash, or a joined word touches the word at `index`.
    private func touchesAnotherSign(_ words: [Word], _ index: Int) -> Bool {
        let word = words[index]
        let isBeforeDash = index + 1 < words.count && words[index + 1].afterDash
        return word.afterDash || isBeforeDash || !(word.opening + word.joined + word.closing).isEmpty
    }

    /// Marks `words` with one emphasis, italic or, one time in three, bold,
    /// in BANA's signs: a word, a passage of four words or more, part of a
    /// word, or a joined word alone. Words an emphasis marks already are
    /// left as they are.
    private mutating func emphasize(_ words: inout [Word]) {
        let prefix = random.pick(3) == 0 ? Cells.boldPrefix : ""
        let first = random.pick(words.count)
        let kind = random.pick(4)
        guard !words[first].marked else { return }
        switch kind {
        case 0 where words.count - first >= 4:
            let last = first + 3 + random.pick(words.count - first - 3)
            guard !words[first...last].contains(where: \.marked) else { return }
            for index in first...last { words[index].marked = true }
            words[first].sign = prefix + Cells.sign + Cells.sign
            words[last].sign = prefix + Cells.sign
        case 1:
            let split = random.element(of: Self.partWords)
            words[first].cells = braille[split.part, default: ""] + Cells.termination + braille[split.rest, default: ""]
            words[first].sign = prefix + Cells.sign
        case 2 where !words[first].joined.isEmpty:
            words[first].joinedSign = prefix + Cells.sign
        default:
            words[first].sign = prefix + Cells.sign
        }
        words[first].marked = true
    }
}
