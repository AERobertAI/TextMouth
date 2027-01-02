import Foundation
import ZIPFoundation
import SwiftSoup
import TextMouthBase
import TextMouthArchives

// MARK: - Error Types

/// Errors that can occur when parsing a DAISY book
package enum DAISYParserError: LocalizedError, LogDescribing {
    case fileNotFound(String)
    case invalidArchive
    case notDAISYBook
    case missingContent(String)
    /// A file in the package is damaged: its markup breaks off or is not
    /// well-formed, so reading on would silently yield a partial book. `file` is the
    /// file's path inside the package; `reason` completes the sentence "The
    /// file is damaged or incomplete: …".
    case malformedXML(file: String, reason: String)
    /// A file TextMouth will not read although it is not damaged: it defines
    /// entities of its own, or is written in an encoding the guard cannot see
    /// through (`XMLInputGuard`). `file` is the file's path inside the package.
    case unsafeXML(file: String, problem: XMLInputGuard.Problem)

    package var errorDescription: String? {
        switch self {
        case .fileNotFound(let path):
            // Translators: DAISY import error. %@: file path.
            return InterfaceText.line("daisyParserError.fileNotFound", "DAISY file not found at: \(path)")
        case .invalidArchive:
            // Translators: DAISY import error (ZIP archive couldn't open).
            return InterfaceText.line("daisyParserError.invalidArchive", "The DAISY file could not be opened as a ZIP archive.")
        case .notDAISYBook:
            // Translators: DAISY import error. OPF and ncc.html: file names, keep as is.
            return InterfaceText.line("daisyParserError.notDAISYBook", "Not a valid DAISY book (no OPF or ncc.html found).")
        case .missingContent(let msg):
            // Translators: DAISY import error. %@: missing part, English phrase.
            return InterfaceText.line("daisyParserError.missingContent", "Missing DAISY content: \(msg)")
        case .malformedXML(let file, let reason):
            return PackageDamage.message(file: file, reason: reason, container: .daisyBook)
        case .unsafeXML(let file, let problem):
            return XMLInputGuard.refusalSentence(for: problem, file: file, in: .daisyBook)
        }
    }

    /// The error in English for the debug log, which stays English whatever
    /// language the interface speaks (FR34).
    package var logDescription: String {
        switch self {
        case .fileNotFound(let path): return "DAISY file not found at: \(path)" // l10n: no (debug log)
        case .invalidArchive: return "The DAISY file could not be opened as a ZIP archive." // l10n: no (debug log)
        case .notDAISYBook: return "Not a valid DAISY book (no OPF or ncc.html found)." // l10n: no (debug log)
        case .missingContent(let msg): return "Missing DAISY content: \(msg)" // l10n: no (debug log)
        case .malformedXML(let file, let reason):
            return PackageDamage.logMessage(file: file, reason: reason, container: .daisyBook)
        case .unsafeXML(let file, let problem):
            return XMLInputGuard.logRefusalSentence(for: problem, file: file, in: .daisyBook) ?? ""
        }
    }
}

// MARK: - DAISY Version Detection

/// Which version of the DAISY standard this book uses
package enum DAISYVersion {
    case daisy202   // DAISY 2.02 — ncc.html entry point, XHTML content
    case daisy3     // DAISY 3 (Z39.86-2005) — OPF entry point, DTBook XML content
}

// MARK: - Metadata

/// Repeated Dublin Core creators in a DAISY or braille book (B390).
/// Each element is one name, even when it contains commas. Skip empty
/// names and placeholders before choosing the first name for the row.
struct DublinCoreAuthors {
    private(set) var names: [String] = []
    private var seen = Set<String>()

    /// Keep the first occurrence of each name, in source order.
    mutating func append(_ text: String) {
        let name = NamedDetails.oneLine(text)
        guard !AuthorPlaceholder.isUnknownAuthor(name), seen.insert(name).inserted else { return }
        names.append(name)
    }
}

/// Basic metadata extracted from a DAISY book
package struct DAISYMetadata {
    package var title: String
    /// The first name still determines sorting and the package name.
    package var author: String { authors.first ?? "" }
    package var authors: [String]
    /// Who reads the book aloud, each in the book's order (FR114): a person,
    /// or the name of a synthetic voice. DAISY has no place for a series.
    package var narrators: [String] = []
    package var publication = DublinCoreDetails()
}

// MARK: - File Provider Protocol

/// Abstraction for reading files from either a ZIP archive or a directory
package protocol DAISYFileProvider {
    /// List all file paths in the package
    func listFiles() -> [String]
    /// Read the contents of a file at the given relative path
    func readFile(at path: String) throws -> Data
    /// Identify a possible loose XML book among the package's files.
    /// An archive can stop decompressing as soon as it has the prefix.
    func xmlRootKind(at path: String) throws -> XMLRootKind
    /// Copy the file at the given relative path to `destination`, where
    /// nothing is yet. DAISY audio conversion copies each audio file with it,
    /// so a provider of large files copies one a part at a time.
    func copyFile(at path: String, to destination: URL) throws
    /// The size in bytes of the file at the given relative path, as the file
    /// system or the archive records it, without reading the file; nil when
    /// it is not known. A reader that must refuse a package past a limit
    /// adds the sizes up before it reads any file (`BardBraillePackage`),
    /// with `totalByteCount(of:)`.
    func byteCount(of path: String) -> Int64?
}

extension DAISYFileProvider {
    /// Small or in-memory providers can use their ordinary read.
    package func xmlRootKind(at path: String) throws -> XMLRootKind {
        XMLDocumentSniffer.rootKind(of: try readFile(at: path))
    }

    /// No size is known unless a provider says it.
    package func byteCount(of path: String) -> Int64? { nil }

    /// The sizes of the files at `paths` added together, those whose size is
    /// not known counting nothing: for a reader that refuses a package whose
    /// files together pass a limit, before it reads any of them
    /// (`BardBraillePackage`, `EBrailleReader`). A sum that passes what an
    /// Int64 holds is held at the most it holds (`clampedPlus`), which no
    /// limit allows, so a crafted package whose sizes overflow is refused,
    /// never trapped on.
    package func totalByteCount(of paths: [String]) -> Int64 {
        paths.reduce(Int64(0)) { total, path in total.clampedPlus(byteCount(of: path) ?? 0) }
    }

    /// Copy the file by reading it whole and writing it out: for a provider
    /// whose files are small or already in memory. The archive and folder
    /// providers copy without holding a file whole (PERF24).
    package func copyFile(at path: String, to destination: URL) throws {
        try readFile(at: path).write(to: destination)
    }

    /// Read the file at `path` if the package holds it, returning nil only
    /// when the provider reports it missing (`DAISYParserError.missingContent`)
    /// and rethrowing every other error, such as archive damage or a file past
    /// its size limit. Callers that fall back on a missing file use this
    /// instead of `try?`, so a damaged member is never taken for a missing one.
    package func readFileIfPresent(at path: String) throws -> Data? {
        do {
            return try readFile(at: path)
        } catch DAISYParserError.missingContent {
            return nil
        }
    }
}

/// Wraps a DAISYFileProvider to cache the listFiles() result. DAISY parsing
/// calls listFiles() many times (version detection, OPF lookup, metadata, etc.)
/// and each call enumerates the ZIP archive or filesystem. Caching avoids
/// redundant I/O.
package class CachingFileProvider: DAISYFileProvider {
    private let inner: DAISYFileProvider
    private var cachedFiles: [String]?

    package init(wrapping provider: DAISYFileProvider) {
        self.inner = provider
    }

    package func listFiles() -> [String] {
        if let cached = cachedFiles { return cached }
        let files = inner.listFiles()
        cachedFiles = files
        return files
    }

    package func readFile(at path: String) throws -> Data {
        try inner.readFile(at: path)
    }

    /// Caching the listing must not turn a prefix read into a whole-file read.
    package func xmlRootKind(at path: String) throws -> XMLRootKind {
        try inner.xmlRootKind(at: path)
    }

    package func copyFile(at path: String, to destination: URL) throws {
        try inner.copyFile(at: path, to: destination)
    }

    package func byteCount(of path: String) -> Int64? {
        inner.byteCount(of: path)
    }
}

/// Reads files from a ZIPFoundation Archive, each through the shared
/// `ArchiveEntryReader`, so no file larger than the most TextMouth reads
/// from one file (audio or text, by its extension) is read into memory
/// (TODO I05).
package class ArchiveFileProvider: DAISYFileProvider {
    package let archive: Archive
    /// Whether each file that is read whole is held to the size the archive
    /// records for it, as a copied one always is. A reader must do so whose
    /// archive was admitted by those sizes: by an import's budget
    /// (`ArchiveBudget`), or by the package guard (`PackageGuard`).
    private let holdsToDeclaredSizes: Bool
    /// The archive's entries by path, read once: a book's every navigation,
    /// SMIL, text, and audio file is looked up by path (PERF20).
    private let index: IndexedArchive

    /// A provider of `archive`'s files, each held to the size the archive
    /// records for it when `holdingToDeclaredSizes` says so.
    package convenience init(archive: Archive, holdingToDeclaredSizes: Bool = false) {
        self.init(index: IndexedArchive(archive), holdingToDeclaredSizes: holdingToDeclaredSizes)
    }

    /// Share the listing between conversion and the reads outside its budget.
    private init(index: IndexedArchive, holdingToDeclaredSizes: Bool) {
        self.index = index
        archive = index.archive
        holdsToDeclaredSizes = holdingToDeclaredSizes
    }

    /// The optional title and the check for text left behind read the same
    /// files without holding them to the sizes an audio import budgets by.
    package var outsideBudget: ArchiveFileProvider {
        ArchiveFileProvider(index: index, holdingToDeclaredSizes: false)
    }

    /// Count the entries in hand, including folders and links.
    package var inspection: ArchiveInspection { ArchiveInspection(entries: index.entries) }

    /// The spelling used in the ZIP for the member a reference reads.
    /// Group aliases before parsing so each document is opened once.
    func memberPath(for reference: String) -> String? {
        index.file(at: reference)?.path
    }

    /// Search just the regular files an eBraille package would get from
    /// `listFiles()`, using the archive's index and current names (FU48).
    func regularFilePath(for reference: String) -> String? {
        if let exact = index[reference], exact.type == .file { return exact.path }
        return index.file(matchingCaseInsensitively: reference)?.path
    }

    /// A provider of the files of `archive`, which an import takes for the
    /// whole book, held to the archive's sizes as `init(archive:)` says.
    /// - Parameter byFormerPaths: Whether each file goes by the name
    ///   TextMouth read before B188 (`ArchiveEntry.formerPath`).
    /// - Throws: What `ArchiveListing` throws for an archive that could be
    ///   read only in part (B76): `DAISYParserError.malformedXML` names the
    ///   first file left out.
    package convenience init(
        wholeArchive archive: Archive, holdingToDeclaredSizes: Bool = false, byFormerPaths: Bool = false
    ) throws {
        self.init(index: IndexedArchive(archive, byFormerPaths: byFormerPaths), holdingToDeclaredSizes: holdingToDeclaredSizes)
        try refuseShortListing(damage: DAISYParserError.malformedXML)
    }

    /// Refuses the archive when its listing left out an entry it holds, as
    /// `ArchiveListing` does, with the error `damage` makes of the first.
    package func refuseShortListing(damage: (_ file: String, _ reason: String) -> Error) throws {
        try ArchiveListing.refuseShortListing(holding: index.entries.count, of: archive, damage: damage)
    }

    package func listFiles() -> [String] {
        index.entries.compactMap { entry in
            // Skip directories
            guard entry.type == .file else { return nil }
            return entry.path
        }
    }

    /// The bytes of the file at `path`: the entry of exactly that path, or
    /// else the first file whose path matches it without regard to case.
    /// - Throws: `DAISYParserError.missingContent` when no entry matches,
    ///   `ArchiveEntryOverflow.pastLimit` past the reader's limit, and
    ///   `DAISYParserError.malformedXML` for damage, including a file that
    ///   exceeds the size the import admitted for it.
    package func readFile(at path: String) throws -> Data {
        let entry = try entry(at: path)
        return try withinBounds(of: entry) {
            try ArchiveEntryReader.readDocumentPart(entry, in: archive, holdingToDeclaredSize: holdsToDeclaredSizes)
        }
    }

    /// Ends the read of an entry once the sniffer has what it looks at;
    /// caught where it is thrown (`xmlRootKind(at:)`).
    private struct PrefixComplete: Error {}

    /// A loose XML book is identified by its start. Stop there even for a
    /// large compressed document. This only identifies the file, leaving the
    /// usual bounds and integrity checks in place when a reader takes it.
    package func xmlRootKind(at path: String) throws -> XMLRootKind {
        let limit = XMLDocumentSniffer.scanLength
        var prefix = Data()
        do {
            _ = try ArchiveEntryReader.stream(entry(at: path), in: archive) { chunk in
                prefix.append(chunk.prefix(limit - prefix.count))
                if prefix.count == limit { throw PrefixComplete() }
            }
        } catch is PrefixComplete {
            // The entry has more data than the sniffer needs.
        }
        return XMLDocumentSniffer.rootKind(of: prefix)
    }

    /// Copy the file at `path` to `destination` a megabyte at a time, so an
    /// audio file never sits whole in memory (PERF24). It may be larger than
    /// a file that is read whole (`ArchiveEntryLimits`): the copy is held to
    /// the size the archive records for it, and an import has its budget admit
    /// every such size, and the room they take on disk, before it copies any
    /// (`ArchiveBudget`, B190). The copy is held to the checksum the archive
    /// stores too: a track stored uncompressed, as most are, unpacks without
    /// an error however its bytes were changed (B86). A copy that fails,
    /// partway or at its end, leaves nothing behind.
    /// - Throws: `DAISYParserError.missingContent` when no entry matches;
    ///   `malformedXML` naming a file whose data can't be unpacked, fails its
    ///   checksum, or is more than the archive records; or the error writing
    ///   threw (never taken for damage in the archive: `WriteFailure`).
    package func copyFile(at path: String, to destination: URL) throws {
        let entry = try entry(at: path)
        // Written, not made with `createFile`, which only says that it failed:
        // a full disk was then taken for a track the book lacks (B78).
        try Data().write(to: destination)
        do {
            let handle = try FileHandle(forWritingTo: destination)
            defer { try? handle.close() }
            // The chunks ZIPFoundation hands over are 16 KB; a write for each
            // took longer than reading the whole file into memory had, so
            // they are gathered into batches of a megabyte first.
            var batch = Data()
            batch.reserveCapacity(Self.writeBatchSize)
            try withinBounds(of: entry) {
                let checksum = try ArchiveEntryReader.stream(entry, in: archive) { chunk in
                    batch.append(chunk)
                    if batch.count >= Self.writeBatchSize {
                        // A failed write (a full disk) is not the archive's damage.
                        do { try handle.write(contentsOf: batch) } catch { throw WriteFailure(underlying: error) }
                        batch.removeAll(keepingCapacity: true)
                    }
                }
                guard entry.matches(checksum) else { throw Archive.ArchiveError.invalidCRC32 }
            }
            try handle.write(contentsOf: batch)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    /// The size the archive records for the file at `path` (its entry found
    /// as `readFile(at:)` finds it), or nil for a path it has none for.
    package func byteCount(of path: String) -> Int64? {
        // A ZIP64 entry may declare a size of 2^63 bytes or more, which an
        // Int64 cannot hold and `Int64(_:)` traps on. It is counted as the
        // most an Int64 holds, which no limit allows, so the reader that asks
        // refuses the book (and a read of the entry is refused as past its
        // limit, `ArchiveEntryReader`) instead of crashing.
        index.file(at: path).map { Int64(clamping: $0.uncompressedSize) }
    }

    /// How many bytes of an entry `copyFile(at:to:)` gathers before writing.
    private static let writeBatchSize = 1_048_576

    /// The entry of the file at `path`: the entry of exactly that path, or
    /// else the first file whose path matches it without regard to case.
    /// - Throws: `DAISYParserError.missingContent` when no entry matches.
    private func entry(at path: String) throws -> ArchiveEntry {
        guard let entry = index.file(at: path) else {
            throw DAISYParserError.missingContent("File not found in archive: \(path)")
        }
        return entry
    }

    /// A failure to write a file out while it is copied, which `withinBounds`
    /// passes on as it was: the error itself, not ZIP damage. Internal so that
    /// a test can throw one, since a full disk cannot be made in a test.
    package struct WriteFailure: Error {
        /// The error the write threw.
        package let underlying: Error
    }

    /// Run `body`, which reads `entry`. Pass on a size refusal, and name
    /// a file that cannot be unpacked or fails its checksum in the DAISY
    /// damage sentence. ZIPFoundation's own error is logged as
    /// `DAISY_ZIP_ERROR`, not shown. A failed write (`WriteFailure`) is the
    /// error it was.
    package func withinBounds<Value>(of entry: ArchiveEntry, _ body: () throws -> Value) throws -> Value {
        let reason: String
        do {
            return try body()
        } catch let failure as WriteFailure {
            throw failure.underlying
        } catch let overflow as ArchiveEntryOverflow {
            // An impossible ZIP64 size or a false declaration is damage.
            if case .pastLimit = overflow, !entry.recordsSizePastInt64 { throw overflow }
            reason = overflow.reason
        } catch {
            reason = ArchiveEntryReader.unreadableReason(of: entry, error: error, tag: "DAISY_ZIP_ERROR")
        }
        throw DAISYParserError.malformedXML(file: entry.path, reason: reason)
    }
}

/// Reads files from a filesystem directory
package class DirectoryFileProvider: DAISYFileProvider {
    package let baseURL: URL

    package init(baseURL: URL) {
        self.baseURL = baseURL
    }

    /// Every file in the folder and the folders inside it, by its path
    /// relative to the folder. Enumerating by path yields those relative
    /// paths directly. Deriving them by deleting the folder's path from each
    /// enumerated URL failed wherever that path passed through a symbolic
    /// link, as /tmp and /var do: the URLs then start with the link's target
    /// (/private/var/…), and every file was listed under a wrong path, so no
    /// book in such a folder could be read (TODO I02).
    package func listFiles() -> [String] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(atPath: baseURL.path) else {
            return []
        }
        var files: [String] = []
        while let relative = enumerator.nextObject() as? String {
            // Following symbolic links, as before: a link to a folder is
            // not a file.
            if !baseURL.appendingPathComponent(relative).isFolder {
                files.append(relative)
            }
        }
        return files
    }

    /// The size of the file at `path`, following a symbolic link to it, as the
    /// file system gives it; nil for a path that is no file.
    package func byteCount(of path: String) -> Int64? {
        Self.byteCount(ofFileAt: baseURL.appendingPathComponent(path))
    }

    /// The size of the file at `url`, following a symbolic link to it.
    private static func byteCount(ofFileAt url: URL) -> Int64? {
        (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init)
    }

    /// The bytes of the file at `path`.
    /// - Throws: as `fileURL(at:)` and `contents(ofFileAt:named:)` throw.
    package func readFile(at path: String) throws -> Data {
        try Self.contents(ofFileAt: fileURL(at: path), named: path)
    }

    /// The bytes of the file at `url`, which a book kept as loose files holds
    /// at `path`. A file is read whole, so its size is asked first, and one
    /// larger than TextMouth reads from a file of its kind in an archive
    /// (`ArchiveEntryLimits.current`) is refused as that one is (B86).
    /// - Throws: `ArchiveEntryOverflow.pastLimit` naming a file past its
    ///   limit, or the file system's error reading it (one it may not open,
    ///   say).
    package static func contents(ofFileAt url: URL, named path: String) throws -> Data {
        let limit = ArchiveEntryLimits.current.limit(forEntryAt: path)
        guard byteCount(ofFileAt: url) ?? 0 <= limit else {
            throw ArchiveEntryOverflow.pastLimit(path: path, limit: limit)
        }
        return try Data(contentsOf: url)
    }

    /// Copy the file at `path` to `destination` as the file system copies a
    /// file: on APFS a clone, which shares the file's blocks rather than
    /// reading them, so an audio file costs neither time nor memory to copy
    /// (PERF24), and may be of any size. A symbolic link is followed, as
    /// reading the file follows it.
    /// - Throws: as `fileURL(at:)` throws, or the error copying threw.
    package func copyFile(at path: String, to destination: URL) throws {
        try FileManager.default.copyItem(at: fileURL(at: path).resolvingSymlinksInPath(), to: destination)
    }

    /// Where the file at `path` is, following a symbolic link to it.
    /// - Throws: `DAISYParserError.missingContent` when there is no file
    ///   there: nothing at all, or a folder, which `listFiles()` never lists
    ///   as a file either. A link that resolves to a folder (a heading with
    ///   no link, or a link that is a fragment alone, resolves to the book's
    ///   own folder) so names a missing file, which a reader passes over,
    ///   never a file that could not be opened, which refuses the book
    ///   (`readFileIfPresent(at:)`, B71).
    private func fileURL(at path: String) throws -> URL {
        let url = baseURL.appendingPathComponent(path)
        guard url.isExistingFile else {
            throw DAISYParserError.missingContent("File not found: \(path)")
        }
        return url
    }
}

/// Reads one DTBook file kept on its own (FMT04): the provider lists that
/// file alone, so nothing beside it in its folder, which is not part of the
/// book, is ever listed, read, or copied.
package final class SingleFileProvider: DAISYFileProvider {
    /// The DTBook file.
    private let fileURL: URL

    /// Prepare to serve `fileURL`.
    /// - Throws: `DocumentTooLargeError` when the file, by its size in the
    ///   file system, passes the document byte limit, so a file too large
    ///   is refused in those words rather than taken for no book at all
    ///   (version detection passes over a file it cannot read).
    package init(fileURL: URL) throws {
        let size = try fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        try DocumentByteLimit.check(byteCount: Int64(size))
        self.fileURL = fileURL
    }

    /// The file's name alone.
    package func listFiles() -> [String] {
        [fileURL.lastPathComponent]
    }

    /// The file's bytes, held to the document byte limit.
    /// - Throws: `DAISYParserError.missingContent` for any other path,
    ///   and the limit's or the file system's error for the file itself.
    package func readFile(at path: String) throws -> Data {
        try requireFile(at: path)
        return try DocumentByteLimit.contents(of: fileURL)
    }

    /// Copy the file to `destination`, held to the same bounds as reading it.
    /// - Throws: as `readFile(at:)` throws.
    package func copyFile(at path: String, to destination: URL) throws {
        try readFile(at: path).write(to: destination)
    }

    /// Refuses every path but the file's own name.
    private func requireFile(at path: String) throws {
        guard path == fileURL.lastPathComponent else {
            throw DAISYParserError.missingContent("File not found: \(path)")
        }
    }
}

// MARK: - Main Parser

/// Parses DAISY 2.02 and DAISY 3 books, extracting text content as Markdown.
/// Handles both zipped packages and unzipped directories.
///
/// DAISY 3: Reads OPF for metadata, DTBook XML for content, NCX for navigation.
/// DAISY 2.02: Reads ncc.html for metadata/navigation, content HTML files for text.
package enum DAISYParser {

    // MARK: - Public API

    /// Parse a DAISY book into DocumentContent for reading/playback.
    /// Accepts a ZIP file, a directory, or an individual .opf/.daisy file.
    package static func parse(url: URL) throws -> DocumentContent {
        let markdown = try extractMarkdown(from: url)
        let metadata = try? readMetadata(from: url)
        // A name the book does not give (empty, as a DTBook on its own
        // leaves one it does not name) falls back like a missing book.
        let title = metadata.flatMap { $0.title.isEmpty ? nil : $0.title }
            ?? url.deletingPathExtension().lastPathComponent
        let author = metadata.flatMap { $0.author.isEmpty ? nil : $0.author } ?? AuthorPlaceholder.unknownAuthor

        let content = try MarkdownDocParser.parse(markdown: markdown, title: title, tables: TableExtraction.current?.lines())
        return DocumentContent(title: title, author: author, chapters: content.chapters)
    }

    /// Extract Markdown from a DAISY book. Main conversion entry point for
    /// MarkdownCacheService cache generation.
    /// - Parameter includesPages: whether page markers are written (PG08); false writes what cache format 3.0.7 wrote:
    ///   a DTBook `pagenum` as "[Page N]" on a line of its own, and a DAISY 2.02 page's number as text.
    /// - Parameter reportIncompleteContent: receives a diagnostic for each
    ///   content file that broke off after some of its text was read.
    ///   That text stays in the result; the diagnostic never enters it. The
    ///   default writes the diagnostic to the console and the debug log.
    package static func extractMarkdown(
        from url: URL,
        includesPages: Bool = true,
        reportIncompleteContent: (DAISYParserError) -> Void = DAISYParser.logIncompleteContent
    ) throws -> String {
        let provider = try makeFileProvider(from: url)
        guard let version = try detectVersion(in: provider) else {
            throw DAISYParserError.notDAISYBook
        }

        switch version {
        case .daisy3:
            return try extractDAISY3Markdown(
                from: provider,
                includesPages: includesPages,
                reportIncompleteContent: reportIncompleteContent
            )
        case .daisy202:
            return try extractDAISY202Markdown(
                from: provider, includesPages: includesPages, reportIncompleteContent: reportIncompleteContent
            )
        }
    }

    /// The Markdown with a report of the first content file that broke off, or
    /// that a DAISY 2.02 book names and lacks (B514), so that Add warns of it
    /// and Reload keeps an earlier copy, as for Word (B505).
    package static func extract(from url: URL, includesPages: Bool) throws -> (markdown: String, report: ExtractionReport) {
        var report = ExtractionReport()
        let markdown = try extractMarkdown(from: url, includesPages: includesPages) { problem in
            logIncompleteContent(problem)
            report.noteDocumentProblem(problem)
        }
        return (markdown, report)
    }

    /// Default report for a content file that broke off after some of its
    /// text was read: one line in the console and in the debug log.
    package static func logIncompleteContent(_ diagnostic: DAISYParserError) {
        PackageDamage.log(diagnostic, tag: "DAISY_INCOMPLETE_CONTENT")
    }

    /// Read metadata (title, author) from a DAISY book
    package static func readMetadata(from url: URL) throws -> DAISYMetadata? {
        try readMetadata(in: makeFileProvider(from: url))
    }

    /// An audio import already has the checked listing for this book.
    package static func readMetadata(in provider: DAISYFileProvider) throws -> DAISYMetadata? {
        guard let version = try detectVersion(in: provider) else {
            throw DAISYParserError.notDAISYBook
        }

        switch version {
        case .daisy3:
            return try readDAISY3Metadata(from: provider)
        case .daisy202:
            return try readDAISY202Metadata(from: provider)
        }
    }

    /// Detect whether a ZIP file contains a DAISY book.
    /// Used by the import system to identify DAISY packages in zip imports.
    /// An archive holding several DAISY books, each in a folder of its own,
    /// is not one book but a batch, whose books import one by one; an
    /// archive with a book at its top level is that book (TODO I02). An
    /// archive holding a TextMouth package is a batch too, in which the
    /// package imports with its record, even when it holds a DAISY book
    /// (`PackageFileNames.liesInTMBPackage(_:)`).
    package static func isDAISYZip(url: URL) -> Bool {
        guard let archive = Archive.openedForReading(at: url) else { return false }
        // Cached, since detection and the count of books both list the archive.
        let provider = CachingFileProvider(wrapping: ArchiveFileProvider(archive: archive))
        guard !provider.listFiles().contains(where: PackageFileNames.liesInTMBPackage) else { return false }
        // A DAISY book, or an NLS BARD braille book, whose package has the
        // same form and imports as one book too (FMT56).
        guard (try? detectVersion(in: provider)) != nil
                || BardBraillePackage.holdsPackage(inArchivePaths: provider.listFiles()) else { return false }
        let folders = packageFolders(inArchivePaths: provider.listFiles())
        return folders.count <= 1 || folders.contains("")
    }

    /// Detect whether a directory holds a DAISY book: a package file or a
    /// navigation file at its top level (`packageEntryPoints(in:)`). A
    /// folder of books, each in a folder of its own, is not itself a book,
    /// and neither is a folder whose files merely include one (TODO I02).
    package static func isDAISYDirectory(url: URL) -> Bool {
        !bookEntryPoints(in: url).isEmpty
    }

    /// `packageEntryPoints(in:)` without a book's details kept beside its
    /// file, such as Calibre's metadata.opf
    /// (`PublicationFolder.isDetailsRecord(_:)`, FR79).
    package static func bookEntryPoints(in url: URL) -> [URL] {
        packageEntryPoints(in: url).filter { !PublicationFolder.isDetailsRecord($0) }
    }

    // MARK: - File Access Abstraction

    /// Create the appropriate file provider for a URL (ZIP, directory, or single file).
    /// Returns a CachingFileProvider that avoids redundant listFiles() calls during
    /// version detection, OPF lookup, and metadata extraction.
    /// Internal, since an NLS BARD braille book's package, which has the form
    /// of a DAISY 3 package, is read through the same providers
    /// (`BardBraillePackage`, FMT56).
    package static func makeFileProvider(from url: URL, holdingToDeclaredSizes: Bool = false) throws -> DAISYFileProvider {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw DAISYParserError.fileNotFound(url.path)
        }

        let base: DAISYFileProvider

        if url.isFolder {
            // Unzipped DAISY directory
            base = DirectoryFileProvider(baseURL: url)
        } else {
            let ext = url.pathExtension.lowercased()

            if ext == "zip" || ext == "daisy" {
                // ZIP archive; one with a password is refused in words that say so (B27).
                try UnlockedSources.refuseIfLocked(at: url)
                let archive = try UnlockedSources.openArchive(at: url) { _ in DAISYParserError.invalidArchive }
                base = try ArchiveFileProvider(wholeArchive: archive, holdingToDeclaredSizes: holdingToDeclaredSizes)
            } else if ext == "xml", XMLDocumentSniffer.rootKind(ofFileAt: url) == .dtbook {
                // A DTBook file on its own (FMT04): the book is that file
                // and nothing beside it.
                base = try SingleFileProvider(fileURL: url)
            } else if isPackageEntryFile(url) {
                // A package file (.opf) or a DAISY 2.02 navigation file
                // (ncc.html): its folder holds the book. The chosen file is
                // listed first, so the reader takes it over any other
                // package file in the folder (TODO I02).
                let parentDir = url.deletingLastPathComponent()
                base = EntryFirstFileProvider(
                    entry: url.lastPathComponent,
                    wrapping: DirectoryFileProvider(baseURL: parentDir)
                )
            } else {
                // Try opening as ZIP anyway (some DAISY files don't have .zip extension)
                let archive = try UnlockedSources.openArchive(at: url) { _ in DAISYParserError.notDAISYBook }
                base = try ArchiveFileProvider(wholeArchive: archive, holdingToDeclaredSizes: holdingToDeclaredSizes)
            }
        }

        return CachingFileProvider(wrapping: base)
    }

    // MARK: - Version Detection

    /// Detect the DAISY version by checking for format-specific signatures.
    /// Returns nil when the provider contains no DAISY package structure.
    /// - Throws: as `findDTBookXML(in:provider:)` throws.
    private static func detectVersion(in provider: DAISYFileProvider) throws -> DAISYVersion? {
        let allFiles = provider.listFiles()

        // DAISY 2.02: ncc.html/ncc.htm; DAISY 3: .opf package.
        if nccPath(in: allFiles) != nil { return .daisy202 }
        if opfPath(in: allFiles) != nil { return .daisy3 }

        // A standalone DTBook can omit the OPF package. Inspect candidate XML
        // files rather than treating every archive containing XML as DAISY.
        if try findDTBookXML(in: allFiles, provider: provider) != nil {
            return .daisy3
        }

        return nil
    }

    // MARK: - DAISY 3 Extraction

    /// Select the same text files for the import and the one-time
    /// equation check. Only the import needs their timing order.
    static func dtbookPaths(in provider: DAISYFileProvider, orderingBySMIL: Bool) throws -> [String] {
        let allFiles = provider.listFiles()
        let entry = opfPath(in: allFiles)
        if let entry {
            let opf = try DAISYOPFParser(path: entry, in: provider).parse()
            let paths = try orderedDTBookPaths(of: opf, opfPath: entry, in: provider, orderingBySMIL: orderingBySMIL)
            if !paths.isEmpty { return paths }
        }
        // A standalone DTBook, or a package with no declared text.
        if let path = try findDTBookXML(in: allFiles, provider: provider) { return [path] }
        if entry == nil { throw DAISYParserError.missingContent("No OPF or DTBook XML found") }
        throw DAISYParserError.missingContent("No DTBook XML found in DAISY package")
    }

    /// Extract Markdown from a DAISY 3 book (DTBook XML content)
    private static func extractDAISY3Markdown(
        from provider: DAISYFileProvider,
        includesPages: Bool,
        reportIncompleteContent: (DAISYParserError) -> Void
    ) throws -> String {
        let dtbookPaths = try Self.dtbookPaths(in: provider, orderingBySMIL: true)
        // Convert each content file and concatenate in reading order
        // The pages of the files before each, so that the ordinal a page with no
        // words is labelled by counts through the whole book, not each file.
        var allMarkdown: [String] = []
        var pagesBefore = 0
        for path in dtbookPaths {
            let conversion = try convertDTBook(
                at: path,
                in: provider,
                includesPages: includesPages,
                pagesBefore: pagesBefore,
                reportIncompleteContent: reportIncompleteContent
            )
            pagesBefore = conversion.pagesRead
            if !conversion.markdown.isEmpty {
                allMarkdown.append(conversion.markdown)
            }
        }
        return allMarkdown.joined(separator: "\n\n")
    }

    /// DTBooks in archive order that the DAISY 3 reader leaves out (B261).
    /// Without a package, or with no declared text, it reads only the
    /// first one. Several declared files can be chapters of the same book.
    /// DAISY 2.02 follows references from its navigation file instead.
    package static func unselectedDTBooks(
        _ paths: [String], entry: String, in provider: DAISYFileProvider
    ) -> Set<String> {
        guard paths.count > 1 else { return [] }
        if entry.isEmpty { return Set(paths.dropFirst()) }
        guard entry.lowercased().hasSuffix(".opf") else { return [] }
        guard let opf = try? DAISYOPFParser(path: entry, in: provider).parse(),
              let selected = try? orderedDTBookPaths(of: opf, opfPath: entry, in: provider, orderingBySMIL: false) else {
            // Without the list we cannot safely let the archive go.
            return Set(paths)
        }
        if selected.isEmpty { return Set(paths.dropFirst()) }
        let archive = provider as? ArchiveFileProvider
        return Set(paths).subtracting(selected.map { archive?.memberPath(for: $0) ?? $0 })
    }

    /// The DTBook content files of a DAISY 3 package, in one fixed reading
    /// order that is the same on every launch (the order pages are numbered
    /// through, so a changing order would relabel them from one launch to the next):
    /// 1. the order of the spine, when it lists DTBook files;
    /// 2. else the order the SMIL files of the spine point at them, by the
    ///    `src` of their `text` elements (a conformant DAISY 3 spine lists SMIL
    ///    files), then any DTBook file no SMIL file points at, in the manifest's
    ///    document order. A SMIL file that is missing or damaged only orders
    ///    nothing: the files it would have pointed at come last;
    /// 3. else the manifest's document order, never a dictionary's.
    /// - Parameter orderingBySMIL: False when only membership matters,
    ///   to avoid opening every timing file again after an import.
    /// - Returns: The paths, empty when the manifest holds no DTBook file.
    /// - Throws: `ImportCancelled`, and no other error.
    private static func orderedDTBookPaths(
        of opfResult: DAISYOPFResult, opfPath: String, in provider: DAISYFileProvider, orderingBySMIL: Bool = true
    ) throws -> [String] {
        let opfDir = (opfPath as NSString).deletingLastPathComponent

        /// Whether a manifest item is a DTBook content file.
        func isDTBook(_ item: DAISYManifestItem) -> Bool {
            item.mediaType.contains("dtbook") || item.mediaType.contains("x-dtbook")
        }
        /// An item's path in the package, as it is read.
        func path(of item: DAISYManifestItem) -> String {
            opfDir.isEmpty ? item.href : "\(opfDir)/\(item.href)"
        }
        /// An item's path normalized, to compare with a SMIL file's references.
        func key(of item: DAISYManifestItem) -> String {
            ParserUtilities.resolvedPackagePath(item.href, relativeTo: opfPath, preserveFragment: false)
        }

        // 1. The spine's own DTBook files, in spine order.
        let spineItems = opfResult.spineItemRefs.compactMap { opfResult.manifest[$0] }
        let spineDTBooks = spineItems.filter(isDTBook)
        if !spineDTBooks.isEmpty { return spineDTBooks.map(path(of:)) }

        // 3. The manifest's DTBook files in document order.
        let manifestDTBooks = opfResult.manifestOrder.compactMap { opfResult.manifest[$0] }.filter(isDTBook)
        // One file has no order to find, so no SMIL file is read for it.
        guard orderingBySMIL, manifestDTBooks.count > 1 else { return manifestDTBooks.map(path(of:)) }

        // 2. The order the spine's SMIL files point at them.
        var itemsByKey: [String: DAISYManifestItem] = [:]
        for item in manifestDTBooks where itemsByKey[key(of: item)] == nil { itemsByKey[key(of: item)] = item }
        var ordered: [DAISYManifestItem] = []
        var placed = Set<String>()
        for smil in spineItems where smil.mediaType.lowercased().contains("smil") {
            let smilPath = path(of: smil)
            guard let sources = try ImportCancellation.attempt({
                try DAISYSMILParser(path: smilPath, in: provider).parseTextReferences()
            }) else { continue }
            for source in sources {
                let target = ParserUtilities.resolvedPackagePath(source, relativeTo: smilPath, preserveFragment: false)
                if let item = itemsByKey[target], placed.insert(target).inserted { ordered.append(item) }
            }
        }
        // Files no SMIL file points at keep the manifest's order, after those that are.
        let unpointedAt = manifestDTBooks.filter { !placed.contains(key(of: $0)) }
        return (ordered + unpointedAt).map(path(of:))
    }

    /// Convert one DTBook content file to Markdown, its pages numbered after
    /// the `pagesBefore` of the files before it. Text read before any
    /// damage is kept, and the damage goes to `reportIncompleteContent`
    /// instead of into the book's text.
    /// - Throws: `DAISYParserError.malformedXML` naming the file when it is
    ///   damaged before any text, or the provider's error when it is missing.
    private static func convertDTBook(
        at path: String,
        in provider: DAISYFileProvider,
        includesPages: Bool,
        pagesBefore: Int,
        reportIncompleteContent: (DAISYParserError) -> Void
    ) throws -> DTBookConversion {
        let conversion = try PictureMarkdown.$daisyDocument.withValue(path) {
            try DTBookToMarkdownConverter(
                path: path, in: provider, includesPages: includesPages, pagesBefore: pagesBefore
            ).convert()
        }
        if let diagnostic = conversion.diagnostic {
            reportIncompleteContent(diagnostic)
        }
        return conversion
    }

    /// Find a DTBook XML file by scanning for files with a <dtbook> root
    /// element. `XMLDocumentSniffer` decides, as it decides for a loose .xml
    /// file at import, so a DTBook is found whatever its encoding (UTF-16,
    /// ISO 8859-1, any declared one), however long its prolog, and under any
    /// file name. Only the first `scanLength` bytes of each file are looked
    /// at.
    /// - Throws: the error reading the first file that is damaged, when no
    ///   other file is a DTBook: that one may be the book's own, which is
    ///   then named rather than called absent (B86).
    private static func findDTBookXML(in files: [String], provider: DAISYFileProvider) throws -> String? {
        var damage: Error?
        for path in files where path.lowercased().hasSuffix(".xml") {
            do {
                if let data = try provider.readFileIfPresent(at: path), XMLDocumentSniffer.rootKind(of: data) == .dtbook {
                    return path
                }
            } catch {
                damage = damage ?? error
            }
        }
        if let damage { throw damage }
        return nil
    }

    /// Read metadata from a DAISY 3 OPF file
    private static func readDAISY3Metadata(from provider: DAISYFileProvider) throws -> DAISYMetadata? {
        let allFiles = provider.listFiles()
        guard let opfPath = opfPath(in: allFiles) else {
            // Without an OPF, the DTBook's own head and front matter name
            // the book. A damaged DTBook gives no metadata, and the import
            // names the book by its file: the text extraction reports the
            // damage in its own words.
            guard let xmlPath = try findDTBookXML(in: allFiles, provider: provider) else { return nil }
            return try ImportCancellation.attempt { try DAISYDTBookHeadParser(path: xmlPath, in: provider).parse() }
        }
        let result = try DAISYOPFParser(path: opfPath, in: provider).parse()
        return DAISYMetadata(title: result.title, authors: result.creators.names, narrators: result.narrators, publication: result.publication)
    }

    // MARK: - DAISY 2.02 Extraction

    /// Extract Markdown from a DAISY 2.02 book (XHTML content). With
    /// `includesPages`, each page the NCC lists (PG08) becomes a page marker
    /// in place of the content fragment holding its number, which is then not
    /// read. Internal so tests can drive it with an in-memory package.
    package static func extractDAISY202Markdown(
        from provider: DAISYFileProvider, includesPages: Bool = true, reportIncompleteContent: (DAISYParserError) -> Void = { _ in }
    ) throws -> String {
        let (ncc, references, markers, missing) = try navigation202(from: provider, includesPages: includesPages)
        // The book is read without the text these files lead to (B514).
        for file in missing { reportIncompleteContent(.malformedXML(file: file, reason: PackageDamage.missingFile)) }
        if !references.isEmpty {
            let markdown = try extractDAISY202Fragments(
                from: references, provider: provider, includesPages: includesPages, pageMarkers: markers,
                reportIncompleteContent: reportIncompleteContent
            )
            if !markdown.isEmpty { return markdown }
        }

        // An audio-only book can have just the NCC headings.
        var markdown = ""
        for heading in ncc.headings {
            let prefix = String(repeating: "#", count: min(heading.level, 6))
            markdown += "\n\(prefix) \(heading.text)\n\n"
        }
        return markdown.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The importer and formatted text follow the same headings and SMIL
    /// links (FU55). A page asks only for the text order and checks each
    /// path against its folder before opening it. Its check returns false
    /// for a missing file and throws for a file it must refuse. `missing`
    /// holds the SMIL files that the headings and pages name and the book
    /// lacks, each once.
    package static func navigation202(
        from provider: DAISYFileProvider, includesPages: Bool, admit: (String) throws -> Bool = { _ in true }
    ) throws -> (
        ncc: DAISY202NCCResult, references: [String], markers: [String: [DAISY202PageMarker]], missing: [String]
    ) {
        // Find ncc.html (case-insensitive)
        let allFiles = provider.listFiles()
        guard let nccPath = nccPath(in: allFiles), try admit(nccPath) else {
            throw DAISYParserError.missingContent("No ncc.html found for DAISY 2.02")
        }

        // Parse NCC for metadata and navigation structure
        let nccResult = try DAISY202NCCParser(path: nccPath, in: provider).parse()

        // Collect text fragments referenced by SMIL files, preserving NCC
        // heading order. Do not collapse "book.html#p1" down to "book.html":
        // many DAISY 2.02 books repeat wrapper/title text at the file level,
        // while SMIL points at the precise spoken fragment.
        var textReferences: [String] = []
        var seenReferences: Set<String> = []
        var smilFiles = DAISY202SMILCache(provider: provider)
        for heading in nccResult.headings {
            // A heading with no link names no file, and lacks none.
            guard ParserUtilities.splitFragment(heading.href).path.nonBlank != nil else { continue }
            // Heading href → SMIL file → text content file
            let smilFile = ParserUtilities.resolvedPackagePath(
                heading.href,
                relativeTo: nccPath,
                preserveFragment: false
            )

            // A missing SMIL file is skipped as before; a damaged one throws.
            if let smil = try smilFiles.references(at: smilFile, admit: admit) {
                for ref in smil.textReferences {
                    let textPath = ParserUtilities.resolvedPackagePath(
                        ref,
                        relativeTo: smilFile,
                        preserveFragment: true
                    )
                    if seenReferences.insert(textPath).inserted {
                        textReferences.append(textPath)
                    }
                }
            }
        }

        // The page markers, by the text reference each stands in for.
        var pageMarkers: [String: [DAISY202PageMarker]] = [:]
        if includesPages {
            pageMarkers = try pageMarkersByReference(nccResult.pages, nccPath: nccPath, smilFiles: &smilFiles, admit: admit)
        }

        return (nccResult, textReferences, pageMarkers, smilFiles.missing)
    }

    /// The page markers of a DAISY 2.02 book's NCC page entries (PG08), each
    /// under the resolved text reference (`file.html#id`) that holds the
    /// page's number, in NCC order. A page is labelled by its entry's words,
    /// or by its place in the NCC (1-based) when the entry has none.
    ///
    /// An entry's link names a SMIL `par` or `text` by id; that element's
    /// `text` source is the content fragment. An entry is dropped when it
    /// has no link with an id, its SMIL file is missing (a damaged SMIL file
    /// throws, as it does for a heading), the id is not in that file, or the
    /// source names a whole file: such a reference would make the marker take
    /// the place of the file's text.
    private static func pageMarkersByReference(
        _ pages: [NCCPage],
        nccPath: String,
        smilFiles: inout DAISY202SMILCache,
        admit: (String) throws -> Bool
    ) throws -> [String: [DAISY202PageMarker]] {
        var markers: [String: [DAISY202PageMarker]] = [:]
        for (index, page) in pages.enumerated() {
            let (path, fragment) = ParserUtilities.splitFragment(page.href)
            guard path.nonBlank != nil, !fragment.isEmpty else { continue }
            let smilFile = ParserUtilities.resolvedPackagePath(page.href, relativeTo: nccPath, preserveFragment: false)
            guard let smil = try smilFiles.references(at: smilFile, admit: admit),
                  let source = smil.textReferencesByID[fragment] else { continue }
            let reference = ParserUtilities.resolvedPackagePath(source, relativeTo: smilFile, preserveFragment: true)
            guard !ParserUtilities.splitFragment(reference).fragment.isEmpty else { continue }
            let marker = MarkdownPageMarker(label: page.label, ordinal: index + 1)
            markers[reference, default: []].append(DAISY202PageMarker(label: page.label, markdown: marker.markdown))
        }
        return markers
    }

    /// Extract DAISY 2.02 text references from their HTML fragments.
    /// Fragment-less references still convert the whole file, but SMIL
    /// references with #ids are narrowed to that element so content.md does not
    /// bake in duplicate wrapper text or unrelated file-level content.
    ///
    /// Every word is read once, even where references overlap. A reference
    /// inside a fragment already read (a sentence, then a word within it) is
    /// skipped, and a fragment enclosing one already read (the word, then its
    /// sentence) leaves the words read before out. Two different elements
    /// with the same words are both read: a repeated line is still a line.
    /// Sentences read one after another stay together in their paragraph or
    /// heading of the page (`DAISY202Text`).
    /// Internal so tests can drive it with an in-memory package.
    ///
    /// - Parameters:
    ///   - includesPages: passed to the HTML converter, so with false every
    ///     fragment converts exactly as before pages (PG08).
    ///   - pageMarkers: the page markers (see `pageMarkersByReference`) by the
    ///     reference each stands in for. Its markers are written where the
    ///     reference stood. If its element holds only the page
    ///     number it is not read and counts as read, so a fragment enclosing
    ///     it leaves its number out too; otherwise it is read as any
    ///     fragment is. A page whose content file is missing is dropped; a
    ///     damaged content file throws.
    ///   - reportIncompleteContent: told once of each content file that breaks
    ///     off, is empty, or is missing (B505, B514).
    package static func extractDAISY202Fragments(
        from references: [String],
        provider: DAISYFileProvider,
        includesPages: Bool = true,
        pageMarkers: [String: [DAISY202PageMarker]] = [:],
        reportIncompleteContent: (DAISYParserError) -> Void = { _ in }
    ) throws -> String {
        var documents: [String: SwiftSoup.Document] = [:]
        var htmlByPath: [String: String] = [:]
        var unread = Set<String>()
        var text = DAISY202Text()
        var ledger = DAISY202ReadingLedger()

        /// Only look past a number that the text reader will leave
        /// out. A caption the NCC points at is a real neighbour.
        func holdsNumber(_ element: SwiftSoup.Element, for markers: [DAISY202PageMarker]?) -> Bool {
            DAISY202NCCParser.isPageNumber(element, labels: markers?.map(\.label) ?? [])
        }

        for reference in references {
            let split = ParserUtilities.splitFragment(reference)
            guard !split.path.isEmpty else { continue }

            let doc: SwiftSoup.Document
            let html: String
            if let cachedDoc = documents[split.path], let cachedHTML = htmlByPath[split.path] {
                doc = cachedDoc
                html = cachedHTML
            } else {
                let stored = try provider.readFileIfPresent(at: split.path)
                guard let data = stored, !data.isEmpty else {
                    // Many references lead to one file: it is told once (B514).
                    if unread.insert(split.path).inserted {
                        let reason = stored == nil ? PackageDamage.missingFile : "the file is empty" // l10n: no (a parser's damage reason)
                        reportIncompleteContent(.malformedXML(file: split.path, reason: reason))
                    }
                    continue
                }
                html = TextFileDecoder.markupText(data)
                if HTMLParser.breaksOff(html) {
                    reportIncompleteContent(.malformedXML(file: split.path, reason: "its markup breaks off early")) // l10n: no (a parser's damage reason)
                }
                doc = try MarkupGuard.parse(html)
                // SwiftSoup indents each tag in a div. Its line endings
                // would split words such as T<b>he</b> in any language
                // (B365). Keep the old printer only for pre-page comparisons.
                if includesPages, let body = doc.body() {
                    doc.outputSettings().prettyPrint(pretty: false)
                    // Look past an NCC number before taking sentences
                    // apart. A mark may begin the next sentence alone
                    // on a line of the file, beside that number.
                    let flow = PublicationSemantics.ReadingFlow(source: html)
                    if flow.mayJoinLines {
                        HTMLReadingText.joinLines(in: body, flow: flow, daisy: .daisy202) { element, _ in
                            guard !pageMarkers.isEmpty else { return false }
                            let id = element.id()
                            return !id.isEmpty && holdsNumber(element, for: pageMarkers["\(split.path)#\(id)"])
                        }
                    }
                }
                documents[split.path] = doc
                htmlByPath[split.path] = html
            }

            // A page's marker is written where its fragment stood. When the
            // fragment holds only the page's own number, the marker stands
            // in its place and the number is not read. Any other fragment is
            // real text an NCC entry points at, such as a heading: the
            // marker goes before it and the text is read as ever, never lost.
            if let markers = pageMarkers[reference] {
                text.add(markers: markers.map(\.markdown))
                if let element = try doc.getElementById(split.fragment), holdsNumber(element, for: markers) {
                    ledger.markRead(element)
                    continue
                }
            }

            // The element a reference names, or the body for a whole file.
            // Words already read, inside an earlier fragment, are not repeated.
            let target: SwiftSoup.Element
            if split.fragment.isEmpty {
                guard let body = doc.body() else { continue }
                target = body
            } else if let element = try doc.getElementById(split.fragment) {
                target = element
            } else {
                continue
            }
            guard !ledger.isRead(target) else { continue }

            if includesPages, !split.fragment.isEmpty, isPhrase(target) {
                let words = PictureMarkdown.$daisyDocument.withValue(split.path) {
                    inlineText(of: target, ledger: ledger, includesPages: true)
                }
                text.add(sentence: target, reading: words, in: doc)
                ledger.markRead(target)
                continue
            }

            let fragmentMarkdown = try PictureMarkdown.$daisyDocument.withValue(split.path) {
                if split.fragment.isEmpty {
                    return convertDAISY202WholeFile(
                        html, document: doc, body: target, ledger: ledger, includesPages: includesPages
                    )
                }
                return try convertDAISY202FragmentElement(target, ledger: ledger, includesPages: includesPages)
            }
            ledger.markRead(target)

            // A line break is one, as in an EPUB (B201). Without pages the text is what it was.
            let normalized = ParserUtilities.normalizeMarkdownWhitespace(fragmentMarkdown, keepingBreaks: includesPages)
            guard !normalized.isEmpty else { continue }
            text.add(block: normalized, readFrom: target)
        }

        return ParserUtilities.normalizeMarkdownWhitespace(text.finished(), keepingBreaks: includesPages)
    }

    /// Tags DAISY 2.02 producers wrap sentences and phrases in. A fragment
    /// with one of these tags is read as plain words; see `inlineText(of:ledger:)`.
    private static let daisy202InlineFragmentTags: Set<String> = [
        "a", "span", "strong", "em", "b", "i", "sup", "sub"
    ]

    /// Whether `element` is a sentence or a phrase of a paragraph: it has one
    /// of those tags, or it is no block and holds none, as an acronym. A picture
    /// that a reference names itself stays a paragraph of its own.
    private static func isPhrase(_ element: SwiftSoup.Element) -> Bool {
        let tag = element.tagName().lowercased()
        if daisy202InlineFragmentTags.contains(tag) { return true }
        guard !["img", "br", "td", "th"].contains(tag), let parts = try? element.getAllElements() else { return false }
        return !parts.contains { HTMLReadingBoundary.of($0, tag: $0.tagName().lowercased()) == .paragraph }
    }

    /// Markdown for the element a SMIL reference names, without any part of
    /// it that an earlier fragment already read.
    private static func convertDAISY202FragmentElement(
        _ element: SwiftSoup.Element,
        ledger: DAISY202ReadingLedger,
        includesPages: Bool
    ) throws -> String {
        // Only a text without pages, which is compared with an old one, has a
        // sentence here: as it was then, a paragraph of its own (`DAISY202Text`).
        if daisy202InlineFragmentTags.contains(element.tagName().lowercased()) {
            return DAISY202NCCParser.normalizedWhitespace(inlineText(of: element, ledger: ledger, includesPages: false))
        }

        // Block fragments keep the converter's structure: headings,
        // paragraphs, lists. A block enclosing earlier fragments is
        // converted from a copy without them.
        let source = try ledger.containsRead(element) ? ledger.unreadCopy(of: element) : element
        let row = includesPages && rowElements.contains(element.tagName().lowercased())
        let html = try row ? rowHTML(of: source) : source.outerHtml()
        // The first pass joined the lines inside each cell. Without the
        // surrounding table, a second pass would take the end of one
        // cell's line for a wrap into the next cell (舟 櫂 became 舟櫂).
        return try HTMLToMarkdownConverter.convert(
            document: MarkupGuard.parse(html), readingFlow: PublicationSemantics.ReadingFlow(source: html),
            includesPages: includesPages, linesJoined: row
        )
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A reference to one of these elements can include several cells.
    private static let rowElements: Set<String> = ["thead", "tbody", "tfoot", "tr"]

    /// A row or row group referenced apart from its table loses its
    /// table tags when parsed as HTML. The printer used to put its own
    /// lines between the cells (B365). Supply just those spaces, keeping
    /// the old reading of a row on its own. A whole table still goes to
    /// the table reader. The ledger wraps its copies in a document.
    private static func rowHTML(of node: Node) throws -> String {
        guard let element = node as? SwiftSoup.Element,
              element is SwiftSoup.Document || rowElements.contains(element.tagName().lowercased())
        else { return try node.outerHtml() }
        return try element.getChildNodes().filter { ($0 as? TextNode)?.isBlank() != true }.map(rowHTML).joined(separator: " ")
    }

    /// Use the same joined lines for a whole file and for its fragments.
    /// After some fragment has been read, take just the part of the body
    /// still unread. For pre-page comparisons the document is untouched.
    private static func convertDAISY202WholeFile(
        _ html: String,
        document: SwiftSoup.Document,
        body: SwiftSoup.Element,
        ledger: DAISY202ReadingLedger,
        includesPages: Bool
    ) -> String {
        guard ledger.containsRead(body) else {
            return (try? HTMLToMarkdownConverter.convert(
                document: document, readingFlow: PublicationSemantics.ReadingFlow(source: html),
                includesPages: includesPages, linesJoined: includesPages
            )) ?? ""
        }
        return (try? HTMLToMarkdownConverter.convert(
            ledger.unreadCopy(of: body).outerHtml(),
            includesPages: includesPages
        )) ?? ""
    }

    /// The words of an inline fragment, each once and in source order, as
    /// plain text with the whitespace between and around them.
    ///
    /// Producers wrap each sentence or phrase in a span, emphasis, or link,
    /// often with text beside nested elements, as in
    /// `<span>The <em>quick</em> brown <strong>fox</strong></span>`.
    /// Emphasis and link syntax change nothing a listener hears, yet can
    /// corrupt what they do hear: CommonMark reads `**The **`, emphasis
    /// ending in a space as DAISY text often does, as literal asterisks, and
    /// a link whose SMIL destination contains a space as literal brackets.
    /// So an inline fragment contributes its words alone. Content outside
    /// the reading flow and parts an earlier fragment read are left out.
    /// Without pages a picture reads as its `alt`, as it did then.
    private static func inlineText(of element: SwiftSoup.Element, ledger: DAISY202ReadingLedger, includesPages: Bool) -> String {
        guard !PublicationSemantics.isExcludedFromReadingFlow(element) else { return "" }
        var words = ""
        appendInlineWords(of: element, to: &words, ledger: ledger, includesPages: includesPages)
        return words
    }

    /// Append the text of `node`'s children to `words`, in source order.
    private static func appendInlineWords(of node: Node, to words: inout String, ledger: DAISY202ReadingLedger, includesPages: Bool) {
        for child in node.getChildNodes() {
            if let text = child as? TextNode {
                let plain = text.getWholeText()
                words += includesPages && PictureMarkdown.includeNames ? MarkdownLiteral.escaped(plain) : plain
                continue
            }
            guard let element = child as? SwiftSoup.Element,
                  !PublicationSemantics.isExcludedFromReadingFlow(element),
                  !ledger.wasReadItself(element) else { continue }
            switch element.tagName().lowercased() {
            case "script", "style":
                continue
            case "br":
                // A line break still separates the words on either side.
                words += " "
            case "img":
                // An image reads as its description, as block conversion renders it.
                let description = includesPages ? HTMLReadingText.alternativeText(of: element) : try? element.attr("alt")
                if includesPages, PictureMarkdown.includeNames {
                    let source = (try? element.attr("src")) ?? ""
                    words += " " + PictureMarkdown.image(description ?? "", source: source) + " "
                } else {
                    words += " \(description ?? "") "
                }
            default:
                // A block nested in an inline element, invalid but seen in
                // real books, must not run its first or last word into its
                // neighbors.
                let boundary = element.isBlock() ? " " : ""
                words += boundary
                appendInlineWords(of: element, to: &words, ledger: ledger, includesPages: includesPages)
                words += boundary
            }
        }
    }

    /// Read metadata from a DAISY 2.02 ncc.html
    private static func readDAISY202Metadata(from provider: DAISYFileProvider) throws -> DAISYMetadata? {
        let allFiles = provider.listFiles()
        guard let nccPath = nccPath(in: allFiles) else {
            return nil
        }
        let result = try DAISY202NCCParser(path: nccPath, in: provider).parse()
        return DAISYMetadata(title: result.title, authors: result.creators.names, narrators: result.narrators, publication: result.publication)
    }
}

// MARK: - DAISY 2.02 Page Marker

/// A page marker of a DAISY 2.02 book (PG08), with the label its NCC entry
/// gave, which tells whether the content fragment it points at holds a page
/// number or real text (`DAISY202NCCParser.isPageNumber(_:labels:)`).
package struct DAISY202PageMarker: Equatable {
    /// The NCC entry's words, whitespace collapsed; empty when it had none.
    package let label: String
    /// The marker as written in content.md.
    package let markdown: String
}

// MARK: - DAISY 2.02 SMIL Cache

/// Reads each SMIL file of a DAISY 2.02 book once, however many headings and
/// pages point into it (PG08). Headings and page entries are read from the
/// same files, so without this each page would parse its file again.
private struct DAISY202SMILCache {
    /// The package the files are read from.
    let provider: DAISYFileProvider
    /// What each file read held, by path; nil for a file that is missing.
    private var filesByPath: [String: DAISYSMILReferences?] = [:]
    /// The files asked for that the package lacks, in the order asked for.
    private(set) var missing: [String] = []

    init(provider: DAISYFileProvider) {
        self.provider = provider
    }

    /// What the SMIL file at `path` points at; nil when the package lacks it
    /// (the book then goes on without it, as it always has, and `missing`
    /// names it).
    /// - Throws: `DAISYParserError.malformedXML` naming the file when it is
    ///   damaged, whether the provider refused it or its XML breaks off; a
    ///   file is never half-read.
    mutating func references(at path: String, admit: (String) throws -> Bool) throws -> DAISYSMILReferences? {
        if let known = filesByPath[path] { return known }
        let references: DAISYSMILReferences?
        if try admit(path), let data = try provider.readFileIfPresent(at: path) {
            references = try DAISYSMILParser(data: data, file: path).parseReferences()
        } else {
            references = nil
            missing.append(path)
        }
        filesByPath[path] = .some(references)
        return references
    }
}

private extension SwiftSoup.Element {
    /// The page the element stands in, whose settings say how it is written;
    /// nil for one that stands alone. SwiftSoup keeps its own way there to
    /// itself.
    var document: SwiftSoup.Document? {
        sequence(first: self, next: { $0.parent() }).firstResult { $0 as? SwiftSoup.Document }
    }
}

// MARK: - DAISY 2.02 Text

/// The text of a DAISY 2.02 book, put together from what its SMIL files point
/// at, as blocks of Markdown.
///
/// Many books point at each sentence, a `span` in a paragraph or a heading of
/// the page. A sentence goes on in the block of the one read before it, if it
/// comes after it in the page and nothing between the two divides paragraphs;
/// otherwise it begins a new one. The first of a heading begins a heading, or
/// the book would have no chapters (B373).
private struct DAISY202Text {
    /// What is finished, each a block of its own.
    private var blocks: [String] = []
    /// The paragraph or heading that the next sentence may go on in.
    private var open: Sentences?
    /// The page markers met since the last words. The next ones tell whether
    /// their pages begin inside a paragraph.
    private var markers: [String] = []
    /// Where the sentences stand in each page read so far.
    private var places: [ObjectIdentifier: DAISY202SentencePlaces] = [:]
    /// The headings whose first words have been read.
    private var begunHeadings: Set<ObjectIdentifier> = []
    /// Says the names of the columns before the cells, where they are asked for.
    private var cellNames = TableExtraction.current?.namesColumns == true ? DAISY202CellNames() : nil

    /// A block of sentences.
    private struct Sentences {
        /// Its Markdown so far.
        var markdown: String
        /// Its first sentence.
        let first: SwiftSoup.Element
        /// The page it stands in.
        let page: ObjectIdentifier
        /// Where its last sentence stands in the page, and the text of that.
        var last: DAISY202SentencePlaces.Place
        var lastText: String
    }

    /// Adds the markers of pages that begin before whatever is added next.
    mutating func add(markers more: [String]) {
        markers += more
    }

    /// Adds `markdown`, which `element` reads as, in lines of its own.
    mutating func add(block markdown: String, readFrom element: SwiftSoup.Element) {
        closeBlock()
        blocks += markers
        markers = []
        blocks.append(cellNames?.naming(markdown, readFrom: element) ?? markdown)
    }

    /// Adds `sentence`, an inline element of `page`, whose words are `text`
    /// with the whitespace around them.
    mutating func add(sentence: SwiftSoup.Element, reading text: String, in page: SwiftSoup.Document) {
        let words = DAISY202NCCParser.normalizedWhitespace(text)
        guard !words.isEmpty else { return }
        // As Markdown literals, or "1. a person who is blind" would lose its number (B201).
        // A sentence retaining images has already escaped each text
        // node. Escaping the whole would turn its image into spoken syntax.
        let markdown = PictureMarkdown.includeNames ? words : MarkdownLiteral.escaped(words)
        let key = ObjectIdentifier(page)
        // The page is walked through once, at its first sentence.
        let known = places[key] ?? DAISY202SentencePlaces(in: page)
        places[key] = known
        let place = known[sentence]

        if var block = open, block.page == key, place.goesOn(after: block.last) {
            open = nil // or the text would be copied with every sentence
            if Self.areApart(block.lastText, text, spaced: place.hasSpace(after: block.last), acrossAPage: !markers.isEmpty) {
                block.markdown += " "
            }
            if place.heading == nil {
                // The page begins at the next word.
                for marker in markers { MarkdownMarkerWriter.write(marker, inline: true, into: &block.markdown) }
            } else {
                // A page that begins in a heading is written before it, as in any page.
                blocks += markers
            }
            block.markdown += markdown
            (block.last, block.lastText) = (place, text)
            open = block
        } else {
            closeBlock()
            blocks += markers
            var opening = ""
            if let heading = place.heading, begunHeadings.insert(heading.element).inserted {
                opening = String(repeating: "#", count: heading.level) + " "
            }
            open = Sentences(markdown: opening + markdown, first: sentence, page: key, last: place, lastText: text)
        }
        markers = []
    }

    /// The whole text. Nothing can be added afterwards.
    mutating func finished() -> String {
        closeBlock()
        return (blocks + markers).joined(separator: "\n\n")
    }

    /// Ends the paragraph or heading that sentences go on in.
    private mutating func closeBlock() {
        guard let block = open else { return }
        open = nil
        blocks.append(cellNames?.naming(block.markdown, readFrom: block.first) ?? block.markdown)
    }

    /// Whether a space belongs between two sentences that follow each other,
    /// with the texts `first` and `second`. The page's own whitespace says so,
    /// `spaced` if it has some between the two. Chinese and Japanese need no
    /// other. Elsewhere the number of a page that begins between the two keeps
    /// them apart, and so does the end of a sentence, or "One." and "Two."
    /// would read as one word; but a word may go on, as "T" and "he".
    private static func areApart(_ first: String, _ second: String, spaced: Bool, acrossAPage: Bool) -> Bool {
        guard !spaced, let last = first.unicodeScalars.last, let next = second.unicodeScalars.first,
              !last.properties.isWhitespace, !next.properties.isWhitespace else { return true }
        if WordScript.isUnspaced(goingIn: first.unicodeScalars.reversed()), WordScript.isUnspaced(goingIn: second.unicodeScalars) { return false }
        return acrossAPage || (CharacterSet.alphanumerics.contains(next) && !CharacterSet.alphanumerics.contains(last))
    }
}

/// Where the elements of a page that are sentences may stand in it.
private struct DAISY202SentencePlaces {
    /// How far a walk through the page has come.
    fileprivate struct Mark {
        /// How many elements have begun.
        var elements = 0
        /// How many beginnings and ends of blocks were passed, and line breaks.
        /// Those inside a heading, which takes one line, are spaces.
        var divisions = 0
        /// How many texts with whitespace, and other spaces, were passed.
        var spaces = 0
    }

    /// Where one element stands.
    struct Place {
        fileprivate let start: Mark
        fileprivate let end: Mark
        /// The heading it stands in.
        let heading: (element: ObjectIdentifier, level: Int)?

        /// Whether it comes after `other`, with nothing that divides
        /// paragraphs between or inside the two.
        func goesOn(after other: Place) -> Bool {
            start.elements > other.end.elements && other.start.divisions == end.divisions
        }

        /// Whether the page has whitespace between `other`, which comes before
        /// it, and this one.
        func hasSpace(after other: Place) -> Bool {
            start.spaces > other.end.spaces
        }
    }

    private var places: [ObjectIdentifier: Place] = [:]

    /// The place of `element`, which must stand in the page.
    subscript(element: SwiftSoup.Element) -> Place {
        places[ObjectIdentifier(element)] ?? Place(start: Mark(), end: Mark(), heading: nil)
    }

    /// Walks through `page` once.
    init(in page: SwiftSoup.Document) {
        /// A step of the walk, which keeps its own stack: imports run on a small one.
        enum Step {
            case begin(Node)
            case end(SwiftSoup.Element, Mark, HTMLReadingBoundary, heading: (element: ObjectIdentifier, level: Int)?)
        }
        var mark = Mark()
        var heading: (element: ObjectIdentifier, level: Int)?

        /// Passes the beginning or the end of an element with `tag`.
        func pass(_ boundary: HTMLReadingBoundary, _ tag: String) {
            guard boundary != .none else { return }
            if heading == nil, boundary == .paragraph || ["br", "td", "th"].contains(tag) { mark.divisions += 1 } else { mark.spaces += 1 }
        }

        var steps = [Step.begin(page)]
        while let step = steps.popLast() {
            switch step {
            case .begin(let node):
                if let text = node as? TextNode, text.getWholeText().contains(where: \.isWhitespace) { mark.spaces += 1 }
                guard let element = node as? SwiftSoup.Element else { continue }
                let tag = element.tagName().lowercased()
                let boundary = HTMLReadingBoundary.of(element, tag: tag, daisy: .daisy202)
                pass(boundary, tag)
                mark.elements += 1
                steps.append(.end(element, mark, boundary, heading: heading))
                if heading == nil, let level = HTMLReadingText.headingLevel(of: tag) { heading = (ObjectIdentifier(element), level) }
                steps += element.getChildNodes().reversed().map(Step.begin)
            case let .end(element, start, boundary, outer):
                heading = outer
                if !element.id().isEmpty { places[ObjectIdentifier(element)] = Place(start: start, end: mark, heading: heading) }
                pass(boundary, element.tagName().lowercased())
            }
        }
    }
}

// MARK: - DAISY 2.02 Cell Names

/// The names of the columns (FR25) for the cells that a DAISY 2.02 book's SMIL
/// files point at one by one, or by the sentences in them. Each is a paragraph of
/// its own, which begins with its column's name. A table that they point at
/// whole, or that stands in a larger part, has its names from the converter.
///
/// A row that they point at as a whole has none: with the switch off too, its
/// cells are read with only a space between them.
private struct DAISY202CellNames {
    /// What is said before the cells of each table met so far.
    private var labels: [ObjectIdentifier: [ObjectIdentifier: String]] = [:]
    /// The cells whose first words have been read.
    private var begunCells: Set<ObjectIdentifier> = []

    /// `markdown`, which `fragment` reads as, after the name of its column if
    /// it is a cell or the first words of one. A cell with a block needing
    /// lines of its own has no name, as in a row (`TableRowMarkdown`).
    mutating func naming(_ markdown: String, readFrom fragment: SwiftSoup.Element) -> String {
        guard let cell = Self.closest(["td", "th"], to: fragment), let table = Self.closest(["table"], to: cell),
              TableRowMarkdown.readsWords(markdown), begunCells.insert(ObjectIdentifier(cell)).inserted else { return markdown }
        let key = ObjectIdentifier(table)
        if labels[key] == nil { labels[key] = HTMLTableNames(of: table, flow: .unknownSource).labels }
        guard let label = labels[key]?[ObjectIdentifier(cell)], !Self.holdsOwnLineBlock(cell) else { return markdown }
        return TableRowMarkdown.naming(markdown, label)
    }

    /// Has the table around `node`, in a copy that is about to be converted,
    /// say no names, because `part` was taken out of it: without one of its
    /// cells or rows the others may stand in other columns.
    static func dropNames(ofTableAround node: Node, lacking part: SwiftSoup.Element) throws {
        guard TableExtraction.current?.namesColumns == true,
              ["thead", "tbody", "tfoot", "tr", "th", "td"].contains(part.tagName().lowercased()) else { return }
        try closest(["table"], to: node)?.attr("role", "presentation")
    }

    /// The first of `node` and the elements around it that has one of `tags`.
    private static func closest(_ tags: Set<String>, to node: Node) -> SwiftSoup.Element? {
        sequence(first: node) { $0.parent() }.lazy.compactMap { $0 as? SwiftSoup.Element }.first { tags.contains($0.tagName().lowercased()) }
    }

    /// Whether `element` holds a block needing lines of its own.
    private static func holdsOwnLineBlock(_ element: SwiftSoup.Element) -> Bool {
        element.children().array().contains { HTMLReadingText.ownLineTags.contains($0.tagName().lowercased()) || holdsOwnLineBlock($0) }
    }
}

// MARK: - DAISY 2.02 Reading Ledger

/// Remembers which elements of the DAISY 2.02 content documents have been
/// read into the book's text, so SMIL references that overlap (a sentence,
/// then a word inside it, or the reverse) never speak the same words twice.
///
/// Elements are recorded by identity; the parsed documents stay cached, and
/// so alive, for the whole extraction. Deleting read elements from the DOM
/// would be simpler, but every deletion invalidates SwiftSoup's id index, and
/// rebuilding it for each of a long book's thousands of references is
/// quadratic.
private struct DAISY202ReadingLedger {
    /// Elements whose words are already in the text.
    private var readElements: Set<ObjectIdentifier> = []
    /// Every ancestor of a read element: converting one of these must leave
    /// out the part already read.
    private var readContainers: Set<ObjectIdentifier> = []

    /// Whether `element`'s words are already in the text, because it or an
    /// element enclosing it was read.
    func isRead(_ element: SwiftSoup.Element) -> Bool {
        var candidate: SwiftSoup.Element? = element
        while let current = candidate {
            if readElements.contains(ObjectIdentifier(current)) { return true }
            candidate = current.parent()
        }
        return false
    }

    /// Whether `element` itself was read. Inside a fragment being converted,
    /// no enclosing element was read, so this is the only check needed.
    func wasReadItself(_ element: SwiftSoup.Element) -> Bool {
        readElements.contains(ObjectIdentifier(element))
    }

    /// Whether some element inside `element` was already read.
    func containsRead(_ element: SwiftSoup.Element) -> Bool {
        readContainers.contains(ObjectIdentifier(element))
    }

    /// Record that `element`'s words are now in the text.
    mutating func markRead(_ element: SwiftSoup.Element) {
        readElements.insert(ObjectIdentifier(element))
        var ancestor = element.parent()
        while let container = ancestor {
            // A container already recorded has had all its ancestors recorded.
            guard readContainers.insert(ObjectIdentifier(container)).inserted else { break }
            ancestor = container.parent()
        }
    }

    /// A deep copy of `element` without the elements already read, in a
    /// document of its own that is written out as the element's is.
    /// Only the copy changes: the cached document keeps serving later lookups.
    func unreadCopy(of element: SwiftSoup.Element) throws -> SwiftSoup.Element {
        // `copy()` is SwiftSoup's deep copy. `copy(parent:)` would share the
        // original children, and removing one would edit the document itself.
        // An element's copy is always an element; the cast only satisfies the
        // compiler, since `copy()` is typed `Any`.
        guard let copy = element.copy() as? SwiftSoup.Element else { return element }
        try removeReadElements(correspondingTo: element, from: copy)
        let page = SwiftSoup.Document("")
        if let settings = element.document?.outputSettings() { page.outputSettings(settings) }
        try page.prependChild(copy)
        return page
    }

    /// Remove from `copy` the counterparts of the read elements inside
    /// `original`. A deep copy's child lists line up with the original's.
    private func removeReadElements(correspondingTo original: Node, from copy: Node) throws {
        let originals = original.getChildNodes()
        let copies = copy.getChildNodes()
        // Work back to front, so no removal shifts an index still to visit.
        for index in originals.indices.reversed() {
            guard let element = originals[index] as? SwiftSoup.Element else { continue }
            if wasReadItself(element) {
                try copies[index].remove()
                try DAISY202CellNames.dropNames(ofTableAround: copy, lacking: element)
            } else if containsRead(element) {
                try removeReadElements(correspondingTo: element, from: copies[index])
            }
        }
    }
}
