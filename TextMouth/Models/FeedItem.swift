import Foundation
import TextMouthBase
import TextMouthFeeds
import TextMouthParsers

// MARK: - One Episode or Article (FR03)

/// One episode or article of a feed, as the feed's record keeps it (FR03):
/// what the feed says about it, and what the listener has done with it.
///
/// The feed's fields (title, texts, dates, enclosure, and the rest) follow
/// the feed at each refresh. The listener's fields (`state`,
/// `downloadOrigin`, `downloadedDate`, `playedDate`, `downloadDeletedDate`,
/// and `deletedDate`) change only through what the listener and TextMouth do
/// with the item, never through a refresh.
struct FeedItem: Codable, Equatable, Identifiable, Sendable {
    /// The item's identity (`FeedItemIdentity`): its guid, else its
    /// enclosure's address, else its link and title. Fixed when the item is
    /// first seen, so a book downloaded from it stays linked to it
    /// (`FeedBookLink`) even after the feed renumbers its guids.
    let id: String
    /// The most recent guid (an Atom entry's id) the publisher gave
    /// this item. One listing can omit it before the next moves the file.
    var guid: String?
    /// The item's title, as plain text.
    var title: String
    /// The item's summary: its description, `itunes:summary`, or Atom
    /// summary.
    var summary: FeedText?
    /// The item's full content (`content:encoded`, or Atom content), when the
    /// feed gives more than the summary.
    var content: FeedText?
    /// When the feed says the item was published, when it says in a form
    /// TextMouth reads.
    var published: Date?
    /// When TextMouth first listed the item: the date it sorts by when the
    /// feed gives none.
    var firstSeen: Date
    /// The file the item offers: an episode's audio or video.
    var enclosure: FeedEnclosure?
    /// How long the episode plays, in seconds, when the feed says.
    var duration: TimeInterval?
    /// The item's web page.
    var link: URL?
    /// Who wrote or presents the item, when the feed says.
    var author: String?
    /// The whole list when several names make up the byline. An older
    /// record gains this field the next time the feed lists the item.
    var authors: [String]?
    /// The episode's number (`itunes:episode`), which orders a serial show's
    /// episodes when the feed dates none of them.
    var episodeNumber: Int?
    /// The item's transcripts (Podcasting 2.0 `podcast:transcript`).
    var transcripts: [FeedResource]?
    /// The item's chapters file (Podcasting 2.0 `podcast:chapters`).
    var chapters: FeedResource?
    /// Where the item's download stands.
    var state: FeedItemState
    /// Who asked for the item's download last (FR11): the newest-N rule,
    /// which may remove the file once the item falls outside the newest, or
    /// the listener, whose download the rule never removes; also the
    /// listener once the listener has deleted or stopped a download, which
    /// leaves the item to the listener from then on. Nil for an item no
    /// download has been asked for since FR11, whose download made before
    /// counts as the listener's. Read through `decodeIfPresent`, and written
    /// only when set.
    var downloadOrigin: FeedDownloadOrigin?
    /// When the item's last download arrived, by which the
    /// delete-after-played rule knows one the listener asked for after the
    /// item had played (B215); nil for a download made before that was noted.
    /// Of one still to be heard here it lies behind the played mark that
    /// another device made (`dateUnheardDownload(at:)`, FR56).
    var downloadedDate: Date?
    /// When the item played to the end (an article: was read to the end), or
    /// was marked played; nil while unplayed.
    var playedDate: Date?
    /// When the item's download was deleted, by the delete-after-played
    /// rule, the newest-N rule, or the listener, keeping the item itself;
    /// nil while it is downloaded or was never deleted.
    var downloadDeletedDate: Date?
    /// When the listener deleted the item itself. The record keeps it, out of
    /// every list, so the next refresh never brings it back.
    var deletedDate: Date?

    /// An item seen for the first time at `firstSeen`, not downloaded and
    /// unplayed.
    init(
        id: String,
        guid: String? = nil,
        title: String,
        summary: FeedText? = nil,
        content: FeedText? = nil,
        published: Date? = nil,
        firstSeen: Date,
        enclosure: FeedEnclosure? = nil,
        duration: TimeInterval? = nil,
        link: URL? = nil,
        author: String? = nil,
        episodeNumber: Int? = nil,
        transcripts: [FeedResource]? = nil,
        chapters: FeedResource? = nil,
        state: FeedItemState = .notDownloaded,
        downloadOrigin: FeedDownloadOrigin? = nil,
        playedDate: Date? = nil,
        downloadDeletedDate: Date? = nil,
        deletedDate: Date? = nil
    ) {
        self.id = id
        self.guid = guid
        self.title = title
        self.summary = summary
        self.content = content
        self.published = published
        self.firstSeen = firstSeen
        self.enclosure = enclosure
        self.duration = duration
        self.link = link
        self.author = author
        self.episodeNumber = episodeNumber
        self.transcripts = transcripts
        self.chapters = chapters
        self.state = state
        self.downloadOrigin = downloadOrigin
        self.playedDate = playedDate
        self.downloadDeletedDate = downloadDeletedDate
        self.deletedDate = deletedDate
    }

    /// The date the item sorts by: its publication date, or the date it was
    /// first seen when the feed gives none.
    var sortDate: Date {
        published ?? firstSeen
    }

    /// Waiting and downloading last only while the app runs. All other fields persist.
    var durable: FeedItem {
        guard state.isTransient else { return self }
        var item = self
        item.state = .notDownloaded
        return item
    }

    /// Whether the item is an article rather than an episode: it offers no
    /// audio or video to download, so its download is its text, read as an
    /// HTML book.
    var isArticle: Bool {
        !(enclosure?.isPlayable ?? false)
    }
}

// MARK: - Where a Download Stands

/// Where an item's download stands (FR03).
///
/// A download asked for is published while it waits and runs, so the
/// library can show "Downloading" (`visibleNote`), and so is one the
/// newest-N rule put off (FR11, `waiting`); the item's record file never
/// holds either (`FeedRecord.durable`), since both end with the app. How
/// far a download has got is the feed downloads section's alone (FR10,
/// `FeedDownloadProgress`): each report of its bytes written here would
/// redraw the Library's feed rows.
enum FeedItemState: Equatable, Sendable {
    /// The item has no book.
    case notDownloaded
    /// The item is waiting to download, or downloading.
    case downloading
    /// The newest-N rule's download of the item waits, put off by itself for
    /// the reason given (`FeedDownloadWait.reason`), which a listener reads:
    /// for a network without data limits, or for room on this Mac (FR11).
    /// It is tried again by itself, and Download downloads it now.
    case waiting(String)
    /// The item's last download failed, for the reason given, which a
    /// listener reads; Download tries it again.
    case failed(String)
    /// The item's download is the book `bookID`, in the feed's folder.
    case downloaded(bookID: UUID)
    /// The item's download was moved into the library by Move to Library…
    /// (FR11, branch D): it is the book `bookID`, a book of the library's
    /// own in the folder the listener chose. Its feed lists it "In
    /// Library", whose Open opens the book; it counts among the newest-N
    /// rule's newest, and the feed never downloads it again by itself. Once
    /// the book leaves the library, the item is not downloaded.
    case inLibrary(bookID: UUID)

    /// The book the item downloaded as, if it is downloaded: a book of its
    /// feed's own folder, never one moved into the library (`libraryBookID`).
    var bookID: UUID? {
        if case .downloaded(let bookID) = self { return bookID }
        return nil
    }

    /// The book the item became in the library by Move to Library…, if it
    /// did (FR11, branch D).
    var libraryBookID: UUID? {
        if case .inLibrary(let bookID) = self { return bookID }
        return nil
    }

    /// The book the item is linked to wherever it is: its download in its
    /// feed's folder (`bookID`), or the book it became in the library
    /// (`libraryBookID`). Finishing that book plays the item, and Books
    /// Finished counts it as the episode it came from.
    var linkedBookID: UUID? {
        bookID ?? libraryBookID
    }

    /// Whether the item is waiting to download or downloading.
    var isDownloading: Bool {
        if case .downloading = self { return true }
        return false
    }

    /// Why the item's last download failed, if it did.
    var failureReason: String? {
        if case .failed(let reason) = self { return reason }
        return nil
    }

    /// Why the item waits to download, if the newest-N rule put its download
    /// off (FR11).
    var waitingReason: String? {
        if case .waiting(let reason) = self { return reason }
        return nil
    }

    /// Why the item's last download failed, or why it waits (FR11), as its
    /// row says it after the state's note: "the server says the file is
    /// gone", "it downloads once this Mac is on a network without data
    /// limits"; nil for any other state, or a reason left empty.
    var reason: String? {
        guard let reason = failureReason ?? waitingReason, !reason.isEmpty else { return nil }
        return reason
    }

    /// Whether the state lasts only while TextMouth runs: a download under
    /// way, or one waiting, each of which a record file holds as not
    /// downloaded (`FeedRecord.durable`).
    var isTransient: Bool {
        isDownloading || waitingReason != nil
    }

    /// The note a list shows for the state, which a braille display shows
    /// too, in the words of a book in the cloud (`BookCloudState`), but for
    /// a download, which says only "Downloading": its percent is the feed
    /// downloads section's (FR10).
    var visibleNote: String {
        switch self {
        case .notDownloaded:
            // Translators: Tag on a feed item or book row when file is not local. Title case.
            return InterfaceText.line("feedItemState.visibleNote.notDownloaded", "Not Downloaded")
        case .downloading:
            // Translators: Tag on a feed item row while downloading. Title case.
            return InterfaceText.line("feedItemState.visibleNote.downloading", "Downloading")
        case .waiting:
            // Translators: Tag on a feed item row waiting for network or space. Title case.
            return InterfaceText.line("feedItemState.visibleNote.waiting", "Waiting to Download")
        case .failed:
            // Translators: Library and feed row status when last download failed; reason may follow. Title case.
            return InterfaceText.line("common.downloadFailed", "Download Failed")
        case .downloaded:
            // Translators: Library and feed row status when book/item files are on this Mac. Title case.
            return InterfaceText.line("common.downloaded", "Downloaded")
        case .inLibrary:
            // Translators: Tag on a feed item row moved into library. Title case.
            return InterfaceText.line("feedItemState.visibleNote.inLibrary", "In Library")
        }
    }

    /// The same note as VoiceOver speaks it, which is the note as shown.
    var spokenNote: String {
        visibleNote
    }
}

extension FeedItemState: Codable {
    /// The keys of a state in a record file.
    private enum CodingKeys: String, CodingKey {
        case kind
        case reason
        case bookID
    }

    /// The kinds a record file names.
    private enum Kind: String, Codable {
        case notDownloaded
        case failed
        case downloaded
        /// Moved into the library (FR11, branch D). A TextMouth older than
        /// it reads the kind as unknown, so as not downloaded.
        case inLibrary
    }

    /// Reads a state. A kind this version does not know, or a failure,
    /// download, or move into the library missing its details, reads as not
    /// downloaded, so one odd item never makes its whole record unreadable.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let bookID = try? container.decode(UUID.self, forKey: .bookID)
        switch try? container.decode(Kind.self, forKey: .kind) {
        case .failed:
            let reason = (try? container.decode(String.self, forKey: .reason)) ?? ""
            self = .failed(reason)
        case .downloaded:
            self = bookID.map { .downloaded(bookID: $0) } ?? .notDownloaded
        case .inLibrary:
            self = bookID.map { .inLibrary(bookID: $0) } ?? .notDownloaded
        case .notDownloaded, nil:
            self = .notDownloaded
        }
    }

    /// Writes a state. A download in progress, or one waiting, is written as
    /// not downloaded: it does not outlive the app that runs it.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .notDownloaded, .downloading, .waiting:
            try container.encode(Kind.notDownloaded, forKey: .kind)
        case .failed(let reason):
            try container.encode(Kind.failed, forKey: .kind)
            try container.encode(reason, forKey: .reason)
        case .downloaded(let bookID):
            try container.encode(Kind.downloaded, forKey: .kind)
            try container.encode(bookID, forKey: .bookID)
        case .inLibrary(let bookID):
            try container.encode(Kind.inLibrary, forKey: .kind)
            try container.encode(bookID, forKey: .bookID)
        }
    }
}

// MARK: - Who Asked for a Download (FR11)

/// Who asked for an item's download (FR11, branch B): the listener, or the
/// newest-N rule, which keeps a feed's newest items downloaded under "Every
/// item listed, newest 5 downloaded".
///
/// An item keeps it (`FeedItem.downloadOrigin`) so the rule manages its own
/// downloads alone: it removes the file of a download it made once the item
/// falls outside the newest, never one the listener asked for; and once the
/// listener has deleted or stopped a download, it leaves the item to the
/// listener. The download manager's requests carry it too
/// (`FeedDownloadManager.Origin`): the rule's are discretionary, waiting for
/// a network without data limits.
enum FeedDownloadOrigin: String, Codable, Equatable, Sendable {
    /// The listener: Download, Open, or trying a failed download again; or,
    /// for an item, the listener's deleting or stopping its download.
    case listener
    /// The newest-N rule, keeping the newest items downloaded.
    case window

    /// Reads an origin without ever failing, so no odd value makes its
    /// record unreadable: "automatic", which the list of downloads under way
    /// at quit gave a download that started by itself before FR11, reads as
    /// the rule's, as such downloads now are; any other name this version
    /// does not know reads as the listener's, which the rule leaves alone.
    init(from decoder: Decoder) throws {
        let name = try? decoder.singleValueContainer().decode(String.self)
        self = name == Self.window.rawValue || name == "automatic" ? .window : .listener
    }

    /// Who an item's download is, once a download `asked` asked for ends,
    /// the item having been `current`'s: the listener's stays the
    /// listener's, as an item the listener asked for, stopped, or deleted
    /// is never the rule's again; otherwise it is whoever asked (REV11 F4).
    static func after(_ asked: FeedDownloadOrigin, given current: FeedDownloadOrigin?) -> FeedDownloadOrigin {
        current == .listener ? .listener : asked
    }
}

extension FeedItem {
    /// Whether the item has a download that the listener asked for and has
    /// yet to hear on this device: the item is unplayed, or it had played
    /// when the download arrived, which is there to be heard again (B215),
    /// or it has played on another device alone (FR56). The
    /// delete-after-played rule leaves it. The newest-N rule's own download
    /// is no such wish.
    var hasUnheardDownload: Bool {
        guard state.bookID != nil, downloadOrigin != .window else { return false }
        guard let playedDate else { return true }
        return downloadedDate.map { $0 > playedDate } ?? false
    }

    /// Dates the download here, which has just arrived or which another
    /// device's played mark finds still to be heard, at `now`, but behind
    /// that mark: the clock of the device that made it can be ahead of this
    /// one's, and the delete-after-played rule would then take the download.
    mutating func dateUnheardDownload(at now: Date) {
        downloadedDate = max(now, playedDate?.addingTimeInterval(1) ?? now)
    }

    /// Whether the item's last download failed when the newest-N rule asked
    /// for it (REV11 F4): a failure the rule takes back, the item no longer
    /// downloaded, once it no longer counts the item, so no row says
    /// "Download Failed" of a download nobody asked for.
    var hasRulesFailedDownload: Bool {
        state.failureReason != nil && downloadOrigin == .window
    }
}
