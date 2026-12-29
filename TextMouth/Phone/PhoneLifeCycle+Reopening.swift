import Foundation
import TextMouthBase

/// Coming back the next day (spec: "Coming back the next day"): at the app's
/// first activation, the book open when it last ended is opened again, paused at
/// its place, with its reader's screen pushed only if that screen was showing as
/// the app left, and VoiceOver then says the book's title with low priority,
/// after Play, where the reader's screen puts focus as it arrives
/// (`VoiceOverArrival`). The crash guard's sentence is said instead when the app
/// ended while opening a book. A file opened from another app at launch wins
/// over reopening.
///
/// The decision is the session's (`PhoneSession.takeReopeningAtLaunch`); this
/// acts on it, so the Mac's test host tests both. The root view's
/// `.phoneReopening` modifier calls it, once for the process.
extension PhoneLifeCycle {
    /// What reopening at launch did, for the screen to finish: whether the
    /// reader's screen was pushed, and what VoiceOver says, with low priority.
    struct LaunchReopened: Equatable, Sendable {
        /// Whether the reader's screen was pushed over the Library, or will
        /// be once the index recovery sheet closes (`PhoneAppModel.showReader()`).
        let showsReader: Bool
        /// What VoiceOver says with low priority, `wordsDelay` seconds later:
        /// the crash guard's sentence; nil for nothing. (A reopened reader's
        /// title is said by the reader's own arrival, never here.)
        let lowPriorityWords: String?

        /// Nothing reopened, and nothing to say.
        static let nothing = LaunchReopened(showsReader: false, lowPriorityWords: nil)
    }

    /// The crash guard's original speech delay, independent of a successful reader arrival.
    nonisolated static let wordsDelay: TimeInterval = 0.6

    /// Opens again the book open when the app last ended, as the session
    /// decides at launch, and says what to say.
    ///
    /// - A book whose reader's screen was showing opens paused at its place,
    ///   from the Reading List if it was read from there, and its screen is
    ///   pushed over the Library's top; its title is then said.
    /// - A book left with the Library showing is not opened: the Library opens,
    ///   with the book in its Continue row (`PhoneSession.bookInReach`), as the
    ///   spec's question 13 recommends.
    /// - A reader already open, as when a Play from the lock screen woke the app
    ///   before its screen came, is left as it is, as a file opened at launch
    ///   is: nothing is opened over it. Nor is anything over another screen the
    ///   listener went to while the launch waited for the feeds' records
    ///   (`PhoneSession.whenReopeningIsKnown(_:)`).
    /// - An episode that has ended and whose download is due to go is not
    ///   opened: the Library opens, and the download goes (B206).
    /// - After an end while opening a book, that book is not opened, and the
    ///   crash guard's sentence is said.
    /// - A finished book that waited for its reader to close to leave the
    ///   Reading List leaves it now, unless it is opened again (B216).
    ///
    /// - Parameters:
    ///   - model: The app's model, whose session opens the book and whose path
    ///     shows the reader.
    ///   - readingListRequests: Where a book read from the Reading List asks to
    ///     be read from it again; the readers' own store unless a test gives one.
    func reopenAtLaunch(
        in model: PhoneAppModel,
        readingListRequests: ReadingListOpenRequests = .shared
    ) -> LaunchReopened {
        let session = model.session
        defer { session.releaseFinishedBooksLeftOpen() }
        let isUnderWay = session.reader != nil || session.listeningReader != nil || !model.path.isEmpty
        switch session.takeReopeningAtLaunch(fileOpened: filesOpenedAtLaunch || isUnderWay) {
        case .nothing:
            return .nothing
        case .closedWhileOpening(let sentence):
            DiagnosticLog.event(.app, "PHONE_REOPEN_REFUSED: the app ended while opening a book")
            return LaunchReopened(showsReader: false, lowPriorityWords: sentence)
        case .reopen(let reopening):
            guard reopening.showsReaderScreen else {
                DiagnosticLog.event(.app, "PHONE_REOPEN_LIBRARY: the Library was showing; the book waits in Continue")
                return .nothing
            }
            // A book that was read from the Reading List is read from it
            // again, by the session's one way of opening such a book.
            guard session.open(
                reopening.book,
                readFromReadingList: reopening.readFromReadingList,
                readingListRequests: readingListRequests
            ) != nil else { return .nothing }
            model.showReader()
            DiagnosticLog.event(.app, "PHONE_REOPEN_READER: \(reopening.book.diagnosticTitle)")
            // The reader's screen says the title itself at the end of its
            // arrival (`PhoneReaderView.arrive`), so it isn't said here too.
            return LaunchReopened(showsReader: true, lowPriorityWords: nil)
        }
    }
}

extension Notification.Name {
    /// Posted on the main thread as the iPhone app comes back toward the screen
    /// (spec: "Coming back the next day"), for Book content to show the place
    /// as it is now rather than wait for its next refresh. The life cycle posts
    /// it; Book content's view observes it while it exists.
    static let phoneBookContentShouldRefresh = Notification.Name("TextMouth.phoneBookContentShouldRefresh")
}
