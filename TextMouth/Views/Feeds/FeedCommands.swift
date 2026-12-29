import SwiftUI
import TextMouthBase
import TextMouthParsers

// MARK: - The Feed Reader's Commands (FR03)

/// A command for a whole feed (FR03), offered by its row in the Feeds
/// section and by its folder's row, in the context menu and as a VoiceOver
/// action under the same name.
enum FeedCommand: Hashable, Sendable {
    /// Check Feed: refreshes the feed now.
    case checkFeed
    /// Feed Settings…: shows what the feed says of itself, and its own settings.
    case feedInfo
    /// Mark All Played: marks every item played.
    case markAllPlayed
    /// Unsubscribe…: stops checking the feed, after a confirmation (FR11,
    /// branch D); the feed stays.
    case unsubscribe
    /// Resubscribe: checks an unsubscribed feed again, from now on and at
    /// once (FR11, branch D).
    case resubscribe
    /// Delete Feed…: deletes the feed entirely, after a confirmation, the
    /// one command that does (FR14).
    case deleteFeed
}

/// One feed command, as a menu or a row's VoiceOver actions offer it.
struct FeedAction: Identifiable, Equatable, Sendable {
    /// What the command does.
    let command: FeedCommand
    /// The feed it acts on.
    let feedID: UUID
    /// Its title in the menu, which is also its VoiceOver action's name.
    let title: String
    /// Whether the command deletes something of the listener's, which it
    /// asks about first: Delete Feed… (FR14), and Unsubscribe… while the feed
    /// keeps places for removed downloads (FR11, branch D).
    var deletes = false

    /// A row offers each command at most once, so the command identifies it.
    var id: FeedCommand { command }

    /// The command's role in a menu: destructive for one that deletes
    /// something of the listener's, and says so.
    var role: ButtonRole? {
        deletes ? .destructive : nil
    }

    /// The shortcut action that runs the command on the selected feed, whose
    /// keys the command's menu item and VoiceOver action name (FR22): Book
    /// Settings' opens Feed Settings on a feed's row. Nil for every other command,
    /// which no key runs.
    var shortcut: ShortcutAction? {
        command == .feedInfo ? .showBookInfo : nil
    }

    /// The commands for the feed `feedID`, whose items are called `noun`, in
    /// menu order, by whether the listener `isSubscribed` to it (FR11,
    /// branch D, the listener's "subscribe / resubscribe toggling action in
    /// the context menu for feeds"): Check Feed, Feed Settings…, Mark All
    /// Played, and Unsubscribe for a subscribed feed; Feed Settings…, Mark All
    /// Played, and Resubscribe for an unsubscribed one, which is not
    /// checked; and, last for both, Delete Feed…, the one command that
    /// deletes a feed (FR14). Unsubscribe is "Unsubscribe…", asking first,
    /// only when `unsubscribeAsks`, as it would delete the places the feed
    /// kept for removed downloads (FR14). Mark All Played with nothing left
    /// to mark says so.
    static func actions(
        for feedID: UUID,
        noun: FeedWording.ItemNoun,
        isSubscribed: Bool = true,
        unsubscribeAsks: Bool = true
    ) -> [FeedAction] {
        let markAll = FeedAction(command: .markAllPlayed, feedID: feedID, title: FeedWording.markAllPlayedTitle(noun))
        let info = FeedAction(command: .feedInfo, feedID: feedID, title: FeedWording.feedInfoTitle)
        let delete = FeedAction(command: .deleteFeed, feedID: feedID, title: FeedWording.deleteFeedTitle, deletes: true)
        guard isSubscribed else {
            return [info, markAll, FeedAction(command: .resubscribe, feedID: feedID, title: FeedWording.resubscribeTitle), delete]
        }
        return [
            FeedAction(command: .checkFeed, feedID: feedID, title: FeedWording.checkFeedTitle),
            info,
            markAll,
            FeedAction(
                command: .unsubscribe,
                feedID: feedID,
                title: FeedWording.unsubscribeTitle(asksFirst: unsubscribeAsks),
                deletes: unsubscribeAsks
            ),
            delete,
        ]
    }

    /// The commands for the feed `feedID` as `counts` count it: its items'
    /// noun, whether the listener is subscribed, and whether Unsubscribe
    /// would delete places kept for removed downloads, so asks first
    /// (`actions(for:noun:isSubscribed:unsubscribeAsks:)`).
    static func actions(for feedID: UUID, counts: FeedItemCounts) -> [FeedAction] {
        actions(
            for: feedID,
            noun: counts.noun,
            isSubscribed: counts.isSubscribed,
            unsubscribeAsks: counts.keptForRemovedDownloads > 0
        )
    }

    /// The commands for the feed `feedID` of `center` as it is now
    /// (`actions(for:counts:)`).
    @MainActor
    static func actions(for feedID: UUID, in center: FeedCenter) -> [FeedAction] {
        actions(for: feedID, counts: center.counts(of: feedID))
    }
}

/// A command for one of a feed's items (FR03), offered by its row: an item
/// row, or, for an item downloaded into its feed's folder, its book's row,
/// beside the book's own commands.
enum FeedItemCommand: Hashable, Sendable {
    /// Open: opens the item's book, downloading it first when needed.
    case open
    /// Download: downloads the item, or tries a failed download again.
    case download
    /// Cancel Download: stops the item's download, or takes it from the
    /// queue.
    case cancelDownload
    /// Delete Download: deletes the item's book and keeps the item.
    case deleteDownload
    /// Mark Played (an article: Mark Read).
    case markPlayed
    /// Mark Unplayed (an article: Mark Unread).
    case markUnplayed
    /// Show Description…: the item's text in a sheet.
    case showDescription
    /// Move to Library…: moves the item's download out of its feed into a
    /// folder of the library, as a book of its own, after asking which
    /// folder (FR11, branch D).
    case moveToLibrary
    /// Show in Finder: the item's book's package in Finder.
    case showInFinder
    /// Delete Episode… (an article: Delete Article…): hides the item for
    /// good, after a confirmation.
    case deleteItem
}

/// One item command, as a menu or a row's VoiceOver actions offer it.
struct FeedItemAction: Identifiable, Equatable, Sendable {
    /// What the command does.
    let command: FeedItemCommand
    /// The feed the item belongs to.
    let feedID: UUID
    /// The item's identity.
    let itemID: FeedItem.ID
    /// The item's title, which announcements and confirmations name.
    let itemTitle: String
    /// Whether the item is an article rather than an episode.
    let isArticle: Bool
    /// Its title in the menu, which is also its VoiceOver action's name.
    let title: String

    /// A row offers each command at most once, so the command identifies it.
    var id: FeedItemCommand { command }

    /// The command's role in a menu: Delete Episode hides the item for
    /// good, and says so.
    var role: ButtonRole? {
        command == .deleteItem ? .destructive : nil
    }

    /// The shortcut action that runs the command on the selected row, whose
    /// keys the command's menu item and VoiceOver action name (FR22): Open
    /// Selected Book's opens an item, and Move to Library…'s and Remove from
    /// Library's act on the downloaded item of a book's row, the last as
    /// Delete Download. Nil for a command no key runs.
    /// - Parameter onBookRow: Whether the row is a book's: Remove from
    ///   Library's key does nothing on an item's own row.
    func shortcut(onBookRow: Bool) -> ShortcutAction? {
        switch command {
        case .open: return .openSelectedBook
        case .moveToLibrary: return .moveToLibrary
        case .deleteDownload: return onBookRow ? .removeFromLibrary : nil
        case .download, .cancelDownload, .markPlayed, .markUnplayed, .showDescription, .showInFinder, .deleteItem:
            return nil
        }
    }

    /// The commands an item offers, in menu order, by where its download
    /// stands:
    /// - Open, on an item row (a book's row has its own);
    /// - Download for an item not downloaded, whose download failed, or
    ///   whose download the newest-N rule put off (FR11), which downloads it
    ///   now; Cancel Download for one waiting in the queue or downloading,
    ///   and for one the rule put off, which then waits no more and is left
    ///   to the listener (FR11, branch C);
    /// - Mark Played for an unplayed item, or Mark Unplayed;
    /// - Show Description…;
    /// - Move to Library…, for a download in its feed's folder on its book's
    ///   row (`canMoveToLibrary`, FR11, branch D);
    /// - for a downloaded item, Show in Finder on an item row (a book's row
    ///   has its own), and Delete Download;
    /// - Delete Episode….
    ///
    /// An item moved into the library (FR11, branch D) offers Open, which
    /// opens its book there, Mark Played or Unplayed, Show Description…, and
    /// Delete Episode…, which hides its row and leaves the book: nothing
    /// downloads it again.
    /// - Parameters:
    ///   - onBookRow: Whether the commands are for a downloaded item's book's
    ///     row, which offers Open and Show in Finder itself.
    ///   - canMoveToLibrary: Whether the item's download, its book's row's
    ///     book, is its feed's, which Move to Library… can move.
    static func actions(
        feedID: UUID,
        itemID: FeedItem.ID,
        itemTitle: String,
        state: FeedItemState,
        isPlayed: Bool,
        isArticle: Bool,
        onBookRow: Bool = false,
        canMoveToLibrary: Bool = false
    ) -> [FeedItemAction] {
        var commands: [FeedItemCommand] = []
        if !onBookRow {
            commands.append(.open)
        }
        switch state {
        case .notDownloaded, .failed:
            commands.append(.download)
        case .waiting:
            commands += [.download, .cancelDownload]
        case .downloading:
            commands.append(.cancelDownload)
        case .downloaded, .inLibrary:
            break
        }
        commands.append(isPlayed ? .markUnplayed : .markPlayed)
        commands.append(.showDescription)
        if canMoveToLibrary, state.bookID != nil {
            commands.append(.moveToLibrary)
        }
        if state.bookID != nil {
            if !onBookRow {
                commands.append(.showInFinder)
            }
            commands.append(.deleteDownload)
        }
        commands.append(.deleteItem)
        return commands.map { command in
            FeedItemAction(
                command: command,
                feedID: feedID,
                itemID: itemID,
                itemTitle: itemTitle,
                isArticle: isArticle,
                title: FeedWording.title(of: command, isArticle: isArticle)
            )
        }
    }

    /// The commands of the item row showing `content`.
    static func actions(for content: FeedItemRowContent) -> [FeedItemAction] {
        actions(
            feedID: content.feedID,
            itemID: content.id,
            itemTitle: content.title,
            state: content.state,
            isPlayed: content.isPlayed,
            isArticle: content.isArticle
        )
    }

    /// The Open command of the item row showing `content`, which the row's
    /// default action (VoiceOver's VO-Space) and Return both run: it opens
    /// the item's book, downloading the item first when needed. Every item
    /// row offers it.
    static func open(for content: FeedItemRowContent) -> FeedItemAction? {
        actions(for: content).first { $0.command == .open }
    }
}

// MARK: - The Commands' Words

extension FeedWording.ItemNoun {
    /// The text for this noun, which only the case that matches is asked
    /// for: a sentence that names the feed's items is written whole for each
    /// noun, so every language agrees its words with the noun.
    func choose(
        episode: @autoclosure () -> String,
        article: @autoclosure () -> String,
        item: @autoclosure () -> String
    ) -> String {
        switch self {
        case .episode: return episode()
        case .article: return article()
        case .item: return item()
        }
    }
}

extension FeedWording {
    /// Check Feed's title.
    static var checkFeedTitle: String {
        // Translators: Feed menu and VoiceOver action command. Title case.
        InterfaceText.line("feed.checkFeedTitle", "Check Feed")
    }
    /// Feed Settings' title.
    static var feedInfoTitle: String {
        RemovalText.withEllipsis(feedInfoName)
    }
    /// The name of the Feed Settings sheet, as a sentence names it.
    static var feedInfoName: String {
        LibraryFolderSettingsWording.feedButtonTitle
    }

    /// Unsubscribe's title: "Unsubscribe…" when it asks first, as it would
    /// delete the places the feed kept for removed downloads, and
    /// "Unsubscribe", with no ellipsis, when it acts at once (FR14).
    static func unsubscribeTitle(asksFirst: Bool) -> String {
        asksFirst
            // Translators: Unsubscribe command when confirmation is needed. Ellipsis means confirmation. Title case.
            ? InterfaceText.line("feed.unsubscribeTitle", "Unsubscribe…")
            : unsubscribeButton
    }
    /// Resubscribe's title (FR11, branch D): no ellipsis, since it asks
    /// nothing first.
    static var resubscribeTitle: String {
        // Translators: Command in feed menu and VoiceOver actions. Title case.
        InterfaceText.line("feed.resubscribeTitle", "Resubscribe")
    }

    /// Mark All Played's title, or Mark All Read's for a feed of articles.
    static func markAllPlayedTitle(_ noun: ItemNoun) -> String {
        noun == .article
            // Translators: Feed command for articles. Title case.
            ? InterfaceText.line("feed.markAllPlayedTitle.read", "Mark All Read")
            // Translators: Feed command for episodes. Title case.
            : InterfaceText.line("feed.markAllPlayedTitle.forPlayback", "Mark All Played")
    }

    /// The title of the item command `command`, for an article when
    /// `isArticle`.
    static func title(of command: FeedItemCommand, isArticle: Bool) -> String {
        switch command {
        case .open:
            // Translators: Row menu item opening a book or feed item (downloading if needed). Title case.
            return InterfaceText.line("common.open", "Open")
        case .download:
            // Translators: Reader button downloading cloud-only book; command downloading/retrying feed item. Title case.
            return InterfaceText.line("common.download", "Download")
        case .cancelDownload:
            // Translators: Button/command stopping a speech model, book, or feed item download. Title case.
            return InterfaceText.line("common.cancelDownload", "Cancel Download")
        case .deleteDownload:
            // Translators: Command deleting a feed item's downloaded book while keeping the item. Title case.
            return InterfaceText.line("common.deleteDownload", "Delete Download")
        case .markPlayed:
            return isArticle
                // Translators: Feed article command (mark as finished). Title case.
                ? InterfaceText.line("feed.title.markPlayed.read", "Mark Read")
                // Translators: Feed episode command. Title case.
                : InterfaceText.line("feed.title.markPlayed.episode", "Mark Played")
        case .markUnplayed:
            return isArticle
                // Translators: Feed article command. Title case.
                ? InterfaceText.line("feed.title.markUnplayed.unread", "Mark Unread")
                // Translators: Feed episode command. Title case.
                : InterfaceText.line("feed.title.markUnplayed.episode", "Mark Unplayed")
        case .showDescription:
            // Translators: Feed item command. Ellipsis means sheet follows. Title case.
            return InterfaceText.line("feed.title.showDescription", "Show Description…")
        case .moveToLibrary: return ShortcutAction.moveToLibrary.title
        case .showInFinder:
            // Translators: Button/command showing a file, folder, book, or feed item's book in Finder. Title case.
            return InterfaceText.line("common.showInFinder", "Show in Finder")
        case .deleteItem: return deleteItemTitle(isArticle: isArticle)
        }
    }

    // MARK: Checking

    /// What VoiceOver hears once Check Feed has checked the feed titled
    /// `title`: how many new items it brought, or why it failed.
    static func checked(_ report: FeedRefreshReport, noun: ItemNoun) -> String {
        let title = report.feedTitle
        switch report.outcome {
        case .updated(let newItemIDs) where !newItemIDs.isEmpty:
            let count = newItemIDs.count
            return noun.choose(
                // Translators: Refresh alert line and Check Feed announcement. %@: feed title. %lld: new episodes.
                episode: InterfaceText.line("feed.newEpisodes", "\(title): \(number: count) new episodes."),
                // Translators: Refresh alert line and Check Feed announcement. %@: feed title. %lld: new articles.
                article: InterfaceText.line("feed.newArticles", "\(title): \(number: count) new articles."),
                // Translators: Refresh alert line and Check Feed announcement (mixed feed). %@: feed title. %lld: new items.
                item: InterfaceText.line("feed.newItems", "\(title): \(number: count) new items."))
        case .updated, .unchanged, .skipped:
            return noun.choose(
                // Translators: Announced after Check Feed. %@: feed title.
                episode: InterfaceText.line("feed.checked.updated.episodes", "\(title): no new episodes."),
                // Translators: Announced after Check Feed. %@: feed title.
                article: InterfaceText.line("feed.checked.updated.articles", "\(title): no new articles."),
                // Translators: Announced after Check Feed (mixed episode/article feed). %@: feed title.
                item: InterfaceText.line("feed.checked.updated.items", "\(title): no new items."))
        case .failed(let message):
            return message
        }
    }

    /// What VoiceOver hears as Check Feed starts.
    static func checking(title: String) -> String {
        // Translators: Announced as Check Feed starts. %@: feed title.
        InterfaceText.line("feed.checking", "Checking \(title)…")
    }

    /// What VoiceOver hears when Check Feed is chosen for a feed the
    /// listener unsubscribed from (FR11, branch D), as from a menu drawn
    /// before Unsubscribe: nothing is checked.
    static func notChecked(title: String) -> String {
        // Translators: Announced by Check Feed on unsubscribed feed. First %@: feed title; second: Resubscribe command.
        InterfaceText.line("feed.notChecked", "\(title) is unsubscribed, so TextMouth doesn't check it. Choose \(resubscribeTitle) to check it again.")
    }

    /// What VoiceOver hears as Resubscribe starts the check it makes at once
    /// (FR11, branch D); the check's outcome follows, as Check Feed's does
    /// (`checked(_:noun:)`).
    static func resubscribed(title: String) -> String {
        // Translators: Announced on Resubscribe. %@: feed title.
        InterfaceText.line("feed.resubscribed", "Resubscribed to \(title). Checking it now…")
    }

    // MARK: Marking

    /// What VoiceOver hears once Mark All Played marked `count` items of the
    /// feed titled `title`, or found none to mark.
    static func markedAll(count: Int, title: String, noun: ItemNoun) -> String {
        guard count > 0 else {
            return noun.choose(
                // Translators: Announced by Mark All Played. %@: feed title.
                episode: InterfaceText.line("feed.markedAll.episode", "Every episode of \(title) is already played."),
                // Translators: Announced by Mark All Read. %@: feed title.
                article: InterfaceText.line("feed.markedAll.article", "Every article of \(title) is already read."),
                // Translators: Announced by Mark All Played (mixed feed). %@: feed title.
                item: InterfaceText.line("feed.markedAll.item", "Every item of \(title) is already played."))
        }
        return noun.choose(
            // Translators: Announced by Mark All Played. %lld: episodes. %@: feed title.
            episode: InterfaceText.line("feed.markedAll.episodes", "Marked \(number: count) episodes of \(title) played."),
            // Translators: Announced by Mark All Read. %lld: articles. %@: feed title.
            article: InterfaceText.line("feed.markedAll.articles", "Marked \(number: count) articles of \(title) read."),
            // Translators: Announced by Mark All Played (mixed feed). %lld: items. %@: feed title.
            item: InterfaceText.line("feed.markedAll.items", "Marked \(number: count) items of \(title) played."))
    }

    /// What VoiceOver hears once an item is marked played or unplayed.
    static func marked(title: String, played: Bool, isArticle: Bool) -> String {
        switch (played, isArticle) {
        case (true, false):
            // Translators: Announced when episode marked played. %@: episode title.
            return InterfaceText.line("feed.marked.played", "Marked “\(title)” played.")
        case (true, true):
            // Translators: Announced when article marked read. %@: article title.
            return InterfaceText.line("feed.marked.read", "Marked “\(title)” read.")
        case (false, false):
            // Translators: Announced when episode marked unplayed. %@: episode title.
            return InterfaceText.line("feed.marked.unplayed", "Marked “\(title)” unplayed.")
        case (false, true):
            // Translators: Announced when article marked unread. %@: article title.
            return InterfaceText.line("feed.marked.unread", "Marked “\(title)” unread.")
        }
    }

    // MARK: Downloads

    /// What VoiceOver hears as Download starts.
    static func downloading(title: String) -> String {
        // Translators: Announced as Download starts. %@: episode or article title.
        InterfaceText.line("feed.downloading", "Downloading “\(title)”.")
    }

    /// What VoiceOver hears once Cancel Download stopped a download.
    static func downloadCancelled(title: String) -> String {
        // Translators: Announced after Cancel Download. %@: episode or article title.
        InterfaceText.line("feed.downloadCancelled", "Stopped downloading “\(title)”.")
    }

    /// What VoiceOver hears when Cancel Download comes too late, the book
    /// already being added to the library, which finishes all the same, as
    /// an import is never stopped partway; the feed downloads section's
    /// Cancel says it too of such a download
    /// (`FeedDownloadProgressWording.cancelled(stopped:finishing:comingBack:)`).
    static func alreadyBeingAdded(title: String) -> String {
        // Translators: Announced when Cancel Download is too late. %@: book title.
        InterfaceText.line("feed.alreadyBeingAdded", "“\(title)” is already being added to the library.")
    }

    /// What VoiceOver hears once Cancel Download took back a download the
    /// newest-N rule had put off (FR11): it waits no more, and downloads
    /// only when the listener asks.
    static func waitingDownloadCancelled(title: String) -> String {
        // Translators: Announced when cancelling a waiting download. First %@: title; second: Download command.
        InterfaceText.line("feed.waitingDownloadCancelled", "“\(title)” no longer waits to download; it downloads when you choose \(FeedWording.title(of: .download, isArticle: false)).")
    }

    /// What VoiceOver hears once Delete Download deleted a download: that it
    /// can be downloaded again, or, when its package kept what the listener
    /// had of it (FR11, branch A2), what waits for then, naming only what
    /// it holds (`kept`, feed review item 18): "Its place and bookmarks are
    /// kept for when you download it again."
    static func downloadDeleted(title: String, kept: KeptParts = []) -> String {
        // Translators: Announced after Delete Download. %@: title. Followed by what is kept.
        let deleted = InterfaceText.line("feed.downloadDeleted", "Deleted the download of “\(title)”.")
        return SentenceWording.joined([deleted, kept.keptForRedownloadSentence])
    }

    /// What a package kept after its download went holds of the listener's
    /// that Delete Download names (feed review item 18): its place, its
    /// bookmarks, its own settings, and its transcript.
    struct KeptParts: OptionSet, Equatable, Sendable {
        let rawValue: Int
        static let place = KeptParts(rawValue: 1 << 0)
        static let bookmarks = KeptParts(rawValue: 1 << 1)
        static let settings = KeptParts(rawValue: 1 << 2)
        static let transcript = KeptParts(rawValue: 1 << 3)

        /// What the kept row `row` and its package at `package` hold, the
        /// package listed without downloading anything.
        static func of(_ row: Book, package: URL) -> KeptParts {
            var parts: KeptParts = []
            if row.readingPosition != nil { parts.insert(.place) }
            if !row.bookmarks.isEmpty { parts.insert(.bookmarks) }
            if row.hasOwnSettings { parts.insert(.settings) }
            if FeedItemPackage.entryNames(of: package).contains(where: TextMouthPaths.isTranscriptFile) {
                parts.insert(.transcript)
            }
            return parts
        }

        /// What the kept rows `rows` hold together, each package listed
        /// without downloading anything (FR14).
        static func of(_ rows: [Book]) -> KeptParts {
            rows.reduce(into: KeptParts()) { $0.formUnion(.of($1, package: $1.tmbDirectory)) }
        }

        /// The parts in the order said, each with whether its noun is plural
        /// as one package holds it.
        private static let order: [(part: KeptParts, isPlural: Bool)] = [
            (.place, false),
            (.bookmarks, true),
            (.settings, true),
            (.transcript, false),
        ]

        /// The noun of `part`, as one package holds it, or as several do.
        private static func noun(of part: KeptParts, several: Bool) -> String {
            switch part {
            case .place:
                return several
                    // Translators: List noun for several deleted downloads ("places and bookmarks kept"). Lowercase.
                    ? InterfaceText.line("keptParts.noun.place.places", "places")
                    // Translators: List noun for one deleted download ("place and bookmarks kept"). Lowercase.
                    : InterfaceText.line("keptParts.noun.place.singular", "place")
            case .bookmarks:
                // Translators: List noun for deleted download(s) ("place and bookmarks kept"). Lowercase.
                return InterfaceText.line("keptParts.noun.bookmarks", "bookmarks")
            case .settings:
                // Translators: List noun for deleted download(s) ("place and own settings kept"). Lowercase.
                return InterfaceText.line("keptParts.noun.settings", "own settings")
            default:
                return several
                    // Translators: List noun for several deleted downloads ("places and transcripts kept"). Lowercase.
                    ? InterfaceText.line("keptParts.noun.other.transcripts", "transcripts")
                    // Translators: List noun for one deleted download ("place and transcript kept"). Lowercase.
                    : InterfaceText.line("keptParts.noun.other.transcript", "transcript")
            }
        }

        /// The nouns of the parts held, in the order said: as one package
        /// holds them ("place", "bookmarks"), or as several do ("places",
        /// "transcripts").
        func nouns(several: Bool) -> [String] {
            Self.order.filter { contains($0.part) }.map { Self.noun(of: $0.part, several: several) }
        }

        /// Whether the parts, as one package holds them, take a plural verb:
        /// several of them, or bookmarks or own settings alone.
        var takesPluralVerb: Bool {
            let named = Self.order.filter { contains($0.part) }
            return named.count > 1 || named.first?.isPlural == true
        }

        /// What Delete Download says is kept for when the listener downloads
        /// the item again, in a whole sentence, "Its place and bookmarks are
        /// kept for when you download it again."; the sentence that says
        /// the item can be downloaded again when nothing is kept.
        var keptForRedownloadSentence: String {
            guard !isEmpty else {
                // Translators: VoiceOver announcement after Delete Download when nothing was kept.
                return InterfaceText.line("keptParts.keptForRedownloadSentence.downloaded", "It can be downloaded again.")
            }
            let list = CountWording.list(nouns(several: false))
            return takesPluralVerb
                // Translators: VoiceOver announcement after Delete Download (multiple items kept). %@: list ("place and bookmarks"); plural verb.
                ? InterfaceText.line("keptParts.keptForRedownloadSentence.valueWhen", "Its \(list) are kept for when you download it again.")
                // Translators: VoiceOver announcement after Delete Download (one item kept). %@: kept item ("place", "transcript").
                : InterfaceText.line("keptParts.keptForRedownloadSentence.value", "Its \(list) is kept for when you download it again.")
        }

        /// What is kept of one deleted download, as a whole sentence, "Its
        /// place and bookmarks are kept."; nil when nothing is.
        var keptSentence: String? {
            guard !isEmpty else { return nil }
            let list = CountWording.list(nouns(several: false))
            return takesPluralVerb
                // Translators: Deleted download summary (multiple items kept). %@: list ("place and bookmarks"); plural verb.
                ? InterfaceText.line("keptParts.keptSentence.plural", "Its \(list) are kept.")
                // Translators: Deleted download summary (one item kept). %@: kept item ("place", "transcript").
                : InterfaceText.line("keptParts.keptSentence.singular", "Its \(list) is kept.")
        }
    }

    /// The title of the alert saying why a download, or an item, could not
    /// be deleted.
    static var deleteRefusedTitle: String {
        // Translators: Alert title when a download or feed item cannot be deleted. Title case.
        InterfaceText.line("feed.deleteRefusedTitle", "Couldn't Delete")
    }

    // MARK: Moving Into the Library (FR11, Branch D)

    /// What `books`, feed items' downloads, are called together: episodes
    /// when all are audio, articles when none is, and items for a mix.
    static func noun(of books: [Book]) -> ItemNoun {
        let audio = books.filter { $0.format.isAudio }.count
        if audio == books.count { return .episode }
        return audio == 0 ? .article : .item
    }

    /// The Move to Library sheet's heading: "Move “Ep. 368” to Library" for
    /// one item, titled as `titles` names it, or "Move 3 Episodes to
    /// Library" for several, called `noun`.
    static func moveToLibraryHeading(titles: [String], noun: ItemNoun) -> String {
        guard titles.count != 1, !titles.isEmpty else {
            let title = titles.first ?? ""
            // Translators: Move to Library sheet heading (one item). %@: item title. Title case.
            return InterfaceText.line("feed.moveToLibraryHeading.named", "Move “\(title)” to Library")
        }
        let count = titles.count
        return noun.choose(
            // Translators: Move to Library sheet heading. %lld: episodes. Title case.
            episode: InterfaceText.line("feed.moveToLibraryHeading.episodes", "Move \(number: count) Episodes to Library"),
            // Translators: Move to Library sheet heading. %lld: articles. Title case.
            article: InterfaceText.line("feed.moveToLibraryHeading.articles", "Move \(number: count) Articles to Library"),
            // Translators: Move to Library sheet heading (mixed feed). %lld: items. Title case.
            item: InterfaceText.line("feed.moveToLibraryHeading.items", "Move \(number: count) Items to Library"))
    }

    /// What Move to Library… does, which its sheet says under its heading,
    /// where VoiceOver reads it once, as the listener's design asked (its
    /// Move button no longer repeats it as a hint, REV13 feeds 8): "Moves
    /// this episode into a folder of your library, where it becomes a book
    /// you can edit; it leaves the feed", in an article's words for an
    /// article, and a plural's for several.
    static func moveToLibraryHint(count: Int, noun: ItemNoun) -> String {
        guard count != 1 else {
            return noun.choose(
                // Translators: Description in Move to Library sheet (one episode).
                episode: InterfaceText.line("feed.moveToLibraryHint.episode", "Moves this episode into a library folder as a book you can edit; it leaves the feed"),
                // Translators: Description in Move to Library sheet (one article).
                article: InterfaceText.line("feed.moveToLibraryHint.article", "Moves this article into a library folder as a book you can edit; it leaves the feed"),
                // Translators: Description in Move to Library sheet (one episode or article).
                item: InterfaceText.line("feed.moveToLibraryHint.item", "Moves this item into a library folder as a book you can edit; it leaves the feed"))
        }
        return noun.choose(
            // Translators: Description in Move to Library sheet. %lld: episodes.
            episode: InterfaceText.line("feed.moveToLibraryHint.episodes", "Moves these \(number: count) episodes into a library folder as books you can edit; they leave their feeds"),
            // Translators: Description in Move to Library sheet. %lld: articles.
            article: InterfaceText.line("feed.moveToLibraryHint.articles", "Moves these \(number: count) articles into a library folder as books you can edit; they leave their feeds"),
            // Translators: Description in Move to Library sheet (mixed). %lld: items.
            item: InterfaceText.line("feed.moveToLibraryHint.items", "Moves these \(number: count) items into a library folder as books you can edit; they leave their feeds"))
    }

    /// What VoiceOver hears once Move to Library… moved the items titled
    /// `titles`, called `noun`, into the folder at `folderPath` ("" for the
    /// library's top level): "Moved “Ep. 368” into Podcasts/Keepers. It's a
    /// library book now, and its feed lists it In Library."
    static func movedToLibrary(titles: [String], noun: ItemNoun, folderPath: String) -> String {
        let place = folderPath.isEmpty
            // Translators: Folderless location, as in "Moved “Ep. 368” into the top of your library." Lowercase.
            ? InterfaceText.line("feed.movedToLibrary.topLibrary", "the top of your library")
            : folderPath
        // The note a moved item's row carries, which the sentence names.
        let inLibrary = FeedItemState.inLibrary(bookID: UUID()).visibleNote
        guard titles.count != 1, !titles.isEmpty else {
            let title = titles.first ?? ""
            // Translators: Announced after Move to Library. First %@: item title; second: folder or "the top of your library"; third: "In Library" tag.
            return InterfaceText.line("feed.movedToLibrary.lists", "Moved “\(title)” into \(place). It's a library book now, and its feed lists it \(inLibrary).")
        }
        let count = titles.count
        return noun.choose(
            // Translators: Announced after Move to Library. %lld: episodes. First %@: folder or "the top of your library"; second: "In Library" tag.
            episode: InterfaceText.line("feed.movedToLibrary.episodes", "Moved \(number: count) episodes into \(place). They're library books now, and their feeds list them \(inLibrary)."),
            // Translators: Announced after Move to Library. %lld: articles. First %@: folder or "the top of your library"; second: "In Library" tag.
            article: InterfaceText.line("feed.movedToLibrary.articles", "Moved \(number: count) articles into \(place). They're library books now, and their feeds list them \(inLibrary)."),
            // Translators: Announced after Move to Library (mixed). %lld: items. First %@: folder or "the top of your library"; second: "In Library" tag.
            item: InterfaceText.line("feed.movedToLibrary.items", "Moved \(number: count) items into \(place). They're library books now, and their feeds list them \(inLibrary)."))
    }

    /// What Move to Library… says when it moved some of the items asked for
    /// and others stayed in their feeds (REV13 feeds 5), as its sheet, left
    /// open, shows it and VoiceOver hears it: what moved, called `noun`, into
    /// the folder at `folderPath`, as `movedToLibrary(titles:noun:folderPath:)`
    /// says it, then what stayed and why, the items one reason kept named
    /// together: "Moved “Ep. 1” into Podcasts/Keepers. It's a library book
    /// now, and its feed lists it In Library. “Ep. 2” stays in its feed: The
    /// file couldn't be moved."
    static func partlyMovedToLibrary(
        moved: [String],
        noun: ItemNoun,
        folderPath: String,
        stayed: [(title: String, reason: String)]
    ) -> String {
        // Each reason once, in the order met, with the titles it kept.
        var reasons: [String] = []
        var titlesByReason: [String: [String]] = [:]
        for (title, reason) in stayed {
            if titlesByReason[reason] == nil {
                reasons.append(reason)
            }
            titlesByReason[reason, default: []].append(RemovalText.quoted(title))
        }
        let stays = reasons.map { reason in
            let titles = titlesByReason[reason] ?? []
            let list = CountWording.list(titles)
            return titles.count == 1
                // Translators: Move to Library line (one item stayed). First %@: quoted title; second: reason sentence or clause.
                ? InterfaceText.line("feed.stays.inItsFeed", "\(list) stays in its feed: \(reason)")
                // Translators: Move to Library line (several stayed). First %@: quoted titles; second: reason sentence or clause.
                : InterfaceText.line("feed.stays.inTheirFeeds", "\(list) stay in their feeds: \(reason)")
        }
        return SentenceWording.joined([movedToLibrary(titles: moved, noun: noun, folderPath: folderPath)] + stays)
    }

    /// What VoiceOver hears when Move to Library… is chosen with nothing it
    /// can move: no episode or article downloaded in its feed among the books
    /// chosen.
    static var nothingToMoveToLibrary: String {
        // Translators: Announced when Move to Library has no feed download selected. %@: Move to Library command with ellipsis.
        InterfaceText.line("feed.nothingToMoveToLibrary", "\(title(of: .moveToLibrary, isArticle: false)) moves an episode or article downloaded in its feed. Select one in its feed's folder.")
    }

    // MARK: Deleting an Item

    /// The confirmation's button, which the menu's command names with an
    /// ellipsis, as it asks first: "Delete Episode", or "Delete Article".
    static func deleteItemButton(isArticle: Bool) -> String {
        isArticle
            // Translators: Confirm button for deleting a feed article. Title case.
            ? InterfaceText.line("feed.deleteItemButton.article", "Delete Article")
            // Translators: Confirm button for deleting a feed episode. Title case.
            : InterfaceText.line("feed.deleteItemButton.episode", "Delete Episode")
    }

    /// The title of the command Delete Episode… or Delete Article…, which
    /// asks first.
    static func deleteItemTitle(isArticle: Bool) -> String {
        isArticle
            // Translators: Command to delete a feed article. Ellipsis means confirmation. Title case.
            ? InterfaceText.line("feed.deleteItemTitle.article", "Delete Article…")
            // Translators: Command to delete a feed episode. Ellipsis means confirmation. Title case.
            : InterfaceText.line("feed.deleteItemTitle.episode", "Delete Episode…")
    }

    /// The title of the confirmation before Delete Episode or Delete
    /// Article.
    static func deleteItemQuestion(title: String) -> String {
        // Translators: Delete confirmation title for a feed item. %@: item title.
        InterfaceText.line("feed.deleteItemQuestion", "Delete “\(title)”?")
    }

    /// Both apps append the same sync warning after explaining what happens
    /// here, even when the local episode has become a book in the library.
    static func deleteItemMessage(
        isArticle: Bool, keepsListenerState: Bool = false, isInLibrary: Bool = false, syncIsOn: Bool
    ) -> String {
        let local = deleteItemMessage(isArticle: isArticle, keepsListenerState: keepsListenerState, isInLibrary: isInLibrary)
        return SentenceWording.joined([local] + RemovalWording.syncSentences(syncIsOn: syncIsOn))
    }

    /// The confirmation's message, saying what deleting does: the item
    /// leaves the list and its download goes, and, when TextMouth keeps the
    /// listener's place, bookmarks, or transcript for it
    /// (`keepsListenerState`, FR11, branch A2), those go too. For an item
    /// moved into the library (`isInLibrary`, FR11, branch D), the item
    /// leaves the list and its book stays.
    static func deleteItemMessage(isArticle: Bool, keepsListenerState: Bool = false, isInLibrary: Bool = false) -> String {
        // Translators: Last sentence of delete confirmation for a feed episode or article.
        let comeBack = InterfaceText.line("feed.deleteItemMessage.checking", "Checking the feed won't bring it back.")
        guard !isInLibrary else {
            let leaves = isArticle
                // Translators: First sentence of delete confirmation for a feed article moved to library.
                ? InterfaceText.line("feed.deleteItemMessage.article", "The article leaves the list for good; the book it became in your library stays.")
                // Translators: First sentence of delete confirmation for a feed episode moved to library.
                : InterfaceText.line("feed.deleteItemMessage.episode", "The episode leaves the list for good; the book it became in your library stays.")
            return SentenceWording.joined([leaves, comeBack])
        }
        let leaves = isArticle
            // Translators: First sentence of delete confirmation for a feed article.
            ? InterfaceText.line("feed.deleteItemMessage.articleDownload", "The article leaves the list for good, and its download, if any, is deleted.")
            // Translators: First sentence of delete confirmation for a feed episode.
            : InterfaceText.line("feed.deleteItemMessage.episodeDownload", "The episode leaves the list for good, and its download, if any, is deleted.")
        guard keepsListenerState else { return SentenceWording.joined([leaves, comeBack]) }
        // Translators: Sentence in delete confirmation for a feed episode or article.
        let kept = InterfaceText.line("feed.deleteItemMessage.bookmarks", "The place, bookmarks, and transcript kept for it are deleted too.")
        return SentenceWording.joined([leaves, kept, comeBack])
    }

    /// What VoiceOver hears once an item is deleted: for one moved into the
    /// library (`isInLibrary`, FR11, branch D), that its book stays.
    static func itemDeleted(title: String, isInLibrary: Bool = false) -> String {
        isInLibrary
            // Translators: Announced after deleting a feed item moved to library. %@: item title.
            ? InterfaceText.line("feed.itemDeleted.library", "Deleted “\(title)” from its feed; its book stays in your library.")
            // Translators: Announced after deleting a feed item. %@: item title.
            : InterfaceText.line("feed.itemDeleted.alone", "Deleted “\(title)”.")
    }

    // MARK: Unsubscribing

    /// The title of the confirmation before Unsubscribe.
    static func unsubscribeQuestion(title: String) -> String {
        // Translators: Unsubscribe confirmation title. %@: feed title.
        InterfaceText.line("feed.unsubscribeQuestion", "Unsubscribe from \(title)?")
    }

    /// The Unsubscribe confirmation's button.
    static var unsubscribeButton: String {
        // Translators: Immediate command and confirmation button for unsubscribing. Title case.
        InterfaceText.line("feed.unsubscribeButton", "Unsubscribe")
    }

    /// The Unsubscribe confirmation's message, saying what unsubscribing
    /// does now (FR11, branch D): TextMouth stops checking the feed for new
    /// items, called `noun`, and the feed stays, with its settings and its
    /// `downloadCount` downloads, until Resubscribe checks it again. When
    /// unsubscribing would delete what the feed kept for `keptCount`
    /// downloads removed earlier (FR11, branch A2), which Unsubscribe asks
    /// about first only then (FR14), the message ends by naming what those
    /// packages hold (`keptParts`, REV13 item 5). "TextMouth stops checking
    /// this feed for new episodes. The feed stays in your library with its
    /// settings and its 2 downloaded episodes, and Resubscribe checks it
    /// again. It also deletes the places and bookmarks kept for 3 removed
    /// downloads."
    static func unsubscribeMessage(downloadCount: Int, keptCount: Int, keptParts: KeptParts, noun: ItemNoun) -> String {
        let stops = noun.choose(
            // Translators: First sentence of Unsubscribe confirmation (episode feed).
            episode: InterfaceText.line("feed.unsubscribeMessage.episodes", "TextMouth stops checking this feed for new episodes."),
            // Translators: First sentence of Unsubscribe confirmation (article feed).
            article: InterfaceText.line("feed.unsubscribeMessage.articles", "TextMouth stops checking this feed for new articles."),
            // Translators: First sentence of Unsubscribe confirmation (mixed feed).
            item: InterfaceText.line("feed.unsubscribeMessage.items", "TextMouth stops checking this feed for new items."))
        let resubscribe = resubscribeTitle
        let stays = downloadCount > 0
            // Translators: Unsubscribe confirmation sentence. First %@: downloads ("its 2 downloaded episodes"); second: Resubscribe command.
            ? InterfaceText.line("feed.unsubscribeMessage.staysLibrarySettings", "The feed stays in your library with its settings and \(downloadsPhrase(downloadCount, noun)), and \(resubscribe) checks it again.")
            // Translators: Unsubscribe confirmation sentence. %@: Resubscribe command.
            : InterfaceText.line("feed.unsubscribeMessage.staysLibrary", "The feed stays in your library with its settings, and \(resubscribe) checks it again.")
        var sentences = [stops, stays]
        if keptCount > 0 {
            // Translators: Last sentence of Unsubscribe confirmation. %@: kept data, such as "the places and bookmarks kept for 3 removed downloads".
            sentences.append(InterfaceText.line("feed.unsubscribeMessage.deletes", "It also deletes \(keptPhrase(count: keptCount, parts: keptParts))."))
        }
        return SentenceWording.joined(sentences)
    }

    /// What VoiceOver hears once the feed titled `title`, whose items are
    /// called `noun`, is unsubscribed from (FR11, branch D): checking
    /// stopped, its downloads stay, and what it kept of removed downloads
    /// was deleted, as `outcome` counts them, named by what those packages
    /// held (`keptParts`), as the question named it (`unsubscribeMessage`).
    /// "Unsubscribed from Finish It!: TextMouth no longer checks it for new
    /// episodes; its downloaded episode stays. The places and bookmarks kept
    /// for 3 removed downloads were deleted."
    static func unsubscribed(title: String, outcome: FeedUnsubscribeOutcome, keptParts: KeptParts = [], noun: ItemNoun) -> String {
        let stoppedChecking = noun.choose(
            // Translators: First clause after Unsubscribe (episode feed); app adds punctuation. %@: feed title.
            episode: InterfaceText.line("feed.unsubscribed.stoppedEpisodes", "Unsubscribed from \(title): TextMouth no longer checks it for new episodes"),
            // Translators: First clause after Unsubscribe (article feed); app adds punctuation. %@: feed title.
            article: InterfaceText.line("feed.unsubscribed.stoppedArticles", "Unsubscribed from \(title): TextMouth no longer checks it for new articles"),
            // Translators: First clause after Unsubscribe (mixed feed); app adds punctuation. %@: feed title.
            item: InterfaceText.line("feed.unsubscribed.stoppedItems", "Unsubscribed from \(title): TextMouth no longer checks it for new items"))

        // The two clauses join through a line of their own, so each language puts its own separator between them: a
        // no-break space before the semicolon in French, a full stop in Japanese and Korean (B23).
        let announcement: String
        if outcome.downloadCount > 0 {
            let phrase = downloadsPhrase(outcome.downloadCount, noun)
            let stays = outcome.downloadCount == 1
                // Translators: Second clause after Unsubscribe; app adds punctuation. %@: one download ("its downloaded episode").
                ? InterfaceText.line("feed.unsubscribed.downloadStays", "\(phrase) stays")
                // Translators: Second clause after Unsubscribe; app adds punctuation. %@: downloads ("its 5 downloaded episodes").
                : InterfaceText.line("feed.unsubscribed.downloadsStay", "\(phrase) stay")
            // Translators: Joins Unsubscribe clauses; supply separator and spaces. %1$@: stopped checking. %2$@: staying downloads.
            announcement = InterfaceText.line("feed.unsubscribed.withDownloads", "\(stoppedChecking); \(stays)")
        } else {
            announcement = stoppedChecking
        }
        // Translators: Ends sentence or spoken clause with a period. %@: text without period. Use target language's period.
        let stopped = InterfaceText.line("common.valuePeriod", "\(announcement).")
        guard outcome.deletedKeptCount > 0 else { return stopped }
        let count = outcome.deletedKeptCount
        let list = CountWording.list(keptParts.nouns(several: count > 1))
        let deleted: String
        if keptParts.nouns(several: false).isEmpty {
            // Translators: Last sentence of Unsubscribe announcement (generic kept data). %lld: removed downloads.
            deleted = InterfaceText.line("feed.unsubscribed.what", "What was kept for \(number: count) removed downloads was deleted.")
        } else if keptPhraseTakesPluralVerb(count: count, parts: keptParts) {
            // Translators: Last sentence of Unsubscribe announcement; plural verb. %@: kept parts ("places and bookmarks"). %lld: removed downloads.
            deleted = InterfaceText.line("feed.unsubscribed.were", "The \(list) kept for \(number: count) removed downloads were deleted.")
        } else {
            // Translators: Last sentence of Unsubscribe announcement; singular verb. %@: one kept part ("transcript"). %lld: removed downloads.
            deleted = InterfaceText.line("feed.unsubscribed.downloadsWas", "The \(list) kept for \(number: count) removed downloads was deleted.")
        }
        return SentenceWording.joined([stopped, deleted])
    }

    // MARK: What a Feed Holds (FR14)

    /// A feed's downloads, after "its": "its downloaded episode" for one,
    /// "its 5 downloaded episodes" for more, so "its 1 downloaded episode"
    /// is never said (REV13 item 5).
    static func downloadsPhrase(_ count: Int, _ noun: ItemNoun) -> String {
        if count == 1 {
            return noun.choose(
                // Translators: Fragment in Unsubscribe/Delete Feed sentence (one episode). Lowercase.
                episode: InterfaceText.line("feed.downloadsPhrase.episode", "its downloaded episode"),
                // Translators: Fragment in Unsubscribe/Delete Feed sentence (one article). Lowercase.
                article: InterfaceText.line("feed.downloadsPhrase.article", "its downloaded article"),
                // Translators: Fragment in Unsubscribe/Delete Feed sentence (one episode or article). Lowercase.
                item: InterfaceText.line("feed.downloadsPhrase.item", "its downloaded item"))
        }
        return noun.choose(
            // Translators: Fragment in Unsubscribe/Delete Feed sentence. %lld: downloaded episodes. Lowercase.
            episode: InterfaceText.line("feed.downloadsPhrase.episodes", "its \(number: count) downloaded episodes"),
            // Translators: Fragment in Unsubscribe/Delete Feed sentence. %lld: downloaded articles. Lowercase.
            article: InterfaceText.line("feed.downloadsPhrase.articles", "its \(number: count) downloaded articles"),
            // Translators: Fragment in Unsubscribe/Delete Feed sentence. %lld: downloaded episodes/articles. Lowercase.
            item: InterfaceText.line("feed.downloadsPhrase.items", "its \(number: count) downloaded items"))
    }

    /// What a feed kept for `count` downloads removed earlier, naming only
    /// the parts their packages hold (`parts`, as REV12 item 18 had Delete
    /// Download say them): "the place and bookmarks kept for 1 removed
    /// download", "the places and transcripts kept for 3 removed downloads",
    /// or, for packages holding none of the parts named, as one kept for
    /// its edited text, "what was kept for 2 removed downloads".
    static func keptPhrase(count: Int, parts: KeptParts) -> String {
        let nouns = parts.nouns(several: count > 1)
        guard !nouns.isEmpty else {
            // Translators: Fragment in Unsubscribe/Delete Feed sentence (generic kept data). %lld: removed downloads. Lowercase.
            return InterfaceText.line("feed.keptPhrase.what", "what was kept for \(number: count) removed downloads")
        }
        let list = CountWording.list(nouns)
        // Translators: Fragment in Unsubscribe/Delete Feed sentence. %@: kept data, such as "places and bookmarks". %lld: removed downloads. Lowercase.
        return InterfaceText.line("feed.keptPhrase.downloads", "the \(list) kept for \(number: count) removed downloads")
    }

    /// Whether `keptPhrase(count:parts:)`, as a sentence's subject, takes a
    /// plural verb: for several removed downloads, or for one whose package
    /// holds several parts, or bookmarks or own settings alone; never "what
    /// was kept", which is one thing.
    static func keptPhraseTakesPluralVerb(count: Int, parts: KeptParts) -> Bool {
        guard !parts.nouns(several: false).isEmpty else { return false }
        return count > 1 || parts.takesPluralVerb
    }

    // MARK: Deleting a Feed (FR14)

    /// Delete Feed…'s title, in a feed's menu, among its VoiceOver actions,
    /// and in Feed Settings: it asks first.
    static var deleteFeedTitle: String {
        // Translators: Command in feed menu, VoiceOver actions, Feed Settings. Ellipsis means confirmation. Title case.
        InterfaceText.line("feed.deleteFeedTitle", "Delete Feed…")
    }
    /// The Delete Feed confirmation's button.
    static var deleteFeedButton: String {
        // Translators: Confirm button for deleting a feed. Title case.
        InterfaceText.line("feed.deleteFeedButton", "Delete Feed")
    }
    /// Delete Feed…'s spoken hint in Feed Settings.
    static var deleteFeedHint: String {
        // Translators: Hint of Delete Feed button in Feed Settings.
        InterfaceText.line("feed.deleteFeedHint", "Asks first, then deletes this feed, its downloads, and what it kept of downloads you removed")
    }

    /// The title of the confirmation before Delete Feed: "Delete the feed
    /// “Finish It!”?"
    static func deleteFeedQuestion(title: String) -> String {
        // Translators: Delete Feed confirmation title. %@: feed title.
        InterfaceText.line("feed.deleteFeedQuestion", "Delete the feed “\(title)”?")
    }

    /// The Delete Feed confirmation's message (FR14), saying what goes, as
    /// the listener's answer asked: the feed, with its list and settings;
    /// its `downloads` downloads of items called `noun`, and what it kept for
    /// `kept` removed downloads, naming what those hold (`keptParts`), each
    /// to the Trash or for good as `mode` says; what stays, the `newer`
    /// items a newer TextMouth added (V03); its library folder at
    /// `folderPath` when nothing else is in it; and, for a feed with
    /// downloads, Move to Library… for one to keep. "The feed leaves your
    /// library, with its list of episodes and its settings. It deletes its
    /// 5 downloaded episodes and the places and bookmarks kept for 3 removed
    /// downloads: they go to the Trash, where you can recover them until the
    /// Trash is emptied. Its folder “Podcasts/Finish It!” goes too when
    /// nothing else is in it. To keep an episode, choose Move to Library… on
    /// its row first." Both apps offer Move to Library… (FR53). With sync
    /// on, both end with the warning about the other devices, even when
    /// this device has no downloads to lose (B123).
    static func deleteFeedMessage(
        downloads: Int,
        kept: Int,
        keptParts: KeptParts,
        newer: Int = 0,
        noun: ItemNoun,
        folderPath: String?,
        mode: RemovalMode,
        syncIsOn: Bool
    ) -> String {
        var sentences = [noun.choose(
            // Translators: First sentence of Delete Feed confirmation (episode feed).
            episode: InterfaceText.line("feed.sentences.episodes", "The feed leaves your library, with its list of episodes and its settings."),
            // Translators: First sentence of Delete Feed confirmation (article feed).
            article: InterfaceText.line("feed.sentences.articles", "The feed leaves your library, with its list of articles and its settings."),
            // Translators: First sentence of Delete Feed confirmation (mixed feed).
            item: InterfaceText.line("feed.sentences.items", "The feed leaves your library, with its list of items and its settings."))]
        var deleted: [String] = []
        if downloads > 0 {
            deleted.append(downloadsPhrase(downloads, noun))
        }
        if kept > 0 {
            deleted.append(keptPhrase(count: kept, parts: keptParts))
        }
        if !deleted.isEmpty {
            // Several things, or one kept package whose parts are said in
            // the plural, as "the place and bookmarks".
            let several = downloads + kept > 1 || (downloads == 0 && keptPhraseTakesPluralVerb(count: kept, parts: keptParts))
            sentences.append(deletesSentence(CountWording.list(deleted), several: several, mode: mode))
        }
        if newer > 0 {
            // Translators: Delete Feed confirmation for items from a newer TextMouth. %lld: count.
            sentences.append(InterfaceText.line("feed.newerItemsKept", "The feed also has \(number: newer) items a newer TextMouth added, which are kept."))
        }
        if let folderPath, !folderPath.isEmpty {
            // Translators: Sentence in Delete Feed confirmation. %@: folder path.
            sentences.append(InterfaceText.line("feed.folderGoesToo", "Its folder “\(folderPath)” goes too when nothing else is in it."))
        }
        // The way to keep a download, which its row offers.
        if downloads > 0 {
            let moveName = title(of: .moveToLibrary, isArticle: false)
            sentences.append(noun.choose(
                // Translators: Delete Feed confirmation tip (episode feed). %@: Move to Library command.
                episode: InterfaceText.line("feed.keepEpisodeChoose", "To keep an episode, choose \(moveName) on its row first."),
                // Translators: Delete Feed confirmation tip (article feed). %@: Move to Library command.
                article: InterfaceText.line("feed.keepArticleChoose", "To keep an article, choose \(moveName) on its row first."),
                // Translators: Delete Feed confirmation tip (mixed feed). %@: Move to Library command.
                item: InterfaceText.line("feed.keepItemChoose", "To keep an item, choose \(moveName) on its row first.")))
        }
        return SentenceWording.joined(sentences + RemovalWording.syncSentences(syncIsOn: syncIsOn))
    }

    /// The sentence of Delete Feed's confirmation that says what it deletes,
    /// `list`, and what becomes of it in the removal mode `mode`, whether
    /// `several` things go or one.
    private static func deletesSentence(_ list: String, several: Bool, mode: RemovalMode) -> String {
        switch (mode, several) {
        case (.keepFiles, true):
            // Translators: Delete Feed confirmation (files kept, plural). %@: list of deleted items.
            return InterfaceText.line("feed.deletesSentence.stay", "It deletes \(list): they stay in the TextMouth library folder.")
        case (.keepFiles, false):
            // Translators: Delete Feed confirmation (files kept, singular). %@: one deleted item.
            return InterfaceText.line("feed.deletesSentence.stays", "It deletes \(list): it stays in the TextMouth library folder.")
        case (.moveToTrash, true):
            // Translators: Delete Feed confirmation (Trash, plural). %@: list of deleted items.
            return InterfaceText.line("feed.deletesSentence.them", "It deletes \(list): they go to the Trash, where you can recover them until the Trash is emptied.")
        case (.moveToTrash, false):
            // Translators: Delete Feed confirmation (Trash, singular). %@: one deleted item.
            return InterfaceText.line("feed.deletesSentence.goes", "It deletes \(list): it goes to the Trash, where you can recover it until the Trash is emptied.")
        case (.deletePermanently, true):
            // Translators: Delete Feed confirmation (permanent, plural). %@: list of deleted items.
            return InterfaceText.line("feed.deletesSentence.permanentlyRecovered", "It deletes \(list): they are deleted permanently and cannot be recovered.")
        case (.deletePermanently, false):
            // Translators: Delete Feed confirmation (permanent, singular). %@: one deleted item.
            return InterfaceText.line("feed.deletesSentence.deletedPermanentlyRecovered", "It deletes \(list): it is deleted permanently and cannot be recovered.")
        }
    }

    /// What VoiceOver hears once Delete Feed… deleted a feed whose items are
    /// called `noun` (FR14): what went, as `outcome` counts it, naming what
    /// the packages kept for removed downloads held (`keptParts`), as its
    /// question named them and Unsubscribe's announcement names them
    /// (`keptPhrase(count:parts:)`, REV14 feeds 9), and what became of its
    /// library folder. "Deleted the feed “Finish It!”, its 5 downloaded
    /// episodes, and the places and bookmarks kept for 3 removed downloads.
    /// Its folder “Podcasts/Finish It!” is gone too."
    static func deletedFeed(_ outcome: FeedDeleteOutcome, noun: ItemNoun, keptParts: KeptParts) -> String {
        // Translators: First item in Delete Feed announcement ("Deleted the feed “Finish It!”, …"). %@: feed title. Lowercase.
        var deleted = [InterfaceText.line("feed.deletedFeed", "the feed “\(outcome.title)”")]
        if outcome.deletedDownloads > 0 {
            deleted.append(downloadsPhrase(outcome.deletedDownloads, noun))
        }
        if outcome.deletedKeptPlaces > 0 {
            deleted.append(keptPhrase(count: outcome.deletedKeptPlaces, parts: keptParts))
        }
        // Translators: Announced after deleting a Library view or feed. %@: view name, or list of deleted feed parts.
        let sentence = InterfaceText.line("common.deletedValue", "Deleted \(CountWording.list(deleted)).")
        let folder: String
        switch outcome.folder {
        case .deleted(let path):
            // Translators: Sentence announced after Delete Feed. %@: folder path.
            folder = InterfaceText.line("feed.deletedFeed.folderGone", "Its folder “\(path)” is gone too.")
        case .stays(let path):
            // Translators: Sentence announced after Delete Feed. %@: folder path.
            folder = InterfaceText.line("feed.deletedFeed.stays", "Its folder “\(path)” stays, as something else is in it.")
        case .notDeleted(let path):
            // Translators: Sentence announced after Delete Feed. %@: folder path.
            folder = InterfaceText.line("feed.deletedFeed.notDeleted", "Its folder “\(path)” is empty, but could not be deleted.")
        case .none:
            return sentence
        }
        return SentenceWording.joined([sentence, folder])
    }

    /// Why Delete Feed… left the feed titled `title` as it is (FR14), as the
    /// alert after it says and VoiceOver hears: a download in use, open in a
    /// reader, being transcribed, or being exported (feed follow-ups item
    /// 1), an index that could not be saved, or the downloads or kept
    /// packages that could not go, each named with why, in the words of the
    /// removal setting `mode`.
    static func deleteFeedRefused(_ error: FeedDeleteError, title: String, mode: RemovalMode) -> String {
        switch error {
        case let .downloadInUse(download, use):
            return use.refusal(of: RemovalText.quoted(download), retry: FeedBookUse.chooseAgain(deleteFeedTitle))
        case .indexNotWritten:
            // Translators: Delete Feed error. %@: feed title.
            return InterfaceText.line("feed.deleteFeedRefused.indexNotWritten", "TextMouth couldn't save the library before deleting the feed “\(title)”, so nothing was deleted.")
        case .recordStayed(let problem):
            return SentenceWording.joined([deleteFeedTitle, problem])
        case .filesStayed(let stayed):
            let stays = stayed.count == 1
                // Translators: Last line of Delete Feed error (one item stayed). %@: feed title.
                ? InterfaceText.line("feed.deleteFeedRefused.filesStayed.stays", "The feed “\(title)” stays with it.")
                // Translators: Last line of Delete Feed error (several items stayed). %@: feed title.
                : InterfaceText.line("feed.deleteFeedRefused.filesStayed.them", "The feed “\(title)” stays with them.")
            return mode.failureMessage(stayed, noun: .item) + "\n" + stays
        }
    }
}
