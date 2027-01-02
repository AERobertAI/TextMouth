import Foundation
import os
import TextMouthBase

// MARK: - Books Not on This Device (FR43, section 6)

/// A book another device added looks like a cloud book here: its package is a
/// placeholder (its record and a pointer naming files that are away), so it
/// shows In Cloud, Download Now and the reader's download view fetch it with
/// Cancel and Try Again, and maintenance leaves it alone. Every other book is
/// answered by the live storage, unchanged.
///
/// Downloading goes through `SyncCenter`, which fetches from the sync folder
/// and checks each blob. The state of a fetch in progress or failed is kept
/// here, since a placeholder's own files can't say it. Two fetches of one
/// book never run at once: a download's fetch begins only once the fetch of
/// that book asked for before it has stopped, its work and not only its
/// progress (B51).
final class StoreBookStorage: BookCloudStorage {
    /// Fetches a placeholder's files, telling `progress` after each, in the caller's task: cancelling the task stops
    /// the fetch, and the fetcher returns or throws only once the fetch has stopped.
    typealias Fetcher = @Sendable (
        BookPackage, _ progress: @escaping @Sendable (BookDownloadProgress) -> Void
    ) async throws -> Void

    /// What this storage knows of a book it is fetching or has failed to fetch.
    private enum Phase: Sendable {
        case fetching(BookDownloadProgress)
        case failed(String)
    }

    /// The task that runs a download's fetch, with the token that names it in `lastFetches`.
    private struct Fetch: Sendable {
        let token: UUID
        let task: Task<Void, Never>
    }

    /// The live storage, which answers for every book that is on this device.
    private let live: any BookCloudStorage
    /// Fetches a placeholder; the center's by default.
    private let fetcher: Fetcher
    /// Removes a whole book's files once the store is proven to hold them (FR46); the center's by default.
    private let remover: @Sendable (BookPackage, _ mayDownload: Bool) async throws -> Void
    /// Whether sync is on: no pointer is read while it is not (R1, R2).
    private let isSyncOn: @Sendable () -> Bool
    /// Whether files of the package at a URL are away: asked as a download is asked for, and again when its turn
    /// comes. A test brings the files between the two (B52).
    private let filesAreAway: @Sendable (URL) -> Bool
    /// The fetches in progress or failed, by book ID.
    private let phases = OSAllocatedUnfairLock(initialState: [UUID: Phase]())
    /// The last download asked for of each book whose task has not finished, by book ID: the next download of that
    /// book waits for it before it fetches, and the task finishes only once its fetch has stopped. Two fetches of one
    /// package at once would both move its files in and write its pointer: one's move can fail on a file the other
    /// has just moved in, a late pointer can undo a newer one, and the late end of one clears the other's phase.
    private let lastFetches = OSAllocatedUnfairLock(initialState: [UUID: Fetch]())

    /// Wraps the live storage; fetches and removals go through `SyncCenter`. A test gives its own.
    init(
        wrapping live: any BookCloudStorage,
        isSyncOn: @escaping @Sendable () -> Bool = { SyncActivity.isOn },
        filesAreAway: @escaping @Sendable (URL) -> Bool = { SyncPlaceholder.filesAreAway($0) },
        fetcher: @escaping Fetcher = { try await SyncCenter.fetch($0, progress: $1) },
        remover: @escaping @Sendable (BookPackage, Bool) async throws -> Void = { try await SyncCenter.removeDownload($0, mayDownload: $1) }
    ) {
        self.live = live
        self.isSyncOn = isSyncOn
        self.filesAreAway = filesAreAway
        self.fetcher = fetcher
        self.remover = remover
    }

    // MARK: The library's questions

    func libraryLocation() -> StorageLocation { live.libraryLocation() }

    func state(of package: BookPackage) -> BookCloudState {
        placeholderState(of: package) ?? live.state(of: package)
    }

    func state(of package: BookPackage, in location: StorageLocation) -> BookCloudState {
        placeholderState(of: package) ?? live.state(of: package, in: location)
    }

    /// The state of a book with files away, or nil for a book that is whole here.
    private func placeholderState(of package: BookPackage) -> BookCloudState? {
        guard isSyncOn() else { return nil }
        switch phases.withLock({ $0[package.bookID] }) {
        case .fetching(let progress): return .downloading(progress)
        case .failed(let message): return .downloadFailed(message)
        case nil: break
        }
        return SyncPlaceholder.filesAreAway(package.url) ? .inCloud : nil
    }

    func bytesToDownload(of package: BookPackage) -> Int64? {
        guard isSyncOn() else { return live.bytesToDownload(of: package) }
        return StoreFetch.isMissingFiles(package.url) ? StoreFetch.bytesToFetch(package.url) : live.bytesToDownload(of: package)
    }

    func removeDownload(of package: BookPackage) throws {
        try live.removeDownload(of: package)
    }

    /// Frees a synced book's files while it stays in iCloud Drive (FR46): only once the sync folder is proven to
    /// hold every one of them (`StoreRemoval`). A book being fetched now is refused, as one open is. With sync off the
    /// live storage answers, as it does for every library not synced.
    func removeDownloadAsync(of package: BookPackage, mayDownload: Bool) async throws {
        guard isSyncOn() else {
            // A library in a cloud folder is the live storage's. A library that is not, with sync off, has no copy in
            // any folder to prove: it is refused, never reported removed when nothing was.
            if live.libraryLocation().isCloud { try live.removeDownload(of: package); return }
            throw BookCloudError.syncRemoval(.notBackedUp)
        }
        if case .fetching? = phases.withLock({ $0[package.bookID] }) { throw BookCloudError.bookInUse }
        do {
            try await remover(package, mayDownload)
        } catch let refusal as SyncRemovalRefusal {
            throw BookCloudError.syncRemoval(refusal)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as BookCloudError {
            throw error
        } catch {
            // Never the system's words, which can name a file of the book.
            throw BookCloudError.syncRemoval(.couldNotRemove(""))
        }
    }

    // MARK: Downloading

    /// A placeholder's download fetches it, once the download of the same book asked for before it has finished
    /// (`lastFetches`), which is once that download's fetch has stopped. A reader asked to load again cancels its
    /// download and asks for a new one at once, while the cancelled fetch can still be finishing the file under way
    /// (`SyncCenter.fetch`): the new fetch waits for that. The download's own stream ends as soon as it is let go.
    ///
    /// A book that its web address brings needs no sync: with sync off, only its marker is looked for (B196).
    func download(_ package: BookPackage) -> AsyncThrowingStream<BookDownloadProgress, Error> {
        guard isSyncOn() ? filesAreAway(package.url) : SyncPlaceholder.awaitsWebLoad(package.url) else { return live.download(package) }
        let bookID = package.bookID
        return AsyncThrowingStream { continuation in
            let token = UUID()
            // The book's last download is read and this one put in its place under one lock, so each download
            // follows the one asked for just before it.
            let task: Task<Void, Never> = lastFetches.withLock { last in
                let previous = last[bookID]?.task
                let fetchTask = Task {
                    await self.fetch(package, after: previous, into: continuation)
                    // A later download of the book, put in its place meanwhile, stays.
                    self.lastFetches.withLock { current in
                        if current[bookID]?.token == token { current[bookID] = nil }
                    }
                }
                last[bookID] = Fetch(token: token, task: fetchTask)
                return fetchTask
            }
            // Ending the iteration stops the fetch, as the contract says.
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Fetches `package` for one download, handing its progress to `continuation`, once `previous`, the task of the
    /// download of the same book asked for before it, has finished. The fetcher runs in this task and returns or
    /// throws only once its fetch has stopped, so this task, which the book's next download waits for, finishes only
    /// then: the two fetches' work never overlaps. The wait is a task's, never the main thread's.
    ///
    /// A download let go before its turn fetches nothing, and neither does one whose files are here by then: that one
    /// ends finished, with no phase. So every download looks again (B52), also one with none to wait for, since the
    /// download before it can end after `download(_:)` looked and before this one took its place in line. Fetching
    /// again would read the store's manifest once more, which can fail offline, and a web book's first load leaves no
    /// pointer to fetch by. Nor is the live storage asked, as `download(_:)` asks it for a book that is whole: that
    /// first load puts the book in a new package and removes the one this download names.
    private func fetch(
        _ package: BookPackage,
        after previous: Task<Void, Never>?,
        into continuation: AsyncThrowingStream<BookDownloadProgress, Error>.Continuation
    ) async {
        let bookID = package.bookID
        await previous?.value
        guard !Task.isCancelled else {
            continuation.finish(throwing: CancellationError())
            return
        }
        guard filesAreAway(package.url) else {
            // An earlier download's failure says nothing of a book that is whole.
            phases.withLock { $0[bookID] = nil }
            continuation.finish()
            return
        }
        do {
            try await fetcher(package) { progress in
                self.phases.withLock { $0[bookID] = .fetching(progress) }
                continuation.yield(progress)
            }
            phases.withLock { $0[bookID] = nil }
            continuation.finish()
        } catch {
            if Task.isCancelled || error is CancellationError {
                // A download let go ends with no failure recorded, whatever its fetch threw as it stopped.
                phases.withLock { $0[bookID] = nil }
                continuation.finish(throwing: CancellationError())
            } else {
                let mapped = Self.cloudError(for: error)
                phases.withLock { $0[bookID] = .failed(String(describing: mapped)) }
                continuation.finish(throwing: mapped)
            }
        }
    }

    /// Why a fetch stalled, naming iCloud Drive; on a cellular or hotspot connection (or in Low Data Mode) with
    /// section 7's hint to connect to Wi-Fi.
    static func stalledSentence(onCostlyPath: Bool) -> String {
        onCostlyPath ? SyncWording.fetchStalled + " " + SyncWording.fetchCellularHint : SyncWording.fetchStalled
    }

    /// Whether this is the iPhone's app, for the words that name the device.
    private static var isPhone: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    /// The contract's error for a fetch's: offline and stalled keep their own, anything else is the provider's. A copy in
    /// the folder that is damaged, or that lacks a file, is called that (FU94): its bytes have arrived, and the folder is
    /// the right one. The system's own words for a missing file would read out its name, a digest of 64 characters.
    static func cloudError(for error: Error) -> Error {
        // The package moved or changed during the download. A new
        // attempt starts from its current location and pointer.
        if error is StoreFetch.PackageGone || error is StoreFetch.UpdateDeferred {
            // Translators: Last sentence of temporary cloud-operation refusal.
            return BookCloudError.provider(InterfaceText.line("common.tryAgainInAMoment", "Try again in a moment."))
        }
        switch error as? SyncProblem {
        case .offline: return BookCloudError.offline
        case .notDownloaded: return BookCloudError.provider(stalledSentence(onCostlyPath: SyncActivity.pathIsCostly))
        case .some(.folderBusy): return BookCloudError.provider(SyncWording.folderBusy)
        case .some(.damaged): return BookCloudError.provider(SyncWording.fetchDamaged)
        case .some(.deviceFull): return BookCloudError.provider(ImportFailure.outOfSpaceDescription)
        case .some(.laterVersion): return BookCloudError.provider(SyncWording.statusLaterVersion)
        case .some(.anotherStore): return BookCloudError.provider(SyncWording.anotherStore)
        case .some(.notASyncFolder): return BookCloudError.provider(SyncWording.notASyncFolder)
        case .some(.folderMissing): return BookCloudError.provider(SyncWording.statusFolderMissing(device: SyncWording.thisDevice(isPhone: Self.isPhone)))
        case nil where (error as? CocoaError)?.code == .fileReadNoSuchFile: return BookCloudError.provider(SyncWording.fetchIncomplete)
        default: return error
        }
    }
}
