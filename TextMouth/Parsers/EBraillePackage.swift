import Foundation
import SwiftSoup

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
/// `isPackage(at:)` and `readMetadata(from:)` (E2).
package struct EBraillePackage {

    // MARK: - Recognizing a Package

    /// The extension of a packaged eBraille publication.
    package static let fileExtension = "ebrl"

    /// The package document's name at the root of every eBraille publication.
    static let packageDocumentName = "package.opf"

    /// The extensions of the files that can hold a packaged eBraille
    /// publication besides the folder: its own, and an EPUB or ZIP the
    /// publication was saved as, which "might not be recognized as an eBraille
    /// publication" (§4.7), so its metadata decides.
    private static let packagedExtensions: Set<String> = [fileExtension, "epub", "zip"]

    /// Whether `url` is an eBraille publication: a `.ebrl` file or a folder
    /// that opens as one, or a folder, `.epub`, or `.zip` whose package
    /// document names the format eBraille (`dc:format`, "eBraille 1.0"). A
    /// plain EPUB, a DAISY or BARD book, and any file that is no ZIP archive
    /// are not, and no other kind of file is opened to find out.
    package static func isPackage(at url: URL) -> Bool {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder),
              isFolder.boolValue || packagedExtensions.contains(url.pathExtension.lowercased()),
              let package = try? open(at: url) else { return false }
        return package.namesEBraille || (!isFolder.boolValue && url.pathExtension.lowercased() == fileExtension)
    }

    // MARK: - What the Package Says

    /// Where the package's files are read from: its ZIP archive or folder.
    let provider: DAISYFileProvider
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
    }

    // MARK: - Opening

    /// Opens the eBraille publication at `url`: a packaged `.ebrl` file (or an
    /// EPUB or ZIP holding one) or an unpacked folder.
    /// - Throws: `EPUBParserError.fileNotFound` for a path with no file,
    ///   `.invalidArchive` for a file that is not a ZIP archive,
    ///   `EncryptedArchiveError` for a password-protected one, `.missingOPF`
    ///   when no package document is at the root or named by `container.xml`,
    ///   `.missingSpine` when it lists no reading order, `.damagedFile` naming
    ///   a content document the reading order lists that is not there (or is
    ///   too large), or one that lists no content document at all, and what
    ///   reading the package document throws (`EPUBParser.readingXML`).
    static func open(at url: URL) throws -> EBraillePackage {
        let provider = try makeProvider(for: url)
        let files = provider.listFiles()
        let documentPath = try packageDocumentPath(in: provider, files: files)
        let xml = try text(at: documentPath, in: provider)
        let package = try EPUBParser.parseOPF(xml, file: documentPath)
        let fields = try readFields(in: xml, file: documentPath)

        // The navigation document is skipped in the reading order: its labels
        // are not needed, since the content's own headings make the book's
        // table of contents.
        let navigation = navigationReference(of: package, packageDocumentPath: documentPath).flatMap { file($0, among: files) }
        var paths: [String] = []
        for item in package.spineItemRefs.compactMap({ package.manifest[$0] }) where isContentDocument(item) {
            let named = resolved(item.href, relativeTo: documentPath)
            let found = file(named, among: files)
            guard let found else {
                throw EPUBParserError.damagedFile(
                    file: named, reason: "the book's package lists it, but it is not there" // l10n: no (a parser's damage reason)
                )
            }
            if found != navigation, !paths.contains(found) { paths.append(found) }
        }
        guard !paths.isEmpty else {
            throw EPUBParserError.damagedFile(
                file: documentPath, reason: "its reading order lists no braille content document" // l10n: no (a parser's damage reason)
            )
        }
        return EBraillePackage(
            provider: provider, packageDocumentPath: documentPath, package: package, fields: fields,
            contentPaths: paths, navigationPath: navigation
        )
    }

    /// The provider of the files of the publication at `url`: the folder's
    /// own, read in place, or the ZIP archive's, opened as an EPUB's is (a
    /// password-protected archive is refused in words that say so), with the
    /// file list kept once.
    private static func makeProvider(for url: URL) throws -> DAISYFileProvider {
        var isFolder: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
        let base: DAISYFileProvider = isFolder.boolValue
            ? DirectoryFileProvider(baseURL: url)
            : ArchiveFileProvider(archive: try EPUBParser.openArchive(at: url))
        return CachingFileProvider(wrapping: base)
    }

    /// The file of `files` named `path`, found as it is spelled or, failing
    /// that, in any letter case (a package made on another system).
    private static func file(_ path: String, among files: [String]) -> String? {
        files.first { $0 == path } ?? files.first { $0.caseInsensitiveCompare(path) == .orderedSame }
    }

    /// The package document's path: the one `META-INF/container.xml` names
    /// when the package has the container and the file is there, otherwise
    /// `package.opf` at the root (the container is optional in eBraille,
    /// §4.6).
    private static func packageDocumentPath(in provider: DAISYFileProvider, files: [String]) throws -> String {
        if let container = file(EPUBParser.containerPath, among: files),
           let named = try? EPUBParser.parseContainerForOPFPath(try text(at: container, in: provider)),
           let found = file(named, among: files) {
            return found
        }
        if let root = file(packageDocumentName, among: files) { return root }
        throw EPUBParserError.missingOPF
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

    /// Whether the package names the format eBraille: a `dc:format` that
    /// begins "eBraille" in any letter case ("eBraille 1.0", §5.3.3.6).
    var namesEBraille: Bool {
        fields.formats.contains { $0.lowercased().hasPrefix("ebraille") }
    }

    /// The package's metadata for the library, as the EPUB reader reads it
    /// (`EPUBParser.parseMetadata(_:file:)`): the title, author, publisher,
    /// date, language, and identifier. A book with no title has an empty one.
    func metadata() throws -> EPUBMetadata {
        try EPUBParser.parseMetadata(EBraillePackage.text(at: packageDocumentPath, in: provider), file: packageDocumentPath)
    }

    /// The title and author of the eBraille publication at `url`, read from
    /// its package document; nil when `url` is no publication or its package
    /// cannot be read.
    package static func readMetadata(from url: URL) -> (title: String, author: String, epub: EPUBMetadata)? {
        guard let metadata = try? open(at: url).metadata() else { return nil }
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
        let document = try MarkupGuard.parse(EBraillePackage.text(at: path, in: provider))
        let files = provider.listFiles()
        var titles: [String: String] = [:]
        for list in try document.select("nav") where PublicationSemantics.isPageList(list) {
            for link in try list.select("a[href]") {
                let title = ((try? link.attr("title")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { continue }
                let href = (try? link.attr("href")) ?? ""
                let named = EBraillePackage.resolved(href, relativeTo: path)
                let fragment = ParserUtilities.splitFragment(href).fragment
                let target = (EBraillePackage.file(named, among: files) ?? named) + (fragment.isEmpty ? "" : "#" + fragment)
                // The first entry for a target is the one kept.
                if titles[target] == nil { titles[target] = title }
            }
        }
        return titles
    }
}
