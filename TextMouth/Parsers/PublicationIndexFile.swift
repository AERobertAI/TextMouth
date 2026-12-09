import Foundation
import SwiftSoup
import TextMouthBase

// MARK: - A File That Stands for Its Book's Folder (FR79, F2)

/// A file chosen with Open Book… that stands for the book kept unpacked in
/// its folder (`PublicationFolder`): the book's index. Choosing one imports
/// the whole folder, exactly as Import Folder… imports it, so there is one
/// path and one set of rules for what a folder holds.
///
/// The files are:
/// - **a package document** (`.opf`) of EPUB's namespace, or one whose
///   `dc:format` names eBraille: it stands for the folder that holds the
///   EPUB's `META-INF/container.xml` naming it, or, at the top of its own
///   folder, for that folder. A DAISY 3 package document (the OEB
///   namespace, or none) is no index file: a DAISY book has its own route,
///   which reads the folder around the file (`DAISYParser`);
/// - **`META-INF/container.xml`** of an EPUB, for its parent's parent;
/// - **`[Content_Types].xml`** of a Word, PowerPoint, or Excel folder, for
///   its parent;
/// - **`META-INF/manifest.xml`** of an OpenDocument folder, for its parent's
///   parent;
/// - **`index.html`** of an eBraille book, its primary entry page, which
///   eBraille 1.0 requires at the root of its file set (§4.2) with a `link`
///   to its package document whose `rel` is `publication` (§8.2), for its
///   parent.
///
/// Each file is known by its name and by what it holds (its root element,
/// or the entry page's link), never by its name alone: an `index.html`, a
/// `manifest.xml`, or a `container.xml` that is something else is no index
/// file and imports as the file it is.
package enum PublicationIndexFile: Equatable, Sendable {
    /// An EPUB's `META-INF/container.xml`.
    case epubContainer
    /// A package document of EPUB's namespace or naming eBraille.
    case packageDocument
    /// An Office Open XML package's `[Content_Types].xml`.
    case contentTypes
    /// An OpenDocument package's `META-INF/manifest.xml`.
    case openDocumentManifest
    /// An eBraille book's primary entry page, `index.html`.
    case eBrailleNavigation

    /// What choosing an index file leads to.
    package enum Resolution: Equatable, Sendable {
        /// The book's folder, and what it holds.
        case folder(URL, PublicationFolder)
        /// No book is there: the book's other files are missing, or are not
        /// beside the file.
        case noBook
        /// A package document that lists files of a book, none of which is in
        /// its folder: a lone package document, with no content.
        case listedFilesMissing
    }

    // MARK: Constants

    /// How many folders above a package document's own the EPUB's
    /// `META-INF` may be: `OEBPS/content.opf` is one, `EPUB/text/content.opf`
    /// two. Real books keep the package document at most two folders down.
    private static let packageDepthLimit = 3

    /// The root element and namespace of an EPUB's container.
    private static let containerRoot = (name: "container", namespace: "urn:oasis:names:tc:opendocument:xmlns:container")
    /// The root element and namespace of an Office Open XML package's content types.
    private static let contentTypesRoot = (name: "Types", namespace: "http://schemas.openxmlformats.org/package/2006/content-types") // l10n: no (an XML element name, not interface text)
    /// The root element and namespace of an OpenDocument package's manifest.
    private static let manifestRoot = (name: "manifest", namespace: "urn:oasis:names:tc:opendocument:xmlns:manifest:1.0")
    /// The folder that holds an EPUB's container and an OpenDocument file's manifest.
    private static let metaInfName = "META-INF"
    /// The name eBraille gives its primary entry page (§4.2), in lowercase.
    private static let entryPageName = "index.html"
    /// The media type the entry page's link gives the package document (§8.2).
    private static let packageMediaType = "application/oebps-package+xml"

    // MARK: Telling What a File Is

    /// Whether `url`'s name is one an index file has, a cheap test of the
    /// name alone that comes before any file is opened: it is asked of every
    /// file chosen.
    package static func hasIndexFileName(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        return ["container.xml", "manifest.xml", "[content_types].xml", entryPageName].contains(name)
            || url.pathExtension.lowercased() == "opf"
    }

    /// What the file at `url` is, by its name and its first bytes, or nil for
    /// a file that is no index file. Only the name and the start of the file
    /// are read; the folder around it is not (`resolve(_:)`).
    package static func role(ofFileAt url: URL) -> PublicationIndexFile? {
        guard hasIndexFileName(url), !FolderContents.isFolder(url) else { return nil }
        let name = url.lastPathComponent.lowercased()
        if name == entryPageName {
            return linksAnEBraillePackage(fileAt: url) ? .eBrailleNavigation : nil
        }
        guard let facts = MarkerFacts.read(of: [url.lastPathComponent], in: url.deletingLastPathComponent()) else { return nil }
        switch name {
        case "container.xml": return facts.isRoot(containerRoot) ? .epubContainer : nil
        case "manifest.xml": return facts.isRoot(manifestRoot) ? .openDocumentManifest : nil
        case "[content_types].xml": return facts.isRoot(contentTypesRoot) ? .contentTypes : nil
        default:
            // A package document: EPUB's, or any that names eBraille. A
            // DAISY 3 one keeps its own route.
            let isEPUBs = facts.rootNamespace == PublicationFolder.epubPackageNamespace
            return isEPUBs || facts.isEBraille ? .packageDocument : nil
        }
    }

    /// Whether the HTML file at `url` is an eBraille book's primary entry
    /// page by the mark eBraille 1.0 requires of one (§8.2), so that a
    /// reading system tells it from any other web page: a `link` whose `rel`
    /// holds `publication` and which names the package document, by its
    /// media type, or, giving no type, by an `.opf` name. A page that links
    /// another kind of publication with the same `rel`, as a W3C audiobook
    /// links its JSON manifest (Publication Manifest §6.1), is an ordinary
    /// web page, which imports as one. Only the file's start is read, where
    /// its head is, and HTML's own rules read the tags, so `rel=publication`
    /// unquoted, or among other words, counts too. (Inside an eBraille
    /// folder its name and place are enough: `resolve(_:)`.)
    private static func linksAnEBraillePackage(fileAt url: URL) -> Bool {
        guard let head = PublicationFolder.readMarker([url.lastPathComponent], in: url.deletingLastPathComponent()),
              // A cut through a braille cell's bytes leaves one stand-in character.
              let page = try? MarkupGuard.parse(String(decoding: head, as: UTF8.self)) else { return false }
        var linksPackage = false
        FeedHTMLWalk.visit(page) { element in
            if element.tagName().lowercased() == "link" {
                let attribute = { (name: String) -> String in
                    ((try? element.attr(name)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                }
                let type = attribute("type")
                let namesPackage = type.isEmpty ? attribute("href").hasSuffix(".opf") : type == packageMediaType
                linksPackage = namesPackage && attribute("rel").split(whereSeparator: \.isWhitespace).contains("publication")
            }
            return !linksPackage
        }
        return linksPackage
    }

    // MARK: Finding the Folder

    /// The book the index file at `url` stands for, the answer for the Mac,
    /// which can read the folder around the file; nil for a file that is no
    /// index file, which imports as the file it is. An `index.html` in an
    /// eBraille book's folder is its primary entry page whatever it holds,
    /// since the specification fixes its name and place (§4.2).
    package static func resolve(_ url: URL) -> Resolution? {
        let parent = url.deletingLastPathComponent()
        // The primary entry page of an eBraille book, by its folder.
        if url.lastPathComponent.lowercased() == entryPageName, let book = book(at: parent, accepting: [.eBraille]) {
            return book
        }
        guard let role = role(ofFileAt: url) else { return nil }
        switch role {
        case .eBrailleNavigation:
            // Its book's other files are not beside it.
            return .noBook
        case .contentTypes:
            return book(at: parent, accepting: [.wordDocument, .presentation, .workbook]) ?? .noBook
        case .epubContainer, .openDocumentManifest:
            // Both sit in the book's META-INF folder, beside which its files are.
            guard parent.lastPathComponent.caseInsensitiveCompare(metaInfName) == .orderedSame else { return .noBook }
            let kinds: [PublicationFolder.Kind] = role == .epubContainer
                ? [.epub, .eBraille]
                : [.openDocumentText, .openDocumentPresentation, .openDocumentSpreadsheet]
            let folder = parent.deletingLastPathComponent()
            guard let found = book(at: folder, accepting: kinds) else { return .noBook }
            // An EPUB's container names the package document, which must be there.
            if role == .epubContainer, !containerNamesAFileHere(in: folder) { return .listedFilesMissing }
            return found
        case .packageDocument:
            return resolvePackageDocument(at: url)
        }
    }

    /// The book at `folder` when it is one of the `kinds`, as the answer for
    /// an index file; nil when it is not.
    private static func book(at folder: URL, accepting kinds: [PublicationFolder.Kind]) -> Resolution? {
        guard let publication = PublicationFolder.detect(at: folder), kinds.contains(publication.kind) else { return nil }
        return .folder(folder, publication)
    }

    /// The book a package document stands for. An EPUB's package document
    /// usually sits in a folder of its own beside `META-INF`, so the folders
    /// above it are asked first, nearest first, whether their container
    /// names this file; only then is its own folder, which holds the book
    /// when the package document is at the top (an eBraille book's always
    /// is) or lone (a book with no container). A lone package document
    /// whose listed files are not beside it has no content to import.
    private static func resolvePackageDocument(at url: URL) -> Resolution {
        let own = url.deletingLastPathComponent()
        var folder = own
        for depth in 1...packageDepthLimit {
            folder = folder.deletingLastPathComponent()
            // Never above the root of the file system.
            guard folder.pathComponents.count > 1 else { break }
            if containerNames(url, relativeTo: folder, depth: depth), let found = book(at: folder, accepting: [.epub, .eBraille]) {
                return found
            }
        }
        guard let found = book(at: own, accepting: [.epub, .eBraille]) else { return .noBook }
        return listsAFileHere(url) ? found : .listedFilesMissing
    }

    /// Whether the EPUB container of `folder` names the package document at
    /// `url`, which is `depth` folders below `folder`.
    private static func containerNames(_ url: URL, relativeTo folder: URL, depth: Int) -> Bool {
        guard let container = MarkerFacts.read(of: [metaInfName, "container.xml"], in: folder) else { return false }
        // The file's path below the folder, in the container's own spelling.
        let below = Array(url.pathComponents.suffix(depth + 1))
        return container.rootfiles.contains { rootfile in
            let named = rootfile.path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
            return named == below
        }
    }

    /// Whether the container of the EPUB at `folder` names a package
    /// document that is in it.
    private static func containerNamesAFileHere(in folder: URL) -> Bool {
        guard let container = MarkerFacts.read(of: [metaInfName, "container.xml"], in: folder) else { return false }
        return container.rootfiles.contains { rootfile in
            PublicationFolder.regularFileExists(
                rootfile.path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }, in: folder
            )
        }
    }

    /// Whether the package document at `url` lists a file that is in its
    /// folder: false for one that lists none, or whose files are all
    /// elsewhere, which holds no content of a book.
    private static func listsAFileHere(_ url: URL) -> Bool {
        let own = url.deletingLastPathComponent()
        guard let facts = MarkerFacts.read(of: [url.lastPathComponent], in: own) else { return false }
        return facts.manifestHrefs.contains { href in
            // A link leaves its query and fragment out of the file's name.
            let path = href.split(whereSeparator: { $0 == "#" || $0 == "?" }).first.map(String.init) ?? href
            let components = path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
            return PublicationFolder.regularFileExists(components, in: own)
        }
    }
}

// MARK: - Reading a Marker's Root

extension MarkerFacts {
    /// Whether the file's root element is `root`: its name and its namespace.
    func isRoot(_ root: (name: String, namespace: String)) -> Bool {
        rootName == root.name && rootNamespace == root.namespace
    }
}
