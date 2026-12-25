import Foundation

/// What a screen of the iPhone app shows of the open book: `PhoneSession`
/// publishes it, and views read it instead of the reader.
///
/// A reader publishes whenever what its window shows changes, as often as once
/// a second while it plays. A view observing it would be rebuilt each time, which on a phone also
/// disturbs VoiceOver's cursor. So only what these fields hold reaches a view:
/// a new value is published only when one of them changes (`ReaderSnapshot`).
struct PhoneReaderSnapshot: Equatable, Sendable {
    /// Redraw the skip titles on a book edit, never on a cursor tick.
    let forwardUnit: String?
    let backwardUnit: String?
    /// The open book.
    let bookID: UUID
    /// The open book's title, which follows a rename.
    let title: String
    /// Whether the book plays, by the Mac's rule for its Play button: the
    /// reader shows Playing and not Paused, which a book waiting for its
    /// chapter's speech or files also does.
    let isPlaying: Bool
    /// Whether the book plays, or will with no other Play: Where Am I?, which
    /// shows a text book paused while it speaks, plays it on
    /// (`ReaderViewModel.whereAmIWillPlayBook`). Words that wait for the book
    /// to stop go by this.
    let isHeard: Bool
    /// Whether the book is still loading.
    let isLoading: Bool
    /// The error to show as an alert over the loaded book, the Mac's
    /// (`ReaderViewModel.errorAlert`), or nil while there is none. So the
    /// reader's screen redraws as an error comes or goes, never as the place
    /// moves.
    let errorAlert: ReaderViewModel.ErrorAlert?
    /// What the screen asks about the book's scanned pages (`ReaderViewModel.scanQuestion`).
    let scanQuestion: ScanQuestion?
    /// Whether the reader keeps a report of a speech refusal, which the
    /// Speech Stopped sheet shows. Only whether, not the report: a report
    /// holds a chapter's text, and the snapshot is compared at every change
    /// of the reader.
    let hasSpeechRefusalReport: Bool
    /// Whether the book is read from the Reading List
    /// (`ReaderViewModel.isOpenedFromReadingList`), which the screen's title
    /// says and which puts Previous in Reading List and Next in Reading List
    /// on it (FR88). It changes as the book is opened from the list and as
    /// it leaves the list, never as the place moves.
    let isReadFromReadingList: Bool
    /// What the text shown was read without (`ReaderViewModel.missingFiles`),
    /// which the screen says until it is here (FR115).
    let missingFiles: MissingBookFiles?

    /// How much of the formatted text shows at once, or nil in a book that
    /// offers no choice (`ReaderViewModel.formattedTextScope`): the screen has
    /// Show text by only for a book that does, and says its value (FR95).
    let textScope: FormattedTextScope?

    /// Tells the text shown from any other (`ReaderViewModel.shownTextDigest`),
    /// so that Book content follows a text replaced while the book is open.
    let textDigest: String?

    /// What `reader` shows now.
    @MainActor
    init(of reader: ReaderViewModel) {
        forwardUnit = reader.book.localSkipForwardUnit
        backwardUnit = reader.book.localSkipBackwardUnit
        bookID = reader.book.id
        title = reader.book.title
        isPlaying = reader.isPlaybackActivelyAdvancing
        isHeard = isPlaying || reader.whereAmIWillPlayBook
        isLoading = reader.isLoading
        errorAlert = reader.errorAlert
        scanQuestion = reader.scanQuestion
        hasSpeechRefusalReport = reader.speechRefusalAlert.report != nil
        isReadFromReadingList = reader.isOpenedFromReadingList
        missingFiles = reader.missingFiles
        textScope = reader.formattedTextScope
        textDigest = reader.shownTextDigest
    }
}
