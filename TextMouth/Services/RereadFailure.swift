#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Foundation
import os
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
    fileprivate static let analyzer = "\(ReadingTextCache.currentProducer); \(ProcessInfo.processInfo.operatingSystemVersionString)" // l10n: no (a stored stamp)

    /// Whether `book`'s analysis on this device failed often enough to be
    /// left alone, and all it was a failure of is as it was then.
    static func stillStands(for book: Book, in folder: URL = MachineLocalPaths.audioAnalysisFailures) -> Bool {
        (kept(of: book, in: book.home.localFolder(folder))?.launches ?? 0) >= launchesBeforeItStands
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
        let folder = book.home.localFolder(folder)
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
            try? SavedFile.write(JSONEncoder().encode(now), to: memory(of: book, in: folder))
        }
        let next = stillStands(for: book, in: folder)
            ? "not analyzed again until its files, TextMouth, or the system change" // l10n: no (debug log text)
            : "analyzed again at the next launch" // l10n: no (debug log text)
        DiagnosticLog.event(.storage, "\(tag): \(book.diagnosticTitle): \(next): \(book.isFeedItem ? error.logSummary : cause)")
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
    fileprivate static func signature(of book: Book) -> String? {
        let audio = book.bookFileURL
        var files = [audio]
        // FileStamp already measures an RTFD's document and attachments.
        // Looking for tracks there would yield no stamp and no crash note.
        if book.format.isAudio, FolderContents.isFolder(audio) {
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

// MARK: - A Book That Ended TextMouth as It Was Read (B298)

/// Which books' files TextMouth reads by itself at this moment: a small note for each, in a folder of this device's own, written
/// before one of the launch's passes reads the file and removed once it is read.
///
/// A file that ends TextMouth as it is read would end it at every launch, since the same pass reads it again: a listener could
/// not get in, and nothing would say why. Its note outlives the end. The next launch leaves such a book as it is, names it once
/// (`LibraryViewModel.tellOfBooksThatClosedTextMouth()`), and no pass reads it until its file, TextMouth, or the system changes.
/// Opening the book and Redo Text Extraction always try, as after a refusal, and a reading that ends well removes the note.
///
/// An end that is no book's fault takes the notes away first: a quit, and on the iPhone leaving the screen, after which the
/// system may end the app without a word. The quit of the memory guard leaves them, since a reading may have taken the memory.
/// At most two books are read at once (`TextCacheUpdateQueue`), so one that only stood beside the other may be left alone too.
enum ReadingNotes {
    /// What a note says of a book.
    private struct Note: Codable {
        /// What read it (`AudioAnalysisFailures.analyzer`).
        var reader: String
        /// Its files as they were (`AudioAnalysisFailures.signature(of:)`).
        var files: String
        /// Whether the listener was told that TextMouth ended as it read them.
        var isTold = false
    }

    /// What this run of TextMouth has under way.
    private struct Run {
        /// The books it reads now, whose notes blame nobody.
        var reading: Set<UUID> = []
        /// Whether it is about to end, or may be ended, for a reason of its own.
        var isLeaving = false
    }

    /// Held while a note is written, read, or removed, so that none is written once `leave()` has removed them.
    private static let run = OSAllocatedUnfairLock(initialState: Run())

    /// Does `work`, which reads `book`'s file, with a note of it on the disk meanwhile. A note that can't be written costs only
    /// the protection.
    static func whileReading<Value>(_ book: Book, _ work: () throws -> Value) rethrows -> Value {
        // Only the listener's library runs the next launch's recovery pass.
        guard book.belongsToSharedLibrary else { return try work() }
        let id = book.id
        guard let files = AudioAnalysisFailures.signature(of: book) else { return try work() }
        let isNoted = run.withLock { run in
            guard !run.isLeaving, run.reading.insert(id).inserted else { return false }
            write(Note(reader: AudioAnalysisFailures.analyzer, files: files), of: id)
            return true
        }
        defer {
            if isNoted {
                run.withLock { run in
                    run.reading.remove(id)
                    try? FileManager.default.removeItem(at: url(of: id))
                }
            }
        }
        return try work()
    }

    /// Whether an earlier run of TextMouth ended as it read `book`, and all that reading depended on is as it was then: the
    /// launch's passes leave such a book alone.
    static func closedTextMouth(_ book: Book) -> Bool {
        standing(of: book) != nil
    }

    /// Those of `books` that `closedTextMouth(_:)` and the listener has not heard of yet; from now on they count as told of.
    /// With no notes, as at nearly every launch, it only lists one folder. The launch asks before its first pass reads a book,
    /// so TextMouth is listened to for leaving from here on.
    @MainActor
    static func takeUntold(among books: [Book]) -> [Book] {
        _ = listening
        let names = Set((try? FileManager.default.contentsOfDirectory(atPath: MachineLocalPaths.readingNotes.path)) ?? [])
        guard !names.isEmpty else { return [] }
        return books.filter { book in
            guard names.contains(url(of: book.id).lastPathComponent), var note = standing(of: book), !note.isTold else { return false }
            note.isTold = true
            write(note, of: book.id)
            return true
        }
    }

    // MARK: Leaving

    /// TextMouth is about to end, or may be ended, for a reason that is no book's: the notes of this run go, and no more are written.
    static func leave() {
        run.withLock { run in
            run.isLeaving = true
            for id in run.reading { try? FileManager.default.removeItem(at: url(of: id)) }
        }
    }

    /// The iPhone app is on the screen again: the books read from now on are noted. One whose reading went on meanwhile is not.
    static func comeBack() {
        run.withLock { $0.isLeaving = false }
    }

    /// Hears, for as long as TextMouth runs, that it leaves and comes back. The notices come on the main thread.
    @MainActor private static let listening: Void = {
        #if os(macOS)
        hear(NSApplication.willTerminateNotification) {
            if !PlaybackMemoryGuard.shared.isQuittingToProtectTheMac { leave() }
        }
        #else
        hear(UIApplication.willTerminateNotification, leave)
        hear(UIApplication.didEnterBackgroundNotification, leave)
        hear(UIApplication.willEnterForegroundNotification, comeBack)
        #endif
    }()

    /// Calls `act` as each `notice` is posted, before the system goes on.
    @MainActor
    private static func hear(_ notice: Notification.Name, _ act: @escaping @MainActor @Sendable () -> Void) {
        _ = NotificationCenter.default.addObserver(forName: notice, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { act() }
        }
    }

    // MARK: On the Disk

    /// Where the note of the book `id` is kept.
    static func url(of id: UUID) -> URL {
        MachineLocalPaths.readingNotes.appendingPathComponent("\(id.uuidString).json", isDirectory: false)
    }

    /// Writes `note` of the book `id`.
    private static func write(_ note: Note, of id: UUID) {
        try? FileManager.default.createDirectory(at: MachineLocalPaths.readingNotes, withIntermediateDirectories: true)
        try? SavedFile.write(JSONEncoder().encode(note), to: url(of: id))
    }

    /// The note an earlier run left of `book`, while its files, TextMouth, and the system are as they were then.
    private static func standing(of book: Book) -> Note? {
        guard book.belongsToSharedLibrary else { return nil }
        let id = book.id
        guard let data = run.withLock({ $0.reading.contains(id) ? nil : (try? Data(contentsOf: url(of: id))) }),
              let note = try? JSONDecoder().decode(Note.self, from: data), note.reader == AudioAnalysisFailures.analyzer,
              note.files == DatalessFiles.withoutDownloading({ AudioAnalysisFailures.signature(of: book) }) else { return nil }
        return note
    }
}

extension LibraryViewModel {
    /// Names each book of the library that TextMouth was reading by itself as it ended (`ReadingNotes`), once, in the library's
    /// alert, under the book's title.
    func tellOfBooksThatClosedTextMouth() {
        for book in ReadingNotes.takeUntold(among: library.books) {
            DiagnosticLog.event(.storage, "READING_CLOSED_TEXTMOUTH: \(book.diagnosticTitle): not read again until its files, TextMouth, or the system change")
            presentAlert(LibraryViewModelWording.closedWhileReading, title: book.title)
        }
    }
}
