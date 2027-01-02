import Foundation
import os
import TextMouthBase
import TextMouthExport
import TextMouthParsers

// MARK: - Where a Book's Pictures Are (DR22)

/// The book as offered and its package. Keeping the book's own choices
/// lets an older reading be matched to the same reader during export.
struct BookExportPictureSource: Equatable, Sendable {
    let book: Book
    /// Nil for a file opened by itself (`init(openedFile:as:)`).
    let package: URL?

    /// The same original that Describe Pictures reads.
    var file: URL { book.bookFileURL }
}

extension BookExportPictureSource {
    /// A book without a package offers no reading text to convert.
    init?(_ book: Book) {
        guard !book.tmbDirectoryName.isEmpty else { return nil }
        self.init(book: book, package: book.tmbDirectory)
    }

    /// A file that `tmouth convert` reads outside every library (FU141). With no package there is no earlier reading to
    /// compare it with and no descriptions, and who converts it has given its password, if it has one.
    init(openedFile file: URL, as format: BookFormat) {
        self.init(book: Book(title: "", format: format, filePath: file.path, md5Hash: ""), package: nil)
    }
}

// MARK: - What Is Left Out

/// The pictures one exported file was written without, though the book's text names them. Where each stood, its
/// alternative text stands as plain text.
struct BookExportPictureLoss: Equatable, Sendable {
    /// What is missing, and why.
    enum Missing: Equatable, Sendable {
        /// Every picture: the book's own file is only in the cloud, and an export downloads nothing.
        case allInCloud
        /// Every picture: the book's own file could not be opened, for the reason given in English for the debug log.
        case allUnreadable(logReason: String)
        /// Every picture: no export takes the pictures out of such a file yet (FU135).
        case allOfTheirKind
        /// These pictures, each once, in the order the text names them first.
        case pictures([Picture])

        /// What is missing, in English, for the debug log: at most ten pictures by name, each with its reason.
        var logDescription: String {
            switch self {
            case .allInCloud:
                return "every picture left out: the book's own file is only in the cloud" // l10n: no (debug log, stays English)
            case .allUnreadable(let logReason):
                return "every picture left out: \(logReason)" // l10n: no (debug log, stays English)
            case .allOfTheirKind:
                return "every picture left out: no export reads pictures from such a file yet" // l10n: no (debug log, stays English)
            case .pictures(let pictures):
                let named = pictures.prefix(10).map { "\($0.name) (\($0.logReason))" }
                let rest = pictures.count - named.count
                return "\(pictures.count) picture(s) left out: \(named.joined(separator: ", "))" // l10n: no (debug log, stays English)
                    + (rest > 0 ? ", and \(rest) more" : "") // l10n: no (debug log, stays English)
            }
        }
    }

    /// One picture left out.
    struct Picture: Equatable, Sendable {
        /// The name of its file, without its folder, such as "map.tif".
        let name: String
        /// Why it was left out, in English for the debug log.
        let logReason: String
    }

    /// The exported file's name, such as "Moby-Dick - Text.epub".
    let fileName: String
    /// What it was written without.
    let missing: Missing
    /// The number left out, including when the whole book was unavailable.
    /// A name repeated in the reading text counts once.
    let count: Int?

    /// When none of the book was available the walk can still tell how
    /// many different references the text made.
    init(fileName: String, missing: Missing, references: Int? = nil) {
        self.fileName = fileName
        self.missing = missing
        if case .pictures(let pictures) = missing { count = pictures.count }
        else { count = references }
    }

    /// The whole-book sentences tell the listener why nothing was
    /// available. Keep their count in the log as for individual files.
    var logDescription: String {
        if case .pictures = missing { return missing.logDescription }
        guard let count else { return missing.logDescription }
        return "\(missing.logDescription) (\(count) picture(s))" // l10n: no (debug log)
    }
}

// MARK: - Finding the Pictures

/// Finds the pictures that one book's text names, for one conversion of that text, and keeps account of those it leaves
/// out.
///
/// The book's own file is opened at the first picture or to recover names an earlier reader left out.
/// Each picture is read once here, which is what tells whether it can be kept, and again when
/// the writer writes it: a book may hold more pictures than the device has memory for, so none is held in between.
///
/// Used by the one thread that walks the book. What it gives the document (`ExportPicture`) may be read from any.
final class BookExportPictures {
    /// The most folders of documents a source is looked for from. A book of more has a folder for each chapter or so,
    /// where only the chapter's own document says which file is meant, so its documents are looked up at once.
    static let maximumFolderCount = 32

    /// A reader can hold a ZIP cursor, a PDF or an index it builds lazily.
    /// Serialize all access, including a writer's later reads of the bytes.
    private struct OpenBook {
        let reader: OSAllocatedUnfairLock<any BookPictureSource>
        let documents: [String]
        let daisy: ((String) -> String?)?
        let undescribed: Set<String>
    }

    /// Which pictures a writer could not read again. A PDF may ask for
    /// one picture several times, but it must be reported only once.
    private struct Omissions {
        var numbers = Set<Int>()
        var pictures: [BookExportPictureLoss.Picture] = []
    }

    private let source: BookExportPictureSource
    private let access: MaintenanceFileAccess
    private let cancellation: BookExportCancellation
    private let maps: FormattedDocumentMapCache
    /// Check both halves against the same record, once per export.
    private lazy var fingerprint = source.package == nil ? nil : source.book.pictureFingerprint(access: access)
    private lazy var book = openBook()
    private var bookLoss: BookExportPictureLoss.Missing?
    private var unnamed = 0
    /// An ambiguous EPUB address needs the original chapter's document. No map is kept of a file opened by itself.
    private lazy var chapterDocuments: [String]? = try? access.read(source.file) {
        try source.package == nil ? EPUBParser.prepareBook(url: source.file).chapters.map(\.path)
            : maps.documents(ofEPUBAt: source.file, bookID: source.book.id)
    }
    /// Remember a failed lookup too. Different addresses can refer to the
    /// same picture, so the second index is by the picture's own digest.
    private var picturesByAddress: [PictureAddress: ExportPicture?] = [:]
    private var picturesByDigest: [String: ExportPicture] = [:]
    private var unresolved = Set<String>()
    private let leftOut = OSAllocatedUnfairLock(initialState: Omissions())

    /// Finds pictures in the book at `source`, read through `access` until Stop.
    init(
        of source: BookExportPictureSource,
        access: MaintenanceFileAccess = .live,
        cancellation: BookExportCancellation = BookExportCancellation(),
        maps: FormattedDocumentMapCache = .shared
    ) {
        self.source = source
        self.access = access
        self.cancellation = cancellation
        self.maps = source.book.home.documentMaps(maps)
    }

    /// The walk knows what is missing before the writer starts. The writer
    /// can add pictures that disappeared between the two reads.
    var missing: BookExportPictureLoss.Missing? {
        if let bookLoss { return unresolved.isEmpty && unnamed == 0 ? nil : bookLoss }
        let pictures = leftOut.withLock { $0.pictures }
        return pictures.isEmpty ? nil : .pictures(pictures)
    }

    /// The same report in the sheet and after a successful write.
    func loss(in target: URL) -> BookExportPictureLoss? {
        missing.map { BookExportPictureLoss(fileName: target.lastPathComponent, missing: $0, references: unresolved.count + unnamed) }
    }

    /// Some readers keep just the words of an authored picture, a
    /// relationship without its document, or no trace of a silent one.
    /// Recover their addresses in memory. Never rescan pages, change
    /// the cache or put back a picture removed in Edit Text.
    func namingPictures(in bytes: Data) -> Data {
        let original = source.book
        guard !cancellation.isCancelled, needsNames(in: bytes),
              !BookTextEditSessions.shared.isEditing(original.id),
              BookTextEditSessions.recordedEditDigest(of: original, access: access) == nil,
              let saved = ContentMarkdown.exactText(of: bytes) else { return bytes }
        if let digest = fingerprint?.cache.digest,
           access.hasher.digestOfData(bytes) != digest { return bytes }
        guard let book, !book.reader.withLockUnchecked({ $0 is any PagePictureSource }) else { return bytes }
        // An ordinary MOBI with a current, picture-free text needs no
        // second reading. A KFX file can have the same extension and
        // leave every silent picture out of that text.
        if original.format == .mobi, !saved.contains("!["), original.textCacheFingerprint != nil,
           !book.reader.withLockUnchecked({ $0 is KFXPictures }) { return bytes }
        return autoreleasepool {
            // Opening the book can use the rest of the preview budget.
            // A Stop during extraction reaches the reader's own checks.
            guard !cancellation.isCancelled, let named = try? access.read(source.file, {
                try ImportCancellation.$current.withValue(cancellation.childProcesses) {
                    try PictureMarkdown.withExportNames {
                        try MarkdownCacheService.extractedText(for: original, includesPages: true)?.markdown
                    }
                }
            }), !cancellation.isCancelled, named != saved, named.contains("!["),
                  (try? PictureMarkdown.checkForDescriptions(saved)) != nil,
                  (try? PictureMarkdown.checkForDescriptions(named)) != nil else { return bytes }
            if let matched = PictureMarkdown.restoringAddresses(in: saved, from: named, format: original.format) {
                // The same caption can belong to another edition. Most
                // readings differ only in their addresses. Earlier ones
                // can lack escapes or the first chapter marker as well.
                guard matched != saved, matched == named || words(in: saved) == words(in: named) else { return bytes }
                return Data(matched.utf8)
            }
            // KFX and some DAISY sentences used to omit whole images.
            // Equal spoken words alone could replace a heading or link.
            guard PictureMarkdown.sameMarkup(addingPicturesTo: saved, from: named, format: original.format) else { return bytes }
            return Data(named.utf8)
        }
    }

    /// Skip a needless second reading, especially for an EPUB, a
    /// handwritten Markdown book or an already recognized document.
    private func needsNames(in bytes: Data) -> Bool {
        let format = source.book.format
        switch format {
        case .daisy:
            // A sentence may hold just the author's words, even next
            // to another sentence that retained its image syntax.
            return true
        case .mobi, .kfx:
            return bytes.range(of: Data("](<>)".utf8)) != nil || bytes.range(of: Data("![".utf8)) == nil
        case .html, .webarchive, .fictionBook:
            return source.book.textCacheFingerprint == nil && bytes.range(of: Data("![".utf8)) == nil
        case .doc, .wordml, .docx, .rtf, .rtfd, .odt, .slides, .iworkPages, .iworkKeynote, .iworkNumbers:
            guard bytes.range(of: Data("![".utf8)) != nil else { return source.book.textCacheFingerprint == nil }
            if bytes.range(of: Data("](<>)".utf8)) != nil { return true }
            // An unqualified Word relationship, a binary Word UID or
            // a rich text tag can name more than one resource. A later
            // reading already has the part name or the byte offset.
            guard [.docx, .doc, .rtf, .rtfd].contains(format),
                  let saved = ContentMarkdown.exactText(of: bytes),
                  (try? PictureMarkdown.checkForDescriptions(saved)) != nil else { return false }
            return PictureMarkdown.images(in: saved).contains { $0.needsQualification(in: format) }
        default: return false
        }
    }

    /// Compare the words before generated notes, ignoring the different
    /// spacing of an image paragraph and the Markdown escapes of old text.
    private func words(in text: String) -> String {
        let content = ContentMarkdown.parseMultiChapterMarkdown(PictureMarkdown.unweaving(text), bookTitle: "", bookAuthor: "")
        return HTMLReadingText.collapsingWhitespace(content.chapters.map(\.text).joined(separator: " "))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Resolve the address from the reading text. The walk supplies the
    /// words for each occurrence, even when several share a file.
    func picture(at place: ExportPicturePlace) -> ExportPicture? {
        guard !cancellation.isCancelled else { return nil }
        guard let book else {
            if place.source.isEmpty {
                unnamed += 1
            } else if source.book.format == .mobi, let key = KindlePictures.path(ofPictureAt: place.source, inDocument: "") {
                unresolved.insert(key)
            } else {
                unresolved.insert(place.source)
            }
            return nil
        }
        return autoreleasepool {
            guard let key = address(of: place, in: book) else {
                if place.source.isEmpty || unresolved.insert(missingKey(at: place, in: book)).inserted {
                    leaveOut(place.source, because: "the book's file holds no such picture file, or several") // l10n: no (debug log)
                }
                return nil
            }
            if let known = picturesByAddress[key] { return known }
            let picture = readPicture(key, of: book, named: place.source)
            picturesByAddress[key] = .some(picture)
            return picture
        }
    }

    /// A removed download leaves just the sync placeholder. Each read,
    /// including a sidecar or an attachment inside the book, also runs
    /// with downloads refused.
    private func openBook() -> OpenBook? {
        guard !cancellation.isCancelled else { return nil }
        guard let open = source.book.format.pictureReader else {
            bookLoss = .allOfTheirKind
            return nil
        }
        let package = source.package
        guard !access.isInCloud(source.file),
              package.map({ SyncPlaceholder.isPlaceholder(package: $0, contentFile: source.file) }) != true else {
            bookLoss = .allInCloud
            return nil
        }
        do {
            return try access.read(source.file) {
                guard !cancellation.isCancelled else { return nil }
                if let package {
                    guard MaintenanceFileAccess.isItem(source.file, inside: package, resolvingSymlinks: true),
                          !source.book.isPasswordProtected else { throw CocoaError(.fileReadNoPermission) }
                }
                // A replacement edition may reuse the picture names of
                // any saved reading, even one never opened in Edit Text.
                if let original = fingerprint?.source, BookTextEditSessions.hasChanged(original, at: source.file, access: access) {
                    bookLoss = .allUnreadable(logReason: "the book changed since the text was saved") // l10n: no (debug log)
                    return nil
                }
                let reader = try open(source.file)
                let documents = try (reader as? EPUBPictures)?.firstDocumentOfEachFolder() ?? []
                return OpenBook(
                    reader: OSAllocatedUnfairLock(uncheckedState: reader), documents: documents,
                    daisy: (reader as? DAISYPictures)?.editResolver(),
                    undescribed: package.map(PictureDescriptionStore.wordlessPictures(in:)) ?? []
                )
            }
        } catch where DatalessFiles.isDownloadRefusal(error) {
            bookLoss = .allInCloud
        } catch {
            bookLoss = .allUnreadable(logReason: BookExportFailure.logReason(of: error))
        }
        return nil
    }

    /// Reuse the describer's address rules, including inline pictures.
    /// Only EPUB and older DAISY texts can need a document as their base.
    private func address(of place: ExportPicturePlace, in book: OpenBook) -> PictureAddress? {
        guard !place.source.isEmpty else { return nil }
        return book.reader.withLockUnchecked { reader in
            if let epub = reader as? EPUBPictures {
                return reader.reference(place.source, in: "") { [self] name in
                    path(of: name, at: place, in: epub, documents: book.documents)
                }
            }
            return reader.reference(place.source, in: "", resolvingEdit: book.daisy)
        }
    }

    /// Count even an absent EPUB member relative to the chapter that
    /// named it. Preserve the spelling when an edit lost the chapter map.
    private func missingKey(at place: ExportPicturePlace, in book: OpenBook) -> String {
        guard source.book.format == .epub, !EPUBPictures.hasScheme(place.source),
              let document = document(at: place, among: book.documents) else { return place.source }
        return EPUBPictures.path(ofPictureAt: place.source, inDocument: document) ?? place.source
    }

    /// One folder supplies a base even for edited text. Several folders
    /// require the map and the original number of chapters.
    private func document(at place: ExportPicturePlace, among documents: [String]) -> String? {
        if documents.count == 1 { return documents.first }
        guard let chapterDocuments, chapterDocuments.count == place.chapterCount,
              chapterDocuments.indices.contains(place.chapter) else { return nil }
        return chapterDocuments[place.chapter]
    }

    /// Where all folders agree, no chapter map is needed. A missing
    /// picture in one folder and a match in another disagree too. Only
    /// an edit whose chapters no longer line up needs the unique match.
    private func path(of name: String, at place: ExportPicturePlace, in epub: EPUBPictures, documents: [String]) -> String? {
        var matches = Set<String>()
        if documents.count <= Self.maximumFolderCount {
            let files = documents.compactMap { epub.file(ofPictureAt: name, inDocument: $0) }
            guard !files.isEmpty else { return nil }
            matches = Set(files)
            if matches.count == 1, files.count == documents.count { return matches.first }
        }
        if let document = document(at: place, among: documents) {
            return epub.file(ofPictureAt: name, inDocument: document)
        }
        return matches.count == 1 ? matches.first : nil
    }

    /// Inspect a single picture now. Keep only its identity and the way
    /// to read it again. A rendering is identified by the page and region
    /// the describer used, since its pixels may differ between devices.
    private func readPicture(_ key: PictureAddress, of book: OpenBook, named name: String) -> ExportPicture? {
        let read: @Sendable () -> Data? = { [access, file = source.file, reader = book.reader, cancellation] in
            guard !cancellation.isCancelled, !access.isDataless(file) else { return nil }
            return try? access.read(file) {
                reader.withLockUnchecked { $0.boundedBytes(at: key) }
            }
        }
        guard let bytes = read(), !cancellation.isCancelled else {
            leaveOut(name, because: "it is missing, damaged or too large") // l10n: no (debug log)
            return nil
        }
        let rendered = book.reader.withLockUnchecked { $0.renderingDigest(at: key.path) }
        let digest = rendered ?? BookPicture.digest(of: bytes)
        if let known = picturesByDigest[digest] { return known }

        // Page renderings already passed the size and decode checks.
        // Every other picture has to be readable even if its header
        // resembles a JPEG. Only the four core raster types can pass through.
        let original = ExportPictureKind(of: bytes)
        guard rendered != nil || PageImageSource.exportBytes(bytes, asPNG: original == nil) != nil else {
            leaveOut(name, because: "it is missing, damaged, too large or unsupported") // l10n: no (debug log)
            return nil
        }

        let number = picturesByDigest.count + 1
        let loss = self.loss(of: name, because: "it could not be read a second time") // l10n: no (debug log)
        let picture = ExportPicture(
            number: number, kind: original ?? .png, isStill: original?.isStill(in: bytes) ?? true,
            isUndescribed: book.undescribed.contains(digest),
            read: { [leftOut, cancellation] in
                autoreleasepool {
                    if let data = read(), !cancellation.isCancelled, rendered != nil || BookPicture.digest(of: data) == digest {
                        if let original, ExportPictureKind(of: data) == original { return data }
                        if original == nil, let png = PageImageSource.exportBytes(data, asPNG: true) { return png }
                    }
                    if !cancellation.isCancelled {
                        leftOut.withLock { losses in
                            if losses.numbers.insert(number).inserted { losses.pictures.append(loss) }
                        }
                    }
                    return nil
                }
            }
        )
        picturesByDigest[digest] = picture
        return picture
    }

    /// Keep the report in reading order, including a missing reference
    /// without a file name. Stop itself is never a missing picture.
    private func leaveOut(_ name: String, because reason: String) {
        guard !cancellation.isCancelled else { return }
        let loss = self.loss(of: name, because: reason)
        leftOut.withLock { $0.pictures.append(loss) }
    }

    /// Speak and log only the file name or relationship. A data payload,
    /// the account in a URL and its query must never supply that name.
    private func loss(of address: String, because logReason: String) -> BookExportPictureLoss.Picture {
        let name: String
        let trimmed = address.drop(while: { $0.isWhitespace })
        if trimmed.prefix(5).lowercased() == "data:" {
            name = ""
        } else if let reference = KindlePictures.Reference(address) {
            name = reference.name
        } else if source.book.format == .docx, trimmed.hasPrefix("word/"), let divider = trimmed.firstIndex(of: "#") {
            name = String(trimmed[trimmed.index(after: divider)...].prefix { $0 != "?" })
        } else {
            let path = String(trimmed.drop(while: { $0 == "#" }).prefix { $0 != "?" && $0 != "#" })
            let decoded: String
            let embedded = source.book.format == .wordml && path.hasPrefix("wordml://")
            if !embedded && (path.hasPrefix("//") || path.contains("://")) {
                decoded = URLComponents(string: path)?.path ?? ""
            } else {
                decoded = path.removingPercentEncoding ?? path
            }
            name = decoded.hasSuffix("/") ? "" : (decoded as NSString).lastPathComponent
        }
        return BookExportPictureLoss.Picture(
            name: BookExportService.safeFileName(name, fallback: BookExportWording.untitled), logReason: logReason
        )
    }
}
