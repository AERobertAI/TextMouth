import Combine
import Foundation
import TextMouthBase
import TextMouthParsers

/// One snapshot for the two ways into Recently Deleted. Only the
/// directories are authoritative. A scan already under way yields to the
/// next, so an older scan cannot put a recovered book back on the screen.
@MainActor
final class RecentlyDeletedBooks: ObservableObject {
    @Published private(set) var entries: [RecentlyDeleted.Entry] = []
    @Published private(set) var problem: String?
    /// Drafts are device-local. Neither expiry nor Delete All consumes one.
    var draftStore = PhoneFileEditorDrafts.shared
    @Published private var candidates: [PhoneFileEditorDrafts.BookDraft] = []
    /// Synchronous save at the rename boundary. Tests can model a full disk.
    var saveIndex: (Library) -> Bool = LibraryPersistenceService.saveAndWait
    /// Library and Settings can each have a sheet on screen.
    var openLists = Set<UUID>()
    private(set) var erasing = Set<UUID>()

    /// File work shared by manual deletion and deadline expiry.
    var removeCopy: @Sendable (RecentlyDeleted, UUID, Date?) throws -> Void = { disk, id, date in
        try disk.erase(id, expiredAt: date)
    }

    /// Reserve the copies before yielding to the filesystem. A second
    /// sheet must never recover a package during its recursive deletion.
    func erase(_ copies: [RecentlyDeleted.Entry], expiredAt date: Date? = nil) async -> [String] {
        let ids = Set(copies.map(\.id))
        guard erasing.isDisjoint(with: ids) else { return [RemovalText.libraryChanged] }
        erasing.formUnion(ids)
        entries.removeAll { ids.contains($0.id) }
        defer { erasing.subtract(ids) }

        let disk = store
        let remove = removeCopy
        let results = await OffMainWork.run {
            copies.map { copy -> Result<Void, Error> in
                Result { try remove(disk, copy.id, date) }
            }
        }
        var removed: [String] = []
        var failures: [String] = []
        for (copy, result) in zip(copies, results) {
            let title = copy.record?.book.title ?? RecentlyDeletedWording.damaged
            switch result {
            case .success: removed.append(title)
            case .failure(let error): failures.append(SentenceWording.labelled(title, RecentlyDeletedWording.problem(error)))
            }
        }
        guard date == nil, !removed.isEmpty else { return failures }
        let wording = RemovalWording(.deletePermanently, count: removed.count, title: removed.first)
        return [wording.completionMessage] + failures
    }

    private var generation = 0
    private var lastSweep: Date?
    private var sweepRequested = false
    /// A merge can be writing placeholders or about to remove a row
    /// from an earlier snapshot. Recovery waits for both steps.
    var applyingSync = false

    /// The production root follows the phone's current data directory.
    var store: RecentlyDeleted { RecentlyDeleted(root: TextMouthPaths.root, keeping: Self.retention) }

    /// Read once for a removal, and at each look at the list: the copies in
    /// it keep their own deadlines unless this is longer.
    nonisolated static var retention: BookRetention { BookRetention.read(TextMouthRuntime.current.preferences) }

    /// The count and total include damaged entries.
    var summary: String {
        SentenceWording.commaJoined([CountWording.books(entries.count), StorageWording.size(entries.reduce(0) { $0 + $1.bytes })])
    }

    /// Check the live index again at activation. A synced return can put
    /// the book back after a row or a Discard question was presented.
    func drafts(in library: LibraryViewModel) -> [PhoneFileEditorDrafts.BookDraft] {
        guard !candidates.isEmpty else { return [] }
        let hidden = RecentlyDeleted.Recovery.unlistedIDs(in: library.library)
        return candidates.filter { !hidden.contains($0.bookID) && library.bookByID($0.bookID) == nil }
    }

    /// Reuse the editor's copy, confirmation and Escape handling. No book
    /// session is opened, and the original cannot be recreated by Save.
    func recovery(
        of draft: PhoneFileEditorDrafts.BookDraft, in library: LibraryViewModel,
        announce: @escaping @MainActor (String) -> Void = { PhoneAnnouncer.say($0) },
        finished: @escaping @MainActor () -> Void
    ) -> PhoneFileEditorModel {
        let source = PhoneFileEditorDocument.DraftSource(kind: draft.file.kind, title: draft.label)
        let model = PhoneFileEditorModel(document: source.recovery(), draft: .copyOnly(draft.file), drafts: draftStore,
                                         announce: announce, finished: { _, _ in finished() })
        model.mayRecover = { [weak self, weak library] in
            guard let self, let library, !applyingSync else { return false }
            return drafts(in: library).contains(draft)
        }
        return model
    }

    /// A launch or foreground turn may sweep, but only outside the list,
    /// and no more than once per elapsed day.
    func maySweep(at now: Date) -> Bool {
        guard openLists.isEmpty, lastSweep.map({ now.timeIntervalSince($0) >= 86_400 }) ?? true else { return false }
        lastSweep = now
        return true
    }

    /// Read file sizes off the main thread. Recheck presentation *after*
    /// the await. A stale scan never gets to erase anything.
    func refresh(sweep: Bool = false) {
        // A sync can remove many books in a single turn. Scan once after
        // that turn, carrying any launch sweep through to the latest task.
        sweepRequested = sweepRequested || sweep
        generation += 1
        let token = generation
        let disk = store
        Task {
            guard token == generation else { return }
            do {
                var rows = try await OffMainWork.runThrowing { try disk.entries() }
                guard generation == token else { return }
                let now = Date()
                problem = nil
                let checkDates = sweepRequested
                sweepRequested = false
                if checkDates, maySweep(at: now) {
                    // Decide the batch while no sheet is open. A sheet
                    // arriving during the erase sees only surviving rows.
                    // The store erases only what an earlier sweep found due.
                    let due = rows.filter { !$0.pending && $0.record?.isDue(at: now) == true }
                    if !due.isEmpty {
                        let failures = await erase(due, expiredAt: now)
                        guard generation == token else { refresh(); return }
                        problem = failures.first
                        rows = try await OffMainWork.runThrowing { try disk.entries() }
                    }
                }
                // A missing receipt is what makes a draft eligible. A
                // failed draft scan must not hide recoverable books.
                guard generation == token else { return }
                let recoverable = Set(rows.compactMap { $0.record?.book.id })
                do {
                    let found = try await draftStore.bookDrafts(excluding: recoverable)
                    guard generation == token else { return }
                    candidates = found
                } catch {
                    guard generation == token else { return }
                    candidates = []
                    problem = RecentlyDeletedWording.problem(error)
                }
                entries = rows.filter { !erasing.contains($0.id) }
            } catch {
                if generation == token { problem = RecentlyDeletedWording.problem(error) }
            }
        }
    }
}

/// Package ownership at the start of one command. Include unreadable rows
/// and damaged paths even when they could never be deletion targets. Only
/// inspect directory metadata, never open a book or fetch its contents.
struct RemovalPackages {
    private var keys: [UUID: String] = [:]
    private var owners: [String: [UUID]] = [:]
    private var protected = Set<String>()
    /// The folder walk already keeps ordinary unreadable rows by their
    /// literal names. It cannot follow links or look inside a package.
    private var hiddenFromWalk = Set<String>()
    private(set) var sharedKeys = Set<String>()

    /// Resolve the parent once per folder. Only a symbolic link or a
    /// malformed component needs a second resolution for the package.
    init(_ library: Library, removing books: [Book]? = nil) {
        // Feed downloads live outside the library. A stale download
        // request is refused if the book has since moved into it.
        if let books, books.allSatisfy(\.isFeedItem) { return }
        let root = TextMouthPaths.libraryDir.resolvingSymlinksInPath()
        var folders = ["": root]
        let kept = library.keptRowPackages
        // Preserve the volume's distinctions between two real packages.
        let equivalence = FolderPathEquivalence.library
        /// One location for alternate spellings, including a link in a parent.
        func key(_ folder: String, _ name: String) -> String {
            let parent = folders[folder] ?? root.appendingPathComponent(folder, isDirectory: true).resolvingSymlinksInPath()
            folders[folder] = parent
            var path = parent.appendingPathComponent(name, isDirectory: true)
            var info = stat()
            if name.contains("/") || (lstat(path.path, &info) == 0 && info.st_mode & S_IFMT == S_IFLNK) {
                path = path.standardizedFileURL.resolvingSymlinksInPath()
            }
            return equivalence.comparisonKey(for: path.path)
        }
        for book in library.books {
            guard let package = LibraryPackageKey(book) else { continue }
            let path = key(package.folder, package.name)
            keys[book.id] = path
            owners[path, default: []].append(book.id)
            if kept.owns(folderPath: package.folder, tmbDirectoryName: package.name) { protected.insert(path) }
        }
        for row in library.unreadableRows {
            guard let folder = row.folderPath, let name = row.tmbDirectoryName, !name.isEmpty else { continue }
            let actual = key(folder, name)
            protected.insert(actual)
            let literal = root.appendingPathComponent(folder).appendingPathComponent(name)
            if actual != equivalence.comparisonKey(for: literal.path) || !FileImportService.isManagedPackageName(name)
                || actual.lowercased().contains(".tmb/") {
                hiddenFromWalk.insert(actual)
            }
        }
        // A nested book is not an heir to its parent's record. Keep the
        // parent in place rather than deleting the book inside it.
        for path in Set(owners.keys).union(protected) where path.lowercased().contains(".tmb/") {
            var parent = (path as NSString).deletingLastPathComponent
            while parent.count > 1 {
                if owners[parent] != nil { protected.insert(parent) }
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        sharedKeys = Set(owners.compactMap { path, ids in ids.count > 1 || protected.contains(path) ? path : nil })
    }

    /// Key for a row present at the start of the command.
    func key(_ book: Book) -> String? { keys[book.id] }

    /// Sync must use the original ownership, even after a row has gone.
    func wasShared(_ book: Book) -> Bool { key(book).map(sharedKeys.contains) ?? false }

    /// Remaining owners, excluding the rows this action is taking.
    func needsFiles(of book: Book, excluding ids: Set<UUID>) -> Bool {
        guard let key = key(book), sharedKeys.contains(key) else { return false }
        return protected.contains(key) || owners[key]?.contains(where: { $0 != book.id && !ids.contains($0) }) == true
    }

    /// A directory with a surviving owner must not be swept up when its
    /// containing folder goes to the Trash, even through a different path.
    func containsBook(in folder: URL, remaining: [Book]) -> Bool {
        let prefix = FolderPathEquivalence.library.comparisonKey(for: folder.resolvingSymlinksInPath().path) + "/"
        return hiddenFromWalk.contains { $0.hasPrefix(prefix) }
            || remaining.contains { key($0)?.hasPrefix(prefix) == true }
    }
}

extension Sequence where Element == Book {
    /// Of these books, which all use one package, the one that takes over its record and its pointer when the book that had
    /// them leaves (B328): the one added first, then the one with the lower ID. The order of the rows differs between
    /// devices, and these don't, so every device chooses the same book. Only whole seconds count, since the library's file
    /// and the sync keep no more of a date.
    var heir: Book? {
        /// What the books are put in order by.
        func order(_ book: Book) -> (TimeInterval, String) {
            (book.dateAdded.timeIntervalSince1970.rounded(.down), book.id.uuidString)
        }
        return self.min { order($0) < order($1) }
    }
}

extension Library {
    /// The book `id`, and after it any other whose row names the same package, as an older import or a duplicate could
    /// leave them: what changes its files changes theirs (B342). It goes by the rows alone, like the launch that separates
    /// such books, and looks at no file. Empty where the library has no such book.
    func booksInPackage(of id: UUID) -> [Book] {
        guard let book = books.first(where: { $0.id == id }) else { return [] }
        guard let package = LibraryPackageKey(book) else { return [book] }
        return [book] + books.filter { $0.id != id && LibraryPackageKey($0) == package }
    }
}

extension SyncCenter {
    /// A Mac on 0.6.12 deletes the whole package for a synced removal.
    /// Withhold the receipt for every owner in the original batch, even the
    /// last one. Sync may restore a missing row, but cannot infer a deletion
    /// without a receipt (SyncEngine.record). Incoming removals already have
    /// a stamp, so never issue them again.
    func removing<T>(
        _ book: Book, from source: any SyncLibraryHost, shared: RemovalPackages, fromSync: Bool = false,
        perform: () throws -> T
    ) throws -> T {
        if fromSync || shared.wasShared(book) { return try perform() }
        return try removing(book.id, from: source, perform: perform)
    }
}

/// The two promises a removal question makes about shared files. Keep
/// only the affected IDs while a question is open, not the whole index.
struct RemovalSharing: Equatable {
    var local = Set<UUID>()
    var staying = Set<UUID>()
    /// Owners that leave before the row that moves with the package.
    var earlier = Set<UUID>()

    /// A removal that becomes local or keeps more files is safe. The
    /// opposite could take the only copy here or on another device.
    @MainActor func stillHolds(for books: some Collection<Book>, in library: LibraryViewModel) -> Bool {
        // Two previously separate books can now have only one recoverable
        // record. One previously separate book can only gain protection.
        guard !local.isEmpty || books.count > 1 else { return true }
        let now = library.removalSharing(books)
        return local.isSubset(of: now.local) && staying.isSubset(of: now.staying) && now.earlier.isSubset(of: earlier)
    }
}

extension LibraryViewModel {
    /// Only a complete selection of the owners can take their files.
    /// One copy for every collection, as for `deletionMessage`.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    func removalSharing(_ books: some Collection<Book>) -> RemovalSharing {
        let own = books.compactMap { bookByID($0.id) }.filter { !$0.isFeedItem }
        guard !own.isEmpty else { return RemovalSharing() }
        let packages = RemovalPackages(library)
        let going = Set(own.map(\.id))
        var result = RemovalSharing()
        var seen = Set<String>()
        for book in own.reversed() where packages.wasShared(book) {
            result.local.insert(book.id)
            if packages.needsFiles(of: book, excluding: going) {
                result.staying.insert(book.id)
            } else if let key = packages.key(book), !seen.insert(key).inserted {
                result.earlier.insert(book.id)
            }
        }
        return result
    }

    /// Whether the files of every one of `books` stay when they are removed.
    /// The question then speaks of no Trash and no Recently Deleted.
    func allFilesStay(removing books: [Book]) -> Bool {
        !books.isEmpty && removalSharing(books).staying.count == books.count
    }

    /// Replacement has already taken the old row out. Include it in the
    /// comparison so its former package gets the same protection as Remove.
    func isPackageNamed(like former: Book) -> Bool {
        var snapshot = library
        let probe = former.withID(UUID())
        snapshot.books.append(probe)
        return RemovalPackages(snapshot).wasShared(probe)
    }

    /// Makes the package that `former` shared, and has left, the other
    /// book's: its record may still name `former`, which a rebuilt index
    /// would then list again in the other's place. Text edited by hand is in
    /// the one content.md, so the mark that keeps it goes along. The record
    /// is written at once: until then the package holds the place and the
    /// bookmarks of a book that is gone, and nothing of the one that stays.
    ///
    /// The package's pointer needs the sync folder, which has the list of the
    /// other book's files. So the next sync hands it to the same book (B328).
    func handOverPackage(of former: Book, packages: RemovalPackages) {
        guard let key = packages.key(former),
              let heir = library.books.filter({ packages.key($0) == key && FileImportService.namesManagedPackage($0) }).heir
        else { return }
        updateBook(id: heir.id) { $0.editedText = $0.editedText ?? former.editedText }
        LibraryPersistenceService.writePendingBookInfoNow(bookID: heir.id)
    }

    /// A conversion or audio edit may retire the old file. Update the
    /// other rows before saving the index. An edit also changes the sound
    /// and its fingerprint even if the file keeps its name (B321).
    func haveSharingBooksFollow(_ book: Book, toFile path: String, index: BookContentIndex, editedHash: String? = nil) {
        for row in rowsSharingContent(of: book) {
            library.books[row].filePath = path
            if let editedHash {
                library.books[row].takeEditedAudioHash(editedHash)
                library.books[row].home.readingTexts().remove(bookID: library.books[row].id)
            }
            library.books[row].applyContentAnalysis(index, cacheFormatVersion: nil)
        }
    }

    /// Two rows in one package can still name different files. Compare
    /// the relative names under the volume's rule, even after a sync has
    /// already taken the old file away.
    func rowsSharingContent(of book: Book) -> [Int] {
        guard FileImportService.namesManagedPackage(book), let key = LibraryPackageKey(book) else { return [] }
        let rule = FolderPathEquivalence.library
        let file = book.fileInPackage, leaf = (book.filePath as NSString).lastPathComponent
        let package = book.tmbDirectory
        return library.books.indices.filter { row in
            let other = library.books[row]
            guard other.id != book.id, let otherKey = LibraryPackageKey(other),
                  rule.areEquivalent((other.filePath as NSString).lastPathComponent, leaf) else { return false }
            if other.filePath == book.filePath && !book.filePath.isEmpty { return true }
            return (otherKey == key || FileImportService.isSameItem(other.tmbDirectory, package))
                && (rule.areEquivalent(other.fileInPackage, file) || FileImportService.isSameItem(other.bookFileURL, book.bookFileURL))
        }
    }

    /// Takes `book` out of the library with its files or, while another book
    /// uses them too, without them (B322): its row goes, and the package is
    /// the other's alone. The last of them takes the files along. A removal
    /// that a sync brings goes the same way, so a device where two books
    /// share a package keeps it when another, where each has its own,
    /// removes one of them.
    /// - Parameters:
    ///   - shared: Ownership when this batch began.
    ///   - removed: Rows already removed successfully in this batch.
    ///   - fromSync: Whether the removal has its stamp already. Reissuing it
    ///     could outweigh a later recovery on the other device.
    ///   - delete: Deletes the Mac's package; a test gives its own.
    /// - Returns: Whether the files stayed.
    func removeWithFiles(
        _ book: Book, shared: RemovalPackages, removed: Set<UUID>, fromSync: Bool = false, pending: inout [UUID],
        delete: (Book) throws -> Void = { try FileImportService.deleteBookPackage($0) }
    ) throws -> Bool {
        let wasShared = shared.wasShared(book)
        let filesStay = shared.needsFiles(of: book, excluding: removed)
        // A pending move to Recently Deleted can reconcile only its own
        // row. Persist the earlier owners' departures before the sole copy
        // moves, or a restart would leave them pointing into an empty folder.
        // The first owner may also have left in a separate command whose
        // index write failed. In memory the book is already the sole owner.
        if !filesStay && (wasShared || PersistenceFailureCenter.shared.unsavedFailures().contains { $0.key == .libraryIndex }) {
            let saveIndex = recentlyDeleted?.saveIndex ?? LibraryPersistenceService.saveAndWait
            guard saveIndex(library) else { throw MoveToLibraryError.libraryUnavailable }
        }
        try SyncCenter.shared.removing(book, from: self, shared: shared, fromSync: fromSync) {
            try takePackage(book, leavingIt: filesStay, pending: &pending, delete: delete)
        }
        removeDeletedBook(book)
        if filesStay { handOverPackage(of: book, packages: shared) }
        return filesStay
    }

    /// Both the folder loop and all single and multiple removals use this
    /// boundary. The phone keeps packages, including cloud placeholders.
    /// - Parameter leavingIt: Whether the package stays where it is, another
    ///   book's; only the saves of `book` into it end.
    private func takePackage(_ book: Book, leavingIt: Bool, pending: inout [UUID], delete: (Book) throws -> Void) throws {
        try requireNothingWrites(into: book)
        // The place that its reader saved as it closed goes with it: a
        // package can come back, from the Trash too.
        if !leavingIt { LibraryPersistenceService.writePendingBookInfoNow(bookID: book.id) }
        guard let bin = recentlyDeleted else {
            // Even a missing phone model must never fall back to unlink.
            guard !ThisDevice.isPhone else { throw CocoaError(.fileWriteUnknown) }
            if leavingIt { _ = LibraryPersistenceService.leaveSharedPackage(of: book) } else { try delete(book) }
            return
        }
        guard !book.isFeedItem, !LibraryPersistenceService.areIndexWritesSuspended else {
            throw MoveToLibraryError.libraryUnavailable
        }
        // A reader closes first. A download, render or transcription that
        // still owns the package must finish before we can move it.
        if isBookOpenNow(book.id) { throw FeedDownloadInUseError(title: book.title, use: .openInReader) }
        guard !isBookBusyForSync(book.id) else { throw LibraryEditFailure(message: RecentlyDeletedWording.busy) }
        if leavingIt {
            _ = LibraryPersistenceService.leaveSharedPackage(of: book)
            return
        }
        // A restored iPhone's row names its file where the app's folder
        // was before. Launch names it anew only for a package that is
        // there, and a book that another device has removed since gets no
        // placeholder (B173): without this its row could never go.
        var book = book
        if MaintenanceFileAccess.live.isGone(book.tmbDirectory) { book.nameFile(in: book.tmbDirectory) }
        let folderID = library.folders.first { $0.fullPath == book.folderPath }?.id
        // Removing the row withdraws its outstanding retry. Leave both
        // the original and the retry in place until the edit is safe.
        if let failure = PersistenceFailureCenter.shared.unsavedFailures().first(where: { $0.key == .book(book.id) }) {
            throw LibraryEditFailure(message: failure.sentence)
        }
        do {
            let id = try bin.store.put(book, folderID: folderID, retention: RecentlyDeletedBooks.retention)
            pending.append(id)
        } catch {
            throw LibraryEditFailure(message: RecentlyDeletedWording.problem(error))
        }
    }

    /// One index write for the batch. If it fails, the files and the
    /// pending receipts stay together for reconciliation.
    func saveRemoval(_ pending: [UUID], handedOver: Bool = false) {
        guard let bin = recentlyDeleted, !pending.isEmpty else {
            // On a syncing Mac, finish the index before returning from the
            // command. A launch with the old row must treat it as a survivor.
            // A separate command may take the last owner immediately.
            // Don't leave earlier owners in a debounced index meanwhile.
            if handedOver || SyncCenter.shared.maySendRemovals(from: self) {
                let saveIndex = recentlyDeleted?.saveIndex ?? LibraryPersistenceService.saveAndWait
                _ = saveIndex(library)
            }
            else { save() }
            return
        }
        defer { bin.refresh() }
        guard bin.saveIndex(library) else { return }
        for id in pending {
            do { try bin.store.commit(id) }
            catch { presentAlert(RecentlyDeletedWording.problem(error)) }
        }
    }

    /// Retry the index write before allowing either action to consume a
    /// pending receipt. A failed retry leaves the package available.
    private func settleRemovals(_ entries: [RecentlyDeleted.Entry], in bin: RecentlyDeletedBooks) throws {
        let pending = entries.filter(\.pending)
        guard !pending.isEmpty else { return }
        guard bin.saveIndex(library) else { throw MoveToLibraryError.libraryUnavailable }
        for entry in pending { try bin.store.commit(entry.id) }
    }

    /// Restores just the copies named at activation. A conflict leaves the
    /// original entry visible and reports why it stayed. Publish the same
    /// Book ID as an ordinary addition, which records presence for sync.
    func recoverBooks(_ entries: [RecentlyDeleted.Entry]) -> [String] {
        guard let bin = recentlyDeleted else { return [] }
        if bin.applyingSync { return [RecentlyDeletedWording.syncing] }
        if let busy = StorageBoundary.shared.heldFor { return [StorageBusyError(reason: busy).localizedDescription] }
        guard !LibraryPersistenceService.areIndexWritesSuspended else { return [MoveToLibraryError.libraryUnavailable.localizedDescription] }
        guard !entries.contains(where: { bin.erasing.contains($0.id) }) else { return [RemovalText.libraryChanged] }
        do { try settleRemovals(entries, in: bin) }
        catch { bin.refresh(); return [RecentlyDeletedWording.problem(error)] }
        var reports: [String] = []
        var restored: [UUID] = []
        var proposed = library
        var batch = RecentlyDeleted.Recovery(library)
        for entry in entries {
            guard let record = entry.record else { reports.append(RecentlyDeletedWording.damaged); continue }
            let title = record.book.title
            do {
                guard let book = try bin.store.recover(entry.id, in: &batch) else {
                    let name = proposed.books.first { $0.id == record.book.id }?.title ?? title
                    reports.append(ImportProgressWording.alreadyInLibrary(title, listedAs: name))
                    continue
                }
                // Deliberately allow duplicates by hash under distinct IDs.
                proposed.books.append(book)
                restored.append(entry.id)
                let destination = book.folderPath.isEmpty ? FolderNavigationWording.libraryName : book.folderPath
                let result = RecentlyDeletedWording.recovered(title, in: destination)
                reports.append(SentenceWording.joined([result, RecentlyDeletedWording.availability(entry)].compactMap { $0 }))
                LibraryPersistenceService.saveBookInfo(for: book, asMerged: true)
            } catch { reports.append(SentenceWording.labelled(title, RecentlyDeletedWording.problem(error))) }
        }
        if !restored.isEmpty {
            library = proposed
            if bin.saveIndex(library) {
                for id in restored {
                    do { try bin.store.finish(id) }
                    catch { reports.append(RecentlyDeletedWording.problem(error)) }
                }
            }
        }
        bin.refresh()
        return reports
    }
}

extension LibraryViewModel {
    /// Gives back the books `ids`, which a merge is about to add to the
    /// library, from Recently Deleted, as Recover does. They were removed
    /// here, and something keeps them: a later change on another device, a
    /// large removal held back, or a stop before the removal was recorded.
    /// A placeholder would take their IDs, so Recover would refuse, and an
    /// edit not yet uploaded would expire with the only copy of it.
    /// Returns whether any is in the library now, for the merge to be made
    /// again from its row.
    func returnRemovedBooks(_ ids: Set<UUID>) async -> Bool {
        guard let bin = recentlyDeleted, !ids.isEmpty else { return false }
        let disk = bin.store
        let copies = (try? await OffMainWork.runThrowing { try disk.copies(of: ids) }) ?? []
        guard maySyncNow else { return false }
        let free = copies.filter { !bin.erasing.contains($0.id) }
        if !free.isEmpty { _ = recoverBooks(free) }
        return library.books.contains { ids.contains($0.id) }
    }

    /// The UI has one way to erase by hand, after explicit confirmation.
    /// A damaged receipt is not required to release its occupied space.
    func eraseConfirmed(_ copies: [RecentlyDeleted.Entry]) async -> [String] {
        guard let bin = recentlyDeleted else { return [] }
        do { try settleRemovals(copies, in: bin) }
        catch { bin.refresh(); return [RecentlyDeletedWording.problem(error)] }
        let messages = await bin.erase(copies)
        bin.refresh()
        return messages
    }
}
