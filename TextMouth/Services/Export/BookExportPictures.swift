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
    /// The book's own file, in its package.
    let file: URL
    /// The book's package, which holds its picture descriptions.
    let package: URL
    /// The book's ID, which its map of chapters to documents is kept by (`FormattedDocumentMapCache`).
    let bookID: UUID
}

extension BookExportPictureSource {
    /// Where the pictures of `book` are; nil for a book whose own file holds none that its text names. Only an EPUB's
    /// does today: every other format's text names no picture, or one that is not in the package.
    init?(_ book: Book) {
        guard book.format == .epub, !book.tmbDirectoryName.isEmpty else { return nil }
        self.init(file: book.bookFileURL, package: book.tmbDirectory, bookID: book.id)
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
        /// These pictures, each once, in the order the text names them first.
        case pictures([Picture])

        /// What is missing, in English, for the debug log: at most ten pictures by name, each with its reason.
        var logDescription: String {
            switch self {
            case .allInCloud:
                return "every picture left out: the book's own file is only in the cloud" // l10n: no (debug log, stays English)
            case .allUnreadable(let logReason):
                return "every picture left out: \(logReason)" // l10n: no (debug log, stays English)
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
        /// Its pictures. The archive is read by one thread at a time, so it is behind a lock.
        let pictures: OSAllocatedUnfairLock<EPUBPictures>
        /// The first document of each folder of documents (`EPUBPictures.firstDocumentOfEachFolder()`).
        let documents: [String]
        /// The digests of the pictures TextMouth found nothing to say of.
        let undescribed: Set<String>
    }

    /// Where the pictures are.
    private let source: BookExportPictureSource
    /// How the book's files are read, so that none is downloaded.
    private let access: MaintenanceFileAccess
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
    /// The pictures left out, and what each was known by, so that each is listed once.
    private var leftOut: [BookExportPictureLoss.Picture] = []
    private var leftOutPaths = Set<String>()

    /// Finds pictures in the book at `source`, read through `access`.
    init(
        of source: BookExportPictureSource,
        access: MaintenanceFileAccess = .live,
        maps: FormattedDocumentMapCache = .shared
    ) {
        self.source = source
        self.access = access
        self.maps = maps
    }

    /// The pictures left out so far; nil when there is none.
    var missing: BookExportPictureLoss.Missing? {
        bookLoss ?? (leftOut.isEmpty ? nil : .pictures(leftOut))
    }

    /// The picture at `place` in the book's text (`ExportPictureFinder`); nil for one that is left out, and for a source
    /// that names nothing in a book's file: a web address, which is never fetched, or no source at all. That is no loss,
    /// since the book's file never held the picture.
    func picture(at place: ExportPicturePlace) -> ExportPicture? {
        // The source read from the book's root: what a picture that is not found is known by.
        guard let named = EPUBPictures.path(ofPictureAt: place.source, inDocument: ""), !named.isEmpty,
              let book else { return nil }
        guard let path = path(ofPictureAt: place, in: book) else {
            leaveOut(named, because: "the book's file does not hold it, or holds several of that name") // l10n: no (debug log, stays English)
            return nil
        }
        if let known = picturesByPath[path] { return known }
        let picture = readPicture(at: path, of: book)
        picturesByPath[path] = .some(picture)
        return picture
    }

    // MARK: The Book's File

    /// Opens the book's own file; nil, with `bookLoss` saying why, when it is in the cloud or cannot be read.
    private func openBook() -> OpenBook? {
        guard access.itemInCloud(source.file) == nil else {
            bookLoss = .allInCloud
            return nil
        }
        do {
            return try access.read(source.file) {
                let pictures = try EPUBPictures(url: source.file)
                return OpenBook(
                    pictures: OSAllocatedUnfairLock(uncheckedState: pictures),
                    documents: try pictures.firstDocumentOfEachFolder(),
                    undescribed: Self.undescribedPictures(in: source.package)
                )
            }
        } catch where DatalessFiles.isDownloadRefusal(error) {
            bookLoss = .allInCloud
        } catch {
            bookLoss = .allUnreadable(logReason: BookExportFailure.logReason(of: error))
        }
        return nil
    }

    /// The digests of the pictures that Describe Pictures found nothing to say of, from the descriptions kept in the
    /// book's package. None when they cannot be read: the export changes nothing in a package, so a damaged file is left
    /// for the reader to deal with (`PictureDescriptionStore`).
    private static func undescribedPictures(in package: URL) -> Set<String> {
        guard let bytes = try? SavedFile.readWithoutDownloading(TextMouthPaths.pictureDescriptionsPath(in: package)),
              let record = try? PictureDescriptionStore.decoded(bytes) else { return [] }
        return Set(record.pictures.filter(\.text.isEmpty).map(\.digest))
    }

    /// The path in the book's file of the picture that `place` names; nil when no file, or more than one, may be meant.
    ///
    /// A source is relative to its chapter's document. The text does not say which document that was, but a source that
    /// names one file, from whichever folder of documents it is read, needs no more: nearly every one, and in an edited
    /// text too. One that names several is read from its chapter's own document, when the text still has the book's
    /// chapters.
    private func path(ofPictureAt place: ExportPicturePlace, in book: OpenBook) -> String? {
        if book.documents.count <= Self.maximumFolderCount {
            let files = Set(book.documents.compactMap { file(of: place, inDocument: $0, of: book) })
            if files.count <= 1 { return files.first }
        }
        guard let chapterDocuments, chapterDocuments.count == place.chapterCount,
              chapterDocuments.indices.contains(place.chapter) else { return nil }
        return file(of: place, inDocument: chapterDocuments[place.chapter], of: book)
    }

    /// The path of the file that the document at `document` names as `place` does; nil when there is none.
    private func file(of place: ExportPicturePlace, inDocument document: String, of book: OpenBook) -> String? {
        book.pictures.withLockUnchecked { $0.file(ofPictureAt: place.source, inDocument: document) }
    }

    /// The picture in the file at `path`, the next kept; nil when it is left out: its file is damaged or too large, or it
    /// is of a kind that not every e-book app can show (`ExportPictureKind`).
    private func readPicture(at path: String, of book: OpenBook) -> ExportPicture? {
        let read: @Sendable () -> Data? = { [access, file = source.file, pictures = book.pictures] in
            try? access.read(file) { pictures.withLockUnchecked { $0.bytes(atPath: path) } }
        }
        guard let bytes = read() else {
            leaveOut(path, because: "its file is damaged or too large") // l10n: no (debug log, stays English)
            return nil
        }
        guard let kind = ExportPictureKind(of: bytes) else {
            leaveOut(path, because: "it is not a JPEG, PNG, GIF, or WebP picture") // l10n: no (debug log, stays English)
            return nil
        }
        keptCount += 1
        return ExportPicture(
            number: keptCount,
            kind: kind,
            isStill: kind.isStill(in: bytes),
            isUndescribed: !book.undescribed.isEmpty && book.undescribed.contains(BookPicture.digest(of: bytes)),
            read: read
        )
    }

    /// Lists the picture known by `path` among those left out, once, under its file's name.
    private func leaveOut(_ path: String, because logReason: String) {
        guard leftOutPaths.insert(path).inserted else { return }
        let name = BookExportService.safeFileName((path as NSString).lastPathComponent, fallback: path)
        leftOut.append(BookExportPictureLoss.Picture(name: name, logReason: logReason))
    }
}
