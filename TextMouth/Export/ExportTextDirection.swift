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

    /// Whether a chapter in `language` (nil when the book names none) is
    /// written from right to left: by the language tag when known, else by
    /// whether the whole `chapterText` opens from the right. Used by both
    /// Formatted Text and Plain Text so a book's reading direction follows its
    /// chapter rather than shifting with a moving window or interface language.
    package static func isRightToLeft(language: String?, chapterText: String) -> Bool {
        language.map(isRightToLeft(language:)) ?? opensFromTheRight(chapterText)
    }

    /// Whether `document` is written from right to left: by its known language
    /// tag when set, else by whether its first letter in reading order is
    /// right-to-left (as for an untagged Arabic or Hebrew `.doc`).
    package static func isRightToLeft(document: ExportDocument) -> Bool {
        if let language = document.book.knownLanguage { return isRightToLeft(language: language) }
        return firstLetterIsRightToLeft(in: document.blocks) ?? false
    }

    /// Direction of the first alphabetic scalar in `blocks`, or nil when none.
    private static func firstLetterIsRightToLeft(in blocks: [ExportBlock]) -> Bool? {
        func check(_ text: String) -> Bool? {
            text.unicodeScalars.first(where: \.properties.isAlphabetic)?.isWrittenFromTheRight
        }
        for block in blocks {
            switch block {
            case .heading(let heading):
                if let dir = check(heading.plainText) { return dir }
            case .paragraph(let runs):
                for run in runs { if let dir = check(run.text) { return dir } }
            case .list(let list):
                for item in list.items {
                    if let dir = firstLetterIsRightToLeft(in: item.blocks) { return dir }
                }
            case .blockQuote(let quoted):
                if let dir = firstLetterIsRightToLeft(in: quoted) { return dir }
            case .codeBlock(let code):
                if let dir = check(code) { return dir }
            case .table(let table):
                for row in table.rows {
                    for cell in row { if let dir = check(cell) { return dir } }
                }
            case .thematicBreak, .pageBreak, .navigationTarget:
                break
            }
        }
        return nil
    }

    /// The stretches of a paragraph's text that are set from right to left
    /// and those that are not, for a format that marks each run of text with
    /// its direction, as Word's does. Word's mark is for right-to-left letters
    /// alone: the standard leaves open what it does to others (ISO/IEC
    /// 29500-1, 17.3.2.30).
    ///
    /// A space, a number, or a mark goes with the letters on both its sides
    /// when they go one way, and else the paragraph's way, as in the Unicode
    /// Bidirectional Algorithm (N1 and N2).
    package struct Stretches {
        /// The stretches not yet taken: how many Unicode scalars each has, the
        /// last also standing for whatever follows it.
        private var stretches: ArraySlice<(length: Int, isFromTheRight: Bool)> = []

        /// The stretches of `text`, a whole paragraph's.
        package init(of text: String, inRightToLeftParagraph: Bool) {
            guard inRightToLeftParagraph || text.unicodeScalars.contains(where: \.isWrittenFromTheRight) else {
                add(0, isFromTheRight: false)
                return
            }
            var last = inRightToLeftParagraph
            var waiting = 0
            for scalar in text.unicodeScalars {
                // An accent goes with the letter it stands on.
                if waiting == 0, scalar.properties.generalCategory == .nonspacingMark {
                    add(1, isFromTheRight: last)
                    continue
                }
                let isFromTheRight = scalar.isWrittenFromTheRight
                guard isFromTheRight || scalar.properties.isAlphabetic else {
                    waiting += 1
                    continue
                }
                add(waiting, isFromTheRight: last == isFromTheRight ? last : inRightToLeftParagraph)
                add(1, isFromTheRight: isFromTheRight)
                waiting = 0
                last = isFromTheRight
            }
            add(waiting, isFromTheRight: inRightToLeftParagraph)
        }

        /// Adds `length` scalars that go one way, to the last stretch when that goes the same.
        private mutating func add(_ length: Int, isFromTheRight: Bool) {
            if let last = stretches.indices.last, stretches[last].isFromTheRight == isFromTheRight {
                stretches[last].length += length
            } else {
                stretches.append((length, isFromTheRight))
            }
        }

        /// The next run of the paragraph, `text`, cut where the direction changes.
        package mutating func take(_ text: String) -> [(text: String, isFromTheRight: Bool)] {
            var parts: [(text: String, isFromTheRight: Bool)] = []
            var rest = text.unicodeScalars[...]
            while !rest.isEmpty, let stretch = stretches.first {
                let part = stretches.count == 1 ? rest : rest.prefix(stretch.length)
                if !part.isEmpty { parts.append((String(part), stretch.isFromTheRight)) }
                rest = rest[part.endIndex...]
                guard stretches.count > 1 else { break }
                let left = stretch.length - part.count
                if left == 0 { stretches.removeFirst() } else { stretches[stretches.startIndex].length = left }
            }
            return parts
        }
    }
}
