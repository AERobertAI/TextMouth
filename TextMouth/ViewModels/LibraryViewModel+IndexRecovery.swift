import SwiftUI
import TextMouthBase
import TextMouthParsers

/// The library index on disk exists but could not be read. While the model
/// publishes this, the library shown is provisional (rebuilt from the
/// packages and folders on disk) and nothing writes library.json.
struct LibraryIndexRecovery {
    /// The latest failure to read the index; Try Again replaces it.
    var failure: LibraryIndexReadFailure
    /// The result of the last recovery action that did not end recovery,
    /// shown in the recovery sheet until another action runs.
    var lastAttempt: LibraryIndexRecoveryOutcome?
    /// The parts of the library's arrangement, which only the index keeps,
    /// that the provisional library could not take from this session or
    /// from the unreadable index (FR09), which the outcome of saving the
    /// provisional library as the new index names.
    var arrangementNotKept: LibraryIndexArrangement = []
    /// A complete list distinguishes a real empty folder from a directory left by a deletion.
    var hasEveryFolder = false
    /// When sync can date a copy brought back by Try Again, distinguish a change made
    /// during recovery from a value an older package supplied at its start (B120).
    var initialBooks: [Book]? = nil
}

/// The parts of a library's arrangement that only its index, library.json,
/// keeps, and no book's record: the reading list (FR09), and the sort
/// settings of the folders and the views. While the index cannot be read,
/// the provisional library takes each from this session when it holds one,
/// or else from the unreadable index's own bytes, so Rebuild Library Index
/// keeps them (`LibraryViewModel.recoveredArrangement(session:unreadableIndex:)`).
struct LibraryIndexArrangement: OptionSet, Equatable, Sendable {
    let rawValue: Int

    /// The reading list: its books, in its order, and its options.
    static let readingList = LibraryIndexArrangement(rawValue: 1 << 0)
    /// The sort setting saved for each folder and view.
    static let sortSettings = LibraryIndexArrangement(rawValue: 1 << 1)
    /// The episodes and articles on the reading list, when its books came
    /// back from the sync (`LibraryViewModel.takeArrangementFromSync(...)`),
    /// which records no feed item.
    static let listedFeedItems = LibraryIndexArrangement(rawValue: 1 << 2)

    /// The sentence saying that the sync gave back the reading list's books
    /// and no episode or article; nil unless it did. It fits both places
    /// that say it: the recovery sheet, before a rebuild, and the outcome.
    var restoredFromSyncSentence: String? {
        guard contains(.listedFeedItems) else { return nil }
        // Translators: Part of the library index recovery sheet, and of the outcome of saving a rebuilt library index: where the reading list came from, and what may be missing from it.
        return InterfaceText.line("libraryIndexArrangement.restoredFromSync", "TextMouth restored the books on the reading list from the last sync, but not any episodes or articles.")
    }

    /// The sentence saying these parts could not be read in the unreadable
    /// index, named `index` as the sentence's reader knows it: "TextMouth
    /// could not read the reading list or the sort settings in the
    /// previous index."; nil for no part. The recovery sheet and the
    /// outcome of saving the provisional library both say it.
    func notReadSentence(in index: IndexNamed) -> String? {
        // One whole sentence for each set of parts and each way the index is named.
        switch (contains(.readingList), contains(.sortSettings), index) {
        case (true, false, .previous):
            // Translators: Part of the outcome of saving a rebuilt library index: the reading list could not be kept from the old index.
            return InterfaceText.line("libraryIndexArrangement.previous", "TextMouth could not read the reading list in the previous index.")
        case (false, true, .previous):
            // Translators: Part of the outcome of saving a rebuilt library index: the sort settings could not be kept from the old index.
            return InterfaceText.line("libraryIndexArrangement.notRead.previous", "TextMouth could not read the sort settings in the previous index.")
        case (true, true, .previous):
            // Translators: Part of the outcome of saving a rebuilt library index: neither the reading list nor the sort settings could be kept from the old index.
            return InterfaceText.line("libraryIndexArrangement.notRead.settingsPrevious", "TextMouth could not read the reading list or the sort settings in the previous index.")
        case (true, false, .unreadable):
            // Translators: Part of the library index recovery sheet: the reading list could not be read from the unreadable index.
            return InterfaceText.line("libraryIndexArrangement.notRead.unreadable", "TextMouth could not read the reading list in the unreadable index.")
        case (false, true, .unreadable):
            // Translators: Part of the library index recovery sheet: the sort settings could not be read from the unreadable index.
            return InterfaceText.line("libraryIndexArrangement.sortSettingsUnreadable", "TextMouth could not read the sort settings in the unreadable index.")
        case (true, true, .unreadable):
            // Translators: Part of the library index recovery sheet: neither the reading list nor the sort settings could be read from the unreadable index.
            return InterfaceText.line("libraryIndexArrangement.readingAndSortUnreadable", "TextMouth could not read the reading list or the sort settings in the unreadable index.")
        case (false, false, _):
            return nil
        }
    }

    /// How a sentence names the index the parts could not be read from.
    enum IndexNamed {
        /// The index that was there before the rebuilt one was saved.
        case previous
        /// The index the recovery sheet is about, which cannot be read.
        case unreadable
    }
}

/// What a recovery action did, with the sentence that describes it.
enum LibraryIndexRecoveryOutcome: Equatable {
    /// Try Again read the index, and the library is back to normal.
    case restored(bookCount: Int)
    /// Try Again found no index at all any more, so there was nothing left to
    /// protect and the provisional library was saved as the new index;
    /// `notKept` names the parts of the arrangement it could not keep.
    case savedProvisionalLibrary(bookCount: Int, preservedCopy: URL?, notKept: LibraryIndexArrangement = [])
    /// Try Again still could not read the index.
    case stillUnreadable(reason: String)
    /// Rebuild Library Index saved the provisional library as the new index;
    /// `notKept` names the parts of the arrangement it could not keep.
    case rebuilt(bookCount: Int, preservedCopy: URL?, notKept: LibraryIndexArrangement = [])
    /// Rebuild Library Index replaced nothing.
    case rebuildFailed(reason: String)
    /// No recovery was in progress.
    case notRecovering

    /// Plain sentences for VoiceOver and for the recovery sheet. They name
    /// the preserved copy, so it can be found (`LibraryIndexReadFailure.name(of:)`).
    var message: String {
        switch self {
        case .restored(let bookCount):
            // Translators: Outcome of Try Again on the library index recovery sheet: the index could be read. %@ is a count of books, such as "743 books".
            return InterfaceText.line("libraryIndexRecoveryOutcome.restored", "The library index was read successfully. Your library has \(CountWording.books(bookCount)), and changes are being saved again.")
        case .savedProvisionalLibrary(let bookCount, let preservedCopy, let notKept):
            return SentenceWording.joined([
                // Translators: Outcome of the library index recovery when the unreadable index had gone and the rebuilt library was saved as the new index. %@ is a count of books, such as "743 books".
                InterfaceText.line("libraryIndexRecoveryOutcome.savedProvisional", "The unreadable library index is no longer there, so TextMouth saved the library rebuilt from your books as the new index, with \(CountWording.books(bookCount)).")
            ] + Self.followingSentences(notKept: notKept, preservedCopy: preservedCopy))
        case .stillUnreadable(let reason):
            return SentenceWording.joined([
                // Translators: First sentence of the outcome of Try Again on the library index recovery sheet when the index is still unreadable. The reason follows.
                InterfaceText.line("libraryIndexRecoveryOutcome.stillUnreadable", "The library index still could not be read."),
                reason,
            ])
        case .rebuilt(let bookCount, let preservedCopy, let notKept):
            return SentenceWording.joined([
                // Translators: Outcome of Rebuild Library Index. %@ is a count of books, such as "743 books".
                InterfaceText.line("libraryIndexRecoveryOutcome.rebuilt", "The library index was rebuilt with \(CountWording.books(bookCount)).")
            ] + Self.followingSentences(notKept: notKept, preservedCopy: preservedCopy))
        case .rebuildFailed(let reason):
            return SentenceWording.joined([
                // Translators: First sentence of the outcome of Rebuild Library Index when it replaced nothing. The reason follows.
                InterfaceText.line("libraryIndexRecoveryOutcome.rebuildFailed", "The library index was not rebuilt."),
                reason,
            ])
        case .notRecovering:
            // Translators: Outcome of a library index recovery command when no recovery was in progress.
            return InterfaceText.line("libraryIndexRecoveryOutcome.notRecovering", "The library index is already readable.")
        }
    }

    /// The sentences that follow a saved index's first one: what of the
    /// arrangement could not be kept, and where the old index's copy is.
    private static func followingSentences(notKept: LibraryIndexArrangement, preservedCopy: URL?) -> [String] {
        [
            notKept.notReadSentence(in: .previous),
            notKept.restoredFromSyncSentence,
            keptCopySentence(preservedCopy),
        ].compactMap { $0 }
    }

    /// Names the preserved copy of the old index, when there is one.
    private static func keptCopySentence(_ preservedCopy: URL?) -> String? {
        guard let preservedCopy else { return nil }
        // Translators: Part of the outcome of saving a rebuilt library index: where the old index's copy is kept. %@ is the copy's path on a Mac, and its name on an iPhone.
        return InterfaceText.line("libraryIndexRecoveryOutcome.keptCopySentence", "The previous index is kept at \(LibraryIndexReadFailure.name(of: preservedCopy)).")
    }
}

/// The reading list, the sort settings, the folders' rows, and the rows of a
/// newer TextMouth that an index which cannot be read as a whole still holds,
/// read from its bytes on their own (FR09, B98, V03). A part of the index in
/// a layout this version cannot read (one folder, or its list of books when
/// it is not a list) makes the whole index unreadable but leaves these
/// readable; an index cut short, or not JSON at all, gives none. A single
/// book entry this version cannot read, damaged or in a format a later
/// version wrote, no longer makes the index unreadable: its row is kept as it
/// is, unshown (V03, `Library.unreadableRows`).
struct SalvagedLibraryArrangement: Equatable {
    /// The reading list read; the empty list for an index that holds none,
    /// as one written before the list existed; nil when the index holds one
    /// that cannot be read.
    var readingList: ReadingList?
    /// The sort settings read; none for an index that holds none; only the
    /// readable ones when some cannot be read, and nil when none can be.
    var sortSettings: [String: FolderSortSetting]?
    /// The parts the index holds that could not be read, wholly or in part.
    var unread: LibraryIndexArrangement
    /// The folders' rows that can be read, each with its ID and its own
    /// listening options. A folder whose row can't be gets a new one from
    /// the disk, which no part of `unread` names.
    var folders: [BookFolder] = []
    /// False if even one row was lost, or the list could not be read at all.
    var hasEveryFolder = false
    /// The top-level sections of the index that this TextMouth does not
    /// know (V04, `Library.unknownKeys`), kept so that Rebuild Library Index
    /// writes them back; none when the index holds none or gives nothing.
    var unknownSections = UnknownKeys()
    /// The rows of the index's list of books that this TextMouth cannot read
    /// (V03, `Library.unreadableRows`), kept so that no package of theirs is
    /// taken for one that no row lists and Rebuild Library Index writes them
    /// back; nil when the list cannot be read, so what it held is unknown.
    var unreadableRows: [UnreadableLibraryRow]?

    /// Reads the arrangement from `data`, the bytes of an unreadable index,
    /// or from nothing, when no copy of it could be read, which gives
    /// neither part.
    static func read(from data: Data?) -> SalvagedLibraryArrangement {
        guard let data, let fields = try? LibraryPersistenceService.makeIndexDecoder().decode(Fields.self, from: data) else {
            return SalvagedLibraryArrangement(readingList: nil, sortSettings: nil, unread: [.readingList, .sortSettings])
        }
        return SalvagedLibraryArrangement(
            readingList: fields.readingList,
            sortSettings: fields.sortSettings,
            unread: fields.unread,
            folders: fields.folders,
            hasEveryFolder: fields.hasEveryFolder,
            unknownSections: fields.unknownSections,
            unreadableRows: fields.unreadableRows
        )
    }

    /// The parts as an index holds them, each read on its own, so one that
    /// cannot be read never hides another.
    private struct Fields: Decodable {
        var readingList: ReadingList? = ReadingList()
        var sortSettings: [String: FolderSortSetting]? = [:]
        var unread: LibraryIndexArrangement = []
        var folders: [BookFolder] = []
        var hasEveryFolder = false
        var unknownSections = UnknownKeys()
        var unreadableRows: [UnreadableLibraryRow]?

        /// The keys library.json writes them under (`Library.CodingKeys`).
        private enum CodingKeys: String, CodingKey {
            case readingList, folderSortSettings, folders, books
        }

        /// Reads each part present in the index; a missing part, or one
        /// written as null, holds nothing and so loses nothing. The reading
        /// list is read with the keys it does not know, as `Library` reads
        /// it, and the sections of the index this TextMouth does not know
        /// are kept as they are (V04).
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            unknownSections = UnknownKeys(from: decoder, besides: Library.knownKeyNames)
            if Self.holds(.readingList, in: container) {
                readingList = (try? container.decode(WithUnknownKeys<ReadingList>.self, forKey: .readingList))?.value
                if readingList == nil {
                    unread.insert(.readingList)
                }
            }
            if Self.holds(.folderSortSettings, in: container) {
                if let settings = try? container.decode([String: FolderSortSetting].self, forKey: .folderSortSettings) {
                    sortSettings = settings
                } else {
                    // Keep every setting that can be read, and count the
                    // part as not wholly read.
                    let each = try? container.decode([String: Lenient<FolderSortSetting>].self, forKey: .folderSortSettings)
                    sortSettings = each?.compactMapValues(\.value)
                    unread.insert(.sortSettings)
                }
            }
            // One row that can't be read, as of a later layout, may be all
            // that made the index unreadable: it takes no other with it.
            let rows = try? container.decode([Lenient<WithUnknownKeys<BookFolder>>].self, forKey: .folders)
            folders = rows?.compactMap { $0.value?.value } ?? []
            hasEveryFolder = rows?.count == folders.count
            // The books come from their packages, whose records hold their
            // latest state; only the index holds the rows that can't be read.
            if var books = try? container.nestedUnkeyedContainer(forKey: .books) {
                unreadableRows = try? UnreadableLibraryRow.decodeRows(from: &books).unreadable
            }
        }

        /// Whether `container` holds a value other than null for `key`.
        private static func holds(_ key: CodingKeys, in container: KeyedDecodingContainer<CodingKeys>) -> Bool {
            container.contains(key) && (try? container.decodeNil(forKey: key)) != true
        }
    }

    /// A value read if it can be, and nil, without failing, if it cannot.
    private struct Lenient<Value: Decodable>: Decodable {
        let value: Value?

        init(from decoder: Decoder) throws {
            value = try? Value(from: decoder)
        }
    }
}

/// Loading the library index, and recovering when it cannot be read.
extension LibraryViewModel {

    // MARK: - Loading

    /// Reads library.json and runs the startup repair; called once, at
    /// startup (Try Again uses `retryLibraryIndex()`). An unreadable index,
    /// which the service has already preserved and protected by suspending
    /// index writes, puts the model into recovery: the library shown is
    /// rebuilt from disk and the recovery options are presented.
    func loadLibraryIndex() {
        let result = LibraryPersistenceService.load()
        var record: SyncLocalFiles.IndexRecord?
        switch result {
        case .loaded(let loaded):
            record = newerIndexRecord()
            library = record?.restoring(loaded) ?? loaded
        case .missing:
            // No library.json, but each feed's index may be there (FR11).
            library = Library(feedShelf: LibraryPersistenceService.loadFeedShelf())
        case .unreadable(let failure):
            beginIndexRecovery(failure)
        }
        migrateOldBooksIfNeeded(restoring: record)
        // The repair just made a library without an index again from the
        // books on disk, as the provisional one is made.
        if case .missing = result, takeArrangementFromSync(readingList: true) {
            save()
        }
    }

    /// A smaller positive number proves an older copy (B120). An unnumbered
    /// library keeps its choices, but its next save must not look older either.
    private func newerIndexRecord() -> SyncLocalFiles.IndexRecord? {
        let root = TextMouthPaths.root
        let number = LibraryPersistenceService.savedIndexNumber(in: root)
        guard let record = SyncLocalFiles.indexRecord(
            in: root, preferences: TextMouthRuntime.current.preferences, newerThan: number ?? 0
        ), let recorded = record.baseline.indexNumber else { return nil }
        LibraryPersistenceService.continueIndexNumbers(after: recorded)
        return number == nil ? nil : record
    }

    /// Reads library.json again once the data directory is back after it was
    /// lost while TextMouth ran (FR02). The index on disk is authoritative,
    /// as at a launch; the reading progress and moved packages of this
    /// session are carried into it (`carryingRecoverySessionState`), and
    /// then the repair, a save, and the maintenance that waited all run.
    /// An index gone meanwhile leaves this session's library, saved as the
    /// new index, as a fresh start would; one that can't be read enters
    /// recovery, as at launch. When the index was already unreadable before
    /// the loss, recovery's own Try Again reads it.
    func reloadLibraryAfterDataDirectoryReturned() {
        guard indexRecovery == nil else {
            retryLibraryIndex()
            return
        }
        switch LibraryPersistenceService.load() {
        case .loaded(let loaded):
            let record = newerIndexRecord()
            library = Self.carryingRecoverySessionState(from: library, into: record?.restoring(loaded) ?? loaded)
            resumeStartupWork(restoring: record)
        case .missing:
            resumeStartupWork()
        case .unreadable(let failure):
            beginIndexRecovery(failure)
            migrateOldBooksIfNeeded()
        }
    }

    /// Enters recovery for an index that exists but can't be read: the
    /// library shown starts with no books, to be rebuilt from disk by the
    /// repair, and the recovery options are presented.
    ///
    /// The feed items are not in library.json, so its failure loses none of
    /// them (FR11): the rows the model holds stay, on the shelf, and when it
    /// holds none, as at launch, each feed's rows are read from its packages,
    /// whose records hold their latest state, as the provisional library's
    /// books are read from theirs.
    ///
    /// Nor is the arrangement only the index keeps lost (FR09): the reading
    /// list and the sort settings come from this session when it holds
    /// them, as when the data directory came back with an unreadable index,
    /// and otherwise from the unreadable index's preserved bytes, as far as
    /// they can be read (`recoveredArrangement(session:unreadableIndex:)`).
    /// The books adopted from their records keep their IDs, so the list
    /// names them; Rebuild Library Index saves it all.
    ///
    /// The folders' rows come from the same places, for what the disk can't
    /// give back: the ID by which a feed finds its folder, without which it
    /// downloads nothing more, and the folder's own listening options (B98).
    /// So do the rows a newer TextMouth wrote, which are still the user's
    /// (V03), and the sections of the index this one does not know (V04).
    private func beginIndexRecovery(_ failure: LibraryIndexReadFailure) {
        var feedItems = library
        feedItems.shelveFeedItems()
        let heldNone = feedItems.feedShelf.isEmpty && feedItems.feedShelf.indexedFeedIDs.isEmpty
        let arrangement = Self.recoveredArrangement(
            session: library,
            // The bytes that failed, as preserved, or, when no copy could be
            // made, the unreadable file itself, which is only read.
            unreadableIndex: try? Data(contentsOf: failure.quarantineURL ?? failure.indexURL)
        )
        // Recovery is on before the library is emptied, so the sync's
        // `maySyncNow` is false from the first change: an emptied library
        // must never be recorded as the removal of every book (FR43).
        indexRecovery = LibraryIndexRecovery(
            failure: failure, arrangementNotKept: arrangement.notKept, hasEveryFolder: arrangement.hasEveryFolder
        )
        library = Library(
            folders: arrangement.folders,
            folderSortSettings: arrangement.sortSettings,
            readingList: arrangement.readingList,
            feedShelf: heldNone ? LibraryPersistenceService.loadFeedShelf(fromPackages: true) : feedItems.feedShelf,
            unreadableRows: arrangement.unreadableRows
        )
        library.unknownKeys = arrangement.unknownSections
        showIndexRecoveryOptions = true
    }

    /// The arrangement a provisional library starts with: the reading list,
    /// the sort settings, and the folders' rows, and the parts it could not
    /// keep.
    struct RecoveredArrangement: Equatable {
        /// The reading list, empty when none could be kept.
        var readingList: ReadingList
        /// The sort settings, none when none could be kept.
        var sortSettings: [String: FolderSortSetting]
        /// The parts this session did not hold and the unreadable index's
        /// bytes did not give.
        var notKept: LibraryIndexArrangement
        /// The folders' rows: the session's when it holds any, and otherwise
        /// those the unreadable index's bytes give.
        var folders: [BookFolder] = []
        /// Whether the folder list already accounts for the empty folders too.
        var hasEveryFolder = false
        /// The index's sections that this TextMouth does not know (V04):
        /// the session's when it holds any, and otherwise those the
        /// unreadable index's bytes give.
        var unknownSections = UnknownKeys()
        /// The rows a newer TextMouth wrote (V03): those the unreadable
        /// index's bytes give, and the session's when its list of books
        /// can't be read.
        var unreadableRows: [UnreadableLibraryRow] = []
    }

    /// The arrangement of the library shown while the index cannot be read
    /// (FR09): each part from `session`, the library this session held as
    /// the index became unreadable, when it holds one, since it is the
    /// latest; otherwise from `unreadableIndex`, the unreadable index's
    /// bytes, as far as they can be read (`SalvagedLibraryArrangement`). At
    /// launch the session holds none. Only the rows of a newer TextMouth
    /// (V03) come from the bytes first: no session changes one, so what the
    /// newer TextMouth wrote last is the latest.
    nonisolated static func recoveredArrangement(
        session: Library,
        unreadableIndex: Data?
    ) -> RecoveredArrangement {
        let holdsReadingList = session.readingList != ReadingList()
        let holdsSortSettings = !session.folderSortSettings.isEmpty
        let salvaged = SalvagedLibraryArrangement.read(from: unreadableIndex)
        var notKept: LibraryIndexArrangement = []
        if !holdsReadingList, salvaged.unread.contains(.readingList) {
            notKept.insert(.readingList)
        }
        if !holdsSortSettings, salvaged.unread.contains(.sortSettings) {
            notKept.insert(.sortSettings)
        }
        return RecoveredArrangement(
            readingList: holdsReadingList ? session.readingList : salvaged.readingList ?? ReadingList(),
            sortSettings: holdsSortSettings ? session.folderSortSettings : salvaged.sortSettings ?? [:],
            notKept: notKept,
            folders: session.folders.isEmpty ? salvaged.folders : session.folders,
            hasEveryFolder: !session.folders.isEmpty || salvaged.hasEveryFolder,
            unknownSections: session.unknownKeys.isEmpty ? salvaged.unknownSections : session.unknownKeys,
            unreadableRows: salvaged.unreadableRows ?? session.unreadableRows
        )
    }

    /// Builds the provisional library shown while the index cannot be read:
    /// every package with a readable bookInfo.json, found by the existing
    /// orphan adoption, and rows for their folders. Adopt empty directories
    /// too only when the folder list is incomplete. Nothing is saved.
    ///
    /// The sync gives the reading list only while nothing else has, and so
    /// once: what the listener changes on it after that stays when the
    /// library is built again, as after an import.
    func buildProvisionalLibrary() {
        FileImportService.adoptOrphanedTMBPackages(library: &library)
        FileImportService.adoptLibraryFolders(library: &library, includingFoldersOnDisk: indexRecovery?.hasEveryFolder != true)
        let needsList = indexRecovery?.arrangementNotKept.contains(.readingList) == true
        guard takeArrangementFromSync(readingList: needsList), needsList else { return }
        indexRecovery?.arrangementNotKept.remove(.readingList)
        // Only a library with feed items can have had any on its list.
        if !library.feedShelf.isEmpty || library.books.contains(where: \.isFeedItem) {
            indexRecovery?.arrangementNotKept.insert(.listedFeedItems)
        }
    }

    /// Gives a library just made again from the books on disk what the sync
    /// last recorded of it on this device and no book's record holds (B98):
    /// the folders' IDs and, when `readingList` is true, the reading list
    /// (`SyncProjection.restoringArrangement(of:readingList:)`). Returns
    /// whether the sync had recorded the library; with sync off, nothing is
    /// read and nothing changes.
    ///
    /// Without it, the next sync would send the loss to every other device:
    /// an emptied reading list, and every book in a folder moved into a new
    /// folder of the same name.
    private func takeArrangementFromSync(readingList: Bool) -> Bool {
        guard let recorded = SyncLocalFiles.lastRecordedLibrary(
            in: TextMouthPaths.root,
            preferences: TextMouthRuntime.current.preferences
        ) else { return false }
        // A lost or unreadable file has no age to compare. Keep B98's narrower
        // repair and make sure its first save won't be mistaken for a backup.
        if let number = recorded.indexNumber {
            LibraryPersistenceService.continueIndexNumbers(after: number)
            if indexRecovery?.initialBooks == nil { indexRecovery?.initialBooks = library.books }
        }
        library = recorded.restoringArrangement(of: library, readingList: readingList)
        let list = CountWording.phrase(library.readingList.bookIDs.count, singular: "book", plural: "books") // l10n: no (debug log text)
        DiagnosticLog.event(
            .storage,
            "LIBRARY_INDEX: took the folders' IDs from what the sync last recorded"
                + (readingList ? ", and the reading list, which has \(list)" : "")
        )
        return true
    }

    // MARK: - Recovery Actions

    /// Try Again: reads the index again. When it loads now, reading progress
    /// and moved packages from this session are carried into it, index
    /// writes resume, and the ordinary startup work runs: the repair (which
    /// also adopts books imported meanwhile) and a save.
    @discardableResult
    func retryLibraryIndex() -> LibraryIndexRecoveryOutcome {
        guard var recovery = indexRecovery else { return .notRecovering }
        switch LibraryPersistenceService.load() {
        case .unreadable(let failure):
            let outcome = LibraryIndexRecoveryOutcome.stillUnreadable(reason: failure.reason)
            // The library shown keeps the arrangement it began recovery
            // with, and so what of it could not be kept.
            recovery.failure = failure
            recovery.lastAttempt = outcome
            indexRecovery = recovery
            return outcome
        case .loaded(let loaded):
            let record = newerIndexRecord()
            var merged = Self.carryingRecoverySessionState(
                from: library, into: record?.restoring(loaded) ?? loaded,
                since: record == nil ? nil : recovery.initialBooks
            )
            // The provisional shelf can be incomplete even for a feed it
            // knew. Never save it over a newer or still unavailable index
            // that Try Again found, even if no new packages joined.
            for feedID in loaded.feedShelf.indexesLeftAlone {
                merged.feedShelf.leaveIndexAlone(of: feedID)
            }
            // Try Again just read these rows from disk. The provisional
            // library could never edit them, but a newer app could add one.
            for (feedID, rows) in loaded.feedShelf.unreadableRows {
                merged.feedShelf.keepUnreadableRows(rows, of: feedID)
            }
            finishRecovery()
            library = merged
            resumeStartupWork(restoring: record)
            return .restored(bookCount: library.libraryBookCount)
        case .missing:
            // The damaged file was moved or deleted outside TextMouth, so
            // nothing is left to protect. Keep the provisional library and
            // save it, as a fresh start would.
            finishRecovery()
            resumeStartupWork()
            return .savedProvisionalLibrary(
                bookCount: library.libraryBookCount,
                preservedCopy: recovery.failure.quarantineURL,
                notKept: recovery.arrangementNotKept
            )
        }
    }

    /// Rebuild Library Index: saves the provisional library as the new index,
    /// with the reading list and the sort settings it began recovery with,
    /// from this session or from the unreadable index (FR09); the outcome
    /// says which of them could not be kept. The folders' rows are kept as
    /// far as they could be read. The manual order that only the unreadable
    /// index held is lost; its preserved copy keeps it. Nothing is replaced
    /// when the current file cannot be preserved first.
    @discardableResult
    func rebuildLibraryIndex() -> LibraryIndexRecoveryOutcome {
        guard let recovery = indexRecovery else { return .notRecovering }
        do {
            let replacedCopy = try LibraryPersistenceService.replaceUnreadableIndex(with: library)
            finishRecovery()
            syncAfterReadingAgain()
            return .rebuilt(
                bookCount: library.libraryBookCount,
                preservedCopy: replacedCopy ?? recovery.failure.quarantineURL,
                notKept: recovery.arrangementNotKept
            )
        } catch {
            let outcome = LibraryIndexRecoveryOutcome.rebuildFailed(reason: error.localizedDescription)
            indexRecovery?.lastAttempt = outcome
            return outcome
        }
    }

    /// Quit: exits without writing library.json. Index writes stay suspended
    /// while recovering, so the termination flush saves only package metadata.
    func quitWithoutWritingLibraryIndex() {
        #if os(macOS)
        QuitRequest.ask()
        #else
        // iOS apps do not quit themselves (phase 0): nothing happens, and the
        // recovery screen stays up for another choice.
        #endif
    }

    /// Throws while the index cannot be read. Data-directory maintenance
    /// (Rebuild Directory, Reset to Default, Change Location) reconciles or
    /// copies the library index, so it would act on, or write out, the
    /// provisional library; it waits until recovery ends. While the data
    /// directory can't be used at all (FR02), there is no index to read and
    /// nothing to copy or rebuild, so it says that instead.
    func ensureLibraryIndexIsReadable() throws {
        if dataDirectoryUnavailability != nil {
            throw DataDirectoryUnavailableError(root: TextMouthPaths.root)
        }
        if indexRecovery != nil {
            throw LibraryIndexRecoveryError.indexUnreadable
        }
    }

    /// Ends recovery: index writes resume and the recovery options close.
    private func finishRecovery() {
        LibraryPersistenceService.resumeIndexWrites()
        indexRecovery = nil
        showIndexRecoveryOptions = false
    }

    /// Runs the startup work skipped while the index could not be read: the
    /// ordinary repair and a save, which also writes an index whose legacy
    /// migration was deferred, and the sync, which waited too (FR43). The
    /// app's model also refreshes text caches and statistics; the inert model
    /// used by tests starts no background work.
    private func resumeStartupWork(restoring record: SyncLocalFiles.IndexRecord? = nil) {
        migrateOldBooksIfNeeded(restoring: record)
        if record == nil { save() }
        syncAfterReadingAgain()
        if runsBackgroundWork {
            updateContentCachesAndStatistics()
        }
    }

    // MARK: - Merging a Recovery Session

    /// Carries what happened while the index could not be read into the index
    /// that loaded on Try Again. The loaded index stays authoritative for
    /// folders, sort settings, order, and book metadata. For each book in
    /// both, it takes from the provisional library:
    /// - the package location, when the recorded file is gone but the
    ///   provisional path exists, because the package moved meanwhile;
    /// - the reading state, the bookmarks and the book's own settings with
    ///   the place, unless the loaded place was saved later
    ///   (`Book.readingState(standingAgainst:)`). Places saved together
    ///   keep the provisional library's, which holds what the listener
    ///   changed since without moving, such as a bookmark; and
    /// - the last-opened date, when it is later.
    ///
    /// With an older index, `initial` lets Try Again carry just the reading
    /// edits made since the provisional library was shown. Other values from
    /// the packages may be older than what the sync record just put back.
    ///
    /// The feed items' rows are the session's (FR11), on the shelf for the
    /// startup repair to join again: no feed's index was written while the
    /// library index could not be, or while the data directory was away, so
    /// the session holds their latest state. An episode only the loaded
    /// library read keeps its row from there.
    nonisolated static func carryingRecoverySessionState(
        from provisional: Library,
        into loaded: Library,
        since initial: [Book]? = nil,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> Library {
        let starting = Dictionary((initial ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let sessionBooks = Dictionary(
            provisional.libraryBooks.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var merged = loaded
        merged.feedShelf = feedItems(of: provisional, over: loaded)
        for index in merged.books.indices {
            guard let session = sessionBooks[merged.books[index].id] else { continue }
            var book = merged.books[index]
            if !fileExists(book.filePath), fileExists(session.filePath) {
                book.filePath = session.filePath
                book.folderPath = session.folderPath
                book.tmbDirectoryName = session.tmbDirectoryName
            }
            let opened = [book.lastOpened, session.lastOpened].compactMap { $0 }.max()
            if let before = starting[book.id] {
                book.readingState = SyncProjection.readingEdits(from: before, to: session, over: book)
            } else {
                book.readingState = session.readingState(standingAgainst: book.readingState)
            }
            book.lastOpened = opened
            merged.books[index] = book
        }
        return merged
    }

    /// The feed shelf of a library merged from `session` into `loaded`
    /// (FR11): every feed item of `session`, among its books or on its
    /// shelf, and any other episodes `loaded` read. An index
    /// file `session` leaves alone stays left alone; one only `loaded` left
    /// alone (only in the cloud when it was read again) is left alone when
    /// its rows come from `loaded`, which then stand in for it, and not when
    /// the session's own rows of that feed, read before, are the ones kept.
    /// The rows of a feed's index this version cannot read (V03) are the
    /// session's, and, of a feed it holds none of, those `loaded` read.
    nonisolated static func feedItems(of session: Library, over loaded: Library) -> FeedShelf {
        var items = session
        items.shelveFeedItems()
        var shelf = items.feedShelf
        let sessionFeeds = shelf.indexedFeedIDs
        // A package record may have been unreadable at launch even though another episode of the same
        // feed was present. Keep what the listener used here, including a new download of the same item,
        // and recover the missing episodes independently from the feed index (FU74).
        let sessionIDs = Set(shelf.rows.map(\.id))
        let sessionItems = Set(shelf.rows.compactMap(\.feedLink))
        for row in loaded.feedShelf.rows {
            guard let link = row.feedLink, !sessionIDs.contains(row.id),
                  link.itemID.isEmpty || !sessionItems.contains(link) else { continue }
            shelf.put(row)
            if loaded.feedShelf.indexesLeftAlone.contains(link.feedID) { shelf.leaveIndexAlone(of: link.feedID) }
        }
        for feedID in loaded.feedShelf.indexedFeedIDs {
            shelf.keepIndex(of: feedID)
        }
        // The rows of a feed's index that this version cannot read (V03)
        // stay with their feed: the session's own, when it read some, and
        // else those `loaded` read.
        for (feedID, rows) in loaded.feedShelf.unreadableRows where shelf.unreadableRows[feedID] == nil {
            shelf.keepUnreadableRows(rows, of: feedID)
        }
        for feedID in loaded.feedShelf.indexesLeftAlone where !sessionFeeds.contains(feedID) {
            shelf.leaveIndexAlone(of: feedID)
        }
        return shelf
    }
}
