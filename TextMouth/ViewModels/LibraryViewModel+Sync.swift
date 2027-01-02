import Combine
import Foundation
import TextMouthBase
import TextMouthParsers

// LibraryViewModel+Sync.swift: the library's side of syncing it between
// devices (FR43, sections 6 and 9 of the build plan). `LibraryViewModel` is
// the `SyncLibraryHost`: the sync engine hands it a merge, and it changes the
// rows, adds placeholders for the books another device has, removes the books
// a person removed elsewhere, and moves packages through
// `performLibraryTransition`. It shares the iPhone, which makes the same model.

// MARK: - What a Merge Tells the Readers

/// The reading state a sync merge gave a book, which its open readers weigh
/// (`ReaderViewModel.takeSyncedReadingState(_:)`).
struct SyncedReadingState {
    /// The book.
    let bookID: UUID
    /// Its place, bookmarks, and settings as the merge made them.
    let state: Book.ReadingState
    /// The other device's name, for what is said: "iPhone".
    let device: String
}

// MARK: - The Merge of Rows

/// What a merge does to the library's rows, worked out field by field from the
/// library as it was when the merge was made (`start`), the merge's own
/// (`application.library`), and the library now (`current`), which can differ:
/// a reader saves its place, a person edits a book, a rename lands, while the
/// placeholders of new books are written off the main thread.
///
/// A field the merge changed is set in the row only when the row's is still
/// what it was at `start`, or is already the merge's; a field the person
/// changed meanwhile keeps their value. A row with any such field is `stale`:
/// its keys are not reported applied, and the next sync offers them again.
/// Fields are independent, so a row left alone in one field still follows a
/// folder's rename or a place saved elsewhere.
struct SyncRowMerge: Equatable {
    /// The library with the merge's fields, folders, list, and new books in.
    var library: Library
    /// The books whose rows the merge changed.
    var changedBookIDs: Set<UUID> = []
    /// The books with a field changed meanwhile, which the merge left alone.
    var staleBookIDs: Set<UUID> = []
    /// The keys under which such a book, if it is an episode, holds something else than the merge has. They alone wait: a
    /// bookmark that landed beside them could not be removed before the next sync if the baseline didn't know it (FR56).
    var staleEpisodeKeys: [UUID: Set<SyncKey>] = [:]
    /// The new books that joined the library.
    var addedBookIDs: Set<UUID> = []
    /// The new books the library refused, for a hash a book of this device has.
    var refusedBookIDs: Set<UUID> = []
    /// Whether the merge's folders are in the library.
    var foldersApplied = false
    /// Whether the folders or the reading list changed meanwhile, leaving them alone.
    var foldersAreStale = false
    var readingListIsStale = false

    /// Works the merge out, purely: no file is touched.
    /// - Parameters:
    ///   - application: The merge, made from `start`.
    ///   - start: The library the merge was made from.
    ///   - current: The library now.
    ///   - added: The new books, with their placeholders made.
    static func make(
        applying application: SyncApplication, start: Library, current: Library, added: [Book]
    ) -> SyncRowMerge {
        var result = SyncRowMerge(library: current)
        let folderPaths = Set(current.folders.map(\.fullPath))
        let startRows = Dictionary([start.books, start.feedShelf.rows].joined().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var changes: [UUID: Book] = [:]
        for row in [application.library.books, application.library.feedShelf.rows].joined() where row != startRows[row.id] {
            if startRows[row.id] != nil { changes[row.id] = row }
        }
        // A download can move to or from the shelf while a merge is being made.
        // A book moved to the library has lost its link and is no longer this episode.
        func updated(_ current: Book) -> Book? {
            guard let merged = changes.removeValue(forKey: current.id), let startRow = startRows[current.id] else { return nil }
            guard current.feedLink == startRow.feedLink else { result.staleBookIDs.insert(current.id); return nil }
            // Protecting a book replaces its file. A merge prepared for
            // the plain edition may still carry private details, even
            // ones this row never held. Retry against the protected file.
            if current.md5Hash != startRow.md5Hash, current.isProtectedForDisplay {
                result.staleBookIDs.insert(current.id)
                return nil
            }
            var row = current
            let outcome = mergeFields(from: startRow, merged: merged, into: &row, folderPaths: folderPaths)
            if outcome.stale {
                result.staleBookIDs.insert(merged.id)
                result.staleEpisodeKeys[merged.id] = row.feedLink.map { episodeKeys(of: $0, thatDifferIn: row, and: merged) }
            }
            guard outcome.changed else { return nil }
            result.changedBookIDs.insert(merged.id)
            return row
        }
        for (index, book) in current.books.enumerated() where changes[book.id] != nil {
            if let row = updated(book) { result.library.books[index] = row }
        }
        if !changes.isEmpty && !application.feeds.rows.isEmpty {
            var shelf = current.feedShelf
            shelf.changeRows { row in
                if let replacement = updated(row) { row = replacement }
            }
            result.library.feedShelf = shelf
            result.staleBookIDs.formUnion(changes.values.filter(\.isFeedItem).map(\.id))
        }
        // The folders and the list: the merge's when the library's are as they
        // were, or already the merge's; a person's change meanwhile stands.
        if application.library.folders != start.folders {
            if current.folders == start.folders {
                result.library.folders = application.library.folders
                result.foldersApplied = true
            } else if current.folders == application.library.folders {
                result.foldersApplied = true
            } else {
                result.foldersAreStale = true
            }
        }
        if application.library.readingList != start.readingList {
            if current.readingList == start.readingList {
                result.library.readingList = application.library.readingList
            } else if current.readingList != application.library.readingList {
                result.readingListIsStale = true
            }
        }
        for book in added {
            let before = result.library.books.count
            result.library.addBook(book)
            if result.library.books.count > before {
                result.addedBookIDs.insert(book.id)
            } else {
                result.refusedBookIDs.insert(book.id)
            }
        }
        return result
    }

    /// Sets into `row` each field `merged` changed from `start`, when `row`'s
    /// is still `start`'s (or already the merge's). Returns whether any field
    /// was set, and whether any was left alone because it changed meanwhile.
    private static func mergeFields(from start: Book, merged: Book, into row: inout Book, folderPaths: Set<String>) -> (changed: Bool, stale: Bool) {
        var changed = false, stale = false
        // Applying a joined credit can retire its old list. Compare against
        // the row before this merge, so that isn't mistaken for a local edit.
        let current = row
        // One field, by how it is read from a row and written to one. Where it is metadata (`detail`), the note that a
        // person typed it comes with it, to a row that had the same value already too: only the note keeps a later
        // reading of the file from writing over it.
        func merge(_ value: (Book) -> JSONValue?, set: (JSONValue, inout Book) -> Bool, detail: Book.MetadataField?) {
            guard let before = value(start), let after = value(merged) else { return }
            if after != before, value(row) != after {
                guard value(current) == before, set(after, &row) else {
                    stale = true
                    return
                }
                changed = true
            }
            if let detail, value(row) == after, merged.fieldsEditedByHand.contains(detail), !row.fieldsEditedByHand.contains(detail) {
                row.markEditedByHand([detail])
                changed = true
            }
        }
        for field in SyncBookValues.rowFields {
            merge({ SyncBookValues.value(of: field, in: $0) }, set: { SyncBookValues.set(field, to: $0, in: &$1) },
                  detail: SyncBookValues.metadataField(of: field))
        }
        for shared in BookSharedValues.rowValues {
            // While a list was on its way, a person could type the primary
            // author on a row that had no list. The list alone then looks
            // unchanged. Leave that new credit intact and retry the merge
            // against it, even if the person typed the same name (B395).
            if shared.detail == .author, row.handEdits?.contains(.author) == true,
               row.author != merged.author || merged.handEdits?.contains(.author) != true,
               let incoming = shared.value(merged), incoming != shared.clearedDetail,
               incoming != shared.value(start), incoming != shared.value(row) {
                stale = true
                continue
            }
            merge({ shared.value($0) ?? .null }, set: shared.set, detail: shared.detail)
        }
        // The folder, so a rename that moved the merged row still moves this one.
        if merged.folderPath != start.folderPath, row.folderPath != merged.folderPath {
            if row.folderPath == start.folderPath, merged.folderPath.isEmpty || folderPaths.contains(merged.folderPath) {
                row.folderPath = merged.folderPath
                changed = true
            } else {
                stale = true
            }
        }
        // The bookmarks, one by one: the merge's additions, removals, and
        // changes, each only where this row's bookmark is as it was.
        if merged.bookmarks != start.bookmarks {
            var bookmarks = row.bookmarks
            let startByID = start.bookmarks.firstByID
            let mergedByID = merged.bookmarks.firstByID
            for (id, mark) in mergedByID where startByID[id] != mark {
                if let place = bookmarks.firstIndex(where: { $0.id == id }) {
                    if bookmarks[place] == startByID[id] { bookmarks[place] = mark } else if bookmarks[place] != mark { stale = true }
                } else if startByID[id] == nil {
                    bookmarks.append(mark)
                }
            }
            for (id, mark) in startByID where mergedByID[id] == nil {
                if let place = bookmarks.firstIndex(where: { $0.id == id }) {
                    if bookmarks[place] == mark { bookmarks.remove(at: place) } else { stale = true }
                }
            }
            if bookmarks != row.bookmarks {
                bookmarks.numberByDate()
                row.bookmarks = bookmarks
                changed = true
            }
        }
        return (changed, stale)
    }

    /// The keys of the episode `link` names under which its rows `row` and `merged` hold different values.
    private static func episodeKeys(of link: FeedBookLink, thatDifferIn row: Book, and merged: Book) -> Set<SyncKey> {
        let episode = SyncEpisode(feedID: link.feedID, itemID: link.itemID)
        /// The bookmarks of `book` as they travel, by ID.
        func marks(_ book: Book) -> [UUID: SyncBookmarkValue] {
            Dictionary(book.bookmarks.map { ($0.id, SyncBookmarkValue($0)) }, uniquingKeysWith: { first, _ in first })
        }
        let here = marks(row), there = marks(merged)
        var keys = Set(Set(here.keys).union(there.keys).filter { here[$0] != there[$0] }.map { SyncKey.feedBookmark(episode, id: $0) })
        if SyncBookValues.value(of: .position, in: row) != SyncBookValues.value(of: .position, in: merged) {
            keys.insert(.feedItem(episode, .position))
        }
        return keys
    }

    /// What the merge's folders do to the library, before its rows' other fields are merged.
    struct FolderMoves {
        /// The library with the folders in it, and the books where they go.
        var library: Library
        /// The books that go to another folder, whose packages move.
        var bookIDs: Set<UUID> = []
        /// Where the folders went, which the sort choices follow; nil when the library's own stay as they are.
        var sortPaths: FolderSortPaths?

        /// Whether a folder, its sort choice, or a book's folder changes from `current`'s, which takes a transition of
        /// the library: it looks through the library's folders on disk, on the main thread. A folder's own voice and
        /// speed (FR23) take none, and go in with the rows (`make`).
        func needTransition(from current: Library) -> Bool {
            !bookIDs.isEmpty || library.folderSortSettings != current.folderSortSettings
                || !library.folders.elementsEqual(current.folders) { $0.id == $1.id && $0.fullPath == $1.fullPath }
        }
    }

    /// Works out what the merge's folders do to `current`, the library now, purely. No book is left in a folder that
    /// the library doesn't hold: it would show in none, and the next record would tell the other devices to move it
    /// to the top level.
    ///
    /// The library takes the merge's folders when its own are still `start`'s. When the person changed folders
    /// meanwhile it keeps its own, and takes only those that the books the merge moves, and the new ones (`added`), go in.
    static func folderMoves(
        applying application: SyncApplication, start: Library, current: Library, added: [Book]
    ) -> FolderMoves {
        var moves = FolderMoves(library: current)
        if current.folders == start.folders {
            moves.library.folders = application.library.folders
            moves.library.folderSortSettings = application.sortPaths.applying(to: current.folderSortSettings)
            moves.sortPaths = application.sortPaths
        }
        let merged = application.library.folders.dictionaryKeepingFirst { ($0.fullPath, $0) }
        var held = Set(moves.library.folders.map(\.fullPath))
        // Puts the folder at a path in the library, and the ones above it, where it lacks them; false if the merge does too.
        func hold(_ path: String) -> Bool {
            var needed: [BookFolder] = [], path = path
            while !path.isEmpty, !held.contains(path) {
                guard let folder = merged[path] else { return false }
                needed.append(folder)
                path = folder.parentPath
            }
            moves.library.folders += needed.reversed()
            held.formUnion(needed.map(\.fullPath))
            return true
        }
        let startPaths = Dictionary(start.books.map { ($0.id, $0.folderPath) }, uniquingKeysWith: { first, _ in first })
        let mergedPaths = Dictionary(application.library.books.map { ($0.id, $0.folderPath) }, uniquingKeysWith: { first, _ in first })
        for (index, book) in current.books.enumerated() {
            // A book added here meanwhile, or moved by the person, goes where its folder goes; any other where the merge has it.
            let path = startPaths[book.id] == book.folderPath ? mergedPaths[book.id] : moves.sortPaths?.path(of: book.folderPath)
            guard let path, path != book.folderPath, hold(path) else { continue }
            moves.library.books[index].folderPath = path
            moves.bookIDs.insert(book.id)
        }
        for book in added { _ = hold(book.folderPath) }
        return moves
    }

    /// The keys of `application` still worth reporting applied: those of
    /// rows left alone, of folders or the list changed meanwhile, and of
    /// books the library refused are taken out; `failed` are the books whose
    /// placeholders or removals did not happen.
    func appliedKeys(of application: SyncApplication, failed: Set<UUID>) -> Set<SyncKey> {
        let skipped = staleBookIDs.union(refusedBookIDs).union(failed)
        // The list lands whole, whatever waits of a book on it, but a new book that did not come in has no place there.
        let missing = refusedBookIDs.union(failed).subtracting(application.booksToRemove)
        // Where folders changed meanwhile, the merge's landed only where a book needed one (`folderMoves`).
        let landed = Set(foldersAreStale ? Set(library.folders).intersection(application.library.folders).map(\.id) : [])
        return application.appliedKeys.filter { key in
            switch key {
            case .folder(let id, _): return !foldersAreStale || landed.contains(id)
            case .readingList(let book): return !readingListIsStale && !missing.contains(book)
            case .readingListOption: return !readingListIsStale
            case .feedItem(let episode, .position), .feedBookmark(let episode, _):
                guard let row = application.feeds.rows[episode], skipped.contains(row) else { return true }
                return staleEpisodeKeys[row].map { !$0.contains(key) } ?? false
            default: return key.bookID.map { !skipped.contains($0) } ?? true
            }
        }
    }
}

// MARK: - The Host

extension LibraryViewModel: SyncLibraryHost {
    /// Whether a sync may change the library now: not while an operation
    /// holds the storage work, the library is unavailable, its index is
    /// being recovered, or its data directory is moving.
    var maySyncNow: Bool {
        home == .shared && StorageBoundary.shared.heldFor == nil
            && dataDirectoryUnavailability == nil
            && indexRecovery == nil
            && dataDirectoryMove == nil
    }

    /// Whether the data directory is being moved: a join waits for its end (B279).
    var isLibraryMoving: Bool { dataDirectoryMove != nil }

    /// The subscriptions the sync records and merges (FR56): the feed engine's,
    /// once its records have loaded, and nil before.
    var syncFeeds: [Feed]? {
        feeds.syncFeeds
    }

    /// A value snapshot. The sync actor reads dates without the main thread scanning the catalogue.
    var syncFeedRecords: [UUID: FeedRecord] { feeds.store.records }

    /// The exact records the engine took, before a refresh or another mark.
    func syncDidRecordFeeds(_ records: [UUID: FeedRecord]?) {
        feeds.store.releaseUnplayed(in: records)
    }

    /// Keep the feed rows available offline, scoped to this library and sync folder.
    func setWaitingEpisodes(_ episodes: [SyncEpisode: SyncEpisodeState]) {
        if feeds.store.waitingEpisodes != episodes { feeds.store.waitingEpisodes = episodes }
    }

    /// The lists of rules the sync records and merges (FR117).
    var syncRules: SyncRuleFiles { SyncRuleHost().files() }

    /// Tells the sync when a feed's synced values change (FR56), as the
    /// library's `didSet` does for its own: a subscription added or deleted, or
    /// a setting changed or a new identity seen. Only the count of the
    /// growing set is needed here. Followed from when the feed engine
    /// starts with this library.
    func followFeedsForSync() {
        // The row leaves the screen before its record leaves disk.
        // Only the latter makes a removal available to the recorder.
        feeds.store.removalSaved
            .merge(with: feeds.store.episodeMarksChanged)
            .sink { SyncCenter.shared.libraryDidChange() }
            .store(in: &cancellables)
        feeds.store.$records
            .map { records in
                (SyncFeedValues.values(of: records.values.map(\.feed)), records.mapValues { $0.feed.seenItemDigests?.count ?? 0 })
            }
            .removeDuplicates(by: { $0 == $1 })
            .dropFirst()
            .sink { _ in SyncCenter.shared.libraryDidChange() }
            .store(in: &cancellables)
    }

    /// Applies a merge made from the library as it is now.
    func applySync(_ application: SyncApplication) async -> Set<SyncKey> {
        await applySync(application, from: library)
    }

    /// The identifiers of the voices installed on this Mac, once they are
    /// listed, so a merge applies no voice this Mac lacks; nil before that,
    /// which offers every voice.
    var availableVoiceIDs: Set<String>? {
        VoiceCatalog.shared.isLoaded ? Set(VoiceCatalog.shared.voices.map(\.identifier)) : nil
    }

    /// Whether work holds the book `id` now, an open reader aside: a
    /// transcription or an export of it, an Edit Text session, or whatever
    /// writes its package. The listener's Remove Download, which closes the
    /// reader itself on the iPhone, asks this before it does (B192).
    func isBookAtWork(_ id: UUID) -> Bool {
        feedBookWork(on: id) != nil || textEditSessions.isEditing(id) || isPackageBeingWritten(id)
    }

    /// Whether the book `id` is busy now, so a removal waits: open in a
    /// reader (the synchronous truth, not the published set that follows a
    /// turn later), its audio being edited, being edited with Edit Text, in
    /// use by a feed rule, being exported or transcribed, being fetched,
    /// having its download taken off this device (`booksBeingFreed`), or
    /// having its audio converted (`oggConversion`).
    func isBookBusyForSync(_ id: UUID) -> Bool {
        isBookOpenNow(id) || feedBooksInUse.contains(id) || isPackageBeingWritten(id)
    }

    /// Whether something is writing the package of the book `id`, so that it must not be taken away or put back
    /// meanwhile: an edit of its audio, a conversion of it, a transcription, a download, the removal of one, or the
    /// removal of its password.
    func isPackageBeingWritten(_ id: UUID) -> Bool {
        audioEditActivity.isBeingEdited(id) || TranscribedBooks.shared.transcribingBookID == id
            || booksBeingFreed.contains(id) || oggConversion.isConverting(id)
            || textRereads.works[id] == .passwordRemoval || textRereads.works[id] == .passwordChange
            || BookCloudStates.shared.state(of: id)?.isDownloading == true
    }

    /// Applies a merge to the library, on the main actor (plan, section 6),
    /// against `source`, the library the merge was made from:
    /// 1. makes a placeholder package for each new book, off the main thread;
    /// 2. changes the folders and moves packages first, through
    ///    `performLibraryTransition`, which keeps what the library changes
    ///    meanwhile but rebuilds the rest from the library as it then is;
    /// 3. then sets each field the merge changed, field by field, onto the
    ///    library the move published, only where the person has not changed
    ///    it since `source` (`SyncRowMerge`), and adds the new books;
    /// 4. writes the merged records, which keep the merged place;
    /// 5. removes the books a person removed elsewhere, by the delete path
    ///    with this device's Trash setting, unasked (R7: only these), but not
    ///    a book that is busy or has changed since `source`.
    /// - Returns: Only the keys that landed.
    func applySync(_ application: SyncApplication, from source: Library) async -> Set<SyncKey> {
        guard maySyncNow else { return [] }
        let start = source
        // The library can be moved to another place during the work below. What was made for the old place is then no use.
        let root = TextMouthPaths.root
        let mayGoOn = { self.maySyncNow && TextMouthPaths.root == root }

        // 1. The placeholders of new books, off the main thread. A book a
        // device lacks and cannot be made a package for stays out, its keys
        // unapplied.
        let storeID = SyncCenter.shared.storeID ?? Self.placeholderStoreID
        var failed: Set<UUID> = []
        var added: [Book] = []
        let known = Set(library.books.map(\.id))
        // Do not install a recovered row underneath an incoming
        // placeholder or remove it again using this merge's old snapshot.
        let bin = recentlyDeleted
        guard bin?.applyingSync != true else { return [] }
        bin?.applyingSync = true
        defer { bin?.applyingSync = false }
        // Publish before yielding. A download or listing that finishes during
        // the package writes below must already see its waiting marks.
        if !application.feeds.waitsForFeeds { setWaitingEpisodes(application.feeds.waiting) }
        for newBook in application.booksToAdd where !known.contains(newBook.book.id) {
            do {
                added.append(try await OffMainWork.runThrowing {
                    try SyncPlaceholder.makePackage(for: newBook, storeID: storeID)
                })
            } catch {
                failed.insert(newBook.book.id)
                DiagnosticLog.event(.storage, "SYNC_MERGE: a placeholder for book \(newBook.book.id.logTag) could not be made (\(type(of: error)))") // l10n: no (debug log, English)
            }
        }
        // The books another device reloads from the web on a schedule (FR69): a package each, which waits
        // for its first fetch from the address (the scheduled reloads make it, or the listener's opening it).
        for webBook in application.webBooksToAdd where !known.contains(webBook.id) {
            do {
                added.append(try await OffMainWork.runThrowing { try SyncPlaceholder.makeWebPackage(for: webBook) })
            } catch {
                failed.insert(webBook.id)
                DiagnosticLog.event(.storage, "SYNC_MERGE: a package for web book \(webBook.id.logTag) could not be made (\(type(of: error)))") // l10n: no (debug log, English)
            }
        }
        guard mayGoOn() else { return [] }

        // 2. The folders and the moves, as the library is now.
        guard await applyFolderChanges(of: application, start: start, added: added) else { return [] }
        guard mayGoOn() else { return [] }

        // 3. The fields, onto the library as the move left it.
        let merge = SyncRowMerge.make(applying: application, start: start, current: library, added: added)
        let rowsBefore = merge.changedBookIDs.compactMap(bookByID)
        if merge.library != library { library = merge.library }
        save()
        // The manifest of an audiobook of tracks holds the old title until its new file comes, which is no edit (B280).
        for before in rowsBefore where BookManifestEditing.mayHaveTrackFolder(before) {
            if let after = bookByID(before.id) { BookManifestEditSessions.shared.noteSynced(before, after) }
        }

        // 4. The records of the rows the merge changed or added carry the
        // merged place, whatever place the record already held.
        for id in merge.changedBookIDs.union(merge.addedBookIDs) {
            if let book = bookByID(id) {
                LibraryPersistenceService.saveBookInfo(for: book, asMerged: true)
            }
        }
        for row in library.feedShelf.rows where merge.changedBookIDs.contains(row.id) {
            LibraryPersistenceService.saveBookInfo(for: row, asMerged: true)
        }

        // The readers of the books whose place changed hear of it, after the
        // records are queued, so a reader at rest moves to it.
        let startRows = start.books.firstByID
        for id in merge.changedBookIDs where isBookOpenNow(id) {
            guard let row = bookByID(id), let before = startRows[id],
                  row.readingState != before.readingState else { continue }
            let key = row.feedLink.map { SyncKey.feedItem(SyncEpisode(feedID: $0.feedID, itemID: $0.itemID), .position) }
                ?? .book(id, .position)
            syncedReadingStates.send(SyncedReadingState(bookID: id, state: row.readingState, device: syncDeviceName(key) ?? Self.otherDeviceName()))
        }

        // 5. Removals: a busy book, or one changed since the merge was made,
        // waits for a later sync.
        // Check every owner before the first handover changes the next
        // one's edit marker. Both platforms can then share one ownership
        // snapshot and one final index write for the ordinary books.
        var ordinaryBooks: [Book] = []
        for id in application.booksToRemove {
            guard let book = bookByID(id) else { continue }
            guard !isBookBusyForSync(id), startRows[id].map({ $0 == book }) ?? true else { failed.insert(id); continue }
            if !book.isFeedItem {
                ordinaryBooks.append(book)
                continue
            }
            // The way a person's removal goes, for each kind of book: a feed
            // item's is its Delete Download, and the feed's own state agrees.
            if !removeBooksAndDeleteReturningOutcome([book], fromSync: true).succeeded {
                failed.insert(id)
                DiagnosticLog.event(.storage, "SYNC_MERGE: book \(id.logTag) could not be removed") // l10n: no (debug log, English)
            }
        }
        if !ordinaryBooks.isEmpty, !removeBooksAndDeleteReturningOutcome(ordinaryBooks, fromSync: true).succeeded {
            // A partial result still acknowledges every row that left.
            failed.formUnion(ordinaryBooks.lazy.map(\.id).filter { self.bookByID($0) != nil })
        }
        if !application.booksToRemove.isEmpty { save() }

        // A baseline written while the index is still waiting to save
        // makes a quit look like a local edit on relaunch. In particular
        // an older list would remove the book just added elsewhere.
        // Drain the queues off the main actor before acknowledging keys.
        if library != start || PersistenceFailureCenter.shared.hasUnsavedChanges {
            guard await syncSaveRows(), mayGoOn() else { return [] }
        }

        // 6. The feeds (FR56), once the folders they list in are in place. A
        // feed whose change did not land keeps its keys for a later sync.
        let applied = merge.appliedKeys(of: application, failed: failed)
        let (landing, waiting) = Self.feedsWithTheirFolders(application, in: library)
        var refused = application.feeds.isEmpty ? SyncFeedRefusals() : await feeds.applySync(landing)
        refused.feeds.formUnion(waiting)
        // Like the index above, a feed's record is on disk before its keys
        // count as applied: the next launch would read the old record, and
        // send it to every device as a newer choice made here.
        await feeds.store.flush()
        refused.feeds.formUnion(feeds.store.unsavedFeedIDs)

        // 7. The rules (FR117), which need nothing of the library.
        let waitingRules = SyncRuleHost().apply(application.rules)

        // 8. The files behind the checksums that left a new book out, now that every package is where it stays.
        lookAtFiles(withChecksums: application.checksumsHeldHere)
        return applied.filter { key in !refused.holds(key) && key.ruleList.map(waitingRules.contains) != true }
    }

    /// What `application` does to the feeds, less the feeds it adds to, or moves into, a folder
    /// the merge makes that `library` lacks: the folders changed meanwhile, so the merge's were
    /// left out (`SyncRowMerge.foldersAreStale`), and such a feed waits for them, its keys
    /// unapplied, rather than listing in no folder. Episode marks also wait
    /// on an unavailable index. Returns the rest, and the IDs that wait.
    static func feedsWithTheirFolders(
        _ application: SyncApplication, in library: Library
    ) -> (landing: SyncFeedApplication, waiting: Set<UUID>) {
        let missing = Set(application.library.folders.map(\.id)).subtracting(library.folders.map(\.id))
        var landing = application.feeds
        // A feed with an unreadable index can still have a kept package.
        // Don't mark a deletion complete while we can't see all its rows.
        let unavailable = Set(landing.edits.keys).intersection(library.feedShelf.indexesLeftAlone)
        for id in unavailable { landing.edits[id] = nil }
        guard !missing.isEmpty else { return (landing, unavailable) }
        var waiting = Set<UUID>()
        // A change waits only when it moves the feed into such a folder.
        let movesIntoMissing = { (feed: Feed) in
            missing.contains(feed.folderID) && application.feeds.startFeeds[feed.id]?.folderID != feed.folderID
        }
        landing.feedsToAdd.removeAll { feed in missing.contains(feed.folderID) && waiting.insert(feed.id).inserted }
        landing.feedsToChange.removeAll { feed in movesIntoMissing(feed) && waiting.insert(feed.id).inserted }
        return (landing, waiting.union(unavailable))
    }

    /// Changes the folders and moves the packages as the merge says
    /// (`SyncRowMerge.folderMoves`), through the library transition. Returns
    /// false, changing nothing, when the transition refuses, so the whole
    /// merge waits.
    private func applyFolderChanges(of application: SyncApplication, start: Library, added: [Book]) async -> Bool {
        let moves = SyncRowMerge.folderMoves(applying: application, start: start, current: library, added: added)
        guard moves.needTransition(from: library) else { return true }
        do {
            try await performLibraryTransition(moves.library, affectedBookIDs: moves.bookIDs, sortPaths: moves.sortPaths)
            return true
        } catch {
            // Nothing moved: the rows stay as they were, to be merged again.
            DiagnosticLog.event(.storage, "SYNC_MERGE: the merge's moves were refused (\(type(of: error)))") // l10n: no (debug log, English)
            return false
        }
    }

    /// Tells the cloud notes whether sync is on, now and whenever the sync's
    /// status changes, so a library with a sync folder shows In Cloud for the
    /// books it has not fetched (FR43).
    func observeSyncStatus() {
        syncStatusSubscription = SyncCenter.shared.$status
            .map(\.isOn)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { isOn in BookCloudStates.shared.setSyncIsOn(isOn) }
        // The books kept on all devices follow the sync's registers at once,
        // so a checkbox just changed shows it before the next run ends.
        syncKeptSubscription = SyncCenter.shared.$keptBookIDs
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { KeptBooks.shared.setSyncedBooks($0) }
    }

    /// The name of the device whose changes arrived last, from the sync's
    /// status, or the other platform's name where none has been heard from.
    private static func otherDeviceName() -> String {
        let heard = SyncCenter.shared.status.lastHeard
        return heard.max { $0.value < $1.value }?.key ?? "iPhone" // l10n: no (a product name)
    }

    /// The store a placeholder's pointer names when the sync has none (only
    /// in tests): the nil UUID. The fetch reads the manifest the pointer names.
    private static let placeholderStoreID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    /// Called after each sync run with the books kept on all devices (section
    /// 16): this Mac keeps them downloaded as books kept on this Mac are,
    /// and, where the network allows (`mayDownload`: a path that is neither
    /// expensive nor constrained, or any path after Sync Now or under the
    /// setting "Any connection", FU27), downloads those evicted.
    ///
    /// `mayDownload` is the network check of the kept books' downloads in a
    /// synced library: `downloadEvictedKeptBooks` downloads there only when
    /// called from here (`afterSync`), and the cloud refresher's own call
    /// leaves such a library alone. The sweep of unopened downloads, which
    /// nobody asks for, follows the unasked rule instead
    /// (`SyncActivity.allowsUnaskedDownloads`).
    ///
    /// Each book whose files are away is recorded as In Cloud first
    /// (`SyncPlaceholder.filesAreAway`, as the storage answers), so the rows
    /// say so and the kept books' downloads find them: the cloud refresher
    /// reads no book of a library that is not in the cloud, so a sync does
    /// this itself (section 16). One whose files are back with no download,
    /// as a file put back from the Trash is, stops saying so. One whose files
    /// someone deleted stays in the cloud, as after Remove Download
    /// (`LibraryCloudCommands.leaveInCloud(_:)`).
    func syncDidApply(keptBookIDs: Set<UUID>, mayDownload: Bool) {
        KeptBooks.shared.setSyncedBooks(keptBookIDs)
        let books = library.books
        let states = BookCloudStates.shared
        // The rows that say In Cloud before the look: a book that Remove Download frees during it isn't among them. The
        // refresher answers for a library in a cloud folder.
        let saidInCloud = Set(states.isCloudLibrary ? [] : books.map(\.id).filter { states.state(of: $0) == .inCloud })
        Task { @MainActor in
            // Looking for pointers is file work, so it is off the main thread.
            let (away, deleted) = await OffMainWork.run {
                let away = books.filter { SyncPlaceholder.filesAreAway($0.tmbDirectory) }
                let deleted = away.filter { StoreFetch.wereFilesDeleted(in: $0.tmbDirectory) }
                return (away.map(\.id), deleted.map { (id: $0.id, arrived: SyncPlaceholder.arrivedAt($0.tmbDirectory) ?? .distantPast) })
            }
            Self.recordInCloud(away)
            // Before the downloads below, which would bring them back.
            cloudCommands.leaveInCloud(deleted)
            for id in saidInCloud.subtracting(away) where states.state(of: id) == .inCloud { states.record(.local, for: id) }
            if mayDownload {
                cloudCommands.downloadEvictedKeptBooks(in: self, afterSync: true)
                // Under "All books" every book this device lacks downloads, never removing one (FR45).
                cloudCommands.downloadMissingBooks(in: self)
            }
            // Under "Books you open or keep" a book unopened for the days goes, on any connection. Its proof
            // downloads only where an unasked download may: a Sync Now before it asked for nothing removed (FU27).
            await removeUnopenedDownloads(mayDownload: SyncActivity.allowsUnaskedDownloads)
        }
    }

    /// Removes the downloads of books unopened for this device's days (FR45), after a sync, and tells the sync's
    /// status how many it had to leave. The first look at a device whose removal applies by default (the iPhone's
    /// 7 days) only notes the date, so the days count from it and nothing goes at once.
    func removeUnopenedDownloads(mayDownload: Bool, settings: SyncSpaceSettings = .shared) async {
        guard SyncActivity.isOn else { return }
        settings.beginRemovalsIfNeeded()
        let report = await cloudCommands.removeUnopenedDownloads(
            of: library.books, in: self, settings: settings.settings, mayDownload: mayDownload
        ) { [weak self] in self?.isProtectedFromUnopenedRemoval($0) ?? true }
        SyncCenter.shared.noteSpace(removalsWaiting: report.waiting)
    }

    /// Whether a book is never taken off this device for being unopened: kept (by the person, the reading list,
    /// or on all devices), on the reading list, open now, being played, exported, transcribed, edited, or
    /// downloaded, or a feed's item, whose feed holds its download.
    func isProtectedFromUnopenedRemoval(_ book: Book) -> Bool {
        isBookBusyForSync(book.id)
            || cloudCommands.kept.isKept(book.id)
            || library.readingList.contains(book.id)
            || cloudCommands.booksDownloading.contains(book.id)
            || book.feedLink != nil
    }

    /// Called after a placeholder's files were fetched: the content keeps the
    /// name it had where it was backed up, so the row's file path is set to
    /// it in the book's package when that differs, and the row is saved.
    /// Nothing changes for a book that is gone, a manifest naming no content
    /// file, or a path already right. A book that came with text edited on
    /// another device takes it before its first reading here
    /// (`takeTravelingEditBeforeFirstReading(of:)`, FU26).
    func syncDidFetch(bookID: UUID, contentPath: String?) {
        guard let book = bookByID(bookID) else { return }
        if let contentPath {
            let path = book.tmbDirectory.appendingPathComponent(contentPath).path
            if book.filePath != path { updateBook(id: bookID) { $0.filePath = path } }
        }
        noteArrivedManifest(of: bookID)
        // An edit made on another device comes before the first reading here (FU26).
        if let fetched = bookByID(bookID) {
            lookForProtectedBooks(among: [fetched])
            takeTravelingEditBeforeFirstReading(of: fetched)
        }
    }

    /// Tells the looks at the audiobooks' manifests that files of the book `bookID` came from another device: those at
    /// `paths` in its package, or all of them. Their manifest may be older than the row (B280).
    private func noteArrivedManifest(of bookID: UUID, at paths: [String]? = nil) {
        guard let book = bookByID(bookID), BookManifestEditing.mayHaveTrackFolder(book) else { return }
        BookManifestEditSessions.shared.noteArrived(book, at: paths)
    }

    /// Takes the chapter names that another device gave a talking book (FMT63): its manifest came with them, and the
    /// book's headings are in this device's record. Without this they would show only when the book is next opened.
    ///
    /// Only a talking book is looked at. A look takes what it finds, so one at a book of tracks would commit the arrived
    /// arrangement where neither the row nor an open reader hears of it: that book keeps to its reader's or editor's look.
    /// - Returns: The work under way, or nil when no manifest of an audiobook arrived.
    @discardableResult
    func takeArrivedSectionNames(of bookID: UUID, at paths: [String]) -> Task<Void, Never>? {
        guard paths.contains(where: { ($0 as NSString).lastPathComponent == AudioManifest.fileName }),
              let book = bookByID(bookID), book.format.isAudio else { return nil }
        return Task { [weak self] in
            guard await OffMainWork.run({ ChapterRenaming.read(book) != nil }) else { return }
            BookManifestEditSessions.shared.scheduleLook(at: book, showingPauses: nil) { [weak self] found in
                guard case .adopted(let edit) = found else { return }
                Task { @MainActor [weak self] in self?.commitManifestEdit(edit) }
            }
        }
    }

    /// Fetches the book `id`, which this device has yet to fetch from its web address (FR69), for
    /// Download Now and the reader's download view (`SyncCenter.fetchBook`): the listener's own reload.
    /// - Throws: `BookCloudError.webAddress` with why the book could not be fetched, in sentences.
    func loadWebBookForSync(_ id: UUID) async throws {
        try await loadWebBook(id)
    }

    /// Called after a book this device holds was brought to another device's version (B37). When one of
    /// the book's own files changed, the row takes what the other device's content says of it: its format,
    /// its checksum (also where another book here has that checksum, B218), its counts where the content gives
    /// them, and the content file's place in the package. A text book's text cache is marked outdated when its
    /// file or its picture descriptions changed (`StoreUpdateOutcome.readsTextAgain`), so the next open reads the
    /// book again with them (`MarkdownCacheService.isCacheOutdated`) and moves the saved places from the old
    /// text to the new one, as any rebuild of a text does; a text holding the listener's edit is kept, as every
    /// automatic re-read keeps it (B12). An update that took none of these (a transcript, which the audiobook
    /// writes its text from by itself) changes nothing here, and neither does a book that is gone.
    ///
    /// Where two devices changed the book's file at once, the listener hears whose file is in use, and where the other was
    /// kept (B161, FU104).
    func syncDidUpdateContent(bookID: UUID, content: SyncContent, outcome: StoreUpdateOutcome) {
        guard let book = bookByID(bookID) else { return }
        if outcome.keptBothFiles {
            VoiceOverAnnouncer.announce(SyncWording.keptBothFiles(bookTitle: book.title, usesOwnFile: outcome.usesOwnFile))
        }
        // Once the row names the folder that came.
        defer {
            noteArrivedManifest(of: bookID, at: outcome.changedPaths)
            takeArrivedSectionNames(of: bookID, at: outcome.changedPaths)
        }
        let readsTextAgain = outcome.readsTextAgain(ofAudiobook: content.format.isAudio)
        guard outcome.changedContent || readsTextAgain else { return }
        let path = outcome.contentPath.map { book.tmbDirectory.appendingPathComponent($0).path }
        // The checksum, duration and cache belong to the file as much as
        // its name does. Apply them together, even for an in-place update.
        func takeUpdate(_ row: inout Book) {
            if outcome.changedContent {
                row.takeFiles(of: content)
                if let path { row.filePath = path }
            }
            if readsTextAgain { row.cacheFormatVersion = nil }
        }
        // A recording in place of a text says nothing of a book that still reads the text.
        if outcome.changedContent, content.format == book.format {
            for row in rowsSharingContent(of: book) where library.books[row].format == book.format {
                takeUpdate(&library.books[row])
                library.books[row].home.readingTexts().remove(bookID: library.books[row].id)
            }
        }
        updateBook(id: bookID, takeUpdate)
        // The other device may have taken the book's password off (FU09): its row stops saying "Locked".
        if outcome.changedContent, let updated = bookByID(bookID) { lookForProtectedBooks(among: [updated]) }
    }

    /// The library's index, and the records of books and feeds, whose last write failed, and the feeds just deleted.
    var syncUnsavedRecords: SyncUnsavedRecords {
        let failures = PersistenceFailureCenter.shared.unsavedFailures().map(\.key)
        return SyncUnsavedRecords(
            index: failures.contains(.libraryIndex),
            books: Set(failures.compactMap { if case .book(let id) = $0 { id } else { nil } }), feeds: feeds.store.unsavedFeedIDs,
            deletedFeeds: feeds.store.deletedForSync
        )
    }

    /// Drains the queue of the library's saves, off the main thread. False while the library can't be written.
    func syncSaveRows() async -> Bool {
        await OffMainWork.run {
            LibraryPersistenceService.flushPendingSave()
            return !LibraryPersistenceService.areIndexWritesSuspended
                && !PersistenceFailureCenter.shared.unsavedFailures().contains { $0.subsystem == .libraryIndex }
        }
    }

    /// Finds `places`, which another device saved in the text that the book `id` was before its recording came, in that
    /// recording (B250), off the main thread. None are found while its files are away; the next sync asks again.
    func syncPlacesInRecording(_ places: [SyncKey: JSONValue], of id: UUID) async -> [SyncKey: JSONValue] {
        guard let recording = bookByID(id), recording.format.isAudio, !recording.tmbDirectoryName.isEmpty else { return [:] }
        return await OffMainWork.run { NarratedPlaces.found(places, in: recording) }
    }

    /// Brings the book of `update` to a shared value another device chose for it (FU25).
    /// - A book whose text was never read here (it came by sync and was never opened here) takes the
    ///   value in its row, and its record takes it as decided, so its first reading uses it, wherever
    ///   its file is.
    /// - A book read here is read again with the value, as Book Settings' own choice reads it
    ///   (`readTextAgain`), quietly: its places move with the text, a reader that has it open shows the
    ///   new text, and text TextMouth did not write is kept beside the new one, or, for the columns'
    ///   names, stays the book's text (`TextRereadChoice.leavesEditedText(of:)`). While its file is not on
    ///   this device (its download freed), the value waits for the file, as Book Settings' choice
    ///   does: marking only the row's text outdated would let the record, which still describes that
    ///   text, bring the old reading back at the next launch.
    /// - An import's guess is no choice to read again for: a book read here keeps its own reading.
    /// - A book in use or being edited, or one whose text can't be rewritten now, waits for the next sync. One whose
    ///   re-read failed for a reason that may pass, as a full disk or a file that couldn't be opened (B93), is tried again
    ///   after a while. Only a refusal of the file as it is (`readTextAgain`'s `notingLastingRefusal`), and a value for
    ///   another kind of book, leave the book its own reading.
    func syncApplySharedValue(_ update: SyncSharedValueUpdate) async -> SyncSharedValueOutcome {
        guard let shared = BookSharedValues.named(update.name), let book = bookByID(update.bookID), !book.isFeedItem else { return .left }
        var unopened = book.recordsNoReadingHere
        if unopened, let choice = shared.reread(update.value), choice.leavesEditedText(of: book) {
            guard choice.fits(book) else { return .left }
            let state = await OffMainWork.run {
                DatalessFiles.withoutDownloading { Self.firstSwitchReading(of: book, access: .live) }
            }
            // A first opening or edit may have begun during the file check.
            guard bookByID(book.id) == book, isFreeForEditedText(book) else { return .waits }
            switch state {
            case .kept: return .left
            case .waits: return .waits
            case .reread: unopened = false
            case .unopened: break
            }
        }
        if unopened {
            var changed = book
            guard shared.set(update.value, &changed) else { return .left }
            guard let index = libraryBookIndex(update.bookID) else { return .left }
            library.books[index] = changed
            save()
            LibraryPersistenceService.saveBookInfo(for: changed, decidingReadingChoices: true)
            return .landed
        }
        guard let choice = shared.reread(update.value) else { return .left }
        let package = book.tmbDirectory, file = book.bookFileURL
        let fileIsHere = await OffMainWork.run {
            !SyncPlaceholder.isPlaceholder(package: package, contentFile: file) && FileManager.default.fileExists(atPath: file.path)
        }
        guard fileIsHere else { return .waits }
        // Asked with the file here, since some kinds are told by it.
        guard choice.fits(book) else { return .left }
        // A device may have turned both switches on and off again before
        // the first sync. Record that explicit choice without replacing
        // an identical reading or disturbing the listener's places.
        if case .marginReading(let reading) = choice, book.marginReading == nil,
           await OffMainWork.run({ DatalessFiles.withoutDownloading { Self.documentAlreadyRead(book, as: reading) } }) {
            guard bookByID(book.id) == book, isFreeForEditedText(book) else { return .waits }
            updateBook(id: book.id) { $0.marginReading = reading }
            return .landed
        }
        guard isFreeForEditedText(book) else { return .waits }
        var lasts = false
        switch await readTextAgain(bookID: book.id, choosing: choice, quietly: true, notingLastingRefusal: { lasts = true }) {
        case .success:
            return .landed
        case .failure(let reason):
            // The title only, never text: the reason is the listener's own sentence of the refusal.
            DiagnosticLog.event(.storage, "SYNC_RUN: \(book.diagnosticTitle) keeps its own reading\(lasts ? "" : " for now"); another device's \(update.name) was not taken (\(reason))") // l10n: no (debug log text)
            return lasts ? .left : .failed
        }
    }

    /// Reconciles each text book's edit with the edit that travels in its package (FU26,
    /// `EditedTextTravel.reconcile`), one book at a time. The books with anything to reconcile are found
    /// in one look off the main thread: an edit on record here, or a traveling edit in the package, so a
    /// book with neither costs one look at its folder. Each is asked again right before its turn, since
    /// the book before it took time (`reconcileEditedText(of:)`).
    func syncReconcileEditedTexts() async {
        guard SyncActivity.isOn, dataDirectoryUnavailability == nil else { return }
        let books = library.libraryBooks.filter { !$0.format.isAudio && !$0.tmbDirectoryName.isEmpty && !$0.isFeedItem }
        let edited = books.filter { $0.editedText != nil }
        let others = books.filter { $0.editedText == nil }
        let files = others.map { EditedTextTravel.url(in: $0.tmbDirectory) }
        let hasFile = await OffMainWork.run { files.map { FileManager.default.fileExists(atPath: $0.path) } }
        let traveling = zip(others, hasFile).filter { $0.1 }.map { $0.0 }
        for book in edited + traveling {
            guard SyncActivity.isOn, maySyncNow else { return }
            await reconcileEditedText(of: book.id)
        }
    }

    /// Reconciles the edit of the book `id` when it is free: not open in a reader, not being edited,
    /// exported, transcribed, fetched, or read again, and its traveling edit not refused in this run of
    /// the app. From the look that finds it free to the row's update, the book is marked as being read
    /// again (`TextRereads`), so Edit Text, Redo Text Extraction, Replace Existing, and another re-read
    /// wait, and a reader opened meanwhile loads the text once it is settled.
    private func reconcileEditedText(of id: UUID) async {
        guard !editedTextsRefused.contains(id), let book = bookByID(id), isFreeForEditedText(book) else { return }
        textRereads.begin(id, for: .travelingEdit)
        defer { textRereads.end(id) }
        await reconcileMarkedEditedText(of: book)
    }

    /// Reconciles the edit of `book`, which the caller has marked as being read again, off the main
    /// thread, and brings the row to what a take committed: the text's index and the places it moved.
    /// When the take replaced text edited here, the listener hears where that text was kept. A traveling
    /// edit this TextMouth refused is not tried again in this run of the app.
    private func reconcileMarkedEditedText(of book: Book) async {
        let outcome = await OffMainWork.run { EditedTextTravel.reconcile(book) }
        switch outcome {
        case .taken(let committed, let movedPlaces, let keptCopy):
            analysisSummaries.flush()
            applyAnalysisSummaries([ContentAnalysisSummary(committed: committed, movedPlaces: movedPlaces)])
            if keptCopy != nil {
                VoiceOverAnnouncer.announce(SyncWording.replacedEditedText(bookTitle: book.title))
            }
        case .refused:
            editedTextsRefused.insert(book.id)
        case .nothing, .published, .waits:
            break
        }
    }

    /// Has a book that has just arrived take the edit another device made of its text before this device
    /// first reads it (FU26): when its package holds a traveling edit and its row records no reading here
    /// (`Book.recordsNoReadingHere`; the take asks the record too), the book is marked as
    /// being read again at once, so a reader that waited for the download waits for the edited text too,
    /// and the edit is taken off the main thread. A book read here before is left to the backup's next
    /// look, which takes the edit once nothing uses the book.
    private func takeTravelingEditBeforeFirstReading(of book: Book) {
        guard SyncActivity.isOn, !book.format.isAudio, !book.isFeedItem, !book.tmbDirectoryName.isEmpty, book.recordsNoReadingHere,
              !editedTextsRefused.contains(book.id), !textEditSessions.isEditing(book.id),
              textEncodingChangeRefusal(of: book) == nil,
              FileManager.default.fileExists(atPath: EditedTextTravel.url(in: book.tmbDirectory).path) else { return }
        textRereads.begin(book.id, for: .travelingEdit)
        Task { @MainActor in
            defer { self.textRereads.end(book.id) }
            await self.reconcileMarkedEditedText(of: book)
        }
    }

    /// Whether `book`'s text may be written or replaced by a sync now: nothing is using the book,
    /// no Edit Text session watches its content.md, and no re-read or text batch is rewriting text.
    private func isFreeForEditedText(_ book: Book) -> Bool {
        !isBookBusyForSync(book.id) && !textEditSessions.isEditing(book.id) && textEncodingChangeRefusal(of: book) == nil
    }

    /// Records the books `ids`, whose files are away, as In Cloud in the shared
    /// states, but never over a download under way, which owns its book's state.
    static func recordInCloud(_ ids: [UUID], in states: BookCloudStates = .shared) {
        states.record(.inCloud, for: ids.filter { states.state(of: $0)?.isDownloading != true })
    }
}
