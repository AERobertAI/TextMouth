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
        // A soft hyphen or a zero-width separator can hide a word
        // such as "says", "named" or "three" from the checks below.
        guard line.count <= PictureEvidenceCheck.maximumLength, !line.contains(where: \.isNewline),
              !line.contains(quotation), !PictureNoteMark.isIn(line),
              !line.unicodeScalars.contains(where: {
                  $0.properties.isDefaultIgnorableCodePoint || $0.properties.generalCategory == .control
              }) else { return nil }
        let words = PictureEvidenceCheck.words(of: line)
        guard !words.isEmpty, words.count <= PictureEvidenceCheck.maximumWords else { return nil }

        let printed = Set(PictureEvidenceCheck.printedFindings(of: evidence))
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

        // An inscription must match to the end. Otherwise “Open”ing or
        // “Open” and closed could pass on the strength of Open alone.
        let quotes = scene.count(where: { $0 == quotation })
        var describesPrint = false
        var previous = ""
        for word in scene.split(whereSeparator: { !$0.isLetter }) {
            let token = word.lowercased()
            defer { previous = token }
            // When the alleged words come *before* "printed on" or
            // "written across", their start is ambiguous. Leave them
            // to Vision. A description of a printed page is still fine.
            if (previous == "printed" || previous == "written"), inscriptionPositions.contains(token) { return nil }
            // "A sign reading ..." reports print. "A child reading a
            // book" describes an action, as do many uses of "shows".
            let surface = printSurfaces.contains(token)
            if surface { describesPrint = true }
            let after = scene[word.endIndex...].drop(while: \.isWhitespace)
            let labelled = (surface || token == "text" || token == "letters") && (after.first == ":" || after.first == "：")
            guard labelled || printCues.contains(token) || (describesPrint && surfaceCues.contains(token)) else { continue }
            let tail = after.drop(while: { $0.isWhitespace || $0 == ":" || $0 == "：" || $0 == "," })
            // Strip at most the caption's own terminal mark. A sign's
            // decimals, punctuation and signs must match the source.
            let body = tail.last?.isSentenceTerminal == true ? tail.dropLast() : tail
            if quotes == 0 {
                guard !body.isEmpty, printed.contains(String(body)) || printed.contains(String(tail)) else { return nil }
            } else {
                guard quotes == 1, body.first == quotation else { return nil }
                // A page may have a quoted title and a separate feature,
                // such as instructions or illustrations. Accept only
                // those familiar nouns, never an open-ended continuation.
                let rest = body.dropFirst()
                if !rest.isEmpty {
                    let words = rest.split(whereSeparator: \.isWhitespace)
                    guard token == "titled", rest.first?.isWhitespace == true, words.count == 2,
                          words.first == "and", let feature = words.last, pageFeatures.contains(String(feature)) else { return nil }
                }
            }
            return String(scene[..<word.endIndex])
        }
        // A portrait of “…” could claim an identity even if the same
        // name occurs on the page. Require an explicit reading of print.
        return quotes == 0 ? scene : nil
    }

    /// The text of an inscription can follow these words without quotes.
    private static let printCues: Set<String> = [
        "reads", "says", "saying", "titled", "captioned", "labelled", "labeled", "marked", "word", "words", "spell", "spells",
        "dice", "titulado", "titulada", "intitulé", "intitulée", "indique", "diz", "lautet", "betitelt", "recita",
        "palabra", "palabras", "mot", "mots", "wort", "wörter", "parola", "parole", "scritta", "palavra", "palavras",
        "woord", "woorden", "ordet", "orden", "kelimesi", "yazıyor",
    ]
    /// In these constructions the inscription precedes its introduction.
    private static let inscriptionPositions: Set<String> = ["on", "across", "above", "below", "under", "along", "over"]
    /// Parts of a page that can be described alongside a checked title.
    private static let pageFeatures: Set<String> = [
        "instructions", "illustrations", "photographs", "diagrams", "tables", "headings", "paragraphs", "columns",
    ]
    private static let printSurfaces: Set<String> = [
        "sign", "banner", "poster", "plaque", "placard", "notice", "label", "billboard", "sticker", "inscription",
        "letrero", "cartel", "panneau", "pancarte", "schild", "plakat", "cartello", "placa",
    ]
    private static let surfaceCues: Set<String> = [
        "reading", "displaying", "displays", "showing", "shows", "bearing", "bears", "text", "slogan",
        "dit", "affiche", "lit", "steht", "texto", "muestra", "pone",
    ]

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
        // Parse cardinal words in the requested language, including
        // inflected forms that a tagger may treat as adjectives or nouns.
        let counts = NumberFormatter()
        counts.locale = Locale(identifier: language)
        counts.numberStyle = .spellOut
        let words = scene.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        for (index, word) in words.enumerated() {
            if word.contains(where: \.isNumber) { return true }
            // German also capitalizes ordinary nouns.
            if base != "de", word.dropFirst(index == 0 ? 1 : 0).contains(where: \.isUppercase) { return true }
            let token = word.lowercased()
            if identityCues.contains(token) || (base == "en" && magnitudes.contains(token)) { return true }
            // At sentence start a name has the same capital as an
            // ordinary word. Without a name tagger, a bare subject in
            // "Anne sits at a table" would pass even with no evidence.
            if base == "en", index == 1, personalVerbs.contains(token),
               let subject = words.first?.lowercased(), !ordinarySubjects.contains(subject) { return true }
            if !articles.contains(token), counts.number(from: token) != nil { return true }
        }
        let lower = PictureEvidence.collapsingWhitespace(scene.lowercased())
        if unverifiedPhrases.contains(where: { lower.contains($0) }) { return true }

        // In particular, check the first word and scripts without case.
        // This is a local tagger. Never request a language asset download.
        let tagLanguage = NLLanguage(rawValue: base == "zh" ? language : base)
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

    /// Reject an attempted identification even if the name is written
    /// in lower case or the device lacks a name tagger for the language.
    private static let identityCues: Set<String> = [
        "named", "called", "identified", "namens", "genannt", "llamado", "llamada", "nommé", "nommée",
        "chiamato", "chiamata", "chamado", "chamada", "genaamd", "bernama", "adında", "imieniem",
    ]

    /// Common English actions with a singular subject. A pronoun or
    /// determiner can safely introduce one without naming a person.
    private static let personalVerbs: Set<String> = [
        "is", "was", "has", "sits", "stands", "kneels", "poses", "smiles", "waves", "laughs",
        "speaks", "looks", "wears", "holds", "carries", "walks", "runs", "rides", "plays", "sings",
    ]
    private static let ordinarySubjects: Set<String> = [
        "a", "an", "the", "he", "she", "it", "this", "that", "there", "someone", "somebody", "everyone", "nobody",
    ]

    /// Names and inscriptions can be introduced by a phrase or in a
    /// script without spaces. Checked quotations have already been removed.
    private static let unverifiedPhrases = [
        "name is ", "name:", "se llama ", "s’appelle ", "s'appelle ", "si chiama ", "se chama ", // l10n: no (identity cues in model output)
        "名叫", "名为", "名為", "という名前", "という名の", "名前は", "이름은",
        "写着", "寫著", "写有", "寫有", "と書かれ", "と書いて", "と記され", "と表示", "라고 적", "라고 쓰", // l10n: no (print cues in model output)
    ]

    /// The formatter needs a leading number for "hundred" and does not
    /// read counting nouns such as "a pair" as numbers.
    private static let magnitudes: Set<String> = ["hundred", "thousand", "million", "billion", "dozen", "pair", "trio"]
}
