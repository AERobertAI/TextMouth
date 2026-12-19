import Foundation
import SwiftSoup
import TextMouthBase
import ZIPFoundation

// MARK: - An eBraille Package (FMT40)

/// An eBraille 1.0 publication (DAISY, August 2025): a braille book whose text
/// is Unicode braille in HTML, in an EPUB 3 container. Packaged it is a ZIP
/// named `.ebrl`; unpacked it is a folder, in which `META-INF` and `mimetype`
/// are optional. Either way `package.opf` and the navigation document
/// `index.html` stand at the root (eBraille 1.0 §4.2, §4.6, §4.7).
///
/// This type opens the package and tells what its package document says: the
/// metadata of the book, the braille systems it names (`a11y:brailleSystem`),
/// and the content documents of its reading order, in order, without the
/// navigation document, which only labels the book's headings in braille
/// (`EBrailleReader` reads the content itself). It reuses the EPUB reader's
/// archive opening, package-document parsing, and metadata (`EPUBParser`) and
/// the DAISY reader's file providers, which read a ZIP archive and a folder
/// alike (`DAISYFileProvider`), as `BardBraillePackage` does for NLS books.
///
/// Nothing here imports a book: `FileImportService` does, from this type's
/// `readMetadata(from:)` (E2), after `BrailleBookReader.isEBrailleSource(_:)`
/// has said by the file's extension that the book is one, and
/// `BookFormat.promotingEBraille(_:at:)` has told an `.epub` that is one by
/// `namesEBraille(at:)`.
package struct EBraillePackage {

    // MARK: - Recognizing a Package

    /// The extension of a packaged eBraille publication.
    package static let fileExtension = "ebrl"

    /// The package document's name at the root of every eBraille publication.
    static let packageDocumentName = "package.opf"

    /// Whether `formats`, the `dc:format` texts of a package document, name
    /// the format eBraille: one that begins "eBraille" in any letter case
    /// ("eBraille 1.0", §5.3.3.6). The one test, for this reader and for the
    /// marker files of an unpacked folder (`MarkerFacts.isEBraille`).
    static func namesEBraille(formats: [String]) -> Bool {
        formats.contains { $0.lowercased().hasPrefix("ebraille") }
    }

    /// Whether the package document of the publication at `url` names the
    /// format eBraille (`dc:format`), read alone: the reading order and the
    /// content documents are not looked at. It tells an eBraille book saved as
    /// `.epub` from an EPUB (`BookFormat.promotingEBraille(_:at:)`), so one
    /// whose reading order is damaged is refused in eBraille's words, never
    /// read by the EPUB reader, which would take its braille for print. False
    /// for a file that is no ZIP archive, for a package with no package
    /// document or one that cannot be read, and for one past the limits of
    /// any book's package (`PackageGuard`), which the EPUB reader then refuses
    /// in the same words.
    package static func namesEBraille(at url: URL) -> Bool {
        guard let opened = try? openPackageDocument(at: url),
              let fields = try? readFields(in: opened.xml, file: opened.documentPath) else { return false }
        return fields.namesEBraille
    }

    // MARK: - What the Package Says

    /// Where the package's files are read from: its ZIP archive or folder.
    let provider: DAISYFileProvider
    /// The package's files, found by path in constant time, in any letter
    /// case (`FileIndex`): listed once, as the lookups of the reading order
    /// and of the page list need.
    let files: FileIndex
    /// The package document's path in `provider`.
    let packageDocumentPath: String
    /// The package document's manifest and reading order, as the EPUB reader
    /// reads them.
    let package: EPUBParser.OPFData
    /// What the package document says about the book and its braille.
    let fields: Fields
    /// The paths of the content documents in `provider`, in the reading
    /// order: the spine's HTML documents, each once, without the navigation
    /// document. Never empty.
    let contentPaths: [String]
    /// The navigation document's path in `provider`, when the package has one
    /// and its file is there (the manifest item with the property `nav`, else
    /// the item that is `index.html` beside the package document).
    let navigationPath: String?

    /// The braille facts of a package document, in the words it writes them.
    struct Fields: Equatable {
        /// Every `dc:format`, trimmed ("eBraille 1.0"); required exactly once.
        var formats: [String] = []
        /// Every `a11y:brailleSystem`, trimmed ("UEB", "ueb grade2"); required
        /// once or more, in the book's order.
        var brailleSystems: [String] = []
        /// The cell type, "6" or "8" (`a11y:brailleCellType`, formerly
        /// `a11y:cellType`), when the package says it.
        var cellType: String?
        /// The language tag of the book, "en-Brai", when it says one.
        var language: String = ""

        /// Whether the package names the format eBraille
        /// (`EBraillePackage.namesEBraille(formats:)`).
        var namesEBraille: Bool {
            EBraillePackage.namesEBraille(formats: formats)
        }
    }

    /// The files of a package, found by the path a reference writes, in
    /// constant time: as spelled, or else in any letter case, since a package
    /// made on another system may spell a reference in another case. The
    /// first file listed at a spelling wins, as a first-match scan finds it.
    struct FileIndex {
        /// The files by their exact spelling.
        private let exact: Set<String>
        /// The first file at each spelling, lowercased.
        private let byLowercasedPath: [String: String]

        /// The index of `paths`, read once.
        init(_ paths: [String]) {
            var byLowercasedPath: [String: String] = [:]
            for path in paths where byLowercasedPath[path.lowercased()] == nil {
                byLowercasedPath[path.lowercased()] = path
            }
            self.exact = Set(paths)
            self.byLowercasedPath = byLowercasedPath
        }

        /// The file named `path`, as the package spells it: the one spelled
        /// so, else the first in any letter case; nil when there is none.
        func file(_ path: String) -> String? {
            exact.contains(path) ? path : byLowercasedPath[path.lowercased()]
        }
    }

    // MARK: - Opening

    /// Opens the eBraille publication at `url`: a packaged `.ebrl` file (or an
    /// EPUB or ZIP holding one) or an unpacked folder. It is read with the
    /// EPUB reader's archive and package code, whose refusals that name an
    /// EPUB are said in words true of an eBraille book (`EBrailleRefusal`).
    /// - Throws: the file system's `CocoaError.fileReadNoSuchFile` for a path
    ///   with no file, as a missing BRF's reading throws it;
    ///   `EBrailleRefusal.notAZIPArchive` for a file that is not a ZIP archive;
    ///   `EncryptedArchiveError` for a password-protected one;
    ///   `EBrailleRefusal.missingPackageDocument` when no package document is
    ///   at the root or named by `container.xml`; `EPUBParserError.damagedFile`
    ///   naming the package document when it lists no reading order or none
    ///   of it is a content document, or naming a content document the reading
    ///   order lists that is not there (or is too large), or the first file
    ///   of an archive that could be read only in part (B76); and what reading the
    ///   package document throws (`EPUBParser.readingXML`), and
    ///   `PackageGuardRefusal` for a package of too many entries or too much
    ///   once unpacked (`PackageGuard`). `ImportCancelled` once the import
    ///   is cancelled, checked between the package's reads.
    static func open(at url: URL) throws -> EBraillePackage {
        let opened = try openPackageDocument(at: url, forImport: true)
        try ImportCancellation.throwIfCancelled()
        let documentPath = opened.documentPath
        let files = opened.files
        let package = try readPackageDocument(opened.xml, file: documentPath)
        let fields = try readFields(in: opened.xml, file: documentPath)

        // The navigation document is skipped in the reading order: its labels
        // are not needed, since the content's own headings make the book's
        // table of contents.
        let navigation = navigationReference(of: package, packageDocumentPath: documentPath).flatMap(files.file)
        var paths: [String] = []
        // The paths kept so far, so a document listed twice is kept once
        // without a scan of the list for each item.
        var kept = Set<String>()
        for item in package.spineItemRefs.compactMap({ package.manifest[$0] }) where isContentDocument(item) {
            let named = resolved(item.href, relativeTo: documentPath)
            guard let found = files.file(named) else {
                throw EPUBParserError.damagedFile(
                    file: named, reason: "the book's package lists it, but it is not there" // l10n: no (a parser's damage reason)
                )
            }
            if found != navigation, kept.insert(found).inserted { paths.append(found) }
        }
        guard !paths.isEmpty else {
            throw EPUBParserError.damagedFile(
                file: documentPath, reason: "its reading order lists no braille content document" // l10n: no (a parser's damage reason)
            )
        }
        return EBraillePackage(
            provider: opened.provider, files: files, packageDocumentPath: documentPath, package: package, fields: fields,
            contentPaths: paths, navigationPath: navigation
        )
    }

    /// A package opened as far as its package document: where its files are
    /// read from, its files, and the package document's path and text.
    private struct OpenedPackageDocument {
        let provider: DAISYFileProvider
        let files: FileIndex
        let documentPath: String
        let xml: String
    }

    /// Opens the package at `url` and reads its package document, the one
    /// way every reader of a package begins (`open(at:)`, `namesEBraille(at:)`,
    /// `readMetadata(from:)`), so each opens the archive once and lists it once.
    /// - Parameter forImport: Whether the whole book is to be read, as
    ///   `open(at:)` says: an archive that could be read only in part is
    ///   refused (B76), and the import's Cancel is heard between the reads.
    ///   The others only ask what the package document says.
    /// - Throws: as `open(at:)` throws before it reads the reading order.
    private static func openPackageDocument(at url: URL, forImport: Bool = false) throws -> OpenedPackageDocument {
        let provider = try makeProvider(for: url, wholeArchive: forImport)
        let files = FileIndex(provider.listFiles())
        if forImport { try ImportCancellation.throwIfCancelled() }
        let documentPath = try packageDocumentPath(in: provider, files: files)
        return OpenedPackageDocument(
            provider: provider, files: files, documentPath: documentPath, xml: try text(at: documentPath, in: provider)
        )
    }

    /// The provider of the files of the publication at `url`: the folder's
    /// own, read in place, or the ZIP archive's, opened as an EPUB's is (a
    /// password-protected archive is refused in words that say so), with the
    /// file list kept once.
    /// - Throws: as `openArchive(at:)` throws, and, for a `wholeArchive`, as
    ///   `ArchiveFileProvider.refuseShortListing(damage:)` throws.
    private static func makeProvider(for url: URL, wholeArchive: Bool) throws -> DAISYFileProvider {
        var isFolder: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
        if isFolder.boolValue { return CachingFileProvider(wrapping: DirectoryFileProvider(baseURL: url)) }
        // The package guard admitted the archive by the sizes it records
        // (`PackageGuard`), so no file is read past its own.
        let provider = ArchiveFileProvider(archive: try openArchive(at: url, wholeArchive: wholeArchive), holdingToDeclaredSizes: true)
        if wholeArchive { try provider.refuseShortListing(damage: EPUBParserError.damagedFile) }
        return CachingFileProvider(wrapping: provider)
    }

    /// The ZIP archive at `url`, opened by the EPUB reader's code
    /// (`EPUBParser.openArchive(at:)`), whose two refusals that name an EPUB
    /// are said as an eBraille book's: a file that is no ZIP archive in
    /// eBraille's words, and a missing file in the file system's, as a missing
    /// BRF's reading says it.
    /// - Throws: `EBrailleRefusal.notAZIPArchive`, `CocoaError.fileReadNoSuchFile`,
    ///   and `EncryptedArchiveError` for a password-protected archive.
    private static func openArchive(at url: URL, wholeArchive: Bool) throws -> Archive {
        do {
            return try EPUBParser.openArchive(at: url, wholeArchive: wholeArchive)
        } catch EPUBParserError.invalidArchive {
            throw EBrailleRefusal.notAZIPArchive
        } catch EPUBParserError.fileNotFound {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: url.path])
        }
    }

    /// The manifest and reading order of the package document `xml`, at
    /// `file` in the package, as the EPUB reader reads them
    /// (`EPUBParser.parseOPF(_:file:)`), with its refusal of a package
    /// document that lists no reading order, which names an EPUB, said as the
    /// damage of that document is said in any book (`PackageDamage`).
    /// - Throws: `EPUBParserError.damagedFile` naming `file` for no reading
    ///   order, and what reading the document throws (`EPUBParser.readingXML`).
    private static func readPackageDocument(_ xml: String, file: String) throws -> EPUBParser.OPFData {
        do {
            return try EPUBParser.parseOPF(xml, file: file)
        } catch EPUBParserError.missingSpine {
            throw EPUBParserError.damagedFile(file: file, reason: "it lists no reading order") // l10n: no (a parser's damage reason)
        }
    }

    /// The package document's path: the one `META-INF/container.xml` names
    /// when the package has the container and the file is there, otherwise
    /// `package.opf` at the root (the container is optional in eBraille,
    /// §4.6).
    /// - Throws: `EBrailleRefusal.missingPackageDocument` when there is neither.
    private static func packageDocumentPath(in provider: DAISYFileProvider, files: FileIndex) throws -> String {
        if let container = files.file(EPUBParser.containerPath),
           let named = try? EPUBParser.parseContainerForOPFPath(try text(at: container, in: provider)),
           let found = files.file(named) {
            return found
        }
        if let root = files.file(packageDocumentName) { return root }
        throw EBrailleRefusal.missingPackageDocument
    }

    /// The text of the file at `path`, decoded as UTF-8 (a leading byte order
    /// mark left out), after its size is checked against the one limit a
    /// braille book has (`BrailleBookReader.maximumFileBytes`) where the
    /// provider can tell it, so no file larger is read.
    /// - Throws: `BrailleFileError.fileTooLarge`, the provider's errors, and
    ///   `EPUBParserError.damagedFile` for text that is not UTF-8.
    static func text(at path: String, in provider: DAISYFileProvider) throws -> String {
        if let size = provider.byteCount(of: path), size > BrailleBookReader.maximumFileBytes {
            throw BrailleFileError.fileTooLarge
        }
        let data = try provider.readFile(at: path)
        guard data.count <= BrailleBookReader.maximumFileBytes else { throw BrailleFileError.fileTooLarge }
        guard var text = String(data: data, encoding: .utf8) else {
            throw EPUBParserError.damagedFile(file: path, reason: "it is not text in UTF-8") // l10n: no (a parser's damage reason)
        }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        return text
    }

    // MARK: - The Package Document

    /// Whether a manifest item can be a content document of the reading order:
    /// an HTML or XHTML document that is not the navigation document.
    private static func isContentDocument(_ item: EPUBParser.ManifestItem) -> Bool {
        item.mediaType.lowercased().contains("html") && !isNavigationItem(item)
    }

    /// Whether a manifest item has the property `nav`, which marks the
    /// navigation document.
    private static func isNavigationItem(_ item: EPUBParser.ManifestItem) -> Bool {
        item.properties.lowercased().split(whereSeparator: \.isWhitespace).contains("nav")
    }

    /// The path in the package that `href`, written in the file at `base`,
    /// names, without any "#id" after it (`ParserUtilities.resolvedPackagePath`),
    /// with a backslash read as a slash, as a producer on another system may
    /// write one (APH's reference to its tactile graphic).
    private static func resolved(_ href: String, relativeTo base: String) -> String {
        ParserUtilities.resolvedPackagePath(href.replacingOccurrences(of: "\\", with: "/"), relativeTo: base, preserveFragment: false)
    }

    /// The navigation document's path as the package spells it, resolved
    /// against the package document: the item with the property `nav`, or,
    /// when none has it, the item that is `index.html` beside the package
    /// document, where eBraille requires it (§4.2, §8.2). An `index.html` in a
    /// folder below is a content document, and stays in the reading order. Nil
    /// for a book with neither. It is a reference, not yet looked up in the
    /// files.
    private static func navigationReference(of package: EPUBParser.OPFData, packageDocumentPath: String) -> String? {
        let items = package.manifest.values.sorted { $0.href < $1.href }
        if let named = items.first(where: isNavigationItem) {
            return resolved(named.href, relativeTo: packageDocumentPath)
        }
        let entryPage = resolved("index.html", relativeTo: packageDocumentPath)
        return items.lazy.map { resolved($0.href, relativeTo: packageDocumentPath) }
            .first { $0.caseInsensitiveCompare(entryPage) == .orderedSame }
    }

    /// The braille facts of the package document `xml`, found in one walk:
    /// every `dc:format` and `dc:language`, and the `meta` properties the
    /// eBraille vocabulary adds (`a11y:brailleSystem`, `a11y:brailleCellType`
    /// or its old name `a11y:cellType`).
    private static func readFields(in xml: String, file: String) throws -> Fields {
        try EPUBParser.readingXML(xml, file: file) { document in
            let index = XMLElementIndex(document)
            /// The trimmed, non-empty text of every element named `name`.
            func texts(of name: String) -> [String] {
                index.elements(named: name)
                    .compactMap { $0.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            }
            /// The text of every `meta` whose property is `property`, in any
            /// letter case, as the prefix `a11y:` is fixed by the vocabulary.
            func metas(_ property: String) -> [String] {
                index.elements(named: "meta").compactMap { meta in
                    guard meta.attribute(forName: "property")?.stringValue?.lowercased() == property else { return nil }
                    return meta.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
                }.filter { !$0.isEmpty }
            }
            return Fields(
                formats: texts(of: "format"),
                brailleSystems: metas("a11y:braillesystem"),
                cellType: metas("a11y:braillecelltype").first ?? metas("a11y:celltype").first,
                language: texts(of: "language").first ?? ""
            )
        }
    }

    // MARK: - Metadata

    /// Whether the package names the format eBraille (`Fields.namesEBraille`).
    var namesEBraille: Bool {
        fields.namesEBraille
    }

    /// The package's metadata for the library, as the EPUB reader reads it
    /// (`EPUBParser.parseMetadata(_:file:)`): the title, author, publisher,
    /// date, language, and identifier. A book with no title has an empty one.
    func metadata() throws -> EPUBMetadata {
        try EPUBParser.parseMetadata(EBraillePackage.text(at: packageDocumentPath, in: provider), file: packageDocumentPath)
    }

    /// The title and author of the eBraille publication at `url`, read from
    /// its package document alone, as `namesEBraille(at:)` reads it: the
    /// reading order and the content documents are not looked at, since an
    /// import has read and walked them before it asks (`EBrailleReader.importTable`),
    /// and a book too damaged to read is refused there; nil when `url` is no
    /// publication or its package document cannot be read.
    package static func readMetadata(from url: URL) -> (title: String, author: String, epub: EPUBMetadata)? {
        guard let opened = try? openPackageDocument(at: url),
              let metadata = try? EPUBParser.parseMetadata(opened.xml, file: opened.documentPath) else { return nil }
        let author = AuthorPlaceholder.isUnknownAuthor(metadata.author) ? "" : metadata.author
        return (metadata.title, author, metadata)
    }

    // MARK: - The Page List

    /// The print page numbers the navigation document's page list gives, by
    /// the target of each entry, "path#id": the path resolved against the
    /// navigation document and found among the package's files as a content
    /// document is, in any letter case, so it is the path the reader's walk
    /// names that document by; the number is the `title` of the entry's link,
    /// which eBraille requires beside the braille label (§8.3.2). Empty for a
    /// book with no navigation document or no page list.
    /// - Throws: what reading and parsing the navigation document throws.
    func pageListTitles() throws -> [String: String] {
        guard let path = navigationPath else { return [:] }
        try ImportCancellation.throwIfCancelled()
        let document = try MarkupGuard.parse(EBraillePackage.text(at: path, in: provider))
        var titles: [String: String] = [:]
        for list in try document.select("nav") where PublicationSemantics.isPageList(list) {
            for link in try list.select("a[href]") {
                let title = ((try? link.attr("title")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { continue }
                let href = (try? link.attr("href")) ?? ""
                let named = EBraillePackage.resolved(href, relativeTo: path)
                let fragment = ParserUtilities.splitFragment(href).fragment
                let target = (files.file(named) ?? named) + (fragment.isEmpty ? "" : "#" + fragment)
                // The first entry for a target is the one kept.
                if titles[target] == nil { titles[target] = title }
            }
        }
        return titles
    }
}

// MARK: - eBraille's Refusals (E2)

/// Why an eBraille book is refused, in words of its own (FMT40, E2): the
/// package is read with the EPUB reader's archive and package code, whose
/// sentences name an EPUB, which a person who chose an eBraille book was never
/// given. Damage inside a book is said as any book's is (`PackageDamage`),
/// in sentences that name no format, and so is a book too large to read
/// (`BrailleFileError`).
package enum EBrailleRefusal: LocalizedError, LogDescribing, Equatable {
    /// The `.ebrl` file, or the `.epub` an eBraille book was saved as, is no
    /// ZIP archive.
    case notAZIPArchive
    /// The book has no package document: none at its root, and none that a
    /// `META-INF/container.xml` names.
    case missingPackageDocument
    /// Every braille code the book names (`a11y:brailleSystem`) is one
    /// TextMouth has no table for: the first, as the book writes it.
    case unknownBrailleCode(String)
    /// The book's content documents hold no braille cell, as a book of print
    /// given an eBraille name does.
    case noBraille

    package var errorDescription: String? {
        switch self {
        case .notAZIPArchive: return EBrailleWording.notAZIPArchive
        case .missingPackageDocument: return EBrailleWording.missingPackageDocument
        case let .unknownBrailleCode(code): return EBrailleWording.unknownBrailleCode(code)
        case .noBraille: return EBrailleWording.noBraille
        }
    }

    /// The refusal in English for the debug log, which stays English whatever
    /// language the interface speaks (FR34).
    package var logDescription: String {
        switch self {
        case .notAZIPArchive: return "The eBraille file could not be opened as a ZIP archive." // l10n: no (debug log)
        case .missingPackageDocument: return "The eBraille book is missing its package document (package.opf)." // l10n: no (debug log)
        case let .unknownBrailleCode(code):
            return "This eBraille book is written in the braille code “\(code)”, which TextMouth has no table for." // l10n: no (debug log)
        case .noBraille: return "This eBraille book holds no braille to read." // l10n: no (debug log)
        }
    }
}

/// The words an eBraille book's refusals say (`EBrailleRefusal`), kept in one
/// place so a test pins each.
package enum EBrailleWording {
    /// The refusal of an eBraille file that is no ZIP archive.
    package static var notAZIPArchive: String {
        // Translators: Why an eBraille book (a braille book in one file named .ebrl) could not be imported: it could not be opened as a ZIP archive. eBraille is a format's name and stays as it is.
        InterfaceText.line("eBraille.notAZIPArchive", "The eBraille file could not be opened as a ZIP archive.")
    }

    /// The refusal of an eBraille book that has no package document.
    package static var missingPackageDocument: String {
        // Translators: Why an eBraille book could not be imported: it lacks its package document, the file that lists its parts. eBraille is a format's name, and package.opf a file's name; both stay as they are.
        InterfaceText.line("eBraille.missingPackageDocument", "The eBraille book is missing its package document (package.opf).")
    }

    /// The refusal of an eBraille book written in braille codes TextMouth has
    /// no table for, naming the first `code` as the book writes it.
    package static func unknownBrailleCode(_ code: String) -> String {
        // Translators: Why an eBraille book could not be imported: TextMouth has no braille table for the braille code the book says it is written in. %@ is the code as the book names it, such as "UEB grade2", and stays as it is.
        InterfaceText.line("eBraille.unknownBrailleCode", "This eBraille book is written in the braille code “\(code)”, which TextMouth has no table for.")
    }

    /// The refusal of an eBraille book that holds no braille.
    package static var noBraille: String {
        // Translators: Why an eBraille book could not be imported: its pages hold no braille, as a book of print given an eBraille file's name does.
        InterfaceText.line("eBraille.noBraille", "This eBraille book holds no braille to read.")
    }
}
