import Foundation
import TextMouthBase

/// A Kindle book's printed page numbers, from the `.apnx` file the Kindle keeps beside the book
/// (DR13): where in the book's text each page of the printed edition begins, and the page's label
/// ("iv", "12").
///
/// Read from two public descriptions of the format, and from no other reader's code:
/// - the MobileRead wiki's "APNX" page: the page positions are four-byte big-endian numbers in
///   increasing order, each the place a new page begins; the page map is a list of
///   `(entry, scheme, values)` tuples, the scheme `a` (arabic) or `r` (roman) with the first
///   page's number, or `c` with the pages' names separated by `|`; its example's entries before
///   the map's first tuple hold 0, as padding; and the same page's table of kindlegen's PAGE
///   record, which gives the page header's fields (a 1, the page map's length, the number of
///   entries, and the bits of each entry, 32 or 16) and says the positions are offsets "into
///   assembled text";
/// - the "APNX" page of docs.fileformat.com: the file starts with the mark 0x00010001, then where
///   the page header starts and the length of the content header, a JSON object; the positions
///   are offsets in the book's raw HTML.
///
/// Neither page names the content header's `format`, which this reader takes to say which text
/// the positions count bytes of: `MOBI_8` a KF8 book's assembled markup (its documents with
/// their fragments put back, where a KF8 book's own fragment table counts its places too), and
/// `MOBI_7`, or no `format`, a MOBI 6 book's text. No real page file has confirmed it yet.
///
/// The layout, every number big-endian:
/// - at 0, the mark; at 4, where the page header starts; at 8, the content header's length; at
///   12, the content header, whose `format` says which text the positions count bytes of
///   (`MOBI_8`, a KF8 book's joined markup; `MOBI_7`, or none, a MOBI 6 book's text);
/// - the page header: a two-byte 1, the length of its JSON, the number of entries, the bits of
///   each entry, then its JSON, whose `pageMap` labels the entries, then the entries. Entries the
///   map labels nothing (those before its first tuple, which hold 0) are no pages.
///
/// Every offset and count is held to the file's length, and a file that breaks any rule gives no
/// pages, never a trap: the pages are a help, and the book reads the same without them.
package struct KindlePageFile: Equatable, Sendable {

    /// Which text of a Kindle book the positions count bytes of.
    package enum Text: Equatable, Sendable {
        /// The decompressed text of a MOBI 6 book (or of a hybrid's MOBI 6 half), as `filepos` counts.
        case mobi6
        /// The markup of a KF8 book (or of a hybrid's KF8 half) with every document's fragments
        /// put back into its skeleton.
        case kf8
    }

    /// One printed page.
    package struct Page: Equatable, Sendable {
        /// The byte of the text (`Text`) the page begins at.
        package var position: Int
        /// The page's label as the page map gives it; empty for a page the map names no label for,
        /// which then takes its number among the pages (`MarkdownPageMarker`).
        package var label: String
    }

    /// Which text the pages' positions count bytes of.
    package var text: Text
    /// The pages, in the file's order, which is the order of their positions.
    package var pages: [Page]

    /// The extension of a page file.
    package static let fileExtension = "apnx" // l10n: no (a file extension)

    /// The most bytes of a page file that are read: 4 MB. A file of 65,535 four-byte entries
    /// (the most its two-byte count can name) and its two headers takes well under one.
    package static let maximumFileBytes = 4 * 1024 * 1024

    /// The mark the file starts with, 0x00010001.
    private static let formatMark = 0x0001_0001

    /// Where the content header starts: after the mark, the page header's place, and the content
    /// header's length, four bytes each.
    private static let contentHeaderStart = 12

    /// The largest first page number an arabic or roman tuple of the page map may give: no
    /// printed book numbers its pages past it, and the 65,535 entries after it cannot overflow.
    static let maximumFirstNumber = 1_000_000_000

    /// The bytes of the page header before its JSON: four two-byte numbers.
    private static let pageHeaderFixedLength = 8

    // MARK: Reading

    /// Reads the page file in `bytes`; nil for one that breaks any rule of the format: a wrong
    /// mark, an offset or a length outside the file, a header that is not a JSON object, a text
    /// it names that is not a Kindle book's, an entry width other than 16 or 32 bits, positions
    /// that go backwards, or a page map that does not read.
    package init?(bytes: [UInt8]) {
        guard bytes.count <= Self.maximumFileBytes,
              Self.number(in: bytes, at: 0, width: 4) == Self.formatMark,
              let pageHeaderStart = Self.number(in: bytes, at: 4, width: 4),
              let contentLength = Self.number(in: bytes, at: 8, width: 4),
              let content = Self.slice(of: bytes, at: Self.contentHeaderStart, count: contentLength),
              let text = Self.text(namedBy: content),
              let mapLength = Self.number(in: bytes, at: pageHeaderStart + 2, width: 2),
              let entryCount = Self.number(in: bytes, at: pageHeaderStart + 4, width: 2),
              let entryBits = Self.number(in: bytes, at: pageHeaderStart + 6, width: 2),
              entryBits == 16 || entryBits == 32,
              let header = Self.slice(of: bytes, at: pageHeaderStart + Self.pageHeaderFixedLength, count: mapLength),
              let map = Self.jsonObject(header)?["pageMap"] as? String, // l10n: no (a key of the file format)
              let labels = Self.labels(fromPageMap: map, entryCount: entryCount)
        else { return nil }
        let width = entryBits / 8
        let entriesStart = pageHeaderStart + Self.pageHeaderFixedLength + mapLength
        guard Self.slice(of: bytes, at: entriesStart, count: entryCount * width) != nil else { return nil }
        var pages: [Page] = []
        var previous = 0
        for entry in 0..<entryCount {
            // In range: the slice above holds every entry.
            guard let position = Self.number(in: bytes, at: entriesStart + entry * width, width: width) else { return nil }
            // The positions go up the file, page by page; one that goes back is a damaged file.
            guard position >= previous else { return nil }
            previous = position
            if let label = labels[entry] { pages.append(Page(position: position, label: label)) }
        }
        self.text = text
        self.pages = pages
    }

    /// The pages of the page file beside the Kindle book at `book` (`companion(of:)`), or nil
    /// when there is none, it cannot be read, or it breaks a rule of the format. Never throws: a
    /// book reads the same without its pages.
    ///
    /// The file is read as the small files beside audio are (`SmallTextFile.data(at:byteLimit:)`):
    /// only a regular file, or a link to one, is opened, and no more than `maximumFileBytes` and
    /// one byte are read. A link's own size says nothing of what it points to, and a link to a
    /// pipe or a device would otherwise be read forever.
    package static func beside(_ book: URL) -> KindlePageFile? {
        guard let file = companion(of: book),
              let data = (try? SmallTextFile.data(at: file, byteLimit: maximumFileBytes)) ?? nil else { return nil }
        return KindlePageFile(bytes: [UInt8](data))
    }

    /// The page file beside the book at `book` or in its own .sdr folder, with its name and the
    /// extension `apnx` (in any letter case, as a disk that tells case apart may hold it), on this device
    /// and not only in the cloud (`CompanionFiles.file(beside:withExtension:)`); nil when there is
    /// none, and for a page file, which is not its own.
    package static func companion(of book: URL) -> URL? {
        guard book.pathExtension.lowercased() != fileExtension else { return nil }
        if let adjacent = CompanionFiles.file(beside: book, withExtension: fileExtension) { return adjacent }
        guard let folder = KFXSidecar.folder(beside: book), !DatalessFiles.isDataless(folder) else { return nil }
        let item = folder.appendingPathComponent(book.lastPathComponent, isDirectory: false)
        return CompanionFiles.file(beside: item, withExtension: fileExtension)
    }

    // MARK: Importing

    /// Keep the very bytes that passed the read, never a link outside the
    /// package. Opening the file the listener chose can download it. Only
    /// the search for an unchosen neighbor skips a cloud-only file.
    /// Return the notice if the file couldn't be read or kept (B281).
    @discardableResult
    package static func keepCompanion(of source: URL, besideCopy book: URL, chosen: URL? = nil) -> String? {
        guard let file = chosen ?? companion(of: source) else { return nil }
        let destination = book.deletingPathExtension().appendingPathExtension(fileExtension)
        guard let data = try? SmallTextFile.data(at: file, byteLimit: maximumFileBytes),
              KindlePageFile(bytes: [UInt8](data)) != nil,
              (try? data.write(to: destination, options: .atomic)) != nil else {
            return KindlePageFileWording.leftOut(fileName: file.lastPathComponent)
        }
        return nil
    }

    /// Files to import as books and the actual chosen URLs of their page
    /// files. No format detection or file access on the main actor. An
    /// unpaired page file stays in the selection for the usual refusal.
    package static func selection(_ urls: [URL]) -> (books: [URL], pageFiles: [URL: URL]) {
        guard urls.contains(where: { $0.pathExtension.lowercased() == fileExtension }) else { return (urls, [:]) }
        let owners = chosenPageFiles(forItemsNamed: urls.map(\.lastPathComponent)) { urls[$0] }
        var pages: [URL: URL] = [:]
        for (index, owner) in owners { pages[urls[owner]] = urls[index] }
        return (urls.indices.compactMap { owners[$0] == nil ? urls[$0] : nil }, pages)
    }

    /// The same selection for callers that only count the books.
    package static func droppingPageFilesChosenWithTheirBooks(_ urls: [URL]) -> [URL] {
        selection(urls).books
    }

    /// The first chosen page file for the first book of each name, by
    /// index in the selection. No file need have downloaded when the
    /// iPhone decides which scratch copies will share a folder.
    package static func chosenPageFiles(forItemsNamed names: [String], source: (Int) -> URL?) -> [Int: Int] {
        guard names.contains(where: { ($0 as NSString).pathExtension.lowercased() == fileExtension }) else { return [:] }
        var books: [CompanionFiles.SelectionKey: Int] = [:]
        var files: [CompanionFiles.SelectionKey: Int] = [:]
        for (index, name) in names.enumerated() {
            let item = URL(fileURLWithPath: name, isDirectory: false)
            let ending = item.pathExtension.lowercased()
            guard ending == fileExtension || BookFormat.mobi.fileExtensions.contains(ending) else { continue }
            let key = CompanionFiles.SelectionKey(item, in: source(index)?.deletingLastPathComponent())
            if ending == fileExtension {
                if files[key] == nil { files[key] = index }
            } else if books[key] == nil {
                books[key] = index
            }
        }
        var matches: [Int: Int] = [:]
        for (key, index) in files {
            if let book = books[key] {
                matches[index] = book
                continue
            }
            // Book.sdr/Book.apnx is another spelling of Book.apnx only
            // when the ordinary neighbor wasn't picked with the book.
            guard let parent = key.parent else { continue }
            let folder = URL(fileURLWithPath: parent, isDirectory: true)
            guard folder.pathExtension.lowercased() == "sdr" else { continue }
            let outer = CompanionFiles.SelectionKey(folder, in: folder.deletingLastPathComponent())
            if outer.stem == key.stem, files[outer] == nil { matches[index] = books[outer] }
        }
        return matches
    }

    // MARK: Pages in the Reading Text

    /// The pages as the targets the converter writes page markers at (`HTMLPageTargets`), each
    /// at the anchor id `anchorIDs` gives it (one for each page, in order; nil for a page that
    /// lands in no document). The first page at an anchor names it. The page file is the book's
    /// page list, so the book's own page-break elements are not pages, as with an EPUB's list.
    /// A page file none of whose pages lands in the book (one with no pages, or one made for
    /// another edition, whose places are past its end) lists none of this book's pages, so the
    /// book reads as it does without one: its page-break elements stay pages, as an EPUB's do
    /// when its page list is empty.
    package func pageTargets(anchorIDs: [String?]) -> HTMLPageTargets {
        var markers: [String: MarkdownPageMarker] = [:]
        var sourceLabels: [String: String] = [:]
        for (index, (page, id)) in zip(pages, anchorIDs).enumerated() {
            guard let id, markers[id] == nil else { continue }
            markers[id] = MarkdownPageMarker(label: page.label, ordinal: index + 1)
            if !page.label.isEmpty { sourceLabels[id] = page.label }
        }
        guard !markers.isEmpty else { return HTMLPageTargets() }
        return HTMLPageTargets(markers: markers, sourceLabels: sourceLabels, pageBreaksArePages: false)
    }

    // MARK: The Page Map

    /// The label of each of the `entryCount` entries, by its index from 0, from the page map
    /// `map`, such as "(1,r,1),(7,a,1),(20,c,A-1|A-2)": each tuple labels the entries from its
    /// own (counted from 1) to the one before the next tuple's. An entry before the first tuple
    /// is labeled nil, no page; an entry of a `c` tuple past its names is labeled "". Nil for a
    /// map that does not read: a tuple that is not three values, an entry number that does not
    /// go up, an unknown scheme, or a first number that is not a number from 0 to
    /// `maximumFirstNumber`.
    static func labels(fromPageMap map: String, entryCount: Int) -> [String?]? {
        var tuples: [(entry: Int, scheme: Substring, values: Substring)] = []
        var rest = Substring(map)
        while let open = rest.firstIndex(of: "(") { // l10n: no (the page map's syntax)
            guard let close = rest[open...].firstIndex(of: ")") else { return nil } // l10n: no (the page map's syntax)
            let fields = rest[rest.index(after: open)..<close]
                .split(separator: ",", maxSplits: 2, omittingEmptySubsequences: false) // l10n: no (the page map's syntax)
            guard fields.count == 3, let entry = Int(fields[0].trimmingCharacters(in: .whitespaces)), entry >= 1,
                  entry > (tuples.last?.entry ?? 0) else { return nil }
            tuples.append((entry, fields[1], fields[2]))
            rest = rest[rest.index(after: close)...]
        }
        var labels = [String?](repeating: nil, count: entryCount)
        for (index, tuple) in tuples.enumerated() {
            let first = tuple.entry - 1
            let end = min(index + 1 < tuples.count ? tuples[index + 1].entry - 1 : entryCount, entryCount)
            guard first < end else { continue }
            let scheme = tuple.scheme.trimmingCharacters(in: .whitespaces)
            switch scheme {
            case "a", "r": // l10n: no (the page map's schemes: arabic and roman)
                // A first number past `maximumFirstNumber`, or below 0, is no page number, and
                // counting on from it could overflow.
                guard let start = Int(tuple.values.trimmingCharacters(in: .whitespaces)),
                      (0...Self.maximumFirstNumber).contains(start) else { return nil }
                let isRoman = scheme == "r" // l10n: no (the page map's roman scheme)
                for entry in first..<end {
                    let number = start + (entry - first)
                    // A printed book numbers its front matter in small roman numerals; a number
                    // roman numerals do not write is written in figures.
                    let roman = isRoman ? MarkdownPageMarker.romanNumeral(number)?.lowercased() : nil
                    labels[entry] = roman ?? String(number)
                }
            case "c": // l10n: no (the page map's scheme of named pages)
                let names = tuple.values.split(separator: "|", omittingEmptySubsequences: false) // l10n: no (the page map's name separator)
                for entry in first..<end {
                    let place = entry - first
                    labels[entry] = place < names.count ? String(names[place]) : ""
                }
            default:
                return nil
            }
        }
        return labels
    }

    // MARK: Fields

    /// Which text the content header `content` says the positions count bytes of: a KF8 book's
    /// for the format `MOBI_8`, a MOBI 6 book's for `MOBI_7` or no format; nil for a header
    /// that is not a JSON object, or that names another format.
    private static func text(namedBy content: ArraySlice<UInt8>) -> Text? {
        guard let header = jsonObject(content) else { return nil }
        switch header["format"] as? String { // l10n: no (a key of the file format)
        case nil, "MOBI_7": return .mobi6 // l10n: no (a value of the file format)
        case "MOBI_8": return .kf8 // l10n: no (a value of the file format)
        default: return nil
        }
    }

    /// The JSON object `bytes` hold, or nil when they hold anything else.
    private static func jsonObject(_ bytes: ArraySlice<UInt8>) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(bytes))) as? [String: Any]
    }

    /// The `count` bytes of `bytes` from `start`, or nil when any of them lies outside it. No
    /// sum of the file's values is made before both are checked against its length, so none
    /// can overflow.
    private static func slice(of bytes: [UInt8], at start: Int, count: Int) -> ArraySlice<UInt8>? {
        guard start >= 0, count >= 0, start <= bytes.count, count <= bytes.count - start else { return nil }
        return bytes[start..<(start + count)]
    }

    /// The big-endian number of `width` bytes at `start` in `bytes`, or nil when it reaches past the end.
    private static func number(in bytes: [UInt8], at start: Int, width: Int) -> Int? {
        guard let field = slice(of: bytes, at: start, count: width) else { return nil }
        return field.reduce(0) { $0 << 8 | Int($1) }
    }
}

/// What an import tells about a Kindle book's page file.
package enum KindlePageFileWording {
    /// The page file called `fileName`, chosen or sent with its book, was left out, since it did not read.
    package static func leftOut(fileName: String) -> String {
        // Translators: Told after a Kindle book was imported, when the file of its printed page numbers beside it could not be read. %@ is that file's name.
        InterfaceText.line("kindlePageFile.leftOut", "The page numbers in “\(fileName)” could not be read. The book was imported without them.")
    }
}
