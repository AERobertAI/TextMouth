import Foundation

package extension StringProtocol {
    /// The text with each curly or modifier apostrophe that books, typists,
    /// and recognizers write in place of a straight one (U+2019, U+2018,
    /// U+02BC) written straight, so "L’" and "L'", or "don’t" and "don't",
    /// compare as one. A text without one comes back as it is. Each mark is
    /// one UTF-16 unit, as the straight one is, so offsets stay the same.
    func foldingApostrophes() -> String {
        var text = String(self)
        // Reading a whole chapter cut from an `NSString` is slow until it is UTF-8.
        text.makeContiguousUTF8()
        return text.writing("'", for: isCurlyApostrophe)
    }

    /// The text with its apostrophes straight and a plain space for each of a typesetter's (`typesetSpaces`), so that
    /// "Mr. Darcy" compares as it is typed. Offsets stay the same.
    func foldingApostrophesAndSpaces() -> String {
        foldingApostrophes().writing(" ", for: isTypesetSpace)
    }

    /// The text in small letters, its apostrophes straight and its spaces plain: how a search compares titles and names.
    /// A Mac's keyboard types the straight mark, an iPhone's the curly one, and a title has either.
    func foldingCaseApostrophesAndSpaces() -> String {
        lowercased().foldingApostrophesAndSpaces()
    }

    /// Whether the text has an apostrophe among letters, as "O'Brien" and "’tis" do, or a space beside words or numbers,
    /// each of any kind. A mark or a space on its own can be meant as that very one.
    var hasApostropheOrSpaceInWords: Bool {
        let scalars = unicodeScalars
        return scalars.contains { $0 == "'" || isCurlyApostrophe($0) }
            && scalars.contains { $0.properties.isAlphabetic && !isCurlyApostrophe($0) }
            || scalars.contains { $0 == " " || isTypesetSpace($0) }
            && scalars.contains(where: CharacterSet.alphanumerics.contains)
    }
}

/// The spaces that a typesetter puts in place of a plain one: the no-break space of "Mr. Darcy", the wide and thin ones,
/// and the narrow no-break space of "10 000". Each is one UTF-16 unit, as the plain one is.
package let typesetSpaces: [ClosedRange<UInt32>] = [0xA0...0xA0, 0x2000...0x200A, 0x202F...0x202F]

/// Whether `scalar` is one of `typesetSpaces`.
private func isTypesetSpace(_ scalar: Unicode.Scalar) -> Bool {
    scalar.value >= 0xA0 && typesetSpaces.contains { $0.contains(scalar.value) }
}

private extension String {
    /// The text with `mark` written for each scalar that `isFolded` takes, or the text itself when it has none.
    func writing(_ mark: String, for isFolded: (Unicode.Scalar) -> Bool) -> String {
        guard unicodeScalars.contains(where: isFolded) else { return self }
        return unicodeScalars.split(omittingEmptySubsequences: false, whereSeparator: isFolded)
            .map { String($0) }
            .joined(separator: mark)
    }
}

/// Whether `scalar` is an apostrophe written in place of a straight one
/// (`StringProtocol.foldingApostrophes()`).
private func isCurlyApostrophe(_ scalar: Unicode.Scalar) -> Bool {
    scalar == "\u{2019}" || scalar == "\u{2018}" || scalar == "\u{02BC}"
}
