#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Combine
import TextMouthBase

/// What the Record window shows and does (FR04): the microphones and the
/// one chosen, the title and folder a recording is saved under, Record,
/// Pause or Resume, and Stop, the time and level once a second, once
/// stopped, the saved book, and the takes recordings left behind, as a
/// crash leaves one, to save as audiobooks or discard (`RecoveredTake`).
///
/// Stop asks nothing: it ends capture, saves the take as an audiobook
/// (`Saver`), and announces "Saved Recording as <title>". A take that ends
/// on its own, as a lost microphone ends one, is saved the same way, after
/// the reason is announced. A take that cannot be saved is kept until Save
/// Again or Discard Recording. VoiceOver hears each change of state once,
/// and the time and level only on demand, unless the user turns on the
/// level announcements; announcements before capture starts or resumes come
/// a moment ahead of it, so they are not recorded.
@MainActor
final class RecordingWindowModel: ObservableObject {
    /// What the window is doing, apart from the recorder's own state.
    enum Phase: Equatable {
        /// Ready to record, recording, or paused: the recorder's state says
        /// which.
        case recordingControls
        /// Saving a take as an audiobook.
        case saving
        /// A recording was saved as this book.
        case saved(Book)
        /// A take could not be saved; it is kept until saved or discarded.
        case saveFailed(RecordedTake, String)
    }

    /// What saving a take gave.
    struct SavedRecording: Sendable {
        /// The audiobook.
        let book: Book
        /// Whether some of the recording is missing from it (B270). Its take
        /// then stays with it, whatever Settings says of originals.
        var lacksSound = false
        /// A book missing markers leaves the marked take in Recordings
        /// for another save, including when no original goes in the book.
        var lacksMarkers = false
    }

    /// Saves a take as an audiobook titled `title` in the library folder
    /// `folderPath`, under `policy`, and returns the book: the library's
    /// save in the app (`librarySaver`), a fake in tests.
    typealias Saver = @MainActor (
        _ take: RecordedTake,
        _ title: String,
        _ folderPath: String,
        _ policy: AudioOriginalPolicy,
        _ waiting: @escaping @MainActor @Sendable (LibraryViewModel) -> Void
    ) async throws -> SavedRecording

    // MARK: Published State

    /// The recorder, whose state, time, and levels the window shows.
    let service: RecordingService
    /// The microphones connected, distinctly named.
    @Published private(set) var devices: [AudioInputDevice] = []
    /// Keep the chosen name with its ID. A disconnect can reach the list
    /// before the iPhone says which microphone it lost.
    @Published private var selectedInput: AudioInputDevice?
    /// The title the recording is saved under.
    @Published var title: String
    /// The library folder the recording is saved in; empty for the top.
    @Published var folderPath = ""
    /// The library folders a recording can be saved in, the top first.
    @Published private(set) var folders: [String] = [""]
    /// What the window is doing.
    @Published private(set) var phase: Phase = .recordingControls
    /// The sentence under the controls saying what is happening.
    @Published private(set) var status: String = ""
    /// How `status` is worded, kept so that a switch of the interface language words it again (`setStatus`).
    private var statusWording: (() -> String)?
    /// Listens for a switch of the interface language, which words the status again.
    private var languageSubscription: AnyCancellable?
    /// The time recorded, read once a second while recording.
    @Published private(set) var elapsed: TimeInterval = 0
    /// The levels, read once a second while recording or paused.
    @Published private(set) var levels: RecordingLevels?
    /// Whether VoiceOver announces the level every few seconds while
    /// recording: off until the user turns it on, and remembered from one
    /// window to the next (`RecordingLevelAnnouncements`).
    @Published var announcesLevel: Bool {
        didSet {
            levelIntervalStart = service.elapsed
            RecordingLevelAnnouncements.enabled.write(announcesLevel, to: store)
        }
    }
    /// How many seconds apart the level is announced, remembered too.
    @Published var levelAnnouncementInterval: Int {
        didSet { RecordingLevelAnnouncements.interval.write(levelAnnouncementInterval, to: store) }
    }
    /// Whether the window offers to open the Microphone privacy settings:
    /// after a no that the user can change there.
    @Published private(set) var offersPrivacySettings = false
    /// The takes recordings left behind that this window does not hold,
    /// oldest first, listed under "Recovered recordings" (`RecoveredTake`).
    @Published private(set) var recoveredTakes: [RecoveredTake] = []

    /// The take left behind VoiceOver starts on, when the window opened on
    /// such takes, as launch opens it: the first of them, rather than the
    /// Microphone pop-up. Set once, as the window opens, so saving that take
    /// never moves VoiceOver to the next.
    let recoveredTakeFocusedAtOpen: URL?

    // MARK: Collaborators

    /// Lists the microphones and says when they change.
    private let catalog: RecordingInputCatalog
    /// Where the chosen microphone, the level announcements, and the
    /// policy are kept.
    private let store: UserDefaults
    /// Saves a take as an audiobook.
    private let saver: Saver
    /// Makes VoiceOver speak a sentence.
    private let announce: @MainActor (String) -> Void
    /// Only the level uses this path. A recording device can refuse to
    /// speak it without suppressing the take's other announcements.
    private let announceLevel: @MainActor (String) -> Bool
    /// The first refused output leaves an accessible note for this take.
    @Published private(set) var skippedLevel = false
    private var explainedSkippedLevel = false
    /// Opens a book's reader window.
    private let openBook: @MainActor (UUID) -> Void
    /// The library folders, read when the window opens and after a save.
    private let folderPaths: @MainActor () -> [String]
    /// The clock that names default titles.
    private let now: @MainActor () -> Date
    /// How long an announcement is given before capture starts or resumes.
    private let announcementLead: Duration
    /// Pauses every reader that is playing and says how many it paused:
    /// the app's readers in the app (`NowPlayingService`), stand-ins in
    /// tests.
    private let pauseReaders: @MainActor () -> Int
    /// Whether TextMouth is the active app now, whose words VoiceOver
    /// speaks, as an interruption's end asks (`interruptionEnded()`).
    private let appIsActive: @MainActor () -> Bool

    /// Reads the time and level once a second while a take is under way.
    private var ticker: Task<Void, Never>?
    /// Position in the take where the current announcement interval began.
    private var levelIntervalStart: TimeInterval = 0
    /// Whether Resume was pressed and capture resumes after its
    /// announcement, so a second press does nothing.
    private var isResuming = false
    /// Seconds in a row the take has held nothing but digital silence.
    private var silentSeconds = 0
    /// Whether this take's silence was already announced.
    private var warnedOfSilence = false
    /// Why the system paused the take, while it is paused for the system and
    /// not by the listener: its status says why, not only "Paused.".
    private var systemPause: SystemPause?
    /// An interruption waiting for permission belongs to this start only.
    /// There is no take URL yet with which to distinguish a later attempt.
    private var startNumber: UInt = 0
    /// Whether the interruption that paused the take was already said, which
    /// happens once: as it ends with TextMouth the active app, or as the
    /// listener comes back to the app, whichever is first
    /// (`sayInterruptionOnce(appIsActive:)`).
    private var saidInterruptionEnded = false
    /// Whether an interruption that began while the take was starting is
    /// still in force: set as it begins, and cleared when it ends or once
    /// the take has started and was looked at
    /// (`interruptionBeganWhileStarting()`).
    private var interruptionInForceSinceStart = false
    /// Whether `recoverCapture()` is at work: a second call meanwhile only
    /// notes that the hardware changed again (`hardwareChangedAgain`).
    private var isRecoveringCapture = false
    /// Whether the audio hardware changed again while capture was being
    /// recovered, so that it is looked at once more.
    private var hardwareChangedAgain = false
    /// The take being saved, while it is, so the takes left behind read
    /// meanwhile leave it out.
    private var takeBeingSaved: URL?
    /// A duplicate question owns the next step. The take stays on disk,
    /// so quitting and closing need not wait for a listener's answer.
    private var questionLibrary: LibraryViewModel?
    /// Whether the window has closed (`windowClosed()`), so that no button of
    /// it can be chosen any more.
    private var isWindowClosed = false
    /// A second window must not recover a take the first is still saving,
    /// even if the first window closed while the question was open.
    private static var savesInProgress = Set<URL>()

    /// Release close and quit waiters while the Library asks. The saving
    /// state still prevents a second save of the same take.
    private func waitingForDuplicate(in library: LibraryViewModel) {
        questionLibrary = library
        setStatus { ImportDecisionWording.duplicateTitle }
        resumeSettleWaiters()
    }

    /// After a duplicate the Library has focus. Queue the result with
    /// its other words so closing the question cannot cut it off.
    private func announceResult(_ words: String) {
        let words = explainingSkippedLevel(words)
        guard let library = questionLibrary else { return announce(words) }
        VoiceOverAnnouncer.afterSheetCloses { library.tellOfImport(words) }
    }

    /// The titles of takes left behind whose save failed, by file, so Save
    /// Again saves each under its own title rather than the Title field's.
    private var recoveredTitles: [URL: String] = [:]
    /// Whether the takes left behind were announced, which happens once.
    private var hasAnnouncedRecoveredTakes = false
    /// Those waiting for the work under way to end (`settle()`).
    private var settleWaiters: [CheckedContinuation<Void, Never>] = []

    /// How many seconds of digital silence, in a row, make the window say
    /// that no sound is reaching it: once per take.
    static let silenceWarningSeconds = 5
    /// Follows the recorder's state.
    private var stateSubscription: AnyCancellable?

    /// A model for the Record window.
    /// - Parameters:
    ///   - service: The recorder.
    ///   - catalog: The microphones.
    ///   - store: Where the chosen microphone and the policy are kept.
    ///   - saver: Saves a take as an audiobook.
    ///   - folderPaths: The library's folders, by path.
    ///   - announce: Makes VoiceOver speak.
    ///   - openBook: Opens a book's reader window.
    ///   - now: The clock that names default titles.
    ///   - announcementLead: How long an announcement made before capture
    ///     starts or resumes is given to finish: a second in the app, none
    ///     in tests.
    ///   - pauseReaders: Pauses every reader that is playing, returning how
    ///     many it paused, as a recording starts or resumes.
    ///   - recovered: The takes left behind that launch found, which the
    ///     window opens on; it reads the folder again itself either way.
    ///   - announceLevel: Returns false if the current output rules out a level.
    ///     The Mac uses the ordinary announcer and warns about speakers.
    ///   - appIsActive: Whether TextMouth is the active app now, so that an
    ///     interruption's end, which may come while the listener is in
    ///     another app, says nothing unheard (`interruptionEnded()`): the
    ///     iPhone's app state there (`PlatformApplication.isActive`); a
    ///     test's own. Always true unless given, as for the Mac's window,
    ///     which no interruption reaches.
    init(
        service: RecordingService,
        catalog: RecordingInputCatalog,
        store: UserDefaults,
        saver: @escaping Saver,
        folderPaths: @escaping @MainActor () -> [String],
        announce: @escaping @MainActor (String) -> Void,
        openBook: @escaping @MainActor (UUID) -> Void,
        now: @escaping @MainActor () -> Date = { Date() },
        announcementLead: Duration = .seconds(1),
        pauseReaders: @escaping @MainActor () -> Int = { NowPlayingService.shared.pauseEveryPlayingReader() },
        recovered: [RecoveredTake] = [],
        announceLevel: (@MainActor (String) -> Bool)? = nil,
        appIsActive: @escaping @MainActor () -> Bool = { true }
    ) {
        self.service = service
        self.catalog = catalog
        self.store = store
        self.saver = saver
        self.folderPaths = folderPaths
        self.announce = announce
        self.announceLevel = announceLevel ?? { words in
            announce(words)
            return true
        }
        self.openBook = openBook
        self.now = now
        self.announcementLead = announcementLead
        self.pauseReaders = pauseReaders
        self.appIsActive = appIsActive
        // Read, never written here: a property's observer does not run in
        // its type's initializer, so the stored switch stays as it was.
        announcesLevel = RecordingLevelAnnouncements.enabled.read(from: store)
        levelAnnouncementInterval = RecordingLevelAnnouncements.interval.read(from: store)
        recoveredTakes = recovered
        recoveredTakeFocusedAtOpen = recovered.first?.id
        title = RecordingWording.defaultTitle(at: now())
        folders = Self.folderChoices(folderPaths())
        refreshDevices(announcingChanges: false)
        catalog.onChange = { [weak self] in
            self?.refreshDevices(announcingChanges: true)
        }
        stateSubscription = service.$state
            .dropFirst()
            .sink { [weak self] state in
                // Published before the change: let it land, then respond.
                Task { @MainActor in self?.recorderChanged(to: state) }
            }
        // The status sentence stays on screen, so it is worded again in the new language after a switch (FR39).
        languageSubscription = NotificationCenter.default.publisher(for: InterfaceLanguage.didChange)
            .sink { [weak self] _ in
                Task { @MainActor in self?.rewordStatus() }
            }
        // Takes a crash or a forced quit left behind are found as the
        // window opens, off the main thread.
        Task { [weak self] in await self?.refreshRecoveredTakes() }
    }

    // MARK: Microphones

    /// The selection stays put until the take ends or resumes.
    var selectedDeviceID: String { selectedInput?.id ?? "" }

    /// The selected microphone if it is still connected.
    var selectedDevice: AudioInputDevice? {
        devices.first { $0.id == selectedDeviceID }
    }

    /// Whether the microphone a recording uses is among those connected
    /// now, read afresh: the iPhone asks as the audio hardware changes
    /// under a take, possibly before the list has caught up.
    var chosenMicrophoneIsConnected: Bool {
        catalog.devices().contains { $0.id == selectedDeviceID }
    }

    /// The user chose the microphone `id` in the pop-up: it is used and
    /// remembered, apart from macOS's own input.
    func chooseDevice(_ id: String) {
        guard id != selectedDeviceID, let device = devices.first(where: { $0.id == id }) else { return }
        selectedInput = device
        RecordingInputChoice.preference.write(id, to: store)
        setStatus { RecordingWording.ready(device: device.name) }
    }

    /// Keep the list current during capture and the selection until the
    /// take ends. On Resume, use the same input if back, otherwise the
    /// system default, leaving the listener's preference alone.
    @discardableResult
    private func refreshSelection(resuming: Bool = false) -> RecordingInputChoice.Resolution? {
        devices = RecordingInputChoice.distinctlyNamed(catalog.devices())
        guard resuming || service.canStart else { return nil }
        let resolution = RecordingInputChoice.resolve(
            remembered: resuming ? selectedDeviceID : RecordingInputChoice.preference.read(from: store),
            among: devices,
            systemDefault: catalog.systemDefaultDeviceID()
        )
        selectedInput = resolution.device
        return resolution
    }

    /// A disconnect can reach the list before capture ends (B460). Choose
    /// again now, without replacing the announcement or status of the take.
    private func prepareNextTake() {
        service.reset()
        refreshSelection()
    }

    /// Reads the microphones again, so the Microphone pop-up lists those
    /// connected now: the remembered one is chosen when it is connected,
    /// otherwise the default, which is never remembered in its place, so
    /// the remembered one is used again once it is back. When the window
    /// opens, VoiceOver hears if the remembered one is missing; later, if
    /// `announcingChanges`, as the catalog reports microphones connecting
    /// and disconnecting while nothing is recording, it hears that the one
    /// in use went away and what is used instead, that one connected is
    /// used now, or that others connected and are in the pop-up.
    private func refreshDevices(announcingChanges: Bool) {
        let previous = selectedDevice
        let listedBefore = Set(devices.map(\.id))
        guard let resolution = refreshSelection() else { return }
        let fallback = resolution.device?.name
        if announcingChanges {
            let connected = devices.filter { !listedBefore.contains($0.id) }
            if let previous, !devices.contains(where: { $0.id == previous.id }) {
                tell(RecordingWording.microphoneDisconnected(previous.name, fallback: fallback))
            } else if let chosen = resolution.device, chosen.id != previous?.id {
                tell(RecordingWording.microphoneConnectedAndChosen(chosen.name))
            } else if !connected.isEmpty {
                tell(RecordingWording.microphonesConnected(connected.map(\.name)))
            } else if phase == .recordingControls, service.canStart {
                setStatus { RecordingWording.ready(device: fallback) }
            }
        } else if resolution.rememberedIsMissing, let fallback {
            tell(RecordingWording.rememberedMicrophoneMissing(fallback: fallback))
        } else {
            setStatus { RecordingWording.ready(device: fallback) }
        }
    }

    // MARK: Recording

    /// Whether Record can be pressed: a microphone is there, nothing is
    /// recording, and no take waits to be saved.
    var canRecord: Bool {
        selectedDevice != nil && service.canStart && !isSaving && !hasUnsavedTake
    }

    /// Whether Pause or Resume can be pressed.
    var canPause: Bool {
        service.isRecording
    }

    /// Whether Stop can be pressed.
    var canStop: Bool {
        service.isRecording
    }

    /// Whether a take is being saved.
    var isSaving: Bool {
        phase == .saving
    }

    /// Whether a take that could not be saved is kept, waiting.
    var hasUnsavedTake: Bool {
        if case .saveFailed = phase { return true }
        return false
    }

    /// Starts recording from the chosen microphone. Once permission is
    /// there, every reader that is playing is paused, so the microphone does
    /// not pick up a book, and VoiceOver announces both a moment before
    /// capture begins. Resuming the books is the listener's to do.
    func record() async {
        guard canRecord, let device = selectedDevice else { return }
        startNumber &+= 1
        // Stop can finish before a previous Resume or hardware check
        // returns. Neither owns this take's controls or its pause reason.
        isResuming = false
        isRecoveringCapture = false
        systemPause = nil
        interruptionInForceSinceStart = false
        phase = .recordingControls
        skippedLevel = false
        explainedSkippedLevel = false
        offersPrivacySettings = false
        let lead = announcementLead
        await service.start(from: device) { [weak self] in
            guard let self else { return }
            let paused = self.pauseReaders()
            self.tell(RecordingWording.afterPausingReaders(paused, RecordingWording.recording(device: device.name)))
            try? await Task.sleep(for: lead)
        }
        if service.state == .recording {
            startTicking()
        }
    }

    /// What the iPhone's first button, and its magic tap, does: pauses or
    /// resumes the take under way, and otherwise starts one when one can
    /// start.
    func recordOrTogglePause() async {
        if service.isRecording {
            await togglePause()
        } else {
            await record()
        }
    }

    /// Pauses a recording, or resumes a paused one: "Paused" is announced
    /// once capture stops, and "Resuming" a moment before it starts again,
    /// after pausing any reader started meanwhile, as a recording's start
    /// does. A second press during that moment does nothing more, and a Stop
    /// meanwhile wins: the recorder resumes only a take still paused.
    func togglePause() async {
        let start = startNumber
        switch service.state {
        case .recording:
            await service.pause()
            guard start == startNumber, service.state == .paused else { return }
            tell(explainingSkippedLevel(RecordingWording.paused))
        case .paused where !isResuming:
            isResuming = true
            defer { if start == startNumber { isResuming = false } }
            tell(RecordingWording.afterPausingReaders(pauseReaders(), RecordingWording.resuming))
            try? await Task.sleep(for: announcementLead)
            guard start == startNumber, service.state == .paused else { return }
            // Also a microphone that left while the listener had the take
            // paused, which pauses nothing and so was never said: the take
            // goes on with another, and the screen names that one.
            if systemPause == .lostMicrophone || !chosenMicrophoneIsConnected {
                refreshSelection(resuming: true)
            }
            // `recorderChanged(to:)` shows the recording status once it has
            // resumed.
            let resumed = await service.resume()
            guard start == startNumber else { return }
            if resumed {
                systemPause = nil
            } else if service.state == .paused {
                // Capture could not start again, as during a call: the take
                // stays paused, and Resume can be tried again.
                tell(RecordingWording.couldNotResume)
            }
        default:
            break
        }
    }

    /// Stops recording and saves the take, returning once it is saved or
    /// could not be; asks nothing. A take that ended with an error while
    /// stopping is announced and saved by `recorderChanged(to:)`.
    func stop() async {
        guard service.isRecording else { return }
        stopTicking()
        await service.stop()
        if case .finished(let take) = service.state {
            await save(take)
        }
    }

    // MARK: Markers

    /// Whether Add Marker can be pressed: a take is under way, recording or
    /// paused.
    var canAddMarker: Bool {
        service.isRecording
    }

    /// Marks this moment of the take under way, and says which marker it is
    /// and where: "Marker 2 at 1 minute, 4 seconds." The markers become the
    /// audiobook's chapters when the take is saved.
    func addMarker() async {
        if let marker = await service.addMarker() {
            tell(RecordingWording.markerAdded(marker.number, at: marker.time))
        } else if service.isRecording, service.elapsed == 0 {
            tell(RecordingWording.markerNeedsAudio)
        }
    }

    // MARK: Paused by the System (the iPhone)

    /// Why the system, not the listener, paused a take.
    enum SystemPause: Equatable, Sendable {
        /// A call, Siri, or another app took the microphone.
        case interruption
        /// The microphone in use went away, as AirPods put in their case do.
        case lostMicrophone
    }

    /// What paused the take, as far as saying why goes (`currentPause`).
    enum Pause: Equatable, Sendable, CaseIterable {
        /// The take is not paused: there is none, or it records.
        case none
        /// The listener pressed Pause, which says "Paused." itself.
        case byListener
        /// A call, Siri, or another app that began to play took the audio. The
        /// reason is shown at once and said later, since nothing of TextMouth's
        /// can be heard meanwhile.
        case byInterruption
        /// The microphone in use went away, which is said at once.
        case byLostMicrophone
    }

    /// Whether the window now says why its take is paused: that a call or
    /// another app interrupted it, and how much is kept. A rule of the shared
    /// model rather than of the iPhone's `PhoneRecordingEventPolicy`, which no
    /// shared file may name (`IOSBranchTests`), and tested on the Mac with no
    /// device all the same.
    ///
    /// Asked at the two moments the sentence can be heard: when the
    /// interruption ends, and when the listener comes back to TextMouth (the
    /// app becomes active again). The second is for an interruption that has
    /// no end: another app that begins to play pauses the take, and iOS
    /// never says that it stopped, so until the user's answer 20 of November
    /// 29, 2026 only the status line said why.
    ///
    /// - Said once for each pause, whichever moment comes first: after a
    ///   call the two come moments apart, in no stated order.
    /// - Said only while TextMouth is the active app. Words an app posts
    ///   from the background are taken as lost (the iPhone's interface spec,
    ///   under Announcements), so an end that comes while the listener is
    ///   elsewhere, as a call that ends with the phone locked, leaves the
    ///   sentence for their return rather than spending it unheard.
    /// - Never for a take the listener paused, nor for a lost microphone:
    ///   each was said at once, in its own sentence.
    ///
    /// - Parameters:
    ///   - pause: What paused the take, if it is paused.
    ///   - alreadySaid: Whether this pause's sentence was said already.
    ///   - appIsActive: Whether TextMouth is the active app now, whose words
    ///     VoiceOver speaks: always so as the listener comes back.
    nonisolated static func saysWhyPaused(_ pause: Pause, alreadySaid: Bool, appIsActive: Bool) -> Bool {
        pause == .byInterruption && !alreadySaid && appIsActive
    }

    /// Pauses the take because the system took the microphone away, keeping
    /// what it holds; it resumes only when the listener asks (the user's
    /// answer 15 of November 27, 2026). A lost microphone is said at once.
    /// An interruption is shown at once and said when it ends, or when the
    /// listener comes back to TextMouth, whichever is first
    /// (`interruptionEnded()`, `returnedToApp()`), since nothing can be heard
    /// during a call.
    ///
    /// - Returns: whether it paused the take: false when no take was
    ///   recording, or one was stopped meanwhile.
    @discardableResult
    func pauseForSystem(_ reason: SystemPause) async -> Bool {
        guard service.state == .recording else { return false }
        let start = startNumber
        // Set first, so the recorder's own "Paused." never replaces the reason.
        systemPause = reason
        saidInterruptionEnded = false
        await service.pause()
        guard start == startNumber else { return false }
        guard service.state == .paused else {
            systemPause = nil
            return false
        }
        let kept = service.elapsed
        switch reason {
        case .interruption:
            setStatus { RecordingWording.pausedByInterruption(kept: kept) }
        case .lostMicrophone:
            tell(explainingSkippedLevel(RecordingWording.pausedForLostMicrophone(selectedMicrophoneName, kept: kept)))
        }
        return true
    }

    /// Pauses the take for an interruption that has no end to wait for, as
    /// a reset of the system's media services, and says so at once, or, with
    /// TextMouth not the active app, once the listener comes back.
    func pauseForInterruptionWithoutEnd() async {
        guard await pauseForSystem(.interruption) else { return }
        interruptionEnded()
    }

    /// An interruption began while the take was starting, as a call or Siri
    /// can in the second or two a start takes. It is noted at once; once the
    /// take has started, a take whose interruption is still in force is
    /// paused and kept, as a call pauses one, since its capture is stopped
    /// and it would otherwise count as recording and hold nothing. A take
    /// whose interruption ended meanwhile goes on: that end had its capture
    /// looked at (`interruptionEndedUnderATake()`).
    /// - Returns: the work that waits for the start, for a test to await.
    @discardableResult
    func interruptionBeganWhileStarting() -> Task<Void, Never> {
        // Noted before any wait, so an end heard later always finds it.
        interruptionInForceSinceStart = true
        return Task { [startNumber] in
            guard await startSettled(startNumber), interruptionInForceSinceStart else { return }
            interruptionInForceSinceStart = false
            await pauseForSystem(.interruption)
        }
    }

    /// An interruption ended under a take that is starting or counts as
    /// recording, as one that began while the take started does: it no
    /// longer pauses the take, and capture, which it may have stopped, is
    /// started again once the take has started (`recoverCapture()`).
    /// - Returns: the recovery, for a test to await.
    @discardableResult
    func interruptionEndedUnderATake() -> Task<Void, Never> {
        interruptionInForceSinceStart = false
        return Task { [startNumber] in
            guard startNumber == self.startNumber else { return }
            await recoverCapture()
        }
    }

    /// The system's media services were reset while the take was starting.
    /// Once it has started, a take whose capture stopped with them is paused
    /// and kept, and that is said at once, as a reset under a recording take
    /// is (`pauseForInterruptionWithoutEnd()`). A take whose capture was
    /// built after the reset, and runs, goes on.
    func mediaServicesResetWhileStarting() async {
        let start = startNumber
        guard await startSettled(start), !(await service.isCapturing), start == startNumber else { return }
        await pauseForInterruptionWithoutEnd()
    }

    /// The interruption that paused the take is over: says what happened and
    /// how much is kept, once. The take stays paused. Nothing is said when
    /// the listener has resumed or stopped it meanwhile, nor while TextMouth
    /// is not the active app, as when a call ends with the phone locked: the
    /// words would go unheard, so they wait for the return
    /// (`returnedToApp()`).
    func interruptionEnded() {
        sayInterruptionOnce(appIsActive: appIsActive())
    }

    /// The listener came back to TextMouth: the app is active again. A take
    /// that an interruption paused, and whose reason was only shown so far,
    /// has it said now (the user's answer 20 of November 29, 2026). That is
    /// the one chance for an interruption with no end, as another app that
    /// began to play: iOS never says such a one is over, so
    /// `interruptionEnded()` never comes. After a call both come, and
    /// whichever is second says nothing; an end that came while the
    /// listener was away said nothing, so this says it.
    func returnedToApp() {
        // The app has just become active, so the listener is in TextMouth.
        sayInterruptionOnce(appIsActive: true)
    }

    /// What paused the take, for the rule that decides what is said of it
    /// (`saysWhyPaused(_:alreadySaid:appIsActive:)`).
    var currentPause: Pause {
        guard service.state == .paused else { return .none }
        switch systemPause {
        case .interruption: return .byInterruption
        case .lostMicrophone: return .byLostMicrophone
        case nil: return .byListener
        }
    }

    /// Says that a call or another app interrupted the take, and how much is
    /// kept, when the rule says so (`saysWhyPaused(_:alreadySaid:appIsActive:)`):
    /// for a take an interruption paused, once, and only while the app is
    /// active. The take stays paused.
    private func sayInterruptionOnce(appIsActive: Bool) {
        guard Self.saysWhyPaused(
            currentPause,
            alreadySaid: saidInterruptionEnded,
            appIsActive: appIsActive
        ) else { return }
        saidInterruptionEnded = true
        announce(explainingSkippedLevel(RecordingWording.pausedByInterruption(kept: service.elapsed)))
    }

    /// After the system changed the audio hardware under a take that counts
    /// as recording: capture is started again when it stopped, and a take
    /// whose capture cannot start again is paused for a lost microphone,
    /// keeping what it holds. A change that comes while the take is still
    /// starting is acted on once it has started, since capture can stop in
    /// that moment too.
    ///
    /// One at a time: a single change of hardware arrives as a route change
    /// and as the engine's own notice, moments apart. A call that comes
    /// while another is at work only has it look once more, so capture is
    /// never started twice at once, and a lost microphone is said once. It
    /// is said only when this recovery paused the take itself: a take the
    /// listener or a call paused meanwhile keeps that pause's own words.
    func recoverCapture() async {
        guard !isRecoveringCapture else {
            hardwareChangedAgain = true
            return
        }
        let start = startNumber
        isRecoveringCapture = true
        defer { if start == startNumber { isRecoveringCapture = false } }
        repeat {
            hardwareChangedAgain = false
            guard await startSettled(start), !interruptionInForceSinceStart else { return }
            guard await service.recoverCapture() == .pausedForFailure else { continue }
            // Set before it is said, so the recorder's own "Paused." never
            // replaces the reason.
            systemPause = .lostMicrophone
            tell(explainingSkippedLevel(RecordingWording.pausedForLostMicrophone(selectedMicrophoneName, kept: service.elapsed)))
            return
        } while start == startNumber && hardwareChangedAgain
    }

    /// Permission has no deadline. The recorder wakes us on each change,
    /// including a refusal or a failed start. Never pause or restart the
    /// next take for an event that belonged to this one (Q96).
    private func startSettled(_ start: UInt) async -> Bool {
        await waitWhile(start == startNumber && service.state == .starting)
        return start == startNumber && service.state == .recording
    }

    /// The name of the microphone in use, or, when none is known, the word
    /// for one.
    private var selectedMicrophoneName: String {
        selectedInput?.name ?? RecordingWording.microphoneLabel.lowercased()
    }

    /// Opens the saved recording in a reader window.
    func openInReader() {
        guard case .saved(let book) = phase else { return }
        openBook(book.id)
    }

    /// Opens System Settings at the Microphone privacy list; on the iPhone,
    /// TextMouth's own page of Settings, which holds the Microphone switch.
    func openPrivacySettings() {
        #if os(macOS)
        guard let url = AudioInputPermission.privacySettingsURL else { return }
        NSWorkspace.shared.open(url)
        #else
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
        #endif
    }

    /// Tries again to save the take that could not be saved, under the
    /// title it was to have: its own, for a take left behind.
    func saveAgain() async {
        guard case .saveFailed(let take, _) = phase else { return }
        await save(take, recoveredTitle: recoveredTitles[take.url])
    }

    /// What Stop and Save, or Save, does as the Record window closes or
    /// TextMouth quits: lets a take that is starting begin and a save under
    /// way end, then stops and saves the take under way, or saves again the
    /// one that could not be saved. Returns once it is saved, or could not
    /// be, a take that ended with an error while stopping included.
    func stopAndSave() async {
        await settle()
        if service.isRecording {
            await stop()
        } else {
            await saveAgain()
        }
        await settle()
    }

    // MARK: Waiting Out Work Under Way

    /// Whether a take is starting, is stopping or ended and waits for its
    /// save, or is being saved: work that closing and quitting wait out.
    var isSettling: Bool {
        questionLibrary == nil && (service.state == .starting || isSaving || (!service.isRecording && service.takeInUse != nil))
    }

    /// Returns once no take is starting, ending, or being saved: at once,
    /// or when the work under way is over, however it ended.
    func settle() async {
        await waitWhile(isSettling)
    }

    /// Starts, saves and close requests hear the same state changes, but
    /// each waits only for the work it needs.
    private func waitWhile(_ pending: @autoclosure () -> Bool) async {
        while pending() {
            await withCheckedContinuation { settleWaiters.append($0) }
        }
    }

    /// Wakes everyone waiting in `settle()`, each of whom looks again: as
    /// the recorder changes and as a save ends.
    private func resumeSettleWaiters() {
        let waiters = settleWaiters
        settleWaiters = []
        waiters.forEach { $0.resume() }
    }

    /// Deletes the take that could not be saved, or the one under way, and
    /// gets ready for another recording. A take that is starting is let
    /// begin first, and a save under way is let end: a take it saved is
    /// kept, and nothing is said to be discarded.
    func discard() async {
        await settle()
        guard service.isRecording || hasUnsavedTake else { return }
        if service.isRecording {
            await service.stop()
        }
        switch phase {
        case .saveFailed(let take, _):
            RecordingTakeFiles.remove(take.url)
            recoveredTitles[take.url] = nil
        default:
            break
        }
        service.discard()
        refreshSelection()
        stopTicking()
        phase = .recordingControls
        tell(RecordingWording.discarded)
    }

    // MARK: Saving

    /// Responds to the recorder: a take that ended on its own, or failed to
    /// finish, is announced with its reason, then saved; a start that
    /// failed is announced, and the recorder made ready again. A finished
    /// take is saved by `stop()`, which waits for it.
    private func recorderChanged(to state: RecordingService.State) {
        // Whoever waits for work under way to end looks again.
        defer { resumeSettleWaiters() }
        // A state already left, as one Discard ended, needs nothing more.
        guard service.state == state else { return }
        switch state {
        case .failed(let failure, let take?):
            stopTicking()
            tell(failure.errorDescription ?? "")
            Task { await save(take) }
        case .failed(let failure, nil):
            stopTicking()
            if case .permission(let refusal) = failure {
                offersPrivacySettings = refusal.canBeChangedInSystemSettings
            }
            tell(failure.errorDescription ?? "")
            prepareNextTake()
        case .paused:
            // A take the system paused says why instead (`pauseForSystem`).
            guard systemPause == nil else { break }
            setStatus { RecordingWording.paused }
        case .recording:
            systemPause = nil
            let device = selectedMicrophoneName
            setStatus { RecordingWording.recording(device: device) }
        case .idle, .starting, .stopping, .finished:
            break
        }
    }

    /// Saves `take` as an audiobook in the folder chosen, under the global
    /// policy: titled `recoveredTitle` when it is a take left behind,
    /// otherwise with the Title field's title, which then starts over for
    /// the next recording. Announces "Saved Recording as <title>", or, after
    /// a second still saving, that it is saving. A failure keeps the take,
    /// for Save Again or Discard Recording.
    private func save(_ take: RecordedTake, recoveredTitle: String? = nil) async {
        phase = .saving
        setStatus { RecordingWording.saving }
        takeBeingSaved = take.url
        Self.savesInProgress.insert(take.url.standardizedFileURL)
        let bookTitle = recoveredTitle ?? TextImportPolicy.resolvedTitle(title.trimmingCharacters(in: .whitespacesAndNewlines))
        let policy = AudioOriginalPolicy.global(in: store)
        let slowNotice = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self, self.isSaving, self.questionLibrary == nil else { return }
            self.announce(RecordingWording.saving)
        }
        defer {
            slowNotice.cancel()
            questionLibrary = nil
            Self.savesInProgress.remove(take.url.standardizedFileURL)
            takeBeingSaved = nil
            resumeSettleWaiters()
        }
        do {
            // Notify this save's model, never a later window that opened
            // while the import waited on another book.
            let saved = try await saver(take, bookTitle, folderPath, policy) { [weak self] library in
                self?.waitingForDuplicate(in: library)
            }
            let book = saved.book
            recoveredTitles[take.url] = nil
            phase = .saved(book)
            let savedTitle = book.title
            let lacksSound = saved.lacksSound
            let lacksMarkers = saved.lacksMarkers
            if lacksMarkers {
                // Offer the take immediately, including on a second failure
                // of Save as Audiobook. The result below announces it once.
                recoveredTakes.append(RecoveredTake(
                    url: take.url, startedAt: take.startedAt, duration: take.duration, markers: take.markers
                ))
                recoveredTakes.sort { $0.startedAt < $1.startedAt }
                hasAnnouncedRecoveredTakes = true
            }
            setStatus {
                RecordingWording.saved(title: savedTitle, lacksSound: lacksSound, lacksMarkers: lacksMarkers)
            }
            announceResult(lacksSound || lacksMarkers ? status : RecordingWording.savedAnnouncement(title: savedTitle))
            prepareNextTake()
            elapsed = 0
            levels = nil
            if recoveredTitle == nil {
                title = RecordingWording.defaultTitle(at: now())
            }
            folders = Self.folderChoices(folderPaths())
        } catch {
            if let recoveredTitle {
                recoveredTitles[take.url] = recoveredTitle
            }
            phase = .saveFailed(take, error.localizedDescription)
            let reason = error.localizedDescription
            setStatus { RecordingWording.saveFailed(reason: reason) }
            #if os(iOS)
            // The phone closed the recorder to ask. Save Again isn't on
            // screen there. The original remains a recovered recording.
            announceResult(questionLibrary == nil ? status : reason)
            #else
            // A window closed while the question was open (B132) has no Save
            // Again or Discard Recording to name; the take stays a recovered one.
            announceResult(isWindowClosed ? reason : status)
            #endif
            // The take is the window's now; the recorder can be ready again
            // once it is saved or discarded.
            prepareNextTake()
        }
    }

    // MARK: Takes Left Behind

    /// The take files this window holds: the recorder's, the one being
    /// saved, and the one that could not be saved. Any other take in the
    /// Recordings folder was left behind.
    var ownedTakes: Set<URL> {
        var owned = Set<URL>()
        if let url = service.takeInUse {
            owned.insert(url.standardizedFileURL)
        }
        if let takeBeingSaved {
            owned.insert(takeBeingSaved.standardizedFileURL)
        }
        if case .saveFailed(let take, _) = phase {
            owned.insert(take.url.standardizedFileURL)
        }
        return owned
    }

    /// Whether a take left behind can be saved or discarded now: nothing is
    /// recording, starting, or being saved, and no take of the window's
    /// waits to be saved again, as the window handles one take at a time.
    var canHandleRecoveredTakes: Bool {
        service.canStart && !isSaving && !hasUnsavedTake
    }

    /// Reads again, off the main thread, the takes recordings left in the
    /// Recordings folder, and lists those no window holds: neither this one
    /// (`ownedTakes`) nor any other recorder, as an audio editor recording a
    /// punch-in (`RecordingService.takesInUse`). What they hold is asked
    /// after the files are read, so a take that started or ended meanwhile
    /// is never taken for one left behind; while this window's take is
    /// starting, the list stays as it was. The first takes found are
    /// announced, once.
    func refreshRecoveredTakes() async {
        let found = await RecordingTakeFiles.readLeftovers(in: service.takesFolder)
        guard service.state != .starting else { return }
        let owned = ownedTakes.union(RecordingService.takesInUse).union(Self.savesInProgress)
        recoveredTakes = found.filter {
            !owned.contains($0.url.standardizedFileURL) && FileManager.default.fileExists(atPath: $0.url.path)
        }
        if !recoveredTakes.isEmpty, !hasAnnouncedRecoveredTakes {
            hasAnnouncedRecoveredTakes = true
            tell(RecordingWording.recoveredAnnouncement(count: recoveredTakes.count))
        }
    }

    /// Saves the take left behind, `recovered`, as an audiobook titled for
    /// when it was recorded, "Recording 2026-10-04 06:30", in the folder
    /// chosen: the save Stop makes. It leaves the list at once; one that
    /// cannot be saved stays the window's, for Save Again or Discard
    /// Recording. The Title field stays as it is, for the next recording.
    func saveRecovered(_ recovered: RecoveredTake) async {
        guard canHandleRecoveredTakes, recoveredTakes.contains(recovered), let take = recovered.take else { return }
        recoveredTakes.removeAll { $0.id == recovered.id }
        await save(take, recoveredTitle: RecordingWording.defaultTitle(at: take.startedAt))
    }

    /// Deletes the take left behind, `recovered`, with the encoding a save
    /// cut off may have left beside it, and says so.
    func discardRecovered(_ recovered: RecoveredTake) {
        guard canHandleRecoveredTakes, recoveredTakes.contains(recovered) else { return }
        RecordingTakeFiles.remove(recovered.url)
        RecordingTakeFiles.remove(RecordingTakeFiles.encodingURL(for: recovered.url))
        RecordingTakeFiles.remove(RecordingTakeFiles.chapteredEncodingURL(for: recovered.url))
        recoveredTakes.removeAll { $0.id == recovered.id }
        tell(RecordingWording.recoveredDiscarded(startedAt: recovered.startedAt, duration: recovered.duration))
    }

    // MARK: Once a Second

    /// Reads the time and level once a second while a take is under way,
    /// and announces the level when asked to.
    private func startTicking() {
        ticker?.cancel()
        levelIntervalStart = 0
        silentSeconds = 0
        warnedOfSilence = false
        // Draw immediately, but the first second has not elapsed yet.
        elapsed = service.elapsed
        levels = service.levels
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                self.tick()
            }
        }
    }

    /// Stops reading the time and level.
    private func stopTicking() {
        ticker?.cancel()
        ticker = nil
    }

    /// One second's reading: the time and level from the recorder, a
    /// warning once when the take has held only silence for
    /// `silenceWarningSeconds`, as a muted microphone gives, and the level
    /// announced when it is time.
    func tick() {
        elapsed = service.elapsed
        levels = service.isRecording ? service.levels : nil
        guard service.state == .recording else { return }
        // Only a measured silence counts; a level not read yet counts as
        // neither.
        if let levels {
            silentSeconds = RecordingWording.isDigitalSilence(peak: levels.peak) ? silentSeconds + 1 : 0
        }
        if silentSeconds >= Self.silenceWarningSeconds, !warnedOfSilence {
            warnedOfSilence = true
            tell(RecordingWording.noSound(device: selectedMicrophoneName))
        }
        guard announcesLevel else { return }
        // Count captured audio. A delayed redraw, or a pause and resume
        // between two redraws, makes the number of ticks unreliable.
        let interval = TimeInterval(levelAnnouncementInterval)
        let recorded = elapsed - levelIntervalStart
        guard interval > 0, recorded >= interval, let levels else { return }
        // Keep the cadence without replaying missed announcements in a burst.
        levelIntervalStart = elapsed - recorded.truncatingRemainder(dividingBy: interval)
        offerLevel(levels)
    }

    /// Capture may already have restarted while the service still says
    /// paused. A requested reading must pass the output check then too.
    func speakCurrentLevel() {
        switch service.state {
        case .starting, .stopping:
            break
        case .recording, .paused:
            guard !isResuming, let levels = service.levels else { return }
            offerLevel(levels)
        case .idle, .finished, .failed:
            announce(RecordingWording.levelAnnouncement(nil))
        }
    }

    /// Keep a refusal beside Level. Never speak a warning into the take.
    private func offerLevel(_ levels: RecordingLevels) {
        guard appIsActive(), !isRecoveringCapture else { return }
        if !announceLevel(RecordingWording.levelAnnouncement(levels)), !skippedLevel {
            skippedLevel = true
        }
    }

    /// Attach the explanation once to a message after capture has ceased.
    private func explainingSkippedLevel(_ sentence: String) -> String {
        guard skippedLevel, !explainedSkippedLevel else { return sentence }
        explainedSkippedLevel = true
        return SentenceWording.joined([sentence, RecordingWording.levelSkipped])
    }

    // MARK: Closing

    /// What closing the window needs first.
    enum CloseNeed: Equatable {
        /// Nothing: it can close.
        case nothing
        /// A take is under way: ask to stop and save, or discard.
        case stopOrDiscard
        /// A take could not be saved: ask to save, or discard.
        case saveOrDiscard
    }

    /// What closing the window needs first, now.
    var closeNeed: CloseNeed {
        if service.isRecording || service.state == .starting { return .stopOrDiscard }
        if hasUnsavedTake { return .saveOrDiscard }
        return .nothing
    }

    /// Lets go of what the window holds as it closes: the ticker, and the
    /// recorder's subscription. A save under way finishes.
    func windowClosed() {
        isWindowClosed = true
        stopTicking()
        catalog.onChange = nil
    }

    // MARK: Helpers

    /// Shows `sentence` as the status and announces it. The sentence is a finished text (some are made from what a
    /// call just did, as pausing the readers), so it stays as it is if the interface language changes while it is on
    /// screen; it replaces any wording `setStatus` kept, which would otherwise bring back an older sentence.
    private func tell(_ sentence: String) {
        setStatus { sentence }
        announce(sentence)
    }

    /// Shows the sentence `wording` makes as the status, and keeps `wording` so a switch of the interface language words
    /// it again (FR39).
    private func setStatus(_ wording: @escaping () -> String) {
        statusWording = wording
        status = wording()
    }

    /// Words the status again in the language now in use.
    private func rewordStatus() {
        guard let statusWording else { return }
        status = statusWording()
    }

    /// The folder choices: the top of the library, then each folder's path
    /// in order.
    private static func folderChoices(_ paths: [String]) -> [String] {
        [""] + paths.filter { !$0.isEmpty }.sortedStably { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    // MARK: The App's

    /// The library's save: encodes the take as an M4A beside it, saves both
    /// through the library's import (`LibraryViewModel.saveRecording`), and
    /// removes the take and its encoding from the Recordings folder once
    /// the book and its markers are in the library. A failure keeps the
    /// take. An encoding shorter than the take never replaces it (B270):
    /// the take goes into the book's package to stay, until a save in the
    /// audio editor has made the book's file from it.
    /// - Parameter encode: Encodes a take into a file, tagged with a title; a
    ///   test passes one that loses some of the sound.
    static func librarySaver(
        _ library: LibraryViewModel,
        waitingForAnswer: @escaping @MainActor @Sendable () -> Void = {},
        writingChaptersWith write: @escaping RecordingEncoder.ChapterWriter = RecordingEncoder.writeChapterTrack,
        encodingWith encode: @escaping @Sendable (_ take: URL, _ file: URL, _ title: String) async throws -> Void
            = { try await RecordingEncoder.encode(take: $0, to: $1, title: $2) }
    ) -> Saver {
        { take, title, folderPath, policy, waiting in
            let encoded = RecordingTakeFiles.encodingURL(for: take.url)
            defer { RecordingTakeFiles.remove(encoded) }
            try await encode(take.url, encoded, title)
            let (lasts, lacksSound) = try await RecordingEncoder.measure(encoded, of: take.url)
            // The take's markers become the audiobook's chapters (Add Marker).
            let written = await RecordingEncoder.addChapters(
                for: take.markers,
                to: encoded,
                through: RecordingTakeFiles.chapteredEncodingURL(for: take.url),
                lasting: lacksSound ? lasts : take.duration,
                title: title,
                writingWith: write
            )
            // A short encoding can also lose just the later markers. The
            // original in the book has no sidecar, so keep both files here.
            let lacksMarkers = !written || (lacksSound && take.markers.contains { $0 >= lasts && $0 < take.duration })
            if lacksMarkers { try await RecordingTakeFiles.ensureMarkers(for: take) }
            let book = try await library.saveRecording(
                take,
                encodedAudio: encoded,
                title: title,
                toFolder: folderPath,
                policy: lacksSound ? .keep : policy,
                waitingForAnswer: {
                    waiting(library)
                    waitingForAnswer()
                }
            )
            if !lacksMarkers { RecordingTakeFiles.remove(take.url) }
            return SavedRecording(book: book, lacksSound: lacksSound, lacksMarkers: lacksMarkers)
        }
    }

    /// The library's folders, by path.
    static func libraryFolderPaths(_ library: LibraryViewModel) -> [String] {
        library.library.folders.map { folder in
            folder.parentPath.isEmpty ? folder.name : folder.parentPath + "/" + folder.name
        }
    }
}
