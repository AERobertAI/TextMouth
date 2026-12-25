import Foundation

/// The mark content.md carries after a picture whose words came from the
/// book's picture descriptions (`PictureDescriptionRecord`), written as an
/// inert HTML comment straight after the picture:
///
///     ![Image, described by the computer: A chart.](<fig1.png>)<!-- picture: machine 3fa9c1d2e4b60718 5e1f9a2b -->
///
/// A picture is kept in content.md as a Markdown image, whose alternative
/// text is what the reader reads at the picture's place. The author's own
/// alternative text stands there with no marker. A description from the
/// record stands there followed by this marker, which says who wrote it,
/// which picture it describes, and what the words were when TextMouth wrote
/// them. Like a page marker it is never spoken and adds no reading text, so
/// it moves no saved place.
///
/// The check is what lets an edit be seen without rewriting the file: when
/// the user changes the words in Edit Text, they no longer match the check,
/// and the reader takes the description for the user's own
/// (`readSource(ofText:)`), which is read as the author's is.
///
/// A note that a picture has no description (FR62) carries the marker too:
///
///     ![Image\, no description\.](<fig2.png>)<!-- picture: none 0000000000000001 71defd2e -->
///
/// Its digits name no picture: they are how many the note stands for. A
/// TextMouth from before these notes takes such words for the author's.
package struct MarkdownPictureMarker: Equatable, Sendable {
    /// Who wrote the words before the marker when TextMouth wrote them:
    /// `machine`, `edited`, or `undescribed`, never `author`, whose words
    /// carry no marker.
    package let source: PictureDescriptionSource
    /// The first `digestLength` digits of the picture's SHA-256, which name
    /// its description in the record; at a note that there is none, how many
    /// pictures it stands for, in decimal digits.
    package let digest: String
    /// The check of the words TextMouth wrote before the marker
    /// (`check(of:)`).
    package let textCheck: String

    /// How many hexadecimal digits of a picture's digest a marker holds: 64
    /// bits, far more than tells apart the pictures of one book.
    package static let digestLength = 16
    /// How many hexadecimal digits a check holds.
    package static let checkLength = 8

    /// The comment's fixed opening and closing text.
    package static let prefix = "<!-- picture: "
    package static let suffix = " -->"

    /// A marker for words `text` from `source`, describing the picture
    /// whose full digest is `digest`. Nil for the author's words, which
    /// carry no marker, and for a digest too short to name a picture.
    package init?(source: PictureDescriptionSource, digest: String, text: String) {
        guard source != .author, digest.count >= Self.digestLength else { return nil }
        let short = String(digest.prefix(Self.digestLength))
        guard Self.isHexadecimal(short) else { return nil }
        self.source = source
        self.digest = short
        textCheck = Self.check(of: text)
    }

    /// A marker of exactly these fields, already checked.
    private init(source: PictureDescriptionSource, digest: String, textCheck: String) {
        self.source = source
        self.digest = digest
        self.textCheck = textCheck
    }

    /// The marker of the note `text`, which says that `count` pictures have
    /// no description.
    package static func undescribed(count: Int, text: String) -> MarkdownPictureMarker {
        let digits = String(max(0, count))
        let digest = String(repeating: "0", count: max(0, digestLength - digits.count)) + digits
        return MarkdownPictureMarker(source: .undescribed, digest: digest, textCheck: check(of: text))
    }

    /// How many pictures without a description the words before the marker
    /// stand for; 0 for a description.
    package var undescribedCount: Int {
        source == .undescribed ? Int(digest) ?? 0 : 0
    }

    /// The marker as it is written in content.md.
    package var markdown: String {
        Self.prefix + source.rawValue + " " + digest + " " + textCheck + Self.suffix
    }

    /// The marker a complete comment holds, or nil when the comment is
    /// anything else. Only our exact form is accepted (a source that takes a
    /// marker, a digest and a check of the right lengths in lowercase
    /// hexadecimal, single spaces between them), so an ordinary comment the
    /// source carried stays invisible.
    package static func decode(_ comment: String) -> MarkdownPictureMarker? {
        let trimmed = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(prefix), trimmed.hasSuffix(suffix),
              trimmed.utf8.count >= prefix.utf8.count + suffix.utf8.count else { return nil }
        let body = trimmed.dropFirst(prefix.count).dropLast(suffix.count)
        let fields = body.split(separator: " ", omittingEmptySubsequences: false)
        guard fields.count == 3,
              let source = PictureDescriptionSource(rawValue: String(fields[0])), source != .author,
              fields[1].count == digestLength, isHexadecimal(fields[1]),
              fields[2].count == checkLength, isHexadecimal(fields[2]) else { return nil }
        return MarkdownPictureMarker(source: source, digest: String(fields[1]), textCheck: String(fields[2]))
    }

    /// Who the words `text`, read before this marker, are taken to be from:
    /// the marker's own source while they are still the words TextMouth
    /// wrote, and the user (`edited`) once they are not.
    package func readSource(ofText text: String) -> PictureDescriptionSource {
        Self.check(of: text) == textCheck ? source : .edited
    }

    /// The check of `text`: the first `checkLength` digits of the SHA-256 of
    /// its words, with each run of whitespace as one space, none at either
    /// end, and in Unicode's composed form. Writing the words as Markdown
    /// and reading them back may change such spacing and composition, and
    /// must not make a description look edited.
    package static func check(of text: String) -> String {
        let words = PictureEvidence.collapsingWhitespace(text).precomposedStringWithCanonicalMapping
        return String(BookPicture.digest(of: Data(words.utf8)).prefix(checkLength))
    }

    /// Whether `text` holds only lowercase hexadecimal digits: the one
    /// test of a digest's digits, for a marker and for a record
    /// (`PictureDescriptionRecord.isDigest(_:)`).
    package static func isHexadecimal<Text: StringProtocol>(_ text: Text) -> Bool {
        text.utf8.allSatisfy { byte in
            (byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9")) || (byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "f"))
        }
    }
}

// MARK: - A Picture in the Reading Text

/// Where one picture's words stand in a chapter's reading text, and who
/// wrote them: what the parse of content.md notes for each picture that
/// reads as anything, as it notes each page (`PageBreak`).
///
/// The words are part of the reading text, so search, the text view, and a
/// braille display all show them, and no setting moves a saved place. The
/// reader's speech leaves a picture's words out when the Pictures setting
/// says so (`PictureLineFilter`).
package struct PictureLine: Equatable, Hashable, Sendable {
    /// UTF-16 offset into the chapter's reading text where the words begin.
    package var characterOffset: Int
    /// How many UTF-16 units the words take.
    package var length: Int
    /// Who wrote the words.
    package var source: PictureDescriptionSource
    /// The digits of the picture's digest its marker holds; nil for a
    /// picture with the author's own words, which has no marker.
    package var digest: String?

    /// Makes one from each stored property, as the initializer Swift writes does; written
    /// out so that code outside this module can call it (FR76).
    package init(characterOffset: Int, length: Int, source: PictureDescriptionSource, digest: String? = nil) {
        self.characterOffset = characterOffset
        self.length = length
        self.source = source
        self.digest = digest
    }

    /// The words' place, in UTF-16 offsets of the chapter's reading text.
    package var range: Range<Int> {
        characterOffset..<(characterOffset + length)
    }
}

package extension Sequence<PictureLine> {
    /// The places of the notes that a picture has no description (FR62), in
    /// order. They are TextMouth's own words and none of the book's: another
    /// reading of it has none, or has them in another language.
    var noteRanges: [Range<Int>] {
        filter { $0.source == .undescribed }.map(\.range)
    }
}
