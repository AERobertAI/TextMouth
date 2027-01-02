#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Combine
import TextMouthBase

/// What the audio editor window shows and does (FR04): one audio file of a
/// book, open for editing through its edit session (`AudioEditSession`),
/// played through a preview of the edited audio, with the book's chapter
/// markers and the pauses found in it.
///
/// Everything is reachable by the keyboard and VoiceOver; nothing depends
/// on a waveform. The time display says where the cursor is, the status
/// line says the rest, and every command says what it did once, through
/// the app's announcer, and shows it again on the message line so a
/// braille display can read it. Nothing is announced while the audio plays
/// unless asked for. Every edit goes through the session and hands the
/// player the new preview at the same place.
///
/// The commands live in extensions by what they do: listening and moving
/// (`AudioEditorModel+Listening`), selecting and markers
/// (`AudioEditorModel+Selecting`), and the dispatch of commands from
/// buttons and shortcuts (`AudioEditorModel+Commands`). The state they
/// change is declared here, and only the model's own commands change it.
@MainActor
final class AudioEditorModel: ObservableObject {
    // MARK: The Book

    /// The book whose audio is edited.
    let bookID: UUID
    /// The book's title, as the window names it.
    let bookTitle: String
    /// What the log calls the book: a temporary one by the start of its ID
    /// (`Book.diagnosticTitle`).
    var logName: String { session.home == .shared ? bookTitle : bookID.logTag }
    /// The track's chapter name in a book of several tracks; nil for a book
    /// of one file.
    let trackTitle: String?
    /// The edit session: the edit list, the edited audio's timeline, undo
    /// and redo, saving, and export.
    let session: AudioEditSession
    /// What the preview plays through.
    let player: AudioEditorPlayback
    /// The preferences store the editor's settings and the shortcuts are
    /// read from.
    let store: UserDefaults
    /// The editor's window, once it is open: the window its shortcuts are
    /// pressed in, and its announcements are posted from.
    weak var hostWindow: PlatformWindow?

    // MARK: Published State

    /// Where the cursor is, in seconds on the edited audio: where playing
    /// starts, and where the commands act. It follows the audio while it
    /// plays.
    @Published var cursor: TimeInterval = 0
    /// Whether the audio is playing for listening; a half-second scrub
    /// after a move is not counted.
    @Published var isPlaying = false
    /// Whether the player holds the edited audio, so it can play.
    @Published var hasPreview = false
    /// The last sentence announced, shown on the message line.
    @Published var lastMessage = ""
    /// The waveform and pauses, already measured on the reading thread.
    @Published var levels: AudioEditorLevels?
    /// The pauses found in the edited audio, in order.
    @Published var pauses: [AudioEditorPause] = []
    /// Where the search for pauses is.
    @Published var pauseSearch: PauseSearch = .finding
    /// The sheet over the window now, if any: a question with one field,
    /// or a list. One at a time, so a sheet never opens over another.
    @Published var sheet: AudioEditorSheet?
    /// The selection's start, marked with In; nil while unmarked, when a
    /// marked Out selects from the start of the audio.
    @Published var selectionStart: TimeInterval?
    /// The selection's end, marked with Out; nil while unmarked, when a
    /// marked In selects to the end of the audio.
    @Published var selectionEnd: TimeInterval?
    /// The markers dropped, in the order they were dropped; listed in time
    /// order (`orderedMarkers`). They come back from the file's edit list
    /// as the window opens, and every change to them is kept there again
    /// (`AudioEditSession.keepMarkers`).
    @Published var markers: [AudioEditMarker] = [] {
        didSet { session.keepMarkers(markers) }
    }
    /// Whether Export also writes the chapter markers and the markers
    /// beside the exported audio as an Audacity label file (FMT06,
    /// `exportLabels(beside:)`): off until it is checked in Export Audio,
    /// for the window's life.
    @Published var exportsLabels = false
    /// Whether an edit, a save, or an export is under way: every other
    /// command that would change the audio waits for it, saying so.
    @Published var isWorking = false
    /// The punch-in under way, from its count-in to its take, if any.
    @Published var punchIn: AudioEditorPunchIn?
    /// The microphones a punch-in can record from, distinctly named.
    @Published var microphones: [AudioInputDevice] = []
    /// The microphone a punch-in records from: the one TextMouth remembers,
    /// or macOS's default input; empty with none connected.
    @Published var microphoneID = ""
    /// What Apply Filter's Preview is playing, if anything.
    @Published var filterPreview: AudioEditorFilterPreview?
    /// What was last previewed since Apply Filter opened, whether or not it
    /// still plays: with "Preview filters before applying" on, Apply of
    /// anything else previews first.
    var previewedFilter: AudioEditorFilterPreview?
    /// A save or an export under way, as its sheet shows it.
    @Published var progress: AudioEditorProgress?
    /// While the section save can be stopped, the sheet and the phone's
    /// background task share one request, even before the first sample.
    @Published var sectionSave: ImportCancellation?
    /// Whether Revert to Original is asking to be confirmed.
    @Published var confirmingRevert = false
    /// The format a save writes the book's file in, by name, once read.
    @Published var saveFormatName: String?
    /// Whether the window reopens the book's reader as it closes: the
    /// launcher closed that reader to open the editor.
    var reopensReaderOnClose = false

    /// What Copy or Cut kept for Paste.
    var clip: AudioEditorClip?
    /// The second edit of each Trim to Selection made of two, by its
    /// identity, with the first's: undone and redone as one.
    var pairedEdits: [UUID: UUID] = [:]
    /// What punch-ins record with.
    let recorder: AudioEditorRecorder
    /// Follow the recorder: a take that ends on its own, and the time and
    /// level the status line shows while recording.
    var recorderSubscriptions: Set<AnyCancellable> = []
    /// This window's folder for audio copied or cut, made when first used
    /// and removed as the window closes; the launch sweep of this Mac's
    /// caches leaves it alone until then (`AudioEditCaches`).
    let clipFolder: URL
    /// Reads the space free where clips are kept, before one is made
    /// (`keepClip`); the system's reading unless a test gives another.
    let freeSpace: AudioEditorClip.FreeSpaceReader

    /// Where the search for pauses is.
    enum PauseSearch: Equatable {
        /// The edited audio's levels are being measured.
        case finding
        /// The pauses are found, as the audio is now.
        case found
        /// They couldn't be found, for the reason given.
        case failed(String)
    }

    /// What the player is doing for the editor.
    enum Playing: Equatable {
        /// Nothing.
        case idle
        /// Playing for listening, since `from`, where Stop goes back to.
        case listening(from: TimeInterval)
        /// Playing half a second after a move, the cursor staying put.
        case scrubbing
        /// Playing Apply Filter's preview of processed sound, in place of
        /// the edited audio, until it stops.
        case previewing
    }

    /// What the player is doing for the editor.
    var playing: Playing = .idle
    /// Where the last jump landed: a move back soon after counts from there
    /// (`targetOfMoveBack(before:)`). Nil once a small step or an edit
    /// follows it.
    var lastLanding: TimeInterval?
    /// Where the cursor was as the sheet's question was asked: the audio
    /// plays on behind the sheet and takes the cursor along, while the
    /// silence or the chapter marker asked for goes here.
    var promptPlace: TimeInterval = 0

    // MARK: Collaborators

    /// Makes VoiceOver speak a sentence, at a priority.
    private let announcer: @MainActor (String, NSAccessibilityPriorityLevel) -> Void
    /// Forwards the session's changes, so the window follows its undo
    /// names, its length, and its chapter markers.
    private var sessionChanges: AnyCancellable?
    /// Takes the editor's shortcuts as the shortcut manager posts them.
    private var shortcutObserver: NSObjectProtocol?
    /// Follows the shortcuts in the preferences store, so the buttons' hints
    /// name the keys in force.
    private var bindingsObserver: PreferenceObserver?
    /// The measurement of the edited audio's levels under way.
    var measuring: Task<Void, Never>?
    /// Counts what the player is handed, so only the newest load of the
    /// preview reaches it, and a filter's preview stops any older load.
    var previewLoads = 0

    /// A model for the editor window of the book `bookID`, titled
    /// `bookTitle`, editing through `session` and playing through `player`.
    /// - Parameters:
    ///   - trackTitle: The track's chapter name in a book of several tracks.
    ///   - store: The preferences store the editor's settings, the
    ///     shortcuts, and the microphone chosen are read from.
    ///   - recorder: What punch-ins record with.
    ///   - clipFolder: Where the window keeps audio copied or cut; a folder
    ///     of its own in this Mac's caches unless a test gives one.
    ///   - freeSpace: Reads the bytes free on the disk of the clip folder;
    ///     the system's reading unless a test gives one.
    ///   - announce: Makes VoiceOver speak.
    init(
        bookID: UUID,
        bookTitle: String,
        trackTitle: String?,
        session: AudioEditSession,
        player: AudioEditorPlayback,
        store: UserDefaults,
        recorder: AudioEditorRecorder,
        clipFolder: URL? = nil,
        freeSpace: @escaping AudioEditorClip.FreeSpaceReader = AudioEditorClip.systemFreeSpace(at:),
        announce: @escaping @MainActor (String, NSAccessibilityPriorityLevel) -> Void
    ) {
        self.bookID = bookID
        self.bookTitle = bookTitle
        self.trackTitle = trackTitle
        self.session = session
        self.player = player
        self.store = store
        self.recorder = recorder
        self.clipFolder = clipFolder ?? AudioEditCaches.newClipFolder(home: session.home)
        self.freeSpace = freeSpace
        announcer = announce
        sessionChanges = session.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        session.onMarkersChanged = { [weak self] in self?.markers = $0 }
        session.onMarkerFailure = { [weak self] in self?.announceFailure($0) }
        player.onTime = { [weak self] time in self?.playerMoved(to: time) }
        player.onStop = { [weak self] in self?.playerStopped() }
        shortcutObserver = NotificationCenter.default.addObserver(
            forName: .audioEditorShortcut,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            // Read on the main queue it is delivered on, then handed on.
            let action = (notification.userInfo?["action"] as? String).flatMap(ShortcutAction.init(rawValue:))
            let source = notification.userInfo?["sourceWindow"] as? PlatformWindow
            MainActor.assumeIsolated { self?.shortcutPressed(action, in: source) }
        }
        bindingsObserver = PreferenceObserver(keys: [KeyboardShortcutManager.bindingsPreference.key], in: store) { [weak self] _ in
            self?.objectWillChange.send()
        }
        followRecorder()
        // The markers the edit list kept, inside the audio. Set through the
        // property's storage, so they aren't written straight back: `markers =`
        // calls the didSet of a published property even in an initializer.
        _markers = Published(initialValue: session.list.markers.map { marker in
            var restored = marker
            restored.time = clamped(marker.time)
            return restored
        })
    }

    // MARK: State

    /// The window's title.
    var windowTitle: String {
        AudioEditorWording.windowTitle(book: bookTitle, track: trackTitle)
    }

    /// How long the edited audio lasts, in seconds.
    var duration: TimeInterval {
        session.duration
    }

    /// The time display, as it shows.
    var positionText: String {
        AudioEditorWording.positionText(cursor, of: duration)
    }

    /// The time display, as VoiceOver speaks it.
    var positionValue: String {
        AudioEditorWording.positionValue(cursor, of: duration)
    }

    /// The chapter markers, as times in seconds with their titles, in order.
    var chapters: [(start: TimeInterval, title: String)] {
        session.chapters
    }

    /// The index in `chapters` of the chapter `time` is in: the last marker
    /// at or before it, a marker exactly at the time counting; nil before
    /// the first marker, or without any.
    func chapterIndex(at time: TimeInterval) -> Int? {
        chapters.lastIndex { $0.start <= time + Self.timeTolerance }
    }

    /// The status line: whether the audio is playing, where the cursor is,
    /// of how long the audio lasts, in which chapter, and what is selected.
    var statusSentence: String {
        var parts = isPlaying ? [AudioEditorWording.playing] : []
        if let punchInStatus {
            parts.append(punchInStatus)
        }
        parts.append(positionValue)
        if let index = chapterIndex(at: cursor), chapters.indices.contains(index) {
            parts.append(AudioEditorWording.inChapter(number: index + 1, title: chapters[index].title))
        }
        if let selection {
            parts.append(AudioEditorWording.selectionPart(selection))
        }
        return AudioEditorWording.status(parts)
    }

    /// The question asked in a sheet now, if the sheet asks one.
    var prompt: AudioEditorPrompt? {
        get {
            if case .prompt(let prompt) = sheet { return prompt }
            return nil
        }
        set { sheet = newValue.map(AudioEditorSheet.prompt) }
    }

    /// What is selected: from In, or the start, to Out, or the end, once
    /// either is marked and they make a stretch of some length; nil
    /// otherwise.
    var selection: AudioTimeRange? {
        guard selectionStart != nil || selectionEnd != nil else { return nil }
        let start = clamped(selectionStart ?? 0)
        let end = clamped(selectionEnd ?? duration)
        guard end - start > Self.timeTolerance else { return nil }
        return AudioTimeRange(start: start, end: end)
    }

    /// How close two times must be to count as the same place: half a
    /// millisecond, less than any edit can tell apart and more than a
    /// time's rounding to a sample.
    static let timeTolerance: TimeInterval = 0.000_5

    /// `time` kept inside the audio, from its start to its end.
    func clamped(_ time: TimeInterval) -> TimeInterval {
        guard time.isFinite else { return 0 }
        return min(max(0, time), duration)
    }

    // MARK: Shortcuts

    /// The keys bound to `action` now, as the preferences store holds them.
    func bindings(for action: ShortcutAction) -> [KeyBinding] {
        KeyboardShortcutManager.bindingsPreference.read(from: store)[action] ?? []
    }

    /// Performs `action`, an editor shortcut pressed in `source`, when that
    /// is this editor's window.
    private func shortcutPressed(_ action: ShortcutAction?, in source: PlatformWindow?) {
        guard let action,
              WindowCommandRouting.shouldAccept(sourceWindow: source, hostWindow: hostWindow, keyWindow: PlatformApplication.keyWindow) else { return }
        perform(action)
    }

    // MARK: The Preview

    /// Hands the player the edited audio as it now is, at the cursor, kept
    /// inside the audio, then, when `measuring`, measures its levels again
    /// for the pauses: after an edit, not after a filter's preview, which
    /// changed nothing. A preview that can't be made is announced: the
    /// window stays open, and the next edit or undo tries again.
    func loadPreview(measuring: Bool = true) async {
        // Only the newest load hands the player its audio: an older one
        // still making its composition was of audio since changed.
        previewLoads += 1
        let load = previewLoads
        do {
            let preview = try await session.makePreview()
            guard load == previewLoads else { return }
            usePreview(preview)
        } catch {
            guard load == previewLoads else { return }
            hasPreview = false
            announceFailure(error)
        }
        if measuring {
            measureLevels()
        }
    }

    /// Install a prepared preview without another fallible read, including
    /// the original checked before a revert. Ignore older loads still out.
    func usePreview(_ preview: AudioEditComposition) {
        previewLoads += 1
        cursor = clamped(cursor)
        playing = .idle
        isPlaying = false
        player.load(preview, at: cursor)
        hasPreview = true
    }

    // MARK: Announcing

    /// Says `sentence` through VoiceOver and shows it on the message line.
    func announce(_ sentence: String) {
        lastMessage = sentence
        announcer(sentence, .high)
    }

    /// Shows why a field didn't take what was typed, and says it after
    /// VoiceOver's own word that the field's text is selected again (B368).
    func announceRefusal(_ problem: String) {
        lastMessage = problem
        VoiceOverAnnouncer.afterFieldSelectsItsText { [announcer] in announcer(problem, .medium) }
    }

    /// Says why a command couldn't be carried out, and notes it in the debug
    /// log, which also gets what the sentence leaves out, such as why an
    /// edit doesn't fit the audio (`AudioEditorLauncher.describe`).
    func announceFailure(_ error: Error) {
        DiagnosticLog.event(.storage, "AUDIO_EDITOR: \(logName): a command couldn't be carried out (\(AudioEditorLauncher.describe(error)))")
        announce(error.localizedDescription)
    }

    // MARK: Closing

    /// Lets go of everything the window holds as it closes: a punch-in
    /// under way, discarded; the player; the measurement under way; the
    /// observers; the audio kept for Paste; and the edit session, whose use
    /// of the book ends.
    func windowClosed() {
        measuring?.cancel()
        measuring = nil
        abandonPunchIn()
        player.close()
        session.close()
        sessionChanges = nil
        recorderSubscriptions = []
        recorder.catalog.onChange = nil
        if let shortcutObserver {
            NotificationCenter.default.removeObserver(shortcutObserver)
            self.shortcutObserver = nil
        }
        bindingsObserver = nil
        clip = nil
        AudioEditCaches.endClipFolder(clipFolder)
    }
}
