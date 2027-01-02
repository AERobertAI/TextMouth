import Foundation
import os
import TextMouthBase
import TextMouthParsers
import TextMouthSearch

// MARK: - What the Window Lists

/// One book's matches as a search found them, which the window lists under
/// the book's heading.
struct LibrarySearchGroup: Identifiable, Equatable, Sendable {
    /// The book's ID.
    var id: UUID { book.id }
    /// The book.
    var book: LibrarySearchBook
    /// The book's place in the list searched: books are listed in this order.
    var order: Int
    /// How many matches the book holds, up to the limit counted.
    var matchCount: Int
    /// Whether the book holds more matches than `matchCount`.
    var countReachedLimit: Bool
    /// The matches kept, in reading order.
    var matches: [BookSearchResult]
    /// Whether the listener asked for all of this book's matches, so the
    /// list shows every one kept, up to Search in Book's limit.
    var showsAll = false

    /// The group of `result`.
    init(_ result: LibrarySearchBookResult) {
        book = result.book
        order = result.order
        matchCount = result.matchCount
        countReachedLimit = result.countReachedLimit
        matches = result.matches
    }

    /// The heading the window shows and speaks over the book's matches.
    var heading: String {
        LibrarySearchWording.bookHeading(
            title: book.spokenTitle, author: book.author, matches: matchCount, isLowerBound: countReachedLimit
        )
    }
}

/// One match as the window lists it: the match, and its book.
struct LibrarySearchMatchRow: Identifiable, Equatable, Sendable {
    /// Stable across searches' redraws: the book and the match's own ID.
    var id: String { "\(book.id.uuidString):\(match.id)" }
    /// The book the match is in.
    let book: LibrarySearchBook
    /// The match, with its context and where it is.
    let match: BookSearchResult
    /// The match's number in its book, from 0, in reading order.
    let ordinal: Int

    /// Where the match is, as the row shows it under the match: its
    /// heading or chapter, and for a match that has a time (DR04) the time
    /// after it as a clock shows it, "Chapter 3, 1:03:45"; nil when neither
    /// is known.
    var placeLine: String? {
        let parts = [match.locationTitle, match.time.map { TimeFormatting.format($0) }].compactMap { $0 }
        return parts.isEmpty ? nil : SentenceWording.commaJoined(parts)
    }

    /// What the row says: the match in its context, where it is, and the
    /// book's title. A match that has a time, one in a transcript (DR04),
    /// says it as Search in Book does, in Search in Book's own label
    /// (`BookSearchResult.timedLabel`), before the title.
    var spokenLabel: String {
        if let timed = match.timedLabel {
            return LibrarySearchWording.matchLabel(context: timed, location: nil, bookTitle: book.spokenTitle)
        }
        return LibrarySearchWording.matchLabel(
            context: match.contextSnippet, location: match.locationTitle, bookTitle: book.spokenTitle
        )
    }
}

/// One book's part of the list: its heading, the matches shown, and what
/// follows them.
struct LibrarySearchSection: Identifiable, Equatable, Sendable {
    /// What the last row under a book's matches offers.
    enum More: Equatable, Sendable {
        /// Nothing: every match is shown.
        case nothing
        /// Show All: the book has more matches than the list shows.
        case showAll
        /// A note: the book has more matches than even Show All lists.
        case beyondShowAll
    }

    /// The book's ID.
    var id: UUID { group.id }
    /// The book's group.
    let group: LibrarySearchGroup
    /// The matches shown, in reading order.
    let rows: [LibrarySearchMatchRow]
    /// What follows them.
    let more: More

    /// The ID of the book's Show All row in the list, which no match's row
    /// has: the Mac's list selects by it, and the Books rotor moves to it
    /// for a book that lists no match.
    var showAllRowID: String { "show-all:\(id.uuidString)" }

    /// The words of the row that follows the matches, in true numbers: Show
    /// All's, which says how many of the book's matches it lists ("Show the
    /// first 500 of 700 matches in …"), or the note once even Show All lists
    /// fewer than the book holds ("Listing 500 of 700 matches: …"); empty
    /// when every match is shown, and no row follows.
    var moreLabel: String {
        switch more {
        case .nothing:
            return ""
        case .showAll:
            return LibrarySearchWording.showAll(
                matches: group.matchCount,
                isLowerBound: group.countReachedLimit,
                listing: LibrarySearchLimits.wholeBook.keptPerBook,
                bookTitle: group.book.spokenTitle
            )
        case .beyondShowAll:
            return LibrarySearchWording.listedPart(rows.count, of: group.matchCount, isLowerBound: group.countReachedLimit)
        }
    }
}

// MARK: - The Model

/// Runs Search Library's searches (LIBRARY-SEARCH-RESEARCH-2026-11-13.md): it
/// waits for typing to pause, runs each search off the main actor on the
/// engine's own threads, cancels a search as soon as a newer query or option
/// makes it obsolete, and publishes the results in batches while the search
/// runs, a status line, and one VoiceOver announcement when the search ends.
///
/// The app keeps one model (`shared`), so the query, its options, and its
/// results stay while the window is closed and are there when it opens again.
@MainActor
final class LibrarySearchModel: ObservableObject {
    /// Opens a match's book at the match, found by a query searched with
    /// options: `openInReader` in the app; tests record what they are asked.
    typealias Opener = @MainActor (_ row: LibrarySearchMatchRow, _ query: String, _ options: TextSearchOptions) -> Void

    /// Runs one search of `books`: the engine in the app, a fake in tests.
    /// Called on a search thread; returns once the search has ended.
    typealias Runner = @Sendable (
        _ query: String,
        _ options: TextSearchOptions,
        _ books: [LibrarySearchBook],
        _ limits: LibrarySearchLimits,
        _ isCancelled: @escaping @Sendable () -> Bool,
        _ report: @escaping @Sendable (LibrarySearchBookResult?, LibrarySearchTally) -> Void
    ) -> LibrarySearchOutcome

    /// Clears away what the search texts keep for books other than
    /// `bookIDs`, every book a search that finished was given: the store's
    /// sweep in the app (`storeSweep(store:)`); tests record what they are
    /// asked. Called on the search queue.
    typealias Sweep = @Sendable (_ bookIDs: Set<UUID>) -> Void

    /// What the status line says.
    enum Status: Equatable {
        /// Nothing is typed.
        case idle
        /// A search runs; the tally says how far it has got.
        case searching(LibrarySearchTally)
        /// The search finished; the text says what it found.
        case finished(String)
        /// The query is not a valid regular expression.
        case invalidPattern(String)
        /// No book of the library has a text to search.
        case noBooks

        /// The status line's text, which VoiceOver also announces when a
        /// search ends. While a search runs it counts the books done, and
        /// says "Preparing" rather than "Searched" once the search has had to
        /// prepare a book, which is what makes such a search slower; that
        /// text, like every one before the end, is read in place and never
        /// announced.
        var text: String {
            switch self {
            case .idle:
                return LibrarySearchWording.idle
            case .searching(let tally):
                if tally.booksDone == 0 {
                    return LibrarySearchWording.searching(books: tally.booksGiven)
                }
                return tally.booksPrepared > 0
                    ? LibrarySearchWording.preparing(tally.booksDone, of: tally.booksGiven)
                    : LibrarySearchWording.searched(tally.booksDone, of: tally.booksGiven)
            case .finished(let text):
                return text
            case .invalidPattern(let reason):
                return LibrarySearchWording.invalidPattern(reason)
            case .noBooks:
                return LibrarySearchWording.noBooks
            }
        }

        /// Whether the status reports a problem with the query. The text
        /// says so in words; the status line also shows it in red.
        var isError: Bool {
            if case .invalidPattern = self { return true }
            return false
        }

        /// Whether a search is under way.
        var isSearching: Bool {
            if case .searching = self { return true }
            return false
        }
    }

    // MARK: Limits of the List

    /// How many of a book's matches the list shows until Show All: all that
    /// a search of the library keeps.
    static let shownPerBook = LibrarySearchLimits.library.keptPerBook
    /// How many matches the list shows in all, Show All's aside, so a word
    /// on every page lists no more than VoiceOver can be taken through.
    static let shownInAll = 1_000
    /// How long typing must pause before a search starts.
    static let debounceInterval: Duration = .milliseconds(300)
    /// How often results reach the list while a search runs.
    static let publishInterval: Duration = .milliseconds(150)

    // MARK: The Search

    /// The search text, bound to the search field. Every change starts over.
    @Published var query = "" {
        didSet { if query != oldValue { restartSearch() } }
    }

    /// Whether case must match, bound to the Match Case checkbox; off by
    /// default. Every change starts over.
    @Published var matchCase = false {
        didSet { if matchCase != oldValue { restartSearch() } }
    }

    /// Whether the query is a regular expression, bound to the Regular
    /// Expression checkbox; off by default. Every change starts over.
    @Published var useRegex = false {
        didSet { if useRegex != oldValue { restartSearch() } }
    }

    /// Where to search, bound to the "Search in" control (DR02): the whole
    /// library until the listener chooses the place the Library shows.
    /// Every change starts over.
    @Published var scope: LibrarySearchScope = .wholeLibrary {
        didSet { if scope != oldValue { changeSelection() } }
    }

    /// Whether feeds' downloaded articles and episodes are searched too,
    /// bound to Include feeds (DR03); off by default. Every change starts
    /// over.
    @Published var includesFeeds = false {
        didSet { if includesFeeds != oldValue { changeSelection() } }
    }

    /// The place the Library showed when the screen opened or the latest
    /// search started, which the "Search in" control names; nil when it
    /// showed none a search can be kept to.
    @Published private(set) var shownPlace: LibrarySearchPlace?

    /// The place the latest search was kept to, which its status names; nil
    /// when it searched the whole library.
    private(set) var searchedPlace: LibrarySearchPlace?
    /// Whether the latest search was asked for the Library's place and
    /// searched the whole library, the Library showing no such place; its
    /// status says so.
    private(set) var placeWasUnavailable = false

    /// The options the next search runs with: the two checkboxes.
    var options: TextSearchOptions {
        TextSearchOptions(matchCase: matchCase, isRegularExpression: useRegex)
    }

    /// Each book's matches from the latest search, in the order of the books
    /// searched. A newer search's results replace them as they come, so rows
    /// do not vanish at every keystroke.
    @Published private(set) var groups: [LibrarySearchGroup] = []

    /// What the status line says.
    @Published private(set) var status: Status = .idle

    /// A separate action after the local search, never triggered by
    /// typing, changing scope or reopening the screen.
    @Published private(set) var cloudAction: String?
    private(set) var cloudProgress: String?
    private var cloudOffer = LibrarySearchCloud.Offer()
    private var cloudTally = LibrarySearchTally()
    private var completedCloudBooks: Set<UUID> = []
    private var pendingCloudGroups: [LibrarySearchGroup] = []
    private var announceOnReturn = false
    private let cloudService: @MainActor () -> LibrarySearchCloud

    /// Command-period remains Stop for a local search and cancels a
    /// requested transfer without closing the search.
    var stopTitle: String {
        cloudProgress == nil ? CommonWording.stop : CommonWording.cancel
    }

    /// A scoped field must not promise to search every book. The
    /// whole-library field keeps its familiar prompt and hint.
    var fieldPrompt: String {
        scope == .shownPlace && shownPlace != nil ? BookSearchWording.fieldLabel : LibrarySearchWording.fieldPrompt
    }

    /// VoiceOver names the selected folder or view before typing begins.
    var fieldHint: String {
        scope == .shownPlace && shownPlace != nil ? scope.title(showing: shownPlace) : LibrarySearchWording.fieldHint
    }

    /// Name the place even before results arrive. Finished and stopped
    /// searches already include it in the one announcement.
    var statusLine: String {
        if let cloudProgress { return saidWithItsPlace(cloudProgress) }
        guard scope == .shownPlace, let shownPlace else { return status.text }
        switch status {
        case .idle:
            return LibrarySearchWording.idleInPlace(shownPlace.name)
        case .searching:
            return LibrarySearchWording.inPlace(shownPlace.name, status.text)
        default:
            return status.text
        }
    }

    /// The query `groups` were found with, and its options: the latest
    /// search's once its first results reach the list. A match opens with
    /// them, whatever the field holds by then.
    private(set) var foundQuery = ""
    /// The options `groups` were found with.
    private(set) var foundOptions = TextSearchOptions()

    /// Counts restarts. Each search remembers the generation it began in and
    /// publishes only while that is still current, so a stale search can
    /// never replace a newer one's results, even one that finished despite
    /// being cancelled.
    private(set) var generation = 0

    /// The pending or running search, if any. Tests await it.
    private(set) var searchTask: Task<Void, Never>?

    /// What the running search has found and not yet published, and the
    /// query and options it runs with, kept so Stop can show it.
    private var running: (inbox: LibrarySearchInbox, found: (String, TextSearchOptions))?

    /// The running Show All search, if any. Tests await it.
    private(set) var showAllTask: Task<Void, Never>?

    /// Whether the window or screen closing cut a search off, to run again
    /// when it opens (`screenClosed(preparation:)`).
    private(set) var searchWasCutOff = false

    /// Whether the screen that shows the searches has VoiceOver's focus on a
    /// control that goes as the search under way ends: the iPhone's sets it
    /// while focus is on Stop or the progress (`PhoneLibrarySearchView`).
    /// The end, or a stop, is then not announced but left to the screen
    /// (`endsLeftToFocus`), which moves focus to the status line, where
    /// VoiceOver reads it, so its words are said once (DR01's check). The
    /// Mac's window never sets it, and a closing clears it
    /// (`screenClosed(preparation:)`).
    var focusReadsTheEnd = false

    /// How many ends of a search were left to the screen's focus to say
    /// (`focusReadsTheEnd`): at each, the screen moves VoiceOver's focus to
    /// the status line, which says how the search ended.
    @Published private(set) var endsLeftToFocus = 0

    /// Whether the search under way is one a closing cut off, run again
    /// over the rows it had listed by then (`screenOpened(preparation:)`):
    /// it keeps those rows until it lists their books again, rather than
    /// clearing the list at its first batch as a new search does, so the
    /// row a listener comes back to from a book stays put under VoiceOver
    /// (DR01's check). The books it does not list again go once it ends or
    /// is stopped (`dropTheRowsNotListedAgain()`).
    private var keepsTheRowsListed = false
    /// The books the search under way has listed again, while it keeps the
    /// rows listed before it.
    private var booksListedAgain: Set<UUID> = []

    /// The Library's place and a search's books, asked as each search starts.
    private let source: LibrarySearchSource
    /// Runs a search.
    private let runner: Runner
    /// Sweeps the search texts after a search that finished.
    private let sweep: Sweep
    /// Opens a match's book at the match.
    private let opener: Opener
    /// Speaks a finished search's status through VoiceOver.
    private let announce: @MainActor (String) -> Void
    /// How long typing must pause.
    private let debounceInterval: Duration
    /// The queue each search's coordinator runs on, below the main thread.
    private let queue = DispatchQueue(label: "com.textmouth.library-search", qos: .userInitiated)

    /// A model reading `books` as each search starts, whatever the search
    /// asks for, over a Library that shows no place: what tests of the
    /// search itself use.
    convenience init(
        books: @escaping @MainActor () -> [LibrarySearchBook],
        runner: @escaping Runner = LibrarySearchModel.engineRunner(store: .shared),
        sweep: @escaping Sweep = LibrarySearchModel.storeSweep(store: .shared),
        opener: @escaping Opener = LibrarySearchModel.openInReader,
        debounceInterval: Duration = LibrarySearchModel.debounceInterval,
        announce: @escaping @MainActor (String) -> Void
    ) {
        self.init(
            source: LibrarySearchSource(shownPlace: { nil }, books: { _ in books() }),
            runner: runner, sweep: sweep, opener: opener, debounceInterval: debounceInterval, announce: announce
        )
    }

    /// A model asking `source` as each search starts.
    /// - Parameters:
    ///   - source: The Library's place, and the books of a request.
    ///   - runner: Runs a search; the engine by default.
    ///   - sweep: Sweeps the search texts after a search that finished; the
    ///     store's by default.
    ///   - debounceInterval: How long typing must pause before a search.
    ///   - announce: Speaks a finished search's status.
    ///   - opener: Opens a match's book at the match.
    init(
        source: LibrarySearchSource,
        cloudService: @escaping @MainActor () -> LibrarySearchCloud = LibrarySearchCloud.live,
        runner: @escaping Runner = LibrarySearchModel.engineRunner(store: .shared),
        sweep: @escaping Sweep = LibrarySearchModel.storeSweep(store: .shared),
        opener: @escaping Opener = LibrarySearchModel.openInReader,
        debounceInterval: Duration = LibrarySearchModel.debounceInterval,
        announce: @escaping @MainActor (String) -> Void
    ) {
        self.source = source
        self.cloudService = cloudService
        self.runner = runner
        self.sweep = sweep
        self.opener = opener
        self.debounceInterval = debounceInterval
        self.announce = announce
    }

    /// A search left running when the model goes has no one to report to.
    deinit {
        searchTask?.cancel()
        showAllTask?.cancel()
    }

    /// The engine as a runner, reading and keeping search texts in `store`,
    /// with `preparer`, the background preparation, paused while it runs:
    /// a search the listener waits for has the processor to itself, and
    /// prepares what it needs at full speed (the app's preparer by default).
    nonisolated static func engineRunner(
        store: LibrarySearchTextStore,
        preparer: LibrarySearchPreparer? = .shared,
        audioPlaces: LibrarySearchAudioPlaceReader = .shared,
        fileAccess: (any LibrarySearchFileAccess)? = nil
    ) -> Runner {
        { query, options, books, limits, isCancelled, report in
            preparer?.pause()
            defer { preparer?.resume() }
            // The app's access as it is when the search runs, unless a
            // test gives its own.
            let fileAccess = fileAccess ?? LibrarySearchFiles.live
            return LibrarySearchEngine.search(
                query: query, options: options, in: books, store: store, fileAccess: fileAccess,
                limits: limits,
                placeAudio: { audioPlaces.placing($0, searched: $1, fileAccess: fileAccess) },
                isCancelled: isCancelled, report: report
            )
        }
    }

    /// `store`'s sweep as the model's: the files of the books not among the
    /// IDs, and the partial files a quit or a crash left
    /// (`LibrarySearchTextStore.removeFiles(notFor:)`).
    nonisolated static func storeSweep(store: LibrarySearchTextStore) -> Sweep {
        { bookIDs in store.removeFiles(notFor: bookIDs) }
    }

    // MARK: Starting and Stopping

    /// Stops any pending or running search, and any Show All, without
    /// publishing anything more.
    func cancelSearch() {
        cloudAction = nil
        cloudProgress = nil
        cloudOffer = .init()
        completedCloudBooks = []
        pendingCloudGroups = []
        announceOnReturn = false
        searchTask?.cancel()
        searchTask = nil
        stopShowAll()
        running = nil
        keepsTheRowsListed = false
        booksListedAgain = []
        generation += 1
    }

    /// Stops the Show All under way, if any: it lists and says nothing
    /// (`finishShowAll`), and its book's Show All row stays, to be pressed
    /// again.
    private func stopShowAll() {
        showAllTask?.cancel()
        showAllTask = nil
    }

    /// Stops the search under way at once, as its Stop button does, keeping
    /// what it has found so far, and says how far it got; does nothing while
    /// no search runs, as while typing pauses. A search run again after a
    /// cut-off keeps only the rows it has listed again, so the list holds
    /// what the words count.
    func stopSearch() {
        if cloudProgress != nil {
            stopCloud(speaking: true)
            return
        }
        guard case .searching(let tally) = status, let running else { return }
        let batch = running.inbox.take(atTheEnd: true)
        publish(batch, generation: generation, foundWith: running.found)
        dropTheRowsNotListedAgain()
        let reached = batch.tally ?? tally
        cancelSearch()
        status = .finished(saidWithItsPlace(Self.stoppedText(tally: reached, sections: sections)))
        announceTheEnd()
    }

    /// Says the status, how the search ended, or, while the screen's focus
    /// is on a control that goes with the search (`focusReadsTheEnd`),
    /// leaves it to the screen to move focus to the status line, which
    /// VoiceOver then reads (`endsLeftToFocus`).
    private func announceTheEnd() {
        guard !focusReadsTheEnd else {
            endsLeftToFocus += 1
            return
        }
        announce(status.text)
    }

    /// Searches again for the current query and options, as the window or
    /// screen does for a search its closing cut off: the rows that search
    /// had listed stay until this one lists their books again, and those it
    /// does not go once it ends (`keepsTheRowsListed`).
    func searchAgain() {
        restartSearch(keepingTheRowsListed: true)
    }

    // MARK: Showing and Leaving

    /// The Mac's window, or the iPhone's screen, that shows the searches
    /// opened, or came back with the app (`PhoneAppModel`): the background
    /// preparation of the library's texts is raised while it shows, a search
    /// being likely soon, and starts over when none is under way, to prepare
    /// what changed since; and a search that leaving cut off runs again.
    func screenOpened(preparation: LibrarySearchPreparation = .shared) {
        preparation.searchWindowOpened()
        refreshShownPlace()
        if announceOnReturn {
            announceOnReturn = false
            announceTheEnd()
        }
        if searchWasCutOff {
            searchWasCutOff = false
            searchAgain()
        }
    }

    /// Reads the place the Library shows now, which the "Search in" control
    /// names (DR02): as the screen opens, and as the Mac's window comes to
    /// the front, the Library's window having moved meanwhile. A new
    /// place must not leave the old place's matches under its name.
    func refreshShownPlace() {
        // The place's kind and name alone (`LibrarySearchSource.choice`): no
        // view is listed just to name it.
        let current = (source.choice ?? source.shownPlace)()
        let isTheSame: Bool
        switch (current, shownPlace) {
        case (nil, nil):
            isTheSame = true
        case (let current?, let shown?):
            isTheSame = current.isTheSamePlace(as: shown)
        default:
            isTheSame = false
        }
        // The same folder or view keeps the results listed, though a view
        // lists other rows by now: coming back from a book a result opened
        // changes Unopened and Recently Opened, and the row the listener
        // left must still be there under VoiceOver (DR01's check). The next
        // search reads the view's rows anew.
        guard !isTheSame else { return }
        shownPlace = current
        if scope == .shownPlace, !query.isEmpty { changeSelection() }
    }

    /// A selection change invalidates even visible results. In particular,
    /// Stop before the first batch must not leave matches from another
    /// folder, or episodes after Include feeds was turned off.
    private func changeSelection() {
        searchWasCutOff = false
        if !groups.isEmpty { groups = [] }
        restartSearch()
    }

    /// The window or screen that shows the searches closed, or went under
    /// another, or the app left the screen with it on top (`PhoneAppModel`):
    /// a search under way, or waiting for typing to pause, stops, so nothing
    /// is announced from a screen that is gone, and runs again when it shows
    /// next (`screenOpened(preparation:)`); the query, its options, and the
    /// results stay. A Show All under way stops too, and is not run again:
    /// its row stays for the listener to press (DR01's check). No focus is
    /// left on the screen to read the end of a search (`focusReadsTheEnd`).
    /// The preparation goes back to the background.
    func screenClosed(preparation: LibrarySearchPreparation = .shared) {
        if cloudProgress != nil {
            stopCloud(speaking: false)
        } else if searchTask != nil {
            cancelSearch()
            searchWasCutOff = true
        } else {
            stopShowAll()
        }
        focusReadsTheEnd = false
        preparation.searchWindowClosed()
    }

    /// Start over for the current query: cancel whatever search is pending
    /// or running, then, unless the query is empty, search again once typing
    /// pauses.
    /// - Parameter keepingTheRowsListed: Whether the search keeps the rows
    ///   listed until it lists their books again (`searchAgain()`); it does
    ///   only when this very query and these options found them.
    private func restartSearch(keepingTheRowsListed: Bool = false) {
        cancelSearch()
        guard !query.isEmpty else {
            // Nothing to search for: clear at once.
            groups = []
            status = .idle
            return
        }
        let generation = generation
        let query = query
        let options = options
        keepsTheRowsListed = keepingTheRowsListed && !groups.isEmpty
            && query == foundQuery && options == foundOptions
        status = .searching(LibrarySearchTally())
        let debounceInterval = debounceInterval
        searchTask = Task { [weak self] in
            do {
                // The debounce: the next edit cancels this task during the
                // sleep, so steady typing runs one search for the final text.
                try await Task.sleep(for: debounceInterval)
            } catch {
                return
            }
            await self?.start(query: query, options: options, generation: generation)
        }
    }

    /// Reads the books to search, as the library holds them now, and runs
    /// the search of `generation`, unless the library has no book to search.
    private func start(query: String, options: TextSearchOptions, generation: Int) async {
        guard generation == self.generation else { return }
        // The place is read now, so one renamed, emptied, or deleted since
        // it was chosen is searched as it is, under the name it has now.
        // A search of the whole library never asks for it: listing a view's
        // rows is work a plain search has no use for.
        if scope == .shownPlace { shownPlace = source.shownPlace() }
        searchedPlace = scope == .shownPlace ? shownPlace : nil
        placeWasUnavailable = scope == .shownPlace && shownPlace == nil
        let books = source.books(LibrarySearchRequest(place: searchedPlace, includesFeeds: includesFeeds))
        guard !books.isEmpty else {
            groups = []
            if let searchedPlace {
                status = .finished(LibrarySearchWording.noBooksInPlace(searchedPlace.name))
            } else {
                status = placeWasUnavailable ? .finished(saidWithItsPlace(LibrarySearchWording.noBooks)) : .noBooks
            }
            searchTask = nil
            announceTheEnd()
            return
        }
        status = .searching(LibrarySearchTally(booksGiven: books.count))
        await run(query: query, options: options, books: books, generation: generation)
    }

    /// Runs the search of `books` for `query`, publishing what it finds in
    /// batches while it runs, and its outcome once it ends, while
    /// `generation` is still the current one.
    private func run(query: String, options: TextSearchOptions, books: [LibrarySearchBook], generation: Int) async {
        let inbox = LibrarySearchInbox()
        let flag = LibrarySearchCancellation()
        let runner = runner
        let sweep = sweep
        let queue = queue
        // What a sweep after this search keeps (DR02, DR03): nothing is
        // swept after a search kept to one place, which read only a part
        // of the library, or every other book's text would be prepared
        // again at the next search; after a search of the whole library,
        // the texts of every row any search could read stay, feeds' items
        // too, so leaving feeds out of one search does not undo their
        // preparation.
        let keptIDs: Set<UUID>? = searchedPlace == nil
            ? source.searchableIDs?() ?? Set(books.map(\.id))
            : nil
        // The query and options the results are found with.
        let found = (query, options)
        running = (inbox, found)
        // Publishes while the search runs, until it ends.
        let publisher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.publishInterval)
                guard !Task.isCancelled else { return }
                self?.publish(inbox.take(), generation: generation, foundWith: found)
            }
        }
        let outcome = await withTaskCancellationHandler {
            return await withCheckedContinuation { (continuation: CheckedContinuation<(LibrarySearchOutcome, LibrarySearchCloud.Offer), Never>) in
                queue.async {
                    let outcome = runner(query, options, books, .library, { flag.isCancelled }, { result, tally in
                        inbox.add(result, tally)
                    })
                    var offer = LibrarySearchCloud.Offer()
                    if case .finished(let tally) = outcome, tally.booksInCloud > 0 {
                        offer = LibrarySearchCloud.offer(for: books, skipped: tally.cloudOrders, files: MaintenanceFileAccess.live) {
                            flag.isCancelled
                        }
                    }
                    continuation.resume(returning: (outcome, offer))
                    // A search that went through every book of the library
                    // clears what the search texts keep for any other: books
                    // removed since, another data directory's, and partial
                    // files a quit or a crash left (the review of November
                    // 13, finding 5). On the search queue, once the outcome
                    // is on its way, so no search runs beside the sweep.
                    if case .finished = outcome, let keptIDs {
                        sweep(keptIDs)
                    }
                }
            }
        } onCancel: {
            flag.cancel()
        }
        publisher.cancel()
        guard generation == self.generation else { return }
        cloudOffer = outcome.1
        finish(outcome.0, last: inbox.take(), generation: generation, foundWith: found)
    }

    /// What a search has found since the last batch: its new books' results
    /// and its latest tally.
    struct Batch: Sendable {
        var results: [LibrarySearchBookResult] = []
        var tally: LibrarySearchTally?
        /// Whether this is the search's first batch to reach the list.
        var isFirst = false
    }

    /// Shows `batch`, the newest results of the search of `generation`,
    /// found with `foundWith`'s query and options, when it is still current:
    /// the first batch replaces the older search's results, unless the
    /// search runs again over them after a cut-off (`keepsTheRowsListed`),
    /// and each adds its books in their order, replacing a book listed.
    private func publish(_ batch: Batch, generation: Int, foundWith found: (String, TextSearchOptions)) {
        guard generation == self.generation else { return }
        if batch.isFirst {
            if !keepsTheRowsListed { groups = [] }
            (foundQuery, foundOptions) = found
        }
        if !batch.results.isEmpty {
            if keepsTheRowsListed {
                booksListedAgain.formUnion(batch.results.map(\.book.id))
            }
            groups = Self.merged(groups, adding: batch.results.map(LibrarySearchGroup.init))
        }
        if let tally = batch.tally, status.isSearching {
            status = .searching(tally)
        }
    }

    /// Ends keeping the rows that were listed when a search was run again:
    /// the books it has not listed again go, so the list holds what it
    /// found, as its words count. Nothing for a search that keeps no rows.
    private func dropTheRowsNotListedAgain() {
        guard keepsTheRowsListed else { return }
        groups.removeAll { !booksListedAgain.contains($0.id) }
        keepsTheRowsListed = false
        booksListedAgain = []
    }

    /// Shows the outcome of the search of `generation`, with `last`, what it
    /// found after the last batch, and says it once, when still current.
    private func finish(
        _ outcome: LibrarySearchOutcome,
        last: Batch,
        generation: Int,
        foundWith found: (String, TextSearchOptions)
    ) {
        guard generation == self.generation else { return }
        searchTask = nil
        running = nil
        switch outcome {
        case .finished(let tally):
            // The last batch, which replaces an older search's rows when it
            // is the first; a search run again drops the books it did not
            // list again; a search that found nothing leaves none.
            publish(last, generation: generation, foundWith: found)
            (foundQuery, foundOptions) = found
            dropTheRowsNotListedAgain()
            if tally.booksWithMatches == 0 { groups = [] }
            cloudTally = tally
            showCloudOffer()
        case .invalidPattern(let reason):
            groups = []
            status = .invalidPattern(reason)
        case .cancelled:
            return
        }
        announceTheEnd()
    }

    /// `groups` with `added` put in their places, in the order of the books
    /// searched; a book already listed is replaced.
    static func merged(_ groups: [LibrarySearchGroup], adding added: [LibrarySearchGroup]) -> [LibrarySearchGroup] {
        var byID = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        for group in added {
            byID[group.id] = group
        }
        return byID.values.sortedStably { $0.order < $1.order }
    }

    // MARK: The Status

    /// A finished search's status: what it found, what the list leaves out,
    /// and which books it did not search.
    static func finishedText(tally: LibrarySearchTally, sections: [LibrarySearchSection]) -> String {
        let found = LibrarySearchWording.found(
            matches: tally.matches, books: tally.booksWithMatches, isLowerBound: tally.booksPastTheLimit > 0
        )
        var notes: [String] = []
        let shown = sections.reduce(0) { $0 + $1.rows.count }
        let anyCut = sections.contains { $0.more != .nothing }
        if tally.matches > 0, anyCut {
            let inAll = shown >= shownInAll ? shownInAll : nil
            notes.append(LibrarySearchWording.showing(perBook: shownPerBook, inAll: inAll))
        }
        return LibrarySearchWording.finished(found: found, notes: notes + unsearchedNotes(tally))
    }

    /// What a search says of the books whose text it could not read, and why.
    private static func unsearchedNotes(_ tally: LibrarySearchTally) -> [String] {
        var notes: [String] = []
        if tally.booksInCloud > 0 {
            notes.append(LibrarySearchWording.inCloud(tally.booksInCloud))
        }
        if tally.booksLocked > 0 {
            notes.append(LibrarySearchWording.locked(tally.booksLocked))
        }
        if tally.booksUnreadable > 0 {
            notes.append(LibrarySearchWording.unreadable(tally.booksUnreadable))
        }
        return notes
    }

    /// `text`, a finished or stopped search's status, saying first where
    /// the search searched (DR02): the place's name when it was kept to
    /// one, a sentence when the place asked for could not be had, and
    /// nothing for a search of the whole library, whose words stay as they
    /// were.
    func saidWithItsPlace(_ text: String) -> String {
        if let searchedPlace {
            return LibrarySearchWording.inPlace(searchedPlace.name, text)
        }
        return placeWasUnavailable ? LibrarySearchWording.placeUnavailable + " " + text : text
    }

    /// A stopped search's status: how far it got, then what it had found.
    static func stoppedText(tally: LibrarySearchTally, sections: [LibrarySearchSection]) -> String {
        LibrarySearchWording.stopped(searched: tally.booksDone, of: tally.booksGiven)
            + " " + finishedText(tally: tally, sections: sections)
    }

    // MARK: Including the cloud books of the finished search

    /// Offer only the books still missing, in the original scope and
    /// order. Keep one copy of each reason, even after a large batch.
    private func showCloudOffer(stopped: Bool = false) {
        publishCloudGroups()
        cloudOffer.items.removeAll { completedCloudBooks.contains($0.book.id) }
        completedCloudBooks = []
        cloudProgress = nil
        if !cloudOffer.items.isEmpty {
            cloudAction = LibrarySearchWording.cloudAction(count: cloudOffer.items.count, bytes: cloudOffer.bytes)
        }
        let summary = saidWithItsPlace(Self.finishedText(tally: cloudTally, sections: sections))
        var lines = cloudOffer.failures.map(LibrarySearchWording.cloudReason).sorted()
        if stopped { lines.insert(LibrarySearchWording.cloudStopped, at: 0) }
        if let cloudAction { lines.append(cloudAction) }
        status = .finished(lines.isEmpty ? summary : ImportProgressWording.spokenStatus(title: summary, lines: lines))
    }

    /// A cancelled batch never restarts on its own. The screen may
    /// already be off the phone, in which case say so on returning.
    private func stopCloud(speaking: Bool) {
        searchTask?.cancel()
        searchTask = nil
        stopShowAll()
        generation += 1
        showCloudOffer(stopped: true)
        if speaking { announceTheEnd() } else { announceOnReturn = true }
    }

    /// The first press checks only missing sizes. Once every size is
    /// known the button names the cost and a press authorizes that batch.
    func includeCloudText() {
        guard cloudAction != nil, !cloudOffer.items.isEmpty, searchTask == nil else { return }
        let checking = cloudOffer.bytes == nil
        let indices = cloudOffer.items.indices.filter { !checking || cloudOffer.items[$0].bytes == nil }
        let service = cloudService()
        let generation = generation
        cloudAction = nil
        cloudOffer.failures = cloudOffer.failures.intersection([.noText, .tooLarge])
        updateCloudProgress(done: 0, total: indices.count, checking: checking, elapsed: 0, speak: true)
        searchTask = Task { [weak self] in
            await self?.runCloud(service, indices: indices, checking: checking, generation: generation)
        }
    }

    /// Even on a slow connection, don't speak at every book. The
    /// summary speaks for the last one, however long it took.
    static func shouldAnnounceCloudProgress(since: Duration, newBooks: Int, remaining: Int) -> Bool {
        since >= .seconds(10) && newBooks >= 2 && remaining > 0
    }

    /// Limit outstanding transfers, including any that have arrived and
    /// are waiting to be searched. As for local results, refresh the
    /// list in batches so rapid arrivals don't keep rebuilding the rows.
    private func runCloud(_ service: LibrarySearchCloud, indices: [Int], checking: Bool, generation: Int) async {
        guard generation == self.generation else { return }
        let start = ContinuousClock.now
        var width = LibrarySearchCloud.width
        #if DEBUG
        // Only count timings, never a query, a title, a path or a book ID.
        let trial = LibrarySearchCloud.measurementWidth(ProcessInfo.processInfo.environment)
        width = trial ?? width
        let before = cloudTally.booksSearched
        var first: Double?
        #endif
        var lastAnnouncement = start
        var lastCount = 0
        var lastUpdate = start
        let publisher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.publishInterval)
                guard !Task.isCancelled, let self, generation == self.generation else { return }
                publishCloudGroups()
            }
        }
        defer { publisher.cancel() }
        var pending = indices.makeIterator()
        var done = 0
        typealias Arrival = (Int, Result<LibrarySearchCloud.Item, LibrarySearchCloud.Failure>)
        await withTaskGroup(of: Arrival.self) { group in
            var active = 0
            while !Task.isCancelled && generation == self.generation {
                while active < width, let index = pending.next() {
                    let item = cloudOffer.items[index]
                    let current = currentBook(for: item.book, quietly: true) == item.book
                    group.addTask {
                        guard current else { return (index, .failure(.changed)) }
                        do { return (index, .success(try await service.process(item, checking: checking))) }
                        catch { return (index, .failure(.reason(error))) }
                    }
                    active += 1
                }
                guard let (index, arrival) = await group.next(), generation == self.generation else { break }
                active -= 1
                let item = cloudOffer.items[index]
                switch arrival {
                case .success(let checked):
                    if checking, currentBook(for: item.book, quietly: true) != item.book {
                        completedCloudBooks.insert(item.book.id)
                        cloudOffer.failures.insert(.changed)
                    } else if checking {
                        cloudOffer.items[index] = checked
                    } else {
                        await searchArrival(checked, generation: generation)
                    }
                case .failure(let reason):
                    cloudOffer.failures.insert(reason)
                    if reason.stopsBatch {
                        group.cancelAll()
                        return
                    }
                    // A permanent refusal must not hold up the offer
                    // for other books whose sizes did come through.
                    completedCloudBooks.insert(item.book.id)
                }
                guard generation == self.generation else { break }
                done += 1
                let now = ContinuousClock.now
                #if DEBUG
                if first == nil && cloudTally.booksSearched > before { first = SyncFolderIO.seconds(of: now - start) }
                #endif
                let speak = Self.shouldAnnounceCloudProgress(
                    since: now - lastAnnouncement, newBooks: done - lastCount, remaining: indices.count - done
                )
                guard speak || now - lastUpdate >= Self.publishInterval else { continue }
                lastUpdate = now
                if speak {
                    lastAnnouncement = now
                    lastCount = done
                }
                updateCloudProgress(done: done, total: indices.count, checking: checking,
                                    elapsed: SyncFolderIO.seconds(of: now - start), speak: speak)
            }
        }
        guard generation == self.generation else { return }
        #if DEBUG
        if let trial, !checking {
            let elapsed = SyncFolderIO.seconds(of: ContinuousClock.now - start)
            print("CLOUD SEARCH width \(trial), searched \(cloudTally.booksSearched - before) of \(indices.count), offered bytes \(cloudOffer.bytes ?? 0), first book seconds \(first ?? -1), total seconds \(elapsed)") // l10n: no (opt-in timing)
        }
        #endif
        searchTask = nil
        showCloudOffer()
        announceTheEnd()
    }

    /// Fold one book into the original tally, keeping local rows and
    /// any Show All expansion. Reject late results after deletion or Stop.
    private func searchArrival(_ item: LibrarySearchCloud.Item, generation: Int) async {
        let (outcome, result, changed) = await searchOne(item.book, limits: .library, pointer: item.version)
        guard generation == self.generation else { return }
        guard !changed, currentBook(for: item.book, quietly: true) == item.book else {
            completedCloudBooks.insert(item.book.id)
            cloudOffer.failures.insert(.changed)
            return
        }
        guard case .finished(let one) = outcome, one.booksSearched == 1 else {
            cloudOffer.failures.insert(.unavailable)
            return
        }
        completedCloudBooks.insert(item.book.id)
        cloudTally.booksInCloud = max(0, cloudTally.booksInCloud - 1)
        cloudTally.booksSearched += 1
        cloudTally.matches += one.matches
        cloudTally.booksWithMatches += one.booksWithMatches
        cloudTally.booksPastTheLimit += one.booksPastTheLimit
        if let result {
            var group = LibrarySearchGroup(result)
            group.order = item.order
            pendingCloudGroups.append(group)
        }
    }

    /// Flush on the same interval as local results, and always before
    /// counting visible matches for Stop or the finished status.
    private func publishCloudGroups() {
        guard !pendingCloudGroups.isEmpty else { return }
        groups = Self.merged(groups, adding: pendingCloudGroups)
        pendingCloudGroups = []
    }

    /// Give an estimate from elapsed wall time after the first wave,
    /// including waits and parsing. Only the caller's spaced updates and
    /// the final status are announced.
    private func updateCloudProgress(done: Int, total: Int, checking: Bool, elapsed: Double, speak: Bool) {
        let title = checking ? LibrarySearchWording.checkSizes : LibrarySearchWording.downloadText
        var lines = [CountWording.part(done, of: CountWording.books(total))]
        if done >= LibrarySearchCloud.width, done < total {
            lines.append(ImportProgressWording.timeLeft(elapsed * Double(total - done) / Double(done)))
        }
        let words = ImportProgressWording.spokenStatus(title: title, lines: lines)
        cloudProgress = words
        status = .searching(LibrarySearchTally(booksGiven: total, booksSearched: done))
        if speak { announce(words) }
    }

    // MARK: The List

    /// What the window lists: each book's heading, the first of its matches,
    /// up to `shownPerBook` each and `shownInAll` in all, except a book whose
    /// matches the listener asked for in full, and what follows them.
    var sections: [LibrarySearchSection] {
        var budget = Self.shownInAll
        return groups.map { group in
            let wanted = group.showsAll ? group.matches.count : min(Self.shownPerBook, budget)
            let shown = Array(group.matches.prefix(max(0, wanted)))
            if !group.showsAll { budget -= shown.count }
            let rows = shown.enumerated().map { LibrarySearchMatchRow(book: group.book, match: $1, ordinal: $0) }
            let more: LibrarySearchSection.More
            if group.showsAll {
                more = group.countReachedLimit || group.matchCount > shown.count ? .beyondShowAll : .nothing
            } else {
                more = group.countReachedLimit || group.matchCount > shown.count ? .showAll : .nothing
            }
            return LibrarySearchSection(group: group, rows: rows, more: more)
        }
    }

    /// The match that Return in the Mac's search field goes to: the first of what the field asks for. Nil while the list still
    /// shows the last search's matches, as it does until the next search has begun.
    var firstRow: LibrarySearchMatchRow? {
        guard query == foundQuery, options == foundOptions else { return nil }
        return sections.firstResult { $0.rows.first }
    }

    // MARK: Opening a Match

    /// Opens the book of `row` at its match, as found by the search that
    /// listed it; when the book has left the library since, says so instead.
    /// A feed's item is still there while any search could read it, whatever
    /// this search's place and feeds are now: one whose feed was deleted is
    /// gone, and an episode moved to the library since opens as the book it
    /// has become (DR03).
    func open(_ row: LibrarySearchMatchRow) {
        guard currentBook(for: row.book) != nil else { return }
        opener(row, foundQuery, foundOptions)
    }

    /// Open and Show All follow the same ID, even after an episode has
    /// moved into the library. Never read its abandoned package.
    private func currentBook(for book: LibrarySearchBook, quietly: Bool = false) -> LibrarySearchBook? {
        let current: LibrarySearchBook?
        if let lookup = source.currentBook {
            current = lookup(book.id)
        } else if let ids = source.searchableIDs {
            current = ids().contains(book.id) ? book : nil
        } else {
            current = source.books(LibrarySearchRequest(includesFeeds: true)).first { $0.id == book.id }
        }
        if current == nil && !quietly { announce(LibrarySearchWording.bookGone(title: book.spokenTitle)) }
        return current
    }

    /// Opens `row`'s book at its match, as opening a book from the Library
    /// does: asks the book's reader to move to the match
    /// (`LibrarySearchJumpRequests`), then opens the book's reader window, or
    /// brings it forward when it is open, through the window router
    /// (`.openBookWindow`), which refuses while the library moves.
    static func openInReader(_ row: LibrarySearchMatchRow, query: String, options: TextSearchOptions) {
        LibrarySearchJumpRequests.shared.request(bookID: row.book.id, match: row.match, query: query, options: options)
        NotificationCenter.default.post(name: .openBookWindow, object: row.book.id)
    }

    // MARK: Show All

    /// Lists up to Search in Book's limit of the matches in the book
    /// `bookID`, searching that book again with the current query and
    /// options, and says how many it lists.
    func showAllMatches(in bookID: UUID) {
        guard let group = groups.first(where: { $0.id == bookID }),
              let book = currentBook(for: group.book) else { return }
        let generation = generation
        stopShowAll()
        showAllTask = Task { [weak self] in
            guard let self else { return }
            let scan = await searchOne(book, limits: .wholeBook)
            finishShowAll(of: group, outcome: scan.outcome, result: scan.result, generation: generation)
        }
    }

    /// A downloaded book and Show All both search exactly one book on
    /// the search queue. Neither may sweep the rest of the library.
    private func searchOne(
        _ book: LibrarySearchBook, limits: LibrarySearchLimits, pointer: ContentFileIdentity? = nil
    ) async -> (outcome: LibrarySearchOutcome, result: LibrarySearchBookResult?, changed: Bool) {
        let query = foundQuery
        let options = foundOptions
        let runner = runner
        let queue = queue
        let flag = LibrarySearchCancellation()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async {
                    let found = OSAllocatedUnfairLock<LibrarySearchBookResult?>(initialState: nil)
                    let outcome = runner(query, options, [book], limits, { flag.isCancelled }, { result, _ in
                        found.withLock { $0 = result }
                    })
                    // Check the version on this queue, never on the main actor.
                    let changed = pointer.map { !book.stillNeedsText(for: $0) } ?? false
                    continuation.resume(returning: (outcome, found.withLock { $0 }, changed))
                }
            }
        } onCancel: {
            flag.cancel()
        }
    }

    /// Lists the book's matches a Show All search found, when the search
    /// they belong to is still current and the Show All was not stopped
    /// (`stopShowAll()`): one stopped just as its search found every match
    /// lists and says nothing. Called from the Show All's own task.
    ///
    /// The list takes what the book holds now, which may be more or fewer
    /// matches than the search of the library found, or none, and then its
    /// heading stays and says so. Of a book that can't be read now, the
    /// matches stay as they are, with Show All to press again (B412).
    private func finishShowAll(
        of group: LibrarySearchGroup,
        outcome: LibrarySearchOutcome,
        result: LibrarySearchBookResult?,
        generation: Int
    ) {
        guard !Task.isCancelled, generation == self.generation else { return }
        showAllTask = nil
        guard case .finished(let tally) = outcome, let index = groups.firstIndex(where: { $0.id == group.id }) else { return }
        let unread = Self.unsearchedNotes(tally)
        guard unread.isEmpty else { return announce(SentenceWording.semicolonJoined(unread)) }
        var updated = groups[index]
        updated.book = result?.book ?? updated.book
        updated.matches = result?.matches ?? []
        updated.matchCount = result?.matchCount ?? 0
        updated.countReachedLimit = result?.countReachedLimit ?? false
        updated.showsAll = true
        groups[index] = updated
        guard !updated.matches.isEmpty else { return announce(updated.heading) }
        announce(LibrarySearchWording.listedAll(
            updated.matches.count,
            of: updated.matchCount,
            isLowerBound: updated.countReachedLimit,
            bookTitle: updated.book.spokenTitle
        ))
    }

    // MARK: The Books of a Library

    /// The books of `library` a search reads: every book of the library's
    /// own that has a package, where its content.md is, in the order of
    /// their titles, as the Library sorts them by title. Feed items are left
    /// out, as the Library's lists leave them out.
    static func searchableBooks(in library: Library) -> [LibrarySearchBook] {
        LibrarySearchSelection.books(in: library, request: .wholeLibrary)
    }
}

// MARK: - The Command

extension Notification.Name {
    /// Posted by Edit > Find > Search Library… and its key, in any window:
    /// the Search Library window opens, or comes forward
    /// (`LibrarySearchWindowController`).
    static let searchLibrary = Notification.Name("searchLibrary")
}

// MARK: - Between the Search and the Main Actor

/// What a running search has found and not yet published: the engine adds
/// to it from its threads, and the model takes it on the main actor.
final class LibrarySearchInbox: Sendable {
    /// The results waiting, the latest tally, and whether anything was taken.
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// The inbox's contents.
    private struct State: Sendable {
        var results: [LibrarySearchBookResult] = []
        var tally: LibrarySearchTally?
        var taken = false
    }

    /// Adds `result`, when the book had matches, and `tally`, kept when it
    /// has counted more books than the one kept: tallies are made in order
    /// under the engine's lock but may arrive out of order.
    func add(_ result: LibrarySearchBookResult?, _ tally: LibrarySearchTally) {
        state.withLock { state in
            if let result { state.results.append(result) }
            if (state.tally?.booksDone ?? -1) < tally.booksDone { state.tally = tally }
        }
    }

    /// Takes everything waiting, as one batch. The last one of a search that is stopped (`atTheEnd`) counts as the first
    /// when none came before it, though it is empty, so the rows of an older search never stay under its words (B411).
    func take(atTheEnd: Bool = false) -> LibrarySearchModel.Batch {
        state.withLock { state in
            let batch = LibrarySearchModel.Batch(
                results: state.results,
                tally: state.tally,
                isFirst: !state.taken && (atTheEnd || !state.results.isEmpty || state.tally != nil)
            )
            if batch.isFirst { state.taken = true }
            state.results = []
            return batch
        }
    }
}

/// A search's cancel, which the engine asks from its threads.
final class LibrarySearchCancellation: Sendable {
    /// Whether the search was cancelled.
    private let cancelled = OSAllocatedUnfairLock(initialState: false)

    /// Whether the search was cancelled.
    var isCancelled: Bool {
        cancelled.withLock { $0 }
    }

    /// Cancels the search.
    func cancel() {
        cancelled.withLock { $0 = true }
    }
}
