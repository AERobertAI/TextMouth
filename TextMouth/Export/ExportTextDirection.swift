import Foundation
import TextMouthParsers

// MARK: - A Book's Language and Direction

extension ExportBookDetails {
    /// The book's language when it is a well-formed tag, else nil: a tag that
    /// is not one is no language (`languageTag(_:)`), and neither is "und"
    /// (undetermined), which is what an export of a book with no language says.
    package var knownLanguage: String? {
        language.flatMap(Self.languageTag).flatMap { $0.lowercased() == "und" ? nil : $0 }
    }
}

/// Which way text is written, from its language or from its letters, and
/// which of the kinds of script that word processors keep apart it is in.
package enum ExportTextDirection {
    /// Whether the language tag `tag` is Chinese, Japanese, or Korean, whose
    /// text has a language of its own in a word processor's document.
    package static func isEastAsian(language tag: String) -> Bool {
        ["zh", "ja", "ko"].contains(tag.lowercased().prefix { $0 != "-" })
    }

    /// The languages written from right to left when their tag names no
    /// script. Kurdish, Sindhi, Kashmiri, and Uyghur are not among them: each
    /// is written in more than one script, so only a script (or "ckb", Central
    /// Kurdish, which is Arabic) says.
    private static let rightToLeftLanguages: Set<String> = [
        "ar", "arc", "ckb", "dv", "fa", "he", "iw", "nqo", "ps", "syr", "ur", "yi",
    ]
    /// The scripts written from right to left, in the lower case of their
    /// four-letter subtags: a tag with one of them is right to left whatever
    /// its language, and a tag with any other script is not.
    private static let rightToLeftScripts: Set<String> = [
        "adlm", "arab", "hebr", "mand", "mend", "nkoo", "rohg", "samr", "syrc", "thaa",
    ]

    /// Whether the language tag `tag` is written from right to left: by its
    /// script when it has one (`ar-Latn` is not, `pa-Arab` is), else by its
    /// language (`ar` is, `ku` is not).
    package static func isRightToLeft(language tag: String) -> Bool {
        let subtags = tag.lowercased().split(separator: "-").map(String.init)
        guard let primary = subtags.first else { return false }
        // The script is the first four-letter subtag, before any extension
        // (a singleton) or private use.
        let script = subtags.dropFirst().prefix { $0.count > 1 }.first { $0.count == 4 && $0.allSatisfy(\.isLetter) }
        if let script {
            return rightToLeftScripts.contains(script)
        }
        return rightToLeftLanguages.contains(primary)
    }

    /// Whether the first letter of `text` is of a script written from right
    /// to left: how a paragraph in no known language takes its direction, as
    /// HTML's `dir="auto"` does.
    package static func opensFromTheRight(_ text: String) -> Bool {
        text.unicodeScalars.first(where: \.properties.isAlphabetic)?.isWrittenFromTheRight ?? false
    }

    /// Whether `text`, a stretch of a paragraph, is set from right to left:
    /// when it has a letter of a script written so, or, in a paragraph
    /// `inRightToLeftParagraph`, when it has no letter of any other script
    /// (its numbers and marks go the paragraph's way).
    package static func isSetFromTheRight(_ text: String, inRightToLeftParagraph: Bool) -> Bool {
        var hasOtherLetters = false
        for scalar in text.unicodeScalars where scalar.value >= 0x41 {
            if scalar.isWrittenFromTheRight { return true }
            hasOtherLetters = hasOtherLetters || (inRightToLeftParagraph && scalar.properties.isAlphabetic)
        }
        return inRightToLeftParagraph && !hasOtherLetters
    }
}
