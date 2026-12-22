import Foundation

// MARK: - Autoplay Request

/// A finished book's request that the next book start playing as soon as
/// that book's reader is ready.
///
/// Continue to Next Book makes one when a book ends with another after it
/// in its folder, and a book read from the reading list makes one for the
/// book it continues to there (FR09). The next book's reader claims it
/// exactly once: when it finishes loading, or straight away when it was
/// already open and loaded. A next book only in the cloud downloads before
/// it loads, and its reader holds the request meanwhile, however long that
/// takes (FR02). It waits in `ReaderAutoplayRequests`, a
/// `ReaderRequestStore`.
///
/// A sleep timer set while its book loads makes one too, for that book itself
/// (`isForSleepTimer`, B148).
struct ReaderAutoplayRequest: ReaderRequest {
    /// The book that should start playing.
    let bookID: UUID
    /// The book that finished and continued to it, or the book itself, for
    /// its sleep timer.
    let previousBookID: UUID
    /// When the request was made.
    let createdAt: Date

    /// Whether the book's own sleep timer made it, set while the book loaded
    /// (`ReaderViewModel.playForSleepTimerOnceLoaded()`).
    var isForSleepTimer: Bool {
        previousBookID == bookID
    }

    /// How long a play the listener asked for waits for its book to load, in
    /// seconds: as long as a sleep timer waits for a book that no reader opens.
    /// A download, or a password panel left open, can take hours, by when the
    /// listener may be asleep, or gone. The book then opens, and is silent.
    static let longestWaitForABook = SleepTimerService.heldTimerDeadline

    /// A sleep timer's play waits no longer than that, held or not. A finished
    /// book's request waits for as long as the next one's download takes (FR02).
    var longestHold: TimeInterval {
        isForSleepTimer ? Self.longestWaitForABook : .infinity
    }

    /// The `userInfo` of the `.continueToNextBook` notification that tells
    /// the app's windows and readers about this request.
    var notificationUserInfo: [AnyHashable: Any] {
        [
            Notification.ContinueToNextBookKey.bookID: bookID,
            Notification.ContinueToNextBookKey.previousBookID: previousBookID,
        ]
    }
}

// MARK: - Request Store

/// The autoplay requests waiting for their books' readers: a store of the
/// one shape every reader request takes (`ReaderRequestStore`).
typealias ReaderAutoplayRequests = ReaderRequestStore<ReaderAutoplayRequest>

/// The store readers use unless they were created with their own, made on
/// the main actor at its first use.
@MainActor private let sharedAutoplayRequests = ReaderAutoplayRequests()

extension ReaderRequestStore where Request == ReaderAutoplayRequest {
    /// The store readers use unless they were created with their own.
    static var shared: ReaderAutoplayRequests {
        sharedAutoplayRequests
    }

    /// Ask that `bookID` start playing once its reader is ready, replacing
    /// any request already waiting for that book.
    ///
    /// - Parameters:
    ///   - bookID: The book to start.
    ///   - previousBookID: The book that finished and continued to it, or
    ///     the book itself, for its sleep timer.
    /// - Returns: The request now waiting.
    @discardableResult
    func request(for bookID: UUID, from previousBookID: UUID) -> ReaderAutoplayRequest {
        add(ReaderAutoplayRequest(bookID: bookID, previousBookID: previousBookID, createdAt: currentDate))
    }
}

// MARK: - Continue to Next Book Notification

extension Notification {
    /// The keys of a `.continueToNextBook` notification's `userInfo`.
    enum ContinueToNextBookKey {
        /// The next book, which should open and start playing, as a `UUID`.
        static let bookID = "bookID"
        /// The book that finished, as a `UUID`.
        static let previousBookID = "previousBookID"
    }

    /// The book a `.continueToNextBook` notification asks to open and play,
    /// or nil when it names none.
    var nextBookID: UUID? {
        userInfo?[ContinueToNextBookKey.bookID] as? UUID
    }

    /// The book a `.continueToNextBook` notification goes on from, or the
    /// book a command's `.openBookWindow` moved from
    /// (`ReaderViewModel.postOpenOfBookMovedTo(_:)`); nil when it names none.
    var previousBookID: UUID? {
        userInfo?[ContinueToNextBookKey.previousBookID] as? UUID
    }
}
