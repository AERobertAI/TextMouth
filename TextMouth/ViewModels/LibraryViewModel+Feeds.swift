import Combine
import Foundation
import TextMouthBase
import TextMouthParsers

/// The library's side of the podcast and article reader (FR03): the feed
/// engine starts with the library, finds a feed's folder by its ID, and adds
/// the books its downloads publish.
extension LibraryViewModel: FeedLibraryHost {
    /// The feed engine this library works with: the app's, unless a test
    /// gave its own (`feedEngine`).
    var feeds: FeedCenter {
        feedEngine ?? FeedCenter.shared
    }

    // MARK: - A Feed's Items in Its Folder (FR11)

    /// The feed whose folder is the library folder at `path`, if any.
    func feedID(listedIn path: String) -> UUID? {
        guard !path.isEmpty, let folder = library.folders.first(where: { $0.fullPath == path }) else { return nil }
        return feeds.store.feed(inFolder: folder.id)?.id
    }

    /// The feed items the library folder at `path` lists beside its own
    /// books (FR11): the rows of its feed's items whose files are here,
    /// found by feed ID, since a feed item's row names no folder; none for a
    /// folder that holds no feed. So a folder's rename or move, and Feed
    /// Settings' change of folder, take a feed's items along without changing
    /// any row.
    func feedItems(listedIn path: String) -> [Book] {
        guard let feedID = feedID(listedIn: path) else { return [] }
        return library.books.filter { $0.feedLink?.feedID == feedID }
    }

    /// Starts the feed engine with this library, once the library has
    /// loaded: it reads the feeds' records off the main thread and, outside
    /// a process hosting tests, refreshes every feed when the settings say
    /// to. Once the records have loaded, the downloads made before FR11 move
    /// into their feeds' folders (`moveDownloadsIntoTheirFeeds(records:)`).
    /// Returns at once, so nothing the engine does holds the library back.
    func startFeeds() {
        feeds.start(library: self)
        moveFeedDownloadsOnceRecordsLoad()
        // A subscription or a feed's own setting changing is a change the sync records (FR56).
        followFeedsForSync()
        // The scheduled reloads of books from web addresses ride the same environment and rules (FR69).
        webReloads.start(library: self)
    }

    // MARK: - FeedLibraryHost

    /// The feeds, folders, and Reading List with a voice, speed, and pitch
    /// of their own, as they are now (FR23).
    var playbackPlaces: PlaybackPlaces { playbackScopes.places }

    /// The path of the library folder `folderID`, wherever it has been
    /// renamed or moved to; nil when the folder is gone.
    func feedFolderPath(forFolderID folderID: UUID) -> String? {
        // Add Feed just appended its folder. Avoid walking every previous
        // subscription for each new one in a large OPML file.
        if let latest = library.folders.last, latest.id == folderID { return latest.fullPath }
        return library.folders.first { $0.id == folderID }?.fullPath
    }

    /// Take one snapshot for an export or a Library view. Keep the
    /// first of a repeated ID as the single-folder lookup does.
    func libraryFoldersByID() -> [UUID: BookFolder] {
        Dictionary(library.folders.lazy.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Folder conditions and searches put each episode or article in its feed's
    /// current folder. The records are already keyed by feed ID, with no title sort.
    func feedFolderPathsByFeedID() -> [UUID: String] {
        let folders = libraryFoldersByID()
        return feeds.store.records.compactMapValues { folders[$0.feed.folderID]?.fullPath }
    }

    /// The book `bookID`, when the library lists it: found through the
    /// library's books by ID, worked out once for each change of the
    /// library, rather than by a scan of every book (FR11, branch A2).
    func feedBook(withID bookID: UUID) -> Book? {
        feedItemRowLookup.book(withID: bookID, in: library, revision: listCache.contentRevision)
    }

    /// The feed `feedID`'s rows, found by the identity of the item each came
    /// from: those whose files are here and those kept after their files
    /// went (FR11, branch A2).
    func feedItemRows(of feedID: UUID) -> FeedItemRows {
        feedItemRowLookup.rows(of: feedID, in: library, revision: listCache.contentRevision)
    }

    /// Lists a book a feed download published, and saves the library. An
    /// episode skips the duplicate question, and the library's rule against
    /// two books of one file, since two shows can carry one file.
    ///
    /// The book is a feed item's (FR11): its row carries the feed link the
    /// import gave it and no library folder, its package is in its feed's
    /// folder, and the save writes it to its feed's index, which the library
    /// keeps from now on, never to library.json. A download that restored a
    /// row kept after an earlier download's file went takes that row's place
    /// on the shelf (branch A2), so no book is ever both.
    func addFeedBook(_ book: Book) {
        guard bookByID(book.id) == nil else { return }
        var row = book
        var updated = library
        if let link = row.feedLink {
            row.folderPath = ""
            updated.feedShelf.keepIndex(of: link.feedID)
            // The shelf may have taken another device's place while the importer
            // was restoring the package. A first download has only the registers.
            if let kept = updated.feedShelf.takeRows(where: { $0.id == row.id }).first {
                row.readingPosition = kept.readingPosition
                row.bookmarks = kept.bookmarks
            } else if let waiting = feeds.store.waitingState(of: link.itemID, in: link.feedID) {
                if let position = waiting.position { row.readingPosition = position }
                if !waiting.bookmarks.isEmpty { row.bookmarks = waiting.bookmarks }
            }
            if row.readingState != book.readingState { LibraryPersistenceService.saveBookInfo(for: row, asMerged: true) }
        }
        updated.books.append(row)
        library = updated
        save()
    }

    /// Shows the transcript fetched with an episode and just saved into its
    /// package (FMT25), as a finished transcription shows its own
    /// (`TranscriptionJobCenter`): the row says the book is transcribed, and
    /// its open readers show `text`.
    func feedTranscriptAttached(bookID: UUID, text: TranscriptText) {
        TranscribedBooks.shared.record(bookID, isTranscribed: true)
        bookUpdates.transcriptReplaced(bookID: bookID, with: text)
    }

    /// Removes the files of the feed items `books` the library lists, in the
    /// order that never loses the listener's place (FR11, branch A2;
    /// FEED-ITEMS-ADDENDUM-2026-10-07.md, section 6):
    ///
    /// 1. With `keepingPackages`, each book whose package holds something
    ///    of the listener's (`FeedItemPackage.holdsListenerState`) has its
    ///    record written at once, from its row as the library holds it now,
    ///    and waited for (`LibraryPersistenceService.writePendingBookInfoNow`).
    /// 2. Each row leaves the books, to its feed's shelf when its package
    ///    stays, and the library's indexes, its feed's among them, are
    ///    written at once and waited for (`LibraryPersistenceService.saveAndWait`).
    /// 3. Only then does `remove` remove each file and what it made, or each
    ///    whole package.
    ///
    /// A row whose file `remove` could not remove goes back among the books
    /// as it was, still on the reading list. The others leave the reading
    /// list; a package gone whole has its pending record writes forgotten,
    /// as every removal that deletes a package does; and the reading text
    /// this Mac kept for each goes. `removeDeletedBook(_:)` itself is not
    /// used: a kept package's record must still take its pending writes.
    ///
    /// Without `keepingPackages`, as Delete Episode asks, a row kept on its
    /// feed's shelf after its file went is removed too, its package whole,
    /// and goes back to the shelf when the package cannot be removed. A book
    /// the library no longer lists, or one of its own, is passed over.
    ///
    /// All three steps run here, on the main actor, as the listener's own
    /// deletions ask; the engine's rules run step 3 off the main thread
    /// between `readyFeedFilesForRemoval(of:keepingPackages:)` and
    /// `settleFeedFileRemovals(_:failures:)`, which make up this one.
    /// - Returns: The removals whose files went, and why each other's stayed.
    /// - Throws: `FeedItemPackageError.indexNotWritten` when the indexes
    ///   could not be written: the library is as it was, and no file was
    ///   touched.
    func removeFeedFiles(
        of books: [Book],
        keepingPackages: Bool,
        remove: (FeedFileRemoval) throws -> Void
    ) throws -> FeedFileRemovalOutcome {
        let removals = try readyFeedFilesForRemoval(of: books, keepingPackages: keepingPackages)
        var failures: [UUID: any Error] = [:]
        for removal in removals {
            do {
                try remove(removal)
            } catch {
                failures[removal.row.id] = error
            }
        }
        return settleFeedFileRemovals(removals, failures: failures)
    }

    /// Steps 1 and 2 of `removeFeedFiles(of:keepingPackages:remove:)`: the
    /// records that keep the listener's state written and waited for, the
    /// rows out of the books (to their feeds' shelves when their packages
    /// stay), and the indexes on disk, all on the main actor, so the library
    /// changes and is saved as one. Nothing is removed yet.
    ///
    /// `listenersFilesHeld` has, for the books whose packages were read off
    /// the main thread already (`FeedItemPackage.listenersFilesHeld(in:)`),
    /// whether each holds files of the listener's; a book not in it is read
    /// here, as the listener's own one-book deletions do.
    /// - Returns: The removals to make, in the order asked.
    /// - Throws: `FeedItemPackageError.indexNotWritten` when the indexes
    ///   could not be written: the library is as it was.
    func readyFeedFilesForRemoval(
        of books: [Book],
        keepingPackages: Bool,
        listenersFilesHeld: [UUID: Bool] = [:]
    ) throws -> [FeedFileRemoval] {
        var updated = library
        var removals: [FeedFileRemoval] = []
        for requested in books {
            let listed = feedBook(withID: requested.id)
            // A row kept on the shelf has no file left; only a removal of
            // its whole package takes it.
            let shelved = listed == nil && !keepingPackages ? library.feedShelf.rows.first { $0.id == requested.id } : nil
            guard let row = listed ?? shelved, let feedID = row.feedLink?.feedID,
                  !removals.contains(where: { $0.row.id == row.id }) else { continue }
            if shelved != nil {
                _ = updated.feedShelf.takeRows { $0.id == row.id }
                updated.feedShelf.keepIndex(of: feedID)
                removals.append(FeedFileRemoval(row: row, keepsPackage: false, wasOnShelf: true))
                continue
            }
            let keeps = keepingPackages && FeedItemPackage.holdsListenerState(
                row,
                package: row.tmbDirectory,
                holdsListenersFiles: listenersFilesHeld[row.id]
            )
            if keeps {
                // 1. The record takes the row's state before anything else changes.
                LibraryPersistenceService.saveBookInfo(for: row)
                LibraryPersistenceService.writePendingBookInfoNow(bookID: row.id)
                updated.feedShelf.put(row)
            } else {
                updated.feedShelf.keepIndex(of: feedID)
            }
            updated.books.removeAll { $0.id == row.id }
            removals.append(FeedFileRemoval(row: row, keepsPackage: keeps))
        }
        guard !removals.isEmpty else { return [] }

        // 2. The rows leave the books, and the indexes are on disk before any
        // file goes; a failed write keeps every file and every row as it was.
        let before = library
        let listed = Set(updated.readingList.bookIDs)
        updated.feedShelf.pendingFileRemovals.formUnion(removals.map(\.row.id).filter(listed.contains))
        library = updated
        guard LibraryPersistenceService.saveAndWait(library) else {
            library = before
            save()
            throw FeedItemPackageError.indexNotWritten
        }
        return removals
    }

    /// The end of `removeFeedFiles(of:keepingPackages:remove:)`, once step 3
    /// has removed what it could of `removals`, on the main actor: each
    /// removal whose file went leaves the reading list, a package gone whole
    /// has its pending record writes forgotten, and the reading text this
    /// Mac kept goes; each row whose file stayed, named in `failures` with
    /// why, goes back where it was, among the books or on its feed's shelf.
    /// - Returns: The removals whose files went, and why each other's stayed.
    func settleFeedFileRemovals(_ removals: [FeedFileRemoval], failures: [UUID: any Error]) -> FeedFileRemovalOutcome {
        var outcome = FeedFileRemovalOutcome()
        var afterwards = library
        var changed = false
        for removal in removals {
            let id = removal.row.id
            // End the temporary hold in the same publication that
            // restores the book or removes its Reading List entry.
            if afterwards.feedShelf.pendingFileRemovals.remove(id) != nil { changed = true }
            if let error = failures[id] {
                outcome.failures.append((row: removal.row, error: error))
                _ = afterwards.feedShelf.takeRows { $0.id == id }
                if removal.wasOnShelf {
                    afterwards.feedShelf.put(removal.row)
                } else if !afterwards.books.contains(where: { $0.id == id }) {
                    afterwards.books.append(removal.row)
                }
                changed = true
                continue
            }
            outcome.removed.append(removal)
            changed = !afterwards.readingList.remove([id]).isEmpty || changed
            if !removal.keepsPackage {
                LibraryPersistenceService.forgetDeletedBook(removal.row)
            }
            removal.row.home.readingTexts().remove(bookID: id)
            HeldTextReadings.remove(id, home: removal.row.home)
        }
        if changed {
            library = afterwards
            save()
        }
        return outcome
    }

    /// The rules and a synced deletion leave a busy download for their
    /// next pass. A local deletion can close its reader, stop conversion
    /// and keep an edited transcript with the package (B292).
    var feedBooksInUse: Set<UUID> { feedBooksAtWork.union(openBookIDsNow) }

    /// Work that keeps a download even when its reader has finished (B206).
    private var feedBooksAtWork: Set<UUID> {
        var held = textEditSessions.bookIDs.union(oggConversion.pendingBookIDs)
        // Clean Up, its Undo, Delete, and Attach Transcript write into the
        // package off the main actor, with or without a reader (B293).
        held.formUnion(TranscriptStore.rewriting.bookIDs)
        held.formUnion(TranscriptAttachments.shared.bookIDs)
        for (use, ids) in feedBookUses where use != .openInReader { held.formUnion(ids) }
        return held
    }

    /// How the book `bookID` is in use now, the first that holds of open in
    /// a reader, being transcribed, and being exported, or nil when none
    /// does. Only automatic removals wait for Edit Text, conversions and
    /// commands on a transcript (`feedBooksInUse`).
    func feedBookUse(of bookID: UUID) -> FeedBookUse? {
        feedBookUses.first { $0.bookIDs.contains(bookID) }?.use
    }

    /// The work that holds the book `bookID` now, a transcription or an
    /// export of it, whether or not a reader has it open too; nil when
    /// neither does. A command that closes the book's reader asks this
    /// before it closes anything (B192).
    func feedBookWork(on bookID: UUID) -> FeedBookUse? {
        feedBookUses.first { $0.use != .openInReader && $0.bookIDs.contains(bookID) }?.use
    }

    /// Readies the downloads `books` for a deletion (B184). A transcription
    /// or an export of any of them refuses it first, with every reader left
    /// open. Then the listener's own deletion closes their readers
    /// (`readerCloser`, B273 on the Mac). A deletion another device made
    /// (`fromSync`) closes none, since it stops nothing the listener hears,
    /// so an open book refuses it.
    /// - Returns: The refusal for the first book still in use, or nil.
    func readyFeedBooksForDeletion(_ books: [Book], fromSync: Bool) -> FeedDownloadInUseError? {
        /// The refusal for the first of `books` in use in one of the ways `uses` lists.
        func refusal(for uses: [(use: FeedBookUse, bookIDs: Set<UUID>)]) -> FeedDownloadInUseError? {
            books.firstResult { book in
                uses.first { $0.bookIDs.contains(book.id) }.map { FeedDownloadInUseError(title: book.title, use: $0.use) }
            }
        }
        if !fromSync {
            if let work = refusal(for: feedBookUses.filter { $0.use != .openInReader }) { return work }
            books.forEach { readerCloser($0.id) }
        }
        return refusal(for: feedBookUses)
    }

    /// Closes the reader resting at the end of the book `bookID`, a played
    /// download or one that the reading list drops (`finishedReaderCloser`,
    /// B206, B216). While work still holds the book its reader stays too.
    /// - Returns: Whether nothing holds the book any more.
    @discardableResult
    func closeFinishedReader(of bookID: UUID) -> Bool {
        guard !feedBooksAtWork.contains(bookID) else { return false }
        finishedReaderCloser(bookID)
        return !openBookIDsNow.contains(bookID)
    }

    /// Each way a book can be in use that the listener's own deletions
    /// refuse, with the books in use that way now: the list
    /// `feedBookUse(of:)` reads, and `feedBooksInUse` adds to.
    private var feedBookUses: [(use: FeedBookUse, bookIDs: Set<UUID>)] {
        [
            (.openInReader, openBookIDsNow),
            (.transcribing, TranscribedBooks.shared.transcribingBookID.map { [$0] } ?? []),
            (.exporting, BookExportModel.booksBeingExported),
        ]
    }

    /// Whether the book `bookID` is on the reading list, whose downloads the
    /// feeds' newest-N rule never removes (FR11).
    func feedBookIsOnReadingList(_ bookID: UUID) -> Bool {
        library.readingList.contains(bookID)
    }

    /// Takes the books `bookIDs`, feed items just marked played by hand,
    /// off the reading list when it drops finished books
    /// (`booksMarkedPlayedByHand(_:)`).
    func feedBooksMarkedPlayed(_ bookIDs: [UUID]) {
        booksMarkedPlayedByHand(bookIDs)
    }

    /// Lets the books `bookIDs`, feed items just marked unplayed by hand,
    /// stay on the reading list (`booksMarkedUnplayedByHand(_:)`).
    func feedBooksMarkedUnplayed(_ bookIDs: [UUID]) {
        booksMarkedUnplayedByHand(bookIDs)
    }

    /// Publishes the books open in readers whenever they change.
    var feedBooksOpenInReadersChanges: AnyPublisher<Set<UUID>, Never> {
        $openBookIDs.eraseToAnyPublisher()
    }

    /// Whether the library lists every book it holds: not while its index
    /// is recovered (`indexRecovery`), when the library is provisional.
    var feedLibraryIsComplete: Bool {
        indexRecovery == nil
    }

    /// Opens the book `bookID` in its reader, as an import that opens its
    /// book does.
    func openFeedBook(_ bookID: UUID) {
        readerOpener(bookID)
    }

    /// Makes a folder for a new subscription to the feed titled `title`
    /// inside the folder at `parentPath` ("" for the library's top level),
    /// as New Folder makes one: the feed's title, made a folder name
    /// (`FeedFolderNaming.baseName(for:)`), followed by " 2", " 3", and so on
    /// while a folder of that name is there already.
    /// - Throws: `FeedFolderError` when the parent folder is gone, or no
    ///   folder could be made there.
    func makeFeedFolder(
        named title: String, inParentPath parentPath: String, groups: [String] = []
    ) throws(FeedFolderError) -> UUID {
        // The listener can move the chosen parent between subscriptions.
        let rule = FolderPathEquivalence.library
        feedFolderLookup.refresh(library.folders, revision: listCache.contentRevision, rule: rule)
        let existing = feedFolderLookup.folder(at: parentPath)
        guard parentPath.isEmpty || existing != nil else {
            throw FeedFolderError(message: FeedFolderNaming.parentMissingMessage)
        }
        // Validate just the new part of this single descending path.
        // Known parents supply their stored spelling. Each new component
        // is deeper than the previous ones, so none can be its sibling.
        let names = FeedFolderNaming.names(for: title, groups: groups, in: parentPath)
        var additions: [BookFolder] = []
        var parent = existing?.fullPath ?? ""
        for name in names.groups {
            parent = try feedFolder(named: name, under: parent, in: &additions, isGroup: true).fullPath
        }
        let folder = try feedFolder(named: names.leaf, under: parent, in: &additions, isGroup: false)
        var proposed = library
        proposed.folders.append(contentsOf: additions)
        do {
            // Names from a feed or an OPML file must never direct a
            // subscription through a link into another book or folder.
            try publishFolder(folder, in: proposed, followingLinks: false)
            feedFolderLookup.published(additions, revision: listCache.contentRevision)
        } catch {
            throw FeedFolderError(message: error.outcome.failureMessage ?? FeedFolderNaming.notMadeMessage)
        }
        return folder.id
    }

    /// Puts each feed added after library.json was last saved back in its folder (B381). When the disk was full until
    /// TextMouth quit, the feed's own record can have been saved and its folder's row not. Such a feed downloads nothing,
    /// and the other devices, which know it, wait for its folder. A feed added before that save has none because somebody
    /// deleted it, and stays without, also where the folder is left on disk.
    func listFoldersOfUnsavedFeedsAgain() {
        let records = feeds.store.records.values
        let listedIDs = Set(library.folders.map(\.id))
        let added = records.filter { record in
            guard !listedIDs.contains(record.feed.folderID) else { return false }
            guard let folder = record.createdFolder else { return record.feed.subscribedDate > indexSavedDate }
            return folder.id == record.feed.folderID && folder.time > indexSavedDate.timeIntervalSince1970
        }
        guard !added.isEmpty else { return }
        var listed = library
        let available = adoptedFolderIDs.subtracting(records.map { $0.feed.folderID })
        let found = FileImportService.adoptFolders(madeFor: added, library: &listed, adopted: available)
        guard found > 0 else { return }
        library = listed
        save()
        DiagnosticLog.event(.feeds, "FEED_FOLDERS_LISTED_AGAIN: \(found) of \(added.count) that library.json was never saved with")
    }

    /// Share an existing group at this path, using the volume's spelling
    /// rules. A feed's own folder is always private, even after Unsubscribe.
    /// Skip occupied names just as Add Feed does.
    private func feedFolder(
        named name: String, under parent: String, in additions: inout [BookFolder], isGroup: Bool
    ) throws(FeedFolderError) -> BookFolder {
        let base = isGroup ? FeedFolderNaming.groupName(for: name) : FeedFolderNaming.baseName(for: name)
        for name in FeedFolderNaming.candidates(for: base) {
            let folder: BookFolder
            do {
                folder = try Library.folderForCreation(name: name, parentPath: parent)
            } catch {
                let outcome = FolderCreationFailure.refused(error).outcome
                throw FeedFolderError(message: outcome.failureMessage ?? FeedFolderNaming.notMadeMessage)
            }
            if let existing = feedFolderLookup.folder(at: folder.fullPath) {
                if isGroup, feeds.feed(inFolder: existing.id) == nil { return existing }
                continue
            }
            additions.append(folder)
            return folder
        }
        throw FeedFolderError(message: FeedFolderNaming.notMadeMessage)
    }
}

/// One lookup for successive subscriptions. Recomputing the full library's
/// stored spellings for every group and leaf made large imports quadratic.
@MainActor
final class FeedFolderLookup {
    private var revision: Int?
    private var rule = FolderPathEquivalence.caseInsensitive
    private var byPath: [String: BookFolder] = [:]

    /// Start over after any other library edit or change of volume rules.
    func refresh(_ folders: [BookFolder], revision: Int, rule: FolderPathEquivalence) {
        guard self.revision != revision || self.rule != rule else { return }
        self.rule = rule
        byPath.removeAll(keepingCapacity: true)
        include(folders, revision: revision)
    }

    /// Publishing one path advances the revision once. If an observer
    /// made another change too, let the next refresh read the whole tree.
    func published(_ additions: [BookFolder], revision: Int) {
        guard let previous = self.revision, revision == previous &+ 1 else { return }
        include(additions, revision: revision)
    }

    /// Keep the first matching row, as Library.existingFolder does.
    private func include(_ folders: [BookFolder], revision: Int) {
        for folder in folders {
            let key = rule.comparisonKey(for: folder.fullPath)
            if byPath[key] == nil { byPath[key] = folder }
        }
        self.revision = revision
    }

    /// The stored spelling and identity, including any chosen parent.
    func folder(at path: String) -> BookFolder? {
        byPath[rule.comparisonKey(for: path)]
    }
}

// MARK: - Rows by Item and Books by ID (FR11)

/// The library's feed rows by feed and item, and its books by ID, worked out
/// in one pass the first time either is asked for after a change of the
/// library, and kept until the next (FR11, branch A2).
///
/// A feed's counts look up each of its items, and a list of a feed's folder
/// asks for each item's state, so each lookup must cost one step: a scan of
/// the library's books for each item cost a millisecond for a 381-item feed
/// (FEED-ITEMS-ADDENDUM-2026-10-07.md, section 1). The library model passes
/// its list cache's content revision, which every change of its library
/// moves on, so nothing found here is ever older than the library.
///
/// Main-actor isolated, like the library model that owns it; it publishes
/// nothing, so a list drawing may fill it.
@MainActor
final class FeedItemRowLookup {
    /// The content revision of the library the lookups were worked out
    /// from; nil before the first.
    private var revision: Int?
    /// Each feed's rows by item.
    private var rowsByFeed: [UUID: FeedItemRows] = [:]
    /// Each book's index in the library's books, by ID; the first of an ID
    /// wins, as `bookByID` finds it (`Library.firstIndexByID`).
    private var bookIndexByID: [UUID: Int] = [:]

    /// The feed `feedID`'s rows in `library`, whose content revision is
    /// `revision`; none for a feed it holds no row of.
    func rows(of feedID: UUID, in library: Library, revision: Int) -> FeedItemRows {
        refresh(from: library, revision: revision)
        return rowsByFeed[feedID] ?? FeedItemRows()
    }

    /// The book `id` among `library`'s books, whose content revision is
    /// `revision`, or nil when it holds none.
    func book(withID id: UUID, in library: Library, revision: Int) -> Book? {
        refresh(from: library, revision: revision)
        guard let index = bookIndexByID[id], library.books.indices.contains(index),
              library.books[index].id == id else { return nil }
        return library.books[index]
    }

    /// Works the lookups out again from `library` when they were worked out
    /// from another revision of it.
    private func refresh(from library: Library, revision: Int) {
        guard self.revision != revision else { return }
        self.revision = revision
        rowsByFeed = FeedItemRows.byFeed(in: library)
        bookIndexByID = library.firstIndexByID
    }
}

// MARK: - Naming a Feed's Folder (FR03)

/// How a new subscription's folder is named: after the feed, as a folder
/// name may be written, told apart from folders already there by a number.
enum FeedFolderNaming {
    /// The longest name given, in characters: a feed's title can run long,
    /// and a folder's name is also a directory's name on disk.
    static let maximumLength = 80
    /// How many numbered names are tried before giving up: " 2" to " 99".
    static let maximumNumber = 99
    /// Keep the longest suffix available even for a name of wide letters.
    private static let roomForName = FileNameLength.limit - FileNameLength(of: " \(maximumNumber)")

    /// A reserved group still has a name worth keeping. Give it the
    /// first numbered spelling, as for a name occupied by another feed.
    /// Leave a real group called "Feed" for feeds filed there on purpose.
    static func groupName(for name: String) -> String {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if title == "." || title == ".." { return "_" + title }
        let rule = FolderPathEquivalence.library
        if title.lowercased().hasSuffix(".tmb") || BookFolder.reservedNames.contains(where: { rule.areEquivalent(title, $0) }) {
            return baseName(for: title + " 2")
        }
        return baseName(for: title)
    }

    /// Reserve the last level for the feed. Join excess OPML names on the
    /// deepest available group, or on the feed itself when the listener
    /// chose a parent just one level above the library's limit.
    static func names(for title: String, groups: [String], in parentPath: String) -> (groups: [String], leaf: String) {
        let room = BookFolder.maxDepth - FolderSubtree.components(of: parentPath).count - 1
        guard !groups.isEmpty, groups.count > room else { return (groups, title) }
        let separator = " – " // l10n: no (separator in a folder name kept on disk)
        guard room > 0 else {
            return ([], title + separator + groups.joined(separator: separator))
        }
        var kept = Array(groups.prefix(room - 1))
        kept.append(groups.dropFirst(room - 1).joined(separator: separator))
        return (kept, title)
    }

    /// What a new subscription's folder is called, before any number: the
    /// feed's title as a folder name may hold it (`BookFolder.normalizedName`,
    /// which turns "/" into "-"), cut to `maximumLength` characters at a
    /// word where it can be, or "Feed" for a title no folder name can hold.
    static func baseName(for title: String) -> String {
        guard let name = BookFolder.normalizedName(title) else { return "Feed" } // l10n: no (a folder name made on disk, stored as made)
        // A leading dot hides the folder from a scan. Some hidden names
        // belong to interrupted library operations. Test the scalar even
        // when the dot has a combining mark in the same Character.
        let normalized = name.unicodeScalars.first == "." ? "_" + name : name
        let cut = normalized.prefix(maximumLength).droppingMarksAFileNameRefuses().fileNamePrefix(within: roomForName)
        guard cut != normalized else { return normalized }
        // Cut at the last space, unless that leaves too little of the title.
        if let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) >= maximumLength / 2 {
            return BookFolder.normalizedName(String(cut[..<space])) ?? cut
        }
        return BookFolder.normalizedName(cut) ?? "Feed" // l10n: no (a folder name made on disk, stored as made)
    }

    /// The names tried in turn for a folder called `base`: `base` itself,
    /// then "`base` 2", "`base` 3", up to `maximumNumber`.
    static func candidates(for base: String) -> [String] {
        [base] + (2...maximumNumber).map { numbered(base, $0) }
    }

    /// A merge can meet more names than a single subscription tries.
    /// Leave room for the whole number even in a long non-ASCII title.
    static func numbered(_ base: String, _ number: Int) -> String {
        let suffix = " \(number)"
        let room = FileNameLength.limit - FileNameLength(of: suffix)
        return base.fileNamePrefix(within: room) + suffix
    }

    /// Why no folder was made when the folder chosen to hold it is gone.
    static var parentMissingMessage: String {
        // Translators: Subscribe error: chosen parent folder was removed.
        InterfaceText.line("feedFolderNaming.parentMissingMessage", "The folder chosen to hold the feed's folder is no longer in the library. Choose another one.")
    }
    /// Why no folder was made when no name could be used.
    static var notMadeMessage: String {
        // Translators: Subscribe folder error, cause unknown.
        InterfaceText.line("feedFolderNaming.notMadeMessage", "TextMouth couldn't make a folder for this feed.")
    }
}
