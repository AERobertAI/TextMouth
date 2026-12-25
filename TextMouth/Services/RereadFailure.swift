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
                || SyncPlaceholder.filesAreAway(package)
                || (stamp == nil && MaintenanceFileAccess.hasItem(at: standIn)) {
                return .inCloud
            }
            // Even a reader that swallowed the cancellation must not leave a stamp.
            guard !Task.isCancelled, ImportCancellation.current?.isCancelled != true else { return .passing }
            guard let stamp else {
                // The file must have been absent already. A volume going away or a file
                // disappearing during a read is never evidence of a lasting refusal.
                guard ReaderRefusal.canMeanMissing(error), access.isGone(source), access.isGone(standIn),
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
        let choices = try? SyncValueCoding.makeEncoder().encode(BookSharedValues.choices.map { $0.value(self) ?? .null })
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

// MARK: - An Audiobook Whose Analysis Fails (B105)

/// What this device remembers of an audiobook it could not analyze, so that
/// each launch doesn't try it again: the analysis fails on the same files
/// until they, or TextMouth, or the system change. Opening the book always
/// tries. The memory is this device's own, in its Caches folder, since
/// another device's decoders may read what these can't.
///
/// Only what the analyzer says of the files counts (`AudioParseError`). Even
/// that can come of a passing trouble, which AVFoundation words as damage: no
/// memory left, a decoder that is busy, a file replaced or taken to the cloud
/// meanwhile. So a failure stands only once `launchesBeforeItStands` launches
/// in a row met the same one, and the file it names was read to its end.
enum AudioAnalysisFailures {
    /// How many launches in a row must fail in the same way.
    static let launchesBeforeItStands = 3

    /// What a failure was, and what it was a failure of.
    private struct Memory: Codable, Equatable {
        /// What analyzed (`AudioAnalysisFailures.analyzer`).
        var analyzer: String
        /// The digest of the files' names, sizes, and dates.
        var files: String
        /// The analyzer's words, for the log and for anyone reading the file.
        var cause: String
        /// How many launches in a row met it.
        var launches: Int
    }

    /// The tag of the debug log's line.
    private static let tag = "AUDIO_ANALYSIS_FAILED"

    /// This TextMouth, its index, and the system, whose decoders it uses.
    private static let analyzer = "\(ReadingTextCache.currentProducer); \(ProcessInfo.processInfo.operatingSystemVersionString)" // l10n: no (a stored stamp)

    /// Whether `book`'s analysis on this device failed often enough to be
    /// left alone, and all it was a failure of is as it was then.
    static func stillStands(for book: Book, in folder: URL = MachineLocalPaths.audioAnalysisFailures) -> Bool {
        (kept(of: book, in: folder)?.launches ?? 0) >= launchesBeforeItStands
    }

    /// What is remembered of `book`, while its files, TextMouth, and the
    /// system are as they were then.
    private static func kept(of book: Book, in folder: URL) -> Memory? {
        guard let data = try? Data(contentsOf: memory(of: book, in: folder)),
              let kept = try? JSONDecoder().decode(Memory.self, from: data),
              kept.analyzer == analyzer, kept.files == signature(of: book) else { return nil }
        return kept
    }

    /// Notes that `book`'s analysis, at this launch, threw `error`, with one
    /// line in the debug log saying why and what comes next.
    static func note(
        _ error: any Error, of book: Book, access: MaintenanceFileAccess,
        in folder: URL = MachineLocalPaths.audioAnalysisFailures
    ) {
        // The analyzer's own errors name a file by its path inside the book;
        // any other error could name one by its absolute path.
        let failure = error as NSError
        let parsing = error as? AudioParseError
        let cause = parsing.map { String(describing: $0) } ?? "error \(failure.code) in \(failure.domain)" // l10n: no (debug log text)
        if let parsing, let files = signature(of: book) {
            let earlier = kept(of: book, in: folder).map { $0.cause == cause ? $0.launches : 0 } ?? 0
            var now = Memory(analyzer: analyzer, files: files, cause: cause, launches: earlier + 1)
            // A disk that fails can look like damage.
            if now.launches >= launchesBeforeItStands, let file = fileNamed(by: parsing, of: book),
               (try? access.hasher.digestOfFile(file)) == nil {
                now.launches = earlier
            }
            // A memory that can't be written costs only another analysis.
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? JSONEncoder().encode(now).write(to: memory(of: book, in: folder), options: .atomic)
        }
        let next = stillStands(for: book, in: folder)
            ? "not analyzed again until its files, TextMouth, or the system change" // l10n: no (debug log text)
            : "analyzed again at the next launch" // l10n: no (debug log text)
        DiagnosticLog.event(.storage, "\(tag): \(book.title): \(next): \(cause)")
    }

    /// Where `book`'s memory is kept.
    private static func memory(of book: Book, in folder: URL) -> URL {
        folder.appendingPathComponent("\(book.id.uuidString).json", isDirectory: false)
    }

    /// The file `error` names as unplayable, where `book`'s audio is.
    private static func fileNamed(by error: AudioParseError, of book: Book) -> URL? {
        guard case .unplayableFile(let file, _) = error else { return nil }
        let audio = book.bookFileURL
        return FolderContents.isFolder(audio) ? audio.appendingPathComponent(file) : audio
    }

    /// A digest of the name, size, and date of each file the analysis of
    /// `book` reads: its one file, or its tracks and their manifest. Nil when
    /// none can be stamped.
    private static func signature(of book: Book) -> String? {
        let audio = book.bookFileURL
        var files = [audio]
        if FolderContents.isFolder(audio) {
            files = (try? AudioBookParser.audioFiles(in: audio, scan: .package)) ?? []
            if let manifest = AudioManifestLocation.find(in: audio) { files.append(manifest.url) }
        }
        let lines = files.compactMap { file in
            FileStamp(of: file).map { "\(file.path.dropFirst(audio.path.count)) \($0.byteCount) \($0.modificationTimeNanoseconds)" } // l10n: no (a stored signature)
        }
        guard !lines.isEmpty, lines.count == files.count else { return nil }
        return FingerprintHasher.md5.digestOfData(Data(lines.joined(separator: "\n").utf8))
    }
}
