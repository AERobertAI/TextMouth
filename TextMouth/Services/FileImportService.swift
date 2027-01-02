import Foundation
import CryptoKit
import UniformTypeIdentifiers
import ZIPFoundation
import TextMouthBase
import TextMouthParsers
import TextMouthExport
import TextMouthArchives

enum TMBPackageImportError: LocalizedError, LogDescribing {
    case invalidPackage(String)
    case destinationExists(String)

    var errorDescription: String? {
        switch self {
        case .invalidPackage(let reason):
            // The reason is an internal phrase in English.
            // Translators: TextMouth package (.tmb) import error. %@: English reason.
            return InterfaceText.line("tmbPackageImportError.invalidPackage", "Invalid TextMouth package: \(reason)")
        case .destinationExists(let name):
            // Translators: TextMouth package import error. %@: package name.
            return InterfaceText.line("tmbPackageImportError.destinationExists", "A managed package named \(name) already exists.")
        }
    }

    /// The error in English for the debug log (FR34).
    var logDescription: String {
        switch self {
        case .invalidPackage(let reason): return "Invalid TextMouth package: \(reason)" // l10n: no (debug log)
        case .destinationExists(let name): return "A managed package named \(name) already exists." // l10n: no (debug log)
        }
    }
}

struct TMBPackageInspection {
    let info: BookInfo
    let contentURL: URL
}

/// What an import is told of a file fetched from a web address (FR67): the
/// book it makes records the address, and reads a web page as `reading`
/// says, reader mode's article unless a reload carries another choice over.
struct WebImportOrigin: Equatable, Sendable {
    /// The address, with what its server said of this copy.
    var source: WebSource
    /// How a web page is read (`Book.htmlReading`); other formats ignore it.
    var reading: HTMLReading = .article
    /// Whether an EPUB its publisher narrated becomes an audiobook (FMT46).
    /// A reload of a book read as text says no, so the book stays one.
    var takesNarration = true
    /// A successful reading can have no title. Only an unread page needs a lookup.
    var page: WebPageText.Reading?
    /// True when the new copy replaces one that this device has. Whether it
    /// is one file or a member of an archive, a partial or locked one is
    /// then refused before its staged package is published.
    var isReload = false
    /// The book to leave as it is, edits included, when both its file
    /// and its companions in an otherwise changed archive are the same.
    var heldBook: Book?

    /// On Add, remember which member came from this address. On Reload,
    /// refuse a collection that became one DAISY book or one audiobook
    /// before importing it. The reverse is refused by `importBatch`.
    func inArchive(at path: [String]) throws -> Self {
        guard source.archiveMember == nil || source.archiveMember == path else {
            throw LibraryEditFailure(message: WebSourceWording.missingArchiveBook)
        }
        var origin = self
        origin.source.archiveMember = path
        return origin
    }

    /// Name a web book by its page's own title. HTML found after unpacking
    /// a compressed file was never read for a page digest.
    fileprivate func pageTitle(of file: URL, format: BookFormat) -> String? {
        guard format == .html, source.archiveMember == nil else { return nil }
        if let page { return page.title }
        return WebPageText.title(ofPageAt: file)
    }
}

/// A book an import produced, with the report of what its source could not
/// supply. The library decides from the report whether the original file
/// may be deleted and whether the reader must be warned.
struct ImportedBook {
    var book: Book
    /// Whether the book's file has a password, so it came in locked with
    /// nothing read (`publishLockedBook`). The library asks about such
    /// arrivals once the import has ended (FU10).
    var isLocked = false
    /// The chapters the source names that could not be read, the pictures
    /// and contents list a damaged EPUB lost, and, for a PDF, the pages whose
    /// pictures OCR could not read. It reports nothing missing for a
    /// complete book and for formats that do not report yet.
    var report = ExtractionReport()
    /// Whether the book was copied from a folder of files, not from one
    /// file: a DAISY book kept as loose files (its folder, or its OPF or
    /// ncc.html inside that folder, TODO I02), a folder of audio tracks
    /// (FR17, Part B), or an RTFD, which is a folder too. A folder may hold
    /// files the import did not copy (a cover, lyrics, other books' files, a
    /// Bonus folder), so it is never deleted or offered for deletion.
    /// `deleteOriginalFile(at:)` refuses a folder too, whatever its caller
    /// decided.
    var isFromFolder = false
    /// Whether the import took only part of its original into the library,
    /// so the original is the only copy of the rest: a DAISY audio ZIP,
    /// whose audio and timed words become the book while its full text
    /// (the DTBook a braille reader uses), its images and other files stay
    /// in the archive; a DAISY ZIP with other books beside the one imported
    /// (B261); an archive of an audiobook's tracks with a comic or another
    /// book beside them, or a transcript that wasn't attached (B268); or a
    /// narrated EPUB (FMT46), whose narration becomes
    /// the book with its words, while its pictures and layout stay in the
    /// EPUB. Such an original is never deleted or offered for deletion.
    var tookOnlyPartOfOriginal = false
    /// What the import of one book, a DAISY book or an audiobook's tracks,
    /// left in its archive, and the archive's name:
    /// `originalKeptNotice` names the book, the archive, and the files that
    /// were not imported. Nil for every other import.
    var archiveLeftovers: ArchiveLeftovers?
    /// What the import tells the listener once the book is in the library,
    /// besides what is missing from it (`warning`): the entries a playlist
    /// import skipped (FMT10). Nil when there is nothing to tell. It does
    /// not keep the original: a playlist's is never deleted anyway, and
    /// `lacksSound` keeps the file whose lost sound a notice tells of.
    var notice: String?
    /// Whether the book lacks sound that its original holds, the only copy
    /// of it (B165): a stretch the decoder refused, unless the package keeps
    /// the file it was in ("Keep originals of converted audio"), or a track
    /// left out of the book. Such an original is never deleted or offered
    /// for deletion.
    var lacksSound = false
    /// Whether a file found beside the book's own, an audio file's transcript
    /// or a Kindle book's page file, wasn't taken in, which `notice` tells
    /// of. An archive that holds the file is then the only copy of it, and is
    /// kept (B268), as is one another app sent the iPhone (B281); a file
    /// chosen by itself isn't what holds it.
    var leftOutCompanion = false
    /// Whether the book's file was fetched from a web address (FR67): its
    /// "original" is then a working file of TextMouth's own, which is
    /// neither deleted by the "After Importing a Book" preference nor
    /// offered for deletion; the fetch removes it itself.
    var isFromWeb = false
    /// How the naming of a talking book's chapters from its audio went, when
    /// the import tried it (FMT63); nil for every other import. Said once as
    /// the import ends (`ImportProgress.endHoldingAnnouncement`).
    var chapterNaming: ChapterNamingReport?
    /// Whether the book's package is a new copy this import made, so it may
    /// be removed again should the library refuse the book. False for a package
    /// Remove from Library Only kept, which its import takes back where it
    /// lies: that one is the listener's.
    var packageIsOwnCopy = false
    /// Directory seen before publication or reinstatement. A new occupant
    /// of the same path must never be deleted or marked removed on refusal.
    var packageIdentity: FileIdentity?

    /// Whether the original file must stay exactly where it is: an import
    /// that left part of the book out never deletes it or offers to,
    /// whatever the "After Importing a Book" preference says.
    var keepsOriginal: Bool { !report.isComplete }

    /// Whether the "After Importing a Book" preference may delete the
    /// original, or offer to: only for a complete book copied whole from a
    /// single file. A DAISY book's or a folder of tracks' original is a
    /// folder of files, some of which may belong to other books or to
    /// nothing the import copied, so it is never deleted (TODO I02, FR17);
    /// nor is an original the import took only part of
    /// (`tookOnlyPartOfOriginal`, `lacksSound`), which holds the rest of the
    /// book.
    var mayDeleteOriginal: Bool {
        !keepsOriginal && !isFromFolder && !tookOnlyPartOfOriginal && !lacksSound && !isFromWeb
    }

    /// Whether the book has all that its original holds and TextMouth reads,
    /// so that the iPhone may let go of a file another app sent (B274). Less
    /// strict than `mayDeleteOriginal`, as the sender still has the original:
    /// the text beside a talking book's audio, a narrated EPUB's pictures and
    /// a folder's other files don't keep it.
    var holdsAllOfOriginal: Bool {
        !keepsOriginal && !lacksSound && !leftOutCompanion && archiveLeftovers?.hasOtherFiles != true
    }

    /// What the reader is told when "After Importing a Book" would have
    /// deleted this book's original, or asked about it, but cannot: the
    /// words of every kept original, then why. One that holds sound the book
    /// lacks is the only copy of it (`lacksSound`). An RTFD's original is a
    /// folder, which an import never deletes; an original the import took
    /// only part of is the only copy of the rest, and the only imports that
    /// do that are an archive's, which names its leftovers, and a
    /// narrated EPUB's, so the words name what is left. Nil for any
    /// other import, whose original is deleted, offered, or kept without a
    /// word (a folder other than an RTFD is kept silently, as it always
    /// was, an EPUB kept unpacked in one included).
    var originalKeptNotice: String? {
        if tookOnlyPartOfOriginal, let leftovers = archiveLeftovers {
            if book.format == .braille {
                // A BARD package lists its braille volumes. The usual
                // DAISY notice would call it a different kind of book.
                return SentenceWording.joined([
                    ZipImportResult.originalKeptSentence, ArchiveLeftoversWording.notImported(leftovers.otherBooks)
                ])
            }
            return ArchiveLeftoversWording.originalKept(bookTitle: book.title, leftovers: leftovers)
        }
        if tookOnlyPartOfOriginal, !isFromFolder {
            return NarrationImportWording.originalKept(bookTitle: book.title)
        }
        if isFromFolder, book.format == .rtfd {
            // Translators: Notice after importing a folder (such as RTFD): folders are never deleted.
            return InterfaceText.line("importedBook.originalKeptNotice", "The original file was kept: it is a folder, and an import never deletes a folder.")
        }
        // `notice` says what the book lacks: some sound, or chapters.
        if lacksSound, !isFromFolder {
            // Translators: Notice after audiobook import: original kept because some audio was unreadable. Keep "TextMouth".
            return InterfaceText.line("importedBook.originalKeptNotice.sound", "The original file was kept: TextMouth could not read all of it.")
        }
        return nil
    }

    /// The warning an import that left part of the book out presents once:
    /// what is missing, then that the original was kept. Nil for a complete
    /// import.
    var warning: String? {
        guard keepsOriginal else { return nil }
        return SentenceWording.joined([report.message, ZipImportResult.originalKeptSentence])
    }

    /// All the import tells the listener once the book is in the library:
    /// what is missing from it (`warning`), then what it skipped (`notice`),
    /// as one message; nil when there is nothing to tell.
    var announcement: String? { announcement(warning: warning) }

    /// The import's message with `warning` in place of its own: the
    /// library's choice of warning (what is missing, or an RTFD's kept
    /// original), then what it skipped (`notice`), as one message; nil when
    /// there is nothing to tell.
    func announcement(warning: String?) -> String? {
        let sentences = [warning, notice].compactMap { $0 }
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }
}

/// What the import of one book from an archive left in the archive: of a
/// DAISY book (`FileImportService.daisyArchiveLeftovers(of:archiveName:takingOnlyAudio:)`),
/// or of an audiobook's tracks (B268).
struct ArchiveLeftovers: Equatable {
    /// The archive's file name.
    var archiveName: String
    /// Whether the book imported is a DAISY book, not an audiobook made of the archive's tracks.
    var isOfDAISYBook = true
    /// Whether the DAISY book may have text beyond its navigation.
    var holdsText = false
    /// Whether the import saved any of that text alongside the recording.
    var importedTimedText = false
    /// The spreadsheet that arranged the recording. Its other cells and
    /// sheets are still only readable by opening the original separately.
    var trackList: String?
    /// The names of the files and DAISY folders beside the book that TextMouth
    /// could import, and didn't.
    var otherBooks: [String]

    /// A spreadsheet used as a list still counts for an iPhone Inbox copy.
    var hasOtherFiles: Bool { trackList != nil || !otherBooks.isEmpty }

    /// Whether the archive holds nothing the import left behind.
    var isEmpty: Bool { !holdsText && !hasOtherFiles }
}

/// The files a SMIL document's text elements name, which tell whether a
/// DAISY book has text of its own beyond its navigation, or those its audio
/// elements name, which tell the book's tracks from other audio.
final class SMILTextSources: NSObject, XMLParserDelegate {
    /// The name of the elements looked for.
    private let element: String
    /// The `src` of each such element read, fragments included.
    private var sources: [String] = []

    private init(element: String) { self.element = element }

    /// The `src` of each element of `data` named `element`, in order, up to
    /// the point a damaged document stops the read; the sources found stand.
    ///
    /// A file the XML guard refuses (a tag with too many attributes, entities
    /// of its own, an encoding it cannot see through; `XMLInputGuard`) is
    /// never given to the XML parser, but it still names its text: the
    /// sources are found by `sourcesWithoutParsing(_:of:)`. Reading none would
    /// say a book has no text of its own, and the archive that holds the
    /// only copy of that text would be offered for deletion.
    static func scan(_ data: Data, for element: String = "text") -> [String] {
        guard XMLInputGuard.problem(with: data) == nil else { return sourcesWithoutParsing(data, of: element) }
        let scanner = SMILTextSources(element: element)
        let parser = XMLParser.untrusted(data, delegate: scanner)
        parser.parse()
        return scanner.sources
    }

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
        qualifiedName qName: String?, attributes attributeDict: [String: String]
    ) {
        // Prefixed names ("smil:text") count; only the local name matters.
        guard elementName.split(separator: ":").last == element[...], let source = attributeDict["src"] else { return }
        sources.append(source)
    }

    // Archive imports ask for these two elements in every timing file.
    private static let sourcePatterns = ["text": sourcePattern(of: "text"), "audio": sourcePattern(of: "audio")]

    /// The start tag of an `element`, its prefix allowed (`smil:text`), up to
    /// its `src` attribute in either kind of quotation mark. The white space
    /// after the name is looked at but not consumed (`(?=\s)`), so a `src`
    /// that comes first is found by the white space before it. The tag's other
    /// attributes are passed over by `[^<>]*?`, which never crosses the start
    /// or the end of another tag, so a file made of unclosed tags is read in
    /// one pass, not once for each. Group 1 and 2 are the source.
    private static func sourcePattern(of element: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: #"<(?:[^\s<>:/]+:)?\#(element)(?=\s)[^<>]*?\ssrc\s*=\s*(?:"([^"]*)"|'([^']*)')"#)
    }

    /// The `src` of each `element` in `data`, found as text and not as
    /// XML, for a file the guard keeps from the XML parser: no entity is
    /// expanded and no document type read, so the file costs no more than a
    /// pass over its bytes. ISO Latin 1 gives every byte a character, so
    /// markup in any ASCII-compatible encoding reads as it is written.
    private static func sourcesWithoutParsing(_ data: Data, of element: String) -> [String] {
        guard let markup = String(data: data, encoding: .isoLatin1),
              let expression = sourcePatterns[element, default: sourcePattern(of: element)] else { return [] }
        return expression.matches(in: markup, range: NSRange(markup.startIndex..., in: markup)).compactMap { match in
            [1, 2].firstResult { Range(match.range(at: $0), in: markup) }.map { String(markup[$0]) }
        }
    }
}

/// What an import reads about a book from its file before copying it: the
/// title and author the book is listed under, and the format's extra
/// fields. Reading it never fails an import: a file that names no title or
/// author, or whose metadata is damaged, is listed under its file name and
/// an unknown author.
struct ImportedFileMetadata {
    /// The version of this reader, stamped on each row it reads for
    /// (`Book.metadataReaderVersion`), so the first launch after a version
    /// that reads a format's metadata better reads every older row's file
    /// again (`LibraryViewModel.refreshOutdatedMetadata`). Semantic
    /// versioning: major.minor.patch.
    /// 1.0.0: an EPUB's author is read from the creator with the author
    /// role, from a dcterms:creator meta element, or from a contributor
    /// with the author role (`EPUBParser.authorName(in:)`); rows never
    /// stamped were read by what came before.
    static let readerVersion = "1.0.0"
    /// The version of the braille books' reader. 1.1.0: a BRF's title and
    /// author are read from its braille title page (`BrailleTitlePage`), so
    /// each braille book is read again once at launch, and no other format's
    /// book is (`readerVersion(for:)`). 1.2.0: as `detailsReaderVersion`, for
    /// an eBraille book. 1.3.0: keep all PEF and BARD creators (B390).
    /// 1.4.0: additional Dublin Core fields in PEF and BARD books (FR133).
    static let brailleReaderVersion = "1.4.0"
    /// The version of the reader of the formats that may name a series or a
    /// narrator. Version 1.2.0 keeps each narrator separately (FR133).
    static let detailsReaderVersion = "1.2.0"
    /// Keep the names of individual narrators beside the old credit.
    static let epubReaderVersion = "1.3.0"
    /// DAISY names narrators, publication details and other people.
    static let daisyReaderVersion = "1.3.0"
    /// 1.3.0 adds translators, the annotation and subjects (FR133).
    static let fictionBookReaderVersion = "1.3.0"
    /// 1.2.0 keeps publication details, language and additional credits.
    static let kindleReaderVersion = "1.2.0"

    /// The version of the reader of `format`'s metadata: what a row of that
    /// format is stamped with, and what the launch refresh compares its stamp
    /// with, so a better reader of one format reads only that format's books
    /// again.
    static func readerVersion(for format: BookFormat) -> String {
        switch format {
        case .braille: return brailleReaderVersion
        case .epub: return epubReaderVersion
        case .daisy: return daisyReaderVersion
        case .fictionBook: return fictionBookReaderVersion
        case .mobi, .kfx: return kindleReaderVersion
        case .comic, .audio: return detailsReaderVersion
        default: return readerVersion
        }
    }

    /// Whether this reader opens a file of `format` at all: a plain text,
    /// Markdown, or HTML file keeps no title or author it reads, and neither
    /// does a picture, which is listed by its file's name.
    static func readsFile(of format: BookFormat) -> Bool {
        switch format {
        case .epub, .docx, .rtf, .rtfd, .doc, .odt, .wordml, .braille, .pdf, .daisy, .audio, .mobi, .kfx, .comic,
             .spreadsheet: return true
        case .slides, .webVTT, .subRip, .lrc, .ttml, .fictionBook, .email: return true
        case .txt, .markdown, .html, .webarchive, .ssml, .picture, .csv: return false
        // A Pages, Keynote, or Numbers document names no title or author
        // that this reader reads.
        case .iworkPages, .iworkKeynote, .iworkNumbers: return false
        }
    }

    var title: String
    var author = Book.unknownAuthor
    /// The series, the book's number there, and the narrator (FR110, FR114).
    var details = NamedDetails()
    /// Everything an EPUB's package document says about the book.
    var epub: EPUBMetadata?
    /// Other formats have no package document. Keep absence distinct
    /// from a known empty field in a fully read EPUB.
    var publication: BookPublication?
    var publisher: String? { epub?.publisher ?? publication?.publisher.nonBlank }
    var publicationDate: String? { epub?.publicationDate ?? publication?.publicationDate.nonBlank }
    var isbn: String? { epub?.isbn ?? publication?.isbn.nonBlank }
    /// Caption books can name a language without any EPUB metadata.
    var captionLanguage: String? = nil
    var language: String? { captionLanguage ?? epub?.language ?? publication?.language.nonBlank }

    /// The common publication fields from a Dublin Core head.
    mutating func takePublication(_ fields: DublinCoreDetails) {
        // Keep a producer's spelling when it is a name in words. Turn a
        // tag into the form the editor and exports use, including absent "und".
        publication = BookPublication(publisher: fields.publisher, publicationDate: fields.date,
                                      language: BookPublication.tag(fields.language) ?? fields.language, isbn: fields.isbn)
    }

    /// Audio tags, for an audio file.
    var audioAlbum: String?
    var audioGenre: String?
    var audioYear: String?

    /// Reads the metadata `format` keeps inside the file at `url`, starting
    /// from `fallbackTitle`, or the file's name when that is nil, and an
    /// unknown author. A document reader's title and author are read by
    /// converting the document: an import sets `readingDocumentNames` false,
    /// since the conversion that reads
    /// its text names them too (`MarkdownCacheService.GeneratedCache`), and
    /// the launch refresh leaves it true.
    ///
    /// A BRF names its title and author on its title page, in braille, which
    /// is read with a table: `brailleReading` gives the table and the braille
    /// file characters a book already recorded (the launch refresh), and an
    /// import, which has none yet, passes what it decided
    /// (`FileImportService.brailleReading(ofImported:)`, the setting's table
    /// or a guessed one, and the file's own characters), and nil takes the
    /// same decision here.
    static func read(
        from url: URL,
        format: BookFormat,
        fallbackTitle: String? = nil,
        readingDocumentNames: Bool = true,
        brailleReading: (table: String, fileCode: String?)? = nil
    ) -> ImportedFileMetadata {
        // Refresh and reconstruction can always fall back to the file name.
        let title = fallbackTitle ?? url.deletingPathExtension().lastPathComponent
        return (try? readForImport(
            from: url, format: format, fallbackTitle: fallbackTitle,
            readingDocumentNames: readingDocumentNames, brailleReading: brailleReading
        )) ?? ImportedFileMetadata(title: title)
    }

    /// Read the same optional names during import, letting ImportCancelled
    /// reach the queue before a package is created or the book copied.
    static func readForImport(
        from url: URL, format: BookFormat, fallbackTitle: String?,
        readingDocumentNames: Bool = false,
        daisyProvider: DAISYFileProvider? = nil,
        bard: BardBraillePackage? = nil,
        brailleReading: (table: String, fileCode: String?)? = nil
    ) throws -> ImportedFileMetadata {
        var metadata = ImportedFileMetadata(title: fallbackTitle ?? url.deletingPathExtension().lastPathComponent)
        /// Adopts the title, the author, and the details a format's metadata
        /// names, keeping the defaults for any it leaves empty.
        func adopt(title: String, author: String, details: NamedDetails = NamedDetails()) {
            if !title.isEmpty { metadata.title = title }
            // A direct reader can give its full credit line as a string.
            // The library has a separate field for the remaining names.
            if let first = details.authors?.first { metadata.author = first }
            else if !author.isEmpty { metadata.author = author }
            metadata.details = details
        }

        /// MOBI and KFX present the same metadata to the library.
        func adoptKindle(_ named: MOBIBook.Metadata) {
            adopt(title: named.title, author: named.author, details: named.details)
            metadata.publication = BookPublication(
                publisher: named.publisher ?? "", publicationDate: named.publicationDate ?? "",
                language: named.language ?? "", isbn: named.isbn ?? ""
            )
        }

        switch format {
        case .epub:
            if let epub = try ImportCancellation.attempt({ try EPUBParser.readMetadata(url: url) }) {
                metadata.epub = epub
                adopt(title: epub.title, author: epub.author, details: epub.details)
            }
        case .docx:
            // Title and author from the document's core properties.
            if let core = try DOCXParser.readMetadata(from: url) {
                adopt(title: core.title, author: core.author)
            }
        case .rtf, .rtfd, .doc, .odt, .wordml:
            // Title and author from the head of the reader's HTML. Reading
            // metadata never fails an import, so a refusal (a password, a
            // damaged file) leaves the defaults and the import's own
            // reading of the text fails with its sentence.
            if readingDocumentNames, let named = try? DocumentHTMLReader.readMetadata(from: url, bookFormat: format) {
                adopt(title: named.title, author: named.author)
            }
        case .braille where bard != nil || BardBraillePackage.isPackage(at: url):
            // An NLS BARD braille book names its title, author, publisher,
            // date, language, and identifier in its package (FMT56), which a
            // BRF's title page is no match for.
            if let named = try bard?.metadata ?? BardBraillePackage.readMetadata(from: url) {
                adopt(title: named.title, author: named.author, details: named.epub.details)
                metadata.epub = named.epub
            }
        case .braille where BrailleBookReader.isEBrailleSource(url):
            // An eBraille book names its title, author, publisher, date,
            // language, and identifier in its package document (FMT40), as an
            // NLS BARD braille book does. The test is the file's name, with no
            // read of the package: `url` is the staged `.ebrl`, or, at import,
            // the `.epub` an eBraille book was saved as, which is a braille
            // book only because its package document said so
            // (`BookFormat.promotingEBraille(_:at:)`).
            if let named = EBraillePackage.readMetadata(from: url) {
                adopt(title: named.title, author: named.author, details: named.epub.details)
                metadata.epub = named.epub
            }
        case .braille:
            // A PEF names its title and author in its head (FMT20); a BRF
            // names them on its title page, in braille (`BrailleTitlePage`);
            // a BRL has no layout, so it keeps its file's name and the
            // unknown author, as does a BRF whose title page names none.
            switch BrailleBookReader.kind(of: url) {
            case .pef:
                let named = BrailleFileReader.pefCredits(of: url)
                adopt(title: named.title ?? "", author: named.authors.first ?? "",
                      details: named.publication.details(authors: named.authors))
                metadata.takePublication(named.publication)
            case .brf:
                // The reading a caller gave, else the import's own decision,
                // made only when none was given (it reads the whole file).
                let reading = brailleReading ?? {
                    let decided = FileImportService.brailleReading(ofImported: url)
                    return (table: decided.table, fileCode: decided.fileCode)
                }()
                let table = reading.table
                let fileCode = reading.fileCode
                let named = BrailleTitlePage.names(ofFileAt: url, table: table, fileCode: fileCode)
                adopt(title: named.title ?? "", author: named.author ?? "")
            case .brl:
                break
            }
        case .pdf:
            // Title and author from the document's attributes.
            if let attributes = PDFTextParser.readMetadata(from: url) {
                adopt(title: attributes.title, author: attributes.author)
            }
        case .mobi:
            // Title and author from the book's EXTH records, or its header
            // (FMT42). Reading metadata never fails an import, so a book
            // that is protected or cannot be read keeps the defaults and the
            // import's own reading of the text fails with its sentence.
            if let named = try ImportCancellation.attempt({ try MOBIParser.readMetadata(url: url) }) {
                adoptKindle(named)
            }
        case .kfx:
            // Title and author from the book's metadata fragment (FMT52).
            // Reading metadata never fails an import, so a book that is
            // protected or cannot be read keeps the defaults and the
            // import's own reading of the text fails with its sentence.
            if let named = try ImportCancellation.attempt({ try KFXParser.readMetadata(url: url) }) {
                adoptKindle(named)
            }
        case .email:
            // A single message names its book. A mailbox keeps its filename.
            if let names = try ImportCancellation.attempt({ try EmailParser.metadata(url: url) }) {
                adopt(title: names.title, author: names.author)
            }
        case .fictionBook:
            // Title, author, series, language, publisher, year, and ISBN
            // from the book's description (FMT26), kept as an EPUB's are. A
            // damaged file keeps the defaults, and the import's own reading
            // of the text fails with its sentence.
            if let named = try ImportCancellation.attempt({ try FictionBookParser.readMetadata(url: url) }) {
                adopt(title: named.title, author: named.author, details: named.details)
                metadata.epub = named
            }
        case .spreadsheet:
            // Title and author from the workbook's properties (FMT35, FMT36).
            let named = try SpreadsheetReader.readMetadata(from: url)
            adopt(title: named.title ?? "", author: named.author ?? "")
        case .comic:
            // Title, writer, and series from the archive's ComicInfo.xml
            // (FMT34), when it names them; an archive without one keeps its
            // file's name.
            if let named = try PageImageArchive.metadata(ofArchiveAt: url) {
                adopt(title: named.title ?? "", author: named.author ?? "", details: named.details)
            }
        case .slides:
            // Title and author from the deck's own properties (FMT33, FMT36),
            // read without its slides. A deck that names none, or that
            // cannot be read, keeps the defaults, and the import's own
            // reading of the slides fails with its sentence.
            let named = try SlideBookReader.readMetadata(from: url)
            adopt(title: named.title, author: named.author)
        case .daisy:
            // Text and audio imports share the same authors and narrators.
            if let daisy = try ImportCancellation.attempt({
                try DAISYParser.readMetadata(in: daisyProvider ?? DAISYParser.makeFileProvider(from: url))
            }) {
                adopt(title: daisy.title, author: daisy.author, details: daisy.details)
                metadata.takePublication(daisy.publication)
            }
        case .audio:
            let tags = audioTags(of: url)
            adopt(title: tags.title, author: tags.artist, details: tags.details)
            if !tags.album.isEmpty { metadata.audioAlbum = tags.album }
            if !tags.genre.isEmpty { metadata.audioGenre = tags.genre }
            if !tags.year.isEmpty { metadata.audioYear = tags.year }
        case .webVTT, .subRip, .lrc, .ttml:
            metadata.readCaptionHeader(at: url, format: format, usingFileName: fallbackTitle == nil)
        case .txt, .markdown, .html, .webarchive, .ssml, .picture, .csv,
             .iworkPages, .iworkKeynote, .iworkNumbers:
            break
        }
        return metadata
    }

    /// A suffix such as .en or .pt-BR is a hint. Do not mistake arbitrary
    /// initials, a version or a track number for a language.
    private static let languageCodes = Set(Locale.LanguageCode.isoLanguageCodes.map { $0.identifier.lowercased() })

    /// A caption's leading Title and Language fields, an LRC file's title and
    /// artist tags, and a TTML file's title and language take precedence over
    /// the name. Never scan into cue text or read the whole file for metadata.
    private mutating func readCaptionHeader(at url: URL, format: BookFormat, usingFileName: Bool) {
        let stem = url.deletingPathExtension()
        if let tag = ExportBookDetails.languageTag(stem.pathExtension),
           let code = tag.split(separator: "-").first, Self.languageCodes.contains(code.lowercased()) {
            captionLanguage = tag
            if usingFileName { title = stem.deletingPathExtension().lastPathComponent }
        }
        guard (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
              let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        guard var bytes = try? handle.read(upToCount: 4096) else { return }
        if format == .ttml {
            let header = TTMLReader.header(of: bytes)
            return adoptCaption(title: header.title, language: header.language)
        }
        // A sample ending inside a UTF-8 character would make the decoder
        // fall back for the entire header. Stop at a complete line in
        // byte-oriented text. Leave UTF-16 and UTF-32 code units intact.
        if !bytes.contains(0), let end = bytes.lastIndex(where: { $0 == 10 || $0 == 13 }) {
            bytes = bytes.prefix(through: end)
        }
        guard let header = try? TextFileDecoder.decode(bytes, fileName: url.lastPathComponent, format: format) else { return }
        if format == .lrc {
            let tags = LRCReader.header(of: header.text)
            return adoptCaption(title: tags.title, author: tags.artist)
        }
        // A final partial line may end in the middle of a field. A valid
        // header always has a line ending before the first timing line.
        let lines = header.text.split(separator: "\n", omittingEmptySubsequences: false).dropLast()
        for line in lines.dropFirst(format == .webVTT ? 1 : 0) {
            if line.allSatisfy(\.isWhitespace) || line.contains("-->") { break }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let value = TimedTextCue.plainText(line[line.index(after: colon)...])
            switch line[..<colon].lowercased() {
            case "language": adoptCaption(language: value)
            case "title": adoptCaption(title: value)
            default: break
            }
        }
    }

    /// Adopts what a caption's header says, except a title or an author that
    /// is empty, or too long to be a name, and a language that is none.
    private mutating func adoptCaption(title: String? = nil, author: String? = nil, language: String? = nil) {
        let nameLength = 1...256
        if let title, nameLength.contains(title.count) { self.title = title }
        if let author, nameLength.contains(author.count) { self.author = author }
        if let tag = ExportBookDetails.knownLanguage(language) { captionLanguage = tag }
    }

    /// The series and the narrator of the book whose tracks lie in `folder`
    /// (FR110, FR114): what its first track's tags name, since the tracks of
    /// one book are tagged alike. `scan` says which files are tracks.
    static func details(ofTracksIn folder: URL, scan: AudioBookParser.TrackScan) -> NamedDetails {
        guard let first = try? AudioBookParser.audioFiles(in: folder, scan: scan).first else { return NamedDetails() }
        return audioTags(of: first).details
    }

    /// The common metadata tags of the audio file at `url`, read through
    /// AVFoundation's asynchronous loading while this thread waits, as an
    /// import runs off the main thread. Reading tags never throws, so the
    /// empty tags are only the type checker's fallback. A file of one of
    /// TextMouth's own readers' formats is read by their tag reader, as
    /// AVFoundation reads none of its tags and the import names the book
    /// before the file is converted. A file only FFmpeg reads is asked of
    /// TextMouth's FFmpeg helper with the tool this thread sees (FMT31,
    /// FMT50), read here, since the wait's task does not inherit it.
    /// A source that is only in the cloud is brought here first, by reading a
    /// byte of it, as the import's copy of it would next: before that, no
    /// guard can tell that it holds Opus (B88).
    private static func audioTags(of url: URL) -> AudioMetadata {
        _ = OwnAudioBytes(path: url.path)?.readUpTo(at: 0, count: 1)
        if let own = OwnAudioConverter.tags(of: url) {
            return AudioMetadata(title: own.title, artist: own.artist, album: own.album, genre: own.genre, year: own.date,
                                 details: own.details)
        }
        let ffmpeg = FFmpegAudioConverter.tool
        return (try? AsyncBridge.waitForResult(reading: url, timeLimit: AsyncBridge.audioTagsTimeLimit) {
            await AudioPlaybackService.extractFullMetadata(from: url, ffmpeg: ffmpeg)
        }) ?? AudioMetadata()
    }
}

/// A file from a ZIP import that did not import in full, with what went
/// wrong: why it failed, or what its book is missing.
struct ZipImportFailure: Equatable {
    /// What an incomplete book is missing, which decides where the batch's
    /// summary lists it.
    enum Missing: Equatable {
        /// Chapters its reading order names, whatever else it is missing.
        case chapters
        /// Pages of a PDF, or of a book of pictures (FMT34), that text
        /// recognition could not read.
        case pages
        /// None of its text, but some of its pictures, or its own contents
        /// list (B103).
        case otherParts

        /// What the book that `report`, which is not complete, describes is
        /// missing.
        init(_ report: ExtractionReport) {
            if report.pdf?.isComplete == false {
                self = .pages
            } else {
                self = report.omissions.isEmpty ? .otherParts : .chapters
            }
        }
    }

    let fileName: String
    let message: String
    /// For an incomplete book, what it is missing. A file that failed keeps
    /// the default, which nothing reads.
    var missing: Missing = .chapters

    /// The summary groups companions so it gives the instructions just once.
    var isCompanion = false

    /// Name the file that stayed behind, never the book that was already in the library.
    static func companion(_ name: String) -> Self {
        Self(fileName: name, message: "", isCompanion: true)
    }
}

/// Why a folder chosen to import holds no book to import as one (FR17):
/// neither a DAISY book nor audio tracks. It says what the folder holds,
/// as a ZIP without a book does (`ImportProgressWording.noBookInFolder`).
struct FolderWithoutBookError: LocalizedError, Equatable {
    /// The folder's name.
    let folderName: String
    /// The files it holds, by kind.
    let files: NonBookFiles

    var errorDescription: String? {
        ImportProgressWording.noBookInFolder(named: folderName, holding: files)
    }
}

/// What the import of one book has to tell the listener, kept until the
/// books imported with it, an archive's or files chosen together, can be
/// told of at once (B166).
struct ImportedBookNotice: Equatable {
    /// The book, which a batch tells of only once the library has it.
    let bookID: UUID
    /// What the listener knows it by: the name of the file it came from, or
    /// the title of a book package.
    let name: String
    /// The title it was imported under.
    let title: String
    /// The words, as for a book imported alone (`ImportedBook.announcement`).
    let text: String

    /// What `notices` say, one line for each thing said, so that ten books
    /// whose sound was refused in part are heard as one sentence and a few
    /// names, not as ten sentences: the words for the first book, then the
    /// other books they are true of. Words that name no book are labelled
    /// with its name. Past `linesAtMost`, a last line counts the books left,
    /// which the debug log names (`log()`).
    static func lines(for notices: [ImportedBookNotice]) -> [String] {
        var alike: [[ImportedBookNotice]] = []
        // Where in `alike` the notices that say each thing are.
        var places: [String: Int] = [:]
        for notice in notices {
            let saying = notice.saying
            if let place = places[saying] {
                alike[place].append(notice)
            } else {
                places[saying] = alike.count
                alike.append([notice])
            }
        }
        let told = alike.prefix(linesAtMost).map { group in
            let first = group[0]
            let words = first.namings.isEmpty ? SentenceWording.labelled(first.name, first.text) : first.text
            guard group.count > 1 else { return words }
            return SentenceWording.joined([words, ImportProgressWording.sameApplies(to: group.dropFirst().map(\.name))])
        }
        let left = alike.dropFirst(linesAtMost).joined().count
        return left == 0 ? told : told + [ImportProgressWording.messages(aboutMoreBooks: left)]
    }

    /// The most things `lines(for:)` says: as many as the alert about books
    /// in an old layout names books, since an alert is heard in one go.
    static let linesAtMost = LegacyMigrationReport.booksNamedInAlert

    /// Names the book in the debug log, since the alert that tells of many
    /// books names only some of them.
    func log() {
        DiagnosticLog.event(.import, "IMPORT_NOTICE: \(name)")
    }

    /// Where `text` names the book, empty when it does not: by its file's
    /// name, its title, or the file's name without the extension, which a
    /// transcript beside it shares. The longest one found is meant, since
    /// each may be part of another.
    private var namings: [Range<String.Index>] {
        [name, title, (name as NSString).deletingPathExtension]
            .sortedStably { $0.count > $1.count }
            .map(places(of:))
            .first { !$0.isEmpty } ?? []
    }

    /// Where `text` holds `name` on its own, not within a longer name: a
    /// book called "1" is not the “01.wma” its notice tells of. A letter of
    /// a script without capitals may touch it, as in Japanese, which puts no
    /// space after a name.
    private func places(of name: String) -> [Range<String.Index>] {
        guard !name.isEmpty else { return [] }
        return text.ranges(of: name).filter { place in
            let neighbours = [text[..<place.lowerBound].last, text[place.upperBound...].first].compactMap { $0 }
            return !neighbours.contains { $0.isCased || $0.isNumber }
        }
    }

    /// What `text` says whichever book it names: the same for two books
    /// when only their names differ.
    private var saying: String {
        var saying = ""
        var rest = text[...]
        for place in namings {
            saying += text[rest.startIndex..<place.lowerBound]
            saying += "\u{FFFC}"
            rest = text[place.upperBound...]
        }
        return saying + rest
    }
}

struct ZipImportResult {
    let books: [Book]
    let failures: [ZipImportFailure]
    /// What the imports of the books had to tell, besides what an incomplete
    /// book is missing (B166).
    var notices: [ImportedBookNotice] = []
    /// Whether a book lacks sound that only the ZIP still holds
    /// (`ImportedBook.lacksSound`, B165), or a transcript
    /// (`ImportedBook.leftOutCompanion`, B268), which keeps the ZIP.
    var lacksSound = false
    /// Books that were imported without all they hold (`Missing`), by file,
    /// each with its extraction report's sentences. They keep the ZIP.
    var incompleteBooks: [ZipImportFailure] = []
    /// Where the batch stopped when the reader cancelled it (TODO I05); nil
    /// when it ran to its end. A cancelled batch keeps the ZIP.
    var cancellation: ZipImportCancellation?
    /// How many of the books found were skipped as duplicates, already in
    /// the library or found earlier in the archive: none of them is
    /// imported, and none is a failure.
    var skippedDuplicates = 0
    /// Library matches to recheck at insertion, excluding repeats within the batch.
    var skippedLibraryHashes: Set<String> = []
    /// Each verified copy's ID. A second row with its checksum can have
    /// different or missing files, including a missing transcript (B312).
    var skippedBookIDs: [String: UUID] = [:]
    /// Whether one of those may not be there after all: the library's row has
    /// its checksum, and the book's files couldn't show that they are that
    /// file (B254); or it is a package, whose notes and places nothing has
    /// compared. The ZIP is then neither deleted nor offered for deletion.
    var skippedUnproven = false
    /// The files the batch passed over as no book TextMouth imports, which
    /// the alert of a batch that found no book names by kind.
    var nonBookFiles = NonBookFiles()
    /// Whether a book was made from only part of its file, which the ZIP
    /// then holds the only copy of (`ImportedBook.tookOnlyPartOfOriginal`):
    /// the ZIP is neither deleted nor offered for deletion.
    var tookOnlyPartOfABook = false
    /// The books that came in locked, to be asked about (FU10).
    var lockedBookIDs: Set<UUID> = []
    /// A new copy keeps the identity of every item as staged. A package
    /// taken back into the library has no such list and must always stay.
    typealias Publication = (directory: FileIdentity, files: [String: BookExportService.ItemIdentity]?)
    var publications: [UUID: Publication] = [:]
    /// Whether the batch came from a folder, which is never deleted, so
    /// nothing says that its original was kept.
    var isFolder = false

    /// The library may refuse a book long after its package was published.
    /// Keep anything that changed in the meantime, including a new file.
    func refusedPackages(excluding accepted: Set<UUID>) -> [ImportedBook] {
        books.compactMap { book in
            guard !accepted.contains(book.id), let made = publications[book.id],
                  FileIdentity(itemAt: book.tmbDirectory) == made.directory else { return nil }
            if let files = made.files, FileImportService.packageItems(in: book.tmbDirectory) != files { return nil }
            return ImportedBook(book: book, packageIsOwnCopy: made.files != nil, packageIdentity: made.directory)
        }
    }

    /// How many files failed to import, as the batch's end counts them. A
    /// cover or a transcript that stayed in the archive didn't fail.
    var failedCount: Int { failures.lazy.filter { !$0.isCompanion }.count }

    /// Whether the batch ran to its end without bringing a book into the
    /// library and without anything in it failing: every book it found was
    /// already in the library, or it found none. `failureSummary` is nil for
    /// such a batch and no question follows it, so the library's alert says
    /// what it found instead (`ImportProgressWording.nothingImported`).
    var foundNoNewBook: Bool {
        books.isEmpty && failures.isEmpty && cancellation == nil
    }

    /// Whether the original ZIP must be kept whatever the "After Importing
    /// a Book" preference says: a file in it failed, a book from it is
    /// incomplete or lacks sound, a book was skipped that may not be in the
    /// library, or the batch was cancelled before every book was imported,
    /// so the ZIP is still the only complete copy of something.
    var keepsOriginal: Bool {
        !failures.isEmpty || !incompleteBooks.isEmpty || lacksSound || skippedUnproven || cancellation != nil
    }

    /// Whether the library's alert has something to say about the batch
    /// (`failureSummary`), which a listener is then not told otherwise.
    var hasSummary: Bool {
        !failures.isEmpty || !incompleteBooks.isEmpty || !notices.isEmpty || cancellation != nil
            || (skippedUnproven && !books.isEmpty)
    }

    /// What the library's alert says about the batch: where it stopped, when
    /// it was cancelled; the files that failed; the books missing chapters;
    /// the books missing other parts; the PDFs with pages that could not be
    /// read; then what else the books' imports had to tell (`notices`). A
    /// cancelled batch, or one with books that are incomplete or lack sound,
    /// also says the original ZIP was kept, and one that skipped a book which
    /// may not be in the library says why. Nil when every file imported in
    /// full with nothing to tell and the batch ran to its end.
    var failureSummary: String? {
        var sections: [String] = []
        var batch = ImportProgressWording.BatchNames()
        /// Count the whole section, naming only the files still due.
        func addSection(of entries: [ZipImportFailure], heading: (_ count: Int) -> String) {
            let shown = batch.take(entries)
            if !shown.isEmpty { sections.append(heading(entries.count) + "\n" + Self.lines(shown)) }
        }
        addSection(of: failures.filter { !$0.isCompanion }) { count in
            // Translators: ZIP import alert heading; file list follows. %lld: file count.
            InterfaceText.line("zipImportResult.failureSummary.failed", "\(number: count) files failed:")
        }
        addSection(of: incompleteBooks.filter { $0.missing == .chapters }) { count in
            // Translators: ZIP import alert heading; book list follows. %lld: book count.
            InterfaceText.line("zipImportResult.failureSummary.chapters", "\(number: count) books are missing chapters:")
        }
        addSection(of: incompleteBooks.filter { $0.missing == .otherParts }) { count in
            // Translators: ZIP alert heading: missing images or table of contents; list follows. %lld: books.
            InterfaceText.line("zipImportResult.failureSummary.otherParts", "\(number: count) books are incomplete:")
        }
        addSection(of: incompleteBooks.filter { $0.missing == .pages }) { count in
            // Translators: ZIP alert heading: unreadable pages; book list follows. %lld: book count.
            InterfaceText.line("zipImportResult.failureSummary.pages", "\(number: count) books have pages that could not be read:")
        }
        guard hasSummary else { return nil }

        var sentences: [String] = []
        if let cancellation {
            sentences.append(cancellation.sentence)
        }
        if !sections.isEmpty {
            // Translators: Partial ZIP import alert. %1$lld: imported books. %2$@: failure and missing sections.
            sentences.append(InterfaceText.line("zipImportResult.failureSummary.importedCount", "Imported \(number: books.count) books, but \(sections.joined(separator: "\n"))"))
        } else if cancellation != .whileExtracting {
            // Nothing left out: say what came in, before a cancel or before
            // what the books' imports have to tell.
            sentences.append(ImportProgressWording.imported(books.count))
        }
        var lines = [SentenceWording.joined(sentences)] + ImportedBookNotice.lines(for: batch.take(notices))
        // A skipped companion did not fail to read. Say what was left out and
        // how to get it, once for the whole batch, including unmatched captions.
        // Each folder can hold a cover of one name, which is said once.
        var seen: Set<String> = []
        let names = failures.filter(\.isCompanion).map(\.fileName).filter { seen.insert($0).inserted }
        let given = batch.allowance(for: names.count)
        lines += batch.remainder
        if given > 0 { lines.append(ArchiveLeftoversWording.notImported(names, atMost: given)) }
        if names.contains(where: { TimedTextFormat.cueFileFormat(forExtension: ($0 as NSString).pathExtension) != nil }) {
            lines.append(TranscriptionWording.howToAttach())
        }
        // The original's notice is a paragraph of its own.
        if isFolder {
            // A folder is never deleted: there is nothing to say of it.
        } else if !names.isEmpty || !incompleteBooks.isEmpty || lacksSound || cancellation != nil {
            lines.append(Self.originalKeptSentence)
        } else if skippedUnproven {
            lines.append(Self.originalKeptUnprovenSentence)
        }
        return lines.joined(separator: "\n")
    }

    /// The sentence that says an import kept the original file.
    static var originalKeptSentence: String {
        // Translators: Import notice or alert when original file was kept due to partial import.
        InterfaceText.line("zipImportResult.originalKeptSentence", "The original file was kept.")
    }

    /// The sentence that says why an import kept the original file though it found all its books in the library.
    static var originalKeptUnprovenSentence: String {
        // Translators: Last sentence, ZIP import alert: ZIP kept because skipped books weren't verified in library.
        InterfaceText.line("zipImportResult.originalKeptUnproven", "The original file was kept, because TextMouth couldn't make sure that your library already has everything in it.")
    }

    /// One "file: message" line per entry.
    private static func lines(_ entries: [ZipImportFailure]) -> String {
        entries.map { SentenceWording.labelled($0.fileName, $0.message) }.joined(separator: "\n")
    }

    /// The tag that starts the debug-log line recording how a ZIP batch
    /// ended; tooling searches for it, so it never changes.
    static let finishedLogTag = "ZIP_IMPORT_FINISHED"

    /// The debug-log line recording how the batch of the archive named
    /// `archiveName` ended, whatever it brought: its counts, whether a
    /// cancel stopped it, and the files it passed over, by kind, as in
    /// `ZIP_IMPORT_FINISHED: Radio.zip: imported=0 duplicates=0 failed=0
    /// incomplete=0 cancelled=false notBooks=176 (ogg 176)`. Until
    /// October 13, 2026 a batch that failed nowhere logged nothing, so a
    /// batch that found no book left no trace to diagnose.
    func logLine(archiveName: String) -> String {
        let counts = "imported=\(books.count) duplicates=\(skippedDuplicates) failed=\(failures.count) "
            + "incomplete=\(incompleteBooks.count) cancelled=\(cancellation != nil) notBooks=\(nonBookFiles.total)"
        let kinds = nonBookFiles.kinds.map { kind in
            "\(kind.fileExtension.isEmpty ? "no extension" : kind.fileExtension) \(kind.count)"
        }
        let passedOver = kinds.isEmpty ? "" : " (\(kinds.joined(separator: ", ")))"
        return "\(Self.finishedLogTag): \(archiveName): \(counts)\(passedOver)"
    }
}

/// How far a ZIP batch has got, told to the library's import overlay
/// (TODO I05), so it moves before the first book imports, and names each
/// book as it imports and the step it is at (FR10).
enum ZipImportProgress: Equatable, Sendable {
    /// The archive named `archive` (the archive imported, or one found
    /// inside it) has extracted as much as `progress` says: its entries,
    /// and the bytes they declare (FR10).
    case extracting(archive: String, progress: ArchiveExtractionProgress)
    /// The batch found its books, `sizes.count` of them, each by the size
    /// the estimate of the time left times it by (`timedSize(of:)`), in the
    /// order they import; told once, before the first book begins (FR10).
    case foundBooks(sizes: [Int64?])
    /// The book numbered `number` of the `total` found in the archive, the
    /// item named `book` there (its file, or a DAISY book's folder), began
    /// `step`, one of the steps a failure names (FR10). Each book begins by
    /// reading its file, whose checksum tells a duplicate, and then each
    /// step its import takes on its package.
    case importingBook(number: Int, total: Int, book: String, step: ImportStep)
    /// `done` of the `total` books found in the archive are imported,
    /// failed, or skipped as duplicates; `skippedDuplicate` when the book
    /// just done was skipped as one, which takes next to no time, so the
    /// estimate of the time left does not count it (FR10).
    case importing(done: Int, total: Int, skippedDuplicate: Bool = false)
}

/// Where a ZIP batch the reader cancelled stopped (TODO I05).
enum ZipImportCancellation: Equatable, Sendable {
    /// While extracting the archive, or an archive inside it, before any
    /// book was imported.
    case whileExtracting
    /// After `completed` of the `total` books found in the archive were
    /// imported, failed, or skipped as duplicates.
    case afterBooks(completed: Int, total: Int)

    /// The sentence the batch's summary starts with.
    var sentence: String {
        switch self {
        case .whileExtracting:
            // Translators: Alert when ZIP import is cancelled during extraction.
            return InterfaceText.line("zipImportCancellation.sentence.whileExtracting", "Import cancelled while extracting the archive, before any book was imported.")
        case let .afterBooks(completed, total):
            // Translators: Cancelled ZIP import alert. %@: progress, such as "3 of 10 books".
            return InterfaceText.line("zipImportCancellation.sentence.afterBooks", "Import cancelled after \(ImportProgressWording.part(completed, of: CountWording.books(total))).")
        }
    }

    /// Where the batch stopped, for its `IMPORT_CANCELLED` log line.
    var logDetail: String {
        switch self {
        case .whileExtracting:
            return "while extracting the archive" // l10n: no (debug log)
        case let .afterBooks(completed, total):
            return "after \(completed) of \(total) books" // l10n: no (debug log)
        }
    }
}

/// What a ZIP batch found in its archive (TODO I05): the books to import,
/// each listed once, and the archives inside it that could not be searched,
/// each with why. The batch lists those among its failures, so the original
/// archive, the only complete copy of their books, is kept.
struct ImportCandidates: Equatable {
    /// The books to import.
    var books: [URL] = []
    /// A web archive's nested books, whose temporary folders give no
    /// clue to the path they had inside the archive (FU37).
    var nestedMembers: [URL: [String]] = [:]

    /// The path of `file` inside the archive: the names of the archives
    /// around it, then its own path. A nested book's is known already; any
    /// other lies in `directory`, where the archive was unpacked. No part of
    /// that folder's own path belongs in the book's record: macOS spells the
    /// folder in two ways, and its name changes with every download.
    func member(_ file: URL, in directory: URL) -> [String] {
        nestedMembers[file] ?? [AudioBookParser.relativeName(of: file, in: directory)]
    }

    /// The archives inside that could not be searched, and the folders of
    /// DAISY books with files the batch passes over.
    var failures: [ZipImportFailure] = []
    /// A companion stays unclaimed until an imported or verified book accounts for it.
    var companions: [URL] = []
    /// The files passed over as no book TextMouth imports.
    var nonBookFiles = NonBookFiles()

    /// Adds `other`'s books, failures, and files passed over to
    /// `candidates`'.
    static func += (candidates: inout ImportCandidates, other: ImportCandidates) {
        candidates.books += other.books
        candidates.nestedMembers.merge(other.nestedMembers) { first, _ in first }
        candidates.companions += other.companions
        candidates.failures += other.failures
        candidates.nonBookFiles += other.nonBookFiles
    }
}

/// How a ZIP batch unpacks the archives it finds inside its archive (TODO
/// I05): each into a folder of its own in `directory`, within the batch's
/// budget, so archives inside count toward the same limits as the archive
/// itself, and no deeper than `ArchiveLimits.maximumNestingDepth`: one
/// found deeper is reported, not unpacked, since an archive can hold itself.
struct NestedArchiveUnpacking {
    /// Where each archive is unpacked, in a folder of its own.
    let directory: URL
    /// The batch's budget, shared by every archive it extracts.
    let budget: ArchiveBudget
    /// How deep the archives this unpacking opens lie: 1 for those inside
    /// the archive being imported.
    let depth: Int
    /// The batch's cancellation check, asked between entries and chunks.
    let isCancelled: ImportCancellationCheck
    /// Told how far each archive's extraction has got, under its name.
    let progress: ((ZipImportProgress) -> Void)?
    /// Only a web import needs paths after extraction.
    var remembersMembers = false

    /// The books in `archive`, unpacked within the budget and searched like
    /// the archive itself, with whatever inside it could not be searched;
    /// or a failure naming `archive` when it cannot be searched at all,
    /// because it lies deeper than the batch unpacks, is damaged, or holds
    /// paths or sizes that cannot be trusted. Its books are then not
    /// imported, and the batch's other books still are.
    /// - Throws: `ArchiveBudgetError` when the budget refuses `archive`,
    ///   and `ImportCancelled` when the reader cancels while it is unpacked;
    ///   either stops the whole batch.
    func candidates(inArchive archive: URL, inside parent: URL) throws -> ImportCandidates {
        let name = archive.lastPathComponent
        let maximumDepth = budget.limits.maximumNestingDepth
        guard depth <= maximumDepth else {
            return ImportCandidates(failures: [ZipImportFailure(fileName: name, message: Self.tooDeep(maximumDepth))])
        }
        let destination = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try ArchiveExtractor.extract(
                archiveAt: archive,
                into: destination,
                budget: budget,
                nestedArchive: name,
                isCancelled: isCancelled,
                progress: Self.extractionProgress(of: name, to: progress)
            )
        } catch let stop where stop is ArchiveBudgetError || stop is ImportCancelled {
            throw stop
        } catch {
            // None of it will be imported, so its space is freed now.
            try? FileManager.default.removeItem(at: destination)
            let reason = ImportFailure(fileName: name, step: .extractingArchive, underlying: error).reason
            return ImportCandidates(failures: [ZipImportFailure(fileName: name, message: reason)])
        }
        var found = try FileImportService.importCandidates(
            in: destination,
            unpacking: NestedArchiveUnpacking(
                directory: directory,
                budget: budget,
                depth: depth + 1,
                isCancelled: isCancelled,
                progress: progress,
                remembersMembers: remembersMembers
            )
        )
        if remembersMembers {
            let path = AudioBookParser.relativeName(of: archive, in: parent)
            for book in found.books {
                found.nestedMembers[book] = [path] + found.member(book, in: destination)
            }
        }
        return found
    }

    /// `progress`, told how far the extraction of the archive named
    /// `archive` has got; nil when no one is told.
    static func extractionProgress(
        of archive: String,
        to progress: ((ZipImportProgress) -> Void)?
    ) -> ((ArchiveExtractionProgress) -> Void)? {
        guard let progress else { return nil }
        return { extraction in progress(.extracting(archive: archive, progress: extraction)) }
    }

    /// Why an archive lying deeper than `maximumDepth` levels is not searched.
    static func tooDeep(_ maximumDepth: Int) -> String {
        // Translators: Error when archive inside archive lies too deep. %lld: nesting level limit.
        InterfaceText.line("nestedArchiveUnpacking.tooDeep", "Not extracted: TextMouth extracts archives within an archive only \(number: maximumDepth) levels deep.")
    }
}

enum FileImportService {
    /// Include hidden items and empty directories, without following
    /// links or downloading files. An incomplete listing cannot prove
    /// that it is safe to remove a ZIP copy or resume a split.
    fileprivate static func packageItems(in folder: URL) -> [String: BookExportService.ItemIdentity]? {
        DatalessFiles.withoutDownloading {
            var items: [String: BookExportService.ItemIdentity] = [:]
            var pending = [""]
            while let prefix = pending.popLast() {
                let path = folder.appendingPathComponent(prefix, isDirectory: true).path
                guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return nil }
                for name in names {
                    let relative = prefix + name
                    let url = folder.appendingPathComponent(relative, isDirectory: false)
                    guard let item = BookExportService.ItemIdentity(ofItemAt: url),
                          items.updateValue(item, forKey: relative) == nil else { return nil }
                    if item.kind == S_IFDIR { pending.append(relative + "/") }
                }
            }
            return items
        }
    }

    /// Validate a .tmb package without trusting paths from its metadata.
    /// Package symlinks are rejected so copied content cannot continue to
    /// depend on files outside the managed library.
    static func inspectTMBPackage(at packageURL: URL) throws -> TMBPackageInspection {
        try checkPackageStructure(at: packageURL)
        let info: BookInfo
        do {
            info = try BookInfo.load(from: packageURL)
        } catch {
            throw TMBPackageImportError.invalidPackage("bookInfo.json is missing or unreadable")
        }
        return try inspectContent(of: packageURL, describedBy: info)
    }

    /// Checks that `packageURL` is a .tmb directory that neither is nor
    /// holds a symbolic link, so nothing copied from it can depend on files
    /// outside the package.
    static func checkPackageStructure(at packageURL: URL) throws {
        guard packageURL.pathExtension.lowercased() == "tmb", packageURL.isFolder else {
            throw TMBPackageImportError.invalidPackage("the selected item is not a .tmb directory")
        }

        let packageValues = try packageURL.resourceValues(forKeys: [.isSymbolicLinkKey])
        guard packageValues.isSymbolicLink != true else {
            throw TMBPackageImportError.invalidPackage("the package directory is a symbolic link")
        }
        if let enumerator = FileManager.default.enumerator(
            at: packageURL,
            includingPropertiesForKeys: [.isSymbolicLinkKey]
        ) {
            for case let child as URL in enumerator {
                if try child.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true {
                    throw TMBPackageImportError.invalidPackage("symbolic links are not allowed")
                }
            }
        }
    }

    /// Checks the content `info` names inside `packageURL`: a safe file name
    /// that exists, in the format `info` records, and with the checksum it
    /// records (`content(at:of:hasChecksum:)`). The only content that may be
    /// a folder is an audio book's folder of tracks, which has no checksum
    /// of its own to check, and an RTFD book's package, which is a folder
    /// checked as a file is: its format and its folder checksum
    /// (`contentChecksum(of:format:)`) must be the record's.
    static func inspectContent(
        of packageURL: URL,
        describedBy info: BookInfo
    ) throws -> TMBPackageInspection {
        let fileName = info.metadata.originalFileName
        // Neither the package itself nor the folder around it is its content.
        guard !["", ".", ".."].contains(fileName),
              URL(fileURLWithPath: fileName).lastPathComponent == fileName,
              !fileName.contains("/") else {
            throw TMBPackageImportError.invalidPackage("the content filename is unsafe")
        }
        let contentURL = packageURL.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: contentURL.path) else {
            throw TMBPackageImportError.invalidPackage("the referenced content file is missing")
        }

        // A folder is a folder of tracks unless it is an RTFD, a document
        // that happens to be a folder: that is checked below like a file.
        if contentURL.isFolder && !isRTFDFolder(contentURL) {
            guard info.metadata.format.isAudio else {
                throw TMBPackageImportError.invalidPackage("only audiobook content may be a directory")
            }
        } else {
            guard BookFormat.detect(from: contentURL) == info.metadata.format else {
                throw TMBPackageImportError.invalidPackage("the content format does not match bookInfo.json")
            }
            guard !info.metadata.md5Hash.isEmpty,
                  try content(at: contentURL, of: info.metadata.format, hasChecksum: info.metadata.md5Hash) else {
                throw TMBPackageImportError.invalidPackage("the content hash does not match bookInfo.json")
            }
        }

        return TMBPackageInspection(info: info, contentURL: contentURL)
    }

    /// Whether the book of `format` whose file in its package is
    /// `contentURL` still has the checksum `recorded`: the MD5 of that file,
    /// or, for a DAISY book kept as its package's files, those files'
    /// checksum (`DAISYPackageInventory.contentHash()`), which the record of
    /// a loose DAISY book's import holds (TODO I02), or, for a book imported
    /// from its unpacked folder, that folder's checksum, which the packed
    /// file's entries give again (FR79).
    static func content(at contentURL: URL, of format: BookFormat, hasChecksum recorded: String) throws -> Bool {
        if try contentChecksum(of: contentURL, format: format) == recorded {
            return true
        }
        // A BARD braille book's ZIP is known by the checksum of its package (FMT56).
        if BardBraillePackage.contentHash(ofZipAt: contentURL) == recorded { return true }
        // A book kept unpacked in a folder is known by the folder's checksum
        // (FR79), which the file it was packed into holds file for file.
        if try PublicationFolder.contentHash(ofPackedFileAt: contentURL) == recorded { return true }
        guard let package = try? daisyPackage(of: contentURL, format: format) else { return false }
        return (try? package.contentHash()) == recorded
    }

    /// Copy a validated external package into the managed library and return a
    /// Book whose paths refer only to the managed copy.
    static func importTMBPackage(from sourceURL: URL) throws -> Book {
        try importTMBPackageWithReport(from: sourceURL).book
    }

    /// Imports the .tmb package at `sourceURL`, staged like every import.
    ///
    /// When the managed library holds the package Remove from Library Only
    /// retained for the same book (the chosen package itself, or another
    /// with the same book ID or the same content), that package is taken
    /// back where it is instead of copied a second time. Otherwise the
    /// package is copied into the library's top level with its reading
    /// position, bookmarks, and settings, and loses any removal marker it
    /// carried. Either way the book's content is read as the reader will,
    /// and the book is published only once its bookInfo.json reads back.
    /// See `importTMBPackage(_:alwaysCopies:observer:)`.
    /// - Parameters:
    ///   - alwaysCopies: Whether the package is copied even when the library retained one of the same content.
    ///   - observer: told as each step on the package begins.
    /// - Throws: an `ImportFailure` naming the package and the step that
    ///   failed. Whatever was staged is removed, and the chosen package is
    ///   never changed unless it is the retained package being taken back.
    static func importTMBPackageWithReport(
        from sourceURL: URL,
        alwaysCopies: Bool = false,
        observer: ImportStepObserver? = nil
    ) throws -> ImportedBook {
        try importTMBPackage(try identifyTMBPackage(at: sourceURL), alwaysCopies: alwaysCopies, observer: observer)
    }

    /// Builds a Book from validated package metadata and a trusted package
    /// location: every field the record keeps, its text cache's
    /// fingerprints included, as `Book(record:filePath:folderPath:tmbDirectoryName:home:)`
    /// builds it, with the book's file where the record names it in the
    /// package. Callers must validate the package before using this helper.
    /// Every caller places the book in the Library folder, so the book is a
    /// library book, without the feed link its record may hold (FR11).
    static func bookFromPackageInfo(
        _ info: BookInfo,
        packageURL: URL,
        folderPath: String,
        tmbName: String,
        home: LibraryHome
    ) -> Book {
        Book(
            record: info,
            filePath: packageURL.appendingPathComponent(info.metadata.originalFileName).path,
            folderPath: folderPath,
            tmbDirectoryName: tmbName,
            home: home
        ).placedInLibraryFolder()
    }

    /// Reconstructs a Book for a package that already resides under the
    /// managed Library directory. The folder is derived from the package's
    /// actual parent path rather than trusting potentially stale metadata.
    static func bookFromManagedPackage(
        inspection: TMBPackageInspection,
        packageURL: URL,
        libraryDirectory: URL = TextMouthPaths.libraryDir
    ) -> Book? {
        guard let folderPath = managedFolderPath(of: packageURL, libraryDirectory: libraryDirectory) else {
            return nil
        }
        return bookFromPackageInfo(
            inspection.info,
            packageURL: packageURL,
            folderPath: folderPath,
            tmbName: packageURL.lastPathComponent,
            home: .shared
        )
    }

    /// The library folder a package lies in, taken from where it actually is
    /// rather than from any metadata: "" at the library's top level, or the
    /// folder's path inside the library. Nil for a package outside the
    /// managed library, or for something not named as a package. Symbolic
    /// links are resolved first, so /tmp and /private/tmp spellings agree.
    static func managedFolderPath(
        of packageURL: URL,
        libraryDirectory: URL = TextMouthPaths.libraryDir
    ) -> String? {
        let resolvedLibrary = libraryDirectory
            .standardizedFileURL
            .resolvingSymlinksInPath()
        let resolvedPackage = packageURL
            .standardizedFileURL
            .resolvingSymlinksInPath()
        let libraryPrefix = resolvedLibrary.path + "/"

        guard resolvedPackage.pathExtension.lowercased() == "tmb",
              resolvedPackage.path.hasPrefix(libraryPrefix) else {
            return nil
        }

        let resolvedParentPath = resolvedPackage.deletingLastPathComponent().path
        if resolvedParentPath == resolvedLibrary.path {
            return ""
        }
        guard resolvedParentPath.hasPrefix(libraryPrefix) else { return nil }
        return String(resolvedParentPath.dropFirst(libraryPrefix.count))
    }

    /// Repairs storage fields from a validated managed package. Package state
    /// is adopted only when it is demonstrably newer, so a delayed package
    /// write cannot roll back the active Library reading position.
    static func reconciledLibraryBook(
        _ existing: Book,
        with managedPackageBook: Book
    ) -> Book {
        guard existing.id == managedPackageBook.id else { return existing }

        var repaired = existing
        repaired.filePath = managedPackageBook.filePath
        repaired.folderPath = managedPackageBook.folderPath
        repaired.tmbDirectoryName = managedPackageBook.tmbDirectoryName

        let existingPositionDate = existing.readingPosition?.lastUpdated ?? .distantPast
        let packagePositionDate = managedPackageBook.readingPosition?.lastUpdated ?? .distantPast
        if packagePositionDate > existingPositionDate {
            repaired.readingPosition = managedPackageBook.readingPosition
        }

        // Restore package-backed fields only when the Library snapshot lacks
        // them. User edits already present in the active Library remain intact.
        if repaired.sourceFilePath == nil {
            repaired.sourceFilePath = managedPackageBook.sourceFilePath
        }
        if repaired.totalWordCount == nil {
            repaired.totalWordCount = managedPackageBook.totalWordCount
        }
        if repaired.totalCharacterCount == nil {
            repaired.totalCharacterCount = managedPackageBook.totalCharacterCount
        }
        if repaired.bookmarks.isEmpty && !managedPackageBook.bookmarks.isEmpty {
            repaired.bookmarks = managedPackageBook.bookmarks
        }
        if repaired.cacheFormatVersion == nil {
            repaired.cacheFormatVersion = managedPackageBook.cacheFormatVersion
        }
        if repaired.contentIndexVersion == nil {
            repaired.contentIndexVersion = managedPackageBook.contentIndexVersion
        }
        if repaired.localSkipForwardUnit == nil {
            repaired.localSkipForwardUnit = managedPackageBook.localSkipForwardUnit
        }
        if repaired.localSkipBackwardUnit == nil {
            repaired.localSkipBackwardUnit = managedPackageBook.localSkipBackwardUnit
        }
        if repaired.localHeadingPause == nil, repaired.unreadableFields["localHeadingPause"] == nil {
            repaired.localHeadingPause = managedPackageBook.localHeadingPause
        }
        if repaired.formattedTextScope == nil {
            repaired.formattedTextScope = managedPackageBook.formattedTextScope
        }
        if !repaired.hasUnreadableDetails {
            repaired.details = repaired.details.filled(from: managedPackageBook.details)
        }

        return repaired
    }

    /// Import a single file into a .tmb package, returning a Book model.
    /// Extracts EPUB metadata if available. Callers that must know which
    /// chapters could not be read use `importFileWithReport` instead.
    static func importFile(from sourceURL: URL, toFolder folderPath: String = "") throws -> Book {
        try importFileWithReport(from: sourceURL, toFolder: folderPath).book
    }

    /// Import a single file into a .tmb package, returning the Book with the
    /// report of the chapters its source could not supply.
    ///
    /// The package is built under a hidden name (`ImportStaging`) and is
    /// published only once every step that can fail has succeeded: copying
    /// the file, reading its text or audio as the reader will, and writing
    /// its bookInfo.json and reading it back. A book that could not be read,
    /// or whose record could not be saved, is never published.
    ///
    /// A DAISY book kept as loose files (its folder, or its OPF or ncc.html
    /// inside that folder) is imported with every file it needs, laid out
    /// in the package as in its folder (`DAISYPackageInventory`), and its
    /// book file is its OPF or ncc.html there (TODO I02).
    /// - Parameter observer: told as each step on the staged package begins;
    ///   tests use it to make a step fail.
    /// - Throws: an `ImportFailure` naming the file and the step that failed,
    ///   for example an EPUB with no readable chapter, a document whose text
    ///   cannot be extracted, or a DAISY book referring to a file outside
    ///   its folder. Whatever was staged is removed first, and the source
    ///   file is never touched.
    static func importFileWithReport(
        from sourceURL: URL,
        toFolder folderPath: String = "",
        observer: ImportStepObserver? = nil
    ) throws -> ImportedBook {
        try importFileWithReport(from: sourceURL, checksum: nil, toFolder: folderPath, observer: observer)
    }

    /// Whether the item at `url` is a file compressed alone (FMT61): named
    /// as one (`TarArchive.singleFileName(of:)`: "book.epub.gz", not
    /// "books.tar.gz"), and starting as a gzip, bzip2, xz, or Zstandard
    /// stream does. A file only named so is imported, or refused, as itself.
    static func isCompressedFile(_ url: URL) -> Bool {
        guard TarArchive.singleFileName(of: url.lastPathComponent) != nil, !FolderContents.isFolder(url),
              let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let start = (try? handle.read(upToCount: StreamCompression.signatureLength)) ?? Data()
        return StreamCompression(start: Array(start)) != nil
    }

    /// Imports the one file the compressed file at `source` holds (FMT61):
    /// unpacked straight to disk within an import's budget, and checked as
    /// it is decoded (`TarArchive`), into an extraction directory of its
    /// own, removed once the book is imported or refused; then imported as
    /// the file itself would be, standing in for `source`, which the book's
    /// messages and its source name. The book is named and read by the
    /// file's own name and extension: "book.epub" of "book.epub.gz". A
    /// file fetched from a web address keeps the address (`web`, FR69): its
    /// book holds the unpacked file, and a reload fetches the compressed
    /// one again and compares it by the digest of its bytes.
    /// - Throws: an `ImportFailure` naming `source` at extracting the
    ///   archive (a `TarError` or an `ArchiveBudgetError`), or what the
    ///   unpacked file's import throws.
    private static func importCompressedFile(
        at source: URL, toFolder folderPath: String, observer: ImportStepObserver?, web: WebImportOrigin? = nil
    ) throws -> ImportedBook {
        var extraction: ArchiveExtractionDirectory?
        defer { extraction?.remove() }
        let inner: URL = try ImportRun.perform(importing: source.lastPathComponent, observer: observer) { run in
            try run.begin(.extractingArchive)
            let archive = try run.reading(source) { try TarArchive(fileAt: source) }
            guard archive.layout == .singleFile, let file = archive.members.first else { throw TarError.damaged(.header) }
            let directory = try ArchiveExtractionDirectory.makeForImport()
            extraction = directory
            try ArchiveExtractor.extract(ownArchive: archive, into: directory.archiveDirectory, budget: ArchiveBudget())
            try run.checkSources()
            return directory.archiveDirectory.appendingPathComponent(file.name)
        }
        return try importFileWithReport(
            from: inner, checksum: nil, standingInFor: source, toFolder: folderPath, observer: observer, web: web
        )
    }

    /// Imports the mailbox that Mail exported as the folder `folder`, whose
    /// file of messages is `messages` (`EmailMailbox.exportedFile(in:)`,
    /// FMT45): one book with a chapter for each message, titled by the
    /// folder's name, as a mailbox kept as one file "X.mbox" is. The book's
    /// messages and its source name the folder.
    ///
    /// The file inside has no extension to be read by, so it is imported by
    /// a link to it that has the folder's name, in a scratch folder of its
    /// own, removed once the book is imported or refused. The link is only
    /// read through: the book's package gets a copy of the file under that
    /// name (`stageContent`), and nothing in the folder is changed.
    ///
    /// The original is a folder, which may hold more than was read, so it is
    /// never deleted or offered for deletion (`ImportedBook.isFromFolder`).
    /// - Throws: an `ImportFailure` naming the folder.
    private static func importExportedMailbox(
        _ messages: URL, in folder: URL, checksum: String?, toFolder folderPath: String, observer: ImportStepObserver?,
        web: WebImportOrigin?
    ) throws -> ImportedBook {
        var scratch: ArchiveExtractionDirectory?
        defer { scratch?.remove() }
        let link: URL = try ImportRun.perform(importing: folder.lastPathComponent, observer: observer) { run in
            try run.begin(.readingSource)
            let directory = try ArchiveExtractionDirectory.makeForImport()
            scratch = directory
            try FileManager.default.createDirectory(at: directory.archiveDirectory, withIntermediateDirectories: true)
            return try mailboxLink(to: messages, in: directory.archiveDirectory)
        }
        var imported = try importFileWithReport(
            from: link, checksum: checksum, standingInFor: folder, toFolder: folderPath, observer: observer, web: web
        )
        imported.isFromFolder = true
        return imported
    }

    /// Give Mail's extensionless message file the enclosing mailbox's name
    /// in the caller's private scratch folder. The reader needs the suffix.
    static func mailboxLink(to messages: URL, in directory: URL) throws -> URL {
        let name = messages.deletingLastPathComponent().lastPathComponent
        let link = directory.appendingPathComponent(name, isDirectory: false)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: messages)
        return link
    }

    /// Imports the file at `sourceURL` as `importFileWithReport(from:toFolder:observer:)`
    /// does, knowing it by `checksum` when the caller has already read it,
    /// as a ZIP batch has for its duplicate check (`importHash(of:)`), so
    /// the file's bytes are read once for it rather than twice; nil reads
    /// it here.
    /// - Parameter original: the file the reader chose, when the file given is a
    ///   ZIP archive made to stand in for it (a RAR archive's, `ArchiveStandIn`,
    ///   FMT58): the messages and the book's source name it.
    /// - Parameter web: for a file fetched from a web address (FR67), that
    ///   address and how a web page is read: the book records both, and
    ///   names no source file, since its file was a working copy. A file
    ///   compressed alone keeps the address for the book it holds (FR69). A
    ///   file that is a playlist, a cue sheet, or a folder is imported as
    ///   ever, and its book records no address.
    static func importFileWithReport(
        from sourceURL: URL,
        checksum: String?,
        standingInFor original: URL? = nil,
        toFolder folderPath: String = "",
        observer: ImportStepObserver? = nil,
        web: WebImportOrigin? = nil,
        pageFile: URL? = nil
    ) throws -> ImportedBook {
        // A symbolic link to a folder is the folder it leads to, from here on:
        // every walk of the folder below (its tracks, a DAISY book beneath it,
        // the files it holds) would otherwise start at the link, which the
        // file manager's enumerator does not enter.
        let sourceURL = resolvingLinkedFolder(sourceURL)
        // A file compressed alone ("book.epub.gz", FMT61) imports as the file
        // it holds. One made to stand in for another is never unpacked so,
        // so a compressed file is unpacked once, never inside itself.
        if original == nil, isCompressedFile(sourceURL) {
            return try importCompressedFile(at: sourceURL, toFolder: folderPath, observer: observer, web: web)
        }
        // A playlist imports as one audiobook of the files it lists (FMT10).
        if isPlaylistFile(sourceURL) {
            return try importPlaylistWithReport(from: sourceURL, toFolder: folderPath, observer: observer)
        }
        // A cue sheet imports as one audiobook of the files it names, with a
        // heading per track (FMT24).
        if isCueSheetFile(sourceURL) {
            return try importCueSheetWithReport(from: sourceURL, toFolder: folderPath, observer: observer)
        }
        // A mailbox that Mail exported is a folder around its file of
        // messages, and imports as that file does (FMT45).
        if original == nil, let messages = EmailMailbox.exportedFile(in: sourceURL) {
            return try importExportedMailbox(
                messages, in: sourceURL, checksum: checksum, toFolder: folderPath, observer: observer, web: web
            )
        }
        // A book kept unpacked in a folder (an EPUB, a Word or OpenDocument
        // file) imports as the single file the folder unpacks from (FR79).
        // It comes before the tracks: such a folder may hold audio, which is
        // the book's own.
        if let publication = PublicationFolder.detect(at: sourceURL), publication.bookFormat != nil {
            return try importPublicationFolder(
                publication, at: sourceURL, checksum: checksum, toFolder: folderPath, observer: observer
            )
        }
        // A folder of audio tracks that is no DAISY book imports as one
        // audiobook, as a ZIP of the same tracks does (FR17, Part B).
        if isFolderOfTracks(sourceURL) {
            return try importAudioFolderWithReport(from: sourceURL, toFolder: folderPath, observer: observer)
        }
        return try ImportRun.perform(importing: (original ?? sourceURL).lastPathComponent, observer: observer) { run in
            guard let detected = BookFormat.detect(from: sourceURL) else {
                throw unsupportedSourceError(for: sourceURL)
            }
            // An eBraille book saved with the extension `.epub`, which the
            // specification warns may not be recognized (§4.7), is a braille
            // book, not an EPUB (FMT40): its package document says so.
            let format = BookFormat.promotingEBraille(detected, at: sourceURL)
            ImportRun.recognizedFormat?(format)
            // A Pages, Keynote, or Numbers document kept as a package is a
            // folder, which this import neither copies nor checks as one
            // file: it is refused before anything is read, with how to get
            // the book out of its app.
            if let kind = IWorkKind(format), FolderContents.isFolder(sourceURL) {
                throw IWorkUnreadableError(kind: kind)
            }
            // A folder named like a single-file format ("Guide.epub") whose
            // files are not that book's (`PublicationFolder`, FR79) is no
            // file to read: it is refused as any folder with no book is,
            // not failed at reading, as a folder was. Only the formats a
            // folder is a book in are let through.
            // (A folder named like an eBraille file is the same: a real
            // eBraille folder was imported above, packed.)
            if FolderContents.isFolder(sourceURL), !format.canBeKeptAsFolder || BrailleBookReader.isEBraille(sourceURL) {
                throw unsupportedSourceError(for: sourceURL)
            }

            try run.begin(.readingSource)
            try checkCaptionSize(at: sourceURL, format: format)
            let package = try daisyPackage(of: sourceURL, format: format)
            let (hash, sourceStamp) = try OriginalFileStamp.taken(of: sourceURL) {
                try checksum ?? importHash(of: sourceURL, package: package)
            }
            // Only a checksum computed here can share the grade walk's
            // check that the source stayed put throughout both reads.
            let beforeHash = format == .braille && checksum == nil ? sourceStamp?.stamp : nil
            // A braille book's table and braille file characters, decided
            // once, here, so the title page below is read with the table the
            // book will be read with, a guessed one included (brfguess).
            let brailleReading = try format == .braille ? Self.brailleReading(
                ofImportedBook: sourceURL, fileDigest: original == nil ? hash : nil,
                beforeHash: beforeHash, run: &run
            ) : nil
            // Only a BARD package imports as braille directly from a ZIP.
            // Read the package once for its names and the list of volumes
            // that will be read. Other books need their own import (B261).
            let bard = try format == .braille && package == nil && sourceURL.pathExtension.lowercased() == "zip"
                ? BardBraillePackage.open(at: sourceURL) : nil
            // A document reader's format is listed by its file's name until its text
            // is read: that one conversion names its title and author
            // (`publishReadableBook`), so none is run here.
            let metadata = try ImportedFileMetadata.readForImport(
                from: package?.entryURL ?? sourceURL,
                format: format,
                fallbackTitle: package?.untitledName ?? web?.pageTitle(of: sourceURL, format: format),
                bard: bard,
                brailleReading: brailleReading.map { (table: $0.table, fileCode: $0.fileCode) }
            )
            // A small part may have ended before the next periodic check.
            if format.stopsAtCancelWhileReadingText { try ImportCancellation.throwIfCancelled() }
            // Keep the text import's original date even if the narration
            // takes time to try and then falls back to text.
            let identity = (id: UUID(), dateAdded: Date())
            try refuseProtectedKindleBook(at: sourceURL, format: format)

            // An EPUB its publisher narrated becomes an audiobook with its
            // text; one whose narration can't be used is imported as its
            // text, below, as an EPUB without one is (FMT46).
            var narrationNotice: String?
            if format == .epub, metadata.epub?.hasMediaOverlays == true, web?.takesNarration != false {
                let epub = NarratedEPUB(
                    file: sourceURL, shown: original ?? sourceURL, metadata: metadata, md5Hash: hash,
                    folderPath: folderPath, web: web
                )
                switch try importNarration(of: epub, run: &run) {
                case .audiobook(let audiobook): return audiobook
                case .text(let notice): narrationNotice = notice
                }
            }

            let (staging, bookID, dateAdded) = try beginStaging(
                &run, title: metadata.title, author: metadata.author, folderPath: folderPath, identity: identity
            )
            defer { staging.discard() }

            try run.begin(.copying, in: staging.directory)
            let stagedFile = try stageContent(of: sourceURL, format: format, package: package, in: staging.directory)
            // Another program can still be writing the file. The copy would
            // then be cut short, or a later edition than its checksum says.
            try sourceStamp?.checkUnchanged(at: sourceURL)
            // Only here do the bytes settle the format. If the chosen
            // .azw is KFX, say that its selected page file stayed behind.
            let pageFileNotice = format == .mobi
                ? KindlePageFile.keepCompanion(of: sourceURL, besideCopy: stagedFile, chosen: pageFile)
                : pageFile.map { KindlePageFileWording.leftOut(fileName: $0.lastPathComponent) }
            if web?.isReload == true, let pageFileNotice { throw LibraryEditFailure(message: pageFileNotice) }
            // A companion refused on Add is not one the library holds.
            var webSource = web?.source
            if pageFileNotice != nil { webSource?.companionDigests = nil }

            // A braille book's table, read from the setting once, so the
            // version recorded with it is that table's (review R2).
            // (`brailleReading`, decided above from the source file, whose
            // bytes the staged copy holds.)
            let brailleTable = brailleReading?.table
            let brailleFileCode = brailleReading?.fileCode
            let staged = Book(
                id: bookID,
                title: metadata.title,
                author: metadata.author,
                format: format,
                filePath: stagedFile.path,
                md5Hash: hash,
                folderPath: folderPath,
                dateAdded: dateAdded,
                tmbDirectoryName: staging.name,
                sourceFilePath: web == nil ? (original ?? sourceURL).path : nil,
                audioAlbum: metadata.audioAlbum,
                audioGenre: metadata.audioGenre,
                audioYear: metadata.audioYear,
                epubPublisher: metadata.publisher,
                epubPublicationDate: metadata.publicationDate,
                epubISBN: metadata.isbn,
                epubLanguage: metadata.language,
                epubIdentifier: metadata.epub?.identifier,
                epubVersion: metadata.epub?.epubVersion,
                metadataReaderVersion: ImportedFileMetadata.readerVersion(for: format),
                // The book's record of hand edits begins here, empty (#1291):
                // its title and author are what the metadata reader stamped
                // above read in this very file, so a launch refresh by a
                // later reader may bring every field the file names up to
                // date (`LibraryViewModel.refreshedValues(of:from:)`). No
                // other import begins one: a feed's download, a recording,
                // New from Text, and an audio or DAISY archive take their
                // names from elsewhere than the file the refresh reads, and
                // a package keeps the record it carries.
                handEdits: .noneSinceImport,
                details: BookDetails(metadata.details),
                // A braille book keeps the table it is read with (FMT21): the
                // Braille setting's, as it stands for this import. Every
                // later reading of the book uses this one, and one of this
                // Mac's tables keeps the Mac's liblouis version too (review R2).
                // A BRF or BRL keeps the braille file characters it is read in
                // the same way (braillecodes), by an explicit id, North
                // American Braille ASCII's included; a PEF keeps none.
                brailleTable: brailleTable,
                brailleTableVersion: brailleTable.flatMap(BrailleTableCatalog.versionToRecord(forTable:)),
                brailleFileCode: brailleFileCode,
                brailleTableOrigin: brailleReading?.origin,
                // A file fetched from the web keeps its address, and a web
                // page the reading it starts in, set before its text is
                // read below, so the first reading is already that one (FR67).
                htmlReading: format == .html || format == .webarchive ? web?.reading : nil,
                // A spreadsheet says its columns' names when the switch is on
                // (FR58), a locked one too, whose reading never changes after.
                tableReading: SpreadsheetPreferences.tableReading(ofNew: format, in: TextMouthRuntime.current.preferences),
                // And a document is read with its headers and footers, or its
                // comments, when their switches are (DR15, DR16).
                marginReading: DocumentPreferences.marginReading(ofNew: format, in: TextMouthRuntime.current.preferences),
                webSource: webSource
            )
            // A book whose file has a password is added locked: nothing of it
            // is read, so no copy of its text or headings is written
            // (FR41). The person is asked for the password afterwards, and
            // may leave it locked (Import Locked).
            if let scheme = ProtectionDetector.scheme(ofFileAt: stagedFile, format: format) {
                if web?.isReload == true { throw BookLockedError() }
                // An unlocked copy contains only the counted entries. Check
                // here, since a locked import skips the book's ordinary reader
                // and an older copy must still open as far as it goes.
                if scheme == .zip || scheme == .openDocument {
                    guard try ZipCentralDirectory.records(
                        ofFileAt: stagedFile, checkingCancellation: ImportCancellation.throwIfCancelled, listingFollows: false,
                        onUncounted: { throw FileImportError.unreadableArchive }
                    ) != nil else { throw FileImportError.unreadableArchive }
                }
                return try publishLockedBook(staged, from: staging, run: &run)
            }
            // The one import that guesses (FMT16): a file the user chose, whose
            // bytes may name no encoding, is read in the encoding the guesser
            // finds, and the book records it. Every other way a book comes to
            // the library (a package, a feed, a recording, text typed in) reads
            // as it always did, and so does every later reading of this book.
            // An audio file's transcript beside it is attached (FMT23).
            var imported = try publishReadableBook(
                staged, from: staging, run: &run, refusingBlankText: true, adoptingDocumentNames: true,
                guessingEncoding: true, adoptingTableCommas: true, pairingTranscripts: format.isAudio ? .besideFile(sourceURL) : nil,
                refusingIncomplete: web?.isReload == true
            )
            // A DAISY package is copied file by file from its folder; an RTFD
            // is a folder, whole, which no import deletes.
            imported.isFromFolder = package != nil || isRTFDFolder(sourceURL)
            // A book beside the one read from a ZIP would be out of reach
            // inside that book's package, even though the ZIP is copied whole.
            let archiveName = (original ?? sourceURL).lastPathComponent
            if let bard {
                imported.archiveLeftovers = bardArchiveLeftovers(of: bard, archiveName: archiveName)
            } else if format == .daisy, package == nil, let archive = Archive.openedForReading(at: sourceURL) {
                imported.archiveLeftovers = daisyArchiveLeftovers(
                    of: ArchiveFileProvider(archive: archive), archiveName: archiveName, takingOnlyAudio: false
                )
            }
            if let left = imported.archiveLeftovers { imported.tookOnlyPartOfOriginal = !left.isEmpty }
            imported.isFromWeb = web != nil
            imported.notice = joinedNotices(narrationNotice, imported.notice)
            if let pageFileNotice {
                imported.notice = joinedNotices(pageFileNotice, imported.notice)
                imported.leftOutCompanion = true
            }
            return imported
        }
    }

    /// Imports the book kept unpacked in `folder` (FR79): the folder is
    /// packed into the single file it unzips from, in an extraction directory
    /// of its own that is removed once the book is imported or refused, and
    /// that file is imported as any file of its format is, standing in for
    /// the folder, which the book's messages and its source name. The book is
    /// known by the folder's own checksum (`PublicationFolder.contentHash(of:)`),
    /// so the same folder imported again is found a duplicate. The folder is
    /// only read: it is never changed, and never offered for deletion.
    /// - Throws: an `ImportFailure` naming the folder: at reading it, for a
    ///   file that cannot be read; at copying it, for a disk without room
    ///   for the packed file or a packing that fails; or what the packed
    ///   file's import throws, such as the format's own sentence about a
    ///   damaged book. `ImportCancelled` when the import is cancelled.
    static func importPublicationFolder(
        _ publication: PublicationFolder, at folder: URL, checksum expected: String? = nil,
        toFolder folderPath: String, observer: ImportStepObserver?
    ) throws -> ImportedBook {
        var extraction: ArchiveExtractionDirectory?
        defer { extraction?.remove() }
        let (packed, checksum): (URL, String) = try ImportRun.perform(importing: folder.lastPathComponent, observer: observer) { run in
            try run.begin(.readingSource)
            let checksum = try expected ?? PublicationFolder.contentHash(of: folder, only: publication.members)
            // Packing writes the book's file, which a failure names as copying
            // it into the library.
            try run.begin(.copying)
            let directory = try ArchiveExtractionDirectory.makeForImport()
            extraction = directory
            let packed = try packPublication(publication, at: folder, checksum: checksum, into: directory.directory)
            return (packed, checksum)
        }
        var imported = try importFileWithReport(
            from: packed, checksum: checksum, standingInFor: folder, toFolder: folderPath, observer: observer
        )
        // The folder holds more than the book's file, and is the reader's own.
        imported.isFromFolder = true
        return imported
    }

    /// Pack the same checked book for an import and for a standalone read.
    /// The file is written in full, never cloned, so check the destination
    /// volume before writing a byte, even for a temporary copy.
    static func packPublication(_ publication: PublicationFolder, at folder: URL, checksum: String, into directory: URL) throws -> URL {
        let packed = directory.appendingPathComponent(publication.packedFileName(for: folder))
        try publication.pack(folder, into: packed) { bytes in
            try requireRoom(forWriting: bytes, onVolumeOf: directory)
        }
        // A chapter can change without changing the folder's date.
        guard try PublicationFolder.contentHash(ofPackedFileAt: packed) == checksum else { throw OriginalFileChanged() }
        return packed
    }

    /// The braille file characters the import of the braille book whose file
    /// is staged at `url` records, by the code's id (braillecodes,
    /// BRAILLE-CODES-RESEARCH-2026-10-25.md, sections 8.3 and 8.5). A PEF
    /// records none (`BrailleBookReader.kind(of:)`): its rows are always
    /// Unicode braille patterns. A BRF or BRL records Unicode braille
    /// patterns when its bytes say so for certain
    /// (`BrailleFileReader.certainCode(ofFileAt:)`), and the Braille
    /// setting's code otherwise (`BraillePreferences.importFileCode()`). No
    /// other code is ever guessed: the seven-bit codes write their cells with
    /// the same printable characters, so no byte tells them apart for
    /// certain. The id is explicit, North American Braille ASCII's included,
    /// as the table is, so a later change of the setting never changes how
    /// the book is read.
    static func brailleFileCode(ofImported url: URL) -> String? {
        guard BrailleBookReader.usesFileCode(url) else { return nil }
        // An NLS BARD braille book's volumes are BRF files in North American
        // Braille ASCII, whatever the Braille setting's code is (FMT56).
        if BardBraillePackage.isPackage(at: url) { return BrailleFileCode.northAmerican.id }
        return BrailleFileReader.certainCode(ofFileAt: url)?.id ?? BraillePreferences.importFileCode()
    }

    /// How the import of the braille book at `url` reads it: an eBraille
    /// book's table is the one its package names, or the braille's guess
    /// (`EBrailleReader.importTable(ofBookAt:settingTable:)`), and it has no
    /// braille file characters; any other braille book's is
    /// `brailleReading(ofImported:)`.
    /// - Throws: what choosing an eBraille book's table throws: the book's
    ///   own refusal when it cannot be opened, and eBraille's refusal of a
    ///   book written in braille codes TextMouth has no table for
    ///   (`EBrailleRefusal.unknownBrailleCode`).
    private static func brailleReading(
        ofImportedBook url: URL, fileDigest: String?, beforeHash: FileStamp?, run: inout ImportRun
    ) throws -> (table: String, fileCode: String?, origin: BrailleTableOrigin?) {
        guard BrailleBookReader.isEBrailleSource(url) else { return brailleReading(ofImported: url) }
        let before = beforeHash ?? FileStamp(of: url)
        let chosen = try EBrailleReader.importTable(ofBookAt: url, settingTable: BraillePreferences.importTable())
        if let structure = chosen.structure {
            // A packed folder's duplicate checksum describes its paths and
            // files. The cache needs the digest of the actual ZIP it read.
            // A batch may have read its checksum before the file changed.
            // Bind the cells to the bytes read now, even if the original
            // version returns just in time to be copied into the library.
            let fresh = beforeHash == nil ? nil : fileDigest
            let digest = try fresh ?? md5Hash(of: url)
            guard let before, before == FileStamp(of: url),
                  fileDigest == nil || fileDigest == digest else { throw OriginalFileChanged() }
            run.cacheSource = .gradedBraille(structure, sourceDigest: digest)
        }
        return (chosen.table, nil, chosen.origin)
    }

    /// How the import of the braille book whose file is at `url` reads it,
    /// decided once: its braille file characters
    /// (`brailleFileCode(ofImported:)`) and its table, the Braille
    /// setting's, or, when the setting is a contracted Unified English
    /// table, the guess is on, and the book is clearly English Braille,
    /// American Edition, the bundled contracted table of that code, with
    /// `origin` saying it was guessed (`BrailleTableGuess`, brfguess).
    static func brailleReading(ofImported url: URL) -> (table: String, fileCode: String?, origin: BrailleTableOrigin?) {
        let fileCode = brailleFileCode(ofImported: url)
        // An NLS BARD braille book's package names its table (FMT56): the
        // choice stands for good, so it is not a guess. A package that names
        // none TextMouth has is read as a plain BRF is, below.
        if let packageTable = BardBraillePackage.importTable(forFileAt: url) {
            return (packageTable, fileCode, nil)
        }
        let chosen = BrailleTableGuess.table(
            forImportedFileAt: url, fileCode: fileCode,
            settingTable: BraillePreferences.importTable(), guessing: BraillePreferences.importGuessesTable()
        )
        return (chosen.table, fileCode, chosen.origin)
    }

    // MARK: - Loose DAISY Packages

    /// The checksum a book imported from `source` is known by, which
    /// duplicate detection compares before anything is copied: a DAISY book
    /// kept as loose files has its package's checksum
    /// (`DAISYPackageInventory.contentHash()`), and any other source the
    /// MD5 of its file (TODO I02).
    /// - Throws: when the source cannot be read, or is a folder that is not
    ///   one DAISY book.
    static func importHash(of source: URL) throws -> String {
        // A mailbox that Mail exported is known by its file of messages, as
        // the same mailbox kept as one file is (FMT45).
        if let messages = EmailMailbox.exportedFile(in: source) {
            return try contentChecksum(of: messages, format: .email)
        }
        let format = BookFormat.detect(from: source)
        try checkCaptionSize(at: source, format: format)
        return try importHash(of: source, package: daisyPackage(of: source, format: format))
    }

    /// Reject oversized captions before hashing or staging, including in
    /// batches. TextFileDecoder checks again when it reads the actual bytes.
    private static func checkCaptionSize(at url: URL, format: BookFormat?) throws {
        guard let caption = format?.captionFormat else { return }
        let values = try url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw TimedTextError.notTimedText(caption) }
        if let size = values.fileSize, size > TimedTextLimits.localFileBytes {
            throw TimedTextError.tooLarge(byteLimit: TimedTextLimits.localFileBytes)
        }
    }

    /// The checksum a book imported from `source` is known by, when
    /// `package` is the DAISY package `source` is, or nil when it is none.
    private static func importHash(of source: URL, package: DAISYPackageInventory?) throws -> String {
        // A ZIP of a BARD braille book is known by the checksum its folder
        // has, so the two are found duplicates of each other (FMT56).
        try package?.contentHash() ?? BardBraillePackage.contentHash(ofZipAt: source)
            ?? unpackedBookChecksum(of: source)
            ?? audioFolderChecksum(of: source)
            ?? contentChecksum(of: source, format: BookFormat.detect(from: source))
    }

    /// The checksum of the book kept unpacked in the folder `source`: the
    /// folder's own (`PublicationFolder.contentHash(of:)`); nil when `source`
    /// is no such folder, or one of a kind not yet read.
    private static func unpackedBookChecksum(of source: URL) throws -> String? {
        guard let publication = PublicationFolder.detect(at: source), publication.bookFormat != nil else { return nil }
        return try PublicationFolder.contentHash(of: source)
    }

    /// The checksum of the audiobook the folder of tracks `source` makes,
    /// as `importAudioFolderWithReport` records it; nil for anything else.
    private static func audioFolderChecksum(of source: URL) throws -> String? {
        guard FolderContents.isFolder(source), isFolderOfTracks(source) else { return nil }
        return try folderHash(of: audioFolderPaths(in: source), in: source)
    }

    /// What the audiobook of the folder of tracks `folder` takes from it, by
    /// relative path: its tracks and its manifest, or without one the cue
    /// sheets and Audacity label files that arrange them (FMT24, FMT06,
    /// `arrangeByCueSheets`).
    static func audioFolderPaths(in folder: URL) throws -> [String] {
        var paths = ownTrackPaths(try AudioBookParser.trackPaths(in: folder, scan: .importing), in: folder)
        if let location = AudioManifestLocation.find(in: folder) {
            paths.append(location.prefix + AudioManifest.fileName)
        } else {
            let lists = CueSheetArrangement.chapterLists(in: folder).map { AudioBookParser.relativeName(of: $0, in: folder) }
            paths += ownTrackPaths(lists, in: folder)
        }
        return paths
    }

    // A book's checksums are `ContentChecksum`'s, below the app in
    // TextMouthParsers (FR76); these are their names for the app's callers
    // and tests, each forwarding unchanged.

    /// `ContentChecksum.contentChecksum(of:format:)`: the MD5 of a book's
    /// file, or of an RTFD's files.
    static func contentChecksum(of url: URL, format: BookFormat?) throws -> String {
        try ContentChecksum.contentChecksum(of: url, format: format)
    }

    /// `ContentChecksum.folderHash(of:in:)`: the checksum of a folder of tracks.
    static func folderHash(of paths: [String], in folder: URL) throws -> String {
        try ContentChecksum.folderHash(of: paths, in: folder)
    }

    /// `ContentChecksum.md5Hash(of:)`: the MD5 of a file's bytes, streamed.
    static func md5Hash(of url: URL) throws -> String {
        try ContentChecksum.md5Hash(of: url)
    }

    /// Whether the item at `url` is an RTFD: a folder named .rtfd, the one
    /// kind of folder, besides a folder of audio tracks, that a book's
    /// content can be. A plain file with that name is not (it is read and
    /// measured as a file), and no other folder is. Asked of
    /// `FolderContents`, which a file's stamp asks too.
    static func isRTFDFolder(_ url: URL) -> Bool {
        FolderContents.isRTFDFolder(url)
    }

    /// `url` as the folder it leads to when it is a symbolic link to a folder,
    /// so that a link is imported as choosing the folder itself is. Any other
    /// item, a link to a file included, is returned as it is. The one place a
    /// top-level link is resolved for an import.
    static func resolvingLinkedFolder(_ url: URL) -> URL {
        let resolved = AudioBookParser.resolvingALinkedFolder(url)
        return resolved != url && FolderContents.isFolder(resolved) ? resolved : url
    }

    /// The paths, inside `folder`, of the regular files anywhere in it, by
    /// their relative paths, hidden files and symbolic links passed over
    /// (`FolderContents.regularFilePaths(in:)`, where an RTFD's stamp,
    /// `FileStamp`, reads them too, so it measures exactly the files its
    /// checksum reads).
    static func regularFilePaths(in folder: URL) -> [String] {
        FolderContents.regularFilePaths(in: folder)
    }

    /// The DAISY package `source`, a book of `format`, is: for a DAISY book
    /// kept as loose files (its folder, or its OPF or ncc.html), the files
    /// it needs (`DAISYPackageInventory.ofSource(_:)`). Nil for any other
    /// source, a DAISY ZIP included, and for any source in another format,
    /// such as an unpacked EPUB that also has a package file.
    static func daisyPackage(of source: URL, format: BookFormat?) throws -> DAISYPackageInventory? {
        // An NLS BARD braille book (FMT56) is a braille book kept as loose
        // files the same way: its package file and its volumes. `ofSource`
        // answers nil for any other braille source, a plain BRF included.
        guard format == .daisy || format == .braille else { return nil }
        // An eBraille folder (FMT40) is a braille book too, whose package
        // document a DAISY 3 book's resembles: it is the unpacked book it is
        // (`PublicationFolder`), imported packed, never a loose DAISY package.
        guard PublicationFolder.detect(at: source) == nil else { return nil }
        return try DAISYPackageInventory.ofSource(source)
    }

    /// Most sources keep their names. A hidden file's loses the periods it
    /// begins with (`visibleName(of:)`), before the other rules look at it.
    /// A name sync takes for a kept copy
    /// or a variant of the text cache becomes "book" with its extension.
    /// The cache's exact name, compared without regard to case as the
    /// Mac's volumes compare names, becomes "content (book)" with the
    /// source's own extension. Otherwise the cache, written beside the book's
    /// file, would replace it, and with it the exact bytes (line endings,
    /// encoding, anything the reading drops) that Redo Text Extraction or a
    /// re-read in another encoding reads again. The book's record names the
    /// file by the name it was staged under (`Book.filePath`), so nothing
    /// else needs to know.
    ///
    /// An eBraille book saved as `.epub` (`format` is braille) is staged as
    /// `.ebrl`, so the one extension tells every eBraille book's file
    /// (`BrailleBookReader.isEBraille(_:)`).
    static func stagedFileName(for source: URL, format: BookFormat? = nil) -> String {
        // Rename only the staged copy. Even 0.6.9 and 0.6.10 must see
        // ordinary content when taking a replacement. Both skip changes
        // to every content.md.* path, including content.md.edited.txt.
        let staged = format == .braille && BrailleBookReader.isNamedLikeAnEPUB(source)
            ? source.deletingPathExtension().appendingPathExtension(EBraillePackage.fileExtension) : source
        let name = visibleName(of: staged.lastPathComponent)
        if PackageFileNames.isKeptCopy(name) || PackageFileNames.hasTextCachePrefix(name) {
            return PackageFileNames.isKeptDownload(name) || staged.pathExtension.isEmpty
                ? "book" : "book." + staged.pathExtension // l10n: no (package file name)
        }
        let cacheName = TextMouthPaths.contentMarkdownFileName
        guard name.caseInsensitiveCompare(cacheName) == .orderedSame else { return name }
        let cacheBaseName = (cacheName as NSString).deletingPathExtension
        return "\(cacheBaseName) (book).\(source.pathExtension)"
    }

    /// `name` without the periods that hide a file, or "book" with its
    /// extension when nothing else comes before that (FU94). In a package a
    /// hidden name means a file of TextMouth's own: a scan of the library
    /// would pass the book over, and the sync wouldn't take the file for a
    /// book's.
    ///
    /// Foundation sees no extension in "..txt", the name New from Text gives
    /// a text titled ".", but sees one in "....txt". So what follows the
    /// periods is asked for here: a book format's extension is one, and
    /// anything else is the file's name.
    private static func visibleName(of name: String) -> String {
        guard name.hasPrefix(".") else { return name }
        let visible = String(name.drop { $0 == "." })
        if visible.isEmpty { return "book" } // l10n: no (package file name)
        let isExtensionAlone = BookFormat.format(forExtension: visible.lowercased()) != nil
        return isExtensionAlone ? "book." + visible : visible // l10n: no (package file name)
    }

    /// Refuses a Kindle KFX book that is protected by what sits beside it: a
    /// voucher, or a protected file in its `.sdr` folder. Only the book's file
    /// is copied into the library, and the text is read from that copy, where
    /// nothing stands beside it, so the refusal is made here, on the source
    /// (an `.azw` that holds KFX is one, as Kindle's apps name KFX books).
    /// - Throws: `MOBIError.copyProtected`.
    static func refuseProtectedKindleBook(at source: URL, format: BookFormat) throws {
        var holdsKFX = format == .kfx
        if format == .mobi, let kind = try? KFXSignature.kind(ofFileAt: source) {
            holdsKFX = kind == .container || kind == .protected
        }
        if holdsKFX, KFXParser.isProtected(near: source) { throw MOBIError.copyProtected }
    }

    /// Copies what an import of `source`, a book of `format`, reads into the
    /// staged package `directory`, and returns the book's own file there:
    /// every file of `package`, laid out as in its folder, when `source` is
    /// a DAISY book kept as loose files; otherwise the source file itself,
    /// under the name `stagedFileName(for:)` gives it.
    ///
    /// A source that is a symbolic link is copied as what it points to, a
    /// real file or folder named as the link was: a link copied as a link
    /// would point out of the package, to a place that may change or vanish.
    ///
    /// Nothing copied stays locked or read-only, though the listener's file
    /// may be: a locked copy could be neither changed nor removed (B205), a
    /// read-only one not replaced (B340).
    private static func stageContent(
        of source: URL,
        format: BookFormat,
        package: DAISYPackageInventory?,
        in directory: URL
    ) throws -> URL {
        guard let package else {
            let stagedFile = directory.appendingPathComponent(stagedFileName(for: source, format: format))
            try FileManager.default.copyItem(at: source.resolvingSymlinksInPath(), to: stagedFile)
            // An audio file's companion (a WavPack correction file beside
            // it) is staged beside it, for the conversion to find.
            if let companion = OwnAudioConverter.companion(of: source) {
                try FileManager.default.copyItem(
                    at: companion, to: stagedFile.deletingPathExtension().appendingPathExtension(companion.pathExtension))
            }
            SavedFile.unlockAll(in: directory)
            // Only now, for nothing can be removed from a locked or read-only folder.
            try removeSymbolicLinks(in: stagedFile)
            return stagedFile
        }
        logShortfalls(of: package)
        let entry = try package.copyFiles(into: directory, namingEntry: stagedFileName(for: package.entryURL))
        SavedFile.unlockAll(in: directory)
        return entry
    }

    /// Removes every symbolic link anywhere inside the folder `item` (an
    /// RTFD's staged copy), hidden ones included; a file or an empty folder
    /// is left as it is. A copy keeps the links of its original, and an
    /// attachment's link may point anywhere on the disk: left in the
    /// package, it would let the book read, and a later copy carry, a file
    /// outside it. Nothing is followed, only removed.
    private static func removeSymbolicLinks(in item: URL) throws {
        let walk = FileManager.default.enumerator(
            at: item,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: []
        )
        // Collect before removing, so the walk is not changed under itself.
        var links: [URL] = []
        while let entry = walk?.nextObject() as? URL {
            if try entry.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true {
                links.append(entry)
            }
        }
        for link in links { try FileManager.default.removeItem(at: link) }
    }

    /// Records as import events, in the console and the debug log, what a
    /// DAISY package import copies other than as the book's references list
    /// it: the files they name that do not exist, and the whole folder, when
    /// the references could not be read. Reading the copied book as the
    /// reader will then decides whether the import succeeds. The book's
    /// folder is named by its name, and its files by their paths inside it,
    /// never by where the folder is on disk.
    private static func logShortfalls(of package: DAISYPackageInventory) {
        let folder = package.root.lastPathComponent
        if !package.missingPaths.isEmpty {
            DiagnosticLog.event(
                .import,
                "DAISY_PACKAGE_MISSING: \(folder)/\(package.entryPath): refers to \(package.missingPaths.count) "
                    + "file(s) that do not exist: \(package.missingPaths.joined(separator: ", "))"
            )
        }
        if let reason = package.wholeFolderReason {
            DiagnosticLog.event(
                .import,
                "DAISY_PACKAGE_WHOLE_FOLDER: \(folder): copied every file, since the book's "
                    + "files could not be listed: \(reason)"
            )
        }
    }

    /// Why `source` cannot be imported when no format reads it: a folder
    /// that is neither a DAISY book nor a folder of audio tracks is told so,
    /// with what it holds, as a ZIP without a book is (FR17); an .xml file
    /// that is no DTBook is told so (`FileImportError.unsupportedXML`), unless
    /// it is empty or blank, when it is told it has no text; any
    /// other item's extension is not supported. A TextMouth package is not a
    /// folder of a book here: it is imported as a package, not as a file.
    private static func unsupportedSourceError(for source: URL) -> Error {
        let ext = source.pathExtension.lowercased()
        // A package folder of a refused format (an old Pages document is
        // one) is that document, not a folder of files: it is told as the
        // single file is, with its advice (FMT02).
        if ext != "tmb", RefusedFormatAdvice.advice(forExtension: ext) == nil,
           source.isFolder {
            return FolderWithoutBookError(folderName: source.lastPathComponent, files: filesHeld(by: source))
        }
        if ext == "xml" {
            // An .xml file with no bytes, or only white space, has no text to
            // read: say so, rather than that it is some other kind of XML.
            if XMLDocumentSniffer.holdsNoText(fileAt: source) {
                return FileImportError.noTextToRead
            }
            // An .xml file no format claimed is some other kind of XML.
            return FileImportError.unsupportedXML
        }
        return FileImportError.unsupportedFormat(ext)
    }

    /// The visible files anywhere in `folder`, counted by kind: hidden
    /// files, Finder's __MACOSX folder, and symbolic links are passed over,
    /// as the tracks' discovery passes over them. A link is no regular
    /// file, so it is never counted.
    private static func filesHeld(by folder: URL) -> NonBookFiles {
        var files = NonBookFiles()
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey]
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ) else { return files }
        for case let item as URL in enumerator {
            let values = try? item.resourceValues(forKeys: keys)
            if enumerator.skipFinderMetadataFolder(item, isDirectory: values?.isDirectory) { continue }
            if values?.isRegularFile == true {
                files.add(item)
            }
        }
        return files
    }

    // MARK: Folders of Tracks (FR17, Part B)

    /// Whether `source` is a folder holding audio tracks and no book any
    /// format reads, a DAISY book's folder above all: the folder imports
    /// as one audiobook (`importAudioFolderWithReport`). A TextMouth
    /// package is never one. Neither is a folder with a DAISY book in a
    /// folder beneath it: such a folder is not itself a book, and its
    /// tracks belong to the books beneath it. An unpacked book beneath it
    /// changes nothing, and its files are no tracks of the folder's.
    static func isFolderOfTracks(_ linkOrFolder: URL) -> Bool {
        let source = resolvingLinkedFolder(linkOrFolder)
        guard source.pathExtension.lowercased() != "tmb", BookFormat.detect(from: source) == nil else { return false }
        guard source.isFolder else { return false }
        // The folder is searched for DAISY books only once it is known to hold
        // audio that is its own.
        let tracks = (try? AudioBookParser.trackPaths(in: source, scan: .importing)) ?? []
        guard !ownTrackPaths(tracks, in: source).isEmpty else { return false }
        return !holdsBookBeneath(source, where: isDAISYBookFolder)
    }

    /// Whether `url` is a DAISY book's folder and no part of an unpacked book,
    /// whose package folder has a package file too.
    static func isDAISYBookFolder(_ url: URL) -> Bool {
        DAISYParser.isDAISYDirectory(url: url) && PublicationFolder.detect(at: url) == nil
    }

    /// `paths`, files of `folder` by relative path, without those that belong
    /// to an unpacked book kept in a folder beneath it (its narration, say).
    private static func ownTrackPaths(_ paths: [String], in folder: URL) -> [String] {
        // What each folder above a file claims of what it holds, asked once.
        var claims: [String: (String) -> Bool] = [:]
        return paths.filter { path in
            let parts = path.split(separator: "/").map(String.init)
            return !parts.indices.dropLast().contains { depth in
                let above = parts[...depth].joined(separator: "/")
                let claim = claims[above] ?? unpackedBookClaim(of: folder.appendingPathComponent(above))
                claims[above] = claim
                return claim(parts[depth + 1].lowercased())
            }
        }
    }

    /// Which of the names at the top of `folder`, in lowercase, are an unpacked
    /// book's: all of them, or for a book lying loose there its own alone.
    private static func unpackedBookClaim(of folder: URL) -> (String) -> Bool {
        guard let book = PublicationFolder.detect(at: folder) else { return { _ in false } }
        guard let loose = PublicationIndexFile.looseBook(book, at: folder) else { return { _ in true } }
        return { loose.ownNames.contains($0) }
    }

    /// Whether a folder inside `folder`, at any depth, is a book's folder by
    /// `isBook`. `folder`'s own top level is not checked. Finder's __MACOSX
    /// folder, hidden items, symbolic links, and the inside of a package are
    /// passed over, as `filesHeld(by:)` and the tracks' discovery pass over
    /// them. A link is no folder to the enumerator, so it is never entered.
    static func holdsBookBeneath(_ folder: URL, where isBook: (URL) -> Bool) -> Bool {
        let keys: Set<URLResourceKey> = [.isDirectoryKey]
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return false }
        for case let item as URL in enumerator {
            if ImportCancellation.current?.isCancelled == true { return false }
            let values = try? item.resourceValues(forKeys: keys)
            if enumerator.skipFinderMetadataFolder(item, isDirectory: values?.isDirectory) { continue }
            if values?.isDirectory == true, isBook(item) {
                return true
            }
        }
        return false
    }

    /// Imports the folder of audio tracks `folder` as one audiobook, as a
    /// ZIP of the same tracks imports (FR17, Part B): its tracks, and its
    /// manifest wherever the reader finds it, are copied into the book's
    /// package, laid out as in the folder; the manifest is checked as an
    /// import checks one, and names the book, which otherwise takes the
    /// folder's name; and the book is read as the reader will before it is
    /// published. The folder itself is never changed. The book is known by
    /// a checksum of its tracks' names and bytes and its manifest's
    /// (`folderHash(of:in:)`), so the same folder imported twice is a
    /// duplicate.
    /// - Throws: an `ImportFailure` naming the folder and the step that
    ///   failed; whatever was staged is removed first.
    static func importAudioFolderWithReport(
        from folder: URL,
        toFolder folderPath: String = "",
        observer: ImportStepObserver? = nil
    ) throws -> ImportedBook {
        try ImportRun.perform(importing: folder.lastPathComponent, observer: observer) { run in
            try run.begin(.readingSource)
            let paths = try audioFolderPaths(in: folder)
            let hash = try run.trackHash(of: paths, in: folder)
            let (staging, bookID, dateAdded) = try beginStaging(
                &run, title: folder.lastPathComponent, author: Book.unknownAuthor, folderPath: folderPath
            )
            defer { staging.discard() }

            try run.begin(.copying, in: staging.directory)
            let audioDirectory = try makeAudioDirectory(in: staging)
            try copyTracks(paths.map { (path: $0, source: folder.appendingPathComponent($0)) }, into: audioDirectory)
            var imported = try publishTracks(
                titled: folder.lastPathComponent,
                in: audioDirectory,
                of: staging,
                id: bookID,
                md5Hash: hash,
                folderPath: folderPath,
                dateAdded: dateAdded,
                source: folder,
                pairingIn: folder,
                run: &run
            )
            // The folder holds files that were not copied (a cover, lyrics,
            // a Bonus folder), so it is never deleted or offered for deletion.
            imported.isFromFolder = true
            return imported
        }
    }

    /// Copies each of `tracks`, the file at its `source`, to its `path`
    /// relative to `audioDirectory` in the book's package, laid out as in
    /// the folder or playlist they come from. The disk is asked first
    /// (`requireRoom(forCopying:onVolumeOf:)`), so a folder or playlist too
    /// big for the disk is refused before a byte is written, as an archive
    /// is (`ArchiveBudget.admit`), and not after minutes of copying. No copy
    /// is locked or read-only, though its track may be (B205, B340).
    /// Internal so a test can show the disk is asked before the first copy.
    /// - Throws: `CocoaError.fileWriteOutOfSpace` when the disk lacks room,
    ///   which an import's failure words as a full disk
    ///   (`ImportFailure.outOfSpaceDescription`); a copy's own error.
    static func copyTracks(_ tracks: [(path: String, source: URL)], into audioDirectory: URL) throws {
        // A track's companion (a WavPack correction file beside it,
        // `OwnAudioConverter.companion(of:)`) is copied beside it, so the
        // conversion finds it.
        let companions = tracks.compactMap { track -> (path: String, source: URL)? in
            guard let companion = OwnAudioConverter.companion(of: track.source) else { return nil }
            let folder = (track.path as NSString).deletingLastPathComponent
            return ((folder as NSString).appendingPathComponent(companion.lastPathComponent), companion)
        }
        let tracks = tracks + companions
        try requireRoom(forCopying: tracks.map(\.source), onVolumeOf: audioDirectory)
        for track in tracks {
            let destination = audioDirectory.appendingPathComponent(track.path)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: track.source, to: destination)
        }
        SavedFile.unlockAll(in: audioDirectory)
    }

    /// Throws `CocoaError.fileWriteOutOfSpace` unless the disk holding
    /// `destination` keeps the reserve (`ArchiveLimits.freeSpaceReserve`)
    /// free once `sources` are copied onto it. The limits are the current
    /// ones, the archives' own, so one rule serves every import; a disk whose
    /// free space the system cannot tell is not checked, and a file whose
    /// size cannot be read counts as empty, so the copy itself still fails
    /// for a real shortage. A file the copy will clone (`copyIsClone`: from
    /// the same APFS volume) costs almost no space, so it counts as empty
    /// too: a big folder on the disk the library is on is not refused for
    /// room its copy will not take.
    private static func requireRoom(forCopying sources: [URL], onVolumeOf destination: URL) throws {
        let limits = ArchiveLimits.current
        var needed: Int64 = 0
        for source in sources where !limits.copyIsClone(source, destination) {
            let size = (try? source.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            needed = needed.clampedPlus(Int64(size))
        }
        try requireRoom(forWriting: needed, onVolumeOf: destination)
    }

    /// Throws `CocoaError.fileWriteOutOfSpace` unless the disk holding
    /// `destination` keeps the reserve (`ArchiveLimits.freeSpaceReserve`)
    /// free once `bytes` more are written on it, with the current limits, as
    /// `requireRoom(forCopying:onVolumeOf:)` asks for a copy; a disk whose
    /// free space the system cannot tell is not checked.
    static func requireRoom(forWriting bytes: Int64, onVolumeOf destination: URL) throws {
        let limits = ArchiveLimits.current
        guard let available = limits.freeSpace(destination) else { return }
        guard available - limits.freeSpaceReserve >= bytes else {
            throw CocoaError(.fileWriteOutOfSpace)
        }
    }

    /// Whether `source` is a playlist file (`M3UPlaylist.isPlaylist`): a
    /// folder that happens to be named like one is not.
    static func isPlaylistFile(_ source: URL) -> Bool {
        M3UPlaylist.isPlaylist(source) && !source.isFolder
    }

    /// Imports the audio files the playlist `playlist` (M3U or M3U8) lists
    /// as one audiobook (FMT10), as a folder of the same tracks imports
    /// (`importAudioFolderWithReport`): through the same staging, copying,
    /// manifest check, conversion of formats Apple's players must not read,
    /// and read-back before publishing. Only files inside the playlist's own
    /// folder are used (`M3UPlaylist.resolve(inFolder:)`); each is copied to
    /// the same path in the book's package. A `manifest.json` written there
    /// names the book (the playlist's `#PLAYLIST` name, else its file's name
    /// without the extension) and lists the tracks in the playlist's order
    /// with the titles its `#EXTINF` lines gave. The book is known by a
    /// checksum of its tracks' paths and bytes and the playlist's own name
    /// and bytes (`folderHash(of:in:)`), so the same playlist imported twice
    /// is a duplicate. The entries skipped are told in the result's `notice`.
    /// Nothing is deleted or offered for deletion afterwards: the tracks
    /// belong to the listener's music folders.
    /// - Throws: an `ImportFailure` naming the playlist and the step that
    ///   failed, with a `PlaylistImportError` when it is a stream, lists only
    ///   web addresses, or names no usable file; whatever was staged is
    ///   removed first, and the playlist and its tracks are never changed.
    static func importPlaylistWithReport(
        from playlist: URL,
        toFolder folderPath: String = "",
        observer: ImportStepObserver? = nil
    ) throws -> ImportedBook {
        try ImportRun.perform(importing: playlist.lastPathComponent, observer: observer) { run in
            try run.begin(.readingSource)
            let folder = playlist.deletingLastPathComponent()
            let parsed = try run.reading(playlist) { try M3UPlaylist.read(at: playlist) }
            guard !parsed.isStreaming else { throw PlaylistImportError.streaming }
            guard !parsed.listsOnlyWebAddresses else { throw PlaylistImportError.onlyWebAddresses }
            let (tracks, skipped) = distinctTracks(of: parsed.resolve(inFolder: folder))
            #if os(iOS)
            try PhoneImportRefusal.requireTracks(skipped)
            #endif
            guard !tracks.isEmpty else { throw PlaylistImportError.noTrack(skipped: skipped) }

            let bookTitle = parsed.title ?? playlist.deletingPathExtension().lastPathComponent
            let hash = try run.trackHash(of: tracks.map(\.path) + [playlist.lastPathComponent], in: folder)
            let (staging, bookID, dateAdded) = try beginStaging(
                &run, title: bookTitle, author: Book.unknownAuthor, folderPath: folderPath
            )
            defer { staging.discard() }

            try run.begin(.copying, in: staging.directory)
            let audioDirectory = try makeAudioDirectory(in: staging)
            try copyTracks(tracks.map { (path: $0.path, source: $0.url) }, into: audioDirectory)
            // The list supplies order and titles, but asks for no silence.
            // Keep a folder's continuous playback even across a mid-sentence
            // split. An omitted pause would add 250 ms at each join (B306).
            let manifest = AudioManifest(
                title: bookTitle, pauseBetweenTracksMs: 0,
                tracks: tracks.map { .track(AudioManifestTrack(file: $0.path, title: $0.title)) }
            )
            try BookManifestFile.encoded(manifest)
                .write(to: audioDirectory.appendingPathComponent(AudioManifest.fileName))

            var imported = try publishTracks(
                titled: bookTitle,
                in: audioDirectory,
                of: staging,
                id: bookID,
                md5Hash: hash,
                folderPath: folderPath,
                dateAdded: dateAdded,
                source: playlist,
                pairingIn: folder,
                run: &run
            )
            // The tracks and the playlist belong to the listener's music
            // folders, so none is deleted or offered for deletion, whatever
            // "After Importing a Book" says.
            imported.isFromFolder = true
            // The transcripts not attached (FMT23), then the entries skipped,
            // as one message; nil when neither has anything to tell.
            let notices = [
                imported.notice,
                PlaylistImportWording.notice(playlistName: playlist.lastPathComponent, skipped: skipped),
            ].compactMap { $0 }
            imported.notice = notices.isEmpty ? nil : notices.joined(separator: " ")
            return imported
        }
    }

    /// `resolution`'s tracks, without a second spelling of one file (the
    /// same name in another case, which a Mac's disk takes for the file
    /// itself, would copy over the first), and its skipped entries with
    /// each such spelling added as listed before.
    static func distinctTracks(
        of resolution: M3UPlaylist.Resolution
    ) -> (tracks: [M3UPlaylist.Track], skipped: [M3UPlaylist.Skipped]) {
        var seen = Set<String>()
        var tracks: [M3UPlaylist.Track] = []
        var skipped = resolution.skipped
        for track in resolution.tracks {
            let key = track.path.precomposedStringWithCanonicalMapping.lowercased()
            if seen.insert(key).inserted {
                tracks.append(track)
            } else {
                skipped.append(M3UPlaylist.Skipped(location: track.path, reason: .listedBefore))
            }
        }
        return (tracks, skipped)
    }

    /// Imports text the reader typed or pasted as a plain-text book, staged
    /// like every import: the text is written into a hidden package as
    /// `fileName`, read as the reader will, and the package is published
    /// only once its bookInfo.json reads back.
    /// - Parameters:
    ///   - title: The book's title, already resolved for display.
    ///   - author: The author as entered; an empty one is listed as unknown.
    ///   - fileName: The name of the text file inside the package.
    ///   - observer: told as each step on the staged package begins.
    /// - Throws: an `ImportFailure` naming `fileName` and the step that
    ///   failed; whatever was staged is removed first.
    static func importText(
        _ text: String,
        title: String,
        author: String,
        fileName: String,
        toFolder folderPath: String = "",
        observer: ImportStepObserver? = nil
    ) throws -> ImportedBook {
        try ImportRun.perform(importing: fileName, observer: observer) { run in
            let (staging, bookID, dateAdded) = try beginStaging(
                &run, title: title, author: author, folderPath: folderPath
            )
            defer { staging.discard() }

            try run.begin(.copying, in: staging.directory)
            let proposed = staging.directory.appendingPathComponent(fileName)
            let file = staging.directory.appendingPathComponent(stagedFileName(for: proposed))
            try text.write(to: file, atomically: true, encoding: .utf8)
            let hash = try md5Hash(of: file)

            let staged = Book(
                id: bookID,
                title: title,
                author: Book.isUnknownAuthor(author) ? Book.unknownAuthor : author,
                format: .txt,
                filePath: file.path,
                md5Hash: hash,
                folderPath: folderPath,
                dateAdded: dateAdded,
                tmbDirectoryName: staging.name
            )
            return try publishReadableBook(staged, from: staging, run: &run)
        }
    }

    // MARK: - Staged Imports

    /// Starts a new package with the same ID and date its book will record.
    /// The caller defers `staging.discard()` immediately so every exit before
    /// publication, including cancellation, removes the partial package.
    static func beginStaging(
        _ run: inout ImportRun, title: String, author: String, folderPath: String,
        identity: (id: UUID, dateAdded: Date) = (UUID(), Date())
    ) throws -> (staging: ImportStaging, bookID: UUID, dateAdded: Date) {
        try run.begin(.preparingPackage)
        let destination = try destinationPackageURL(
            title: title, author: author, dateAdded: identity.dateAdded, bookID: identity.id, folderPath: folderPath
        )
        return (try ImportStaging.makeEmpty(publishingTo: destination, in: ImportRun.home), identity.id, identity.dateAdded)
    }

    /// Where an import publishes a book's package: in the library folder
    /// `folderPath`, whose directory is created first if needed, under the
    /// name the book's title, author, date added, and ID give it, which no
    /// other book's package shares. A private home has one package.
    static func destinationPackageURL(
        title: String,
        author: String,
        dateAdded: Date,
        bookID: UUID,
        folderPath: String
    ) throws -> URL {
        if let package = ImportRun.home.package { return package }
        try TextMouthPaths.ensureDirectoryStructure()
        if !folderPath.isEmpty {
            try TextMouthPaths.ensureLibrarySubfolder(folderPath)
        }
        let name = TextMouthPaths.tmbName(title: title, author: author, dateAdded: dateAdded, bookID: bookID)
        return TextMouthPaths.tmbPath(folderPath: folderPath, tmbName: name)
    }

    /// Finishes an import whose book is complete inside `staging`: reads its
    /// content as the reader will, saves its record and reads it back, and
    /// publishes the package under its final name. `staged` describes the
    /// book inside the staged package; the book returned describes it where
    /// it was published. A feed download names the feed item the book comes
    /// from in `feedLink`, which its record keeps (FR03). A download of a
    /// feed item whose package was kept after an earlier download's file
    /// went (FR11, branch A2) gives the state of the record it replaces in
    /// `replacing` (`writeVerifiedRecord`), and puts the package in place of
    /// the kept one with `publish`, which otherwise renames the staged
    /// package to its destination (`ImportStaging.publish()`). Audio the
    /// import converts is converted first, so no book is read or played
    /// from it (`convertImportedAudio(of:in:keepingOriginals:run:)`, B06,
    /// FMT09). `refusingBlankText` is passed on to
    /// `readableContent(of:run:refusingBlankText:)`: only the import of a
    /// file chosen by the user sets it, to refuse a text file with no text, and
    /// so does `adoptingDocumentNames`, which gives the book the title and
    /// author a document names (`MarkdownCacheService`): the import
    /// of a file lists it by its file name until its text is read.
    /// `guessingEncoding` is passed on to
    /// `readableContent(of:run:refusingBlankText:adoptingDocumentNames:guessingEncoding:)`
    /// and set by that import alone (FMT16). It also sets
    /// adoptingTableCommas. A package brought from another device
    /// keeps the rule of its own content.md. With `pairingTranscripts`, which
    /// the imports of a file, a folder of tracks, a playlist, and an audio
    /// ZIP give, an audiobook's transcript files found beside its audio are
    /// attached once its content reads (`TranscriptPairing.attach`, FMT23),
    /// and the book returned carries the notice of those that were not,
    /// after the notice of the tracks a book of several left out because
    /// only ffmpeg reads them and they can't be converted here. An import
    /// that has the book's transcript already, as a narrated EPUB's does
    /// (FMT46), writes it into the staged package with `attachingTranscript`,
    /// which is given the book and its index; an error it throws fails the
    /// import.
    static func publishReadableBook(
        _ staged: Book,
        from staging: ImportStaging,
        run: inout ImportRun,
        feedLink: FeedBookLink? = nil,
        replacing replaced: BookInfo? = nil,
        refusingBlankText: Bool = false,
        adoptingDocumentNames: Bool = false,
        guessingEncoding: Bool = false,
        adoptingTableCommas: Bool = false,
        pairingTranscripts pairing: TranscriptPairing? = nil,
        refusingIncomplete: Bool = false,
        attachingTranscript: (Book, BookContentIndex) throws -> Void = { _, _ in },
        publish: (ImportStaging) throws -> Void = { try $0.publish() }
    ) throws -> ImportedBook {
        // Every import passes here before it reads a word, so what is kept of the text goes to the book's own home.
        var staged = staged.inHome(staging.home)
        let leftOutNotice = try convertImportedAudio(
            of: &staged,
            in: staging,
            keepingOriginals: keepsOriginalsOfConvertedAudio(feedLink: feedLink),
            run: &run
        )
        // A second try finds nothing left to convert, so what the first one
        // had to tell is kept.
        run.audioNotice = joinedNotices(run.audioNotice, leftOutNotice)
        let content = try readableContent(
            of: &staged, run: &run, refusingBlankText: refusingBlankText, adoptingDocumentNames: adoptingDocumentNames,
            guessingEncoding: guessingEncoding, adoptingTableCommas: adoptingTableCommas
        )
        // Cancel can arrive after the last periodic check inside a reader.
        // Only stop the formats whose overlay promises to stop this book.
        if staged.format.stopsAtCancelWhileReadingText { try ImportCancellation.throwIfCancelled() }
        // A transcript beside the audio goes into the staged package before
        // its record is written; attaching one never fails the import.
        let transcriptNotice = pairing.flatMap {
            TranscriptPairing.attach($0, to: staged, index: content.index, toleratingAlternates: refusingIncomplete)
        }
        if transcriptNotice != nil { staged.webSource?.companionDigests = nil }
        // A partial Add has a warning. A web reload must keep
        // the existing book instead of silently dropping words or tracks.
        if refusingIncomplete {
            try content.report.requireCompleteForReload()
            if let transcriptNotice { throw LibraryEditFailure(message: transcriptNotice) }
            if run.lacksSound {
                if let notice = run.audioNotice { throw LibraryEditFailure(message: notice) }
                throw FileImportError.unreadableArchive
            }
        }
        try attachingTranscript(staged, content.index)
        let book = staging.published(staged)

        try run.begin(.savingRecord, in: staging.directory)
        try writeVerifiedRecord(of: book, contentIndex: content.index, into: staging.directory, feedLink: feedLink, replacing: replaced)

        try beginPublishing(book, from: staging, run: &run)
        try publish(staging)
        // The tracks left out of a book of several (review9 finding 2), then
        // the transcripts not attached, as one message.
        return ImportedBook(
            book: book, report: content.report, notice: joinedNotices(run.audioNotice, transcriptNotice), lacksSound: run.lacksSound,
            leftOutCompanion: transcriptNotice != nil
        )
    }

    /// Begins the last step of `book`'s import, with the directory of its
    /// library folder in place. An empty folder that was renamed, moved or
    /// deleted since the import began took its directory along at once. The
    /// book still goes to the old place, and the library brings it to where
    /// the folder is by now (`LibraryViewModel.followFolder(of:)`). A
    /// private book is in no folder of the library.
    static func beginPublishing(_ book: Book, from staging: ImportStaging, run: inout ImportRun) throws {
        try run.begin(.publishing, in: staging.directory)
        if book.home == .shared { try TextMouthPaths.ensureLibrarySubfolder(book.folderPath) }
    }

    /// What reading a book's content as the reader will produced: the index
    /// to save with the book, and the report of the chapters or pages its
    /// source could not supply (always complete for audio and for formats
    /// that do not report omissions).
    struct ReadableContent {
        var index: BookContentIndex
        var report = ExtractionReport()
    }

    /// The formats whose import is refused when the file holds no text
    /// (`FileImportError.noTextToRead`): the plain ones, and the five of the
    /// document readers, Word documents (`.docx`, which also covers templates
    /// and macro-enabled documents), and braille books (FMT20), whose reading
    /// already refuses a file with no blocks, and this refuses a book whose
    /// blocks translate to nothing but white space. A rich text, Word, or
    /// OpenDocument file whose text is only white space (a few empty
    /// paragraphs) converts without error, so without this it would be added
    /// as a silent book. EPUB, DAISY, and PDF have their own refusals or
    /// none. A slide deck (FMT33, FMT36) with no slide to read, an empty
    /// deck or one whose slides are all hidden, is refused the same way.
    private static let formatsRefusedWhenBlank: Set<BookFormat> = [
        .txt, .webVTT, .subRip, .lrc, .ttml, .markdown, .html, .webarchive, .ssml, .rtf, .rtfd, .doc, .docx, .odt, .wordml, .braille,
        .slides,
        .spreadsheet, .csv,
    ]

    /// Whether an import of `book` is refused when the book holds no text:
    /// a book in one of `formatsRefusedWhenBlank`, or a DTBook kept as a
    /// loose .xml file. A DAISY package or archive is not refused: a book
    /// whose audio carries no text is a real book, and it imports as it
    /// always has. A DAISY book's own file is an .xml file only when it is
    /// a DTBook on its own (a package's is its OPF or navigation file, an
    /// archive's the archive).
    private static func refusesBlankText(_ book: Book) -> Bool {
        if formatsRefusedWhenBlank.contains(book.format) { return true }
        return book.format == .daisy && book.bookFileURL.pathExtension.lowercased() == "xml"
    }

    /// Reads `book`'s content as the reader will, so that no import publishes
    /// a book that cannot be opened. A text book's content.md is written into
    /// its package, and an extraction that fails, in any format, fails with
    /// the extraction's error. An audio book is analyzed, and one without a
    /// playable chapter fails. `book` receives the cache version and the
    /// index's counts.
    ///
    /// With `refusingBlankText` set, a plain text, Markdown, HTML, or
    /// document reader's book (`formatsRefusedWhenBlank`), or a DTBook on its own
    /// (`refusesBlankText(_:)`), none of whose chapters holds a character
    /// other than white space (`Chapter.holdsText`) fails with
    /// `FileImportError.noTextToRead`, so a blank
    /// file is not imported as a silent, empty book. The check is here, not
    /// in `MarkdownCacheService`, because every rebuild of an existing book's
    /// text goes through that, and a book already in the library must never
    /// become unreadable.
    ///
    /// With `adoptingDocumentNames`, `book` also takes the title and author
    /// the document names, read by the one conversion that reads its text
    /// (`MarkdownCacheService.generateReportedCacheAnalyzeAndStamp`).
    ///
    /// With `guessingEncoding`, a text file whose bytes name no encoding is
    /// read in the encoding `TextEncodingGuesser` finds, and `book` records
    /// it (`Book.textEncoding`, FMT16). Only the import of a file the user
    /// chose sets it: the other callers re-read a book that already exists
    /// (a package added back, a reinstated one), whose text must not change.
    ///
    /// A text book whose content.md holds the edit the user took with Edit
    /// Text keeps it (B12): the extraction will not read the book's file over
    /// it (`EditedTextKept`), so content.md is read as it is and indexed as
    /// the reader indexes a book whose edit stands
    /// (`BookContentAnalysisService.load`), and `book` keeps the record of
    /// the edit (`Book.editedText`) with the fingerprints that describe it
    /// (`Book.textCacheFingerprint`). Only a package that already holds a
    /// book meets this: one opened from Finder (a backup, another Mac's
    /// copy) and one that Remove from Library Only retained. It needs no
    /// parameter, since it is safe for every caller: an edit is recorded
    /// only by a book that already exists, in its row or its package's
    /// bookInfo.json (`BookTextEditSessions.holdsTakenEdit`), and every other
    /// import (a file the user chose, New from Text, a feed's download, a
    /// recording) reads into a newly staged package holding no record and no
    /// content.md, for a row recording no edit, so its text is always read
    /// from its file. Such a package's text stays, too, when text recognition
    /// can't read pages again that have words in it (`PagesNotReadAgain`).
    static func readableContent(
        of book: inout Book,
        run: inout ImportRun,
        refusingBlankText: Bool = false,
        adoptingDocumentNames: Bool = false,
        guessingEncoding: Bool = false,
        adoptingTableCommas: Bool = false
    ) throws -> ReadableContent {
        if book.format.isAudio {
            try run.begin(.readingAudio, in: book.tmbDirectory)
            let analysis: BookContentAnalysisService.Result
            do {
                analysis = try BookContentAnalysisService.load(book: book)
            } catch {
                throw describedAudioFailure(error, of: book)
            }
            guard !analysis.content.chapters.isEmpty else { throw AudioParseError.noAudioFiles }
            book.applyContentIndexSummary(analysis.index)
            return ReadableContent(index: analysis.index)
        }

        // A .tmb can first reveal its reader here, after identification.
        ImportRun.recognizedFormat?(book.format)
        try run.begin(.readingText, in: book.tmbDirectory)
        // A book read page by page (pictures of pages, FMT34) says how many
        // of its pages are read, which the overlay counts as it counts the
        // tracks it converts; every other format reads without a word.
        let observer = run.observer
        let package = book.tmbDirectory
        let generated: MarkdownCacheService.GeneratedCache
        do {
            let reading = try ImportPageProgress.reporting(to: { done, total in
                try observer?(.readingPages(done: done, of: total), package)
            }) {
                try MarkdownCacheService.generateReportedCacheAnalyzeAndStamp(
                    for: &book, from: run.cacheSource, adoptingDocumentNames: adoptingDocumentNames, decidingEncoding: guessingEncoding,
                    adoptingTableCommas: adoptingTableCommas
                )
            }
            guard let written = reading else {
                // Only a book without a package gets no cache, and every
                // import gives its book one before reading it.
                // Translators: Import error, after "Import failed: ".
                throw FileImportError.importFailed(InterfaceText.line("fileImportService.bookNoPackage", "The book has no package to hold its text."))
            }
            generated = written
            // A library's next launch finishes this move, for the places of a package whose text was read anew. A private
            // book has no next launch. Its record, written next, holds them.
            if book.home != .shared, let moved = generated.movedPlaces {
                book.takeMovedPlaces(original: moved.original, moved: moved.moved)
                moved.discardSnapshot()
            }
        } catch let kept where kept is EditedTextKept || kept is MarkdownCacheService.PagesNotReadAgain {
            // The text there stands, and nothing was written: content.md is
            // indexed as it is, as the reader indexes it, checked against the
            // record the package holds.
            var index = try BookContentAnalysisService.load(book: book).index
            // A package with no record to check content.md against (Remove
            // from Library Only deleted it) gets no fingerprints from the
            // load: the book's own stand while they describe the edit, so
            // that Redo Text Extraction still keeps a copy of the edit before
            // it reads the book's file over it.
            if index.textCacheFingerprint == nil, let kept = book.textCacheFingerprint,
               kept.cache.digest == book.editedText?.cacheDigest {
                index.textCacheFingerprint = kept
            }
            book.applyContentIndexSummary(index)
            return ReadableContent(index: index)
        }
        if refusingBlankText, refusesBlankText(book), !generated.content.chapters.contains(where: \.holdsText) {
            throw FileImportError.noTextToRead
        }
        return ReadableContent(index: generated.content.contentIndex, report: generated.report)
    }

    /// `error`, from analyzing `book`'s audio, in terms a listener
    /// understands. A single file that cannot be analyzed is described as
    /// playback describes it ("is damaged, unreadable, or not an audio
    /// file"), because AVFoundation's own words ("Operation Stopped") do not
    /// say what is wrong. A folder's errors already name its problem, and so
    /// does the refusal of a valid file whose samples no decoder reads (B15),
    /// which is no damage and is told as it is.
    private static func describedAudioFailure(_ error: any Error, of book: Book) -> any Error {
        if (error as? AudioParseError)?.refusesAValidFile == true { return error }
        guard FolderContents.exists(atPath: book.filePath, asFolder: false) else { return error }
        return FileImportError.unplayableAudio(
            AudioPlaybackFailure(reason: .fileUnreadable, url: book.bookFileURL, underlyingError: error)
        )
    }

    /// Writes `book`'s bookInfo.json, holding `contentIndex`, into `package`
    /// and reads it back, so that a package is published only with a record
    /// that is on disk and names its book. `package` is where the record goes
    /// now, which for a staged package is not yet the book's own location.
    /// `feedLink` names the feed item a downloaded book comes from (FR03).
    ///
    /// The record's note of a transcript follows `contentIndex`, as every
    /// record write carrying an index makes it follow
    /// (`Book.bookInfo(replacing:contentIndex:revisionFloor:)`). An index
    /// read from a new file holds no transcript layer, so a download of a
    /// kept feed item notes no transcript, though its package keeps one,
    /// until the episode opens and its text is laid over its index again
    /// (`TranscriptTextLoader`), which the record then notes; a transcript
    /// of other audio is found stale then, and stays unnoted. `replacing` is
    /// the record such a download replaces (FR11, branch A2): the new
    /// record's revision rises above its own, and the new record keeps the
    /// keys of it that this TextMouth does not know, at its top level, in
    /// its metadata, and in its state (V04, `BookInfo.keepUnknownKeys(of:)`):
    /// it is the same book's record, written anew for a new file.
    static func writeVerifiedRecord(
        of book: Book,
        contentIndex: BookContentIndex,
        into package: URL,
        feedLink: FeedBookLink? = nil,
        replacing replaced: BookInfo? = nil
    ) throws {
        var info = book.makeBookInfo()
        info.contentIndex = contentIndex
        info.metadata.feedLink = feedLink
        info.state.transcript = contentIndex.transcript?.transcript
        if let replaced {
            info.state.revision = BookState.revision(after: replaced.state.revision ?? 0)
            info.keepUnknownKeys(of: replaced)
        }
        try info.save(to: package)

        let saved = try BookInfo.load(from: package)
        guard saved.metadata.bookID == book.id,
              saved.metadata.md5Hash == book.md5Hash,
              saved.metadata.format == book.format,
              saved.metadata.originalFileName == info.metadata.originalFileName,
              saved.metadata.feedLink == feedLink,
              saved.contentIndex != nil else {
            throw FileImportError.recordNotReadBack
        }
    }

    /// Import a ZIP file containing supported book files.
    /// Pass existingHashes to skip files whose content already exists in the library,
    /// preventing orphaned .tmb packages from being created for duplicates.
    /// Returns imported books together with any per-file failures.
    ///
    /// A TextMouth package in the archive (a .tmb folder) is one book,
    /// imported with its record as a package opened from the Finder is
    /// (`importTMBPackage(_:alwaysCopies:observer:)`): at the library's top level,
    /// whatever `folderPath` says, or, when the library holds the package
    /// Remove from Library Only retained for the book, by taking that one
    /// back where it is. One whose book the library already lists, by its
    /// ID (`existingBookIDs`) or its checksum, is skipped as a duplicate.
    ///
    /// The archive and the archives found inside it are extracted within one
    /// budget (`ArchiveLimits`, TODO I05): each is refused before anything of
    /// it is written when its declared size, its entries, or the free space it
    /// needs pass their limits, and each file is held to its recorded size as
    /// it is written. Everything goes into one extraction directory
    /// (`ArchiveExtractionDirectory`), on this Mac while the data directory
    /// shares its volume and in the data directory otherwise (FR02), removed
    /// on every exit.
    /// - Parameters:
    ///   - existingBookIDs: the books the library lists, feed items
    ///     included: a package whose record names one of them is skipped as
    ///     a duplicate, so no two of the library's rows ever share an ID.
    ///   - progress: told the entries extracted and the bytes written of each
    ///     archive's totals, then each book as it begins and as it begins
    ///     each step, and the books done of the total found, so the overlay
    ///     moves before the first book imports and while each one does
    ///     (FR10).
    ///   - isCancelled: asked between entries (and the chunks of a large
    ///     one) while extracting and between books while importing. Once it
    ///     says to stop, the batch stops, keeps the books already imported,
    ///     and returns a result saying where it stopped.
    /// - Throws: an `ImportFailure` naming the archive when it cannot be
    ///   extracted at all, or the budget refuses it or an archive inside it.
    ///   A book inside it that fails is listed in the result's failures
    ///   instead, as is an archive inside it that cannot be searched, and the
    ///   others still import.
    /// - Parameter original: the file the reader chose, when the file given is a
    ///   ZIP archive made to stand in for it (a RAR archive's, `ArchiveStandIn`,
    ///   FMT58): the messages and the book's source name it.
    static func importZip(
        from zipURL: URL,
        standingInFor original: URL? = nil,
        toFolder folderPath: String = "",
        existingHashes: Set<String> = [],
        existingBookIDs: Set<UUID> = [],
        match: @escaping (String) -> LibraryChecksumMatch = { _ in .held },
        progress: ((ZipImportProgress) -> Void)? = nil,
        isCancelled: @escaping ImportCancellationCheck = { false },
        web: WebImportOrigin? = nil
    ) throws -> ZipImportResult {
        try importBatch(
            named: original ?? zipURL,
            toFolder: folderPath,
            existingHashes: existingHashes,
            existingBookIDs: existingBookIDs,
            match: match,
            progress: progress,
            isCancelled: isCancelled,
            web: web
        ) { directory, budget, extraction in
            try ArchiveExtractor.extract(
                archiveAt: zipURL, into: directory, budget: budget, isCancelled: isCancelled, progress: extraction)
        }
    }

    /// How a batch's archive is extracted into a folder: into `directory`,
    /// charged to `budget`, telling `progress` how far it has got. A ZIP
    /// archive's extraction (`ArchiveExtractor.extract(archiveAt:...)`), or
    /// a large RAR archive's, straight to disk (FR66).
    typealias BatchExtraction = (
        _ directory: URL, _ budget: ArchiveBudget, _ progress: ((ArchiveExtractionProgress) -> Void)?
    ) throws -> Void

    /// Imports the RAR archive `archive`, chosen as `source`, as a batch of
    /// books, as `importZip` imports a ZIP archive's, extracting it straight
    /// to disk with no stand-in, since it is too large for one (FR66).
    /// - Throws: what `importZip` throws, naming `source`.
    static func importLargeArchive(
        _ archive: any OwnArchive,
        from source: URL,
        toFolder folderPath: String = "",
        existingHashes: Set<String> = [],
        existingBookIDs: Set<UUID> = [],
        match: @escaping (String) -> LibraryChecksumMatch = { _ in .held },
        progress: ((ZipImportProgress) -> Void)? = nil,
        isCancelled: @escaping ImportCancellationCheck = { false },
        web: WebImportOrigin? = nil
    ) throws -> ZipImportResult {
        try importBatch(
            named: source,
            toFolder: folderPath,
            existingHashes: existingHashes,
            existingBookIDs: existingBookIDs,
            match: match,
            progress: progress,
            isCancelled: isCancelled,
            web: web
        ) { directory, budget, extraction in
            try ArchiveExtractor.extract(ownArchive: archive, into: directory, budget: budget, isCancelled: isCancelled, progress: extraction)
        }
    }

    /// The body of every batch import (`importZip`, `importLargeArchive`): the
    /// archive known to the reader as `shown` is extracted by `extract` into
    /// an extraction directory of its own, the books it holds are found, and
    /// each imports on its own. The parameters are `importZip`'s.
    private static func importBatch(
        named shown: URL,
        toFolder folderPath: String,
        existingHashes: Set<String>,
        existingBookIDs: Set<UUID>,
        match: @escaping (String) -> LibraryChecksumMatch,
        progress: ((ZipImportProgress) -> Void)?,
        isCancelled: @escaping ImportCancellationCheck,
        web: WebImportOrigin?,
        extract: BatchExtraction
    ) throws -> ZipImportResult {
        // Every exit, returned or thrown, removes what was extracted; the
        // books are copied out of it as they import.
        var extraction: ArchiveExtractionDirectory?
        defer { extraction?.remove() }

        // Extraction, of the archive and of the archives inside it, is the
        // one archive-wide step that can fail; each book in the archive then
        // imports, or fails, on its own.
        let search: ArchiveSearch = try ImportRun.perform(importing: shown.lastPathComponent) { run in
            try run.begin(.extractingArchive)
            let directory = try ArchiveExtractionDirectory.makeForImport()
            extraction = directory
            let budget = ArchiveBudget()
            budget.leftOutNames = []
            do {
                try run.reading(shown) {
                    try extract(
                        directory.archiveDirectory,
                        budget,
                        NestedArchiveUnpacking.extractionProgress(of: shown.lastPathComponent, to: progress)
                    )
                }
                try run.checkSources()
                // Every book in the archive, each once, those in the archives
                // it holds included. They are extracted into another folder,
                // so the search of the archive never meets them.
                var found = try importCandidates(
                    in: directory.archiveDirectory,
                    unpacking: NestedArchiveUnpacking(
                        directory: directory.nestedDirectory,
                        budget: budget,
                        depth: 1,
                        isCancelled: isCancelled,
                        progress: progress,
                        remembersMembers: web != nil
                    )
                )
                // A failure keeps the complete archive, including in the iPhone Inbox.
                for name in budget.leftOutNames ?? [] {
                    found.failures.append(ZipImportFailure(fileName: name, message: ArchiveStandInWording.unusableName))
                }
                return .found(found, in: directory.archiveDirectory)
            } catch is ImportCancelled {
                // The reader's choice, not a failure: nothing is logged as one.
                return .cancelled
            }
        }

        let result: ZipImportResult
        switch search {
        case .cancelled:
            result = ZipImportResult(books: [], failures: [], cancellation: .whileExtracting)
        case .found(let candidates, let root):
            // A reload imports just the requested book, never a namesake,
            // a package with its own ID and notes, or a whole second batch.
            // Compare only with paths found by the ordinary, bounded search.
            if let web, let wanted = web.source.archiveMember {
                let matches = candidates.books.filter { candidates.member($0, in: root) == wanted }
                guard matches.count == 1, let file = matches.first, !isTMBPackageFolder(file) else {
                    throw LibraryEditFailure(message: WebSourceWording.missingArchiveBook)
                }
                if isCancelled() { throw ImportCancelled() }
                let checksum = try? importHash(of: file)
                let origin = try ArchiveCompanions.origin(for: file, web: web, checksum: checksum)
                let copy = try importFileWithReport(from: file, checksum: checksum, toFolder: folderPath, web: origin)
                return ZipImportResult(books: [copy.book], failures: [])
            }
            // A private home takes one book, and which of several is not for the import to say.
            if ImportRun.home != .shared, candidates.books.count > 1 {
                throw SeveralBooksFound(names: candidates.books.map(\.lastPathComponent))
            }
            let imported = importSupportedFiles(
                candidates.books,
                // An archive without any book stays anyway, and its alert says what it holds.
                companionFiles: candidates.books.isEmpty ? [] : candidates.companions,
                toFolder: folderPath,
                existingHashes: existingHashes,
                existingBookIDs: existingBookIDs,
                match: match,
                progress: progress,
                isCancelled: isCancelled,
                importer: { file, folder, hash, observer in
                    let origin = try web?.inArchive(at: candidates.member(file, in: root))
                    return try importFileWithReport(
                        from: file, checksum: hash, toFolder: folder, observer: observer,
                        web: origin.map { try ArchiveCompanions.origin(for: file, web: $0, checksum: hash) }
                    )
                }
            )
            result = batchResult(imported, of: candidates)
        }
        if let cancellation = result.cancellation {
            ImportCancellation.log(shown.lastPathComponent, stopped: cancellation.logDetail)
        }
        DiagnosticLog.event(.import, result.logLine(archiveName: shown.lastPathComponent))
        return result
    }

    /// What a batch came to: what its books' imports did, with what the
    /// search for them found it could not search and passed over. An archive
    /// inside that could not be searched is a failure too, so the original,
    /// the only complete copy of its books, is kept.
    static func batchResult(_ imported: ZipImportResult, of candidates: ImportCandidates) -> ZipImportResult {
        ZipImportResult(
            books: imported.books,
            failures: candidates.failures + imported.failures,
            notices: imported.notices,
            lacksSound: imported.lacksSound,
            incompleteBooks: imported.incompleteBooks,
            cancellation: imported.cancellation,
            skippedDuplicates: imported.skippedDuplicates,
            skippedLibraryHashes: imported.skippedLibraryHashes,
            skippedBookIDs: imported.skippedBookIDs,
            skippedUnproven: imported.skippedUnproven,
            nonBookFiles: candidates.nonBookFiles,
            tookOnlyPartOfABook: imported.tookOnlyPartOfABook,
            lockedBookIDs: imported.lockedBookIDs,
            publications: imported.publications
        )
    }

    /// What extracting a ZIP batch's archives came to: the books found, or a
    /// stop because the reader cancelled.
    private enum ArchiveSearch {
        case found(ImportCandidates, in: URL)
        case cancelled
    }

    /// The books in `directory`, an extracted archive, each listed once and
    /// in path order, for a batch import to import one by one (TODO I02),
    /// with the archives inside it that could not be searched (TODO I05):
    ///
    /// - A DAISY book kept as loose files in a folder of its own is one
    ///   book, listed as that folder, and none of the files inside counts
    ///   on its own. A folder with several books' package files lists each
    ///   package file instead, since it names no one book. Another book in
    ///   the folder is named among the failures, which keeps the archive
    ///   (`leftBeside(_:in:named:)`, B261).
    /// - An archive whose own top level holds a DAISY book is that book.
    /// - A folder that is a Rich Text with Attachments document (an .rtfd,
    ///   a package the Finder shows as one file) is one book, listed as
    ///   that folder. Its files (the TXT.rtf and the attachments) are never
    ///   books or files passed over.
    /// - A TextMouth package (a .tmb folder, `isTMBPackageFolder(_:)`) is
    ///   one book, listed as that folder, which the batch imports as a
    ///   package with its record. Its files (the book's own file, its text
    ///   cache, its record, its tracks, a DAISY book inside it) are never
    ///   books or files passed over.
    /// - A DAISY ZIP inside is one book. Any other archive inside is
    ///   unpacked through `nested`, within the batch's budget, and searched
    ///   the same way; one that cannot be unpacked, or lies deeper than the
    ///   batch unpacks (an archive can hold itself), is listed among the
    ///   failures instead of being passed over in silence.
    /// - Any other file in a format TextMouth reads is a book. Hidden files
    ///   and the `__MACOSX` folder macOS adds to archives are passed over:
    ///   they hold copies of the archive's files that are not books.
    /// - Every other file is counted by its extension among the files
    ///   passed over, which the end of a batch that found no book names.
    /// - Throws: `ArchiveBudgetError` when the batch's budget refuses an
    ///   archive inside, and `ImportCancelled` when the reader cancels while
    ///   one is unpacked.
    static func importCandidates(in directory: URL, unpacking nested: NestedArchiveUnpacking) throws -> ImportCandidates {
        let topLevelBooks = DAISYParser.packageEntryPoints(in: directory)
        guard topLevelBooks.isEmpty else {
            return ImportCandidates(books: topLevelBooks, failures: try leftBeside(topLevelBooks, in: directory, named: topLevelBooks[0].lastPathComponent))
        }
        guard let entries = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return ImportCandidates() }

        var found = ImportCandidates()
        var extras: [URL] = []
        for case let url as URL in entries {
            if FolderContents.isFolder(url) {
                if entries.skipFinderMetadataFolder(url, isDirectory: true) { continue }
                // An RTFD is a folder that stands for one document, and a
                // TextMouth package a folder holding one book with its
                // record: each is the book, never what is inside it (an
                // RTFD's TXT.rtf and attachments; a package's book file,
                // text cache, and tracks).
                // A Pages, Keynote, or Numbers package is one document too:
                // its import says why a folder of one is not read, where
                // walking into it would only list its object files.
                let format = BookFormat.detect(from: url)
                if format == .rtfd || format?.isIWork == true || isTMBPackageFolder(url) {
                    entries.skipDescendants()
                    found.books.append(url)
                    continue
                }
                // A mailbox that Mail exported is one book too (FMT45). The
                // walk goes on into it, for a mailbox kept inside another.
                if EmailMailbox.exportedFile(in: url) != nil {
                    found.books.append(url)
                    continue
                }
                let packageFiles = DAISYParser.packageEntryPoints(in: url)
                guard !packageFiles.isEmpty else { continue }
                entries.skipDescendants()
                found.books += packageFiles.count == 1 ? [url] : packageFiles
                found.failures += try leftBeside(packageFiles, in: url, named: url.lastPathComponent)
            } else if EmailMailbox.isPartOfExportedMailbox(url) {
                // Its mailbox, a folder, is the book.
                continue
            } else if ArchiveInspection.isArchiveOrCompressedFile(named: url.lastPathComponent) {
                if DAISYParser.isDAISYZip(url: url) {
                    found.books.append(url)
                } else {
                    found += try nested.candidates(inArchive: url, inside: directory)
                }
            } else if BookFormat.detectBookAmongOtherFiles(from: url) != nil {
                // A picture among an archive's files is a cover or artwork,
                // passed over with the files that are no book (FMT34).
                found.books.append(url)
            } else {
                found.nonBookFiles.add(url)
                extras.append(url)
            }
        }
        settle(&found, extras: extras)
        return found
    }

    /// What every search for a batch's books does last: pairs each audio file
    /// with its transcript, notes the companions among `extras`, the files
    /// that are no book, and puts the books and failures in path order.
    static func settle(_ found: inout ImportCandidates, extras: [URL]) {
        // A mixed ZIP is imported file by file. Each audio file will find
        // its own transcript, exactly as when both were picked together.
        let sources = TranscriptPairing.bookSources(found.books)
        // Include every caption removed from the book list, even one the
        // pairing lookup missed on a case-sensitive volume. A standalone
        // caption remains a book. Nested batches already listed their own.
        if sources.books.count != found.books.count {
            let standalone = Set(sources.books)
            found.companions += found.books.filter { !standalone.contains($0) }
        }
        found.books = sources.books
        found.companions += ArchiveCompanions.recognized(among: extras, beside: found.books)
        found.books.sortStably { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        found.failures.sortStably { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending }
    }

    /// Whether the item at `url` is a TextMouth package: a folder named
    /// .tmb, in any capitals. A ZIP batch lists one as a single book
    /// (`importCandidates(in:unpacking:)`) and imports it as a package, with
    /// its record (`importSupportedFiles`). A plain file with that name is
    /// not one.
    static func isTMBPackageFolder(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "tmb" && FolderContents.isFolder(url)
    }

    /// `PackageFileNames.liesInTMBPackage(_:)`.
    static func liesInTMBPackage(_ path: String) -> Bool {
        PackageFileNames.liesInTMBPackage(path)
    }

    /// The bytes a ZIP batch's book is timed by, which the estimate of the
    /// time left weighs it by (`TimeLeftEstimate`, FR10): the size of a text
    /// book's file (EPUB, PDF, Word, plain text, Markdown, or HTML), whose
    /// text is read whole as it imports. Nil for an audiobook's file, whose
    /// import reads its chapters rather than its every byte, so its size says
    /// little of its time; for a DAISY book's package file, folder, or ZIP,
    /// which may hold its audio; and for a file whose size can't be read. A
    /// book without a size is counted at the average time of the books
    /// timed without one.
    static func timedSize(of book: URL) -> Int64? {
        // The file's own attributes first: a folder, or a ZIP, which in a
        // batch is a DAISY book's, is never opened to be sized.
        guard let values = try? book.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let size = values.fileSize, size > 0,
              !ArchiveInspection.isArchiveOrCompressedFile(named: book.lastPathComponent),
              !BardBraillePackage.isPackageName(book.lastPathComponent),
              let format = BookFormat.detect(from: book), format != .audio, format != .daisy else { return nil }
        return Int64(size)
    }

    /// Import files discovered in a folder or archive while retaining individual errors
    /// and the books imported without all they hold.
    /// Keep one generic batch loop separate from discovery. Each source
    /// supplies its own checksum and importer, and progress starts at one.
    ///
    /// A TextMouth package (`isTMBPackageFolder(_:)`) is identified once, by
    /// its record or its removal marker (`identifyTMBPackage(at:)`), whose
    /// checksum and book ID the duplicate check compares, and imported as a
    /// package opened from the Finder is (`importTMBPackage(_:alwaysCopies:observer:)`),
    /// never through `checksum` or `importer`: at the library's top level,
    /// whatever `folderPath` says, or, for a book whose package Remove from
    /// Library Only retained, by taking that one back where it is. A package
    /// that cannot be identified is listed among the failures.
    /// - Parameters:
    ///   - companionFiles: the files that the search of the archive found
    ///     to belong beside these books.
    ///   - sourceFolder: the chosen folder for a folder batch, nil for
    ///     files in an archive's private extraction.
    ///   - existingHashes: the checksums of the books the library holds; a
    ///     file known by one of them is skipped as a duplicate.
    ///   - existingBookIDs: the books the library lists; a package whose
    ///     record names one of them, or a book this batch imported, is
    ///     skipped as a duplicate, so no two rows ever share an ID.
    ///   - match: what the library's books hold of one of `existingHashes`,
    ///     asked before a file is skipped for it, since a row can have
    ///     another file's checksum (`LibraryViewModel.lookForFile(withChecksum:)`,
    ///     B254). A file that no book has after all is imported.
    ///   - progress: told first the size each file is timed by
    ///     (`ZipImportProgress.foundBooks`), then, for each file, that it
    ///     begins by reading the file, or a package by checking it
    ///     (`ZipImportProgress.importingBook`), each step its import then
    ///     begins on its package, and the files done of the total once it is
    ///     imported, fails, or is skipped as a duplicate (FR10).
    ///   - isCancelled: asked before each file. Once it says to stop, the
    ///     files not yet imported are left alone, the books already imported
    ///     are kept, and the result says after how many of how many files
    ///     the batch stopped (TODO I05).
    ///   - isDataless: whether a file is only in the cloud, so that reading
    ///     its checksum brings it here (`OriginalFileStamp.taken`); tests
    ///     stand in for it.
    ///   - checksum: reads the checksum a file is known by, which the
    ///     duplicate check compares (`importHash(of:)`); tests count its
    ///     reads.
    ///   - importer: imports one file into a library folder, given the
    ///     checksum the duplicate check read, nil when it could not, so the
    ///     file's bytes are read once for it, and telling the observer it is
    ///     given as each step on the book's package begins.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    static func importSupportedFiles(
        _ supportedFiles: some Collection<URL>,
        companionFiles: [URL] = [],
        sourceFolder: FolderSource? = nil,
        toFolder folderPath: String,
        existingHashes: Set<String> = [],
        existingBookIDs: Set<UUID> = [],
        match: (String) -> LibraryChecksumMatch = { _ in .held },
        progress: ((ZipImportProgress) -> Void)? = nil,
        isCancelled: ImportCancellationCheck = { false },
        isDataless: (URL) -> Bool = { _ in false },
        checksum: (URL) throws -> String = { try importHash(of: $0) },
        importer: (URL, String, String?, ImportStepObserver?) throws -> ImportedBook = { url, folder, known, observer in
            try importFileWithReport(from: url, checksum: known, toFolder: folder, observer: observer)
        }
    ) -> ZipImportResult {
        let total = supportedFiles.count
        var books: [Book] = []
        var publications: [UUID: ZipImportResult.Publication] = [:]
        var failures: [ZipImportFailure] = []
        var incompleteBooks: [ZipImportFailure] = []
        var notices: [ImportedBookNotice] = []
        var lacksSound = false
        // A book's checksum covers none of the files beside it. Only a
        // successful import can account for a shared companion (B284).
        var skippedDuplicates = 0
        var skippedLibraryHashes: Set<String> = []
        var companions = ArchiveCompanions(files: companionFiles)
        // Keep the ID for insertion and Inbox cleanup. Only a recording's
        // transcript needs its whole row, also for repeats within the batch.
        var skippedBookIDs: [String: UUID] = [:]
        var verifiedAudio: [String: Book] = [:]
        // Whether one of them may not be in the library after all (B254).
        var skippedUnproven = false
        var tookOnlyPartOfABook = false
        var lockedBookIDs: Set<UUID> = []
        // Track hashes from this batch to avoid creating duplicate .tmbs
        // when the same file appears multiple times in a single zip
        var seenHashes = existingHashes
        // Those that only the library's rows vouch for so far (B254).
        var unprovenHashes = existingHashes
        // The books listed or imported so far, by ID, so that a package
        // naming one of them never becomes a second row of it.
        var seenBookIDs = existingBookIDs

        /// Name loose books even when the book beside them was skipped
        /// as a duplicate. They are still only in the original archive.
        func noteBooksLeftOut(_ leftovers: ArchiveLeftovers?, in file: URL) {
            guard let leftovers, !leftovers.otherBooks.isEmpty else { return }
            failures.append(ZipImportFailure(
                fileName: file.lastPathComponent, message: ArchiveLeftoversWording.notImported(leftovers.otherBooks)
            ))
        }

        /// Report every skipped companion before the extraction is removed,
        /// even when cancellation stopped the batch at a later book.
        func result(cancellation: ZipImportCancellation? = nil) -> ZipImportResult {
            ZipImportResult(
                books: books,
                failures: failures + companions.leftOut,
                notices: notices,
                lacksSound: lacksSound,
                incompleteBooks: incompleteBooks,
                cancellation: cancellation,
                skippedDuplicates: skippedDuplicates,
                skippedLibraryHashes: skippedLibraryHashes,
                skippedBookIDs: skippedBookIDs,
                skippedUnproven: skippedUnproven,
                tookOnlyPartOfABook: tookOnlyPartOfABook,
                lockedBookIDs: lockedBookIDs,
                publications: publications
            )
        }

        // The size each book is timed by, which the estimate of the time
        // left weighs it by, read once for those who listen (FR10).
        if let progress {
            progress(.foundBooks(sizes: supportedFiles.map(timedSize(of:))))
        }

        // Second pass: import each file, skipping duplicates
        for (index, fileURL) in supportedFiles.enumerated() {
            // A cancelled batch stops before its next book. Each book is
            // published or discarded by its own import, so nothing is staged.
            if isCancelled() {
                return result(cancellation: .afterBooks(completed: index, total: total))
            }

            // Tells the overlay that this book, numbered from 1, began
            // `step` (FR10).
            let number = index + 1
            let beganStep = { (step: ImportStep) in
                progress?(.importingBook(number: number, total: total, book: fileURL.lastPathComponent, step: step))
            }

            // A TextMouth package is identified once, by its record or its
            // removal marker, which gives the checksum and the book the
            // duplicate check compares; its import takes the package so
            // identified. Any other book's hash is computed before creating
            // its .tmb to avoid orphaning on duplicate; a DAISY book in a
            // folder has its package's. The import is given it, so the
            // book's bytes are read once for it.
            let package: Result<TMBImportSource, Error>?
            let hash: String?
            let sourceBeforeHash: OriginalFileStamp?
            let isPackage = isTMBPackageFolder(fileURL)
            beganStep(isPackage ? .checkingPackage : .readingSource)
            // Keep the books already published and leave the contents of
            // a replacement folder alone, even at the very same names.
            if let sourceFolder, !sourceFolder.isCurrent {
                failures.append(ZipImportFailure(
                    fileName: sourceFolder.url.lastPathComponent, message: ImportFailure.reason(for: OriginalFileChanged())
                ))
                return result()
            }
            if isPackage {
                sourceBeforeHash = nil
                package = Result { try identifyTMBPackage(at: fileURL) }
                hash = try? package?.get().md5Hash
            } else {
                package = nil
                let read = OriginalFileStamp.taken(of: fileURL, isDataless: isDataless) { try? checksum(fileURL) }
                sourceBeforeHash = read.stamp
                hash = read.value
            }
            var isKnownChecksum = hash.map { seenHashes.contains($0) } ?? false
            let isListedBook = (try? package?.get().bookID).map { seenBookIDs.contains($0) } ?? false
            if let hash, unprovenHashes.remove(hash) != nil {
                switch match(hash) {
                case .held: break
                case .verified(let book):
                    skippedBookIDs[hash] = book.id
                    if book.format.isAudio { verifiedAudio[hash] = book }
                case .unproven: skippedUnproven = true
                case .none:
                    seenHashes.remove(hash)
                    isKnownChecksum = false
                }
                if isKnownChecksum { skippedLibraryHashes.insert(hash) }
            }
            if isKnownChecksum || isListedBook {
                skippedDuplicates += 1
                companions.note(beside: fileURL, cameIn: false, copy: hash.flatMap { verifiedAudio[$0] })
                // A TextMouth package can have places and notes of its own.
                // A loose DAISY or BARD book's checksum covers the entry
                // file and the other files' names and sizes, not their
                // contents. The same applies to a BARD ZIP, which may also
                // hold a separate book beside the volumes (B261).
                if package != nil || DAISYParser.isPackageEntryFile(fileURL)
                    || (FolderContents.isFolder(fileURL) && DAISYParser.isDAISYDirectory(url: fileURL)) {
                    skippedUnproven = true
                } else if fileURL.pathExtension.lowercased() == "zip", BardBraillePackage.isPackageZip(url: fileURL) {
                    skippedUnproven = true
                    if let bard = try? BardBraillePackage.open(at: fileURL) {
                        let left = bardArchiveLeftovers(of: bard, archiveName: fileURL.lastPathComponent)
                        noteBooksLeftOut(left, in: fileURL)
                    }
                }
                progress?(.importing(done: number, total: total, skippedDuplicate: true))
                continue
            }

            do {
                // Each step the import begins on the book's package is told
                // as it begins.
                var publication: ZipImportResult.Publication?
                let observer: ImportStepObserver = { step, directory in
                    beganStep(step)
                    // A changed file would take its predecessor's checksum
                    // and hide a later copy of that book as a duplicate.
                    if step == .copying || step == .publishing {
                        guard sourceFolder?.isCurrent != false else { throw OriginalFileChanged() }
                        try sourceBeforeHash?.checkUnchanged(at: fileURL)
                    }
                    // Record only this archive's copies, before the directory
                    // is renamed and visible to another program.
                    if step == .publishing, let identity = FileIdentity(of: directory),
                       let files = packageItems(in: directory) {
                        publication = (identity, files)
                    }
                }
                let imported: ImportedBook
                if let package {
                    // A package that could not be identified throws here,
                    // and is listed among the failures by its name.
                    imported = try importTMBPackage(try package.get(), observer: observer)
                } else {
                    imported = try importer(fileURL, folderPath, hash, observer)
                }
                seenHashes.insert(imported.book.md5Hash)
                seenBookIDs.insert(imported.book.id)
                books.append(imported.book)
                if !imported.packageIsOwnCopy, let identity = imported.packageIdentity {
                    publication = (identity, nil)
                }
                publications[imported.book.id] = publication
                if imported.isLocked { lockedBookIDs.insert(imported.book.id) }
                companions.note(beside: fileURL, cameIn: true)
                // A second folder can hold the same recording and captions.
                if imported.book.format.isAudio {
                    verifiedAudio[imported.book.md5Hash] = imported.book
                }
                if imported.tookOnlyPartOfOriginal { tookOnlyPartOfABook = true }
                noteBooksLeftOut(imported.archiveLeftovers, in: fileURL)
                if !imported.report.isComplete {
                    incompleteBooks.append(
                        ZipImportFailure(
                            fileName: fileURL.lastPathComponent,
                            message: imported.report.message,
                            missing: ZipImportFailure.Missing(imported.report)
                        )
                    )
                }
                if let text = imported.notice {
                    notices.append(
                        ImportedBookNotice(
                            bookID: imported.book.id, name: fileURL.lastPathComponent, title: imported.book.title, text: text
                        )
                    )
                }
                lacksSound = lacksSound || imported.lacksSound || imported.leftOutCompanion
            } catch is ImportCancelled {
                // The reader cancelled while this book converted: the batch stops here as it does between
                // books, and this book, staged and removed, is no failure.
                return result(cancellation: .afterBooks(completed: index, total: total))
            } catch {
                // The summary names the file, so the message is the reason
                // alone: the step that failed and why.
                failures.append(
                    ZipImportFailure(
                        fileName: fileURL.lastPathComponent,
                        message: ImportFailure.reason(for: error)
                    )
                )
            }
            progress?(.importing(done: number, total: total))
        }

        return result()
    }

    /// Delete a book's entire .tmb package.
    /// Respects the "Move to Trash" setting — uses Trash when enabled,
    /// permanent deletion otherwise.
    ///
    /// Earlier versions kept a folder from a CD, such as an RTFD document, as
    /// read-only as it was there, and nothing in it could be deleted (B340).
    /// - Parameters:
    ///   - movesToTrash: Where the package goes when the listener chose it
    ///     for this one removal, as `tmouth delete` does; no setting is read.
    ///   - trashItem: The Trash; a test gives its own.
    @MainActor
    static func deleteBookPackage(
        _ book: Book, movesToTrash: Bool = ConfigService.shared.config.moveToTrashInsteadOfDeleting,
        trashItem: (URL) throws -> Void = FileImportService.moveToTrash
    ) throws {
        let tmbDir = try managedPackageURLForDeletion(book)
        DatalessFiles.withoutDownloading { SavedFile.forAll(in: tmbDir, SavedFile.makeWritable) }
        try removeItemRespectingTrashSetting(at: tmbDir, movesToTrash: movesToTrash, trashItem: trashItem)
    }

    /// Whether `book` belongs to the listener's library and has a package name
    /// that is a single path component ending in ".tmb", in a library folder
    /// path without traversal (`BookFolder.isValidLibraryPath(_:)`).
    ///
    /// A row failing it must never have its package deleted or moved: a
    /// missing package name (a row without that key reads as "") makes the
    /// "package" the row's whole folder, and a folder path holding ".." can
    /// make it every folder of the library, or the data directory itself.
    /// The deletion guard (`managedPackageURLForDeletion(_:libraryDirectory:)`)
    /// and the first launch's move of downloads into their feeds' folders
    /// (FR11, `LibraryViewModel.downloadsToMoveIntoTheirFeeds(records:)`)
    /// both refuse such a row.
    static func namesManagedPackage(_ book: Book) -> Bool {
        book.belongsToSharedLibrary && isManagedPackageName(book.tmbDirectoryName) && BookFolder.isValidLibraryPath(book.folderPath)
    }

    /// Whether `name` names a package as the library manages one, by its
    /// spelling alone: a single path component, not empty, ending in
    /// ".tmb", so it can never name the folder it is in, or one above it.
    /// A library book's package (`namesManagedPackage(_:)`) and a feed
    /// item's (`FeedItemPackage.isPackageName(_:)`) are both named so.
    static func isManagedPackageName(_ name: String) -> Bool {
        !name.isEmpty
            && (name as NSString).lastPathComponent == name
            && name.lowercased().hasSuffix(".tmb")
    }

    /// Whether the item at `url` is a symbolic link, which a deletion must
    /// never take for the package it points to: a link in a library folder,
    /// or in a feed's, could lead to another book's package, or anywhere.
    /// An item whose metadata cannot be read counts as none.
    static func isSymbolicLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
    }

    /// Validate the deletion target independently of filesystem mutation. A
    /// missing legacy package name otherwise resolves to the entire folder.
    /// Resolve symlinks as well as dot components before checking containment.
    static func managedPackageURLForDeletion(
        _ book: Book,
        libraryDirectory: URL = TextMouthPaths.libraryDir
    ) throws -> URL {
        let name = book.tmbDirectoryName
        guard namesManagedPackage(book) else {
            throw FileImportError.importFailed(
                // Translators: Book-delete error, after "Import failed: ". Match removal choice "Remove it from the library only".
                InterfaceText.line("fileImportService.bookNoValid", "This book has no valid managed package. Remove it from the library only, or repair its storage before deleting it.")
            )
        }
        /// `url` without links. Foundation leaves them in a path whose end is
        /// missing, so a book whose files were gone could not be deleted from
        /// a library behind a link.
        func real(_ url: URL) -> URL { DataDirectoryLocation(url).real }
        let libraryRoot = real(libraryDirectory)
        let requestedPackage = libraryRoot.appendingPathComponent(book.folderPath, isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
            .standardizedFileURL
        // Deleting a package alias must not delete the other book it points
        // to, even when both happen to live inside the managed library.
        guard !isSymbolicLink(requestedPackage) else {
            // Translators: Book-delete error, after "Import failed: ".
            throw FileImportError.importFailed(InterfaceText.line("fileImportService.symbolicLinkCannot", "A symbolic link cannot be deleted as a managed book package."))
        }
        let package = real(requestedPackage)
        guard package.path.hasPrefix(libraryRoot.path + "/"),
              !book.filePath.isEmpty,
              real(URL(fileURLWithPath: book.filePath)).path.hasPrefix(package.path + "/") else {
            // Translators: Book-delete error, after "Import failed: ".
            throw FileImportError.importFailed(InterfaceText.line("fileImportService.bookPackageContent", "The book's package and content paths do not match a managed library location."))
        }
        return package
    }

    /// Moves the item at `url` to the Trash, whatever the Trash setting says:
    /// the removal for what no one chose to delete (a duplicate's new copy
    /// whose question was never answered), and the default of
    /// `removeItemRespectingTrashSetting`.
    static func moveToTrash(_ url: URL) throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    /// Remove an item from disk, using Trash if the setting is enabled.
    /// A Trash failure is surfaced to the caller and never converted into an
    /// unconfirmed permanent deletion. So is one for an item that can't be
    /// looked for now: only an item certainly gone needs no removal (B253).
    /// - Parameter movesToTrash: The setting, unless the caller was told.
    @MainActor
    static func removeItemRespectingTrashSetting(
        at url: URL,
        movesToTrash: Bool = ConfigService.shared.config.moveToTrashInsteadOfDeleting,
        trashItem: (URL) throws -> Void = FileImportService.moveToTrash,
        removeItem: (URL) throws -> Void = { item in
            try FileManager.default.removeItem(at: item)
        }
    ) throws {
        guard !MaintenanceFileAccess.live.isGone(url) else { return }
        if movesToTrash {
            try trashItem(url)
        } else {
            try removeItem(url)
        }
    }

    /// Whether `url` names a TextMouth book package: its extension is .tmb,
    /// in any case. Open Book… and Finder open such a package as the book
    /// it holds rather than import it as a file
    /// (`LibraryViewModel.openTMBPackage(from:)`), and no import's original
    /// that lies inside one is ever deleted (`reasonToKeepOriginal(at:)`).
    static func isBookPackage(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "tmb"
    }

    /// Why the item at `url`, an import's original, is never deleted, in the
    /// words of the log line that says so; nil when it may be deleted.
    ///
    /// - A folder, or a symbolic link to one: a folder import (a DAISY book
    ///   kept as loose files, a folder of audio tracks) leaves files the
    ///   import did not copy in it, such as a cover, lyrics, or other books.
    /// - A file inside a book package: a book's own file, or a track of its
    ///   audio, opened from inside the package in Finder (Show Package
    ///   Contents), which its deletion would take from that book.
    /// - A file inside `dataDirectory`, the data directory, which holds the
    ///   library and everything else TextMouth keeps.
    ///
    /// Where the item lies is read with symbolic links resolved, on the item
    /// and on the data directory alike (`lies(_:inside:)`), so neither a
    /// link nor a folder whose name merely begins like the data
    /// directory's (Library2 beside Library) can mislead it.
    static func reasonToKeepOriginal(at url: URL, dataDirectory: URL = TextMouthPaths.root) -> String? {
        if url.isFolder {
            return "is a folder, which an import never deletes" // l10n: no (debug log)
        }
        let item = url.resolvingSymlinksInPath()
        // The names of the folders that hold the item, its own name left
        // out: a package is known by its name alone, as Open Book… and
        // Finder know it.
        let folderNames = item.pathComponents.dropLast()
        if folderNames.contains(where: { isBookPackage(URL(fileURLWithPath: $0, isDirectory: true)) }) {
            return "is inside a book package, whose files an import never deletes" // l10n: no (debug log)
        }
        if lies(item, inside: dataDirectory.resolvingSymlinksInPath()) {
            return "is inside the data directory, whose files an import never deletes" // l10n: no (debug log)
        }
        return nil
    }

    /// Import Folder leaves the chosen folder alone. A library on the same
    /// disk can be in it, even through a link to an existing library folder,
    /// and so can a private book's home.
    static func requireSeparateDestination(for chosen: URL, toFolder path: String) throws {
        let library = ImportRun.home.directory ?? TextMouthPaths.libraryDir
        let destination = path.isEmpty ? library : library.appendingPathComponent(path, isDirectory: true)
        // Resolve the nearest existing parent, since the import may still
        // have to make the last few folders.
        var parent = destination
        while parent.pathComponents.count > 1 && !parent.isFolder { parent.deleteLastPathComponent() }
        let resolved = parent.resolvingSymlinksInPath()
        if let source = FileIdentity(of: chosen),
           source == FileIdentity(of: resolved) || lies(resolved, inside: chosen.resolvingSymlinksInPath()) {
            throw FolderOperationConflict.destinationInsideFolder(folderPath: chosen.path, destinationPath: destination.path)
        }
    }

    /// Whether `item` lies inside `folder`, somewhere below it, compared path
    /// component by path component, so a folder whose name merely begins
    /// with `folder`'s (Library2 beside Library) is not taken for it, and
    /// without regard to case, as the Mac's volumes compare names: on a
    /// volume that tells case apart, the worst a mismatch can do is keep a
    /// file. Neither path is resolved here.
    private static func lies(_ item: URL, inside folder: URL) -> Bool {
        let itemPath = item.pathComponents.map { $0.lowercased() }
        let folderPath = folder.pathComponents.map { $0.lowercased() }
        return itemPath.count > folderPath.count && itemPath.starts(with: folderPath)
    }

    /// Delete the original source file after import (if the user chose that
    /// option), to the Trash or permanently as "Move to Trash instead of
    /// deleting" chooses, like every other deletion. Throws when the file
    /// could not be removed, so the caller can say so (TODO S09); a file
    /// that is already gone counts as removed.
    ///
    /// Some originals are never deleted, whatever the caller decided
    /// (`reasonToKeepOriginal(at:)`): a folder, which a folder import
    /// leaves holding files it did not copy, and any file inside a book
    /// package or inside the data directory, which belongs to a book or to
    /// TextMouth. The library already never offers the deletion of a
    /// folder (`ImportedBook.mayDeleteOriginal`); this refuses one too, so
    /// a caller that is ever given a folder (or a symbolic link to one)
    /// still cannot remove it. A refusal removes nothing, sends nothing to
    /// the Trash, and does not throw, since nothing failed: it writes one
    /// log line naming the item, never its path, and saying why.
    @MainActor
    static func deleteOriginalFile(at url: URL) throws {
        if let reason = reasonToKeepOriginal(at: url) {
            DiagnosticLog.event(.import, "ORIGINAL_KEPT: \(url.lastPathComponent): \(reason)")
            return
        }
        try removeItemRespectingTrashSetting(at: url)
    }

    /// Import a DAISY audio ZIP as a multi-chapter audio book, staged like
    /// every import: the audio is converted into a hidden package and read
    /// as the reader will, and the package is published only once its
    /// bookInfo.json is on disk. The recording can bring its timed words
    /// with it. Keep the archive for any other text or books it holds
    /// (`ImportedBook.tookOnlyPartOfOriginal`).
    ///
    /// The archive is admitted to a budget (`ArchiveLimits`, TODO I05) before
    /// any audio is converted, and every file the converter reads is held to
    /// the size the archive records for it. An audio file that is damaged (B86)
    /// or that the archive lacks (B189) refuses the book, naming the file.
    /// - Parameter observer: told as each step on the staged package begins.
    /// - Throws: an `ImportFailure` naming the archive and the step that
    ///   failed; whatever was staged is removed first.
    static func importDAISYAudioZipWithReport(
        from zipURL: URL,
        toFolder folderPath: String = "",
        observer: ImportStepObserver? = nil
    ) throws -> ImportedBook {
        try importDAISYAudioZipWithReport(from: zipURL, standingInFor: nil, toFolder: folderPath, observer: observer)
    }

    /// Imports the DAISY archive at `zipURL` as
    /// `importDAISYAudioZipWithReport(from:toFolder:observer:)` does.
    /// - Parameter original: the file the reader chose, when the file given is a
    ///   ZIP archive made to stand in for it (a RAR archive's, `ArchiveStandIn`,
    ///   FMT58): the messages and the book's source name it.
    /// - Parameter chapterNames: what hears the audio of the chapters the
    ///   book names only with numbers, to name them (FMT63, `ChapterNaming`);
    ///   nil, as in every import but the library's own of an archive, names
    ///   none.
    static func importDAISYAudioZipWithReport(
        from zipURL: URL,
        standingInFor original: URL?,
        toFolder folderPath: String = "",
        observer: ImportStepObserver? = nil,
        chapterNames: (any ChapterNameTranscriber)? = nil,
        web: WebImportOrigin? = nil
    ) throws -> ImportedBook {
        // The archive as the reader knows it (FMT58).
        let shown = original ?? zipURL
        return try importTalkingBook(shown: shown, toFolder: folderPath, observer: observer, chapterNames: chapterNames, web: web) {
            let hash = try md5Hash(of: zipURL)
            let archive = try ArchiveExtractor.open(zipURL)
            let provider = try ArchiveFileProvider(wholeArchive: archive, holdingToDeclaredSizes: true)
            // Keep the same checked listing for the names, budget, audio
            // and leftovers. Only conversion is held to the sizes budgeted.
            let source = provider.outsideBudget
            return TalkingBookContent(
                md5Hash: hash, provider: provider, listing: source, metadataURL: zipURL, fallbackTitle: nil,
                makeRoom: { try ArchiveBudget().admit(provider.inspection, extractingInto: $0) },
                leftovers: { daisyArchiveLeftovers(of: source, archiveName: shown.lastPathComponent) }
            )
        }
    }

    /// Imports the talking book kept in a folder that `inventory` lists
    /// (FR79), as its ZIP imports: the same conversion of its audio, with its
    /// names, headings, and pages. It is known by the inventory's checksum, as
    /// the folder is however it is imported, and only the book's own files
    /// are read. The folder is never changed or offered for deletion.
    static func importTalkingBookFolder(
        _ inventory: DAISYPackageInventory,
        at folder: URL,
        toFolder folderPath: String = "",
        observer: ImportStepObserver? = nil,
        chapterNames: (any ChapterNameTranscriber)? = nil
    ) throws -> ImportedBook {
        var imported = try importTalkingBook(
            shown: folder, toFolder: folderPath, observer: observer, chapterNames: chapterNames, web: nil
        ) {
            let provider = ListedFileProvider(inventory: inventory)
            return TalkingBookContent(
                md5Hash: try inventory.contentHash(), provider: provider, listing: provider,
                metadataURL: inventory.entryURL, fallbackTitle: inventory.untitledName,
                makeRoom: { directory in
                    let bytes = inventory.files.reduce(Int64(0)) { $0.clampedPlus(Int64($1.size)) }
                    try requireRoom(forWriting: bytes, onVolumeOf: directory)
                },
                leftovers: { nil }
            )
        }
        imported.isFromFolder = true
        return imported
    }

    /// Where a talking book's files are read from: an archive or a folder.
    private struct TalkingBookContent {
        /// The checksum the book is known by.
        let md5Hash: String
        /// The files the audio is converted from.
        let provider: DAISYFileProvider
        /// The files the book's names are read from.
        let listing: DAISYFileProvider
        /// The file or archive the metadata is read for.
        let metadataURL: URL
        /// The title when the book gives none.
        let fallbackTitle: String?
        /// Refuses a book there is no room to convert into the directory.
        let makeRoom: (URL) throws -> Void
        /// What the source holds besides the book; nil when nothing is told of it.
        let leftovers: () -> ArchiveLeftovers?
    }

    /// The steps of every talking book's import, from an archive or a folder.
    private static func importTalkingBook(
        shown: URL,
        toFolder folderPath: String,
        observer: ImportStepObserver?,
        chapterNames: (any ChapterNameTranscriber)?,
        web: WebImportOrigin?,
        content: () throws -> TalkingBookContent
    ) throws -> ImportedBook {
        try ImportRun.perform(importing: shown.lastPathComponent, observer: observer) { run in
            try run.begin(.readingSource)
            let content = try run.reading(shown, content)
            let hash = content.md5Hash
            let provider = content.provider
            let metadata = try ImportedFileMetadata.readForImport(
                from: content.metadataURL, format: .daisy, fallbackTitle: content.fallbackTitle, daisyProvider: content.listing
            )
            let (staging, bookID, dateAdded) = try beginStaging(
                &run, title: metadata.title, author: metadata.author, folderPath: folderPath
            )
            defer { staging.discard() }

            try run.begin(.convertingAudio, in: staging.directory)
            let audioDirectory = try makeAudioDirectory(in: staging)
            try content.makeRoom(audioDirectory)
            // DAISY 2.02 books are navigated by ncc.html, DAISY 3 by an OPF.
            let isDAISY202 = DAISYParser.nccPath(in: provider.listFiles()) != nil
            let conversion = try DAISYAudioConverter.convert(
                from: provider,
                version: isDAISY202 ? .daisy202 : .daisy3,
                toDirectory: audioDirectory
            )
            // Cancel pressed while the audio converted stops the import here;
            // one pressed during the naming that follows stops only that.
            try ImportCancellation.throwIfCancelled()
            // The recording goes without the sections of a SMIL file that the
            // book lacks. Add says so, and a reload keeps the earlier copy (B514).
            var recording = ExtractionReport()
            for file in conversion.missingFiles {
                let problem = DAISYParserError.malformedXML(file: file, reason: PackageDamage.missingFile)
                DAISYParser.logIncompleteContent(problem)
                recording.noteDocumentProblem(problem)
            }
            if web?.isReload == true { try recording.requireCompleteForReload() }
            try run.checkSources()
            let encoder = StoredJSON.encoder([.prettyPrinted, .sortedKeys])
            let manifestURL = audioDirectory.appendingPathComponent(AudioManifest.fileName)
            try encoder.encode(conversion.manifest).write(to: manifestURL)

            var staged = stagedAudioBook(
                id: bookID,
                metadata: metadata,
                audioDirectory: audioDirectory,
                md5Hash: hash,
                folderPath: folderPath,
                dateAdded: dateAdded,
                staging: staging,
                source: shown, web: web
            )
            // Audio the app converts (MP2, Ogg) is converted before the
            // naming, so its chapters are heard too. The publishing below
            // finds nothing left to convert.
            run.audioNotice = joinedNotices(run.audioNotice, try convertImportedAudio(
                of: &staged, in: staging, keepingOriginals: keepsOriginalsOfConvertedAudio(feedLink: nil), run: &run
            ))
            // The manifest as the conversion left it, naming the converted files.
            let chapterNaming = try nameChapters(
                manifestAt: manifestURL, language: conversion.language, audioDirectory: audioDirectory,
                by: chapterNames, run: &run, in: staging.directory
            )
            var importedTimedText = false
            var imported = try finishingImport(afterNaming: chapterNaming) {
                try publishReadableBook(staged, from: staging, run: &run, refusingIncomplete: web?.isReload == true, attachingTranscript: { book, index in
                    // A damaged optional transcript must not cost the listener
                    // an otherwise playable audio book. Cancel still wins.
                    importedTimedText = try ImportCancellation.attempt {
                        try NarrationTranscript.attach(conversion, to: book, index: index)
                    } ?? false
                })
            }
            // The transcript only holds words timed by the publisher. Text the package
            // leaves out, or other books the archive holds, stay in the
            // archive, which is then their only copy, so it is never
            // deleted. An audio-only talking book in an archive of its own
            // leaves nothing behind, so the preference stands.
            if var leftovers = content.leftovers() {
                leftovers.importedTimedText = importedTimedText
                imported.tookOnlyPartOfOriginal = !leftovers.isEmpty
                imported.archiveLeftovers = leftovers
            }
            if !recording.isComplete { imported.report = recording }
            imported.chapterNaming = chapterNaming
            imported.isFromWeb = web != nil
            return imported
        }
    }

    /// Bound the search for text and tracks in an untrusted archive.
    private static let leftoverScanLimit = 2_000

    /// Only the braille volumes selected by the BARD reader belong to
    /// this book. A loose DTBook or another volume can be a book of its own.
    private static func bardArchiveLeftovers(of book: BardBraillePackage, archiveName: String) -> ArchiveLeftovers {
        let paths = book.provider.listFiles().filter { !DAISYParser.isHiddenPackagePath($0) }
        let volumes = Set(book.volumePaths)
        let named = namedFiles(among: paths, provider: book.provider, takingOnlyAudio: false)
        let others = booksLeftOut(
            besideDAISYBook: book.entryPath, in: paths, xmlBooks: named.otherXML.union(named.dtBooks),
            isItsOwn: volumes.contains
        )
        return ArchiveLeftovers(archiveName: archiveName, otherBooks: others)
    }

    /// What the import of one DAISY book leaves in the archive that
    /// `provider` reads: whether the book has text the audio book lacks (a
    /// DTBook, or a text document a SMIL file points to, other than the
    /// navigation file, which a talking book's SMIL files point to for its
    /// headings), and what else TextMouth could import
    /// (`booksLeftOut`), wherever it lies
    /// (B261).
    ///
    /// With `takingOnlyAudio`, the book became the audio its SMIL files
    /// name, so any other readable file is left behind, a page of the book
    /// that no SMIL file names included. Without it the whole archive was
    /// copied into the book's package, and only files that are no part of a
    /// DAISY book count: no reader would ever open them there.
    ///
    /// Nothing is extracted: files are read as the parser reads them, within
    /// its bounds, and one that cannot be read may hold text.
    static func daisyArchiveLeftovers(
        of provider: DAISYFileProvider, archiveName: String, takingOnlyAudio: Bool = true
    ) -> ArchiveLeftovers {
        let paths = provider.listFiles().filter { !DAISYParser.isHiddenPackagePath($0) }
        // The importer takes the first navigation file the archive lists, or its first package file without one.
        let entry = DAISYParser.nccPath(in: paths)
            ?? paths.first { DAISYParser.isPackageEntryName(($0 as NSString).lastPathComponent) } ?? ""
        let homes = DAISYBookFolders(entry: entry, paths: paths)
        let named = namedFiles(
            among: paths.filter { homes.otherBook(holding: $0) == nil }, provider: provider, takingOnlyAudio: takingOnlyAudio
        )
        let unselected = DAISYParser.unselectedDTBooks(named.dtBooks, entry: entry, in: provider)
        let others = booksLeftOut(besideDAISYBook: entry, in: paths, xmlBooks: named.otherXML.union(unselected)) { path in
            if !takingOnlyAudio { return isDAISYBooksKind(of: path) }
            return named.text.contains(path.lowercased()) || (formatByName(of: path) == .audio && named.isTrack(path))
        }
        return ArchiveLeftovers(archiveName: archiveName, holdsText: named.holdsText, otherBooks: others)
    }

    /// The names of what lies among `paths` beside the book imported
    /// from there, and that TextMouth could import: other
    /// DAISY books, each by its folder and once, and files of a book format or
    /// archives that aren't the book's own by `isItsOwn`. The book is the
    /// DAISY book of the file `entry`, or an audiobook of the tracks when that
    /// is nil. Hidden files and pictures are no books (FMT34).
    private static func booksLeftOut(
        besideDAISYBook entry: String?, in paths: [String], under root: URL? = nil,
        xmlBooks: Set<String> = [], isItsOwn: (String) -> Bool
    ) -> [String] {
        /// Only extracted files have a path on disk. For members still in a
        /// ZIP, the archive's reader has already checked the XML roots.
        func isBook(_ path: String) -> Bool {
            // An audiobook of loose tracks keeps the entire extracted folder.
            // A DAISY or BARD conversion can leave a playlist behind.
            if entry != nil, M3UPlaylist.fileExtensions.contains((path as NSString).pathExtension.lowercased()) { return true }
            if let root { return BookFormat.detectBookAmongOtherFiles(from: root.appendingPathComponent(path)) != nil }
            return xmlBooks.contains(path) || formatByName(of: path)?.isBookAmongOtherFiles == true
        }

        let homes = DAISYBookFolders(entry: entry, paths: paths)
        var names: [String] = []
        var countedFolders = Set<String>()
        for path in paths where path != entry && !DAISYParser.isHiddenPackagePath(path) {
            let name = (path as NSString).lastPathComponent
            if let other = homes.otherBook(holding: path) {
                // Counted at the file that stands for it, whose name serves for a book without a folder of its own.
                let folder = (path as NSString).deletingLastPathComponent
                guard DAISYParser.isPackageEntryName(name), folder == other, countedFolders.insert(other).inserted else { continue }
                names.append(other.isEmpty ? name : (other as NSString).lastPathComponent)
            } else if DAISYParser.isPackageEntryName(name) {
                // A DAISY 2.02 book may have a DAISY 3 package too. Two package files are two books.
                let isSameBook = entry.map { DAISYParser.isNCCFileName(($0 as NSString).lastPathComponent) } == true
                if !isSameBook && !isItsOwn(path) { names.append(name) }
            } else if ArchiveInspection.isArchiveOrCompressedFile(named: name) || isBook(path), !isItsOwn(path) {
                names.append(name)
            }
        }
        return names.sortedStably { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Which DAISY book each file of a folder or an archive belongs to, when
    /// it holds several: the one in the nearest folder around the file.
    private struct DAISYBookFolders {
        /// The folder of the DAISY book that was imported, "" for the top level; nil when none was.
        private let imported: String?
        /// Every folder with a DAISY book, the deepest first.
        private let all: [String]

        /// The folders among `paths`, where `entry` stands for the imported book, if that is one of them.
        init(entry: String?, paths: [String]) {
            imported = entry.map { ($0 as NSString).deletingLastPathComponent }
            all = DAISYParser.packageFolders(inArchivePaths: paths).sortedStably { $0.count > $1.count }
        }

        /// The folder of the other DAISY book that `path` lies in; nil in the imported book's own and outside of all.
        func otherBook(holding path: String) -> String? {
            all.first { $0.isEmpty || path.hasPrefix($0 + "/") }.flatMap { $0 == imported ? nil : $0 }
        }
    }

    /// The format a file at `path` has by its name alone.
    private static func formatByName(of path: String) -> BookFormat? {
        BookFormat.format(forExtension: (path as NSString).pathExtension.lowercased())
    }

    /// Whether the file at `path` is of a kind that a DAISY book consists of,
    /// a web page or audio: for a book whose folder or archive was copied
    /// whole, where nothing says which files are its own.
    static func isDAISYBooksKind(of path: String) -> Bool {
        [.html, .audio].contains(formatByName(of: path))
    }

    /// The line of a batch that names what lies in `folder` beside its DAISY
    /// books, which `books` stand for, and that the batch passes over; none
    /// when there is nothing (B261). It keeps the archive, as any failure does.
    /// The batch's alert calls the place `name`.
    /// - Throws: `ImportCancelled` when the reader cancels.
    private static func leftBeside(_ books: [URL], in folder: URL, named name: String) throws -> [ZipImportFailure] {
        // A book whose files can't be found fails to import, which keeps the archive and is said then.
        guard let inventories = try ImportCancellation.attempt({ try books.map(DAISYPackageInventory.make(for:)) }),
              let entry = inventories.first?.entryPath else { return [] }
        let message: String
        do {
            // A book whose references can't be followed is copied with its whole folder.
            let isCopiedWhole = inventories.contains { $0.wholeFolderReason != nil }
            let own = Set(inventories.flatMap { $0.wholeFolderReason == nil ? $0.paths : [$0.entryPath] }.map { $0.lowercased() })
            let names = booksLeftOut(besideDAISYBook: entry, in: try FolderContents.allRegularFilePaths(in: folder), under: folder) { path in
                own.contains(path.lowercased()) || (isCopiedWhole && isDAISYBooksKind(of: path))
            }
            guard !names.isEmpty else { return [] }
            message = ArchiveLeftoversWording.notImported(names)
        } catch {
            message = ImportFailure.reason(for: error)
        }
        return [ZipImportFailure(fileName: name, message: message)]
    }

    /// What a DAISY book's files say of its text and its tracks.
    private struct DAISYNamedFiles {
        /// DTBook files in the order in which the reader finds them.
        var dtBooks: [String] = []
        /// Loose XML books to name separately, in the archive's spelling.
        var otherXML = Set<String>()
        /// Whether the book has text outside its navigation.
        var holdsText = false
        /// The documents the text elements name and the book holds, in lowercase.
        var text = Set<String>()
        /// The tracks the audio elements name, in lowercase.
        var tracks = Set<String>()
        /// Whether some files weren't read, so that any audio may be the book's.
        var isCutShort = false

        /// Whether the audio file at `path` is one of the book's tracks.
        func isTrack(_ path: String) -> Bool {
            isCutShort || tracks.contains(path.lowercased())
        }
    }

    /// The text and tracks of the DAISY book whose files are `paths`: an XML
    /// file that TextMouth reads, a DTBook above all, is text, and so is a
    /// document that a SMIL file's text element names and the book holds. A
    /// file that can't be read, or one too many, may be either, and the
    /// archive its only copy. Tracks are named by the SMIL files, and by the
    /// audio labels of the navigation and resource files.
    private static func namedFiles(
        among paths: [String], provider: DAISYFileProvider, takingOnlyAudio: Bool
    ) -> DAISYNamedFiles {
        var named = DAISYNamedFiles()
        // A Word document, braille book, caption or speech document beside
        // a DTBook is a separate book (B261). Check even after finding the
        // DTBook. If we cannot tell, keep the archive for that file too.
        var remaining = leftoverScanLimit
        for path in paths where path.lowercased().hasSuffix(".xml") {
            guard remaining > 0 else {
                named.otherXML.insert(path)
                continue
            }
            remaining -= 1
            switch try? provider.xmlRootKind(at: path) {
            case .dtbook:
                named.dtBooks.append(path)
                named.holdsText = takingOnlyAudio
            case .other: break
            default: named.otherXML.insert(path)
            }
        }
        guard takingOnlyAudio else { return named }

        // The navigation and timing files, up to the same limit as the XML.
        let timing = paths.filter { ["smil", "ncx", "res"].contains(($0 as NSString).pathExtension.lowercased()) }
        named.isCutShort = timing.count > leftoverScanLimit
        let held = Set(paths.map { $0.lowercased() })
        for file in timing.prefix(leftoverScanLimit) {
            guard let data = try? provider.readFile(at: file) else {
                named.isCutShort = true
                continue
            }
            /// The files of the book that the elements named `element` name.
            func targets(of element: String) -> [String] {
                SMILTextSources.scan(data, for: element).map {
                    ParserUtilities.resolvedPackagePath($0, relativeTo: file, preserveFragment: false).lowercased()
                }
            }
            named.text.formUnion(targets(of: "text").filter { target in
                held.contains(target) && !DAISYParser.isNCCFileName((target as NSString).lastPathComponent)
            })
            named.tracks.formUnion(targets(of: "audio"))
        }
        named.holdsText = named.holdsText || !named.text.isEmpty || named.isCutShort
        return named
    }

    /// Import a ZIP of audio files as a single multi-chapter audio book.
    /// Returns a single Book where each audio file is a chapter.
    static func importAudioZip(from zipURL: URL, toFolder folderPath: String = "") throws -> Book {
        try importAudioZipWithReport(from: zipURL, toFolder: folderPath).book
    }

    /// Import a ZIP of audio files as one audio book, staged like every
    /// import: the archive is extracted into a hidden package and its audio
    /// read as the reader will, so an archive without one playable track is
    /// never published, and the package is published only once its
    /// bookInfo.json is on disk. The archive is extracted entry by entry
    /// within a budget (`ArchiveLimits`, TODO I05): one past the limits is
    /// refused before anything is written, and one whose sizes lie stops at
    /// its first excess byte. A manifest.json in the archive is checked
    /// before the book is read by it, and one with a mistake fails the
    /// import at `.readingManifest`, saying what is wrong and where
    /// (`AudioManifestCheck`).
    /// - Parameter observer: told as each step on the staged package begins.
    /// - Throws: an `ImportFailure` naming the archive and the step that
    ///   failed; whatever was staged is removed first.
    static func importAudioZipWithReport(
        from zipURL: URL,
        toFolder folderPath: String = "",
        observer: ImportStepObserver? = nil
    ) throws -> ImportedBook {
        try importAudioZipWithReport(from: zipURL, toFolder: folderPath, observer: observer, extraction: nil)
    }

    /// Imports the ZIP of audio files at `zipURL` as one audio book, as
    /// `importAudioZipWithReport(from:toFolder:observer:)` does, telling
    /// `extraction` how far the archive's extraction has got, its entries
    /// and bytes, as the extractor counts them (FR10): the import overlay
    /// shows them on the book's line, so a large audiobook's archive is
    /// seen to move while it is extracted.
    /// - Parameter original: the file the reader chose, when the file given is a
    ///   ZIP archive made to stand in for it (a RAR archive's, `ArchiveStandIn`,
    ///   FMT58): the messages and the book's source name it.
    static func importAudioZipWithReport(
        from zipURL: URL,
        standingInFor original: URL? = nil,
        toFolder folderPath: String = "",
        observer: ImportStepObserver? = nil,
        extraction: ((ArchiveExtractionProgress) -> Void)?,
        web: WebImportOrigin? = nil
    ) throws -> ImportedBook {
        // The import's Cancel stops the extraction at its next entry, as it
        // stops a large archive's (`importLargeArchiveTracks`).
        let cancellation = ImportCancellation.current
        return try importTracks(named: original ?? zipURL, hashing: zipURL, toFolder: folderPath, observer: observer, web: web) { audioDirectory, budget in
            try ArchiveExtractor.extract(
                archiveAt: zipURL, into: audioDirectory, budget: budget,
                isCancelled: { cancellation?.isCancelled ?? false }, progress: extraction)
        }
    }

    /// Imports the tracks of the RAR archive `archive`, chosen as `source`,
    /// as one audio book, as `importAudioZipWithReport` imports a ZIP
    /// archive's, extracting them straight into the book's package with no
    /// stand-in, since it is too large for one (FR66).
    /// - Throws: what `importAudioZipWithReport` throws, naming `source`.
    static func importLargeArchiveTracks(
        _ archive: any OwnArchive,
        from source: URL,
        toFolder folderPath: String = "",
        observer: ImportStepObserver? = nil,
        extraction: ((ArchiveExtractionProgress) -> Void)? = nil,
        isCancelled: @escaping ImportCancellationCheck = { false },
        web: WebImportOrigin? = nil
    ) throws -> ImportedBook {
        try importTracks(named: source, hashing: source, toFolder: folderPath, observer: observer, web: web) { audioDirectory, budget in
            try ArchiveExtractor.extract(
                ownArchive: archive, into: audioDirectory, budget: budget, isCancelled: isCancelled, progress: extraction)
        }
    }

    /// The body of every import of an archive's tracks as one audio book:
    /// the book is named for `shown`, the archive the reader chose, and
    /// known by the checksum of the file at `hashed`; `extract` puts the
    /// tracks into the staged package's audio folder.
    ///
    /// Another book among the files, such as a comic or a second archive,
    /// goes into that folder too, where no reader opens it and where it goes
    /// with the audiobook one day. So it is named, and the archive is kept
    /// (B268), as it is for a transcript that wasn't attached, which the
    /// book's notice names. A cover or another picture is no reason to keep it.
    private static func importTracks(
        named shown: URL,
        hashing hashed: URL,
        toFolder folderPath: String,
        observer: ImportStepObserver?,
        web: WebImportOrigin?,
        extract: (_ audioDirectory: URL, _ budget: ArchiveBudget) throws -> Void
    ) throws -> ImportedBook {
        try ImportRun.perform(importing: shown.lastPathComponent, observer: observer) { run in
            try run.begin(.readingSource)
            let hash = try run.reading(shown) { try md5Hash(of: hashed) }
            let zipName = ArchiveInspection.baseName(ofArchive: shown)
            let (staging, bookID, dateAdded) = try beginStaging(
                &run, title: zipName, author: Book.unknownAuthor, folderPath: folderPath
            )
            defer { staging.discard() }

            try run.begin(.extractingArchive, in: staging.directory)
            let audioDirectory = try makeAudioDirectory(in: staging)
            let budget = ArchiveBudget()
            budget.leftOutNames = []
            try extract(audioDirectory, budget)
            // List the archive before a conversion gives tracks other names
            // or a cue sheet supplies a manifest of our own.
            let files = try FolderContents.allRegularFilePaths(in: audioDirectory)
            let omitted = budget.leftOutNames ?? []
            if !omitted.isEmpty {
                // Keep the old book on Reload. Name the omissions even if no track is left.
                let notice = SentenceWording.joined([ArchiveStandInWording.unusableName, ArchiveLeftoversWording.notImported(omitted)])
                guard web?.isReload != true, files.contains(where: { formatByName(of: $0) == .audio }) else {
                    throw LibraryEditFailure(message: notice)
                }
                run.audioNotice = notice
                run.lacksSound = omitted.contains { formatByName(of: $0) == .audio }
            }
            var imported = try publishTracks(
                titled: zipName,
                in: audioDirectory,
                of: staging,
                id: bookID,
                md5Hash: hash,
                folderPath: folderPath,
                dateAdded: dateAdded,
                source: shown,
                pairingIn: audioDirectory,
                archiveFiles: files,
                web: web,
                run: &run
            )
            if !omitted.isEmpty {
                imported.tookOnlyPartOfOriginal = true
                if omitted.contains(where: { formatByName(of: $0) != .audio }) { imported.leftOutCompanion = true }
            }
            return imported
        }
    }

    /// Account for every readable file beside the recordings (B268). A
    /// sheet used as a list is named separately, since calling it unused
    /// would be misleading. Its archive stays just as an unused one's does.
    private static func audioArchiveLeftovers(
        named name: String, files: [String], in directory: URL
    ) throws -> ArchiveLeftovers {
        let list = try arrangeByTrackList(among: files, in: directory)
        var others = booksLeftOut(besideDAISYBook: nil, in: files, under: directory) { path in
            if path == list { return true }
            guard let format = formatByName(of: path) else { return false }
            return format == .audio || format.captionFormat != nil
        }
        // A hybrid plays without its corrections. Account for each one
        // before conversion removes its source, even if its owner is unclear.
        if let ending = OwnAudioFormat.wavPack.companionExtension,
           files.contains(where: { ($0 as NSString).pathExtension.lowercased() == ending }) {
            let items = files.map { directory.appendingPathComponent($0, isDirectory: false) }
            let remaining = OwnAudioConverter.droppingCorrectionsChosenWithTheirAudio(items)
            others += remaining.filter { $0.pathExtension.lowercased() == ending }.map(\.lastPathComponent)
            others.sortStably { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        return ArchiveLeftovers(archiveName: name, isOfDAISYBook: false, trackList: list, otherBooks: others)
    }

    /// A manifest, including one made from a cue sheet, always wins. With
    /// one spreadsheet beside the tracks, try its visible rows (FR59).
    /// Write only a fresh manifest in the private staging folder. The
    /// ordinary checks, conversion and saved index then use it unchanged.
    private static func arrangeByTrackList(among files: [String], in directory: URL) throws -> String? {
        let candidates = files.filter { path in
            guard !DAISYParser.isHiddenPackagePath(path) else { return false }
            let format = formatByName(of: path)
            return format == .csv || format == .spreadsheet
        }
        guard candidates.count == 1, let path = candidates.first,
              AudioManifestLocation.find(in: directory) == nil else { return nil }
        let location = AudioManifestLocation.forNewManifest(in: directory)
        guard !FileManager.default.fileExists(atPath: location.url.path) else { return nil }
        let tracks = try AudioBookParser.trackPaths(in: directory, scan: .importing)
        guard let manifest = try AudioTrackList.manifest(
            at: directory.appendingPathComponent(path), named: path, tracks: tracks, relativeTo: location
        ) else { return nil }
        try BookManifestFile.encoded(manifest).write(to: location.url, options: .withoutOverwriting)
        return path
    }

    /// The last steps of every import of a folder of tracks, from a ZIP or
    /// from a folder (FR17), once the tracks lie in `audioDirectory` of
    /// `staging`: a manifest beside them, or inside their one folder, found
    /// where the book's reading finds it, can name the book (`title`
    /// otherwise) and its author, and arranges its tracks. One with a
    /// mistake stops the import here, before the book is read, saying what
    /// is wrong and where (`AudioManifestCheck`). Reading the audio uses the
    /// reader's discovery rules (wrapper folders count; Finder metadata
    /// named like audio does not), so a folder with no playable track fails
    /// there, and the book is published once it reads as the reader will.
    /// A transcript file named as a track is, found in
    /// `transcriptFolder`, the folder the tracks' paths lead from (the
    /// archive's extraction, the folder chosen, or the playlist's own
    /// folder), becomes the book's transcript (`TranscriptPairing.inFolder`,
    /// FMT23). Without a manifest, the cue sheets among the tracks arrange
    /// them, through a manifest written here (`arrangeByCueSheets(in:)`,
    /// FMT24), and the book returned carries the notice of what they left
    /// out; should the book's reading find one of their sections past its
    /// file's end after all, the tracks import without them
    /// (`publishingWithoutSheetsOnMisfit`). Only an archive supplies
    /// `archiveFiles`, for a spreadsheet track list and the files left over.
    /// Internal so a cue sheet's import ends as every other does (`importCueSheetWithReport`).
    static func publishTracks(
        titled title: String,
        in audioDirectory: URL,
        of staging: ImportStaging,
        id bookID: UUID,
        md5Hash hash: String,
        folderPath: String,
        dateAdded: Date,
        source: URL,
        pairingIn transcriptFolder: URL,
        archiveFiles: [String]? = nil,
        web: WebImportOrigin? = nil,
        run: inout ImportRun
    ) throws -> ImportedBook {
        try run.checkSources()
        let sheets = try arrangeByCueSheets(in: audioDirectory)
        let leftovers = try archiveFiles.map {
            try audioArchiveLeftovers(named: source.lastPathComponent, files: $0, in: audioDirectory)
        }
        return try publishingWithoutSheetsOnMisfit(sheets) { sheetNotice in
            var title = title
            var author = Book.unknownAuthor
            var manifestGiven: AudioManifest?
            if let location = AudioManifestLocation.find(in: audioDirectory) {
                try run.begin(.readingManifest, in: staging.directory)
                let manifest = try AudioManifestCheck.checkedManifest(at: location, audioFolder: audioDirectory, scan: .importing)
                // A blank title or author falls back as a missing one does.
                if let manifestTitle = manifest.bookTitle { title = manifestTitle }
                if let manifestAuthor = manifest.bookAuthor { author = manifestAuthor }
                manifestGiven = manifest
            }
            // Read here, before the conversion, which keeps fewer tags. A
            // manifest's details (FU100) stand before the tags'.
            let tagged = ImportedFileMetadata.details(ofTracksIn: audioDirectory, scan: .importing)
            let staged = stagedAudioBook(
                id: bookID,
                metadata: ImportedFileMetadata(title: title, author: author, details: manifestGiven?.details(over: tagged) ?? tagged),
                audioDirectory: audioDirectory,
                md5Hash: hash,
                folderPath: folderPath,
                dateAdded: dateAdded,
                staging: staging,
                source: source, web: web
            )
            let pairing = TranscriptPairing.inFolder(
                transcriptFolder, reportUnmatched: transcriptFolder == audioDirectory || transcriptFolder == source
            )
            var imported = try publishReadableBook(
                staged, from: staging, run: &run, pairingTranscripts: pairing, refusingIncomplete: web?.isReload == true
            )
            imported.isFromWeb = web != nil
            if let leftovers {
                imported.tookOnlyPartOfOriginal = !leftovers.isEmpty || imported.leftOutCompanion
                imported.archiveLeftovers = leftovers
            }
            imported.notice = joinedNotices(imported.notice, sheetNotice)
            return imported
        }
    }

    /// Creates the folder an audio archive's tracks go in, inside `staging`.
    static func makeAudioDirectory(in staging: ImportStaging) throws -> URL {
        let audioDirectory = staging.directory.appendingPathComponent("audio", isDirectory: true)
        try FileManager.default.createDirectory(at: audioDirectory, withIntermediateDirectories: false)
        return audioDirectory
    }

    /// The book an audio archive becomes: one audio book whose file path is
    /// its folder of tracks inside the staged package, imported from `source`.
    /// A DAISY or EPUB recording keeps the publication details too.
    static func stagedAudioBook(
        id: UUID,
        metadata: ImportedFileMetadata,
        audioDirectory: URL,
        md5Hash: String,
        folderPath: String,
        dateAdded: Date,
        staging: ImportStaging,
        source: URL,
        web: WebImportOrigin? = nil
    ) -> Book {
        Book(
            id: id,
            title: metadata.title,
            author: metadata.author,
            format: .audio,
            filePath: audioDirectory.path,
            md5Hash: md5Hash,
            folderPath: folderPath,
            dateAdded: dateAdded,
            tmbDirectoryName: staging.name,
            sourceFilePath: web == nil ? source.path : nil,
            epubPublisher: metadata.publisher,
            epubPublicationDate: metadata.publicationDate,
            epubISBN: metadata.isbn,
            epubLanguage: metadata.language,
            details: BookDetails(metadata.details),
            webSource: web?.source
        )
    }

    /// Supported UTTypes for file import dialogs
    static var supportedTypes: [UTType] {
        var types: [UTType] = [.plainText, .html] + TranscriptAttachments.fileTypes
        if let epub = UTType("org.idpf.epub-container") {
            types.append(epub)
        }
        // A book kept unpacked in a folder named .epub, which Books on the
        // Mac declares as a package and so lists as one item (FR79, F2).
        // macOS gives such a folder Books' `com.apple.ibooks.epub` (measured
        // on macOS 27.2), which does not conform to the `org.idpf.epub-folder`
        // Books also declares, so both are offered.
        // Only the Mac's panel can choose one: the iPhone's picker hands
        // over a single file, and chooses a folder with Import Folder….
        #if os(macOS)
        types += ["com.apple.ibooks.epub", "org.idpf.epub-folder"].compactMap { UTType($0) }
        #endif
        if let md = UTType("net.daringfireball.markdown") {
            types.append(md)
        }
        // Office Open XML Word documents. Legacy binary .doc and .dot files
        // are not ZIP-based DOCX documents: they have their own reader (see below),
        // never to DOCXParser.
        if let docx = UTType("org.openxmlformats.wordprocessingml.document") {
            types.append(docx)
        }
        // Word templates and macro-enabled documents are the same package,
        // read by the same reader (macro projects are never opened).
        for identifier in [
            "org.openxmlformats.wordprocessingml.template",
            "org.openxmlformats.wordprocessingml.document.macroenabled",
            "org.openxmlformats.wordprocessingml.template.macroenabled"
        ] {
            if let type = UTType(identifier) {
                types.append(type)
            }
        }
        // Safari web archives, read as their main page (FMT03), and SSML
        // files, read as text (FMT07). The app imports its SSML type in
        // Info.plist and also accepts the system's choice for .ssml.
        types.append(.webArchive)
        types += importedXMLTypes("org.w3.ssml", for: "ssml")
        // Kindle books (FMT42, FMT48): .mobi, .prc, .azw, and .azw3, for which macOS
        // declares no type; the app imports one in Info.plist.
        types.append(UTType(importedAs: "com.textmouth.mobi", conformingTo: .data))
        // A Kindle book's page file (DR13), chosen with its book, which keeps it; the
        // iPhone's picker offers only the types named here.
        types.append(UTType(importedAs: "com.textmouth.apnx", conformingTo: .data))
        // Kindle KFX books (FMT52): .kfx, .kfx-zip, .azw8, and .kpf, the same.
        types.append(UTType(importedAs: "com.textmouth.kfx", conformingTo: .data))
        // A mail reader can own either extension. Files may still arrive
        // with TextMouth's declared type, even on that Mac (FMT45).
        types.append(.emailMessage)
        types += importedFileTypes("com.textmouth.eml", for: "eml", conformingTo: .emailMessage)
        types += importedFileTypes("com.textmouth.mbox", for: "mbox", conformingTo: .data)
        // FictionBooks (FMT26): .fb2, an XML file for which macOS declares no
        // type; the app imports one in Info.plist.
        types += importedXMLTypes("com.textmouth.fb2", for: "fb2")
        // A zipped FictionBook can also carry its own extension (FMT64).
        types += importedFileTypes("com.textmouth.fbz", for: "fbz", conformingTo: .zip)
        // Braille files (FMT20): BRF and BRL, which macOS declares no type
        // for, and PEF, which macOS takes for a Pentax raw photo by its
        // extension; the import tells them apart by their contents.
        types.append(UTType(importedAs: "com.textmouth.brf", conformingTo: .plainText))
        types.append(UTType(importedAs: "com.textmouth.brl", conformingTo: .plainText))
        types += importedXMLTypes("org.daisy.pef", for: "pef")
        // eBraille books (FMT40): .ebrl, a ZIP package of Unicode braille, for
        // which macOS declares no type; the app imports one in Info.plist.
        types.append(UTType(importedAs: "org.daisy.ebraille", conformingTo: .zip))
        // Rich text (FMT13).
        types.append(.rtf)
        // Rich text with attachments: a package, which the panel shows as a
        // single file.
        types.append(.rtfd)
        // Word 97-2003 documents and templates.
        types.append(contentsOf: ["com.microsoft.word.doc", "com.microsoft.word.dot"].compactMap { UTType($0) })
        // OpenDocument text documents and templates, and the flat .fodt
        // (FMT59), for which macOS declares no type; the app imports one in
        // Info.plist.
        types.append(contentsOf: [
            "org.oasis-open.opendocument.text",
            "org.oasis-open.opendocument.text-template",
        ].compactMap { UTType($0) })
        types += importedXMLTypes("com.textmouth.fodt", for: "fodt")
        // Slide decks, read by TextMouth's own readers (FMT33, FMT36):
        // PowerPoint's presentations, shows, and templates with their
        // macro-enabled kinds, OpenDocument's presentations and templates,
        // and its flat XML form (.fodp), for which macOS declares no type;
        // the app imports one in Info.plist.
        types.append(contentsOf: [
            "org.openxmlformats.presentationml.presentation",
            "org.openxmlformats.presentationml.slideshow",
            "org.openxmlformats.presentationml.template",
            "org.openxmlformats.presentationml.presentation.macroenabled",
            "org.openxmlformats.presentationml.slideshow.macroenabled",
            "org.openxmlformats.presentationml.template.macroenabled",
            "org.oasis-open.opendocument.presentation",
            "org.oasis-open.opendocument.presentation-template",
        ].compactMap { UTType($0) })
        types += importedXMLTypes("com.textmouth.fodp", for: "fodp")
        // PowerPoint 97-2003 presentations, shows, and templates, read by
        // TextMouth's own reader of their compound files (FMT57).
        types.append(contentsOf: [
            "com.microsoft.powerpoint.ppt",
            "com.microsoft.powerpoint.pps",
            "com.microsoft.powerpoint.pot",
        ].compactMap { UTType($0) })
        // Spreadsheets (FMT35, FMT36): Excel workbooks, templates, and
        // their macro-enabled forms, and OpenDocument spreadsheets and
        // templates, by the system's types; the flat .fods, for which macOS
        // declares no type, by the one the app imports in Info.plist. Then
        // comma-separated and tab-separated values (FMT15).
        types.append(contentsOf: [
            "org.openxmlformats.spreadsheetml.sheet",
            "org.openxmlformats.spreadsheetml.sheet.macroenabled",
            "org.openxmlformats.spreadsheetml.template",
            "org.openxmlformats.spreadsheetml.template.macroenabled",
            "org.oasis-open.opendocument.spreadsheet",
            "org.oasis-open.opendocument.spreadsheet-template",
        ].compactMap { UTType($0) })
        types += importedXMLTypes("com.textmouth.fods", for: "fods")
        types.append(contentsOf: [.commaSeparatedText, .tabSeparatedText])
        // Excel 97-2003 workbooks and templates, read by TextMouth's own
        // reader of their compound files (FMT57).
        types.append(contentsOf: ["com.microsoft.excel.xls", "com.microsoft.excel.xlt"].compactMap { UTType($0) })
        // Pages documents, Keynote presentations, and Numbers spreadsheets,
        // read by TextMouth's own reader (`IWorkDocumentReader`). macOS
        // declares two types for each: the single file every current
        // document is, and the package an old or very large one is, which
        // can be chosen and is then refused with advice.
        types.append(contentsOf: [
            "com.apple.iwork.pages.sffpages", "com.apple.iwork.pages.pages",
            "com.apple.iwork.keynote.sffkey", "com.apple.iwork.keynote.key",
            "com.apple.iwork.numbers.sffnumbers", "com.apple.iwork.numbers.numbers",
        ].compactMap { UTType($0) })
        // XML files: Word 2003 XML (WordML) documents and DTBook files,
        // which the import tells apart by their root element
        // (`XMLDocumentSniffer`); any other XML file is refused by name.
        types.append(.xml)
        // PDF documents
        types.append(.pdf)
        // Pictures of pages, read by text recognition (FMT34), and comic book
        // archives: .cbz, for which macOS declares no type; the app imports
        // one in Info.plist.
        types.append(contentsOf: [.png, .jpeg, .heic, .heif, .tiff])
        types.append(UTType(importedAs: "com.textmouth.cbz", conformingTo: .data))
        // Comic book archives kept as RAR archives, and RAR archives of
        // books (FMT58): macOS declares a type for neither, so the app
        // imports both in Info.plist.
        types.append(UTType(importedAs: "com.textmouth.cbr", conformingTo: .data))
        types.append(UTType(importedAs: "com.rarlab.rar-archive", conformingTo: .data))
        // The same kept as 7z archives (FMT60): macOS declares 7z's type,
        // and the app imports the comic's in Info.plist.
        types.append(UTType(importedAs: "com.textmouth.cb7", conformingTo: .data))
        types.append(UTType(importedAs: "org.7-zip.7-zip-archive", conformingTo: .data))
        // Comics kept as tar archives, tar archives plain and compressed, and
        // files compressed alone with gzip, bzip2, or xz (FMT61), or
        // Zstandard (FMT62). macOS declares every type but the comic's and
        // Zstandard's, which the app imports in Info.plist with the others,
        // for an iPhone that may not know them.
        types.append(contentsOf: [
            "com.textmouth.cbt", "public.tar-archive", "org.gnu.gnu-zip-archive", "org.gnu.gnu-zip-tar-archive",
            "public.bzip2-archive", "public.tar-bzip2-archive", "org.tukaani.xz-archive", "org.tukaani.tar-xz-archive",
            "com.textmouth.zstd-archive", "com.textmouth.tar-zstd-archive",
        ].map { UTType(importedAs: $0, conformingTo: .data) })
        // DAISY books (OPF files and .daisy extension)
        // Use custom UTIs matching Info.plist imported type declarations
        if let opf = UTType("com.textmouth.opf-package") {
            types.append(opf)
        }
        if let daisy = UTType("com.textmouth.daisy-book") {
            types.append(daisy)
        }
        // A BARD index alone gets the same folder advice as an EPUB index.
        types.append(UTType(importedAs: "com.textmouth.bopf-package", conformingTo: .xml))
        // importedAs may substitute another player's preferred type (B305).
        // A provider can still send our declared type. Offer both, including
        // the type identified by extension before registration has finished.
        let companions: [(String, String, UTType)] = [
            ("com.textmouth.wavpack-correction", "wvc", .data),
            ("com.textmouth.pls-playlist", "pls", .plainText),
            ("com.textmouth.xspf-playlist", "xspf", .xml),
        ]
        for (identifier, ext, parent) in companions {
            let candidates: [UTType?] = [
                UTType(importedAs: identifier, conformingTo: parent),
                UTType(identifier), UTType(filenameExtension: ext),
            ]
            for case let type? in candidates where !types.contains(type) { types.append(type) }
        }
        #if os(iOS)
        // A later volume of an older-named RAR set, sent by another app (B281).
        types.append(UTType(importedAs: "com.textmouth.rar-volume", conformingTo: .data))
        #endif
        types.append(.zip)
        types.append(contentsOf: [UTType("public.text")].compactMap { $0 })
        if let tmb = UTType("com.textmouth.book-package") {
            types.append(tmb)
        }
        // Audio formats
        types.append(.mp3)
        types.append(.wav)
        types.append(.aiff)
        types.append(contentsOf: [
            UTType("public.mpeg-4-audio"),       // m4a
            UTType("com.apple.m4a-audio"),       // m4a alt
            UTType("com.apple.protected-mpeg-4-audio"), // m4b
            UTType("org.xiph.flac"),             // flac
            UTType("public.aac-audio"),          // aac
            UTType("org.xiph.ogg-audio"),        // ogg, oga, opus
        ].compactMap { $0 })
        // The formats macOS decodes that the import converts (FMT09), by
        // their extensions' system types where they have one.
        types.append(contentsOf: ImportAudioConverter.importOnlyExtensions.sortedStably().compactMap {
            UTType(filenameExtension: $0)
        })
        // The formats the installed ffmpeg converts (FMT31, FMT32), audio and
        // video alike, by their extensions' types: the system's, TextMouth's
        // own declarations, or a type made for the extension (.spx is the
        // System Profiler's, so its files are offered too, and refused when
        // they hold no Ogg).
        types.append(contentsOf: FFmpegAudioConverter.extensions.sortedStably().compactMap {
            UTType(filenameExtension: $0)
        })
        // Video, imported as an audiobook whose sound alone plays (FR03).
        types.append(.mpeg4Movie)                // mp4
        types.append(.quickTimeMovie)            // mov
        if let m4v = UTType("com.apple.m4v-video") {
            types.append(m4v)
        }
        // M3U and M3U8 playlists, imported as an audiobook of the files they
        // list (FMT10).
        if let playlist = UTType("public.m3u-playlist") {
            types.append(playlist)
        }
        // Cue sheets, imported as an audiobook of the files they name with
        // a heading per track (FMT24). macOS declares no type for .cue; the
        // app imports one in Info.plist, and `importedAs` returns it whether
        // or not the system has registered it yet.
        types.append(UTType(importedAs: "com.textmouth.cue-sheet", conformingTo: .plainText))
        return types
    }

    /// An office suite can give an XML document its own type. Let either
    /// app's declaration through, as for mail.
    private static func importedXMLTypes(_ identifier: String, for fileExtension: String) -> [UTType] {
        importedFileTypes(identifier, for: fileExtension, conformingTo: .xml)
    }

    /// The picker needs the type named in Info.plist as well as the active
    /// import. `importedAs` can substitute another app's type for the same
    /// extension (UTType.h, importedTypeWithIdentifier:conformingToType:).
    /// The extension alone can name a third type outside the parent, as
    /// when macOS takes a .pef braille book for a camera image.
    private static func importedFileTypes(
        _ identifier: String, for fileExtension: String, conformingTo parent: UTType
    ) -> [UTType] {
        let active = UTType(importedAs: identifier, conformingTo: parent)
        var offered = [active]
        if let declared = UTType(identifier), declared != active { offered.append(declared) }
        if let preferred = UTType(filenameExtension: fileExtension), !offered.contains(preferred) {
            offered.append(preferred)
        }
        return offered
    }

    /// A repair takes its directory separately. Reject a link into a private home. It also goes by the names of packages,
    /// so unlike a save it takes no library with a private row among its own.
    private static func canRepair(_ library: Library, in directory: URL) -> Bool {
        library.home == .shared && library.books.allSatisfy { $0.belongsToSharedLibrary }
            && !DataDirectoryLocation(directory).overlapsTemporaryBooks
    }

    /// Rebuild the .TextMouth directory structure, keeping books removed with Remove
    /// from Library Only out, migrating any books from old storage, moving misplaced
    /// .tmb packages to their correct folders, and adopting orphans.
    /// Returns what the legacy migration did: a book that could not move keeps
    /// its record and original and is listed with the reason, for the caller
    /// to show. The library must be the listener's and its data directory usable.
    @discardableResult
    static func rebuildDirectoryStructure(library: inout Library) throws -> LegacyMigrationReport {
        guard canRepair(library, in: TextMouthPaths.libraryDir) else { throw DataDirectoryMigrationError.invalidLibrary }
        try TextMouthPaths.ensureDirectoryStructure()

        // Books taken out with Remove from Library Only stay out, as at
        // startup, before any step below touches their packages.
        RemovedFromLibraryMarker.removeRetiredBooks(from: &library)

        // Migrate books that don't have .tmb packages yet. Each copy is
        // verified before its original is removed, and a failure for one
        // book does not stop the others.
        let migration = migrateLegacyBooks(in: &library)

        // Older package names only used title/author/timestamp and could collide
        // when several books were imported together. Split those references
        // before any cache or metadata maintenance writes into the shared path.
        separateSharedTMBPackages(library: &library)

        // Move .tmb packages that are at the wrong location on disk
        // (e.g. sitting at root when they should be in a subfolder)
        relocateMisplacedTMBPackages(library: &library)

        // As at launch, a row that followed its package needs the
        // folder and its parents in the list before the next save.
        if adoptOrphanedTMBPackages(library: &library) > 0 {
            adoptLibraryFolders(library: &library, includingFoldersOnDisk: false)
        }

        // Clean up empty subdirectories left behind by folder removal
        removeEmptyLibrarySubdirectories(library: library)

        if let oldDir = TextMouthPaths.oldAppSupportDir { FolderContents.removeIfEmpty(oldDir) }
        return migration
    }

    /// Give every library book its own package when legacy records point at the
    /// same `.tmb` directory. The package whose bookInfo owns the directory is
    /// retained in place. Other records receive a complete recovery copy under
    /// the current UUID-based name, with derived content invalidated so startup
    /// analysis rebuilds it from that record's own source file.
    ///
    /// A shared package any of whose items is in the cloud is left as it is
    /// (FR02): the copy would download it, and its record, which decides
    /// which row keeps the package, may not be read without downloading
    /// either. A record whose read is refused is the same: guessing its
    /// owner would separate the wrong row and invalidate the record. Every
    /// row sharing such a package keeps its row as it is, counted in
    /// `skips`, until all of the package is on this Mac. A record that is
    /// there and can't be read, or is damaged, leaves its package for the
    /// next launch as well (B253); a save of either book writes a whole one.
    /// A package with an edit stays shared unless the edit belongs to one
    /// book for certain and the other has no places to move (FU130).
    /// `access` is how the repair reaches the packages' files.
    @discardableResult
    static func separateSharedTMBPackages(
        library: inout Library,
        libraryDirectory: URL = TextMouthPaths.libraryDir,
        access: MaintenanceFileAccess = .live,
        skips: CloudSkips? = nil
    ) -> Int {
        guard canRepair(library, in: libraryDirectory) else { return 0 }
        let fm = FileManager.default
        /// Forgets what was made from `book`'s file, so that startup analysis makes it again.
        func forgetDerivedContent(of book: inout Book) {
            book.cacheFormatVersion = nil
            book.contentIndexVersion = nil
            book.totalWordCount = nil
            book.totalCharacterCount = nil
            book.audioDuration = nil
        }
        let packageReferences = library.books.indices.grouped { LibraryPackageKey(library.books[$0]) }

        let kept = library.keptRowPackages
        lazy var root = libraryDirectory.resolvingSymlinksInPath()
        var separated = 0
        for case let (key?, indices) in packageReferences where indices.count > 1 {
            guard let first = indices.first, namesManagedPackage(library.books[first]),
                  !kept.owns(folderPath: key.folder, tmbDirectoryName: key.name) else { continue }
            let sharedPackage = libraryDirectory
                .appendingPathComponent(key.folder, isDirectory: true)
                .appendingPathComponent(key.name, isDirectory: true)
            // A copied link can still point at the original's text. A linked
            // parent would put the new package in somebody else's folder.
            // Standardized, since the top folder's empty path leaves a
            // second slash, and no two such paths would be equal.
            guard access.presence(of: sharedPackage) != .absent, DatalessFiles.withoutDownloading({
                sharedPackage.resolvingSymlinksInPath().path == root.appendingPathComponent(key.folder, isDirectory: true)
                    .appendingPathComponent(key.name, isDirectory: true).standardizedFileURL.path
            }) else { continue }

            // The package's owner, as its record names it; nil when there is
            // no record.
            let stored: BookInfo?
            let record = TextMouthPaths.bookInfoPath(in: sharedPackage)
            do {
                guard access.itemInCloud(sharedPackage) == nil else {
                    throw MaintenanceFileAccess.refusal(of: sharedPackage)
                }
                stored = try access.read(record) {
                    try BookInfo.load(from: sharedPackage)
                }
            } catch where DatalessFiles.isDownloadRefusal(error) {
                for index in indices {
                    skips?.record(library.books[index])
                }
                continue
            } catch where !access.isGone(record) {
                // Taken for nobody's, its record would be replaced below, and
                // the text beside it deleted.
                continue
            } catch {
                stored = nil
            }
            let owner = indices.first { library.books[$0].id == stored?.metadata.bookID }
            // Without a known owner the repair would discard every copy
            // of the text, including changes saved before either edit mark.
            guard owner != nil || access.isGone(TextMouthPaths.contentMarkdownPath(in: sharedPackage)) else { continue }
            let keeper = owner ?? first

            // The copy inherits the pointer until the B328 handover. It
            // cannot take an edit or finish a download for the first book.
            guard access.isGone(EditedTextTravel.url(in: sharedPackage)) else { continue }
            let pointerFile = sharedPackage.appendingPathComponent(StorePointer.fileName)
            if !access.isGone(pointerFile) {
                guard let owner, !isSymbolicLink(pointerFile), let pointer = StoreFetch.pointer(in: sharedPackage),
                      pointer.bookID == library.books[owner].id, pointer.formatVersion == SyncFormats.currentVersion,
                      pointer.arriving == nil, pointer.recording == nil, pointer.unheld?.isEmpty != false,
                      !pointer.files.isEmpty, pointer.files.allSatisfy(\.onThisDevice) else { continue }
            }

            // The record can be newer than the index after an interrupted
            // save. Never invalidate a text that either one says was edited.
            let edited = stored?.state.editedText != nil || indices.contains { library.books[$0].editedText != nil }
            if edited {
                guard indices.count == 2, let stored, let other = indices.first(where: { $0 != keeper }),
                      canSeparateEditedText(in: sharedPackage, record: stored, owner: library.books[keeper],
                                            other: library.books[other], access: access) else { continue }
            }

            for index in indices where index != keeper {
                let book = library.books[index]
                let parent = libraryDirectory.appendingPathComponent(
                    book.folderPath,
                    isDirectory: true
                )
                let packageName = TextMouthPaths.ownTMBName(of: book, in: parent, besides: book.tmbDirectoryName)
                let destination = parent.appendingPathComponent(packageName, isDirectory: true)
                var repaired = book
                repaired.tmbDirectoryName = packageName
                // A row that already claims this destination may still be
                // waiting for its files. Never give it another book's.
                guard packageReferences[LibraryPackageKey(repaired)] == nil,
                      !kept.owns(folderPath: key.folder, tmbDirectoryName: packageName) else { continue }
                forgetDerivedContent(of: &repaired)
                switch access.presence(of: destination) {
                case .absent:
                    break
                case .present:
                    // A run that stopped before the index was saved made this
                    // book's package whole, and moved it here last. Check
                    // even a pair without an edit in the old index. The
                    // copy might have gained an edit in the meantime.
                    if let made = try? orphanedBook(in: destination, libraryDirectory: libraryDirectory, access: access)?.book,
                       made.id == book.id,
                       isUnchangedVolume(made, in: destination, of: repaired, from: sharedPackage, access: access) {
                        repaired.filePath = made.filePath
                        library.books[index] = repaired
                        separated += 1
                    }
                    continue
                case .inCloud:
                    skips?.record(book)
                    continue
                }

                let staging = parent.appendingPathComponent(
                    ".textmouth-split-\(UUID().uuidString)",
                    isDirectory: true
                )
                do {
                    try fm.createDirectory(at: parent, withIntermediateDirectories: true)
                    try fm.copyItem(at: sharedPackage, to: staging)

                    let sourceURL = URL(fileURLWithPath: book.filePath).standardizedFileURL
                    let sharedPath = sharedPackage.standardizedFileURL.path + "/"
                    if sourceURL.path.hasPrefix(sharedPath) {
                        let relativePath = String(sourceURL.path.dropFirst(sharedPath.count))
                        repaired.filePath = staging.appendingPathComponent(relativePath).path
                    } else {
                        let copiedSource = staging.appendingPathComponent(sourceURL.lastPathComponent)
                        if !fm.fileExists(atPath: copiedSource.path) {
                            try fm.copyItem(at: sourceURL, to: copiedSource)
                        }
                        repaired.filePath = copiedSource.path
                    }
                    let copiedCache = TextMouthPaths.contentMarkdownPath(in: staging)
                    if fm.fileExists(atPath: copiedCache.path) {
                        try fm.removeItem(at: copiedCache)
                    }
                    var info = repaired.makeBookInfo()
                    info.contentIndex = nil
                    try info.save(to: staging)
                    try fm.moveItem(at: staging, to: destination)

                    // Replace the staging prefix only after the package is
                    // published at its final location.
                    repaired.filePath = repaired.filePath.replacingOccurrences(
                        of: staging.path + "/",
                        with: destination.path + "/"
                    )
                    library.books[index] = repaired
                    separated += 1
                } catch {
                    try? fm.removeItem(at: staging)
                    if DatalessFiles.isDownloadRefusal(error) {
                        // A file went to the cloud while the package was
                        // copied: the book waits for it, as it is.
                        skips?.record(book)
                    } else {
                        DiagnosticLog.event(.storage, "SHARED_PACKAGE_SEPARATE_FAILED: \(error.logSummary)")
                    }
                }
            }

            // If the existing metadata did not belong to any referencing book,
            // force the selected keeper through the same normal cache rebuild.
            if owner == nil {
                var repaired = library.books[keeper]
                forgetDerivedContent(of: &repaired)
                var info = repaired.makeBookInfo()
                info.contentIndex = nil
                do {
                    try info.save(to: sharedPackage)
                    library.books[keeper] = repaired
                } catch {
                    DiagnosticLog.event(.storage, "SHARED_PACKAGE_INVALIDATE_FAILED: \(error.logSummary)")
                }
            }
        }

        if separated > 0 {
            DiagnosticLog.event(.storage, "SHARED_PACKAGE_SEPARATED: \(separated)")
        }
        return separated
    }

    /// After a stop the copy can have changed independently. Adopt only
    /// the unchanged second volume. Compare the whole record as saved,
    /// including settings, places and any keys this version cannot read.
    private static func isUnchangedVolume(
        _ copy: Book, in package: URL, of book: Book, from original: URL, access: MaintenanceFileAccess
    ) -> Bool {
        let record = TextMouthPaths.bookInfoPath(in: package)
        guard copy.bookFileURL.lastPathComponent == book.bookFileURL.lastPathComponent,
              !isSymbolicLink(package), !isSymbolicLink(copy.bookFileURL), access.itemInCloud(package) == nil,
              access.isGone(TextMouthPaths.contentMarkdownPath(in: package)),
              access.isGone(TextMouthPaths.contentIndexPath(in: package)), access.isGone(EditedTextTravel.url(in: package)),
              !isSymbolicLink(record), let data = try? access.read(record, { try Data(contentsOf: record) }) else { return false }
        var expected = book.makeBookInfo()
        if data != (try? expected.encodedRecord()) {
            // B84 also finds an older spelling by its ID suffix. The
            // record may still have the usual name after a rename.
            expected.state.tmbDirectoryName = TextMouthPaths.tmbName(
                title: book.title, author: book.author, dateAdded: book.dateAdded, bookID: book.id
            )
            guard expected.state.tmbDirectoryName != book.tmbDirectoryName, data == (try? expected.encodedRecord()) else { return false }
        }
        // Only the record and the two derived files differ by design.
        // Check every companion too, including any hidden sync pointer.
        let derived = [PackageFileNames.contentMarkdownFileName, PackageFileNames.contentIndexFileName]
        guard let before = packageItems(in: original), let after = packageItems(in: package),
              Set(before.keys).subtracting(derived) == Set(after.keys) else { return false }
        return DatalessFiles.withoutDownloading {
            after.allSatisfy { path, item in
                guard item.kind == before[path]?.kind else { return false }
                if item.kind == S_IFDIR || path == PackageFileNames.bookInfoFileName { return true }
                return item.kind == S_IFREG && FileManager.default.contentsEqual(
                    atPath: original.appendingPathComponent(path).path, andPath: package.appendingPathComponent(path).path
                )
            }
        }
    }

    /// An edit belongs to the volume that both the record and the index
    /// name. The other volume must have a different file and no place tied
    /// to the shared words. Never copy a traveling edit into a second book.
    private static func canSeparateEditedText(
        in package: URL, record: BookInfo, owner: Book, other: Book, access: MaintenanceFileAccess
    ) -> Bool {
        /// Each volume must have a nonempty source inside this package.
        /// A link could keep using the old package even after copying it.
        func source(of book: Book) -> FileIdentity? {
            let file = book.bookFileURL.standardizedFileURL
            guard !book.format.isAudio,
                  file.deletingLastPathComponent().path == package.standardizedFileURL.path,
                  isPackageContentName(file.lastPathComponent), !isSymbolicLink(file),
                  let original = OriginalFileStamp(of: file), original.stamp.byteCount > 0 else { return nil }
            return original.identity
        }
        let text = TextMouthPaths.contentMarkdownPath(in: package)
        guard owner.id != other.id, record.metadata.bookID == owner.id,
              record.metadata.originalFileName == owner.bookFileURL.lastPathComponent,
              let edit = owner.editedText, record.state.editedText?.cacheDigest == edit.cacheDigest,
              other.editedText == nil, other.unreadableFields.isEmpty, other.relocatablePlaces == PlaceRelocator.Places(),
              !isSymbolicLink(TextMouthPaths.bookInfoPath(in: package)),
              let first = source(of: owner), let second = source(of: other), first != second,
              !isSymbolicLink(text), let cache = OriginalFileStamp(of: text), cache.identity != first, cache.identity != second
        else { return false }
        return (try? access.read(text) { try access.hasher.digestOfFile(text) }) == edit.cacheDigest
    }

    /// Move .tmb packages that exist on disk but aren't in the folder their
    /// book's folderPath says they should be in. Updates filePath to match.
    /// This fixes books whose folder assignment was updated in library.json
    /// without the physical .tmb directory being moved.
    ///
    /// Only a package found missing from its folder is moved (FR02): a check
    /// that met a dataless folder decides nothing, and a package that is
    /// itself in the cloud stays where it is. Such a book keeps its row as it
    /// is, counted in `skips`. `access` is how the repair reaches the
    /// packages.
    @discardableResult
    static func relocateMisplacedTMBPackages(
        library: inout Library,
        libraryDirectory: URL = TextMouthPaths.libraryDir,
        access: MaintenanceFileAccess = .live,
        skips: CloudSkips? = nil
    ) -> Int {
        guard canRepair(library, in: libraryDirectory) else { return 0 }
        let fm = FileManager.default
        var relocated = 0

        for i in library.books.indices {
            let book = library.books[i]
            // Only care about books that have a .tmb and a folder assignment
            guard !book.tmbDirectoryName.isEmpty,
                  !book.folderPath.isEmpty
            else { continue }

            let expectedDir = packagePlace(of: book, in: libraryDirectory)
            let rootDir = libraryDirectory
                .appendingPathComponent(book.tmbDirectoryName, isDirectory: true)

            // If the .tmb is already in the right place, nothing to do; and
            // nothing is done when only the cloud knows whether it is.
            switch access.presence(of: expectedDir) {
            case .absent:
                break
            case .present:
                continue
            case .inCloud:
                skips?.record(book)
                continue
            }

            // If the .tmb is at root, move it to the correct folder, unless
            // it is itself in the cloud.
            switch access.presence(of: rootDir) {
            case .absent:
                continue
            case .inCloud:
                skips?.record(book)
                continue
            case .present:
                guard !access.isDataless(rootDir) else {
                    skips?.record(book)
                    continue
                }
            }

            // A package with a record can be a Finder copy, another
            // book, or a move to the top cut off before publication.
            // Unless this row itself names the file here, let adoption
            // compare all the records. Older packages can lack a record.
            let record = TextMouthPaths.bookInfoPath(in: rootDir)
            if access.isInCloud(record) {
                skips?.record(book)
                continue
            }
            if access.presence(of: record) == .present {
                guard book.bookFileURL.deletingLastPathComponent().standardizedFileURL.path == rootDir.standardizedFileURL.path,
                      let info = try? access.read(record, { try StoredBookRecord.read(from: rootDir).info }),
                      info.metadata.bookID == book.id else { continue }
            }

            do {
                try fm.createDirectory(
                    at: libraryDirectory.appendingPathComponent(book.folderPath, isDirectory: true),
                    withIntermediateDirectories: true
                )
                try fm.moveItem(at: rootDir, to: expectedDir)

                // Update the filePath to point to the new location
                let fileName = URL(fileURLWithPath: book.filePath).lastPathComponent
                library.books[i].filePath = expectedDir
                    .appendingPathComponent(fileName).path
                relocated += 1
            } catch {
                DiagnosticLog.event(.storage, "PACKAGE_RELOCATE_FAILED: \(error.logSummary)")
            }
        }

        if relocated > 0 {
            DiagnosticLog.event(.storage, "PACKAGES_RELOCATED: \(relocated)")
        }
        return relocated
    }

    // MARK: - Delete Everything and Kept Rows (stable020 review, finding 1)

    /// Deletes the library folder at `folderPath`, whose directory is
    /// `folderURL`, and everything in it, as Delete Folder's Delete
    /// Everything does, except what the kept rows of library.json own (V03),
    /// books a newer TextMouth added: a package `kept` owns stays where it
    /// is, and so does every folder holding one at any depth, or named by
    /// `keptFolders` (the kept rows' folders in this tree,
    /// `Library.keptRowFolders(inFolderTree:)`), the folder itself included.
    ///
    /// A folder holding nothing kept goes as one item, as the whole folder
    /// always went. When something stays, each other item beside it goes on
    /// its own: a subfolder holding nothing kept, a package no kept row
    /// owns, or a file. Every item goes through `removeItem`, by default to
    /// the Trash or permanently as the preference chooses
    /// (`removeItemRespectingTrashSetting(at:trashItem:removeItem:)`); a test
    /// passes its own. A hidden item, such as Finder's .DS_Store, stays in a
    /// folder that stays, and a symbolic link is removed as a link, never
    /// followed.
    ///
    /// - Returns: The paths, relative to the library, of the folders that
    ///   stay, the folder itself first; empty when the whole folder went.
    ///   Each is spelled as on disk, or as its kept row spells it when no
    ///   directory of it is on disk, its package missing.
    /// - Throws: the first error `removeItem` throws, or why a folder could
    ///   not be searched for what is kept; what went before it stays gone.
    @MainActor
    static func removeLibraryFolder(
        at folderURL: URL,
        folderPath: String,
        keepingPackagesOf kept: KeptRowPackages,
        keptFolders: [String],
        removeItem: ((URL) throws -> Void)? = nil
    ) throws -> [String] {
        let removeItem = removeItem ?? { item in
            try removeItemRespectingTrashSetting(at: item)
        }
        // Folders are compared as `KeptRowPackages` compares them.
        let equivalence = FolderPathEquivalence.caseInsensitive
        let keptFolderKeys = keptFolders.map { equivalence.comparisonKey(for: $0) }

        /// The items in `directory`, hidden ones included, each with whether
        /// it is a directory itself (a symbolic link to one is not); none
        /// where there is no directory. One that can't be listed throws: it
        /// may hold a kept package, and must not pass for an empty one (B253).
        func items(in directory: URL) throws -> [(url: URL, isDirectory: Bool)] {
            let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
            let contents: [URL]
            do {
                contents = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
            } catch CocoaError.fileReadNoSuchFile {
                return []
            }
            return contents.map { item in
                let values = try? item.resourceValues(forKeys: keys)
                return (url: item, isDirectory: values?.isDirectory == true && values?.isSymbolicLink != true)
            }
        }

        /// Whether anything in the folder `directory`, at `path`, stays: it
        /// is a kept row's folder or holds one, or a package in it, at any
        /// depth, is one a kept row owns.
        func holdsSomethingKept(_ directory: URL, at path: String) throws -> Bool {
            let key = equivalence.comparisonKey(for: path)
            if keptFolderKeys.contains(where: { Library.isPath($0, inTreeAt: key) }) { return true }
            return try items(in: directory).contains { item in
                guard item.isDirectory else { return false }
                let name = item.url.lastPathComponent
                return try isManagedPackageName(name)
                    ? kept.owns(folderPath: path, tmbDirectoryName: name)
                    : holdsSomethingKept(item.url, at: path + "/" + name)
            }
        }

        // A library without kept rows, the usual one, is never walked.
        guard !(kept.isEmpty && keptFolders.isEmpty), try holdsSomethingKept(folderURL, at: folderPath) else {
            try removeItem(folderURL)
            return []
        }
        // Each folder that stays, from this one down, loses every item that
        // does not: a kept package and a folder holding something kept stay,
        // and the latter is pruned in turn.
        var stayed: [String] = []
        var foldersToPrune: [(url: URL, path: String)] = [(url: folderURL, path: folderPath)]
        while let folder = foldersToPrune.popLast() {
            stayed.append(folder.path)
            for item in try items(in: folder.url) where !item.url.lastPathComponent.hasPrefix(".") {
                let name = item.url.lastPathComponent
                let path = folder.path + "/" + name
                if item.isDirectory {
                    if isManagedPackageName(name) {
                        if kept.owns(folderPath: folder.path, tmbDirectoryName: name) { continue }
                    } else if try holdsSomethingKept(item.url, at: path) {
                        foldersToPrune.append((url: item.url, path: path))
                        continue
                    }
                }
                try removeItem(item.url)
            }
        }
        // A kept row's folder stays even with no directory on disk (its
        // package is missing), as do the folders between it and this one:
        // its row still names it.
        for keptFolder in keptFolders {
            var path = keptFolder
            while equivalence.isPath(path, inSubtreeOf: folderPath) {
                if !stayed.contains(where: { equivalence.areEquivalent($0, path) }) {
                    stayed.append(path)
                }
                guard let slash = path.lastIndex(of: "/") else { break }
                path = String(path[..<slash])
            }
        }
        return stayed
    }

    /// Remove empty subdirectories from the library that aren't tracked as folders.
    /// These are left behind when folders are removed from the library model but
    /// the disk directory isn't cleaned up. Directory names are matched to
    /// folders with the volume's equivalence rule: where case is ignored, a
    /// directory spelled `reports` *is* the folder `Reports` and must stay.
    ///
    /// Whether one is empty is asked only of the step that removes it, which
    /// refuses any other (`FolderContents.removeIfEmpty(_:)`, B253). Nothing
    /// is downloaded for it. A test passes a step of its own.
    static func removeEmptyLibrarySubdirectories(
        library: Library,
        libraryDirectory: URL = TextMouthPaths.libraryDir,
        equivalence: FolderPathEquivalence? = nil,
        removeIfEmpty: (URL) -> Bool = FolderContents.removeIfEmpty
    ) {
        guard canRepair(library, in: libraryDirectory) else { return }
        let rule = equivalence ?? .forVolume(containing: libraryDirectory)
        let knownFolderKeys = Set(library.folders.map { rule.comparisonKey(for: $0.fullPath) })
        let resolvedLibrary = libraryDirectory.resolvingSymlinksInPath().path

        DatalessFiles.withoutDownloading {
            guard let enumerator = FileManager.default.enumerator(
                at: libraryDirectory,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { return }

            var unknownFolders: [URL] = []
            while let url = enumerator.nextObject() as? URL {
                guard FolderContents.isFolder(url) else { continue }
                // A book's package, not a folder of the library.
                if isManagedPackageName(url.lastPathComponent) {
                    enumerator.skipDescendants()
                    continue
                }
                let relativePath = url.resolvingSymlinksInPath().path
                    .replacingOccurrences(of: resolvedLibrary, with: "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                if !relativePath.isEmpty, !knownFolderKeys.contains(rule.comparisonKey(for: relativePath)) {
                    unknownFolders.append(url)
                }
            }
            // The walk names a folder before those inside it. From the last to
            // the first, a folder that held only empty ones is empty in turn.
            for folder in unknownFolders.reversed() { _ = removeIfEmpty(folder) }
        }
    }

    /// Scan the library directory for .tmb packages that exist on disk but are not
    /// tracked in the library. Reconstructs Book objects from their bookInfo.json
    /// and adds them to the library. Returns the number of adopted books and
    /// of rows that followed their packages (below).
    ///
    /// This handles cases where the app was quit or crashed during import before
    /// the book could be saved to library.json, leaving orphaned .tmb packages.
    ///
    /// A row whose package is gone from its folder follows it to the folder
    /// the walk finds it in: the package of the row's own name, whose record
    /// names the row's book. A folder edit moves its packages first and saves
    /// the index after all of them (`LibraryTransitionDiskWork`), so one cut
    /// off in between, by a crash or by iOS ending an app it had suspended,
    /// leaves rows that name the old folder, and nothing else looks for the
    /// files of those books. The package stays where it is: in a library two
    /// Macs share, the other one may have moved it, with its library.json
    /// still on the way.
    ///
    /// A package whose book was taken out with Remove from Library Only is not
    /// an orphan: its `RemovedFromLibraryMarker` keeps it out at startup,
    /// during index recovery, and on rebuild alike, even when a late write has
    /// left a readable bookInfo.json in it. Such a package is left untouched
    /// on disk for a deliberate re-import.
    ///
    /// A package a kept row of library.json owns (`Library.keptRowPackages`,
    /// V03), a book a later TextMouth wrote that this one does not show, is
    /// no orphan either: it is passed over before its record is read, so it
    /// is never adopted as a second book of the same package.
    ///
    /// Nor is a duplicate's new copy whose question waits for the listener's
    /// answer, or waited when a quit or a crash ended the session that asked
    /// it: its package holds a `DuplicateQuestionMarker`. It is passed over
    /// before its record is read, whoever runs the walk, so it never becomes
    /// a book the listener did not choose to keep, and it is recorded in
    /// `unanswered` when one is given: the launch's repair gives one, and
    /// sets aside those no question waits for any more
    /// (`LibraryViewModel.adoptOrphanedPackages`). A walk run while a question
    /// waits (a rebuild, a recovery) gives none, and leaves every such
    /// package as it is. A package the library lists, or a kept row owns, is
    /// never looked at for the marker: it is a book.
    ///
    /// An orphan whose record names a book the library already lists, under
    /// that book's ID, is another copy of it: the old copy Replace Existing
    /// sent to the Trash names its replacement's ID once Finder puts it
    /// back, and an old package a stop or a failed removal left beside its
    /// replacement names it too (ST04). It is left as it is, unadopted and
    /// unwritten, with one ORPHAN_ID_LISTED line, so no two rows ever share
    /// an ID and no record is rewritten on a guess: during an index
    /// recovery, which writes nothing, and in a cloud library whose
    /// library.json, listing the book at that very package, may arrive
    /// after the package does. Of two orphans naming one book that no row
    /// listed before the walk, as an index rebuilt from the packages finds
    /// an old copy put back beside its replacement, the one whose record was
    /// written later becomes the book, whichever the folder lists first: the
    /// replacement, whose record Replace Existing wrote after the old copy's
    /// last one. The other is left as it is, its record never rewritten.
    ///
    /// The walk and every check run with dataless files left in the cloud
    /// (FR02). A folder that cannot be listed without downloading is passed
    /// over, and a package whose folder, record, or removal marker is in the
    /// cloud, or whose book file can't be looked for without a download, is
    /// neither adopted nor rewritten: it is counted in `skips`, and adopted at
    /// a launch that finds it on this Mac. A book file that is there, only not
    /// downloaded, keeps no package out. A package
    /// holding a duplicate question's marker is likewise counted, and not
    /// recorded in `unanswered`, while its folder or the marker is in the
    /// cloud, where another Mac sharing the library may still be asking its
    /// question. `access` is how the repair reaches the packages' files.
    ///
    /// `onLeftOut` is called for each book the walk leaves out because its
    /// package is in the cloud, or its record is there and can't be read, and
    /// for each folder it can't look into, whose books stay unseen.
    @discardableResult
    static func adoptOrphanedTMBPackages(
        library: inout Library,
        libraryDirectory: URL = TextMouthPaths.libraryDir,
        access: MaintenanceFileAccess = .live,
        skips: CloudSkips? = nil,
        unanswered: UnansweredDuplicates? = nil,
        onLeftOut: @escaping () -> Void = {}
    ) -> Int {
        guard canRepair(library, in: libraryDirectory) else { return 0 }
        let fm = FileManager.default
        let libraryDir = libraryDirectory

        // The rows currently tracked in the library, by their .tmb directory names
        let rowsByPackage = library.books.indices.grouped { library.books[$0].tmbDirectoryName }
        /// Whether the package of `book`, one of the library's own, is gone from where its row says it is.
        func isAstray(_ book: Book) -> Bool {
            guard !book.tmbDirectoryName.isEmpty, !book.isFeedItem else { return false }
            // One place in the whole library. A walk of a single folder in it
            // (`libraryDirectory`) still finds its books in their own places.
            // Only a package certainly gone lets a copy of it take over, never
            // one in a folder that can't be reached now.
            return Set([packagePlace(of: book, in: libraryDir), book.tmbDirectory]).allSatisfy(access.isGone)
        }
        // The packages of the rows kept unshown (V03), owned by those rows.
        let keptPackages = library.keptRowPackages

        return DatalessFiles.withoutDownloading { () -> Int in
            // Walk the library directory tree to find all .tmb packages on disk
            var adopted = 0
            // A Finder copy and the moved package can have the same name
            // and book ID. As for an unlisted book, decide by record time
            // after the walk, before rewriting any record.
            var moved: [Int: (book: Book, written: Int64, needsFix: Bool)] = [:]
            // The books this walk adopted, by ID: the package each came from
            // and when its record was written.
            var adoptedHere: [UUID: (package: String, recordWritten: Int64)] = [:]
            // The records given their folder path once the walk ends, by ID:
            // only the package each book is adopted from in the end, so a
            // package another one took the place of is never written.
            var folderPathFixes: [UUID: Book] = [:]
            guard let enumerator = fm.enumerator(
                at: libraryDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles],
                errorHandler: { folder, _ in
                    // A new library has no folder yet, and leaves out nothing.
                    if !access.isGone(folder) { onLeftOut() }
                    return true
                }
            ) else { return 0 }

            while let url = enumerator.nextObject() as? URL {
                // Only look at .tmb directories
                guard url.pathExtension == "tmb",
                      FolderContents.isFolder(url)
                else { continue }

                // Don't recurse into .tmb packages
                enumerator.skipDescendants()

                // Skip if already tracked in the library: a package where its
                // row says it is, or one elsewhere whose name's rows all have
                // their own. The walk's level tells how many of the path's
                // last parts are library folders, so the disk is asked only
                // about a package found elsewhere.
                var missing: Book?
                if let rows = rowsByPackage[url.lastPathComponent] {
                    let folder = url.pathComponents.dropLast().suffix(enumerator.level - 1).joined(separator: "/")
                    guard !rows.contains(where: { library.books[$0].folderPath == folder }),
                          let astray = rows.first(where: { isAstray(library.books[$0]) }) else { continue }
                    missing = library.books[astray]
                }

                // Skip if a kept row owns it: adopting it would show the
                // book twice once a newer TextMouth reads that row.
                if !keptPackages.isEmpty, keptPackages.owns(
                    folderPath: libraryFolderPath(ofPackageAt: url, libraryDirectory: libraryDir),
                    tmbDirectoryName: url.lastPathComponent
                ) { continue }

                // Skip a duplicate's new copy whose question waits, or was
                // never answered: adopting it would keep a copy the listener
                // never chose to keep. The launch's repair sets it aside once
                // no question waits for it. One in the cloud decides nothing.
                if passesOverUnansweredDuplicate(at: url, of: missing, access: access, skips: skips, unanswered: unanswered) {
                    // A package that is itself in the cloud, as Remove
                    // Download leaves it, can be any book.
                    if access.isInCloud(url) { onLeftOut() }
                    continue
                }

                let orphan: (book: Book, recordedFolderPath: String)
                do {
                    guard let found = try orphanedBook(in: url, libraryDirectory: libraryDir, access: access) else {
                        continue
                    }
                    orphan = found
                } catch {
                    onLeftOut()
                    if DatalessFiles.isDownloadRefusal(error) {
                        skips?.record(package: url, of: missing)
                    } else {
                        DiagnosticLog.event(
                            .storage,
                            "ORPHAN_RECORD_UNREADABLE: \(url.lastPathComponent): \(error.localizedDescription)"
                        )
                    }
                    continue
                }

                // Look only among this name's rows. A move of the whole
                // library should not scan the whole index for each package.
                if let rows = rowsByPackage[url.lastPathComponent],
                   let row = rows.first(where: { library.books[$0].id == orphan.book.id }) {
                    // A Finder copy beyond the library's folder limit
                    // cannot be listed. It must not displace a usable one.
                    let path = orphan.book.folderPath
                    guard BookFolder.isValidLibraryPath(path),
                          path.split(separator: "/").count <= BookFolder.maxDepth else { continue }
                    let written = recordWrittenTime(inPackageAt: url)
                    if let prior = moved[row] {
                        // Break ties consistently even if enumeration changes.
                        if prior.written > written || (prior.written == written && prior.book.folderPath <= orphan.book.folderPath) {
                            continue
                        }
                    }
                    moved[row] = (orphan.book, written, orphan.recordedFolderPath != orphan.book.folderPath)
                    continue
                }

                // A second copy of a book the library lists by this ID is
                // left as it is (ST04). Of two packages naming a book only
                // this walk adopted, the one whose record was written later
                // is the book, whichever the folder lists first, as when an
                // index rebuilt from the packages finds Replace Existing's
                // old copy put back beside its replacement.
                if let row = library.books.firstIndex(where: { $0.id == orphan.book.id }) {
                    let written = recordWrittenTime(inPackageAt: url)
                    var left = url.lastPathComponent
                    if let earlier = adoptedHere[orphan.book.id], written > earlier.recordWritten {
                        left = earlier.package
                        library.books[row] = orphan.book
                        adoptedHere[orphan.book.id] = (package: url.lastPathComponent, recordWritten: written)
                        let needsFix = orphan.recordedFolderPath != orphan.book.folderPath
                        folderPathFixes[orphan.book.id] = needsFix ? orphan.book : nil
                    }
                    DiagnosticLog.event(
                        .storage,
                        "ORPHAN_ID_LISTED: \(left): its record names a book the library lists "
                            + "in another package, so it was left as it is"
                    )
                    continue
                }

                // A copy of a book that the library listed before the walk
                // stays out, as an import a crash cut short leaves one: its
                // index knows of no second copy. Two copies that this walk
                // both finds, as an index rebuilt from the packages does, are
                // both listed. Nothing says there which was a book, and one
                // kept with Keep Both would be lost to the listener with its
                // place and bookmarks, though its package is still here.
                guard !library.books.contains(where: {
                    !$0.isFeedItem && $0.md5Hash == orphan.book.md5Hash && adoptedHere[$0.id] == nil
                }) else {
                    DiagnosticLog.event(
                        .storage,
                        "ORPHAN_COPY_LISTED: \(url.lastPathComponent): the library lists a book with its checksum, so it was left as it is"
                    )
                    continue
                }
                library.books.append(orphan.book)
                adopted += 1
                adoptedHere[orphan.book.id] = (
                    package: url.lastPathComponent,
                    recordWritten: recordWrittenTime(inPackageAt: url)
                )

                // Update the bookInfo.json folderPath if it was empty but the .tmb
                // lives inside a subfolder (common with orphans from zip imports)
                if orphan.recordedFolderPath != orphan.book.folderPath {
                    folderPathFixes[orphan.book.id] = orphan.book
                }
            }
            var followed: [String: Set<String>] = [:]
            for (row, candidate) in moved where isAstray(library.books[row]) {
                let book = candidate.book
                let package = packagePlace(of: book, in: libraryDir)
                guard recordWrittenTime(inPackageAt: package) == candidate.written,
                      candidate.written != .min else { continue }
                // The folder may have gone along (B381). TextMouth leaves an empty one where it was, and writes the new place
                // in the records. In the Finder, books can also be moved out of a folder that stays.
                let listed = library.books[row]
                if !candidate.needsFix || access.isGone(packagePlace(of: listed, in: libraryDir).deletingLastPathComponent()) {
                    followed[listed.folderPath, default: []].insert(book.folderPath)
                }
                library.books[row].fileLocation = book.fileLocation
                adopted += 1
                if candidate.needsFix { folderPathFixes[book.id] = book }
                DiagnosticLog.event(
                    .storage,
                    "PACKAGE_FOLLOWED: \(book.tmbDirectoryName): its row named a place it had been moved from"
                )
            }
            library.followBooks(followed)
            // Another Mac may have saved a place or notes during the walk.
            // Amend only the folder of the current record in this library.
            for book in folderPathFixes.values {
                let package = packagePlace(of: book, in: libraryDir)
                guard var record = try? StoredBookRecord.read(from: package).info,
                      record.metadata.bookID == book.id, record.metadata.folderPath != book.folderPath else { continue }
                record.metadata.folderPath = book.folderPath
                record.state.revision = BookState.revision(after: record.state.revision ?? 0)
                _ = try? record.saveRecord(to: package)
            }

            if adopted > 0 {
                DiagnosticLog.event(.storage, "ORPHANS_ADOPTED: \(adopted)")
            }
            return adopted
        }
    }

    /// Whether the adoption passes over the package at `url` because it
    /// holds a duplicate question's marker (`DuplicateQuestionMarker`): a
    /// new copy whose question waits, or was never answered. Such a package
    /// is recorded in `unanswered`, for the launch's repair to set aside, only
    /// when its folder and the marker are both on this Mac. When either is in
    /// the cloud, another Mac sharing the library may still be asking that
    /// question, so it is counted in `skips` instead and decided at a launch
    /// that finds it here (FR02); a marker that cannot be looked for without
    /// a download counts so too, as the record would. `book` is the book
    /// whose row names the package, if any, by which it is counted.
    private static func passesOverUnansweredDuplicate(
        at url: URL,
        of book: Book?,
        access: MaintenanceFileAccess,
        skips: CloudSkips?,
        unanswered: UnansweredDuplicates?
    ) -> Bool {
        let marker = DuplicateQuestionMarker.url(in: url)
        guard access.presence(of: marker) != .absent else { return false }
        if access.isInCloud(url) || access.isInCloud(marker) {
            skips?.record(package: url, of: book)
        } else {
            unanswered?.record(url)
        }
        return true
    }

    /// Where `book`'s package belongs in the library folder `libraryDir`, as its row says.
    private static func packagePlace(of book: Book, in libraryDir: URL) -> URL {
        TextMouthPaths.tmbPath(folderPath: book.folderPath, tmbName: book.tmbDirectoryName, in: libraryDir)
    }

    /// When the record in the package at `url` was last written, in
    /// nanoseconds since 1970 (`FileStamp`); the earliest time there is when
    /// it cannot be examined.
    private static func recordWrittenTime(inPackageAt url: URL) -> Int64 {
        FileStamp(of: TextMouthPaths.bookInfoPath(in: url))?.modificationTimeNanoseconds ?? .min
    }

    /// The library folder the package at `url` is in, relative to
    /// `libraryDir`: "" at the top of the library, "Science Fiction/Author"
    /// for Library/Science Fiction/Author/Book.tmb. Symbolic links are
    /// resolved so /tmp and /private/tmp paths match consistently.
    private static func libraryFolderPath(ofPackageAt url: URL, libraryDirectory libraryDir: URL) -> String {
        let resolvedLibrary = libraryDir.resolvingSymlinksInPath().path
        let resolvedParent = url.deletingLastPathComponent().resolvingSymlinksInPath().path
        return resolvedParent
            .replacingOccurrences(of: resolvedLibrary, with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// The book the orphaned package at `url` holds, as its bookInfo.json
    /// describes it and placed in the library folder the package is in, with
    /// the folder path the record names; nil when it holds none to adopt: it
    /// has no record, its book was taken out with Remove from Library Only, or
    /// it has no book file.
    /// - Throws: a download refusal (`DatalessFiles.isDownloadRefusal`) when
    ///   the package, its record, or its removal marker is in the cloud, or
    ///   its book file can't be looked for without a download (FR02), and the
    ///   failure to read a record that is there. Nothing is decided about the
    ///   package then.
    static func orphanedBook(
        in url: URL,
        libraryDirectory libraryDir: URL,
        access: MaintenanceFileAccess
    ) throws -> (book: Book, recordedFolderPath: String)? {
        let record = TextMouthPaths.bookInfoPath(in: url)
        let marker = TextMouthPaths.removedFromLibraryMarkerPath(in: url)
        if let inCloud = [url, record, marker].first(where: access.isInCloud) {
            throw MaintenanceFileAccess.refusal(of: inCloud)
        }

        // Try to load bookInfo.json from the orphaned .tmb
        let info: BookInfo
        do {
            info = try access.read(record) { try BookInfo.load(from: url) }
        } catch {
            // Without a record, as an import cut short leaves it, it is no book.
            if access.isGone(record) { return nil }
            throw error
        }

        // The user removed this book from the library; it stays out.
        if RemovedFromLibraryMarker.retires(info.metadata.bookID, in: url) { return nil }

        // Find the actual book file inside the .tmb: the one its record
        // names, since a DAISY book's package holds many files (TODO
        // I02); for a record naming none there, the first entry that is
        // not metadata or cache (a removal marker naming some other book
        // included), nor what a stopped save left (B182)
        let tmbContents: [String]
        do {
            tmbContents = try access.read(url) { try FileManager.default.contentsOfDirectory(atPath: url.path) }
        } catch where DatalessFiles.isDownloadRefusal(error) {
            throw error
        } catch {
            tmbContents = []
        }
        // A stopped first download may have saved its pointer before
        // the record changed from the placeholder to the real name.
        let recordedName = StoreFetch.sourceName(in: url, recorded: info.metadata.originalFileName)
            ?? info.metadata.originalFileName
        // Neither a reserved spelling nor a hidden name can disqualify the
        // very file named by the record. Keep all the other exclusions,
        // including content.md.
        let canBeSource = PackageFileNames.isPackageContentName(recordedName, source: recordedName)
        let bookFileName = tmbContents.contains(recordedName) && canBeSource
            ? recordedName
            : EPUBParser.withoutStrays(tmbContents.filter(isPackageContentName), in: url).first

        // A package that holds a sync pointer and no book file is a book
        // another device has, not fetched yet (FR43): it is kept as a
        // placeholder, its file named as its record names it.
        let isPlaceholder = bookFileName == nil
            && canBeSource
            && StoreFetch.pointer(in: url) != nil
        guard let fileName = bookFileName ?? (isPlaceholder ? recordedName : nil) else { return nil }
        let bookFile = url.appendingPathComponent(fileName)
        switch access.presence(of: bookFile) {
        case .absent:
            if isPlaceholder { break }
            return nil
        case .inCloud:
            throw MaintenanceFileAccess.refusal(of: bookFile)
        case .present:
            break
        }

        let folderPath = libraryFolderPath(ofPackageAt: url, libraryDirectory: libraryDir)

        // Build the Book from bookInfo.json metadata and state, every field
        // the record holds included, its text cache's fingerprints too. A
        // package in the Library folder is a library book, whatever feed its
        // record names (FR11).
        var book = Book(
            record: info,
            filePath: bookFile.path,
            folderPath: folderPath,
            tmbDirectoryName: url.lastPathComponent,
            home: .shared
        ).placedInLibraryFolder()
        // The walk can spell the way to the library otherwise than every other
        // row does, past a link or as /private/var for /var.
        book.filePath = packagePlace(of: book, in: libraryDir).appendingPathComponent(fileName).path
        return (book, info.metadata.folderPath)
    }

    /// Recreates folder rows for every folder a book lives in, its ancestors
    /// included, and, when `includingFoldersOnDisk`, for the folders on disk
    /// as well. Only the library index records folder rows, so when it holds
    /// none to go by, the directories under the library directory are the
    /// best remaining evidence of the user's folders. Without rows, books in
    /// folders would be unreachable from the Folders view, and Rebuild Library
    /// Index would save a library whose folders had vanished.
    ///
    /// Which folders count is the caller's choice:
    /// - The folders on disk too (the default), when there is no complete
    ///   folder list: recovery with missing or unreadable folder rows
    ///   (`LibraryViewModel.buildProvisionalLibrary()`), and the startup
    ///   repair of a library that began with no books and no folders, its
    ///   library.json missing or empty.
    /// - Only the folders books name, for the startup repair of every other
    ///   library, whose index records the user's folders: a book never lies
    ///   in a folder with no row, while a directory with no row, such as one
    ///   a deleted folder left behind, stays out. The disk is not walked.
    ///
    /// Package directories, their contents, and hidden entries are skipped.
    /// Paths deeper than `BookFolder.maxDepth`, names folder creation refuses,
    /// and folders equivalent to an existing row are left out. Returns the
    /// number of rows added; running it again adds none.
    @discardableResult
    static func adoptLibraryFolders(
        library: inout Library,
        libraryDirectory: URL = TextMouthPaths.libraryDir,
        includingFoldersOnDisk: Bool = true
    ) -> Int {
        guard library.belongsToSharedLibrary else { return 0 }
        var paths = includingFoldersOnDisk ? folderDirectoryPaths(in: libraryDirectory) : []
        for book in library.books where !book.folderPath.isEmpty {
            let components = book.folderPath.components(separatedBy: "/")
            for depth in 1...components.count {
                paths.insert(components.prefix(depth).joined(separator: "/"))
            }
        }

        // Parents first, so every row's parent already exists when it is added.
        let parentsFirst = paths.sortedStably { lhs, rhs in
            let lhsDepth = lhs.components(separatedBy: "/").count
            let rhsDepth = rhs.components(separatedBy: "/").count
            return lhsDepth == rhsDepth ? lhs < rhs : lhsDepth < rhsDepth
        }
        var added = 0
        for path in parentsFirst where library.existingFolder(equivalentTo: path) == nil {
            var components = path.components(separatedBy: "/")
            let name = components.removeLast()
            let parentPath = components.joined(separator: "/")
            if (try? library.createFolderThrowing(name: name, parentPath: parentPath)) != nil {
                added += 1
            }
        }
        return added
    }

    /// Lists the folders Add Feed made after the last save (B381), under the IDs in the records.
    /// A repair may already have given one a temporary ID in `adopted`. Only paths found by the
    /// library scan qualify. Never use a path from a feed record to reach the disk.
    static func adoptFolders(
        madeFor records: [FeedRecord], library: inout Library, adopted: Set<UUID> = [],
        libraryDirectory: URL = TextMouthPaths.libraryDir
    ) -> Int {
        guard !records.isEmpty else { return 0 }
        var onDisk = library
        adoptLibraryFolders(library: &onDisk, libraryDirectory: libraryDirectory)
        var listed = Set(library.folders.map(\.id))
        let scanned = onDisk.folders.dropFirst(library.folders.count)
        var unlisted = scanned.dictionaryKeepingFirst { ($0.fullPath, $0) }
        let byName = scanned.grouped(by: \.name)
        var temporary = library.folders.indices.filter { adopted.contains(library.folders[$0].id) }
            .dictionaryKeepingFirst { (library.folders[$0].fullPath, $0) }
        var found = 0
        for record in records.sortedStably(by: { $0.feed.subscribedDate < $1.feed.subscribedDate }) {
            let feed = record.feed
            guard !listed.contains(feed.folderID) else { continue }
            let path: String
            if let made = record.createdFolder {
                guard made.id == feed.folderID else { continue }
                path = made.path
            } else {
                // Earlier records have only the name. Never choose between two groups with that name.
                let names = FeedFolderNaming.candidates(for: FeedFolderNaming.baseName(for: feed.title))
                guard let matches = names.firstResult({ name in
                    let same = byName[name]?.filter { unlisted[$0.fullPath] != nil } ?? []
                    return same.isEmpty ? nil : same
                }), matches.count == 1, let match = matches.first else { continue }
                path = match.fullPath
            }
            if let index = temporary.removeValue(forKey: path) {
                library.folders[index] = library.folders[index].withID(feed.folderID)
            } else {
                guard let folder = unlisted.removeValue(forKey: path) else { continue }
                // Include each missing ancestor once, parents first.
                var parents: [BookFolder] = []
                while let parent = unlisted.removeValue(forKey: parents.last?.parentPath ?? folder.parentPath) {
                    parents.append(parent)
                }
                // A parent can itself belong to a feed read later.
                for parent in parents.reversed() {
                    temporary[parent.fullPath] = library.folders.count
                    library.folders.append(parent)
                }
                library.folders.append(folder.withID(feed.folderID))
            }
            listed.insert(feed.folderID)
            found += 1
        }
        return found
    }

    /// Relative paths of the folder directories under `libraryDirectory`:
    /// directories that are not packages, not inside a package, not hidden,
    /// and no deeper than a folder row can be.
    ///
    /// The walk leaves dataless folders in the cloud (FR02): a folder that
    /// cannot be listed without downloading is still found by its parent's
    /// listing, and only the folders inside it wait until it is on this Mac.
    private static func folderDirectoryPaths(in libraryDirectory: URL) -> Set<String> {
        DatalessFiles.withoutDownloading {
            guard !DataDirectoryLocation(libraryDirectory).overlapsTemporaryBooks else { return [] }
            guard let enumerator = FileManager.default.enumerator(atPath: libraryDirectory.path) else {
                return []
            }
            var paths = Set<String>()
            while let relativePath = enumerator.nextObject() as? String {
                // Attributes come from lstat, so a symbolic link is never followed.
                guard (enumerator.fileAttributes?[.type] as? FileAttributeType) == .typeDirectory else {
                    continue
                }
                let name = (relativePath as NSString).lastPathComponent
                let depth = relativePath.components(separatedBy: "/").count
                if name.hasPrefix(".") || name.lowercased().hasSuffix(".tmb") || depth > BookFolder.maxDepth {
                    enumerator.skipDescendants()
                    continue
                }
                paths.insert(relativePath)
            }
            return paths
        }
    }
}
