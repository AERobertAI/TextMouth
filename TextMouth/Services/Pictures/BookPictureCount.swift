import Foundation
import TextMouthBase
import TextMouthParsers

extension BookFormat {
    /// A single choice for both menus, listing, loading, and writing a
    /// cache from a synced record. Looking up the reader opens no file.
    var pictureReader: ((URL) throws -> any BookPictureSource)? {
        switch self {
        case .epub: return { try EPUBPictures(url: $0) }
        case .pdf, .picture: return { try RenderedPictures(at: $0, format: self) }
        case .comic: return { try ComicPictures(at: $0) }
        case .fictionBook: return { try FictionBookParser.pictures(at: $0) }
        case .mobi:
            return { url in
                if try KFXPictures.isContainer(at: url) { return try KFXPictures(at: url) }
                return try KindlePictures(url: url)
            }
        case .kfx: return { try KFXPictures(at: $0) }
        case .daisy: return { try DAISYPictures(at: $0) }
        case .rtf, .rtfd, .doc, .wordml, .odt:
            // Some programs give rich text or Word XML a .doc extension.
            // The picture reader must follow the same evidence as the text.
            return { url in
                switch try DocumentHTMLReader.reading(of: url, bookFormat: self) {
                case .rtf, .rtfd: return try RichTextPictures(at: url, format: self)
                case .wordml: return try WordMLPictures(at: url)
                case .doc: return try OfficeArtPictures(at: url)
                case .odt: return try OfficePictures(at: url, format: .odt)
                case nil: return InlinePictures()
                }
            }
        case .html, .markdown: return { _ in InlinePictures() }
        case .webarchive: return { WebArchivePictures(at: $0) }
        case .slides: return { try SlideDeckReader.pictures(at: $0) }
        case .docx: return { try OfficePictures(at: $0, format: self) }
        case .iworkPages, .iworkKeynote, .iworkNumbers: return OfficePictures.iWork(at:)
        default: return nil
        }
    }
}

extension Book {
    /// A source the describer can open, and a package to keep its record.
    /// The command and every later reading of that record agree on both.
    nonisolated var supportsPictureDescriptions: Bool {
        format.pictureReader != nil && !tmbDirectoryName.isEmpty
    }

    /// The reading and the edition it came from. A package can hold
    /// a newer record than the library row, or no fingerprint at all.
    func pictureFingerprint(access: MaintenanceFileAccess) -> TextCacheFingerprint? {
        BookTextEditSessions.recordedTextCacheFingerprint(of: self, access: access) ?? textCacheFingerprint
    }

    /// The most recent text this command may use. Check it before
    /// reading any links and again when the journal takes its copy.
    func pictureTextDigest(edit: String?, access: MaintenanceFileAccess) -> String? {
        edit ?? pictureFingerprint(access: access)?.cache.digest
    }

    /// Apply the same size and reference limits before listing pictures
    /// in Book Settings or in the command. Neither downloads a cloud file
    /// or follows an editor's link that a rewrite could detach.
    func pictureText(at cache: URL, expectedDigest: String? = nil, access: MaintenanceFileAccess = .live) throws -> String {
        guard PackageFileBeforeInstall.regularFileStamp(cache) != nil else { throw LibraryEditFailure(message: PictureWording.tryAgain) }
        return try access.read(cache) {
            let bytes = try DocumentByteLimit.contents(of: cache)
            guard let text = ContentMarkdown.exactText(of: bytes) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
            if let expectedDigest, access.hasher.digestOfData(bytes) != expectedDigest { throw EditedTextKept(bookTitle: title) }
            try PictureMarkdown.checkForDescriptions(text)
            return text
        }
    }

    /// A document whose text came from page recognition must reuse it.
    /// For iWork, only the package can tell an object file from a preview.
    func picturePages() throws -> (any PagePictureSource)? {
        guard HeldTextReading.formats.contains(format) || format.isIWork else { return nil }
        return try format.pictureReader?(bookFileURL) as? any PagePictureSource
    }

    /// A stored EPUB needs the same bases its chapter reader used. Other
    /// books have whole references, even when they have no chapter markers.
    func pictureTexts(in markdown: String) throws -> [BookPictureText] {
        let sections = ContentMarkdown.splitChapters(markdown)
        guard format == .epub else {
            return sections.isEmpty ? [(markdown, "")] : sections.map { ($0.content, "") }
        }
        let paths = try EPUBParser.prepareBook(url: bookFileURL).chapters.map(\.path)
        guard sections.count == paths.count else { throw CocoaError(.fileReadCorruptFile) }
        return zip(sections, paths).map { ($0.content, $1) }
    }
}

/// The Pictures line of Book Settings (FR62): how many pictures a book has,
/// and how many of them have no description. Decoration and ornaments, which
/// the book's text leaves silent, are not counted.
enum BookPictureCount {
    /// A Markdown page can supply an inline picture but does not mark
    /// every picture in the text. Its total would be misleading.
    static let formats = Set(BookFormat.allCases.filter { $0 != .markdown && $0.pictureReader != nil })

    /// The line's value for `book`, "12, 3 without a description"; nil when the
    /// book shows no picture, or its text doesn't tell. Reads the stored text
    /// off the main thread, and downloads nothing.
    static func line(for book: Book) async -> String? {
        // A text from an older reader may lack the notes the count goes by.
        guard formats.contains(book.format), !book.tmbDirectoryName.isEmpty, !PageReaderVersions.isDueForPages(book) else { return nil }
        let package = book.tmbDirectory
        let hasReaderVersion = PageReaderVersions.current(for: book.format) != nil
        return await OffMainWork.run {
            guard !book.isPasswordProtected else { return nil }
            guard let markdown = try? book.pictureText(at: TextMouthPaths.contentMarkdownPath(in: package)) else { return nil }
            // Before a requested reading, KFX names only the pictures
            // with author text. A note or a caption identifies a later text.
            if !markdown.contains(MarkdownPictureMarker.prefix) {
                if book.format == .kfx { return nil }
                // An AZW file can contain that same KFX text. Read only
                // its local header when an author-only count is in doubt.
                if book.format == .mobi, markdown.contains("](<>)") {
                    let kfx = try? DatalessFiles.withoutDownloading { try KFXPictures.isContainer(at: book.bookFileURL) }
                    guard kfx == false else { return nil }
                }
            }
            let count = PictureMarkdown.count(in: markdown, wordless: PictureDescriptionStore.wordlessPictures(in: package))
            // Nothing says how old the text of such a format is: one with silent
            // pictures and no note may be from before the notes.
            if !hasReaderVersion, count.hasSilent, !count.hasNotes { return nil }
            return PictureWording.count(all: count.all, undescribed: count.undescribed)
        }
    }
}
