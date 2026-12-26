import Foundation
import TextMouthBase
import TextMouthFeeds
import TextMouthParsers

// MARK: - Why a Download Failed (FR03)

/// Why an item's download failed (FR03), in sentences a listener reads,
/// kept with the item (`FeedItemState.failed`) until it is tried again.
enum FeedDownloadError: Error, Equatable, Sendable {
    /// The transfer failed.
    case transfer(FeedFetchError)
    /// The feed's folder is no longer in the library.
    case folderMissing
    /// The library's disk lacks room for the file, of this many bytes, and
    /// the space TextMouth keeps free.
    case notEnoughSpace(bytes: Int64)
    /// The file is of a kind TextMouth does not play, named by its MIME type
    /// or extension.
    case unsupportedFile(String)
    /// The import failed, for the reason given (`ImportFailure.reason`).
    case importFailed(String)

    /// The failure in English, for the debug log, which stays English
    /// whatever the interface language is.
    var logName: String {
        switch self {
        case .transfer(let error): return error.logName
        case .folderMissing: return "the feed's folder is no longer in the library" // l10n: no (debug log text)
        case .notEnoughSpace(let bytes): return "no room for \(bytes) bytes" // l10n: no (debug log text)
        case .unsupportedFile(let kind): return "unsupported kind of file (\(kind))" // l10n: no (debug log text)
        case .importFailed(let reason): return reason
        }
    }

    /// The sentence the library shows and VoiceOver speaks about the item
    /// titled `title`, naming the device it runs on where it names one: "this
    /// iPhone" when `isPhone`, else "this Mac".
    func message(about title: String, isPhone: Bool = ThisDevice.isPhone) -> String {
        switch self {
        case .transfer(let error):
            return error.downloadMessage(about: title, isPhone: isPhone)
        case .folderMissing:
            // Translators: Why a feed's episode could not be downloaded: the feed's folder was removed from the library.
            return InterfaceText.line("feedDownloadError.message.folderMissing", "The folder for this feed is no longer in the library. Choose another folder for it.")
        case .notEnoughSpace(let bytes) where isPhone:
            let size = bytes.interfaceFileSize()
            // Translators: Why a feed's episode could not be downloaded on an iPhone: its storage is too full. %@ is the file's size with its unit, such as 61 MB.
            return InterfaceText.line("feedDownloadError.message.notEnoughSpacePhone", "There isn't room on this iPhone for this episode (\(size)).")
        case .notEnoughSpace(let bytes):
            let size = bytes.interfaceFileSize()
            // Translators: Why a feed's episode could not be downloaded: the disk is too full. %@ is the file's size with its unit, such as 61 MB.
            return InterfaceText.line("feedDownloadError.message.notEnoughSpace", "There isn't room on this Mac for this episode (\(size)).")
        case .unsupportedFile(let kind):
            // Translators: Why a feed's episode could not be downloaded: the file is of a kind TextMouth does not play. %@ is the file's type or extension, such as audio/x-flac.
            return InterfaceText.line("feedDownloadError.message.unsupportedFile", "TextMouth can't play this kind of file (\(kind)).")
        case .importFailed(let reason):
            return reason
        }
    }
}

// MARK: - Why a Download Waits (FR11)

/// Why a download the newest-N rule asked for waits rather than fails
/// (FR11): it is put off by itself and tried again by itself, its item
/// saying "Waiting to Download" and why (`FeedItemState.waiting`).
enum FeedDownloadWait: Equatable, Sendable {
    /// A network with data limits refused it, or this Mac was offline (REV11
    /// F4): it is asked for again once a refresh TextMouth makes by itself
    /// reaches a network without data limits.
    case network
    /// The library's disk lacks room for the file, of this many bytes, and
    /// the space TextMouth keeps free: the rule tries it again at its next
    /// pass, and never removes anything to make room.
    case room(bytes: Int64)

    /// The wait a failure of one of the rule's downloads is: a network with
    /// data limits, this Mac being offline, as at a first launch away from
    /// any network (REV11 F4), or too little room; nil for any other
    /// failure, which fails as a listener's download does.
    init?(_ failure: FeedDownloadError) {
        switch failure {
        case .transfer(.constrainedNetwork), .transfer(.offline):
            self = .network
        case .notEnoughSpace(let bytes):
            self = .room(bytes: bytes)
        default:
            return nil
        }
    }

    /// The reason in English, for the debug log, which stays English
    /// whatever the interface language is.
    var logName: String {
        switch self {
        case .network: return "it downloads once this Mac is on a network without data limits" // l10n: no (debug log text)
        case .room(let bytes): return "it needs room for \(bytes) bytes on this Mac" // l10n: no (debug log text)
        }
    }

    /// Why, as the item's row says it after "Waiting to Download": "it
    /// downloads once this Mac is on a network without data limits", which
    /// covers a Mac offline as well as one on a network with data limits
    /// (REV13 item 4), or "it needs room for 61 MB on this Mac".
    var reason: String {
        reason(isPhone: ThisDevice.isPhone)
    }

    /// Why, as the item's row says it, naming the device it runs on: "this
    /// iPhone" when `isPhone`, else "this Mac".
    func reason(isPhone: Bool) -> String {
        switch self {
        case .network where isPhone:
            // Translators: Why a feed item's download waits on an iPhone, after the note "Waiting to Download" on its row. Lower case, without a full stop.
            return InterfaceText.line("feedDownloadWait.reason.networkPhone", "it downloads once this iPhone is on a network without data limits")
        case .room(let bytes) where isPhone:
            // Translators: Why a feed item's download waits on an iPhone, after the note "Waiting to Download" on its row: its storage lacks room. %@ is the size needed with its unit, such as 61 MB. Lower case, without a full stop.
            return InterfaceText.line("feedDownloadWait.reason.roomPhone", "it needs room for \(bytes.interfaceFileSize()) on this iPhone")
        case .network:
            // Translators: Why a feed item's download waits, after the note "Waiting to Download" on its row. Lower case, without a full stop.
            return InterfaceText.line("feedDownloadWait.reason.network", "it downloads once this Mac is on a network without data limits")
        case .room(let bytes):
            // Translators: Why a feed item's download waits, after the note "Waiting to Download" on its row: the disk lacks room. %@ is the size needed with its unit, such as 61 MB. Lower case, without a full stop.
            return InterfaceText.line("feedDownloadWait.reason.room", "it needs room for \(bytes.interfaceFileSize()) on this Mac")
        }
    }
}

// MARK: - Downloading Items

/// Downloads feed items one at a time, in the order asked, and publishes
/// each as a book in its feed's folder (FR03).
///
/// An episode's file comes through a `URLSessionDownloadTask`, its progress
/// counted in bytes, as a cloud download's is, against the length the
/// server gives, or the feed's estimate until it does, and told to the
/// downloads' progress alone (`progress`, FR10), which the Library windows'
/// feed downloads section observes; the item's state says only that it
/// downloads, from the moment it is asked for. A download that stops
/// partway keeps the resume data the server allows in this Mac's Feeds
/// folder in Caches, and the next download of the item goes on from
/// there. The finished file waits in this Mac's Feed Downloads
/// folder, then is imported (`FeedEpisodeImporter`) on a queue of its own,
/// as storage work, adding its book to the library on the main actor before
/// that work ends, as every import does, so a data-directory move never
/// falls between the two. An article's download is its book, written from
/// its text, or from its web page when the feed gives only a summary.
///
/// A failure is kept with its item, with its reason, until it is tried
/// again; cancelling forgets the download and any part of it, unless its
/// book is already being added to the library, which finishes. An item asked
/// for while it waits or downloads is not asked for twice, unless its
/// download is stopping, when it is asked for afresh; and opening an item
/// downloads it first and opens its book once it is in the library.
///
/// Quitting stops every download keeping its place (`stopForQuit()`, which
/// `FeedQuitHold` holds the quit for): the one under way keeps what it
/// downloaded as resume data, and the downloads asked for are listed in
/// this Mac's resume folder, so the next launch asks for them again
/// (`resumeDownloadsSavedAtQuit()`) and the one under way goes on from
/// where it stopped.
///
/// On the iPhone an episode's file comes through a transport instead
/// (`Environment.transfers`, FR53 phase F3): one background session of the
/// system's, which goes on while the app is suspended. The manager still
/// downloads and imports one item at a time, and tells the transport which
/// episodes wait behind it, so their files travel meanwhile
/// (`syncTransfers()`). The iPhone app never quits as the Mac's does, so the
/// downloads asked for are listed as they change (`listPlace()`), and a
/// transfer that outlived the app's last run is asked for again as the
/// engine starts (`adoptTransfers()`).
@MainActor
final class FeedDownloadManager {
    /// Who asked for a download (FR11): the listener, through Download or
    /// opening an item, or the newest-N rule, whose downloads are
    /// discretionary, waiting for a network without data limits. A finished
    /// download records it in its item (`FeedItem.downloadOrigin`).
    typealias Origin = FeedDownloadOrigin

    /// One download asked for.
    struct Request: Equatable, Sendable {
        let feedID: UUID
        let itemID: FeedItem.ID
        var origin: Origin
        var opensWhenDone: Bool

        /// Whether it is for the item `itemID` of the feed `feedID`, whoever
        /// asked for it: an item's ID is its feed's own, and says nothing
        /// without it.
        func matches(feedID: UUID, itemID: FeedItem.ID) -> Bool {
            self.feedID == feedID && self.itemID == itemID
        }
    }

    /// Where the manager keeps its files, and what it asks of the disk.
    struct Environment {
        /// The network.
        var network: FeedNetwork
        /// This Mac's folder for resume data.
        var resumeFolder: URL
        /// This Mac's folder for finished downloads waiting to be imported.
        var holdingFolder: URL
        /// The free bytes on the volume holding a location.
        var freeSpace: @Sendable (URL) -> Int64?
        /// The bytes a download leaves free on the library's disk.
        var reserve: Int64
        /// The boundary the imports run through as storage work.
        var boundary: StorageBoundary
        /// The time now.
        var now: @Sendable () -> Date
        /// Removes an item as the listener's own deletions do, to the Trash
        /// or for good as Removal Behavior says (`FeedEnvironment.removeItem`):
        /// how a package an import published is discarded when it holds what
        /// was kept for the listener, or its feed is being deleted
        /// (`commit(_:for:restoredKeptPackage:)`, REV14 feeds 2).
        var removeItem: @MainActor (URL) throws -> Void
        /// How an episode's file comes, when not through `network`'s own
        /// download session: the iPhone's background session (FR53, phase
        /// F3). Nil on the Mac, and in every test that names none.
        var transfers: (any FeedEpisodeTransport)?
    }

    /// The records.
    private let store: FeedStore
    /// Where files go, and the network.
    private let environment: Environment
    /// The library the books go into.
    private let library: () -> FeedLibraryHost?
    /// Told what happens.
    private let announce: (FeedEvent) -> Void
    /// The downloads waiting, in order.
    private(set) var queue: [Request] = []
    /// The download under way.
    private(set) var current: Request?
    /// The task running the download under way.
    private var currentTask: Task<Void, Never>?
    /// The transfer of the download under way, while its file arrives,
    /// which quitting stops keeping what it downloaded.
    private var currentTransfer: FeedTransferHandle?
    /// Whether TextMouth is quitting (`stopForQuit()`): no download starts,
    /// and none that stops forgets its place.
    private(set) var isStoppedForQuit = false
    /// The downloads asked for as the list of them was last written while
    /// the app runs (`listPlace()`), so it is written only when it changes.
    private var listedPlace: [SavedDownload] = []
    /// The newest-N rule's downloads a network with data limits put off, in
    /// the order they were, waiting for a refresh TextMouth makes by itself
    /// to reach a network without them (`retryPutOffDownloads()`).
    private(set) var putOff: [Request] = []
    /// The feeds being deleted (FR14, Delete Feed…, `closeFeed(_:)`): none
    /// of their items is asked for, and an import of one that ends meanwhile
    /// is discarded, so nothing of a feed comes back while its files go.
    private(set) var closedFeedIDs: Set<UUID> = []
    /// Called on the main actor as an import has finished, just before its
    /// book is listed, for a test to act at that moment, as Delete Episode
    /// can while an import runs; nil in the app.
    var beforeCommit: (@MainActor (Request) -> Void)?
    /// Called on the main actor as an episode's file has arrived, before
    /// its import begins, for a test to act at that moment, as a Cancel
    /// pressed then does; nil in the app.
    var afterTransfer: (@MainActor (Request) -> Void)?
    /// Runs imports in order, off the main thread.
    private let importQueue = DispatchQueue(label: "com.textmouth.feed-imports", qos: .userInitiated)
    /// How far the downloads have got, as the Library windows' feed
    /// downloads section shows it and VoiceOver hears it (FR10): told every
    /// change of the queue, each download's start, bytes, and end, and
    /// observed by that section alone.
    let progress: FeedDownloadProgress

    /// A manager downloading `store`'s items into `library`, telling
    /// `announce` what happens.
    init(
        store: FeedStore,
        environment: Environment,
        library: @escaping () -> FeedLibraryHost?,
        announce: @escaping (FeedEvent) -> Void
    ) {
        self.store = store
        self.environment = environment
        self.library = library
        self.announce = announce
        let now = environment.now
        progress = FeedDownloadProgress(now: { now() })
    }

    // MARK: Asking

    /// Downloads the item `itemID` of the feed `feedID`, after those already
    /// waiting; one the listener opens comes first, and opens once its book
    /// is in the library, and so does one the listener waits for to go on
    /// to (`startingNext`), which opens nothing, since the reader's wait
    /// hands over to the book itself. An item downloaded already, whose book
    /// is in the library, opens at once when asked. Asking again for an item
    /// that waits or downloads only adds what the new request adds, and the
    /// request keeps its place in the queue unless the new ask opens it or
    /// starts it next; asking again for one whose download is stopping,
    /// cancelled but not yet ended, asks for it afresh, as for an item not
    /// under way; asking for one a network with data limits put off takes
    /// the place of that request. Nothing is asked for while
    /// TextMouth quits, nor of a feed being deleted (FR14).
    func download(
        _ itemID: FeedItem.ID,
        of feedID: UUID,
        origin: Origin,
        opening: Bool = false,
        startingNext: Bool = false
    ) {
        guard !isStoppedForQuit, !closedFeedIDs.contains(feedID),
              let item = store.record(of: feedID)?.item(itemID), item.deletedDate == nil else { return }
        // However it goes, the downloads' progress hears the queue (FR10).
        defer { publishQueue() }
        putOff.removeAll { $0.matches(feedID: feedID, itemID: itemID) }
        if let bookID = item.state.bookID, library()?.feedBook(withID: bookID) != nil {
            if opening {
                library()?.openFeedBook(bookID)
            }
            return
        }
        // Asked for again while it runs, the download under way takes what
        // the new ask adds; but not one stopping, its task cancelled (by
        // Cancel Download or the feed downloads section's Cancel) and not yet
        // ended, which would lose the new ask as it ends: that ask is queued
        // afresh below, as for an item not under way, and the stopped
        // download, ending, leaves the item to it (`run(_:)`).
        if var running = current, running.matches(feedID: feedID, itemID: itemID), currentTask?.isCancelled != true {
            running.opensWhenDone = running.opensWhenDone || opening
            if origin == .listener {
                running.origin = .listener
            }
            current = running
            return
        }
        var request = Request(feedID: feedID, itemID: itemID, origin: origin, opensWhenDone: opening)
        // Opening an item, or going on to it, puts it ahead of the queue.
        let goesFirst = opening || startingNext
        var keptPlace: Int?
        if let waiting = queue.firstIndex(where: { $0.matches(feedID: feedID, itemID: itemID) }) {
            request.opensWhenDone = request.opensWhenDone || queue[waiting].opensWhenDone
            request.origin = origin == .listener ? .listener : queue[waiting].origin
            queue.remove(at: waiting)
            // Asked for again, it keeps its place with what the new ask
            // adds, so the listener who asks at every Play does not send it
            // to the back.
            keptPlace = goesFirst ? nil : waiting
        }
        if goesFirst {
            queue.insert(request, at: 0)
        } else if let keptPlace {
            queue.insert(request, at: keptPlace)
        } else {
            queue.append(request)
        }
        store.updateItem(itemID, of: feedID) { $0.state = .downloading }
        startNext()
    }

    /// What Cancel Download did to an item's download (`cancel(_:of:)`), for
    /// the words VoiceOver hears and for who the item is then.
    enum CancelOutcome: Equatable, Sendable {
        /// It stopped, whether under way, waiting to start, or put off, or
        /// there was none to stop.
        case stopped
        /// It finishes all the same: it is the download under way, and its
        /// book is already being added to the library, which an import never
        /// stops partway, as the feed downloads section's Cancel lets such a
        /// download finish (`cancelEveryDownload()`).
        case finishing
    }

    /// Stops the download of the item `itemID`, or takes it out of the
    /// queue, or out of the downloads put off, forgetting any part
    /// downloaded, the partial file its resume data names included (FR14);
    /// the item is not downloaded, nor waiting (FR11). The download under
    /// way whose book is already being added to the library comes too late
    /// to stop, an import never being stopped partway: it finishes, and
    /// nothing of it changes, as the feed downloads section's Cancel leaves
    /// it (`cancelTargets`).
    /// - Returns: Whether the download stopped, or finishes all the same.
    @discardableResult
    func cancel(_ itemID: FeedItem.ID, of feedID: UUID) -> CancelOutcome {
        if isAddingToLibrary, current?.matches(feedID: feedID, itemID: itemID) == true {
            return .finishing
        }
        defer { publishQueue() }
        putOff.removeAll { $0.matches(feedID: feedID, itemID: itemID) }
        if let waiting = queue.firstIndex(where: { $0.matches(feedID: feedID, itemID: itemID) }) {
            let request = queue.remove(at: waiting)
            store.updateItem(itemID, of: feedID) { $0.state = .notDownloaded }
            announceCancelled([request])
        } else if current?.matches(feedID: feedID, itemID: itemID) == true {
            // Announced where its task ends (`run(_:)`), unless its item is
            // asked for again before then.
            currentTask?.cancel()
        } else {
            // Put off by itself, for a network or for room: no longer.
            store.updateItem(itemID, of: feedID) { item in
                if item.state.waitingReason != nil {
                    item.state = .notDownloaded
                }
            }
        }
        discardResumeData(for: itemID, of: feedID)
        return .stopped
    }

    /// What the feed downloads section's Cancel stopped
    /// (`cancelEveryDownload()`, FR14), for the words VoiceOver hears and
    /// the newest-N rule's pause.
    struct Cancellation: Equatable, Sendable {
        /// One download Cancel stops: its feed, its item, and its title.
        struct Stopped: Equatable, Sendable {
            let feedID: UUID
            let itemID: FeedItem.ID
            let title: String
        }

        /// The downloads stopped, each once: the one under way, those
        /// waiting to start, and the rule's waiting for a network or for
        /// room.
        var stopped: [Stopped] = []
        /// The title of the download that finishes all the same, its book
        /// already being added to the library.
        var finishing: String?
        /// The feeds whose downloads stopped, and the feed of the download
        /// that finishes, whose end would otherwise ask the rule for more.
        var feedIDs: Set<UUID> = []
    }

    /// Stops every feed download, as the feed downloads section's Cancel
    /// does, a pause rather than a refusal (FR14): the download under way,
    /// those waiting to start, and the newest-N rule's downloads waiting for
    /// a network or for room, whoever asked for each. Each item stopped is
    /// not downloaded, and keeps who asked for it: Cancel no longer makes an
    /// item the listener's, so the rule downloads its newest again by
    /// itself, after its feed's next check (`FeedCenter.cancelEveryDownload()`
    /// holds the rule back until then), as the listener asked on October
    /// 10: "why won't TextMouth try downloading again on its own? that just
    /// sounds like silently unsubscribe kindof... any in progress downloads
    /// should probably be deleted too, like mp3 parts." So every partial
    /// download on this Mac goes too: all resume data, with the partial
    /// files it names (`FeedPartialDownloads`), and what waits in the
    /// holding folder to be imported. A download whose book is already
    /// being added to the library finishes, since an import is never stopped
    /// partway, its file in the holding folder with it. VoiceOver hears what
    /// stopped from the window (`FeedCenter.cancelEveryDownload()`), once
    /// its focus has moved (REV13 item 3).
    /// - Returns: What stopped.
    @discardableResult
    func cancelEveryDownload() -> Cancellation {
        guard !isStoppedForQuit else { return Cancellation() }
        let (underWay, finishing, stopping) = cancelTargets
        // Each request dropped from the queue is announced, below, once its
        // item is not downloaded; the put-off ones, the rule's, are not.
        let dropped = queue
        queue.removeAll()
        putOff.removeAll()
        if underWay != nil {
            // Its task ends as Cancel Download's does, its item not
            // downloaded (`run(_:)`).
            currentTask?.cancel()
        }
        // Each of its items stopped but the one under way, not downloaded
        // now, each still whoever's it was.
        for (feedID, entries) in Dictionary(grouping: stopping, by: \.feedID) {
            var itemIDs = Set(entries.map(\.itemID))
            if let underWay, underWay.feedID == feedID {
                itemIDs.remove(underWay.itemID)
            }
            markNotDownloaded(itemIDs, of: feedID)
        }
        announceCancelled(dropped)
        discardAllResumeData()
        if finishing == nil {
            removeFilesWaitingForImport()
        }
        let finishingTitle = finishing.flatMap { store.record(of: $0.feedID)?.item($0.itemID)?.title }
        DiagnosticLog.event(
            .feeds,
            "FEED_DOWNLOADS_CANCELLED: \(stopping.count) download(s) stopped\(finishingTitle == nil ? "" : ", one finishing"), "
                + "every partial download deleted; each feed's newest-N rule waits for its next check"
        )
        progress.cancel()
        publishQueue()
        let feedIDs = Set(stopping.map(\.feedID) + (finishing.map { [$0.feedID] } ?? []))
        return Cancellation(stopped: stopping, finishing: finishingTitle, feedIDs: feedIDs)
    }

    /// The downloads the feed downloads section's Cancel stops if pressed
    /// now (`cancelEveryDownload()`), each once, as its button's hint tells
    /// how they come back (REV14 feeds 5); none once TextMouth quits.
    var downloadsCancelWouldStop: [Cancellation.Stopped] {
        isStoppedForQuit ? [] : cancelTargets.stopping
    }

    /// What the feed downloads section's Cancel stops if pressed now, and
    /// the download it lets finish (`cancelEveryDownload()`): the download
    /// under way, unless its book is already being added, which finishes as
    /// it began, as an import is never stopped partway; those waiting to
    /// start; and the newest-N rule's waiting for a network or for room,
    /// the last only their items' states say. Each is stopped once, by its
    /// feed, item, and title; one whose item is gone is no download.
    private var cancelTargets: (underWay: Request?, finishing: Request?, stopping: [Cancellation.Stopped]) {
        let finishing = isAddingToLibrary ? current : nil
        let underWay = finishing == nil ? current : nil
        var asked = ((underWay.map { [$0] } ?? []) + queue + putOff).map { (feedID: $0.feedID, itemID: $0.itemID) }
        for record in store.records.values {
            for item in record.items where item.state.waitingReason != nil {
                asked.append((record.feed.id, item.id))
            }
        }
        var seen = Set<String>()
        let stopping = asked.compactMap { download -> Cancellation.Stopped? in
            guard seen.insert("\(download.feedID)\u{1F}\(download.itemID)").inserted,
                  let title = store.record(of: download.feedID)?.item(download.itemID)?.title else { return nil }
            return Cancellation.Stopped(feedID: download.feedID, itemID: download.itemID, title: title)
        }
        return (underWay, finishing, stopping)
    }

    /// Whether the book of the download under way is already being added to
    /// the library, as the downloads' progress says (FR10). An import is
    /// never stopped partway, so such a download finishes: Cancel Download
    /// (`cancel(_:of:)`) and the feed downloads section's Cancel
    /// (`cancelTargets`) both let it.
    private var isAddingToLibrary: Bool {
        progress.state.download?.isAddingToLibrary == true
    }

    /// Announces that each of `requests` was cancelled before it finished,
    /// so a reader waiting for its episode can say so (REV18a finding 6).
    /// Called once an item reads not downloaded, so a listener of the event
    /// finds a consistent record; never for the rule's put-off requests, a
    /// download stopped for quitting, one whose item was asked for again as
    /// it stopped, or one that fails or finishes.
    private func announceCancelled(_ requests: [Request]) {
        for request in requests {
            announce(.downloadCancelled(feedID: request.feedID, itemID: request.itemID))
        }
    }

    /// Marks the items `itemIDs` of the feed `feedID` not downloaded, as
    /// their downloads stop before they start, or stop waiting, with nothing
    /// left to come, in one change of the feed's record, so it is written
    /// once: by Cancel, by the newest-N rule taking its downloads back, and
    /// by Delete Feed… closing the feed.
    private func markNotDownloaded(_ itemIDs: Set<FeedItem.ID>, of feedID: UUID) {
        guard !itemIDs.isEmpty else { return }
        store.update(feedID) { record in
            for index in record.items.indices where itemIDs.contains(record.items[index].id) {
                record.items[index].state = .notDownloaded
            }
        }
    }

    /// Removes every file waiting in the holding folder to be imported, as
    /// Cancel does when no import is reading one (FR14): none of them is any
    /// download's any more.
    private func removeFilesWaitingForImport() {
        let folder = environment.holdingFolder
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// Whether the item `itemID` waits in the queue or downloads.
    func isDownloading(_ itemID: FeedItem.ID, of feedID: UUID) -> Bool {
        current?.matches(feedID: feedID, itemID: itemID) == true
            || queue.contains { $0.matches(feedID: feedID, itemID: itemID) }
    }

    /// Whether the item `itemID`'s download was put off by a network with
    /// data limits, waiting for a refresh to reach one without them (FR11).
    func isPutOff(_ itemID: FeedItem.ID, of feedID: UUID) -> Bool {
        putOff.contains { $0.matches(feedID: feedID, itemID: itemID) }
    }

    /// Stops every download of the feed `feedID` for good, as Delete Feed…
    /// does before the feed's files go (FR14, `FeedCenter.deleteFeed(_:)`):
    /// the one under way stops, those waiting to start and those a network
    /// with data limits put off go, and every part of the feed's downloads
    /// on this Mac goes with them (`FeedPartialDownloads`). None of its items
    /// is asked for again until `reopenFeed(_:)`, and a download whose book
    /// is already being added finishes its import, whose package is then
    /// discarded rather than listed (`commit(_:for:restoredKeptPackage:)`),
    /// as the listener's own deletions go (REV14 feeds 2). Each item whose
    /// download went is not downloaded, as Cancel leaves the items it stops,
    /// so a Delete Feed… that stops short leaves none saying "Downloading"
    /// or "Waiting to Download" of a download no longer coming (REV14 feeds
    /// 4); the one under way says so as its task ends (`run(_:)`).
    func closeFeed(_ feedID: UUID) {
        closedFeedIDs.insert(feedID)
        defer { publishQueue() }
        let dropped = Set((queue + putOff).filter { $0.feedID == feedID }.map(\.itemID))
        // Those waiting to start are announced; the put-off ones, the rule's, are not.
        let cancelled = queue.filter { $0.feedID == feedID }
        queue.removeAll { $0.feedID == feedID }
        putOff.removeAll { $0.feedID == feedID }
        markNotDownloaded(dropped, of: feedID)
        announceCancelled(cancelled)
        if current?.feedID == feedID {
            currentTask?.cancel()
        }
        // Each resume data file's name begins with its feed's ID.
        discardAllResumeData(prefix: feedID.uuidString + "-")
    }

    /// Lets the items of the feed `feedID` be asked for again, once Delete
    /// Feed… has deleted the feed, or stopped short of it, leaving the feed
    /// as it was (FR14).
    func reopenFeed(_ feedID: UUID) {
        closedFeedIDs.remove(feedID)
    }

    /// Whether the feed `feedID` is being deleted (FR14), so none of its
    /// items is asked for, and the engine's own rules leave it alone.
    func isClosed(_ feedID: UUID) -> Bool {
        closedFeedIDs.contains(feedID)
    }

    /// Takes back the newest-N rule's downloads of the feed `feedID` not yet
    /// under way whose items `shouldWithdraw` names (FR11): those waiting in
    /// the queue, those a network with data limits put off, those waiting
    /// for room, and those that failed (REV11 F4), so no row says "Download
    /// Failed" of a download nobody asked for once its item no longer
    /// counts. Each item is not downloaded, and stays the rule's, to be
    /// asked for again should it count again; the download under way runs
    /// on, and the listener's downloads, failed or not, are never taken
    /// back.
    /// - Returns: The items taken back.
    @discardableResult
    func withdrawRuleDownloads(of feedID: UUID, where shouldWithdraw: (FeedItem.ID) -> Bool) -> [FeedItem.ID] {
        /// Whether `request` is one of the rule's for the feed that goes.
        func goes(_ request: Request) -> Bool {
            request.feedID == feedID && request.origin == .window && shouldWithdraw(request.itemID)
        }
        var withdrawn = (queue + putOff).filter(goes).map(\.itemID)
        queue.removeAll(where: goes)
        putOff.removeAll(where: goes)
        // A wait for room holds no request, and neither does the rule's
        // failed download: their items alone say so.
        let settled = store.record(of: feedID)?.items.filter { item in
            (item.state.waitingReason != nil || item.hasRulesFailedDownload)
                && !withdrawn.contains(item.id) && shouldWithdraw(item.id)
        }.map(\.id) ?? []
        withdrawn += settled
        guard !withdrawn.isEmpty else { return [] }
        markNotDownloaded(Set(withdrawn), of: feedID)
        publishQueue()
        DiagnosticLog.trace(.feeds, "the newest-N rule took back \(withdrawn.count) download(s) no longer wanted")
        return withdrawn
    }

    /// Asks again for the newest-N rule's downloads a network with data
    /// limits put off that `shouldRetry` names, every one unless it names
    /// fewer, in their order, as a refresh TextMouth made by itself, which
    /// such a network refuses too, has just reached the network: it has no
    /// data limits now. One refused again is put off again; one not named
    /// stays put off, for the rule's next pass to take back (REV11 F3).
    func retryPutOffDownloads(where shouldRetry: (Request) -> Bool = { _ in true }) {
        let waiting = putOff.filter(shouldRetry)
        putOff.removeAll { waiting.contains($0) }
        for request in waiting {
            download(request.itemID, of: request.feedID, origin: .window)
        }
        // An item gone meanwhile was asked for nothing: it waits no more.
        publishQueue()
    }

    // MARK: Running

    /// Starts the next download when none is under way, unless TextMouth
    /// quits; the downloads' progress hears it begin, and how it ended
    /// before the one after it begins (FR10).
    private func startNext() {
        // Whether or not one starts: a download that just ended is wanted
        // no more, and the next one's file may already be on its way.
        defer { placeChanged() }
        guard !isStoppedForQuit, current == nil, !queue.isEmpty else { return }
        let request = queue.removeFirst()
        current = request
        beginProgress(of: request)
        currentTask = Task {
            let ending = await run(request)
            current = nil
            currentTask = nil
            // Once TextMouth quits, the progress it cleared stays clear, so
            // the section never shows again while the quit waits (feed
            // review item 21).
            if !isStoppedForQuit {
                progress.end(ending, queued: queuedSizes, waits: waitingApart())
            }
            startNext()
        }
    }

    /// Runs the download `request`, to its book or its failure, and returns
    /// how it ended, for the downloads' progress (FR10).
    private func run(_ request: Request) async -> FeedDownloadEnding {
        guard let record = store.record(of: request.feedID), let item = record.item(request.itemID),
              item.deletedDate == nil else { return .stopped }
        let feed = record.feed
        DiagnosticLog.event(.feeds, "FEED_DOWNLOAD_STARTED: \(item.title) (\(feed.title))")
        announce(.downloadStarted(feedID: request.feedID, itemID: request.itemID))
        do {
            // A download goes to its feed's own folder (FR11); the feed's
            // library folder is where it is listed, so a feed whose folder is
            // gone downloads nothing, as before.
            guard library()?.feedFolderPath(forFolderID: feed.folderID) != nil else {
                throw FeedDownloadError.folderMissing
            }
            // An item whose earlier download's file went while its package
            // was kept, with the listener's place, is downloaded again as the
            // same book, in the same package (FR11, branch A2).
            let kept = library()?.feedItemRows(of: feed.id).kept[item.id]
            let book: Book
            if let enclosure = item.enclosure, enclosure.isPlayable {
                book = try await downloadEpisode(item, enclosure: enclosure, of: feed, request: request, restoring: kept)
            } else {
                book = try await downloadArticle(item, of: feed, request: request, restoring: kept)
            }
            DiagnosticLog.event(.feeds, "FEED_DOWNLOAD_FINISHED: \(item.title) (\(feed.title))")
            announce(.downloadFinished(feedID: request.feedID, itemID: request.itemID, bookID: book.id))
            if current?.opensWhenDone == true {
                library()?.openFeedBook(book.id)
            }
            return .downloaded
        } catch {
            if isStoppedForQuit {
                // Quitting stopped it: it keeps its place, which
                // `stopForQuit()` saves, and its item stays as it was.
                DiagnosticLog.trace(.feeds, "a download under way stopped for quitting, keeping its place")
                return .stopped
            }
            if queue.contains(where: { $0.matches(feedID: request.feedID, itemID: request.itemID) }) {
                // Asked for again while it stopped, its task cancelled
                // (`download(_:of:origin:opening:startingNext:)`): the new
                // request waits in the queue and speaks for itself, so this
                // one, however it ended, cancelled or else, leaves the item
                // as it is, downloading, neither failed, waiting, nor put
                // off, and says nothing.
                DiagnosticLog.trace(.feeds, "a stopped download's item was asked for again; the new request waits in the queue")
                return .stopped
            }
            let failure = Self.downloadError(error)
            if failure == .transfer(.cancelled) {
                store.updateItem(request.itemID, of: request.feedID) { $0.state = .notDownloaded }
                DiagnosticLog.event(.feeds, "FEED_DOWNLOAD_CANCELLED: \(item.title) (\(feed.title))")
                announceCancelled([request])
                return .stopped
            }
            // As it stands now: the listener may have asked for it meanwhile.
            let asked = latest(request)
            if asked.origin == .window, let wait = FeedDownloadWait(failure) {
                // The rule's download waits, rather than fails (FR11): for a
                // network without data limits, asked for again once a
                // refresh reaches one; for room, tried again at the rule's
                // next pass. Nothing is announced: nobody asked to hear it.
                if wait == .network, !isPutOff(request.itemID, of: request.feedID) {
                    putOff.append(asked)
                }
                store.updateItem(request.itemID, of: request.feedID) { $0.state = .waiting(wait.reason) }
                DiagnosticLog.event(.feeds, "FEED_DOWNLOAD_WAITING: \(item.title) (\(feed.title)): \(wait.logName)")
                return .waiting
            }
            let message = failure.message(about: item.title)
            store.updateItem(request.itemID, of: request.feedID) { item in
                item.state = .failed(message)
                // A download the listener asked for stays the listener's to
                // try again, never the newest-N rule's (FR11); the rule's
                // failure is the rule's, which a pass takes back once the
                // item no longer counts (REV11 F4).
                item.downloadOrigin = FeedDownloadOrigin.after(asked.origin, given: item.downloadOrigin)
            }
            DiagnosticLog.event(.feeds, "FEED_DOWNLOAD_FAILED: \(item.title) (\(feed.title)): \(failure.logName)")
            announce(.downloadFailed(feedID: request.feedID, itemID: request.itemID, reason: message))
            return .failed
        }
    }

    /// Downloads an episode's file and imports it as an audiobook: as the
    /// book `kept` was, when the item's package was kept after an earlier
    /// download's file went. The transcript and chapters its feed links
    /// beside it come with it (FMT25, `FeedEpisodeExtras`), once its file has
    /// arrived: the chapters go into its package before it is read, and the
    /// transcript becomes the book's once it is listed. Neither can fail the
    /// download. They are fetched while it is still the download under way,
    /// so its progress still shows it, and Cancel Download stops them as it
    /// stops the file; a quit meanwhile starts the episode over at the next
    /// launch, as a quit during its import does.
    private func downloadEpisode(
        _ item: FeedItem,
        enclosure: FeedEnclosure,
        of feed: Feed,
        request: Request,
        restoring kept: Book?
    ) async throws -> Book {
        // A file no type or extension names as one TextMouth plays is never
        // fetched; the server's own type may still decide once it answers.
        guard FeedEpisodeImporter.fileExtension(responseMIMEType: nil, enclosure: enclosure) != nil else {
            throw FeedDownloadError.unsupportedFile(enclosure.mimeType ?? enclosure.url.pathExtension)
        }
        if let length = enclosure.length, let free = environment.freeSpace(TextMouthPaths.libraryDir),
           free - length < environment.reserve {
            throw FeedDownloadError.notEnoughSpace(bytes: length)
        }
        let resumeFile = resumeDataFile(for: request.itemID, of: request.feedID)
        let resumeData = try? Data(contentsOf: resumeFile)
        let holding = environment.holdingFolder.appendingPathComponent("\(UUID().uuidString).download")
        let estimate = enclosure.length
        let transfer = FeedTransferHandle()
        currentTransfer = transfer
        defer { currentTransfer = nil }
        /// Tells the downloads' progress the bytes written and expected.
        let report: @Sendable (Int64, Int64) -> Void = { written, expected in
            // On the main queue, in the order the bytes arrived.
            DispatchQueue.main.async {
                self.downloaded(written, of: expected, estimate: estimate, for: request)
            }
        }
        let ticket = Self.ticket(for: request, at: enclosure.url)
        // However this download ends, the transport hears that its file,
        // if one arrived, is no longer being imported.
        defer { environment.transfers?.settled(ticket.key) }
        let downloaded: FeedDownloadedFile
        do {
            if let transfers = environment.transfers {
                // The iPhone's background session (FR53, phase F3): a
                // transfer of the item already under way, or its file
                // already arrived, is the one handed over.
                downloaded = try await transfers.download(ticket, resumingFrom: resumeData, to: holding, progress: report)
            } else {
                downloaded = try await environment.network.download(
                    enclosure.url,
                    resumingFrom: resumeData,
                    to: holding,
                    discretionary: request.origin == .window,
                    handle: transfer,
                    progress: report
                )
            }
        } catch let failure as FeedTransferFailure {
            if failure.error == .cancelled, isStoppedForQuit {
                // Quitting stopped it, and `stopForQuit()` keeps what it
                // downloaded in the resume file.
            } else if let data = failure.resumeData, failure.error != .cancelled {
                Self.saveResumeData(data, to: resumeFile)
            } else {
                // Stopped for good, or with nothing to go on from: no part
                // of it stays, the partial file the system kept for any
                // resume data included (FR14).
                if let data = failure.resumeData {
                    FeedPartialDownloads.discardPartialFile(namedIn: data)
                }
                FeedPartialDownloads.discard(resumeDataAt: resumeFile)
            }
            throw FeedDownloadError.transfer(failure.error)
        }
        try? FileManager.default.removeItem(at: resumeFile)
        defer { try? FileManager.default.removeItem(at: holding) }
        afterTransfer?(request)
        // Stopped as its file arrived, by Cancel Download or the downloads
        // section's Cancel: it stops here, before its book is imported, as
        // an article stops before its book is written (feed review item 15).
        try Task.checkCancellation()
        guard let fileExtension = FeedEpisodeImporter.fileExtension(responseMIMEType: downloaded.mimeType, enclosure: enclosure) else {
            throw FeedDownloadError.unsupportedFile(downloaded.mimeType ?? enclosure.mimeType ?? enclosure.url.pathExtension)
        }
        let fileName = FeedEpisodeImporter.fileName(title: item.title, fileExtension: fileExtension)
        let extras = await FeedEpisodeExtras.fetch(
            for: item,
            of: feed,
            network: environment.network,
            discretionary: request.origin == .window
        )
        // Stopped while they came, the download stops here, before its book
        // is imported, as it does when stopped as its file arrived.
        try Task.checkCancellation()
        guard !isStoppedForQuit else { throw FeedDownloadError.transfer(.cancelled) }
        let now = environment.now()
        let book = try await importAndCommit(request, restoringKeptPackage: FeedEpisodeImporter.restoresKeptPackage(kept)) {
            try FeedEpisodeImporter.importEpisode(
                holding,
                named: fileName,
                item: item,
                of: feed,
                dateAdded: now,
                restoring: kept,
                chapters: extras.chapters
            )
        }
        if let transcript = extras.transcript {
            await attachTranscript(transcript, to: book, item: item, of: feed)
        }
        return book
    }

    /// Makes `document`, the transcript fetched with the episode `item` of
    /// `feed`, the transcript of `book`, the book it just became, on the
    /// import queue, so it never interleaves with a rule's removal of the
    /// episode's files (`FeedEpisodeExtras.attach(_:to:)`). The library row
    /// then says the book is transcribed, and an open reader shows the text.
    /// A transcript that cannot be used leaves the book as it is, with one
    /// line in the debug log. It is done before the download ends, so a
    /// reader the download opens shows the text at once.
    private func attachTranscript(_ document: TimedTextDocument, to book: Book, item: FeedItem, of feed: Feed) async {
        let episode = "\(item.title) (\(feed.title))"
        let listed = library()?.feedBook(withID: book.id) ?? book
        let attached = await runBesideImports { Result { try FeedEpisodeExtras.attach(document, to: listed) } }
        switch attached {
        case .success(let attached):
            library()?.feedTranscriptAttached(bookID: book.id, text: attached.installation.text)
            let words = CountWording.phrase(attached.wordCount, singular: "word", plural: "words") // l10n: no (debug log text, which stays English)
            DiagnosticLog.event(.feeds, "FEED_TRANSCRIPT_ATTACHED: \(episode): \(document.format.name), \(words)")
        case .failure(let error):
            DiagnosticLog.event(.feeds, "FEED_TRANSCRIPT_NOT_ATTACHED: \(episode): \(FeedEpisodeExtras.logReason(of: error))")
        }
    }

    /// Writes an article's book and imports it as an HTML book: as the book
    /// `kept` was, when the item's package was kept after an earlier
    /// download's file went.
    private func downloadArticle(_ item: FeedItem, of feed: Feed, request: Request, restoring kept: Book?) async throws -> Book {
        let network = environment.network
        let discretionary = request.origin == .window
        let body = try await FeedEpisodeImporter.articleBody(for: item) { link in
            do {
                guard case .body(let page) = try await network.fetch(link, discretionary: discretionary) else { return nil }
                return page.text
            } catch let refusal as FeedFetchError where discretionary && Self.waitsForANetwork(refusal) {
                // The rule's article waits for a network without data
                // limits, as its episodes do, rather than be written for
                // good from its summary (feed review item 14).
                throw FeedDownloadError.transfer(refusal)
            } catch {
                // Any other failure leaves the item's own text to stand.
                return nil
            }
        }
        // Stopped meanwhile, by Cancel Download or the downloads section's
        // Cancel (FR10): it stops here, before its book is written. A page
        // whose fetch was stopped reads as none, and the article would
        // otherwise be written from its summary all the same.
        try Task.checkCancellation()
        let html = FeedEpisodeImporter.articleHTML(for: item, of: feed, body: body)
        let now = environment.now()
        return try await importAndCommit(request, restoringKeptPackage: FeedEpisodeImporter.restoresKeptPackage(kept)) {
            try FeedEpisodeImporter.importArticle(html: html, item: item, of: feed, dateAdded: now, restoring: kept)
        }
    }

    /// Runs `work` off the main thread on the queue imports run on, after
    /// every import asked for before it, and returns what it returns (FR11).
    /// The engine's own rules remove feed items' files here, so a download
    /// restoring an item into its kept package, which imports here too, never
    /// interleaves with the removal of a file from that package.
    func runBesideImports<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
        let queue = importQueue
        return await withCheckedContinuation { (continuation: CheckedContinuation<Value, Never>) in
            queue.async {
                continuation.resume(returning: work())
            }
        }
    }

    /// Runs `importBook` on the import queue as storage work and, before that
    /// work ends, adds its book to the library and marks the item downloaded
    /// on the main actor, as every import adds its book. The downloads'
    /// progress says the book is being added (FR10). What the import could
    /// not read of it is told once it is listed, without an alert, since
    /// downloads come in unasked (B186). `restoringKeptPackage`
    /// says whether the import restores the item's kept package, holding
    /// what was kept for the listener (`FeedEpisodeImporter.restoresKeptPackage(_:)`).
    private func importAndCommit(
        _ request: Request,
        restoringKeptPackage: Bool,
        _ importBook: @escaping @Sendable () throws -> ImportedBook
    ) async throws -> Book {
        progress.beginAddingToLibrary()
        let boundary = environment.boundary
        let queue = importQueue
        do {
            return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Book, Error>) in
                queue.async {
                    do {
                        let book = try boundary.perform(.importing) { _ -> Book in
                            let imported = try importBook()
                            let missing = imported.missingFromDownload
                            let listed = DispatchQueue.main.sync {
                                let listed = self.commit(imported.book, for: request, restoredKeptPackage: restoringKeptPackage)
                                if listed, let missing { self.library()?.tellOfImport(missing) }
                                return listed
                            }
                            // Its item was deleted while it imported: the
                            // download ends as if stopped.
                            guard listed else { throw FeedDownloadError.transfer(.cancelled) }
                            return imported.book
                        }
                        continuation.resume(returning: book)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } catch let error as FeedDownloadError {
            throw error
        } catch {
            throw FeedDownloadError.importFailed(ImportFailure.reason(for: error))
        }
    }

    /// Adds `book` to the library and marks the item of `request` downloaded
    /// as it, by whoever asked for it (FR11): the listener when the listener
    /// asked at any point, or made the item theirs meanwhile, as Cancel does
    /// (feed review item 15), otherwise the newest-N rule. Returns whether
    /// it did.
    ///
    /// An item gone from its record, or deleted, while its download imported
    /// (Delete Episode stops a transfer, but not an import once begun, which
    /// may be restoring the item's kept package meanwhile) gets no row: the
    /// package the import just published, in the kept package's place when
    /// it restored one (`restoredKeptPackage`), is discarded, so nothing of a
    /// deleted item comes back. So does an item of a feed being deleted
    /// (FR14). How it goes is `discardPackage(of:asTheListenersDeletion:because:)`'s.
    private func commit(_ book: Book, for request: Request, restoredKeptPackage: Bool) -> Bool {
        beforeCommit?(request)
        let feedIsClosed = closedFeedIDs.contains(request.feedID)
        guard !feedIsClosed, let item = store.record(of: request.feedID)?.item(request.itemID), item.deletedDate == nil else {
            discardPackage(
                of: book,
                asTheListenersDeletion: restoredKeptPackage || feedIsClosed,
                because: feedIsClosed ? "its feed is being deleted" : "its item was deleted while it imported" // l10n: no (debug log text, which stays English)
            )
            return false
        }
        library()?.addFeedBook(book)
        let origin = latest(request).origin
        store.updateItem(request.itemID, of: request.feedID) { item in
            item.state = .downloaded(bookID: book.id)
            item.downloadedDate = environment.now()
            item.downloadDeletedDate = nil
            item.downloadOrigin = FeedDownloadOrigin.after(origin, given: item.downloadOrigin)
        }
        return true
    }

    /// Discards the package an import published for an item that gets no
    /// row, because `reason`: only a package in its feed's own folder, as
    /// every download publishes one, and never anything else. One already
    /// gone, as with its item, counts as discarded, as every whole package
    /// removed does (`FeedItemPackage.removeWhole(_:in:remove:)`).
    ///
    /// With `asTheListenersDeletion` it goes as the listener's own deletions
    /// go, to the Trash or for good as Removal Behavior says
    /// (`Environment.removeItem`, REV14 feeds 2): a restore's package, which
    /// holds the place, bookmarks, and transcript kept for the item, moved
    /// in from its kept package, and every package of a feed Delete Feed…
    /// is deleting, whose question said where its deletions go. Otherwise
    /// it goes for good: a new download of an item deleted while it
    /// imported, which holds nothing of the listener's.
    private func discardPackage(of book: Book, asTheListenersDeletion: Bool, because reason: String) {
        do {
            if asTheListenersDeletion {
                try FeedItemPackage.removeWhole(book, in: TextMouthPaths.root, remove: environment.removeItem)
            } else {
                try FeedItemPackage.removeWhole(book, in: TextMouthPaths.root) { try FileManager.default.removeItem(at: $0) }
            }
        } catch {
            DiagnosticLog.event(.feeds, "FEED_DOWNLOAD_LEFT: \(book.title): \(reason), and its package could not be removed: \(error.localizedDescription)")
            return
        }
        let how = asTheListenersDeletion ? "as Removal Behavior says" : "for good" // l10n: no (debug log text, which stays English)
        DiagnosticLog.event(.feeds, "FEED_DOWNLOAD_DISCARDED: \(book.title): \(reason); its package removed \(how)")
    }

    /// `request` as it stands now: the download under way when it is the
    /// same item's, which asking again while it ran may have made the
    /// listener's, or one that opens when done; otherwise as it was asked.
    private func latest(_ request: Request) -> Request {
        guard let current, current.matches(feedID: request.feedID, itemID: request.itemID) else { return request }
        return current
    }

    /// Tells the downloads' progress how far the download `request` has
    /// got, at every report, which it keeps without publishing (FR10).
    /// Nothing of it goes into the item, whose state says only that it
    /// downloads: no report compares the feed's record (board #1410) or
    /// redraws a Library list (PERF12).
    private func downloaded(_ written: Int64, of expected: Int64, estimate: Int64?, for request: Request) {
        guard current == request || current?.itemID == request.itemID else { return }
        progress.receive(Self.progress(written: written, expected: expected, estimate: estimate))
    }

    /// A download's progress, as a cloud download's is counted: in bytes,
    /// against the bytes the server says are coming, or the feed's estimate
    /// until it says.
    static func progress(written: Int64, expected: Int64, estimate: Int64?) -> BookDownloadProgress {
        let total = expected > 0 ? expected : max(estimate ?? 0, 0)
        return BookDownloadProgress(completedFiles: 0, totalFiles: 1, completedBytes: max(0, written), totalBytes: total)
    }

    // MARK: The Downloads' Progress (FR10)

    /// Tells the downloads' progress that the download `request` began, by
    /// its item's and its feed's titles, an episode's file at none of the
    /// bytes its feed gives; an article's page comes uncounted, and whether
    /// the newest-N rule asked for it by itself, which nobody heard begin
    /// (feed review item 17). A request whose item went begins nothing, and
    /// ends at once.
    private func beginProgress(of request: Request) {
        guard let record = store.record(of: request.feedID), let item = record.item(request.itemID) else {
            publishQueue()
            return
        }
        let transfer = Self.isEpisode(item) ? Self.progress(written: 0, expected: 0, estimate: item.enclosure?.length) : nil
        progress.begin(
            title: item.title,
            feedTitle: record.feed.title,
            transfer: transfer,
            queued: queuedSizes,
            waits: waitingApart(),
            byItself: request.origin == .window
        )
    }

    /// Tells the downloads' progress the downloads waiting to start and
    /// those waiting apart, as they stand now; nothing once TextMouth quits,
    /// whose progress stays clear (feed review item 21).
    private func publishQueue() {
        guard !isStoppedForQuit else { return }
        progress.update(queued: queuedSizes, waits: waitingApart())
        placeChanged()
    }

    // MARK: The Transport (FR53, phase F3)

    /// The ticket of the episode `request` asks for, whose file is at `url`.
    private static func ticket(for request: Request, at url: URL) -> FeedTransferTicket {
        FeedTransferTicket(
            name: FeedTransferName(feedID: request.feedID, itemID: request.itemID, origin: request.origin),
            url: url
        )
    }

    /// What follows every change of the downloads under way or waiting, when
    /// a transport brings the episodes' files: the transport hears which are
    /// wanted now, and the list of downloads asked for is kept. Nothing
    /// without a transport, as on the Mac, and nothing once TextMouth quits.
    private func placeChanged() {
        guard let transfers = environment.transfers, !isStoppedForQuit else { return }
        transfers.keep(wantedTransfers())
        listPlace()
    }

    /// The episodes' files wanted now, in the order their downloads run: the
    /// one under way, then those waiting to start, each only while every
    /// file before it and its own still leave the library's disk the room
    /// TextMouth keeps free, as far as their feeds give their sizes. An
    /// article has no file to bring, and a file no type or extension names
    /// as one TextMouth plays is never fetched (`downloadEpisode`).
    private func wantedTransfers() -> [FeedTransferTicket] {
        var room = environment.freeSpace(TextMouthPaths.libraryDir).map { $0 - environment.reserve }
        var tickets: [FeedTransferTicket] = []
        for request in (current.map { [$0] } ?? []) + queue {
            guard let item = store.record(of: request.feedID)?.item(request.itemID), item.deletedDate == nil,
                  let enclosure = item.enclosure, enclosure.isPlayable,
                  FeedEpisodeImporter.fileExtension(responseMIMEType: nil, enclosure: enclosure) != nil else { continue }
            if let length = enclosure.length, let free = room {
                // The download under way was measured as it began; one
                // waiting that would not fit waits for its own turn.
                guard request == current || free >= length else { continue }
                room = free - length
            }
            tickets.append(Self.ticket(for: request, at: enclosure.url))
        }
        return tickets
    }

    /// Asks again for the downloads whose transfers outlived the app's last
    /// run: those still running, those whose file arrived meanwhile, and
    /// those the system ended, each for whoever first asked. The engine
    /// calls it once as it starts; the transport calls back then, and again
    /// whenever such a transfer ends unasked. Nothing without a transport.
    func adoptTransfers() {
        environment.transfers?.activate { [weak self] names in
            for name in names {
                self?.download(name.itemID, of: name.feedID, origin: name.origin)
            }
        }
    }

    /// Keeps the list of downloads asked for as it stands now, in the file
    /// `stopForQuit()` writes on the Mac, written only when it has changed
    /// and removed once nothing is asked for: the iPhone's app is ended by
    /// the system without a word, so the next launch finds the downloads
    /// asked for only if the list was kept all along
    /// (`resumeDownloadsSavedAtQuit()`). The list is a few lines, written
    /// where it is asked for, so two changes never land out of order.
    private func listPlace() {
        let pending = pendingDownloads
        guard pending != listedPlace else { return }
        listedPlace = pending
        if pending.isEmpty {
            try? FileManager.default.removeItem(at: savedAtQuitFile)
        } else {
            Self.saveList(pending, to: savedAtQuitFile)
        }
    }

    /// Every download asked for and not ended, as the list of them keeps it:
    /// the one under way first, and those a network with data limits put off
    /// last.
    private var pendingDownloads: [SavedDownload] {
        ((current.map { [$0] } ?? []) + queue + putOff).map {
            SavedDownload(feedID: $0.feedID, itemID: $0.itemID, origin: $0.origin)
        }
    }

    /// What Speak Download Progress says now (FR10): every line the feed
    /// downloads section shows, or that no download is under way, with the
    /// downloads waiting apart counted anew first, as a wait for room lives
    /// only in its item's state, which can change, or go with its feed's
    /// record, without the queue changing.
    func spokenProgress() -> String {
        publishQueue()
        return progress.spokenStatus()
    }

    /// The downloads waiting to start, in order, each by the bytes its feed
    /// gives for its file: nil for an article, and for an episode whose feed
    /// gives none.
    private var queuedSizes: [Int64?] {
        queue.map { request in
            store.record(of: request.feedID)?.item(request.itemID).flatMap { item in
                Self.isEpisode(item) ? item.enclosure?.length : nil
            }
        }
    }

    /// Whether `item` downloads as an episode, its file through the network,
    /// rather than as an article, whose page is its book: as `run(_:)` tells
    /// them apart.
    private static func isEpisode(_ item: FeedItem) -> Bool {
        item.enclosure?.isPlayable == true
    }

    /// The newest-N rule's downloads waiting apart (FR11), by their reason:
    /// those a network with data limits put off, held as requests, and
    /// those waiting for room, which only their items' states say.
    private func waitingApart() -> FeedDownloadWaits {
        var room = 0
        for record in store.records.values {
            for item in record.items where item.state.waitingReason != nil && !isPutOff(item.id, of: record.feed.id) {
                room += 1
            }
        }
        return FeedDownloadWaits(network: putOff.count, room: room)
    }

    // MARK: Quitting

    /// A download asked for when TextMouth quit, as the list of them in
    /// this Mac's resume folder keeps it.
    struct SavedDownload: Codable, Equatable, Sendable {
        let feedID: UUID
        let itemID: FeedItem.ID
        let origin: Origin
    }

    /// Whether a download waits, runs, or was put off by a network with data
    /// limits, which quitting keeps the place of.
    var hasWork: Bool {
        current != nil || !queue.isEmpty || !putOff.isEmpty
    }

    /// Where the downloads asked for when TextMouth quit are listed, beside
    /// their resume data: this Mac's own, never synced.
    var savedAtQuitFile: URL {
        environment.resumeFolder.appendingPathComponent("Downloads at Quit.json")
    }

    /// Stops every download as TextMouth quits, keeping each one's place for
    /// the next launch (`resumeDownloadsSavedAtQuit()`): every download asked
    /// for, the one under way first and those a network with data limits put
    /// off last, is listed in this Mac's resume folder, and then the one
    /// under way stops, keeping what it downloaded as resume data when its
    /// server allows. Nothing starts afterwards. Returns once both are
    /// written. The list comes first, so a quit that stops waiting for the
    /// resume data still finds every download again; an article, or an
    /// import under way, is listed and starts over.
    func stopForQuit() async {
        guard !isStoppedForQuit else { return }
        isStoppedForQuit = true
        // The section shows nothing more, and VoiceOver hears no end (FR10).
        progress.clear()
        let saved = pendingDownloads
        guard !saved.isEmpty else { return }
        let list = savedAtQuitFile
        await OffMainWork.run(on: .global(qos: .userInitiated)) { Self.saveList(saved, to: list) }
        guard let running = current, let transfer = currentTransfer, let data = await transfer.stopKeepingResumeData() else {
            DiagnosticLog.trace(.feeds, "quitting: \(saved.count) download(s) listed for the next launch, without resume data")
            return
        }
        let file = resumeDataFile(for: running.itemID, of: running.feedID)
        await OffMainWork.run(on: .global(qos: .userInitiated)) { Self.saveResumeData(data, to: file) }
        DiagnosticLog.trace(.feeds, "quitting: \(saved.count) download(s) listed for the next launch, one with resume data")
    }

    /// Asks again for the downloads `stopForQuit()` listed when TextMouth
    /// last quit, in their order and for the reasons first asked, and
    /// forgets the list: each item still listed and not downloaded downloads
    /// again, going on from its resume data when it has some. None opens
    /// its book when done. The engine runs this once as it starts.
    ///
    /// With a transport, the list is kept as the downloads change
    /// (`listPlace()`), and a download asked for while the file was being
    /// read, as a transfer found again can be, may have written it anew just
    /// before it was removed. So what was last listed is forgotten once the
    /// file is gone, and the list is written again as it stands.
    func resumeDownloadsSavedAtQuit() async {
        let list = savedAtQuitFile
        let saved = await OffMainWork.run(on: .global(qos: .utility)) { () -> [SavedDownload] in
            defer { try? FileManager.default.removeItem(at: list) }
            guard let data = try? Data(contentsOf: list) else { return [] }
            return (try? JSONDecoder().decode([SavedDownload].self, from: data)) ?? []
        }
        listedPlace = []
        for download in saved {
            self.download(download.itemID, of: download.feedID, origin: download.origin)
        }
        placeChanged()
    }

    /// Writes the list of downloads `saved` to `file`; a failure only means
    /// the next launch asks for none of them.
    nonisolated private static func saveList(_ saved: [SavedDownload], to file: URL) {
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    // MARK: Files

    /// Where the resume data of the item `itemID` of the feed `feedID` is
    /// kept: a name of its feed and a digest of its identity, which can hold
    /// any character.
    func resumeDataFile(for itemID: FeedItem.ID, of feedID: UUID) -> URL {
        Self.resumeDataFile(for: FeedTransferKey(feedID: feedID, itemID: itemID), in: environment.resumeFolder)
    }

    /// Where the resume data of `key`'s item is kept in `folder`, as the
    /// iPhone's transport, which is given the folder, finds it too (FR53,
    /// phase F3).
    nonisolated static func resumeDataFile(for key: FeedTransferKey, in folder: URL) -> URL {
        folder.appendingPathComponent(key.fileStem + FeedPartialDownloads.resumeDataSuffix)
    }

    /// Keeps `data` as resume data at `file`; a failure only means the next
    /// download starts over.
    nonisolated private static func saveResumeData(_ data: Data, to file: URL) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    /// Removes the resume data of the item `itemID` of the feed `feedID` for
    /// good, with the partial file it names (FR14), wherever the session
    /// that made it keeps that file: the transport's session is told first
    /// (`FeedEpisodeTransport.releasePartialFile(ofResumeDataAt:)`), and the
    /// app's own session's is removed from this process's temporary folder
    /// (`FeedPartialDownloads`).
    private func discardResumeData(for itemID: FeedItem.ID, of feedID: UUID) {
        let file = resumeDataFile(for: itemID, of: feedID)
        environment.transfers?.releasePartialFile(ofResumeDataAt: file)
        FeedPartialDownloads.discard(resumeDataAt: file)
    }

    /// Removes every resume data file whose name begins with `prefix`, every
    /// one for "", as `discardResumeData(for:of:)` removes one.
    private func discardAllResumeData(prefix: String = "") {
        if let transfers = environment.transfers {
            for file in FeedPartialDownloads.resumeDataFiles(in: environment.resumeFolder, prefix: prefix) {
                transfers.releasePartialFile(ofResumeDataAt: file)
            }
        }
        FeedPartialDownloads.discardAll(in: environment.resumeFolder, prefix: prefix)
    }

    /// Removes what interrupted downloads left: every finished download
    /// waiting in the holding folder, which nothing imports any more once
    /// TextMouth has quit, and resume data older than `resumeDataLifetime`,
    /// with the partial file each names (FR14). Runs off the main thread.
    func sweepLeftovers() async {
        let holding = environment.holdingFolder
        let resume = environment.resumeFolder
        let cutoff = environment.now().addingTimeInterval(-Self.resumeDataLifetime)
        let inUse = current != nil || !queue.isEmpty
        await OffMainWork.run(on: .global(qos: .utility)) {
            let fileManager = FileManager.default
            if !inUse {
                for name in (try? fileManager.contentsOfDirectory(atPath: holding.path)) ?? [] {
                    try? fileManager.removeItem(at: holding.appendingPathComponent(name))
                }
            }
            for name in (try? fileManager.contentsOfDirectory(atPath: resume.path)) ?? [] {
                let file = resume.appendingPathComponent(name)
                let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                if let modified, modified < cutoff {
                    // The list of downloads at quit is no resume data, and
                    // names no partial file: it simply goes.
                    if name.hasSuffix(FeedPartialDownloads.resumeDataSuffix) {
                        FeedPartialDownloads.discard(resumeDataAt: file)
                    } else {
                        try? fileManager.removeItem(at: file)
                    }
                }
            }
        }
    }

    /// How long resume data is kept: a week, past which a server has most
    /// likely changed the file or forgotten the download.
    nonisolated static let resumeDataLifetime: TimeInterval = 7 * 86_400

    /// Whether a fetch that failed as `refusal` waits for a network, when
    /// the newest-N rule asked for it: refused on a network with data
    /// limits, or this Mac offline (`FeedDownloadWait.network`).
    nonisolated static func waitsForANetwork(_ refusal: FeedFetchError) -> Bool {
        FeedDownloadWait(.transfer(refusal)) == .network
    }

    /// `error` as a download error.
    private static func downloadError(_ error: Error) -> FeedDownloadError {
        if let error = error as? FeedDownloadError {
            return error
        }
        if error is CancellationError {
            return .transfer(.cancelled)
        }
        return .importFailed(ImportFailure.reason(for: error))
    }
}

// MARK: - Holding a Quit

/// Holds a quit while the feed downloads keep their place (FR03), through
/// the hold every piece of such work shares (`QuitHold`). The application
/// delegate asks it once the quit has passed the questions of a library move,
/// the Record window, the editors, and unsaved changes, and asks about them
/// once more after the downloads stopped. A person who cancels one of those
/// last questions then leaves TextMouth open with the downloads stopped for
/// the rest of the session (`isStoppedForQuit`); each is listed for the next
/// launch, which asks for it again (`resumeDownloadsSavedAtQuit()`).
@MainActor
enum FeedQuitHold {
    /// The longest a quit waits for the downloads: producing resume data
    /// takes a moment, and past this TextMouth quits anyway, the list of
    /// downloads written already and the one under way starting over.
    static let longestWait: Duration = .seconds(3)

    /// Holds the quit while `downloads` stop keeping their place
    /// (`FeedDownloadManager.stopForQuit()`), when any waits or runs, and
    /// returns whether it holds it, for the delegate to answer
    /// `.terminateLater`. `reply` is then called once, with true, as soon as
    /// the downloads have kept their place or `longestWait` has passed.
    static func hold(
        _ downloads: FeedDownloadManager,
        longestWait: Duration = FeedQuitHold.longestWait,
        reply: @escaping @MainActor (Bool) -> Void
    ) -> Bool {
        QuitHold.hold([work(downloads, longestWait: longestWait)], reply: reply)
    }

    /// `downloads` as work a quit waits for (`QuitHold`): while any waits or
    /// runs, until they have kept their place, for at most `longestWait`.
    static func work(_ downloads: FeedDownloadManager, longestWait: Duration = FeedQuitHold.longestWait) -> QuitHold.Work {
        QuitHold.Work(
            isRunning: { downloads.hasWork && !downloads.isStoppedForQuit },
            end: { await downloads.stopForQuit() },
            longestWait: longestWait,
            kind: "feed downloads", // l10n: no (an id that groups pieces of one kind of work, never shown)
            finishing: {
                // Translators: What the app is finishing before it quits, after "TextMouth is finishing up before it quits:". Lower case, without a full stop.
                InterfaceText.line("feedQuitHold.work", "keeping the place of your feed downloads for next time")
            }
        )
    }
}
