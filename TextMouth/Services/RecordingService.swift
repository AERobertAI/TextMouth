import Foundation
import TextMouthBase

// MARK: - Why a Recording Stopped or Never Started

/// Why a recording could not start, or stopped on its own, in the words the
/// Record window shows and VoiceOver speaks: what happened, and, when audio
/// was recorded, that it is kept.
enum RecordingFailure: Error, Equatable, Sendable, LocalizedError {
    /// macOS's microphone permission said no (`AudioInputPermission`).
    case permission(AudioInputPermissionError)
    /// The chosen microphone, named, is not available now.
    case deviceUnavailable(String)
    /// Recording from the named microphone could not begin.
    case couldNotStart(String)
    /// The named microphone went away while recording.
    case deviceDisconnected(String)
    /// The disk was nearly full, so recording stopped.
    case diskFull
    /// Recording stopped because capture failed.
    case stoppedUnexpectedly
    /// Stop could not finish the file properly.
    case couldNotFinish
    /// Stopped before any audio was written, so there is nothing to keep.
    case nothingRecorded

    var errorDescription: String? {
        switch self {
        case .permission(let refusal):
            return refusal.errorDescription
        case .deviceUnavailable(let name):
            // Translators: Record window error: microphone unavailable. %@: microphone name.
            return InterfaceText.line("recordingFailure.deviceUnavailable", "\(name) isn't available, so TextMouth can't record from it. Choose another microphone.")
        case .couldNotStart(let name):
            // Translators: Record window error: failed to start. %@: microphone name.
            return InterfaceText.line("recordingFailure.couldNotStart", "TextMouth couldn't start recording from \(name).")
        case .deviceDisconnected(let name):
            // Translators: Record window error: microphone unplugged. %@: microphone name.
            return InterfaceText.line("recordingFailure.deviceDisconnected", "\(name) was disconnected, so recording stopped. What was recorded is kept.")
        case .diskFull:
            // Translators: Record window error: disk full while recording.
            return InterfaceText.line("recordingFailure.diskFull", "The disk is almost full, so recording stopped. What was recorded is kept.")
        case .stoppedUnexpectedly:
            // Translators: Record window error: capture failed unexpectedly.
            return InterfaceText.line("recordingFailure.stoppedUnexpectedly", "Recording stopped because the microphone reported a problem. What was recorded is kept.")
        case .couldNotFinish:
            // Translators: Record window error: file failed to finish on stop.
            return InterfaceText.line("recordingFailure.couldNotFinish", "The recording couldn't be finished properly. What was recorded is kept.")
        case .nothingRecorded:
            // Translators: Record window error: stopped with no audio captured.
            return InterfaceText.line("recordingFailure.nothingRecorded", "Nothing was recorded, so there is nothing to save.")
        }
    }
}

// MARK: - The Recorder

/// Records one take at a time from a chosen microphone, into a file in this
/// Mac's Recordings folder (`MachineLocalPaths.recordings`): start, pause,
/// resume, and stop, with the time recorded and the levels as it goes.
///
/// macOS's permission is asked for first (`AudioInputPermission`), so a
/// denial is an error and nothing is recorded. The device work happens in
/// the capture backend, on a queue of its own: this main-actor model only
/// awaits it, so the main thread never waits on the microphone. A lost
/// microphone, a full disk, or a failed capture stops the take and reports
/// why, keeping what was recorded.
@MainActor
final class RecordingService: ObservableObject {
    /// Where the recorder is.
    enum State: Equatable {
        /// Nothing is recording, and no take is waiting.
        case idle
        /// A recording is starting: asking permission, opening the device.
        case starting
        /// Audio is being recorded.
        case recording
        /// Recording is paused; Resume continues into the same file.
        case paused
        /// Recording is ending and the file is being finished.
        case stopping
        /// Stopped: the take is complete in its file.
        case finished(RecordedTake)
        /// It never started, or stopped on its own: why, and the take
        /// recorded until then, if any.
        case failed(RecordingFailure, RecordedTake?)
    }

    /// Where the recorder is now.
    @Published private(set) var state: State = .idle
    /// How much the take holds, in seconds, pauses left out.
    @Published private(set) var elapsed: TimeInterval = 0
    /// How loud the microphone is, while it records or is paused.
    @Published private(set) var levels: RecordingLevels?

    /// Whether a take is under way, recording or paused.
    var isRecording: Bool {
        state == .recording || state == .paused
    }

    /// Whether a new take can start: nothing is under way, and any take
    /// that ended has been saved or discarded.
    var canStart: Bool {
        state == .idle
    }

    /// The take file this recorder holds: the one starting, the one under
    /// way, or the one that ended and is not yet saved or discarded; nil
    /// when it holds none. A take in the folder that no recorder holds was
    /// left behind (`RecoveredTake`).
    var takeInUse: URL? {
        if let current {
            return current.url
        }
        if let startingTake {
            return startingTake
        }
        switch state {
        case .finished(let take), .failed(_, let take?):
            return take.url
        default:
            return nil
        }
    }

    /// The capture backend: AVFoundation's in the app, a fake in tests.
    private let backend: any RecordingCaptureBackend
    /// Whether TextMouth may use microphones.
    private let permission: AudioInputPermission
    /// The folder takes are recorded into, where takes left behind are
    /// found too.
    let takesFolder: URL
    /// How often the time and levels are read while recording; nil reads
    /// them only when asked (`refresh()`), as tests do.
    private let pollInterval: Duration?
    /// The clock that dates each take.
    private let now: @Sendable () -> Date

    /// The take under way: its file, when it started, and its microphone.
    private struct Take {
        let url: URL
        let startedAt: Date
        let device: AudioInputDevice
        /// The moments marked so far, in seconds into the take, in order.
        var markers: [TimeInterval] = []
    }

    /// The take under way, from its start until it is finished.
    private var current: Take?
    /// The file of a take starting, from when it is named until capture has
    /// started into it, or could not.
    private var startingTake: URL?
    /// Reads the time and levels while a take is under way.
    private var pollTask: Task<Void, Never>?
    /// An event the backend reported before `start` had finished, such as a
    /// microphone lost at once, handled as soon as the take is under way.
    private var eventBeforeStart: RecordingCaptureEvent?
    /// An interruption already closing the file. A simultaneous Stop or an
    /// editor whose start has just returned must wait for the same result.
    private var interruptedStop: Task<Void, Never>?
    /// The last marker write, yielding the length of the list on disk.
    /// Each write follows the previous one, even across a pause or stop.
    private var markerWrite: Task<Int?, Never>?

    /// A recorder using `backend` and `permission`, recording into
    /// `takesFolder`.
    init(
        backend: any RecordingCaptureBackend,
        permission: AudioInputPermission,
        takesFolder: URL = MachineLocalPaths.recordings,
        pollInterval: Duration? = .milliseconds(100),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.backend = backend
        self.permission = permission
        self.takesFolder = takesFolder
        self.pollInterval = pollInterval
        self.now = now
        Self.everyRecorder.add(self)
    }

    // MARK: Every Recorder

    /// Every recorder alive, held weakly: the Record window's, and each
    /// audio editor's, whose punch-ins are recorded into the same folder.
    private static let everyRecorder = NSHashTable<RecordingService>.weakObjects()

    /// The take files every recorder alive holds (`takeInUse`), whichever
    /// window's it is: none of them was left behind, as an audio editor's
    /// punch-in being recorded is not.
    static var takesInUse: Set<URL> {
        Set(everyRecorder.allObjects.compactMap { $0.takeInUse?.standardizedFileURL })
    }

    /// The app's recorder, with the system's permission: AVFoundation's
    /// capture session on the Mac, and on the iPhone, which has none, an
    /// audio engine's input (`AudioEngineRecordingBackend`).
    static func system() -> RecordingService {
        #if os(macOS)
        RecordingService(backend: CaptureSessionRecordingBackend(), permission: .system)
        #else
        RecordingService(backend: AudioEngineRecordingBackend(source: PhoneRecordingAudioSource.system()), permission: .system)
        #endif
    }

    // MARK: Recording

    /// Starts a take from `device`: asks permission when nobody has
    /// answered, runs `beforeCapture` once permission is there, then
    /// records. Afterwards `state` is `.recording`, or `.failed` saying why
    /// nothing is recorded. The Record window's `beforeCapture` announces
    /// the start and waits a moment, so the announcement is not recorded.
    func start(from device: AudioInputDevice, beforeCapture: (@MainActor () async -> Void)? = nil) async {
        guard canStart else { return }
        state = .starting
        elapsed = 0
        levels = nil
        eventBeforeStart = nil

        do {
            try await permission.ensureAccess()
        } catch let refusal as AudioInputPermissionError {
            state = .failed(.permission(refusal), nil)
            return
        } catch {
            state = .failed(.permission(.denied), nil)
            return
        }
        await beforeCapture?()

        let startedAt = now()
        let url: URL
        do {
            url = try RecordingTakeFiles.newTakeURL(startedAt: startedAt, in: takesFolder)
            startingTake = url
        } catch {
            DiagnosticLog.event(.playback, "RECORDING_START_FAILED: the Recordings folder could not be made (\(error.logSummary))")
            state = .failed(.couldNotStart(device.name), nil)
            return
        }

        // Even a failed start can leave audio. Until the file has been
        // measured or handed to current, recovery must not offer it.
        defer { startingTake = nil }
        let take = Take(url: url, startedAt: startedAt, device: device)
        do {
            try await backend.start(deviceID: device.id, writingTo: url) { [weak self] event in
                Task { @MainActor in self?.handle(event, for: url) }
            }
        } catch {
            DiagnosticLog.event(.playback, "RECORDING_START_FAILED: \(Self.describe(error))")
            let recorded = await finished(take)
            // A disconnect can arrive before the file output fails its
            // start. If there is sound to keep, say what interrupted it.
            let failure: RecordingFailure
            if recorded != nil {
                failure = eventBeforeStart?.failure(for: device.name) ?? .stoppedUnexpectedly
            } else {
                failure = error as? RecordingCaptureError == .deviceUnavailable
                    ? .deviceUnavailable(device.name)
                    : .couldNotStart(device.name)
            }
            state = .failed(failure, recorded)
            return
        }

        current = take
        state = .recording
        DiagnosticLog.event(.playback, "RECORDING_STARTED")
        startPolling()
        if let early = eventBeforeStart {
            eventBeforeStart = nil
            handle(early, for: url)
        }
    }

    /// Pauses the take: nothing more is written until `resume()`.
    func pause() async {
        guard state == .recording else { return }
        state = .paused
        await backend.pause()
        await refresh()
    }

    /// Resumes a paused take, into the same file.
    /// - Returns: whether it resumed. When capture cannot go on yet, as
    ///   during a phone call on the iPhone, the take stays paused with what
    ///   it holds, and Resume can be tried again.
    @discardableResult
    func resume() async -> Bool {
        guard state == .paused, let url = current?.url else { return false }
        do {
            try await backend.resume()
        } catch {
            DiagnosticLog.event(.playback, "RECORDING_RESUME_FAILED: \(Self.describe(error))")
            return false
        }
        // A later take can already be paused by the time capture answers.
        guard state == .paused, current?.url == url else { return false }
        state = .recording
        return true
    }

    /// Makes sure a take that counts as recording still captures, after the
    /// system changed the audio hardware under it, as plugging in headphones
    /// does on the iPhone, where that stops the audio engine: the backend
    /// starts capture again when it stopped. A take whose capture cannot
    /// start again is paused, keeping what it holds.
    /// - Returns: how the take was left (`CaptureRecovery`).
    @discardableResult
    func recoverCapture() async -> CaptureRecovery {
        guard state == .recording, let url = current?.url else { return .notRecording }
        do {
            try await backend.resume()
            return state == .recording && current?.url == url ? .recording : .notRecording
        } catch {
            DiagnosticLog.event(.playback, "RECORDING_RECOVERY_FAILED: \(Self.describe(error))")
            // A pause or a stop that came while capture was starting stands
            // as it is: it is not this recovery's to report.
            guard state == .recording, current?.url == url else { return .notRecording }
            await pause()
            return state == .paused && current?.url == url ? .pausedForFailure : .notRecording
        }
    }

    /// Whether a take counts as recording and its capture is still running:
    /// false for a take whose capture stopped on its own, as the iPhone's
    /// does when the system's media services are reset under it.
    var isCapturing: Bool {
        get async {
            guard state == .recording else { return false }
            return await backend.isCapturing
        }
    }

    /// How `recoverCapture()` left the take.
    enum CaptureRecovery: Equatable, Sendable {
        /// The take still records.
        case recording
        /// Capture could not start again, and the recovery paused the take
        /// for it, keeping what it holds.
        case pausedForFailure
        /// No take was recording, or the take was paused or stopped by
        /// someone else while capture was starting.
        case notRecording
    }

    // MARK: Markers

    /// Marks this moment of the take under way, recording or paused: the
    /// take's markers become the audiobook's chapters when it is saved, and
    /// are kept beside the take's file meanwhile, so a take a crash leaves
    /// behind keeps them (`RecordingTakeFiles.writeMarkers`).
    /// - Returns: the marker's number, counted from 1, and its time in
    ///   seconds into the take; nil until the take has some sound.
    func addMarker() async -> (number: Int, time: TimeInterval)? {
        guard isRecording, let url = current?.url else { return nil }
        // The time is read now, not at the last poll.
        await refresh()
        guard isRecording, current?.url == url else { return nil }
        // Chapters start strictly inside the audio. Until capture advances
        // (particularly while paused), this is still the same marker. Say
        // its number again so the next number agrees with the book (B461).
        let time: TimeInterval
        if let last = current?.markers.last, elapsed <= last {
            time = last
        } else {
            guard elapsed.isFinite, elapsed > 0 else { return nil }
            time = elapsed
            current?.markers.append(time)
            keepMarker(time, number: markerCount, for: url)
        }
        let number = markerCount
        _ = await markerWrite?.value
        guard isRecording, current?.url == url else { return nil }
        return (number, time)
    }

    /// Write off the main actor. Only a failed append takes a copy of the
    /// list, up to this marker. Later ones may already be queued (FU168).
    private func keepMarker(_ time: TimeInterval, number: Int, for url: URL) {
        let previous = markerWrite
        markerWrite = Task.detached(priority: .utility) { [weak self] in
            guard let previous else { return RecordingTakeFiles.writeMarkers([time], for: url) }
            if let offset = await previous.value,
               let end = try? RecordingTakeFiles.appendMarker(time, for: url, after: offset) {
                return end
            }
            guard let times = await self?.current?.markers else { return nil }
            return RecordingTakeFiles.writeMarkers(Array(times.prefix(number)), for: url)
        }
    }

    /// How many moments of the take under way are marked.
    var markerCount: Int {
        current?.markers.count ?? 0
    }

    /// Stops the take and finishes its file. Afterwards `state` is
    /// `.finished` with the take, or `.failed` when the file could not be
    /// finished properly, keeping what was written.
    func stop() async {
        if let interruptedStop {
            await interruptedStop.value
            return
        }
        guard isRecording, let take = current else { return }
        state = .stopping
        stopPolling()
        await refresh()

        var failure: RecordingFailure?
        do {
            try await backend.stop()
        } catch {
            DiagnosticLog.event(.playback, "RECORDING_STOP_FAILED: \(Self.describe(error))")
            failure = .couldNotFinish
        }
        let recorded = await finished(take)
        current = nil
        levels = nil
        if let failure {
            state = .failed(failure, recorded)
        } else if let recorded {
            DiagnosticLog.event(.playback, "RECORDING_STOPPED: \(Self.seconds(recorded.duration)) seconds")
            state = .finished(recorded)
        } else {
            // The file holds no audio, and is gone, or can't be opened.
            let isKept = FileManager.default.fileExists(atPath: take.url.path)
            state = .failed(isKept ? .couldNotFinish : .nothingRecorded, nil)
        }
    }

    /// Deletes the take that ended, finished or not, and gets ready for
    /// another. Does nothing while a take is under way.
    func discard() {
        switch state {
        case .finished(let take), .failed(_, let take?):
            RecordingTakeFiles.remove(take.url)
        default:
            break
        }
        reset()
    }

    /// Gets ready for another take once the one that ended has been saved
    /// elsewhere, leaving its file to whoever saved it. Does nothing while
    /// a take is under way.
    func reset() {
        guard !isRecording, state != .starting, state != .stopping else { return }
        state = .idle
        elapsed = 0
        levels = nil
    }

    // MARK: Time and Levels

    /// Reads the time recorded and the levels from the backend now. The
    /// recorder does this every `pollInterval` while a take is under way.
    func refresh() async {
        let url = current?.url
        let snapshot = await backend.snapshot()
        guard current?.url == url, isRecording || state == .stopping else { return }
        elapsed = snapshot.recordedDuration
        levels = snapshot.levels
    }

    /// Reads the time and levels every `pollInterval` until stopped.
    private func startPolling() {
        guard let pollInterval else { return }
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: pollInterval)
                guard !Task.isCancelled, let self else { return }
                await self.refresh()
            }
        }
    }

    /// Stops reading the time and levels.
    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    // MARK: A Take That Ends on Its Own

    /// Stops the take the backend says ended: a lost microphone, a full
    /// disk, or a failure. What was recorded is kept, as the failure's
    /// words say.
    private func handle(_ event: RecordingCaptureEvent, for url: URL) {
        // A late callback from the previous microphone must never end the
        // next take, even when it arrives during that take's start.
        guard takeInUse == url else { return }
        if state == .starting {
            // `start` is still finishing: the event waits for it.
            eventBeforeStart = eventBeforeStart ?? event
            return
        }
        guard isRecording, let take = current else { return }
        let failure = event.failure(for: take.device.name)
        state = .stopping
        stopPolling()
        interruptedStop = Task {
            // The backend lets go of the microphone; the file AVFoundation
            // finished holds what came before.
            try? await backend.stop()
            let recorded = await finished(take)
            current = nil
            levels = nil
            interruptedStop = nil
            DiagnosticLog.event(
                .playback,
                "RECORDING_INTERRUPTED: \(event.logDescription) after \(Self.seconds(recorded?.duration ?? 0)) seconds"
            )
            state = .failed(failure, recorded)
        }
    }

    // MARK: Helpers

    /// The take `take` became, measured from its file off the main thread;
    /// nil when the file holds no audio, which is then removed, or when it
    /// can't be opened. That one may hold everything that was said, so it
    /// stays, for the Record window to list among the recovered recordings
    /// (B253).
    private func finished(_ take: Take) async -> RecordedTake? {
        // A save or discard can remove both files as soon as we return.
        // No queued append may outlive them or reach the next recording.
        let savedLength = await markerWrite?.value
        markerWrite = nil
        let url = take.url
        let measured = await Task.detached {
            // A temporary write failure on the final marker gets one more
            // chance before a failed save could leave just these files.
            if savedLength == nil, !take.markers.isEmpty {
                RecordingTakeFiles.writeMarkers(take.markers, for: url)
            }
            return RecordingTakeFiles.measureAndRemoveEmptyTake(at: url)
        }.value
        guard let duration = measured else { return nil }
        elapsed = duration
        return RecordedTake(
            url: url,
            startedAt: take.startedAt,
            duration: duration,
            deviceName: take.device.name,
            markers: take.markers
        )
    }

    /// An error as the debug log names it.
    private static func describe(_ error: Error) -> String {
        if let capture = error as? RecordingCaptureError {
            return "\(capture)"
        }
        return error.logSummary
    }

    /// Seconds to one decimal place, for the debug log.
    private static func seconds(_ value: TimeInterval) -> String {
        String(format: "%.1f", value)
    }
}

private extension RecordingCaptureEvent {
    /// An interrupted take has the same explanation whether the start
    /// returned normally or threw after capture wrote the first samples.
    func failure(for deviceName: String) -> RecordingFailure {
        switch self {
        case .deviceDisconnected: return .deviceDisconnected(deviceName)
        case .diskFull: return .diskFull
        case .failed(let reason):
            DiagnosticLog.event(.playback, "RECORDING_CAPTURE_FAILED: \(reason)")
            return .stoppedUnexpectedly
        }
    }

    /// The event as the debug log names it.
    var logDescription: String {
        switch self {
        case .deviceDisconnected: return "the microphone was disconnected"
        case .diskFull: return "the disk was nearly full"
        case .failed(let reason): return "capture failed (\(reason))"
        }
    }
}
