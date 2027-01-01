import Foundation
import TextMouthBase
import TextMouthParsers

/// Where VoiceOver's focus goes once a feed command has taken its row away
/// (FR53): the row it was run from, the row that takes that row's identity
/// when it has one (Delete Download turns a downloaded item's book row into the
/// item's own), and the rows as they were, for the row after it or before it.
///
/// A command confirmed in a sheet (Move to Library…) changes the list while
/// its sheet still covers it, and VoiceOver's focus can't be sent under a
/// sheet. So such a request waits (`awaitsSheet`) until the sheet says it has
/// closed (`afterSheetClosed(moved:)`): on that state, never on a delay.
///
/// The Library keeps the row it left for another screen as a request too, and
/// on return asks it for a row (`rowOnReturn(in:)`): an episode's row may have
/// changed its identity while the reader covered the list.
struct PhoneFeedFocusRequest: Equatable, Sendable {
    /// The row the command was run from.
    let row: PhoneRowID
    /// The row that takes its place with another identity, or nil.
    let successor: PhoneRowID?
    /// The list's rows when the command was run.
    let oldRows: [PhoneRowID]
    /// Whether the command is confirmed in a sheet that has yet to close, so focus can't be asked for yet.
    var awaitsSheet = false

    /// What a change of the list makes of a request.
    enum Resolution: Equatable, Sendable {
        /// Nothing yet: the row is still listed, or the command's sheet has yet to close.
        case waiting
        /// The row has gone and nothing covers the list, so the request is done: focus goes to this row, or stays
        /// where VoiceOver has it when the list holds no row to take it.
        case focus(PhoneRowID?)
    }

    /// What becomes of the request with the list's rows now `now`.
    /// - While its sheet has yet to close it waits, whatever the list holds.
    /// - A row still listed waits too: the command was cancelled, is still asked about, or changed only the row's words.
    /// - A row that has gone gives focus to the row that took its identity, else the one after it, or before it.
    func resolution(in now: [PhoneRowID]) -> Resolution {
        guard !awaitsSheet, !now.contains(row) else { return .waiting }
        return .focus(heir(in: now) ?? PhoneListFocus.fallback(forGone: row, oldRows: oldRows, newRows: now, otherwise: nil))
    }

    /// The row that has taken the identity of the request's row in a list whose rows are now `now`; nil while that row is
    /// still listed, and when none has taken it.
    func heir(in now: [PhoneRowID]) -> PhoneRowID? {
        guard !now.contains(row), let successor, now.contains(successor) else { return nil }
        return successor
    }

    /// The row for focus on returning to a list whose rows are now `now`: the row left while it is still listed, and
    /// otherwise the one that follows it (`resolution(in:)`); nil when the list holds none to take it.
    func rowOnReturn(in now: [PhoneRowID]) -> PhoneRowID? {
        guard case .focus(let target) = resolution(in: now) else { return row }
        return target
    }

    /// The request that returns focus to the book `bookID` once its reader, opened over a list whose rows are `rows`,
    /// is left; nil when that list doesn't show the book.
    ///
    /// The book of a feed's episode or article has two rows, and the feed's folder lists one at a time: the book's own
    /// while its download is here, and the item's (`itemRow`), before the download and once the book is in the library.
    /// Whichever the list shows now, focus follows the book to the other if they have changed places by the return: the
    /// item downloaded, or Move to Library… was chosen in the reader (FR101), or a rule of the feed deleted the download.
    static func returning(toBook bookID: UUID, itemRow: PhoneRowID?, among rows: [PhoneRowID]) -> PhoneFeedFocusRequest? {
        let bookRow = PhoneRowID.book(bookID)
        if rows.contains(bookRow) {
            return PhoneFeedFocusRequest(row: bookRow, successor: itemRow, oldRows: rows)
        }
        guard let itemRow, rows.contains(itemRow) else { return nil }
        return PhoneFeedFocusRequest(row: itemRow, successor: bookRow, oldRows: rows)
    }

    /// The request once its command's sheet has closed: free to follow the row when the sheet did its work (`moved`),
    /// and nil, forgotten, when the sheet was cancelled, so that a later change of the list never moves focus for a
    /// command that was not run. A request that waits for no sheet is returned as it is.
    func afterSheetClosed(moved: Bool) -> PhoneFeedFocusRequest? {
        guard awaitsSheet else { return self }
        guard moved else { return nil }
        var freed = self
        freed.awaitsSheet = false
        return freed
    }

    /// The request for focus to follow `row` once the item command `command`, run from it for the item `itemID` of the
    /// feed `feedID`, has taken it away, with the list's rows as they are now, `rows`; nil for a command that leaves
    /// its row where it is.
    /// - Delete Download and Move to Library… (FR53, phase F4) turn a downloaded item's book row into the item's own,
    ///   which says "Not Downloaded" or "In Library": focus goes to that row. Move to Library… does it from a sheet,
    ///   so its request waits for the sheet to close.
    /// - Delete Episode… takes the row out of the list: focus goes to the row after it, or before it.
    static func following(
        _ command: FeedItemCommand,
        feedID: UUID,
        itemID: FeedItem.ID,
        from row: PhoneRowID,
        among rows: [PhoneRowID]
    ) -> PhoneFeedFocusRequest? {
        switch command {
        case .deleteDownload, .moveToLibrary:
            return PhoneFeedFocusRequest(
                row: row,
                successor: .feedItem(feedID: feedID, itemID: itemID),
                oldRows: rows,
                awaitsSheet: command == .moveToLibrary
            )
        case .deleteItem:
            return PhoneFeedFocusRequest(row: row, successor: nil, oldRows: rows)
        case .open, .download, .cancelDownload, .markPlayed, .markUnplayed, .showDescription, .showInFinder:
            return nil
        }
    }

    /// The request the removal's key makes once it has deleted `book`, whose row is `row`, with the list's rows as they
    /// were before, `rows`: the one the row's own Delete Download makes, so either leaves VoiceOver on the episode's row
    /// (B162). Nil for a row that doesn't offer Delete Download, as in the Reading List.
    static func following(removalOf book: Book, from row: PhoneRowValue, among rows: [PhoneRowID]) -> PhoneFeedFocusRequest? {
        guard let link = book.feedLink, row.commands.contains(where: { $0.action == .feedItem(.deleteDownload) }) else { return nil }
        return following(.deleteDownload, feedID: link.feedID, itemID: link.itemID, from: row.id, among: rows)
    }
}

/// The rows of feeds on the iPhone's Library (FR53, phase F1): a feed's row in
/// the Feeds section, and the row of a feed's item that is not downloaded.
///
/// Every word is the Mac's, called from where the Mac keeps it
/// (`FeedWording`, `FeedItemRowContent`, `FeedAction`, `FeedItemAction`): this
/// only chooses which of the Mac's commands the phone offers, and puts the
/// Mac's content into the phone's row value, which the Library's rows are.
/// A plain type that compiles on both apps, so the Mac's test host tests it.
@MainActor
enum PhoneFeedRows {
    // MARK: - Which Commands the Phone Offers

    /// Whether the phone offers the feed item command `command`: every one
    /// of the Mac's but Show in Finder, since the iPhone has no Finder and a
    /// download's package is not a file the Files app shows. Move to
    /// Library… came with phase F4, in a sheet of the phone's own
    /// (`PhoneFolderSheetTask.moveToLibrary`).
    nonisolated static func offers(_ command: FeedItemCommand) -> Bool {
        switch command {
        case .showInFinder: false
        case .open, .download, .cancelDownload, .deleteDownload, .markPlayed, .markUnplayed, .showDescription, .moveToLibrary,
             .deleteItem: true
        }
    }

    /// The feed item commands of `actions` that the phone offers, in the Mac's
    /// order.
    nonisolated static func offered(_ actions: [FeedItemAction]) -> [FeedItemAction] {
        actions.filter { offers($0.command) }
    }

    // MARK: - A Feed's Row

    /// The row of the feed `content` describes: the Mac's label, "The Tactile
    /// Atlas, Feed, 3 episodes, 1 downloaded, checked today at 3:05 PM"; its
    /// title and, under it, its items counted and its last check; and the
    /// Mac's feed commands.
    static func feedRow(_ content: FeedRowContent) -> PhoneRowValue {
        PhoneRowValue(
            id: .feed(content.id),
            label: content.label,
            title: content.rowTitle,
            detail: SentenceWording.commaJoined([content.countsText, content.check.visible]),
            commands: FeedAction.actions(for: content.id, counts: content.counts).map { PhoneLibraryOffer.Command($0) },
            hint: FeedWording.feedRowHint
        )
    }

    // MARK: - An Item's Row

    /// The row of the item `content` describes, not downloaded or downloaded
    /// into another folder: the Mac's label, "Ep. 368, Not Downloaded, July
    /// 17, 2026, 1 hour, 4 minutes"; its title and, under it, the same notes
    /// as the Mac's row shows them; and the item's commands the phone offers.
    static func itemRow(_ content: FeedItemRowContent) -> PhoneRowValue {
        PhoneRowValue(
            id: .feedItem(feedID: content.feedID, itemID: content.id),
            label: content.label,
            title: content.rowTitle,
            detail: SentenceWording.commaJoined(detailParts(of: content)),
            commands: offered(FeedItemAction.actions(for: content)).map { PhoneLibraryOffer.Command($0) },
            hint: FeedWording.itemRowHint(content.state, keptPlace: content.kept?.hasPlace ?? false)
        )
    }

    /// The notes an item row shows under its title, in the order its label
    /// speaks them: Played, the state, why a download failed or waits, the
    /// place and bookmarks kept, New, the date, and the duration.
    private static func detailParts(of content: FeedItemRowContent) -> [String] {
        var parts: [String] = []
        if content.isPlayed { parts.append(FeedWording.playedNote(isArticle: content.isArticle)) }
        parts.append(content.state.visibleNote)
        if let reason = content.state.reason { parts.append(reason) }
        parts += content.kept?.shownParts ?? []
        if content.isNew { parts.append(FeedWording.newNote) }
        if let date = content.dateText { parts.append(date) }
        if let duration = content.duration { parts.append(TimeFormatting.format(duration)) }
        return parts
    }

    // MARK: - A Feed's Folder

    /// The commands of the feed item `entry` offers a downloaded item's book
    /// row, beside the book's own: the Mac's, as the phone offers them.
    static func bookRowActions(of entry: FeedFolderEntry) -> [FeedItemAction] {
        guard case .book(_, let actions) = entry else { return [] }
        return offered(actions)
    }

    /// One progress update needs only the first matching entry. Avoid
    /// allocating an index or looking past that book.
    static func bookActions(for id: UUID, in entries: some Sequence<FeedFolderEntry>) -> [FeedItemAction] {
        entries.firstResult { entry in
            guard case .book(let book, let actions) = entry, book.id == id else { return nil }
            return offered(actions)
        } ?? []
    }

    /// One pass for a batch, retaining only the changed books' actions.
    /// An empty array is a match too, even if a later entry offers more.
    static func actionsByBook(for ids: Set<UUID>, in entries: some Sequence<FeedFolderEntry>) -> [UUID: [FeedItemAction]] {
        var found: [UUID: [FeedItemAction]] = [:]
        for case .book(let book, let actions) in entries where ids.contains(book.id) && found[book.id] == nil {
            found[book.id] = offered(actions)
            if found.count == ids.count { break }
        }
        return found
    }

    // MARK: - What a Library Screen Holds of Feeds

    /// A feed's folder as its screen lists it: the feed, what its folder
    /// lists, and what its summary says of the feed.
    struct FolderContents {
        /// The feed whose folder is shown.
        let feedID: UUID
        /// The feed's items newest first, each as its book or its own row,
        /// then the folder's other books.
        let listing: FeedFolderListing
        /// The feed's items counted, and its last check.
        let summary: FeedWording.FolderSummary
    }

    /// The matching items of one feed, under the feed's own title.
    struct SearchSection {
        let feedID: UUID
        let title: String
        let listing: FeedFolderListing
    }

    /// What one Library screen holds of feeds, gathered with the screen's
    /// books and folders (FR53): the Feeds section's rows, the folders that
    /// are feeds' or hold them, and, in a feed's own folder, its items.
    struct Gathered {
        /// The Feeds section's rows at the screen's location, in order.
        var feeds: [FeedRowContent] = []
        /// The folders the Folders section lists: every subfolder but those
        /// whose feeds the Feeds section lists, which stand for them.
        var folders: [BookFolder] = []
        /// The feed's items counted, by the ID of each folder listed that is
        /// a feed's: the folder's row says "Feed" and these.
        var heldFeedCounts: [UUID: FeedItemCounts] = [:]
        /// How many feeds each folder listed holds below it, by folder ID,
        /// which its row names beside its books.
        var feedsBelow: [UUID: Int] = [:]
        /// The screen's own feed, when it is a feed's folder.
        var folder: FolderContents?
        /// A title search reaches the listed items of every feed.
        var matches: [SearchSection] = []

        /// The words that decide whether the feeds on the screen changed: the
        /// feed rows' labels, each folder's feed counts, and the feed
        /// folder's heading and entries. Never a reading position, so a
        /// checkpoint changes nothing here.
        var signature: [String] {
            // A replacement may have the same title, counts and item IDs.
            // Every command still needs the ID of the surviving feed.
            var words = feeds.map { "feed:\($0.id):\($0.label)" }
            words += heldFeedCounts.map { "held:\($0.key.uuidString):\(FeedWording.countsPhrase($0.value))" }.sorted()
            words += feedsBelow.map { "below:\($0.key.uuidString):\($0.value)" }.sorted()
            if let folder {
                words.append("folder:\(folder.feedID)")
                words.append(FeedWording.sectionTitle(folder.listing.noun, count: folder.listing.entries.count, total: folder.listing.total))
                words.append(folder.summary.counts)
                words.append(folder.summary.check.visible)
                words += folder.listing.entries.map(Self.signature(of:))
                words += folder.listing.otherBooks.map { "other:\($0.id.uuidString):\($0.title)" }
            }
            for match in matches {
                words.append("match:\(match.feedID):\(match.title):\(match.listing.noun)")
                words += match.listing.entries.map(Self.signature(of:))
            }
            return words
        }

        /// What decides whether one entry of a feed's folder changed: its
        /// identity and words, and the names of its commands, which follow
        /// its state and whether it is played.
        private static func signature(of entry: FeedFolderEntry) -> String {
            switch entry {
            case .book(let book, let actions):
                return "book:\(book.id.uuidString):\(book.title):\(book.author):" + actions.map(\.title).joined(separator: "|")
            case .item(let content):
                return "item:" + content.id + ":" + content.label
            }
        }
    }

    /// Narrow each feed exactly as its folder does on the Mac. All Items
    /// already lists ordinary books, including downloads moved into the
    /// Library. Don't offer a second row for one of those results.
    static func search(
        _ search: String, in library: LibraryViewModel, alreadyListed: Set<UUID>,
        articles: LeadingArticles, wordsPerMinute: Double, defaultAudioSpeed: Double
    ) -> [SearchSection] {
        let query = LibraryViewModel.searchQuery(in: search)
        let center = library.feeds
        return center.feeds.compactMap { feed in
            // Use the library's index, avoiding a scan of all its books
            // for each subscription on each keystroke.
            let books = Array(library.feedItemRows(of: feed.id).downloaded.values)
            let shown = books.filter {
                LibraryViewModel.book($0, isFoundBy: query, shownTitle: library.rowTitle(of: $0, articles: articles))
            }
            var listing = FeedFolderListing.make(
                feedID: feed.id, center: center, shownBooks: shown, folderBooks: books, search: search,
                wordsPerMinute: wordsPerMinute, defaultAudioSpeed: defaultAudioSpeed, articles: articles
            )
            listing.entries.removeAll { entry in
                guard case .item(let content) = entry, let bookID = content.state.linkedBookID else { return false }
                return alreadyListed.contains(bookID)
            }
            guard !listing.entries.isEmpty else { return nil }
            return SearchSection(feedID: feed.id, title: articles.shownTitle(feed.title, language: nil), listing: listing)
        }
    }

    /// What the feeds on the Library screen at `location` hold, for a screen
    /// whose own subfolders are `subfolders` and whose books are `books`
    /// (FR53). Folder counts and rotor labels are not needed here.
    static func gather(
        at location: LibraryLocation,
        subfolders: [BookFolder],
        books: [Book],
        articles: LeadingArticles,
        in library: LibraryViewModel,
        feedFolders: LibraryFeedFolders,
        wordsPerMinute: Double,
        defaultAudioSpeed: Double
    ) -> Gathered {
        let center = feedFolders.center
        var gathered = Gathered()
        gathered.feeds = LibraryFeedsSectionRows.rows(at: location, center: center, articles: articles)
        // Only the Folders view shows folders: a feed's folder whose feed the
        // Feeds section lists is left out, its row standing for it.
        gathered.folders = location.view.kind == .folders
            ? feedFolders.folderRows(subfolders, at: location).shown
            : []
        for folder in gathered.folders {
            if let feedID = feedFolders.feedID(inFolder: folder.id) {
                gathered.heldFeedCounts[folder.id] = center.counts(of: feedID)
            } else if !center.feeds.isEmpty {
                gathered.feedsBelow[folder.id] = feedFolders.feedCount(below: folder)
            }
        }
        // A feed's own folder lists its items, not its books alone.
        if location.view.kind == .folders, let feedID = library.feedID(listedIn: location.folderPath) {
            let listing = FeedFolderListing.make(
                feedID: feedID,
                center: center,
                shownBooks: books,
                folderBooks: books,
                search: "",
                wordsPerMinute: wordsPerMinute,
                defaultAudioSpeed: defaultAudioSpeed,
                articles: articles
            )
            gathered.folder = FolderContents(feedID: feedID, listing: listing, summary: center.folderSummary(of: feedID, now: Date()))
        }
        return gathered
    }

    // MARK: - Finding What a Command Acts On

    /// The Mac's feed command `command` for the feed `feedID`, as its row
    /// offers it now; nil once the feed is gone or no longer offers it (an
    /// unsubscribed feed's row offers Resubscribe, not Unsubscribe).
    static func feedAction(_ command: FeedCommand, feedID: UUID, in center: FeedCenter) -> FeedAction? {
        FeedAction.actions(for: feedID, in: center).first { $0.command == command }
    }

    /// The Mac's item command `command` for the item `itemID` of the feed
    /// `feedID`, built from the engine's record as the item's row builds its
    /// own, so a command from a book's row and one from an item's row are the
    /// same; nil once the item is gone.
    ///
    /// The engine's own commands are named by the item and its state, so this
    /// reads both now, not as they were when the row was drawn: a menu drawn
    /// before a download ended still runs the command on the item as it is.
    static func itemAction(_ command: FeedItemCommand, feedID: UUID, itemID: FeedItem.ID, in center: FeedCenter) -> FeedItemAction? {
        guard let item = center.store.record(of: feedID)?.item(itemID) else { return nil }
        return FeedItemAction(
            command: command,
            feedID: feedID,
            itemID: itemID,
            itemTitle: item.title,
            isArticle: item.isArticle,
            title: FeedWording.title(of: command, isArticle: item.isArticle)
        )
    }

    // MARK: - The Summary

    /// What the summary under a feed's folder says: its items counted, then
    /// its last check, as the Mac's summary bar says them, with the time left
    /// in the downloads in between when there are any.
    static func summary(
        of feed: FeedWording.FolderSummary,
        books: [Book],
        wordsPerMinute: Double,
        defaultAudioSpeed: Double,
        livePositions: LiveReadingPositions,
        places: PlaybackPlaces = .none
    ) -> String {
        TimeRemainingBar(
            books: books, wpm: wordsPerMinute, defaultAudioSpeed: defaultAudioSpeed, livePositions: livePositions,
            feedSummary: feed, places: places
        ).summaryAccessibilityLabel
    }
}
