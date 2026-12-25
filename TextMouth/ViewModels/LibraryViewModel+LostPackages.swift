import Darwin
import Foundation
import TextMouthBase

// LibraryViewModel+LostPackages.swift: a synced book whose whole package is gone from this device gets its placeholder
// again (B173). It then says In Cloud, and opening it or Download Now brings it back. Without a package a book has no
// pointer to the sync folder, so it could be neither opened nor downloaded: after its deletion in Finder, and on an
// iPhone restored from a backup, which holds no downloads (`StoreFetch.excludeFromBackup`).
//
// The moment is what can go wrong. A package that is only on its way somewhere is not lost: a placeholder at its old
// place could make a second book at the next launch, and one for a book just deleted would bring the book back. So the
// placeholders are made aside, off the main actor (`LostPackages.stage`). Each takes its place in one step with a last
// look at everything (`putBackLostPackages`), on the main actor, where the library begins and ends its moves,
// replacements, and removals.
//
// A library in a cloud folder is never synced (R6), so nothing here is only in a cloud.

/// A placeholder made aside for a book whose package is lost, until it takes the package's place.
struct ReturningPackage: Sendable {
    /// The library's row as the placeholder's record holds it.
    let book: Book
    /// What the sync folder holds of the book.
    let content: SyncContent
    /// The placeholder, whole, in the staging folder.
    let staged: URL
    /// Where the book's package was missed.
    let place: URL
}

// MARK: - Finding Them

/// Finds the lost packages, and makes and places their placeholders. It touches files alone.
enum LostPackages {
    /// What may be left of a lost package: the book's record, and the file in which Finder keeps the folder's view, which
    /// can stay behind or come back when all else in the folder is deleted.
    private static let leftovers: Set<String> = [TextMouthPaths.bookInfoFileName, ".DS_Store"]

    /// How many books come back in one step on the main thread, which each holds for about 0.7 ms (measured on a Mac).
    static let atOnce = 500

    /// Makes the placeholder of each of `books` whose package is lost and whose files the sync folder holds, in
    /// `staging`. Runs off the main actor. Left as they are:
    /// - a book without a content: one never backed up, or removed on another device;
    /// - a feed's item, whose feed brings it back, and a book its web address brings (`Book.staysOffSyncBackup`);
    /// - a book whose package was moved elsewhere in the library, which the next launch follows
    ///   (`FileImportService.adoptOrphanedTMBPackages`);
    /// - a book on its way to the iPhone's Recently Deleted.
    ///
    /// While a folder of the library or Recently Deleted can't be read, nothing is made at all: what is missing may be
    /// there. The next sync looks again.
    /// - Parameters:
    ///   - contents: The files of the synced books that no device removed (`SyncEngine.contentsOfBooksNotRemoved`).
    ///   - storeID: The sync folder's store, which the pointers name.
    ///   - staging: A folder for this pass alone, which goes again if a placeholder can't be made.
    ///   - removals: The iPhone's Recently Deleted; nil on the Mac.
    static func stage(
        _ books: [Book], contents: [UUID: SyncContent], storeID: UUID, libraryDirectory: URL, staging: URL, removals: RecentlyDeleted?
    ) -> [ReturningPackage] {
        var lost = books.filter { book in
            contents[book.id] != nil && !book.isFeedItem && !book.staysOffSyncBackup && FileImportService.namesManagedPackage(book)
                && isLost(SyncPlaceholder.packageDirectory(of: book, in: libraryDirectory), in: libraryDirectory)
        }
        guard !lost.isEmpty else { return [] }
        do {
            let found = try elsewhere(Set(lost.map(\.tmbDirectoryName)), in: libraryDirectory, removals: removals)
            lost.removeAll { found.contains($0.tmbDirectoryName) }
            return try lost.compactMap { book in
                guard let content = contents[book.id] else { return nil }
                let place = SyncPlaceholder.packageDirectory(of: book, in: libraryDirectory)
                let row = book.neverRead(at: place, holding: content, among: books)
                let staged = staging.appendingPathComponent(book.id.uuidString, isDirectory: true)
                try SyncPlaceholder.write(row, holding: content, storeID: storeID, at: staged)
                return ReturningPackage(book: row, content: content, staged: staged, place: place)
            }
        } catch {
            // On a full disk, what was made so far would stay there until the next launch, once more after each sync.
            try? FileManager.default.removeItem(at: staging)
            DiagnosticLog.event(.storage, "SYNC_RUN: \(lost.count) books without their packages wait for the next sync (\(type(of: error)))") // l10n: no (debug log text)
            return []
        }
    }

    /// Whether nothing of a book is left at `package`, while the library's folder is there: the package is certainly
    /// gone, or a folder is left with the book's record at most. Recovering a lost book from Recently Deleted leaves
    /// such a folder, and the restore of an iPhone may.
    static func isLost(_ package: URL, in libraryDirectory: URL) -> Bool {
        // One look answers for nearly every book: its pointer is there.
        guard !MaintenanceFileAccess.hasItem(at: package.appendingPathComponent(StorePointer.fileName)) else { return false }
        let access = MaintenanceFileAccess.live
        return access.presence(of: libraryDirectory) == .present && (access.isGone(package) || holdsRecordAtMost(package))
    }

    /// Moves the placeholder of `package`, which is lost, into its place. Nothing else is ever replaced: over anything
    /// that came there meanwhile the move fails.
    /// - Returns: Whether the placeholder is in its place.
    static func putBack(_ package: ReturningPackage) -> Bool {
        let files = FileManager.default
        // The library's folder that held the package may have been deleted with it.
        try? files.createDirectory(at: package.place.deletingLastPathComponent(), withIntermediateDirectories: true)
        // What is left there gives way, and then its folder, which rmdir(2) removes only while it is empty.
        for name in leftovers { try? files.removeItem(at: package.place.appendingPathComponent(name)) }
        rmdir(package.place.path)
        return (try? files.moveItem(at: package.staged, to: package.place)) != nil
    }

    /// Whether `folder` is a folder, no link to one, that holds nothing but a book's record at most, hidden files
    /// included, but for Finder's own (`leftovers`).
    private static func holdsRecordAtMost(_ folder: URL) -> Bool {
        guard !FileImportService.isSymbolicLink(folder),
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return false }
        return names.allSatisfy(leftovers.contains)
    }

    /// Which of `names`, packages missed at their places, aren't lost: they are in another folder of the library, or on
    /// their way to the iPhone's Recently Deleted.
    /// - Throws: Why the library's folders or Recently Deleted can't be read: what is missing may be there.
    static func elsewhere(_ names: Set<String>, in libraryDirectory: URL, removals: RecentlyDeleted?) throws -> Set<String> {
        try packages(named: names, in: libraryDirectory).union(removals?.packagesBeingRemoved() ?? [])
    }

    /// Which of `names` name a package that holds more than a record, anywhere in the library at `libraryDirectory`.
    /// - Throws: Why a folder of the library can't be listed, the library's own included.
    private static func packages(named names: Set<String>, in libraryDirectory: URL) throws -> Set<String> {
        var failure: (any Error)?
        // The walk follows no link, but the library's own folder may be one.
        let walk = FileManager.default.enumerator(
            at: libraryDirectory.resolvingSymlinksInPath(), includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles
        ) { _, error in
            failure = error
            return false
        }
        guard let walk else { throw CocoaError(.fileReadUnknown) }
        var found: Set<String> = []
        for case let url as URL in walk where FileImportService.isManagedPackageName(url.lastPathComponent) {
            // Skipping the contents of a file by such a name would skip the folder listed after it.
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            walk.skipDescendants()
            if names.contains(url.lastPathComponent), !holdsRecordAtMost(url) { found.insert(url.lastPathComponent) }
        }
        if let failure { throw failure }
        return found
    }
}

private extension Book {
    /// This row as that of a book in the cloud whose text was never read on this device: its files are `content`'s, and
    /// what a reading records went with the package. The first reading then takes the text edited on any device, this one
    /// included, as it does for a book that another device added (`EditedTextTravel`); a row that kept its edit could
    /// have that reading drop the edit everywhere. The place, the bookmarks, and the choices stay. The row names its file
    /// in `package`: a restored iPhone keeps the app's folder elsewhere than the one its rows were saved on, and launch
    /// names the file anew only for a book whose package is there.
    /// - Parameter books: The library's books: another one may have the content's checksum.
    func neverRead(at package: URL, holding content: SyncContent, among books: [Book]) -> Book {
        var row = self
        row.nameFile(in: package)
        let checksumIsFree = md5Hash == content.md5Hash || !books.contains { $0.id != id && $0.md5Hash == content.md5Hash }
        row.takeFiles(of: content, checksumIsFree: checksumIsFree)
        row.contentAnalysisFields = ContentAnalysisFields(
            totalWordCount: row.totalWordCount, totalCharacterCount: totalCharacterCount, audioDuration: row.audioDuration,
            contentIndexVersion: nil, cacheFormatVersion: nil
        )
        return row
    }
}

// MARK: - Putting Them Back

extension LibraryViewModel {
    /// Gives each synced book whose package is lost its placeholder again, during a sync (`SyncLibraryHost`).
    func returnLostPackages(of contents: [UUID: SyncContent], storeID: UUID, staging: URL, deletedInFinder: Bool) async {
        guard maySyncNow else { return }
        let books = library.books, libraryDirectory = TextMouthPaths.libraryDir, removals = recentlyDeleted?.store
        // A folder of its own: a backup under way stages its files beside it.
        let folder = staging.appendingPathComponent("Returning-\(UUID().uuidString)", isDirectory: true) // l10n: no (a folder's name on disk)
        let packages = await OffMainWork.run {
            LostPackages.stage(
                books, contents: contents, storeID: storeID, libraryDirectory: libraryDirectory, staging: folder, removals: removals
            )
        }
        guard !packages.isEmpty else { return }
        // Thousands may be missing after a restore, and VoiceOver waits while the main thread is held. So whatever waits for
        // it gets a turn between two steps, each of which looks at everything again.
        for done in stride(from: 0, to: packages.count, by: LostPackages.atOnce) {
            putBackLostPackages(Array(packages.dropFirst(done).prefix(LostPackages.atOnce)), in: libraryDirectory, deletedInFinder: deletedInFinder)
            await Task.yield()
        }
        await OffMainWork.run { try? FileManager.default.removeItem(at: folder) }
    }

    /// Puts `packages` in their places and tells the library, in one step on the main actor. A book gets its placeholder
    /// only while it is still listed at the place where its package was missed, and nothing is moving, replacing, or
    /// writing that package. None gets one while an import runs, or once sync is off, or the library is elsewhere,
    /// moving, or away.
    /// - Parameter deletedInFinder: Whether the packages were deleted by hand. Such a book stays in the cloud until it is
    ///   opened or downloaded, as after Remove Download, whatever this device downloads by itself.
    func putBackLostPackages(_ packages: [ReturningPackage], in libraryDirectory: URL, deletedInFinder: Bool) {
        guard SyncActivity.isOn, mayReturnPackages(in: libraryDirectory) else { return }
        let waiting = Dictionary(packages.map { ($0.book.id, $0) }, uniquingKeysWith: { first, _ in first })
        // A reading that ended just now reaches its row up to half a second later: after the change below it would say
        // again that the book was read here.
        analysisSummaries.flush()
        var books = library.books
        var returned: [UUID] = [], changedSince: [Book] = []
        for index in books.indices {
            let row = books[index]
            guard let package = waiting[row.id], isPackageLeftAlone(of: row, at: package.place, in: libraryDirectory),
                  LostPackages.isLost(package.place, in: libraryDirectory)
            else { continue }
            // A write that still waits holds the reading that went with the package.
            LibraryPersistenceService.forgetDeletedBook(row)
            guard LostPackages.putBack(package) else { continue }
            books[index] = row.neverRead(at: package.place, holding: package.content, among: library.books)
            returned.append(row.id)
            if books[index] != package.book { changedSince.append(books[index]) }
        }
        DiagnosticLog.event(.storage, "SYNC_RUN: \(returned.count) of \(packages.count) books without their packages are in the cloud again") // l10n: no (debug log text)
        guard !returned.isEmpty else { return }
        // One change of the list and one save, however many came back. It is on disk at once: were a row still to record its
        // reading after a stop, the first reading after the download would drop a text edited here. Only a row that changed
        // while its placeholder was made has its record written again.
        library.books = books
        LibraryPersistenceService.saveAndWait(library)
        for book in changedSince { LibraryPersistenceService.saveBookInfo(for: book) }
        Self.recordInCloud(returned)
        if deletedInFinder { cloudCommands.leaveInCloud(returned.map { (id: $0, arrived: Date()) }) }
        bookUpdates.packagesCameBack(returned)
    }

    /// Whether a lost package may be made anew now in the library at `libraryDirectory`: not while an import runs, nor
    /// once the library is elsewhere, moving, or away.
    func mayReturnPackages(in libraryDirectory: URL) -> Bool {
        maySyncNow && TextMouthPaths.libraryDir == libraryDirectory && !StorageBoundary.shared.isUnderWay(.importing)
    }

    /// Whether the package of `row` still belongs at `place`, and nothing is moving, replacing, or writing it.
    func isPackageLeftAlone(of row: Book, at place: URL, in libraryDirectory: URL) -> Bool {
        SyncPlaceholder.packageDirectory(of: row, in: libraryDirectory) == place && !booksBeingReadAgain.contains(row.id)
            && !bookUpdates.isPackageMoving(row.id) && !isPackageBeingWritten(row.id)
    }
}
