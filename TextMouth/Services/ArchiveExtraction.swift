import Foundation
import TextMouthArchives
import TextMouthBase
import TextMouthParsers
import ZIPFoundation

// MARK: - Extraction

/// How far the extraction of one archive has got (TODO I05, FR10): its
/// entries extracted of the total, and the bytes written of the total its
/// entries declare once extracted. Both totals come from the archive's
/// central directory, which the extraction reads anyway to admit the archive
/// to its budget, so telling the bytes costs no second pass.
struct ArchiveExtractionProgress: Equatable, Sendable {
    /// The entries extracted so far.
    var entriesDone: Int
    /// The archive's entries: its files, folders, and links.
    var entries: Int
    /// The bytes written so far, never more than `bytes`.
    var bytesDone: Int64
    /// The bytes the archive's entries declare once extracted.
    var bytes: Int64
}

/// Extracts ZIP archives for imports, entry by entry, within a budget
/// (TODO I05). It takes the place of ZIPFoundation's `unzipItem`, which
/// extracts a whole archive at once, with no bound on what it writes and no
/// way to stop it partway.
enum ArchiveExtractor {

    /// Opens the ZIP archive at `url` for reading.
    /// - Throws: Cocoa's "no such file" error when nothing is at `url`,
    ///   `EncryptedArchiveError` when an entry is protected by a password, and
    ///   `FileImportError.unreadableArchive` when ZIPFoundation cannot open
    ///   it, since its own errors carry no description a listener could use;
    ///   and what stops a RAR or 7z archive's stand-in
    ///   (`UnlockedSources.openArchive(at:orThrow:)`).
    static func open(_ url: URL) throws -> Archive {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: url.path])
        }
        // A password-protected archive is refused in words that say so, since
        // ZIPFoundation would list it empty or short (B27).
        try UnlockedSources.refuseIfLocked(at: url)
        // A RAR or 7z archive (FMT58, FMT60) says why it cannot be read.
        return try UnlockedSources.openArchive(at: url) { $0 is any OwnArchiveError ? $0 : FileImportError.unreadableArchive }
    }

    /// Extracts the ZIP archive at `url` into `directory`, which is created
    /// if needed. The archive is inspected, held to the count of entries it
    /// records (`ArchiveListing`, B76), and admitted to `budget` before
    /// anything is written; then each entry is extracted in turn, the
    /// cancellation check asked before each one and between the chunks of a
    /// large one, and `progress` told the entries done and the bytes written
    /// of their totals: at the start, and then whenever the whole percentage
    /// of either changes, between chunks as well as between entries, so a
    /// large file is seen to move as it is written (FR10).
    ///
    /// Each file is held to the size the archive records for it and charged
    /// to `budget` as it is written, so an archive whose sizes lie stops at
    /// the first excess chunk. Every entry's path must lead inside
    /// `directory`; a link must point inside its own folder, as ZIPFoundation
    /// requires; and each file must match the checksum the archive stores.
    /// Whatever was extracted before a failure is left for the caller to
    /// remove with the directory.
    /// - Parameter nestedArchive: the name of an archive found inside the
    ///   archive being imported, which a refusal for lack of space names.
    /// - Throws: `ArchiveBudgetError` when the budget refuses the archive,
    ///   `ArchiveEntryOverflow` when a file holds more than it declares,
    ///   `ImportCancelled` when the check says to stop, `FileImportError`
    ///   when the archive is damaged or holds a path or link leading outside
    ///   it, and the file system's own error, such as a full disk, when
    ///   writing fails.
    static func extract(
        archiveAt url: URL,
        into directory: URL,
        budget: ArchiveBudget,
        nestedArchive: String? = nil,
        isCancelled: ImportCancellationCheck = { false },
        progress: ((ArchiveExtractionProgress) -> Void)? = nil
    ) throws {
        let archive = try open(url)
        try extract(archive: archive, into: directory, budget: budget, nestedArchive: nestedArchive,
                    isCancelled: isCancelled, progress: progress)
    }

    /// Keep the same open archive throughout a caller's name checks and
    /// extraction, even if the source is replaced between the two.
    static func extract(
        archive: Archive,
        into directory: URL,
        budget: ArchiveBudget,
        nestedArchive: String? = nil,
        isCancelled: ImportCancellationCheck = { false },
        progress: ((ArchiveExtractionProgress) -> Void)? = nil
    ) throws {
        let inspection = ArchiveInspection(of: archive)
        try ArchiveListing.refuseShortListing(holding: inspection.entryCount, of: archive) { file, reason in
            FileImportError.damagedFile(file: file, reason: reason)
        }
        try budget.admit(inspection, extractingInto: directory, nestedArchive: nestedArchive)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let report = ProgressReporter(entries: inspection.entryCount, bytes: inspection.declaredSize, progress: progress)
        report.start()
        for entry in archive.entries {
            if isCancelled() { throw ImportCancelled() }
            do {
                try extract(entry, of: archive, into: directory, budget: budget, isCancelled: isCancelled, wrote: report.wrote)
            } catch Archive.ArchiveError.uncontainedSymlink {
                throw FileImportError.archiveLinksOutside
            } catch CocoaError.fileWriteFileExists {
                // ZIPFoundation writes links itself, outside createFile.
                throw FileImportError.archiveNameTaken((entry.path as NSString).lastPathComponent)
            } catch let error as Archive.ArchiveError {
                throw damaged(entry, by: error)
            }
            report.entryDone()
        }
    }

    /// Extracts the RAR archive `archive` straight into `directory`, with no
    /// ZIP archive standing in for it (FR66): one that is too large for a
    /// stand-in (`ArchiveStandIn.fits(_:limit:)`) is unpacked once, to where its
    /// books or tracks are read from, and nothing of it is kept beyond them.
    /// It keeps the rules of `extract(archiveAt:into:budget:...)`: admitted
    /// to `budget` before anything is written and charged as each piece is,
    /// every path held inside `directory`, the cancellation check asked
    /// before each member and between the pieces of a large one, and
    /// `progress` told as it moves. A member that fails its CRC32 or
    /// BLAKE2sp check refuses the archive (`RARArchive.unpack`), so nothing
    /// is read from a file that is only in part; links are left out, as the
    /// stand-in leaves them. Whatever was written before a failure is left
    /// for the caller to remove with the directory.
    /// - Throws: `ArchiveBudgetError`, `ImportCancelled`,
    ///   `FileImportError.archivePathOutside`, `RARError` for a member that
    ///   does not unpack, and the file system's own error.
    static func extract<Source: OwnArchive>(
        ownArchive archive: Source,
        into directory: URL,
        budget: ArchiveBudget,
        isCancelled: ImportCancellationCheck = { false },
        progress: ((ArchiveExtractionProgress) -> Void)? = nil
    ) throws {
        let inspection = ArchiveInspection(of: archive)
        try budget.admit(inspection, extractingInto: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let report = ProgressReporter(entries: inspection.entryCount, bytes: inspection.declaredSize, progress: progress)
        report.start()
        for (index, member) in archive.members.enumerated() {
            if isCancelled() { throw ImportCancelled() }
            if !member.isLink {
                guard let destination = containedDestination(of: member.name, in: directory) else {
                    throw FileImportError.archivePathOutside
                }
                guard canPlace(member.name, in: directory, charging: budget) else { report.entryDone(); continue }
                if member.isDirectory {
                    try createEntryFolder(at: destination)
                } else {
                    try extractFile(memberAt: index, of: archive, to: destination, budget: budget, isCancelled: isCancelled, wrote: report.wrote)
                }
            }
            report.entryDone()
        }
        try checkLaterVolumes(archive.laterFileStamps)
    }

    /// Check the other volumes after planning and extraction, except
    /// placeholders whose stamps can change when downloaded.
    static func checkLaterVolumes(_ stamps: [URL: OriginalFileStamp]) throws {
        for (part, stamp) in stamps where !stamp.wasDataless { try stamp.checkUnchanged(at: part) }
    }

    /// Writes the RAR member at `index` of `archive` to `destination`, piece
    /// by piece: charged to `budget`, stopped between pieces when the
    /// cancellation check says so, and checked by the archive against its
    /// own checksum. `wrote` is told the bytes of each piece once written.
    private static func extractFile<Source: OwnArchive>(
        memberAt index: Int,
        of archive: Source,
        to destination: URL,
        budget: ArchiveBudget,
        isCancelled: ImportCancellationCheck,
        wrote: (Int64) -> Void
    ) throws {
        let handle = try createFile(at: destination)
        defer { try? handle.close() }
        // A member that declares no size is held by the budget, which stops it.
        try archive.unpack(memberAt: index, limit: .max) { piece in
            if isCancelled() { throw ImportCancelled() }
            try budget.charge(Int64(piece.count))
            try handle.write(contentsOf: Data(piece))
            wrote(Int64(piece.count))
        }
    }

    /// Where the entry at `path` goes inside `directory`, or nil when its
    /// path leads outside it. As in ZIPFoundation's own `unzipItem`, a
    /// leading slash does not make the path absolute and repeated slashes
    /// count as one; here a ".." that would climb above `directory` refuses
    /// the path even when a later component would come back inside.
    static func containedDestination(of path: String, in directory: URL) -> URL? {
        var components: [Substring] = []
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            switch component {
            case ".":
                continue
            case "..":
                guard !components.isEmpty else { return nil }
                components.removeLast()
            default:
                components.append(component)
            }
        }
        return components.reduce(directory) { $0.appendingPathComponent(String($1)) }
    }

    // MARK: Entries

    /// Skip names only where reported. A long UTF-8 name can fit on APFS,
    /// so ask the destination volume without following a link or creating it.
    private static func canPlace(_ path: String, in directory: URL, charging budget: ArchiveBudget) -> Bool {
        guard budget.leftOutNames != nil else { return true }
        var status = stat()
        for name in (path as NSString).pathComponents {
            let tooManyBytes = name.utf8.count > FileNameLength.limit.bytes
                && lstat(directory.appendingPathComponent(name, isDirectory: false).path, &status) != 0 && errno == ENAMETOOLONG
            if !tooManyBytes, FileNameLength(of: name).units <= FileNameLength.limit.units,
               name.droppingMarksAFileNameRefuses() == name { continue }
            budget.leftOutNames?.append((path as NSString).lastPathComponent)
            return false
        }
        return true
    }

    /// The refusal of an archive whose `entry` could not be read for `error`:
    /// it names the entry, since ZIPFoundation's own errors carry no
    /// description a listener could use.
    private static func damaged(_ entry: ArchiveEntry, by error: any Error) -> FileImportError {
        .damagedFile(file: entry.path, reason: ArchiveEntryReader.unreadableReason(of: entry, error: error, tag: "ARCHIVE_ZIP_ERROR"))
    }

    /// Extracts `entry` of `archive` into `directory`: a folder is created, a
    /// link is made as ZIPFoundation makes it, and a file is written.
    /// `wrote` is told the bytes of each chunk, or of a link, once written.
    private static func extract(
        _ entry: ArchiveEntry,
        of archive: Archive,
        into directory: URL,
        budget: ArchiveBudget,
        isCancelled: ImportCancellationCheck,
        wrote: (Int64) -> Void
    ) throws {
        guard let destination = containedDestination(of: entry.path, in: directory) else {
            throw FileImportError.archivePathOutside
        }
        guard canPlace(entry.path, in: directory, charging: budget) else { return }
        switch entry.type {
        case .directory:
            // Created plainly: an archive's own permissions could make a
            // folder that the files inside it, or its removal, cannot enter.
            try createEntryFolder(at: destination)
        case .symlink:
            try extractLink(entry, of: archive, to: destination, budget: budget)
            wrote(Int64(clamping: entry.uncompressedSize))
        case .file:
            try extractFile(entry, of: archive, to: destination, budget: budget, isCancelled: isCancelled, wrote: wrote)
        }
    }

    /// Makes the link `entry` describes at `destination` through ZIPFoundation,
    /// which refuses one pointing outside its own folder.
    private static func extractLink(_ entry: ArchiveEntry, of archive: Archive, to destination: URL, budget: ArchiveBudget) throws {
        // No path macOS accepts is longer than PATH_MAX, so a longer "link"
        // is damage; it is refused before ZIPFoundation reads it whole.
        guard entry.uncompressedSize <= UInt64(PATH_MAX) else { throw Archive.ArchiveError.invalidEntrySize }
        try createEntryFolder(at: destination.deletingLastPathComponent())
        // `symlinksValidWithin` is left at its default, the folder that holds the link, so a link that
        // resolves outside it is refused (ZIPFoundation 0.9.21 replaced `allowUncontainedSymlinks: false`).
        let checksum = try archive.extract(entry.entry, to: destination, skipCRC32: false)
        guard entry.matches(checksum) else { throw Archive.ArchiveError.invalidCRC32 }
        try budget.charge(Int64(clamping: entry.uncompressedSize))
    }

    /// Writes the file `entry` describes to `destination`, chunk by chunk:
    /// held to its recorded size, charged to `budget`, stopped between chunks
    /// when the cancellation check says so, and compared with its checksum.
    /// `wrote` is told the bytes of each chunk once it is written.
    private static func extractFile(
        _ entry: ArchiveEntry,
        of archive: Archive,
        to destination: URL,
        budget: ArchiveBudget,
        isCancelled: ImportCancellationCheck,
        wrote: (Int64) -> Void
    ) throws {
        let handle = try createFile(at: destination)
        defer { try? handle.close() }

        do {
            let checksum = try ArchiveEntryReader.stream(entry, in: archive) { chunk in
                do {
                    if isCancelled() { throw ImportCancelled() }
                    try budget.charge(Int64(chunk.count))
                    try handle.write(contentsOf: chunk)
                    wrote(Int64(chunk.count))
                } catch {
                    throw StoppedWriting(reason: error)
                }
            }
            guard entry.matches(checksum) else { throw Archive.ArchiveError.invalidCRC32 }
        } catch let stopped as StoppedWriting {
            throw stopped.reason
        } catch let overflow as ArchiveEntryOverflow {
            throw overflow
        } catch {
            // Anything else came from reading the archive: its data is
            // damaged or cut short.
            throw damaged(entry, by: error)
        }
    }

    /// Why writing an extracted file stopped: a cancellation, the budget, or
    /// the disk. It is carried through ZIPFoundation's read loop wrapped, so
    /// it is never mistaken for damage in the archive.
    private struct StoppedWriting: Error {
        let reason: any Error
    }

    /// An earlier file can occupy a folder's name, even when only a
    /// later entry's path asks for that folder. Name the collision.
    private static func createEntryFolder(at url: URL) throws {
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            // In "notes/part/one" the file in the way may be "notes".
            // Stop at the first existing folder, preserving other errors.
            guard url.path.utf8.count < Int(PATH_MAX) else { throw error }
            var item = url
            while item.pathComponents.count > 1, !item.isFolder {
                if item.isExistingFile { throw FileImportError.archiveNameTaken(item.lastPathComponent) }
                item = item.deletingLastPathComponent()
            }
            throw error
        }
    }

    /// Creates the file at `url` for writing, failing rather than replacing
    /// anything already there or following a link there.
    private static func createFile(at url: URL) throws -> FileHandle {
        try createEntryFolder(at: url.deletingLastPathComponent())
        var failure: Int32 = 0
        let descriptor = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else {
                failure = EINVAL
                return -1
            }
            let descriptor = Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
            if descriptor < 0 { failure = errno }
            return descriptor
        }
        guard descriptor >= 0 else {
            // A second entry of the same path is refused as unzipItem refuses it.
            if failure == EEXIST {
                throw FileImportError.archiveNameTaken(url.lastPathComponent)
            }
            throw POSIXError(errno: failure, userInfo: [NSFilePathErrorKey: url.path])
        }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }
}

/// Tells an extraction's progress callback the entries done and the bytes
/// written of their totals: at the start, then whenever the whole
/// percentage done of either changes, so a large archive, or one large
/// file, sends at most about two hundred updates to the main thread, and a
/// file of gigabytes is seen to move while it is written (FR10).
///
/// A class, since the extraction of each file tells it each chunk written
/// through a closure.
private final class ProgressReporter {
    /// Told how far the extraction has got.
    private let progress: ((ArchiveExtractionProgress) -> Void)?
    /// How far the extraction has got, the bytes written uncapped.
    private var current: ArchiveExtractionProgress
    /// The whole percentages of the entries and of the bytes last told;
    /// none at first.
    private var lastEntryPercent = -1
    private var lastBytePercent = -1

    /// A reporter for an archive of `entries` entries declaring `bytes`
    /// bytes in all, telling `progress`.
    init(entries: Int, bytes: Int64, progress: ((ArchiveExtractionProgress) -> Void)?) {
        self.progress = progress
        current = ArchiveExtractionProgress(entriesDone: 0, entries: entries, bytesDone: 0, bytes: bytes)
    }

    /// Tells the start: nothing extracted yet.
    func start() {
        tellIfMoved()
    }

    /// Counts `count` more bytes written.
    func wrote(_ count: Int64) {
        current.bytesDone = current.bytesDone.clampedPlus(count)
        tellIfMoved()
    }

    /// Counts one more entry extracted.
    func entryDone() {
        current.entriesDone += 1
        tellIfMoved()
    }

    /// Tells `progress` how far the extraction has got, unless the whole
    /// percentages of both the entries and the bytes are the ones last
    /// told. The bytes told never pass the total, though an archive whose
    /// sizes lie writes more until its budget stops it.
    private func tellIfMoved() {
        guard let progress else { return }
        let entryPercent = Self.percent(Int64(current.entriesDone), of: Int64(current.entries))
        let bytePercent = Self.percent(current.bytesDone, of: current.bytes)
        guard entryPercent != lastEntryPercent || bytePercent != lastBytePercent else { return }
        lastEntryPercent = entryPercent
        lastBytePercent = bytePercent
        var told = current
        told.bytesDone = min(current.bytesDone, current.bytes)
        progress(told)
    }

    /// `done` of `total` as a whole percentage, at most 100, and 100 of a
    /// total of nothing: exact for any real size, and worked in floating
    /// point only for a size too large to multiply by 100, which no budget
    /// admits.
    private static func percent(_ done: Int64, of total: Int64) -> Int {
        guard total > 0 else { return 100 }
        let capped = min(max(done, 0), total)
        let (scaled, overflowed) = capped.multipliedReportingOverflow(by: 100)
        return overflowed ? Int(Double(capped) / Double(total) * 100) : Int(scaled / total)
    }
}

// MARK: - Extraction Directories

/// A directory a ZIP batch extracts its archive into (TODO I05), made in an
/// "Archive Extraction" folder on the same disk as the library: the
/// free-space check then speaks for the disk the books go to, and copying
/// each book into its package clones it there instead of taking its space
/// twice. The batch removes it on every exit.
///
/// The folder is this Mac's own (`MachineLocalPaths.archiveExtraction`)
/// while the data directory is on its volume, the startup disk, which is
/// still the disk the books go to; a data directory in a cloud folder then
/// never uploads an archive being extracted. While the data directory is on
/// another volume, the folder is the data directory's own, as before
/// (`ImportScratchSpace`, FR02).
///
/// Its name is `extract-<process>-<UUID>`: recognizable, so the sweep at
/// startup removes only extraction directories, and naming the process that
/// made it, so the sweep leaves alone one that another running copy of
/// TextMouth on this Mac is still using. When the directory was made tells
/// that copy from a later process that took its identifier (#652).
final class ArchiveExtractionDirectory {
    /// The name of the folder extraction directories are made in.
    static let folderName = "Archive Extraction" // l10n: no (a folder's name on disk, which a sweep matches)
    /// What every extraction directory's name starts with.
    static let namePrefix = "extract-"

    /// The folder extraction directories are made in: this Mac's, or the
    /// data directory's when that is on another volume. A private home has
    /// its own, which goes with it.
    static var defaultParent: URL {
        ImportRun.home.localFolder(ImportScratchSpace.archiveExtractionFolder())
    }

    /// The extraction directory.
    let directory: URL
    /// Whether `remove()` has run.
    private var isRemoved = false

    /// The names of the extraction directories this process's imports are
    /// using, which the sweep leaves alone. Tests and other callers can
    /// import on other threads, so the set is locked.
    private static let inUse = NamesInUse()

    private init(directory: URL) {
        self.directory = directory
    }

    /// The directory's name.
    var name: String { directory.lastPathComponent }
    /// Where the archive being imported is extracted.
    var archiveDirectory: URL { directory.appendingPathComponent("archive", isDirectory: true) }
    /// Where archives found inside it are extracted, each in a folder of its own.
    var nestedDirectory: URL { directory.appendingPathComponent("nested", isDirectory: true) }

    /// Makes a new, empty extraction directory in `parent`, creating
    /// `parent` if needed and keeping it out of Time Machine backups, since
    /// what it holds lasts only as long as an import. The new name is
    /// marked in use before anything exists under it, so no sweep can take it.
    static func make(in parent: URL = defaultParent) throws -> ArchiveExtractionDirectory {
        try ImportScratchSpace.prepareFolder(parent)
        let made = ArchiveExtractionDirectory(
            directory: parent.appendingPathComponent("\(namePrefix)\(getpid())-\(UUID().uuidString)", isDirectory: true)
        )
        inUse.insert(made.name, at: made.directory)
        do {
            try FileManager.default.createDirectory(at: made.directory, withIntermediateDirectories: false)
        } catch {
            inUse.remove(made.name)
            throw error
        }
        return made
    }

    /// Makes one for the import under way. The listener's data directory has to be there for it; a private book needs
    /// nothing of it.
    static func makeForImport() throws -> ArchiveExtractionDirectory {
        if ImportRun.home == .shared { try TextMouthPaths.ensureDirectoryStructure() }
        return try make()
    }

    /// Removes the directory with everything extracted into it. Running it
    /// again does nothing.
    func remove() {
        guard !isRemoved else { return }
        isRemoved = true
        Self.removeDirectory(directory)
        Self.inUse.remove(name)
    }

    // MARK: Sweeping Leftovers

    /// Removes, at startup, the extraction directories that imports
    /// interrupted by a crash or a forced quit left (FR02): in this Mac's
    /// Archive Extraction folder, and in the data directory's own, where
    /// earlier versions extracted and where extraction still happens while
    /// the data directory is on another volume. The data directory's folder
    /// is listed with dataless files left in the cloud, and while this Mac's
    /// folder is the one in use it is removed once nothing is left in it, so
    /// later launches find nothing there to list.
    /// - Returns: How many directories were removed.
    @discardableResult
    static func removeLeftovers() -> Int {
        let inLibrary = ImportScratchSpace.inLibraryArchiveExtraction
        var removed = removeLeftovers(in: MachineLocalPaths.archiveExtraction)
        DatalessFiles.withoutDownloading {
            removed += removeLeftovers(in: inLibrary)
            if ImportScratchSpace.isOnThisMac() {
                // Removes the folder only when it is empty.
                _ = rmdir(inLibrary.path)
            }
        }
        return removed
    }

    /// Removes the extraction directories in `parent` that no import is
    /// using, as a crash or a forced quit leaves them: those whose process
    /// has ended, and this process's own that none of its imports is using
    /// (a process before it had the same identifier). Whether another
    /// process's directory is still its maker's follows the sandbox sweep's
    /// rule (`TextMouthRuntime.isFolderMakerRunning`): a running process
    /// with the identifier in its name made it only if that process started
    /// no later than an hour after the directory was made, so a later
    /// process that took the identifier keeps no leftover (#652). An
    /// interrupted extraction is never resumed, so each goes with everything
    /// inside it, and the removal is logged, naming the directory by its
    /// path inside this Mac's TextMouth folder or the data directory
    /// (`ImportScratchSpace.loggablePath`). A directory another running
    /// process made is left alone, as is anything not named as an
    /// extraction directory, and anything so named that is not a plain
    /// folder, such as a symbolic link, which could lead anywhere.
    /// - Parameter isMakerRunning: Whether the process that made a
    ///   directory named for a process identifier still runs, given when
    ///   the directory was made (nil when unknown); tests supply their own
    ///   answer.
    /// - Returns: How many directories were removed.
    @discardableResult
    static func removeLeftovers(
        in parent: URL,
        isMakerRunning: (_ process: Int32, _ directoryMade: Date?) -> Bool = TextMouthRuntime.isFolderMakerRunning
    ) -> Int {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
        let ownProcess = getpid()
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .creationDateKey]
        var removed = 0
        for name in names {
            guard let process = processIdentifier(inName: name) else { continue }
            let leftover = parent.appendingPathComponent(name, isDirectory: true)
            // Read before deciding anything: only a plain folder can go, and
            // when it was made tells whether another process made it.
            guard let values = try? leftover.resourceValues(forKeys: keys),
                  values.isDirectory == true, values.isSymbolicLink != true else { continue }
            // This process's own directory is abandoned once none of its
            // imports holds it; another's, once the process that made it ended.
            let isAbandoned = process == ownProcess
                ? !inUse.contains(name)
                : !isMakerRunning(process, values.creationDate)
            guard isAbandoned else { continue }
            if removeDirectory(leftover) {
                removed += 1
                DiagnosticLog.event(
                    .import,
                    "ARCHIVE_EXTRACTION_REMOVED: \(ImportScratchSpace.loggablePath(leftover)): left by an interrupted import"
                )
            }
        }
        return removed
    }

    /// The process identifier in `name` when it is an extraction directory's
    /// name: `extract-`, a positive process identifier in digits, a hyphen,
    /// and a UUID. Nil for any other name.
    static func processIdentifier(inName name: String) -> Int32? {
        guard name.hasPrefix(namePrefix) else { return nil }
        let rest = name.dropFirst(namePrefix.count)
        guard let hyphen = rest.firstIndex(of: "-") else { return nil }
        let digits = rest[..<hyphen]
        guard !digits.isEmpty, digits.allSatisfy({ ("0"..."9").contains($0) }),
              let process = Int32(digits), process > 0,
              UUID(uuidString: String(rest[rest.index(after: hyphen)...])) != nil else {
            return nil
        }
        return process
    }

    // MARK: Helpers

    /// Removes `directory` with everything inside it and reports whether it
    /// is gone. One that could not be removed is logged, by its path inside
    /// this Mac's TextMouth folder or the data directory, so the next sweep
    /// is not its only record.
    @discardableResult
    private static func removeDirectory(_ directory: URL) -> Bool {
        do {
            try FileManager.default.removeItem(at: directory)
            return true
        } catch {
            guard FileManager.default.fileExists(atPath: directory.path) else { return true }
            DiagnosticLog.event(
                .import,
                "ARCHIVE_EXTRACTION_LEFT: \(ImportScratchSpace.loggablePath(directory)): could not be removed: "
                    + error.localizedDescription
            )
            return false
        }
    }
}
