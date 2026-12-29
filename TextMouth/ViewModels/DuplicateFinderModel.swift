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
    /// other devices too. The message says what of theirs stops and closes
    /// (`LibraryViewModel.deletionMessage(_:deleting:)`).
    struct PendingRemoval {
        let bookIDs: Set<UUID>
        let emptied: [DuplicateGroup]
        let wording: RemovalWording
        let syncIsOn: Bool
        let sharing: RemovalSharing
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
    /// Whether files are being compared, at the scan's beginning.
    @Published private(set) var isComparingFiles = false
    /// Whether that takes long enough to be said and shown, and the scan
    /// button now stops it.
    @Published private(set) var canStopComparing = false
    /// The books the last scan skipped because their files are in the cloud:
    /// by Identical File those that may be a copy, and by ISBN those whose
    /// ISBN only their files name.
    private var booksInCloud: Set<UUID> = []
    /// How many they are.
    var skippedInCloud: Int { booksInCloud.count }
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
    /// What the files held that the last scan compared, by book.
    private var comparedFiles: [UUID: ComparedFiles] = [:]
    /// Stops the comparison under way, if there is one.
    private var comparison: ImportCancellation?
    /// Reads a book's files; a test gives its own.
    private let readFiles: FileReader

    /// Reads what a book's files hold, asking the check it is given whether
    /// to go on.
    typealias FileReader = @Sendable (Book, () throws -> Void) throws -> BookFileReading.Outcome

    /// What a book's files held, and the row they were read for.
    private struct ComparedFiles: Sendable {
        let book: Book
        let outcome: BookFileReading.Outcome

        /// What they held, when they could be read.
        var reading: BookFileReading? {
            guard case .read(let reading) = outcome else { return nil }
            return reading
        }

        /// Whether `row` still names the files read. Another place read in
        /// the book changes nothing about them.
        func describes(_ row: Book) -> Bool {
            row.id == book.id && row.md5Hash == book.md5Hash && row.bookFileURL == book.bookFileURL
        }
    }

    /// What a comparison found.
    private struct Comparison: Sendable {
        /// What the books' files hold, by book.
        var files: [UUID: ComparedFiles] = [:]
        /// The books whose row has certainly another file's checksum, each with its own file's.
        var wrongChecksums: [(book: Book, own: String)] = []
    }

    /// A finder over `library`.
    /// - Parameters:
    ///   - sayOutcome: Says what a removal did, once the question has closed,
    ///     which would cut the words off (REV11 F6). The iPhone gives its own,
    ///     which also waits for focus to return.
    ///   - syncIsOn: Whether sync is on now; a test gives its own.
    ///   - readFiles: Reads a book's files.
    init(
        library: LibraryViewModel,
        sayOutcome: @escaping (String) -> Void = { VoiceOverAnnouncer.announceAfterSheetCloses($0, from: nil) },
        syncIsOn: (() -> Bool)? = nil,
        readFiles: @escaping FileReader = { try BookFileReading.read($0, check: $1) }
    ) {
        self.library = library
        self.sayOutcome = sayOutcome
        self.syncIsOn = syncIsOn ?? { SyncCenter.shared.maySendRemovals(from: library) }
        self.readFiles = readFiles
    }

    /// The sheet closed: a comparison still reading has nobody to tell.
    deinit { comparison?.cancel() }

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

    /// Whether a scan is still reading files or ISBNs.
    var isScanning: Bool { isComparingFiles || isLoadingISBNs }

    /// Whether a scan can be started: some criterion is checked, and no
    /// scan is under way.
    var canScan: Bool { !activeFilters.isEmpty && !isScanning }

    /// Whether the scan button takes a press. It isn't dimmed for the moment
    /// that most comparisons take, in which a press does nothing.
    var canPressScanButton: Bool { canScan || isComparingFiles }

    /// The scan button: starts a scan, or stops the long comparison under
    /// way. One button does both, so VoiceOver stays where it is.
    func pressScanButton() {
        if canStopComparing {
            stopComparing()
            VoiceOverAnnouncer.announce(LibraryComparisonWording.stoppedSentence)
        } else {
            performScan()
        }
    }

    /// Start a scan and say what it found.
    ///
    /// Identical File first compares the files of the books that may be the
    /// same by their rows (`compareFiles`). A scan by ISBN then brings the
    /// ISBN cache up to date with the library: it reads the EPUBs added or
    /// changed since the last scan, and only those (B36).
    func performScan() {
        guard canScan else { return }
        booksInCloud = []
        compareFiles(until: ImportCancellation())
    }

    /// The books whose files say whether they are the same: those that the
    /// checksums in the rows group with another, by the other criteria too.
    /// An ISBN is left out, since it is read only later.
    private var booksToCompare: [Book] {
        guard activeFilters.contains(.md5Hash) else { return [] }
        return DuplicateFinderEngine.findDuplicates(
            books: library.booksForDuplicateScan, filters: activeFilters.subtracting([.isbn]), isbnCache: [:]
        ).flatMap(\.books)
    }

    /// Reads the files of `booksToCompare` off the main thread, and then goes
    /// on with the scan.
    ///
    /// The checksum in a row can be another file's, and by it alone the last
    /// copy of a book passed for a copy (B254). A row found to have a wrong
    /// one gets its own file's. That can make it a match for another book, so
    /// the books are then looked at once more; those already read are only
    /// asked for their sizes and times.
    private func compareFiles(until cancellation: ImportCancellation) {
        let books = booksToCompare
        guard !books.isEmpty else {
            comparedFiles = [:]
            stopComparing()
            readISBNs()
            return
        }
        if comparison == nil {
            isComparingFiles = true
            comparison = cancellation
            sayComparing(cancellation)
        }
        let known = comparedFiles, readFiles = self.readFiles
        Task { [weak self] in
            let found = await Self.compare(books, known: known, reading: readFiles, until: cancellation)
            // The finder goes with its sheet, and the listener can stop the comparison.
            guard let self, self.comparison === cancellation, let found else { return }
            self.comparedFiles = found.files
            for wrong in found.wrongChecksums {
                library.correctChecksum(of: wrong.book, to: wrong.own)
            }
            guard found.wrongChecksums.isEmpty else {
                compareFiles(until: cancellation)
                return
            }
            booksInCloud.formUnion(found.files.values.filter { $0.outcome == .inCloud }.map(\.book.id))
            stopComparing()
            readISBNs()
        }
    }

    /// Ends the comparison under way. What the last scan found stays shown.
    private func stopComparing() {
        comparison?.cancel()
        comparison = nil
        isComparingFiles = false
        canStopComparing = false
    }

    /// Says and shows, once the comparison has taken a second, what takes so
    /// long, and lets the scan button stop it.
    private func sayComparing(_ cancellation: ImportCancellation) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, self.comparison === cancellation else { return }
            canStopComparing = true
            VoiceOverAnnouncer.announce(DuplicateFinderWording.comparingFiles)
        }
    }

    /// What the files of `books` hold; nil once `cancellation` ends
    /// it. A book's files are read again only if they changed since `known`.
    /// One book is read after the other: two on one disk are no faster.
    ///
    /// Whether a row's checksum is another file's is found out here too,
    /// since that can take a whole book unpacked, and would hold up VoiceOver
    /// on the main thread.
    private static func compare(
        _ books: [Book], known: [UUID: ComparedFiles], reading readFiles: @escaping FileReader,
        until cancellation: ImportCancellation
    ) async -> Comparison? {
        await OffMainWork.run {
            var compared = Comparison()
            for book in books {
                if let known = known[book.id], known.describes(book), known.reading?.isCurrent(for: book) == true {
                    compared.files[book.id] = known
                    continue
                }
                let outcome = try? autoreleasepool {
                    try readFiles(book) { if cancellation.isCancelled { throw ImportCancelled() } }
                }
                guard let outcome else { return nil }
                compared.files[book.id] = ComparedFiles(book: book, outcome: outcome)
            }
            let held = Set(compared.files.values.compactMap(\.reading?.checksum))
            for files in compared.files.values {
                guard !cancellation.isCancelled else { return nil }
                guard let reading = files.reading, autoreleasepool(invoking: {
                    reading.verdict(on: files.book, isHeldElsewhere: { held.contains(files.book.md5Hash) })
                }) == .isAnothers else { continue }
                compared.wrongChecksums.append((files.book, reading.checksum))
            }
            return compared
        }
    }

    /// The digests of `books` whose files were compared and are still named
    /// by their rows, or nil while Identical File isn't checked.
    private func digests(of books: [Book]) -> [UUID: String]? {
        guard activeFilters.contains(.md5Hash) else { return nil }
        return Dictionary(books.compactMap { book in
            guard let files = comparedFiles[book.id], files.describes(book), let reading = files.reading else { return nil }
            return (book.id, reading.digest)
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Brings the ISBN cache up to date, and shows what the scan found.
    private func readISBNs() {
        let books = library.booksForDuplicateScan
        let toRead = activeFilters.contains(.isbn) ? isbnCache.booksToRead(in: books) : []
        guard !toRead.isEmpty else {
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
            booksInCloud.formUnion(Set(toRead.map(\.id)).subtracting(read.map(\.id)))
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
        let digests = self.digests(of: books)
        scanResults = DuplicateFinderEngine.findDuplicates(
            books: books, filters: activeFilters, isbnCache: isbns, digests: digests
        )
        // A checksum no other row has says that the book is no copy, without its file being read.
        comparedBooks = books.contains { book in
            (comparedFiles[book.id] == nil || digests?[book.id] != nil || digests == nil)
                && DuplicateFinderEngine.key(of: book, filters: activeFilters, isbnCache: isbns) != nil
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

    /// Whether the selected books can be removed now. While a scan is under
    /// way, the list still shows what the one before it found.
    var canRemove: Bool { !isScanning && !selectedBooks.isEmpty }

    /// Removes the selected books, first asking when `preferences` say so.
    func requestRemoval(preferences: RemovalPreferences) {
        guard canRemove else { return }
        let books = selectedBooks
        let bookIDs = Set(books.map(\.id))
        switch DuplicateRemoval.firstStep(removing: books, preferences: preferences) {
        case .confirm(let wording):
            let emptied = emptiedGroups(by: bookIDs)
            let syncIsOn = self.syncIsOn()
            let sharing = library.removalSharing(books)
            let choice = sharing.staying.count == books.count ? RemovalWording(.keepFiles, books: books) : wording
            let question = DuplicateRemoval.question(
                for: choice, emptying: emptied, syncIsOn: syncIsOn, shared: !sharing.local.isEmpty
            )
            pendingRemoval = PendingRemoval(
                bookIDs: bookIDs, emptied: emptied, wording: choice, syncIsOn: syncIsOn,
                sharing: sharing, question: library.deletionMessage(question, deleting: books, sharing: sharing, syncIsOn: syncIsOn)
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
        remove(removal.bookIDs, emptying: removal.emptied, confirmed: removal)
    }

    /// Removes the books, and shows and says what happened. When the library
    /// is no longer what the listener chose from (`listRefusal`), nothing goes,
    /// and the new scan shows what is left.
    /// - Parameter expected: The groups that keep no book, as the question or
    ///   the list said.
    private func remove(_ bookIDs: Set<UUID>, emptying expected: [DuplicateGroup], confirmed: PendingRemoval? = nil) {
        let books = library.library.books.filter { bookIDs.contains($0.id) }
        let sync = confirmed?.syncIsOn ?? syncIsOn()
        let sharing = confirmed?.sharing ?? library.removalSharing(books)
        // An offer of the Trash never allows a permanent deletion, even
        // when the preference changes before the removal can finish.
        let promisedTrash = (confirmed?.wording.mode ?? library.removalPreferences.deletionMode) == .moveToTrash
        library.whenReadyForRemoval(of: books, checking: { [self] in
            // A second device can take the other copy before the listener
            // answers, or sync can start while a conversion finishes.
            guard sync == syncIsOn(), !promisedTrash || library.removalPreferences.movesToTrash,
                  sharing.stillHolds(for: books, in: library) else {
                finish(with: .failure(RemovalText.libraryChanged))
                return false
            }
            if let refusal = listRefusal(for: bookIDs, emptying: expected, syncIsOn: sync) {
                finish(with: .failure(refusal))
                return false
            }
            return true
        }) { [self] in
            finish(with: DuplicateRemoval.remove(bookIDs, from: library))
        }
    }

    /// Why the last scan no longer permits removing `bookIDs`, if so. A sync
    /// can have changed a group of theirs since:
    /// - It took the copy that was to stay. The last one would then go, and
    ///   its group isn't among those `expected` to keep none.
    /// - It put another edition under the same row (B127). The group may hold
    ///   no copies any more, and the book selected may be the only one of its
    ///   edition.
    ///
    /// By Identical File the files themselves must still be the ones
    /// compared (B254).
    ///
    /// A scan can also have ended since the question was asked, and no longer
    /// list a book at all.
    private func listRefusal(for bookIDs: Set<UUID>, emptying expected: [DuplicateGroup], syncIsOn: Bool) -> String? {
        let isbns = isbnCache.isbns
        /// The file of `book`, and what a scan compares it by.
        func facts(_ book: Book) -> [String]? {
            DuplicateFinderEngine.key(of: book, filters: activeFilters, isbnCache: isbns).map { $0 + [book.md5Hash] }
        }
        /// Whether the files of `book` are the ones compared.
        func isAsCompared(_ book: Book) -> Bool {
            guard activeFilters.contains(.md5Hash) else { return true }
            guard let files = comparedFiles[book.id], files.describes(book) else { return false }
            return files.reading?.isCurrent(for: book) == true
        }
        let touched = scanResults.filter { $0.books.contains { bookIDs.contains($0.id) } }
        let books = touched.flatMap(\.books)
        guard bookIDs.isSubset(of: books.map(\.id)),
              emptiedGroups(by: bookIDs).map(\.id) == expected.map(\.id),
              books.allSatisfy({ found in
                  library.bookByID(found.id).map { facts($0) == facts(found) && isAsCompared($0) } ?? true
              }) else { return RemovalText.libraryChanged }

        // A surviving row needs a whole copy. A selected one needs
        // protection even when only part of the book is left.
        let emptied = Set(expected.map(\.id))
        for group in touched where !emptied.contains(group.id) {
            /// Check the current rows, including a download restored since the question opened (B173).
            func hasFiles(selected: Bool) -> Bool {
                group.books.contains { found in
                    guard bookIDs.contains(found.id) == selected, let row = library.bookByID(found.id) else { return false }
                    if selected && MaintenanceFileAccess.live.mayLoseLocalContent(of: row) { return true }
                    return BookFileReading.hasContent(row, syncIsOn: syncIsOn, storeID: SyncCenter.shared.storeID, in: library.library)
                }
            }
            if !hasFiles(selected: false) && hasFiles(selected: true) {
                return DuplicateFinderWording.noFilesToKeep(in: group.matchKey)
            }
        }
        return nil
    }

    /// Keeps `outcome` to be shown and has VoiceOver announce it, and scans
    /// again. A book that stayed in the library keeps its check, to be tried
    /// again, while the new scan still lists it.
    private func finish(with outcome: OperationOutcome) {
        removalOutcome = outcome
        if let message = outcome.message {
            sayOutcome(message)
        }
        // Files changed since they were compared match nothing until the next scan reads them. Listed as they were, their
        // books would be refused again and again.
        comparedFiles = comparedFiles.keepingEntries { id, files in
            guard let reading = files.reading, let row = library.bookByID(id) else { return true }
            return reading.isCurrent(for: row)
        }
        runScan(afterRemoval: true)
    }
}
