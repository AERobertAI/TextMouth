import Foundation
import TextMouthBase

// MARK: - Next and Previous in Folder (0.2.5)

extension ReaderViewModel {

    /// Next in Folder and Previous in Folder: goes to the next or the
    /// previous item of this book's folder, or of its feed, and plays it when
    /// this book was playing, as Next in Reading List does for the list. The user asked on November 1, 2026 for "go to
    /// next/previous episodes in feeds or normal folders".
    ///
    /// The item is the one the end of a book would go on to in that
    /// direction (`LibraryViewModel.succession(after:going:skippingFinished:)`,
    /// the one copy of the search): in the folder's order, passing over
    /// finished items when the feed's or folder's options say so (the
    /// standard options do). A feed's episode whose file is not here is
    /// downloaded first, and goes on once it arrives, as at a book's end
    /// (`waitForNextEpisode`).
    ///
    /// A playing book pauses where it is, without the pause sound, since the
    /// book that starts makes its own; a Where Am I announcement speaking
    /// ends with that pause, without resuming its book. The item is announced,
    /// then asked for after the moment Continue to Next Book gives VoiceOver
    /// to begin: "Starting: <title>" for one that plays
    /// (`continueToNextBook(_:under:)`), "Opening: <title>" for one that does
    /// not (`openInFolder(_:)`). This reader's running sleep timer goes on with
    /// the item (`noteMoveAnnounced(to:)`). With no item that way it says so,
    /// and why when only finished items lie there, and changes nothing.
    ///
    /// Where the item shows, in this window or a new one, follows the feed's
    /// or folder's own choice, else the global one (`folderMoveWindowChoice`),
    /// read as the item is asked for.
    ///
    /// - Parameter direction: The command: down is Next in Folder, up is
    ///   Previous in Folder. The way the item is looked for is the way the
    ///   end of this book would go on (`EndOfBookRule.direction`: up for a
    ///   feed or folder that plays the one above, down for any other, Stop
    ///   included), for Next, and the other way for Previous. What is spoken
    ///   follows the command ("next", "previous"), and what lies that way
    ///   follows the way looked, as the end of a book says it.
    func goThroughFolder(_ direction: ReadingList.Direction) {
        let rule = endOfBookRule
        let looking = direction == .down ? rule.direction : rule.direction.opposite
        let succession = libraryViewModel.succession(
            after: book, going: looking, skippingFinished: rule.skipsFinished
        )
        // Nothing that way: say why, and leave this book as it is, playing
        // or not.
        if case .nothing(let note, let logName) = succession {
            DiagnosticLog.trace(.playback, "folder: nothing \(looking == .down ? "below" : "above") this book (\(logName))")
            announceToVoiceOver(FolderNavigationWording.nothingThatWay(note))
            return
        }
        // The pause, the sleep timer's rule, the announcement, and the
        // moment before the item is asked for are the reading list's too
        // (`beginMoveToAnotherBook()`, `announceMove(to:titled:start:through:)`).
        let start = beginMoveToAnotherBook()
        switch succession {
        case .nothing:
            // Said above.
            return

        case .book(let neighbor):
            DiagnosticLog.trace(.playback, "folder: going \(looking == .down ? "down" : "up") to a book; plays: \(start.plays)")
            announceMove(to: neighbor.id, titled: neighbor.title, start: start, through: .folder)

        case .episodeToDownload(let feedID, let item):
            announceToVoiceOver(FolderNavigationWording.downloading(item, going: direction))
            announceTimerFadeEndedIfNeeded(by: start)
            DiagnosticLog.trace(.playback, "folder: the episode \(looking == .down ? "below" : "above") is not here; downloading it")
            let cause = NextEpisodeCause.folderMove(direction: direction, wasPlaying: start.wasPlaying)
            let plays = start.plays
            waitForNextEpisode(item, of: feedID, cause: cause) { bookID in
                self.askForBook(bookID, plays: plays, through: .folder)
            }
        }
    }

    /// Opens the book `bookID` without starting it: its window, or this
    /// one as the setting says (`showNextBook`), exactly as Next in Reading
    /// List opens a book that does not play (`openFromReadingList(_:)`), but
    /// with no request to read it from the list.
    func openInFolder(_ bookID: UUID) {
        showNextBook(bookID, under: folderMoveWindowChoice) {
            postOpenOfBookMovedTo(bookID)
        }
    }

    /// Posts `.openBookWindow` for the book `bookID`, which a command of this
    /// reader moved to without playing it (Next and Previous in Folder and in
    /// Reading List), naming this reader's book as the one moved from, under
    /// the key a book going on names it by
    /// (`Notification.ContinueToNextBookKey.previousBookID`).
    ///
    /// The Mac's window router reads the book alone and opens its window. The
    /// iPhone's session, the app's one "window", reads the book moved from
    /// too, and shows the book in that book's place (`PhoneSession`, FR88):
    /// an open that names no book moved from, such as an import's, opens over
    /// the book on screen instead.
    func postOpenOfBookMovedTo(_ bookID: UUID) {
        notificationCenter.post(
            name: .openBookWindow,
            object: bookID,
            userInfo: [Notification.ContinueToNextBookKey.previousBookID: book.id]
        )
    }
}
