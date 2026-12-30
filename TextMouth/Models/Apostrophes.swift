import Foundation

extension StringProtocol {
    /// The text with each curly or modifier apostrophe that books, typists,
    /// and recognizers write in place of a straight one (U+2019, U+2018,
    /// U+02BC) written straight, so "L’" and "L'", or "don’t" and "don't",
    /// compare as one. A text without one comes back as it is.
    func foldingApostrophes() -> String {
        guard contains(where: isCurlyApostrophe) else { return String(self) }
        return String(map { isCurlyApostrophe($0) ? "'" : $0 })
    }

    /// Whether the text has an apostrophe of any kind among letters, as "O'Brien" and "’tis" do. A mark on its own can
    /// be meant as that very mark.
    var hasApostropheInWords: Bool {
        contains { $0 == "'" || isCurlyApostrophe($0) } && contains { $0.isLetter && !isCurlyApostrophe($0) }
    }
}

/// Whether `character` is an apostrophe written in place of a straight one
/// (`StringProtocol.foldingApostrophes()`).
private func isCurlyApostrophe(_ character: Character) -> Bool {
    character == "\u{2019}" || character == "\u{2018}" || character == "\u{02BC}"
}
