import Foundation
import TextMouthParsers

// MARK: - A print page's number

/// The number of a page of the printed book as a braille page shows it
/// (PG15): the print page number of BANA's Braille Formats (2016), §1.11 to
/// §1.13, made from the page's label in content.md ("12", "xii", "6-12").
///
/// Its digits follow the number sign in the cells of the letters a to j, as
/// the braille page number's do (`BrailleLayout.pageNumberCells(_:)`),
/// whatever the table of the text.
struct BraillePrintPageNumber: Equatable, Sendable {
    /// How the pages of one run are counted. Numbers of different systems
    /// are never combined (§1.11.8).
    private enum System: Equatable {
        case arabic
        case roman(capitals: Bool)
    }

    /// The cells the pages of one run share: a letter or a chapter's number
    /// before the page's own ("R" of "R1", "6" of "6-12"); empty for most.
    private let lead: String
    private let system: System
    /// The first page the number names, in cells, and its place in the run.
    private var first: (cells: String, value: Int)
    /// The last page it names: the first one, but for a number that names
    /// several pages ("44-45").
    private var last: (cells: String, value: Int)

    static func == (one: BraillePrintPageNumber, other: BraillePrintPageNumber) -> Bool {
        one.lead == other.lead && one.system == other.system && one.first == other.first && one.last == other.last
    }

    /// The most cells a number may take. A line has 18 cells or more, so
    /// there is always room for a number, two continuation letters, and the
    /// three blank cells before them.
    private static let maximumCells = 12

    /// The number's cells: the shared part, the first page, and after a
    /// hyphen the last, when it names several (§1.13.1c, Example 1-12:
    /// "IV49-51" is ⠠⠠⠊⠧⠼⠙⠊⠤⠼⠑⠁).
    var cells: String {
        lead + first.cells + (first == last ? "" : Cells.hyphen + last.cells)
    }

    // MARK: Combining pages

    /// This page's number together with those of the pages `before` it that
    /// have no text: "When a page is blank or has only an uncaptioned
    /// illustration, combine that/those page(s) with the next page on which
    /// text occurs" (§1.11.8d), as in Sample 1-3's ⠼⠙⠤⠼⠑. A page before that
    /// has no number, is numbered in another system ("Do not combine
    /// different types of numbering systems", §1.11.8), or is not an earlier
    /// page of the same run ends the combination, and so does a number too
    /// long for a line.
    func combined(withPagesBefore before: [BraillePrintPageNumber?]) -> BraillePrintPageNumber {
        var result = self
        for page in before.reversed() {
            guard let page, page.lead == lead, page.system == system, page.last.value < result.first.value else { break }
            var longer = result
            longer.first = page.first
            guard longer.cells.unicodeScalars.count <= Self.maximumCells else { break }
            result = longer
        }
        return result
    }

    // MARK: Reading labels

    /// The number of each page labelled `labels`, in the book's order; nil
    /// for a page with no number to write, such as "Cover" (§1.11.6).
    ///
    /// The neighbours decide what a label of two numbers says. "6-12" beside
    /// "6-11" or "6-13" is page 12 of chapter 6, whose hyphen braille omits
    /// (§1.13.1c: ⠼⠋⠼⠁⠃); "44-45" between "43" and "46" is two facing pages,
    /// which keep it (§1.12.1: ⠼⠙⠙⠤⠼⠙⠑).
    /// - Parameter code: The code of English braille the text is in, which
    ///   says whether a Roman numeral follows a letter sign.
    static func numbers(for labels: [String], code: EnglishBrailleCode?) -> [BraillePrintPageNumber?] {
        let parts = labels.map(LabelParts.init)
        return parts.indices.map { index in
            guard let label = parts[index] else { return nil }
            let neighbours = [index - 1, index + 1].compactMap { parts.indices.contains($0) ? parts[$0] : nil }
            let number = BraillePrintPageNumber(label, neighbours: neighbours, code: code)
            return number.flatMap { $0.cells.unicodeScalars.count <= maximumCells ? $0 : nil }
        }
    }

    /// The number of the page whose label has `label`'s parts.
    private init?(_ label: LabelParts, neighbours: [LabelParts], code: EnglishBrailleCode?) {
        guard let number = label.numbers.first else {
            // A Roman numeral alone, as front matter has.
            let capitals = label.letters.uppercased()
            let isInCapitals = label.letters == capitals
            guard isInCapitals || label.letters == label.letters.lowercased(),
                  let value = MarkdownPageMarker.romanNumeralValue(capitals) else { return nil }
            lead = ""
            system = .roman(capitals: isInCapitals)
            first = (Self.romanCells(label.letters, code: code), value)
            last = first
            return
        }
        let letters = Self.leadCells(label.letters)
        system = .arabic
        guard label.numbers.count == 2, let second = label.numbers.last else {
            lead = letters
            first = (BrailleLayout.numberCells(number.text) + Self.suffixCells(label.suffix), number.value)
            last = first
            return
        }
        let end = (cells: BrailleLayout.numberCells(second.text) + Self.suffixCells(label.suffix), value: second.value)
        let isInChapter = second.value <= number.value || neighbours.contains {
            $0.letters == label.letters && $0.numbers.count == 2 && $0.numbers.first?.value == number.value
        }
        lead = isInChapter ? letters + BrailleLayout.numberCells(number.text) : letters
        first = isInChapter ? end : (BrailleLayout.numberCells(number.text), number.value)
        last = end
    }

    /// The parts of a page's label that names a number: letters, one or two
    /// runs of digits, and a letter after them, as in "xii", "12", "A-3",
    /// "6-12", "Reference 1", and "77S".
    private struct LabelParts {
        /// The letters before the digits, or the whole label when it has none.
        let letters: String
        /// The numbers, none for a label of letters alone.
        let numbers: [(text: String, value: Int)]
        /// The letter after the last number; empty without one.
        let suffix: String

        /// The parts of `label`; nil for a label of any other form.
        init?(_ label: String) {
            let form = /(?<letters>[A-Za-z]*)[ .]{0,2}[-\u{2010}-\u{2014}]?(?:(?<first>[0-9]{1,6})(?:[-\u{2010}-\u{2014}](?<second>[0-9]{1,6}))?(?<suffix>[A-Za-z]?))?/
            guard let match = label.wholeMatch(of: form) else { return nil }
            letters = String(match.letters)
            numbers = [match.first, match.second].compactMap { digits in
                digits.flatMap { digits in Int(digits).map { (String(digits), $0) } }
            }
            suffix = match.suffix.map(String.init) ?? ""
            // "A-" names no page, nor does a label with nothing in it.
            guard !numbers.isEmpty || (!letters.isEmpty && letters.count == label.count) else { return nil }
        }
    }

    // MARK: Cells

    /// The cells numbers and letters are written in.
    private enum Cells {
        /// Dots 3-6, the hyphen, which a change indicator's line is drawn
        /// with too.
        static let hyphen = "\u{2824}"
        /// Dot 6 before a capital letter, twice before a word in capitals.
        static let capitalSign = "\u{2820}"
        /// Dots 5-6: the grade 1 indicator, which older English braille
        /// calls the letter sign.
        static let letterSign = "\u{2830}"

        /// The cells of `letters`, whatever their case.
        static func letters(_ letters: String) -> String {
            String(String.UnicodeScalarView(letters.uppercased().utf8.compactMap { BrailleCells.cell(forASCII: $0) }))
        }
    }

    /// The letters before a page's number: a letter as it is (⠠⠎⠼⠁ for "S1"),
    /// a numeral or letters in capitals as they are (⠠⠠⠊⠧⠼⠙⠊ for "IV49",
    /// §1.13.1, Example 1-12), and a word as its first letter in capitals:
    /// "Words preceding page numbers are changed to an appropriate uppercase
    /// letter, e.g., change Reference 1 to R1" (§1.13.1d).
    private static func leadCells(_ letters: String) -> String {
        guard letters.count > 1 else { return capitalSigns(letters) + Cells.letters(letters) }
        let isShort = letters.count <= 3 || MarkdownPageMarker.romanNumeralValue(letters) != nil
        let kept = letters == letters.uppercased() && isShort ? letters : letters.prefix(1).uppercased()
        return capitalSigns(kept) + Cells.letters(kept)
    }

    /// The letter after a page's number: ⠠⠎ for "77S" (§1.13.1, Example
    /// 1-12). Unified English Braille, and older English braille with it,
    /// puts the grade 1 indicator before a lowercase a to j there, which
    /// would read as a digit (Rules of Unified English Braille 2024, §6.5.2:
    /// "3b" is ⠼⠉⠰⠃ and "3m" is ⠼⠉⠍).
    private static func suffixCells(_ letter: String) -> String {
        let readsAsDigit = ("a"..."j").contains(letter)
        return (readsAsDigit ? Cells.letterSign : capitalSigns(letter)) + Cells.letters(letter)
    }

    /// A Roman numeral. In Unified English Braille it needs the grade 1
    /// indicator only where its letters read as a word: a letter alone but i,
    /// and "cd" (Rules of Unified English Braille 2024, §5.7: "V-VII" is
    /// ⠰⠠⠧⠠⠤⠠⠠⠧⠊⠊, "viii-x" is ⠧⠊⠊⠊⠤⠰⠭), as in Braille Formats' own samples,
    /// ⠧⠊⠊ (2-12) and ⠰⠧ (2-21). Older English braille puts the letter sign
    /// before each lowercase one (English Braille American Edition, Rule III
    /// §16).
    private static func romanCells(_ numeral: String, code: EnglishBrailleCode?) -> String {
        let isLowercase = numeral == numeral.lowercased()
        let key = numeral.lowercased()
        let readsAsWord = (key.count == 1 && key != "i") || key == "cd"
        let isOlder = code == .american || code == .british
        let sign = isOlder ? isLowercase : readsAsWord
        return (sign ? Cells.letterSign : "") + capitalSigns(numeral) + Cells.letters(numeral)
    }

    /// The capital signs before `letters`: one before a capital letter, two
    /// before several, none before lowercase ones.
    private static func capitalSigns(_ letters: String) -> String {
        guard !letters.isEmpty, letters == letters.uppercased() else { return "" }
        return letters.count == 1 ? Cells.capitalSign : Cells.capitalSign + Cells.capitalSign
    }
}
