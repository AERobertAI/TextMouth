import Combine
import Foundation
import TextMouthBase

/// One snapshot for the two ways into Recently Deleted. Only the
/// directories are authoritative. A scan already under way yields to the
/// next, so an older scan cannot put a recovered book back on the screen.
@MainActor
final class RecentlyDeletedBooks: ObservableObject {
    @Published private(set) var entries: [RecentlyDeleted.Entry] = []
    @Published private(set) var problem: String?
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
        guard erasing.isDisjoint(with: ids) else { return [PhoneLibraryEditWording.changed] }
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
            case .failure(let error): failures.append("\(title): \(RecentlyDeletedWording.problem(error))")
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
        [CountWording.books(entries.count), StorageWording.size(entries.reduce(0) { $0 + $1.bytes })]
            .joined(separator: ", ")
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
                if generation == token { entries = rows.filter { !erasing.contains($0.id) } }
            } catch {
                if generation == token { problem = RecentlyDeletedWording.problem(error) }
            }
        }
    }
}

extension LibraryViewModel {
    /// A single-row question can outlive the book or its download.
    /// Accept a newer reading position, but never a replacement or a
    /// feed item that became a library book under the same ID.
    func confirmedPhoneBook(_ requested: Book) -> Book? {
        guard let current = bookByID(requested.id), PhoneLibraryEdit.sameBook(current, requested) else { return nil }
        return current
    }

    /// A legacy package can still have two owners if launch could not
    /// separate it. Moving either row would strand the other. Check once
    /// per batch, including packages belonging to an unreadable row.
    func sharedPhonePackages() -> Set<String> {
        guard recentlyDeleted != nil else { return [] }
        let kept = library.keptRowPackages
        var seen = Set<String>()
        var shared = Set<String>()
        for book in library.books where !book.isFeedItem {
            let key = RecentlyDeleted.Recovery.key(book)
            if !seen.insert(key).inserted || kept.owns(folderPath: book.folderPath, tmbDirectoryName: book.tmbDirectoryName) {
                shared.insert(key)
            }
        }
        return shared
    }

    /// Recheck every entry point before closing a reader. In particular
    /// a refused export must not stop a book playing behind Settings.
    func phoneRemovalRefusal(_ book: Book, shared: Set<String>) -> String? {
        guard recentlyDeleted != nil, !book.isFeedItem else { return nil }
        if shared.contains(RecentlyDeleted.Recovery.key(book)) {
            return "\(book.title): \(PhoneLibraryEditWording.changed)"
        }
        if let reason = PhoneLibraryEdit.fileRefusal(
            for: [book], moving: false, transcribing: TranscribedBooks.shared.transcribingBookID,
            exporting: BookExportModel.booksBeingExported, cloud: { BookCloudStates.shared.state(of: $0) }
        ) { return reason }
        if let reason = textEncodingChangeRefusal(of: book) { return reason }
        if audioEditActivity.isBeingEdited(book.id) || textEditSessions.isEditing(book.id)
            || BookManifestEditSessions.shared.isEditing(book.id) || booksBeingFreed.contains(book.id) {
            return "\(book.title): \(RecentlyDeletedWording.busy)"
        }
        return nil
    }

    /// Both the folder loop and all single and multiple removals use this
    /// boundary. The phone keeps packages, including cloud placeholders.
    func takePackage(_ book: Book, pending: inout [UUID]) throws {
        guard let bin = recentlyDeleted else {
            // Even a missing phone model must never fall back to unlink.
            guard !ThisDevice.isPhone else { throw CocoaError(.fileWriteUnknown) }
            try FileImportService.deleteBookPackage(book)
            return
        }
        guard !book.isFeedItem, !LibraryPersistenceService.areIndexWritesSuspended else {
            throw MoveToLibraryError.libraryUnavailable
        }
        // A reader closes first. A download, render or transcription that
        // still owns the package must finish before we can move it.
        if isBookOpenNow(book.id) { throw FeedDownloadInUseError(title: book.title, use: .openInReader) }
        guard !isBookBusyForSync(book.id) else { throw PhoneLibraryEditFailure(message: RecentlyDeletedWording.busy) }
        let folderID = library.folders.first { $0.fullPath == book.folderPath }?.id
        LibraryPersistenceService.writePendingBookInfoNow(bookID: book.id)
        // Removing the row withdraws its outstanding retry. Leave both
        // the original and the retry in place until the edit is safe.
        if let failure = PersistenceFailureCenter.shared.unsavedFailures().first(where: { $0.key == .book(book.id) }) {
            throw PhoneLibraryEditFailure(message: failure.sentence)
        }
        do {
            let id = try bin.store.put(book, folderID: folderID, retention: RecentlyDeletedBooks.retention)
            pending.append(id)
        } catch {
            throw PhoneLibraryEditFailure(message: RecentlyDeletedWording.problem(error))
        }
    }

    /// One index write for the batch. If it fails, the files and the
    /// pending receipts stay together for reconciliation.
    func saveRemoval(_ pending: [UUID]) {
        guard let bin = recentlyDeleted, !pending.isEmpty else { save(); return }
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
        guard !entries.contains(where: { bin.erasing.contains($0.id) }) else { return [PhoneLibraryEditWording.changed] }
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
                let destination = book.folderPath.isEmpty ? PhoneAppWording.libraryTitle : book.folderPath
                let result = RecentlyDeletedWording.recovered(title, in: destination)
                reports.append(SentenceWording.joined([result, RecentlyDeletedWording.availability(entry)].compactMap { $0 }))
                LibraryPersistenceService.saveBookInfo(for: book, asMerged: true)
            } catch { reports.append("\(title): \(RecentlyDeletedWording.problem(error))") }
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
