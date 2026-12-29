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
        /// No book is imported, for the reason given.
        case refused(Refusal)
    }

    /// Why an index file leads to no book.
    package enum Refusal: Equatable, Sendable {
        /// No book is there: the book's other files are missing, or are not
        /// beside the file.
        case noBook
        /// A package document or container that lists files of a book, none
        /// of which is in its folder: a lone package document, with no content.
        case listedFilesMissing
        /// The book lies among other files in the folder named `folder`, such
        /// as `example`, as an EPUB unzipped into Downloads does: importing
        /// the folder would pack them all into the book.
        case holdsOtherFiles(folder: String, example: String)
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
        if url.lastPathComponent.lowercased() == entryPageName, let book = publication(at: parent, kinds: [.eBraille]) {
            return bookAlone(book, at: parent, listedBy: [PublicationFolder.eBraillePackageName])
        }
        guard let role = role(ofFileAt: url) else { return nil }
        // A container and an OpenDocument manifest sit in the book's
        // META-INF folder, beside which its files are.
        let aboveMetaInf = parent.lastPathComponent.caseInsensitiveCompare(metaInfName) == .orderedSame
            ? parent.deletingLastPathComponent() : nil
        switch role {
        case .eBrailleNavigation:
            // Its book's other files are not beside it.
            return .refused(.noBook)
        case .contentTypes:
            guard let book = publication(at: parent, kinds: [.wordDocument, .presentation, .workbook]) else { return .refused(.noBook) }
            return bookAlone(book, at: parent, listedBy: [url.lastPathComponent])
        case .openDocumentManifest:
            guard let folder = aboveMetaInf,
                  let book = publication(at: folder, kinds: [.openDocumentText, .openDocumentPresentation, .openDocumentSpreadsheet])
            else { return .refused(.noBook) }
            return bookAlone(book, at: folder, listedBy: [metaInfName, url.lastPathComponent])
        case .epubContainer:
            guard let folder = aboveMetaInf, let book = publication(at: folder, kinds: [.epub, .eBraille]) else { return .refused(.noBook) }
            // The container names the package document, which must be there.
            guard let package = containerRootfiles(in: folder).first(where: { PublicationFolder.regularFileExists($0, in: folder) }) else {
                return .refused(.listedFilesMissing)
            }
            return bookAlone(book, at: folder, listedBy: package)
        case .packageDocument:
            return resolvePackageDocument(at: url)
        }
    }

    /// What `folder` holds when it is a book of one of the `kinds`; nil when
    /// it is not.
    private static func publication(at folder: URL, kinds: [PublicationFolder.Kind]) -> PublicationFolder? {
        PublicationFolder.detect(at: folder).flatMap { kinds.contains($0.kind) ? $0 : nil }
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
            // The file's path below the folder, as its container would name it.
            let below = Array(url.pathComponents.suffix(depth + 1))
            if containerRootfiles(in: folder).contains(below), let book = publication(at: folder, kinds: [.epub, .eBraille]) {
                return bookAlone(book, at: folder, listedBy: below)
            }
        }
        guard let book = publication(at: own, kinds: [.epub, .eBraille]) else {
            // A book's details listing nothing beside them make no book
            // (`PublicationFolder.isDetailsRecord(_:)`).
            return .refused(PublicationFolder.isDetailsRecord(url) ? .listedFilesMissing : .noBook)
        }
        return bookAlone(book, at: own, listedBy: [url.lastPathComponent], needsAListedFile: true)
    }

    /// The package documents the EPUB container of `folder` names, each as
    /// its path's parts, in the container's order; none without a container.
    private static func containerRootfiles(in folder: URL) -> [[String]] {
        MarkerFacts.read(of: [metaInfName, "container.xml"], in: folder)?.rootfiles.map { pathComponents($0.path) } ?? []
    }

    /// The parts of `path`, a file's path or link as a marker file writes it:
    /// its query and fragment left out, each part's percent escapes undone.
    private static func pathComponents(_ path: String) -> [String] {
        // A link that is only a fragment ("#note") names no file.
        let file = path.split(maxSplits: 1, omittingEmptySubsequences: false, whereSeparator: { $0 == "#" || $0 == "?" })
            .first.map(String.init) ?? ""
        return file.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
    }

    // MARK: Holding the Book Alone

    /// What a book's folder may hold at its top besides the book: the folder
    /// macOS's ZIP archives leave (`__MACOSX`), and the details Books keeps
    /// in an EPUB folder of its library (my reading of such folders).
    private static let harmlessTopNames: Set<String> = [
        "__MACOSX", "iTunesMetadata.plist", "iTunesMetadata-original.plist", "iTunesArtwork",
    ]

    /// The most bytes read of the file that lists a book's files. A package
    /// document lists every file of its book, which in a book of thousands
    /// of files runs past a marker's 64 KB; 4 MiB, tens of thousands of
    /// files, is my reading, not a measure.
    private static let listingReadLimit = 4 << 20

    /// `book` at `folder`, when every visible name at the folder's top is
    /// the book's own (`ownership(of:at:listedBy:)`). Any other name means
    /// the book lies among other files, as an EPUB unzipped into Downloads
    /// does, and importing the folder would pack all of them: so choosing
    /// one file is refused, naming another (the first by name). When
    /// `needsAListedFile`, a listing none of whose files is there is refused
    /// as holding no book.
    private static func bookAlone(
        _ book: PublicationFolder, at folder: URL, listedBy listing: [String], needsAListedFile: Bool = false
    ) -> Resolution {
        let ownership = ownership(of: book, at: folder, listedBy: listing)
        if needsAListedFile, !ownership.listed.contains(where: { PublicationFolder.regularFileExists($0, in: folder) }) {
            return .refused(.listedFilesMissing)
        }
        guard let example = ownership.others(in: folder).min(by: { $0.localizedStandardCompare($1) == .orderedAscending }) else {
            return .folder(folder, book)
        }
        // A loose book whose own files are certain comes in limited to them,
        // as Import Folder brings it in.
        if let limited = looseBook(book, at: folder)?.book { return .folder(folder, limited) }
        return .refused(.holdsOtherFiles(folder: folder.lastPathComponent, example: example))
    }

    /// What of a book's folder is the book's own.
    private struct Ownership {
        /// The names at the folder's top that are the book's, in lowercase:
        /// the Mac's disks ignore case in names by default, and so does a
        /// book written on one.
        let own: Set<String>
        /// The files the book's listing names, each as its path's parts from
        /// the folder's top.
        let listed: [[String]]

        /// The visible names at the top of `folder` that are not the book's.
        func others(in folder: URL) -> [String] {
            PublicationFolder.topLevelNames(of: folder).filter { !own.contains($0.lowercased()) }
        }
    }

    /// The book's own names and listed files: its format's names (`mimetype`
    /// and `META-INF`, an Office package's content types and `_rels`,
    /// eBraille's two fixed names), a package document's folder its container
    /// names, the listing file's (its path inside the folder is `listing`),
    /// and the first part of each path the listing file lists.
    private static func ownership(of book: PublicationFolder, at folder: URL, listedBy listing: [String]) -> Ownership {
        // A package document's links start from its own folder; an Office or
        // OpenDocument package's paths, from the package's top.
        let base = [.epub, .eBraille].contains(book.kind) ? Array(listing.dropLast()) : []
        let listed = listedFiles(by: listing, in: folder, base: base)
        var own = harmlessTopNames.union(listing.prefix(1))
        switch book.kind {
        case .wordDocument, .presentation, .workbook: own.formUnion(["[Content_Types].xml", "_rels"])
        // eBraille fixes its package document's and entry page's names (§4.2).
        case .eBraille: own.formUnion(["mimetype", metaInfName, PublicationFolder.eBraillePackageName, entryPageName])
        default: own.formUnion(["mimetype", metaInfName])
        }
        own.formUnion(containerRootfiles(in: folder).compactMap(\.first) + listed.compactMap(\.first))
        return Ownership(own: Set(own.map { $0.lowercased() }), listed: listed)
    }

    /// The files the listing file at `listing` (its path's parts in `folder`)
    /// lists, each as its path's parts from the folder's top, its links read
    /// from `base`. A link that leaves the folder is left out.
    private static func listedFiles(by listing: [String], in folder: URL, base: [String]) -> [[String]] {
        (MarkerFacts.read(of: listing, in: folder, limit: listingReadLimit)?.listedPaths ?? [])
            // A web address is no file of the book, and a directory's entry
            // (OpenDocument lists them) is no file.
            .filter { !$0.contains("://") && !$0.hasSuffix("/") }
            .compactMap { pathInsideBook(pathComponents($0), from: base) }
            .filter { !$0.isEmpty }
    }

    /// Whether the package document at `url` lists none of the files beside it.
    static func listsNoFileBesideIt(packageDocumentAt url: URL) -> Bool {
        let folder = url.deletingLastPathComponent()
        return !listedFiles(by: [url.lastPathComponent], in: folder, base: [])
            .contains { PublicationFolder.regularFileExists($0, in: folder) }
    }

    // MARK: A Loose Book in a Folder (FR79)

    /// A book that lies loose in a folder among other files.
    package struct LooseBook {
        /// The names at the folder's top that are the book's, in lowercase,
        /// which the other files' import passes over.
        package let ownNames: Set<String>
        /// The book, limited to its own files (`PublicationFolder.members`);
        /// nil when which files are its own can't be told for certain.
        package let book: PublicationFolder?
    }

    /// `book` at `folder` when it lies loose among other files; nil when the
    /// folder holds the book alone. Its files are known for certain when the
    /// book's own list (an EPUB's or eBraille book's package document, an
    /// OpenDocument file's manifest) is read whole and every file it names is
    /// there. An Office file's content types name no full list, so a loose one
    /// is never certain.
    package static func looseBook(_ book: PublicationFolder, at folder: URL) -> LooseBook? {
        let listing = listing(of: book, at: folder)
        let ownership = ownership(of: book, at: folder, listedBy: listing)
        guard !ownership.others(in: folder).isEmpty else { return nil }
        guard [.epub, .eBraille, .openDocumentText, .openDocumentPresentation, .openDocumentSpreadsheet].contains(book.kind),
              let size = (try? folder.appendingPathComponent(listing.joined(separator: "/")).resourceValues(forKeys: [.fileSizeKey]))?
              .fileSize, size <= listingReadLimit,
              !ownership.listed.isEmpty, ownership.listed.allSatisfy({ PublicationFolder.regularFileExists($0, in: folder) })
        else { return LooseBook(ownNames: ownership.own, book: nil) }
        var members = Set(ownership.listed.map { $0.joined(separator: "/") })
        members.insert(listing.joined(separator: "/"))
        // The files that stand beside the listed ones by their format's rules.
        var fixed = ["mimetype"]
        if book.kind == .eBraille { fixed.append(entryPageName) }
        members.formUnion(fixed.filter { PublicationFolder.regularFileExists([$0], in: folder) })
        members.formUnion(FolderContents.regularFilePaths(in: folder.appendingPathComponent(metaInfName)).map { "\(metaInfName)/\($0)" })
        var limited = book
        limited.members = members
        return LooseBook(ownNames: ownership.own, book: limited)
    }

    /// The path of the file that lists `book`'s files, as its parts from the
    /// folder's top.
    private static func listing(of book: PublicationFolder, at folder: URL) -> [String] {
        switch book.kind {
        case .wordDocument, .presentation, .workbook: return ["[Content_Types].xml"]
        case .openDocumentText, .openDocumentPresentation, .openDocumentSpreadsheet: return [metaInfName, "manifest.xml"]
        case .epub, .eBraille:
            if let named = containerRootfiles(in: folder).first(where: { PublicationFolder.regularFileExists($0, in: folder) }) {
                return named
            }
            // Without a container, the lone package document at the top
            // (eBraille's is always `package.opf`).
            let opf = PublicationFolder.topLevelNames(of: folder).filter { ($0 as NSString).pathExtension.lowercased() == "opf" }
            return [opf.first ?? PublicationFolder.eBraillePackageName]
        }
    }

    /// The path `components` names from the folder `base` (its parts below
    /// the book's top): `.` stays, `..` climbs; nil when it climbs above
    /// the top, out of the book.
    private static func pathInsideBook(_ components: [String], from base: [String]) -> [String]? {
        var parts = base
        for part in components where part != "." {
            if part != ".." {
                parts.append(part)
            } else if parts.popLast() == nil {
                return nil
            }
        }
        return parts
    }
}

// MARK: - Reading a Marker's Root

extension MarkerFacts {
    /// Whether the file's root element is `root`: its name and its namespace.
    func isRoot(_ root: (name: String, namespace: String)) -> Bool {
        rootName == root.name && rootNamespace == root.namespace
    }
}
