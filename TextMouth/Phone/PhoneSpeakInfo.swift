import AVFoundation
import Foundation

// MARK: - Speak Info and Speak Full Info on the iPhone (FR86)

/// Says a book's, a folder's, or a feed's information on the iPhone, in the
/// Mac's words: Speak Info says the brief summary and Speak Full Info the
/// full one (`LibraryInfoWording`). A Library row offers both after its own
/// commands (`PhoneRowValue.offeredCommands`), and the reader offers both at
/// the end of its Book Actions menu and as that button's VoiceOver actions.
///
/// How a summary is said follows whether VoiceOver runs:
/// - **With VoiceOver on**, it is one announcement through `PhoneAnnouncer`,
///   which waits behind VoiceOver's own speech, so the words VoiceOver says
///   as a menu closes or an action is done are never cut off. Every press
///   says its summary: an announcement can't be stopped by the app.
/// - **With VoiceOver off**, it is spoken with the app's own voice at the
///   app's speed, as the Mac's Library speaks it (`LibraryInfoSpeaker`), and
///   a press follows the Mac's rule (`SummaryPress`): a second press stops
///   the summary speaking, and a press about something else speaks that in
///   its place. The reader does the same, where the Mac's reader only posts
///   an announcement nobody hears without VoiceOver.
///
/// Shared, and naming no UIKit, so the Mac's test host runs its tests; the
/// iPhone app tells the app's one speaker whether VoiceOver runs and how to
/// ask for the audio session at launch.
@MainActor
final class PhoneSpeakInfo {
    /// The app's one speaker, so a summary asked for in the reader takes the
    /// place of one the Library still speaks.
    static let shared = PhoneSpeakInfo()

    /// The two commands' summaries, in the Mac's order: Speak Info, then
    /// Speak Full Info.
    nonisolated static let details: [SummaryDetail] = [.brief, .full]

    /// The Mac's command for `detail`, whose name and keys the phone's has.
    nonisolated static func shortcut(of detail: SummaryDetail) -> ShortcutAction {
        switch detail {
        case .brief: return .speakInfo
        case .full: return .speakFullInfo
        }
    }

    /// The command's name for `detail`, the Mac's own: "Speak Info" or
    /// "Speak Full Info".
    static func title(of detail: SummaryDetail) -> String {
        shortcut(of: detail).title
    }

    /// Whether VoiceOver runs now. True until the iPhone app says how to
    /// ask, so a process that never says (a test host) announces, which it
    /// records, and never speaks aloud.
    var voiceOverRuns: @MainActor () -> Bool = { true }
    /// Whether the app's audio session may be active, asked before the
    /// app's own voice speaks; a refusal has been said by the one who
    /// answers (`PhoneAudioSession.audioMayStart()`).
    var audioMayStart: @MainActor () -> Bool = { true }

    /// Pauses the book that plays, if one does, and returns what resumes it
    /// (nil when nothing played): `PhoneSession.pauseBookForPreview`, as
    /// Preview Voice and Where Am I? pause it, so the app's voice never
    /// talks over a book. Nothing plays in a process that sets none.
    var pauseBook: PhoneSettingsVoicePreview.PauseBook = { nil }

    /// Told when the app's voice has finished with the audio session, after
    /// any book it paused has resumed: the app lets the session go unless a
    /// book plays, so another app's music can go on
    /// (`PhoneAudioSession.deactivateIfIdle()`), as the audio editor does.
    var audioEnded: @MainActor () -> Void = {}

    /// What resumes the book the summary being spoken paused, once it ends.
    private var resumeBook: (@MainActor () -> Void)?

    /// Says a summary behind VoiceOver's own speech.
    private let say: @MainActor (String) -> Void
    /// Says a summary behind VoiceOver's own speech after a menu has closed:
    /// later, since VoiceOver returns its focus to the menu's button and
    /// reads it a moment after the menu closes, which would cut off words
    /// already begun.
    private let sayAfterMenu: @MainActor (String) -> Void
    /// Speaks a summary with the app's own voice, while VoiceOver is off.
    private let speaker: LibraryInfoSpeaker

    /// A speaker saying through `say` with VoiceOver on, `PhoneAnnouncer`'s
    /// waiting announcement unless a test listens in, through `sayAfterMenu`
    /// for a press made from a menu, and speaking through `speaker` with it
    /// off.
    init(
        say: @escaping @MainActor (String) -> Void = { PhoneAnnouncer.say($0) },
        sayAfterMenu: @escaping @MainActor (String) -> Void = {
            PhoneAnnouncer.say($0, after: VoiceOverAnnouncer.afterSheetDelay)
        },
        speaker: LibraryInfoSpeaker = LibraryInfoSpeaker()
    ) {
        self.say = say
        self.sayAfterMenu = sayAfterMenu
        self.speaker = speaker
        speaker.onEnded = { [weak self] in self?.summaryEnded() }
    }

    /// Stops the summary the app's own voice is speaking, if one is, which
    /// resumes the book it paused.
    func stopSpeaking() {
        speaker.stop()
    }

    /// The summary the app's voice spoke has ended, stopped or finished:
    /// the book it paused plays on, once, and the audio session is let go
    /// unless that book plays.
    private func summaryEnded() {
        let resume = resumeBook
        resumeBook = nil
        resume?()
        audioEnded()
    }

    // MARK: - A Press

    /// Handles a press of Speak Info (`.brief`) or Speak Full Info (`.full`)
    /// about `subject`, which `subjectID` identifies.
    ///
    /// - Parameters:
    ///   - detail: The summary pressed for.
    ///   - subjectID: What the summary is about, by which the app's own
    ///     voice tells a press about something else from a second press.
    ///   - subject: The facts to word, gathered for `detail`.
    ///   - voice: The app's voice, for speech with VoiceOver off.
    ///   - wordsPerMinute: The app's speed, for the same.
    ///   - now: The moment the summary's dates are worded as of.
    ///   - afterMenu: Whether a menu's item was pressed, which closes the
    ///     menu: with VoiceOver on, the words then wait out the return of
    ///     VoiceOver's focus to the menu's button.
    /// - Returns: The words said, or nil when the press stopped a summary
    ///   speaking, or the audio session refused the app's voice.
    @discardableResult
    func press(
        _ detail: SummaryDetail,
        about subjectID: UUID,
        subject: LibraryInfoSubject,
        voice: AVSpeechSynthesisVoice?,
        wordsPerMinute: Double,
        now: Date = Date(),
        afterMenu: Bool = false
    ) -> String? {
        let subject = Self.onPhone(subject)
        if voiceOverRuns() {
            // A summary the app's voice began before VoiceOver was turned
            // on would talk over the announcement.
            speaker.stop()
            let words = LibraryInfoSpeaker.text(for: subject, detail: detail, now: now)
            (afterMenu ? sayAfterMenu : say)(words)
            return words
        }
        // A press that stops a summary needs no audio; one that would speak
        // asks for the session first, as a reader's Play does.
        guard speaker.isSpeaking || audioMayStart() else { return nil }
        // The book is paused by the first summary of a run only, as Preview
        // Voice does: one that takes the place of another speaks on, and
        // the book resumes when the last summary ends.
        if !speaker.isSpeaking {
            resumeBook = pauseBook()
        }
        return speaker.press(detail, about: subjectID, voice: voice, wordsPerMinute: wordsPerMinute, now: now) { _ in subject }
    }

    /// Handles a press of Speak Info or Speak Full Info on the Library row
    /// `row`, whose facts are gathered now from `library`, as the Mac
    /// gathers its selected row's, at `settings`' speeds and in its voice.
    /// A row whose book, folder, or feed has gone since it was drawn says
    /// its own words (its VoiceOver label), never nothing.
    ///
    /// - Returns: The words said, or nil when nothing was (a sentence's row,
    ///   or a press that stopped the summary speaking).
    @discardableResult
    func press(
        _ detail: SummaryDetail,
        onRow row: PhoneRowValue,
        in library: LibraryViewModel,
        settings: SettingsViewModel,
        fromReadingList: Bool = false,
        now: Date = Date(),
        afterMenu: Bool = false
    ) -> String? {
        guard let found = Self.subject(
            of: row,
            detail: detail,
            in: library,
            wordsPerMinute: settings.wordsPerMinute,
            defaultAudioSpeed: settings.defaultAudioSpeed,
            fromReadingList: fromReadingList,
            now: now
        ) else { return nil }
        return press(
            detail,
            about: found.id,
            subject: found.subject,
            voice: settings.selectedVoice,
            wordsPerMinute: settings.wordsPerMinute,
            now: now,
            afterMenu: afterMenu
        )
    }

    // MARK: - The Facts

    /// `subject` as the iPhone says it: without the two notes of a book's
    /// full summary that name what only the Mac has, "Kept on this Mac" and
    /// "Open in a reader window". Every other fact is said as the Mac says
    /// it.
    nonisolated static func onPhone(_ subject: LibraryInfoSubject) -> LibraryInfoSubject {
        guard case .book(var book) = subject else { return subject }
        book.isKeptOnThisMac = false
        book.isOpenInWindow = false
        return .book(book)
    }

    /// The facts of the Library row `row` as `library` holds them now, with
    /// the identity its summary is tied to: the Mac's own facts for a book,
    /// a folder (a feed's folder is its feed's), and a feed, and for a
    /// feed's item what its row says and does, as the Mac's item row gives
    /// them (`FeedItemInfoFacts.init(_:feedTitle:)`). A row whose book,
    /// folder, or feed has gone since it was drawn has its own label as its
    /// facts. Nil for a row that describes nothing (a sentence).
    ///
    /// - Parameters:
    ///   - detail: The summary the facts are for: only the full one says a
    ///     book's file size, so only it measures the file.
    ///   - wordsPerMinute: The reading speed times left are estimated at.
    ///   - defaultAudioSpeed: The speed of an audiobook with none of its own.
    ///   - fromReadingList: Whether the row is the Reading List's, whose own
    ///     speed then counts for the time left (FR23).
    static func subject(
        of row: PhoneRowValue,
        detail: SummaryDetail,
        in library: LibraryViewModel,
        wordsPerMinute: Double,
        defaultAudioSpeed: Double,
        fromReadingList: Bool = false,
        now: Date = Date()
    ) -> (id: UUID, subject: LibraryInfoSubject)? {
        let feedFolders = LibraryFeedFolders.following(library.feeds)
        /// The Mac's facts of `infoRow`, one of the rows it has facts for.
        func macFacts(of infoRow: LibraryInfoRow) -> (id: UUID, subject: LibraryInfoSubject) {
            let subject = LibraryInfoSubject(
                infoRow,
                library: library,
                feedFolders: feedFolders,
                wordsPerMinute: wordsPerMinute,
                defaultAudioSpeed: defaultAudioSpeed,
                cloudStates: .shared,
                keptBooks: .shared,
                measuresFileSize: detail == .full,
                fromReadingList: fromReadingList,
                now: now
            )
            return (id: infoRow.id, subject: subject)
        }
        /// What a row whose record has gone since it was drawn says: the
        /// row's own words, as the Mac says a feed's row's own facts then
        /// (`FeedInfoFacts.init(_:)`), never silence.
        func ownWords(_ id: UUID) -> (id: UUID, subject: LibraryInfoSubject) {
            (id: id, subject: .feedItem(FeedItemInfoFacts(rowLabel: row.label, opening: "", feedTitle: nil)))
        }
        switch row.id {
        case .book(let bookID):
            return library.bookByID(bookID).map { macFacts(of: .book($0)) } ?? ownWords(bookID)
        case .folder(let folderID):
            return library.library.folders.first(where: { $0.id == folderID }).map { macFacts(of: .folder($0)) } ?? ownWords(folderID)
        case .feed(let feedID):
            return FeedInfoFacts.of(feedID: feedID, center: feedFolders.center, now: now)
                .map { (id: feedID, subject: LibraryInfoSubject.feed($0)) } ?? ownWords(feedID)
        case .feedItem(let feedID, let itemID):
            let facts = FeedItemInfoFacts(
                rowLabel: row.label,
                opening: row.hint ?? "",
                feedTitle: feedFolders.center.store.record(of: feedID)?.feed.title
            )
            return (id: FeedItemRowContent.selectionID(feedID: feedID, itemID: itemID), subject: .feedItem(facts))
        case .note:
            return nil
        }
    }
}

// MARK: - What a Library Row Offers

extension PhoneLibraryOffer {
    /// Speak Info and Speak Full Info, which every row that describes
    /// something offers after its own commands, under the Mac's names.
    @MainActor
    static var speakInfoCommands: [Command] {
        PhoneSpeakInfo.details.map { Command(action: .spokenInfo($0), title: PhoneSpeakInfo.title(of: $0)) }
    }
}

extension PhoneRowValue {
    /// Everything the row offers, in order, as its VoiceOver actions and its
    /// context menu list them: its own commands, then Speak Info and Speak
    /// Full Info (FR86). A sentence's row offers nothing.
    @MainActor
    var offeredCommands: [PhoneLibraryOffer.Command] {
        kind == .note ? commands : commands + PhoneLibraryOffer.speakInfoCommands
    }
}
