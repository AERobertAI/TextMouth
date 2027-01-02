import AVFoundation
import Combine
import SwiftUI
import TextMouthBase
import TextMouthParsers

/// What Book Settings (FR112) shows of one book, and changes: the same on the
/// Mac and the iPhone, opened from the Library or over a reader.
///
/// Every choice is kept as it is made. The voice, speed, and pitch go through
/// the reader that has the book open, wherever the sheet was opened from, and
/// into the library's record while none has (`BookPlayback`). Only the text
/// fields wait for a Save, in a sheet of their own.
@MainActor
final class BookSettingsModel: ObservableObject {
    /// What the sheet draws. It is read again after every change of the
    /// library, the settings, and the reader, and published only when it
    /// differs: a reader tells of a change about once a second while it plays
    /// (PERF30).
    struct Shown: Equatable {
        /// The headings and their rows.
        let layout: BookSettingsLayout
        /// Whether a place around the book has settings of its own.
        let liesInAPlace: Bool
        /// The place that keeps what is changed; nil for the book itself.
        let owner: PlaybackLayer?
        /// The voice that reads the book, by its identifier; empty for none.
        let voiceID: String
        /// Where each of the book's sliders stands.
        let values: [PlaybackScopeSlider: Double]
        /// The book's pause and the value its first slider stop follows.
        let headingPause: Double
        let globalHeadingPause: Double
        /// What happens when the book ends, and whether the book itself says so.
        let endOfBook: EndOfBookBehavior
        let hasOwnEndOfBook: Bool
        /// The global audio speed and pitch, which an audiobook's Reset names.
        let defaultAudioSpeed: Double
        let defaultAudioPitch: Double
        /// Whether the book has a voice, speed, or pitch of its own to reset.
        let canReset: Bool
        /// Whether the book is being read again with another choice.
        let isReadingAgain: Bool
        /// Whether its chapter names are being changed.
        let isNaming: Bool
    }

    /// The book as the sheet opened with it.
    let openedBook: Book
    /// The library that keeps the book.
    let library: LibraryViewModel
    /// The reader the sheet is over; nil in the Library.
    weak var reader: ReaderViewModel?
    /// What the book's file is read with, and reading it again.
    let reread: BookInfoRereadModel
    /// Where the book's transcript came from, and its Narrator or Text.
    let transcript: TranscriptBookInfoModel
    /// A talking book's chapter names (FMT63).
    let chapterNames: ChapterNamesModel
    /// How many kept copies the book has, and their size (FU104); nil for
    /// none, and until they are counted.
    @Published private(set) var keptCopies: String?
    /// What the sheet draws now.
    @Published private(set) var shown: Shown

    /// What was read of the book's file before the sheet opened in the
    /// Library; a reader has read its own.
    private let read: LibraryBookInfo
    /// Whether the file of a reader's book is only in the cloud, once that is
    /// known: the reader can read the book from its text cache alone.
    private var isCloudOnly = false
    /// The book while no reader has it open.
    private let closedBook: ClosedBookPlayback
    /// The installed voices, described once.
    @Published private var voices: [VoiceOption]
    /// The language the listener chose to list voices of; nil until they do.
    @Published private var chosenLanguage: String?
    /// Where the installed voices are listed.
    private let catalog: VoiceCatalog
    /// Speaks Preview Voice.
    private let preview: VoicePreview
    /// Hears the library, the settings, and the sync change.
    private var subscriptions = Set<AnyCancellable>()
    /// The open reader that is listened to, and its changes.
    private weak var followedReader: ReaderViewModel?
    private var readerChanges: AnyCancellable?

    /// Book Settings of `book` in the Library, or, with `reader`, over it.
    /// - Parameters:
    ///   - info: What was read of the book's file; a reader's own counts.
    ///   - fromReadingList: Whether the book is seen in the Reading List, whose
    ///     own voice and speed then count.
    ///   - pauseBook: Pauses the book that plays for Preview Voice, on the
    ///     iPhone.
    init(
        book: Book, library: LibraryViewModel, settings: SettingsViewModel, info: LibraryBookInfo = .simple,
        reader: ReaderViewModel? = nil, fromReadingList: Bool = false,
        pauseBook: VoicePreview.PauseBook? = nil,
        catalog: VoiceCatalog = .shared, voiceLookup: VoiceLookup = .standard
    ) {
        openedBook = book
        self.library = library
        self.reader = reader
        self.catalog = catalog
        read = info
        let reread = BookInfoRereadModel(book: book, library: library)
        self.reread = reread
        let transcript = TranscriptBookInfoModel(chosen: { [weak library] in library?.workKept($0) })
        self.transcript = transcript
        let chapterNames = ChapterNamesModel(book: book, library: library)
        self.chapterNames = chapterNames
        let closedBook = ClosedBookPlayback(
            book, in: library, settings: settings, fromReadingList: fromReadingList, voiceLookup: voiceLookup
        )
        self.closedBook = closedBook
        #if os(iOS)
        preview = VoicePreview(pauseBook: pauseBook, audioMayStart: { PhoneAudioSession.shared.audioMayStart() })
        #else
        preview = VoicePreview(pauseBook: pauseBook)
        #endif
        voices = VoiceOption.offered(by: catalog)
        let openReader = reader ?? library.openReaders.reader(of: book.id)
        let playback: any BookPlayback = openReader ?? closedBook
        shown = Self.shown(
            playback, info: Self.info(of: reader, isCloudOnly: false, read: info, book: playback.book),
            transcript: transcript, reread: reread, chapterNames: chapterNames
        )

        follow(library.objectWillChange)
        follow(settings.objectWillChange)
        follow(transcript.objectWillChange)
        follow(reread.objectWillChange)
        follow(chapterNames.objectWillChange)
        follow(BookCloudStates.shared.objectWillChange)
        catalog.didList.map { VoiceOption.offered(by: catalog) }.assign(to: &$voices)
        catalog.loadIfNeeded()
        followTheReader()
    }

    // MARK: - What Counts Now

    /// What reads and keeps the book's voice, speed, and pitch now.
    private var playback: any BookPlayback { openReader ?? closedBook }

    /// The reader that has the book open: the sheet's own, or another.
    private var openReader: ReaderViewModel? {
        reader ?? library.openReaders.reader(of: openedBook.id)
    }

    /// The book as it is now.
    var book: Book { playback.book }

    /// What is known of the book's file, with the library's own edits.
    var info: LibraryBookInfo { Self.info(of: reader, isCloudOnly: isCloudOnly, read: read, book: book) }

    /// What `reader` has read of its book's file, or else `read` with what
    /// `book` keeps now laid over it, as an edit in the sheet changes it.
    private static func info(
        of reader: ReaderViewModel?, isCloudOnly: Bool, read: LibraryBookInfo, book: Book
    ) -> LibraryBookInfo {
        guard let reader else { return read.withEdits(of: book) }
        if let metadata = reader.epubMetadata { return LibraryBookInfo.epub(metadata, isCloudOnly: isCloudOnly).withEdits(of: book) }
        if let metadata = reader.audioMetadata { return LibraryBookInfo.audio(metadata, isCloudOnly: isCloudOnly).withEdits(of: book) }
        return .simple
    }

    /// What the sheet draws for `playback`'s book.
    private static func shown(
        _ playback: any BookPlayback, info: LibraryBookInfo, transcript: TranscriptBookInfoModel, reread: BookInfoRereadModel,
        chapterNames: ChapterNamesModel
    ) -> Shown {
        var book = playback.book
        // Only the library is told that a book was opened: the copy an open
        // reader keeps still has the time before, or none.
        book.lastOpened = playback.libraryViewModel.bookByID(book.id)?.lastOpened ?? book.lastOpened
        let liesInAPlace = !playback.playbackLayers.isEmpty
        let layout = BookSettingsLayout(
            of: book, info: info, feedTitle: playback.libraryViewModel.feedTitle(of: book),
            transcriptLine: transcript.line, offersNarration: transcript.offersNarration,
            liesInAPlace: liesInAPlace, syncIsOn: BookCloudStates.shared.syncIsOn,
            offersChapterNames: chapterNames.offer != nil
        )
        let sliders = PlaybackScopeSlider.of(PlaybackKind(of: book))
        return Shown(
            layout: layout, liesInAPlace: liesInAPlace, owner: playback.playbackOwner,
            voiceID: playback.voiceInUse?.identifier ?? "",
            values: Dictionary(uniqueKeysWithValues: sliders.map { ($0, playback.value(of: $0)) }),
            headingPause: book.ownHeadingPause ?? SettingsPolicy.inheritHeadingPause,
            globalHeadingPause: playback.settingsViewModel.headingPauseSeconds,
            endOfBook: playback.effectiveEndOfBookBehavior, hasOwnEndOfBook: book.localEndOfBookBehavior != nil,
            defaultAudioSpeed: playback.settingsViewModel.defaultAudioSpeed,
            defaultAudioPitch: playback.settingsViewModel.defaultAudioPitch,
            canReset: playback.hasLocalSettings, isReadingAgain: reread.isReadingAgain, isNaming: chapterNames.isWorking
        )
    }

    /// Reads everything again after each of `changes`: on the main queue's next
    /// turn, since a change is told before it is stored.
    private func follow(_ changes: some Publisher<Void, Never>) {
        changes.receive(on: DispatchQueue.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
            .store(in: &subscriptions)
    }

    /// Reads everything again, and publishes what differs.
    private func refresh() {
        followTheReader()
        let latest = Self.shown(playback, info: info, transcript: transcript, reread: reread, chapterNames: chapterNames)
        if latest != shown { shown = latest }
    }

    /// Listens to the reader that has the book open, once it is another: a
    /// reader can open or close the book while the sheet is up.
    private func followTheReader() {
        let current = openReader
        guard current !== followedReader else { return }
        followedReader = current
        readerChanges = current?.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
    }

    // MARK: - What Is Read as the Sheet Opens

    /// Reads what the rows about the book's file need, off the main actor, so
    /// that the sheet never waits on a large file.
    func load() async {
        async let transcript: Void = transcript.load(for: openedBook)
        async let file: Void = lookAtTheReadersFile()
        async let names: Void = chapterNames.load()
        await reread.load()
        await transcript
        await file
        await names
    }

    /// Learns whether the file of a reader's book is only in the cloud. The
    /// Library's sheet opened knowing it.
    private func lookAtTheReadersFile() async {
        guard reader != nil else { return }
        isCloudOnly = await LibraryBookInfoReader.system.isCloudOnly(openedBook)
        refresh()
    }

    /// Counts the kept copies, as the sheet opens, after the book was read
    /// again, and once their list has closed.
    func countKeptCopies() async {
        let counted = await KeptCopiesModel.summary(of: openedBook)
        if !Task.isCancelled { keptCopies = counted }
    }

    // MARK: - Voice, Speed, and Pitch

    /// When the iPhone says what a change has to say. On the Mac VoiceOver
    /// hears it at once, as it does from the reader's own commands.
    private enum Moment {
        /// Not at all: VoiceOver reads the control's new value itself.
        case never
        /// Once the list of choices has closed.
        case afterTheList
        /// As the button is pressed.
        case now
    }

    /// Makes `change`, and shows what came of it.
    private func change(saying moment: Moment, _ change: (any BookPlayback) -> Void) {
        #if os(iOS)
        let words = VoiceOverAnnouncer.collectingAnnouncements { change(playback) }.map(\.message)
        switch moment {
        case .never: break
        case .afterTheList: words.forEach { VoiceOverAnnouncer.announceAfterSheetCloses($0, from: nil) }
        case .now: PhoneAnnouncer.say(inOrder: words)
        }
        #else
        change(playback)
        #endif
        refresh()
    }

    /// Whether the book keeps a voice, speed, and pitch of its own although a
    /// place around it has some.
    var keepsOwn: Bool {
        get { shown.owner == nil }
        set { change(saying: .never) { $0.keepsOwnPlayback = newValue } }
    }

    /// Where `slider` stands.
    func value(of slider: PlaybackScopeSlider) -> Double {
        shown.values[slider] ?? slider.rule.defaultValue
    }

    /// Moves `slider`, once it is somewhere else.
    func set(_ slider: PlaybackScopeSlider, to value: Double) {
        guard value != self.value(of: slider) else { return }
        change(saying: .never) { $0.set(slider, to: value) }
    }

    /// Whose settings these are, for the hint of the control VoiceOver lands on
    /// as the sheet opens: it stands below the line that says so.
    var openingHint: String? {
        shown.liesInAPlace ? PlaybackScopeWording.changesAreFor(shown.owner) : nil
    }

    /// The installed voices, with the one in use among them even while the
    /// voices are still being listed, so that no control stands on nothing.
    private var offeredVoices: [VoiceOption] {
        guard !shown.voiceID.isEmpty, !voices.contains(where: { $0.identifier == shown.voiceID }),
              let voice = playback.voiceInUse else { return voices }
        return [VoiceOption(voice)] + voices
    }

    /// Whether there is no voice at all, which is known only once they have
    /// been listed.
    var hasNoVoices: Bool { catalog.isLoaded && offeredVoices.isEmpty }

    /// The language the voices are listed for, by its two letters, or "" for
    /// every one: that of the voice in use, until the listener chooses.
    var language: String {
        get { chosenLanguage ?? offeredVoices.first { $0.identifier == shown.voiceID }?.languageCode ?? "" }
        set { chosenLanguage = newValue }
    }

    /// The Language choices.
    var languageChoices: [LabeledChoice<String>] { offeredVoices.languageChoices() }

    /// The Voice choices: those of `language`, and the voice in use.
    var voiceChoices: [LabeledChoice<String>] {
        offeredVoices.of(language: language, keeping: shown.voiceID).map { LabeledChoice(id: $0.identifier, label: $0.choiceLabel) }
    }

    /// The voice in use, by its identifier.
    var voiceID: String {
        get { shown.voiceID }
        set {
            guard newValue != voiceID, let voice = playback.voiceLookup.answeredVoice(.identifier(newValue)) else { return }
            change(saying: .afterTheList) { $0.setLocalVoice(voice) }
        }
    }

    /// Speaks a sample in the voice, speed, and pitch in use.
    func previewVoice() {
        let utterance = AVSpeechUtterance(string: BookSettingsWording.previewSentence)
        utterance.voice = playback.voiceInUse
        utterance.rate = SpeechService.rateForWPM(value(of: .speed))
        utterance.pitchMultiplier = Float(SpeechService.clampedPitch(value(of: .pitch)))
        preview.speak(utterance)
    }

    /// Stops a sample still speaking as the sheet closes, so that a book it
    /// paused plays on.
    func stopPreview() { preview.stop() }

    /// A pause always belongs to the book, even when its folder sets the speed.
    var headingPause: Double {
        get { shown.headingPause }
        set {
            guard let value = SettingsPolicy.localHeadingPause(newValue), value != headingPause else { return }
            openReader?.book.localHeadingPause = value
            library.updateBook(id: openedBook.id) { $0.localHeadingPause = value }
            refresh()
        }
    }

    /// The book's own choice for when it ends; nil while it has none.
    var ownEndOfBook: EndOfBookBehavior? {
        get { shown.hasOwnEndOfBook ? shown.endOfBook : nil }
        set { change(saying: .afterTheList) { $0.setLocalEndOfBookBehavior(newValue) } }
    }

    /// Makes the book's voice, speed, and pitch the global ones.
    func saveToGlobal() { change(saying: .now) { $0.saveSettingsToGlobal() } }

    /// Has the book follow the global ones again.
    func reset() { change(saying: .now) { $0.resetToGlobalSettings() } }

    #if os(macOS)
    // MARK: - Edit Details…

    /// Saves an EPUB's details as they were typed, over a reader through the
    /// reader, which shows them at once. VoiceOver hears what came of it from
    /// the editor, which stays open when nothing was saved.
    func save(_ edited: EPUBMetadata, openedAs opened: EPUBMetadata, writingToFile: Bool) -> OperationOutcome {
        // Writing an EPUB only in the cloud would download it first while the
        // interface waited.
        if let refusal = LibraryBookInfo.writeRefusal(isCloudOnly: info.isCloudOnly, writesToFile: writingToFile) {
            VoiceOverAnnouncer.announce(refusal)
            return .failure(refusal)
        }
        if let reader { return reader.saveEPUBMetadata(edited, openedAs: opened, writeToFile: writingToFile) }
        // The library's copy of the EPUB is written first when asked, and
        // nothing changes if that fails (TODO A09).
        let save = library.saveEPUBMetadata(edited, openedAs: opened, for: book, writingToFile: writingToFile)
        VoiceOverAnnouncer.announce(save.message)
        return save.outcome
    }

    /// Saves an audiobook's details, as compared with what the editor opened
    /// with, so that only what was typed is recorded as edited by hand.
    func save(_ edited: AudioMetadata, openedAs opened: AudioMetadata) {
        if let reader {
            reader.saveAudioMetadata(edited, openedAs: opened)
        } else {
            library.saveDetails(Book.MetadataEdit(opened: opened, saved: edited), of: openedBook)
        }
    }
    #endif
}

private extension LibraryBookInfo {
    /// The same, with what the library keeps of `book` now laid over it.
    func withEdits(of book: Book) -> LibraryBookInfo {
        switch self {
        case .epub(let metadata, let isCloudOnly): .epub(book.mergingEditableEPUBMetadata(metadata), isCloudOnly: isCloudOnly)
        case .audio(let metadata, let isCloudOnly): .audio(book.mergingEditableAudioMetadata(metadata), isCloudOnly: isCloudOnly)
        case .simple: .simple
        }
    }
}
