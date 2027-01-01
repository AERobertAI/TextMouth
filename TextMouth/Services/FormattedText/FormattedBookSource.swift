import Foundation
import TextMouthArchives
import TextMouthBase
import TextMouthParsers
import ZIPFoundation

// MARK: - The Book's Own Files (FR78's phase 5)

/// Where the formatted Book content finds a book's own documents and files:
/// the pictures, tables, MathML, footnote links, and style that the reading
/// text leaves out. Only four kinds of book have documents a web view can
/// show: an EPUB, an HTML book, a web archive, and a DAISY 2.02 book. Every
/// other book, and every chapter whose own document does not line up with
/// its reading text (`FormattedTextAlignment`), is shown as TextMouth
/// writes it (`FormattedChapterWriter`, `FormattedMarkdownWriter`).
///
/// The page asks for a file by an address of TextMouth's own scheme,
/// `textmouth-page://book/own/<path>`, where `<path>` is the file's path
/// inside the book. The path rule (`bookPath(of:)`) is the one door: a path
/// that would leave the book is no path at all.
struct FormattedBookSource: Equatable, Sendable {
    /// What holds the book's documents.
    enum Kind: Equatable, Sendable {
        /// An EPUB: a ZIP archive whose reading order names one document
        /// for each chapter.
        case epub
        /// An HTML book: one file, which is its one document.
        case htmlFile
        /// A web archive: the main page Safari saved.
        case webArchive
        /// A DAISY 2.02 book, a ZIP archive or a folder, whose content
        /// documents are HTML. (A DAISY 3 book's DTBook is not HTML, and
        /// has no documents to show.)
        case daisy
    }

    /// What holds the book's documents.
    var kind: Kind
    /// The book's own file, or folder, in its package.
    var fileURL: URL
    /// The book, which names its map in the Caches folder.
    var bookID: UUID
    private(set) var home: LibraryHome = .shared
    /// How an HTML book's bytes are read aloud, so that its page shows the
    /// same letters.
    var encoding: TextFileDecoder.EncodingPolicy

    /// The source of `book`'s own documents, or nil for a book that has
    /// none to show: an audiobook, a book with a password, a book without a
    /// package, and every format but the four above. A braille book, an
    /// eBraille one among them, has none by the user's choice: its own
    /// documents hold braille cells, and the print the reading text gives
    /// is what the view shows.
    init?(_ book: Book) {
        guard let kind = Self.kind(of: book.format), !book.isPasswordProtected, !book.tmbDirectoryName.isEmpty else { return nil }
        self.kind = kind
        fileURL = book.bookFileURL
        bookID = book.id
        home = book.home
        encoding = book.textEncodingRecord.policy
    }

    /// What holds the documents of a book of `format`; nil for a format
    /// that has none to show.
    static func kind(of format: BookFormat) -> Kind? {
        switch format {
        case .epub: return .epub
        case .html: return .htmlFile
        case .webarchive: return .webArchive
        case .daisy: return .daisy
        default: return nil
        }
    }

    /// A source of the file or folder at `fileURL`.
    init(kind: Kind, fileURL: URL, bookID: UUID = UUID(), encoding: TextFileDecoder.EncodingPolicy = .fallback) {
        self.kind = kind
        self.fileURL = fileURL
        self.bookID = bookID
        self.encoding = encoding
    }

    // MARK: The Path Rule

    /// The host of every address of the view.
    static let host = "book" // l10n: no (a URL's host)

    /// What begins the path of every address of a book's own file.
    static let ownPrefix = "/own/" // l10n: no (a URL's path)

    /// The address the view asks for the file at `path` of the book by; nil
    /// when `path` is no path inside a book (`isInsideTheBook`).
    static func url(forPath path: String) -> URL? {
        guard isInsideTheBook(path) else { return nil }
        // Each name escaped on its own, so a name's "?" or "#" stays part
        // of the path and its "/" never appears.
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/;?#%")
        let names = path.split(separator: "/", omittingEmptySubsequences: false).map {
            String($0).addingPercentEncoding(withAllowedCharacters: allowed)
        }
        guard !names.contains(nil) else { return nil }
        var components = URLComponents()
        components.scheme = FormattedTextLockdown.scheme
        components.host = host
        components.percentEncodedPath = ownPrefix + names.compactMap { $0 }.joined(separator: "/")
        return components.url
    }

    /// The path inside the book that `url` asks for, or nil when it asks
    /// for nothing of the book's: another scheme or host, a path that does
    /// not begin with `ownPrefix`, or a path with a name that would leave
    /// the book or name nothing (`isSafeName`). The names are read after
    /// their percent escapes are undone, so an escaped ".." or "/" is
    /// refused as a plain one is.
    static func bookPath(of url: URL?) -> String? {
        guard let url, url.scheme?.lowercased() == FormattedTextLockdown.scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.host == host else { return nil }
        let raw = components.percentEncodedPath
        guard raw.hasPrefix(ownPrefix) else { return nil }
        var names: [String] = []
        for piece in raw.dropFirst(ownPrefix.count).split(separator: "/", omittingEmptySubsequences: false) {
            guard let name = String(piece).removingPercentEncoding, isSafeName(name) else { return nil }
            names.append(name)
        }
        return names.isEmpty ? nil : names.joined(separator: "/")
    }

    /// The fragment of `url`, the part after "#", with its percent escapes
    /// undone; nil when it has none.
    static func fragment(of url: URL?) -> String? {
        guard let url, let fragment = URLComponents(url: url, resolvingAgainstBaseURL: false)?.fragment,
              !fragment.isEmpty else { return nil }
        return fragment
    }

    /// Whether `path` is a path inside a book: one name or more, parted by
    /// "/", each of them safe.
    static func isInsideTheBook(_ path: String) -> Bool {
        let names = path.split(separator: "/", omittingEmptySubsequences: false)
        return !names.isEmpty && names.allSatisfy { isSafeName(String($0)) }
    }

    /// Whether `name` may be one name of a path inside a book: not empty,
    /// not "." or "..", and without a slash of either kind or a control
    /// character (a NUL among them).
    static func isSafeName(_ name: String) -> Bool {
        guard !name.isEmpty, name != ".", name != ".." else { return false }
        return !name.unicodeScalars.contains {
            $0 == "/" || $0 == "\\" || CharacterSet.controlCharacters.contains($0)
        }
    }

    // MARK: Content Types

    /// The extensions of a document the view can show, in lower case.
    static let documentExtensions: Set<String> = ["html", "htm", "xhtml", "xht"] // l10n: no (file extensions)

    /// The content type the file at `path` is served with, judged by its
    /// extension. A document is XHTML when its extension says so, when the
    /// book is an EPUB (whose documents are XHTML whatever they are named),
    /// or when it begins as XML does, so a self-closing tag and MathML read
    /// as the book wrote them; a document that is not well formed is
    /// refused (`prepare`) and shown as TextMouth writes it.
    static func contentType(forPath path: String, data: Data, kind: Kind) -> String {
        let fileExtension = (path as NSString).pathExtension.lowercased()
        switch fileExtension {
        case "xhtml", "xht": return documentType(of: data, isXHTML: true) // l10n: no (file extensions)
        case "html", "htm": return documentType(of: data, isXHTML: kind == .epub) // l10n: no (file extensions)
        default: return otherTypes[fileExtension] ?? "application/octet-stream" // l10n: no (a MIME type)
        }
    }

    /// The content type of the document `data`, XHTML too when it begins as
    /// XML does. Bytes that are valid UTF-8 are read aloud as UTF-8, whatever
    /// they declare, so the type says it: WebKit goes by the document's
    /// declaration otherwise, and takes one without any for Windows-1252, and
    /// would show other letters than are spoken (B352).
    static func documentType(of data: Data, isXHTML: Bool) -> String {
        let type = isXHTML || beginsAsXML(data) ? xhtmlType : "text/html" // l10n: no (a MIME type)
        return String(data: data, encoding: .utf8) == nil ? type : type + "; charset=utf-8" // l10n: no (a MIME type)
    }

    /// The content type of an XHTML document.
    static let xhtmlType = "application/xhtml+xml" // l10n: no (a MIME type)

    /// The content types of the files a document asks for, by extension.
    private static let otherTypes: [String: String] = [
        "css": "text/css", "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif",
        "svg": "image/svg+xml", "webp": "image/webp", "avif": "image/avif", "bmp": "image/bmp",
        "ttf": "font/ttf", "otf": "font/otf", "woff": "font/woff", "woff2": "font/woff2",
    ] // l10n: no (file extensions and MIME types)

    /// Whether `data` begins with an XML declaration, after a byte-order
    /// mark and white space.
    static func beginsAsXML(_ data: Data) -> Bool {
        let start = String(decoding: data.prefix(64), as: UTF8.self)
        return start.drop { $0 == "\u{FEFF}" || $0.isWhitespace }.hasPrefix("<?xml")
    }
}

// MARK: - Reading the Files

/// Reads one book's own documents and files for the formatted Book content,
/// and knows which document each chapter was read from.
///
/// An actor, so the archive is opened once and read by one request at a
/// time, off the main actor. Nothing is ever downloaded: a file that is
/// only in the cloud is refused, and its chapter is shown as TextMouth
/// writes it.
actor FormattedBookFiles {
    /// One file of the book, as the scheme handler answers with it.
    struct Resource: Equatable, Sendable {
        /// The file's bytes.
        var data: Data
        /// Its content type.
        var contentType: String
    }

    /// The document a chapter was read from.
    struct Document: Equatable, Sendable {
        /// Its path inside the book.
        var path: String
        /// Whether other chapters were read from it too, which it is only
        /// when every chapter of the book was (an HTML book or a web archive
        /// of several chapters, or a DAISY 2.02 book's one content
        /// document): every chapter's text is then lined up with it
        /// (`FormattedTextAlignment.align(chapter:of:names:page:)`), and the page
        /// shows only the part that is the chapter's.
        var isShared: Bool
    }

    /// Why a file is not served.
    enum Refusal: Error, Equatable {
        /// The path names nothing in the book, or a file the view never
        /// shows (audio).
        case noSuchFile
        /// The path leads outside the book, as through a symbolic link.
        case outsideTheBook
        /// The file holds more than TextMouth reads from one file.
        case tooLarge
    }

    /// The name a web archive's main page is served under.
    static let webPageName = "page.html" // l10n: no (a file name)

    /// What begins the path of a web archive's picture or style sheet,
    /// before its number among those the archive holds.
    static let webFilePrefix = "web/" // l10n: no (a path)

    /// The most bytes a book's own document may hold and still be shown:
    /// about ten times the 200,000 characters of a page for its markup.
    /// A larger one is shown as TextMouth writes it.
    static let maximumDocumentBytes = 2_000_000

    /// The most bytes of a web archive's pictures and style sheets that
    /// are kept for its page: 32 MB (an estimate, for the iPhone's
    /// memory). The files past it are not served, and their places in the
    /// page stay empty.
    static let maximumWebFileBytes = 32_000_000

    /// A web archive's pictures and style sheets, as its page's script
    /// needs them: the address the page was saved from, which the page's
    /// own addresses are relative to, and the address each file was saved
    /// from, in the order of their numbers.
    struct WebFiles: Equatable, Sendable {
        /// The address the main page was saved from.
        var base: String
        /// The address each kept file was saved from.
        var addresses: [String]
    }

    /// The book.
    let source: FormattedBookSource
    /// Where the chapter-to-document maps are kept.
    private let maps: FormattedDocumentMapCache

    /// The book's archive or folder, once opened; nil for a book of one
    /// file. `.some(nil)` is a book that could not be opened.
    private var provider: (any DAISYFileProvider)??
    /// A web archive's main page, once read.
    private var webPage: Resource??
    /// A web archive's pictures and style sheets, by number, read with its
    /// main page, and where each was saved from.
    private var webFiles: [Resource] = []
    private var webAddresses = WebFiles(base: "", addresses: [])
    /// The document of each chapter, once found, for a book of the number
    /// of chapters it was found for; `paths` nil is a book with no map.
    private var map: (chapterCount: Int, paths: [String]?)?
    /// The document an EPUB is read from in place of each picture with a
    /// text alternative, found when a link first names no chapter's document.
    private lazy var alternatives: [String: String] = source.kind != .epub ? [:] : DatalessFiles.withoutDownloading {
        (try? EPUBParser.textAlternatives(ofBookAt: source.fileURL)) ?? [:]
    }

    /// The files of the book at `source`, with its map kept in `maps`.
    init(source: FormattedBookSource, maps: FormattedDocumentMapCache = .shared) {
        self.source = source
        self.maps = source.home.documentMaps(maps)
    }

    // MARK: The Map

    /// The document that chapter `index` of the book's `chapterCount`
    /// chapters was read from, or nil when it is not known: the book's
    /// documents do not pair with its chapters, or the book cannot be read.
    func document(forChapter index: Int, of chapterCount: Int) -> Document? {
        guard let paths = paths(for: chapterCount), paths.indices.contains(index) else { return nil }
        let path = paths[index]
        return Document(path: path, isShared: paths.count > 1 && paths.allSatisfy { $0 == path })
    }

    /// The chapter read from the document at `path`, or nil when none was,
    /// or several were (which one a link means is then not known). A link
    /// can name the picture that the document is read for too (B491).
    func chapterIndex(forDocument path: String, of chapterCount: Int) -> Int? {
        guard let paths = paths(for: chapterCount) else { return nil }
        let document = paths.contains(path) ? path : alternatives[path]
        let matches = paths.indices.filter { paths[$0] == document }
        return matches.count == 1 ? matches.first : nil
    }

    /// Each chapter's document, for a book the reader holds as
    /// `chapterCount` chapters: found once and then kept.
    private func paths(for chapterCount: Int) -> [String]? {
        if let map, map.chapterCount == chapterCount { return map.paths }
        let paths = DatalessFiles.withoutDownloading { findPaths(for: chapterCount) }
        map = (chapterCount, paths)
        return paths
    }

    /// Finds each chapter's document.
    ///
    /// - An EPUB's reading order gives one document for each chapter. The
    ///   book is read as an import reads it, since only that tells which
    ///   documents hold no text and so made no chapter; the paths are kept
    ///   in the Caches folder (`FormattedDocumentMapCache`), and found
    ///   again only when the file changes.
    /// - An HTML book and a web archive are one document, which every
    ///   chapter was read from; an archive only when it holds a web page
    ///   (`openedWebPage()`).
    /// - A DAISY 2.02 book has one document for all chapters or one for
    ///   each, in the order of the navigation file and its SMIL links.
    ///
    /// A map of another length than `chapterCount` is no map: the text was
    /// edited into other chapters, and TextMouth's own page shows it.
    private func findPaths(for chapterCount: Int) -> [String]? {
        guard chapterCount > 0 else { return nil }
        switch source.kind {
        case .htmlFile:
            return Array(repeating: source.fileURL.lastPathComponent, count: chapterCount)
        case .webArchive:
            guard openedWebPage() != nil else { return nil }
            return Array(repeating: Self.webPageName, count: chapterCount)
        case .epub:
            guard let paths = maps.documents(ofEPUBAt: source.fileURL, bookID: source.bookID) else { return nil }
            return paths.count == chapterCount ? paths : nil
        case .daisy:
            guard let provider = openedProvider() else { return nil }
            let book = CachingFileProvider(wrapping: provider)
            let documents = book.listFiles().filter(Self.isDAISYContentDocument)
            if let only = documents.first, documents.count == 1 {
                return Array(repeating: only, count: chapterCount)
            }
            guard !documents.isEmpty else { return nil }
            // File names can run backwards. Follow the importer's links,
            // checking the navigation files as we check the page itself.
            guard let navigation = try? DAISYParser.navigation202(from: book, includesPages: false, admit: { path in
                // A heading may have no link or name a missing file or
                // folder. Skip those as the importer does, after checking
                // that a named file stays inside the book.
                guard !path.isEmpty else { return false }
                try Self.checkPath(path)
                if let folder = provider as? DirectoryFileProvider {
                    do { try Self.admit(path, in: folder.baseURL) }
                    catch Refusal.noSuchFile, CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile { return false }
                }
                return true
            }) else { return nil }
            // Consecutive fragments belong to one file. A return to a
            // previous file or a name that could mean two files is ambiguous.
            let names = documents.grouped { $0.lowercased() }
            var order: [String] = []
            for reference in navigation.references {
                let path = ParserUtilities.splitFragment(reference).path
                guard Self.isDAISYContentDocument(path) else { continue }
                guard let matches = names[path.lowercased()], matches.count == 1, let file = matches.first else { return nil }
                if file != order.last { order.append(file) }
            }
            return order.count == chapterCount && Set(order).count == chapterCount ? order : nil
        }
    }

    /// Whether the file at `path` of a DAISY 2.02 book is a content
    /// document: HTML, and not the navigation file (ncc.html).
    static func isDAISYContentDocument(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        return FormattedBookSource.documentExtensions.contains((name as NSString).pathExtension.lowercased())
            && !DAISYParser.isNCCFileName(name)
    }

    // MARK: The Files

    /// The same rule for a file the page asks for and for a navigation
    /// file followed while pairing that page with a chapter.
    private static func checkPath(_ path: String) throws {
        guard FormattedBookSource.isInsideTheBook(path), !ArchiveEntryLimits.isAudio(path) else {
            throw Refusal.noSuchFile
        }
    }

    /// The file at `path` of the book. Check a document's size before
    /// reading it and again for a file that grew or an inexact ZIP size.
    /// - Throws: `Refusal`, or the error reading the file threw.
    func resource(at path: String, maximumBytes: Int = .max) throws -> Resource {
        try Self.checkPath(path)
        let file = try DatalessFiles.withoutDownloading { try read(path, maximumBytes: maximumBytes) }
        guard file.data.count <= maximumBytes else { throw Refusal.tooLarge }
        return file
    }

    /// Reads the file at `path`, a path inside the book.
    private func read(_ path: String, maximumBytes: Int) throws -> Resource {
        switch source.kind {
        case .htmlFile:
            // The book is its one file: nothing beside it in its package
            // (the book's record, its text) is the book's own.
            guard path == source.fileURL.lastPathComponent else { throw Refusal.noSuchFile }
            let limit = min(Int64(maximumBytes), DocumentByteLimit.current)
            do {
                let data = try DocumentByteLimit.$current.withValue(limit) { try DocumentByteLimit.contents(of: source.fileURL) }
                // The page has the letters the book is read aloud in.
                let read = try TextFileDecoder.decode(data, fileName: path, format: .html, policy: source.encoding)
                return resource(path, read.encoding == .utf8 ? data : Data(read.text.utf8))
            } catch is DocumentTooLargeError {
                throw Refusal.tooLarge
            }
        case .webArchive:
            guard let page = openedWebPage() else { throw Refusal.noSuchFile }
            if path == Self.webPageName { return page }
            // A picture or a style sheet of the archive, by its number.
            guard path.hasPrefix(Self.webFilePrefix), let number = Int(path.dropFirst(Self.webFilePrefix.count)),
                  webFiles.indices.contains(number) else { throw Refusal.noSuchFile }
            return webFiles[number]
        case .epub, .daisy:
            guard let provider = openedProvider() else { throw Refusal.noSuchFile }
            if let folder = provider as? DirectoryFileProvider {
                try Self.admit(path, in: folder.baseURL, maximumBytes: maximumBytes)
            } else if maximumBytes != .max, let size = provider.byteCount(of: path), size > maximumBytes {
                throw Refusal.tooLarge
            }
            return resource(path, try provider.readFile(at: path))
        }
    }

    /// `data`, the bytes of the file at `path`, with its content type.
    private func resource(_ path: String, _ data: Data) -> Resource {
        Resource(
            data: data,
            contentType: FormattedBookSource.contentType(forPath: path, data: data, kind: source.kind)
        )
    }

    /// Refuses a file of the folder `base` that is not a file inside it
    /// once its symbolic links are followed, or that holds more than
    /// TextMouth reads from one file (`ArchiveEntryLimits`), which an
    /// archive's reader checks for itself.
    static func admit(_ path: String, in base: URL, maximumBytes: Int = .max) throws {
        let root = base.resolvingSymlinksInPath().path
        let target = base.appendingPathComponent(path).resolvingSymlinksInPath()
        guard target.path.hasPrefix(root.hasSuffix("/") ? root : root + "/") else { throw Refusal.outsideTheBook }
        let values = try target.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true else { throw Refusal.noSuchFile }
        let limit = min(Int64(maximumBytes), ArchiveEntryLimits.current.limit(forEntryAt: path))
        guard Int64(values.fileSize ?? 0) <= limit else {
            throw Refusal.tooLarge
        }
    }

    /// The book's archive or folder, opened at first use: an EPUB's through
    /// the reader's own door (a locked archive and one too large once
    /// unpacked are refused), a DAISY book's folder, or its ZIP archive.
    /// Either archive is opened as far as it goes when it is damaged, since
    /// only an import refuses one that hides a file (B76).
    private func openedProvider() -> (any DAISYFileProvider)? {
        if let provider { return provider }
        let opened: (any DAISYFileProvider)?
        switch source.kind {
        case .epub:
            opened = (try? EPUBParser.openArchive(at: source.fileURL)).map {
                ArchiveFileProvider(archive: $0, holdingToDeclaredSizes: true)
            }
        case .daisy:
            if source.fileURL.isFolder {
                opened = DirectoryFileProvider(baseURL: source.fileURL)
            } else if (try? UnlockedSources.refuseIfLocked(at: source.fileURL, wholeArchive: false)) != nil,
                      let archive = try? UnlockedSources.openArchive(at: source.fileURL) {
                opened = ArchiveFileProvider(archive: archive)
            } else {
                opened = nil
            }
        case .htmlFile, .webArchive:
            opened = nil
        }
        provider = .some(opened)
        return opened
    }

    /// Where a web archive's pictures and style sheets were saved from;
    /// nil for any other book, and for an archive that holds none.
    func webArchiveFiles() -> WebFiles? {
        guard source.kind == .webArchive, openedWebPage() != nil, !webAddresses.addresses.isEmpty else { return nil }
        return webAddresses
    }

    /// A web archive's main page, read at first use: with the type the
    /// archive names, and the letters it is read aloud in. Its
    /// pictures and style sheets are kept with it, up to
    /// `maximumWebFileBytes`, each under the type the archive names;
    /// nothing else of the archive (its scripts, its frames) is read, and
    /// no address in it is ever fetched.
    ///
    /// Nil for plain text or a page past the limit. The size of the
    /// embedded page is known only after opening the property list.
    private func openedWebPage() -> Resource? {
        if let webPage { return webPage }
        var page: Resource?
        if let data = try? DocumentByteLimit.contents(of: source.fileURL),
           let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
           let main = root["WebMainResource"] as? [String: Any], // l10n: no (a property list's key)
           let bytes = main["WebResourceData"] as? Data, // l10n: no (a property list's key)
           bytes.count <= Self.maximumDocumentBytes,
           let type = Self.webPageType(main["WebResourceMIMEType"] as? String), // l10n: no (a property list's key)
           let text = try? WebArchiveReader.text(of: main, bytes: bytes, isHTML: true, fileName: Self.webPageName) {
            let read = Data(text.utf8)
            page = Resource(
                data: read,
                contentType: FormattedBookSource.documentType(of: read, isXHTML: type == FormattedBookSource.xhtmlType)
            )
            webAddresses.base = main["WebResourceURL"] as? String ?? "" // l10n: no (a property list's key)
            var kept = 0
            for file in root["WebSubresources"] as? [[String: Any]] ?? [] { // l10n: no (a property list's key)
                guard let bytes = file["WebResourceData"] as? Data, // l10n: no (a property list's key)
                      let address = file["WebResourceURL"] as? String, // l10n: no (a property list's key)
                      let type = Self.webFileType(file["WebResourceMIMEType"] as? String), // l10n: no (a property list's key)
                      kept + bytes.count <= Self.maximumWebFileBytes else { continue }
                kept += bytes.count
                webFiles.append(Resource(data: bytes, contentType: type))
                webAddresses.addresses.append(address)
            }
        }
        webPage = .some(page)
        return page
    }

    /// The content type a web archive's file of the type `written` is
    /// served with, or nil for a file the page never shows: only a picture
    /// or a style sheet is kept, under its type without parameters.
    static func webFileType(_ written: String?) -> String? {
        let type = WebArchiveReader.normalizedType(written ?? "")
        return type.hasPrefix("image/") || type == "text/css" ? type : nil // l10n: no (MIME types)
    }

    /// The type of a web archive's main page written as `written`, read as
    /// the import reads it (`WebArchiveReader`); nil for plain text, which
    /// the import reads as plain text: shown as a document, it would be one
    /// run of words with no paragraphs, where TextMouth's own page shows
    /// them. (The import takes no main page but plain text, HTML, XHTML,
    /// and one with no type.)
    static func webPageType(_ written: String?) -> String? {
        let type = WebArchiveReader.normalizedType(written ?? "")
        return type == "text/plain" ? nil : type // l10n: no (a MIME type)
    }
}

// MARK: - The Map in the Caches Folder

/// Keeps each EPUB's chapter-to-document map in this device's Caches folder
/// (`MachineLocalPaths.formattedDocumentMaps`), one small JSON file for
/// each book, named by the book's ID: never in the book's package, for the
/// reasons `ReadingTextCache` gives. Finding the map reads the whole book
/// as an import does, so it is found once for each file.
///
/// A map is used only for the file it was found in, by the file's size and
/// modification time, and only by the layout that wrote it; any other is
/// passed over and written again. A file unused for `lifetime` is removed
/// when another is stored, as is one that cannot be read.
struct FormattedDocumentMapCache: Sendable {
    /// The app's maps, in this device's Caches folder.
    static let shared = FormattedDocumentMapCache(folder: MachineLocalPaths.formattedDocumentMaps)

    /// The layout and the reading order used to build the map. A version 1 map can
    /// lack text alternatives added to the reading order (B442), even when the
    /// original EPUB has the same size and date after Redo Text Extraction (B483).
    static let formatVersion = 2

    /// How long a map is kept after it was last used: thirty days (an
    /// estimate: long enough for a book being read, short enough that a
    /// removed book's map does not stay).
    static let lifetime: TimeInterval = 30 * 24 * 60 * 60

    /// What a map depends on: the book's file as it was.
    struct Key: Codable, Equatable, Sendable {
        /// The file's size in bytes.
        var size: Int64
        /// When the file was last changed, in seconds since the reference
        /// date.
        var modified: TimeInterval

        /// The key of the file at `file`; nil when it cannot be stamped or
        /// is no plain file (a folder's size and date say nothing of the
        /// files in it). The file system is asked afresh each time: a URL
        /// keeps the resource values read through it, so the URL would
        /// answer with the size and date the file had when first asked, and
        /// a book whose file changed since would keep a map not its own.
        init?(file: URL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.resolvingSymlinksInPath().path),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  let size = (attributes[.size] as? NSNumber)?.int64Value,
                  let modified = attributes[.modificationDate] as? Date else { return nil }
            self.size = size
            self.modified = modified.timeIntervalSinceReferenceDate
        }
    }

    /// One book's file.
    private struct Stored: Codable {
        var version: Int
        var key: Key
        var paths: [String]
    }

    /// The folder holding the files.
    let folder: URL

    /// Where `bookID`'s map is kept.
    func url(for bookID: UUID) -> URL {
        folder.appendingPathComponent(bookID.uuidString).appendingPathExtension("json")
    }

    /// The document each chapter of the EPUB at `file`, the book `bookID`'s,
    /// was read from: the map kept for the file as it is now, or else found by
    /// reading the book as an import reads it, and then kept. Nil for a book
    /// that cannot be read.
    func documents(ofEPUBAt file: URL, bookID: UUID) -> [String]? {
        // A reader may predate the password. Even an EPUB's file names
        // can quote a heading, so it must not keep or reuse that map.
        guard ProtectionDetector.scheme(ofFileAt: file, format: .epub) == nil else {
            remove(bookID: bookID)
            return nil
        }
        let key = Key(file: file)
        if let key, let kept = paths(for: bookID, key: key) { return kept }
        guard let book = try? EPUBParser.prepareBook(url: file) else { return nil }
        let paths = book.chapters.map(\.path)
        if let key {
            store(paths, for: bookID, key: key)
            // The package may have been exchanged during the parse,
            // after its old map was discarded and before this write.
            guard Key(file: file) == key, ProtectionDetector.scheme(ofFileAt: file, format: .epub) == nil else {
                remove(bookID: bookID)
                return nil
            }
        }
        return paths
    }

    /// Discard just this book's map when it becomes protected (FR41).
    func remove(bookID: UUID) {
        try? FileManager.default.removeItem(at: url(for: bookID))
    }

    /// The map kept for `bookID` under `key`; nil when there is none that
    /// can be used. A map that is used is marked as used now.
    func paths(for bookID: UUID, key: Key) -> [String]? {
        let url = url(for: bookID)
        guard let data = try? Data(contentsOf: url),
              let stored = try? JSONDecoder().decode(Stored.self, from: data),
              stored.version == Self.formatVersion, stored.key == key else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return stored.paths
    }

    /// Keeps `paths` as `bookID`'s map under `key`, and removes the maps
    /// unused for `lifetime`. A map that cannot be written is found again
    /// at the next use: nothing depends on the file.
    func store(_ paths: [String], for bookID: UUID, key: Key) {
        guard let data = try? JSONEncoder().encode(Stored(version: Self.formatVersion, key: key, paths: paths)) else {
            return
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? SavedFile.write(data, to: url(for: bookID))
        removeExpired()
    }

    /// Removes the maps unused for `lifetime`.
    func removeExpired(now: Date = Date()) {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        for file in files where file.pathExtension == "json" { // l10n: no (a file extension)
            let used = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let used, now.timeIntervalSince(used) > Self.lifetime {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }
}
