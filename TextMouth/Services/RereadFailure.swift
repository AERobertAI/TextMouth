import Foundation
import TextMouthBase
import TextMouthParsers

/// What a failed reading of a book's own file says about reading it again (B79): whether the launch's cache pass stamps the book,
/// so it is tried once for each version of its reader, or tries it at the next launch.
///
/// The error alone can't say. Readers word many failures of a disk or a network as damage ("not an archive"), so a refusal counts
/// only for a file that is here, reads to its end, and is the one the reader was given. What this can't see is a read that failed
/// only at that moment and whose error the reader turned into a report of damage. A loose DAISY package is retried because
/// checking its entry file cannot vouch for the other files.
enum RereadFailure: Equatable {
    /// The book's files are only in the cloud, or still to be fetched here: it is skipped, as every such book is (FR02).
    case inCloud
    /// The file is gone from the book's folder, which is there.
    case missing
    /// The reader refused the file as it is.
    case refused(FileFingerprint)
    /// Anything else, which may pass by itself: a full disk, a Cancel, a volume that is away, a file not whole yet.
    case passing

    /// Whether nothing more is to be had of the file until it, or its reader, is another.
    var isLasting: Bool { refusedSource != nil }

    /// The exact source the refusal applies to. Rechecking later could attach the refusal to a replacement.
    var refusedSource: FileFingerprint? {
        switch self {
        case .refused(let source): source
        case .missing: .ofNoFile
        case .passing, .inCloud: nil
        }
    }

    /// Judges `error`, thrown while `book`'s file was read.
    /// - Parameters:
    ///   - stamp: The file's stamp from before the reading, nil when it had none.
    ///   - access: How the pass reaches the book's files.
    init(_ error: any Error, reading book: Book, stampedBefore stamp: FileStamp?, access: MaintenanceFileAccess) {
        self = DatalessFiles.withoutDownloading {
            let source = book.bookFileURL
            let package = book.tmbDirectory
            let folder = source.deletingLastPathComponent()
            let standIn = folder.appendingPathComponent(FeedRecordAbsence.placeholderName(of: source.lastPathComponent))
            if DatalessFiles.isDownloadRefusal(error) || access.fileInCloud(of: book, reading: .content) != nil
                || SyncPlaceholder.filesAreAway(package) || SyncPlaceholder.isPlaceholder(package: package, contentFile: source)
                || (stamp == nil && MaintenanceFileAccess.hasItem(at: standIn)) {
                return .inCloud
            }
            // Even a reader that swallowed the cancellation must not leave a stamp.
            guard !Task.isCancelled, ImportCancellation.current?.isCancelled != true else { return .passing }
            guard let stamp else {
                // The file must have been absent already. A volume going away or a file
                // disappearing during a read is never evidence of a lasting refusal.
                guard ReaderRefusal.canMeanMissing(error), Self.isMissing(source), Self.isMissing(standIn),
                      access.presence(of: folder) == .present else { return .passing }
                return .missing
            }
            guard stamp.byteCount > 0, ReaderRefusal.isLasting(error),
                  !((book.format == .daisy || book.format == .braille) && DAISYParser.isPackageEntryFile(source)),
                  let fingerprint = FileFingerprint(of: source, hasher: access.hasher), fingerprint.stamp == stamp,
                  FileStamp(of: source) == stamp else { return .passing }
            return .refused(fingerprint)
        }
    }

    /// Only ENOENT says nothing is there. No access, I/O errors and even a dangling link leave the question open.
    private static func isMissing(_ file: URL) -> Bool {
        var info = stat()
        return file.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return lstat(path, &info) != 0 && errno == ENOENT
        }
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
