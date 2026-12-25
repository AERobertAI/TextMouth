import Foundation
import TextMouthParsers

/// The reader's controls: those on the screen after Back and the title, in
/// VoiceOver's order and the layout's (the spec, under "VoiceOver's order";
/// `screen`), then those under Book Actions (`bookActionItems`, FR51). The
/// screen's controls never appear or vanish while a book is open: only their
/// words change. Three exceptions, each the listener's own doing: the Sleep
/// Timer under Play, there while a timer runs (FR51); Book content, gone
/// while Show text as says Hidden (FR78); and Previous in Reading List and
/// Next in Reading List, there for a book opened from the Reading List
/// (FR88), where the Mac's Navigate menu dims them for any other book.
enum PhoneReaderControl: CaseIterable, Hashable, Sendable {
    /// The book's text, how a braille reader reads the book.
    case bookContent
    /// Play or Pause; adjusting it moves by the unit in force.
    case play
    /// The place, as a value, and the Mac's spoken summary.
    case whereAmI
    /// What Play and the skip buttons move by.
    case navigationUnit
    /// The book's speed.
    case speed
    /// Adds a bookmark, or removes the one at the place.
    case addBookmark
    /// Opens the Bookmarks sheet.
    case bookmarks
    /// Opens the Headings sheet.
    case headings
    /// Opens the Go To sheet.
    case goTo
    /// Goes back to where the last jump began.
    case returnToPlace
    /// A menu of the book's less frequent actions (FR51): the five below.
    case bookActions
    /// Opens the Search in Book sheet, or says why the book has no text to
    /// search: under Book Actions (FR54).
    case searchInBook
    /// Opens the Sleep Timer sheet.
    case sleepTimer
    /// Opens the Voice & Speed sheet, or an audiobook's Audio Settings.
    case voice
    /// Opens the Book Info sheet.
    case bookInfo
    /// Opens the Export sheet.
    case export
    /// A move back by the unit in force.
    case skipBackward
    /// A move forward by the unit in force.
    case skipForward
    /// Show text as (FR78): goes round the three ways to show the book's
    /// text, Plain text, Formatted text, and Hidden, its value the one in
    /// force. After every button there was, so no other control moved to
    /// make room for it, and VoiceOver stays on it while the text above it
    /// changes or goes.
    case showTextAs
    /// Show text by (FR95): changes how much of the book's formatted text
    /// shows at once, a chapter or a page, its value the one in force. The
    /// last button, there only while it has something to change.
    case showTextBy
    /// Previous in Folder (FR88): moves to the previous item of the book's
    /// folder or feed, in place, as the Mac's command does.
    case previousInFolder
    /// Next in Folder (FR88): moves to the next item of the book's folder or
    /// feed, in place.
    case nextInFolder
    /// Previous in Reading List (FR88): moves to the book above this one in
    /// the Reading List; on the screen only for a book read from the list.
    case previousInReadingList
    /// Next in Reading List (FR88): moves to the book below this one in the
    /// Reading List; on the screen only for a book read from the list.
    case nextInReadingList

    /// Play's row, left to right and in VoiceOver's order: Skip backward
    /// just before Play and Skip forward just after it (FR54, the user's
    /// answer of November 27), as a player's buttons stand.
    static let playRow: [PhoneReaderControl] = [.skipBackward, .play, .skipForward]

    /// The grid's rows under Play, left to right and top to bottom, three to
    /// a row, in VoiceOver's order however the rows break, Add bookmark,
    /// Bookmarks, and Headings together in the second. Previous Heading and
    /// Next Heading are gone for everyone, since Play adjusted by the heading
    /// unit makes their moves (FR54). Book Actions ends the last row, in place
    /// of Search in Book, Sleep Timer, Voice, Book Info, and Export this book,
    /// which it gathers (FR51, FR54).
    ///
    /// The moves to another book come next (FR88), Previous before Next as
    /// Skip backward stands before Skip forward: Previous in Folder and Next
    /// in Folder in a row of their own for every book, and, for a book read
    /// from the Reading List (`readFromReadingList`), Previous in Reading
    /// List and Next in Reading List in the row after it. Each row holds one
    /// pair, so the folder's buttons never change place or name, whichever
    /// way the book was opened. Show text as has a row to itself (FR78),
    /// after them all, and, while the text is formatted and the book has
    /// pages to show one at a time (`offersTextBy`), Show text by has the row
    /// after it (FR95): a row of its own, so that Show text as stays the same
    /// button, with VoiceOver on it, as a press of it brings the other.
    static func gridRows(readFromReadingList: Bool = false, offersTextBy: Bool = false) -> [[PhoneReaderControl]] {
        [
            [.whereAmI, .navigationUnit, .speed],
            [.addBookmark, .bookmarks, .headings],
            [.goTo, .returnToPlace, .bookActions],
            folderMoves,
        ]
            + (readFromReadingList ? [readingListMoves] : [])
            + [[.showTextAs]]
            + (offersTextBy ? [[.showTextBy]] : [])
    }

    /// Previous in Folder and Next in Folder, in their row's order.
    static let folderMoves: [PhoneReaderControl] = [.previousInFolder, .nextInFolder]

    /// Previous in Reading List and Next in Reading List, in their row's
    /// order.
    static let readingListMoves: [PhoneReaderControl] = [.previousInReadingList, .nextInReadingList]

    /// The controls of the grid under Play, row by row: Where Am I? to Show
    /// text as, or Show text by.
    static func grid(readFromReadingList: Bool = false, offersTextBy: Bool = false) -> [PhoneReaderControl] {
        gridRows(readFromReadingList: readFromReadingList, offersTextBy: offersTextBy).flatMap { $0 }
    }

    /// The reader's controls on the screen, in VoiceOver's order: Book
    /// content, Play's row, the Sleep Timer while a timer runs, and the grid.
    /// The Sleep Timer is the one control that comes and goes (FR51, FR55):
    /// with no timer it lives under Book Actions, and while one runs it shows
    /// under Play too, its value the time left. And Book content is left out
    /// while the text is hidden (`textHidden`: Show text as says Hidden,
    /// FR78), the listener's own choice, made on a button that stays. The
    /// Reading List's two moves are there for a book read from the list
    /// (`readFromReadingList`, FR88), and Show text by while the formatted
    /// text can show one page at a time (`offersTextBy`, FR95).
    static func screen(
        timerRuns: Bool, textHidden: Bool = false, readFromReadingList: Bool = false, offersTextBy: Bool = false
    ) -> [PhoneReaderControl] {
        (textHidden ? [] : [.bookContent]) + playRow + (timerRuns ? [.sleepTimer] : [])
            + grid(readFromReadingList: readFromReadingList, offersTextBy: offersTextBy)
    }

    /// Whether the control is one of the two skips, Skip backward and Skip
    /// forward, which Settings' "Hide skip buttons from VoiceOver" hides.
    var isSkip: Bool {
        self == .skipBackward || self == .skipForward
    }

    /// Whether VoiceOver passes over the control: the skips, while Settings'
    /// "Hide skip buttons from VoiceOver" (`hidingSkips`) is on, since
    /// adjusting Play makes the same moves (FR49, FR54). The switch is off by
    /// default, so VoiceOver reaches them. Hidden, they stay on screen for
    /// touch, and for Voice Control and Switch Control, which run without
    /// VoiceOver.
    func isHiddenFromVoiceOver(hidingSkips: Bool) -> Bool {
        hidingSkips && isSkip
    }

    /// The reader's controls VoiceOver reaches, in its order: the screen's,
    /// less those it passes over while it runs.
    static func voiceOverOrder(
        timerRuns: Bool, voiceOverRuns: Bool, hidingSkips: Bool, textHidden: Bool = false, readFromReadingList: Bool = false
    ) -> [PhoneReaderControl] {
        screen(timerRuns: timerRuns, textHidden: textHidden, readFromReadingList: readFromReadingList)
            .filter { !(voiceOverRuns && $0.isHiddenFromVoiceOver(hidingSkips: hidingSkips)) }
    }

    /// The items of the Book Actions menu, in its order (FR51): the book's
    /// less frequent actions, each opening its sheet as its button did, Search
    /// in Book first (FR54: the menu is the iPhone's equivalent of the Mac's
    /// toolbar, the user's answer of November 27). The menu's commands that
    /// open no sheet of the reader's follow these, each only for a book it
    /// applies to (`PhoneBookActionCommand`).
    static let bookActionItems: [PhoneReaderControl] = [.searchInBook, .sleepTimer, .voice, .bookInfo, .export]

    /// Where VoiceOver's focus goes back to, for a sheet that `control`
    /// opened as it closes, or for the control VoiceOver was on as it leaves
    /// the screen: `control` while it is still on the screen, and Play when
    /// it is not. Only the Sleep Timer under Play comes and goes (FR52): a
    /// timer turned off in its sheet, or one that ran out under VoiceOver's
    /// focus, would otherwise leave focus on a control that is gone, and
    /// VoiceOver would drop it at the top of the screen. (The Reading List's
    /// moves open no sheet, so focus never returns to one.)
    static func focusTarget(returningTo control: PhoneReaderControl, timerRuns: Bool) -> PhoneReaderControl {
        screen(timerRuns: timerRuns).contains(control) ? control : .play
    }

    /// The move to another book the control makes (FR88): through the folder
    /// or the Reading List, down for Next and up for Previous, as the Mac's
    /// four commands go (`ReaderViewModel.goThroughFolder(_:)`,
    /// `goThroughReadingList(_:)`); nil for every other control.
    var bookMove: PhoneBookMove? {
        switch self {
        case .previousInFolder: return PhoneBookMove(route: .folder, direction: .up)
        case .nextInFolder: return PhoneBookMove(route: .folder, direction: .down)
        case .previousInReadingList: return PhoneBookMove(route: .readingList, direction: .up)
        case .nextInReadingList: return PhoneBookMove(route: .readingList, direction: .down)
        default: return nil
        }
    }

    /// The kind `PhoneFocusRegistry` knows the control by, for focus on
    /// arrival and on return from a sheet.
    var focusKind: PhoneControlKind {
        switch self {
        case .bookContent: return .bookContent
        case .play: return .play
        case .whereAmI: return .whereAmI
        case .navigationUnit: return .navigationUnit
        case .speed: return .speed
        case .addBookmark: return .addBookmark
        case .bookmarks: return .bookmarks
        case .headings: return .headings
        case .searchInBook: return .searchInBook
        case .goTo: return .goTo
        case .returnToPlace: return .returnToPlace
        case .bookActions: return .bookActions
        case .sleepTimer: return .sleepTimer
        case .voice: return .voice
        case .bookInfo: return .bookInfo
        case .export: return .export
        case .skipBackward: return .skipBackward
        case .skipForward: return .skipForward
        case .showTextAs: return .showTextAs
        case .showTextBy: return .showTextBy
        case .previousInFolder: return .previousInFolder
        case .nextInFolder: return .nextInFolder
        case .previousInReadingList: return .previousInReadingList
        case .nextInReadingList: return .nextInReadingList
        }
    }

    /// What adjusting the control does, for the three adjustable ones: Play,
    /// Navigation unit, and Speed; nil for the rest, which a swipe up or down
    /// leaves alone. The Sleep Timer under Play is not adjustable: its Reset
    /// Timer and Cancel Timer are actions, picked and then done (FR55).
    var adjustment: PhoneControlAdjustment? {
        switch self {
        case .play: return .move
        case .navigationUnit: return .unit
        case .speed: return .speed
        default: return nil
        }
    }

    /// The sheet the control opens, if it opens one.
    var sheet: PhoneReaderSheet? {
        switch self {
        case .navigationUnit: return .navigationUnit
        case .bookmarks: return .bookmarks
        case .headings: return .headings
        case .searchInBook: return .search
        case .goTo: return .goTo
        case .sleepTimer: return .sleepTimer
        case .voice: return .voice
        case .bookInfo: return .bookInfo
        case .export: return .export
        default: return nil
        }
    }
}

/// A move from the reader's book to another (FR88): one of the Mac's four
/// commands, Next and Previous in Folder and in Reading List, as a plain
/// value, so the Mac's test host checks which button makes which move.
struct PhoneBookMove: Equatable, Hashable, Sendable {
    /// What the move goes through: the book's folder or feed, or the
    /// Reading List.
    let route: BookMoveRoute
    /// Down for Next, up for Previous.
    let direction: ReadingList.Direction

    /// The move's name, the Mac's command's own: "Next in Folder".
    var title: String {
        switch (route, direction) {
        case (.folder, .down): return ShortcutAction.nextInFolder.title
        case (.folder, .up): return ShortcutAction.previousInFolder.title
        case (.readingList, .down): return ShortcutAction.nextInReadingList.title
        case (.readingList, .up): return ShortcutAction.previousInReadingList.title
        }
    }
}

/// A command of the reader's Book Actions menu that opens none of the reader's
/// sheets, offered after the menu's own items (`PhoneReaderControl
/// .bookActionItems`) and only for a book it applies to. A plain type, so the
/// Mac's test host reads what the menu offers for a book.
enum PhoneBookActionCommand: Hashable, Sendable, CaseIterable {
    /// Go to Spoken Passage (FR78): in formatted text, brings the text and
    /// VoiceOver to the paragraph being spoken; in plain text or none, says
    /// where it works. For every text book, first of these commands, as the
    /// one used most.
    case goToSpokenPassage
    /// Edit Audio… (FR61): closes the reader and opens its audiobook in the
    /// audio editor, as the command of the book's Library row does.
    case editAudio
    /// Transcribe Audio… (DR27): opens the Transcribe Audio sheet for an
    /// audiobook with no transcript, as the Mac's Book menu does.
    case transcribe
    /// Retranscribe Audio…: the same sheet for an audiobook with a
    /// transcript, under the name that says the transcript is replaced.
    case retranscribe
    /// Attach Transcript…: asks for a transcript file in the Files
    /// app's picker to make the audiobook's transcript.
    case attachTranscript
    /// Clean Up Transcript (Experimental)… (FR96): opens the Clean Up sheet
    /// for an audiobook with a transcript, as the Mac's Book menu does.
    case cleanUpTranscript
    /// Delete Transcript…: asks, then deletes a transcribed audiobook's
    /// transcript.
    case deleteTranscript
    /// Describe Pictures…: describes the book's pictures that have no
    /// description, with no sheet.
    case describePictures
    /// Move to Library… (FR101): opens the sheet that moves an episode or
    /// article out of its feed into a folder of the library, the book open
    /// through the move.
    case moveToLibrary
    /// Reload from Web (FR69): reloads a book added from a web address, in
    /// place, the reader moved to its place in the new text.
    case reloadFromWeb

    /// The command's name in the menu: the Mac's command's own.
    var title: String {
        switch self {
        case .goToSpokenPassage: return ShortcutAction.goToSpokenPassage.title
        case .editAudio: return AudioEditorWording.editAudioCommand
        case .transcribe: return TranscriptionWording.transcribeCommandTitle
        case .retranscribe: return TranscriptionWording.retranscribeCommandTitle
        case .attachTranscript: return TranscriptionWording.attachCommandTitle
        case .cleanUpTranscript: return TranscriptCleanupWording.commandTitle
        case .deleteTranscript: return TranscriptionWording.deleteCommandTitle
        case .describePictures: return PictureWording.describeCommand
        case .moveToLibrary: return ShortcutAction.moveToLibrary.title
        case .reloadFromWeb: return ShortcutAction.reloadFromWeb.title
        }
    }

    /// Whether the menu offers the command for `book`, by the rule the rest
    /// of the app offers it by, never a copy of it: Edit Audio… for the books
    /// whose Library row offers it (`LibraryAudioCommand.isAudioEditable`),
    /// an audiobook in a package of its own that is no feed's episode, and
    /// Describe Pictures… for the books the Mac's Book menu offers it for
    /// (`LibraryViewModel.canDescribePictures(of:)`).
    ///
    /// The transcript commands are for the audiobooks the Mac's Book menu
    /// offers them for (`LibraryAudioCommand.isTranscribable(_:)`), a feed's
    /// episode included: Transcribe Audio… while the book has no transcript,
    /// as `isTranscribed` says (`TranscribedBooks`), and Retranscribe Audio…,
    /// Clean Up Transcript (Experimental)…, and Delete Transcript… once it
    /// has; Attach Transcript… either way.
    ///
    /// Move to Library… is for an episode or article still in its feed
    /// (`Book.isFeedItem`), as its row offers it: once moved, the book is the
    /// library's own, and the menu offers it no more.
    func isOffered(for book: Book, isTranscribed: Bool = false) -> Bool {
        switch self {
        case .goToSpokenPassage: return !book.format.isAudio
        case .editAudio: return LibraryAudioCommand.isAudioEditable(book)
        case .transcribe: return LibraryAudioCommand.isTranscribable(book) && !isTranscribed
        case .retranscribe, .cleanUpTranscript, .deleteTranscript: return LibraryAudioCommand.isTranscribable(book) && isTranscribed
        case .attachTranscript: return LibraryAudioCommand.isTranscribable(book)
        case .describePictures: return LibraryViewModel.canDescribePictures(of: book)
        case .moveToLibrary: return book.isFeedItem
        case .reloadFromWeb: return book.offersWebReload
        }
    }

    /// The commands the menu offers for `book`, in its order: for a text
    /// book, Go to Spoken Passage first (FR78); Edit Audio… right after
    /// Export this book, as on the Library row, then the transcript
    /// commands in the Mac's Book menu's order (Transcribe Audio… or
    /// Retranscribe Audio…, Attach Transcript…, Clean Up Transcript
    /// (Experimental)…, Delete Transcript…), then Describe Pictures…, Move to
    /// Library…, and Reload from Web, in that menu's order too. No book has
    /// both transcript commands and Describe Pictures…: one kind is for
    /// audiobooks, the other for books with pictures.
    static func commands(for book: Book, isTranscribed: Bool = false) -> [PhoneBookActionCommand] {
        allCases.filter { $0.isOffered(for: book, isTranscribed: isTranscribed) }
    }

    /// The Mac's audio command this command runs for `book`
    /// (`LibraryAudioCommand`), or nil for a command that is none of them.
    func audioCommand(for book: Book) -> LibraryAudioCommand? {
        switch self {
        case .editAudio: return .editAudio(book)
        case .transcribe: return .transcribe([book])
        case .retranscribe: return .retranscribe(book)
        case .cleanUpTranscript: return .cleanUpTranscript(book)
        case .deleteTranscript: return .deleteTranscript(book)
        case .goToSpokenPassage, .attachTranscript, .describePictures, .moveToLibrary, .reloadFromWeb: return nil
        }
    }
}

/// What Where Am I?'s value is made of, as the reader stands (the spec, under
/// "Where Am I?"): "The Battle, 12 minutes remaining in this heading, Page 112
/// of 300, 30 percent, 3 hours remaining".
struct PhoneWhereAmIParts: Equatable, Sendable {
    /// The heading being read, the Mac's location title; nil when there's
    /// none to name.
    var heading: String?
    /// The time left in that heading; nil when it spans nothing to measure.
    var remainingInHeading: TimeInterval?
    /// "Page 112 of 300", or "" while the reader screen's page setting is off
    /// or the book has fewer than two pages.
    var pageLabel: String
    /// An audiobook's place in its recording; nil for a text book.
    var timeIntoRecording: TimeInterval?
    /// How far through the book the place is, from 0 to 100.
    var percentComplete: Double
    /// The time left in the book.
    var timeRemaining: TimeInterval
    /// The speed the times count at, when the setting names it.
    var speed: ReaderTimeWording.ListeningSpeed?
    /// Whether the book rests at its end, finished.
    var isFinished: Bool
}

/// Everything the reader's controls say, for one moment of one book: a plain
/// value, so `PhoneReaderControls` can be tested on the Mac for every state.
///
/// `PhoneReaderModel` builds it from the reader's real cursor, once per turn
/// of the main queue, however many times VoiceOver asks (the engineering
/// review's F15).
struct PhoneReaderState: Equatable {
    /// The book's title.
    var bookTitle: String
    /// Whether the book is still loading.
    var isLoading: Bool
    /// Why the book couldn't load, or nil.
    var loadFailure: String?
    /// Whether the book plays, by the Mac's rule for Play: waiting counts.
    var isPlaying: Bool
    /// Whether it's an audiobook.
    var isAudioBook: Bool
    /// Whether it's an audiobook with a transcript, whose text Book content
    /// shows like any book's.
    var hasTranscript: Bool
    /// The steps Play, the skip buttons, and the AirPods move by.
    var steps: PhoneSkipPair
    /// Skip actions move by these steps, even when the buttons are hidden.
    var secondSteps: PhoneSkipPair
    var hidesSkips: Bool
    /// What the last paused move said, which Play's value holds until Play
    /// or the next move; nil when there's none.
    var moveWords: String?
    /// Whether Where Am I?'s spoken summary speaks now.
    var isWhereAmISpeaking: Bool
    /// What Where Am I?'s value says.
    var whereAmI: PhoneWhereAmIParts
    /// A text book's speed.
    var wordsPerMinute: Double
    /// An audiobook's speed, as a multiple of its recording's.
    var audioSpeed: Double
    /// Whether the place is near a bookmark, which Add bookmark then removes.
    var isNearBookmark: Bool
    /// How many bookmarks the book has.
    var bookmarkCount: Int
    /// The heading at the place, and its number among the book's headings.
    var headingPosition: HeadingPosition
    /// The sleep timer's status as the Mac speaks it, or "" with no timer.
    var sleepTimerStatus: String
    /// The page at the place, "Page 112 of 300", for Go To's value (FR50);
    /// "" in a book of fewer than two pages. Unlike Where Am I?'s page, it
    /// doesn't wait on the reader screen's page setting: Go To goes to pages.
    var goToPage: String = ""
    /// The time at the place, as Go To's Time field starts ("1:02:03"): the
    /// recording's for an audiobook, else at the book's listening speed
    /// (FR50).
    var goToTime: String = ""
    /// How the reader shows the book's text (FR78), which is Show text as's
    /// value: the choice in force for a text book, and Plain text for an
    /// audiobook, whose text is always plain.
    var textShownAs: BookContentMode = .plain
    /// How much of the formatted text shows at once (FR95), which is Show
    /// text by's value.
    var textShownBy: FormattedTextScope = .chapter
    /// Where the book stands in the Reading List while it is read from it
    /// (FR88), which Previous in Reading List and Next in Reading List say
    /// as their value; nil for a book not read from the list.
    var readingListPlace: ReadingListPlace?
    /// Whether the book's Book Info only shows (FU62): the book is an
    /// episode or article in its feed (`Book.hasReadOnlyBookInfo`), which
    /// Book Info's hint says, as the Mac's reader button's label does.
    var hasReadOnlyBookInfo: Bool = false
    /// Whether a feed, a folder, or the Reading List around the book has
    /// settings of its own, so that Speed's value says whose speed a step
    /// changes (FR23).
    var liesInAPlace: Bool = false
    /// The place whose speed a step changes; nil when it is the book's own.
    var playbackOwner: PlaybackLayer?
}
