import Foundation
import TextMouthBase
import TextMouthParsers

/// Applies the original policy (`AudioOriginalPolicy`) to the audiobooks in
/// the library (FR04): each original whose time is up is deleted from its
/// book's package, and the book's edit history says it is gone, so its edits
/// start from the book's audio as last rendered from then on. The library
/// runs it at launch, after each edit is rendered, and after a book's own
/// policy changes, off the main thread, as storage work
/// (`StorageWork.audioEditing`), so it never runs across a data-directory
/// move.
///
/// An original is deleted only when nothing can still need it:
///
/// - its book's policy says its time is up (`AudioOriginalPolicy.isDue`);
/// - the book's audio holds exactly the applied edits, so no undone edit and
///   no edit not yet rendered needs the original to be made
///   (`AudioEditList.canForgetOriginal`), and is here, the very file the
///   history means (B260);
/// - the book is not open in a reader, and its audio is not being edited or
///   rendered (`AudioEditActivity`), checked under the history store's lock,
///   which a render takes only after its use has begun.
///
/// It never downloads anything. An original is a file of its package, so in
/// a library kept in the cloud it syncs like the rest of the package; a
/// package whose history is only in the cloud is left for a later sweep, on
/// this Mac or another, where the history is downloaded. Deleting an
/// original reads none of it, so one only in the cloud is deleted all the
/// same once its history says its time is up. A history this version cannot
/// read, damaged or from a later version, is left alone: no original is
/// deleted on a guess.
///
/// It also deletes what an edit left half-written when TextMouth was stopped
/// (B175, `AudioEditBookRender.removeLeftovers`), once the book is not in use,
/// and names the saves that were stopped before the book's record was written
/// (`Result.stoppedSaves`), for the library to finish at launch.
enum AudioOriginalSweep {
    /// How long ago a half-written file was last written before it goes. Another copy of TextMouth, here or on a Mac that
    /// shares the library, may still be writing it, and nothing tells this one so: a folder that a drive mirrors looks like
    /// any other. An edit writes all the time, so an hour is a guess on the safe side.
    static let leftoverAge: TimeInterval = 60 * 60

    /// What one sweep did.
    struct Result: Equatable, Sendable {
        /// Originals deleted.
        var removed = 0
        /// Packages left alone because their history is only in the cloud.
        var leftInCloud = 0
        /// Originals due but kept because their book is in use.
        var inUse = 0
        /// Originals whose deletion, or whose history's update, failed;
        /// tried again by the next sweep.
        var failed = 0
        /// Half-written files of stopped edits deleted.
        var leftovers = 0
        /// The saves that need only their books' records to be finished, of
        /// books not in use.
        var stoppedSaves: [StoppedSave] = []

        /// Adds what another sweep did.
        mutating func add(_ other: Result) {
            removed += other.removed
            leftInCloud += other.leftInCloud
            inUse += other.inUse
            failed += other.failed
            leftovers += other.leftovers
            stoppedSaves += other.stoppedSaves
        }
    }

    /// A save of edited audio that TextMouth's end cut short once the audio
    /// was in place (B260): the book's record still describes the audio
    /// before it.
    struct StoppedSave: Equatable, Sendable {
        /// The book.
        let bookID: UUID
        /// The audio file saved, by its path inside the package.
        let audioFile: String
        /// The way of the book's places to that audio, when the save knew it.
        let route: AudioEditorTimeMap.Route?
    }

    /// One book's package, as a sweep looks at it.
    struct Package: Equatable, Sendable {
        /// The book's identity, by which `isInUse` knows it.
        let bookID: UUID
        /// The package.
        let url: URL
        /// The book's file, by its path inside the package: a recording's
        /// take is the original of this file.
        let bookFile: String
    }

    /// Sweeps the packages `packages` at `now`, under the global policy
    /// `global`, leaving alone every book `isInUse` says is in use. Logs what
    /// it did, when it did anything. The history is read through `reader`
    /// and a recording's origin record through `loadOrigin`, which leave
    /// files only in the cloud there; tests pass readers of their own, since
    /// only a sync service makes such files.
    static func sweep(
        packages: [Package],
        global: AudioOriginalPolicy,
        now: Date,
        isInUse: (UUID) -> Bool = { _ in false },
        reader: SavedFile.Reader = SavedFile.readWithoutDownloading,
        loadOrigin: (URL) throws -> BookOrigin? = BookOrigin.load(fromPackage:)
    ) -> Result {
        var result = Result()
        for package in packages {
            // Asked here too, whether or not the sync is on: a launch sweeps
            // before it is, and a recording's origin record, older than the
            // history on its way, would give up the original.
            guard !AudioEditHistoryStore.isStillToBeFetched(in: package.url) else {
                result.leftInCloud += 1
                continue
            }
            do {
                let swept = try AudioEditHistoryStore.update(
                    package: package.url,
                    bookFile: package.bookFile,
                    using: reader,
                    loadOrigin: loadOrigin
                ) { history in
                    var swept = sweep(&history, of: package, global: global, now: now, isInUse: isInUse)
                    if !isInUse(package.bookID) {
                        swept.leftovers = AudioEditBookRender.removeLeftovers(
                            beside: history.files.map(\.audioFile), inPackage: package.url,
                            writtenBefore: now.addingTimeInterval(-leftoverAge)
                        )
                        swept.stoppedSaves = stoppedSaves(in: history, of: package)
                    }
                    return swept
                }
                result.add(swept)
            } catch AudioEditError.historyInCloud {
                result.leftInCloud += 1
            } catch AudioEditError.historyFromNewerVersion, AudioEditError.historyUnusable, AudioEditError.missingAudio {
                // Left alone: the history says nothing this version can trust
                // about which originals the book still needs, or the package
                // is gone, and its originals with it.
                continue
            } catch {
                result.failed += 1
                logFailure(error, in: package)
            }
        }
        if result.removed > 0 || result.leftInCloud > 0 || result.leftovers > 0 {
            DiagnosticLog.event(
                .storage,
                "AUDIO_ORIGINALS_SWEPT: removed \(result.removed) original(s) and \(result.leftovers) half-written file(s) of stopped edits; "
                    + "\(result.inUse) kept while their book is in use; "
                    + "\(result.leftInCloud) package(s) whose history is only in the cloud left for later"
            )
        }
        return result
    }

    /// Deletes from `history`, the history of `package`, each original whose
    /// time is up and that nothing can still need, as the type describes, and
    /// says what it did.
    private static func sweep(
        _ history: inout AudioEditHistory,
        of package: Package,
        global: AudioOriginalPolicy,
        now: Date,
        isInUse: (UUID) -> Bool
    ) -> Result {
        let policy = history.effectivePolicy(global: global)
        var result = Result()
        // A saved edit can still be undone in a copy kept by Start Over.
        // Read those copies once, only when an original is due.
        lazy var references = try? AudioEditSetAside.References(in: package.url)
        lazy var waiting = AudioEditSetAside.isArriving(package.url)
        // A shared original may still be the base of another track.
        lazy var uses = Dictionary(history.files.compactMap { $0.original.map { ($0.file.lowercased(), 1) } }, uniquingKeysWith: +)
        for list in history.files {
            guard let original = list.original,
                  policy.isDue(lastEdited: original.lastEditedAt, now: now),
                  list.canForgetOriginal,
                  uses[original.file.lowercased()] == 1,
                  references?.keptNeeds(original.file) == false else { continue }
            // A history still in transit can't yet name its original here.
            if waiting {
                result.leftInCloud = 1
                break
            }
            guard !isInUse(package.bookID) else {
                result.inUse += 1
                continue
            }
            // Without its audio the original is all there is of the book, and
            // another file in its place, as when a sync has brought the
            // history alone, may hold none of the edits. A later sweep looks
            // again.
            guard let found = AudioEditPackage.knownChecksum(of: list.audioFile, in: package.url), list.continues(from: found),
                  references?.stillCurrent(in: package.url) == true, !AudioEditSetAside.isArriving(package.url) else { continue }
            do {
                try removeOriginal(original, from: package)
                var swept = list
                swept.forgetOriginal(at: now)
                history.setList(swept)
                result.removed += 1
            } catch {
                result.failed += 1
                logFailure(error, in: package)
            }
        }
        return result
    }

    /// The saves in `history`, the history of `package`, that need only the
    /// book's record. A book of one file is asked for by the name its record
    /// gives: while that is the old name, the edits wait to be saved again. A
    /// track is asked for by its new name, which its folder's manifest then
    /// takes over. The file must be the very one the save wrote: with another
    /// in its place, as when a sync has brought the history alone, finishing
    /// would render the edits, which nobody has asked for.
    private static func stoppedSaves(in history: AudioEditHistory, of package: Package) -> [StoppedSave] {
        history.files.compactMap { stored in
            guard let save = stored.unfinishedSave else { return nil }
            let isTrack = save.after.path.hasPrefix(package.bookFile + "/")
            guard let list = history.list(for: isTrack ? save.after.path : package.bookFile), list.needsOnlyItsRecord,
                  let found = AudioEditPackage.checksum(of: list.audioFile, in: package.url), list.continues(from: found) else { return nil }
            return StoppedSave(bookID: package.bookID, audioFile: list.audioFile, route: list.unfinishedSave?.move?.route)
        }
    }

    /// Deletes `original`'s file from the package at `package`, when it is
    /// there. A path that would reach outside the package is refused, however
    /// the history was edited.
    private static func removeOriginal(_ original: AudioOriginal, from package: Package) throws {
        guard AudioEditPackage.isOriginal(original.file),
              !PackageFileNames.isSource(PackageFileNames.topLevelName(original.file), of: package.bookFile),
              let url = AudioEditPackage.url(of: original.file, in: package.url),
              AudioEditPackage.path(of: url, in: package.url) == original.file, !FileImportService.isSymbolicLink(url) else {
            throw AudioEditError.fileOutsidePackage
        }
        // Never remove a directory tree. An already missing file still
        // needs to be struck from the history and the sync pointer.
        if unlink(url.path) != 0, errno != ENOENT { throw POSIXError(errno: errno) }
        StoreFetch.noteDeleted([original.file], in: package.url)
    }

    /// Logs that an original in `package` could not be deleted, or its
    /// history not updated, because of `error`, named by its domain and code:
    /// its own words can name the package's folder by its full path.
    private static func logFailure(_ error: Error, in package: Package) {
        let failure = error as NSError
        DiagnosticLog.event(
            .storage,
            "AUDIO_ORIGINAL_REMOVAL_FAILED: \(package.url.lastPathComponent): error \(failure.code) in \(failure.domain)"
        )
    }
}
