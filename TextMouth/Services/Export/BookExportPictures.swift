import Foundation
import os
import TextMouthBase
import TextMouthExport
import TextMouthParsers

// MARK: - Where a Book's Pictures Are (DR22)

/// The book's own file, as an export looks for pictures in it. A package keeps the file its book was imported from, and
/// the book's text names each picture by its source in that file, so an export needs no copy of the pictures and a
/// library needs nothing read again.
struct BookExportPictureSource: Equatable, Sendable {
    /// How the book's own file keeps its pictures, and its text names them.
    enum Kind: Equatable, Sendable {
        /// As files of its archive, by their addresses beside a document.
        case epub
        /// As records, by their numbers (`KindlePictures`).
        case kindle
        /// In a way that no export reads yet: the file of any other format.
        case other
    }

    /// How the file keeps its pictures.
    let kind: Kind
    /// The book's own file, in its package.
    let file: URL
    /// The book's package, which holds its picture descriptions.
    let package: URL
    /// The book's ID, which its map of chapters to documents is kept by (`FormattedDocumentMapCache`).
    let bookID: UUID
}

extension BookExportPictureSource {
    /// Where the pictures of `book` are; nil for a book without a package.
    init?(_ book: Book) {
        guard !book.tmbDirectoryName.isEmpty else { return nil }
        let kind: Kind
        switch book.format {
        case .epub: kind = .epub
        case .mobi: kind = .kindle
        default: kind = .other
        }
        self.init(kind: kind, file: book.bookFileURL, package: book.tmbDirectory, bookID: book.id)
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
}

// MARK: - Finding the Pictures

/// Finds the pictures that one book's text names, for one conversion of that text, and keeps account of those it leaves
/// out.
///
/// The book's own file is opened at the first picture the text names, so exporting a book without pictures reads nothing
/// more than it did before. Each picture is read once here, which is what tells whether it can be kept, and again when
/// the writer writes it: a book may hold more pictures than the device has memory for, so none is held in between.
///
/// Used by the one thread that walks the book. What it gives the document (`ExportPicture`) may be read from any.
final class BookExportPictures {
    /// The most folders of documents a source is looked for from. A book of more has a folder for each chapter or so,
    /// where only the chapter's own document says which file is meant, so its documents are looked up at once.
    static let maximumFolderCount = 32

    /// The book's own file, opened.
    private struct OpenBook {
        /// Its pictures, by the kind of file it is.
        enum Pictures {
            /// An EPUB's, and the first document of each folder of documents
            /// (`EPUBPictures.firstDocumentOfEachFolder()`). An archive is read by one thread at a time, so it is behind a
            /// lock.
            case epub(OSAllocatedUnfairLock<EPUBPictures>, documents: [String])
            /// A Kindle book's.
            case kindle(KindlePictures)
        }

        let pictures: Pictures
        /// The digests of the pictures TextMouth found nothing to say of.
        let undescribed: Set<String>
    }

    /// A picture in the book's own file.
    private struct PictureFile {
        /// What tells it from the book's other files: its path in the archive, or its number.
        let path: String
        /// The name the export's report gives it if it is left out, such as "map.tif".
        let name: String
        /// Its bytes; nil when they can't be read.
        let bytes: @Sendable () -> Data?
    }

    /// Where the pictures are.
    private let source: BookExportPictureSource
    /// How the book's files are read, so that none is downloaded.
    private let access: MaintenanceFileAccess
    /// The export's Stop, after which no picture is read.
    private let cancellation: BookExportCancellation
    /// Where the documents of the book's chapters are kept.
    private let maps: FormattedDocumentMapCache

    /// The book, opened at the first picture; nil once it could not be, which `bookLoss` then says.
    private lazy var book: OpenBook? = openBook()
    /// Why the book could not be opened.
    private var bookLoss: BookExportPictureLoss.Missing?
    /// The document each chapter was read from, found when a source is first seen to need it; nil when unknown.
    private lazy var chapterDocuments: [String]? = try? access.read(source.file) {
        maps.documents(ofEPUBAt: source.file, bookID: source.bookID)
    }
    /// What each file of the book that the text named gave, by its path: its picture, or nil for one left out.
    private var picturesByPath: [String: ExportPicture?] = [:]
    /// The pictures kept so far, the last of which has this number.
    private var keptCount = 0
    /// The pictures left out, each once. The walk lists those it can't keep, and then the writer those it could not read
    /// again, which it may do on any thread: hence the lock.
    private let leftOut = OSAllocatedUnfairLock(initialState: [BookExportPictureLoss.Picture]())
    /// What each picture the walk left out was known by, so that it is listed once.
    private var leftOutPaths = Set<String>()

    /// Finds pictures in the book at `source`, read through `access`, until `cancellation` stops the export.
    init(
        of source: BookExportPictureSource,
        access: MaintenanceFileAccess = .live,
        cancellation: BookExportCancellation = BookExportCancellation(),
        maps: FormattedDocumentMapCache = .shared
    ) {
        self.source = source
        self.access = access
        self.cancellation = cancellation
        self.maps = maps
    }

    /// The pictures left out so far; nil when there is none. The account is whole once the book is written.
    var missing: BookExportPictureLoss.Missing? {
        let pictures = leftOut.withLock { $0 }
        return bookLoss ?? (pictures.isEmpty ? nil : .pictures(pictures))
    }

    /// The picture at `place` in the book's text (`ExportPictureFinder`); nil for one that is left out, and for a source
    /// that names nothing in a book's file: a web address, which is never fetched, or no source at all. That is no loss,
    /// since the book's file never held the picture.
    ///
    /// Once the export is stopped there is none either: the walk looks for Stop only between chapters, and one chapter may
    /// hold pictures that take many seconds to read.
    func picture(at place: ExportPicturePlace) -> ExportPicture? {
        guard !isOfAnUnreadKind(place.source) else {
            bookLoss = .allOfTheirKind
            return nil
        }
        guard !cancellation.isCancelled, let path = pathNamed(by: place.source), let book else { return nil }
        guard let file = file(of: place, in: book) else {
            leaveOut(path, named: (path as NSString).lastPathComponent,
                     because: "the book's file holds no such picture file, or several") // l10n: no (debug log, stays English)
            return nil
        }
        if let known = picturesByPath[file.path] { return known }
        let picture = readPicture(file, of: book)
        picturesByPath[file.path] = .some(picture)
        return picture
    }

    /// Whether `address` names a picture that no export takes out of the book's file yet (FU135): one of an older Kindle
    /// book, and any of a book of another format, whose text gives a described picture no address (`PictureMarkdown.image(of:)`)
    /// and a web page's an address on the web. The book's file isn't opened to tell.
    private func isOfAnUnreadKind(_ address: String) -> Bool {
        switch source.kind {
        case .epub: false
        case .kindle: address.hasPrefix(KindlePictures.olderScheme)
        case .other: true
        }
    }

    /// What a picture whose source is `address` is known by when the book's file has no such picture: its address from the
    /// book's root, or the name a Kindle book's number makes. Nil for a source that names nothing in a book's file.
    private func pathNamed(by address: String) -> String? {
        switch source.kind {
        case .epub: EPUBPictures.path(ofPictureAt: address, inDocument: "").flatMap { $0.isEmpty ? nil : $0 }
        case .kindle: KindlePictures.Reference(address)?.name
        case .other: nil
        }
    }

    // MARK: The Book's File

    /// Opens the book's own file; nil, with `bookLoss` saying why, when it is in the cloud or cannot be read. Remove
    /// Download leaves nothing in a file's place but the sync's note that it is in the cloud
    /// (`SyncPlaceholder.isPlaceholder`).
    private func openBook() -> OpenBook? {
        guard access.itemInCloud(source.file) == nil,
              !SyncPlaceholder.isPlaceholder(package: source.package, contentFile: source.file) else {
            bookLoss = .allInCloud
            return nil
        }
        do {
            return try access.read(source.file) {
                OpenBook(pictures: try openPictures(), undescribed: PictureDescriptionStore.wordlessPictures(in: source.package))
            }
        } catch where DatalessFiles.isDownloadRefusal(error) {
            bookLoss = .allInCloud
        } catch {
            bookLoss = .allUnreadable(logReason: BookExportFailure.logReason(of: error))
        }
        return nil
    }

    /// The pictures of the book's own file.
    private func openPictures() throws -> OpenBook.Pictures {
        switch source.kind {
        case .epub:
            let pictures = try EPUBPictures(url: source.file)
            return .epub(OSAllocatedUnfairLock(uncheckedState: pictures), documents: try pictures.firstDocumentOfEachFolder())
        case .kindle:
            return .kindle(try KindlePictures(url: source.file))
        case .other:
            // Never asked for: none of its pictures has a path (`pathNamed(by:)`).
            throw CocoaError(.featureUnsupported)
        }
    }

    /// The picture that `place` names in the book's file; nil when it holds no such picture, or it can't be told which of
    /// several is meant.
    private func file(of place: ExportPicturePlace, in book: OpenBook) -> PictureFile? {
        switch book.pictures {
        case .epub(let pictures, let documents):
            guard let path = path(of: place, in: pictures, documents: documents) else { return nil }
            return PictureFile(path: path, name: (path as NSString).lastPathComponent) {
                pictures.withLockUnchecked { $0.bytes(atPath: path) }
            }
        case .kindle(let pictures):
            guard let reference = KindlePictures.Reference(place.source), let number = reference.number else { return nil }
            return PictureFile(path: String(number), name: reference.name) { pictures.bytes(of: reference) }
        }
    }

    /// The path in an EPUB's archive of the picture that `place` names; nil when no file, or more than one, may be meant.
    ///
    /// A source is relative to its chapter's document. The text does not say which document that was, but a source that
    /// names one file, from whichever folder of `documents` it is read, needs no more: nearly every one, and in an edited
    /// text too. One that names several is read from its chapter's own document, when the text still has the book's
    /// chapters.
    private func path(
        of place: ExportPicturePlace, in pictures: OSAllocatedUnfairLock<EPUBPictures>, documents: [String]
    ) -> String? {
        /// The path of the file that the document at `document` names as `place` does.
        func file(inDocument document: String) -> String? {
            pictures.withLockUnchecked { $0.file(ofPictureAt: place.source, inDocument: document) }
        }
        if documents.count <= Self.maximumFolderCount {
            let files = Set(documents.compactMap(file(inDocument:)))
            if files.count <= 1 { return files.first }
        }
        guard let chapterDocuments, chapterDocuments.count == place.chapterCount,
              chapterDocuments.indices.contains(place.chapter) else { return nil }
        return file(inDocument: chapterDocuments[place.chapter])
    }

    /// The picture in `file`, the next kept; nil when it is left out: its file is damaged or too large, or it is of a kind
    /// that not every e-book app can show (`ExportPictureKind`).
    private func readPicture(_ file: PictureFile, of book: OpenBook) -> ExportPicture? {
        let read: @Sendable () -> Data? = { [access, bookFile = source.file, bytes = file.bytes] in
            try? access.read(bookFile, bytes)
        }
        guard let bytes = read() else {
            leaveOut(file.path, named: file.name, because: "it is missing, damaged, or too large") // l10n: no (debug log, stays English)
            return nil
        }
        guard let kind = ExportPictureKind(of: bytes) else {
            leaveOut(file.path, named: file.name, because: "it is not a JPEG, PNG, GIF, or WebP picture") // l10n: no (debug log, stays English)
            return nil
        }
        keptCount += 1
        // Between the walk and the writing the book's file may go away or change: the writer then leaves the picture out.
        let loss = Self.loss(of: file.path, named: file.name, because: "it could not be read a second time") // l10n: no (debug log, stays English)
        return ExportPicture(
            number: keptCount,
            kind: kind,
            isStill: kind.isStill(in: bytes),
            isUndescribed: !book.undescribed.isEmpty && book.undescribed.contains(BookPicture.digest(of: bytes)),
            read: { [leftOut] in
                let bytes = read()
                if bytes == nil { leftOut.withLock { $0.append(loss) } }
                return bytes
            }
        )
    }

    /// Lists the picture known by `path` among those left out, once, as `name`.
    private func leaveOut(_ path: String, named name: String, because logReason: String) {
        guard leftOutPaths.insert(path).inserted else { return }
        let loss = Self.loss(of: path, named: name, because: logReason)
        leftOut.withLock { $0.append(loss) }
    }

    /// The report's entry for the picture known by `path`, whose file is called `name`.
    private static func loss(of path: String, named name: String, because logReason: String) -> BookExportPictureLoss.Picture {
        BookExportPictureLoss.Picture(name: BookExportService.safeFileName(name, fallback: path), logReason: logReason)
    }
}
