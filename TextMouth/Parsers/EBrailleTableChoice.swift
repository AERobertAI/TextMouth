import Foundation

// MARK: - Choosing an eBraille Book's Table (FMT40)

/// How the braille table an eBraille book is read with is chosen
/// (`EBrailleReader`), from the braille systems its package document names
/// (`a11y:brailleSystem`, eBraille 1.0 §5.3.3.2).
///
/// A value follows the eBraille Braille Codes Registry's grammar, `code grade
/// [specialization]`: the grade one of `grade0`, `grade1`, `grade2`, or
/// `no-grade`, the specialization one of `comp8`, `comp6`, `math`, `music`, or
/// `phonetic`. The specification's own example writes "UEB grade 2", with
/// capitals and a space inside the grade, so a value is matched without regard
/// to either. The rules, in order:
/// 1. A value whose code and grade name a table TextMouth has gives that table,
///    and no one is told it was guessed: "ueb grade2" is contracted Unified
///    English Braille, "ueb grade1" uncontracted, "ebae grade2" and "ebae
///    grade1" the same two of English Braille, American Edition (the tables
///    `BardBraillePackage.tableID(brailleCode:contractionLevel:)` names), and
///    any other code is a table whose `system` is that code
///    (`BrailleTableCatalog`).
/// 2. A value for an English code with no grade, as Treasure Island's "UEB" is,
///    is decided by the braille itself: contracted braille writes "the", "and",
///    "for", "of", and "with" as one cell each, so when more than
///    `contractedShareLine` of the book's words are made of such cells alone the book is
///    read as contracted, and as uncontracted otherwise. The table is then a
///    guess, which Book Information says (`BrailleTableOrigin.guessed`).
/// 3. A value whose code TextMouth has no table for, or whose specialization
///    it does not read (computer braille, mathematics, music, phonetics), is
///    passed over for one it can read. A book with none refuses by naming its
///    first value, as an unknown braille table is refused
///    (`BrailleTranslation.Failure.unknownTable`).
enum EBrailleTableChoice {

    // MARK: - A Registry Value

    /// A registry grade.
    enum Grade: Equatable {
        /// No contractions are used.
        case grade0
        /// Only some contractions of the code are used; for English codes,
        /// uncontracted braille.
        case grade1
        /// Every contraction of the code is used.
        case grade2
        /// The code has no contractions or no grading system.
        case noGrade
    }

    /// What one `a11y:brailleSystem` value says.
    struct System: Equatable {
        /// The code, in lower case, such as "ueb"; the whole value when it
        /// holds no grade or specialization.
        var code: String
        /// The grade, nil when the value gives none.
        var grade: Grade?
        /// The specialization, in lower case, nil when the value gives none.
        var specialization: String?
    }

    /// The specializations the registry defines, which TextMouth has no table
    /// for.
    private static let specializations: Set<String> = ["comp8", "comp6", "math", "music", "phonetic"]

    /// The grade the lower-case registry word `word` names, or nil for any
    /// other word.
    private static func grade(named word: String) -> Grade? {
        switch word {
        case "grade0": return .grade0
        case "grade1": return .grade1
        case "grade2": return .grade2
        case "no-grade": return .noGrade
        default: return nil
        }
    }

    /// What the value `value` says: its words in lower case, with a grade
    /// written "grade 2" read as "grade2". The code is the words before the
    /// first grade or specialization.
    static func parse(_ value: String) -> System {
        var words = value.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        // "grade 2", as the specification's example writes it, is "grade2".
        var index = 0
        while index + 1 < words.count {
            if words[index] == "grade", ["0", "1", "2"].contains(words[index + 1]) {
                words.replaceSubrange(index...(index + 1), with: ["grade" + words[index + 1]])
            }
            index += 1
        }
        let split = words.firstIndex { grade(named: $0) != nil || specializations.contains($0) } ?? words.endIndex
        return System(
            code: words[..<split].joined(separator: " "),
            grade: words.lazy.compactMap(grade(named:)).first,
            specialization: words.first { specializations.contains($0) }
        )
    }

    // MARK: - The Table a Value Names

    /// The codes whose braille writes "the", "and", "for", "of", and "with" as
    /// a cell each, so that the share of such cells tells contracted braille
    /// from uncontracted (`contractedShare(of:)`): Unified English Braille and
    /// English Braille, American Edition, the two English codes TextMouth
    /// reads with a bundled table.
    private static let englishCodes: Set<String> = ["ueb", "ebae"]

    /// The contraction level `grade` states for `BardBraillePackage.tableID`:
    /// 2 for contracted braille, 1 for uncontracted, nil for a value that
    /// states neither.
    private static func contractionLevel(of grade: Grade?) -> Int? {
        switch grade {
        case .grade2: return 2
        case .grade0, .grade1: return 1
        case .noGrade, nil: return nil
        }
    }

    /// The table `system` names by its code and grade, as stored, when
    /// TextMouth has one; nil for a value with a specialization, a code with
    /// no table, and a value with no grade (those are guessed, `choose`).
    /// - Parameter tables: The tables a code other than the English ones is
    ///   looked up in; the offered tables (`BrailleTableCatalog.offeredTables`)
    ///   when nil.
    static func table(for system: System, among tables: [BrailleTable]? = nil) -> String? {
        guard system.specialization == nil, let grade = system.grade, grade != .noGrade else { return nil }
        if englishCodes.contains(system.code) {
            return englishTable(ofCode: system.code, contractionLevel: contractionLevel(of: grade))
        }
        // Any other code is a table of that system with the contraction the
        // grade states: grade 2 contracts fully, grade 0 not at all, grade 1
        // not at all or only in part.
        let candidates = (tables ?? BrailleTableCatalog.offeredTables).filter { $0.system.lowercased() == system.code }
        let wanted: [Contraction] = grade == .grade2 ? [.full] : (grade == .grade0 ? [.no] : [.no, .partial])
        return wanted.lazy.compactMap { contraction in candidates.first { $0.contraction == contraction }?.id }.first
    }

    /// The bundled table of the English code `code` (one of `englishCodes`) at
    /// the contraction level `level`, 2 for contracted braille and 1 for
    /// uncontracted (`BardBraillePackage.tableID(brailleCode:contractionLevel:)`),
    /// when TextMouth has it.
    private static func englishTable(ofCode code: String, contractionLevel level: Int?) -> String? {
        BardBraillePackage.tableID(brailleCode: code.uppercased(), contractionLevel: level)
            .flatMap { BrailleTableCatalog.table(withID: $0) != nil ? $0 : nil }
    }

    /// Whether `system` names a code and no grade or specialization: a value
    /// the braille itself must decide (rule 2).
    private static func isGradeless(_ system: System) -> Bool {
        system.specialization == nil && (system.grade == nil || system.grade == .noGrade) && !system.code.isEmpty
    }

    /// The least contracted table of the system `code` (a code other than the
    /// English ones that gives no grade): the one that never turns a book's
    /// words into others. Nil when TextMouth has no table of that system.
    private static func leastContractedTable(ofCode code: String, among tables: [BrailleTable]?) -> String? {
        (tables ?? BrailleTableCatalog.offeredTables)
            .filter { $0.system.lowercased() == code }
            .min { $0.contraction.rank < $1.contraction.rank }?.id
    }

    // MARK: - The Contraction Guess

    /// The share of an English book's words that must be made of the one-cell
    /// signs of "the", "and", "for", "of", and "with" alone for the book to be read as
    /// contracted: above 2%. The line is a guess of the design (research,
    /// December 6, 2026): Treasure Island's contracted UEB measures 13.9% by
    /// this count (9,487 of its 68,209 words, counted on December 7, 2026; the
    /// research's 14.8% counted differently), and uncontracted braille spells
    /// those words out, so it should hold none of these cells alone, which
    /// makes any line between the two read both. A test asks liblouis for
    /// contracted and uncontracted texts of each English table and keeps each
    /// on its side of the line.
    static let contractedShareLine = 0.02

    /// The cells of the signs that contracted English braille writes alone for
    /// "the", "and", "for", "of", and "with": ⠮, ⠯, ⠿, ⠷, and ⠾, the same
    /// in Unified English Braille and in English Braille, American Edition.
    static let wordSigns: Set<Unicode.Scalar> = [
        Unicode.Scalar(0x282E)!, Unicode.Scalar(0x282F)!, Unicode.Scalar(0x283F)!,
        Unicode.Scalar(0x2837)!, Unicode.Scalar(0x283E)!,
    ]

    /// The share of the words of `blocks` (cells with a blank cell between
    /// words) that are made of `wordSigns` alone: 0 for a book with no words. A
    /// word that holds a sign with a mark or another cell beside it, such as
    /// "the" before a comma, is a word and no hit. A word of two signs or more
    /// is a hit: English Braille, American Edition writes "and the", "of the",
    /// "for the", and "with the" without a space, so a contracted EBAE text
    /// holds few of the signs alone (liblouis's EBAE table measured 0% of
    /// them alone in one sentence of such pairs) and many in strings.
    static func contractedShare(of blocks: [BrailleBlock]) -> Double {
        var words = 0
        var signs = 0
        for block in blocks {
            for word in block.text.unicodeScalars.split(separator: BrailleCells.blank) {
                words += 1
                if word.allSatisfy({ wordSigns.contains($0) }) { signs += 1 }
            }
        }
        return words == 0 ? 0 : Double(signs) / Double(words)
    }

    // MARK: - The Choice

    /// The table an eBraille book is read with, and whether it was guessed.
    struct Choice: Equatable {
        /// The table's stored value.
        let table: String
        /// `.guessed` when the book's braille decided it (rule 2); nil when
        /// the package named it, or the setting did.
        let origin: BrailleTableOrigin?
    }

    /// The table to read an eBraille book with, from the values of its
    /// `a11y:brailleSystem` (`systems`, in the book's order), by the rules
    /// above. A value that names a table by its code and grade wins over any
    /// other, wherever it stands. Otherwise the first value with no grade, in
    /// the book's order, whose code TextMouth has a table for is guessed: an
    /// English code by the contraction share, any other code as its least
    /// contracted table. A value TextMouth cannot read never hides a later one
    /// that it can.
    /// - Parameters:
    ///   - systems: The package's braille systems.
    ///   - settingTable: The table the Braille setting names, for a package
    ///     that names no system (a required field it has left out): that table,
    ///     not guessed, as a plain BRF is read.
    ///   - tables: The tables a code other than the English ones is looked up
    ///     in; the offered tables when nil.
    ///   - contractedShare: The share of the book's words made of
    ///     word sign (`contractedShare(of:)`), asked only when a guess needs
    ///     it, since it needs the book read.
    /// - Throws: `BrailleTranslation.Failure.unknownTable` naming the first
    ///   value, for systems none of which names a table TextMouth has, and what
    ///   `contractedShare` throws.
    static func choose(
        systems: [String],
        settingTable: String,
        among tables: [BrailleTable]? = nil,
        contractedShare: () throws -> Double
    ) throws -> Choice {
        guard let first = systems.first else { return Choice(table: settingTable, origin: nil) }
        let parsed = systems.map(parse)
        // A value that states its table.
        if let stated = parsed.lazy.compactMap({ table(for: $0, among: tables) }).first {
            return Choice(table: stated, origin: nil)
        }
        // A value for a code with no grade, and no specialization: the first
        // that TextMouth has a table for.
        for system in parsed where isGradeless(system) {
            let guessed: String?
            if englishCodes.contains(system.code) {
                // English braille: the braille itself says how far it contracts.
                guessed = englishTable(ofCode: system.code, contractionLevel: try contractedShare() > contractedShareLine ? 2 : 1)
            } else {
                guessed = leastContractedTable(ofCode: system.code, among: tables)
            }
            if let guessed { return Choice(table: guessed, origin: .guessed) }
        }
        throw BrailleTranslation.Failure.unknownTable(first)
    }
}
