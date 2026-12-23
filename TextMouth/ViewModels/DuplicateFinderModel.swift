import Combine
import Foundation
import os
import TextMouthBase
import TextMouthParsers

/// What Find Duplicate Books knows and does on both platforms: the criteria
/// checked, the last scan's groups and the page of them shown, the books
/// selected, and their removal. The Mac's sheet (`DuplicateFinderView`) and
/// the iPhone's (`PhoneDuplicateFinderView`) draw it.
@MainActor
final class DuplicateFinderModel: ObservableObject {
    /// A removal waiting for confirmation: the books it captured when it was
    /// requested, the groups it leaves without a book, the words of the
    /// question, and whether sync was on, which takes the books from the
    /// other devices too. The message names a book of theirs that plays,
    /// which stops on the iPhone (`LibraryViewModel.deletionMessage(_:deleting:)`).
    struct PendingRemoval {
        let bookIDs: Set<UUID>
        let emptied: [DuplicateGroup]
        let wording: RemovalWording
        let syncIsOn: Bool
        /// The question's message.
        let question: String
    }

    /// The criteria checked.
    @Published private(set) var activeFilters: Set<DuplicateFilter> = [.md5Hash]
    /// The books selected for removal.
    @Published var selectedForRemoval: Set<UUID> = []
    /// The groups the last scan found, kept until the next: a selection
    /// doesn't scan again.
    @Published private(set) var scanResults: [DuplicateGroup] = []
    /// The page of `scanResults` shown (`DuplicateGroupPages`), from 0.
    @Published private(set) var pageIndex = 0
    /// Whether a scan has been made with the criteria checked.
    @Published private(set) var hasScanned = false
    /// Whether the ISBNs are being read, before the scan they're for.
    @Published private(set) var isLoadingISBNs = false
    /// How many EPUBs the last scan by ISBN skipped: only their files name
    /// one, and those are in the cloud.
    @Published private(set) var skippedInCloud = 0
    /// Whether the last scan compared any book: one that has what every
    /// criterion checked compares.
    @Published private(set) var comparedBooks = true
    /// The removal waiting for the listener's answer.
    @Published private(set) var pendingRemoval: PendingRemoval?
    /// What the last removal did.
    @Published private(set) var removalOutcome: OperationOutcome?

    /// The library scanned and removed from.
    private let library: LibraryViewModel
    /// Says what a removal did.
    private let sayOutcome: (String) -> Void
    /// Whether sync is on now.
    private let syncIsOn: () -> Bool
    /// The ISBNs read so far, of the books whose rows have none.
    private var isbnCache = DuplicateISBNCache()

    /// A finder over `library`.
    /// - Parameters:
    ///   - sayOutcome: Says what a removal did, once the question has closed,
    ///     which would cut the words off (REV11 F6). The iPhone gives its own,
    ///     which also waits for focus to return.
    ///   - syncIsOn: Whether sync is on now; a test gives its own.
    init(
        library: LibraryViewModel,
        sayOutcome: @escaping (String) -> Void = { VoiceOverAnnouncer.announceAfterSheetCloses($0, from: nil) },
        syncIsOn: @escaping () -> Bool = { SyncCenter.shared.status.isOn }
    ) {
        self.library = library
        self.sayOutcome = sayOutcome
        self.syncIsOn = syncIsOn
    }

    // MARK: - The Criteria

    /// Checks or unchecks `filter`. The results and the selection belonged to
    /// the criteria as they were, so both go.
    func setFilter(_ filter: DuplicateFilter, isOn: Bool) {
        if isOn {
            activeFilters.insert(filter)
        } else {
            activeFilters.remove(filter)
            if filter == .isbn { isbnCache = DuplicateISBNCache() }
        }
        hasScanned = false
        scanResults = []
        pageIndex = 0
        selectedForRemoval = []
    }

    // MARK: - The Scan

    /// Whether a scan can be started: some criterion is checked, and no
    /// scan is still reading ISBNs.
    var canScan: Bool { !activeFilters.isEmpty && !isLoadingISBNs }

    /// Start a scan and say what it found. A scan by ISBN first brings the
    /// ISBN cache up to date with the library: it reads the EPUBs added or
    /// changed since the last scan, and only those (B36).
    func performScan() {
        let books = library.booksForDuplicateScan
        let toRead = activeFilters.contains(.isbn) ? isbnCache.booksToRead(in: books) : []
        guard !toRead.isEmpty else {
            skippedInCloud = 0
            runScan()
            return
        }
        isLoadingISBNs = true
        Task { [weak self] in
            let isbns = await Self.loadISBNs(from: toRead)
            // The finder goes with its sheet. What was found for one closed meanwhile isn't said over the next screen.
            guard let self else { return }
            // No answer means that the file is in the cloud. The next scan asks again.
            let read = toRead.filter { isbns[$0.id] != nil }
            isbnCache.update(keeping: books, read: read, isbns: isbns)
            skippedInCloud = toRead.count - read.count
            isLoadingISBNs = false
            runScan()
        }
    }

    /// Run the duplicate scan and cache results. A scan the user asked for
    /// shows its first page of groups and says what it found. The scan made
    /// again `afterRemoval` stays quiet, since the removal's outcome is
    /// announced instead, and keeps the list where it was: on the page now
    /// holding the group that headed the page shown.
    private func runScan(afterRemoval: Bool = false) {
        let headingGroupID = afterRemoval ? shownGroups.first?.id : nil
        let books = library.booksForDuplicateScan
        isbnCache.update(keeping: books)
        let isbns = isbnCache.isbns
        scanResults = DuplicateFinderEngine.findDuplicates(books: books, filters: activeFilters, isbnCache: isbns)
        comparedBooks = books.contains {
            DuplicateFinderEngine.key(of: $0, filters: activeFilters, isbnCache: isbns) != nil
        }
        selectedForRemoval = DuplicateRemoval.stillShown(selectedForRemoval, in: scanResults)
        pageIndex = afterRemoval ? pages.page(keeping: headingGroupID, of: scanResults, orElse: pageIndex) : 0
        hasScanned = true
        if !afterRemoval {
            // VoiceOver stays on the scan button as the results appear below it.
            VoiceOverAnnouncer.announce(resultLine)
        }
    }

    /// What the last scan found, as it is shown and said.
    var resultLine: String {
        DuplicateFinderWording.scanResult(
            groupCount: scanResults.count, compared: comparedBooks, skipped: skippedInCloud
        )
    }

    /// The ISBNs of `books` (`DuplicateISBNCache.booksToRead`), as
    /// `readISBN(of:)` gives them. A book whose file is in the cloud is left
    /// out. As many files are read at once as there are cores, and never on
    /// Swift's own threads (`OffMainWork`): thousands of reads there hold up a
    /// sync, a download and every timer until the last one ends.
    private static func loadISBNs(from books: [Book]) async -> [UUID: String] {
        await OffMainWork.run {
            let isbns = OSAllocatedUnfairLock(initialState: [UUID: String]())
            DispatchQueue.concurrentPerform(iterations: books.count) { index in
                let book = books[index]
                guard let isbn = autoreleasepool(invoking: { readISBN(of: book) }) else { return }
                isbns.withLock { $0[book.id] = isbn }
            }
            return isbns.withLock { $0 }
        }
    }

    /// The ISBN of `book`, an EPUB whose row has none: the one in its record,
    /// while that is of the same file, or else the one in its file, the only
    /// place that names it for a synced book this device never opened (FR91).
    /// It is "" when there is none or the file can't be read, and nil when
    /// the file is in the cloud, since nothing is downloaded for a scan.
    nonisolated private static func readISBN(of book: Book) -> String? {
        DatalessFiles.withoutDownloading {
            let record = TextMouthPaths.bookInfoPath(in: book.tmbDirectory)
            if let known = try? BookInfo.decodeRecordFile(Data(contentsOf: record)).metadata,
               known.md5Hash == book.md5Hash, let isbn = known.isbn { return isbn }
            do {
                return try LibraryBookInfoReader.system.readEPUBMetadata(book.bookFileURL).isbn
            } catch {
                return RereadFailure(error, reading: book, stampedBefore: nil, access: .live) == .inCloud ? nil : ""
            }
        }
    }

    // MARK: - Pages

    /// The pages the scan's groups are shown in.
    var pages: DuplicateGroupPages {
        DuplicateGroupPages(groups: scanResults)
    }

    /// The indices of the groups on the page shown.
    var shownRange: Range<Int> {
        pages.groupIndices(onPage: pageIndex)
    }

    /// The groups on the page shown.
    var shownGroups: [DuplicateGroup] {
        Array(scanResults[shownRange])
    }

    /// The line saying which groups are shown, while there are pages.
    var pageLine: String {
        DuplicateFinderWording.pageLine(groups: shownRange, of: scanResults.count)
    }

    /// Turns `offset` pages on, back for a negative one, and says which
    /// groups are shown now, since VoiceOver stays on the button pressed.
    func turnPage(by offset: Int) {
        pageIndex = pages.clamped(pageIndex + offset)
        VoiceOverAnnouncer.announce(pageLine)
    }

    // MARK: - Removal

    /// The books selected for removal that are still in the library.
    var selectedBooks: [Book] {
        library.library.books.filter { selectedForRemoval.contains($0.id) }
    }

    /// Removes the selected books, first asking when `preferences` say so.
    func requestRemoval(preferences: RemovalPreferences) {
        let books = selectedBooks
        guard !books.isEmpty else { return }
        let bookIDs = Set(books.map(\.id))
        switch DuplicateRemoval.firstStep(removing: books, preferences: preferences) {
        case .confirm(let wording):
            let emptied = emptiedGroups(by: bookIDs)
            let syncIsOn = self.syncIsOn()
            let question = DuplicateRemoval.question(for: wording, emptying: emptied, syncIsOn: syncIsOn)
            pendingRemoval = PendingRemoval(
                bookIDs: bookIDs, emptied: emptied, wording: wording, syncIsOn: syncIsOn,
                question: library.deletionMessage(question, deleting: books)
            )
        case .removeNow:
            // No question names the groups left without a book. The list does, and it still shows a copy that a sync took.
            let listed = Set(scanResults.flatMap(\.books).map(\.id))
            remove(bookIDs, emptying: DuplicateRemoval.emptiedGroups(by: selectedForRemoval, among: scanResults, present: listed))
        }
    }

    /// The question has closed, whatever the answer. The selection stays.
    func dropPendingRemoval() {
        pendingRemoval = nil
    }

    /// The groups of the last scan that keep no book once `bookIDs` go, as
    /// the library is now.
    private func emptiedGroups(by bookIDs: Set<UUID>) -> [DuplicateGroup] {
        DuplicateRemoval.emptiedGroups(by: bookIDs, among: scanResults, present: Set(library.library.books.map(\.id)))
    }

    /// Removes the books the question asked about, once the answer is yes. It
    /// was given for what the question said of the other devices, so nothing
    /// goes once sync has gone on or off since, as in the Library's Edit Mode.
    func confirm(_ removal: PendingRemoval) {
        guard removal.syncIsOn == syncIsOn() else {
            finish(with: .failure(RemovalText.libraryChanged))
            return
        }
        remove(removal.bookIDs, emptying: removal.emptied)
    }

    /// Removes the books, and shows and says what happened. When the library
    /// is no longer what the listener chose from (`listHolds`), nothing goes,
    /// and the new scan shows what is left.
    /// - Parameter expected: The groups that keep no book, as the question or
    ///   the list said.
    private func remove(_ bookIDs: Set<UUID>, emptying expected: [DuplicateGroup]) {
        finish(with: listHolds(for: bookIDs, emptying: expected)
            ? DuplicateRemoval.remove(bookIDs, from: library)
            : .failure(RemovalText.libraryChanged))
    }

    /// Whether the last scan still holds for the removal of `bookIDs`. A sync
    /// can have changed a group of theirs since:
    /// - It took the copy that was to stay. The last one would then go, and
    ///   its group isn't among those `expected` to keep none.
    /// - It put another edition under the same row (B127). The group may hold
    ///   no copies any more, and the book selected may be the only one of its
    ///   edition.
    ///
    /// A scan can also have ended since the question was asked, and no longer
    /// list a book at all.
    private func listHolds(for bookIDs: Set<UUID>, emptying expected: [DuplicateGroup]) -> Bool {
        let isbns = isbnCache.isbns
        /// The file of `book`, and what a scan compares it by.
        func facts(_ book: Book) -> [String]? {
            DuplicateFinderEngine.key(of: book, filters: activeFilters, isbnCache: isbns).map { $0 + [book.md5Hash] }
        }
        let touched = scanResults.filter { $0.books.contains { bookIDs.contains($0.id) } }.flatMap(\.books)
        return bookIDs.isSubset(of: touched.map(\.id))
            && emptiedGroups(by: bookIDs).map(\.id) == expected.map(\.id)
            && touched.allSatisfy { found in library.bookByID(found.id).map { facts($0) == facts(found) } ?? true }
    }

    /// Keeps `outcome` to be shown and has VoiceOver announce it, and scans
    /// again. A book that stayed in the library keeps its check, to be tried
    /// again, while the new scan still lists it.
    private func finish(with outcome: OperationOutcome) {
        removalOutcome = outcome
        if let message = outcome.message {
            sayOutcome(message)
        }
        runScan(afterRemoval: true)
    }
}
