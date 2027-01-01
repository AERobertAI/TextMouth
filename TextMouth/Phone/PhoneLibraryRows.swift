import Combine
import Foundation
import TextMouthBase
import TextMouthParsers

/// What a Library screen hears of the open book, from the session's snapshot:
/// which book it is, and whether it plays. Nothing else, so the screen never
/// hears the book's place move.
struct PhoneLibraryListening: Equatable, Sendable {
    /// The open book, or nil when none is open.
    let bookID: UUID?
    /// Whether it plays.
    let isPlaying: Bool

    /// No book open.
    static let nothingOpen = PhoneLibraryListening(bookID: nil, isPlaying: false)
}

/// The Continue row as it was last built (the iPhone interface spec, "The
/// Continue row"): the Mac's Continue button, as the first row of every
/// Library screen.
struct PhoneContinueRow: Equatable, Sendable {
    /// The book in reach, which the row opens.
    let bookID: UUID
    /// What VoiceOver says: the Mac's "Continue listening to Emma, 16 minutes
    /// remaining", or "Now Playing: Emma" while it plays.
    let label: String
    /// What it shows, the Mac's "Continue: Emma".
    let visibleTitle: String
    /// The time left it shows, the Mac's "16:00 left", or nil.
    let timeText: String?
    /// Whether the book plays, which the visible Play button shows.
    let isPlaying: Bool
}

/// The rows of one iPhone Library screen, held as values and published only
/// when the list itself changes (the engineering review's F11).
///
/// The library publishes at every checkpoint of a playing book, every 30
/// seconds, and after every move. A list drawn from it would change the
/// playing book's percent and time left in its row, and focus lands on
/// exactly that row after Back: a changed label on a focused element can be
/// spoken over the book. So the screen observes this model, never the
/// library. It hears each change of the library, and republishes only when
/// the list's signature changes: the rows in order, the books' titles and
/// authors, which are in the reading list, and the folders' counts. It builds
/// every row afresh, its progress and time left with it, when the screen
/// appears, when a book stops playing, and when the view, the sort, or the
/// search changes.
///
/// A plain type that compiles on both apps, so the Mac's test host tests it.
@MainActor
final class PhoneLibraryRows: ObservableObject {
    // MARK: - What the Screen Reads

    /// The list's sections, in order.
    @Published private(set) var sections: [PhoneLibrarySection] = []
    /// The Mac's spoken summary of the books listed, "743 books. 14 hours
    /// total remaining at current speed", or nil while searching or with no
    /// books. It is built with the rows, so it never changes as a book plays.
    @Published private(set) var summary: String?
    /// The noun of the feed heading on screen, for the Feed Settings hint.
    private(set) var feedNoun: FeedWording.ItemNoun?
    /// The Continue row, or nil while no book is in reach. Its words change
    /// only when the book starts or stops playing, when the book in reach
    /// changes, and when the rows are built afresh.
    @Published private(set) var continueRow: PhoneContinueRow?

    /// Where the screen is: published, so its title and Library view's value
    /// follow a change even when the rows come out the same.
    @Published private(set) var location: LibraryLocation {
        didSet { if oldValue != location { addressVisit &+= 1 } }
    }
    /// What the search field holds, without the spaces around it; empty when
    /// not searching. Published, so the rows that step aside while searching
    /// follow it.
    @Published private(set) var searchText = ""

    /// Nil outside Edit Mode. The checks belong to this screen, never to
    /// the library or to the folder another screen pushes over this one.
    @Published var editSelection: Set<UUID>? {
        didSet {
            pendingRemovalID = nil
            if (oldValue == nil) != (editSelection == nil) { addressVisit &+= 1 }
        }
    }

    /// A provider that outlasts a view change or Edit Mode stays retired
    /// even if the same list is showing again when the address arrives.
    private var addressVisit = 0

    /// Only the current, unanswered question authorizes removal. No view
    /// redraw is needed when the alert consumes its own authorization.
    var pendingRemovalID: UUID?

    /// The actual book rows, including a feed folder's downloads in its
    /// own order. Continue and undownloaded items never count as books.
    var listedBookIDs: [UUID] {
        rowIDs.compactMap { row -> UUID? in
            guard case .book(let id) = row else { return nil }
            return id
        }
    }

    /// The same copy-on-write books that supplied the rows. A redraw
    /// between an import and its publication must not silently adopt a
    /// replacement as a checked book.
    private var listedBooks: [Book] = []

    /// Only visible, unchanged books can inherit a check from an older list.
    func unchangedIDs(from earlier: [Book]) -> Set<UUID> {
        let visible = Set(listedBookIDs)
        return Set(earlier.compactMap { book in
            guard visible.contains(book.id), let now = library.bookByID(book.id),
                  LibrarySelectionPolicy.sameBook(now, book) else { return nil }
            return book.id
        })
    }

    /// Resolve the ID the listener activated against the current library.
    /// An older menu cannot act on a different folder at the same path.
    func libraryFolder(_ folderID: UUID) -> BookFolder? {
        library.library.folders.first { $0.id == folderID }
    }

    /// A folder offered on opening Move may have gone away during sync.
    /// Library Root has no folder record.
    func hasDestination(_ path: String) -> Bool {
        path.isEmpty || library.library.folders.contains { $0.fullPath == path }
    }

    /// Compute the bar once per render, outside the row loop.
    var editBar: PhoneLibraryEdit? {
        guard let editSelection else { return nil }
        return PhoneLibraryEdit(
            books: listedBooks, checked: editSelection, inList: Set(library.readingList.bookIDs),
            atReadingList: !isSearching && location.keepsItsOwnOrder
        )
    }

    /// Check the live transcription and export stores before closing any
    /// reader. Their published row notes may still be a turn behind.
    func fileRefusal(for books: [Book], moving: Bool) -> String? {
        PhoneLibraryEdit.fileRefusal(
            for: books, moving: moving, transcribing: transcribedBooks.transcribingBookID,
            exporting: BookExportModel.booksBeingExported,
            cloud: { cloudStates.listedState(of: $0) }
        )
    }

    /// A search shows real folder buttons across the Library. Otherwise
    /// use the Mac's rule for direct children, including feeds standing
    /// for their folders. This runs only inside the Folders rotor.
    func folderRotorEntries() -> [ListRotorEntry<PhoneRowID>] {
        guard isSearching || location.view.kind == .folders else { return [] }
        let folders = sections.first { $0.id == "folders" }?.rows ?? []
        let feeds = sections.first { $0.id == "feeds" }?.rows ?? []
        guard !feeds.isEmpty else {
            return folders.map { ListRotorEntry(label: $0.label, id: $0.id) }
        }

        // A feed section can also list descendants. Intersect the direct
        // children with the buttons in the list, even during a refresh.
        let visible = Set(folders.map(\.id) + feeds.map(\.id))
        let children = feedFolders.folderRows(
            library.subfoldersOf(location.folderPath), at: location, articles: library.leadingArticles
        ) { [library] in library.bookCount(inFolderTree: $0.fullPath) }
        return children.rotorEntries.compactMap { entry in
            let id: PhoneRowID = visible.contains(.folder(entry.id)) ? .folder(entry.id) : .feed(entry.id)
            guard visible.contains(id) else { return nil }
            return ListRotorEntry(label: entry.label, id: id)
        }
    }

    /// Downloads appear as their feed's items, counted only once.
    private(set) var searchCounts = (books: 0, folders: 0, items: 0)

    /// Keep the usual count for ordinary results. Name episodes or articles
    /// when a search has found those, even when it found no ordinary book.
    var searchAnnouncement: String {
        let counts = searchCounts
        guard let matches = publishedContents?.feeds.matches, let first = matches.first else {
            return PhoneRowWording.searchCount(books: counts.books, folders: counts.folders)
        }
        let noun = first.listing.noun
        let items = FeedWording.count(counts.items, matches.allSatisfy { $0.listing.noun == noun } ? noun : .item)
        return counts.books == 0 ? items : SentenceWording.commaJoined([CountWording.books(counts.books), items])
    }

    /// How many times the whole list was built. At each new build the screen gives up a title being typed and a key's pending
    /// command, so what only changes a row by itself doesn't count (`rebuildRows(of:)`).
    private(set) var buildCount = 0

    // MARK: - What It Works With

    /// The library the rows come from.
    private let library: LibraryViewModel
    /// The folder the screen lists, by the ID a rename keeps (FU71); nil at
    /// the root, and until the library lists the folder.
    private var folderID: UUID?
    /// Which folders hold feeds, and the feed engine the feeds' rows come from (FR53).
    private let feedFolders: LibraryFeedFolders
    /// The speed time left is counted at.
    private let wordsPerMinute: @MainActor () -> Double
    /// The speed an audiobook with none of its own plays at, which its time
    /// left is counted at (FU33).
    private let defaultAudioSpeed: @MainActor () -> Double
    /// The removal preferences, which name a row's removal.
    private let removalPreferences: @MainActor () -> RemovalPreferences
    /// Which books have a transcript, and which is being transcribed (DR27): the app's store, unless a test gives its own.
    private let transcribedBooks: TranscribedBooks
    /// Which books are in the cloud, and how far a download has come (FR43): the app's store, unless a test gives its own.
    private let cloudStates: BookCloudStates
    /// The signature of the list last published.
    private var publishedSignature: Signature?
    /// What the list last published was built from, for a row that is built again by itself.
    private var publishedContents: Contents?
    /// The book in reach: the open reader's, else the one last opened.
    private let bookInReach: @MainActor () -> Book?
    /// What was last heard of the open book, or nil before the first word.
    private var listening: PhoneLibraryListening?
    /// The library's changes and the book's playing, heard while the model lasts.
    private var subscriptions = Set<AnyCancellable>()
    /// A config change need not publish a new book or dismiss Settings.
    private var articleObserver: PreferenceObserver?

    /// The rows of the screen at `location`.
    ///
    /// - Parameters:
    ///   - library: The library the rows come from.
    ///   - location: Where the screen is.
    ///   - wordsPerMinute: The speed time left is counted at, read at each build.
    ///   - defaultAudioSpeed: The speed an audiobook with none of its own plays
    ///     at, which its time left is counted at, read at each build (FU33).
    ///   - removalPreferences: The removal preferences, read at each build.
    ///   - bookInReach: The book the Continue row opens, read when it is built.
    ///   - listening: The open book and whether it plays, from the session's
    ///     snapshot: when it stops, the rows are built afresh with the place
    ///     it reached.
    ///   - transcribedBooks: Which books have a transcript, and which is being
    ///     transcribed, for the rows' notes and commands: the app's own store
    ///     unless a test gives one.
    ///   - cloudStates: Which books are in the cloud or being downloaded, likewise.
    init(
        library: LibraryViewModel,
        location: LibraryLocation,
        wordsPerMinute: @escaping @MainActor () -> Double,
        defaultAudioSpeed: @escaping @MainActor () -> Double,
        removalPreferences: @escaping @MainActor () -> RemovalPreferences,
        bookInReach: @escaping @MainActor () -> Book?,
        listening: AnyPublisher<PhoneLibraryListening, Never>,
        transcribedBooks: TranscribedBooks = .shared,
        cloudStates: BookCloudStates = .shared
    ) {
        self.library = library
        // The app's own, while the library works with the app's engine; a test's engine has its own.
        feedFolders = .following(library.feeds)
        self.location = location
        self.wordsPerMinute = wordsPerMinute
        self.defaultAudioSpeed = defaultAudioSpeed
        self.removalPreferences = removalPreferences
        self.bookInReach = bookInReach
        self.transcribedBooks = transcribedBooks
        self.cloudStates = cloudStates

        // Keep the current search and checks while refiling the list.
        articleObserver = PreferenceObserver(
            keys: [LeadingArticles.preference.key, LibraryRowPreferences.showsNarrator.key], in: TextMouthRuntime.current.preferences
        ) { [weak self] _ in
            self?.libraryChanged()
        }
        // The library sends the new value before storing it, so the change is
        // read a turn of the main queue later, once it is in place.
        library.libraryPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.libraryChanged()
                }
            }
            .store(in: &subscriptions)
        // A feed subscribed, refreshed, or unsubscribed, and an item downloaded, played, or deleted (FR53): the engine
        // publishes for these, never for how far a download has got, so the rows are built again only when it matters.
        // Read a turn later, as for the library, once the change is in place.
        library.feeds.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.libraryChanged()
                }
            }
            .store(in: &subscriptions)
        // Which audiobooks play a folder of tracks is found off the main thread (`TrackFolderBooks`), after the rows are
        // first built: Edit Manifest… joins a row's commands once it is known (FR84).
        follow(TrackFolderBooks.shared.$bookIDs) { $0.symmetricDifference($1) }
        // A download's progress, a book arriving, and whether the rows say so at all (FR43).
        follow(cloudStates.$states.combineLatest(cloudStates.$syncIsOn, cloudStates.$libraryLocation.map(\.isCloud))) { before, now in
            guard before.1 == now.1, before.2 == now.2 else { return nil }
            // Each holds nearly every book of a synced library, and a download changes one at each step.
            let changed = now.0.lazy.filter { before.0[$0.key] != $0.value }.map(\.key)
            return Set(changed).union(before.0.keys.lazy.filter { now.0[$0] == nil })
        }
        // The kept state and the keep commands, which are there only with sync on (FR43).
        follow(
            KeptBooks.shared.$syncedBookIDs.combineLatest(SyncCenter.shared.$status.map(\.isOn).removeDuplicates())
        ) { before, now in
            before.1 == now.1 ? before.0.symmetricDifference(now.0) : nil
        }
        // A book transcribed, or its transcript deleted, and a transcription beginning or ending (DR27): the row's note
        // ("Transcribed", "Transcribing") and its commands follow.
        follow(transcribedBooks.$bookIDs.combineLatest(transcribedBooks.$transcribingBookID)) { before, now in
            before.0.symmetricDifference(now.0).union(before.1 == now.1 ? [] : [before.1, now.1].compactMap { $0 })
        }
        // "Now Reading", as a book opens or closes while the Library is on the screen.
        follow(library.$openBookIDs) { $0.symmetricDifference($1) }
        // "Locked", found or gone as the books' files are looked at for a password, which changes nothing in the library (FR41).
        library.lockedNotesChanged
            .sink { [weak self] books in
                MainActor.assumeIsolated {
                    self?.rebuildRows(of: books)
                }
            }
            .store(in: &subscriptions)
        listening
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] heard in
                MainActor.assumeIsolated {
                    self?.listeningChanged(to: heard)
                }
            }
            .store(in: &subscriptions)
        rebuild()
    }

    // MARK: - Changing What Is Listed

    /// Builds every row afresh and publishes them: when the screen appears,
    /// and when a book stops playing.
    func rebuild() {
        publish(gather())
    }

    /// A fresh Library starts with the first offered view. A live one
    /// keeps even a hidden view, but picks up edits and falls back if the
    /// definition disappeared. Pushed folders have their own location.
    func followViews(in list: LibraryViewDefinitionList, opening: Bool) -> String? {
        guard location.folderPath.isEmpty else {
            rebuild()
            return nil
        }
        let shown = library.shownView(opening ? nil : location.view.id, in: list, center: library.feeds)
        if shown.view != location.view {
            show(LibraryLocation(view: shown.view, folderPath: ""))
        } else {
            // A sort-only edit lives in library.json, outside the definition.
            rebuild()
        }
        return shown.fellBack ? LibraryViewPickerWording.deletedView(nowShowing: shown.view.name, isPhone: true) : nil
    }

    /// Take the location from the screen that actually opens Search
    /// Library. Back reveals an existing parent without changing its rows.
    func prepareLibrarySearch() {
        library.shownLocation = location
    }

    /// A pasted or dropped address can arrive after Back or a sync. Check
    /// the live folder, even if the rows haven't heard of its replacement yet.
    func addressDestination(in screen: SheetConfirmations) -> @MainActor () -> LibraryLocation? {
        { [weak self, location, folderID, addressVisit, stillOpen = screen.stillOpen] in
            guard let self, stillOpen(), self.addressVisit == addressVisit,
                  self.location == location, self.editSelection == nil else { return nil }
            if location.folderPath.isEmpty { return location }
            guard let folderID, self.library.library.folders.contains(where: {
                $0.id == folderID && $0.fullPath == location.folderPath
            }) else { return nil }
            return location
        }
    }

    /// Capture the chosen sort before dismissal. The Library can stay
    /// alive behind a reader and return with the very same rows.
    func sortIsCurrent(in screen: SheetConfirmations) -> @MainActor () -> Bool {
        let sort = library.sortState(at: location)
        return { [weak self, location, stillOpen = screen.stillOpen] in
            stillOpen() && self?.location == location && self?.library.sortState(at: location) == sort
        }
    }

    /// Shows `location`, as when the view or the sort changes.
    func show(_ location: LibraryLocation) {
        // A different view starts unchecked. A sort keeps the same location.
        if self.location != location, editSelection != nil { editSelection = [] }
        self.location = location
        rebuild()
    }

    /// Lists what `text` finds across the whole library, or, when it is
    /// empty, the screen's own list again.
    func search(for text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != searchText else { return }
        searchText = text
        rebuild()
    }

    /// Whether the list shows search results.
    var isSearching: Bool {
        !searchText.isEmpty
    }

    /// A missing keyboard action can only explain the refusal. Calling
    /// moveSelection to obtain its words could move a book in the order
    /// hidden by a search, or in one changed since the rows were built.
    func moveRefusal(on id: PhoneRowID, direction: Int) -> String {
        guard !isSearching else { return PhoneRowWording.clearSearchToMove }
        guard let target = location.reorderTarget(sortedBy: library.sortState(at: location)) else {
            return ManualBookOrder.noArrangedOrderAnnouncement(at: location)
        }
        guard case .book(let bookID) = id, let book = library.bookByID(bookID) else {
            return ManualBookOrder.noBookToMoveAnnouncement
        }
        if case .folder = target, book.isFeedItem {
            return ManualBookOrder.feedItemCannotMoveAnnouncement(book.title)
        }
        return ManualBookOrder.cannotMoveAnnouncement(book.title, direction: direction)
    }

    /// A menu may outlive the row that offered it. Recheck the visible
    /// command before writing any order, then report the book's new place.
    func move(_ book: Book, direction: Int) -> String {
        let id = PhoneRowID.book(book.id)
        let action: PhoneLibraryOffer.Action = direction < 0 ? .moveUp : .moveDown
        guard !isSearching, row(id)?.commands.contains(where: { $0.action == action }) == true,
              let target = location.reorderTarget(sortedBy: library.sortState(at: location))
        else { return moveRefusal(on: id, direction: direction) }
        let result = library.moveBook(book.id, direction: direction, in: target)
        rebuild()
        return result?.placeAnnouncement ?? ManualBookOrder.cannotMoveAnnouncement(book.title, direction: direction)
    }

    // MARK: - Reading the Rows

    /// The Mac's routing for the current screen or a folder row, including
    /// a search result from another part of the library. Resolve it at the
    /// time of the action in case the folder now holds a feed.
    func settingsTarget(for folder: BookFolder? = nil) -> LibraryFolderSettingsTarget? {
        LibraryFolderSettingsTarget.of(
            category: folder == nil ? location.category : .folders,
            folderPath: folder?.fullPath ?? location.folderPath,
            folders: library.library.folders,
            feedID: { feedFolders.feedID(inFolder: $0) },
            feedTitle: { feedFolders.center.store.records[$0]?.feed.title }
        )
    }

    /// Every row's identity, in the list's order.
    var rowIDs: [PhoneRowID] {
        sections.flatMap { $0.rows.map(\.id) }
    }

    /// The row `id` as the list shows it now, or nil.
    func row(_ id: PhoneRowID) -> PhoneRowValue? {
        sections.lazy.flatMap(\.rows).first { $0.id == id }
    }

    /// Whether the list has a row `id`.
    func contains(_ id: PhoneRowID) -> Bool {
        row(id) != nil
    }

    /// The row focus goes to once the row `id` leaves the list: the row after
    /// it, or the one before it when it was the last; nil when it was alone,
    /// or isn't listed. Asked before the row leaves.
    func neighbor(of id: PhoneRowID) -> PhoneRowID? {
        let ids = rowIDs.filter(Self.isListed)
        guard let index = ids.firstIndex(of: id) else { return nil }
        if ids.indices.contains(index + 1) {
            return ids[index + 1]
        }
        return index > 0 ? ids[index - 1] : nil
    }

    /// Whether `id` is a book's or a folder's row, which focus can land on in
    /// place of a row that left, rather than a sentence.
    private nonisolated static func isListed(_ id: PhoneRowID) -> Bool {
        if case .note = id { return false }
        return true
    }

    // MARK: - Hearing the Library and the Book

    /// Builds the rows again that a change in one of the app's stores concerns. `store` gives what it holds, now and after each
    /// change; `changed` says whose rows differ between two of those, or nil for every row. The rows are built a turn of the main
    /// queue later, once the store itself holds the change.
    private func follow<Held: Sendable>(
        _ store: some Publisher<Held, Never>, changed: @escaping (_ before: Held, _ now: Held) -> Set<UUID>?
    ) {
        var last: Held?
        store
            .receive(on: DispatchQueue.main)
            .sink { [weak self] now in
                MainActor.assumeIsolated {
                    let before = last
                    last = now
                    if let before { self?.rebuildRows(of: changed(before, now)) }
                }
            }
            .store(in: &subscriptions)
    }

    /// Builds the rows of the books `bookIDs` again and leaves the others alone; nil builds every row. It is for what a row says
    /// and offers by itself, such as how far its book's download has come, which moves no row and changes no word around it. In a
    /// library of a thousand books the whole list takes a large part of a second, in which VoiceOver waits (FU60).
    private func rebuildRows(of bookIDs: Set<UUID>?) {
        guard let bookIDs, let contents = publishedContents else {
            rebuild()
            return
        }
        guard !bookIDs.isEmpty else { return }
        var built = sections
        var isChanged = false
        // Build no index for a single change or for changes off screen.
        // The temporary index spans the matching feeds of a title search.
        lazy var actionsByBook: [UUID: [FeedItemAction]] = {
            if let folder = contents.feeds.folder {
                return PhoneFeedRows.actionsByBook(for: bookIDs, in: folder.listing.entries)
            }
            let entries = contents.feeds.matches.lazy.map(\.listing.entries).joined()
            return PhoneFeedRows.actionsByBook(for: bookIDs, in: entries)
        }()
        for section in built.indices {
            for (place, row) in built[section].rows.enumerated() {
                guard case .book(let id) = row.id, bookIDs.contains(id), let book = library.bookByID(id) else { continue }
                let actions: [FeedItemAction]
                if bookIDs.count > 1 {
                    actions = actionsByBook[id] ?? []
                } else {
                    let listing = contents.feeds.folder?.listing
                        ?? contents.feeds.matches.first { $0.feedID == book.feedLink?.feedID }?.listing
                    actions = listing.map { PhoneFeedRows.bookActions(for: id, in: $0.entries) } ?? []
                }
                let fresh = bookRow(book, in: contents, feedActions: actions)
                guard fresh != row else { continue }
                built[section].rows[place] = fresh
                isChanged = true
            }
        }
        if isChanged {
            sections = built
        }
    }

    /// Builds the rows afresh once a book stops playing, so they say the
    /// place it reached; otherwise only the Continue row changes, as the
    /// book starts playing or another opens.
    private func listeningChanged(to heard: PhoneLibraryListening) {
        let stopped = listening?.isPlaying == true && !heard.isPlaying
        listening = heard
        if stopped {
            rebuild()
        } else {
            refreshContinueRow()
        }
    }

    /// Builds the Continue row for the book in reach now, and publishes it
    /// only when it differs.
    private func refreshContinueRow() {
        let built = continueRow(for: bookInReach())
        if built != continueRow {
            continueRow = built
        }
    }

    /// The Continue row of `book`: "Now Playing: Emma" while it is the open
    /// book and plays, and otherwise the Mac's Continue label with the time
    /// left now.
    private func continueRow(for book: Book?) -> PhoneContinueRow? {
        guard let listed = book else { return nil }
        let book = library.livePositions.applied(to: listed)
        let isPlaying = listening?.bookID == book.id && listening?.isPlaying == true
        // The row never opens the book from the Reading List.
        let speeds = self.speeds(around: book, fromReadingList: false)
        return PhoneContinueRow(
            bookID: book.id,
            label: isPlaying
                ? PhoneRowWording.nowPlayingLabel(title: book.title)
                : PhoneRowWording.continueLabel(for: book, wordsPerMinute: speeds.wpm, defaultAudioSpeed: speeds.audio),
            visibleTitle: PhoneRowWording.continueVisibleTitle(for: book),
            timeText: isPlaying ? nil : PhoneRowWording.continueTimeText(for: book, wordsPerMinute: speeds.wpm, defaultAudioSpeed: speeds.audio),
            isPlaying: isPlaying
        )
    }

    /// The speeds `book`'s time left is counted at where it has none of its
    /// own: its feed's or folder's, or the list's for a book opened from the
    /// Reading List, else the global ones (FR23).
    private func speeds(around book: Book, fromReadingList: Bool) -> (wpm: Double, audio: Double) {
        library.playbackScopes.places.speeds(
            around: book, fromReadingList: fromReadingList, wpm: wordsPerMinute(), defaultAudioSpeed: defaultAudioSpeed()
        )
    }

    /// Rebuilds the rows only when the library's change changed the list's
    /// signature, not at a checkpoint that moved a reading position alone.
    private func libraryChanged() {
        let gathered = gather()
        guard gathered.signature != publishedSignature else {
            // Two notes of a book change its own row alone: "New", gone once another device has opened it, and what the row says of a
            // web address, "Couldn't be reloaded" after three failures and "Not loaded on this iPhone yet" until it has come (FR69).
            let noted = zip(publishedContents?.booksForChanges ?? [], gathered.contents.booksForChanges).filter { old, new in
                old.isUnopened != new.isUnopened || WebSourceWording.rowNote(for: old) != WebSourceWording.rowNote(for: new)
            }
            publishedContents = gathered.contents
            rebuildRows(of: Set(noted.map(\.1.id)))
            // The book in reach may have left the library, or been renamed,
            // with the list itself unchanged.
            let reach = bookInReach()
            if reach?.id != continueRow?.bookID || reach.map({ PhoneRowWording.continueVisibleTitle(for: $0) }) != continueRow?.visibleTitle {
                refreshContinueRow()
            }
            return
        }
        publish(gathered)
    }

    // MARK: - Building

    /// What a list holds, gathered from the library before any row's words
    /// are made, so a change can be compared cheaply first.
    private struct Contents {
        /// One choice for the whole list, including the section index.
        let articles: LeadingArticles
        /// Whether audiobooks' rows say who narrates them (FR121), likewise
        /// one choice for the whole list.
        let showsNarrator: Bool
        /// The folders listed.
        var folders: [BookFolder] = []
        /// The books listed, in order.
        var books: [Book] = []
        /// A feed folder already has its downloads in books. In a search
        /// they appear only under their feed. Apply the same invalidation
        /// rules to both, keeping the count of ordinary books separate.
        var booksForChanges: [Book] {
            var listed = books
            for match in feeds.matches {
                for case .book(let book, _) in match.listing.entries { listed.append(book) }
            }
            return listed
        }
        /// The field the books are sorted by, which decides letter sections.
        var sortField: LibrarySortField = .title
        /// Each book's moves through the order the list shows, where the
        /// listener arranges it.
        var moves: [UUID: LibraryManualMoves]?
        /// The books in the reading list.
        var inReadingList: Set<UUID> = []
        /// Whether the list is the Reading List, whose rows don't say so.
        var atReadingList = false
        /// The sentence shown where nothing is listed.
        var note: PhoneRowNote?
        /// Whether the books' heading is shown with the sentence.
        var noteHasBooksHeader = false
        /// What the screen holds of feeds: the Feeds section, feeds' folders, and a feed folder's items (FR53).
        var feeds = PhoneFeedRows.Gathered()
        /// Whether the books are listed at all: not in a view that lists feeds alone, whose Feeds section is all it has.
        var listsBooks = true
        /// The places whose own speeds the time left is counted at (FR23).
        var places = PlaybackPlaces.none
        /// The list's signature.
        var signature: Signature {
            Signature(
                folders: folders.map { Signature.FolderEntry(id: $0.id, path: $0.fullPath, name: $0.name) },
                feeds: feeds.signature,
                books: booksForChanges.map {
                    Signature.BookEntry(
                        id: $0.id, title: $0.title, author: $0.briefAuthor,
                        language: articles.sortsWithoutArticles ? $0.epubLanguage : nil,
                        inReadingList: inReadingList.contains($0.id),
                        narrator: $0.rowNarrator(shown: showsNarrator)
                    )
                },
                articles: articles, sortField: sortField,
                note: note, places: places
            )
        }
    }

    /// What decides whether a change of the library changes the list: the
    /// rows in order and the words that name them, never a reading position.
    /// Folder counts are added as the folders are read.
    private struct Signature: Equatable {
        /// A sync fold can change only the ID that Open and the rotor use.
        struct FolderEntry: Equatable {
            let id: UUID
            let path: String
            let name: String
        }
        /// A book listed, by the words that name it.
        struct BookEntry: Equatable {
            let id: UUID
            let title: String
            let author: String
            let language: String?
            let inReadingList: Bool
            let narrator: String?
        }
        let folders: [FolderEntry]
        /// What the feeds on the screen say (FR53).
        let feeds: [String]
        let books: [BookEntry]
        let articles: LeadingArticles
        let sortField: LibrarySortField
        let note: PhoneRowNote?
        /// The speeds the time left is counted at, where a place has its own.
        let places: PlaybackPlaces
        var folderCounts: [Int] = []
    }

    /// Keeps a folder's screen on its folder when a sync or another screen
    /// renames or moves it: the screen is told the folder's new path, and
    /// its checks stay, since it is the same folder (FU71).
    private func followRenamedFolder() {
        guard !location.folderPath.isEmpty else { return }
        let folders = library.library.folders
        if let folderID, let folder = folders.first(where: { $0.id == folderID }) {
            if folder.fullPath != location.folderPath { location.folderPath = folder.fullPath }
        } else {
            folderID = folders.first { $0.fullPath == location.folderPath }?.id
        }
    }

    /// What the list holds now: the search's results across the library, or
    /// the location's folders and books.
    private func gather() -> (contents: Contents, signature: Signature) {
        followRenamedFolder()
        var contents = Contents(
            articles: library.leadingArticles,
            showsNarrator: LibraryRowPreferences.showsNarrator.read(from: TextMouthRuntime.current.preferences)
        )
        contents.inReadingList = Set(library.readingList.bookIDs)
        contents.places = library.playbackScopes.places
        if isSearching {
            gatherSearch(into: &contents)
        } else {
            gatherLocation(into: &contents)
        }
        var signature = contents.signature
        signature.folderCounts = contents.folders.map { library.bookCount(inFolderTree: $0.fullPath) }
        return (contents, signature)
    }

    /// The search's results: every folder whose name holds the text, by
    /// path, and every book whose title or author does, in All Items' sort,
    /// as the Mac's search compares them (ignoring case and the kind of
    /// apostrophe).
    private func gatherSearch(into contents: inout Contents) {
        let query = LibraryViewModel.searchQuery(in: searchText)
        contents.folders = library.library.folders
            .filter { $0.name.foldingCaseApostrophesAndSpaces().contains(query) }
            .sortedStably { $0.fullPath.localizedStandardCompare($1.fullPath) == .orderedAscending }
        // A feed's folder found by name still says it is a feed's (FR53).
        for folder in contents.folders {
            if let feedID = feedFolders.feedID(inFolder: folder.id) {
                contents.feeds.heldFeedCounts[folder.id] = feedFolders.center.counts(of: feedID)
            }
        }
        let everything = LibraryLocation(category: .allItems, folderPath: "")
        contents.books = library.displayedBooks(at: everything, matching: searchText)
        contents.sortField = library.sortState(at: everything).field
        contents.feeds.matches = PhoneFeedRows.search(
            searchText, in: library, alreadyListed: Set(contents.books.map(\.id)), articles: contents.articles,
            wordsPerMinute: wordsPerMinute(), defaultAudioSpeed: defaultAudioSpeed()
        )
        if contents.books.isEmpty && contents.folders.isEmpty && contents.feeds.matches.isEmpty {
            contents.note = .noMatches
        }
    }

    /// The location's own list: its folders in Folders, its books in the
    /// order of its sort, and the sentence where it has nothing.
    private func gatherLocation(into contents: inout Contents) {
        if library.library.books.isEmpty && library.library.folders.isEmpty {
            contents.note = .emptyLibrary
            return
        }
        let sort = library.sortState(at: location)
        contents.sortField = sort.field
        contents.atReadingList = location.keepsItsOwnOrder
        contents.books = library.displayedBooks(at: location)
        // The feeds on the screen (FR53): the Feeds section, the folders without the feeds' that it stands for, and a
        // feed's own folder's items.
        contents.feeds = PhoneFeedRows.gather(
            at: location,
            subfolders: location.view.kind == .folders ? library.subfoldersOf(location.folderPath) : [],
            books: contents.books,
            articles: contents.articles,
            in: library,
            feedFolders: feedFolders,
            wordsPerMinute: wordsPerMinute(),
            defaultAudioSpeed: defaultAudioSpeed()
        )
        contents.folders = contents.feeds.folders
        // A view that lists feeds alone has no books to list, nor a heading for them.
        contents.listsBooks = location.view.filter?.listsOnlyFeeds != true
        if location.reorderTarget(sortedBy: sort) != nil {
            contents.moves = LibraryManualMoves.moves(in: contents.books)
        }
        guard contents.books.isEmpty, contents.feeds.folder == nil else { return }
        contents.noteHasBooksHeader = contents.listsBooks
        let hasFeeds = !contents.feeds.feeds.isEmpty
        switch location.view.kind {
        case .readingList:
            contents.note = .emptyReadingList
        case .folders:
            contents.note = contents.folders.isEmpty && !hasFeeds ? .emptyFolder : nil
        case .filter:
            contents.note = hasFeeds ? nil : .emptyView
        }
    }

    /// Builds the rows of `gathered` and publishes them, with its signature,
    /// leaving alone what hasn't changed so the screen isn't redrawn for
    /// nothing.
    private func publish(_ gathered: (contents: Contents, signature: Signature)) {
        buildCount += 1
        publishedSignature = gathered.signature
        let contents = gathered.contents
        publishedContents = contents
        feedNoun = contents.feeds.folder?.listing.noun
        let built = sections(of: contents)
        if built != sections {
            sections = built
        }
        // Even an identical label can hide a replacement. Reconcile the
        // checks before discarding the books the listener actually checked.
        if let editSelection, !editSelection.isEmpty {
            let remaining = unchangedIDs(from: listedBooks.filter { editSelection.contains($0.id) })
            if remaining != editSelection { self.editSelection = remaining }
        }
        listedBooks = listedBookIDs.compactMap { library.bookByID($0) }
        let newSummary = summary(of: contents)
        if newSummary != summary {
            summary = newSummary
        }
        let items = contents.feeds.matches.reduce(0) { $0 + $1.listing.entries.count }
        searchCounts = isSearching ? (contents.books.count, contents.folders.count, items) : (0, 0, 0)
        refreshContinueRow()
    }

    /// The sections of `contents`: the folders, the feeds, then the books, by
    /// letter where the sort and their number call for it, or the sentence;
    /// in a feed's own folder, its items and then its other books.
    private func sections(of contents: Contents) -> [PhoneLibrarySection] {
        var sections: [PhoneLibrarySection] = []
        if !contents.folders.isEmpty {
            sections.append(PhoneLibrarySection(
                id: "folders",
                header: PhoneLibraryVocabulary.foldersHeader,
                indexLabel: nil,
                rows: contents.folders.map { folderRow($0, in: contents) }
            ))
        }
        // A feed's folder: its items, newest first, a downloaded one as its book's row, under the Mac's heading
        // counting them (FR53); then the books that came from no item.
        if let feedFolder = contents.feeds.folder {
            sections += feedFolderSections(of: feedFolder, in: contents)
            return sections
        }
        for match in contents.feeds.matches {
            sections.append(feedItemsSection(
                match.listing, in: contents, id: "feed-items-\(match.feedID)", title: match.title
            ))
        }
        // The Feeds section, after Folders and before Books, as the Mac's list has it (FR53).
        if !contents.feeds.feeds.isEmpty {
            sections.append(PhoneLibrarySection(
                id: "feeds",
                header: FeedWording.feedsSectionTitle,
                indexLabel: nil,
                rows: contents.feeds.feeds.map(PhoneFeedRows.feedRow)
            ))
        }
        // A view that lists feeds alone lists no books, so it has no Books heading.
        guard contents.listsBooks else { return sections }
        if let note = contents.note {
            let header = contents.noteHasBooksHeader ? CountWording.booksHeader(of: []) : nil
            sections.append(PhoneLibrarySection(id: "note", header: header, indexLabel: nil, rows: [.note(note)]))
            return sections
        }
        // A search that found folders alone lists no books' section. A folder
        // holding only folders keeps the Mac's "Books (0)", with no rows.
        if contents.books.isEmpty && isSearching {
            return sections
        }
        let header = CountWording.booksHeader(of: contents.books)
        guard PhoneLibrarySections.usesLetters(sortedBy: contents.sortField, count: contents.books.count) else {
            sections.append(PhoneLibrarySection(id: "books", header: header, indexLabel: nil, rows: contents.books.map { bookRow($0, in: contents) }))
            return sections
        }
        // The books' heading, then a heading for each letter. A List can't
        // nest sections, so the heading stands as a section of its own.
        sections.append(PhoneLibrarySection(id: "books", header: header, indexLabel: nil, rows: []))
        for (number, run) in PhoneLibrarySections.letterRuns(
            of: contents.books, sortedBy: contents.sortField, articles: contents.articles
        ).enumerated() {
            sections.append(PhoneLibrarySection(
                id: "letter-\(number)-\(run.letter)",
                header: run.letter,
                indexLabel: run.letter,
                rows: run.books.map { bookRow($0, in: contents) }
            ))
        }
        return sections
    }

    /// Search and a feed folder use the same commands and labels. Search
    /// adds the feed's title so two identically named entries have context.
    private func feedItemsSection(
        _ listing: FeedFolderListing, in contents: Contents, id: String = "feed-items", title: String? = nil
    ) -> PhoneLibrarySection {
        let heading = FeedWording.sectionTitle(listing.noun, count: listing.entries.count, total: listing.total)
        return PhoneLibrarySection(
            id: id,
            header: title.map { SentenceWording.commaJoined([$0, heading]) } ?? heading,
            indexLabel: nil,
            rows: listing.entries.map { entry in
                switch entry {
                case .book(let book, _):
                    return bookRow(book, in: contents, feedActions: PhoneFeedRows.bookRowActions(of: entry))
                case .item(let content):
                    return PhoneFeedRows.itemRow(content)
                }
            }
        )
    }

    /// The feed's items under the Mac's heading, and its other books under theirs.
    private func feedFolderSections(of folder: PhoneFeedRows.FolderContents, in contents: Contents) -> [PhoneLibrarySection] {
        let listing = folder.listing
        var sections = [feedItemsSection(listing, in: contents)]
        if !listing.otherBooks.isEmpty {
            sections.append(PhoneLibrarySection(
                id: "feed-other-books",
                header: FeedWording.otherBooksTitle(count: listing.otherBooks.count),
                indexLabel: nil,
                rows: listing.otherBooks.map { bookRow($0, in: contents) }
            ))
        }
        return sections
    }

    /// A folder's row: the Mac's label, "Fiction, 12 books", and its commands.
    /// A feed's folder says "Feed" and counts the feed's items instead (FR53),
    /// and a folder holding feeds names them beside its books, "Podcasts, 3
    /// books, 2 feeds".
    private func folderRow(_ folder: BookFolder, in contents: Contents) -> PhoneRowValue {
        let count = library.bookCount(inFolderTree: folder.fullPath)
        let feedCounts = contents.feeds.heldFeedCounts[folder.id]
        let feedsBelow = contents.feeds.feedsBelow[folder.id] ?? 0
        return PhoneRowValue(
            id: .folder(folder.id),
            label: FolderRow.accessibilityLabel(name: folder.name, bookCount: count, feedCounts: feedCounts, feedsBelow: feedsBelow),
            title: folder.name,
            detail: FolderRow.countText(bookCount: count, feedCounts: feedCounts, feedsBelow: feedsBelow),
            commands: PhoneLibraryOffer.folderCommands(
                offersDelete: library.offersDeleteFolder(folder),
                export: LibraryFolderExport.Offer(folder, count: count), holdsFeed: feedCounts != nil
            )
        )
    }

    /// A book's row: exactly the Mac's label, with the place its reader has
    /// reached now, the visible title and the author with progress, and its
    /// commands.
    private func bookRow(_ listed: Book, in contents: Contents, feedActions: [FeedItemAction] = []) -> PhoneRowValue {
        let book = library.livePositions.applied(to: listed)
        let inReadingList = contents.inReadingList.contains(book.id)
        let cloudState = cloudStates.listedState(of: book.id)
        // "Transcribed", or "Transcribing" while its audio is transcribed (DR27), said by the Mac's own row after any
        // cloud note, and shown.
        let transcriptionNote = transcribedBooks.note(for: book.id)
        let shownTitle = library.rowTitle(of: book, articles: contents.articles)
        // A row of the Reading List's screen opens the book from the list, found by a search or not.
        let speeds = self.speeds(around: book, fromReadingList: location.keepsItsOwnOrder && inReadingList)
        let macRow = BookRow(
            book: book, shownTitle: shownTitle,
            showsNarrator: contents.showsNarrator,
            isOpenInWindow: library.openBookIDs.contains(book.id),
            wpm: speeds.wpm,
            defaultAudioSpeed: speeds.audio,
            // "In Cloud", "Downloading 40%", "Download failed", and "Waiting for Sync", said while sync is on (FR43), by the
            // Mac's own row: its label speaks the note.
            cloudState: cloudState,
            transcriptionNote: transcriptionNote,
            // Said in every view but the Reading List, where every book is in it.
            isInReadingList: !contents.atReadingList && inReadingList
        )
        let progress = BookRow.progressText(for: book)?.visible
        // Whether the book is kept on all devices, said only with sync on (FR43).
        let isKept: Bool? = SyncCenter.shared.status.isOn ? PhoneKeepOnAllDevices.isKept(book.id) : nil
        // "Locked", for a book whose password isn't typed yet (FR41), shown as the label says it (FU10).
        let lockedNote = book.isLockedForDisplay ? ProtectionWording.lockedState : nil
        return PhoneRowValue(
            id: .book(book.id),
            label: isKept == true
                ? SentenceWording.commaJoined([macRow.rowAccessibilityLabel, SyncWording.keptState])
                : macRow.rowAccessibilityLabel,
            title: shownTitle ?? book.title,
            // What the label says of the cloud and, for a book from a web address, of its loading (FR69), shown too.
            detail: SentenceWording.commaJoined(
                [Book.displayAuthor(book.briefAuthor), book.rowNarrator(shown: contents.showsNarrator).map(BookDetailsWording.narratedBy), progress,
                 macRow.cloudNoteState?.visibleNote, lockedNote, transcriptionNote?.text, WebSourceWording.rowNote(for: book)]
                    .compactMap { $0 }
            ),
            formatSymbol: macRow.formatSymbol,
            commands: PhoneLibraryOffer.bookCommands(
                for: book,
                isInReadingList: inReadingList,
                moves: contents.moves?[book.id],
                removal: removalPreferences(),
                isKeptOnAllDevices: isKept,
                canDownload: cloudState?.canDownload == true,
                canRemoveDownload: cloudStates.canRemoveDownload(book),
                // Edit Text… and Edit Manifest…, by the Mac's rules, as the app's stores know the book (FR84).
                editCommands: PhoneBookEditCommand.commands(
                    for: book,
                    isTranscribed: transcribedBooks.contains(book.id),
                    isTrackFolder: TrackFolderBooks.shared.contains(book.id)
                ),
                isTranscribed: transcriptionNote == .transcribed,
                feedActions: feedActions
            )
        )
    }

    /// The Mac's spoken summary of the books `contents` lists, as its summary
    /// bar says it, with the feeds beside them where the Feeds section lists
    /// any ("743 books, 2 feeds"); in a feed's own folder, the feed's items
    /// counted and its last check (FR53). Nil while searching, and with
    /// nothing to sum up.
    private func summary(of contents: Contents) -> String? {
        guard !isSearching else { return nil }
        if let feedFolder = contents.feeds.folder {
            return PhoneFeedRows.summary(
                of: feedFolder.summary,
                books: contents.books,
                wordsPerMinute: wordsPerMinute(),
                defaultAudioSpeed: defaultAudioSpeed(),
                livePositions: library.livePositions,
                places: contents.places
            )
        }
        guard !contents.books.isEmpty, contents.listsBooks else { return nil }
        return TimeRemainingBar(
            books: contents.books,
            wpm: wordsPerMinute(),
            defaultAudioSpeed: defaultAudioSpeed(),
            livePositions: library.livePositions,
            feedCount: contents.feeds.feeds.count,
            places: contents.places,
            fromReadingList: contents.atReadingList
        ).summaryAccessibilityLabel
    }
}

extension LibraryRotors {
    /// Use the phone's displayed title and order, including downloaded
    /// books inside a feed. An undownloaded episode has no book button.
    static func phone(
        _ rows: PhoneLibraryRows, target: @escaping (PhoneRowID) -> ID, prepare: @escaping (ID) -> Void = { _ in }
    ) -> Self {
        Self(prepare: prepare, books: {
            rows.sections.flatMap { section in
                section.rows.compactMap { row -> ListRotorEntry<ID>? in
                    guard row.kind == .book else { return nil }
                    return ListRotorEntry(label: row.title, id: target(row.id))
                }
            }
        }, folders: {
            rows.folderRotorEntries().map { ListRotorEntry(label: $0.label, id: target($0.id)) }
        })
    }
}
