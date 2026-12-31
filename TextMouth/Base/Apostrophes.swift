import Foundation

package extension StringProtocol {
    /// The text with a keyboard's plain mark for each that books, typists, and recognizers write in its place
    /// (`plainMark(for:includingHyphens:)`): its apostrophes and double quotation marks straight, its spaces plain,
    /// and, for searches through a book, its typeset hyphens plain too. So "don’t" and
    /// "don't", or "Mr. Darcy" with and without a no-break space, compare as one. A text without such a mark comes back as
    /// it is. Each mark is one UTF-16 unit, as the plain one is, so offsets stay the same.
    func foldingApostrophesAndSpaces(includingHyphens: Bool = false) -> String {
        var text = String(self)
        // Reading a whole chapter cut from an `NSString` is slow until it is UTF-8.
        text.makeContiguousUTF8()
        var (folded, copied) = ("", text.startIndex)
        for index in text.unicodeScalars.indices {
            guard let mark = plainMark(for: text.unicodeScalars[index], includingHyphens: includingHyphens) else { continue }
            folded.append(contentsOf: text[copied..<index])
            folded.unicodeScalars.append(mark)
            copied = text.unicodeScalars.index(after: index)
        }
        guard copied != text.startIndex else { return text }
        folded.append(contentsOf: text[copied...])
        return folded
    }

    /// The text in small letters, its apostrophes and double quotation marks straight and its spaces plain: how a search
    /// compares titles and names. A Mac's keyboard types the straight marks, an iPhone's the curly ones, and a title has
    /// either.
    func foldingCaseApostrophesAndSpaces() -> String {
        lowercased().foldingApostrophesAndSpaces()
    }

    /// Whether the text has an apostrophe or a double quotation mark among letters, as "O'Brien" and "’tis" do, or a space
    /// beside words or numbers, each of any kind. A mark or a space on its own can be meant as that very one.
    var hasApostropheOrSpaceInWords: Bool {
        foldingMarksInWords() != nil
    }

    /// What to look for when the query has a mark in its words, or nil to look for the query as typed.
    /// Search treats a hyphen like a space here, so both "well-read" and "1-3" allow typeset marks.
    /// Text rules keep their own treatment of punctuation.
    func foldingMarksInWords(includingHyphens: Bool = false) -> String? {
        let folded = foldingApostrophesAndSpaces(includingHyphens: includingHyphens)
        let plain = folded.unicodeScalars
        let quoted = plain.contains { $0 == "'" || $0 == "\"" } && plain.contains(where: \.properties.isAlphabetic)
        let separated = plain.contains(" ") || (includingHyphens && plain.contains("-"))
        return quoted || (separated && plain.contains(where: CharacterSet.alphanumerics.contains)) ? folded : nil
    }
}

/// The spaces that a typesetter puts in place of a plain one: the no-break space of "Mr. Darcy", the wide and thin ones,
/// and the narrow no-break space of "10 000". Each is one UTF-16 unit, as the plain one is.
package let typesetSpaces: [ClosedRange<UInt32>] = [0xA0...0xA0, 0x2000...0x200A, 0x202F...0x202F]

/// The hyphen, nonbreaking hyphen and en dash. Each occupies the same single UTF-16 unit as a typed hyphen.
/// Search Library's byte scan has to let every one of these through to the matcher.
package let typesetHyphens: [UInt32] = [0x2010, 0x2011, 0x2013]

/// The mark a keyboard types for one that is written in its place: the straight apostrophe for a curly or modifier one, the
/// straight double quotation mark for a curly or low one, and the plain space for one of `typesetSpaces`. Nil for any other
/// character; guillemets stay marks of their own.
private func plainMark(for scalar: Unicode.Scalar, includingHyphens: Bool) -> Unicode.Scalar? {
    switch scalar.value {
    case ..<0xA0: nil
    case 0x02BC, 0x2018, 0x2019: "'"
    case 0x201C...0x201F: "\""
    case let value where includingHyphens && typesetHyphens.contains(value): "-"
    case let value: typesetSpaces.contains { $0.contains(value) } ? " " : nil
    }
}
