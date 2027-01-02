import Combine
import Foundation
import TextMouthBase

// MARK: - A Player That Asks the Audio Session First

/// The iPhone editor's player (FR53, phase E1): the app's own player with one
/// question asked before each play, whether the phone's audio may start. On
/// iOS a play needs the audio session active, and a call in progress refuses
/// it; the reader asks the same before its Play (`PhoneAudioSession
/// .audioMayStart()`, which says why not). A play that is refused ends at
/// once, as a play that stopped by itself does, so the editor never believes
/// audio is playing that isn't.
@MainActor
final class PhoneAudioEditorPlayer: AudioEditorPlayback {
    /// The player that plays.
    private let player: AudioEditorPlayback
    /// Whether audio may start now; it says why not itself.
    private let audioMayStart: @MainActor () -> Bool

    /// A player over `player` that asks `audioMayStart` before each play.
    init(wrapping player: AudioEditorPlayback, audioMayStart: @escaping @MainActor () -> Bool) {
        self.player = player
        self.audioMayStart = audioMayStart
    }

    var onStop: (@MainActor () -> Void)? {
        get { player.onStop }
        set { player.onStop = newValue }
    }

    var onTime: (@MainActor (TimeInterval) -> Void)? {
        get { player.onTime }
        set { player.onTime = newValue }
    }

    var currentTime: TimeInterval { player.currentTime }
    var isPlaying: Bool { player.isPlaying }

    func load(_ preview: AudioEditComposition, at time: TimeInterval) {
        player.load(preview, at: time)
    }

    func play(from time: TimeInterval, until end: TimeInterval?) {
        guard audioMayStart() else {
            // The place is kept, and the editor is told the play ended, a
            // turn later, once the command that asked has set its state.
            player.seek(to: time)
            Task { @MainActor [weak self] in self?.onStop?() }
            return
        }
        player.play(from: time, until: end)
    }

    func pause() {
        player.pause()
    }

    func seek(to time: TimeInterval) {
        player.seek(to: time)
    }

    func close() {
        player.close()
    }
}

// MARK: - The Hub

/// The iPhone's audio editor as the app holds it (FR53, phase E1): the one
/// editor that can be open, the questions asked on the way to it, and its
/// closing. The Mac keeps a window for each book
/// (`AudioEditorWindowController`); a phone shows one screen over everything,
/// so the root presents what this publishes (`PhoneAudioEditorPresentations`),
/// and a Library row only hands its book to `AudioEditorLauncher.edit`.
///
/// It is the launcher's "windows" on the phone (`AudioEditorWindowing`), and
/// the answers to its questions arrive here from the root's sheets and
/// alerts. Plain state with no UIKit, so the Mac's tests drive it.
@MainActor
final class PhoneAudioEditorHub: ObservableObject, AudioEditorWindowing {
    /// The app's one hub.
    static let shared = PhoneAudioEditorHub()

    /// The question of which track to edit, as its sheet shows it.
    struct TrackQuestion: Identifiable {
        /// Tells one asking from the next.
        let id = UUID()
        /// The book whose tracks are listed.
        let book: Book
        /// The tracks, in the order the book plays them.
        let tracks: [AudioEditorTrack]

        /// The tracks as the sheet's choices: numbered, so two tracks of one
        /// name stay apart, as the Mac's pop-up numbers them.
        var choices: [PhoneChoice<Int>] {
            tracks.enumerated().map { index, track in
                PhoneChoice(id: index, label: "\(index + 1). \(track.title)") // l10n: no (a number before a track's own name)
            }
        }
    }

    /// An alert on the way to the editor.
    enum Alert: Identifiable, Equatable {
        /// Why the editor couldn't open, with OK.
        case failure(String)
        /// Whether to start the book's edits over, and why, with Start Over
        /// and Cancel.
        case startOver(bookTitle: String, reason: AudioEditorLauncher.StartOverReason)

        /// One alert at a time, told apart by what it says.
        var id: String {
            switch self {
            case .failure(let message): return "failure-\(message)"
            case .startOver(let title, let reason): return "startOver-\(title)-\(reason)"
            }
        }

        /// The alert's title.
        @MainActor
        var title: String {
            switch self {
            case .failure: return AudioEditorWording.openFailedTitle
            case .startOver(let bookTitle, let reason): return reason.question(book: bookTitle)
            }
        }

        /// The alert's message.
        @MainActor
        var message: String {
            switch self {
            case .failure(let message): return message
            case .startOver(_, let reason): return reason.explanation
            }
        }
    }

    // MARK: What the Root Presents

    /// The editor on screen, if one is open.
    @Published private(set) var screen: PhoneAudioEditorScreen?
    /// The track question being asked, if any.
    @Published var trackQuestion: TrackQuestion?
    /// The alert shown on the way to the editor, if any.
    @Published var alert: Alert?
    /// Whether the editor asks what to do with its unsaved edits as it
    /// closes: Save, Discard, or Cancel.
    @Published var isAskingAboutUnsavedEdits = false

    /// Tells of each editor that closed, by its book, once its screen has
    /// gone (`screenDismissed()`), so the Library puts VoiceOver's focus back
    /// on that book's row; a request made while the screen is still leaving
    /// would be lost.
    let closedBooks = PassthroughSubject<UUID, Never>()

    // MARK: What the App Gives It

    /// Closes the reader of a book, when one is open: the session's.
    var closeReader: @MainActor (UUID) -> Void = { _ in }
    /// Pauses whichever book plays, since the editor is about to play audio
    /// of its own: the session's.
    var pausePlayingBook: @MainActor () -> Void = {}
    /// Whether the phone's audio may start, asked before each of the
    /// editor's plays: the audio session's, which says why not.
    var audioMayStart: @MainActor () -> Bool = { true }
    /// Lets the audio session go once the editor has closed, if no book
    /// plays: the audio session's.
    var audioEnded: @MainActor () -> Void = {}
    /// Keeps the app running while the editor works with the app in the
    /// background, and returns what ends the hold: the life cycle's.
    var beginHold: @MainActor (_ name: String) -> (@MainActor () -> Void) = { _ in {} }
    /// Says a sentence through VoiceOver: the phone's announcer, unless a
    /// test listens.
    var announce: @MainActor (String) -> Void = { PhoneAnnouncer.say($0) }
    /// Makes the player an editor's preview plays through: AVFoundation's,
    /// unless a test gives one that makes no sound.
    var makePlayer: @MainActor () -> AudioEditorPlayback = { AVAudioEditorPlayer() }
    /// Makes what an editor's punch-ins record with: the app's, unless a
    /// test gives one that needs no microphone.
    var makeRecorder: @MainActor () -> AudioEditorRecorder = { .system() }
    /// How a save or an export starts the system's continued processing
    /// task, which keeps the app running with the phone locked and shows
    /// the work on the Lock Screen: the book export's own way
    /// (`PhoneExportTasking`), the system's on the iPhone and none in tests.
    var tasking: PhoneExportTasking = .none
    /// Holds the audio session for recording, from just before a punch-in
    /// reads the microphones until its take has ended: the audio session's
    /// (phase E3). On iOS only the record-and-play category lists a
    /// microphone, and the editor plays under the reader's category
    /// otherwise.
    var beginRecordingHold: @MainActor () -> Void = {}
    /// Ends the hold for recording, so the editor plays as before.
    var endRecordingHold: @MainActor () -> Void = {}
    /// Sets the system's media commands again once an editor has opened or
    /// closed (`mediaCommands`): the Now Playing coordinator's.
    var mediaCommandsChanged: @MainActor () -> Void = {}
    /// The open temporary books, whose readers come back as the editor closes
    /// (FR131).
    var temporaryBooks = TemporaryBookSessions.shared

    // MARK: State

    /// The books whose editors are being opened now.
    private var opening: Set<UUID> = []
    /// The answer the track question waits for.
    private var trackAnswer: CheckedContinuation<AudioEditorTrack?, Never>?
    /// The tracks the question listed, kept apart from `trackQuestion`,
    /// which its sheet clears as it closes, before the choice arrives.
    private var tracksAsked: [AudioEditorTrack] = []
    /// The book whose editor closed, until its screen has gone.
    private var bookJustClosed: UUID?
    /// The track chosen in the sheet, handed on once the sheet has closed.
    private var trackChosen: AudioEditorTrack?
    /// The answer the start-over question waits for.
    private var startOverAnswer: CheckedContinuation<Bool, Never>?
    /// Counts the start-over questions asked, so an alert's closing answers
    /// only the question it was shown for.
    private var startOverQuestions = 0
    /// Follows whether the open editor works, for the hold.
    private var working: AnyCancellable?
    /// Follows the open editor's punch-in, to let the recording hold go as
    /// it ends.
    private var punching: AnyCancellable?
    /// Whether the audio session is held for a punch-in's recording.
    private(set) var holdsRecording = false
    /// How many punch-ins are on their way to recording: from Punch In until
    /// the recorder has started, or has not. The hold for recording stays
    /// through each, whatever becomes of the punch-in meanwhile.
    private var punchInsStarting = 0
    /// Whether the audio hardware changed while a punch-in was starting, so
    /// its capture is looked at once it has started.
    private var hardwareChangedWhileStarting = false
    /// Ends the hold kept while the editor works.
    private var endHold: (@MainActor () -> Void)?
    /// Follows the open editor's save or export, for the system's task.
    private var progressing: AnyCancellable?
    /// The system's task of the save or export under way, if it took one.
    private var task: (any PhoneExportTaskHandle)?
    /// The save or export that asked for a task. Keep its identity even
    /// after expiry so another progress update cannot request a second one.
    private var taskID: UUID?
    /// Keeps the task's bar from going back.
    private var taskBar = PhoneExportTaskMirror.NeverBackwards()

    /// A hub with nothing open. The app has one (`shared`); a test makes its
    /// own.
    init() {}

    // MARK: - The Launcher's Windows

    func isOpen(_ bookID: UUID) -> Bool {
        screen?.model.bookID == bookID
    }

    /// A phone's editor has no window of its own.
    func window(for bookID: UUID) -> PlatformWindow? {
        nil
    }

    /// The open editor covers the screen already.
    func bringForward(_ bookID: UUID) {}

    /// One editor at a time: nothing opens while one is open or opening.
    func beginOpening(_ bookID: UUID) -> Bool {
        guard screen == nil, opening.isEmpty else { return false }
        opening.insert(bookID)
        return true
    }

    func endOpening(_ bookID: UUID) {
        opening.remove(bookID)
    }

    // MARK: - The Questions

    /// Asks which of `tracks` of `book` to edit, in a sheet; nil when
    /// cancelled. The answer is handed on once the sheet has closed
    /// (`trackQuestionClosed()`), so the editor is never presented over a
    /// sheet still leaving.
    func chooseTrack(of book: Book, among tracks: [AudioEditorTrack]) async -> AudioEditorTrack? {
        // A question still waiting is answered as cancelled first.
        trackQuestionClosed()
        trackChosen = nil
        tracksAsked = tracks
        return await withCheckedContinuation { continuation in
            trackAnswer = continuation
            trackQuestion = TrackQuestion(book: book, tracks: tracks)
        }
    }

    /// The track at `index` of the question's list was chosen, as its sheet
    /// closes: the sheet dismisses itself first, so the question may be gone
    /// from `trackQuestion` already.
    func chooseTrack(at index: Int) {
        guard trackAnswer != nil, tracksAsked.indices.contains(index) else { return }
        trackChosen = tracksAsked[index]
    }

    /// The track question's sheet has closed: the track chosen is handed on,
    /// or nil for Cancel. Answers once, however often it is called.
    func trackQuestionClosed() {
        trackQuestion = nil
        let answer = trackAnswer
        trackAnswer = nil
        answer?.resume(returning: trackChosen)
        trackChosen = nil
        tracksAsked = []
    }

    /// Asks whether to start `book`'s edits over, for `reason`, in an alert.
    func confirmStartOver(for book: Book, reason: AudioEditorLauncher.StartOverReason) async -> Bool {
        answerStartOver(false)
        startOverQuestions += 1
        return await withCheckedContinuation { continuation in
            startOverAnswer = continuation
            alert = .startOver(bookTitle: book.title, reason: reason)
        }
    }

    /// The start-over question was answered, or its alert went: answers
    /// once.
    func answerStartOver(_ startsOver: Bool) {
        let answer = startOverAnswer
        startOverAnswer = nil
        answer?.resume(returning: startsOver)
    }

    /// The alert closed. Its button answers in the same turn, before or
    /// after this is told, so a question still waiting a turn later had no
    /// button's answer and is answered no; a question asked since is left
    /// alone.
    func alertClosed() {
        alert = nil
        let question = startOverQuestions
        Task { @MainActor [weak self] in
            guard let self, self.startOverQuestions == question else { return }
            self.answerStartOver(false)
        }
    }

    // MARK: - Opening

    /// Shows the editor of `model`: whichever book plays is paused first,
    /// its preview is loaded, and the app is kept running while it works.
    func present(_ model: AudioEditorModel) {
        guard screen == nil else {
            // Never two editors: the new model lets go of what it holds.
            model.windowClosed()
            return
        }
        pausePlayingBook()
        screen = PhoneAudioEditorScreen(model: model)
        mediaCommandsChanged()
        working = model.$isWorking
            .removeDuplicates()
            .sink { [weak self] isWorking in
                // Published on the main actor, where the model changes it.
                MainActor.assumeIsolated { self?.workingChanged(to: isWorking) }
            }
        // A punch-in that ends, kept, discarded, or failed, lets the
        // recording hold go. Published on the main actor, before the change.
        punching = model.$punchIn
            .map { $0 == nil }
            .removeDuplicates()
            .filter { $0 }
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.releaseRecordingHold() }
            }
        // A save or an export shows in the system's task, begun as Save or
        // Export… is pressed and ended with the work.
        progressing = model.$progress
            .sink { [weak self, weak model] progress in
                MainActor.assumeIsolated { self?.progressChanged(to: progress, book: model?.bookTitle ?? "") }
            }
        Task { await model.loadPreview() }
    }

    // MARK: - A Save or an Export in the Background

    /// The open editor's save or export began, moved on, or ended. As
    /// it begins, the system is asked for a continued processing task,
    /// titled as the progress sheet is ("Saving") and subtitled with
    /// `book`'s title; each step moves its bar; its end ends the task. With
    /// no task, the work goes on under the plain hold (`workingChanged`).
    func progressChanged(to progress: AudioEditorProgress?, book: String) {
        guard let progress, progress.succeeded == nil else {
            // Dismissal alone never means the file reached its destination.
            task?.finish(success: progress?.succeeded == true)
            task = nil
            taskID = nil
            return
        }
        let isBeginning = taskID == nil
        if isBeginning {
            taskBar = PhoneExportTaskMirror.NeverBackwards()
        }
        let update = taskBar.next(PhoneExportTaskMirror.update(title: progress.title, progressText: book, fraction: progress.fraction))
        if isBeginning {
            let id = progress.id
            taskID = id
            // A staged section edit can stop right up to its exchange.
            // Other saves still finish as long as the app is running.
            task = tasking.begin(update.title, update.subtitle) { [weak self] in
                Task { @MainActor in self?.taskExpired(id) }
            }
        }
        task?.update(update)
    }

    /// An expiry may arrive on the main actor after the editor has closed
    /// or the next save has started. It can only end its own live task.
    private func taskExpired(_ id: UUID) {
        guard taskID == id, let task else { return }
        self.task = nil
        screen?.model.cancelSectionSave()
        task.finish(success: false)
    }

    // MARK: - Commands

    /// What a key for `action` does, or nil while it does nothing. A command that can't act now says why, as its key
    /// does on the Mac: Save with nothing to save, or Cut with nothing selected. While a punch-in records, such a key
    /// stays silent, so that no words get into the take.
    func handler(for action: ShortcutAction) -> (@MainActor () -> Void)? {
        guard let model = screen?.model, model.punchIn == nil || model.canPerform(action) else { return nil }
        return { [weak self] in self?.perform(action) }
    }

    /// Runs `action`, a command of the editor's screen, on the open editor:
    /// the Mac's command (`AudioEditorModel.perform`), but for Punch In
    /// starting a take. That first pauses a book that plays, since none may
    /// play into a take, and one can have begun since the editor opened, from
    /// the lock screen or a headset; then it holds the audio session for
    /// recording, so the microphones can be read. The hold is let go when
    /// the take ends or never begins, and never while the recorder is still
    /// starting (`releaseRecordingHold()`).
    func perform(_ action: ShortcutAction) {
        guard let model = screen?.model else { return }
        guard action == .editorPunchIn, model.punchIn == nil, model.canPerform(action) else {
            return model.perform(action)
        }
        pausePlayingBook()
        if !holdsRecording {
            holdsRecording = true
            beginRecordingHold()
        }
        punchInsStarting += 1
        Task {
            await model.togglePunchIn()
            punchInsStarting -= 1
            // A change of hardware during the start may have stopped the
            // capture that has now begun.
            if punchInsStarting == 0, hardwareChangedWhileStarting {
                hardwareChangedWhileStarting = false
                await recoverCapture(of: model)
            }
            // No take began, or it ended while the recorder was starting:
            // no microphone, the permission refused, or Clear Selection
            // during the count-in.
            if model.punchIn == nil {
                releaseRecordingHold()
            }
        }
    }

    /// Lets the hold for recording go, once, unless a punch-in is still
    /// starting: one discarded during its count-in has a recorder that
    /// opens the microphone a moment later, and the category set back under
    /// it would be set to recording again by that start, and left so, with
    /// every later play under the recording's category. The start's own end
    /// lets the hold go (`perform(_:)`).
    private func releaseRecordingHold() {
        guard holdsRecording, punchInsStarting == 0 else { return }
        holdsRecording = false
        endRecordingHold()
    }

    // MARK: - What the System Does to a Punch-In

    /// The system did `event` to the phone's audio while the session is held
    /// for recording, as the audio session heard it or the recorder's engine
    /// reported. What becomes of a punch-in's take is the Record screen's
    /// rule (`PhoneRecordingEventPolicy`, the user's answer 15 of November
    /// 27, 2026: a call keeps the take), but for one thing: the editor has no
    /// Resume, so where the Record screen pauses a take, a punch-in ends,
    /// kept, and is in the audio.
    ///
    /// - A call, Siri, or the media services' reset: the take ends, kept.
    /// - A device arriving or leaving, or the engine's own notice: capture
    ///   is started again if the change stopped it, as choosing a Bluetooth
    ///   microphone does a moment after the take began; a take whose
    ///   microphone has gone, or whose capture can't start again, ends, kept.
    /// - While the punch-in is starting, a change is acted on once it has
    ///   started.
    ///
    /// Without this a take whose engine the system stopped would count as
    /// recording, and hear nothing, until Stop.
    func heard(_ event: PhoneAudioEvent) {
        guard let model = screen?.model, let punch = model.punchIn else { return }
        let service = model.recorder.service
        let take: PhoneRecordingTake
        switch service.state {
        case .recording where punch.isRecording: take = .recording
        case .paused where punch.isRecording: take = .paused
        case .starting: take = .starting
        default: take = .none
        }
        // The microphones are read anew: the catalog's own word of a change
        // may come after the event.
        model.refreshMicrophones()
        let response = PhoneRecordingEventPolicy.response(
            to: event,
            take: take,
            microphoneIsAvailable: model.chosenMicrophone != nil
        )
        switch response {
        case .nothing, .sayInterruptionEnded:
            break
        case .pauseForInterruption, .pauseAndSayInterrupted, .pauseForLostMicrophone:
            Task { await model.stopPunchIn() }
        // A punch-in has no Resume, so an interruption or a media-services reset
        // that comes while it starts, or an interruption that ends under it, is
        // met as a hardware change: once the take has started its capture is
        // started again, and a take whose capture can't start (a call still in
        // force, say) is paused by the recorder and then ended here, kept
        // (`recoverCapture(of:)`).
        case .recoverCapture, .recoverAfterInterruption,
             .pauseOnceStartedIfStillInterrupted, .pauseOnceStartedIfCaptureStopped:
            if take == .starting {
                hardwareChangedWhileStarting = true
            } else {
                Task { await recoverCapture(of: model) }
            }
        }
    }

    /// Starts the capture of `model`'s punch-in again if the system stopped
    /// it. A take whose capture can't start again is paused by the recorder,
    /// and then ended here, kept, since the editor has no Resume.
    private func recoverCapture(of model: AudioEditorModel) async {
        let service = model.recorder.service
        guard model.punchIn?.isRecording == true, service.state == .recording else { return }
        await service.recoverCapture()
        if service.state == .paused {
            await model.stopPunchIn()
        }
    }

    // MARK: - The Magic Tap

    /// VoiceOver's magic tap, the two-finger double tap, while the editor
    /// shows: the editor's Play/Pause, which ends a punch-in under way and
    /// keeps its take, as that command does. Under one of the editor's
    /// sheets or questions it does nothing.
    /// - Returns: whether the editor took the tap; false with no editor
    ///   open, so the tap plays or pauses the book as everywhere else. Left
    ///   to the book with the editor open, it would play a book over the
    ///   editor, or open the very book being edited in a reader, whose file
    ///   a save replaces.
    func performMagicTap() -> Bool {
        guard screen != nil else { return false }
        performUncovered(.editorPlayPause)
        return true
    }

    /// Performs `action` from outside the editor's screen, unless one of the
    /// editor's sheets or questions covers it: a play would sound under it,
    /// and a move would change the place it is about, such as where Insert
    /// Silence puts its silence.
    private func performUncovered(_ action: ShortcutAction) {
        guard let model = screen?.model, model.sheet == nil, !model.confirmingRevert, !isAskingAboutUnsavedEdits else { return }
        perform(action)
    }

    // MARK: - The Lock Screen and Headphones

    /// The media commands the system offers while an editor is open, or nil
    /// with none open.
    var mediaCommands: PhoneRemoteCommandPolicy? {
        screen == nil ? nil : .audioEditor
    }

    /// What carries out the system's media command `request`, from the lock
    /// screen, Control Center, headphones, or AirPods, in the open editor.
    /// Every command is then its sound's and no book's (question 37, and the
    /// user's answer of December 25, 2026, for the skips and the tracks). Nil,
    /// with no editor open, leaves the command to the reader.
    func action(for request: RemoteMediaCommandRequest) -> (@MainActor @Sendable () -> Void)? {
        guard screen != nil else { return nil }
        return { [weak self] in self?.carryOut(request) }
    }

    /// Carries out `request`, which the editor took (`action(for:)`). An editor
    /// closed since the command came does nothing with it.
    ///
    /// - What the editor plays or records is ended by Pause and by Play/Pause,
    ///   as its own Play/Pause ends it, under a sheet too, where Apply
    ///   Filter's preview plays; Play leaves it as it is. In silence Play and
    ///   Play/Pause act as the magic tap does, and Pause does nothing.
    /// - The skips move ten seconds, and so do Next and Previous, which skip
    ///   in a book as well. They do nothing during a punch-in, or under a
    ///   sheet or a question.
    private func carryOut(_ request: RemoteMediaCommandRequest) {
        guard let model = screen?.model else { return }
        // Stop is offered just while something plays or a punch-in is under way.
        let isSounding = model.canPerform(.editorStop)
        switch request {
        case .play:
            if !isSounding { performUncovered(.editorPlayPause) }
        case .pause:
            if isSounding { perform(.editorPlayPause) }
        case .togglePlayPause:
            if isSounding { perform(.editorPlayPause) } else { performUncovered(.editorPlayPause) }
        case .skipForward, .nextTrack:
            if model.canPerform(.editorSkipForwardLong) { performUncovered(.editorSkipForwardLong) }
        case .skipBackward, .previousTrack:
            if model.canPerform(.editorSkipBackLong) { performUncovered(.editorSkipBackLong) }
        }
    }

    /// The editor began or ended an edit, a save, or an export: the app is
    /// held running through it, so a save goes on when the phone is locked.
    private func workingChanged(to isWorking: Bool) {
        if isWorking, endHold == nil {
            endHold = beginHold("Editing audio") // l10n: no (a background task's name, in the system's diagnostics only)
        } else if !isWorking {
            endHold?()
            endHold = nil
        }
    }

    // MARK: - Closing

    /// Close was pressed, or VoiceOver's escape made: the editor closes
    /// unless closing needs something first. Work under way, or a recording,
    /// is said, and the editor stays; edits waiting to be saved are asked
    /// about, as the Mac's window asks.
    func requestClose() {
        guard let model = screen?.model else { return }
        switch model.closeNeed {
        case .nothing:
            close()
        case .working:
            model.announce(AudioEditorWording.closeWhileWorking)
        case .recording:
            model.announce(AudioEditorWording.closeWhileRecording)
        case .unsavedEdits:
            isAskingAboutUnsavedEdits = true
        }
    }

    /// Carries out `answer` to the question about unsaved edits, then closes
    /// the editor unless the answer was Cancel or the save failed, which the
    /// editor says.
    func answerUnsavedEdits(_ answer: AudioEditorUnsavedEditsAnswer) async {
        isAskingAboutUnsavedEdits = false
        guard let model = screen?.model, await model.carryOut(answer) else { return }
        // The markers asked to be kept are written before the session ends.
        await model.session.markersKept()
        close()
    }

    /// Closes the editor: its model lets go of the player and the session,
    /// and the audio session is let go if no book plays. The Library hears
    /// which book's editor closed once the screen has gone
    /// (`screenDismissed()`).
    func close() {
        guard let model = screen?.model else { return }
        working = nil
        punching = nil
        progressing = nil
        task?.finish(success: false)
        task = nil
        taskID = nil
        endHold?()
        endHold = nil
        isAskingAboutUnsavedEdits = false
        model.windowClosed()
        // A take abandoned as the editor closes holds the session no more.
        releaseRecordingHold()
        bookJustClosed = model.bookID
        screen = nil
        mediaCommandsChanged()
        audioEnded()
    }

    /// The editor's screen has gone from the display, as its presentation
    /// reports: the Library is told which book's editor closed, once. A
    /// temporary book has no row there, and its reader opens again instead.
    func screenDismissed() {
        guard let bookID = bookJustClosed else { return }
        bookJustClosed = nil
        if !temporaryBooks.audioEditorClosed(on: bookID) { closedBooks.send(bookID) }
    }

    /// The app left the foreground: audio the editor plays is paused where
    /// it is, since the audio session is let go there while no book plays. A
    /// Play from the lock screen or a headset plays it on (`carryOut(_:)`).
    func appLeftForeground() {
        guard let model = screen?.model, model.punchIn == nil else { return }
        if model.isPlaying {
            model.perform(.editorPlayPause)
        } else if model.playing != .idle {
            model.perform(.editorStop)
        }
    }

    /// The audio session was interrupted, as by a call: the system has
    /// stopped the audio, and the editor is paused where it is, so its state
    /// says what is true.
    func audioInterrupted() {
        appLeftForeground()
    }
}

// MARK: - The Phone's Way In

extension AudioEditorLauncher.Services {
    /// The iPhone's: questions in the hub's sheet and alerts, the session's
    /// reader closed, the real edit session, and the editor's screen
    /// presented by the hub, playing through AVFoundation once the audio
    /// session says it may.
    static func phone(_ hub: PhoneAudioEditorHub) -> AudioEditorLauncher.Services {
        AudioEditorLauncher.Services(
            readTracks: { try AudioEditorTracks.of($0) },
            chooseTrack: { [weak hub] book, tracks, _ in await hub?.chooseTrack(of: book, among: tracks) },
            confirmStartOver: { [weak hub] book, reason, _ in await hub?.confirmStartOver(for: book, reason: reason) ?? false },
            closeReader: { [weak hub] bookID in hub?.closeReader(bookID) },
            openSession: { bookID, audioFile, library, startingOver in
                try await AudioEditSession.open(bookID: bookID, audioFile: audioFile, in: library, startingOver: startingOver)
            },
            present: { [weak hub] book, track, session, _ in
                guard let hub else { return session.close() }
                let model = AudioEditorModel(
                    bookID: book.id,
                    bookTitle: book.title,
                    trackTitle: track?.title,
                    session: session,
                    player: PhoneAudioEditorPlayer(wrapping: hub.makePlayer(), audioMayStart: { [weak hub] in hub?.audioMayStart() ?? true }),
                    store: TextMouthRuntime.current.preferences,
                    recorder: hub.makeRecorder(),
                    announce: { [weak hub] sentence, _ in hub?.announce(sentence) }
                )
                hub.present(model)
            },
            announce: { [weak hub] sentence, _ in hub?.announce(sentence) },
            showFailure: { [weak hub] message, _ in hub?.alert = .failure(message) }
        )
    }
}
