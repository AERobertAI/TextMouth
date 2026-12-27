import Foundation
import TextMouthBase
import TextMouthFeeds

// MARK: - The Loop Every Schedule Runs On (FR03, FR69)

/// The loop the feed engine's scheduled refreshes and the scheduled reloads
/// of books from web addresses both run on, so its rules are written once:
/// one piece of work every interval while TextMouth runs, on the main actor,
/// none while Low Power Mode is on, until the next interval, and none once
/// the task is cancelled.
enum ScheduleLoop {
    /// Starts the loop.
    /// - Parameters:
    ///   - interval: The seconds between two pieces of work.
    ///   - firstWait: The seconds before the first piece of work, when
    ///     sooner than a whole interval; nil waits a whole interval first.
    ///   - sleep: Waits; cancelling the task ends the wait by throwing.
    ///   - isLowPowerMode: Whether Low Power Mode is on now.
    ///   - putOffNote: The debug log's trace line for a turn put off by
    ///     Low Power Mode, in English.
    ///   - work: One turn's work; false ends the loop (its owner is gone).
    /// - Returns: The loop's task, which its owner cancels to stop it.
    @MainActor
    static func start(
        every interval: TimeInterval,
        firstAfter firstWait: TimeInterval? = nil,
        sleep: @escaping @Sendable (Duration) async throws -> Void,
        isLowPowerMode: @escaping @Sendable () -> Bool,
        putOffNote: String,
        work: @escaping @MainActor () async -> Bool
    ) -> Task<Void, Never> {
        Task { @MainActor in
            var wait = firstWait ?? interval
            while !Task.isCancelled {
                do {
                    try await sleep(.seconds(wait))
                } catch {
                    return
                }
                wait = interval
                guard !Task.isCancelled else { return }
                if isLowPowerMode() {
                    DiagnosticLog.trace(.feeds, putOffNote)
                    continue
                }
                guard await work() else { return }
            }
        }
    }
}

// MARK: - Scheduled Reloads of Books From Web Addresses (FR69)

/// Reloads, by itself, the books whose web record asks for it (Book
/// Settings' Reload pop-up, `WebReloadChoice`, stored as
/// `WebSource.reloadHours`), and fetches the books another device schedules
/// that this one has yet to fetch (`Book.awaitsFirstWebLoad`).
///
/// It rides on the feed engine's own environment and loop
/// (`FeedEnvironment`, `ScheduleLoop`), so the rules are the feeds': it looks
/// a minute after launch, as the feeds refresh at launch, and every quarter
/// hour after; it runs only while TextMouth runs, never in a process hosting
/// tests unless a test asks, never in Low Power Mode, never on a network
/// with data limits (the fetch is discretionary), and one book at a time.
/// It never touches a book
/// that is open, being edited, exported, or transcribed
/// (`LibraryViewModel.isBookBusyForSync(_:)`): that book waits for a later
/// turn. A failure keeps the copy, records why, and says nothing aloud;
/// three in a row mark the book's row (`WebSource.couldNotBeReloaded`).
///
/// On the iPhone it runs while the app is open, as the feeds' schedule does.
@MainActor
final class WebReloadScheduler {
    /// How often the loop looks for books that are due: often enough for a
    /// book reloaded every hour to be asked within the quarter hour.
    static let lookInterval: TimeInterval = 15 * 60

    /// How long after it starts the loop first looks: a minute, once the
    /// launch's own work is under way, as the feeds refresh at launch, so a
    /// session shorter than a quarter of an hour (often so on the iPhone)
    /// still reloads the books that fell due while TextMouth was closed,
    /// and a book another device added is fetched soon after it arrives.
    static let firstLookDelay: TimeInterval = 60

    /// What the scheduler takes of the feed engine's environment
    /// (`FeedEnvironment`): its clock, its wait, its Low Power Mode check,
    /// its network, and whether it works on its own. A test gives its own.
    struct Environment {
        /// The time now.
        var now: @Sendable () -> Date
        /// Waits between two looks; cancelling the waiting task ends the wait by throwing.
        var sleep: @Sendable (Duration) async throws -> Void
        /// Whether Low Power Mode is on, which puts a turn off.
        var isLowPowerMode: @Sendable () -> Bool
        /// The network the addresses are asked through.
        var network: FeedNetwork
        /// Whether the loop runs by itself: never in a process hosting tests.
        var worksOnItsOwn: Bool

        /// The feed engine's own.
        init(_ feeds: FeedEnvironment) {
            self.init(
                now: feeds.now, sleep: feeds.sleep, isLowPowerMode: feeds.isLowPowerMode,
                network: feeds.network, worksOnItsOwn: feeds.worksOnItsOwn
            )
        }

        /// One made of its parts, as a test makes it.
        init(
            now: @escaping @Sendable () -> Date,
            sleep: @escaping @Sendable (Duration) async throws -> Void,
            isLowPowerMode: @escaping @Sendable () -> Bool,
            network: FeedNetwork,
            worksOnItsOwn: Bool
        ) {
            self.now = now
            self.sleep = sleep
            self.isLowPowerMode = isLowPowerMode
            self.network = network
            self.worksOnItsOwn = worksOnItsOwn
        }
    }

    /// What the scheduler works with.
    private let environment: Environment
    /// The loop, while it runs.
    private var loop: Task<Void, Never>?
    /// Whether a pass over the due books is under way, so two never overlap.
    private var isReloading = false

    /// A scheduler working with `environment`, the feed engine's.
    convenience init(environment: FeedEnvironment) {
        self.init(Environment(environment))
    }

    /// A scheduler working with `environment`.
    init(_ environment: Environment) {
        self.environment = environment
    }

    /// Starts the loop over `library`'s books, once; nothing in a process
    /// hosting tests (`FeedEnvironment.worksOnItsOwn`).
    func start(library: LibraryViewModel) {
        guard loop == nil, environment.worksOnItsOwn else { return }
        loop = ScheduleLoop.start(
            every: Self.lookInterval,
            firstAfter: Self.firstLookDelay,
            sleep: environment.sleep,
            isLowPowerMode: environment.isLowPowerMode,
            putOffNote: "scheduled reloads put off while Low Power Mode is on" // l10n: no (debug log text)
        ) { [weak self, weak library] in
            guard let self, let library else { return false }
            await self.reloadDueBooks(in: library)
            return true
        }
    }

    /// Stops the loop, as when a test ends.
    func stop() {
        loop?.cancel()
        loop = nil
    }

    /// The books of `library` whose scheduled reload is due at `now`, in
    /// the library's order: scheduled, due by their interval, and not in
    /// use (open, edited, exported, transcribed, or downloading).
    func dueBooks(in library: LibraryViewModel, at now: Date) -> [Book] {
        library.library.libraryBooks.filter { book in
            guard book.offersWebReload, let source = book.webSource, source.isDue(at: now) else { return false }
            return !library.isBookBusyForSync(book.id)
        }
    }

    /// One turn of the loop: reloads each due book of `library`, one at a
    /// time, as TextMouth's own work (`WebReloadOrigin.scheduled`). Stops at
    /// the first book that is put off (offline, a network with data limits,
    /// the library's own work, or the book taken up by the listener while it
    /// was fetched): the rest would mostly be put off too, and all wait for
    /// the next turn, a quarter of an hour on, with nothing recorded.
    /// - Returns: the books a reload was tried for, with what each came to.
    @discardableResult
    func reloadDueBooks(in library: LibraryViewModel) async -> [(bookID: UUID, outcome: WebReloadOutcome)] {
        guard !isReloading else { return [] }
        isReloading = true
        defer { isReloading = false }
        var tried: [(bookID: UUID, outcome: WebReloadOutcome)] = []
        for book in dueBooks(in: library, at: environment.now()) {
            // Asked again now: an earlier book's reload took time, and this one may have been opened meanwhile,
            // or the answer about its archive stood for it too.
            let now = environment.now()
            guard !Task.isCancelled, library.bookByID(book.id)?.webSource?.isDue(at: now) == true,
                  !library.isBookBusyForSync(book.id) else { continue }
            let outcome = await library.reloadFromWeb(bookID: book.id, network: environment.network, now: now, origin: .scheduled)
            tried.append((book.id, outcome))
            switch outcome {
            case .cancelled:
                // A stop is no failed attempt against the book's address.
                continue
            case .kept(let said) where said.isEmpty:
                // Put off, by the network or by the library: nothing recorded, and no other book is asked this turn.
                return tried
            case .kept:
                // A failing address waits a whole interval, through relaunches too (`WebSource.lastFailed`).
                library.updateBook(id: book.id) { $0.webSource?.lastFailed = now }
            case .unchanged, .updated, .asks:
                // A reload that reached the address cleared the failures with its record (`unchanged`, `replace`).
                break
            }
        }
        return tried
    }
}

// MARK: - A Reloaded File in Its Book's Place (FR69)

/// A reload's new file put in the place of its book's own file, for the
/// re-read of a book a reader has open (`TextRereadChoice.reloadedFile`):
/// the old file waits aside, in the download's own folder, until the
/// re-read commits (`finish()`) or fails (`putBack()`), so a failure leaves
/// the book exactly as it was.
struct ReloadedBookFile {
    /// Where the book's file is.
    let place: URL
    /// Where the file the reload replaced waits.
    let aside: URL

    /// Copies the book's file at `place` aside, into the folder holding
    /// `newFile`, and moves `newFile` into its place, under the book's own file
    /// name, so the row's path stands. It is on the disk first (B174), and the
    /// book has a whole file at every moment.
    /// - Throws: the file system's error, with the book's file where it was.
    static func install(_ newFile: URL, inPlaceOf place: URL) throws -> ReloadedBookFile {
        let aside = newFile.deletingLastPathComponent().appendingPathComponent("replaced-" + UUID().uuidString) // l10n: no (a working file's name)
        try FileManager.default.copyItem(at: place, to: aside)
        do {
            try move(newFile, over: place)
        } catch {
            // The copy of a file locked in the Finder is locked as well.
            SavedFile.unlock(aside)
            try? FileManager.default.removeItem(at: aside)
            throw error
        }
        return ReloadedBookFile(place: place, aside: aside)
    }

    /// Puts the replaced file back in the book's place, over the new one. The
    /// new one stays there where that fails: before, it was deleted first, and
    /// the book was then left without any file (B253).
    func putBack() {
        do {
            try Self.move(aside, over: place)
        } catch {
            DiagnosticLog.event(
                .storage, "WEB_RELOAD_NOT_PUT_BACK: \(place.lastPathComponent): \(ErrorLogDescription.logDescription(of: error))"
            )
        }
    }

    /// Moves `file` to `place`, over the file there, in one step and once it is
    /// on the disk. From another volume, as a download for a library on an
    /// external disk is, it is first copied beside `place`, under a hidden name.
    /// - Throws: the file system's error, with the file at `place` as it was.
    private static func move(_ file: URL, over place: URL) throws {
        try SavedFile.flushAllToDisk(at: file)
        do {
            try SavedFile.renameReplacing(file, place)
        } catch POSIXError.EXDEV {
            let copy = place.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).reloaded") // l10n: no (a working file's name)
            defer { try? FileManager.default.removeItem(at: copy) }
            try FileManager.default.copyItem(at: file, to: copy)
            try SavedFile.flushAllToDisk(at: copy)
            try SavedFile.renameReplacing(copy, place)
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Lets the replaced file go: the re-read committed the new one.
    func finish() {
        try? FileManager.default.removeItem(at: aside)
    }
}
