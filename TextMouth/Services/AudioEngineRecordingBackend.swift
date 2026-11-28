import AVFoundation
import os

// MARK: - Where the Audio Comes From

/// Hands a recording the audio of a microphone, buffer by buffer: on the
/// iPhone an audio engine's input under a record-and-play audio session
/// (`PhoneRecordingAudioSource`), and in tests a source that delivers buffers
/// the test made, so no test ever opens a microphone.
///
/// A source may stop delivering on its own, as the iPhone's does when a call
/// interrupts it or the audio hardware changes; `isRunning` then says so, and
/// `run` starts it again.
protocol RecordingAudioSource: Sendable {
    /// Takes the microphone `deviceID`, or, for nil, whichever the system
    /// gives, and starts handing its audio to `deliver`, on a thread of the
    /// source's own, until `halt()`. A source already running is started
    /// afresh.
    /// - Returns: the sample rate of the buffers it will deliver.
    /// - Throws: `RecordingCaptureError.deviceUnavailable` when `deviceID`
    ///   names a microphone that is not there, and
    ///   `RecordingCaptureError.didNotStart` when capture cannot begin.
    func run(deviceID: String?, deliver: @escaping @Sendable (AVAudioPCMBuffer) -> Void) async throws -> Double

    /// Whether audio is being delivered now.
    var isRunning: Bool { get async }

    /// Stops delivering audio, still holding the microphone's audio session.
    func halt() async

    /// Stops delivering audio and lets go of the microphone.
    func close() async
}

// MARK: - Writing a Take

/// Writes the buffers a source delivers into a take's file, 16-bit mono PCM
/// in a CAF file, and measures them: how much is written, and how loud the
/// microphone is.
///
/// A buffer of several channels is mixed to one. A buffer at another sample
/// rate than the file's, as arrives when the microphone changes mid-take
/// (AirPods deliver 24 kHz, the iPhone's own microphone 48 kHz), is converted
/// to the file's rate, so one take holds both.
///
/// The source calls `write(_:)` from a thread of its own while the backend
/// reads and pauses from another, so everything is behind one lock; the
/// class has no other state, and so is `Sendable` with no unchecked promise.
final class RecordingTakeWriter: Sendable {
    /// What the writer keeps, under the lock.
    private struct State {
        /// The take's file, from `open` until `finish`, or a failed write.
        var file: AVAudioFile?
        /// The folder the file is in, whose free space is watched.
        var folder: URL?
        /// The file's sample rate.
        var sampleRate: Double = 0
        /// Whether buffers are measured but not written.
        var isPaused = false
        /// The frames written into the file.
        var frames: AVAudioFramePosition = 0
        /// The level of the last buffer, or nil before the first.
        var average: Float?
        /// The highest peak of the last `peakHoldSeconds`.
        var heldPeak: Float = RecordingTakeWriter.silence
        /// How many seconds ago `heldPeak` was reached.
        var heldPeakAge: TimeInterval = 0
        /// Converts buffers at another rate than the file's, made when one
        /// first arrives and again when the rate changes.
        var converter: AVAudioConverter?
        /// Buffers written since the free space was last read.
        var buffersSinceSpaceCheck = 0
        /// Why writing ended on its own, once it has: nothing more is
        /// written, and `finish` reports it.
        var failure: String?
    }

    /// The state, read and changed only under its lock. Unchecked because an
    /// audio file and a converter are not `Sendable`: only the lock's
    /// closures touch them.
    private let state = OSAllocatedUnfairLock<State>(uncheckedState: State())
    /// Told when writing ends on its own: a full disk, or a failed write.
    private let events: @Sendable (RecordingCaptureEvent) -> Void
    /// The free space, in bytes, of the volume holding a folder; nil when it
    /// cannot be read, which stops nothing.
    private let freeSpace: @Sendable (URL) -> Int64?
    /// The free space below which the writer stops rather than fill the disk.
    private let minimumFreeSpace: Int64

    /// The level given for no sound at all, in dBFS: below anything a
    /// microphone delivers, and what `RecordingWording.isDigitalSilence`
    /// counts as silence.
    static let silence: Float = -160
    /// How long a peak is held, in seconds, so that a short one can be read.
    static let peakHoldSeconds: TimeInterval = 1
    /// How many buffers are written between two readings of the free space:
    /// about a second's worth of an audio engine's buffers.
    static let buffersBetweenSpaceChecks = 10

    /// A writer that reports to `events`, and stops once the volume it
    /// writes on has less than `minimumFreeSpace` bytes free, as `freeSpace`
    /// reads it.
    init(
        minimumFreeSpace: Int64,
        freeSpace: @escaping @Sendable (URL) -> Int64?,
        events: @escaping @Sendable (RecordingCaptureEvent) -> Void
    ) {
        self.minimumFreeSpace = minimumFreeSpace
        self.freeSpace = freeSpace
        self.events = events
    }

    /// Creates the take's file at `url`, at `sampleRate`: buffers delivered
    /// from now on are written into it.
    /// - Throws: `RecordingCaptureError.setupFailed` when the file cannot be
    ///   created.
    func open(_ url: URL, sampleRate: Double) throws {
        let file: AVAudioFile
        do {
            file = try AVAudioFile(
                forWriting: url,
                settings: RecordingCaptureFormat.pcmSettings(sampleRate: sampleRate),
                commonFormat: .pcmFormatFloat32,
                interleaved: false
            )
        } catch {
            throw RecordingCaptureError.setupFailed(RecordingCaptureFormat.describe(error))
        }
        state.withLockUnchecked { state in
            state.file = file
            state.folder = url.deletingLastPathComponent()
            state.sampleRate = sampleRate
            state.frames = 0
            state.failure = nil
            state.buffersSinceSpaceCheck = Self.buffersBetweenSpaceChecks
        }
    }

    /// Whether nothing is written. Pausing also forgets the levels, which
    /// are the microphone's while it is heard: a paused take shows none.
    func setPaused(_ isPaused: Bool) {
        state.withLockUnchecked { state in
            state.isPaused = isPaused
            if isPaused {
                state.average = nil
                state.heldPeak = Self.silence
                state.heldPeakAge = 0
            }
        }
    }

    /// Takes one buffer from the source: unless paused, measures it, and,
    /// unless ended, writes it into the file. A full disk or a failed write
    /// ends the writing, keeps what the file holds, and is reported to
    /// `events`.
    func write(_ buffer: AVAudioPCMBuffer) {
        guard let mono = Self.mono(buffer) else { return }
        let event = state.withLockUnchecked { state -> RecordingCaptureEvent? in
            // A buffer the source had already filled as the take was paused.
            guard !state.isPaused else { return nil }
            measure(mono, into: &state)
            guard state.failure == nil, let file = state.file else { return nil }
            if let full = diskIsFull(&state) { return full }
            do {
                let ready = try Self.atFileRate(mono, state: &state)
                try file.write(from: ready)
                state.frames += AVAudioFramePosition(ready.frameLength)
                return nil
            } catch {
                let reason = RecordingCaptureFormat.describe(error)
                state.failure = reason
                return Self.isDiskFull(error) ? .diskFull : .failed(reason)
            }
        }
        if let event {
            events(event)
        }
    }

    /// Closes the file, so that it is complete on disk.
    /// - Throws: `RecordingCaptureError.didNotFinish` when writing had ended
    ///   on its own with a failure other than a full disk; what was written
    ///   is in the file all the same.
    func finish() throws {
        let failure = state.withLockUnchecked { state -> String? in
            // Letting go of the file closes it.
            state.file = nil
            state.converter = nil
            return state.failure
        }
        if let failure, failure != Self.diskFullReason {
            throw RecordingCaptureError.didNotFinish(failure)
        }
    }

    /// How much the file holds, and how loud the last audio was.
    var snapshot: RecordingCaptureSnapshot {
        state.withLockUnchecked { state in
            let duration = state.sampleRate > 0 ? Double(state.frames) / state.sampleRate : 0
            let levels = state.average.map { RecordingLevels(average: $0, peak: state.heldPeak) }
            return RecordingCaptureSnapshot(recordedDuration: duration, levels: levels)
        }
    }

    // MARK: Measuring

    /// Reads the levels of `mono` into `state`: its average power, and its
    /// peak, which is held for `peakHoldSeconds` unless a higher one comes.
    private func measure(_ mono: AVAudioPCMBuffer, into state: inout State) {
        guard let samples = mono.floatChannelData?[0], mono.frameLength > 0 else { return }
        let count = Int(mono.frameLength)
        var sumOfSquares: Float = 0
        var highest: Float = 0
        for index in 0..<count {
            let sample = samples[index]
            sumOfSquares += sample * sample
            highest = max(highest, abs(sample))
        }
        state.average = Self.decibels((sumOfSquares / Float(count)).squareRoot())
        let peak = Self.decibels(highest)
        state.heldPeakAge += Double(count) / mono.format.sampleRate
        if peak >= state.heldPeak || state.heldPeakAge > Self.peakHoldSeconds {
            state.heldPeak = peak
            state.heldPeakAge = 0
        }
    }

    /// `amplitude`, a sample's size from 0 to 1, in dBFS: 0 for full scale,
    /// and `silence` for none.
    static func decibels(_ amplitude: Float) -> Float {
        guard amplitude > 0 else { return silence }
        return max(silence, 20 * log10(amplitude))
    }

    // MARK: Converting

    /// `buffer` as one channel of 32-bit floating-point samples at its own
    /// sample rate, the average of its channels; nil for a buffer with no
    /// frames, or in a layout this does not read. An audio engine's input
    /// delivers floating-point samples, not interleaved; 16-bit and 32-bit
    /// integers are read too, as other sources may deliver them.
    static func mono(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        guard frames > 0, channels > 0,
              let format = AVAudioFormat(
                  commonFormat: .pcmFormatFloat32,
                  sampleRate: buffer.format.sampleRate,
                  channels: 1,
                  interleaved: false
              ),
              let mono = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength),
              let output = mono.floatChannelData?[0] else { return nil }
        mono.frameLength = buffer.frameLength
        // Where the sample of `channel` at `frame` is: an interleaved buffer
        // keeps every channel in its first pointer, frame by frame.
        let isInterleaved = buffer.format.isInterleaved
        let scale = 1 / Float(channels)
        if let source = buffer.floatChannelData {
            for frame in 0..<frames {
                var sum: Float = 0
                for channel in 0..<channels {
                    sum += isInterleaved ? source[0][frame * channels + channel] : source[channel][frame]
                }
                output[frame] = sum * scale
            }
        } else if let source = buffer.int16ChannelData {
            for frame in 0..<frames {
                var sum: Float = 0
                for channel in 0..<channels {
                    sum += Float(isInterleaved ? source[0][frame * channels + channel] : source[channel][frame])
                }
                output[frame] = sum * scale / Float(Int16.max)
            }
        } else if let source = buffer.int32ChannelData {
            for frame in 0..<frames {
                var sum: Float = 0
                for channel in 0..<channels {
                    sum += Float(isInterleaved ? source[0][frame * channels + channel] : source[channel][frame])
                }
                output[frame] = sum * scale / Float(Int32.max)
            }
        } else {
            return nil
        }
        return mono
    }

    /// `mono` at the file's sample rate: itself when it already is, and
    /// otherwise converted, by a converter kept in `state` from one buffer to
    /// the next so the audio stays continuous.
    private static func atFileRate(_ mono: AVAudioPCMBuffer, state: inout State) throws -> AVAudioPCMBuffer {
        let rate = mono.format.sampleRate
        guard rate != state.sampleRate else {
            state.converter = nil
            return mono
        }
        guard let fileFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: state.sampleRate,
            channels: 1,
            interleaved: false
        ) else {
            throw RecordingCaptureError.setupFailed("no format at the file's sample rate") // l10n: no (debug log text)
        }
        if state.converter?.inputFormat.sampleRate != rate {
            state.converter = AVAudioConverter(from: mono.format, to: fileFormat)
        }
        guard let converter = state.converter else {
            throw RecordingCaptureError.setupFailed("no converter between the sample rates") // l10n: no (debug log text)
        }
        let capacity = AVAudioFrameCount((Double(mono.frameLength) * state.sampleRate / rate).rounded(.up)) + 32
        guard let converted = AVAudioPCMBuffer(pcmFormat: fileFormat, frameCapacity: capacity) else {
            throw RecordingCaptureError.setupFailed("no buffer for the converted audio") // l10n: no (debug log text)
        }
        // The one buffer is handed over once; after it the converter is told
        // there is no more for now, and keeps what it needs for the next.
        var isHandedOver = false
        var failure: NSError?
        converter.convert(to: converted, error: &failure) { _, status in
            guard !isHandedOver else {
                status.pointee = .noDataNow
                return nil
            }
            isHandedOver = true
            status.pointee = .haveData
            return mono
        }
        if let failure { throw failure }
        return converted
    }

    // MARK: A Full Disk

    /// The reason kept for a take the writer stopped itself to spare the disk.
    private static let diskFullReason = "the disk was nearly full" // l10n: no (debug log text)

    /// Reads the free space every `buffersBetweenSpaceChecks` buffers, and
    /// ends the writing when less than `minimumFreeSpace` is left: the event
    /// to report then, and nil while there is room.
    private func diskIsFull(_ state: inout State) -> RecordingCaptureEvent? {
        state.buffersSinceSpaceCheck += 1
        guard state.buffersSinceSpaceCheck >= Self.buffersBetweenSpaceChecks, let folder = state.folder else { return nil }
        state.buffersSinceSpaceCheck = 0
        guard let free = freeSpace(folder), free < minimumFreeSpace else { return nil }
        state.failure = Self.diskFullReason
        return .diskFull
    }

    /// Whether `error`, from a write, says the disk is full.
    static func isDiskFull(_ error: Error) -> Bool {
        let failure = error as NSError
        if failure.domain == NSPOSIXErrorDomain, failure.code == Int(ENOSPC) { return true }
        if failure.domain == NSCocoaErrorDomain, failure.code == NSFileWriteOutOfSpaceError { return true }
        // The classic `dskFulErr`, which Core Audio's file writing can give for a full disk.
        return failure.domain == NSOSStatusErrorDomain && failure.code == -34
    }

    /// The free space, in bytes, of the volume holding `folder`, as the
    /// system counts it for work the person asked for; nil when it cannot be
    /// read.
    static func systemFreeSpace(_ folder: URL) -> Int64? {
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }
}

// MARK: - The Backend

/// Records through a `RecordingAudioSource`: the iPhone's backend, since iOS
/// has no `AVCaptureAudioFileOutput`, which the Mac's records through. The
/// source's buffers go into the take's file through a `RecordingTakeWriter`,
/// whose counts give the time recorded and the levels.
///
/// Pause stops the source, so the microphone is not listened to while a take
/// is paused, and the system's sign that an app is recording goes out; the
/// audio session stays the recorder's until Stop. `resume()` starts the
/// source again, as it does a source the system stopped itself (a call, or a
/// change of microphone, stops the iPhone's): on the microphone the take
/// began with when it is still there, and otherwise on whichever the system
/// gives; audio at another sample rate is converted to the file's. The
/// backend never reports a lost microphone itself: the iPhone pauses the take
/// for one and keeps it (`PhoneRecordingEventPolicy`).
///
/// An actor lets other calls in wherever it waits, and starting the source
/// takes a moment (the audio session, then the engine). A Pause or a Stop
/// that comes in that moment wins: `resume()` then stops the capture it just
/// started (`halts`), so no microphone stays open after Stop, and nothing is
/// heard under a take that counts as paused.
actor AudioEngineRecordingBackend: RecordingCaptureBackend {
    /// The free space this backend leaves on the disk: rather than fill it,
    /// it stops a recording, keeping what it wrote, once less is free. Less
    /// than the Mac's 512 MB, since a phone is often nearer full, and enough
    /// for the save that follows: an hour's take is about 350 MB as it is
    /// recorded, and about 28 MB encoded.
    static let minimumFreeDiskSpace: Int64 = 200 * 1024 * 1024

    /// Where the audio comes from.
    private let source: any RecordingAudioSource
    /// The free space this backend stops at.
    private let minimumFreeSpace: Int64
    /// Reads a folder's volume's free space.
    private let freeSpace: @Sendable (URL) -> Int64?
    /// The writer of the take under way.
    private var writer: RecordingTakeWriter?
    /// The microphone the take under way began with.
    private var deviceID: String?
    /// How many times capture was asked to stop, by `pause()` or `stop()`:
    /// a `resume()` that finds another count after it waited was overtaken.
    private var halts = 0

    /// A backend recording from `source`, which stops once the disk has less
    /// than `minimumFreeSpace` bytes free, as `freeSpace` reads it.
    init(
        source: any RecordingAudioSource,
        minimumFreeSpace: Int64 = AudioEngineRecordingBackend.minimumFreeDiskSpace,
        freeSpace: @escaping @Sendable (URL) -> Int64? = RecordingTakeWriter.systemFreeSpace
    ) {
        self.source = source
        self.minimumFreeSpace = minimumFreeSpace
        self.freeSpace = freeSpace
    }

    func start(
        deviceID: String,
        writingTo url: URL,
        events: @escaping @Sendable (RecordingCaptureEvent) -> Void
    ) async throws {
        guard writer == nil else { throw RecordingCaptureError.setupFailed("a recording is already under way") } // l10n: no (debug log text)
        let writer = RecordingTakeWriter(minimumFreeSpace: minimumFreeSpace, freeSpace: freeSpace, events: events)
        do {
            // Buffers that come before the file is open are measured only.
            let sampleRate = try await source.run(deviceID: deviceID) { writer.write($0) }
            try writer.open(url, sampleRate: sampleRate)
        } catch {
            await source.close()
            throw error
        }
        self.writer = writer
        self.deviceID = deviceID
    }

    func pause() async {
        guard let writer else { return }
        halts += 1
        writer.setPaused(true)
        await source.halt()
    }

    func resume() async throws {
        guard let writer else { return }
        let haltsBefore = halts
        if !(await source.isRunning) {
            // Paused or stopped while the source was asked: nothing starts.
            guard halts == haltsBefore else { return }
            do {
                _ = try await source.run(deviceID: deviceID) { writer.write($0) }
            } catch RecordingCaptureError.deviceUnavailable {
                // Overtaken: the pause or stop stands, and the take's
                // microphone is looked for again at the next Resume.
                guard halts == haltsBefore else { return }
                // The microphone the take began with has gone: the take
                // goes on, from now to its end, with the one the system gives.
                deviceID = nil
                _ = try await source.run(deviceID: nil) { writer.write($0) }
            }
        }
        guard halts == haltsBefore else {
            await stopCaptureStartedTooLate(for: writer)
            return
        }
        writer.setPaused(false)
    }

    /// Stops the capture a `resume()` started for `writer`'s take after a
    /// Pause or a Stop had already come: a paused take's source is halted,
    /// and an ended take's is closed, which lets the microphone go again. A
    /// new take begun meanwhile is left alone, the capture being its own.
    private func stopCaptureStartedTooLate(for writer: RecordingTakeWriter) async {
        if self.writer === writer {
            await source.halt()
        } else if self.writer == nil {
            await source.close()
        }
    }

    func stop() async throws {
        guard let writer else { return }
        halts += 1
        self.writer = nil
        deviceID = nil
        await source.close()
        try writer.finish()
    }

    func snapshot() async -> RecordingCaptureSnapshot {
        writer?.snapshot ?? RecordingCaptureSnapshot(recordedDuration: 0, levels: nil)
    }

    /// Whether a take is under way and its source delivers audio: a paused
    /// take's source is halted, and a source the system stopped, as a call
    /// or a reset of the media services stops it, no longer runs.
    var isCapturing: Bool {
        get async {
            guard writer != nil else { return false }
            return await source.isRunning
        }
    }
}
