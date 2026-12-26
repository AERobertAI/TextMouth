import Foundation
import TextMouthBase

// MARK: - Deleting a Feed (FR14)

/// What became of a deleted feed's library folder (FR14).
enum FeedFolderFate: Equatable, Sendable {
    /// It was deleted, nothing else being in it: its path then.
    case deleted(path: String)
    /// It stays, holding a book of the library's own, a folder, or another
    /// feed's items: its path.
    case stays(path: String)
    /// Nothing else was in it, yet it could not be deleted: its path. Why is
    /// in the debug log; the folder stays, as an empty one of the library's.
    case notDeleted(path: String)
    /// It was gone already, as for a feed whose folder Feed Info never
    /// replaced.
    case none
}

/// What Delete Feed… did (FR14, `FeedCenter.deleteFeed(_:)`), for the
/// words the listener hears.
struct FeedDeleteOutcome: Equatable, Sendable {
    /// The feed's title.
    var title: String
    /// How many of the feed's downloads were deleted.
    var deletedDownloads: Int
    /// How many packages the feed kept for downloads removed earlier were
    /// deleted, with the places, bookmarks, and transcripts they held.
    var deletedKeptPlaces: Int
    /// What became of the feed's library folder.
    var folder: FeedFolderFate
}

/// Why Delete Feed… stopped short of deleting a feed (FR14). The feed
/// stays, with its record, its folder, and whatever was not deleted.
enum FeedDeleteError: Error, Equatable, Sendable {
    /// A download of the feed, titled as given, is in use as `use` says:
    /// open in a reader, which nothing may delete, or being transcribed or
    /// exported, whose transcript or export would be lost with it (feed
    /// follow-ups item 1); nothing was deleted.
    case downloadInUse(title: String, use: FeedBookUse)
    /// The library's indexes could not be written before any file went, so
    /// nothing was deleted.
    case indexNotWritten
    /// The downloads or kept packages named, each as "Title: why", could not
    /// be deleted, and stay with the feed; the others went.
    case filesStayed([String])
    /// The subscription's record still needs deletion. Retry is available
    /// through the same failure notice as for a failed subscription write.
    case recordStayed(String)
}

extension FeedCenter {
    /// Deletes the feed `feedID` entirely (FR14), as the listener asked on
    /// October 10, once asked first: "Yes, make sure its not duplicating
    /// another delete action or anything." Delete Feed… is the one command
    /// that deletes a feed; Unsubscribe keeps it (FR11, branch D).
    ///
    /// In an order whose every stopping point is safe, as the next launch
    /// finds it:
    ///
    /// 1. Its downloads stop for good: the one under way, those waiting to
    ///    start, and those put off, every part downloaded going with them,
    ///    and none of its items is asked for again
    ///    (`FeedDownloadManager.closeFeed(_:)`). Every import and every
    ///    removal by the engine's rules already on the import queue ends
    ///    first, so no file of the feed is written or removed while its
    ///    files go: an import of the feed's is discarded, and a removal
    ///    settles.
    /// 2. Its downloads and the packages it kept for downloads removed
    ///    earlier, with their places, bookmarks, and transcripts, go each as
    ///    Delete Episode deletes one, through the listener's own removal (the
    ///    Trash or for good, as the removal setting says): the rows leave the
    ///    library and its reading list, and the feed's index is written
    ///    without them, before any file goes
    ///    (`FeedLibraryHost.removeFeedFiles(of:keepingPackages:remove:)`). A
    ///    stop here leaves the feed with its record and the packages not yet
    ///    gone, which the next launch reads back as its downloads.
    /// 3. The feed's own folder in the data directory goes, with its index
    ///    and whatever interrupted work left hidden there, once no save can
    ///    write that index again (`FeedLibraryHost.forgetFeedIndex(of:)`).
    ///    A stop here leaves the feed with its record and no download.
    /// 4. Its record and this Mac's fetch details go last
    ///    (`FeedStore.remove(_:)`, `FeedFetchStates.remove(_:)`): a launch
    ///    that found the feed's folder with the record gone would return its
    ///    downloads to the library as books, so the record goes only once no
    ///    download is left to return. A folder that could not be removed in
    ///    step 3 holds none, and the launch that finds it deletes it,
    ///    returning nothing (`LibraryViewModel.returnDownloadsOfFeedsWithoutRecords`).
    /// 5. Its library folder goes when nothing else is in it
    ///    (`FeedLibraryHost.removeFolderOfDeletedFeed(_:)`); one holding a
    ///    book of the library's own, a folder, or another feed's items stays.
    ///
    /// An item the listener moved into the library (Move to Library…) is a
    /// book of the library's own, which stays.
    /// - Parameter fromSync: true for a deletion another device made (FR56),
    ///   which waits for a download open in a reader here, on the iPhone too,
    ///   where the listener's own deletion closes it
    ///   (`FeedLibraryHost.readyFeedBooksForDeletion(_:fromSync:)`). It also
    ///   skips step 5: that device chose the folder's fate by what it held
    ///   there, and the folder's own sync keys carry the choice, so this
    ///   device's reading, which may lack a book not arrived yet, never
    ///   removes a folder that device kept. The outcome then says `.none`.
    /// - Parameter stillAgreed: Whether what the question said still holds,
    ///   such as that the files go to the Trash. Asked after each wait here,
    ///   and tells the listener itself when it doesn't.
    /// - Returns: What deleting did, for the words the listener hears; nil
    ///   for a missing feed, a deletion under way, a sync waiting for work on
    ///   a download, or a listener who agreed to something else.
    /// - Throws: `FeedDeleteError`, the feed then staying with what was not
    ///   deleted.
    @discardableResult
    func deleteFeed(
        _ feedID: UUID, fromSync: Bool = false, stillAgreed: @MainActor () -> Bool = { true }
    ) async throws(FeedDeleteError) -> FeedDeleteOutcome? {
        guard store.record(of: feedID) != nil, let library, !downloads.isClosed(feedID) else { return nil }
        guard try mayDelete(feedID, in: library, fromSync: fromSync) else { return nil }

        // 1. The feed downloads nothing more, and nothing already in flight
        // is left to land.
        downloads.closeFeed(feedID)
        defer { downloads.reopenFeed(feedID) }
        await downloads.runBesideImports {}
        // A reader or conversion can start during the wait (B292).
        guard var feed = store.record(of: feedID)?.feed, let library = self.library,
              try mayDelete(feedID, in: library, fromSync: fromSync), stillAgreed() else { return nil }
        // The listener agreed that conversions stop, so one begun during the
        // wait stops too (B294); stopping takes time, so everything is looked
        // at again. A synced deletion stops nothing (`mayDelete`).
        if !fromSync, await library.stopConversions(of: Set(library.everyRow(ofFeed: feedID).map(\.id))) {
            guard let current = store.record(of: feedID)?.feed,
                  try mayDelete(feedID, in: library, fromSync: fromSync), stillAgreed() else { return nil }
            feed = current
        }

        // 2. Its downloads and kept packages, the index written first.
        let root = TextMouthPaths.root
        let removal: FeedFileRemovalOutcome
        do {
            removal = try library.removeFeedFiles(of: library.everyRow(ofFeed: feedID), keepingPackages: false) { removal in
                do {
                    // A package gone already counts as removed, as for
                    // every whole package (REV14 feeds 8).
                    try FeedItemPackage.removeWhole(removal.row, in: root, remove: environment.removeItem)
                } catch FeedItemPackageError.notAFeedPackage {
                    // A row naming no package of the feed's folder leaves
                    // nothing to remove here: whatever is left of it goes
                    // with that folder in step 3.
                }
            }
        } catch {
            DiagnosticLog.event(.feeds, "FEED_DELETE_PUT_OFF: \(feed.title): \(error.localizedDescription); nothing was deleted")
            throw .indexNotWritten
        }
        guard removal.failures.isEmpty else {
            let stayed = removal.failures.map { "\($0.row.title): \($0.error.localizedDescription)" }
            DiagnosticLog.event(
                .feeds,
                "FEED_DELETE_STOPPED: \(feed.title): \(CountWording.phrase(stayed.count, singular: "package", plural: "packages")) " // l10n: no (debug log text, which stays English)
                    + "could not be deleted, so the feed stays with \(stayed.count == 1 ? "it" : "them")"
            )
            throw .filesStayed(stayed)
        }

        // 3. Its own folder, once no save can make it anew.
        library.forgetFeedIndex(of: feedID)
        removeItemsFolder(of: feedID, root: root)

        // 4. Its record and fetch details, last.
        store.remove(feedID)
        await store.flush()
        if let problem = store.removalProblem(feedID) {
            throw .recordStayed(problem)
        }
        fetchStates.remove(feedID)
        rulePauses[feedID] = nil

        // 5. Its library folder, when nothing else is in it, unless the folder's fate is another device's.
        let folder = fromSync ? FeedFolderFate.none : await library.removeFolderOfDeletedFeed(feed.folderID)
        let outcome = FeedDeleteOutcome(
            title: feed.title,
            deletedDownloads: removal.removed.filter { !$0.wasOnShelf }.count,
            deletedKeptPlaces: removal.removed.filter(\.wasOnShelf).count,
            folder: folder
        )
        DiagnosticLog.event(.feeds, "FEED_DELETED: \(feed.title): \(Self.deletionNote(outcome))")
        return outcome
    }

    /// Keeps the usual refusal for a reader, transcription or export. Sync
    /// also waits for any work the automatic rules spare, without closing
    /// readers or stopping conversions. A nil deletion with a record still
    /// present leaves the feed pending in `applySync` (B292).
    private func mayDelete(_ feedID: UUID, in library: FeedLibraryHost, fromSync: Bool) throws(FeedDeleteError) -> Bool {
        let books = library.everyRow(ofFeed: feedID)
        if let inUse = library.readyFeedBooksForDeletion(books, fromSync: fromSync) {
            DiagnosticLog.event(.feeds, "FEED_DELETE_REFUSED: \(inUse.title): it \(inUse.use.logName); nothing was deleted")
            throw .downloadInUse(title: inUse.title, use: inUse.use)
        }
        return !fromSync || library.feedBooksInUse.isDisjoint(with: books.lazy.map(\.id))
    }

    /// Removes the feed `feedID`'s own folder in the data directory at
    /// `root`, its index and whatever interrupted work left hidden there,
    /// through the listener's own removal, as its packages went. A folder
    /// that cannot be removed stays, logged, for the next launch, which
    /// finds it without the feed's record and deletes it; it holds no
    /// package by then, so nothing returns to the library.
    private func removeItemsFolder(of feedID: UUID, root: URL) {
        let folder = FeedPaths.itemsFolder(of: feedID, in: root)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        do {
            try environment.removeItem(folder)
        } catch {
            DiagnosticLog.event(
                .feeds,
                "FEED_DELETE_FOLDER_LEFT: \(feedID.uuidString.prefix(8)): \(error.localizedDescription); "
                    + "the next launch deletes it, as a folder without its feed's record"
            )
        }
    }

    /// What deleting a feed did, as its debug log line says it.
    private static func deletionNote(_ outcome: FeedDeleteOutcome) -> String {
        let downloads = CountWording.phrase(outcome.deletedDownloads, singular: "download", plural: "downloads") // l10n: no (debug log text, which stays English)
        let kept = CountWording.phrase(outcome.deletedKeptPlaces, singular: "package", plural: "packages") // l10n: no (debug log text, which stays English)
        let folder: String
        switch outcome.folder {
        case .deleted: folder = "its library folder deleted" // l10n: no (debug log text, which stays English)
        case .stays: folder = "its library folder stays, holding more" // l10n: no (debug log text, which stays English)
        case .notDeleted: folder = "its library folder could not be deleted" // l10n: no (debug log text, which stays English)
        case .none: folder = "it had no library folder" // l10n: no (debug log text, which stays English)
        }
        return "\(downloads) and \(kept) kept for removed downloads deleted; \(folder)" // l10n: no (debug log text, which stays English)
    }
}
