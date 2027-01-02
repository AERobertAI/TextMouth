import SwiftUI
import UIKit

/// What each reader sheet shows: the reader's panels, each rebuilt for the
/// phone over the reader's own functions and the Mac's words (the iPhone
/// interface spec, from "The Bookmarks sheet" to "The Book Settings sheet").
///
/// It takes the reader as a plain value, never observed, so no sheet redraws
/// as the book plays. The reader's screen presents it through
/// `PhoneReaderSheet`, and returns focus to the control that opened it in
/// its `onDismiss`; what a sheet leaves to say once it has closed is said
/// from here, a moment after that, by `PhoneSheetFarewell`.
struct PhoneReaderSheetContent: View {
    /// The sheet to show.
    let sheet: PhoneReaderSheet
    /// The reader the sheet is over.
    let reader: ReaderViewModel
    /// These two sheets keep their book through an automatic advance.
    /// Store the row and its selection, never an old reader to write through.
    struct Subject {
        let book: Book
        let readerID: UUID
        let fromReadingList: Bool
        let info: LibraryBookInfo
        var selectedText: String?

        /// Preserve the source of the selection and the Reading List
        /// settings without retaining a reader that may close.
        @MainActor
        init(_ book: Book, from reader: ReaderViewModel, info: LibraryBookInfo = .simple) {
            self.book = book
            readerID = reader.readerID
            fromReadingList = reader.isOpenedFromReadingList
            self.info = info
        }
    }
    /// The book chosen for Book Settings or Export.
    var subject: Subject? = nil
    /// Tells the session a jump from a sheet moved the book, so it counts as
    /// opened.
    let noteJumped: @MainActor () -> Void
    /// Plays the reader's book for a sleep timer, once it has loaded
    /// (`PhoneReaderModel.playScreenBookUnlessUnderWay(ifItIs:)`).
    let playBook: @MainActor () -> Void
    /// The library whose book Export takes.
    let library: LibraryViewModel
    /// Pauses the book that plays for Book Settings' Preview Voice
    /// (`PhoneSession.pauseBookForPreview`).
    let pauseBookForPreview: VoicePreview.PauseBook?
    /// Begins a hold that keeps the app running while an export does, and
    /// returns what ends it (`PhoneSession.beginHold`).
    let beginHold: @MainActor (_ name: String) -> (@MainActor () -> Void)

    /// What the sheet leaves to say, and to start, once it has closed.
    @State private var farewell = PhoneSheetFarewell()
    /// Closes the sheet.
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        panel
            // The book ended under the sheet, and the next one has the screen. Bookmarks closes by itself, after a note.
            .onChange(of: ObjectIdentifier(reader)) {
                if sheet.closesWithItsBook, sheet != .bookmarks { dismiss() }
            }
            // A sheet's content disappears as the sheet finishes closing,
            // when the reader's screen has been asked to put focus back.
            .onDisappear {
                // Timer words can start playback. Preserve that single
                // bounded wait even if VoiceOver reports an interruption.
                switch sheet {
                case .headings, .search, .goTo, .bookmarks:
                    farewell.sheetDidClose(whileCurrent: PhoneAnnouncer.atPlace(of: reader))
                default:
                    farewell.sheetDidClose()
                }
            }
    }

    /// The panel `sheet` names.
    @ViewBuilder
    private var panel: some View {
        switch sheet {
        case .headings:
            PhoneHeadingsSheet(reader: reader, farewell: farewell, noteJumped: noteJumped)
        case .search:
            PhoneSearchSheet(reader: reader, farewell: farewell, noteJumped: noteJumped)
        case .goTo:
            PhoneGoToSheet(reader: reader, farewell: farewell, noteJumped: noteJumped)
        case .bookmarks:
            PhoneBookmarksSheet(reader: reader, farewell: farewell, noteJumped: noteJumped)
        case .sleepTimer:
            PhoneSleepTimerSheet(reader: reader, farewell: farewell, playBook: playBook)
        case .bookInfo:
            // A reader closed by automatic advance has saved its place
            // and let go of its content. Use the Library's path for its
            // book. The same sheet keeps its draft if it was open already.
            if let subject {
                BookSettingsSheet(BookSettingsModel(
                    book: subject.book, library: library, settings: reader.settingsViewModel, info: subject.info,
                    reader: reader.readerID == subject.readerID && !reader.hasClosed ? reader : nil,
                    fromReadingList: subject.fromReadingList, pauseBook: pauseBookForPreview
                ))
            }
        case .export:
            // Never substitute the next book for a missing selection.
            if let subject {
                PhoneExportSheet(
                    books: [subject.book], library: library, fromReadingList: subject.fromReadingList,
                    selectedText: subject.selectedText, beginHold: beginHold
                )
            }
        case .navigationUnit:
            // The Navigation unit's list is the reader's slice's, through
            // `PhoneChoiceSheet`; this shows its name, the Mac's, until then.
            PhoneUnbuiltSheet(title: PhoneReaderVocabulary.navigationUnit)
        }
    }
}

// MARK: - What a sheet leaves to do

/// What a reader sheet leaves to say once it has closed, and, for the sleep
/// timer, the book to start after the words (the spec, "Focus on arrival and
/// return" and "The Sleep Timer sheet").
///
/// VoiceOver hears a sheet close and lands on the control it returns to, and
/// either would cut off words posted with the closing. So the words wait for
/// the Mac's moment after a sheet closes (`VoiceOverAnnouncer.afterSheetDelay`,
/// longer than the reader's 0.35 seconds before returning focus), and are
/// said at iOS's low priority, which Apple's header says is "queued and spoken
/// when other speech utterances have completed" (`PhoneAnnouncer.say`).
/// Jump and Add Bookmark results can be retried while still current.
/// A book to start waits for that joined announcement to finish, or for
/// `PhoneSleepTimerModel.longestWaitBeforePlaying`, whichever comes first.
///
/// VoiceOver's finish notice does come for an announcement SwiftUI posted
/// (measured on iOS 27.2, B85). Words posted that moment after a sheet closed
/// were still cut off there as VoiceOver landed on the screen. Voice choice
/// values already read on return and timers are deliberately single posts.
@MainActor
final class PhoneSheetFarewell {
    /// The words to say once the sheet has closed, in order.
    private var sentences: [String] = []
    /// What starts the book once they're said, if anything.
    private var bookStart: (@MainActor () -> Void)?

    /// Keeps `words` to say once the sheet has closed, after any kept before.
    func keep(_ words: [String]) {
        sentences += words.filter { !$0.isEmpty }
    }

    /// Keeps `start` to run once the words kept have been said.
    func keepStartingTheBook(_ start: @escaping @MainActor () -> Void) {
        bookStart = start
    }

    /// The sheet has closed: says the words kept, a moment later, and then
    /// starts the book if asked. Runs once; nothing kept, nothing done.
    func sheetDidClose(whileCurrent isCurrent: (@MainActor () -> Bool)? = nil) {
        let words = sentences
        let start = bookStart
        sentences = []
        bookStart = nil
        guard !words.isEmpty || start != nil else { return }
        VoiceOverAnnouncer.afterSheetCloses {
            if start == nil, let isCurrent, let spoken = PhoneAnnouncer.joined(words) {
                PhoneAnnouncer.sayResult(spoken, isCurrent: isCurrent)
            } else {
                Self.say(words, thenRun: start)
            }
        }
    }

    /// Says `words` now, in order, as one joined announcement, then runs
    /// `start` once VoiceOver finishes that announcement (or after
    /// `longestWait`, whichever comes first): at once when nothing is left to
    /// say or while VoiceOver isn't running, since nothing is spoken.
    /// For a sheet that stays open, as the sleep timer does when Settings
    /// say so, as well as for one that has closed.
    static func say(
        _ words: [String],
        thenRun start: (@MainActor () -> Void)?,
        voiceOverRunning: Bool = UIAccessibility.isVoiceOverRunning,
        atMost longestWait: TimeInterval = PhoneSleepTimerModel.longestWaitBeforePlaying,
        notificationCenter: NotificationCenter = .default
    ) {
        // The finish notice names the whole announcement, including any stops
        // added between sentences. Wait for the same string we post.
        guard let spoken = PhoneAnnouncer.joined(words) else {
            start?()
            return
        }
        PhoneAnnouncer.say(spoken)
        guard let start else { return }
        guard voiceOverRunning else {
            start()
            return
        }
        PhoneAnnouncementWait.run(
            { _ in start() }, after: spoken, atMost: longestWait, notificationCenter: notificationCenter
        )
    }
}

// MARK: - Not yet built

/// A sheet the panels haven't built yet: its title, and Close.
private struct PhoneUnbuiltSheet: View {
    /// The sheet's title.
    let title: String
    /// Closes the sheet.
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Text(title)
                .phoneSheetEscape { dismiss() }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    PhoneSheetButton(title: CommonWording.close) { dismiss() }
                }
        }
    }
}
