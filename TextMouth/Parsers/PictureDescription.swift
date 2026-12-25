import Foundation

// MARK: - Who Wrote a Description

/// Who wrote the words a picture is read as.
///
/// The raw values are the words descriptions.json and content.md's picture
/// markers hold.
package enum PictureDescriptionSource: String, Codable, Sendable, CaseIterable {
    /// The book's own alternative text, which its author or publisher
    /// wrote. It is never overwritten, and no record holds one: the book does.
    case author
    /// The computer: Vision's facts, and on a device that has it the
    /// language model's sentence. Always read as the computer's.
    case machine
    /// A machine description the user changed in Edit Text. The user
    /// vouched for it, so it reads as the author's does, and describing the
    /// book again does not replace it.
    case edited
    /// Nobody: the words are TextMouth's note that the picture has no
    /// description (FR62). Only content.md's markers name it, never a record.
    case undescribed = "none"
}

/// How a machine description was made: which of the design's tiers.
package enum PictureDescriptionTier: String, Codable, Sendable, CaseIterable {
    /// Vision's facts in TextMouth's own template.
    case facts
    /// The language model's sentence, written from Vision's facts and
    /// checked against them.
    case sentence
    /// The language model's caption of the picture itself (iOS and macOS
    /// 27; not built yet, `PictureSentenceWriter.caption(of:)`).
    case caption
}

// MARK: - One Picture's Description

/// What descriptions.json holds for one picture of a book.
package struct PictureDescription: Equatable, Sendable, Codable {
    /// The longest text a description may hold, in Characters. A longer one
    /// in a file is refused as damaged (`PictureDescriptionRecord.validationFailure()`).
    package static let maximumTextLength = 20_000

    /// The SHA-256 of the picture's bytes, as lowercase hexadecimal digits:
    /// what finds the picture again when the book is read again.
    package var digest: String
    /// Where the picture first stands: the chapter's index among the book's
    /// chapters, and the picture's number in that chapter, both from 0. It
    /// tells a person reading the file where to look; the digest decides.
    package var chapter: Int
    package var order: Int
    /// Who wrote the description.
    package var source: PictureDescriptionSource
    /// The words that stand before the description when it is read, as they
    /// were written when it was made ("Image, described by the computer:"),
    /// or the whole line of a picture nothing could be said of ("Image, no
    /// description."). Kept with the description, so the book's text is
    /// written the same on every device and in every interface language.
    /// Empty for an edited description, whose words are the user's whole.
    package var mark: String
    /// The description. Empty when nothing could be said of the picture.
    package var text: String
    /// The language the description is written in, as a BCP 47 tag.
    package var language: String
    /// How it was made.
    package var tier: PictureDescriptionTier
    /// What made it, such as "Vision" or "Vision, FoundationModels".
    package var engine: String
    /// The operating system it was made on, such as "macOS 26.3.1": Vision's
    /// results change with each release.
    package var system: String
    /// When it was made, in whole seconds.
    package var createdAt: Date
    /// When the user last changed it in Edit Text; nil until then.
    package var editedAt: Date?
    /// The facts a machine description was written from, so a later, better
    /// engine can say what changed. Nil for a description of unknown origin.
    package var evidence: PictureEvidence?

    /// The words the picture is read as, in content.md and aloud: the mark,
    /// then the description, whichever of them there is.
    package var line: String {
        [mark, text].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Whether the user changed the description, so that describing the
    /// book again leaves it alone.
    package var isEdited: Bool { source == .edited }

    private enum CodingKeys: String, CodingKey {
        case digest, chapter, order, source, mark, text, language, tier, engine, system, createdAt, editedAt, evidence
    }

    /// A description of exactly these fields.
    package init(
        digest: String, chapter: Int = 0, order: Int = 0, source: PictureDescriptionSource = .machine,
        mark: String = "", text: String, language: String = "en", tier: PictureDescriptionTier = .facts,
        engine: String = "", system: String = "", createdAt: Date, editedAt: Date? = nil,
        evidence: PictureEvidence? = nil
    ) {
        self.digest = digest
        self.chapter = chapter
        self.order = order
        self.source = source
        self.mark = mark
        self.text = text
        self.language = language
        self.tier = tier
        self.engine = engine
        self.system = system
        self.createdAt = createdAt
        self.editedAt = editedAt
        self.evidence = evidence
    }

    /// Reads a description leniently where a later TextMouth may write more
    /// than this one knows: a source it does not know is the computer's,
    /// which is the safe reading, since such a description is then always
    /// said to be the computer's; a tier it does not know is `facts`.
    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        digest = try container.decode(String.self, forKey: .digest)
        chapter = try container.decodeIfPresent(Int.self, forKey: .chapter) ?? 0
        order = try container.decodeIfPresent(Int.self, forKey: .order) ?? 0
        let rawSource = try container.decode(String.self, forKey: .source)
        source = PictureDescriptionSource(rawValue: rawSource) ?? .machine
        mark = try container.decodeIfPresent(String.self, forKey: .mark) ?? ""
        text = try container.decode(String.self, forKey: .text)
        language = try container.decodeIfPresent(String.self, forKey: .language) ?? "en" // l10n: no (a language tag)
        let rawTier = try container.decodeIfPresent(String.self, forKey: .tier) ?? ""
        tier = PictureDescriptionTier(rawValue: rawTier) ?? .facts
        engine = try container.decodeIfPresent(String.self, forKey: .engine) ?? ""
        system = try container.decodeIfPresent(String.self, forKey: .system) ?? ""
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        editedAt = try container.decodeIfPresent(Date.self, forKey: .editedAt)
        evidence = try container.decodeIfPresent(PictureEvidence.self, forKey: .evidence)
    }
}

// MARK: - The Record

/// A book's picture descriptions: what descriptions.json in its package
/// holds (see `PictureDescriptionStore`).
///
/// It is a record, as a transcript is, not a cache: only describing the
/// book's pictures writes it, and only an edit of the book's text changes
/// it. The words written into content.md from it are the cache. It holds
/// the descriptions the computer made and the ones the user changed; the
/// author's own alternative text stays in the book and is never copied here.
package struct PictureDescriptionRecord: Equatable, Sendable, Codable {
    /// The layout this TextMouth reads and writes.
    package static let currentVersion = 1

    /// The most pictures one record may describe: more than any book holds,
    /// so a file that lists more is damaged or hostile.
    package static let maximumPictures = 100_000

    /// The layout's version.
    package var version: Int
    /// The build of TextMouth that last wrote the record.
    package var app: TranscriptAppBuild
    /// The pictures described, in the order the book shows them first.
    package var pictures: [PictureDescription]

    /// A record of `pictures`, written by the build that is running.
    package init(pictures: [PictureDescription] = [], app: TranscriptAppBuild = .current) {
        version = Self.currentVersion
        self.app = app
        self.pictures = pictures
    }

    /// The description of the picture whose bytes have the digest `digest`.
    package func description(forDigest digest: String) -> PictureDescription? {
        pictures.first { $0.digest == digest }
    }

    /// Every description by its picture's digest, for a caller that looks
    /// up many: one pass, where `description(forDigest:)` reads the list
    /// each time. Of two with one digest, which no valid record holds, the
    /// first stands, as `description(forDigest:)` answers.
    package var descriptionsByDigest: [String: PictureDescription] {
        Dictionary(pictures.map { ($0.digest, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The description of the picture whose digest begins with `prefix`, as
    /// a marker in content.md names it (`MarkdownPictureMarker.digest`); nil
    /// for an empty prefix, and when several pictures share it.
    package func description(forDigestPrefix prefix: String) -> PictureDescription? {
        guard !prefix.isEmpty else { return nil }
        let matches = pictures.filter { $0.digest.hasPrefix(prefix) }
        return matches.count == 1 ? matches.first : nil
    }

    /// Puts `description` in the record: in place of the one with its
    /// digest, or after the others.
    package mutating func set(_ description: PictureDescription) {
        if let index = pictures.firstIndex(where: { $0.digest == description.digest }) {
            pictures[index] = description
        } else {
            pictures.append(description)
        }
    }

    /// The record with only the descriptions of the pictures whose digests
    /// are in `digests`: what a book read again keeps, since a picture that
    /// is no longer in the book has no place to be read at.
    package func keeping(digests: Set<String>) -> PictureDescriptionRecord {
        var kept = self
        kept.pictures = pictures.filter { digests.contains($0.digest) }
        return kept
    }

    /// Why the record cannot be used, in words for the debug log, or nil
    /// when it can: another layout, too many pictures, a digest that is not
    /// one, a picture listed twice, or a text past the limit.
    package func validationFailure() -> String? {
        if version != Self.currentVersion {
            return "version \(version) is not the supported \(Self.currentVersion)" // l10n: no (a validation reason for the debug log)
        }
        if pictures.count > Self.maximumPictures {
            return "it lists \(pictures.count) pictures, more than \(Self.maximumPictures)" // l10n: no (a validation reason for the debug log)
        }
        var seen = Set<String>()
        for (number, picture) in pictures.enumerated() {
            let field = "pictures[\(number)]"
            if !Self.isDigest(picture.digest) {
                return "\(field).digest is not a SHA-256 digest" // l10n: no (a validation reason for the debug log)
            }
            if !seen.insert(picture.digest).inserted {
                return "\(field).digest names a picture listed before it" // l10n: no (a validation reason for the debug log)
            }
            if picture.text.count > PictureDescription.maximumTextLength
                || picture.mark.count > PictureDescription.maximumTextLength {
                return "\(field) holds more than \(PictureDescription.maximumTextLength) characters" // l10n: no (a validation reason for the debug log)
            }
        }
        return nil
    }

    /// Whether `text` is a SHA-256 digest as the record writes one: 64
    /// lowercase hexadecimal digits.
    package static func isDigest(_ text: String) -> Bool {
        text.utf8.count == 64 && MarkdownPictureMarker.isHexadecimal(text)
    }
}
