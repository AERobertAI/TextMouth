import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The braille table an eBraille book is read with (FMT40), chosen from the
/// braille systems its package document names: by the registry's code and
/// grade, by the contraction share of its braille when the code gives no grade,
/// and refused by name when TextMouth has no table for the code. The decisions
/// are made without a translation; the tests that ask liblouis what contracted
/// English braille writes alone (`testContractedEnglishWritesTheFiveWordsAsOneCellEach`)
/// are the one place the signs' cells are checked against a table.
final class EBrailleTableChoiceTests: XCTestCase {

    private let ueb2 = "en-ueb-g2.ctb"
    private let ueb1 = "en-ueb-g1.ctb"
    /// The blank cell, U+2800, that stands between two braille words.
    private let blank = "\u{2800}"

    // MARK: - Reading a Value

    /// A value is read without regard to case, to the space in "grade 2", or to
    /// how many spaces separate its words; the code is whatever precedes the
    /// grade or specialization.
    func testAValueIsReadLooselyIntoCodeGradeAndSpecialization() {
        let ueb2 = EBrailleTableChoice.System(code: "ueb", grade: .grade2, specialization: nil)
        XCTAssertEqual(EBrailleTableChoice.parse("ueb grade2"), ueb2)
        XCTAssertEqual(EBrailleTableChoice.parse("UEB grade 2"), ueb2, "the specification's own example")
        XCTAssertEqual(EBrailleTableChoice.parse("  Ueb   GRADE  2 "), ueb2)
        XCTAssertEqual(EBrailleTableChoice.parse("EBAE grade1"), .init(code: "ebae", grade: .grade1, specialization: nil))
        XCTAssertEqual(EBrailleTableChoice.parse("grade0"), .init(code: "", grade: .grade0, specialization: nil))
        XCTAssertEqual(EBrailleTableChoice.parse("UEB"), .init(code: "ueb", grade: nil, specialization: nil))
        XCTAssertEqual(EBrailleTableChoice.parse("CBC 6dot no-grade comp6"), .init(code: "cbc 6dot", grade: .noGrade, specialization: "comp6"))
        XCTAssertEqual(EBrailleTableChoice.parse("Nemeth no-grade math"), .init(code: "nemeth", grade: .noGrade, specialization: "math"))
        XCTAssertEqual(EBrailleTableChoice.parse("Danish-6dot-1993 grade2"), .init(code: "danish-6dot-1993", grade: .grade2, specialization: nil))
        XCTAssertEqual(EBrailleTableChoice.parse(""), .init(code: "", grade: nil, specialization: nil))
    }

    // MARK: - A Stated Table

    /// A code and grade the book states give their table, and the book is not
    /// said to be guessed. The tables are the two UEB tables and the two of
    /// English Braille, American Edition the pack holds.
    func testAStatedCodeAndGradeNameTheirTable() throws {
        let cases: [(String, String)] = [
            ("ueb grade2", ueb2), ("UEB grade 2", ueb2), ("ueb grade1", ueb1), ("UEB Grade 0", ueb1),
            ("ebae grade2", BrailleTableGuess.ebaeTableID), ("EBAE grade 1", "en-us-g1.ctb"),
        ]
        for (value, table) in cases {
            let choice = try EBrailleTableChoice.choose(systems: [value], settingTable: "setting.ctb") {
                XCTFail("the braille is not asked about when the book states its grade: \(value)")
                return 0
            }
            XCTAssertEqual(choice, EBrailleTableChoice.Choice(table: table, origin: nil), value)
        }
    }

    /// A value that states its grade wins over one that does not, wherever it
    /// stands, so no book is guessed that says what it is.
    func testAStatedValueWinsOverAGradelessOneWhereverItStands() throws {
        for systems in [["UEB", "ueb grade1"], ["ueb grade1", "UEB"]] {
            let choice = try EBrailleTableChoice.choose(systems: systems, settingTable: "setting.ctb") { 1 }
            XCTAssertEqual(choice, .init(table: ueb1, origin: nil), "\(systems)")
        }
        // A value for math or computer braille TextMouth cannot read is passed over for one it can.
        let choice = try EBrailleTableChoice.choose(systems: ["Nemeth no-grade math", "UEB grade2"], settingTable: "setting.ctb") { 0 }
        XCTAssertEqual(choice, .init(table: ueb2, origin: nil))
    }

    /// A book that names no system reads with the Braille setting's table, not
    /// guessed, as a plain BRF is.
    func testABookThatNamesNoSystemReadsWithTheSetting() throws {
        let choice = try EBrailleTableChoice.choose(systems: [], settingTable: ueb1) { 1 }
        XCTAssertEqual(choice, .init(table: ueb1, origin: nil))
    }

    // MARK: - A Guessed Table

    /// A code with no grade, as Treasure Island's "UEB", is decided by the
    /// braille: more than 2% of its words lone word signs is contracted, 2% or
    /// fewer uncontracted; either way the table is said to be a guess. The line
    /// is the design's guess, so each side of it is kept, and the line itself.
    func testACodeWithNoGradeIsDecidedByTheContractionShare() throws {
        XCTAssertEqual(EBrailleTableChoice.contractedShareLine, 0.02)
        let cases: [(share: Double, ueb: String, ebae: String)] = [
            (0.1480, ueb2, BrailleTableGuess.ebaeTableID),
            (0.0201, ueb2, BrailleTableGuess.ebaeTableID),
            (0.02, ueb1, "en-us-g1.ctb"),
            (0.0199, ueb1, "en-us-g1.ctb"),
            (0, ueb1, "en-us-g1.ctb"),
        ]
        for (share, ueb, ebae) in cases {
            XCTAssertEqual(try EBrailleTableChoice.choose(systems: ["UEB"], settingTable: "s") { share }, .init(table: ueb, origin: .guessed), "\(share)")
            XCTAssertEqual(try EBrailleTableChoice.choose(systems: ["ebae"], settingTable: "s") { share }, .init(table: ebae, origin: .guessed), "\(share)")
            // "no-grade" says the same as nothing.
            XCTAssertEqual(try EBrailleTableChoice.choose(systems: ["UEB no-grade"], settingTable: "s") { share }, .init(table: ueb, origin: .guessed), "\(share)")
        }
    }

    /// A value with no grade whose code TextMouth has no table for is passed
    /// over for a later one it can read, English or not, as a stated value is:
    /// the first readable value, in the book's order, is the one guessed.
    func testAGradelessValueWithNoTableGivesWayToALaterOne() throws {
        let zzb = BrailleTable(id: "zz-no.ctb", displayName: "z", indexName: nil, language: "zz", system: "zzb", contraction: .no, grade: nil)
        let cases: [(systems: [String], table: String)] = [
            (["Klingon", "UEB"], ueb2),
            (["Klingon", "ebae no-grade"], BrailleTableGuess.ebaeTableID),
            (["Klingon", "zzb"], "zz-no.ctb"),
            (["zzb", "UEB"], "zz-no.ctb"),
            (["Klingon", "Nemeth no-grade math", "zzb", "UEB"], "zz-no.ctb"),
        ]
        for (systems, table) in cases {
            let choice = try EBrailleTableChoice.choose(systems: systems, settingTable: "s", among: [zzb]) { 0.15 }
            XCTAssertEqual(choice, .init(table: table, origin: .guessed), "\(systems)")
        }
    }

    /// The share is the words made of the five signs alone, over all words: a
    /// sign with a mark beside it is a word and no hit, and so is any other word.
    func testTheContractedShareCountsLoneWordSigns() {
        let signs = EBrailleFixtures.cells("! & = ( )")
        // The cells of ⠮ ⠯ ⠿ ⠷ ⠾ in North American Braille ASCII are "!", "&", "=", "(", ")".
        XCTAssertEqual(signs, ["⠮", "⠯", "⠿", "⠷", "⠾"].joined(separator: blank))
        XCTAssertEqual(EBrailleTableChoice.contractedShare(of: [.paragraph(text: signs)]), 1)
        // Two words in ten: the lone ⠮ and ⠯. ⠮⠠ holds a sign and is no hit; ⠁ is a letter.
        let mixed = ["⠮", "⠁⠃", "⠯", "⠮⠠", "⠁", "⠃⠉", "⠙", "⠑⠋", "⠛", "⠓"].joined(separator: blank)
        XCTAssertEqual(EBrailleTableChoice.contractedShare(of: [.heading(level: 1, text: mixed)]), 0.2)
        // The blocks are one book; no words is no share.
        XCTAssertEqual(
            EBrailleTableChoice.contractedShare(of: [.paragraph(text: "⠮" + blank + "⠁"), .listItem(depth: 1, text: "⠁" + blank + "⠯")]), 0.5
        )
        // English Braille, American Edition runs "of the" together: a word of signs alone is a hit.
        XCTAssertEqual(EBrailleTableChoice.contractedShare(of: [.paragraph(text: "⠷⠮" + blank + "⠁⠃")]), 0.5)
        XCTAssertEqual(EBrailleTableChoice.contractedShare(of: []), 0)
        XCTAssertEqual(EBrailleTableChoice.contractedShare(of: [.paragraph(text: "")]), 0)
    }

    /// Contracted English braille writes the five words as one cell each, and
    /// the share of a text of it is far above the line, where the same text
    /// uncontracted has none: the two facts the guess rests on, asked of liblouis
    /// with both English codes' tables (Treasure Island measures 13.9%). The
    /// texts are invented.
    ///
    /// The second text pairs the words ("and the", "of the", "for the", "with
    /// the"), which English Braille, American Edition writes unspaced and Unified
    /// English Braille spaces. BANA's The ABCs of UEB, 3.5(b): "by and for the
    /// people" is ⠴⠯⠿⠮ ⠏ in EBAE and ⠃⠽ ⠯ ⠿ ⠮ ⠏ in UEB. ICEB's Rules of Unified
    /// English Braille (third edition, 2024), 10.3.1, page 119: "with a knowledge
    /// of and respect for the rules" is ⠾ ⠁ ⠅ ⠷ ⠯ ⠗⠑⠎⠏⠑⠉⠞ ⠿ ⠮ ⠗⠥⠇⠑⠎. Counting
    /// only a lone sign, EBAE's pairs measured no share at all (train 1207-0026);
    /// a word made of the signs alone counts.
    func testContractedEnglishWritesTheFiveWordsAsOneCellEach() throws {
        let folder = try makeSandboxDirectory("EBrailleSigns")
        let spaced = "The barrels and ledgers were counted, the harbour office saw a cousin with lamps, for pay, of course."
        let paired = "The barrels and the ledger of the harbour office were counted for the cousin with the lamp."
        /// The words of `cells` made of two or more of the signs alone: the
        /// pairs a table wrote unspaced.
        func pairs(in cells: String) -> Int {
            cells.unicodeScalars.split(separator: BrailleCells.blank)
                .filter { $0.count > 1 && $0.allSatisfy(EBrailleTableChoice.wordSigns.contains) }.count
        }
        for (contracted, uncontracted, writesPairs) in [(ueb2, ueb1, false), (BrailleTableGuess.ebaeTableID, "en-us-g1.ctb", true)] {
            let words = try BrailleTranslator.translate(
                ["the", "and", "for", "of", "with"], table: contracted, direction: .printToBraille, workingIn: folder
            )
            XCTAssertEqual(words.count, 5, contracted)
            for word in words {
                XCTAssertEqual(word.unicodeScalars.count, 1, "\(contracted): \(word)")
                XCTAssertTrue(word.unicodeScalars.first.map(EBrailleTableChoice.wordSigns.contains) ?? false, "\(contracted): \(word)")
            }
            XCTAssertEqual(Set(words.compactMap(\.unicodeScalars.first)), EBrailleTableChoice.wordSigns, contracted)

            let contractedCells = try BrailleTranslator.translate([spaced, paired], table: contracted, direction: .printToBraille, workingIn: folder)
            let plainCells = try BrailleTranslator.translate([spaced, paired], table: uncontracted, direction: .printToBraille, workingIn: folder)
            XCTAssertEqual(contractedCells.count, 2, contracted)
            XCTAssertEqual(plainCells.count, 2, uncontracted)
            for cells in contractedCells {
                XCTAssertGreaterThan(
                    EBrailleTableChoice.contractedShare(of: [.paragraph(text: cells)]), EBrailleTableChoice.contractedShareLine,
                    "\(contracted): \(BrailleCells.spaced(cells)) (an ASCII space in it: \(cells.contains(" ")))"
                )
            }
            for cells in plainCells {
                XCTAssertLessThanOrEqual(
                    EBrailleTableChoice.contractedShare(of: [.paragraph(text: cells)]), EBrailleTableChoice.contractedShareLine,
                    "\(uncontracted): \(BrailleCells.spaced(cells))"
                )
            }
            // The paired text is the case the share must read: EBAE runs the pairs
            // together (four, measured), UEB writes every sign alone.
            let pairedCells = contractedCells.last ?? ""
            if writesPairs {
                XCTAssertGreaterThan(pairs(in: pairedCells), 0, "\(contracted) spaced the pairs: \(BrailleCells.spaced(pairedCells))")
            } else {
                XCTAssertEqual(pairs(in: pairedCells), 0, "\(contracted) joined a pair: \(BrailleCells.spaced(pairedCells))")
            }
        }
    }

    // MARK: - Other Codes

    /// A code other than the English ones names the table of that system with
    /// the contraction its grade states: grade 2 fully contracted, grade 0 not at
    /// all, grade 1 not at all or in part. Without a grade it is guessed, the
    /// least contracted table.
    func testAnotherCodeNamesItsSystemsTableByGrade() throws {
        func table(_ id: String, _ contraction: Contraction) -> BrailleTable {
            BrailleTable(
                id: id, displayName: id, indexName: nil, language: "xx", system: "zzb", contraction: contraction, grade: nil
            )
        }
        let tables = [table("xx-full.ctb", .full), table("xx-part.ctb", .partial), table("xx-no.ctb", .no)]
        let other = BrailleTable(id: "yy.ctb", displayName: "y", indexName: nil, language: "yy", system: "yyb", contraction: .no, grade: nil)
        func choose(_ value: String) throws -> EBrailleTableChoice.Choice {
            try EBrailleTableChoice.choose(systems: [value], settingTable: "s", among: tables + [other]) { 1 }
        }
        XCTAssertEqual(try choose("ZZB grade2"), .init(table: "xx-full.ctb", origin: nil))
        XCTAssertEqual(try choose("zzb grade0"), .init(table: "xx-no.ctb", origin: nil))
        XCTAssertEqual(try choose("zzb grade1"), .init(table: "xx-no.ctb", origin: nil))
        XCTAssertEqual(try choose("zzb"), .init(table: "xx-no.ctb", origin: .guessed))
        XCTAssertEqual(try choose("zzb no-grade"), .init(table: "xx-no.ctb", origin: .guessed))
        XCTAssertEqual(try choose("yyb"), .init(table: "yy.ctb", origin: .guessed))
        // Grade 1 with no uncontracted table takes the partly contracted one.
        XCTAssertEqual(
            try EBrailleTableChoice.choose(systems: ["zzb grade1"], settingTable: "s", among: [table("xx-full.ctb", .full), table("xx-part.ctb", .partial)]) { 1 },
            .init(table: "xx-part.ctb", origin: nil)
        )
    }

    // MARK: - Refusals

    /// A code TextMouth has no table for, a grade it has none for, and a
    /// specialization it does not read refuse the book by naming the first
    /// value as the book writes it.
    func testACodeWithNoTableIsRefusedByName() {
        let tables: [BrailleTable] = []
        for value in ["Klingon grade2", "Klingon", "Nemeth no-grade math", "UEB grade2 music", "UEB no-grade comp6", "grade2", "  "] {
            XCTAssertThrowsError(
                try EBrailleTableChoice.choose(systems: [value, "Other grade1"], settingTable: "s", among: tables) { 1 }, value
            ) { error in
                XCTAssertEqual(error as? BrailleTranslator.Failure, .unknownTable(value), value)
            }
        }
    }

    /// The share is asked for only when a guess needs it, and an error it
    /// throws (the book could not be read) comes out as it is.
    func testTheShareIsAskedForOnlyWhenAGuessNeedsIt() {
        struct Unreadable: Error {}
        XCTAssertThrowsError(try EBrailleTableChoice.choose(systems: ["UEB"], settingTable: "s") { throw Unreadable() }) { error in
            XCTAssertTrue(error is Unreadable)
        }
        XCTAssertNoThrow(try EBrailleTableChoice.choose(systems: ["UEB grade1"], settingTable: "s") { throw Unreadable() })
    }
}
