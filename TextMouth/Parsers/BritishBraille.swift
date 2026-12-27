import Foundation

/// British braille rewritten in the signs of English Braille, American
/// Edition (EBAE), whose tables read it (B155).
///
/// liblouis's British tables write British braille and read it badly: of
/// the 225,229 words of three novels, 82 in 100 came back right from the
/// contracted one, and 99.9 this way; of the Braille Authority's own published files, which are full
/// of signs shown singly, 69 and 83 (December 21, 2026). The two codes are
/// "close enough to be regarded as variants of the same code" (International
/// Council on English Braille, Unified English Braille's Committee 2, January
/// 2004): they share their contractions, their punctuation, and the letter
/// sign. What differs is rewritten here by the rules of *British Braille*
/// (Braille Authority of the United Kingdom, 2004), cited by number:
///
/// - **Numbers.** The comma is ⠄ (6.5.1) and the decimal point ⠂ (6.3), which
///   are ⠂ and ⠨ in EBAE. A number sign right after a number begins the
///   print's next group of digits, whatever stood between: "8/9/36" and
///   "8.9.36" are both ⠼⠓⠼⠊⠼⠉⠋ (6.1.5, 6.1.6), read here with spaces, but a
///   colon in a time, "10:30" ⠼⠁⠚⠼⠉⠚ (7.5.6). A fraction's denominator is its digits lowered, "½" ⠼⠁⠆ (6.4.1), and ⠠
///   parts a number from a mark that could be one (6.5.6).
/// - **Symbols after a number.** The degree sign is ⠴, feet are ⠈⠔ and inches
///   ⠈⠔⠔, and per cent is ⠒⠏ (2.6).
/// - **Capitals.** ⠠⠠⠠ begins a passage in capitals and ⠠⠄ ends it (5.2.4),
///   where EBAE writes ⠠⠠ before each word (Rule II.9). A hyphen ends those
///   of ⠠⠠, "LEFT-hand" ⠠⠠⠇⠑⠋⠞⠤⠓⠯ (5.2.3), where EBAE needs ⠠⠄ (Rule II.11).
/// - **Italics.** ⠨ goes before a word and ⠨⠨ before a passage, as in EBAE,
///   and ⠨⠄ ends the passage (5.5.1); before 2004 it was ⠨ before the last
///   word, as in EBAE (Rule II.10). ⠨⠂ and ⠨⠄ stand around a part of a word
///   (5.5.17). They become the braille helper's own two signs, since
///   liblouis reads ⠨ before a word of a to j as a full stop.
///
/// - **Computer code.** Web addresses and file names stand between ⠠⠬ and
///   ⠠⠬, with the digits and marks of a code of its own (2.7 and 5.3),
///   where EBAE has ⠸⠬, braille ASCII, and ⠸⠱.
///
/// - **Signs of mathematics.** × is ⠰⠦, ÷ ⠰⠲, + ⠰⠖, = ⠰⠶, and − ⠰⠤ (2.5). They become signs of the braille helper's own too.
/// - **Word signs beside a stroke.** "in/out" is ⠊⠝⠸⠌⠳ (4.6.5), where EBAE spells the word (Rule VII.28.e).
/// - **Raised and lowered figures.** ⠬ or ⠡ and lowered digits, "m²" ⠰⠍⠬⠆ and "H₂O" ⠠⠓⠡⠆⠠⠕ (6.5.7), which are "ing" and "ch" and a
///   mark in a word, get signs of the braille helper's own.
package struct BritishBraille {
    /// The signs that are rewritten or looked for, each cell the byte of its
    /// dots, as a Unicode braille pattern's low byte is.
    private enum Cell {
        static let blank: UInt8 = 0x00
        static let numberSign: UInt8 = 0x3C, letterSign: UInt8 = 0x30, capital: UInt8 = 0x20, italic: UInt8 = 0x28
        static let dot2: UInt8 = 0x02, dot3: UInt8 = 0x04, dot4: UInt8 = 0x08, dot5: UInt8 = 0x10
        /// "ing" ⠬, after ⠠ or ⠸ the sign of computer braille, and "wh" ⠱, after ⠸ the sign that ends EBAE's.
        static let ing: UInt8 = 0x2C, wh: UInt8 = 0x31
        static let hyphen: UInt8 = 0x24, dots34: UInt8 = 0x0C, dots456: UInt8 = 0x38
        /// The brackets, both ⠶, and the outer quotation marks, ⠴ also "by".
        static let bracket: UInt8 = 0x36, openingQuote: UInt8 = 0x26, closingQuote: UInt8 = 0x34
        /// "in" ⠔, "to" ⠖, "of" ⠷, and "con" ⠒, which is a colon too.
        /// The full stop ⠲, which before a number is the dollar sign.
        static let stop: UInt8 = 0x32
        static let `in`: UInt8 = 0x14, to: UInt8 = 0x16, of: UInt8 = 0x37, con: UInt8 = 0x12
        static let d: UInt8 = 0x19, g: UInt8 = 0x1B, l: UInt8 = 0x07, m: UInt8 = 0x0D, p: UInt8 = 0x0F, s: UInt8 = 0x0E, y: UInt8 = 0x3D, ch: UInt8 = 0x21
        /// The letters a to j, the digits 1 to 9 and 0.
        static let digits: [UInt8] = [0x01, 0x03, 0x09, 0x19, 0x11, 0x0B, 0x1B, 0x13, 0x0A, 0x1A]
        /// The consonants, without y.
        static let consonants: Set<UInt8> = [
            0x03, 0x09, 0x19, 0x0B, 0x1B, 0x13, 0x1A, 0x05, 0x07, 0x0D, 0x1D, 0x0F, 0x1F, 0x17, 0x0E, 0x1E, 0x27, 0x3A, 0x2D, 0x35,
        ]
        /// Letters that stand for words before 's (3.1, 8.2.3) and
        /// need a gap. EBAE already reads p, s, t, w and x there.
        /// Keep ⠎⠄⠎⠄ together for section numbers ("§§ 3") too.
        static let needsGapBeforeS = consonants.union([0x11, 0x25, y]).subtracting([p, s, 0x1E, 0x3A, 0x2D])
        /// "and", "for", "of", "the", "with", and "a", which are written
        /// together, "of the" as ⠷⠮ (8.2.7).
        static let wordSigns: Set<UInt8> = [0x2F, 0x3F, 0x37, 0x2E, 0x3E, 0x01]
        /// The helper's own signs, with dots 7 and 8, which begin and end
        /// italics (`ITALIC_BEGINS` in TextMouthBrailleLibrary.c).
        static let beginsItalics: UInt8 = 0xF8, endsItalics: UInt8 = 0xC4
        /// The one that reads as nothing, but ends the word before it, and takes a blank after it along (`APP_CELLS` there).
        static let gap: UInt8 = 0xC0
        /// The two that raise and lower the number after them (`RAISES` and `LOWERS` there).
        static let raises: UInt8 = 0xD7, lowers: UInt8 = 0xFA
        /// The letters of the units that have an index, "cm²", and of "mc²": "ring," ends in ⠗⠬⠂ too.
        static let unitsWithIndex: Set<[UInt8]> = [[0x09, 0x0D], [0x0D, 0x0D], [0x05, 0x0D], [0x19, 0x0D], [0x1D, 0x0D], [0x0B, 0x1E], [0x3D, 0x19], [0x0D, 0x09]]
        /// The two capitals before the number of a formula that have a vowel, "CO₂", "SO₄", "NO₃", and "PO₄", or are ⠡, "CH₄". Two
        /// consonants, "NH₃" and "PM₁₀", begin no word that goes on with "ch".
        static let formulas: Set<[UInt8]> = [[ch], [0x09, 0x15], [0x0E, 0x15], [0x1D, 0x15], [0x0F, 0x15]]
        /// Those of the signs that a letter sign and a mark write: × ⠰⠦, ÷ ⠰⠲, + ⠰⠖, = ⠰⠶, and − ⠰⠤.
        static let mathematics: [UInt8: UInt8] = [openingQuote: 0xED, stop: 0xD9, to: 0xCF, bracket: 0xDF, hyphen: 0xCD]

        static func isDigit(_ cell: UInt8) -> Bool { digits.contains(cell) }
        /// Whether `cell` is a digit moved down a row: its dots 1, 2, 4, and
        /// 5 become 2, 3, 5, and 6, the next bits up.
        static func isLoweredDigit(_ cell: UInt8) -> Bool { cell & 1 == 0 && isDigit(cell >> 1) }
        /// Whether `cell` is a letter or a contraction with a dot in the top row.
        static func isUpper(_ cell: UInt8) -> Bool { cell & 0x09 != 0 && cell & 0x07 != 0 && cell != numberSign }
        /// Whether `cell` is a mark or a contraction with no dot in the top row.
        static func isLower(_ cell: UInt8) -> Bool { cell & 0x09 == 0 && cell & 0x06 != 0 }
    }

    /// Italics that are open: a word's, or a passage's, which its own sign ends.
    private enum Italics { case word, passage }

    /// The braille to rewrite, whether it writes capitals, which are optional
    /// in Britain (5.2.1), and what is written of it so far.
    private let cells: [UInt8]
    private let hasCapitals: Bool
    /// Only a six-dot record lets the EBAE pass remove a temporary
    /// gap. It must preserve dots 7 and 8 in the book's own cells.
    private let canUseGap: Bool
    private var written: [UInt8] = []

    private var isInCapitals = false
    private var italics: Italics?
    /// Whether nothing but marks has come since the word began, or since its
    /// last hyphen or stroke.
    private var isAtLetters = true
    /// Whether the last sign is a letter of what may be a word, after which ⠼
    /// is "ble", as in "tabled" ⠞⠁⠼⠙: not of consonants alone, as "MP3" is.
    private var isInWord = false
    /// Where in `written` the last number ended.
    private var numberEnd = 0
    /// Where the last word with a raised or lowered number begins.
    private var indexedWord = -1
    /// Whether a bracket or a quotation is open, which ⠶ or ⠴ then closes.
    private var isInBrackets = false
    private var isInQuotation = false

    private init(_ cells: [UInt8]) {
        self.cells = Self.withPointsInNumbers(cells)
        canUseGap = cells.allSatisfy { $0 < 0x40 }
        // ⠠ is a separation sign or a part of a mark too, and after a letter
        // it begins "ation" and "ally".
        hasCapitals = cells.indices.dropLast().contains {
            cells[$0] == Cell.capital && Cell.isUpper(cells[$0 + 1]) && ($0 == 0 || !Cell.isUpper(cells[$0 - 1]))
        }
    }

    /// `cells` with the point of "$.50" and "+.5" in its number, ⠼⠂⠑⠚ (6.3.1). TextMouth 0.6.12 wrote it before ⠼, where
    /// "$450" was read. After a blank ⠲ is the dollar sign: "$8.75" is ⠲⠼⠓⠂⠛⠑ in the braille primers.
    private static func withPointsInNumbers(_ cells: [UInt8]) -> [UInt8] {
        var settled = cells
        for index in cells.indices.dropFirst().dropLast(2)
        where cells[index] == Cell.stop && cells[index + 1] == Cell.numberSign && Cell.isDigit(cells[index + 2]) {
            let beforeSign = index > 1 ? cells[index - 2] : Cell.blank
            guard beforeSign == Cell.dot4 || (beforeSign == Cell.blank && cells[index - 1] == Cell.ing) else { continue }
            settled[index] = Cell.numberSign
            settled[index + 1] = Cell.dot2
        }
        return settled
    }

    /// `braille`, one text of British braille in Unicode cells, in
    /// EBAE's signs; as it is when it holds anything but cells.
    package static func inEBAE(_ braille: [Unicode.Scalar]) -> [Unicode.Scalar] {
        guard braille.allSatisfy({ (0x2800...0x28FF).contains($0.value) }) else { return braille }
        var text = BritishBraille(braille.map { UInt8($0.value & 0xFF) })
        text.rewrite()
        return text.written.compactMap { Unicode.Scalar(0x2800 + UInt32($0)) }
    }

    // MARK: - Words

    /// Writes all of the text, word by word.
    private mutating func rewrite() {
        written.reserveCapacity(cells.count + cells.count / 8)
        var index = 0
        while index < cells.count {
            if cells[index] == Cell.blank {
                written.append(Cell.blank)
                index += 1
            } else {
                let end = cells[index...].firstIndex(of: Cell.blank) ?? cells.count
                index = rewriteWord(index..<end)
            }
        }
    }

    /// The cell at `index`, a blank past the end.
    private func cell(_ index: Int) -> UInt8 {
        cells.indices.contains(index) ? cells[index] : Cell.blank
    }

    /// Whether `signs` stand at `index`.
    private func has(_ signs: UInt8..., at index: Int) -> Bool {
        signs.indices.allSatisfy { cell(index + $0) == signs[$0] }
    }

    /// Writes the word `word`, all that is between two blanks. Returns the index after it, or after the computer braille that
    /// began in it.
    private mutating func rewriteWord(_ word: Range<Int>) -> Int {
        var index = word.lowerBound
        // Per cent is spaced in braille, and not in print: "34%" ⠼⠉⠙ ⠒⠏.
        if numberEnd > 0, numberEnd == written.count - 1, isPerCent(at: index) {
            written.removeLast()
            index = writeSymbol(after: index, digits: 0)
        }
        startLetters()
        while index < word.upperBound {
            if isAtLetters, let end = writeComputerBraille(at: index) {
                isAtLetters = false
                index = end
            } else if has(Cell.capital, Cell.capital, Cell.capital, at: index) {
                isInCapitals = true
                index += 3
            } else if isInCapitals, has(Cell.capital, Cell.dot3, at: index) {
                isInCapitals = false
                index += 2
                // Inside a word it stays, for it ends capitals in EBAE too.
                if Cell.isUpper(cell(index)) { written += [Cell.capital, Cell.dot3] }
            } else if has(Cell.italic, Cell.dot3, at: index) {
                endItalics()
                index += 2
            } else if has(Cell.italic, Cell.dot2, at: index) {
                beginItalics(.passage)
                index += 2
            } else if cells[index] == Cell.italic, isAtLetters || cells[index - 1] == Cell.dot3 {
                // Elsewhere in a word ⠨ begins a contraction, as in "sound" ⠎⠨⠙,
                // but after an apostrophe it is a sign (5.5.14).
                let isPassage = cell(index + 1) == Cell.italic
                beginItalics(isPassage ? .passage : .word)
                index += isPassage ? 2 : 1
            } else if beginsNumber(at: index), !isInWord || !Cell.isDigit(cell(index + 1)) {
                index = writeNumber(at: index)
            } else {
                index = writeSign(at: index, in: word)
            }
        }
        if italics == .word { endItalics() }
        return index
    }

    /// Begins a word, or the next word of a compound.
    private mutating func startLetters() {
        isAtLetters = true
        isInWord = false
    }

    /// Begins the italics of a word or a passage. A word's sign in a passage
    /// ends it after that word, as braille of before 2004 does.
    private mutating func beginItalics(_ italics: Italics) {
        if self.italics == nil { written.append(Cell.beginsItalics) }
        self.italics = italics
    }

    /// Ends the italics that are open, if any.
    private mutating func endItalics() {
        if italics != nil { written.append(Cell.endsItalics) }
        italics = nil
    }

    /// Writes the sign at `index` of `word`, which is neither a number nor a
    /// sign of capitals or italics. Returns the index after what is written.
    private mutating func writeSign(at index: Int, in word: Range<Int>) -> Int {
        let sign = cells[index]
        let next = cell(index + 1)
        let isStroke = sign == Cell.dots456 && next == Cell.dots34
        if sign == Cell.hyphen || isStroke {
            // A word's italics end at a dash or a stroke (5.5.1, 5.5.15).
            if italics == .word, isStroke || next == Cell.hyphen { endItalics() }
            if !isStroke, endsCapitals(at: index, in: word) { written += [Cell.capital, Cell.dot3] }
            // Beside a gap a word sign is its word, "in/out" ⠊⠝⠸⠌⠳. "s's" is a letter's, and no "so's", and ⠼ before a gap is "ble".
            // Keep a plain space in an eight-dot record. Without it
            // the contraction after the stroke comes back as "ou".
            let gap = isStroke ? (canUseGap ? [Cell.gap, Cell.blank] : [Cell.blank]) : []
            let second = cell(index + 2) == Cell.capital ? index + 3 : index + 2
            let part = cells[word.lowerBound..<index]
            if let last = part.last, Cell.isUpper(last), !part.contains(Cell.numberSign) { written += gap }
            written += isStroke ? [sign, next] : [sign]
            if Cell.isUpper(cell(second)), !has(Cell.s, Cell.dot3, at: second) { written += gap }
            startLetters()
            return index + (isStroke ? 2 : 1)
        }
        if let end = writeIndex(at: index, in: word) { return end }
        // Alone, ⠦ and ⠶ are "his" and "were", and after letters a bracket
        // that opens has more than a mark after it.
        let opens = (sign == Cell.openingQuote || sign == Cell.bracket) && next != Cell.blank && (isAtLetters || !Cell.isLower(next))
        if opens {
            if sign == Cell.bracket { isInBrackets = true } else { isInQuotation = true }
        } else if !isAtLetters {
            if sign == Cell.bracket { isInBrackets = false }
            if sign == Cell.closingQuote { isInQuotation = false }
        }
        if Cell.isLower(sign) {
            isInWord = false
        } else if Cell.isUpper(sign), !Cell.consonants.contains(sign), written.last != Cell.dot4 {
            // The letter of a sign with ⠈, such as "€" ⠈⠑, is no word's.
            isInWord = true
        }
        if sign == Cell.letterSign, let own = Cell.mathematics[next] {
            // They are spaced before and not after: "2 × 3" ⠼⠃⠀⠰⠦⠼⠉. A − before a number is that number's own, "at −5", but after
            // another number or a single letter.
            let isSpaced = index > 0 && index == word.lowerBound && index + 2 < word.upperBound
            let followsTerm = numberEnd == written.count - 1 || (Cell.isUpper(cell(index - 2)) && !Cell.isUpper(cell(index - 3)))
            let isNegative = next == Cell.hyphen && cell(index + 2) == Cell.numberSign && !followsTerm
            written += isSpaced && !isNegative ? [own, Cell.blank] : [own]
            startLetters()
            return writeSymbol(after: index + 2, digits: 0)
        }
        let isMark = opens || [Cell.capital, Cell.letterSign, Cell.dot3, Cell.dot4].contains(sign)
        if isAtLetters, !isMark { return writeBeginning(at: index, in: word) }
        written.append(sign)
        return index + 1
    }

    /// Whether ⠬ or ⠡ at `index` of `word` raises or lowers the `figures` after it. "Going.)" ⠠⠛⠕⠬⠲⠶ and "Bach," ⠠⠃⠁⠡⠂ are the same
    /// cells, so it does so only
    /// - right after a number, "10⁸", or before a capital where the word begins, "¹⁴C";
    /// - after letters that a letter sign or another index of the word stands before, "x²" ⠰⠭⠬⠆ and the "H" of "C₆H₁₂", though not
    ///   the sign of "mentioning" ⠍⠢⠰⠝⠬; before a letter, "xⁿ", nowhere else, for "willingness" is ⠺⠊⠇⠇⠬⠰⠎;
    /// - after a unit, "cm³", or a term in brackets, "(a + b)²", and as ⠡ after capitals in brackets, "(OH)₂";
    /// - as ⠡ after a single capital that is no vowel, "B₁₂", but for "Much" and "Such", or the capitals of an oxide and its like,
    ///   "CO₂"; and
    /// - before a sign, "Fe³⁺".
    private func isIndexSign(at index: Int, figures: Range<Int>, in word: Range<Int>) -> Bool {
        let isRaised = cells[index] == Cell.ing
        if index == word.lowerBound { return isRaised && [Cell.capital, Cell.letterSign].contains(cell(figures.upperBound)) }
        if numberEnd > 0, numberEnd == written.count { return true }
        var letters = Array(cells[word.lowerBound..<index].reversed().prefix(while: Cell.isUpper).reversed())
        var start = index - letters.count
        // The second cell of a stroke, "persons/km²", is a letter's too.
        if letters.first == Cell.dots34, start > word.lowerBound, cells[start - 1] == Cell.dots456 {
            letters.removeFirst()
            start += 1
        }
        // The digits of "5mm²" ⠼⠑⠍⠍⠬⠆ are such cells too.
        let unit = start > word.lowerBound && cells[start - 1] == Cell.numberSign ? Array(letters.drop(while: Cell.isDigit)) : letters
        guard !letters.isEmpty else {
            // The inches of "3 in²" are the sign of "in" alone.
            if isRaised, cells[word.lowerBound..<index] == [Cell.in] { return true }
            let term = cells[word.lowerBound..<index].dropLast()
            guard cells[index - 1] == Cell.bracket, isRaised || term.contains(Cell.bracket) else { return false }
            return term.contains { [Cell.numberSign, Cell.letterSign].contains($0) || (!isRaised && $0 == Cell.capital) }
        }
        if isRaised, Cell.unitsWithIndex.contains(unit) { return true }
        let isLetter = figures.count > 1 && Cell.isUpper(cells[figures.lowerBound + 1])
        if !isLetter, cells[figures].contains(Cell.letterSign) { return true }
        let capitals = cells[word.lowerBound..<start].reversed().prefix { $0 == Cell.capital }.count
        start -= capitals
        if letters.count <= 3, start > word.lowerBound, cells[start - 1] == Cell.letterSign {
            return indexedWord == word.lowerBound || isAfterSign(start - 1, in: word)
                || cells[word.lowerBound..<(start - 1)].allSatisfy { [Cell.bracket, Cell.openingQuote, Cell.capital].contains($0) }
        }
        guard !isLetter else { return false }
        if letters.count <= 2, capitals > 0, indexedWord == word.lowerBound { return true }
        // "CO²", as some print has it.
        guard !isRaised else { return capitals == 2 && letters == [0x09, 0x15] }
        if capitals == 1 { return letters.count == 1 && Cell.consonants.subtracting([Cell.m, Cell.s]).contains(letters[0]) }
        return capitals == 2 && (Cell.formulas.contains(letters) || letters.count == 2 && letters.allSatisfy(Cell.consonants.contains))
    }

    /// Whether a stroke or a sign of arithmetic stands right before `index` of `word`: "m/s²" ⠰⠍⠸⠌⠰⠎⠬⠆, "+ b²" ⠰⠖⠰⠃⠬⠆.
    private func isAfterSign(_ index: Int, in word: Range<Int>) -> Bool {
        guard index - 2 >= word.lowerBound else { return false }
        return has(Cell.dots456, Cell.dots34, at: index - 2) || (cells[index - 2] == Cell.letterSign && Cell.mathematics[cells[index - 1]] != nil)
    }

    /// Writes the figures that ⠬ or ⠡ at `index` of `word` raises or lowers: digits, the signs + ⠰⠖ and − ⠰⠤, and one letter, ⠰⠝.
    /// Returns the index after them, and after a separation sign; nil, with nothing written, where it is "ing" or "ch".
    private mutating func writeIndex(at index: Int, in word: Range<Int>) -> Int? {
        guard cells[index] == Cell.ing || cells[index] == Cell.ch else { return nil }
        var figures: [UInt8] = []
        var end = index + 1
        while end < word.upperBound {
            let digits = cells[end..<word.upperBound].prefix(while: Cell.isLoweredDigit)
            let next = cell(end + 1)
            if !digits.isEmpty {
                figures += [Cell.numberSign] + digits.map { $0 >> 1 }
                end = digits.endIndex
            } else if cells[end] == Cell.letterSign, next == Cell.hyphen || next == Cell.to, let own = Cell.mathematics[next] {
                figures.append(own)
                end += 2
            } else if cells[end] == Cell.letterSign, figures.isEmpty, Cell.isUpper(next), !Cell.isUpper(cell(end + 2)) {
                figures += [Cell.letterSign, next]
                end += 2
            } else {
                break
            }
        }
        guard !figures.isEmpty, isIndexSign(at: index, figures: (index + 1)..<end, in: word) else { return nil }
        indexedWord = word.lowerBound
        written += [cells[index] == Cell.ing ? Cell.raises : Cell.lowers] + figures
        startLetters()
        numberEnd = written.count
        // A digit's cell is a letter there, "x²a".
        if Cell.isDigit(cell(end)) { written.append(Cell.letterSign) }
        return writeSymbol(after: end, digits: 0)
    }

    /// Whether the hyphen at `index` of `word` ends capitals that ⠠⠠ began,
    /// and more of the word follows it without a capital sign of its own. Right
    /// after ⠠⠠ it is "com", "COMMON" ⠠⠠⠤⠍⠕⠝.
    private func endsCapitals(at index: Int, in word: Range<Int>) -> Bool {
        let next = cell(index + 1)
        // A dash already ends the capitals (5.2.3). Keep its cells
        // together, including after an apostrophe in "IT'S—but".
        guard !isInCapitals, cell(index - 1) != Cell.hyphen, ![Cell.blank, Cell.hyphen, Cell.capital].contains(next) else { return false }
        // After a letter ⠠ can begin "ation" or "ally", but ⠠⠄
        // already ends capitals. A second one made "BBC's-it" read
        // "BBC's-x" (5.2.2).
        let last = cells[word.lowerBound..<index].indices.last {
            cells[$0] == Cell.capital && (cell($0 + 1) == Cell.dot3 || !Cell.isUpper(cell($0 - 1)))
        }
        return last.map { $0 > word.lowerBound && $0 + 1 < index && cells[$0 - 1] == Cell.capital } ?? false
    }

    /// Writes the first sign of a word's letters, at `index`, and in a passage
    /// in capitals ⠠⠠ before it. Returns the index after what is written.
    private mutating func writeBeginning(at index: Int, in word: Range<Int>) -> Int {
        isAtLetters = false
        let capitals = isInCapitals ? [Cell.capital, Cell.capital] : []
        // "of the" and the like stand apart, for ⠠⠠ is needed before each word.
        let signs = cells[index..<word.upperBound].prefix { Cell.wordSigns.contains($0) }
        if isInCapitals, signs.count > 1, !Cell.isUpper(cell(signs.endIndex)) {
            written += signs.map { capitals + [$0] }.joined(separator: [Cell.blank])
            return signs.endIndex
        }
        // A word sign before 's is still a word (8.2.3). Give it a gap
        // so EBAE reads "more's". The letter in "m's" has a sign (4.1.2),
        // and an apostrophe before the letter rules out a word sign ("'e's").
        // Leave an abbreviation after a slash ("Mr/m's") and a sign
        // with dot 4 ("£'s") alone.
        let previous = cells[word.lowerBound..<index].lastIndex { $0 != Cell.capital }
        let before = previous.map { cells[$0] }
        if canUseGap, Cell.needsGapBeforeS.contains(cells[index]), has(Cell.dot3, Cell.s, at: index + 1),
           !Cell.isUpper(cell(index + 3)), before != Cell.letterSign, before != Cell.dot3, before != Cell.dot4, before != Cell.dots34 {
            // Keep the s a letter before a hyphen in "more's-name".
            written += capitals + [cells[index], Cell.gap, Cell.blank, Cell.dot3, Cell.letterSign]
            // The blank ends the capitals in "IT'S". Repeat them for the s.
            if isInCapitals || has(Cell.capital, Cell.capital, at: index - 2) { written.append(Cell.capital) }
            written.append(Cell.s)
            return index + 3
        }
        let next = has(Cell.in, Cell.to, at: index) ? index + 2 : index + 1
        written += capitals + cells[index..<next]
        // A letter at the end of a sentence has its own sign (5.6.3).
        // Keep the stop apart so EBAE reads "i—As." and "i—Still.".
        // Before a name the unsigned letter can be an initial (5.6.2).
        if canUseGap, index == cells.count - 2, cells.last == Cell.stop, Cell.isUpper(cells[index]),
           let previous, has(Cell.hyphen, Cell.hyphen, at: previous - 1) { written.append(Cell.gap) }
        // "to", "into", and "by" join the next word, which has its own signs (8.4.5).
        if [Cell.to, Cell.closingQuote].contains(cells[next - 1]), cell(next) != Cell.blank, !Cell.isLower(cell(next)) { startLetters() }
        return next
    }

    // MARK: - Computer braille

    /// The characters of the cells ⠀ to ⠿ in British computer braille (2.7), with a blank for the three that say how to take the next
    /// cell, ⠐, ⠠, and ⠰.
    private static let computerCharacters = Array(#" a,b'k;l"cif/msp e:h*o+r(djg)ntq 1?2-u<v%396_x@& 5.8>z=[$4w7!y]0"#.utf8)
    /// Those of braille ASCII, whose cells EBAE's computer braille has.
    private static let asciiCharacters = Array(#" a1b'k2l@cif/msp"e3h9o6r^djg>ntq,*5<-u8v.%[$+x!&;:4\0z7(_?w]#y)="#.utf8)
    /// The characters after ⠐ by the meanings of their cells alone (2.7).
    /// The caret and grave accent use the cells of 4 and e (BAUK, Braille Computer Notation, 2006, table 1E).
    private static let charactersAfterDot5 = Dictionary(uniqueKeysWithValues: zip("l[]/-4e".utf8, #"|{}\~^`"#.utf8))

    /// Writes the computer braille that ⠠⠬ begins at `index` and the next ⠠⠬ ends, "including over line breaks" (5.3.5), in EBAE's.
    /// ⠠ makes all letters after it capitals, up to ⠰ or a new line (5.3.4). Returns the index after it, or nil, with nothing written,
    /// where there is none, or it has a sign that EBAE's lacks.
    private mutating func writeComputerBraille(at index: Int) -> Int? {
        let start = index + 2
        guard has(Cell.capital, Cell.ing, at: index), let end = (start..<max(start, cells.count)).first(where: { has(Cell.capital, Cell.ing, at: $0) }),
            end > start, cells[start] != Cell.blank, cells[end - 1] != Cell.blank
        else { return nil }
        // TextMouth 0.6.12 wrote such an address in braille ASCII: "://" ⠱⠌⠌, which are "5//" here.
        let isASCII = (start..<end).contains { has(Cell.wh, Cell.dots34, Cell.dots34, at: $0) }
        var code: [UInt8] = []
        var isCapital = false
        var at = start
        while at < end {
            let sign = cells[at], next = at + 1 < end ? cells[at + 1] : Cell.blank
            guard max(sign, next) < Self.asciiCharacters.count else { return nil }
            var character = (isASCII ? Self.asciiCharacters : Self.computerCharacters)[Int(sign)]
            // It wrote both "." and "4" as ⠲, and every address has the first.
            if isASCII, sign == Cell.stop { character = UInt8(ascii: ".") }
            at += 1
            if !isASCII, sign == Cell.letterSign || (sign == Cell.capital && Self.isLetter(Self.computerCharacters[Int(next)])) {
                isCapital = sign == Cell.capital
                continue
            } else if !isASCII, sign == Cell.dot5 {
                at += 1
                if next == Cell.blank {
                    // The sign that the next line goes on (5.3.5), and the blank that joined it.
                    isCapital = false
                    continue
                }
                let second = Self.computerCharacters[Int(next)]
                guard let special = next == Cell.letterSign ? UInt8(ascii: "#") : Self.charactersAfterDot5[second] else { return nil }
                character = special
            } else if !isASCII, sign == Cell.capital {
                character = UInt8(ascii: ",")
            }
            guard let cells = Self.computerCells(of: character, isCapital: isCapital) else { return nil }
            code += cells
        }
        written += [Cell.dots456, Cell.ing] + code + [Cell.dots456, Cell.wh]
        return end + 2
    }

    /// Whether `character` is a letter, a to z.
    private static func isLetter(_ character: UInt8) -> Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(character)
    }

    /// In American computer braille ⠸ shifts a capital or one of the second
    /// meanings of @, [, backslash, ], ^ and _ (CBC §2.2).
    private static func computerCells(of character: UInt8, isCapital: Bool) -> [UInt8]? {
        let shifted = character > UInt8(ascii: "z") || character == UInt8(ascii: "`")
        let isSecond = shifted || character == UInt8(ascii: "_")
        let sign = shifted ? character - 0x20 : character
        guard let cell = asciiCharacters.firstIndex(of: sign) else { return nil }
        return isSecond || (isCapital && isLetter(character)) ? [Cell.dots456, UInt8(cell)] : [UInt8(cell)]
    }

    // MARK: - Numbers

    /// Whether a number begins at `index`: ⠼, then ⠄ for each digit left out
    /// ("'45", 6.1.2) or a decimal point, and a digit. Inside a word, too,
    /// ⠼ is no "ble" before ⠂ and a digit ("p<.05"), nor before ⠄ and two
    /// ("Sept.'93"), but is in "table's" ⠞⠁⠼⠄⠎.
    private func beginsNumber(at index: Int) -> Bool {
        guard cell(index) == Cell.numberSign else { return false }
        var next = index + 1
        while cell(next) == Cell.dot3 { next += 1 }
        if isInWord, next > index + 1, !Cell.isDigit(cell(next + 1)) { return false }
        return Cell.isDigit(cell(cell(next) == Cell.dot2 ? next + 1 : next))
    }

    /// Whether the two groups of digits at `start` and `second`, and no more, are a time, whose colon British braille leaves out:
    /// "where a colon is used as a separator, it is generally best to use a repeated numeral sign only" (7.5.6). The hours are at
    /// most 24, and the minutes two digits below 60, which verses are too, "3:16". A date without its year, "8/12", has the same
    /// cells, and is heard alike. Dots of a cell, "dots 456-34", are no time.
    private func isTime(at start: Int, second: Int) -> Bool {
        let hours = cells[(start + 1)..<second]
        let minutes = cells[(second + 1)...].prefix(while: Cell.isDigit)
        return hours.count <= 2 && hours.allSatisfy(Cell.isDigit) && Self.number(of: hours) <= 24
            && minutes.count == 2 && Self.number(of: minutes) < 60
            && cell(minutes.endIndex) != Cell.numberSign && denominator(under: minutes.indices, isAfterWhole: true) == nil
    }

    /// Writes the number at `start` and every group of digits right after it,
    /// with a blank between two, or a time's colon, and the symbol after the
    /// last. Returns the index after them.
    private mutating func writeNumber(at start: Int) -> Int {
        // The "l" of "£2½" ⠇⠼⠃⠼⠁⠆ is the pound sign.
        let isPound = start > 0 && cells[start - 1] == Cell.l && (start == 1 || !Cell.isUpper(cells[start - 2]))
        let isAfterLetters = !isAtLetters && !isPound
        var index = start
        var groups = 0
        while beginsNumber(at: index) {
            if groups > 0 { written.append(groups == 1 && isTime(at: start, second: index) ? Cell.con : Cell.blank) }
            index = writeGroup(at: index, isAfterWhole: groups == 1, isAfterLetters: isAfterLetters)
            groups += 1
        }
        // Letters after a number are a word of their own, "5TH" in capitals.
        startLetters()
        isAtLetters = isInCapitals && Cell.isUpper(cell(index))
        numberEnd = written.count
        return writeSymbol(after: index, digits: cells[start..<index].reversed().prefix(while: Cell.isDigit).count)
    }

    /// Writes one group of digits, whose number sign is at `start`, with its
    /// commas, points, and fraction in EBAE's signs. It is a fraction only
    /// when no letters stand before it: "S.W.1;" ends in ⠼⠁⠆ too. Returns the
    /// index after it.
    private mutating func writeGroup(at start: Int, isAfterWhole: Bool, isAfterLetters: Bool) -> Int {
        written.append(Cell.numberSign)
        var index = start + 1
        while cell(index) == Cell.dot3 {
            written.append(Cell.dot3)
            index += 1
        }
        if cell(index) == Cell.dot2 {
            written.append(Cell.italic)
            index += 1
        }
        var mayBeFraction = index == start + 1 && !isAfterLetters
        while true {
            let digits = index..<(cells[index...].firstIndex { !Cell.isDigit($0) } ?? cells.count)
            written += cells[digits]
            index = digits.upperBound
            if mayBeFraction, let denominator = denominator(under: digits, isAfterWhole: isAfterWhole) {
                written.append(Cell.dots34)
                written += cells[denominator].map { $0 >> 1 }
                return denominator.upperBound
            }
            guard [Cell.dot2, Cell.dot3].contains(cell(index)), Cell.isDigit(cell(index + 1)) else { return index }
            written.append(cells[index] == Cell.dot3 ? Cell.dot2 : Cell.italic)
            index += 1
            mayBeFraction = false
        }
    }

    /// Whether the sign for per cent, ⠒⠏, is at `index`, with no letters after it.
    private func isPerCent(at index: Int) -> Bool {
        has(Cell.con, Cell.p, at: index) && !Cell.isUpper(cell(index + 2))
    }

    /// Writes what stands at `index`, right after a number whose last
    /// `digits` cells are digits, where British braille writes it in its own
    /// way. Returns the index after what is written, `index` for anything
    /// else.
    private mutating func writeSymbol(after index: Int, digits: Int) -> Int {
        switch cell(index) {
        case Cell.capital where Cell.isLoweredDigit(cell(index + 1)) && (isInBrackets || cell(index + 1) != Cell.bracket || cell(index + 2) == Cell.blank):
            // The separation sign, before a mark; ⠠⠶ before more is a square bracket that opens, unless one is open.
            return index + 1
        case Cell.closingQuote where !isInQuotation:
            written += [Cell.letterSign, Cell.d, Cell.g]
            return index + 1
        case Cell.con where isPerCent(at: index):
            written += [Cell.dot4, Cell.con, Cell.p]
            return index + 2
        case Cell.dot4 where has(Cell.dot4, Cell.in, Cell.in, at: index):
            written += [Cell.dot4, Cell.in]
            return index + 3
        case Cell.dot4 where has(Cell.dot4, Cell.in, at: index):
            written.append(Cell.dot3)
            return index + 2
        case Cell.hyphen:
            // The number sign holds over no hyphen (6.1.3), so digits' cells
            // are letters, "8-cab" ⠼⠓⠤⠉⠁⠃. It did hold before 2004, and one
            // or two of them, or no more than the number has, are taken for
            // "1914-18" ⠼⠁⠊⠁⠙⠤⠁⠓.
            let letters = cells[(index + 1)...].prefix(while: Cell.isDigit)
            guard letters.count > max(2, digits) else { return index }
            written += [Cell.hyphen, Cell.letterSign] + letters
            return letters.endIndex
        default:
            return index
        }
    }

    /// The lowered digits right after the digits `numerator`, where they are
    /// its denominator and not marks; nil where they are not. Both are the
    /// same cells, "1." and "¼" ⠼⠁⠲, and a separation sign tells a mark
    /// only "where the punctuation sign could reasonably be misread" (6.5.6).
    /// So a proper fraction it must be, and
    /// - "½", for "1;" is hardly ever print, or a fraction after a whole
    ///   number, "2¾" ⠼⠃⠼⠉⠲;
    /// - or a fraction before the separation sign and a mark, "¼." ⠼⠁⠲⠠⠲, a hyphen, or pence, "¼-inch" and "¼p" ⠼⠁⠲⠰⠏; or
    /// - inside a sentence: neither first in the text, as a list's number is,
    ///   nor before a capital, in braille that writes capitals. A colon may
    ///   stand there too, so "⅓" ⠼⠁⠒ needs "of" after it.
    private func denominator(under numerator: Range<Int>, isAfterWhole: Bool) -> Range<Int>? {
        let start = numerator.upperBound
        var end = cells[start...].firstIndex { !Cell.isLoweredDigit($0) } ?? cells.count
        // A bracket or a quotation mark that closes ends it: "(see 3)." ⠼⠉⠶⠲,
        // but the first of two brackets is the 7 of "(1/7)".
        let closing = cells[start..<end].indices.filter {
            (isInBrackets && cells[$0] == Cell.bracket) || (isInQuotation && cells[$0] == Cell.closingQuote)
        }
        let isSeventh = closing.count > 1 && closing[0] == start && cells[start + 1] == Cell.bracket
        if let close = isSeventh ? closing[1] : closing.first { end = close }
        guard let top = Self.value(of: cells[numerator]), let bottom = Self.value(of: cells[start..<end].map { $0 >> 1 }), top < bottom
        else { return nil }
        if isAfterWhole || bottom == 2 { return start..<end }
        let next = cell(end + 1)
        if cell(end) != Cell.blank {
            let isBeforePence = cell(end) == Cell.letterSign && (next == Cell.p || next == Cell.d)
            let isBeforeMark = cell(end) == Cell.capital && Cell.isLoweredDigit(next)
            return cell(end) == Cell.hyphen || isBeforePence || isBeforeMark || isSeventh ? start..<end : nil
        }
        let isInSentence = hasCapitals && numerator.lowerBound > 1 && Cell.isUpper(next)
        return isInSentence && (bottom != 3 || next == Cell.of) ? start..<end : nil
    }

    /// The number that `digits` write, of four digits at most and with no
    /// zero before it, as a fraction's are; nil for any other.
    private static func value(of digits: some Collection<UInt8>) -> Int? {
        guard (1...4).contains(digits.count), digits.first != Cell.digits.last else { return nil }
        return number(of: digits)
    }

    /// The number that `digits` write.
    private static func number(of digits: some Collection<UInt8>) -> Int {
        digits.reduce(0) { value, cell in
            value * 10 + ((Cell.digits.firstIndex(of: cell) ?? 9) + 1) % 10
        }
    }
}
