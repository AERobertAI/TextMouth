import AVFAudio
import Combine
import Foundation
import TextMouthBase

/// One showing of the iPhone's New Recording screen: its model, under an
/// identity of its own, so the root presents each showing as a new sheet.
struct PhoneRecordingScreen: Identifiable {
    let id = UUID()
    /// What the screen shows and does: the Mac's own model.
    let model: RecordingWindowModel
}

/// Opens the iPhone's New Recording screen (FR53, phases R1 and R2), one at a
/// time, as the Mac's controller of the same name opens the Record window:
/// shared code (the Add to Library choices, the menu commands) names this
/// type on both platforms.
///
/// The screen is a sheet the root presents (`PhoneRecordingPresentations`)
/// over the Mac's `RecordingWindowModel`. While it is open this controller:
/// - holds the audio session for recording, having paused every book first,
///   and gives the reader's session back as it closes
///   (`PhoneAudioSession.beginRecordingHold()`);
/// - keeps the screen awake (`PhoneScreenSleep`);
/// - hears what the system does to the audio, and pauses and keeps the take
///   as `PhoneRecordingEventPolicy` decides: a call never ends a take, and a
///   take resumes only when asked;
/// - keeps the app running while a take is saved, should the listener leave
///   meanwhile.
///
/// At the first launch after a take was cut off, as when iOS ends the app
/// while it records, the screen opens once on the takes left behind, as the
/// Mac's launch does.
@MainActor
final class RecordingWindowController: ObservableObject {
    /// The one controller, as on the Mac.
    static let shared = RecordingWindowController()

    /// The identifier shared code compares a window's identifier with, the
    /// Mac's text; no iOS window carries it.
    nonisolated static let windowIdentifier = "new-recording"

    /// The screen showing, or about to; nil when there is none.
    @Published var screen: PhoneRecordingScreen?

    /// The library recordings are saved into.
    private weak var library: LibraryViewModel?
    /// Begins something that keeps the app running in the background, and
    /// returns what ends it: the life cycle's, once `install(on:)` has run.
    private var beginHold: @MainActor (_ name: String) -> (@MainActor () -> Void) = { _ in {} }
    /// Opens a book in the reader: the phone session's, once installed.
    private var openBook: @MainActor (UUID) -> Void = { _ in }
    /// The folder New Recording… was chosen for in the Add to Library sheet,
    /// kept while that sheet closes; nil when none was chosen.
    private var requestedFolder: String?
    /// Whether launch has looked for recordings left behind, which it does once.
    private var hasLookedForRecoveredTakes = false
    /// Whether the controller hears the app become active, which it joins once.
    private var followsBecomingActive = false
    /// The screen opened and not yet closed, with what lets the phone's
    /// screen sleep again; the audio session's hold for recording ends with
    /// it (`releaseHolds`). Kept apart from `screen`, which the sheet clears
    /// as it is dismissed, before `screenClosed()` hears of it.
    private var open: (screen: PhoneRecordingScreen, letScreenSleep: @MainActor () -> Void)?
    /// Whether the screen showing has appeared: a screen launch asked for
    /// that the root could not present is withdrawn (`withdrawIfNotShown`).
    private var hasAppeared = false
    /// A second show cannot start while the sound queue drains.
    private var opening = false
    /// The saved recording to open in the reader once the screen has closed.
    private var bookToOpen: UUID?

    /// Pauses every book that plays and says how many it paused, as the
    /// screen opens: the app's readers; a test's own count.
    var pauseBooks: @MainActor () -> Int = { NowPlayingService.shared.pauseEveryPlayingReader() }
    /// Holds the audio session for recording as the screen opens: the app's
    /// session (`PhoneAudioSession.beginRecordingHold()`); a test counts the
    /// calls, so that no test changes the simulator's audio session.
    var beginAudioHold: @MainActor () -> Task<Void, Never>? = { PhoneAudioSession.shared.beginRecordingHold() }
    /// Gives the audio session back to the reader as the screen closes
    /// (`PhoneAudioSession.endRecordingHold()`); a test counts the calls.
    var endAudioHold: @MainActor () -> Void = { PhoneAudioSession.shared.endRecordingHold() }

    /// How long a screen that launch asked for may take to appear before it
    /// is withdrawn, in seconds.
    static let launchOfferPatience: Duration = .seconds(5)

    // MARK: - Joining the App

    /// Joins the controller to the app, once the root shows: the library to
    /// save into, the life cycle's hold for a save, the session that opens a
    /// saved recording, and the audio session's events. The first time, it
    /// looks for recordings left behind.
    func install(on model: PhoneAppModel) {
        library = model.library
        beginHold = { [weak lifeCycle = model.lifeCycle] name in
            lifeCycle?.beginHold(name) ?? {}
        }
        openBook = { [weak model] bookID in
            guard let model, let book = model.library.bookByID(bookID), model.session.open(book) != nil else { return }
            model.showReader()
        }
        PhoneAudioSession.shared.recordingEventHandler = { [weak self] event in
            self?.heard(event)
        }
        // Back in TextMouth, a take that another app's playing paused has its
        // reason said, which only the status line held (answer 20). Joined
        // once: the root can appear again, and the life cycle keeps every
        // handler it is given.
        if !followsBecomingActive {
            followsBecomingActive = true
            model.lifeCycle.onDidBecomeActive { [weak self] in
                self?.appBecameActive()
            }
        }
        lookForRecoveredTakes()
    }

    /// Gives the controller the library its recordings go into, as the Mac's
    /// Library windows do.
    func attach(_ library: LibraryViewModel) {
        self.library = library
    }

    // MARK: - Showing

    /// Shows the New Recording screen, unless it is showing: on `recovered`,
    /// the takes left behind that launch found, when given, and saving into
    /// the folder at `folderPath` unless the listener picks another. Does
    /// nothing before a library is known.
    func show(library: LibraryViewModel? = nil, recovered: [RecoveredTake] = []) {
        show(library: library, recovered: recovered, folderPath: "")
    }

    /// `show(library:recovered:)`, with the folder the screen starts on.
    private func show(library: LibraryViewModel?, recovered: [RecoveredTake], folderPath: String, atLaunch: Bool = false) {
        if let library {
            self.library = library
        }
        // One screen at a time: neither while one shows, nor while one that
        // was dismissed has not yet given back what it holds.
        guard !opening, screen == nil, open == nil else { return }
        guard let library = self.library else {
            DiagnosticLog.event(.app, "RECORDING_WINDOW_REFUSED: no library to save recordings into yet")
            return
        }
        // Every book is paused before the session's category changes, so it
        // never changes under one that plays, and no book is recorded.
        let pausedBooks = pauseBooks()
        opening = true
        // Build the model only once the category offers microphone inputs.
        let present = {
            self.opening = false
            self.present(library, recovered: recovered, folderPath: folderPath, pausedBooks: pausedBooks)
            if atLaunch { self.withdrawIfNotShown() }
        }
        if let ready = beginAudioHold() {
            Task {
                await ready.value
                present()
            }
        } else {
            present()
        }
    }

    /// Present after the hold is ready, preserving the requested folder.
    private func present(_ library: LibraryViewModel, recovered: [RecoveredTake], folderPath: String, pausedBooks: Int) {
        let stayAwake = PhoneScreenSleep.hold()
        hasAppeared = false

        let model = makeModel(library: library, recovered: recovered)
        if model.folders.contains(folderPath) {
            model.folderPath = folderPath
        }
        let shown = PhoneRecordingScreen(model: model)
        open = (shown, stayAwake)
        screen = shown
        if let sentence = RecordingWording.pausedReaders(pausedBooks) {
            PhoneAnnouncer.say(sentence)
        }
    }

    /// The model of a new screen saving into `library`: the iPhone's
    /// microphones, the app's preferences, and the phone's announcer, opening
    /// on `recovered`. Only this screen owns the level announcer, never
    /// the audio editor's punch-in. An interruption that ends away is
    /// said on their return, not unheard (answer 20).
    private func makeModel(library: LibraryViewModel, recovered: [RecoveredTake]) -> RecordingWindowModel {
        let levels = PhoneLevelAnnouncer()
        return RecordingWindowModel(
            service: RecordingService.system(),
            catalog: PhoneRecordingInputCatalog(),
            store: TextMouthRuntime.current.preferences,
            saver: heldSaver(in: library),
            folderPaths: { [weak library] in
                library.map(RecordingWindowModel.libraryFolderPaths) ?? []
            },
            announce: { PhoneAnnouncer.say($0) },
            openBook: { [weak self] bookID in self?.closeAndOpen(bookID) },
            recovered: recovered,
            announceLevel: levels.say,
            appIsActive: { PlatformApplication.isActive }
        )
    }

    /// `save`, with the app kept running until it ends: a take is encoded
    /// and copied into its book in seconds, and the listener may lock the
    /// phone or leave the app meanwhile. A save the system still cuts off
    /// leaves the take in the Recordings folder, offered again at the next
    /// launch.
    private func heldSaver(in library: LibraryViewModel) -> RecordingWindowModel.Saver {
        { [weak self] take, title, folderPath, policy, waiting in
            let endHold = self?.beginHold("Saving a recording") ?? {} // l10n: no (a background task's name, in the system's diagnostics only)
            // The root can ask only once this sheet is gone. End the
            // background hold too, since the take is safe on disk.
            var holding = true
            defer { if holding { endHold() } }
            let save = RecordingWindowModel.librarySaver(library) { [weak self] in
                holding = false
                endHold()
                if self?.open?.screen.model.ownedTakes.contains(take.url.standardizedFileURL) == true {
                    self?.close()
                }
            }
            return try await save(take, title, folderPath, policy, waiting)
        }
    }

    // MARK: - New Recording… in the Add to Library Sheet

    /// Remembers that New Recording… was chosen in the Add to Library sheet
    /// that puts books in the folder at `folderPath`, for `showRequested()`
    /// to open once that sheet has closed: a sheet the choice opened would be
    /// refused while that one is still closing (as Add Feed…,
    /// `PhoneFeedsHub.requestAddFeed`).
    func requestNewRecording(inFolder folderPath: String) {
        requestedFolder = folderPath
    }

    /// Opens the New Recording screen if it was chosen, once the Add to
    /// Library sheet has closed, saving into the folder the Library showed.
    func showRequested() {
        guard let folderPath = requestedFolder else { return }
        requestedFolder = nil
        // A turn later, so the sheet that has just closed has finished going.
        DispatchQueue.main.async { [weak self] in
            self?.show(library: nil, recovered: [], folderPath: folderPath)
        }
    }

    // MARK: - Closing

    /// The screen has appeared: launch's offer was presented.
    func screenAppeared() {
        hasAppeared = true
    }

    /// Closes the screen. The sheet asks first while a take is under way or
    /// unsaved; this only takes the sheet away.
    func close() {
        screen = nil
    }

    /// Closes the screen and then opens the saved recording `bookID` in the
    /// reader, once the sheet has gone (`screenClosed()`).
    private func closeAndOpen(_ bookID: UUID) {
        bookToOpen = bookID
        close()
    }

    /// The sheet has gone: its model lets go of what it follows, the audio
    /// session returns to the reader, the screen may sleep again, and a saved
    /// recording asked for opens in the reader. A take still under way, which
    /// the sheet does not let close, would be stopped and saved first. Safe
    /// to call twice.
    func screenClosed() {
        guard let (closed, letScreenSleep) = open else { return }
        open = nil
        let pending = bookToOpen
        bookToOpen = nil
        let model = closed.model
        guard model.closeNeed != .nothing || model.isSettling else {
            model.windowClosed()
            releaseHolds(letScreenSleep)
            if let pending { openBook(pending) }
            return
        }
        // Never reached through the sheet's own buttons: kept so that a
        // screen torn away from outside loses no take and never changes the
        // session's category under one.
        Task {
            await model.stopAndSave()
            model.windowClosed()
            self.releaseHolds(letScreenSleep)
        }
    }

    /// Ends what an open screen holds: the phone's screen may sleep again
    /// (`letScreenSleep`), and the audio session returns to the reader.
    private func releaseHolds(_ letScreenSleep: @MainActor () -> Void) {
        letScreenSleep()
        endAudioHold()
    }

    // MARK: - Recordings Left Behind

    /// At launch, once: when the Recordings folder holds takes that a forced
    /// end of the app, a crash, or a save cut off left behind, opens the New
    /// Recording screen, which lists them and says so. Reads the folder off
    /// the main thread and deletes nothing. A process hosting tests never
    /// looks.
    private func lookForRecoveredTakes() {
        guard !hasLookedForRecoveredTakes, !TextMouthRuntime.current.isHostedTest else { return }
        hasLookedForRecoveredTakes = true
        Task { [weak self] in
            let recovered = await RecordingTakeFiles.readLeftBehind()
            guard !recovered.isEmpty, let self, self.screen == nil else { return }
            DiagnosticLog.event(.playback, "RECORDING_TAKES_RECOVERED: \(recovered.count) take(s) left in the Recordings folder")
            self.show(library: nil, recovered: recovered, folderPath: "", atLaunch: true)
        }
    }

    /// Takes back a screen launch asked for that has not appeared in
    /// `launchOfferPatience`, as when another sheet was already up and the
    /// root could present no second: the audio session must not stay held
    /// for a screen nobody sees. The takes are listed again whenever the
    /// screen next opens.
    private func withdrawIfNotShown() {
        guard let offered = screen else { return }
        Task { [weak self] in
            try? await Task.sleep(for: Self.launchOfferPatience)
            guard let self, !self.hasAppeared, self.screen?.id == offered.id else { return }
            self.screen = nil
            self.screenClosed()
        }
    }

    // MARK: - What the System Does to the Audio

    /// Carries out what `PhoneRecordingEventPolicy` decides for `event`, which
    /// the audio session heard while the screen is open, or the recorder's
    /// engine reported.
    func heard(_ event: PhoneAudioEvent) {
        guard let model = open?.screen.model else { return }
        let take: PhoneRecordingTake
        switch model.service.state {
        case .starting: take = .starting
        case .recording: take = .recording
        case .paused: take = .paused
        default: take = .none
        }
        let response = PhoneRecordingEventPolicy.response(
            to: event,
            take: take,
            microphoneIsAvailable: model.chosenMicrophoneIsConnected
        )
        guard response != .nothing else { return }
        DiagnosticLog.event(.playback, "RECORDING_SESSION: \(event) take=\(take) response=\(response)")
        switch response {
        case .nothing:
            break
        case .pauseForInterruption:
            Task { await model.pauseForSystem(.interruption) }
        case .pauseAndSayInterrupted:
            Task { await model.pauseForInterruptionWithoutEnd() }
        case .sayInterruptionEnded:
            model.interruptionEnded()
        case .pauseForLostMicrophone:
            Task { await model.pauseForSystem(.lostMicrophone) }
        case .recoverCapture:
            Task { await model.recoverCapture() }
        case .pauseOnceStartedIfStillInterrupted:
            model.interruptionBeganWhileStarting()
        case .pauseOnceStartedIfCaptureStopped:
            Task { await model.mediaServicesResetWhileStarting() }
        case .recoverAfterInterruption:
            model.interruptionEndedUnderATake()
        }
    }

    /// The app became active again, as when the listener comes back from
    /// another app, the Lock Screen, or Control Center: the open screen's
    /// model says why its take is paused, if an interruption paused it and
    /// that was not yet said (`RecordingWindowModel.returnedToApp()`). With
    /// no screen open, nothing.
    func appBecameActive() {
        open?.screen.model.returnedToApp()
    }

    // MARK: - The Magic Tap

    /// The magic tap, the two-finger double tap, while the New Recording
    /// screen shows: Record, Pause, or Resume, as its first button.
    /// - Returns: whether the screen took it; false when it is not showing,
    ///   so the tap plays or pauses the book as everywhere else.
    func performMagicTap() -> Bool {
        guard hasAppeared, let model = open?.screen.model else { return false }
        Task { await model.recordOrTogglePause() }
        return true
    }

    // MARK: - Quitting

    /// Whether a quit must wait for a recording to be saved, as the Mac's
    /// does. An iPhone app is never asked to quit, so nothing is held.
    func holdQuit(then quit: @escaping @MainActor @Sendable () -> Void) -> Bool {
        false
    }
}

/// Posts one level at a time. No app delay or capture work: the route is
/// tested before posting. VoiceOver owns speech once posted, so
/// the hint asks listeners to keep headphones connected until it finishes.
@MainActor
final class PhoneLevelAnnouncer {
    /// The shared completion observer also refuses when VoiceOver is off.
    typealias Watch = @MainActor (String, @escaping @MainActor (Bool) -> Void) -> Bool

    private let canSpeak: @MainActor () -> Bool
    private let watch: Watch
    private var awaitingSpeech = false

    /// Tests provide a route and a completion notice without calling iOS.
    init(
        canSpeak: @escaping @MainActor () -> Bool = PhoneLevelAnnouncer.hasSupportedOutput,
        watch: @escaping Watch = VoiceOverAnnouncer.whenDone(saying:_:)
    ) {
        self.canSpeak = canSpeak
        self.watch = watch
    }

    /// Skip a reading if the previous one is still pending. A completion,
    /// interruption or timeout only releases the gate, never starts speech.
    /// Return false only for a refused output, never for busy or absent VoiceOver.
    @discardableResult
    func say(_ words: String) -> Bool {
        guard canSpeak() else { return false }
        guard !awaitingSpeech else { return true }
        awaitingSpeech = watch(words) { [weak self] _ in self?.awaitingSpeech = false }
        if awaitingSpeech { VoiceOverAnnouncer.announce(words, priority: .low) }
        return true
    }

    /// Read the route at each request. The recording input and its quality
    /// say nothing about where the listener hears the announcement.
    private static func hasSupportedOutput() -> Bool {
        guard PlatformApplication.isActive else { return false }
        let route = AVAudioSession.sharedInstance().currentRoute
        return allows(outputs: route.outputs.map(\.portType))
    }

    /// Only port values enter the decision. Tests need no running audio session.
    typealias Output = AVAudioSession.Port

    /// Allow every kind of headphone connection, including hearing aids.
    /// Bluetooth and USB speakers can report the same ports as headphones,
    /// so the switch warns the listener. Any other output vetoes the route.
    static func allows(outputs: [Output]) -> Bool {
        !outputs.isEmpty && outputs.allSatisfy { output in
            switch output {
            case .headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .usbAudio: true
            default: false
            }
        }
    }
}
