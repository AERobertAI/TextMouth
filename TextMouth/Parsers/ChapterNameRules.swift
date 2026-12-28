import Foundation

// MARK: - Naming a Talking Book's Chapters (FMT63)

/// The rules by which a talking book's generic chapter names, such as
/// "Section 3", are named from the book's audio at import: which names are
/// generic, which stretch of the audio is heard for each, and which of the
/// words heard becomes the name. The rules are pure: the recognizer that
/// hears the audio, and the import that asks it, are the app's
/// (`ChapterNaming`).
///
/// A name is generic when, ignoring punctuation, case, and accents, it is:
/// - empty;
/// - a bare number, in digits up to 999, or a Roman numeral up to 399 when
///   the book also numbers a chapter with the numeral before or after it;
/// - or numbers that label words name ("chapter", "section", "part",
///   "track", the book's language's own), in digits, as Roman numerals, or
///   in words ("Chapter Three", "Part 1 Chapter 3", "Section 3.1"), a label
///   before or after its number ("第 3 节", "1. Kapitel").
///
/// Anything else is a name, which the import leaves as the book gave it: a
/// number in words alone ("Seven") or after a word that only says "number"
/// ("No One"), an ordinal ("The First"), a date, a time, or a year with no
/// label ("12/5", "10:30", "1999"), a label without its number ("Part"), a
/// lone Roman numeral with no neighbour, which may be a word or a letter
/// ("CV", "C" of a glossary), and any other word ("Prologue"). What the
/// narrator says is read more loosely, a number in words alone or a label
/// alone saying nothing more (`heardName`). The word lists are short and
/// kept here, one table for each language the book may be in; English is
/// always among them, since a book in any language may number its chapters
/// in English, and so are the interface language's words for the "Section
/// 3" the converter gives a heading it hears only (D1).
package enum ChapterNameRules {

    // MARK: - The Window

    /// The shortest and longest stretch of audio, in seconds, heard for a
    /// chapter's name: the name's own clip, widened to the first and cut to
    /// the second. Clips of 1.7 seconds or less came back empty six times
    /// out of eight when heard as they were, so the shortest is 3 seconds;
    /// a heading whose clip holds its whole section would feed the
    /// recognizer minutes of the book's text, so the longest is 10.
    package static let windowLengths: ClosedRange<TimeInterval> = 3...10

    /// The stretch of audio to hear for the name `clip` speaks: it starts
    /// where the clip starts and lasts as long as the clip, within
    /// `windowLengths`. A clip with no end plays to the end of its file,
    /// which is not known here, so it is heard for the longest window.
    package static func window(for clip: AudioClip) -> (start: TimeInterval, duration: TimeInterval) {
        let length = clip.endTime > clip.startTime ? clip.endTime - clip.startTime : windowLengths.upperBound
        return (clip.startTime, min(max(length, windowLengths.lowerBound), windowLengths.upperBound))
    }

    // MARK: - Generic Names

    /// Which of `names`, a book's chapter names as the book gives them, in
    /// its order, say nothing but a number, so that the audio may say more:
    /// one answer for each name, as the type's description says.
    ///
    /// A Roman numeral alone ("IV") is a number only beside its neighbour,
    /// the numeral before or after it as another of the book's names: a
    /// letter or two alone may be a word or a letter of the alphabet, and a
    /// glossary's "C", "I", and "V", or a chapter called "CV" or "Liv", is a
    /// name that a heard one must never replace.
    /// - Parameter language: the book's `dc:language` ("en", "de-AT", "deu"),
    ///   whose label words are known besides English's; nil or an unknown
    ///   language knows English's alone.
    package static func genericNames(in names: [String], language: String?) -> [Bool] {
        let words = Words.known(for: language)
        let numerals = names.map(romanNumeralAlone)
        let values = Set(numerals.compactMap { $0 })
        return zip(names, numerals).map { name, numeral in
            guard let numeral else { return isNumberOnly(name, words: words, heard: false) }
            return values.contains(numeral - 1) || values.contains(numeral + 1)
        }
    }

    /// Whether `name` alone is generic, as `genericNames(in:language:)`
    /// judges a book of that one name, where a Roman numeral alone has no
    /// neighbour and so is a name.
    package static func isGeneric(_ name: String, language: String?) -> Bool {
        genericNames(in: [name], language: language).first == true
    }

    /// What a word of a name is to the rules.
    private enum WordKind {
        /// A word that names a part of a book ("chapter").
        case label
        /// A word that only says "number" ("no").
        case numberLabel
        /// Digits up to `largestChapterNumber`, or a Roman numeral.
        case numeral
        /// A number in words ("three").
        case numberWord
        /// A word that joins two numbers ("and").
        case joiner
        /// Any other word, which makes the name say more than a number.
        case other
    }

    /// What `token`, one of `tokens(of:)`, is in the words `words` knows.
    private static func kind(of token: String, in words: Words) -> WordKind {
        if words.labels.contains(token) { return .label }
        if words.numberLabels.contains(token) { return .numberLabel }
        if isChapterNumber(token) || romanValues[token] != nil { return .numeral }
        if words.numbers.contains(token) { return .numberWord }
        return words.joiners.contains(token) ? .joiner : .other
    }

    /// Whether `text` says nothing but numbers, in the words `words` knows.
    ///
    /// A book's name (`heard` false) does when it is empty, a bare number,
    /// or numbers that labels name, the labels before or after them
    /// ("Chapter 3", "Section 3.1", "1. Kapitel"). There a number in words
    /// begins right after a label that names a part ("Chapter Three") and
    /// goes on through number words and joining words ("twenty and one"),
    /// and a joining word follows a number ("Chapter 3 and 4"). Two numbers
    /// with no label are a date or a time ("12/5", "10:30"), so a name; so
    /// is a label alone ("Part"), a number in words alone ("Seven"), and a
    /// number in words after a word that only says "number" ("No One").
    ///
    /// What is heard (`heard` true) is read more loosely, since a narrator
    /// reading "3" says "three" and the recognizer may write either: labels,
    /// numbers, and joining words in any order, and a label alone, which is
    /// a number's start, the narrator going on to say the number.
    private static func isNumberOnly(_ text: String, words: Words, heard: Bool) -> Bool {
        let kinds = tokens(of: text).map { kind(of: $0, in: words) }
        guard !kinds.contains(.other) else { return false }
        let hasNumber = kinds.contains(.numeral) || kinds.contains(.numberWord)
        // Joining words heard with no number say something else.
        if heard { return hasNumber || !kinds.contains(.joiner) }
        guard kinds.contains(.label) || kinds.contains(.numberLabel) else {
            return kinds.isEmpty || kinds == [.numeral]
        }
        var before: WordKind?
        for kind in kinds {
            switch kind {
            case .numberWord where before != .label && before != .numberWord && before != .joiner: return false
            case .joiner where before != .numeral && before != .numberWord: return false
            default: before = kind
            }
        }
        return hasNumber
    }

    /// The value of `name` when it is a Roman numeral alone, whatever its
    /// punctuation and case ("IV", "(iv)", "IV."), or nil.
    private static func romanNumeralAlone(_ name: String) -> Int? {
        let found = tokens(of: name)
        guard found.count == 1, let only = found.first else { return nil }
        return romanValues[only]
    }

    /// `text` as the lowercase words and numbers it holds, without accents
    /// or punctuation: "Capítulo 3." is ["capitulo", "3"].
    private static func tokens(of text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
    }

    /// Whether `token` is made of digits alone.
    private static func isDigits(_ token: String) -> Bool {
        !token.isEmpty && token.allSatisfy(\.isNumber)
    }

    /// The largest number in digits taken for a chapter's: a chapter 999 is
    /// believable, "1999" or "2026" is a year, which is a date, and a date
    /// is a name.
    private static let largestChapterNumber = 999

    /// Whether `token` is a number in digits (ASCII ones, with any zeros in
    /// front) that a chapter could have, up to `largestChapterNumber`.
    private static func isChapterNumber(_ token: String) -> Bool {
        Int(token).map { (0...largestChapterNumber).contains($0) } ?? false
    }

    /// The largest Roman numeral taken for a number: a chapter 399 is
    /// believable, "Mix" (1009) is a word.
    private static let largestRoman = 399

    /// Each Roman numeral from 1 to `largestRoman`, in lowercase and written
    /// in the usual way ("xiv", never "iiii" or "vx"), with its value: a
    /// token is one when it is a key here.
    private static let romanValues = Dictionary(uniqueKeysWithValues: (1...largestRoman).map { (romanNumeral($0), $0) })

    /// `number`, from 1 to 399, as a lowercase Roman numeral.
    private static func romanNumeral(_ number: Int) -> String {
        let hundreds = ["", "c", "cc", "ccc"]
        let tens = ["", "x", "xx", "xxx", "xl", "l", "lx", "lxx", "lxxx", "xc"]
        let ones = ["", "i", "ii", "iii", "iv", "v", "vi", "vii", "viii", "ix"]
        return hundreds[number / 100] + tens[number / 10 % 10] + ones[number % 10]
    }

    // MARK: - The Words

    /// The words that make a name generic, for one language.
    fileprivate struct Words {
        /// What a numbered part of a book is called ("chapter"), without
        /// accents, lowercase.
        var labels: Set<String>
        /// The words that only say "number" ("no"), after which a number
        /// counts only in digits or as a Roman numeral: "No. 5" is
        /// numbered, "No One" is a name.
        var numberLabels: Set<String>
        /// The numbers in words, from zero to twenty and the tens and the
        /// hundred, lowercase, without accents.
        var numbers: Set<String>
        /// The words that join the parts of a number ("twenty and one").
        var joiners: Set<String>

        /// The words of `language`, with English's and the interface
        /// language's label words, which a heading made by the converter for
        /// audio alone uses ("Section 3").
        static func known(for language: String?) -> Words {
            var known = english
            if let code = ChapterNameRules.languageCode(of: language), code != "en", let own = byLanguage[code] {
                known.merge(own)
            }
            known.labels.formUnion(interfaceLabels)
            return known
        }

        /// This language's words with `other`'s added.
        mutating func merge(_ other: Words) {
            labels.formUnion(other.labels)
            numberLabels.formUnion(other.numberLabels)
            numbers.formUnion(other.numbers)
            joiners.formUnion(other.joiners)
        }

        /// The label words of the placeholder the converter gives a heading
        /// it names by its place in the book, in the interface language it
        /// is written in ("Section 0": "section"). The converter's words
        /// are the interface's, so the same words are found here whatever
        /// the book's language is.
        private static var interfaceLabels: Set<String> {
            Set(ChapterNameRules.tokens(of: DAISYAudioWording.untitledSection(number: 0)).filter { !ChapterNameRules.isDigits($0) })
        }

        /// A language's words from space-separated lists.
        init(labels: String, numberLabels: String, numbers: String, joiners: String) {
            self.labels = Set(labels.split(separator: " ").map(String.init))
            self.numberLabels = Set(numberLabels.split(separator: " ").map(String.init))
            self.numbers = Set(numbers.split(separator: " ").map(String.init))
            self.joiners = Set(joiners.split(separator: " ").map(String.init))
        }

        /// English's, which every book knows.
        static let english = Words(
            labels: "chapter section part track book volume unit lesson disc cd", // l10n: no (words the rules match a name against, never shown)
            numberLabels: "number no", // l10n: no (words the rules match a name against, never shown)
            numbers: "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen " // l10n: no (words the rules match a name against, never shown)
                + "sixteen seventeen eighteen nineteen twenty thirty forty fifty sixty seventy eighty ninety hundred", // l10n: no (words the rules match a name against, never shown)
            joiners: "and" // l10n: no (words the rules match a name against, never shown)
        )

        /// The other languages' words, by their two-letter language codes.
        static let byLanguage: [String: Words] = [
            "de": Words( // l10n: no (words the rules match a name against, never shown)
                labels: "kapitel abschnitt teil track titel buch band lektion folge", // l10n: no (words the rules match a name against, never shown)
                numberLabels: "nummer nr", // l10n: no (words the rules match a name against, never shown)
                numbers: "null eins ein eine zwei drei vier funf sechs sieben acht neun zehn elf zwolf dreizehn vierzehn " // l10n: no (words the rules match a name against, never shown)
                    + "funfzehn sechzehn siebzehn achtzehn neunzehn zwanzig dreissig vierzig funfzig sechzig " // l10n: no (words the rules match a name against, never shown)
                    + "siebzig achtzig neunzig hundert", // l10n: no (words the rules match a name against, never shown)
                joiners: "und" // l10n: no (words the rules match a name against, never shown)
            ),
            "es": Words( // l10n: no (words the rules match a name against, never shown)
                labels: "capitulo seccion parte pista libro volumen leccion titulo", // l10n: no (words the rules match a name against, never shown)
                numberLabels: "numero", // l10n: no (words the rules match a name against, never shown)
                numbers: "cero uno una dos tres cuatro cinco seis siete ocho nueve diez once doce trece catorce quince " // l10n: no (words the rules match a name against, never shown)
                    + "dieciseis diecisiete dieciocho diecinueve veinte treinta cuarenta cincuenta sesenta setenta " // l10n: no (words the rules match a name against, never shown)
                    + "ochenta noventa cien ciento", // l10n: no (words the rules match a name against, never shown)
                joiners: "y" // l10n: no (words the rules match a name against, never shown)
            ),
            "fr": Words( // l10n: no (words the rules match a name against, never shown)
                labels: "chapitre section partie piste livre volume titre lecon", // l10n: no (words the rules match a name against, never shown)
                numberLabels: "numero", // l10n: no (words the rules match a name against, never shown)
                numbers: "zero un une deux trois quatre cinq six sept huit neuf dix onze douze treize quatorze quinze " // l10n: no (words the rules match a name against, never shown)
                    + "seize vingt trente quarante cinquante soixante cent", // l10n: no (words the rules match a name against, never shown)
                joiners: "et" // l10n: no (words the rules match a name against, never shown)
            ),
            "it": Words( // l10n: no (words the rules match a name against, never shown)
                labels: "capitolo sezione parte traccia libro volume lezione titolo", // l10n: no (words the rules match a name against, never shown)
                numberLabels: "numero", // l10n: no (words the rules match a name against, never shown)
                numbers: "zero uno una due tre quattro cinque sei sette otto nove dieci undici dodici tredici quattordici " // l10n: no (words the rules match a name against, never shown)
                    + "quindici sedici diciassette diciotto diciannove venti trenta quaranta cinquanta sessanta " // l10n: no (words the rules match a name against, never shown)
                    + "settanta ottanta novanta cento", // l10n: no (words the rules match a name against, never shown)
                joiners: "e" // l10n: no (words the rules match a name against, never shown)
            ),
            "nl": Words( // l10n: no (words the rules match a name against, never shown)
                labels: "hoofdstuk sectie deel track spoor boek les", // l10n: no (words the rules match a name against, never shown)
                numberLabels: "nummer nr", // l10n: no (words the rules match a name against, never shown)
                numbers: "nul een twee drie vier vijf zes zeven acht negen tien elf twaalf dertien veertien vijftien " // l10n: no (words the rules match a name against, never shown)
                    + "zestien zeventien achttien negentien twintig dertig veertig vijftig zestig zeventig tachtig " // l10n: no (words the rules match a name against, never shown)
                    + "negentig honderd", // l10n: no (words the rules match a name against, never shown)
                joiners: "en" // l10n: no (words the rules match a name against, never shown)
            ),
            "pt": Words( // l10n: no (words the rules match a name against, never shown)
                labels: "capitulo secao parte faixa livro volume licao titulo", // l10n: no (words the rules match a name against, never shown)
                numberLabels: "numero", // l10n: no (words the rules match a name against, never shown)
                numbers: "zero um uma dois duas tres quatro cinco seis sete oito nove dez onze doze treze catorze " // l10n: no (words the rules match a name against, never shown)
                    + "quatorze quinze dezesseis dezasseis dezessete dezassete dezoito dezenove vinte trinta quarenta " // l10n: no (words the rules match a name against, never shown)
                    + "cinquenta sessenta setenta oitenta noventa cem cento", // l10n: no (words the rules match a name against, never shown)
                joiners: "e" // l10n: no (words the rules match a name against, never shown)
            )
        ]
    }

    /// The languages whose own words are known besides English's, by their
    /// two-letter codes, for a report of what the rules cover.
    package static var coveredLanguages: [String] {
        ["en"] + Words.byLanguage.keys.sorted()
    }

    // MARK: - The Book's Language

    /// The two-letter code of the primary language of `tag`, a book's
    /// `dc:language` ("en-US", "de_AT", "fra", "ENG"): lowercase, with a
    /// three-letter code ("eng", "fre", "fra") brought to its two-letter
    /// one. Nil for no tag, or one that names no language.
    package static func languageCode(of tag: String?) -> String? {
        guard let primary = tag?.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map({ $0.lowercased() }),
              (2...3).contains(primary.count), primary.allSatisfy(\.isLetter) else { return languageCode(namedBy: tag) }
        guard primary.count == 3 else { return primary }
        // ISO 639-2 has two codes for some languages, the bibliographic
        // ("fre") and the terminologic ("fra"); `Locale` knows the second.
        return threeLetterCodes[primary] ?? Locale.LanguageCode(primary).identifier(.alpha2)
    }

    /// The code of the language `name` names in words, in English
    /// ("German") or in the language itself ("Deutsch"), as some books write
    /// their `dc:language`; nil for anything else. A word of two or three
    /// letters is taken for a code, not a name.
    private static func languageCode(namedBy name: String?) -> String? {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), name.count > 3 else { return nil }
        return codesByName[name.lowercased()]
    }

    /// Every two-letter code by its language's names, lowercased. Built once,
    /// and only for a book that names its language in words: it asks the
    /// system for two names of each of some 180 languages, and the rules ask
    /// for a book's language again for every chapter heard.
    private static let codesByName: [String: String] = {
        let english = Locale(identifier: "en_US")
        let pairs = Locale.LanguageCode.isoLanguageCodes.map(\.identifier).filter { $0.count == 2 }.flatMap { code in
            [english, Locale(identifier: code)].compactMap { locale in
                locale.localizedString(forLanguageCode: code).map { ($0.lowercased(), code) }
            }
        }
        return Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }()

    /// The bibliographic three-letter codes whose two-letter language `Locale`
    /// does not map from them.
    private static let threeLetterCodes = [
        "fre": "fr", "ger": "de", "dut": "nl", "chi": "zh", "cze": "cs", "gre": "el", "ice": "is", "mac": "mk",
        "may": "ms", "per": "fa", "rum": "ro", "slo": "sk", "tib": "bo", "wel": "cy", "baq": "eu", "arm": "hy",
        "geo": "ka", "bur": "my", "alb": "sq"
    ]

    /// The locale a recognizer is asked for, for a book whose `dc:language`
    /// is `tag`: its two-letter language with its region, such as "en-US",
    /// or only the language. Nil when the book gives no language.
    package static func locale(forLanguage tag: String?) -> Locale? {
        guard let code = languageCode(of: tag), let tag else { return nil }
        let parts = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0 == "-" || $0 == "_" })
        // A region follows the language: two letters ("US") or three digits.
        let region = parts.dropFirst().first { part in
            (part.count == 2 && part.allSatisfy(\.isLetter)) || (part.count == 3 && part.allSatisfy(\.isNumber))
        }
        return Locale(identifier: region.map { "\(code)-\($0.uppercased())" } ?? code)
    }

    // MARK: - The Name Heard

    /// The most words a heard name may have: a heading is a few words, and a
    /// longer run is the narrator going on into the book.
    package static let longestName = 12

    /// The name `sentences`, the first things said at a chapter's name clip
    /// in order, give the chapter in place of the generic name `bookName`:
    /// the shortest run of the first sentences, of no more than
    /// `longestName` words, that says more than a number. Nil when the
    /// first sentences say no more than the book's name did, or take more
    /// than `longestName` words to say it; the book's name then stays.
    ///
    /// The run is joined with spaces and a full stop that ends it is left
    /// out, since a heading is no sentence ("Chapter 3. The Storm").
    /// - Parameter language: the book's `dc:language`, for the words a
    ///   number is spoken in (see `isGeneric(_:language:)`).
    package static func heardName(from sentences: [TranscriptSentence], language: String?) -> String? {
        let words = Words.known(for: language)
        var name = ""
        var wordCount = 0
        for sentence in sentences {
            wordCount += sentence.wordCount
            guard wordCount <= longestName else { return nil }
            name = name.isEmpty ? sentence.text : name + " " + sentence.text
            if !isNumberOnly(name, words: words, heard: true) {
                return withoutClosingFullStop(name)
            }
        }
        return nil
    }

    /// `name` without the single full stop that ends it, if it has one
    /// ("The Storm." and "The Storm", but "Wait..." stays).
    private static func withoutClosingFullStop(_ name: String) -> String {
        guard name.hasSuffix("."), !name.hasSuffix("..") else { return name }
        return String(name.dropLast()).trimmingCharacters(in: .whitespaces)
    }
}
