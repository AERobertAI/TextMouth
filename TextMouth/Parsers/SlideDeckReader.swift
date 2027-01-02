import Foundation
import TextMouthBase

// MARK: - Reading a Slide Deck's File

/// Reads the file of a slide deck (`BookFormat.slides`) into the slide
/// model, whatever kind of file it is. The kind is decided by the file's
/// bytes and never by its name, so a PowerPoint deck saved under an
/// OpenDocument name, or the other way round, reads as what it is:
/// - a ZIP archive that holds an Office Open XML main part is read as a
///   PowerPoint presentation (`PPTXDeckReader`: .pptx, .ppsx, .pptm, .potx);
/// - a ZIP archive that holds `content.xml` is read as an OpenDocument
///   presentation (`ODPDeckReader`: .odp);
/// - a file that is not an archive is read as a flat OpenDocument
///   presentation (.fodp), one XML document;
/// - a compound file is refused by the password's own sentence when it
///   holds an encrypted package (a presentation saved with a password), and
///   is otherwise read as a PowerPoint 97-2003 presentation
///   (`LegacyPowerPointSlides`: .ppt, .pps, .pot).
///
/// A presentation saved with a password and unlocked for now
/// (`UnlockedSources`) is read from its plain package in memory.
package enum SlideDeckReader {

    /// The deck in the file at `url`.
    /// - Throws: `FileImportError.noTextToRead` for an empty file,
    ///   `PasswordProtectedDocument` for a deck locked by a password,
    ///   `SlideDeckError` for a file that is no deck TextMouth reads, is
    ///   damaged, or has too many slides, `DocumentTooLargeError` for one
    ///   that holds more than TextMouth reads from one document, the file
    ///   system's error for a file that cannot be read, and
    ///   `ImportCancelled` when the import is cancelled.
    package static func deck(at url: URL) throws -> SlideDeck {
        let budget = SlideReadingBudget()
        switch try container(at: url) {
        case .package(let package):
            // Each reader says nil of a package that is not its kind.
            if let deck = try PPTXDeckReader.deck(in: package, budget: budget) { return deck }
            try DocumentSourceCheck.refuseEncryptedOpenDocument(at: url)
            if let deck = try ODPDeckReader.deck(in: package, budget: budget) { return deck }
            throw SlideDeckError.unreadable
        case .flatDocument(let data):
            return try ODPDeckReader.deck(ofFlatDocument: data, budget: budget)
        case .compoundFile(let data):
            return try LegacyPowerPointSlides.deck(in: data, budget: budget)
        }
    }

    /// The title and author the deck at `url` names in its own properties,
    /// each empty when it names none, read without reading its slides; nil
    /// when the file cannot be read as a deck at all. Reading names never
    /// fails an import: the reading of the slides gives the refusal.
    /// - Throws: `ImportCancelled`, and no other error.
    package static func names(at url: URL) throws -> (title: String, author: String)? {
        guard let held = try ImportCancellation.attempt({ try container(at: url) }) else { return nil }
        switch held {
        case .package(let package):
            // A PowerPoint package's core properties, or else an
            // OpenDocument package's metadata part.
            return try PPTXDeckReader.names(in: package) ?? ODPDeckReader.names(in: package)
        case .flatDocument(let data):
            return try ODPDeckReader.names(ofFlatDocument: data)
        case .compoundFile(let data):
            return LegacyOfficeNames.names(in: data)
        }
    }

    // MARK: The Kind of File

    /// What holds a deck.
    private enum Container {
        /// A ZIP package, of either format.
        case package(ODTDocumentReader.Package)
        /// One XML document, read whole.
        case flatDocument(Data)
        /// A compound file that holds no encrypted package, read whole: a
        /// PowerPoint 97-2003 presentation, if it is a presentation at all.
        case compoundFile(Data)
    }

    /// The first bytes of a ZIP archive, whichever record it begins with.
    private static let zipSignature: [UInt8] = [0x50, 0x4B]

    /// The container of the deck at `url`, by its first bytes.
    /// - Throws: `PasswordProtectedDocument` for a package locked by a
    ///   password, `SlideDeckError.unreadable` for an archive that cannot be
    ///   opened, and, for a file that is no archive, what
    ///   `DocumentByteLimit.contents(of:)` throws (a compound file is held
    ///   to `LegacyPowerPointSlides.byteLimit`).
    private static func container(at url: URL) throws -> Container {
        // A deck unlocked for now is a compound file on disk and a plain
        // package in memory: the package is what is read.
        if UnlockedSources.isUnlocked(url) {
            return .package(try package(at: url))
        }
        let leading = try leadingBytes(of: url, count: CompoundFile.signature.count)
        guard !leading.isEmpty else { throw FileImportError.noTextToRead }
        if leading.starts(with: zipSignature) {
            // An archive is not read whole, so it is not held to the byte
            // limit: a deck's pictures and films make it large, and only
            // its XML parts are read, each within the limit.
            return .package(try package(at: url))
        }
        if leading.elementsEqual(CompoundFile.signature) {
            // A presentation saved with a password, or one of PowerPoint
            // 97-2003, whose pictures are in the same file as its words: it
            // is read whole, within a limit of its own.
            let data = try LegacyPowerPointSlides.contents(of: url)
            if OfficeCryptoDecryptor.isEncryptedPackage(data) { throw PasswordProtectedDocument() }
            return .compoundFile(data)
        }
        return .flatDocument(try DocumentByteLimit.contents(of: url))
    }

    /// The same first bytes as the slide reader distinguish a legacy
    /// presentation from an unlocked or ordinary ZIP package.
    package static func pictures(at url: URL) throws -> any BookPictureSource {
        if !UnlockedSources.isUnlocked(url),
           try leadingBytes(of: url, count: CompoundFile.signature.count).elementsEqual(CompoundFile.signature) {
            return try OfficeArtPictures(at: url, slides: true)
        }
        return try OfficePictures(at: url, format: .slides)
    }

    /// The ZIP package at `url`, of either format: opened as any package,
    /// with no media type asked of it, since its kind is not yet known.
    private static func package(at url: URL) throws -> ODTDocumentReader.Package {
        try ODTDocumentReader.Package(at: url, mediaType: nil, unreadable: SlideDeckError.unreadable)
    }

    /// The first `count` bytes of the file at `url`, fewer when it is shorter.
    /// - Throws: the file system's error for a file that cannot be read.
    private static func leadingBytes(of url: URL, count: Int) throws -> [UInt8] {
        let handle = try FileHandle(forReadingFrom: url.resolvingSymlinksInPath())
        defer { try? handle.close() }
        return [UInt8](try handle.read(upToCount: count) ?? Data())
    }

}

// MARK: - A Slide Deck as a Book

/// Reads a slide deck as a book (FMT33, FMT36): the deck's file into the
/// slide model (`SlideDeckReader`), the model into the HTML of a book
/// (`SlideBookWriter`), and that into Markdown by the converter every HTML
/// book goes through, for the Markdown cache and for the direct reader
/// alike.
package enum SlideBookReader {

    /// The Markdown of the deck at `url`, as the Markdown cache holds it.
    /// - Parameter includesPages: whether each slide begins a page.
    /// - Throws: what `SlideDeckReader.deck(at:)` throws.
    package static func extractMarkdown(from url: URL, includesPages: Bool = true) throws -> String {
        try extract(from: url, includesPages: includesPages).markdown
    }

    /// Carry omissions through the conversion without adding them to the slides.
    package static func extract(from url: URL, includesPages: Bool) throws -> (markdown: String, report: ExtractionReport) {
        let deck = try SlideDeckReader.deck(at: url)
        // Cancel is heard between the steps of a very large deck's reading.
        try ImportCancellation.throwIfCancelled()
        let markdown = try HTMLToMarkdownConverter.convert(
            SlideBookWriter.html(of: deck, includesPages: includesPages), includesPages: includesPages
        )
        return (markdown, deck.report)
    }

    /// The deck at `url` for the direct reader: titled by its own
    /// properties, or else by its file's name, with an unknown author when
    /// it names none.
    package static func parse(url: URL) throws -> DocumentContent {
        let deck = try SlideDeckReader.deck(at: url)
        let named = names(title: deck.title, author: deck.author)
        let title = named.title.isEmpty ? url.deletingPathExtension().lastPathComponent : named.title
        let markdown = try HTMLToMarkdownConverter.convert(SlideBookWriter.html(of: deck, includesPages: true))
        let content = try MarkdownDocParser.parse(markdown: markdown, title: title, tables: TableExtraction.current?.lines())
        return DocumentContent(
            title: title, author: named.author.isEmpty ? AuthorPlaceholder.unknownAuthor : named.author, chapters: content.chapters
        )
    }

    /// The title and author the deck at `url` names, each empty when it
    /// names none or cannot be read: what an import lists the book by.
    /// - Throws: `ImportCancelled`, and no other error.
    package static func readMetadata(from url: URL) throws -> (title: String, author: String) {
        guard let named = try SlideDeckReader.names(at: url) else { return ("", "") }
        return names(title: named.title, author: named.author)
    }

    // MARK: Names

    /// The titles PowerPoint writes into a deck's properties by itself,
    /// which name no deck: its own stand-in, in lowercase.
    private static let standInTitles: Set<String> = ["powerpoint presentation"] // l10n: no (the English title PowerPoint itself writes into a file, compared in lowercase)

    /// `title` and `author` tidied, and the title emptied when it is one
    /// PowerPoint wrote by itself ("PowerPoint Presentation", or "Slide 1",
    /// the first slide's stand-in title), so that such a deck is listed by
    /// its file's name, which its owner chose.
    package static func names(title: String, author: String) -> (title: String, author: String) {
        let tidyTitle = SlideBookWriter.tidied(title)
        let lowered = tidyTitle.lowercased()
        let isStandIn = standInTitles.contains(lowered)
            || (lowered.hasPrefix("slide ") && lowered.dropFirst("slide ".count).allSatisfy(\.isNumber))
        return (isStandIn ? "" : tidyTitle, SlideBookWriter.tidied(author))
    }
}
