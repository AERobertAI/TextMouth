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
        guard text.unicodeScalars.contains(where: isCurlyApostrophe) else { return text }
        return text.unicodeScalars.split(omittingEmptySubsequences: false, whereSeparator: isCurlyApostrophe)
            .map { String($0) }
            .joined(separator: "'")
    }

    /// The text in small letters, its apostrophes straight: how a search compares titles and names. A Mac's keyboard types
    /// the straight mark, an iPhone's the curly one, and a title has either.
    func foldingCaseAndApostrophes() -> String {
        lowercased().foldingApostrophes()
    }

    /// Whether the text has an apostrophe of any kind among letters, as "O'Brien" and "’tis" do. A mark on its own can
    /// be meant as that very mark.
    var hasApostropheInWords: Bool {
        unicodeScalars.contains { $0 == "'" || isCurlyApostrophe($0) }
            && unicodeScalars.contains { $0.properties.isAlphabetic && !isCurlyApostrophe($0) }
    }
}

/// Whether `scalar` is an apostrophe written in place of a straight one
/// (`StringProtocol.foldingApostrophes()`).
private func isCurlyApostrophe(_ scalar: Unicode.Scalar) -> Bool {
    scalar == "\u{2019}" || scalar == "\u{2018}" || scalar == "\u{02BC}"
}
