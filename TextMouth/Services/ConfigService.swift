import Foundation
import Combine
import TextMouthBase
import TextMouthParsers

/// Mirrors the app's settings in config.json, in the data directory, where
/// they can be read and edited by hand.
///
/// The preferences store is the source of truth while TextMouth runs, and
/// config.json follows it: each settings change saves the file. At launch
/// the file's values are applied first, because the file is where settings
/// can change while TextMouth is closed. While TextMouth runs, a watcher
/// notices edits saved from outside, tells them from TextMouth's own saves
/// by their bytes rather than by timing, and publishes each once through
/// `externalEdits`. Everything here runs on the main actor, which owns all
/// of the watcher's state.
@MainActor
final class ConfigService: ObservableObject {
    /// The service for the data directory's config.json.
    static let shared = ConfigService()

    /// The settings as config.json holds them. Screens that manage a field of
    /// their own change it here and call `saveToDisk()`; the settings model
    /// keeps the fields it mirrors in step with the preferences.
    @Published var config: AppConfig = AppConfig()

    /// Publishes each edit of config.json made outside TextMouth, once, after
    /// `config` holds it. Delivery is synchronous on the main actor, so a
    /// subscriber applies edits in order and never receives TextMouth's own
    /// saves. The settings model applies these to the preferences.
    let externalEdits = PassthroughSubject<AppConfig, Never>()

    // MARK: - The File

    /// What config.json held when this service was created.
    enum LoadedFile: Equatable {
        /// There was no file: the first launch, or the file was deleted.
        case missing
        /// The file decoded, and `config` holds its values.
        case decoded
        /// The file exists but could not be read or decoded. It stays as it
        /// is, so whoever edited it can correct it.
        case unreadable
    }

    /// What config.json held when this service was created.
    private(set) var loadedFile: LoadedFile = .missing

    /// Whether config.json held a decodable file when this service was
    /// created; `config` then holds that file's values, which launch applies
    /// to the preferences. A file that leaves speed unset still counts, since
    /// it can hold every other setting.
    var hasExistingConfig: Bool { loadedFile == .decoded }

    /// The file to mirror in place of the data directory's, for tests.
    private let customFileURL: URL?

    /// config.json: the file this service was created for, or else the one
    /// in the data directory in use, which moves when the library does.
    var fileURL: URL { customFileURL ?? TextMouthPaths.configFile }

    /// Whether config.json can't be used now (FR02): this service follows
    /// the data directory's file, and the library model found the data
    /// directory unavailable. Nothing is read from it or written into it then.
    private var isFileUnavailable: Bool {
        customFileURL == nil && TextMouthPaths.isDataDirectoryUnavailable
    }

    /// Whether config.json was left unread or unsaved because the data
    /// directory was unavailable, so it is reconciled once it is back
    /// (`dataDirectoryBecameAvailable()`).
    private var skippedFileWhileUnavailable = false

    /// Whether config.json was found only in the cloud (FR02), so it was
    /// neither read nor written, since reading it would download it first
    /// and wait on the network. Said once in the debug log until the file is
    /// on this Mac again; every save until then tries again.
    private var isFileInCloud = false

    /// Whether config.json, in a cloud location, was not on this Mac at all
    /// when the launch, or the data directory's return, would have written
    /// it from this Mac's settings (risk 5 of the local-first research): it
    /// may not have arrived yet, so it was left unwritten, the preferences
    /// standing for it, as for a file only in the cloud. It is merged once a
    /// save, or the library's fetch of its files, finds it; a save a changed
    /// setting asks for writes it, missing or not, as substitutions.json is
    /// written only once a rule changes.
    private var awaitsFileOnItsWay = false

    // MARK: - Coalesced Saves

    /// How long a save asked for with `scheduleSave()` waits for the next
    /// change (PERF17).
    private let saveDelay: Duration

    /// The save delay TextMouth uses: long enough to span the steps of a
    /// slider being dragged or a stepper being held, short enough that the
    /// file follows a change within a moment.
    nonisolated static let defaultSaveDelay: Duration = .milliseconds(250)

    /// The save waiting for `saveDelay` to pass, if any.
    private var scheduledSave: Task<Void, Never>?
    /// Whether the waiting save may make a missing config.json: true when
    /// any save merged into it may (`scheduleSave(creatingAwaitedFile:)`).
    private var scheduledSaveMayCreateFile = true
    /// Whether the latest save failed, so an edit of the file found after it
    /// is the later change (`applyExternalEdit(_:)`, B434).
    private var lastSaveFailed = false

    /// Hears when the data directory is available again.
    private var availabilitySubscription: AnyCancellable?

    /// The file-system calls this service makes, replaceable so tests can
    /// count them.
    struct FileOperations {
        /// Replaces the file at a URL with new contents in one atomic step.
        var write: @MainActor (_ data: Data, _ url: URL) throws -> Void
        /// Opens a path for event notification only, returning a descriptor,
        /// or -1 when it cannot be opened.
        var openForEvents: @MainActor (_ path: String) -> Int32
        /// Closes a descriptor that `openForEvents` returned.
        var close: @MainActor (_ descriptor: Int32) -> Void
        /// Reads the file at a URL with dataless files left in the cloud
        /// (PERF17): a file only in the cloud throws the refusal
        /// `DatalessFiles.isDownloadRefusal` recognizes instead of being
        /// downloaded. Tests refuse reads with one of their own, since only
        /// a sync service makes dataless files.
        var read: @MainActor (_ url: URL) throws -> Data = { url in
            try DatalessFiles.withoutDownloading { try Data(contentsOf: url) }
        }

        /// The calls the app makes.
        static var system: FileOperations {
            FileOperations(
                write: { data, url in try SavedFile.write(data, to: url) },
                openForEvents: { path in Darwin.open(path, O_EVTONLY) },
                close: { descriptor in _ = Darwin.close(descriptor) }
            )
        }
    }

    /// The file-system calls in use.
    private let fileOperations: FileOperations

    // MARK: - Agreement With the File

    /// config.json's bytes as this process last wrote, loaded, or examined
    /// them. A file event that finds these bytes brings nothing new: it is
    /// TextMouth's own save, or an edit already applied or rejected. This
    /// replaces a half-second window after each save during which every
    /// event, an editor's included, used to be ignored.
    private var lastHandledContents: Data?

    /// The settings this process and config.json last agreed on: the ones it
    /// last loaded, wrote, or applied. Saving merges an edit it finds on disk
    /// against this, to tell the fields TextMouth changed since from the
    /// fields the edit changed. Nil until a file was decoded or written.
    private var lastSyncedConfig: AppConfig?

    // MARK: - Watcher State

    /// How long a burst of file events must stay quiet before the file is
    /// read.
    private let coalescingDelay: Duration

    /// The watcher of config.json: the app's one file watcher
    /// (`FileEventWatcher`), which follows the file when a save replaces it,
    /// looks again for one that went missing, and hands the settled bursts of
    /// events to `handleFileEvent(_:)`. Made at first use, since its calls
    /// reach this service.
    private lazy var watcher = FileEventWatcher(
        file: { [weak self] in self?.fileURL },
        // Nothing in a data directory found unavailable is watched (FR02);
        // reconciling the file when the library is back rearms the watcher.
        isAvailable: { [weak self] in self.map { !$0.isFileUnavailable } ?? false },
        events: FileEventWatcher.wholeFileEvents,
        quietPeriod: coalescingDelay,
        calls: .init(openForEvents: fileOperations.openForEvents, close: fileOperations.close),
        settled: { [weak self] events in self?.handleFileEvent(events) },
        gaveUp: { [weak self] in
            guard let self else { return }
            self.log("\(self.fileURL.path) is missing; watching resumes when TextMouth next saves the settings")
        }
    )

    // MARK: - Watcher Decision

    /// What the watcher does about a batch of file events.
    struct WatcherActions: Equatable {
        /// Watch the file now at the path: the watched one was renamed,
        /// deleted, or revoked, as when an atomic save renames a new file
        /// over it.
        let rearm: Bool
        /// Decode the file and apply it: it holds bytes this process has
        /// neither written nor seen.
        let reload: Bool
    }

    /// The watcher's decision for `event`, given config.json's bytes now (nil
    /// when there is no readable file) and the bytes this process last wrote,
    /// loaded, or examined.
    ///
    /// Comparing contents rather than the time since the last save is what
    /// tells TextMouth's own writes from anyone else's: an edit saved moments
    /// after TextMouth saved is still applied, and TextMouth's own save never
    /// is, however late its events arrive. Atomic saves replace the watched
    /// file, TextMouth's included, so the event alone decides whether to
    /// follow the file.
    nonisolated static func watcherActions(
        for event: DispatchSource.FileSystemEvent,
        fileContents: Data?,
        lastHandledContents: Data?
    ) -> WatcherActions {
        WatcherActions(
            rearm: FileEventWatcher.replacesWatchedFile(event),
            reload: fileContents.map { $0 != lastHandledContents } ?? false
        )
    }

    // MARK: - Settings

    /// The contents of config.json. Numeric and enum-backed fields follow
    /// `SettingsPolicy`, which supplies their defaults and validates them
    /// when the file is decoded.
    ///
    /// Which preferences the file carries, and why the others stay out of
    /// it, is set out in `Portability`, below.
    ///
    /// The file's keys that this TextMouth does not know are kept with the
    /// settings (`unknownKeys`, V04) and written back as they were.
    struct AppConfig: Codable, Equatable, KeepsUnknownKeysBesideSynthesizedCoding {
        var selectedVoiceID: String = ""
        /// Words per minute (50–650). 0 means "not yet set by user".
        var wordsPerMinute: Double = SettingsPolicy.wordsPerMinute.configDefault
        /// Pitch multiplier (0.5–2.0, default 1.0). 0 means "not yet set by user"
        var pitchMultiplier: Double = SettingsPolicy.pitchMultiplier.configDefault
        var selectedLanguage: String = ""
        /// Playback speed of an audiobook that keeps none of its own, as a multiple of normal speed (0.25–4, default 1).
        var defaultAudioSpeed: Double = SettingsPolicy.defaultAudioSpeed.configDefault
        /// Pitch of an audiobook that keeps none of its own, as a multiple of its own pitch (0.5–2, default 1, FR81).
        var defaultAudioPitch: Double = SettingsPolicy.defaultAudioPitch.configDefault
        var skipForwardUnit: String = ""
        var skipBackwardUnit: String = ""
        var importDeleteBehavior: ImportDeleteBehavior = SettingsPolicy.importDeleteBehavior.defaultValue
        /// What closing a temporary book does: delete it, ask when something was changed, or always ask (FR131).
        var temporaryBookClosing: TemporaryBookClosing = SettingsPolicy.temporaryBookClosing.defaultValue
        /// Path to the .TextMouth data directory. Empty string means default (~/.TextMouth).
        var dataDirectoryPath: String = ""
        /// Whether to show a confirmation dialog before removing a book
        var confirmBeforeDelete: Bool = true
        /// Shift+skip forward unit (secondary skip amount)
        var shiftSkipForwardUnit: String = ""
        /// Shift+skip backward unit (secondary skip amount)
        var shiftSkipBackwardUnit: String = ""
        /// Rewind-on-resume unit (none, sentence, paragraph, heading)
        var rewindOnResumeUnit: String = ""
        /// Whether smart mode is enabled (only rewind after long pauses)
        var rewindSmartMode: Bool = false
        /// Smart mode threshold in seconds (don't rewind if pause shorter than this)
        var rewindSmartThreshold: Double = SettingsPolicy.rewindSmartThreshold.configDefault
        /// Sleep timer fade-out duration in seconds (0 = instant pause)
        var sleepFadeOutDuration: Double = SettingsPolicy.sleepFadeOutDuration.configDefault
        /// Whether to automatically close the sleep timer sheet after setting a timer
        var sleepTimerAutoClose: Bool = true
        /// End-of-book behavior (stop, loop, continueNext)
        var endOfBookBehavior: String = ""
        /// Where the next book opens when listening goes on (this window, or
        /// a new window); empty until chosen, as `endOfBookBehavior` is
        var nextBookWindow: String = ""
        /// Punctuation pause level (0 = none, 1 = subtle, 2 = moderate, 3 = heavy)
        var punctuationPauseLevel: Double = SettingsPolicy.punctuationPauseLevel.configDefault
        /// Extra time between headings. An older file leaves the current choice alone.
        var headingPauseSeconds: Double?
        /// UUID of the last book that was opened/played (for quick-resume)
        var lastOpenedBookID: String = ""
        /// Auto-play when navigating to a heading, bookmark, or search result
        var autoPlayOnNavigate: Bool = false
        /// Move deleted books to Trash instead of permanently deleting
        var moveToTrashInsteadOfDeleting: Bool = true
        /// Whether an import keeps the original of each audio file it
        /// converts (Ogg, AC-3, and the rest) in the book's package, beside
        /// the converted file. Off by default; feed episodes never keep one.
        /// Only imports made while it is on keep anything.
        var keepsOriginalOfConvertedAudio: Bool = false
        /// Whether Bluetooth disconnect monitoring is enabled
        var bluetoothMonitoringEnabled: Bool = true
        /// Suppress window duration (seconds) after Bluetooth disconnect
        var bluetoothDisconnectDelay: Double = SettingsPolicy.bluetoothDisconnectDelay.configDefault
        /// Whether the experimental "restart sleep timer via media
        /// gesture" detector is enabled. Off by default — see
        /// MediaGestureDetector for rationale.
        var restartTimerGestureEnabled: Bool = false
        /// Comma-separated event-type sequence (see
        /// MediaGestureDetector.EventType) that triggers a sleep timer
        /// restart when matched within the configured time window.
        var restartTimerGesturePattern: String = AppConfig.defaultRestartTimerGesturePattern
        /// Maximum elapsed time in seconds across the gesture's event
        /// sequence. Anything longer breaks the match and starts the
        /// pattern over.
        var restartTimerGestureWindow: Double = SettingsPolicy.restartTimerGestureWindow.configDefault

        // MARK: Fields added after the file first shipped
        //
        // A file written before one of these existed lacks it. Each reads as
        // nil or empty then, which leaves the preference as it is, so a file
        // from an earlier version never resets a newer preference.

        /// Which per-book navigation menus the playback bar shows (a
        /// `PlaybackNavigationUnitControlMode` raw value); empty keeps the
        /// current choice.
        var playbackNavigationUnitControlMode: String = ""
        /// Whether the playback bar shows the bookmark button.
        var showBookmarkInPlaybackControls: Bool?
        /// Whether the playback bar shows the speed controls.
        var showSpeedInPlaybackControls: Bool?
        /// Whether the reader's toolbar shows an Export button (FR05).
        var showExportInReaderToolbar: Bool?
        /// Whether the reader names the speed beside time left and total
        /// time (P08): "3:44:01 left at 2.0x" for an audiobook not at 1x,
        /// "at 500 words a minute" for a text book.
        var includeSpeedWithTimes: Bool?
        /// Whether the reader screen shows the page being read (PG03), such
        /// as "Page 12 of 300", for a book with pages.
        var showsPageInReader: Bool?
        /// Whether Where Am I?'s summaries say the page being read (PG04),
        /// such as "Page 112 of 300", for a book with pages.
        var saysPageInWhereAmI: Bool?
        /// Whether a braille page takes its print name where it has one (FR68).
        var usesPrintPageNumbers: Bool?
        /// Whether formatted text paints the word being spoken as well as
        /// its sentence (Highlight each word, FR78).
        var highlightsEachWord: Bool?
        /// Whether Play, asked for from the paragraph VoiceOver is on in
        /// formatted text, starts there (Play from VoiceOver's place, FR78).
        var playsFromVoiceOverPlace: Bool?
        /// Whether a web link in formatted text, or in a feed's
        /// description, asks before it opens the browser or the mail app
        /// (Ask before opening web links, FR78).
        var asksBeforeOpeningWebLinks: Bool?
        /// Whether formatted text shows a book's own document in the
        /// book's own style (Use the book's style, FR78).
        var usesBookStyle: Bool?
        /// Whether sound effects play.
        var soundEffectsEnabled: Bool?
        /// How loud sound effects play, from 0 to 1, written to the
        /// hundredth: the precision Settings shows, as a percentage.
        var soundEffectsVolume: Double?
        /// The sound each playback event plays, keyed by the event's name as
        /// Settings shows it; "None" plays nothing. TextMouth writes every
        /// event; an event the file leaves out keeps its sound.
        var soundEffectAssignments: [String: String] = [:]
        /// Whether the text substitution rules apply. The rules themselves
        /// are kept in substitutions.json, beside this file.
        var substitutionsEnabled: Bool?
        /// How speech reads a run of a repeated symbol: "repeat" (every
        /// symbol), "count" ("7 asterisks"), or "omit" (a pause instead).
        /// Empty keeps the current choice.
        var repeatedSymbolStyle: String = ""
        /// The fewest symbols a run must have to be read as a count or left
        /// out, from 2 to 99, or -1 to read every symbol.
        var repeatedSymbolThreshold: Int?
        /// The symbols that can form runs, written together, such as
        /// "*-=_~#"; spaces, letters, and digits are ignored. Empty, like
        /// any empty text here, keeps the current symbols.
        var repeatedSymbolSet: String?
        /// The microphone the Record window records from, by its unique
        /// identifier (`RecordingInputChoice`). TextMouth writes it empty
        /// until one is chosen, when recordings use macOS's default input;
        /// empty, like any empty text here, keeps the current choice.
        var recordingInputDeviceID: String = ""
        /// Whether the Record window announces the level while recording
        /// (`RecordingLevelAnnouncements`).
        var recordingAnnouncesLevel: Bool?
        /// How many seconds apart it announces it, from 5 to 60.
        var recordingLevelAnnouncementSeconds: Double?
        /// What happens to the original audio of recordings and edited
        /// audiobooks (`AudioOriginalPolicy.Choice`): "keep", "delete", or
        /// "deleteAfterDays". Empty keeps the current choice. The name is
        /// from when only recordings kept an original.
        var recordingOriginalPolicy: String = ""
        /// How many days an original is kept when the choice is
        /// "deleteAfterDays", from 1 to 365.
        var recordingOriginalDays: Double?
        /// Whether an installed ffmpeg, when TextMouth finds one, runs the
        /// audio editor's filters (`AudioFilterEngine`), and writes MP3
        /// should TextMouth's own encoder be unavailable (`MP3Route`).
        var useInstalledFFmpeg: Bool?
        /// Whether the audio editor's Apply Filter plays a preview before
        /// applying a filter (`AudioEditorPreferences.previewFiltersFirst`).
        var audioEditorPreviewsFilters: Bool?
        /// Whether the audio editor plays half a second at the cursor after
        /// each move (`AudioEditorPreferences.playAfterMoves`).
        var audioEditorPlaysAfterMoves: Bool?
        /// The keyboard shortcuts of each action, keyed by the action's name
        /// as Settings shows it, in any letter case, in any of three forms
        /// (FR12, `ShortcutListing`): an action the user edited is a list of
        /// shortcuts such as ["option+shift+command+b"]
        /// (`KeyBinding.configText`), an empty list leaving it without one,
        /// or, when it works in a kind of window the user chose, an object
        /// such as {"keys": ["shift+command+t"], "worksIn": "Every window"}
        /// (FR12's branch E); every other action is text beginning with
        /// "default", such as "default: w". Writing a list or an object makes
        /// an action the user's, and writing "default" gives it back to
        /// TextMouth's defaults. A file in the old form, which earlier
        /// releases wrote as a list for every action and which holds no
        /// "default" and no object, makes the user's only the actions whose
        /// list differs from every default they had: a list equal to a
        /// default edits nothing (`KeyboardShortcutManager.adopt(_:in:)`).
        /// TextMouth writes every action from the record of the user's edits
        /// (`ShortcutEdits`); an action the file leaves out keeps its
        /// shortcuts.
        var keyboardShortcuts: [String: ShortcutListing] = [:]
        /// How soon a second press of a key must follow the first to make a
        /// double press, such as "w twice" in `keyboardShortcuts`, in
        /// seconds (FR12): one time for every shortcut, from 0.2 to 2 in
        /// tenths. A value out of range is read as the nearest bound, and
        /// one between tenths as the nearest tenth.
        var shortcutDoublePressSeconds: Double?
        /// Whether every feed is refreshed when TextMouth opens (FR03,
        /// `FeedSettings`).
        var feedRefreshAtLaunch: Bool?
        /// Hours between feed refreshes while TextMouth runs, 1 to 168, or 0
        /// to refresh only at launch and when asked.
        var feedRefreshIntervalHours: Int?
        /// The "List and download" choice (FR11, `FeedItemPolicy.Choice`):
        /// "everyListedNewestDownloaded" (every item listed, the newest
        /// downloaded), "everyListedDownloadsByHand", or "onlyNewestListed".
        /// Empty keeps the current choice, as does a name that is none of
        /// these. It replaced feedKeepEntries and feedAutoDownload, which a
        /// file written before it may still hold, and which are ignored.
        var feedItems: String = ""
        /// How many of each feed's newest items the choice downloads, or
        /// lists, from 1 to 2,000; a number outside that is read as the
        /// nearest of the two.
        var feedNewestCount: Int?
        /// Days after an episode plays to the end that its download is
        /// deleted, 0 (at once) to 365, or -1 never.
        var feedDeleteDownloadsDaysAfterPlayed: Int?
        /// Whether a refresh is announced in an alert.
        var feedRefreshAlert: Bool?
        /// Whether new episodes are announced in a notification.
        var feedNotifications: Bool?
        /// Where the diagnostic logs are written (`LogLocation`):
        /// "dataDirectory", in the data directory's Logs folder, or
        /// "machine", in this Mac's ~/Library/Logs/TextMouth. Empty keeps
        /// the current choice.
        var logLocation: String = ""
        /// The language transcription uses (`TranscriptionLanguage`), as a
        /// locale identifier such as "en-US" or "en-GB". Empty keeps the
        /// current choice, as does an identifier that cannot be one.
        var transcriptionLocale: String = ""
        /// Whether TextMouth offers to transcribe each audiobook just
        /// imported (`TranscriptionPreferences.offerAfterImport`).
        var offerTranscriptionAfterImport: Bool?
        /// The Library window's views, in order (October 30, 2026,
        /// `LibraryViewDefinitionList`): an array of objects, one per view,
        /// each with its "id" and "visibility", and, for a view the listener
        /// made or a built-in view they changed, its "name" and "filter".
        /// Each entry is read on its own: one this TextMouth cannot read is
        /// kept as it is and never offered, and a value out of range is
        /// repaired. Nil, or an empty array, leaves the views as they are.
        var libraryViews: [JSONValue]?
        /// What a title's leading article does in the Library's lists
        /// (`LeadingArticles`, November 13, 2026): "partOfTitle", as
        /// written; "ignoredWhenTyping", passed over when typing a title's
        /// first letters; or "ignoredWhenTypingAndSorting", passed over when
        /// sorting too, the rows showing "Hobbit, The". Empty keeps the
        /// current choice, as does a name that is none of these.
        var leadingArticles: String = ""
        /// Which descriptions of pictures are spoken (`PictureReading`):
        /// "all", the author's and the computer's; "authorOnly", never the
        /// computer's; or "none". Empty keeps the current choice, as does a
        /// name that is none of these.
        var pictureReading: String = ""
        /// The user's own instructions to the language model that
        /// describes pictures (`PictureInstructions`), on one line and at
        /// most 500 characters; longer text is cut. Empty means none. A
        /// file without the key leaves the instructions as they are.
        var pictureDescriptionInstructions: String?
        /// Whether a cell of a spreadsheet, or of any other book's table, is
        /// read after its column's name
        /// (`SpreadsheetPreferences.namesColumns`, FR58, FR25).
        var namesSpreadsheetColumns: Bool?

        /// Keep a protected book's reading in an encrypted file (FR41).
        var keepsSealedText: Bool?
        /// Whether a document's headers and footers are read with its text
        /// (`DocumentPreferences.readsHeadersAndFooters`, DR16).
        var readsHeadersAndFooters: Bool?
        /// Whether the comments on a document are read after its text
        /// (`DocumentPreferences.readsComments`, DR15).
        var readsDocumentComments: Bool?
        /// Whether slide headings say their numbers (DR16). On by default.
        var readsSlideNumbers: Bool?
        /// Whether audiobooks' Library rows say who narrates them
        /// (`LibraryRowPreferences.showsNarrator`, FR121).
        var showsNarratorInLibraryRows: Bool?
        /// The braille table TextMouth reads and writes braille with
        /// (`BraillePreferences`), by its stored value: a bundled table's
        /// file name, such as "en-ueb-g2.ctb", or "mac:" and the file name of
        /// one of this Mac's VoiceOver tables, such as "mac:fr-bfu-g2.ctb".
        /// Empty keeps the current choice, as does a bare name this platform
        /// lacks (the file keeps such a name for the platform that has the
        /// table: `SettingsViewModel` writes it back as it was until the
        /// table is changed on this device). A Mac table's value is taken as it is, without reading this
        /// Mac's tables (`BrailleTableCatalog.storableValue(_:)`), and is
        /// checked before its first use, as one chosen in Settings is
        /// (`MacBrailleTableCheck`), or refused by name if this Mac lacks it.
        var brailleTable: String = ""
        /// The braille file characters TextMouth imports a BRF or BRL file
        /// with (`BraillePreferences.fileCode`), by the code's id:
        /// "ascii-na" (North American Braille ASCII) or "ascii-eurobraille".
        /// Empty keeps the current choice, as does an id this TextMouth
        /// lacks, and "unicode", which an import recognizes by a file's bytes
        /// and never takes from the setting (`BrailleFileCode.importChoices`).
        var brailleFileCode: String = ""

        /// The top-level keys of config.json that this TextMouth does not
        /// know (V04, `UnknownKeys`): a later TextMouth's settings, or a
        /// note someone kept in the file by hand. They are read with the
        /// file (`ConfigService.decode(_:)`), kept through every change of a
        /// setting, since a change is made to the configuration in use and
        /// never by making a new one, and written back with the file
        /// (`ConfigService.fileData(for:)`). They take part in `==`, so a
        /// file that differs from the settings in use only in such a key is
        /// still taken up, and the merge of an edit found on disk
        /// (`ConfigService.merging(ours:theirs:base:)`), which compares the
        /// configurations as the file holds them, takes the file's, since
        /// nothing here ever changes one. The synthesized encoder passes
        /// them over, and the decoder below does not read them.
        var unknownKeys = UnknownKeys()

        /// Whether `name` is a key of config.json that this version knows
        /// (`KeepsUnknownKeysBesideSynthesizedCoding`).
        static func isCodingKey(_ name: String) -> Bool {
            CodingKeys(stringValue: name) != nil
        }

        /// Decodes config.json one field at a time, because people edit it
        /// by hand. A missing field keeps its default (older files lack newer
        /// fields). A field that is unreadable, out of range, or unsupported
        /// is repaired and logged by `LenientFields` rather than failing the
        /// whole file, so one bad value can never discard the others.
        init(from decoder: Decoder) throws {
            let fields = LenientFields(try decoder.container(keyedBy: CodingKeys.self), source: "config.json")
            // The property defaults above are the only copy of each default.
            let fallback = AppConfig()
            selectedVoiceID = fields.value(.selectedVoiceID, default: fallback.selectedVoiceID)
            wordsPerMinute = fields.number(.wordsPerMinute, rule: SettingsPolicy.wordsPerMinute)
            pitchMultiplier = fields.number(.pitchMultiplier, rule: SettingsPolicy.pitchMultiplier)
            selectedLanguage = fields.value(.selectedLanguage, default: fallback.selectedLanguage)
            defaultAudioSpeed = fields.number(.defaultAudioSpeed, rule: SettingsPolicy.defaultAudioSpeed)
            defaultAudioPitch = fields.number(.defaultAudioPitch, rule: SettingsPolicy.defaultAudioPitch)
            skipForwardUnit = fields.rawChoice(.skipForwardUnit, rule: SettingsPolicy.skipForwardUnit)
            skipBackwardUnit = fields.rawChoice(.skipBackwardUnit, rule: SettingsPolicy.skipBackwardUnit)
            importDeleteBehavior = fields.choice(.importDeleteBehavior, rule: SettingsPolicy.importDeleteBehavior)
            temporaryBookClosing = fields.choice(.temporaryBookClosing, rule: SettingsPolicy.temporaryBookClosing)
            // Applying "" moves the library to the default location at once,
            // so an unreadable path keeps the directory already in use.
            dataDirectoryPath = fields.value(
                .dataDirectoryPath,
                default: fallback.dataDirectoryPath,
                ifUnreadable: Self.currentDataDirectoryPath
            )
            confirmBeforeDelete = fields.value(.confirmBeforeDelete, default: fallback.confirmBeforeDelete)
            shiftSkipForwardUnit = fields.rawChoice(.shiftSkipForwardUnit, rule: SettingsPolicy.shiftSkipForwardUnit)
            shiftSkipBackwardUnit = fields.rawChoice(.shiftSkipBackwardUnit, rule: SettingsPolicy.shiftSkipBackwardUnit)
            rewindOnResumeUnit = fields.rawChoice(.rewindOnResumeUnit, rule: SettingsPolicy.rewindOnResumeUnit)
            rewindSmartMode = fields.value(.rewindSmartMode, default: fallback.rewindSmartMode)
            rewindSmartThreshold = fields.number(.rewindSmartThreshold, rule: SettingsPolicy.rewindSmartThreshold)
            sleepFadeOutDuration = fields.number(.sleepFadeOutDuration, rule: SettingsPolicy.sleepFadeOutDuration)
            sleepTimerAutoClose = fields.value(.sleepTimerAutoClose, default: fallback.sleepTimerAutoClose)
            endOfBookBehavior = fields.rawChoice(.endOfBookBehavior, rule: SettingsPolicy.endOfBookBehavior)
            nextBookWindow = fields.rawChoice(.nextBookWindow, rule: SettingsPolicy.nextBookWindow)
            punctuationPauseLevel = fields.number(.punctuationPauseLevel, rule: SettingsPolicy.punctuationPauseLevel)
            headingPauseSeconds = fields.optionalValue(.headingPauseSeconds) { SettingsPolicy.validatedHeadingPause($0) }
            lastOpenedBookID = fields.value(.lastOpenedBookID, default: fallback.lastOpenedBookID)
            autoPlayOnNavigate = fields.value(.autoPlayOnNavigate, default: fallback.autoPlayOnNavigate)
            moveToTrashInsteadOfDeleting = fields.value(
                .moveToTrashInsteadOfDeleting,
                default: fallback.moveToTrashInsteadOfDeleting
            )
            keepsOriginalOfConvertedAudio = fields.value(
                .keepsOriginalOfConvertedAudio,
                default: fallback.keepsOriginalOfConvertedAudio
            )
            bluetoothMonitoringEnabled = fields.value(
                .bluetoothMonitoringEnabled,
                default: fallback.bluetoothMonitoringEnabled
            )
            bluetoothDisconnectDelay = fields.number(
                .bluetoothDisconnectDelay,
                rule: SettingsPolicy.bluetoothDisconnectDelay
            )
            restartTimerGestureEnabled = fields.value(
                .restartTimerGestureEnabled,
                default: fallback.restartTimerGestureEnabled
            )
            restartTimerGesturePattern = fields.value(
                .restartTimerGesturePattern,
                default: fallback.restartTimerGesturePattern
            )
            restartTimerGestureWindow = fields.number(
                .restartTimerGestureWindow,
                rule: SettingsPolicy.restartTimerGestureWindow
            )
            playbackNavigationUnitControlMode = fields.rawChoice(
                .playbackNavigationUnitControlMode,
                rule: SettingsPolicy.playbackNavigationUnitControlMode
            )
            showBookmarkInPlaybackControls = fields.optionalFlag(.showBookmarkInPlaybackControls)
            showSpeedInPlaybackControls = fields.optionalFlag(.showSpeedInPlaybackControls)
            showExportInReaderToolbar = fields.optionalFlag(.showExportInReaderToolbar)
            includeSpeedWithTimes = fields.optionalFlag(.includeSpeedWithTimes)
            showsPageInReader = fields.optionalFlag(.showsPageInReader)
            saysPageInWhereAmI = fields.optionalFlag(.saysPageInWhereAmI)
            usesPrintPageNumbers = fields.optionalFlag(.usesPrintPageNumbers)
            highlightsEachWord = fields.optionalFlag(.highlightsEachWord)
            playsFromVoiceOverPlace = fields.optionalFlag(.playsFromVoiceOverPlace)
            asksBeforeOpeningWebLinks = fields.optionalFlag(.asksBeforeOpeningWebLinks)
            usesBookStyle = fields.optionalFlag(.usesBookStyle)
            soundEffectsEnabled = fields.optionalFlag(.soundEffectsEnabled)
            soundEffectsVolume = fields.optionalNumber(.soundEffectsVolume, rule: SettingsPolicy.soundEffectsVolume)
            soundEffectAssignments = fields.entries(
                .soundEffectAssignments,
                rule: SettingsPolicy.soundEffectAssignments
            )
            substitutionsEnabled = fields.optionalFlag(.substitutionsEnabled)
            repeatedSymbolStyle = fields.rawChoice(.repeatedSymbolStyle, rule: SettingsPolicy.repeatedSymbolStyle)
            repeatedSymbolThreshold = fields.optionalThreshold(
                .repeatedSymbolThreshold,
                rule: SettingsPolicy.repeatedSymbolThreshold
            )
            repeatedSymbolSet = fields.optionalCharacterSet(.repeatedSymbolSet, rule: SettingsPolicy.repeatedSymbolSet)
            recordingInputDeviceID = fields.value(.recordingInputDeviceID, default: fallback.recordingInputDeviceID)
            recordingAnnouncesLevel = fields.optionalFlag(.recordingAnnouncesLevel)
            recordingLevelAnnouncementSeconds = fields.optionalNumber(
                .recordingLevelAnnouncementSeconds,
                rule: SettingsPolicy.recordingLevelAnnouncementSeconds
            )
            recordingOriginalPolicy = fields.rawChoice(.recordingOriginalPolicy, rule: SettingsPolicy.recordingOriginalPolicy)
            recordingOriginalDays = fields.optionalNumber(.recordingOriginalDays, rule: SettingsPolicy.recordingOriginalDays)
            useInstalledFFmpeg = fields.optionalFlag(.useInstalledFFmpeg)
            audioEditorPreviewsFilters = fields.optionalFlag(.audioEditorPreviewsFilters)
            audioEditorPlaysAfterMoves = fields.optionalFlag(.audioEditorPlaysAfterMoves)
            keyboardShortcuts = fields.entries(.keyboardShortcuts, rule: SettingsPolicy.keyboardShortcuts)
            // Moved into range and to the nearest tenth, which is logged as a
            // repair, as a clamped number is.
            shortcutDoublePressSeconds = fields.optionalValue(.shortcutDoublePressSeconds) { (seconds: Double) in
                SettingsPolicy.validatedDoublePressSeconds(seconds)
            }
            feedRefreshAtLaunch = fields.optionalFlag(.feedRefreshAtLaunch)
            feedRefreshIntervalHours = fields.optionalThreshold(
                .feedRefreshIntervalHours,
                rule: SettingsPolicy.feedRefreshIntervalHours
            )
            feedItems = fields.rawChoice(.feedItems, rule: SettingsPolicy.feedItems)
            // Moved into range, which is logged as a repair; a number that is
            // not whole is unreadable, and leaves the setting alone.
            feedNewestCount = fields.optionalValue(.feedNewestCount) { (count: Int) in
                SettingsPolicy.feedNewestCount.validated(count)
            }
            feedDeleteDownloadsDaysAfterPlayed = fields.optionalThreshold(
                .feedDeleteDownloadsDaysAfterPlayed,
                rule: SettingsPolicy.feedDeleteDownloadsDaysAfterPlayed
            )
            feedRefreshAlert = fields.optionalFlag(.feedRefreshAlert)
            feedNotifications = fields.optionalFlag(.feedNotifications)
            logLocation = fields.rawChoice(.logLocation, rule: SettingsPolicy.logLocation)
            // An identifier that cannot be one is repaired to empty, and
            // logged, so it leaves the current language alone.
            transcriptionLocale = fields.value(.transcriptionLocale, default: fallback.transcriptionLocale) {
                TranscriptionLanguage.validated($0) ?? ""
            }
            offerTranscriptionAfterImport = fields.optionalFlag(.offerTranscriptionAfterImport)
            // Any array of values: the list reads each entry on its own, with
            // its own bounds, when the settings model applies the file. An
            // empty array is no request, as an empty text is.
            libraryViews = fields.optionalValue(.libraryViews) { (entries: [JSONValue]) in
                entries.isEmpty ? nil : entries
            }
            leadingArticles = fields.rawChoice(.leadingArticles, rule: SettingsPolicy.leadingArticles)
            pictureReading = fields.rawChoice(.pictureReading, rule: SettingsPolicy.pictureReading)
            pictureDescriptionInstructions = fields.optionalValue(.pictureDescriptionInstructions) { (text: String) in
                PictureInstructions.validated(text)
            }
            namesSpreadsheetColumns = fields.optionalFlag(.namesSpreadsheetColumns)
            keepsSealedText = fields.optionalFlag(.keepsSealedText)
            readsHeadersAndFooters = fields.optionalFlag(.readsHeadersAndFooters)
            readsDocumentComments = fields.optionalFlag(.readsDocumentComments)
            readsSlideNumbers = fields.optionalFlag(.readsSlideNumbers)
            showsNarratorInLibraryRows = fields.optionalFlag(.showsNarratorInLibraryRows)
            // Without reading this Mac's tables (review R3): decoding runs on
            // the main thread at every launch. A bare table name this platform
            // lacks, such as the iPhone's `en-nz-g2.ctb` on the Mac, is not
            // this platform's to use and is not repaired: the value is kept as
            // the file has it, so it survives a launch's save (the setting
            // never takes it: `SettingsViewModel.adoptServicePreferences`). Any
            // other value this platform cannot take is repaired to empty.
            brailleTable = fields.value(.brailleTable, default: fallback.brailleTable) {
                BrailleTableCatalog.storableValue($0) ?? (BrailleTableSource.isBareTableName($0) ? $0 : "")
            }
            // An id this TextMouth lacks is repaired to empty, and logged, so
            // it leaves the current braille file characters alone.
            brailleFileCode = fields.value(.brailleFileCode, default: fallback.brailleFileCode) {
                BrailleFileCode.importChoice(withID: $0) == nil ? "" : $0
            }
        }

        init() {}

        /// The `dataDirectoryPath` describing the data directory in use: empty
        /// for the default location, otherwise its full path.
        static var currentDataDirectoryPath: String {
            TextMouthPaths.isCustomPath ? TextMouthPaths.rootPath : ""
        }

        /// Three previous-track presses in a row: the restart-timer gesture
        /// until the user picks another, shared with the Settings model.
        static let defaultRestartTimerGesturePattern = "previousTrack,previousTrack,previousTrack"

        // MARK: Portability

        /// Which preferences config.json carries (TODO C04).
        ///
        /// Every preference TextMouth keeps is portable or machine-local. A
        /// portable preference is mirrored in config.json, so it can be set
        /// by editing the file and travels with it to another Mac: the
        /// settings model writes it into the file and applies the file's
        /// value back. A machine-local one describes this Mac, or what
        /// TextMouth was last doing on it, so it stays out of the mirror.
        ///
        /// The tests take their expected sets from these lists: every
        /// preference the settings model and the services keep must be
        /// listed, every listed config.json field must be in the file, and
        /// every portable preference must survive a round trip through it.
        enum Portability {
            /// Portable preferences kept in the preferences store, each with
            /// the config.json field that carries it, by Settings tab.
            static let mirrored: [(storeKey: String, field: String)] = {
                // Voice.
                var mirrored = sameNames(["selectedVoiceID", "wordsPerMinute", "pitchMultiplier", "selectedLanguage"])
                // Playback, its Audiobooks section first (FR74).
                mirrored += sameNames([
                    "defaultAudioSpeed", "defaultAudioPitch",
                    "skipForwardUnit", "skipBackwardUnit", "shiftSkipForwardUnit", "shiftSkipBackwardUnit",
                    "rewindOnResumeUnit", "rewindSmartMode", "rewindSmartThreshold", "punctuationPauseLevel", "headingPauseSeconds",
                    "autoPlayOnNavigate", "endOfBookBehavior", "nextBookWindow", "sleepFadeOutDuration", "sleepTimerAutoClose",
                    "playbackNavigationUnitControlMode", "showBookmarkInPlaybackControls",
                    "showSpeedInPlaybackControls", "showExportInReaderToolbar", "includeSpeedWithTimes",
                    "showsPageInReader", "saysPageInWhereAmI", "usesPrintPageNumbers", "highlightsEachWord", "playsFromVoiceOverPlace",
                    "asksBeforeOpeningWebLinks", "usesBookStyle",
                ])
                // Shortcuts: the record of the ones the user edited (FR12),
                // which the file lists with every other action's defaults,
                // and the double-press time.
                mirrored.append((storeKey: KeyboardShortcutManager.editsPreference.key, field: "keyboardShortcuts"))
                mirrored += sameNames([KeyboardShortcutManager.doublePressTimePreference.key])
                // Text: the switch and the repeated-symbol settings. The rules
                // are kept in substitutions.json.
                mirrored += sameNames([
                    "substitutionsEnabled", "repeatedSymbolStyle", "repeatedSymbolThreshold", "repeatedSymbolSet",
                ])
                // Sounds.
                mirrored += sameNames(["soundEffectsEnabled", "soundEffectsVolume", "soundEffectAssignments"])
                // Recording: the microphone the Record window remembers, and
                // its level announcements.
                mirrored += sameNames(RecordingPreferences.keys)
                // Audio editing: how long the original audio of recordings and
                // edited audiobooks is kept, whether an installed ffmpeg runs
                // filters, and whether the editor previews a
                // filter before applying it and plays half a second after
                // each move.
                mirrored += sameNames(AudioEditingPreferences.keys)
                // Miscellaneous.
                mirrored += sameNames([
                    "bluetoothMonitoringEnabled", "bluetoothDisconnectDelay", "restartTimerGestureEnabled",
                    "restartTimerGesturePattern", "restartTimerGestureWindow",
                ])
                // Feeds (FR03), which the feed engine keeps, with the "List and
                // download" choice and its number (FR11).
                mirrored += sameNames([
                    "feedRefreshAtLaunch", "feedRefreshIntervalHours", "feedItems", "feedNewestCount",
                    "feedDeleteDownloadsDaysAfterPlayed", "feedRefreshAlert", "feedNotifications",
                ])
                // Storage: where the logs are written, which the log writer
                // keeps. The tab's other choices config.json alone holds.
                mirrored += sameNames(["logLocation"])
                // Transcription: the language it uses, which
                // TranscriptionLanguage keeps, and whether it is offered
                // after an import (FR05).
                mirrored += sameNames(["transcriptionLocale", "offerTranscriptionAfterImport"])
                // Library (October 30, 2026): the Library window's views,
                // which the views store keeps (`LibraryViewDefinitionStore`).
                mirrored += sameNames([LibraryViewDefinitionList.fileKey])
                // And what a title's leading article does in its lists, which
                // the Library windows read (`LeadingArticles`, November 13, 2026).
                mirrored += sameNames([SettingsPolicy.leadingArticles.key])
                // Pictures: which descriptions are spoken, and the user's
                // instructions to the language model (`PicturePreferences`).
                mirrored += sameNames(PicturePreferences.keys)
                // Tables and Spreadsheets: whether each cell follows its column's name (FR58, FR25).
                mirrored += sameNames([SpreadsheetPreferences.namesColumns.key, LibraryRowPreferences.showsNarrator.key])
                mirrored += sameNames([SealedText.preference.key])
                // Documents: whether their headers and footers (DR16) and their comments (DR15) are read.
                mirrored += sameNames(MarginReading.switches.map(\.key))
                // Braille (FMT21): the table braille files are read and written with.
                // And the braille file characters a BRF or BRL file is imported in (braillecodes).
                mirrored += sameNames(["brailleTable", "brailleFileCode"])
                return mirrored
            }()

            /// Portable preferences config.json alone holds: the Storage
            /// settings' import and removal choices, and what closing a
            /// temporary book does (FR131).
            static let fileOnly = [
                "importDeleteBehavior", "confirmBeforeDelete", "moveToTrashInsteadOfDeleting",
                "keepsOriginalOfConvertedAudio", "temporaryBookClosing",
            ]

            /// Preferences-store keys an earlier release wrote, read once to
            /// move what they held and never written again, so each stays
            /// as a copy to go back to; neither mirrored nor written to
            /// config.json.
            /// - `customKeyboardBindings`: every action's keys, as saved
            ///   before the record of the user's edits (FR12). The move to
            ///   the record reads it at the first launch without one
            ///   (`KeyboardShortcutManager.moveSavedShortcutsIfNeeded`).
            /// - `feedKeepEntries` and `feedAutoDownload`: how many entries
            ///   each feed kept, and whether new episodes downloaded by
            ///   themselves, before the "List and download" choice (FR11).
            ///   The move to the choice reads them at the first launch
            ///   without one (`FeedSettings.moveToItemPolicyIfNeeded(in:)`).
            static let retiredStoreKeys = [KeyboardShortcutManager.savedMapKey] + FeedSettings.retiredPreferenceKeys

            /// Machine-local values config.json holds without mirroring them.
            /// - `dataDirectoryPath`: where this Mac keeps its library. The
            ///   Storage settings manage it: TextMouth always writes the
            ///   directory in use, and a different path in the file asks the
            ///   library to move there rather than being copied as a setting.
            /// - `lastOpenedBookID`: a book in this Mac's library, which the
            ///   library records when a book opens.
            static let localFields = ["dataDirectoryPath", "lastOpenedBookID"]

            /// Machine-local preferences-store keys, never written to
            /// config.json.
            /// - `textMouthDataDirectory`: the data directory's location, the
            ///   store's copy of `dataDirectoryPath`.
            /// - `textMouthDataDirectoryBookmark` and `textMouthLibraryIdentity`:
            ///   a bookmark of that folder, and the identity of the library
            ///   this Mac expects in it (`DataDirectoryPreferences`, FR02).
            /// - `textMouthSessionMacID`: the ID naming this Mac's lease in a
            ///   library other Macs can open (`LibrarySessionLease`, FR02).
            /// - `sleepTimer.lastUsedDuration`: the last sleep timer started,
            ///   which restarting the timer reuses: state, not a setting.
            /// - `NSQuitAlwaysKeepsWindows`: window restoration, which
            ///   TextMouth turns off at every launch. AppKit keeps this Mac's
            ///   window positions in the store too, and they stay there.
            /// - `editTextExplained`: whether Edit Text has explained what it
            ///   does on this Mac (FR05): state, not a setting.
            /// - `editManifestExplained`: whether Edit Manifest has explained
            ///   what it does on this Mac (FR17): state, not a setting.
            /// - `library.finishedBooksAtEndVersion`: the version of the
            ///   one-time move of finished books to their ends made on this
            ///   Mac (`LibraryViewModel.finishedBooksAtEndKey`, P07): state,
            ///   not a setting.
            /// - `bookContentMode`: how this device's readers show a book's
            ///   text, as Formatted Text, Plain Text, or not at all
            ///   (`BookContentMode`, FR78): a choice for this screen, which
            ///   a Mac and a phone make apart.
            /// - `movesVoiceOverToSpokenParagraph`: whether VoiceOver moves on
            ///   with the speech in the book's text
            ///   (`FormattedTextFollowPolicy.movesVoiceOverPreference`, FR78):
            ///   a choice about this device's VoiceOver and braille display,
            ///   as the iPhone's Follow in Braille, which it replaced, was.
            /// - `feedPlaybackPlaces`: which feeds have a voice and speed of
            ///   their own, a copy for what plays before their records are
            ///   read (`PlaybackFeedPlaces`, FR23).
            /// - `recordingOriginalPolicyOfOlderBooks`: the longest time this
            ///   device has kept original audio, which the originals of
            ///   books that record no policy of their own follow
            ///   (`AudioOriginalPolicy.olderBooksPreference`): state, not a
            ///   setting.
            /// - `spreadsheetColumnNamesProgress`: how far this device's
            ///   spreadsheets have followed "Say column names before cells"
            ///   (`SpreadsheetPreferences.progress`, FR58): state, not a
            ///   setting.
            /// - `bookColumnNamesProgress`: the same for the tables of its
            ///   other books (`BookTableReading.progress`, FR25).
            /// - `documentReadingProgress`: the same for the Documents
            ///   switches (`DocumentPreferences.progress`, DR15, DR16).
            static let localStoreKeys = DataDirectoryPreferences.keys
                + [LibrarySessionLease.macIDPreference.key, "sleepTimer.lastUsedDuration", "NSQuitAlwaysKeepsWindows"]
                + [BookTextEditor.explainedPreference.key, BookManifestEditor.explainedPreference.key]
                + [LibraryViewModel.finishedBooksAtEndKey, BookContentMode.preference.key]
                + [SpreadsheetPreferences.progress.key, BookTableReading.progress.key, DocumentPreferences.progress.key]
                + [FormattedTextFollowPolicy.movesVoiceOverPreference.key, AudioOriginalPolicy.olderBooksPreference.key]
                + [PlaybackFeedPlaces.preference.key]
                + SyncPreferences.keys

            /// Pairs each key with the config.json field of the same name.
            private static func sameNames(_ keys: [String]) -> [(storeKey: String, field: String)] {
                keys.map { (storeKey: $0, field: $0) }
            }
        }
    }

    // MARK: - Lifecycle

    /// Creates a service and loads its file before returning.
    ///
    /// - Parameters:
    ///   - fileURL: The file to mirror. Nil, as `shared` uses, follows the
    ///     data directory in use; tests pass a file of their own.
    ///   - fileOperations: The file-system calls to make; tests count them.
    ///   - coalescingDelay: How long a burst of file events must stay quiet
    ///     before the watcher reads the file.
    ///   - saveDelay: How long a save asked for with `scheduleSave()` waits
    ///     for the next change.
    init(
        fileURL: URL? = nil,
        fileOperations: FileOperations = .system,
        coalescingDelay: Duration = .milliseconds(200),
        saveDelay: Duration = ConfigService.defaultSaveDelay
    ) {
        customFileURL = fileURL
        self.fileOperations = fileOperations
        self.coalescingDelay = coalescingDelay
        self.saveDelay = saveDelay
        loadFromDisk()
        if fileURL == nil {
            availabilitySubscription = NotificationCenter.default
                .publisher(for: .dataDirectoryDidBecomeAvailable)
                .sink { [weak self] _ in self?.dataDirectoryBecameAvailable() }
        }
    }

    /// Starts following config.json for edits made outside TextMouth. Launch
    /// calls this once it has reconciled the file with the preferences.
    func startWatching() {
        watcher.start()
    }

    /// Stops following config.json: a save waiting for its delay is written
    /// first, pending checks and searches are dropped, and the watched file's
    /// descriptor is closed once its source is cancelled. Events that arrive
    /// later are ignored.
    func shutdown() {
        flushScheduledSave()
        watcher.stop()
        availabilitySubscription = nil
    }

    /// Follows config.json again once the data directory is back (FR02).
    /// When this service left the file unread or unsaved meanwhile, the file
    /// is first reconciled as an edit found on disk: each setting changed
    /// here meanwhile keeps its new value, every other one takes the file's,
    /// and the result is published for the settings model to apply, then
    /// saved. The settings in use when the file was first skipped stand for
    /// what it last held. A watcher that lost the file while the library was
    /// away attaches to it again, and checks it, so an edit saved elsewhere
    /// meanwhile is applied too; one still attached is left as it is.
    func dataDirectoryBecameAvailable() {
        guard !isFileUnavailable else { return }
        if skippedFileWhileUnavailable {
            skippedFileWhileUnavailable = false
            // A reconciliation, not a changed setting: a file not here yet
            // in a cloud location is waited for (risk 5).
            saveToDisk(creatingAwaitedFile: false)
        }
        if !watcher.isArmed {
            watcher.rearm()
        }
    }

    // MARK: - Persistence

    /// Saves config.json once changes pause for `saveDelay` (PERF17): each
    /// settings change asks for a save, and a burst of them, such as a
    /// slider moved through its steps, writes the file once. `config` holds
    /// every change at once; only the file waits. A save made meanwhile with
    /// `saveToDisk()` writes it at once instead, and `flushScheduledSave()`
    /// does when TextMouth quits or the data directory moves.
    ///
    /// - Parameter creatingAwaitedFile: Whether the save may make a missing
    ///   config.json (`saveToDisk(creatingAwaitedFile:)`). A changed
    ///   setting's save may; one that only notes a book was opened passes
    ///   false, so that in a cloud location it never writes this Mac's
    ///   settings into a file that has not arrived yet (risk 5). Saves
    ///   merged into one write may if any of them may.
    func scheduleSave(creatingAwaitedFile: Bool = true) {
        // The saves waiting merge: one that may make the file lets the
        // write make it. A save with none waiting starts afresh.
        scheduledSaveMayCreateFile = (scheduledSave != nil && scheduledSaveMayCreateFile) || creatingAwaitedFile
        scheduledSave?.cancel()
        scheduledSave = Task { [weak self, saveDelay] in
            try? await Task.sleep(for: saveDelay)
            guard !Task.isCancelled, let self else { return }
            self.scheduledSave = nil
            self.saveToDisk(creatingAwaitedFile: self.scheduledSaveMayCreateFile)
        }
    }

    /// Writes a save that `scheduleSave()` left waiting, now, as TextMouth
    /// quits, or before the data directory moves, so the file holds the
    /// latest settings. Does nothing when no save waits.
    func flushScheduledSave() {
        guard hasScheduledSave else { return }
        saveToDisk(creatingAwaitedFile: scheduledSaveMayCreateFile)
    }

    /// For tests: drops a save that `scheduleSave()` left waiting, without
    /// writing it. A test's teardown calls this before it deletes the folder
    /// the file lives in: a save that stayed waiting would fire after the
    /// folder was gone, fail, and have its failure announced into whichever
    /// test runs next. The app never calls it: quitting and a data-directory
    /// move write a waiting save (`flushScheduledSave()`), and a folder that
    /// is missing in the app is a real failure the user must hear, so
    /// nothing here hides one. Does nothing when no save waits.
    func _dropScheduledSaveForTesting() {
        scheduledSave?.cancel()
        scheduledSave = nil
    }

    /// Whether a save asked for with `scheduleSave()` is waiting.
    var hasScheduledSave: Bool {
        scheduledSave != nil
    }

    /// Makes config.json hold `config`, at once; a save waiting for its delay
    /// is no longer needed.
    ///
    /// An edit that reached the file since this process last wrote or read
    /// it, still waiting for the watcher's delay, is merged in first rather
    /// than saved over. Nothing is written when the file already holds
    /// exactly the resulting bytes: writing them again would change only the
    /// modification date and wake the watcher, so a launch on a consistent
    /// file writes nothing. The bytes become `lastHandledContents`, which is
    /// how the watcher recognizes the events of this save as TextMouth's own.
    ///
    /// The file is read with dataless files left in the cloud (FR02,
    /// PERF17): one only in the cloud is neither read, which would wait on
    /// the network here on the main thread, nor written over, which would
    /// replace what another Mac saved. The preferences hold every setting
    /// meanwhile, and a later save, once the file is on this Mac, merges it
    /// as an edit found on disk.
    ///
    /// - Parameter creatingAwaitedFile: Whether a missing file may be made
    ///   now, as a changed setting's save makes it. The launch's save and
    ///   the data directory's return pass false: they only reconcile the
    ///   file with the preferences, so in a cloud location, where a missing
    ///   config.json may not have arrived yet (`SavedFile.mayStillArrive(_:)`,
    ///   risk 5), they leave it unwritten rather than put this Mac's
    ///   settings in its place (`awaitsFileOnItsWay`).
    func saveToDisk(creatingAwaitedFile: Bool = true) {
        scheduledSave?.cancel()
        scheduledSave = nil
        // Nothing is written where the library isn't (FR02). The preferences
        // hold every setting meanwhile, so this is no failure; the settings
        // in use now stand for what the file last held, unless an agreement
        // with the file already says, and the file is reconciled when the
        // data directory is back.
        guard !isFileUnavailable else {
            if lastSyncedConfig == nil {
                lastSyncedConfig = config
            }
            skippedFileWhileUnavailable = true
            return
        }
        let onDisk: Data?
        switch readFile() {
        case .inCloud:
            // The settings in use stand for what the file last held, unless
            // an agreement with the file already says, so the save that finds
            // it on this Mac again keeps the changes made meanwhile.
            if lastSyncedConfig == nil {
                lastSyncedConfig = config
            }
            noteFileInCloud()
            return
        case .missing where !creatingAwaitedFile && SavedFile.mayStillArrive(fileURL):
            // Not here, in a cloud location: perhaps not arrived yet (risk
            // 5). The settings in use stand for what the file holds, as for
            // one only in the cloud, so the save that merges it keeps the
            // changes made meanwhile.
            if lastSyncedConfig == nil {
                lastSyncedConfig = config
            }
            noteFileAwaited()
            return
        case .contents(let contents):
            onDisk = contents
        case .missing, .none:
            onDisk = nil
        }
        isFileInCloud = false
        awaitsFileOnItsWay = false
        if let onDisk, onDisk != lastHandledContents {
            mergeUnhandledEdit(onDisk)
        }
        let data: Data
        do {
            data = try Self.fileData(for: config)
        } catch {
            log("could not encode the settings for \(fileURL.path): \(error)")
            return
        }
        guard data != onDisk else {
            recordAgreement(data)
            return
        }
        // A file that can't be read or decoded, as one with a slip in a hand
        // edit, is kept beside the new one, as substitutions.json is (B253).
        if onDisk.flatMap({ try? Self.decode($0) }) == nil { _ = SavedFile.preserveUnusable(fileURL, bytes: onDisk) }
        do {
            try TextMouthPaths.ensureDirectoryStructure()
            try fileOperations.write(data, fileURL)
        } catch {
            log("could not save \(fileURL.path): \(error)")
            lastSaveFailed = true
            // The settings in use are not on disk: the user is told, not only
            // the log (TODO S09). A retry saves the settings as they are then,
            // the same ones unless a later change has saved them itself; it
            // writes on the main thread, so it waits while an operation holds
            // the storage work, such as a move copying this file.
            PersistenceFailureCenter.shared.recordFailure(
                .configuration,
                path: fileURL.path,
                error: error,
                waitsForStorageWork: true
            ) { [weak self] _ in
                self?.saveToDisk()
            }
            return
        }
        recordAgreement(data)
        // The atomic write replaced the watched file. Follow the new one now
        // rather than when its event arrives, leaving no moment unwatched.
        watcher.rearm()
    }

    /// Records that config.json holds `data`, the bytes of `config`: the
    /// watcher ignores these bytes, the next merge starts from `config`, and
    /// the settings are saved, which settles any earlier failed save.
    private func recordAgreement(_ data: Data) {
        lastHandledContents = data
        lastSyncedConfig = config
        lastSaveFailed = false
        PersistenceFailureCenter.shared.recordSuccess(.configuration)
    }

    /// What a read of config.json found.
    private enum FileRead {
        /// The file's bytes.
        case contents(Data)
        /// No file at all.
        case missing
        /// A file that cannot be read.
        case none
        /// A file only in the cloud (FR02), which was not read: reading it
        /// would have downloaded it first.
        case inCloud
    }

    /// config.json as it is now, read with dataless files left in the cloud,
    /// so a read never waits on the network (PERF17).
    private func readFile() -> FileRead {
        do {
            return .contents(try fileOperations.read(fileURL))
        } catch where DatalessFiles.isDownloadRefusal(error) {
            return .inCloud
        } catch CocoaError.fileReadNoSuchFile {
            return .missing
        } catch {
            return .none
        }
    }

    /// config.json's current bytes, or nil when there is no file, it cannot
    /// be read, or it is only in the cloud.
    private func readFileContents() -> Data? {
        guard case .contents(let contents) = readFile() else { return nil }
        return contents
    }

    /// Takes up config.json once it is on this Mac, after it was found only in
    /// the cloud (`noteFileInCloud()`): the file is merged with the settings
    /// in use as the first save that finds it would, so a setting changed
    /// here meanwhile keeps its new value and every other one takes the
    /// file's, without a restart. Does nothing unless the file was waiting
    /// in the cloud, or, in a cloud location, had not arrived at all
    /// (`awaitsFileOnItsWay`, risk 5); while it still is, nothing is read or
    /// written.
    func fileMayHaveArrived() {
        guard isFileInCloud || awaitsFileOnItsWay else { return }
        saveToDisk(creatingAwaitedFile: false)
    }

    /// Notes that config.json, in a cloud location, is not on this Mac and
    /// was left unwritten in case it has not arrived yet (risk 5), which the
    /// debug log says once.
    private func noteFileAwaited() {
        guard !awaitsFileOnItsWay else { return }
        awaitsFileOnItsWay = true
        log(
            "\(fileURL.lastPathComponent) isn't on this Mac, and the library is in the cloud, so it may not "
                + "have arrived yet; it is not written from this Mac's settings until a setting changes, and is "
                + "merged once it is here"
        )
    }

    /// Notes that config.json is only in the cloud, so it is neither read
    /// nor written now (FR02), which the debug log says once.
    private func noteFileInCloud() {
        guard !isFileInCloud else { return }
        isFileInCloud = true
        log(
            "\(fileURL.lastPathComponent) is only in the cloud, so it is neither read nor written "
                + "until it is on this Mac; the settings are kept meanwhile"
        )
    }

    /// The exact bytes `saveToDisk()` writes for `config`: sorted, indented
    /// JSON that stays readable for people who edit the file by hand. The
    /// keys `config` holds that this TextMouth does not know are written
    /// among its own, sorted with them (V04); a configuration without any
    /// is written exactly as before.
    nonisolated static func fileData(for config: AppConfig) throws -> Data {
        try StoredJSON.encoder([.prettyPrinted, .sortedKeys]).encode(WithUnknownKeys(config))
    }

    /// Reads config.json into `config` before returning.
    ///
    /// Consumers created afterwards therefore read the file's values. The
    /// assignment used to wait for the next main-queue turn, so launch found
    /// only defaults, skipped applying the file, and saved the preferences
    /// over it before the file's own values arrived.
    private func loadFromDisk() {
        // Nothing is read from a data directory the library model found
        // unavailable, which may hold another library's settings (FR02): the
        // file is reconciled once the library is back.
        guard !isFileUnavailable else {
            loadedFile = .missing
            skippedFileWhileUnavailable = true
            return
        }
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            loadedFile = .missing
            return
        }
        do {
            // Read with dataless files left in the cloud (FR02, PERF17): a
            // file only in the cloud is not this launch's to wait for. Its
            // settings are not applied, the preferences stand, and the
            // first save that finds the file on this Mac merges it.
            let contents = try fileOperations.read(fileURL)
            lastHandledContents = contents
            let decoded = try Self.decode(contents)
            if decoded != config {
                config = decoded
            }
            lastSyncedConfig = decoded
            loadedFile = .decoded
        } catch where DatalessFiles.isDownloadRefusal(error) {
            // Not loaded: the preferences stand until the file is on this
            // Mac, and the saves until then leave it as it is. The settings
            // in use now stand for what the file last held, so a setting
            // changed from here on, the first one included, is kept when
            // the file arrives and is merged.
            loadedFile = .missing
            if lastSyncedConfig == nil {
                lastSyncedConfig = config
            }
            noteFileInCloud()
        } catch {
            loadedFile = .unreadable
            logUnreadableFile(error)
        }
    }

    /// Decodes config.json's bytes. The decoder is lenient: a single bad
    /// value is repaired and logged rather than failing the whole file. The
    /// keys this TextMouth does not know are kept in the result
    /// (`AppConfig.unknownKeys`, V04).
    nonisolated static func decode(_ contents: Data) throws -> AppConfig {
        try JSONDecoder().decode(WithUnknownKeys<AppConfig>.self, from: contents).value
    }

    // MARK: - External Edits

    /// Applies config.json's `contents` as an edit made outside TextMouth:
    /// `config` takes the whole snapshot, which is then published once. A
    /// file that cannot be decoded changes nothing and stays on disk as it
    /// is, for whoever edited it to correct; the debug log says why, once,
    /// since the same bytes are not examined twice.
    ///
    /// Changes made here that the file doesn't hold yet stand: their save is
    /// still waiting (PERF17), failed (B434), or waits for the file to arrive
    /// from the cloud. The edit is merged with them, as a save merges an edit
    /// it finds, rather than replacing them, and the next save writes both.
    /// Only after a failed save does the edit win a setting that both
    /// changed, being the later change.
    private func applyExternalEdit(_ contents: Data) {
        lastHandledContents = contents
        let edited: AppConfig
        do {
            edited = try Self.decode(contents)
        } catch {
            logUnreadableFile(error)
            return
        }
        let base = lastSyncedConfig ?? config
        let applied = config == base
            ? edited
            : Self.merging(ours: config, theirs: edited, base: base, editIsLater: lastSaveFailed)
        lastSyncedConfig = edited
        adopt(applied)
        // A value the file could not hold as written was repaired. Writing
        // the repaired snapshot once makes the file show the value in use;
        // the watcher recognizes that write as TextMouth's own. Otherwise the
        // file stays exactly as its editor saved it.
        if Self.decodingRepairedValues(in: contents, decoded: edited) {
            saveToDisk()
        }
    }

    /// Whether decoding `contents` into `decoded` changed a value the file
    /// states: a number clamped into range, an unsupported choice dropped, or
    /// a value of the wrong type replaced. Layout, missing and null fields,
    /// and keys TextMouth does not use are not repairs, so a hand-edited
    /// file is never rewritten for its form alone.
    nonisolated static func decodingRepairedValues(in contents: Data, decoded: AppConfig) -> Bool {
        // Contents that only the lenient decoder could read, such as a number
        // too large to represent, had something replaced.
        guard let stated = (try? JSONSerialization.jsonObject(with: contents)) as? [String: Any] else {
            return true
        }
        guard let used = try? jsonFields(of: decoded) else {
            return false
        }
        return stated.contains { key, value in
            guard !(value is NSNull), let usedValue = used[key] else {
                return false
            }
            return !sameJSONValue(value, usedValue)
        }
    }

    /// Folds in an edit that reached config.json after this process last
    /// wrote or read it, which the watcher has not handled yet because its
    /// events are still settling. The save about to happen would otherwise
    /// replace it unseen.
    ///
    /// The merged snapshot is published like any external edit, so the
    /// preferences take the edit's values too. Contents that cannot be
    /// decoded are logged; the save then replaces them, and keeps a copy.
    private func mergeUnhandledEdit(_ contents: Data) {
        lastHandledContents = contents
        let edited: AppConfig
        do {
            edited = try Self.decode(contents)
        } catch {
            log("saving over \(fileURL.path), which could not be read. \(Self.failureReason(error))")
            return
        }
        // Without a known base, the edit on disk is taken whole.
        adopt(Self.merging(ours: config, theirs: edited, base: lastSyncedConfig ?? config))
    }

    /// Makes `snapshot`, which came from the file, the configuration in use,
    /// and publishes it once.
    private func adopt(_ snapshot: AppConfig) {
        config = snapshot
        externalEdits.send(snapshot)
    }

    /// Combines an edit found on disk (`theirs`) with the changes this
    /// process made since it last agreed with the file (`base`): a field this
    /// process changed keeps its value, and every other field takes the
    /// edit's. When both changed a field, this process's value wins, being
    /// the later change: the edit was already on disk when this process saved.
    /// With `editIsLater`, the edit's wins.
    /// A field holding an object, such as the shortcuts of every action, is
    /// merged entry by entry the same way, so this process's change to one
    /// action's shortcuts and the edit's change to another's both stand.
    ///
    /// Fields are compared as config.json holds them, so the merge follows
    /// `AppConfig`'s coding keys and needs no list of fields of its own.
    nonisolated static func merging(
        ours: AppConfig, theirs: AppConfig, base: AppConfig, editIsLater: Bool = false
    ) -> AppConfig {
        guard let oursFields = try? jsonFields(of: ours),
              let baseFields = try? jsonFields(of: base),
              let theirsFields = try? jsonFields(of: theirs) else {
            return ours
        }
        let mergedFields = mergedJSONObject(ours: oursFields, theirs: theirsFields, base: baseFields, editIsLater: editIsLater)
        guard let data = try? JSONSerialization.data(withJSONObject: mergedFields),
              let merged = try? decode(data) else {
            return ours
        }
        return merged
    }

    /// One JSON object merged: `theirs`, with each entry this process changed
    /// from `base` taking this process's value, unless the edit changed it
    /// too and is the later one (`editIsLater`). An entry that is an object on
    /// all three sides is merged the same way, one level further in; any
    /// other changed entry is taken whole.
    private nonisolated static func mergedJSONObject(
        ours: [String: Any],
        theirs: [String: Any],
        base: [String: Any],
        editIsLater: Bool
    ) -> [String: Any] {
        var merged = theirs
        for (key, value) in ours where !sameJSONValue(value, base[key]) {
            if let oursObject = value as? [String: Any],
               let theirsObject = theirs[key] as? [String: Any],
               let baseObject = base[key] as? [String: Any] {
                merged[key] = mergedJSONObject(
                    ours: oursObject, theirs: theirsObject, base: baseObject, editIsLater: editIsLater
                )
            } else if !editIsLater || sameJSONValue(theirs[key], base[key]) {
                merged[key] = value
            }
        }
        return merged
    }

    /// `config` as the JSON object config.json holds, keyed by field name.
    private nonisolated static func jsonFields(of config: AppConfig) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: fileData(for: config))
        guard let fields = object as? [String: Any] else {
            throw CocoaError(.coderReadCorrupt)
        }
        return fields
    }

    /// Whether two values that JSONSerialization produced are equal. They are
    /// all NSObjects, which compare by value; two missing values are equal.
    private nonisolated static func sameJSONValue(_ lhs: Any?, _ rhs: Any?) -> Bool {
        guard let lhs = lhs as? NSObject, let rhs = rhs as? NSObject else {
            return lhs == nil && rhs == nil
        }
        return lhs.isEqual(rhs)
    }

    // MARK: - File Watching

    /// Acts on a settled batch of file events: follows the file when it was
    /// replaced, and applies its contents when they hold an edit this process
    /// has neither written nor seen. The watcher calls this once a burst of
    /// events settles; tests call it directly.
    func handleFileEvent(_ event: DispatchSource.FileSystemEvent) {
        // A file in a data directory found unavailable is not this library's
        // settings to apply (FR02); it is reconciled when the library is back.
        guard !isFileUnavailable else { return }
        let contents = readFileContents()
        let actions = Self.watcherActions(
            for: event,
            fileContents: contents,
            lastHandledContents: lastHandledContents
        )
        // A file replaced again after the read above is checked once more
        // when the watcher attaches to it, so the order here loses nothing.
        if actions.rearm {
            watcher.rearm()
        }
        if actions.reload, let contents {
            applyExternalEdit(contents)
        }
    }

    // MARK: - Diagnostics

    /// Records a config.json event in the console and the debug log, as
    /// `CONFIG_FILE: <message>`, an event of the storage category
    /// (`DiagnosticLog`). The policy names the file by its path inside the
    /// data directory (`config.json`), never by its absolute path.
    private func log(_ message: String) {
        DiagnosticLog.event(.storage, "CONFIG_FILE: \(message)")
    }

    /// Records that config.json could not be used, and that the settings in
    /// use were kept.
    private func logUnreadableFile(_ error: Error) {
        log("could not read \(fileURL.path); keeping the settings in use. \(Self.failureReason(error))")
    }

    /// Why decoding failed, in one line: the decoder's summary, then the
    /// parser's account of where the text went wrong when it gives one, such
    /// as "Unexpected character ',' around line 1, column 24."
    private nonisolated static func failureReason(_ error: Error) -> String {
        guard case DecodingError.dataCorrupted(let context) = error else {
            return String(describing: error)
        }
        let detail = (context.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
        return [context.debugDescription, detail].compactMap { $0 }.joined(separator: " ")
    }
}

/// How to handle original files after import
enum ImportDeleteBehavior: String, Codable, CaseIterable {
    // The raw values are what config.json stores, so they never change with
    // the interface language; `title` is what the pop-up shows and says.
    case keepOriginal = "Keep Original" // l10n: no (stored id: config.json keeps it; `title` is shown)
    case deleteAfterImport = "Delete After Import" // l10n: no (stored id: config.json keeps it; `title` is shown)
    case askEachTime = "Ask Each Time" // l10n: no (stored id: config.json keeps it; `title` is shown)

    /// The stored value, in English, for the debug log.
    var description: String { rawValue }

    /// The choice's name in the After Importing a Book pop-up, in the
    /// interface language.
    var title: String {
        switch self {
        case .keepOriginal:
            // Translators: Storage settings After Importing a Book pop-up choice.
            return InterfaceText.line("importDeleteBehavior.title.keepOriginal", "Keep Original")
        case .deleteAfterImport:
            // Translators: Storage settings After Importing a Book pop-up choice.
            return InterfaceText.line("importDeleteBehavior.title.deleteAfterImport", "Delete After Import")
        case .askEachTime:
            // Translators: Storage settings After Importing a Book pop-up choice.
            return InterfaceText.line("importDeleteBehavior.title.askEachTime", "Ask Each Time")
        }
    }
}
