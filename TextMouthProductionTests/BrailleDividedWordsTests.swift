import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Words and numbers divided between two lines of a braille book (DR07, B147):
/// one word again where the book's own words say so, a hyphen or a dash of the
/// print kept, and a doubtful one left as it is.
///
/// The books are made by liblouis, never by hand: each line's print is
/// translated by itself, so that a word's two halves have the contractions
/// a transcriber gives them (`rows(_:_:)`), or a word is translated whole and
/// its cells are cut, as a program does that divides finished braille
/// (`rows(_:cutting:after:_:_:)`). Each English code reads each book. The
/// rules a book cannot show are tested on print made up here, with no
/// translation (`BrailleDividedWords`).
final class BrailleDividedWordsTests: XCTestCase {
    /// Contracted Unified English Braille, and contracted English Braille,
    /// American Edition, the code of most older books.
    private let ueb = "en-ueb-g2.ctb"
    private let ebae = "en_US.tbl"
    private let british = "en_GB.tbl"

    /// The contracted English codes: these two, and British braille (B155),
    /// whose table a Mac without VoiceOver's braille tables lacks.
    private var codes: [String] {
        [ueb, ebae, british].filter { BrailleTableCatalog.table(withID: $0) != nil }
    }

    /// The folder the translations and the books are written in.
    private var work = URL(fileURLWithPath: "/var/empty", isDirectory: true)  // replaced in setUp

    override func setUpWithError() throws {
        work = try makeSandboxDirectory("BrailleDividedWords")
    }

    // MARK: - Helpers

    /// What the rest of each test book says: the words that settle the
    /// divided ones, "to-day" and "today" both, and no word that a test
    /// calls unknown.
    private let elsewhere = [
        "The lieutenant had more self-control today than his",
        "sister, who said to-day and today by turns. It astonished",
        "the altar boys, who were going to be in trouble.",
    ]

    /// The braille ASCII of each of `texts`, translated by itself.
    private func braille(_ texts: [EmphasizedText], _ table: String) throws -> [String] {
        try BrailleTranslator.translate(texts, table: table, direction: .printToBraille, workingIn: work)
            .map { brailleASCII($0.text) }
    }

    /// The rows of a paragraph whose lines of print are `lines`.
    private func rows(_ lines: [String], _ table: String) throws -> [String] {
        try braille(lines.map { EmphasizedText($0) }, table)
    }

    /// Two rows: `before` and the first `count` cells of `word`, with a
    /// hyphen, then the word's other cells and `rest`.
    private func rows(
        _ before: String, cutting word: EmphasizedText, after count: Int, _ rest: String, _ table: String
    ) throws -> [String] {
        let made = try braille([EmphasizedText(before), word, EmphasizedText(rest)], table)
        guard made.count == 3 else { return made }
        return ["\(made[0]) \(made[1].prefix(count))-", "\(made[1].dropFirst(count)) \(made[2])"]
    }

    /// A BRF of `pages`, each a list of paragraphs and each paragraph its
    /// rows, the first of them in cell 3; a page goes on the paragraph of
    /// the page before when its first paragraph is `goesOn`.
    private func brf(_ pages: [[[String]]], goesOn: Bool = false) throws -> URL {
        let made = pages.enumerated().map { page, paragraphs in
            var lines: [String] = []
            for (place, rows) in paragraphs.enumerated() {
                let isIndented = page == 0 || place > 0 || !goesOn
                lines += rows.enumerated().map { $0.offset == 0 && isIndented ? "  " + $0.element : $0.element }
            }
            return lines.joined(separator: "\r\n")
        }
        let url = work.appendingPathComponent("\(UUID().uuidString).brf")
        try Data((made.joined(separator: "\r\n\u{0C}") + "\r\n").utf8).write(to: url)
        return url
    }

    /// The print of the first paragraph of a book of `rows` and `elsewhere`,
    /// its words one space apart.
    private func firstParagraph(_ rows: [String], elsewhere: [String]? = nil, _ table: String) throws -> String {
        let url = try brf([[rows, try self.rows(elsewhere ?? self.elsewhere, table)]])
        let markdown = try BrailleBookReader.markdown(of: url, table: table)
        let text = try MarkdownDocParser.parseChapter(markdown: markdown, includeNavigationHeadings: true).text
        let paragraph = try XCTUnwrap(text.components(separatedBy: "\n\n").first)
        return paragraph.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Asserts that a paragraph of `lines`, in a book that also says
    /// `elsewhere`, reads as `expected` in each English code.
    private func assertReads(
        _ lines: [String], as expected: String, elsewhere: [String]? = nil, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        for table in codes {
            let reading = try firstParagraph(try rows(lines, table), elsewhere: elsewhere, table)
            XCTAssertEqual(reading, expected, table, file: file, line: line)
        }
    }

    // MARK: - The Book Has the Word

    /// A divided word the book has whole elsewhere is one word, whatever
    /// capitals either has.
    func testAWordTheBookHasElsewhereIsOneWordAgain() throws {
        try assertReads(
            ["Nobody on the pier had expected the lieu-", "tenant to wave back at the ferry."],
            as: "Nobody on the pier had expected the lieutenant to wave back at the ferry."
        )
        try assertReads(
            ["A letter had come from Mr. Quil-", "liam, but he was not at home."],
            as: "A letter had come from Mr. Quilliam, but he was not at home.",
            elsewhere: ["All of the QUILLIAM family kept bees."]
        )
    }

    /// A compound the book has elsewhere keeps its hyphen, and loses the
    /// space the line's end left in it.
    func testACompoundTheBookHasElsewhereKeepsItsHyphen() throws {
        try assertReads(
            ["He showed a remarkable degree of self-", "control when the kite came down."],
            as: "He showed a remarkable degree of self-control when the kite came down."
        )
    }

    /// A word the book has both ways, and one it has neither way, keep the
    /// hyphen they are read with, and lose the space, which no print has
    /// there and which Search in Book would need (FU85).
    func testADoubtfulWordKeepsItsHyphenAlone() throws {
        try assertReads(
            ["She would not hear of leaving to-", "day, whatever the weather did."],
            as: "She would not hear of leaving to-day, whatever the weather did."
        )
        try assertReads(
            ["They ate a whole loaf of pumper-", "nickel before the soup arrived."],
            as: "They ate a whole loaf of pumper-nickel before the soup arrived."
        )
    }

    /// The halves of a divided word are no evidence for themselves: a word
    /// divided twice the same way, and whole nowhere, keeps its hyphen.
    func testTheHalvesOfADividedWordSettleNothing() throws {
        try assertReads(
            ["They ate a whole loaf of pumper-", "nickel, and wished that the pumper-", "nickel had been fresh."],
            as: "They ate a whole loaf of pumper-nickel, and wished that the pumper-nickel had been fresh."
        )
    }

    /// With neither the word nor the compound in the book, the word's nearest
    /// relative settles it: "astonished" for "aston-/ishment".
    func testAWordsRelativeSettlesIt() throws {
        try assertReads(
            ["To the general and lasting aston-", "ishment of the band, it worked."],
            as: "To the general and lasting astonishment of the band, it worked."
        )
    }

    // MARK: - What a Long Book Lacks

    /// Different words of made-up letters, `count` of them: a long book's vocabulary for the test below.
    private func manyWords(_ count: Int) -> String {
        (0..<count).map { number in
            "q" + String(String(number, radix: 20).utf8.map { digit in
                // The digits 0 to 9 become a to j, and a to j become k to t.
                Character(Unicode.Scalar(digit < 58 ? digit + 49 : digit + 10))
            })
        }.joined(separator: " ")
    }

    /// In a long book that divides words, a word whose two halves are both no
    /// word of the book is one word again. One of the two conditions alone
    /// says nothing, nor does it for a compound, which has a word of the book.
    func testAWordOfNoWordsIsOneWordInALongBookThatDividesWords() {
        /// `count` words that begin with `beginning`, no two of them the same.
        func names(_ count: Int, _ beginning: String) -> [String] { (0..<count).map { beginning + String(UnicodeScalar(UInt8(97 + $0))) } }
        /// The print of "pumper-/nickel" and "mantel-/piece" after `count` other divided words that the book has whole
        /// elsewhere, and `compounds` that it has with their hyphen.
        func reading(divided count: Int, compounds: Int = 0, elsewhere: String) -> [String] {
            let firsts = names(count, "harbor"), lamps = names(compounds, "lantern")
            let words: [(first: String, second: String)] = firsts.map { ($0, "master") } + lamps.map { ($0, "post") }
                + [("pumper", "nickel"), ("mantel", "piece")]
            let prints = words.map { EmphasizedText("\($0.first)- \($0.second)") }
            let dividedWords = BrailleDividedWords(
                blocks: prints.map { .paragraph(text: brailleCells($0.text.uppercased())) },
                divisions: words.indices.map { BrailleDivision(blockIndex: $0, cellOffset: words[$0].first.count + 2) }
            )
            let known = firsts.map { $0 + "master" } + lamps.map { $0 + "-post" } + ["piece", elsewhere]
            let changes = dividedWords.changes(
                in: prints + [EmphasizedText(known.joined(separator: " "))],
                words: words.map { EmphasizedText($0.first + $0.second) }[...]
            )
            return prints.indices.suffix(2).map { BrailleDividedWords.making(changes[$0] ?? [], in: prints[$0], places: []).print.text }
        }
        XCTAssertEqual(reading(divided: 10, elsewhere: manyWords(5_000)), ["pumpernickel", "mantel-piece"])
        XCTAssertEqual(reading(divided: 9, elsewhere: manyWords(5_000)), ["pumper-nickel", "mantel-piece"], "a book that divides few words")
        XCTAssertEqual(
            reading(divided: 10, compounds: 10, elsewhere: manyWords(5_000)), ["pumper-nickel", "mantel-piece"], "a book with as many compounds there"
        )
        XCTAssertEqual(reading(divided: 10, elsewhere: manyWords(4_000)), ["pumper-nickel", "mantel-piece"], "a short book")
        XCTAssertEqual(
            reading(divided: 10, elsewhere: manyWords(5_000) + " nickel"), ["pumper-nickel", "mantel-piece"], "a word of the book"
        )
    }

    // MARK: - Hyphens and Dashes of the Print

    /// A hyphen that hangs at a line's end stays, with the space after it,
    /// though no hyphenated word follows, as in "first- or second".
    func testAHangingHyphenStays() throws {
        try assertReads(
            ["The badge had either five-", "or six-pointed stars on each side."],
            as: "The badge had either five- or six-pointed stars on each side."
        )
        try assertReads(
            ["Nobody knew whether it was over-", "or underdone."], as: "Nobody knew whether it was over- or underdone.",
            elsewhere: ["Take the one or the other."]
        )
    }

    /// A dash at a line's end joins nothing, though the book has the word its
    /// two sides would make ("forgotten"), in either code: ⠠⠤ in Unified
    /// English Braille, ⠤⠤ in English Braille, American Edition, which
    /// liblouis reads as two hyphens.
    func testADashAtALinesEndStays() throws {
        let lines = ["What the letter was really for\u{2014}", "gotten the next day, all the same."]
        for (table, dash) in [(ueb, "for\u{2014} gotten"), (ebae, "for -- gotten")] {
            let reading = try firstParagraph(
                try rows(lines, table), elsewhere: ["It was soon forgotten, as such letters are."], table
            )
            XCTAssertEqual(reading, "What the letter was really \(dash) the next day, all the same.", table)
        }
    }

    /// "ten- or twelve-year-old" is no "tenor", though the book has one: the
    /// hyphen stands for the end of the compound that comes. A word that is
    /// divided before its "or" is joined, with no compound after it.
    func testAHangingHyphenStaysThoughTheHalvesMakeAWord() throws {
        try assertReads(
            ["The part was sung by a boy, a ten-", "or twelve-year-old from the harbor."],
            as: "The part was sung by a boy, a ten- or twelve-year-old from the harbor.",
            elsewhere: ["No tenor could be found."]
        )
        try assertReads(
            ["The part was sung by a ten-", "or from the harbor."],
            as: "The part was sung by a tenor from the harbor.",
            elsewhere: ["No other tenor could be found."]
        )
    }

    /// An address keeps the hyphen it is divided at, since an address is
    /// divided with no hyphen added (Guidelines for Technical Material 2014,
    /// 17.2). It does so where the book has the word whole and a program may
    /// have added it: an address never loses a hyphen. Contracted
    /// Unified English Braille is the one code here that writes an address as
    /// it does any other word.
    func testAnAddressLosesNoHyphen() throws {
        let elsewhere = ["The boathouse was locked, and the harbormaster asleep."]
        for (lines, expected) in [
            (["The boats are at www.tide-", "tables.org each morning."], "The boats are at www.tide-tables.org each morning."),
            (["Ask at kite-", "strings@harbor.org about it."], "Ask at kite-strings@harbor.org about it."),
            (["It says so at www.boat-", "house.org on the sign."], "It says so at www.boat-house.org on the sign."),
            // A period that ends a sentence makes no address.
            (["They were asleep. The harbor-", "master. Nobody else."], "They were asleep. The harbormaster. Nobody else."),
        ] {
            XCTAssertEqual(try firstParagraph(try rows(lines, ueb), elsewhere: elsewhere, ueb), expected)
        }
    }

    // MARK: - Halves That Read as Something Else

    /// A half can be a short form when it stands alone: "al-" reads "also-"
    /// and "ac-" reads "according-". The word read whole tells that it is
    /// not, when the book has that word.
    func testAHalfThatIsAShortFormAloneReadsAsTheWordsLetters() throws {
        for table in codes {
            let altar = try rows("Three candles stood upon the", cutting: EmphasizedText("altar"), after: 2, "at noon.", table)
            XCTAssertEqual(try firstParagraph(altar, table), "Three candles stood upon the altar at noon.", table)
            // Without it, the half stays as liblouis reads it.
            XCTAssertEqual(
                try firstParagraph(altar, elsewhere: ["Nothing else was lit."], table),
                "Three candles stood upon the also-tar at noon.", table
            )
            let acquire = try rows("The harbor master hoped to", cutting: EmphasizedText("acquire"), after: 2, "a second boat.", table)
            XCTAssertEqual(
                try firstParagraph(acquire, elsewhere: ["They did acquire one."], table),
                "The harbor master hoped to acquire a second boat.", table
            )
        }
    }

    /// The signs for "ing" and, in English Braille American Edition, "ble"
    /// may begin a line in a divided word, and begin no word: a word goes on
    /// in one of them, whether or not the book has it elsewhere.
    func testAWordThatGoesOnInTheIngOrBleSignIsOneWord() throws {
        for table in codes {
            let going = try rows("All of the family was", cutting: EmphasizedText("yodeling"), after: 5, "on the beach.", table)
            XCTAssertEqual(going.last?.first, "+", "the second row does not begin with the sign for ing; \(table)")
            XCTAssertEqual(try firstParagraph(going, table), "All of the family was yodeling on the beach.", table)
        }
        let tumble = try rows("There would soon be a", cutting: EmphasizedText("tumble"), after: 3, "from the boat.", ebae)
        XCTAssertEqual(tumble.last?.first, "#", "the second row does not begin with the sign for ble")
        XCTAssertEqual(try firstParagraph(tumble, ebae), "There would soon be a tumble from the boat.")
    }

    /// A program can cut a word before a final-letter sign, which is a letter
    /// or a capital alone. The book's own words settle those.
    func testAWordCutBeforeAFinalLetterSignNeedsTheBooksWord() throws {
        for table in codes {
            let rows = try rows("She read of a new", cutting: EmphasizedText("invention"), after: 3, "by the harbor.", table)
            XCTAssertEqual(rows.last?.first, ";", "the second row does not begin with the sign for tion; \(table)")
            XCTAssertEqual(
                try firstParagraph(rows, elsewhere: ["The invention was a lamp."], table),
                "She read of a new invention by the harbor.", table
            )
            XCTAssertTrue(try firstParagraph(rows, table).contains("- "), "joined with nothing to say so; \(table)")
        }
        // "ance" ⠨⠑ is ".every" alone in English Braille American Edition, which makes no address "appear.every".
        let rows = try rows("He was glad of her", cutting: EmphasizedText("appearance"), after: 5, "by the harbor.", ebae)
        XCTAssertEqual(rows.last?.first, ".", "the second row does not begin with the sign for ance")
        XCTAssertEqual(
            try firstParagraph(rows, elsewhere: ["Her appearance was a surprise."], ebae), "He was glad of her appearance by the harbor."
        )
    }

    // MARK: - Numbers

    /// A number divided at its own hyphen has a number sign again on the next
    /// line (the Library of Congress's Instruction Manual for Braille
    /// Transcribing, 2009, 2.6b), and so has a number after a word's hyphen:
    /// only the space the line's end left goes.
    func testANumberDividedAtAHyphenLosesOnlyTheSpace() throws {
        try assertReads(
            ["Nobody mended the pier from 1960-", "62, and nobody minded."],
            as: "Nobody mended the pier from 1960-62, and nobody minded."
        )
        try assertReads(["The ferry was built in the mid-", "1960s."], as: "The ferry was built in the mid-1960s.")
    }

    /// A long number is divided after a comma, with a hyphen added and no
    /// number sign on the next line, where its digits are letters alone (the
    /// EBAE manual's own example, 2.6b; British Braille 2004, 6.5.2).
    func testANumberDividedAfterACommaIsOneNumber() throws {
        for (table, comma) in [(ebae, "1"), (british, "'")] where codes.contains(table) {
            let rows = try rows("The bees were said to have made", cutting: EmphasizedText("7,350,500,000"), after: 7, "trips.", table)
            XCTAssertTrue(rows.first?.hasSuffix(" #G\(comma)CEJ\(comma)-") ?? false, "\(rows)")
            XCTAssertEqual(rows.last?.hasPrefix("EJJ\(comma)JJJ "), true, "\(rows)")
            XCTAssertEqual(try firstParagraph(rows, table), "The bees were said to have made 7,350,500,000 trips.", table)
        }
    }

    /// What may be no number is left to the book's words: "-bled" at a line's
    /// start is a number sign and a 4, and a hyphen after a number may hang.
    func testWhatMayBeNoNumberIsLeft() throws {
        let rows = try rows("The water was", cutting: EmphasizedText("troubled"), after: 3, "that day.", ebae)
        XCTAssertEqual(rows.last?.hasPrefix("#D "), true, "\(rows)")
        XCTAssertEqual(try firstParagraph(rows, elsewhere: ["A troubled sea."], ebae), "The water was troubled that day.")
        XCTAssertEqual(try firstParagraph(rows, elsewhere: ["A calm sea."], ebae), "The water was trou- 4 that day.")
        try assertReads(["Along the road stood 40-", "and 50-year-old elms."], as: "Along the road stood 40- and 50-year-old elms.")
    }

    // MARK: - Capitals and Emphasis

    /// The sign for a word in capitals holds over the word's division, and
    /// liblouis ends it at the line's end: the joined word is all capitals.
    func testCapitalsGoOnOverTheDivision() throws {
        for table in codes {
            let rows = try rows(
                "The brass plate said", cutting: EmphasizedText("LIEUTENANT"), after: 6, "in worn letters.", table
            )
            XCTAssertEqual(try firstParagraph(rows, table), "The brass plate said LIEUTENANT in worn letters.", table)
        }
    }

    /// The sign for a word in italics holds over the division in the same
    /// way: the joined word is italic whole, and nothing after it is.
    func testItalicsGoOnOverTheDivision() throws {
        let word = "lieutenant"
        let italic = try XCTUnwrap(EmphasizedText(word, emphasis: Array(repeating: .italic, count: word.count)))
        let rows = try rows("It was the", cutting: italic, after: 6, "who waved.", ueb)
        XCTAssertTrue(rows.first?.contains(".1LIEU-") ?? false, "no italic sign before the word: \(rows)")
        let markdown = try BrailleBookReader.markdown(of: try brf([[rows, try self.rows(elsewhere, ueb)]]), table: ueb)
        XCTAssertTrue(markdown.hasPrefix("It was the *lieutenant* who waved"), markdown)
    }

    // MARK: - Pages

    /// A braille page that begins with the rest of a divided word begins at
    /// that word in the reader: no page begins inside a word, no word of the
    /// page is before it, and the text is the same with pages and without.
    func testAPageThatBeginsInADividedWordBeginsAtTheWord() throws {
        for table in codes {
            let lines = try rows(["Nobody on the pier had expected the lieu-", "tenant to wave back at the ferry."], table)
            let url = try brf([[Array(lines.prefix(1))], [Array(lines.suffix(1)), try rows(elsewhere, table)]], goesOn: true)
            let paged = try BrailleBookReader.markdown(of: url, table: table, includesPages: true)
            XCTAssertTrue(
                paged.hasPrefix("<!-- page: 1 -->\n\nNobody on the pier had expected the<!-- page: 2 -->\nlieutenant to wave"), paged
            )
            let plain = try BrailleBookReader.markdown(of: url, table: table)
            XCTAssertEqual(
                try MarkdownDocParser.parseChapter(markdown: paged, includeNavigationHeadings: true).text,
                try MarkdownDocParser.parseChapter(markdown: plain, includeNavigationHeadings: true).text, table
            )
        }
    }

    // MARK: - The Rules on Print Made Up Here

    /// The changes to `print`, the print of one paragraph of the braille
    /// ASCII `ascii` divided at the cells `offsets`, when each divided word
    /// reads whole as `words` says and the rest of the book is `elsewhere`.
    private func changes(
        _ ascii: String, at offsets: [Int], print: EmphasizedText, words: [String], elsewhere: String = ""
    ) -> [BrailleDividedWords.Change] {
        let dividedWords = BrailleDividedWords(
            blocks: [.paragraph(text: brailleCells(ascii)), .paragraph(text: brailleCells("X"))],
            divisions: offsets.map { BrailleDivision(blockIndex: 0, cellOffset: $0) }
        )
        XCTAssertEqual(dividedWords.texts.count, words.count)
        let made = dividedWords.changes(in: [print, EmphasizedText(elsewhere)], words: words.map { EmphasizedText($0) }[...])
        return made[0] ?? []
    }

    /// What is translated beside the blocks is each divided word's cells with
    /// the hyphen and the line's end left out, and no other hyphenated word's.
    func testEachDividedWordIsTranslatedWhole() {
        let dividedWords = BrailleDividedWords(
            blocks: [.paragraph(text: brailleCells("A")), .paragraph(text: brailleCells("ON AB- CD E- F GH- IJ"))],
            divisions: [BrailleDivision(blockIndex: 1, cellOffset: 7), BrailleDivision(blockIndex: 1, cellOffset: 19)]
        )
        XCTAssertEqual(dividedWords.texts.map { brailleASCII($0.text) }, ["ABCD", "GHIJ"])
        XCTAssertEqual(BrailleDividedWords(blocks: [.paragraph(text: brailleCells("AB- CD"))], divisions: []).texts, [])
    }

    /// The halves are found by counting the hyphens, so a hyphen that is not
    /// at a line's end is passed by, and print with another number of them
    /// than its cells is left as it is.
    func testPrintWithAnotherNumberOfHyphensIsLeft() {
        let print = EmphasizedText("on- or al- low")
        XCTAssertEqual(
            changes("ON- OR AL- LOW", at: [11], print: print, words: ["allow"], elsewhere: "allow onor"),
            [BrailleDividedWords.Change(range: 7..<14, text: EmphasizedText("allow"))]
        )
        XCTAssertEqual(changes("ON- OR AL- LOW", at: [11], print: EmphasizedText("on or al- low"), words: ["allow"], elsewhere: "allow"), [])
    }

    /// Two divisions side by side, where both could be joined, change the
    /// print once: the second's first half went into the first's word.
    func testAWordOverThreeLinesIsJoinedOnce() {
        XCTAssertEqual(
            changes("ON- TO- DAY", at: [4, 8], print: EmphasizedText("on- to- day"), words: ["onto-", "today"], elsewhere: "onto today"),
            [BrailleDividedWords.Change(range: 0..<7, text: EmphasizedText("onto-"))]
        )
    }

    /// No word is joined from a single letter, a stammer or a spelled word
    /// more often than a syllable, though the book has the word.
    func testASingleLetterIsNotJoined() {
        XCTAssertEqual(
            changes("A- BOUT", at: [3], print: EmphasizedText("a- bout"), words: ["about"], elsewhere: "about"),
            [BrailleDividedWords.Change(range: 0..<7, text: EmphasizedText("a-bout"))]
        )
    }

    /// Two words that would make a third side by side are not that word when
    /// their cells read whole say something else: "say-/so" is not "says".
    func testACompoundsCellsReadAsOneWordAreNotThatWord() {
        XCTAssertEqual(
            changes("SAY- S", at: [5], print: EmphasizedText("say- so"), words: ["says"], elsewhere: "says"),
            [BrailleDividedWords.Change(range: 0..<7, text: EmphasizedText("say-so"))]
        )
    }

    /// The changes move the pages after them with their words, and a page
    /// that begins inside a changed word to the space before the word.
    func testChangesMoveThePagesWithTheirWords() {
        let print = EmphasizedText("one al- low two be- low six")
        let changes = [
            BrailleDividedWords.Change(range: 4..<11, text: EmphasizedText("allow")),
            BrailleDividedWords.Change(range: 16..<23, text: EmphasizedText("below")),
        ]
        // A page at "one", "low", "two", the second "low", and "six".
        let made = BrailleDividedWords.making(changes, in: print, places: [0, 7, 11, 19, 23])
        XCTAssertEqual(made.print.text, "one allow two below six")
        XCTAssertEqual(made.places, [0, 3, 9, 13, 19])
        // With no word before it, a changed word's page begins the paragraph.
        let first = [BrailleDividedWords.Change(range: 0..<7, text: EmphasizedText("allow"))]
        XCTAssertEqual(BrailleDividedWords.making(first, in: EmphasizedText("al- low"), places: [3]).places, [0])
    }
}
