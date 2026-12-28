import CryptoKit
import Foundation
import TextMouthArchives
import TextMouthBase
import ZIPFoundation

// MARK: - A Book Kept Unpacked in a Folder (FR79)

/// What an unpacked book is: the folder an EPUB, a Word, PowerPoint, or Excel
/// file, or an OpenDocument file unzips to, told by the marker files at its
/// top and never by its name. The one place the rules live, for
/// `BookFormat.detect(from:)`, the import, and `importSources(for:)`.
///
/// Every reader of these formats reads one file, so an unpacked book is
/// imported by packing its folder into the file it came from
/// (`pack(_:into:beforeWriting:)`), which the import then reads as it reads any file; the
/// folder itself is never changed.
///
/// What the folder is is decided in the order of the design
/// (`research/FORMATS-DEC7-2026-12-07.md`, "Telling what a folder holds"):
/// eBraille, EPUB, DAISY 2.02, DAISY 3 (the OPF of an EPUB's own namespace
/// being EPUB's), Office Open XML, OpenDocument. A DAISY book and an NLS
/// BARD braille book are no publication folder: they keep the route they
/// always had.
package struct PublicationFolder: Equatable, Sendable {

    /// The kinds of unpacked book.
    enum Kind: Equatable, Sendable, CaseIterable {
        /// An EPUB: `META-INF/container.xml` naming its package document, or
        /// a `mimetype` file reading `application/epub+zip`, or a lone
        /// package document of EPUB's namespace at the top.
        case epub
        /// A Word document (Office Open XML whose main part is in `word/`).
        case wordDocument
        /// A PowerPoint presentation (main part in `ppt/`).
        case presentation
        /// An Excel workbook (main part in `xl/`).
        case workbook
        /// An OpenDocument text document, or its template.
        case openDocumentText
        /// An OpenDocument presentation, or its template.
        case openDocumentPresentation
        /// An OpenDocument spreadsheet, or its template.
        case openDocumentSpreadsheet
        /// An eBraille package (`package.opf` whose `dc:format` begins
        /// "eBraille", FMT40): a braille book, packed into its `.ebrl` file.
        case eBraille
    }

    /// What the folder is.
    let kind: Kind

    /// The paths, inside the folder, of the only files that are the book's,
    /// for a book that lies loose among other files (FR79,
    /// `PublicationIndexFile.looseBook(_:at:)`); nil when the folder is the
    /// book, whose every file is the book's.
    package var members: Set<String>?

    /// A folder of the kind `kind`, every file of it the book's.
    init(kind: Kind) {
        self.kind = kind
    }

    /// The book format the packed file imports as; nil for a kind that is
    /// recognized but not read, should one be added, which imports as nothing.
    package var bookFormat: BookFormat? {
        switch kind {
        case .epub: return .epub
        case .wordDocument: return .docx
        case .presentation, .openDocumentPresentation: return .slides
        case .workbook, .openDocumentSpreadsheet: return .spreadsheet
        case .openDocumentText: return .odt
        case .eBraille: return .braille
        }
    }

    /// The extension of the single file the folder packs into, which names
    /// the packed file so the import reads it as the format it is.
    var fileExtension: String {
        switch kind {
        case .epub: return "epub"
        case .wordDocument: return "docx"
        case .presentation: return "pptx"
        case .workbook: return "xlsx"
        case .openDocumentText: return "odt"
        case .openDocumentPresentation: return "odp"
        case .openDocumentSpreadsheet: return "ods"
        case .eBraille: return "ebrl"
        }
    }

    // MARK: Constants

    /// The most bytes read of any marker file. The same figure as the XML
    /// sniffer's scan (`XMLDocumentSniffer.scanLength`): a marker names what
    /// it says within its first lines, and a longer one is cut there.
    static let markerReadLimit = XMLDocumentSniffer.scanLength

    /// The package document's namespace in EPUB.
    static let epubPackageNamespace = "http://www.idpf.org/2007/opf"
    /// The media type an EPUB's container gives its package document.
    private static let epubPackageMediaType = "application/oebps-package+xml"
    /// What an EPUB's `mimetype` file reads.
    private static let epubMimetype = "application/epub+zip"
    /// What an OpenDocument file's `mimetype` starts with.
    private static let openDocumentMimetypePrefix = "application/vnd.oasis.opendocument."
    /// The package document eBraille names `package.opf` at its top.
    static let eBraillePackageName = "package.opf"

    // MARK: Telling the Kind

    /// What the folder at `url` is, or nil when it is no unpacked book of
    /// these kinds: not a folder, a TextMouth package, a DAISY book, an NLS
    /// BARD braille book, a folder of audio, or a folder of anything else.
    /// Reads only marker files at the folder's top (and its `META-INF`),
    /// each capped (`markerReadLimit`), never a symbolic link, never a
    /// hidden file.
    package static func detect(at url: URL) -> PublicationFolder? {
        // A plain file is the common case (this is asked of every file the
        // import meets), so it is turned away first and cheaply.
        guard FolderContents.isFolder(url), url.pathExtension.lowercased() != "tmb" else { return nil }
        // An NLS BARD braille book keeps the route it has (FMT56).
        guard !BardBraillePackage.isPackage(at: url) else { return nil }
        let names = topLevelNames(of: url)
        return kind(ofFolderAt: url, names: names).map(PublicationFolder.init(kind:))
    }

    /// The kind, by the order of the design, given the folder's visible
    /// top-level names.
    private static func kind(ofFolderAt folder: URL, names: Set<String>) -> Kind? {
        // eBraille: its package document at the top names itself so.
        if names.contains(eBraillePackageName),
           let facts = MarkerFacts.read(of: [eBraillePackageName], in: folder), facts.isEBraille {
            return .eBraille
        }
        // EPUB by its container, or by its `mimetype` file. An OPF that
        // names eBraille wins over EPUB, even one the container names.
        if let container = MarkerFacts.read(of: ["META-INF", "container.xml"], in: folder),
           let rootfile = container.rootfiles.first(where: { $0.mediaType == nil || $0.mediaType == epubPackageMediaType }) {
            let components = rootfile.path.split(separator: "/").map(String.init)
            if isInsideFolder(components), MarkerFacts.read(of: components, in: folder)?.isEBraille == true {
                return .eBraille
            }
            return .epub
        }
        let mimetype = readText(of: ["mimetype"], in: folder)
        if mimetype == epubMimetype { return .epub }
        // DAISY 2.02 keeps the route it has.
        if names.contains(where: DAISYParser.isNCCFileName) { return nil }
        // A lone package document at the top: of EPUB's namespace it is
        // EPUB's, of DAISY 3's or none it is a DAISY book's.
        let packageDocuments = names.filter { ($0 as NSString).pathExtension.lowercased() == "opf" }
        if packageDocuments.count == 1, let only = packageDocuments.first {
            // One listing none of the files beside it is a book's details,
            // no book (`isDetailsRecord(_:)`).
            let document = folder.appendingPathComponent(only)
            if isEPUBPackageDocument(document), !PublicationIndexFile.listsNoFileBesideIt(packageDocumentAt: document) {
                return .epub
            }
            return nil
        }
        if !packageDocuments.isEmpty { return nil }
        if let officeKind = officeOpenXMLKind(of: folder, names: names) { return officeKind }
        return openDocumentKind(mimetype: mimetype, in: folder, names: names)
    }

    /// Whether the file at `url` is a package document of EPUB's namespace.
    private static func isEPUBPackageDocument(_ url: URL) -> Bool {
        MarkerFacts.read(of: [url.lastPathComponent], in: url.deletingLastPathComponent())?.rootNamespace == epubPackageNamespace
    }

    /// Whether the file at `url` is a book's details kept beside its file: a
    /// package document of EPUB's namespace listing none of the files beside
    /// it, as the `metadata.opf` a Calibre library keeps in each book's folder
    /// (FR79). Its folder is no book kept unpacked, nor a DAISY book.
    package static func isDetailsRecord(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "opf" && isEPUBPackageDocument(url)
            && PublicationIndexFile.listsNoFileBesideIt(packageDocumentAt: url)
    }

    /// Office Open XML: `[Content_Types].xml` and `_rels/.rels`, whose
    /// `officeDocument` relationship names the main part, and its folder
    /// says which program's file this is.
    private static func officeOpenXMLKind(of folder: URL, names: Set<String>) -> Kind? {
        guard names.contains("[Content_Types].xml"), names.contains("_rels"),
              let rels = MarkerFacts.read(of: ["_rels", ".rels"], in: folder),
              let main = rels.relationships.first(where: { $0.type.hasSuffix("/officeDocument") }) else { return nil }
        // A target may be written from the package's root with a slash.
        let target = main.target.hasPrefix("/") ? String(main.target.dropFirst()) : main.target
        if target.hasPrefix("word/") { return .wordDocument }
        if target.hasPrefix("ppt/") { return .presentation }
        if target.hasPrefix("xl/") { return .workbook }
        return nil
    }

    /// OpenDocument: a `mimetype` file naming a text, presentation, or
    /// spreadsheet document (or its template), and `META-INF/manifest.xml`.
    private static func openDocumentKind(mimetype: String?, in folder: URL, names: Set<String>) -> Kind? {
        guard let mimetype, mimetype.hasPrefix(openDocumentMimetypePrefix), names.contains("META-INF"),
              regularFileExists(["META-INF", "manifest.xml"], in: folder) else { return nil }
        switch String(mimetype.dropFirst(openDocumentMimetypePrefix.count)) {
        case "text", "text-template": return .openDocumentText
        case "presentation", "presentation-template": return .openDocumentPresentation
        case "spreadsheet", "spreadsheet-template": return .openDocumentSpreadsheet
        default: return nil
        }
    }

    // MARK: The Folder's Checksum and Packing

    /// The checksum the book is known by: the folder's own, from the MD5 of
    /// each regular file and its path (`ContentChecksum.folderHash(of:in:)`),
    /// so importing the same folder again, from wherever it is, is a duplicate.
    /// Every byte is read, so an import's Cancel stops the reading at the
    /// next file (`ImportCancellation`): a folder may hold gigabytes.
    /// - Throws: `PackageGuardRefusal` past a limit, `ImportCancelled` once
    ///   the import is cancelled, or the error reading a file.
    package static func contentHash(of folder: URL, only members: Set<String>? = nil) throws -> String {
        try ContentChecksum.folderHash(
            of: inventory(of: folder, only: members).paths, in: folder, beforeEachFile: ImportCancellation.throwIfCancelled
        )
    }

    /// The checksum of the book whose packed file, in its package, is `file`:
    /// the one `contentHash(of:)` gave the folder it was packed from, made
    /// again from the packed file's entries, which are that folder's files
    /// under the same paths (`pack(_:into:beforeWriting:)`). So the book's package checks
    /// out against its record, which keeps the folder's checksum, as opening
    /// or importing a .tmb package requires
    /// (`FileImportService.inspectContent(of:describedBy:)`). Nil for a file
    /// no kind packs into, and for one that cannot be read as a ZIP archive.
    ///
    /// The file may be a hostile one, so it is held to the limits of any
    /// book's package before a byte is inflated (`PackageGuard`: its entries,
    /// and the total they declare), and each entry is held to the size it
    /// declares, so the whole inflates no more than the limit however its
    /// entries lie. An import's Cancel stops the reading at the next entry.
    /// - Throws: `PackageGuardRefusal` past a limit, `ArchiveEntryOverflow`
    ///   for an entry that holds more than it declares, and `ImportCancelled`
    ///   once the import is cancelled.
    package static func contentHash(ofPackedFileAt file: URL) throws -> String? {
        guard packedFileExtensions.contains(file.pathExtension.lowercased()),
              let archive = Archive.openedForReading(at: file) else { return nil }
        try PackageGuard.admit(archive)
        var files: [(path: String, digest: String)] = []
        for entry in archive.entries where entry.type == .file {
            try ImportCancellation.throwIfCancelled()
            // Each entry is read through once, as the folder's file was.
            var digest = Insecure.MD5()
            do {
                _ = try ArchiveEntryReader.stream(entry, in: archive) { digest.update(data: $0) }
            } catch let overflow as ArchiveEntryOverflow {
                throw overflow
            } catch {
                // An entry that cannot be read is no match for any checksum.
                return nil
            }
            files.append((entry.path, digest.finalize().lowercaseHex))
        }
        return ContentChecksum.folderHash(ofDigests: files)
    }

    /// The extensions of the files a folder of a kind that is read packs
    /// into: those whose packed file a book's package may hold.
    private static let packedFileExtensions = Set(
        Kind.allCases.map(PublicationFolder.init(kind:)).filter { $0.bookFormat != nil }.map(\.fileExtension)
    )

    /// The paths, inside `folder`, of the files that make the book: every
    /// regular file but the hidden ones (Finder's `.DS_Store` and `._`
    /// copies), no symbolic link followed. Stop the listing at either ZIP
    /// limit before hashing or packing. Check afresh for the packer since
    /// files can change while the checksum is being read (FU48).
    ///
    /// A loose book's files (`members`) are read one by one, so the other
    /// files of its folder count for nothing, however many they are.
    private static func inventory(of folder: URL, only members: Set<String>? = nil) throws -> (paths: [String], byteCount: Int64) {
        var totals = ArchiveInspection()
        let admit = { (attributes: [FileAttributeKey: Any]) in
            try ImportCancellation.throwIfCancelled()
            guard let size = attributes[.size] as? NSNumber else { throw CocoaError(.fileReadUnknown) }
            try PackageGuard.admitEntry(ofSize: size.uint64Value, counting: &totals)
        }
        guard let members else {
            let paths = try FolderContents.allRegularFilePaths(in: folder, keepsHidden: keepsHidden, checkingFile: admit)
            return (paths, totals.declaredSize)
        }
        let paths = members.sortedStably()
        for path in paths {
            try admit(FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(path).path))
        }
        return (paths, totals.declaredSize)
    }

    /// The iPhone's sent-files list shows the size it can find even for a
    /// folder that is unreadable in part or too large to import.
    package static func byteCount(of folder: URL) -> Int64 {
        FolderContents.regularFilePaths(in: folder, keepsHidden: keepsHidden).reduce(Int64(0)) { total, path in
            let size = (try? folder.appendingPathComponent(path).resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            return total.clampedPlus(Int64(size))
        }
    }

    /// Whether the hidden file at `path`, relative to the folder, is part of
    /// the book: an Office Open XML package's `_rels/.rels`, hidden by its
    /// name, names the book's main part, so a copy without it is no book.
    private static func keepsHidden(_ path: String) -> Bool {
        path == "_rels/.rels" || path.hasSuffix("/_rels/.rels")
    }

    /// Packs the regular files of `folder` into the new ZIP archive `file`:
    /// `mimetype` first and stored when there is one (as EPUB and
    /// OpenDocument require), then every other file in name order, each
    /// compressed or stored as `compression(of:)` says. The files are those
    /// the checksum reads (`inventory(of:)`): no symbolic link is followed
    /// and no hidden file but an Office package's `_rels/.rels` is packed.
    /// The folder is only read. An import's Cancel stops the packing at the
    /// next file (`ImportCancellation`).
    /// The importer checks free space against the current size before the
    /// archive is created, even if the folder grew during the checksum.
    /// - Throws: `PackageGuardRefusal`, `ImportCancelled`, or an error
    ///   checking the disk, reading a file or writing the archive.
    package func pack(_ folder: URL, into file: URL, beforeWriting: (Int64) throws -> Void = { _ in }) throws {
        let (paths, bytes) = try Self.inventory(of: folder, only: members)
        try beforeWriting(bytes)
        let archive = try Archive(url: file, accessMode: .create)
        let ordered = paths.filter { $0 == Self.mimetypeName } + paths.filter { $0 != Self.mimetypeName }.sortedStably()
        for path in ordered {
            try ImportCancellation.throwIfCancelled()
            try archive.addEntry(with: path, relativeTo: folder, compressionMethod: Self.compression(of: path))
        }
    }

    /// How the file at `path`, relative to the folder, is packed: `mimetype`
    /// is stored, as the formats require, and so is a file its own format
    /// already compresses (`storedExtensions`); every other file is deflated.
    static func compression(of path: String) -> CompressionMethod {
        let isCompressedAlready = storedExtensions.contains((path as NSString).pathExtension.lowercased())
        return path == mimetypeName || isCompressedAlready ? .none : .deflate
    }

    /// The extensions of the pictures, audio, video, and web fonts a book may
    /// hold, which their own formats compress. Deflate cannot shrink them: on
    /// incompressible bytes zlib gave 1.0003 times the input at about 60 MB a
    /// second (measured December 7, 2026), so deflating a folder's gigabyte
    /// of audio would add some 17 seconds to its import for nothing.
    private static let storedExtensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "webp",
        "mp3", "m4a", "m4b", "aac", "ogg", "oga", "opus",
        "mp4", "m4v", "mov", "webm",
        "woff", "woff2"
    ]

    /// The name of the entry that comes first, stored, in an EPUB or
    /// OpenDocument file.
    private static let mimetypeName = "mimetype"

    /// The name the folder's packed file is given: the folder's own name,
    /// with the kind's extension unless it already ends in it ("Harbor
    /// Guide.epub" stays, "Harbor Guide" becomes "Harbor Guide.epub").
    package func packedFileName(for folder: URL) -> String {
        let name = folder.lastPathComponent
        return name.lowercased().hasSuffix(".\(fileExtension)") ? name : "\(name).\(fileExtension)"
    }

    // MARK: Reading Markers

    /// The visible names at the top of `folder`: hidden files (Finder's
    /// `.DS_Store`, an editor's lock file) are never markers. Foundation
    /// itself never lists the `._` copies macOS leaves beside files.
    static func topLevelNames(of folder: URL) -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return Set(names.filter { !$0.hasPrefix(".") })
    }

    /// Whether `components`, a path read from a marker file, stays inside
    /// the folder: no empty part, no `.` or `..`, no absolute path.
    static func isInsideFolder(_ components: [String]) -> Bool {
        !components.isEmpty && !components.contains { $0.isEmpty || $0 == "." || $0 == ".." }
    }

    /// Whether `components` name a regular file inside `folder`: every part
    /// but the last a real folder, the last a regular file, none a symbolic
    /// link, so no marker leads outside the folder.
    static func regularFileExists(_ components: [String], in folder: URL) -> Bool {
        guard isInsideFolder(components) else { return false }
        var location = folder
        for (index, component) in components.enumerated() {
            location.appendPathComponent(component)
            let type = (try? FileManager.default.attributesOfItem(atPath: location.path))?[.type] as? FileAttributeType
            if index == components.count - 1 { return type == .typeRegular }
            guard type == .typeDirectory else { return false }
        }
        return false
    }

    /// The first `limit` bytes of the marker file `components` in `folder`,
    /// or nil when it is no regular file inside it or cannot be read.
    static func readMarker(_ components: [String], in folder: URL, limit: Int = markerReadLimit) -> Data? {
        guard regularFileExists(components, in: folder),
              let handle = try? FileHandle(forReadingFrom: components.reduce(folder) { $0.appendingPathComponent($1) })
        else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: limit)
    }

    /// The text of the marker file `components`, trimmed of white space, or
    /// nil when it cannot be read as UTF-8.
    private static func readText(of components: [String], in folder: URL) -> String? {
        readMarker(components, in: folder)
            .flatMap { String(data: $0, encoding: .utf8) }?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - What a Marker File Says

/// The few facts the marker files of an unpacked book hold, read from the
/// start of the file with Foundation's XML parser, which never fetches an
/// external entity and which a cut or damaged file only ends early: whatever
/// it read before stays.
final class MarkerFacts: NSObject, XMLParserDelegate {
    /// The namespace of the file's root element.
    private(set) var rootNamespace: String?
    /// The local name of the file's root element.
    private(set) var rootName: String?
    /// The files the marker lists, as it writes their paths, in its order:
    /// a package document's manifest items (`href`, from its own folder), an
    /// Office Open XML package's overridden parts (`PartName`), and an
    /// OpenDocument manifest's entries (`full-path`), both from the top.
    private(set) var listedPaths: [String] = []
    /// The `dc:format` texts of a package document.
    private(set) var formats: [String] = []
    /// The `rootfile` elements of an EPUB's container.
    private(set) var rootfiles: [(path: String, mediaType: String?)] = []
    /// The `Relationship` elements of an Office Open XML `.rels` file.
    private(set) var relationships: [(type: String, target: String)] = []
    /// The text of the `format` element being read, nil outside one.
    private var formatText: String?
    /// Whether the root element has been seen.
    private var sawRoot = false

    /// Whether a package document names eBraille as its format
    /// (`EBraillePackage.namesEBraille(formats:)`, the one test).
    var isEBraille: Bool { EBraillePackage.namesEBraille(formats: formats) }

    /// The facts the marker file `components` in `folder` holds, from its
    /// first `limit` bytes; nil when it is no readable regular file inside
    /// the folder.
    static func read(of components: [String], in folder: URL, limit: Int = PublicationFolder.markerReadLimit) -> MarkerFacts? {
        guard let data = PublicationFolder.readMarker(components, in: folder, limit: limit) else { return nil }
        let facts = MarkerFacts()
        let parser = XMLParser.untrusted(data, delegate: facts, namespaces: true)
        // A cut or damaged file ends the parse with an error; what was read
        // before it counts.
        _ = parser.parse()
        return facts
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if !sawRoot {
            sawRoot = true
            rootNamespace = namespaceURI
            rootName = elementName
        }
        switch elementName {
        case "item": // l10n: no (an XML element name, not interface text)
            if let href = attributeDict["href"] { listedPaths.append(href) } // l10n: no (an XML attribute name, not interface text)
        case "Override": // l10n: no (an XML element name, not interface text)
            if let part = attributeDict["PartName"] { listedPaths.append(part) } // l10n: no (an XML attribute name, not interface text)
        case "file-entry": // l10n: no (an XML element name, not interface text)
            // The parser gives an attribute by its prefixed name.
            if let path = attributeDict["manifest:full-path"] ?? attributeDict["full-path"] { listedPaths.append(path) } // l10n: no (XML attribute names, not interface text)
        case "format": formatText = ""
        case "rootfile": rootfiles.append((attributeDict["full-path"] ?? "", attributeDict["media-type"]))
        case "Relationship": // l10n: no (an XML element name, not interface text)
            relationships.append((attributeDict["Type"] ?? "", attributeDict["Target"] ?? "")) // l10n: no (XML attribute names, not interface text)
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        formatText? += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard elementName == "format", let text = formatText else { return }
        formats.append(text.trimmingCharacters(in: .whitespacesAndNewlines))
        formatText = nil
    }
}
