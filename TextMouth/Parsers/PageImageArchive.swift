import Foundation
import TextMouthArchives
import TextMouthBase
import ZIPFoundation

// MARK: - A Comic Book Archive

/// A comic book archive's pages (FMT34): the pictures of a ZIP archive named
/// .cbz, in the natural order of their paths ("page2" before "page10", a
/// folder's pictures together), as comic readers order them, with what its
/// optional ComicInfo.xml says of the book and its pages
/// (`PageImageComicInfo`).
///
/// Nothing is extracted to disk: each page's file is read into memory when
/// its turn comes, within the limit for one file of an archive
/// (`ArchiveEntryReader`), checked against the archive's checksum, and
/// decoded within `PageImageDecoding`'s limits. Hidden files and the
/// `__MACOSX` folder macOS adds to archives hold no pages.
///
/// A page of panels or speech balloons is read in the order of its story
/// (`ComicPage`), from the right when ComicInfo.xml says that the book is a
/// manga printed that way.
package struct PageImageArchive: PageImageBook {
    /// The extensions of the files taken as pages, in lowercase: the kinds of
    /// picture comic book archives hold that ImageIO decodes within
    /// `PageImageDecoding.readableTypes`. The bytes decide the kind in the
    /// end: a page whose bytes are another kind is refused by it.
    package static let pageExtensions: Set<String> = ["jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "tif", "tiff"]

    /// The name of the file that describes the book and its pages, in any
    /// capitals.
    package static let comicInfoName = "comicinfo.xml"

    /// The most bytes ComicInfo.xml may hold: a real one is a few kilobytes,
    /// a long summary included.
    package static let maximumComicInfoBytes: Int64 = 1_000_000

    /// The tag of the debug log's line for a page's file that ZIPFoundation
    /// could not read (`ArchiveEntryReader.unreadableReason`), as each
    /// archive format has its own.
    package static let unreadableEntryLogTag = "COMIC_ZIP_ERROR"

    /// One page: its file in the archive and the title of its chapter.
    package struct Page {
        /// The page's file.
        package let entry: ArchiveEntry
        /// The page's chapter title.
        package let title: String
    }

    /// The archive, open for reading.
    fileprivate let archive: Archive
    /// The pages, in order: every picture but those ComicInfo.xml calls
    /// deleted.
    package let pages: [Page]
    /// What ComicInfo.xml says of the book, when it is there and readable.
    package let comicInfo: PageImageComicInfo?

    package var subject: PageImageWording.Subject { .archive }
    package var pageCount: Int { pages.count }
    package var comicDirection: ComicPage.Direction? { comicInfo?.direction ?? .leftToRight }

    /// The pages of the comic book archive at `url`.
    /// - Parameter maximumPages: the most pictures it may hold (tests give a
    ///   smaller limit than the book's).
    /// - Throws: `PageImageError.notAnArchive` when it is no ZIP archive,
    ///   `.splitArchive` for a comic in several RAR volumes, `.tooManyPictures` when it holds more pictures than TextMouth reads
    ///   in one book, `.noPictures` when it holds none,
    ///   `EncryptedArchiveError` when an entry is protected by a password,
    ///   `RARError` or `SevenZipError` for a comic kept in a RAR or 7z
    ///   archive that cannot be read, what else stops its stand-in
    ///   (`UnlockedSources.openArchive(at:orThrow:)`), and `ImportCancelled`
    ///   when the import is cancelled while opening or listing the archive or
    ///   reading ComicInfo.
    package init(url: URL, maximumPages: Int = PageImageWording.maximumPages) throws {
        // A password-protected archive is refused in words that say so (B27).
        try UnlockedSources.refuseIfLocked(at: url)
        // A comic kept in a RAR or 7z archive (.cbr, FMT58; .cb7, FMT60) says why it cannot be read.
        let archive = try UnlockedSources.openArchive(at: url) { error in
            guard let refused = error as? any OwnArchiveError else { return PageImageError.notAnArchive }
            return refused.refusal == .missingVolume ? PageImageError.splitArchive : refused
        }
        let contents = try Self.contents(of: archive, maximumPages: maximumPages)
        let comicInfo = try contents.comicInfo.flatMap { try Self.comicInfo(in: $0, of: archive) }
        let pages = contents.pictures.enumerated().compactMap { index, entry -> (entry: ArchiveEntry, listing: PageImageComicInfo.Page?)? in
            let listing = comicInfo?.pages[index]
            return listing?.isDeleted == true ? nil : (entry, listing)
        }
        guard !pages.isEmpty else { throw PageImageError.noPictures }
        self.archive = archive
        self.comicInfo = comicInfo
        self.pages = pages.enumerated().map { number, page in
            Page(entry: page.entry, title: page.listing?.title ?? PageImageWording.pageTitle(number + 1))
        }
    }

    package func title(ofPage index: Int) -> String {
        pages[index].title
    }

    /// The picture of page `index`, read from the archive and decoded: the
    /// file's main picture, so a TIFF of several pages among the pictures is
    /// one page of the book.
    /// - Throws: `PageImageError.damagedPage` for a file that cannot be read
    ///   from the archive, holds more than one file may, or does not match
    ///   its checksum, and what decoding throws for a picture.
    package func decodedPage(at index: Int) throws -> DecodedPage {
        let entry = pages[index].entry
        let data: Data
        do {
            let read = try ArchiveEntryReader.read(entry, in: archive)
            guard entry.matches(read.checksum) else {
                throw PageImageError.damagedPage(file: entry.path, reason: PageImageWording.failsChecksum)
            }
            data = read.data
        } catch let error as PageImageError {
            throw error
        } catch let overflow as ArchiveEntryOverflow {
            throw PageImageError.damagedPage(file: entry.path, reason: overflow.reason)
        } catch {
            let reason = ArchiveEntryReader.unreadableReason(of: entry, error: error, tag: Self.unreadableEntryLogTag)
            throw PageImageError.damagedPage(file: entry.path, reason: reason)
        }
        let source = try PageImageSource(data: data)
        // A source always has a page; the guard keeps that from being assumed.
        guard let main = source.pageIndexes.first else { throw PageImageError.notAPicture }
        return try source.decodedPage(at: main)
    }

    // MARK: - What the Archive Holds

    /// The archive's pictures in natural order, and its ComicInfo.xml: the
    /// one nearest the archive's top, first in natural order among those as
    /// near. Folders, hidden files, and what lies in `__MACOSX` are passed
    /// over. A hostile archive can list millions of entries, so the pictures
    /// are counted against `maximumPages` as they are listed, before any is
    /// sorted, and only the best description so far is kept.
    /// The listing ends when the import is cancelled (FU48): the pictures
    /// are capped, but the other entries a hostile archive lists are not, and
    /// each is looked at.
    /// - Throws: `PageImageError.tooManyPictures` at the first picture past
    ///   `maximumPages`, `ImportCancelled` once the import running the
    ///   listing is cancelled, and what `ArchiveListing` throws for an archive
    ///   that could be read only in part (B76): `.damagedPage` names the first
    ///   file left out.
    private static func contents(of archive: Archive, maximumPages: Int) throws -> (pictures: [ArchiveEntry], comicInfo: ArchiveEntry?) {
        let contents = try contents(archive.entries, maximumPages: maximumPages) { $0.type == .file ? $0.path : nil }
        try ArchiveListing.refuseShortListing(holding: contents.listed, of: archive) { file, reason in
            PageImageError.damagedPage(file: file, reason: reason)
        }
        return (contents.pictures, contents.comicInfo)
    }

    /// A description must refer to the same page number as the import,
    /// including hidden files, natural sorting and the choice of ComicInfo.
    /// Keep the member itself so duplicate names never select another file.
    fileprivate static func contents<Entries: Sequence>(
        _ entries: Entries, maximumPages: Int, path: (Entries.Element) -> String?
    ) throws -> (pictures: [Entries.Element], comicInfo: Entries.Element?, listed: Int) {
        typealias Member = (entry: Entries.Element, path: String)
        let inNaturalOrder: (Member, Member) -> Bool = {
            $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
        let depth = { (entry: Member) in entry.path.split(separator: "/").count }
        var pictures: [Member] = []
        var description: Member?
        var listed = 0
        for item in entries {
            listed += 1
            if listed % entriesBetweenCancellationChecks == 0 { try ImportCancellation.throwIfCancelled() }
            guard let file = path(item) else { continue }
            let entry: Member = (item, file)
            let parts = file.split(separator: "/")
            guard let name = parts.last, !parts.contains(where: { $0.hasPrefix(".") || $0 == "__MACOSX" }) else {
                continue
            }
            if name.lowercased() == comicInfoName {
                // Nearer the top wins, then the first in natural order.
                if let best = description, depth(best) < depth(entry)
                    || (depth(best) == depth(entry) && !inNaturalOrder(entry, best)) { continue }
                description = entry
            } else if pageExtensions.contains((String(name) as NSString).pathExtension.lowercased()) {
                guard pictures.count < maximumPages else { throw PageImageError.tooManyPictures }
                pictures.append(entry)
            }
        }
        pictures.sortStably(by: inNaturalOrder)
        return (pictures.map(\.entry), description?.entry, listed)
    }

    /// How many entries are listed between two looks at whether the import
    /// was cancelled.
    private static let entriesBetweenCancellationChecks = 1_024

    /// What `entry`, a ComicInfo.xml, says, or nil when it is too large or
    /// cannot be read: it is only a description, so a book never fails for
    /// it.
    private static func comicInfo(in entry: ArchiveEntry, of archive: Archive) throws -> PageImageComicInfo? {
        guard let read = try? ArchiveEntryReader.read(entry, in: archive, limit: maximumComicInfoBytes),
              entry.matches(read.checksum) else { return nil }
        return try PageImageComicInfo(data: read.data)
    }

    // MARK: - The Book's Names

    /// The title and author the comic book archive at `url` names in its
    /// ComicInfo.xml (`PageImageComicInfo.bookTitle`, `.writer`), each nil
    /// when it names none, and its series and number there; nil when the
    /// archive cannot be read. Reading a book's names never fails an import,
    /// so the import's own reading of the pages says what is wrong. Cancel
    /// alone ends the import here.
    package static func metadata(ofArchiveAt url: URL) throws -> (title: String?, author: String?, details: NamedDetails)? {
        try ImportCancellation.attempt { try PageImageArchive(url: url).comicInfo }.map {
            ($0.bookTitle, $0.writer, NamedDetails(series: $0.series, number: $0.number))
        }
    }
}

/// The same page order as a comic import, without a RAR, 7z or tar
/// archive's temporary ZIP. Only the member being described is unpacked.
package struct ComicPictures: PagePictureSource {
    package let pageCount: Int
    private let load: (Int) -> Data?

    /// ZIP already reads one member at a time. In the other archives
    /// also bound the decompressor's window while it reaches that member.
    package init(at url: URL) throws {
        if OwnArchives.kind(ofFileAt: url) != nil {
            var limits = ArchiveReaderLimits.standard
            limits.memory = EPUBPictures.maximumPictureBytes
            self = try ComicPictures(archive: OwnArchives.open(at: url, limits: limits))
        } else {
            let comic = try PageImageArchive(url: url)
            pageCount = comic.pageCount
            load = { index in
                let entry = comic.pages[index].entry
                guard let read = try? ArchiveEntryReader.read(
                    entry, in: comic.archive, limit: EPUBPictures.maximumPictureBytes, holdingToDeclaredSize: true
                ), entry.matches(read.checksum) else { return nil }
                return read.data
            }
        }
    }

    /// Use the native archive reader's checked stream, ignoring links
    /// just as the stand-in writer does. The listing is in reader order.
    private init<Source: OwnArchive>(archive: Source) throws {
        let members = archive.members
        let list = try PageImageArchive.contents(members.indices, maximumPages: PageImageWording.maximumPages) {
            members[$0].isFile ? members[$0].name : nil
        }
        /// A size in a member header is a ceiling, never an allocation.
        func read(_ index: Int, limit: Int64) -> Data? {
            let size = members[index].unpackedSize
            guard size.map({ $0 >= 0 && $0 <= limit }) ?? true else { return nil }
            var data = Data()
            do {
                try archive.unpack(memberAt: index, limit: size ?? limit) { piece in
                    try ImportCancellation.throwIfCancelled()
                    guard data.count + piece.count <= limit else { throw PageImageError.cannotDecode }
                    data.append(contentsOf: piece)
                }
                return size == nil || size == Int64(data.count) ? data : nil
            } catch { return nil }
        }
        let info = try list.comicInfo.flatMap { read($0, limit: PageImageArchive.maximumComicInfoBytes) }
            .flatMap { try PageImageComicInfo(data: $0) }
        let pages = list.pictures.enumerated().compactMap { info?.pages[$0.offset]?.isDeleted == true ? nil : $0.element }
        pageCount = pages.count
        load = { read(pages[$0], limit: EPUBPictures.maximumPictureBytes) }
    }

    /// A page that recognition read already is left alone.
    package func names(onPage number: Int, text: String) -> [String] {
        text.isEmpty ? ["#page-\(number)"] : []
    }

    /// Page numbers in the text begin at one. An edit may name no page.
    package func bytes(atPath path: String) -> Data? {
        guard path.hasPrefix("#page-"), let number = Int(path.dropFirst(6)), number > 0, number <= pageCount else { return nil }
        return load(number - 1)
    }
}

// MARK: - ComicInfo.xml

/// What a comic book archive's ComicInfo.xml says of the book and its pages,
/// in the schema comic readers share (ComicRack's): the book's title, series,
/// number, and writer, the side it is read from, and for each picture, by its
/// place among the archive's pictures in natural order (`Image`, from 0), its
/// type and its bookmark. Only these are read.
package struct PageImageComicInfo: Equatable {
    /// What the file says of one picture.
    package struct Page: Equatable {
        /// The picture's Type as the file writes it: a list of the schema's
        /// values ("FrontCover", "Story", "Deleted", and the others) apart by
        /// white space, as in "Advertisement Deleted" (ComicInfo 2.0 and the
        /// 2.1 draft).
        package var type: String?
        /// The name the file gives the picture, such as a chapter's.
        package var bookmark: String?

        /// The value a picture's Type has when the file gives none.
        package static let defaultType = "Story" // l10n: no (a ComicInfo.xml name, not interface text)

        /// The values of the picture's Type, in the order written; the
        /// schema's default, "Story", when it lists none.
        package var types: [String] {
            let listed = (type ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
            return listed.isEmpty ? [Self.defaultType] : listed
        }

        /// Whether the picture is no page of the book, as comic readers leave
        /// out a picture whose types include "Deleted".
        package var isDeleted: Bool { types.contains("Deleted") }

        /// The title of the picture's chapter: its bookmark, made fit for a
        /// chapter line (`chapterTitle(_:)`), else the name of the first cover
        /// among its types (`PageImageWording.coverTitle(forPageTypes:)`); nil
        /// for a page that keeps its number.
        package var title: String? {
            bookmark.flatMap(PageImageComicInfo.chapterTitle) ?? PageImageWording.coverTitle(forPageTypes: types)
        }
    }

    /// The book's title.
    package var title: String?
    /// The series the book belongs to.
    package var series: String?
    /// The book's number in its series.
    package var number: String?
    /// The book's writer or writers, as the file lists them.
    package var writer: String?
    /// The side the book is read from.
    package var direction = ComicPage.Direction.leftToRight
    /// What the file says of each picture, by its place among the pictures.
    package var pages: [Int: Page] = [:]

    /// The title the book is listed under: its title, else its series with
    /// its number ("Harbour Notices 1"); nil when the file names neither.
    package var bookTitle: String? {
        if let title { return title }
        guard let series else { return nil }
        return number.map { "\(series) \($0)" } ?? series
    }

    /// The most characters kept of a name the file gives.
    package static let maximumNameLength = 200

    /// What ComicInfo.xml's bytes `data` say; nil when they cannot be read
    /// safely or are not well formed, which the guard and the parser decide
    /// as for every XML part of a book (`PackageSAXParser`).
    /// Cancel during the guard or parse ends the import.
    package init?(data: Data) throws {
        let parser = ComicInfoParser(data: data)
        do {
            try parser.parseDocument()
        } catch is ComicInfoUnreadable {
            return nil
        }
        self = parser.info
    }

    /// An empty description, for the parser to fill in.
    fileprivate init() {}

    /// `name` made fit to be a chapter's title on its marker line: every run
    /// of white space and line breaks one space, the angle brackets and runs
    /// of hyphens that could end or open a comment taken out, cut to
    /// `maximumNameLength`; nil when nothing is left.
    package static func chapterTitle(_ name: String) -> String? {
        var title = cleaned(name) ?? ""
        title.removeAll { $0 == "<" || $0 == ">" }
        while title.contains("--") {
            title = title.replacingOccurrences(of: "--", with: "-")
        }
        return cleaned(title)
    }

    /// `text` with every run of white space and line breaks made one space,
    /// trimmed, and cut to `maximumNameLength`; nil when nothing is left.
    package static func cleaned(_ text: String) -> String? {
        let words = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        let joined = String(words.joined(separator: " ").prefix(maximumNameLength))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? nil : joined
    }
}

/// Why a ComicInfo.xml could not be read: never shown, since a book is read
/// without its description when it cannot be.
private struct ComicInfoUnreadable: Error {}

/// Reads ComicInfo.xml's few elements through the guarded driver every XML
/// part of a book is read with (`PackageSAXParser`): no entity of its own,
/// no external entity, and no tag of too many attributes reaches the parser.
private final class ComicInfoParser: PackageSAXParser {
    /// What has been read.
    var info = PageImageComicInfo()
    /// The local names of the open elements, the root first.
    private var path: [String] = []
    /// The text of the element being read, when it is one of the book's
    /// names.
    private var text = ""

    /// The elements under the root whose text is read.
    private static let names: Set<String> = ["Title", "Series", "Number", "Writer", "Manga"] // l10n: no (a ComicInfo.xml name, not interface text)

    init(data: Data) {
        super.init(
            data: data, file: "ComicInfo.xml",
            malformedXMLError: { _, _ in ComicInfoUnreadable() },
            refusedXMLError: { _, _ in ComicInfoUnreadable() }
        )
    }

    /// Check for Cancel before reading each group of elements.
    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
        qualifiedName: String?, attributes attributeDict: [String: String]
    ) {
        if stopIfCancelled(parser) { return }
        path.append(ParserUtilities.stripNamespacePrefix(elementName))
        text = ""
        // A picture's entry: <ComicInfo><Pages><Page Image="0" Type="…" Bookmark="…"/>.
        guard path == ["ComicInfo", "Pages", "Page"], // l10n: no (a ComicInfo.xml name, not interface text)
              let image = attributeDict["Image"].flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }), // l10n: no (a ComicInfo.xml name, not interface text)
              image >= 0, info.pages[image] == nil else { return }
        info.pages[image] = PageImageComicInfo.Page(
            type: attributeDict["Type"].flatMap(PageImageComicInfo.cleaned),
            bookmark: attributeDict["Bookmark"] // l10n: no (a ComicInfo.xml name, not interface text)
        )
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        keep(string)
    }

    /// A name written in a CDATA section is a name all the same.
    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        keep(String(decoding: CDATABlock, as: UTF8.self))
    }

    /// Adds `string` to the text being read when it is part of one of the
    /// book's names, and only as much as a name may hold.
    private func keep(_ string: String) {
        guard path.count == 2, Self.names.contains(path[1]),
              text.count < PageImageComicInfo.maximumNameLength * 2 else { return }
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        if path.count == 2, path[0] == "ComicInfo" {
            let value = PageImageComicInfo.cleaned(text)
            switch path[1] {
            case "Title": info.title = info.title ?? value // l10n: no (a ComicInfo.xml name, not interface text)
            case "Series": info.series = info.series ?? value // l10n: no (a ComicInfo.xml name, not interface text)
            case "Number": info.number = info.number ?? value // l10n: no (a ComicInfo.xml name, not interface text)
            case "Writer": info.writer = info.writer ?? value // l10n: no (a ComicInfo.xml name, not interface text)
            // Only this value says that the book is read from the right; "Yes" says no more than that it is a manga
            // (the schema's documentation, anansi-project.github.io/docs/comicinfo/documentation).
            case "Manga" where value == "YesAndRightToLeft": info.direction = .rightToLeft // l10n: no (a ComicInfo.xml name, not interface text)
            default: break
            }
        }
        if !path.isEmpty { path.removeLast() }
        text = ""
    }
}
