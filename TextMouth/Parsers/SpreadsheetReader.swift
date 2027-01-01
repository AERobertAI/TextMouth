import Foundation
import TextMouthBase

// MARK: - Spreadsheets as Books

/// Reads a spreadsheet as a book (`BookFormat.spreadsheet`): an Excel
/// workbook (`.xlsx`, `.xlsm`, `.xltx`, `.xltm`, FMT35) or an OpenDocument
/// spreadsheet (`.ods`, `.ots`, and the flat `.fods`, FMT36). The file's
/// bytes say which it is, never its name, so a workbook saved under the
/// other's extension is still read.
///
/// Each kind's reader hands its rows to one `SheetBookWriter`, which writes
/// the book the same way for all of them: a heading for each sheet and a
/// paragraph for each row. The Markdown goes to the cache
/// (`MarkdownCacheService`) and, parsed, to a direct reading
/// (`BookParser`), as a Word document's does.
///
/// An Excel 97-2003 workbook (`.xls` and the template `.xlt`, FMT57) is a
/// compound file, read by `LegacyExcelSheets` into the same writer.
package enum SpreadsheetReader {

    /// What a spreadsheet file is, opened far enough to tell.
    private enum Source {
        /// An Office Open XML package holding a workbook.
        case excel(ODTDocumentReader.Package)
        /// An OpenDocument package holding a spreadsheet.
        case openDocument(ODTDocumentReader.Package)
        /// A flat OpenDocument spreadsheet: one XML file, read whole.
        case flatOpenDocument(Data)
        /// A compound file that holds no encrypted package, read whole: an
        /// Excel 97-2003 workbook, if it is a workbook at all.
        case excel97(Data)
    }

    /// The first bytes of a ZIP archive.
    private static let zipSignature: [UInt8] = [0x50, 0x4B]
    /// The first bytes of a compound file: Excel 97-2003, or a workbook
    /// protected by a password.
    private static let compoundFileSignature: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]

    // MARK: Reading

    /// The Markdown of the spreadsheet at `url`: what the cache holds.
    /// - Throws: `FileImportError.noTextToRead` for an empty file,
    ///   `DocumentTooLargeError` for a file, a part, or a text past
    ///   `DocumentByteLimit`, `PasswordProtectedDocument` for a workbook
    ///   locked with a password (Excel's or OpenDocument's own encryption,
    ///   or a ZIP password), `SheetReadError` for a file that is no
    ///   spreadsheet or is damaged, the file system's error for a file that
    ///   cannot be read, and `ImportCancelled` when the import was cancelled.
    package static func extractMarkdown(from url: URL) throws -> String {
        try extract(from: url).markdown
    }

    /// Return the rows that could be read and any loss in the same pass.
    package static func extract(from url: URL) throws -> (markdown: String, report: ExtractionReport) {
        let writer = SheetBookWriter()
        try write(url, into: writer)
        return (try writer.finish(), writer.report)
    }

    /// Send the visible rows of any supported workbook to a book or a
    /// track list, with the same format, password and size checks for both.
    static func write(_ url: URL, into writer: SheetBookWriter) throws {
        switch try source(of: url) {
        case .excel(let package): try XLSXReader.write(package, into: writer)
        case .openDocument(let package): try ODSReader.write(package, into: writer)
        case .flatOpenDocument(let data): try ODSReader.write(flat: data, into: writer)
        case .excel97(let data): try LegacyExcelSheets.write(data, into: writer)
        }
    }

    /// The spreadsheet at `url` as a book's content, read from the same
    /// Markdown the cache holds, under the title and author the file names
    /// (its file's name and the unknown author when it names none).
    /// - Throws: As `extractMarkdown(from:)`.
    package static func parse(url: URL) throws -> DocumentContent {
        let markdown = try extractMarkdown(from: url)
        let named = try readMetadata(from: url)
        let title = named.title ?? url.deletingPathExtension().lastPathComponent
        let content = try MarkdownDocParser.parse(markdown: markdown, title: title)
        return DocumentContent(title: title, author: named.author ?? AuthorPlaceholder.unknownAuthor, chapters: content.chapters)
    }

    /// The title and author the spreadsheet at `url` names in its
    /// properties, each nil when it names none. Reading them never fails: a
    /// file that cannot be read names nothing, and the reading of its text
    /// gives the refusal.
    /// - Throws: `ImportCancelled`, and no other error.
    package static func readMetadata(from url: URL) throws -> (title: String?, author: String?) {
        switch try ImportCancellation.attempt({ try source(of: url) }) {
        case .excel(let package): return try XLSXReader.metadata(of: package)
        case .openDocument(let package): return try ODSReader.metadata(of: package)
        case .flatOpenDocument(let data): return try ODSReader.metadata(ofFlat: data)
        case .excel97(let data):
            // A compound file names its title and author in its summary information.
            let named = LegacyOfficeNames.names(in: data)
            return (named.title.isEmpty ? nil : named.title, named.author.isEmpty ? nil : named.author)
        case nil: return (nil, nil)
        }
    }

    /// Only OpenDocument sheets with a hidden group need another reading
    /// for B456. Use the same test of the bytes as import, since a sheet
    /// saved with another kind's extension is still read by its own reader.
    package static func hasHiddenGroups(in url: URL) -> Bool {
        let content: Data
        switch try? source(of: url) {
        case .openDocument(let package):
            guard let data = try? package.part(ODTDocumentReader.Package.contentPath) else { return false }
            content = data
        case .flatOpenDocument(let data):
            content = data
        default:
            return false
        }
        let search = ODSReader.GroupSearch(data: content, file: ODTDocumentReader.Package.contentPath)
        try? search.read()
        return search.found
    }

    // MARK: Telling the Kinds Apart

    /// Opens the file at `url` as the kind of spreadsheet its bytes show.
    /// - Throws: As `extractMarkdown(from:)`, but for what reading the sheets throws.
    private static func source(of url: URL) throws -> Source {
        _ = try DocumentByteLimit.size(ofFileAt: url)
        let unreadable = SheetReadError()
        let head = try firstBytes(of: url, count: compoundFileSignature.count)

        // A workbook unlocked for now is read from its plain package, held
        // in memory, whatever the file on disk begins with.
        if head.starts(with: zipSignature) || UnlockedSources.isUnlocked(url) {
            let package = try ODTDocumentReader.Package(at: url, mediaType: nil, unreadable: unreadable)
            if try XLSXReader.isWorkbook(package) { return .excel(package) }
            // Check the manifest before looking for content.xml. Newer
            // LibreOffice encrypts the entire package, hiding that part
            // until the password is supplied (FR41).
            try DocumentSourceCheck.refuseEncryptedOpenDocument(at: url)
            guard package.contains(ODTDocumentReader.Package.contentPath) else { throw unreadable }
            // Opened again as a spreadsheet, which refuses a text document
            // or a presentation under a spreadsheet's name.
            return .openDocument(try ODTDocumentReader.Package(
                at: url, mediaType: ODTDocumentReader.Package.spreadsheetMediaType, unreadable: unreadable
            ))
        }
        if head.elementsEqual(compoundFileSignature) {
            // A workbook with a password is an encrypted package inside a
            // compound file; any other compound file is read as an Excel
            // 97-2003 workbook, whose reader refuses what is none.
            let file = try Data(contentsOf: url, options: .mappedIfSafe)
            if OfficeCryptoDecryptor.isEncryptedPackage(file) { throw PasswordProtectedDocument() }
            return .excel97(file)
        }
        // Anything else can only be a flat spreadsheet, which is XML.
        return .flatOpenDocument(try DocumentByteLimit.contents(of: url))
    }

    /// The first `count` bytes of the file at `url`, or as many as it has.
    private static func firstBytes(of url: URL, count: Int) throws -> [UInt8] {
        let handle = try FileHandle(forReadingFrom: url.resolvingSymlinksInPath())
        defer { try? handle.close() }
        return Array(try handle.read(upToCount: count) ?? Data())
    }
}
