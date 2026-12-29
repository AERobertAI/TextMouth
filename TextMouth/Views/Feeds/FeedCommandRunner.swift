#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Foundation

// MARK: - Running the Feed Commands (FR03)

/// What a feed command works with: the engine, the library, and the window
/// it was chosen in, which announces what it did.
@MainActor
struct FeedCommandContext {
    /// The feed engine.
    let center: FeedCenter
    /// The library the window shows.
    let library: LibraryViewModel
    /// The window the command was chosen in, once known.
    let window: PlatformWindow?
}

extension FeedCenter {
    /// Refreshes every feed because the listener asked, from Library >
    /// Refresh All Feeds or Preferences, saying through `announce` that it
    /// started and, once done, what came (FR03).
    /// - Returns: How the refresh ended.
    @discardableResult
    func refreshAllSaying(_ announce: @escaping @MainActor (String) -> Void) async -> FeedRefreshSummary {
        announce(FeedSettingsWording.refreshing)
        let summary = await refreshAll(origin: .listener)
        announce(FeedWording.refreshedAll(summary, in: self))
        return summary
    }
}

/// A question asked before a command that can't be undone (FR03): Delete
/// Episode or Delete Article; Unsubscribe, which Resubscribe undoes but for
/// the places kept for removed downloads, which Unsubscribe deletes (FR11,
/// branch D); and Delete Feed… (FR14). And before Delete Download, while the
/// item is open or plays, since that closes it (B273).
struct FeedConfirmation: Identifiable, Equatable {
    /// What confirming does.
    enum Kind: Equatable {
        /// Deletes the item `itemID` of the feed `feedID`, titled `title`.
        case deleteItem(feedID: UUID, itemID: FeedItem.ID, title: String)
        /// Deletes the download of the item `itemID` of the feed `feedID`.
        case deleteDownload(feedID: UUID, itemID: FeedItem.ID)
        /// Unsubscribes from the feed `feedID`, deleting the packages kept
        /// for the removed downloads of the items `keptItemIDs`, those the
        /// question named, and no other (REV14 feeds 1).
        case unsubscribe(feedID: UUID, keptItemIDs: Set<FeedItem.ID>)
        /// Deletes the feed `feedID` entirely (FR14).
        case deleteFeed(feedID: UUID)
    }

    /// Tells two questions apart.
    let id = UUID()
    /// What confirming does.
    let kind: Kind
    /// The alert's title, a question.
    let title: String
    /// The alert's message, saying what will happen.
    let message: String
    /// The confirming button's title.
    let confirmTitle: String
    /// What the message says of the Trash and of the listener's other
    /// devices, which confirming must hold to; nil where it says neither.
    var terms: LibraryViewModel.RemovalTerms?
}

extension LibraryFeedsPresenter {
    // MARK: A Feed's Commands

    /// Runs `action` for a feed, from its row in the Feeds section or its
    /// folder's row, saying what it did from the window it was chosen in.
    /// - Returns: The work Check Feed and Resubscribe started, which tests
    ///   await; nil for the commands that finish at once or ask first.
    @discardableResult
    func perform(_ action: FeedAction, in context: FeedCommandContext) -> Task<Void, Never>? {
        let center = context.center
        guard let feed = center.store.record(of: action.feedID)?.feed else { return nil }
        switch action.command {
        case .checkFeed:
            // A menu drawn before Unsubscribe may still offer it (FR11,
            // branch D): an unsubscribed feed is never checked.
            guard feed.isSubscribed else {
                announce(FeedWording.notChecked(title: feed.title), context.window)
                return nil
            }
            announce(FeedWording.checking(title: feed.title), context.window)
            let noun = FeedWording.ItemNoun.of(center.listedItems(of: feed.id))
            return Task {
                guard let report = await center.refresh(feed.id) else { return }
                announce(FeedWording.checked(report, noun: noun), context.window)
            }
        case .feedInfo:
            feedInfo = FeedInfoModel(feedID: feed.id, center: center, library: context.library)
        case .markAllPlayed:
            let noun = FeedWording.ItemNoun.of(center.listedItems(of: feed.id))
            let marked = center.markAllPlayed(of: feed.id)
            announce(FeedWording.markedAll(count: marked, title: feed.title, noun: noun), context.window)
        case .unsubscribe:
            confirmation = requestUnsubscribe(feed.id, in: context)
        case .resubscribe:
            return resubscribe(feed.id, in: context)
        case .deleteFeed:
            confirmation = deleteFeedConfirmation(for: feed.id, in: context)
        }
        return nil
    }

    /// Subscribes again to the feed `feedID` (FR11, branch D), which asks
    /// nothing first: VoiceOver hears that it is checked now, and then what
    /// the check found, as Check Feed says it.
    /// - Returns: The check, which tests await; nil when the feed is
    ///   subscribed already, or gone.
    @discardableResult
    func resubscribe(_ feedID: UUID, in context: FeedCommandContext) -> Task<Void, Never>? {
        let center = context.center
        guard let feed = center.store.record(of: feedID)?.feed, !feed.isSubscribed else { return nil }
        let noun = FeedWording.ItemNoun.of(center.listedItems(of: feedID))
        announce(FeedWording.resubscribed(title: feed.title), context.window)
        return Task {
            guard let report = await center.resubscribe(feedID) else { return }
            announce(FeedWording.checked(report, noun: noun), context.window)
        }
    }

    /// Unsubscribes from the feed `feedID` as the listener chose Unsubscribe
    /// (FR14, "yes"): at once, saying so, when unsubscribing would delete
    /// nothing, and then deleting nothing, whatever its taking back of the
    /// rule's downloads leaves without one to restore it (REV14 feeds 1);
    /// otherwise not yet, the question to ask first returned, which says
    /// what it would delete. A menu drawn before the feed's kept places
    /// changed asks, or not, as the feed is now.
    /// - Returns: The question to ask first; nil when it acted at once, or
    ///   the feed is not subscribed.
    func requestUnsubscribe(_ feedID: UUID, in context: FeedCommandContext) -> FeedConfirmation? {
        guard context.center.store.record(of: feedID)?.feed.isSubscribed == true else { return nil }
        guard let question = unsubscribeConfirmation(for: feedID, in: context) else {
            unsubscribe(feedID, in: context, afterAlert: false)
            return nil
        }
        return question
    }

    /// The question asked before unsubscribing from the feed `feedID`, saying
    /// what happens now (FR11, branch D): checking stops, the feed stays
    /// with its settings and its downloads, which it counts, and what it
    /// kept of downloads removed earlier goes, counted and named as what
    /// Unsubscribe will delete (`FeedCenter.keptRowsUnsubscribeDeletes(of:among:)`,
    /// REV13 item 5); nil once it is no longer subscribed, or when it would
    /// delete nothing, as Unsubscribe then asks nothing (FR14). The question
    /// carries the items whose kept packages it names, so confirming it
    /// deletes those and no other, whatever changed while it was asked
    /// (REV14 feeds 1).
    func unsubscribeConfirmation(for feedID: UUID, in context: FeedCommandContext) -> FeedConfirmation? {
        let center = context.center
        guard let feed = center.store.record(of: feedID)?.feed, feed.isSubscribed else { return nil }
        let kept = center.keptRowsUnsubscribeDeletes(of: feedID)
        guard !kept.isEmpty else { return nil }
        return FeedConfirmation(
            kind: .unsubscribe(feedID: feedID, keptItemIDs: Set(kept.compactMap(\.feedLink?.itemID))),
            title: FeedWording.unsubscribeQuestion(title: feed.title),
            message: FeedWording.unsubscribeMessage(
                downloadCount: context.library.feedItemRows(of: feedID).downloaded.count,
                keptCount: kept.count,
                keptParts: .of(kept),
                noun: .of(center.listedItems(of: feedID))
            ),
            confirmTitle: FeedWording.unsubscribeButton
        )
    }

    /// Unsubscribes from the feed `feedID`, once confirmed (FR11, branch D):
    /// only checking stops, the feed staying with its folder, its settings,
    /// and its downloads, and the packages it kept for the removed downloads
    /// of the items `keptItemIDs` go, those the question named, and no
    /// other (`FeedCenter.unsubscribe(_:deletingKeptOf:)`, REV14 feeds 1).
    /// VoiceOver hears so once the question's alert has closed
    /// (`afterAlert`, REV13 item 1), or at once when none was asked. Feed
    /// Settings, should it show the feed, stays open, offering Resubscribe.
    /// - Returns: What unsubscribing did; nil when the feed was no longer
    ///   subscribed, which changes nothing.
    @discardableResult
    func unsubscribe(
        _ feedID: UUID,
        deletingKeptOf keptItemIDs: Set<FeedItem.ID> = [],
        in context: FeedCommandContext,
        afterAlert: Bool = true
    ) -> FeedUnsubscribeOutcome? {
        let center = context.center
        guard let feed = center.store.record(of: feedID)?.feed else { return nil }
        let noun = FeedWording.ItemNoun.of(center.listedItems(of: feedID))
        // What the packages about to go hold, named once they have gone:
        // the very rows the engine deletes, read in this same turn.
        let keptParts = FeedWording.KeptParts.of(center.keptRowsUnsubscribeDeletes(of: feedID, among: keptItemIDs))
        guard let outcome = center.unsubscribe(feedID, deletingKeptOf: keptItemIDs) else { return nil }
        say(
            FeedWording.unsubscribed(title: feed.title, outcome: outcome, keptParts: keptParts, noun: noun),
            afterAlert: afterAlert,
            in: context
        )
        return outcome
    }

    // MARK: Delete Feed… (FR14)

    /// The question asked before deleting the feed `feedID` (FR14), saying
    /// what goes: the feed, its downloads, and what it kept for removed
    /// ones, naming what those hold, to the Trash or for good as the removal
    /// setting says, and its library folder when nothing else is in it,
    /// counting the items a newer TextMouth added, which stay
    /// (`FeedLibraryHost.removeFeedFolder(of:root:besides:remove:)`),
    /// pointing to Move to Library… for a download to keep, and saying that
    /// an episode of it that plays stops; nil once its record is gone.
    func deleteFeedConfirmation(for feedID: UUID, in context: FeedCommandContext) -> FeedConfirmation? {
        let center = context.center
        guard let feed = center.store.record(of: feedID)?.feed else { return nil }
        let rows = context.library.feedItemRows(of: feedID)
        let terms = context.library.removalTerms
        let message = FeedWording.deleteFeedMessage(
            downloads: rows.downloaded.count,
            kept: rows.kept.count,
            keptParts: keptParts(ofFeed: feedID, in: context),
            newer: context.library.library.feedShelf.unreadableRows[feedID]?.count ?? 0,
            noun: .of(center.listedItems(of: feedID)),
            folderPath: center.folderPath(of: feed),
            mode: terms.mode,
            syncIsOn: terms.syncIsOn
        )
        return FeedConfirmation(
            kind: .deleteFeed(feedID: feedID),
            title: FeedWording.deleteFeedQuestion(title: feed.title),
            message: context.library.deletionMessage(message, deleting: rows.downloaded.values),
            confirmTitle: FeedWording.deleteFeedButton,
            terms: terms
        )
    }

    /// Deletes the feed `feedID` entirely, once confirmed (FR14,
    /// `FeedCenter.deleteFeed(_:)`). Feed Settings, should it show the feed,
    /// closes first. VoiceOver hears what went once the question's alert
    /// has closed (REV13 item 1), naming what the packages kept for
    /// removed downloads held, as the question did (REV14 feeds 9); a
    /// feed that stays, as when one of its downloads is being transcribed,
    /// says why in an alert, which VoiceOver reads as it appears (REV14
    /// feeds 6). So does one whose files would now go elsewhere, or whose
    /// deletion would now reach other devices or no longer do so.
    /// - Parameter agreed: What the question said (`FeedConfirmation.terms`);
    ///   nil, where none was asked, for the terms now.
    /// - Returns: The deletion, which tests await; nil once the feed's
    ///   record is gone.
    @discardableResult
    func deleteFeed(
        _ feedID: UUID, agreed: LibraryViewModel.RemovalTerms? = nil, in context: FeedCommandContext
    ) -> Task<Void, Never>? {
        let center = context.center
        guard let feed = center.store.record(of: feedID)?.feed else { return nil }
        let noun = FeedWording.ItemNoun.of(center.listedItems(of: feedID))
        let library = context.library
        let terms = agreed ?? library.removalTerms
        /// Whether the terms still hold; an alert says so if they don't.
        func stillHolds() -> Bool {
            guard library.removalTerms != terms else { return true }
            refuse(message: RemovalText.libraryChanged)
            return false
        }
        // What the kept packages about to go hold, named once they have
        // gone.
        let partsKept = keptParts(ofFeed: feedID, in: context)
        if feedInfo?.feedID == feedID {
            feedInfo = nil
        }
        return Task {
            // Before any work is stopped, and again after each wait, the engine's own for the imports included.
            guard stillHolds(), await library.readyForRemoval(Array(library.feedItemRows(of: feedID).downloaded.values)),
                  stillHolds() else { return }
            do throws(FeedDeleteError) {
                guard let outcome = try await center.deleteFeed(feedID, stillAgreed: stillHolds) else { return }
                say(FeedWording.deletedFeed(outcome, noun: noun, keptParts: partsKept), afterAlert: true, in: context)
            } catch {
                refuse(message: FeedWording.deleteFeedRefused(error, title: feed.title, mode: terms.mode))
            }
        }
    }

    /// What the packages the feed `feedID` kept for removed downloads hold
    /// (FR11, branch A2), as Delete Feed…'s question names them and its
    /// announcement then names them again (REV14 feeds 9).
    private func keptParts(ofFeed feedID: UUID, in context: FeedCommandContext) -> FeedWording.KeptParts {
        .of(Array(context.library.feedItemRows(of: feedID).kept.values))
    }

    // MARK: An Item's Commands

    /// Runs `action` for one of a feed's items, from its row or its book's
    /// row, saying what it did from the window it was chosen in. A refusal,
    /// such as Delete Download while the book is transcribed or exported,
    /// shows in an alert in the engine's words, which VoiceOver reads as it
    /// appears (`refuse(message:)`, REV14 feeds 6).
    func perform(_ action: FeedItemAction, in context: FeedCommandContext) {
        let center = context.center
        guard let record = center.store.record(of: action.feedID), let item = record.item(action.itemID) else { return }
        let state = center.state(of: item, in: action.feedID)
        switch action.command {
        case .open:
            // A download, or a book moved into the library (FR11, branch D),
            // opens at once; anything else downloads first.
            if state.linkedBookID == nil {
                announce(FeedWording.downloadingToOpen(title: item.title), context.window)
            }
            center.open(item.id, of: record.feed.id)
        case .download:
            center.download(item.id, of: record.feed.id)
            announce(FeedWording.downloading(title: item.title), context.window)
        case .cancelDownload:
            let said: String
            switch center.cancelDownload(item.id, of: record.feed.id) {
            case .finishing:
                // Too late: its book is already being added to the library,
                // and arrives all the same.
                said = FeedWording.alreadyBeingAdded(title: item.title)
            case .stopped:
                // A download the newest-N rule put off was waiting, not under
                // way (FR11): say that it waits no more.
                said = state.waitingReason == nil
                    ? FeedWording.downloadCancelled(title: item.title)
                    : FeedWording.waitingDownloadCancelled(title: item.title)
            }
            announce(said, context.window)
        case .deleteDownload:
            guard let book = center.downloadedRow(of: item, in: record.feed.id),
                  context.library.closesOpenDownload(among: [book]) else {
                return deleteDownload(item.id, of: record.feed.id, in: context)
            }
            let terms = context.library.removalTerms
            let wording = FeedDownloadRemovalWording(terms.mode, items: [book])
            confirmation = FeedConfirmation(
                kind: .deleteDownload(feedID: record.feed.id, itemID: item.id),
                title: wording.confirmationTitle,
                message: context.library.deletionMessage(wording.confirmationMessage, deleting: [book]),
                confirmTitle: wording.buttonTitle,
                terms: terms
            )
        case .markPlayed, .markUnplayed:
            let played = action.command == .markPlayed
            if played {
                center.markPlayed(item.id, of: record.feed.id)
            } else {
                center.markUnplayed(item.id, of: record.feed.id)
            }
            announce(FeedWording.marked(title: item.title, played: played, isArticle: item.isArticle), context.window)
        case .showDescription:
            itemDescription = FeedItemDescription(item, of: record.feed)
        case .moveToLibrary:
            if let book = center.downloadedRow(of: item, in: record.feed.id) {
                requestMoveToLibrary([book], in: context)
            }
        case .showInFinder:
            if let bookID = state.bookID, let book = context.library.bookByID(bookID) {
                revealBooks([book])
            }
        case .deleteItem:
            let terms = context.library.removalTerms
            let message = FeedWording.deleteItemMessage(
                isArticle: item.isArticle,
                keepsListenerState: keepsListenerState(of: item.id, in: record.feed.id, context),
                isInLibrary: state.libraryBookID != nil, syncIsOn: terms.syncIsOn
            )
            let download = center.downloadedRow(of: item, in: record.feed.id)
            confirmation = FeedConfirmation(
                kind: .deleteItem(feedID: record.feed.id, itemID: item.id, title: item.title),
                title: FeedWording.deleteItemQuestion(title: item.title),
                message: context.library.deletionMessage(message, deleting: download.map { [$0] } ?? []),
                confirmTitle: FeedWording.deleteItemButton(isArticle: item.isArticle),
                terms: terms
            )
        }
    }

    /// Deletes the download of the item `itemID` of the feed `feedID`, saying
    /// what it kept: once the question's alert has closed, `afterAlert`.
    /// `agreed` is what that question said.
    private func deleteDownload(
        _ itemID: FeedItem.ID, of feedID: UUID, agreed: LibraryViewModel.RemovalTerms? = nil,
        afterAlert: Bool = false, in context: FeedCommandContext
    ) {
        guard let title = context.center.store.record(of: feedID)?.item(itemID)?.title else { return }
        whenReadyForRemoval(of: itemID, in: feedID, agreed: agreed, context) { [self] in
            do {
                try context.center.deleteDownload(itemID, of: feedID)
                // A package that held the listener's place was kept, its
                // row waiting on the feed's shelf (FR11, branch A2): say
                // only what it holds (feed review item 18).
                let kept = context.library.feedItemRows(of: feedID).kept[itemID]
                    .map { FeedWording.KeptParts.of($0, package: $0.tmbDirectory) } ?? []
                say(FeedWording.downloadDeleted(title: title, kept: kept), afterAlert: afterAlert, in: context)
            } catch {
                refuse(error)
            }
        }
    }

    /// Runs `remove`, a deletion of the item `itemID` of the feed `feedID`,
    /// once nothing writes into its download any more, if it has one
    /// (`LibraryViewModel.whenReadyForRemoval(of:_:)`), and while its files
    /// still go where they went when the listener agreed or chose the
    /// command. Delete Episode also checks sync. Delete Download stays local.
    private func whenReadyForRemoval(
        of itemID: FeedItem.ID, in feedID: UUID, agreed: LibraryViewModel.RemovalTerms? = nil,
        deletingItem: Bool = false, _ context: FeedCommandContext, _ remove: @escaping @MainActor () -> Void
    ) {
        let library = context.library
        let download = library.feedItemRows(of: feedID).downloaded[itemID]
        let terms = agreed ?? library.removalTerms
        library.whenReadyForRemoval(of: download.map { [$0] } ?? [], checking: { [self] in
            let now = library.removalTerms
            guard now.mode != terms.mode || (deletingItem && now.syncIsOn != terms.syncIsOn) else { return true }
            refuse(message: RemovalText.libraryChanged)
            return false
        }, remove)
    }

    /// Whether TextMouth keeps something of the listener's for the item
    /// `itemID` of the feed `feedID`, which Delete Episode deletes with it
    /// (FR11, branch A2): a package kept after its download went, or a
    /// download whose package holds the listener's place, playback times,
    /// bookmarks, settings, or transcript (`FeedItemPackage.holdsListenerState`).
    private func keepsListenerState(of itemID: FeedItem.ID, in feedID: UUID, _ context: FeedCommandContext) -> Bool {
        let rows = context.library.feedItemRows(of: feedID)
        if rows.kept[itemID] != nil {
            return true
        }
        guard let downloaded = rows.downloaded[itemID] else {
            guard let waiting = context.center.store.waitingState(of: itemID, in: feedID) else { return false }
            return waiting.position != nil || !waiting.bookmarks.isEmpty
        }
        return FeedItemPackage.holdsListenerState(downloaded, package: downloaded.tmbDirectory)
    }

    // MARK: Move to Library… (FR11, Branch D)

    /// Opens Move to Library…'s sheet for the books of `books` it can move,
    /// from an item's row or a Library window's selection: episodes and
    /// articles downloaded in their feeds
    /// (`LibraryViewModel.booksMovableToLibrary(_:)`). When none of them is
    /// one, VoiceOver hears why, and no sheet opens.
    func requestMoveToLibrary(_ books: [Book], in context: FeedCommandContext) {
        guard let request = MoveToLibraryRequest.forBooks(books, in: context.library) else {
            announce(FeedWording.nothingToMoveToLibrary, context.window)
            return
        }
        moveToLibrary = request
    }

    // MARK: Every Feed

    /// Refreshes every feed now, as Library > Refresh All Feeds asks, and
    /// says what came, from the window it was chosen in.
    /// - Returns: The refresh, which tests await.
    @discardableResult
    func refreshAll(in context: FeedCommandContext) -> Task<Void, Never> {
        // Weak at both closures: a strong capture in the Task would hold the
        // runner until the refresh ends.
        Task { [weak self] in
            await context.center.refreshAllSaying { [weak self] message in
                self?.announce(message, context.window)
            }
        }
    }

    // MARK: Confirmations

    /// Does what `confirmation` asked about, once the listener confirmed it,
    /// VoiceOver hearing what it did once the question's alert has closed
    /// (REV13 item 1).
    func confirm(_ confirmation: FeedConfirmation, in context: FeedCommandContext) {
        switch confirmation.kind {
        case let .deleteItem(feedID, itemID, title):
            whenReadyForRemoval(of: itemID, in: feedID, agreed: confirmation.terms, deletingItem: true, context) { [self] in
                do {
                    try context.center.deleteItem(itemID, of: feedID)
                    // An item moved into the library keeps its book there (FR11,
                    // branch D), and its state says so after the deletion too.
                    let inLibrary = context.center.store.record(of: feedID)?.item(itemID)?.state.libraryBookID != nil
                    say(FeedWording.itemDeleted(title: title, isInLibrary: inLibrary), afterAlert: true, in: context)
                } catch {
                    refuse(error)
                }
            }
        case let .deleteDownload(feedID, itemID):
            deleteDownload(itemID, of: feedID, agreed: confirmation.terms, afterAlert: true, in: context)
        case let .unsubscribe(feedID, keptItemIDs):
            unsubscribe(feedID, deletingKeptOf: keptItemIDs, in: context)
        case .deleteFeed(let feedID):
            deleteFeed(feedID, agreed: confirmation.terms, in: context)
        }
    }

    /// Says `message` from the command's window: once the alert or sheet
    /// the command was confirmed in has closed, when `afterAlert`
    /// (`VoiceOverAnnouncer.afterSheetCloses(_:)`), so the alert's closing,
    /// which moves VoiceOver back to the window, never cuts it off, as
    /// REV11 F6 fixed for the library's Remove (REV13 item 1); otherwise at
    /// once.
    private func say(_ message: String, afterAlert: Bool, in context: FeedCommandContext) {
        guard afterAlert else {
            announce(message, context.window)
            return
        }
        VoiceOverAnnouncer.afterSheetCloses { [weak self] in
            self?.announceResult(message, from: context.window)
        }
    }

    /// Shows why a deletion was refused, in the engine's words for a
    /// download in use (`FeedDownloadInUseError`, naming it), in the cloud
    /// storage's for a book it refused, and in the file system's otherwise
    /// (`refuse(message:)`).
    private func refuse(_ error: Error) {
        refuse(message: Self.refusal(for: error))
    }

    /// The words of a refused deletion's alert for `error`: a download in
    /// use named by its title, as "“Ep. 368” is being transcribed, and
    /// deleting its download now would lose the transcript. Wait until the
    /// transcription ends, or cancel it, then try again."
    nonisolated static func refusal(for error: Error) -> String {
        if let inUse = error as? FeedDownloadInUseError {
            return inUse.sentence
        }
        return (error as? BookCloudError)?.explanation(in: nil) ?? error.localizedDescription
    }

    /// Shows `message`, why a deletion was refused, in an alert, which
    /// VoiceOver reads as it appears, as it reads the app's other alerts:
    /// the library's error alert, the transcription notices, the reader's
    /// error alert, and the feed arrivals alert. Nothing announces the same
    /// words besides, which VoiceOver could read twice, or cut off as the
    /// alert takes its focus (REV14 feeds 6).
    private func refuse(message: String) {
        notice = FeedNotice(title: FeedWording.deleteRefusedTitle, message: message)
    }
}
