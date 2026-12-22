import Foundation
import TextMouthBase

// MARK: - A Rule

/// One correction of the experimental transcript cleanup (FR05): wherever a
/// transcript's sentence holds `pattern`, in any case, `replacement` is
/// written instead, in the case the sentence wrote the pattern
/// (`TranscriptCleanup`).
///
/// TextMouth's own rules come from measuring the recognizer on speech whose
/// text was known (`TranscriptAccuracy`, in the tests,
/// TRANSCRIPT-CLEANUP-RESEARCH-2026-10-04.md); the user can add their own,
/// such as the names in a series the recognizer always spells wrong.
struct TranscriptCleanupRule: Equatable, Sendable {
    /// What the recognizer writes, matched in any case: one word or several,
    /// a single space between each two.
    var pattern: String
    /// What is written in its place.
    var replacement: String
    /// Whether the pattern matches whole words only, the punctuation around
    /// them aside, or wherever its letters stand, inside words too.
    var wholeWord: Bool
    /// How many times the correction was right in the measurements it came
    /// from: every time its pattern was heard. 0 for a rule not measured,
    /// such as one the user wrote.
    var evidence: Int
    /// Why the rule is there, in plain words, for whoever reads the file;
    /// nil for none.
    var note: String?
}

extension TranscriptCleanupRule: Codable {
    enum CodingKeys: String, CodingKey {
        case pattern, replacement, wholeWord, evidence, note
    }

    /// Reads a rule as transcript-cleanup.json writes it, forgiving what a
    /// hand edit leaves: white space around and between the words of the
    /// pattern and the replacement is made single spaces, a rule without
    /// `wholeWord` matches whole words, and one without `evidence` has none.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        pattern = Self.singleSpaced(try container.decode(String.self, forKey: .pattern))
        replacement = Self.singleSpaced(try container.decode(String.self, forKey: .replacement))
        wholeWord = try container.decodeIfPresent(Bool.self, forKey: .wholeWord) ?? true
        evidence = try container.wholeNumber(forKey: .evidence) ?? 0
        note = try container.decodeIfPresent(String.self, forKey: .note)
    }

    /// `text` with each run of white space made one space, and none at
    /// either end.
    static func singleSpaced(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

extension TranscriptCleanupRule {
    /// Why the rule can't be used: the field at fault, and what about it, in
    /// words that go on from the field's name, as in "is empty"; nil when it
    /// can. A rule must have a pattern holding a letter or a figure, each of
    /// whose words does when it matches whole words; a replacement; and no
    /// pattern of its own in its replacement, so that cleaning up a transcript
    /// again changes nothing more.
    func validationFailure() -> (field: CodingKeys, words: String)? {
        if pattern.isEmpty {
            return (.pattern, "is empty")  // l10n: no (a rule file's damage reason, English by question 3)
        }
        if !pattern.contains(where: { $0.isLetter || $0.isNumber }) {
            return (.pattern, "holds no letter or figure")  // l10n: no (a rule file's damage reason, English by question 3)
        }
        if wholeWord, pattern.split(separator: " ").contains(where: { word in !word.contains { $0.isLetter || $0.isNumber } }) {
            return (.pattern, "holds a word with no letter or figure, which no whole word matches")  // l10n: no (a rule file's damage reason, English by question 3)
        }
        if replacement.isEmpty {
            return (.replacement, "is empty")  // l10n: no (a rule file's damage reason, English by question 3)
        }
        if evidence < 0 {
            return (.evidence, "is \(evidence), below 0")  // l10n: no (a rule file's damage reason, English by question 3)
        }
        if TranscriptCleanup(rules: [self]).cleaned(replacement).corrections.first ?? 0 > 0 {
            return (.replacement, "holds the pattern itself, so every cleanup would change it again")  // l10n: no (a rule file's damage reason, English by question 3)
        }
        return nil
    }
}

// MARK: - A Rule File

/// The rules of the experimental transcript cleanup (FR05), as
/// transcript-cleanup.json holds them: TextMouth's own, in its bundle, or
/// the user's copy in the data directory (`TranscriptCleanupRuleFile`).
///
/// The rules have a version and a date of their own, which a transcript
/// cleaned up with them records (`TranscriptCleanupNote`). `about` says what
/// the file is, for whoever opens it; TextMouth reads nothing from it.
struct TranscriptCleanupRuleSet: Codable, Equatable, Sendable {
    /// The layout of transcript-cleanup.json this TextMouth reads.
    static let currentFormat = 1

    /// The file's layout (`currentFormat`).
    var format: Int
    /// The rules' version, which goes up whenever they change.
    var version: Int
    /// The day this version was made, as "2026-10-04".
    var date: String
    /// What the file is, for whoever reads it.
    var about: String?
    /// The rules, applied in order.
    var rules: [TranscriptCleanupRule]

    /// Rules of the current layout.
    init(version: Int, date: String, about: String? = nil, rules: [TranscriptCleanupRule]) {
        format = Self.currentFormat
        self.version = version
        self.date = date
        self.about = about
        self.rules = rules
    }

    enum CodingKeys: String, CodingKey {
        case format, version, date, about, rules
    }

    /// Reads the rules as transcript-cleanup.json writes them; a file
    /// without `format` is of the first layout.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        format = try container.wholeNumber(forKey: .format) ?? Self.currentFormat
        version = try container.wholeNumber(forKey: .version) ?? container.decode(Int.self, forKey: .version)
        date = try container.decode(String.self, forKey: .date)
        about = try container.decodeIfPresent(String.self, forKey: .about)
        rules = try container.decode([TranscriptCleanupRule].self, forKey: .rules)
    }

    /// The rules `bytes` hold, as transcript-cleanup.json writes them,
    /// valid.
    /// - Throws: Why they can't be used, and the line to mend (FR116).
    static func decoded(_ bytes: Data) throws(Unusable) -> TranscriptCleanupRuleSet {
        let rules: TranscriptCleanupRuleSet
        do {
            rules = try JSONDecoder().decode(TranscriptCleanupRuleSet.self, from: bytes)
        } catch {
            throw Unusable(reason: TranscriptStore.describe(error), line: JSONLines(bytes)?.lineToMend(after: error))
        }
        if let (path, words) = rules.validationFailure() {
            throw Unusable(reason: "\(TranscriptStore.spelled(path)) \(words)", line: JSONLines(bytes)?.line(ofValueAt: path))
        }
        return rules
    }

    /// Why a rule file can't be used, never quoting the rules, since a log
    /// line may carry it.
    struct Unusable: Error, Equatable {
        /// What is wrong, naming the field at fault as the file spells it, as
        /// in "rules[2].replacement is empty".
        let reason: String
        /// The line of the file to mend, counted from 1; nil when no one line
        /// is at fault, as when the file can't be read or lacks its rules.
        let line: Int?
    }

    /// Why the rules can't be used: the way to the first field at fault, and
    /// what about it, in words that go on from its name; nil when they can.
    func validationFailure() -> (path: [any CodingKey], words: String)? {
        if format != Self.currentFormat {
            return ([CodingKeys.format], "\(format) is not the supported \(Self.currentFormat)")  // l10n: no (a rule file's damage reason, English by question 3)
        }
        if version < 1 {
            return ([CodingKeys.version], "is \(version), below 1")  // l10n: no (a rule file's damage reason, English by question 3)
        }
        if Self.day(date) == nil {
            return ([CodingKeys.date], "is not a day written as 2026-10-04")  // l10n: no (a rule file's damage reason, English by question 3)
        }
        for (number, rule) in rules.enumerated() {
            if let failure = rule.validationFailure() {
                return ([CodingKeys.rules, LibraryViewFileKey(number), failure.field], failure.words)
            }
        }
        return nil
    }

    /// The day `text` names, written as "2026-10-04", at its start in UTC;
    /// nil for text that names none.
    static func day(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.date(from: text)
    }

    /// The rules' day, as the user's own words give a date: "October 4,
    /// 2026"; the file's own spelling when it names no day. The day is the
    /// same wherever the Mac is: it is read and written in UTC.
    var dayName: String {
        Self.dayName(date)
    }

    /// The day `text` names, written as "2026-10-04", in the user's own
    /// words: "October 4, 2026"; `text` itself when it names no day.
    static func dayName(_ text: String) -> String {
        guard let day = day(text) else { return text }
        return day.formatted(Date.FormatStyle(
            date: .long, time: .omitted, locale: InterfaceLanguage.current.locale, timeZone: TimeZone(identifier: "UTC") ?? .gmt
        ))
    }
}

// MARK: - Reading a File Written by Hand

private extension KeyedDecodingContainer {
    /// The whole number at `key`; nil when there is none. One with a fraction,
    /// such as a version of 1.5, the decoder refuses with an error of its own
    /// that doesn't say which value it is, and then calls the text no JSON
    /// (measured on macOS 27.2): the refusal thrown here names the value.
    func wholeNumber(forKey key: Key) throws -> Int? {
        do {
            return try decodeIfPresent(Int.self, forKey: key)
        } catch where !(error is DecodingError) {
            throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "not a whole number")  // l10n: no (never shown: the refusal is described by its kind and place)
        }
    }
}
