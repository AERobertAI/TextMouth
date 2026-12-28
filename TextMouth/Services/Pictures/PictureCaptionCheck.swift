import Foundation
import NaturalLanguage
import TextMouthBase
import TextMouthParsers

/// A picture can show a dog jumping even when Vision found no label.
/// Let the model describe the scene. Leave transcription to Vision and
/// never treat a name on a page as evidence of a person's identity.
enum PictureCaptionCheck {
    /// One short sentence, with the same length limits as a text-only
    /// answer. Check line breaks before cleaning can join two answers.
    static func checked(_ raw: String, against evidence: PictureEvidence, language: String) -> String? {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.count <= PictureEvidenceCheck.maximumLength, !line.contains(where: \.isNewline),
              !line.contains(quotation), !line.contains(where: \.isDirectionControl),
              !line.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }),
              !PictureNoteMark.isIn(line) else { return nil }
        let words = PictureEvidenceCheck.words(of: line)
        guard !words.isEmpty, words.count <= PictureEvidenceCheck.maximumWords else { return nil }

        // Classification labels, confidence scores and reader instructions
        // are never evidence of print. Do not splice separate cells or lines.
        let cells = evidence.tables.flatMap { $0.rows.flatMap { $0 } }
        let printed = Set(evidence.textLines + cells + evidence.codes.map(\.payload))
        guard let scene = scene(in: line, printed: printed), scene.contains(where: \.isLetter),
              isOneSentence(scene), !hasUnverifiedDetail(in: scene, language: language) else { return nil }
        return line
    }

    /// Only the checker inserts this placeholder. It never reaches the book.
    private static let quotation: Character = "\u{FFFC}"
    private static let pairs: [Character: Character] = [
        "\"": "\"", "'": "'", "“": "”", "‘": "’", "«": "»", "‹": "›", "„": "“",
        "「": "」", "『": "』", "《": "》", "\u{0060}": "\u{0060}",
    ]

    /// Remove a quotation from the part that claims to describe the
    /// scene only after matching the entire quote, including punctuation.
    /// An apostrophe within a word opens no quotation.
    private static func scene(in caption: String, printed: Set<String>) -> String? {
        var scene = ""
        var rest = caption[...]
        while let first = rest.popFirst() {
            if (first == "'" || first == "’"), scene.last?.isLetter == true, rest.first?.isLetter == true {
                scene.append(first)
            } else if let close = pairs[first] {
                guard let end = rest.firstIndex(of: close) else { return nil }
                let quote = rest[..<end].trimmingCharacters(in: .whitespaces)
                guard !quote.isEmpty, printed.contains(quote) else { return nil }
                scene.append(quotation)
                rest = rest[rest.index(after: end)...]
            } else if pairs.values.contains(first) || first.unicodeScalars.first?.properties.isQuotationMark == true {
                return nil
            } else {
                scene.append(first)
            }
        }

        // Some writers omit the quotes after "titled" or "says". Only
        // accept an exact reading to the end of the sentence there, too.
        var quotes = scene.count(where: { $0 == quotation })
        for word in scene.split(whereSeparator: { !$0.isLetter }) where printCues.contains(word.lowercased()) {
            let tail = scene[word.endIndex...].trimmingCharacters(in: cueSeparators)
            if tail.first == quotation {
                quotes -= 1
                continue
            }
            guard quotes == 0, !tail.isEmpty, printed.contains(tail) else { return nil }
            return String(scene[..<word.endIndex])
        }
        // A portrait of “…” could claim an identity even if the same
        // name occurs on the page. Require an explicit reading of print.
        return quotes == 0 ? scene : nil
    }

    /// The text of an inscription can follow these words without quotes.
    private static let printCues: Set<String> = [
        "reads", "says", "titled", "captioned", "labelled", "labeled", "marked", "word", "words", "spells",
        "dice", "titulado", "titulada", "intitulé", "intitulée", "indique", "diz", "lautet", "betitelt",
    ]
    private static let cueSeparators = CharacterSet.whitespaces.union(CharacterSet(charactersIn: ":,.!?…。！？"))

    /// A sentence break inside a checked quotation belongs to the
    /// printed words. Elsewhere it would start an unrequested second answer.
    private static func isOneSentence(_ scene: String) -> Bool {
        !scene.indices.contains { scene[..<$0].endsSentence(before: scene[$0]) }
    }

    /// A name, even one Vision read, is allowed as print alone. Check
    /// capitals and numerals independently of linguistic tagging, which
    /// varies with the language and the resources already on the device.
    private static func hasUnverifiedDetail(in scene: String, language: String) -> Bool {
        let base = Locale.Language(identifier: language).languageCode?.identifier ?? language
        let words = scene.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        for (index, word) in words.enumerated() {
            if word.contains(where: \.isNumber) { return true }
            // German also capitalizes ordinary nouns.
            if base != "de", word.dropFirst(index == 0 ? 1 : 0).contains(where: \.isUppercase) { return true }
            if base == "en", restrictedWords.contains(word.lowercased()) { return true }
        }

        // In particular, check the first word and scripts without case.
        // This is a local tagger. Never request a language asset download.
        let tagLanguage = NLLanguage(rawValue: base)
        let schemes = NLTagger.availableTagSchemes(for: .word, language: tagLanguage)
        guard let scheme = [NLTagScheme.nameTypeOrLexicalClass, .nameType, .lexicalClass].first(where: schemes.contains)
        else { return false }
        let tagger = NLTagger(tagSchemes: [scheme])
        tagger.string = scene
        let range = scene.startIndex..<scene.endIndex
        tagger.setLanguage(tagLanguage, range: range)
        let tags = tagger.tags(in: range, unit: .word, scheme: scheme, options: [.omitWhitespace, .omitPunctuation, .joinNames])
        return tags.contains { tag, range in
            // In several languages "one" also serves as the ordinary
            // indefinite article. A tagger can mark either use as a number.
            tag == .personalName || (tag == .number && !articles.contains(scene[range].lowercased()))
        }
    }

    /// Forms that can introduce an ordinary noun in the model's languages.
    private static let articles: Set<String> = [
        "a", "an", "un", "une", "una", "uno", "um", "uma", "ein", "eine", "einer", "einem", "einen",
        "en", "ett", "een", "bir", "một",
    ]

    /// English counts and introductions to identities are unsafe even
    /// where the tagger misses a word or a name is written in lower case.
    private static let restrictedWords: Set<String> = [
        "named", "called", "identified", "zero", "one", "two", "three", "four", "five", "six", "seven",
        "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen",
        "seventeen", "eighteen", "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy",
        "eighty", "ninety", "hundred", "thousand", "million", "billion", "dozen",
    ]
}
