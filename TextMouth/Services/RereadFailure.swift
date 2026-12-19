import Foundation
import TextMouthBase
import TextMouthParsers

/// What a failed reading of a book's own file says about reading it again (B79): whether the launch's cache pass stamps the book,
/// so it is tried once for each version of its reader, or tries it at the next launch.
///
/// The error alone can't say. Readers word many failures of a disk or a network as damage ("not an archive"), so a refusal counts
/// only for a file that is here, reads to its end, and is the one the reader was given. What this can't see is a read that failed
/// only at that moment, and a broken part beside the file it checks, as a DAISY book's other files are: such a book keeps its old
/// text until its reader's next version, or Redo Text Extraction.
enum RereadFailure: Equatable {
    /// The book's files are only in the cloud, or still to be fetched here: it is skipped, as every such book is (FR02).
    case inCloud
    /// The file is gone from the book's folder, which is there.
    case missing
    /// The reader refused the file as it is.
    case refused
    /// Anything else, which may pass by itself: a full disk, a Cancel, a volume that is away, a file not whole yet.
    case passing

    /// Whether nothing more is to be had of the file until it, or its reader, is another.
    var isLasting: Bool { self == .missing || self == .refused }

    /// Judges `error`, thrown while `book`'s file was read.
    /// - Parameters:
    ///   - stamp: The file's stamp from before the reading, nil when it had none.
    ///   - access: How the pass reaches the book's files.
    init(_ error: any Error, reading book: Book, stampedBefore stamp: FileStamp?, access: MaintenanceFileAccess) {
        let source = book.bookFileURL
        let package = book.tmbDirectory
        if access.fileInCloud(of: book, reading: .content) != nil || SyncPlaceholder.filesAreAway(package)
            || SyncPlaceholder.isPlaceholder(package: package, contentFile: source) {
            self = .inCloud
        } else if Self.isGone(source) {
            self = .missing
        } else if ReaderRefusal.isLasting(error), let stamp, stamp.byteCount > 0,
                  FileFingerprint(of: source, hasher: access.hasher)?.stamp == stamp {
            self = .refused
        } else {
            self = .passing
        }
    }

    /// Whether nothing is at `file`, in a folder that is there. A link whose target is away is something, and so is the stand-in
    /// an older iCloud Drive leaves for a file it keeps only in the cloud.
    private static func isGone(_ file: URL) -> Bool {
        let folder = file.deletingLastPathComponent()
        let standIn = folder.appendingPathComponent(FeedRecordAbsence.placeholderName(of: file.lastPathComponent))
        return MaintenanceFileAccess.hasItem(at: folder)
            && !MaintenanceFileAccess.hasItem(at: file) && !MaintenanceFileAccess.hasItem(at: standIn)
    }
}

// MARK: - A Book With No Text Here

/// The note the library keeps of a book with no content.md here whose file was refused (B79), as a book that came by sync and
/// this device can't read. No kept text can carry a stamp, so the note stands in the row's page reader version, and holds only
/// while everything the reading depended on is as it was: both readers' versions, the file, and the choices of how it is read.
extension Book {
    /// What sets the note apart from the failures a page reader's stamp notes (`PageReaderVersions`).
    private static let refusedReadingMark = "+refused-" // l10n: no (a stored stamp)

    /// The note of a refusal of this book's file, whose stamp was `stamp` before it was read (nil for a file that was gone).
    func refusedReadingNote(stampedBefore stamp: FileStamp?) -> String {
        let file = stamp.map { "\($0.byteCount) \($0.modificationTimeNanoseconds)" } ?? "gone" // l10n: no (a stored stamp)
        let choices = try? SyncValueCoding.makeEncoder().encode(BookSharedValues.all.map { $0.value(self) ?? .null })
        let facts = Data("\(MarkdownCacheService.currentCacheVersion) \(file) ".utf8) + (choices ?? Data())
        return (PageReaderVersions.current(for: format) ?? "") + Self.refusedReadingMark + FingerprintHasher.md5.digestOfData(facts)
    }

    /// Whether the last reading of this book, which has no content.md, was refused and would be refused again: the launch's
    /// passes leave it alone, and opening it still tries. Only a row that has the note has its file looked at.
    var isRefusedAsItIs: Bool {
        guard let pageReaderVersion, pageReaderVersion.contains(Self.refusedReadingMark) else { return false }
        return !MarkdownCacheService.cacheExists(for: self)
            && pageReaderVersion == refusedReadingNote(stampedBefore: FileStamp(of: bookFileURL))
    }
}
