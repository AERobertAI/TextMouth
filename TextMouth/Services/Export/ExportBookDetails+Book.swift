import AVFoundation
import TextMouthExport
import TextMouthParsers

// MARK: - A Library Row's Details

/// The details an export takes from a library row: the app's, beside the
/// type rather than in it, since only the app knows `Book`.
extension ExportBookDetails {
    /// The details of `book` as the library holds them: its title, its
    /// author unless it is the placeholder for none (`Book.isUnknownAuthor`),
    /// the language its metadata names when that is a language tag, and its
    /// series with its number there, and whether it was made from a braille
    /// file.
    init(_ book: Book) {
        // A transfer can bring a protected file before its sparse row.
        // Keep private names out of newly generated public metadata too.
        let book = book.isProtectedForDisplay ? book.withoutPrivateDetails() : book
        self.init(
            title: book.title,
            language: book.epubLanguage.flatMap(Self.languageTag),
            identifier: book.id,
            series: book.details[.series]?.nonBlank,
            seriesNumber: book.details[.seriesNumber]?.nonBlank
        )
        authors = book.authorNames
        publisher = book.epubPublisher?.nonBlank
        publicationDate = book.epubPublicationDate?.nonBlank
        isbn = book.epubISBN?.nonBlank
        named = book.namedDetails
        isMadeFromBraille = book.format == .braille
    }

    /// Book tags for FLAC comments and user-defined ID3 text. Keep a
    /// publication date apart from the day the track was recorded. The
    /// language includes any script or region a three-letter code loses.
    var audioPublicationTags: [AudiobookTags.Tag] {
        let fields: [(String, String?)] = [
            ("PUBLISHER", publisher), ("PUBLISHDATE", publicationDate), ("LANGUAGE", knownLanguage), // l10n: no (audio tag names)
            ("ISBN", isbn.flatMap(ISBN.displayValue)), ("DESCRIPTION", bookDescription), // l10n: no (audio tag names)
        ]
        return fields.compactMap { key, text in text?.nonBlank.map { (key, $0) } }
    }

    /// ID3v2.3's TLAN requires an ISO 639-2 code. Preserve the full tag
    /// separately, even for a code without a three-letter equivalent.
    var recordingLanguageCode: String? {
        guard let language = knownLanguage?.split(separator: "-").first else { return nil }
        return Locale.LanguageCode(String(language)).identifier(.alpha3)
    }

    /// Use the same ID3 fields when the Mac encodes an MP3 with ffmpeg.
    /// Its "language" alias would put a full regional tag in TLAN.
    var mp3PublicationTags: [AudiobookTags.Tag] {
        var tags = audioPublicationTags.map { tag -> AudiobookTags.Tag in
            switch tag.name {
            case "LANGUAGE": return ("LANGUAGE_TAG", tag.value) // l10n: no (ID3 user-defined field)
            case "PUBLISHER": return ("TPUB", tag.value) // l10n: no (ID3 text frame)
            default: return tag
            }
        }
        if let code = recordingLanguageCode { tags.append(("TLAN", code)) } // l10n: no (ID3 text frame)
        return tags
    }

    /// Tags the MPEG-4 writer knows by their own names. Keep the date
    /// the book was published distinct from the recording's creation.
    var mpeg4PublicationItems: [AVMetadataItem] {
        let fields: [(AVMetadataIdentifier, String?)] = [
            (.iTunesMetadataPublisher, publisher), (.iTunesMetadataReleaseDate, publicationDate),
            (.commonIdentifierLanguage, knownLanguage), (.iTunesMetadataDescription, bookDescription),
        ]
        return fields.compactMap { name, text in text?.nonBlank.map { AudioEditRenderer.tag(name, $0 as NSString) } }
    }
}
