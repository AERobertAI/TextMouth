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
    var isOpen = false
    private var generation = 0
    private var lastSweep: Date?
    private var sweepRequested = false
    /// During a merge another task can be writing a placeholder before
    /// its row appears. Never install a recovered package underneath it.
    var incoming = Set<UUID>()

    /// The production root follows the phone's current data directory.
    var store: RecentlyDeleted { RecentlyDeleted(root: TextMouthPaths.root) }

    /// Read once for a removal. Older entries keep their own deadlines.
    nonisolated static var retention: BookRetention { BookRetention.read(TextMouthRuntime.current.preferences) }

    /// The count and total include damaged entries.
    var summary: String {
        [CountWording.books(entries.count), StorageWording.size(entries.reduce(0) { $0 + $1.bytes })]
            .joined(separator: ", ")
    }

    /// A launch or foreground turn may sweep, but only outside the list,
    /// and no more than once per elapsed day.
    func maySweep(at now: Date) -> Bool {
        guard !isOpen, lastSweep.map({ now.timeIntervalSince($0) >= 86_400 }) ?? true else { return false }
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
                    for row in rows where !row.pending && row.record?.daysLeft(at: now) == 0 {
                        do { try disk.erase(row.id, expiredAt: now) }
                        catch { problem = error.localizedDescription }
                    }
                    if rows.contains(where: { !$0.pending && $0.record?.daysLeft(at: now) == 0 }) {
                        rows = try await OffMainWork.runThrowing { try disk.entries() }
                    }
                }
                if generation == token { entries = rows }
            } catch {
                if generation == token { problem = error.localizedDescription }
            }
        }
    }
}

extension LibraryViewModel {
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
            throw CocoaError(.fileWriteNoPermission)
        }
        // A reader closes first. A download, render or transcription that
        // still owns the package must finish before we can move it.
        guard !isBookBusyForSync(book.id) else { throw POSIXError(.EBUSY) }
        let folderID = library.folders.first { $0.fullPath == book.folderPath }?.id
        LibraryPersistenceService.writePendingBookInfoNow(bookID: book.id)
        let id = try bin.store.put(book, folderID: folderID, retention: RecentlyDeletedBooks.retention)
        pending.append(id)
    }

    /// One index write for the batch. If it fails, the files and the
    /// pending receipts stay together for reconciliation.
    func saveRemoval(_ pending: [UUID]) {
        guard let bin = recentlyDeleted, !pending.isEmpty else { save(); return }
        defer { bin.refresh() }
        guard bin.saveIndex(library) else { return }
        for id in pending {
            do { try bin.store.commit(id) }
            catch { presentAlert(error.localizedDescription) }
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
        if let busy = StorageBoundary.shared.heldFor { return [StorageBusyError(reason: busy).localizedDescription] }
        guard !LibraryPersistenceService.areIndexWritesSuspended else { return [CocoaError(.fileWriteNoPermission).localizedDescription] }
        do { try settleRemovals(entries, in: bin) }
        catch { bin.refresh(); return [error.localizedDescription] }
        var reports: [String] = []
        var restored: [UUID] = []
        var proposed = library
        for entry in entries {
            guard let record = entry.record else { reports.append(RecentlyDeletedWording.damaged); continue }
            let title = record.book.title
            do {
                guard !bin.incoming.contains(record.book.id),
                      let book = try bin.store.recover(entry.id, into: &proposed) else {
                    let name = proposed.books.first { $0.id == record.book.id }?.title ?? title
                    reports.append(ImportProgressWording.alreadyInLibrary(title, listedAs: name))
                    continue
                }
                restored.append(entry.id)
                let destination = book.folderPath.isEmpty ? PhoneAppWording.libraryTitle : book.folderPath
                reports.append(RecentlyDeletedWording.recovered(title, in: destination))
                LibraryPersistenceService.saveBookInfo(for: book, asMerged: true)
            } catch { reports.append("\(title): \(error.localizedDescription)") }
        }
        if !restored.isEmpty {
            library = proposed
            if bin.saveIndex(library) {
                for id in restored {
                    do { try bin.store.finish(id) }
                    catch { reports.append(error.localizedDescription) }
                }
            }
        }
        bin.refresh()
        return reports
    }
}

extension LibraryViewModel {
    /// The UI has one way to erase by hand, after explicit confirmation.
    /// A damaged receipt is not required to release its occupied space.
    func eraseConfirmed(_ copies: [RecentlyDeleted.Entry]) -> [String] {
        guard let bin = recentlyDeleted else { return [] }
        do { try settleRemovals(copies, in: bin) }
        catch { bin.refresh(); return [error.localizedDescription] }
        var removed: [String] = []
        var failures: [String] = []
        for copy in copies {
            let title = copy.record?.book.title ?? RecentlyDeletedWording.damaged
            do {
                try bin.store.erase(copy.id)
                removed.append(title)
            } catch { failures.append("\(title): \(error.localizedDescription)") }
        }
        bin.refresh()
        guard !removed.isEmpty else { return failures }
        let wording = RemovalWording(.deletePermanently, count: removed.count, title: removed.first)
        return [wording.completionMessage] + failures
    }
}
