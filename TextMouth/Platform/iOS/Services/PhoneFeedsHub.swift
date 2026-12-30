import Combine
import Foundation
import UIKit
import TextMouthBase
import TextMouthFeeds

/// What the iPhone's screens share of the feed reader (FR53, phase F1): the
/// one presenter whose sheets and alerts the root shows
/// (`PhoneFeedPresentations`), and the way a Library row's command, or the
/// Add to Library sheet's Add Feed…, reaches the Mac's own command runner.
///
/// The Mac gives each Library window a `LibraryFeedsPresenter`; the phone has
/// one window, so one presenter serves every Library screen stacked in it. It
/// is shared code: this only decides where its announcements go (the phone's
/// announcer, queued after VoiceOver's own speech) and finds what a row's
/// command acts on. The commands themselves, their words, and their
/// confirmations are the Mac's (`FeedCommandRunner`).
@MainActor
final class PhoneFeedsHub {
    /// The app's one hub.
    static let shared = PhoneFeedsHub()

    /// Shared by Settings and delivery. Hosted tests never contact iOS.
    let notifier: any FeedNotifying

    /// The sheets and alerts the root shows, and the runner of every command.
    let presenter: LibraryFeedsPresenter

    /// The folder Add Feed… was chosen to put the feed's folder in, kept
    /// while the Add to Library sheet it was chosen in closes, since a sheet
    /// the choice opens would be refused while that one is still closing (as
    /// on the Mac, `AddToLibraryModel`). Nil when none was chosen.
    private var requestedAddFeedParent: String?

    /// The items the listener opened from a row, whose downloads open them when they end, so their ending is the reader
    /// opening and says itself (`PhoneFeedAnnouncements`).
    private var opening: Set<PhoneFeedAnnouncements.ItemKey> = []
    /// Hears the engine's announcements, once `listen(to:)` has been called.
    private var eventSubscription: AnyCancellable?

    /// Each closing of Move to Library…'s sheet (FR53, phase F4), once it has gone: true when it moved what it was
    /// asked to, false when it was cancelled.
    let moveToLibrarySheetClosings = PassthroughSubject<Bool, Never>()
    /// Each closing of Feed Settings' sheet, once it has gone, which the root reports from the sheet's `onDismiss`: VoiceOver's
    /// focus can then go back to the row or the Feed Settings button that opened it, on the Library screen that did.
    let feedInfoClosings = PassthroughSubject<Void, Never>()
    /// What the Move to Library… sheet now open, or closing, did, kept to say once it has closed; none while it has
    /// moved nothing.
    private let afterMoveToLibrary = AnnouncementAfterSheet()

    /// A hub whose presenter says what it does through the phone's announcer.
    init(presenter: LibraryFeedsPresenter = LibraryFeedsPresenter(), notifier: any FeedNotifying = FeedArrivals.appNotifier()) {
        self.presenter = presenter
        self.notifier = notifier
        // The phone has one window, so the Mac's "from the window it was chosen in" is nothing: what a command says is
        // queued after VoiceOver's own speech about the change, as the Library's other announcements are.
        presenter.announce = { message, _ in PhoneAnnouncer.say(message) }
        presenter.resultAfterClosing = { PhoneAnnouncer.sayResult($0, isCurrent: $1) }
    }

    // MARK: - Automatic refreshes and downloads

    /// Background delivery must finish before the system suspends us.
    private(set) var posting: Task<Void, Never>?
    private var deliveryGeneration = UUID()

    /// Expiration covers earlier posts in the chain too, even when
    /// permission or the persistence queue ignores cancellation.
    func cancelPendingNotifications() {
        deliveryGeneration = UUID()
        posting?.cancel()
    }

    private var handled = Set<PhoneFeedAnnouncements.ItemKey>()
    private var waiting = [UUID: FeedRefreshReport]()
    private var audioSubscription: AnyCancellable?

    /// Tests supply the state of the phone without touching audio or UIKit.
    var inBackground: @MainActor () -> Bool = { PhoneBackgroundWork.isInBackground }
    var isBusy: @MainActor () -> Bool = { false }
    var audioIsBusy: @MainActor () -> Bool = { false }

    private var focusChanges: AnyCancellable?
    private var fingersDown = false
    private var quietAfter: ContinuousClock.Instant?
    private var quietWait: Task<Void, Never>?

    /// A finger held on a row is still exploring it. A swipe, key or
    /// VoiceOver focus change starts a fresh pause for the label and hint.
    func listenerMoved(fingersDown: Bool? = nil) {
        VoiceOverAnnouncer.results.listenerMoved()
        if let fingersDown { self.fingersDown = fingersDown }
        quietAfter = ContinuousClock.now.advanced(by: .seconds(3))
    }

    /// Keep one wakeup even through a long series of swipes. Only the
    /// app's clock is checked. No accessibility service is queried.
    private func waitForListener(in library: LibraryViewModel) -> Bool {
        if library.importResults.waitForResults({ [weak self, weak library] in
            guard let self, let library else { return }
            self.listenerMoved()
            self.offerAlert(in: library)
        }) { return true }
        guard let quietAfter, fingersDown || quietAfter > .now else { return false }
        if quietWait == nil {
            quietWait = Task { [weak self, weak library] in
                let deadline = max(quietAfter, ContinuousClock.now.advanced(by: .seconds(1)))
                try? await Task.sleep(until: deadline, clock: .continuous)
                self?.quietWait = nil
                if let library { self?.offerAlert(in: library) }
            }
        }
        return true
    }

    /// Install before launch returns, even if iOS never connects a scene.
    func install(on model: PhoneAppModel) {
        // The system's delegate is weak. The hub owns the notifier for
        // the whole process. Installing it never asks for permission.
        (notifier as? SystemFeedNotifier)?.installPresenter()
        // No focus is placed here. Listen only for a change of element.
        focusChanges = NotificationCenter.default.publisher(for: UIAccessibility.elementFocusedNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.listenerMoved() }
        model.lifeCycle.onDidBecomeActive { [weak self] in self?.listenerMoved(fingersDown: false) }
        listenerMoved()
        let audio = PhoneAudioSession.shared
        audioIsBusy = { VoiceOverAnnouncer.audioIsBusy }
        isBusy = { [weak model] in
            guard let model else { return true }
            return PhoneRoute.showsReader(model.path) || VoiceOverAnnouncer.audioIsBusy
        }
        // Wait for sync already under way, particularly the launch exchange,
        // before deciding which items a discretionary check found first.
        model.library.feeds.beforeAutomaticRefresh = { [weak self, weak model] origin in
            guard let self, let settings = model?.library.feeds.settings,
                  settings.refreshAlert || settings.notifications else { return true }
            return await PhoneFeedRefresh.mayCheck(inBackground: inBackground) {
                await SyncCenter.shared.beforeFeedCheck(origin)
            }
        }
        listen(to: model.library)
        let session = model.session
        // Do not poll the system, or wake at every checkpoint in the book.
        audioSubscription = Publishers.CombineLatest4(
            model.$path.map { PhoneRoute.showsReader($0) },
            session.$snapshot.map { $0?.isHeard == true },
            session.$listeningSnapshot.map { $0?.isHeard == true },
            audio.$recordingHolds.map { $0 > 0 }
        )
        // A tap may leave a paused reader. Observe the audio stopping
        // even when the reader is still visible.
        .map { (reader: $0, audio: $1 || $2 || $3) }
        .removeDuplicates(by: { $0 == $1 })
        .filter { !$0.audio }
        .receive(on: DispatchQueue.main)
        .sink { [weak self, weak model] _ in
            guard let self, let model, self.openWhenReady != nil || !self.waiting.isEmpty else { return }
            VoiceOverAnnouncer.afterSheetCloses { [weak self, weak model] in
                if let model { self?.offerAlert(in: model.library) }
            }
        }
    }

    // MARK: - Opening a notification

    private var lastRequestID: String?
    private var waitingForRecords: AnyCancellable?
    private var openWhenReady: (@MainActor () -> Void)?

    /// Launch reopening must not cover a feed the listener just chose.
    var hasOpenedNotification: Bool { lastRequestID != nil }

    /// A cold tap can reach both delegates. Show the folder once, as the
    /// destination for several and the way back from a single item's Open.
    func open(_ target: PhoneFeedAnnouncements.Destination, requestID: String, in model: PhoneAppModel) {
        open(target, requestID: requestID, in: model.library) { [weak model] path in
            model?.path = [.folder(path: path)]
        }
    }

    /// A tap before the feed store has loaded waits for its publication.
    /// Resolve the folder by ID so moves since posting are respected.
    func open(
        _ target: PhoneFeedAnnouncements.Destination, requestID: String, in library: LibraryViewModel,
        showFolder: @escaping @MainActor (String) -> Void
    ) {
        guard lastRequestID != requestID else { return }
        lastRequestID = requestID
        openWhenReady = { [weak self, weak library] in
            guard let self, let library,
                  let record = library.feeds.store.record(of: target.feedID),
                  let path = library.feedFolderPath(forFolderID: record.feed.folderID) else { return }
            showFolder(path)
            // A stale tap still has a useful folder, but must not play a
            // finished episode or fetch an item moved into the library.
            if record.feed.isSubscribed, let item = target.item(in: record),
               let row = record.item(item), library.feeds.isNew(row, of: record.feed) {
                self.perform(.open, feedID: target.feedID, itemID: item, in: library)
            }
        }
        waitingForRecords = library.feeds.store.$hasLoaded
            .first(where: { $0 })
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak library] _ in
                if let library { self?.offerAlert(in: library) }
            }
    }

    /// Register once. The engine sends on the main actor. Take refreshes
    /// synchronously so the background task can await the post, and leave
    /// download announcements on their usual next turn.
    func listen(to library: LibraryViewModel) {
        guard eventSubscription == nil else { return }
        let center = library.feeds
        eventSubscription = center.events.sink { [weak self, weak library, weak center] event in
            if case .refreshedAll(let summary) = event {
                if let library { self?.receive(summary, in: library) }
            } else {
                DispatchQueue.main.async { [weak self, weak center] in
                    if let center { self?.heard(event, in: center) }
                }
            }
        }
    }

    /// Foreground checks use the library's turn. Background checks send
    /// one silent notification, without ever asking for authorization.
    private func receive(_ summary: FeedRefreshSummary, in library: LibraryViewModel) {
        let center = library.feeds
        let settings = center.settings
        guard settings.refreshAlert || settings.notifications,
              let fresh = PhoneFeedAnnouncements.take(summary, handled: &handled) else { return }
        if inBackground() {
            guard settings.notifications else { return }
            let previous = posting
            let generation = deliveryGeneration
            posting = Task { [weak self, notifier] in
                await previous?.value
                guard self?.deliveryGeneration == generation, await notifier.authorization() == .allowed else { return }
                // Never post a receipt that would be lost on relaunch.
                // Flush reports failed writes before it returns.
                await center.store.flush()
                guard self?.deliveryGeneration == generation, center.settings.notifications else { return }
                var saved = fresh
                saved.reports.removeAll { center.store.unsavedFeedIDs.contains($0.feedID) }
                let arrivals = Self.arrivals(saved, in: center)
                guard let note = PhoneFeedAnnouncements.notification(for: arrivals, at: center.environment.now()) else { return }
                await notifier.post(note)
            }
        } else if settings.refreshAlert {
            for report in fresh.reports {
                var merged = report
                if let older = waiting[report.feedID] {
                    merged.outcome = .updated(newItemIDs: report.newItemIDs + older.newItemIDs)
                }
                waiting[report.feedID] = merged
            }
            offerAlert(in: library)
        }
    }

    /// Never announce a row played, opened, moved or removed while waiting.
    private static func arrivals(_ summary: FeedRefreshSummary, in center: FeedCenter) -> [FeedArrival] {
        FeedArrival.arrivals(in: summary, center: center) { feed, item in
            feed.isSubscribed && item.deletedDate == nil && center.isNew(item, of: feed)
        }
    }

    /// Recheck the audio at the front of the queue too. Starting a book
    /// while a password sheet is open leaves the news for the next pause.
    func offerAlert(in library: LibraryViewModel) {
        let tapped = openWhenReady != nil && library.feeds.store.hasLoaded && !audioIsBusy()
        guard tapped || (!waiting.isEmpty && !isBusy()) else { return }
        library.requestFeedTurn { [weak self, weak library] in
            guard let self, let library else { return }
            // A deliberate Open wins over automatic news, but shares the
            // same safe turn after imports and sheets have closed.
            if let open = self.openWhenReady, library.feeds.store.hasLoaded {
                guard !self.audioIsBusy() else { return }
                self.openWhenReady = nil
                open()
                if !self.waiting.isEmpty {
                    VoiceOverAnnouncer.afterSheetCloses { [weak self, weak library] in
                        if let library { self?.offerAlert(in: library) }
                    }
                }
                return
            }
            guard !self.isBusy(), !self.waiting.isEmpty, !self.waitForListener(in: library) else { return }
            let reports = self.waiting.values.sortedStably { $0.feedTitle.localizedStandardCompare($1.feedTitle) == .orderedAscending }
            self.waiting.removeAll()
            guard library.feeds.settings.refreshAlert else { return }
            let arrivals = Self.arrivals(FeedRefreshSummary(origin: .scheduled, reports: reports), in: library.feeds)
            guard !arrivals.isEmpty else { return }
            let alert = FeedArrivalAlert(arrivals: arrivals)
            library.presentAlert(alert.message, title: alert.title)
        }
    }

    /// Says what `event` calls for (`PhoneFeedAnnouncements`), then forgets that the item it ends was being opened.
    func heard(_ event: FeedEvent, in center: FeedCenter) {
        let words = PhoneFeedAnnouncements.words(
            for: event,
            in: center,
            opening: opening,
            isInBackground: inBackground(),
            isHeldOffCellular: isHeldOffCellular
        )
        if let words {
            PhoneAnnouncer.say(words)
        }
        switch event {
        case .downloadFinished(let feedID, let itemID, _), .downloadFailed(let feedID, let itemID, _), .downloadCancelled(let feedID, let itemID):
            opening.remove(PhoneFeedAnnouncements.ItemKey(feedID: feedID, itemID: itemID))
        case .subscribed, .refreshed, .refreshedAll, .downloadStarted, .itemPolicyApplied:
            break
        }
    }

    /// Whether an episode's download begun now can only wait (FR53, phase F3): the app downloads through the system's
    /// background session, this iPhone is on cellular data, and Settings' Download on cellular is off, so the system holds
    /// the download until Wi-Fi.
    private var isHeldOffCellular: Bool {
        FeedBackgroundTransfers.app != nil
            && !PhoneDefaults.downloadsFeedsOnCellular(in: TextMouthRuntime.current.preferences)
            && FeedNetwork.app.reachability.latestPath()?.usesCellular == true
    }

    // MARK: - Add Feed…

    /// Remembers that Add Feed… was chosen in the Add to Library sheet that
    /// puts books in the folder at `folderPath`, for `showRequestedAddFeed(in:)`
    /// to open once that sheet has closed.
    func requestAddFeed(parentPath folderPath: String) {
        requestedAddFeedParent = folderPath
    }

    /// Opens the Add Feed sheet if one was chosen, once the Add to Library
    /// sheet has closed: its feed's folder goes first in the folder the
    /// Library showed when it can hold one, else at the top.
    func showRequestedAddFeed(in library: LibraryViewModel) {
        guard let shown = requestedAddFeedParent else { return }
        requestedAddFeedParent = nil
        let feedFolders = LibraryFeedFolders.shared
        let parent = AddFeedPlaces.initialParent(shownPath: shown, in: library.library, feedFolders: feedFolders)
        // A turn later, so the sheet that has just closed has finished going.
        DispatchQueue.main.async { [presenter] in
            presenter.showAddFeed(center: library.feeds, parentPath: parent)
        }
    }

    // MARK: - A Row's Commands

    /// What a command works with: the engine, the library, and no window.
    func context(in library: LibraryViewModel) -> FeedCommandContext {
        FeedCommandContext(center: library.feeds, library: library, window: nil)
    }

    /// Runs the Mac's feed command `command` for the feed `feedID`, as its row offers it, saying what it did. Nothing
    /// happens once the feed is gone, or no longer offers the command (an unsubscribed feed's row offers Resubscribe).
    func perform(_ command: FeedCommand, feedID: UUID, in library: LibraryViewModel) {
        guard let action = PhoneFeedRows.feedAction(command, feedID: feedID, in: library.feeds) else { return }
        presenter.perform(action, in: context(in: library))
    }

    /// Runs the Mac's item command `command` for the item `itemID` of the feed `feedID`, from the item's row or its
    /// downloaded book's row, saying what it did; nothing once the item is gone.
    func perform(_ command: FeedItemCommand, feedID: UUID, itemID: FeedItem.ID, in library: LibraryViewModel) {
        guard let action = PhoneFeedRows.itemAction(command, feedID: feedID, itemID: itemID, in: library.feeds) else { return }
        // Open downloads an item that is not here and then opens it: the reader opening says that download's end.
        if command == .open, let item = library.feeds.store.record(of: feedID)?.item(itemID),
           library.feeds.state(of: item, in: feedID).linkedBookID == nil {
            opening.insert(PhoneFeedAnnouncements.ItemKey(feedID: feedID, itemID: itemID))
        }
        presenter.perform(action, in: context(in: library))
    }

    // MARK: - Feed Settings' Sheet

    /// Whether Feed Settings' sheet is open, or was opened by the command just run: a feed that has gone opens none, so there
    /// is no closing to wait for.
    var isShowingFeedInfo: Bool {
        presenter.feedInfo != nil
    }

    // MARK: - Move to Library…'s Sheet

    /// Each closing of the sheet when the reader's Book Actions opened it (FR101), whether it moved the book or was
    /// cancelled: VoiceOver's focus goes back to Book Actions. `moveToLibrarySheetClosings` tells the Library's screens of
    /// every other closing.
    let readerMoveClosings = PassthroughSubject<Void, Never>()
    /// Whether the reader opened the sheet now open, or closing.
    private var readerOpenedTheMove = false

    /// Opens the sheet for `book`, the reader's, as the command of its row in the Library does. A book its feed no longer
    /// has downloaded, as when a rule deleted it while the menu was open, opens none, and VoiceOver hears why.
    func moveFromReader(_ book: Book, in library: LibraryViewModel) {
        presenter.requestMoveToLibrary([book], in: context(in: library))
        readerOpenedTheMove = isMovingToLibrary
    }

    /// Whether Move to Library…'s sheet is open, or was opened by the command just run: a row whose command opened none
    /// (nothing of it was left to move, which the runner says) has no sheet to wait for.
    var isMovingToLibrary: Bool {
        presenter.moveToLibrary != nil
    }

    /// Keeps `sentence`, what Move to Library…'s sheet did, as the sheet starts to close after its move.
    func moveToLibrarySheetMoved(saying sentence: String) {
        afterMoveToLibrary.keep(sentence)
    }

    /// Once Move to Library…'s sheet has closed, which the root reports from the sheet's `onDismiss`:
    /// - tells the reader, when its Book Actions opened the sheet, or else the Library screens whether the sheet moved
    ///   anything, so the screen whose row asked sends VoiceOver's focus after the row (`PhoneFeedFocusRequest`): this
    ///   closing is the state that focus waits on;
    /// - then says what the move did, a moment later and queued after VoiceOver's own speech (`PhoneAnnouncer`), so
    ///   the row focus lands on is read first and never cuts the sentence off. A cancelled sheet says nothing.
    func moveToLibrarySheetClosed() {
        if readerOpenedTheMove {
            readerOpenedTheMove = false
            readerMoveClosings.send()
        } else {
            moveToLibrarySheetClosings.send(afterMoveToLibrary.pending != nil)
        }
        afterMoveToLibrary.sheetDidClose { PhoneAnnouncer.sayResult($0) }
    }

    // MARK: - Every Feed

    /// Refreshes every feed of `library` now, because the person asked (FR53, phase F4): the Mac's own Refresh All Feeds,
    /// which says that it started and, once done, what came, each once and after VoiceOver's own speech, through the
    /// presenter's announcer. A refresh nobody asked for, at launch, on the interval, or in the background, never comes
    /// this way, and uses the arrival switches (`PhoneFeedAnnouncements`).
    /// - Returns: The refresh, which the row that asked for it awaits.
    @discardableResult
    func refreshAll(in library: LibraryViewModel) -> Task<Void, Never> {
        presenter.refreshAll(in: context(in: library))
    }
}
