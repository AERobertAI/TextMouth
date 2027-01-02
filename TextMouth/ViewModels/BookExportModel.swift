#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Combine
import Foundation
import os
import SwiftUI
import TextMouthBase
import TextMouthExport
import TextMouthParsers

// MARK: - The Export Setting

/// The preferences Export keeps (FR05), each defined once with its key and
/// stored form, for the settings model and config.json to share.
enum BookExportPreferences {
    /// Whether the reader's toolbar shows an Export button. Off until the
    /// user turns it on in Playback settings or config.json; File > Export…
    /// and the library's context menu are always there.
    static let showInReaderToolbar = StoredPreference.flag("showExportInReaderToolbar", default: false)
}

// MARK: - How Far an Export Is

/// How far through the chapters of the text file under way an export is (DR23):
/// `done` of its `total` chapters are read into it.
struct BookExportChapter: Equatable, Sendable {
    let done: Int
    let total: Int
}

/// How far an export is: `done` of its `total` files written, and, while a
/// text conversion of several chapters works, its chapter, or, while audio is
/// converted (FMT30), how much of the file under way is, from 0 to 1.
struct BookExportProgress: Equatable, Sendable {
    let done: Int
    let total: Int
    var chapter: BookExportChapter?
    var audio: Double?

    /// How much of a text file's part of the bar its chapters fill; writing
    /// the file, braille's translation among it, fills the rest.
    static let chapterShare = 0.5

    /// The file under way's part that is done: `audio` of an audio file, or, of
    /// a text file, from 0 to `chapterShare`.
    static func part(of chapter: BookExportChapter?, audio: Double? = nil) -> Double {
        if let audio { return audio }
        guard let chapter, chapter.total > 0 else { return 0 }
        return chapterShare * Double(chapter.done) / Double(chapter.total)
    }
}

// MARK: - One Checkbox

/// One checkbox of the Export dialog: a kind, with what the books chosen
/// hold of it.
struct BookExportChoice: Equatable, Identifiable {
    /// The kind the checkbox exports.
    let kind: BookExportKind
    /// The books' items of this kind, in the order of the books.
    let items: [BookExportItem]
    /// How many books the dialog exports from.
    let bookCount: Int

    var id: BookExportKind { kind }

    /// The items that can be exported now: those on this Mac (FR02).
    var availableItems: [BookExportItem] {
        items.filter { !$0.isInCloud }
    }

    /// Whether anything of this kind can be exported now; the checkbox is
    /// unavailable otherwise.
    var isAvailable: Bool {
        !availableItems.isEmpty
    }

    /// How many of the items are only in the cloud.
    var inCloudCount: Int {
        items.count - availableItems.count
    }

    /// The checkbox's label, which the screen shows and VoiceOver speaks
    /// (`BookExportWording.choiceLabel`).
    var label: String {
        label(convertedTo: nil)
    }

    /// The checkbox's label while its text is converted to the writer named
    /// `conversionName` (nil: as it is), as in "Text as HTML, about 12 KB",
    /// or while its transcript is written as `transcriptConversionName`, a
    /// format of captions or a text writer (FMT23; nil: as TextMouth keeps
    /// it), as in "Transcript as WebVTT". `isJoined` is whether an audiobook's
    /// tracks become one file (FMT30), so that no more is counted.
    func label(
        convertedTo conversionName: String?,
        transcriptAs transcriptConversionName: String? = nil,
        isJoined: Bool = false
    ) -> String {
        let available = availableItems
        return BookExportWording.choiceLabel(
            kind: kind,
            bookCount: bookCount,
            availableItemCount: available.count,
            fileCount: isJoined ? available.count : available.reduce(0) { $0 + $1.files.count },
            byteCount: available.reduce(0) { $0.clampedPlus($1.byteCount) },
            inCloudCount: inCloudCount,
            convertedTo: conversionName,
            transcriptAs: transcriptConversionName
        )
    }

    /// The choices `offers` give: one for each kind any of their books
    /// holds, in the dialog's order. Spoken audio (FMT43) is offered for one
    /// book alone, since its range and sliders are that book's.
    static func choices(for offers: [BookExportOffer]) -> [BookExportChoice] {
        BookExportKind.allCases.compactMap { kind in
            if kind == .spokenAudio && offers.count != 1 { return nil }
            // An empty folder of tracks contributes to the missing notice,
            // never to a checkbox that promises a file.
            let items = offers.compactMap { $0.item(kind) }.filter { !$0.hasOnlyMissingTracks }
            return items.isEmpty ? nil : BookExportChoice(kind: kind, items: items, bookCount: offers.count)
        }
    }
}

// MARK: - One Choice of the Convert To Picker

/// One choice of the Convert to picker (FMT18): Markdown, the export without
/// a conversion, or a text writer. Beside the Transcript checkbox (FMT23):
/// JSON and Markdown, the export without a conversion, a text writer for the
/// transcript's text, or a format of captions. Beside Audio (FMT30): the
/// audio unchanged, or a format of the audio editor's.
struct BookExportConversionChoice: Identifiable, Equatable {
    /// The writer's `id`, or `TextExportWriters.markdownID` for Markdown;
    /// beside Transcript, also `TranscriptExportFormat.jsonAndMarkdownChoiceID`
    /// or a format's `choiceID`; beside Audio, `AudioExportFormat`'s.
    let id: String
    /// The choice's name, as the picker lists it and VoiceOver speaks it.
    let name: String
    /// What the picker's hint says while this choice is made.
    let hint: String
}

// MARK: - The Dialog's Model

/// The Export dialog of one or several books (FR05): what they can export,
/// which kinds are checked, where they go, and the export itself.
///
/// What the books hold is listed off the main thread when the dialog opens
/// (`load()`), and listed again for the books as the library holds them
/// when Export is pressed, so a book moved meanwhile is exported from where
/// it is. The export runs off the main thread too, with its progress here,
/// and ends with one announcement naming how many items went where, and
/// anything that could not be exported, in the cloud included.
///
/// A chapter that nests quotes, lists, or emphasis past the reader's limit is
/// put to the person while the export runs (FR24, `DeepChapterPrompt`): write
/// it as plain paragraphs of its lines, do so for every such chapter of the
/// export, or cancel the whole export, which ends as Stop does. The export's
/// thread waits for the answer, and Stop takes the question down as a cancel.
///
/// For one text book the dialog also offers its text as spoken audio (FMT43):
/// the options are made the first time the kind is checked (`speechOptions`),
/// since that reads the book's whole text for its headings, which no other
/// kind needs; an export that takes the kind runs `SpeechExportJob` with them,
/// showing which chapter is being spoken, and saying at its end what it kept
/// for the next export.
@MainActor
final class BookExportModel: ObservableObject, Identifiable {
    /// Where the dialog is.
    enum Phase: Equatable {
        /// Finding what the books hold.
        case listing
        /// Showing the checkboxes, ready to export.
        case ready
        /// Exporting: how many files are done, out of how many.
        case exporting(done: Int, total: Int)
        /// The export ended, as the outcome says.
        case finished(BookExportOutcome)
    }

    /// Tells sheets presenting different dialogs apart.
    let id = UUID()
    /// The books to export, as they were chosen.
    let books: [Book]
    /// Where the dialog is now.
    @Published private(set) var phase: Phase = .listing
    /// The checkboxes, once the books have been listed.
    @Published private(set) var choices: [BookExportChoice] = []
    /// The books' offers, once listed.
    @Published private(set) var offers: [BookExportOffer] = []
    /// The kinds checked.
    @Published var checked: Set<BookExportKind> = [] {
        didSet {
            if oldValue.contains(.markdown) != checked.contains(.markdown) { checkPictures() }
        }
    }
    /// Only a completed check can add a notice to either sheet.
    @Published private var pictureLosses: [BookExportPictureLoss] = []
    /// Serialize checks when the choice changes. Export has its own queue.
    private let pictureQueue = DispatchQueue(label: "com.textmouth.export-pictures", qos: .userInitiated)
    private var pictureCancellation: BookExportCancellation?
    /// One allowance for all selected books, starting at the choice.
    private let pictureCheckLimit: Duration
    private let pictureCheckNow: @Sendable () -> ContinuousClock.Instant
    /// The folder the items go to.
    @Published var destination: URL
    /// Whether a folder has been chosen for `destination`. The Mac's dialog
    /// always starts in one (Documents); the iPhone's starts with none until
    /// the person has chosen one, and Export waits for it (FR31).
    @Published private(set) var isDestinationChosen: Bool
    /// The chosen folder's name as the person is told it, when the caller read it under the folder's scope (the
    /// iPhone's `PhoneExportFolder`); nil on the Mac, whose export names the folder as Finder shows it.
    @Published private(set) var destinationName: String?
    /// What lets the screen offer Share (FR72): where the choice is remembered and where files are staged; nil offers
    /// only Save to a Folder, as a screen made without it always did.
    private let sharing: BookExportSharing?
    /// Whether the files are shared or saved into `destination`, as the person last chose (`setMode`). Always
    /// `.saveToFolder` where nothing can be shared.
    @Published private(set) var mode: BookExportMode
    /// The files the share sheet is to be opened with, set once an export for sharing has written any and until the
    /// sheet is done (`sharingEnded()`). The screen opens the system's sheet when this appears.
    @Published private(set) var filesToShare: [URL]?
    /// The folder the files of the last export for sharing are in, which `sharingEnded()` removes.
    private var stagedFolder: URL?
    /// Whether the screen has closed (`screenClosed()`), so that an export ending after it offers nothing to share.
    private var isScreenClosed = false
    /// Whether the last export was written for sharing, so its files are not in a folder the person chose and the
    /// iPhone's Share… button after a save has nothing to offer.
    private(set) var lastExportWasShared = false
    /// The folder's name as the sheet's row and the end of an export say it: the name read under its scope when there is one,
    /// else the name its path gives (`BookExportWording.folderName(of:)`). The one fallback for both.
    var shownFolderName: String {
        destinationName ?? BookExportWording.folderName(of: destination)
    }
    /// How the last export's summary is worded, kept so that `summary` is made in the interface language in use when the
    /// dialog shows it, and follows a switch of language (FR39).
    @Published private var summaryWording: (() -> String)?
    /// What the last export said, kept in the dialog when it did not do
    /// everything asked.
    var summary: String? { summaryWording?() }
    /// How the end of the last export is worded whether or not it did everything
    /// asked, which the iPhone's sheet shows where the Mac's dialog closes.
    @Published private var finishedWording: (() -> String)?
    /// What the last export did, in the interface language in use now: kept
    /// from the end of an export until the next begins.
    var finishedWords: String? { finishedWording?() }
    /// The Convert to picker's choice for each kind that has one: a writer's
    /// `id`. A kind not here is on Markdown, so a dialog nobody touched
    /// exports as it always has. The transcript's picker (FMT23) keeps its
    /// choice here too, and is on JSON and Markdown until one is made.
    @Published private(set) var conversionIDs: [BookExportKind: String] = [:]
    /// How far spoken audio's options are made.
    enum SpeechOptionsMaking {
        /// Not yet: the kind has not been checked.
        case notMade
        /// Identifies this reading of the headings and lookup of the voice.
        case making(UUID)
        /// Made, as they stand now.
        case made(SpeechExportOptionsState)
        /// The book's text can't be read, so it can't be spoken.
        case unreadable
    }

    /// How far spoken audio's options are made: they are made the first time
    /// the kind is checked (`setChecked(_:for:)`).
    @Published private(set) var speechOptionsMaking = SpeechOptionsMaking.notMade

    /// The spoken audio options, once made: nil until the kind is first
    /// checked, and for a book whose text can't be read.
    var speechOptions: SpeechExportOptionsState? {
        if case .made(let options) = speechOptionsMaking { return options }
        return nil
    }
    /// How far a speech export has come while it speaks or encodes; nil before
    /// and after it.
    @Published private(set) var speechProgress: SpeechExportProgress?
    /// The chapter the text file under way has reached (DR23); nil for any
    /// other file, and between files.
    @Published private(set) var chapterReached: BookExportChapter?
    /// How much of the audio file under way is converted (FMT30), from 0 to 1;
    /// nil for any other file, and between files.
    @Published private(set) var audioReached: Double?
    /// Whether an audiobook's tracks, converted, become one file with the
    /// headings as chapters, rather than a file each (FMT30).
    @Published var joinsTracks = true

    /// How files are checked and read without downloading (FR02).
    private let access: MaintenanceFileAccess
    /// The text writers the Convert to picker offers after Markdown, in its
    /// order.
    private let writers: [any TextExportWriter]
    /// The books as the library holds them now, for the export.
    private let currentBooks: @MainActor ([Book]) -> [Book]
    /// The places around a book whose own voice, speed, and pitch count for
    /// it (FR23); none without a library.
    private let playbackLayers: @MainActor (Book) -> [PlaybackLayer]
    /// The list that opened the sheet can withdraw consent while it is open.
    typealias SelectionCheck = @MainActor ([Book]) -> Result<[Book], LibraryEditFailure>
    private let checkSelection: SelectionCheck?
    /// Only the export waits for a removal already under way (FR46).
    /// An optional picture check gives way to it immediately.
    private weak var booksBeingFreed: BooksBeingFreed?
    /// The export under way's Cancel.
    private var cancellation: BookExportCancellation?
    /// The options of each writer chosen so far, by writer `id`, kept for the
    /// dialog's life so that choosing another writer and coming back finds
    /// them as they were.
    private var optionsStates: [String: any TextExportOptionsEditing] = [:]
    /// Says, once for each change of any writer's options, that they changed: the one place a view that shows options
    /// beside a list's rows hears them (the iPhone's braille rows, which no row may listen for, since a row
    /// can scroll away and take the listener with it).
    let optionsChanged = PassthroughSubject<Void, Never>()
    /// What forwards each writer's changes to `optionsChanged`.
    private var optionsSubscriptions: [AnyCancellable] = []
    /// What a speech export reaches: the synthesizer, the voices, the power
    /// assertion, the disks, and the folder its chapters are kept in.
    private let speechEnvironment: SpeechExportEnvironment
    /// The reader's selection at the time the dialog opened. Library and
    /// multiple-book exports never have one.
    private let selectedText: String?
    /// The kinds the dialog offers: every kind on the Mac, and the iPhone's
    /// (`PhoneExportOffer.kinds`) on the iPhone.
    private let offeredKinds: Set<BookExportKind>
    /// How each file is made and put in the folder chosen: the move on the
    /// Mac, the coordinated copy on the iPhone (`BookExportDelivery`).
    private let delivery: BookExportDelivery
    /// What is asked before a book's text is converted, so that a book too
    /// large for the memory left fails alone (`BookExportMemoryGuard`); nil
    /// on the Mac, which asks nothing.
    private let memoryGuard: BookExportMemoryGuard?
    /// Holds what an export needs from its start to its end, given the
    /// folder it goes to, and returns what lets it go: on the iPhone, the
    /// folder's security scope (the folder the picker returned is reached only
    /// through it) and a background task, so that locking the screen does not
    /// cut a file off. Holds nothing by default, as the Mac's export needs
    /// neither.
    private let holdWhileExporting: @MainActor (URL) -> (@MainActor () -> Void)
    /// The preferences holding the global voice, speed, pitch, and pause
    /// level, which a book without its own speaks with.
    private let speechDefaults: UserDefaults
    /// The substitution rules and repeated-symbol settings speech is prepared
    /// with.
    private let substitutionService: TextSubstitutionService
    /// The speech exports under way, which a quit stops cleanly first.
    private let speechExportsUnderWay: SpeechExportsUnderWay
    /// The latest look at the chapters an earlier speech export left: an
    /// earlier look that ends after it began changes nothing.
    private var keptChaptersLook = UUID()
    /// What has the options look at them again as an export begins or ends, in
    /// any window.
    private var speechExportsSubscription: AnyCancellable?
    /// How the question about a chapter nested too deeply (FR24) is put to
    /// the person; nil where nobody can be asked, when such a chapter fails
    /// its book's file as it did before the question.
    private let deepChapterPrompt: DeepChapterPrompt?
    #if os(macOS)
    // The Mac's alert is its own (`ExportDeepChapterAlert`), so it has no prompt here.
    #else
    /// On the iPhone, the question about a chapter nested too deeply that the
    /// export waits on, which the sheet shows as an alert while it is
    /// pending; nil for any way of asking but the standard one. Named only in
    /// the iPhone's branch, since the Mac never reaches the iPhone's types.
    private(set) var questionPrompt: PhoneExportQuestionPrompt?
    #endif

    /// How the question about a chapter nested too deeply is put to the
    /// person: shown over the dialog's window, and taken down by Stop. Both
    /// run on the main actor, while the export's thread waits for the answer.
    struct DeepChapterPrompt: Sendable {
        /// Shows `question`, over `window` (the Export dialog's own, if it
        /// is known), and returns the answer.
        let ask: @MainActor @Sendable (ExportDeepChapterQuestion, PlatformWindow?) async -> ExportDeepChapterAnswer
        /// Takes the question down if it is showing, answered as Cancel
        /// Export.
        let dismiss: @MainActor @Sendable () -> Void

        /// A prompt that asks through `ask` and is taken down by `dismiss`
        /// (which a scripted prompt, with nothing on screen, leaves to do
        /// nothing).
        init(
            ask: @escaping @MainActor @Sendable (ExportDeepChapterQuestion, PlatformWindow?) async -> ExportDeepChapterAnswer,
            dismiss: @escaping @MainActor @Sendable () -> Void = {}
        ) {
            self.ask = ask
            self.dismiss = dismiss
        }
    }

    /// Who puts the question about a chapter nested too deeply.
    enum DeepChapterPrompting {
        /// The app's way: an alert over the dialog on the Mac, and on the
        /// iPhone an alert of the sheet's own.
        case standard
        /// Nobody can be asked: such a chapter fails its book's file.
        case unavailable
        /// A prompt of the caller's own, which a test scripts so that no
        /// alert is shown.
        case custom(DeepChapterPrompt)
    }

    /// The folder an export went to last this session, which the next
    /// dialog starts in.
    private static var lastDestination: URL?

    /// The folder the dialog starts in: where the last export this session
    /// went, or the Documents folder of the home the runtime names, which
    /// is the user's in the app and the test sandbox's under hosted tests
    /// (`TextMouthRuntime`), so no test can write into the user's files.
    static var defaultDestination: URL {
        lastDestination
            ?? TextMouthRuntime.current.homeDirectory.appendingPathComponent("Documents", isDirectory: true)
    }

    /// A dialog exporting `books`.
    /// - Parameters:
    ///   - books: The books chosen.
    ///   - library: The library, whose rows give the books as they are when
    ///     Export is pressed; nil exports the books as chosen.
    ///   - fromReadingList: Whether the books were chosen in the Reading List,
    ///     or in a reader reading from it, whose own voice, speed, and pitch
    ///     then come first, as they do in the reader (FR23).
    ///   - destination: The folder to start in; nil starts in
    ///     `defaultDestination`.
    ///   - access: How files are checked and read; tests pass a cloud of
    ///     their own.
    ///   - writers: The text writers the picker offers. The app always
    ///     passes all of them (`TextExportWriters.all`); a test passes
    ///     writers of its own, such as one with options.
    ///   - speechEnvironment: What a speech export reaches; tests pass fakes,
    ///     so that nothing speaks and nothing keeps the Mac awake.
    ///   - speechDefaults: The preferences holding the global voice, speed,
    ///     pitch, and pause level; the sandbox's under hosted tests.
    ///   - substitutionService: The substitution rules speech is prepared
    ///     with.
    ///   - speechExportsUnderWay: Where a speech export says it begins and
    ///     ends, so that a quit stops it cleanly first; the app's own unless a
    ///     test gives one.
    ///   - deepChapterPrompting: Who puts the question about a chapter nested
    ///     too deeply; the standard way asks with an alert. A test passes a
    ///     scripted answer.
    ///   - offering: The kinds the dialog offers; nil offers every kind. The
    ///     iPhone passes `PhoneExportOffer.kinds`.
    ///   - destinationIsChosen: Whether `destination` is a folder the person
    ///     chose. The Mac's always is; the iPhone's is not until its picker
    ///     has returned one, and Export waits for it.
    ///   - destinationName: The folder's name as read under its scope, which the end of an export says; nil
    ///     names it as Finder shows it.
    ///   - delivery: How each file is made and put in the folder chosen.
    ///   - memoryGuard: What is asked before a book's text is converted.
    ///   - pictureCheckLimit: How long to look for missing pictures before export.
    ///   - pictureCheckNow: The monotonic clock for that check alone.
    ///   - holdWhileExporting: Holds what an export needs while it runs, and
    ///     returns what lets it go.
    ///   - sharing: What lets the screen offer Share and remember the choice (FR72); nil offers only Save to a Folder.
    init(
        books: [Book],
        library: LibraryViewModel? = nil,
        fromReadingList: Bool = false,
        selectedText: String? = nil,
        destination: URL? = nil,
        access: MaintenanceFileAccess = .live,
        writers: [any TextExportWriter] = TextExportWriters.all,
        speechEnvironment: SpeechExportEnvironment = .live,
        speechDefaults: UserDefaults = TextMouthRuntime.current.preferences,
        substitutionService: TextSubstitutionService = .shared,
        speechExportsUnderWay: SpeechExportsUnderWay = .shared,
        deepChapterPrompting: DeepChapterPrompting = .standard,
        offering offeredKinds: Set<BookExportKind>? = nil,
        destinationIsChosen: Bool = true,
        destinationName: String? = nil,
        delivery: BookExportDelivery = .standard,
        memoryGuard: BookExportMemoryGuard? = nil,
        pictureCheckLimit: Duration = .seconds(10),
        pictureCheckNow: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
        holdWhileExporting: @escaping @MainActor (URL) -> (@MainActor () -> Void) = { _ in {} },
        sharing: BookExportSharing? = nil,
        checkSelection: SelectionCheck? = nil
    ) {
        switch deepChapterPrompting {
        case .standard:
            #if os(macOS)
            // The alert is this model's own, so that Stop can take it down.
            let alert = ExportDeepChapterAlert()
            deepChapterPrompt = DeepChapterPrompt(
                ask: { question, window in await alert.ask(question, in: window) },
                dismiss: { alert.dismiss() }
            )
            #else
            // The sheet shows the question as an alert of its own, which Stop
            // takes down as a Cancel Export (`questionPrompt`).
            let prompt = PhoneExportQuestionPrompt()
            questionPrompt = prompt
            deepChapterPrompt = DeepChapterPrompt(
                ask: { question, _ in await prompt.ask(question) },
                dismiss: { prompt.dismiss() }
            )
            #endif
        case .unavailable:
            deepChapterPrompt = nil
        case .custom(let prompt):
            deepChapterPrompt = prompt
        }
        self.books = books
        self.selectedText = books.count == 1 ? selectedText : nil
        self.checkSelection = checkSelection
        self.offeredKinds = offeredKinds ?? Set(BookExportKind.allCases)
        self.sharing = sharing
        mode = sharing.map { $0.initialMode ?? BookExportPreferences.mode.read(from: $0.preferences) } ?? .saveToFolder
        self.isDestinationChosen = destinationIsChosen
        self.destinationName = destinationName
        self.delivery = delivery
        self.memoryGuard = memoryGuard
        self.pictureCheckLimit = pictureCheckLimit
        self.pictureCheckNow = pictureCheckNow
        self.holdWhileExporting = holdWhileExporting
        self.destination = destination ?? Self.defaultDestination
        self.access = access
        self.writers = writers
        // The chapters that a stopped export keeps speak the book's words. A temporary book's go with it (FR131).
        var speechEnvironment = speechEnvironment
        if let home = books.first?.home { speechEnvironment.storeRoot = home.localFolder(speechEnvironment.storeRoot) }
        self.speechEnvironment = speechEnvironment
        self.speechDefaults = speechDefaults
        self.substitutionService = substitutionService
        self.speechExportsUnderWay = speechExportsUnderWay
        currentBooks = { [weak library] chosen in
            chosen.map { library?.bookByID($0.id) ?? $0 }
        }
        playbackLayers = { [weak library] book in
            guard let library else { return [] }
            // The places a reader of the book takes its settings from.
            return library.playbackScopes.places.layers(
                around: book, fromReadingList: fromReadingList && library.isInReadingList(book.id)
            )
        }
        booksBeingFreed = library?.booksBeingFreed
    }

    // MARK: Listing

    /// Lists what the books hold, off the main thread, and shows the
    /// checkboxes, the first kind that can be exported checked. Nothing reads
    /// a book's text here: spoken audio's options are made once the kind is
    /// checked.
    func load() async {
        phase = .listing
        let listed = await Self.offers(for: books, access: access)
        offers = listed
        speechOptionsMaking = .notMade
        choices = BookExportChoice.choices(for: listed).filter { offeredKinds.contains($0.kind) }
        if let first = choices.first(where: \.isAvailable) {
            checked = [first.kind]
        }
        phase = .ready
    }

    /// What `books` can export, listed off the main thread.
    private static func offers(for books: [Book], access: MaintenanceFileAccess) async -> [BookExportOffer] {
        await OffMainWork.run {
            books.map { BookExportService.offer(for: $0, access: access) }
        }
    }

    /// Count the words while the book is open for its headings. Nothing
    /// in the options needs to hold on to the book's text.
    private nonisolated static func speechContents(
        at markdown: URL, for book: Book, access: MaintenanceFileAccess, preparation: SpeechPreparationSettings, selectedText: String?
    ) -> ([Heading], SpeechExportText.Measure)? {
        try? access.read(markdown) {
            let bytes = try Data(contentsOf: markdown)
            let content = try BookExportService.readingContent(
                fromMarkdown: bytes, at: markdown, title: book.title, tables: book.tableReading
            )
            let measure = try SpeechExportText.measure(
                content, skipping: book.skippedHeadings ?? [], settings: preparation, bookTitle: book.title,
                selectedText: selectedText
            )
            return (content.allHeadings, measure)
        }
    }

    // MARK: State the Dialog Shows

    /// The dialog's title (`BookExportWording.title(bookTitles:)`).
    var title: String {
        BookExportWording.title(bookTitles: books.map(\.title))
    }

    /// Whether the checkbox of `kind` is checked.
    func isChecked(_ kind: BookExportKind) -> Bool {
        checked.contains(kind)
    }

    /// Checks or unchecks the checkbox of `kind`. Spoken audio checked for
    /// the first time, and on this Mac, has its options made.
    func setChecked(_ isChecked: Bool, for kind: BookExportKind) {
        if isChecked {
            checked.insert(kind)
            if kind == .spokenAudio {
                makeSpeechOptionsOnce()
            }
        } else {
            checked.remove(kind)
        }
    }

    /// Read the text and find the book's voice only on first checking
    /// spoken audio. Take the listener's choices together on the main
    /// actor. A stalled voice service must never hold the sheet open.
    private func makeSpeechOptionsOnce() {
        guard case .notMade = speechOptionsMaking,
              choices.contains(where: { $0.kind == .spokenAudio && $0.isAvailable }) else { return }
        guard let offer = offers.first, let markdown = speechText else {
            speechOptionsMaking = .unreadable
            return
        }
        let book = currentBooks([offer.book]).first ?? offer.book
        let layers = playbackLayers(book)
        let global = SpeechExportVoiceSettings.global(in: speechDefaults)
        let voiceInfo = speechEnvironment.voiceInfo
        let preparation = SpeechPreparationSettings.current(substitutions: substitutionService, defaults: speechDefaults, book: book)
        let request = UUID()
        speechOptionsMaking = .making(request)
        Task { [weak self, access, selectedText] in
            // Wait for the real answer, even for US English. A timeout
            // could put the wrong voice in an entire exported book.
            let answer = await OffMainWork.run { () -> ([Heading], SpeechExportText.Measure, SpeechExportVoiceSettings, SpeechExportVoiceInfo?)? in
                var chosen: SpeechExportVoiceInfo?
                let settings = SpeechExportVoiceSettings.of(book, around: layers, global: global, isInstalled: { identifier in
                    chosen = voiceInfo(identifier)
                    return chosen != nil
                })
                let voice = chosen ?? settings.voiceIdentifier.flatMap(voiceInfo)
                var spoken = preparation
                spoken.language = voice?.language
                guard let (headings, measure) = Self.speechContents(
                    at: markdown, for: book, access: access, preparation: spoken, selectedText: selectedText
                ) else { return nil }
                return (headings, measure, settings, voice)
            }
            // A dialog listed again can already be waiting for another reply.
            guard let self, case .making(request) = speechOptionsMaking else { return }
            guard let (headings, measure, settings, voice) = answer else {
                speechOptionsMaking = .unreadable
                return
            }
            let options = SpeechExportOptionsState(
                headings: headings, skippedHeadingIDs: measure.skippedHeadingIDs, voice: voice, settings: settings,
                measure: measure
            )
            // Before the options show, so that VoiceOver doesn't pass the line's place before the line is there.
            await tellOfKeptChapters(in: options, startingAsTheirs: true)
            guard case .making(request) = speechOptionsMaking else { return }
            options.rangeChosen = { [weak self] in self?.lookAtKeptChapters() }
            speechExportsSubscription = speechExportsUnderWay.changed.sink { [weak self] in
                // Exports begin and end on the main actor.
                MainActor.assumeIsolated { self?.lookAtKeptChapters() }
            }
            speechOptionsMaking = .made(options)
        }
    }

    /// The book's text cache, which speech is made from; nil where spoken
    /// audio isn't offered.
    private var speechText: URL? {
        offers.first?.item(.spokenAudio)?.files.first?.source.url
    }

    /// Has the options, once made, tell of the chapters an earlier speech
    /// export left as they are now (FR29): the range, the book, its settings,
    /// or the chapters themselves may have changed.
    func lookAtKeptChapters() {
        guard let options = speechOptions else { return }
        Task { [weak self] in await self?.tellOfKeptChapters(in: options) }
    }

    /// Has `options` tell of the chapters an earlier speech export left, or of
    /// none while an export runs, in any window: they are its own then.
    ///
    /// Whether Export would go on from them is decided as the export decides
    /// it, by their key, which takes the whole text prepared for speech: off
    /// the main thread, and only while chapters are kept.
    /// - Parameter startingAsTheirs: Whether the options first take on what
    ///   that export was asked for, if it was this book's.
    private func tellOfKeptChapters(in options: SpeechExportOptionsState, startingAsTheirs: Bool = false) async {
        let look = UUID()
        keptChaptersLook = look
        guard !speechExportsUnderWay.isRunning else {
            options.keptChapters = nil
            return
        }
        let root = speechEnvironment.storeRoot
        let kept = await OffMainWork.run { SpeechExportStore.kept(in: root) }
        if startingAsTheirs, let note = kept?.note, note.bookID == books.first?.id { options.start(as: note) }
        var told: SpeechExportOptionsState.KeptChapters?
        if let kept, let text = speechText, var request = speechRequest(with: options) {
            request.voice.wordsPerMinute = kept.note.wordsPerMinute
            request.voice.pitch = kept.note.pitch
            let key = await OffMainWork.run { [access, request, voice = options.voice] in
                try? access.read(text) {
                    try SpeechExportJob.key(of: request, markdown: Data(contentsOf: text), source: text, lookingUp: { _ in voice })
                }
            }
            told = SpeechExportOptionsState.KeptChapters(
                kept: kept, areAnotherBooks: kept.note.bookID != request.bookID, range: request.range, fit: key.map { $0 == kept.key }
            )
        }
        guard keptChaptersLook == look, !speechExportsUnderWay.isRunning else { return }
        options.keptChapters = told
    }

    /// Deletes the chapters an earlier speech export left, without a question,
    /// since they can be spoken again (FR29), and before anything else, so that
    /// an export asked for next can't meet them half gone.
    /// - Returns: What has come of it, to be said. The dialog shows it too, in
    ///   place of how the last export ended, which can tell of the chapters.
    func discardKeptChapters() -> String {
        let words: () -> String
        do {
            try SpeechExportStore.discard(in: speechEnvironment.storeRoot)
            // A look under way can have found them before.
            keptChaptersLook = UUID()
            speechOptions?.keptChapters = nil
            words = { SpeechExportWording.discarded }
        } catch {
            lookAtKeptChapters()
            words = { error.localizedDescription }
        }
        summaryWording = words
        finishedWording = nil
        return words()
    }

    /// Whether an export is under way.
    var isExporting: Bool {
        if case .exporting = phase { return true }
        return false
    }

    /// Whether Export can be pressed: the books are listed, nothing is
    /// being exported, a folder is chosen (or the files are shared), and a
    /// checked kind has something on this Mac, spoken audio only once its
    /// options are made. Not while the files of the last share are still
    /// with the share sheet, or with the service chosen in it: a new export
    /// would remove them under it (FR72).
    var canExport: Bool {
        switch phase {
        case .listing, .exporting:
            return false
        case .ready, .finished:
            // Without a speech request the plan would quietly leave out
            // the audio file and report success for the other checked kinds.
            if isChecked(.spokenAudio), case .making = speechOptionsMaking { return false }
            return filesToShare == nil && (isSharing || isDestinationChosen) && choices.contains { choice in
                checked.contains(choice.kind) && choice.isAvailable && (choice.kind != .spokenAudio || speechOptions != nil)
            }
        }
    }

    /// Whether the screen offers the choice between Share and Save to a Folder.
    var offersSharing: Bool { sharing != nil }

    /// Whether the next export is for sharing: Share is offered and chosen. Then no folder need be chosen.
    var isSharing: Bool { sharing != nil && mode == .share }

    /// Makes `newMode` the choice and remembers it for the next export; nothing changes while an export runs, or where
    /// nothing can be shared.
    func setMode(_ newMode: BookExportMode) {
        guard let sharing, !isExporting, newMode != mode else { return }
        mode = newMode
        BookExportPreferences.mode.write(newMode, to: sharing.preferences)
    }

    /// The screen has closed, however it closed: an export under way stops, the files of the last export for sharing
    /// are removed, and an export that ends after this offers nothing, with no screen left to open the share sheet
    /// (FR72). The Mac's dialog calls it as it goes, and the iPhone's sheet unless its export goes on without it.
    func screenClosed() {
        isScreenClosed = true
        cancelPictureCheck()
        stop()
        sharingEnded()
    }

    /// The share sheet is done, or its files will not be shared: the files of the last export for sharing are removed
    /// and the screen has nothing more to open.
    func sharingEnded() {
        filesToShare = nil
        if let folder = stagedFolder {
            sharing?.staging.clear(folder)
            stagedFolder = nil
        }
    }

    /// Discard any pending result without waiting for the read to return.
    private func cancelPictureCheck() {
        pictureCancellation?.cancel()
        pictureCancellation = nil
    }

    /// Check the same reading the writer will walk. Feed cleanup waits
    /// for these reads as it does for the export, but Export never does.
    private func checkPictures() {
        cancelPictureCheck()
        pictureLosses = []
        guard !isScreenClosed, !isExporting, checked.contains(.markdown),
              case .text(let writer) = selectedConversion(for: .markdown), writer.walkOptions.keepsPictures,
              let text = optionsStates[writer.id]?.conversion() else { return }
        let reading = offers.map(\.book.id)
        guard booksBeingFreed?.bookIDs.isDisjoint(with: reading) != false else { return }
        // The selection and the hold are on the main actor with no wait
        // between them. The export will explain a withdrawn selection.
        if let checkSelection, case .failure = checkSelection(books) { return }
        let deadline = pictureCheckNow() + pictureCheckLimit
        let checking = BookExportCancellation { [pictureCheckNow] in pictureCheckNow() >= deadline }
        pictureCancellation = checking
        Self.noteExportStarted(reading)
        Task { [weak self, pictureQueue, offers, destination, access, memoryGuard] in
            defer {
                Self.noteExportEnded(reading)
                // A newer choice may already have a check of its own.
                if self?.pictureCancellation === checking { self?.pictureCancellation = nil }
            }
            guard !checking.isCancelled else { return }
            let losses = await OffMainWork.run(on: pictureQueue) {
                BookExportService.pictureLosses(
                    in: offers, convertingWith: text, destination: destination, access: access,
                    memoryGuard: memoryGuard, cancellation: checking
                )
            }
            guard let self, !checking.isCancelled else { return }
            pictureLosses = losses
            if !losses.isEmpty {
                VoiceOverAnnouncer.announce(SentenceWording.joined(BookExportWording.picturesLeftOut(losses)), priority: .medium)
            }
        }
    }

    /// What the dialog says under the checkboxes before an export:
    /// `cloudNotice`, then the tracks missing from an audiobook, which an
    /// export of its audio is without (B301), after the book's title when
    /// there are several books.
    var notice: String? {
        let missing = BookExportService.booksMissingTracks(offers).map { book, tracks in
            let words = BookExportWording.tracksMissing(tracks)
            return offers.count > 1 ? SentenceWording.labelled(book.title, words) : words
        }
        let pictures = BookExportWording.picturesLeftOut(pictureLosses)
        let sentences = [cloudNotice].compactMap { $0 } + missing + pictures
        return sentences.isEmpty ? nil : SentenceWording.joined(sentences)
    }

    /// Why some of the books' items cannot be exported now, being only in
    /// the cloud (FR02), in the list's words; or, for one book without an
    /// Original file (FR115) or, being an audiobook, without Audio (B187) to
    /// check, that its file isn't on this device; an audiobook that has lost
    /// every track is without Audio, though its offer keeps their names for
    /// `notice` (B301). Nil when neither is so.
    var cloudNotice: String? {
        let titles = offers
            .filter { offer in offer.isPackageInCloud || offer.items.contains(where: \.isInCloud) }
            .map(\.book.title)
        guard titles.isEmpty else { return LibraryCloudWording.notDownloaded(titles: titles) }
        guard offers.count == 1, let offer = offers.first,
              offer.item(offer.book.format.isAudio ? .audio : .originalFile)?.hasOnlyMissingTracks ?? true else { return nil }
        return SavedTextWording.fileIsNotHere()
    }

    /// The export's progress as the dialog shows and speaks it, while one
    /// is under way: which chapter is being spoken, or that the audio file is
    /// being encoded, while a speech export works; while one book's text is
    /// converted, which chapter it has reached (DR23), then that the file is
    /// being written; otherwise how many items are done.
    var progressText: String? {
        guard case .exporting(let done, let total) = phase else { return nil }
        if let speechProgress, let words = SpeechExportWording.progress(speechProgress) {
            return words
        }
        // One file of audio says so; several are counted.
        if audioReached != nil, total == 1 { return AudioExportWording.converting }
        // Several books are counted by their items, which a chapter would hide.
        if let chapterReached, books.count == 1 {
            guard chapterReached.done < chapterReached.total else { return BookExportWording.writingFile }
            return BookExportWording.chapterProgress(number: chapterReached.done + 1, of: chapterReached.total)
        }
        return BookExportWording.progress(done: done, total: total)
    }

    /// How full the progress bar is, from 0 to 1, while an export is under
    /// way: the speech export's own fraction while it works, otherwise the
    /// items done of all, with the chapters done of the text file under way
    /// (DR23) or how much of the audio file is converted (FMT30); nil before
    /// the items have been counted, when the bar says only that something is
    /// happening.
    var progressFraction: Double? {
        guard case .exporting(let done, let total) = phase else { return nil }
        if let fraction = speechProgress?.fraction {
            return fraction
        }
        return total > 0 ? (Double(done) + BookExportProgress.part(of: chapterReached, audio: audioReached)) / Double(total) : nil
    }

    /// Whether the export under way takes spoken audio, whose Stop keeps the
    /// chapters already spoken. The checkboxes are disabled while an export
    /// runs, so the kinds checked are the kinds it took.
    var isExportingSpeech: Bool {
        isExporting && isChecked(.spokenAudio)
    }

    /// Words that start the sentence of the export's end, set by the iPhone's session when iOS, not the person, stopped it
    /// (`PhoneExportSession.stopBySystem(_:)`); nil for any other end. Taken, and cleared, as the export ends.
    var wordsBeforeTheEnd: String?

    /// How urgent the announcement of the export's end is: high while the sheet shows, low once the sheet has closed on
    /// an export that goes on, whose end is a background result (`PhoneExportSession.sheetClosed(_:)`).
    var announcementPriority: NSAccessibilityPriorityLevel = .high

    /// Whether the spoken audio file is being made now: its chapters spoken, or the file encoded. Only then may the
    /// iPhone's sheet close and the export go on (`goesOnWithoutItsSheet`). A file of the same book can follow it (a
    /// transcript, an original), and asks about a chapter nested too deeply, which needs the sheet; with the sheet closed
    /// the iPhone's prompt answers Cancel Export (`PhoneExportQuestionPrompt.sheetClosed()`).
    var isMakingSpeech: Bool {
        isExporting && speechProgress != nil
    }

    /// Whether the iPhone's sheet may close now and the export go on, with Close in its bar: the spoken audio file is
    /// being made, for a folder. An export for sharing never goes on without its sheet (FR72): the share sheet, the only
    /// way to its files, opens from it.
    var goesOnWithoutItsSheet: Bool {
        isMakingSpeech && !lastExportWasShared
    }

    // MARK: Converting

    /// The choices of the Convert to picker beside the checkbox of `kind`:
    /// Markdown, then each text writer in order, for a kind whose text a
    /// writer can convert; JSON and Markdown, each text writer, then each
    /// format of captions, for the transcript (FMT23,
    /// `transcriptConversionChoices`); the audio unchanged, then each format,
    /// for an audiobook's audio (FMT30); none for any other kind.
    func conversionChoices(for kind: BookExportKind) -> [BookExportConversionChoice] {
        if kind == .transcript {
            return transcriptConversionChoices
        }
        if kind == .audio {
            return audioConversionChoices
        }
        // An audiobook's headings and bookmarks are always written in a
        // format chosen here (FMT24, FMT06), the first until another is. A
        // kind of one format (bookmarks, as Audacity labels) has no pop-up:
        // its checkbox names the format ("Bookmarks as Audacity labels").
        if let source = kind.chapterListSource {
            let formats = ChapterListFormat.formats(for: source)
            guard formats.count > 1 else { return [] }
            return formats.map { format in
                BookExportConversionChoice(
                    id: format.choiceID,
                    name: format.name,
                    hint: BookExportWording.chapterListChoiceHint(for: format, source: source)
                )
            }
        }
        guard kind.convertsText else { return [] }
        let markdown = BookExportConversionChoice(
            id: TextExportWriters.markdownID,
            name: BookExportWording.markdownChoiceName,
            hint: BookExportWording.markdownChoiceHint
        )
        return [markdown] + writerChoices
    }

    /// The text writers as choices of a picker, in order, each by its `id`,
    /// name, and hint, the same beside Text as Markdown and beside
    /// Transcript.
    private var writerChoices: [BookExportConversionChoice] {
        writers.map {
            BookExportConversionChoice(id: $0.id, name: $0.name, hint: $0.hint)
        }
    }

    /// The choices of the Convert transcript to picker beside the Transcript
    /// checkbox (FMT23): JSON and Markdown, the transcript as TextMouth keeps
    /// it (the default, today's export); each text writer, which writes the
    /// transcript's text (TODO 3984); then each format of captions.
    private var transcriptConversionChoices: [BookExportConversionChoice] {
        let asKept = BookExportConversionChoice(
            id: TranscriptExportFormat.jsonAndMarkdownChoiceID,
            name: BookExportWording.transcriptJSONChoiceName,
            hint: BookExportWording.transcriptJSONChoiceHint
        )
        let captions = TranscriptExportFormat.allCases.map { format in
            BookExportConversionChoice(
                id: format.choiceID,
                name: format.name,
                hint: BookExportWording.transcriptChoiceHint(for: format)
            )
        }
        let transcriptText = TranscriptTextWriter.allCases.map {
            BookExportConversionChoice(id: $0.id, name: $0.name, hint: $0.hint)
        }
        return [asKept] + transcriptText + writerChoices + captions
    }

    /// The choices of the Convert audio to picker beside the Audio checkbox
    /// (FMT30): the audio as it is, the default, then each format TextMouth
    /// writes itself, in the order the audio editor's Export lists them.
    private var audioConversionChoices: [BookExportConversionChoice] {
        let unchanged = BookExportConversionChoice(
            id: AudioExportFormat.unchangedChoiceID,
            name: AudioExportWording.unchangedName,
            hint: AudioExportWording.unchangedHint
        )
        return [unchanged] + AudioExportFormat.available(ffmpeg: nil).map { format in
            BookExportConversionChoice(id: format.choiceID, name: format.title, hint: AudioExportWording.hint(for: format))
        }
    }

    /// Whether an export now converts audio (FMT30), which can take minutes.
    var convertsAudio: Bool {
        guard isChecked(.audio), case .audio = selectedConversion(for: .audio) else { return false }
        return true
    }

    /// Whether the option of joining tracks shows: the audio is converted, and
    /// a book here has several tracks. When only one remains, turning
    /// joining off still lets the listener convert that track.
    var offersJoiningTracks: Bool {
        convertsAudio && choices.contains {
            $0.kind == .audio && $0.availableItems.contains { $0.files.count > 1 || !$0.missingTracks.isEmpty }
        }
    }

    /// The writer whose `id` is `id` among the picker's writers; nil for
    /// Markdown and for an unknown `id`.
    private func writer(id: String) -> (any TextExportWriter)? {
        if let transcript = TranscriptTextWriter(rawValue: id) { return transcript }
        return writers.first { $0.id == id }
    }

    /// The `id` of the picker's choice for `kind`: its first choice until
    /// another is chosen, which is Markdown, or JSON and Markdown beside
    /// Transcript (FMT23). A kind with no picker gives Markdown's `id`, as it
    /// always did.
    func conversionID(for kind: BookExportKind) -> String {
        conversionIDs[kind] ?? conversionChoices(for: kind).first?.id ?? TextExportWriters.markdownID
    }

    /// Chooses `id` in the picker beside the checkbox of `kind`. A kind with
    /// no picker, and an `id` the picker does not list, change nothing. The
    /// first time a writer is chosen, its options are made as each dialog
    /// starts them.
    func setConversionID(_ id: String, for kind: BookExportKind) {
        guard conversionChoices(for: kind).contains(where: { $0.id == id }) else { return }
        conversionIDs[kind] = id
        if let writer = writer(id: id), optionsStates[id] == nil {
            let state = TextExportWriters.optionsState(for: writer)
            optionsStates[id] = state
            optionsSubscriptions.append(state.changes.sink { [optionsChanged] in optionsChanged.send() })
        }
        if kind == .markdown { checkPictures() }
    }

    /// The choice the picker beside the checkbox of `kind` shows; nil for a
    /// kind with no picker.
    func conversionChoice(for kind: BookExportKind) -> BookExportConversionChoice? {
        let id = conversionID(for: kind)
        return conversionChoices(for: kind).first { $0.id == id }
    }

    /// The picker's choice before a checked writer takes its current options.
    /// A missing conversion leaves Markdown, a transcript or audio as offered.
    private enum SelectedConversion {
        case text(any TextExportWriter)
        case captions(TranscriptExportFormat)
        case chapterList(ChapterListFormat, ChapterListSource)
        case audio(AudioExportFormat)
    }

    /// Resolve one ID for the checkbox, its hint and the export. A list always
    /// uses a format, even when bookmarks have just one and no picker.
    private func selectedConversion(for kind: BookExportKind) -> SelectedConversion? {
        let id = conversionID(for: kind)
        if let source = kind.chapterListSource {
            let formats = ChapterListFormat.formats(for: source)
            let format = formats.first { $0.choiceID == id } ?? formats.first
            return format.map { .chapterList($0, source) }
        }
        if kind == .audio { return AudioExportFormat(choiceID: id).map(SelectedConversion.audio) }
        if kind == .transcript, let format = TranscriptExportFormat(choiceID: id) { return .captions(format) }
        guard kind.convertsText || kind == .transcript else { return nil }
        return writer(id: id).map(SelectedConversion.text)
    }

    /// The label of `choice`'s checkbox, saying the conversion chosen.
    func label(for choice: BookExportChoice) -> String {
        switch selectedConversion(for: choice.kind) {
        case .audio(let format): choice.label(convertedTo: format.title, isJoined: joinsTracks)
        case .chapterList(let format, _): choice.label(convertedTo: format.name)
        case .captions(let format): choice.label(convertedTo: nil, transcriptAs: format.name)
        case .text(let writer) where choice.kind == .transcript: choice.label(convertedTo: nil, transcriptAs: writer.name)
        case .text(let writer): choice.label(convertedTo: writer.name)
        case nil: choice.label
        }
    }

    /// The hint of the checkbox of `kind`, saying the conversion chosen.
    func hint(for kind: BookExportKind) -> String {
        switch selectedConversion(for: kind) {
        case .audio(let format): AudioExportWording.hint(for: format)
        case .chapterList(let format, let source): BookExportWording.chapterListChoiceHint(for: format, source: source)
        case .captions(let format): BookExportWording.transcriptHint(as: format)
        case .text(let writer) where kind == .transcript: BookExportWording.transcriptTextHint(as: writer.name)
        case .text(let writer): BookExportWording.hint(for: kind, convertedTo: writer.name)
        case nil: BookExportWording.hint(for: kind)
        }
    }

    /// The options view to show under the checkbox of `kind`: spoken audio's
    /// own, or the one of the writer chosen in the kind's picker; nil while
    /// the kind is unchecked, on Markdown, or when the writer takes no
    /// options. Beside Transcript, the same: nil too on JSON and Markdown and
    /// on captions. A writer chosen beside both checkboxes has one options
    /// state, which both views set. Under Audio, while it is converted and a
    /// book has several tracks, whether they are joined (FMT30).
    func optionsView(for kind: BookExportKind) -> AnyView? {
        if kind == .audio { return offersJoiningTracks ? AnyView(AudioExportOptionsView(model: self)) : nil }
        return optionsState(for: kind)?.makeView() ?? spokenAudioOptionsView(for: kind)
    }

    /// The options of the writer chosen beside the checkbox of `kind`, which
    /// the iPhone's rows read and set where the Mac's view does; nil while
    /// the kind is unchecked, on Markdown, on a format of captions, for
    /// spoken audio, and when the writer takes no options.
    func optionsState(for kind: BookExportKind) -> (any TextExportOptionsEditing)? {
        guard kind != .spokenAudio, isChecked(kind),
              let state = optionsStates[conversionID(for: kind)], state.hasOptions else {
            return nil
        }
        return state
    }

    /// Spoken audio's options view, or the line saying why there is none yet,
    /// under its checkbox; nil for any other kind, and while the kind is
    /// unchecked.
    private func spokenAudioOptionsView(for kind: BookExportKind) -> AnyView? {
        if kind == .spokenAudio {
            guard isChecked(kind) else { return nil }
            switch speechOptionsMaking {
            case .notMade:
                return nil
            case .making:
                return AnyView(ProgressView(SpeechExportWording.readingHeadings).progressViewStyle(.linear))
            case .made(let options):
                return AnyView(SpeechExportOptionsView(state: options, discard: discardKeptChapters))
            case .unreadable:
                return AnyView(Text(SpeechExportWording.unreadableText).fixedSize(horizontal: false, vertical: true))
            }
        }
        return nil
    }

    /// The conversions an export makes now: for each checked kind on a
    /// writer, that writer with its options as they are. Markdown has no
    /// options state, so a kind on Markdown has no conversion here: its
    /// files stay as the offer lists them, the Markdown the offer writes.
    /// Spoken audio, while checked, is the speech its options ask for. The
    /// transcript, checked and on a format of captions, is written as
    /// captions (FMT23), and on a writer, its text by that writer, as a text
    /// book's is (TODO 3984); on JSON and Markdown, it has no conversion
    /// either. Audio has one while a format is chosen (FMT30).
    var conversions: [BookExportKind: BookExportConversion] {
        var made: [BookExportKind: BookExportConversion] = [:]
        for kind in checked {
            switch selectedConversion(for: kind) {
            case .text(let writer): made[kind] = optionsStates[writer.id].map { .text($0.conversion()) }
            case .captions(let format): made[kind] = .timedText(format)
            case .chapterList(let format, let source): made[kind] = .chapterList(format, of: source)
            case .audio(let format): made[kind] = .audio(AudioExportConversion(format: format, joinsTracks: joinsTracks))
            case nil: break
            }
        }
        if isChecked(.spokenAudio), let options = speechOptions, let request = speechRequest(with: options) {
            made[.spokenAudio] = .speech(request)
        }
        return made
    }

    /// What a speech export of the one book speaks, as the library holds the
    /// book now and `options` stand now.
    private func speechRequest(with options: SpeechExportOptionsState) -> SpeechExportRequest? {
        guard let book = currentBooks(books).first else { return nil }
        let choices = options.choices
        let fileTitle = options.fileTitle(bookTitle: book.title)
        return SpeechExportRequest(
            bookID: book.id,
            bookTitle: book.title,
            tableReading: book.tableReading,
            fileTitle: fileTitle,
            // A range is titled as its file is named, so that a player's list
            // tells it from the whole book and from the book's other ranges.
            titleTag: choices.range.isWholeBook ? book.title : fileTitle,
            author: ExportBookDetails(book).author,
            format: choices.format,
            range: choices.range,
            selectedText: options.usesSelection ? selectedText : nil,
            selectedEquations: options.selectedEquations,
            voice: SpeechExportVoiceSettings(
                voiceIdentifier: options.voice?.identifier,
                wordsPerMinute: choices.wordsPerMinute,
                pitch: choices.pitch
            ),
            skippedHeadings: book.skippedHeadings ?? [],
            preparation: SpeechPreparationSettings.current(
                substitutions: substitutionService, defaults: speechDefaults, book: book, language: options.voice?.language
            )
        )
    }

    // MARK: Exporting

    /// Exports the checked kinds of the books, as the library holds them
    /// now, into `destination`, off the main thread, and announces how it
    /// ended from `window`. The dialog keeps the summary when anything
    /// could not be exported. An export that ends without its spoken audio
    /// file says too what it kept for the next export.
    /// `dialog` is the Export dialog's own window, which the question about a
    /// chapter nested too deeply is shown over (FR24).
    /// - Returns: What the export did; nil when it could not start.
    @discardableResult
    func export(
        announcingFrom window: PlatformWindow? = nil,
        presentingFrom dialog: PlatformWindow? = nil
    ) async -> BookExportOutcome? {
        guard canExport else { return nil }
        cancelPictureCheck()
        let earlier = (phase: phase, summary: summaryWording, finished: finishedWording)
        let cancellation = BookExportCancellation()
        self.cancellation = cancellation
        summaryWording = nil
        finishedWording = nil
        phase = .exporting(done: 0, total: 0)
        // A braille table just chosen in the options may still be checked.
        // Waiting for it is part of exporting (review R5, F3): Stop is offered
        // meanwhile, and Stop, or the dialog closing, ends the export before
        // it reads its options or writes anything. It then writes with the
        // table the pop-ups show once the check has passed, or the one they
        // returned to.
        await BrailleTableChoiceChecks.shared.finished(unless: cancellation)
        // A removal of a book's download whose last look has said yes ends first (FR46), so the export never reads
        // a book's files as they go; Stop is offered meanwhile too. Nothing waits from here until the books are
        // noted as being exported, so no removal begins between.
        await booksBeingFreed?.waitUntilFreed(self.books.map(\.id))
        guard !cancellation.isCancelled else {
            self.cancellation = nil
            (phase, summaryWording, finishedWording) = earlier
            return nil
        }
        // A check can change even during either wait. Validate before making
        // a share folder or reading a replacement under an old book ID.
        let books: [Book]
        if let checkSelection {
            switch checkSelection(self.books) {
            case .success(let current):
                books = current
            case .failure(let refusal):
                self.cancellation = nil
                phase = .ready
                summaryWording = { refusal.message }
                VoiceOverAnnouncer.announce(refusal.message, from: window)
                return nil
            }
        } else {
            books = currentBooks(self.books)
        }
        let kinds = checked
        // Refresh library and cloud state below without substituting
        // another recording under the name chosen in this dialog.
        let listed = self.offers
        // The conversions are read here, on the main actor, with the options
        // as they are now; the export takes the copy off the main thread.
        let conversions = self.conversions
        let speechFormat: SpeechExportFormat?
        if case .speech(let request)? = conversions[.spokenAudio] {
            speechFormat = request.format
        } else {
            speechFormat = nil
        }
        // The files of an earlier export for sharing are done with.
        sharingEnded()
        // A share is written to a folder of the app's own, and a save into the folder chosen.
        let staged: URL?
        if isSharing, let sharing {
            do {
                staged = try sharing.staging.makeFolder()
            } catch {
                self.cancellation = nil
                phase = earlier.phase
                summaryWording = { BookExportWording.shareFolderFailed }
                VoiceOverAnnouncer.announce(BookExportWording.shareFolderFailed, from: window)
                return nil
            }
        } else {
            staged = nil
        }
        stagedFolder = staged
        lastExportWasShared = staged != nil
        let folder = staged ?? destination
        // The name as the row shows it, taken before the run's hold lets go of the folder's scope.
        // (nil for a share, whose files go to the share sheet.)
        let knownFolderName = staged == nil ? shownFolderName : nil
        guard staged != nil || !Self.isInsideDataDirectory(folder) else {
            self.cancellation = nil
            phase = earlier.phase
            summaryWording = { BookExportWording.destinationInLibrary }
            VoiceOverAnnouncer.announce(BookExportWording.destinationInLibrary, from: window)
            return nil
        }
        // The folder speech exports keep their chapters in is emptied when a
        // speech export finishes, and of what a week left behind at a launch,
        // so nothing is exported into it.
        guard staged != nil || !Self.isFolder(folder, inside: speechEnvironment.storeRoot) else {
            self.cancellation = nil
            phase = earlier.phase
            summaryWording = { SpeechExportWording.destinationInKeptChapters }
            VoiceOverAnnouncer.announce(SpeechExportWording.destinationInKeptChapters, from: window)
            return nil
        }
        let access = self.access
        if staged == nil { Self.lastDestination = folder }
        // What the run needs is held for the whole of it, and let go at its end.
        let releaseHold = holdWhileExporting(folder)
        defer { releaseHold() }
        let delivery = self.delivery
        let memoryGuard = self.memoryGuard

        // The books are in use until the export ends, so no rule of the
        // feed engine removes a download it is reading (REV11 F1).
        let reading = books.map(\.id)
        Self.noteExportStarted(reading)
        Self.exporting.append(self)
        defer {
            Self.noteExportEnded(reading)
            Self.exporting.removeAll { $0 === self }
        }
        // Each file done, and each chapter of a text conversion (DR23), is
        // shown on the main actor, always the latest told, however the tasks
        // that show them interleave.
        let record = LatestReport<BookExportProgress>()
        let show: @Sendable (BookExportProgress) -> Void = { [weak self] progress in
            record.keep(progress)
            Task { @MainActor in
                guard let latest = record.latest else { return }
                self?.showProgress(latest)
            }
        }
        // The speech export's progress is kept as it is told, on the export's
        // own threads, so the end below reads the last of it for certain, and
        // shown on the main actor, always the latest, however the tasks that
        // show it interleave.
        let speechRecord = LatestReport<SpeechExportProgress>()
        let speech = SpeechExportContext(environment: speechEnvironment, progress: { [weak self] progress in
            speechRecord.keep(progress)
            Task { @MainActor in
                self?.showSpeechProgress(speechRecord.latest)
            }
        })
        // A chapter nested too deeply is put to the person (FR24): the export's
        // thread waits while the main actor asks. Stop or Close may come between
        // the thread's asking and the main actor's turn, when there is no alert
        // to take down yet, so the main actor looks again before it asks. With
        // nobody to ask, there is no question and such a chapter fails its file.
        let askAboutDeepChapters: ExportDeepChapterQuestioner.Ask? = deepChapterPrompt.map { prompt -> ExportDeepChapterQuestioner.Ask in
            return { question in
                let answer = try? AsyncBridge.waitForResult {
                    await Self.put(question, through: prompt, over: dialog, unless: cancellation)
                }
                return answer ?? .cancelExport
            }
        }
        // While spoken audio is made, a quit stops it cleanly first, with its
        // chapters kept, rather than cutting a chapter off midway.
        let underWay = speechFormat == nil ? nil : speechExportsUnderWay.begin(cancellation)
        let outcome = await OffMainWork.run {
            // The scratch folders an earlier run of the app left (the iPhone's; the Mac has none to sweep).
            delivery.removeStaleScratchFolders()
            let offers = books.map { BookExportService.offer(for: $0, access: access) }
            let export = {
                BookExportService.export(
                    offers,
                    kinds: kinds,
                    conversions: conversions,
                    to: folder,
                    access: access,
                    cancellation: cancellation,
                    progress: { done, total in show(BookExportProgress(done: done, total: total)) },
                    chapters: show,
                    speech: speech,
                    delivery: delivery,
                    memoryGuard: memoryGuard,
                    askAboutDeepChapters: askAboutDeepChapters,
                    asOffered: listed
                )
            }
            // The files are named for their book. A temporary one is always exported by itself.
            guard let own = books.first, !own.belongsToSharedLibrary else { return export() }
            return own.withBookLogging(export)
        }
        if let underWay {
            speechExportsUnderWay.ended(underWay)
        }
        self.cancellation = nil
        speechProgress = nil
        chapterReached = nil
        audioReached = nil
        // The finished report now has the actual names and omissions.
        pictureLosses = []
        phase = .finished(outcome)
        // Share opens the system's sheet with what was written, from a screen still open; else nothing is kept.
        if BookExportSharing.shouldOpenShareSheet(
            mode: staged == nil ? .saveToFolder : .share, exportedCount: outcome.exported.count, screenIsOpen: !isScreenClosed
        ) {
            filesToShare = outcome.exported
        } else {
            sharingEnded()
        }
        // The finished sentence is made from values taken now, by a closure that can be run again in another language.
        let latest = speechRecord.latest
        let format = speechFormat
        let folderName = knownFolderName
        // What the iPhone adds to the end's sentence: that iOS stopped the export, and that a question came with no one to ask.
        // iOS's words are for an export it stopped: one that finished before the stop took effect says it finished.
        let before = outcome.wasCancelled ? wordsBeforeTheEnd : nil
        wordsBeforeTheEnd = nil
        #if os(macOS)
        let after: String? = nil
        #else
        let after = questionPrompt?.wordsAfterTheEnd
        #endif
        let words: () -> String = {
            (before.map { $0 + " " } ?? "")
                + Self.finishedWords(outcome, folderName: folderName, latest: latest, speechFormat: format)
                + (after.map { " " + $0 } ?? "")
        }
        summaryWording = Self.didEverything(outcome) ? nil : words
        finishedWording = words
        if !isOfDeletedBook { VoiceOverAnnouncer.announce(words(), from: window, priority: announcementPriority) }
        return outcome
    }

    /// The sentence an export's end says: what was exported, what speech kept, and, for an MP3 with more chapters than it
    /// has chapters for, that. Made from values, so it can be made again in another interface language.
    private static func finishedWords(
        _ outcome: BookExportOutcome,
        folderName: String?,
        latest: SpeechExportProgress?,
        speechFormat: SpeechExportFormat?
    ) -> String {
        var sentences = [BookExportWording.finished(outcome, folderName: folderName)]
        if case .ended(let kept, let total)? = latest,
           let keptWords = SpeechExportWording.kept(done: kept, total: total) {
            sentences.append(keptWords)
        }
        // FLAC and PCM markers are reported by the audiobook exporter.
        if speechFormat == .mp3, case .ended(_, let chapters)? = latest,
           let note = SpeechExportWording.chapterLimit(format: .mp3, chapters: chapters),
           outcome.exported.contains(where: { $0.pathExtension == SpeechExportFormat.mp3.fileExtension }) {
            sentences.append(note)
        }
        return SentenceWording.joined(sentences)
    }

    /// Shows how far the export is, while it is still under way: a report
    /// arriving after it ended changes nothing. (Not private so that a test can
    /// show a chapter while it holds an export at a chosen place.)
    ///
    /// Only what changed is published: a text of thousands of short chapters
    /// reports faster than it is shown, so many reports show the same latest.
    func showProgress(_ progress: BookExportProgress) {
        guard isExporting else { return }
        if chapterReached != progress.chapter { chapterReached = progress.chapter }
        if audioReached != progress.audio { audioReached = progress.audio }
        let reached = Phase.exporting(done: progress.done, total: progress.total)
        if phase != reached { phase = reached }
    }

    /// Shows how far the speech export has come, while the export is still
    /// under way: a report arriving after it ended changes nothing, and once
    /// the speech export has ended the bar goes back to the items done.
    /// (Not private so that a test can show each stage while it holds an
    /// export at a chosen place.)
    func showSpeechProgress(_ progress: SpeechExportProgress?) {
        guard isExporting else { return }
        speechProgress = progress?.fraction == nil ? nil : progress
    }

    /// Puts `question` to the person through `prompt`, over `dialog`, on the
    /// main actor, unless `cancellation` says the export has stopped: Stop or
    /// Close may come between the export thread's asking and the main actor's
    /// turn, when there is no alert yet for `stop()` to take down, and a
    /// question for a stopped export would then be shown, over the Library
    /// window if the dialog had closed. A stopped export answers Cancel Export.
    @MainActor
    static func put(
        _ question: ExportDeepChapterQuestion,
        through prompt: DeepChapterPrompt,
        over dialog: PlatformWindow?,
        unless cancellation: BookExportCancellation
    ) async -> ExportDeepChapterAnswer {
        guard !cancellation.isCancelled else { return .cancelExport }
        return await prompt.ask(question, dialog)
    }

    /// Stops the export under way before its next file, or within a moment
    /// while a chapter is spoken or the audio file encoded. A question about a
    /// chapter nested too deeply that is on screen is answered Cancel Export,
    /// so the export, which waits for it, ends too.
    func stop() {
        cancellation?.cancel()
        deepChapterPrompt?.dismiss()
    }

    // MARK: Books Being Exported

    /// The books the exports under way read: every dialog's export counts
    /// apart (`BookHolds`).
    private static var exportsReading = BookHolds()

    /// The books the exports under way are reading now, by ID. The feed
    /// engine's rules never remove a download one of them reads, leaving it
    /// for their next pass (`LibraryViewModel.feedBooksInUse`), so no
    /// export loses its file partway (REV11 F1).
    static var booksBeingExported: Set<UUID> {
        exportsReading.bookIDs
    }

    /// The models whose exports are under way.
    private static var exporting: [BookExportModel] = []

    /// Stops every export of the book `bookID`, which is a temporary book that is deleted (FR131), as Stop does.
    static func stopExports(of bookID: UUID) {
        for model in exporting where model.books.contains(where: { $0.id == bookID }) { model.stop() }
    }

    /// Whether a temporary book was deleted while this exported it (FR131). Nobody is told how the export ended.
    var isOfDeletedBook: Bool { books.contains { $0.home.isGivenUp } }

    /// Notes that an export reads the books `bookIDs` from now until
    /// `noteExportEnded(_:)` says it ended.
    static func noteExportStarted(_ bookIDs: [UUID]) {
        exportsReading.hold(bookIDs)
    }

    /// Notes that an export of the books `bookIDs`, begun with
    /// `noteExportStarted(_:)`, has ended; a book another export still reads
    /// stays in use.
    static func noteExportEnded(_ bookIDs: [UUID]) {
        exportsReading.release(bookIDs)
    }

    /// Whether `folder` is TextMouth's data directory or inside it, where
    /// exported files would sit among the library's own folders and files.
    static func isInsideDataDirectory(_ folder: URL) -> Bool {
        isFolder(folder, inside: TextMouthPaths.root)
    }

    /// Whether `folder` is `root` or inside it.
    private static func isFolder(_ folder: URL, inside root: URL) -> Bool {
        folder.standardizedFileURL.path == root.standardizedFileURL.path
            || MaintenanceFileAccess.isItem(folder, inside: root)
    }

    /// Whether `outcome` did everything asked: wrote something, left out no
    /// picture and no chapter, and met no failure, no book in the cloud, and
    /// no Cancel. The dialog then closes; otherwise it stays, with the words
    /// that say what was not done to read again.
    static func didEverything(_ outcome: BookExportOutcome) -> Bool {
        !outcome.exported.isEmpty && outcome.failures.isEmpty && outcome.booksInCloud.isEmpty
            && outcome.pictureLosses.isEmpty && outcome.chapterLosses.isEmpty && !outcome.wasCancelled
    }

    // MARK: Choosing the Folder

    #if os(macOS)
    /// The settings of the folder chooser of the dialog's Choose Folder…
    /// button: one folder, with a button that makes a new one, starting in
    /// `folder`. Settings only; the panel is built where it is presented.
    static func makeDestinationPanel(startingIn folder: URL) -> FolderPanelSettings {
        FolderPanelSettings(
            canCreateDirectories: true,
            title: BookExportWording.panelTitle,
            message: BookExportWording.panelMessage,
            prompt: BookExportWording.panelPrompt,
            directoryURL: folder
        )
    }

    /// Opens the folder chooser, as a sheet on `window` when there is one,
    /// and makes the folder chosen the destination.
    func chooseDestination(from window: PlatformWindow?) {
        let panel = Self.makeDestinationPanel(startingIn: destination).makePanel()
        panel.present(on: window) { [weak self] response in
            guard response == .OK, let folder = panel.url else { return }
            self?.chooseDestination(folder)
        }
    }
    #else
    /// The iPhone's sheet opens the system's folder picker itself
    /// (`fileImporter`), which returns the folder to `chooseDestination(_:)`,
    /// so there is no panel to open here and choosing does nothing.
    func chooseDestination(from window: PlatformWindow?) {}
    #endif

    /// Makes `folder` the folder the items go to: the Mac's panel returned
    /// it, or the iPhone's picker, or the kept folder it starts with. The iPhone gives the folder's `name`,
    /// read under its scope.
    func chooseDestination(_ folder: URL, named name: String? = nil) {
        destination = folder
        destinationName = name
        isDestinationChosen = true
    }
}

// MARK: - An Export's Latest Progress

/// The latest progress an export has told, kept in a lock: the export
/// tells it on its own threads, the synthesizer's and the encoder's, and the
/// dialog reads it on the main actor.
private final class LatestReport<Value: Sendable>: Sendable {
    /// The latest progress, nil before the first.
    private let progress = OSAllocatedUnfairLock<Value?>(initialState: nil)

    /// The latest progress told, nil before the first.
    var latest: Value? {
        progress.withLock { $0 }
    }

    /// Keeps `progress` as the latest.
    func keep(_ progress: Value) {
        self.progress.withLock { $0 = progress }
    }
}
