import AudioToolbox
import AVFoundation
import MediaToolbox
import os
import TextMouthBase

// MARK: - A Pitch Tap for One Item

/// Shifts the pitch of one player item's audio and keeps its speed (FR81):
/// an audio processing tap in the item's audio mix, after the player's own
/// effects, that runs Apple's time-pitch unit (AUNewTimePitch, the unit
/// `AVAudioUnitTimePitch` wraps and speech's engine shifts its pitch with)
/// at rate 1. The player itself, its speed, its seeking, and its queue of
/// items, stay as they are.
///
/// The tap is made on the main thread, its unit at the pitch asked for.
/// `setPitch(_:)` changes the pitch at any time, and the unit takes it on its
/// next slice of audio: a parameter is the one thing an audio unit lets
/// another thread change while it renders. AVFoundation calls the tap's
/// callbacks on threads of its own:
/// - prepare and unprepare, as the item starts and stops being rendered, set
///   the unit up for the format the audio comes in, allocate every buffer the
///   rendering needs, and free them again;
/// - process, on the real-time audio thread, fetches the item's audio and
///   renders the unit over it, and does nothing else: no allocation, no lock,
///   no Swift object, and no actor (`processPitchTap`).
///
/// The unit holds back 4,096 frames, its latency (93 ms at 44.1 kHz,
/// measured December 9, 2026), which the tap does not make up: a tap can
/// fetch no more of its source in one call than the most frames a call asks
/// for, 4,096 again, and making the latency up would need that many beyond
/// the call's own. So the shifted audio is heard 93 ms after the player's
/// clock, starts 93 ms late after a start or a seek, and the last 93 ms of a
/// file stay in the unit: 93 ms of listening, which at speed 2 is 186 ms of
/// the recording, as the unit renders the audio at the speed it plays. A
/// jump in the item's time, a seek or a resume from elsewhere, empties the
/// unit, so nothing from before the jump is heard after it.
///
/// The tap's report (`report`) counts what its callbacks did, published from
/// prepare, unprepare, and finalize, the callbacks off the real-time thread.
final class AudioPitchTap {
    /// The tap, which the item's audio mix holds. Its storage holds the unit
    /// and the rendering's state until its finalize frees them, which cannot
    /// come while this object holds the tap.
    private let tap: MTAudioProcessingTap
    /// The time-pitch unit, valid for as long as `tap` is held.
    private let unit: AudioComponentInstance
    /// What the tap has done, as its callbacks last published it.
    let report: AudioPitchTapReport

    /// A tap shifting audio by `pitch`, a multiple of its own pitch from 0.5
    /// to 2, or nil when the system offers no time-pitch unit.
    init?(pitch: Double) {
        let report = AudioPitchTapReport()
        // The report reaches the init callback as its client data, which
        // keeps it for the tap's life; the tap copies the callbacks.
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passUnretained(report).toOpaque(),
            init: initPitchTap,
            finalize: finalizePitchTap,
            prepare: preparePitchTap,
            unprepare: unpreparePitchTap,
            process: processPitchTap
        )
        var created: MTAudioProcessingTap?
        // After the player's own effects, its change of speed among them.
        // Before them, AVFoundation calls the tap only at the pace the audio
        // is heard and holds the player's clock until enough has gone
        // through: measured on December 10, 2026, on a Mac, the clock first
        // moved 1.5 seconds after a play of an 8 kHz file, and 0.7 at
        // 44.1 kHz, against 0.5 with no tap, and stood about as long again
        // after each seek, move on to the next file, change of speed, and
        // pitch set while playing. After them it first moved after 0.4
        // seconds, and ran on through all of those. The unit then shifts the
        // audio at the speed it plays, one frame for each frame the tap
        // returns; the player's own time-pitch algorithm keeps the pitch at
        // any speed, so the unit's shift is the only one.
        let status = withExtendedLifetime(report) {
            MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &created)
        }
        guard status == noErr, let created else { return nil }
        let state = MTAudioProcessingTapGetStorage(created).assumingMemoryBound(to: AudioPitchTapState.self)
        // With no unit there is nothing to shift with. The tap is let go,
        // and its finalize frees the state its init made.
        guard let unit = state.pointee.unit else { return nil }
        self.tap = created
        self.unit = unit
        self.report = report
        setPitch(pitch)
    }

    /// Shifts the audio by `pitch`, a multiple of its own pitch from 0.5 to
    /// 2, in the cents speech's engine shifts the same pitch by
    /// (`AudioEngineService.pitchCents(for:)`). It may be called while the
    /// unit renders; the unit takes it on its next slice of audio.
    func setPitch(_ pitch: Double) {
        let cents = AudioUnitParameterValue(AudioEngineService.pitchCents(for: pitch))
        AudioUnitSetParameter(unit, kNewTimePitchParam_Pitch, kAudioUnitScope_Global, 0, cents, 0)
    }

    /// The pitch the unit shifts by now, in cents: for tests.
    var pitchInCents: Double {
        var cents: AudioUnitParameterValue = 0
        AudioUnitGetParameter(unit, kNewTimePitchParam_Pitch, kAudioUnitScope_Global, 0, &cents)
        return Double(cents)
    }

    /// An audio mix holding this tap for `track`, the item's audio track:
    /// a mix's parameters reach only the track whose ID they carry, so a mix
    /// naming no track, or another, leaves the audio as it is (measured).
    /// The same mix shifts what a player plays and what an
    /// `AVAssetReaderAudioMixOutput` reads.
    func audioMix(for track: AVAssetTrack) -> AVAudioMix {
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        return mix
    }
}

#if DEBUG
// MARK: - Reading Through the Tap Without a Sound

extension AudioPitchTap {
    /// Why `samples(readingFileAt:sampleRate:ranges:framesRead:)` read
    /// nothing, or stopped before the end.
    enum OfflineReadFailure: Error {
        /// The file is of a kind the app never decodes itself
        /// (`ImportAudioConverter.isNeverDecodedInApp`), Ogg first.
        case neverDecodedInApp
        /// The file holds no audio track.
        case noAudioTrack
        /// The reader stopped with this status and named no error.
        case stopped(AVAssetReader.Status)
    }

    /// The first channel of the audio file at `url` as this tap shifts it:
    /// read through the tap's audio mix by an `AVAssetReaderAudioMixOutput`,
    /// as a player plays it, and decoded into memory as 32-bit floats at
    /// `sampleRate`. Nothing is played, and no output device is opened.
    ///
    /// With no `ranges` the whole file is read, in one piece. With ranges,
    /// in frames at `sampleRate`, each is read in turn, as a player seeks
    /// from one to the next, a piece for each. `framesRead` hears the count
    /// of the piece's frames read so far as they arrive, on the main actor,
    /// so it may change the pitch while the unit renders.
    ///
    /// Debug builds alone hold it, for `AudioPitchTapTests`. The iPhone's
    /// unit tests may name no audio framework (the no-sound check of
    /// `Scripts/agents/tests/test_run_ios_ui_tests.py`), so the read the Mac
    /// and the iPhone share is here, in the app, where both bundles reach it.
    @MainActor
    func samples(
        readingFileAt url: URL,
        sampleRate: Double,
        ranges: [Range<Int>] = [],
        framesRead: ((Int) -> Void)? = nil
    ) async throws -> [[Float]] {
        guard !ImportAudioConverter.isNeverDecodedInApp(url) else { throw OfflineReadFailure.neverDecodedInApp }
        let asset = AVURLAsset(url: url) // lint-ok: refused first by isNeverDecodedInApp
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw OfflineReadFailure.noAudioTrack
        }
        let reader = try AVAssetReader(asset: asset) // lint-ok: refused first by isNeverDecodedInApp
        let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
        ])
        output.audioMix = audioMix(for: track)
        // Each range in the reader's time: its frames over the sample rate.
        let timeScale = CMTimeScale(sampleRate)
        let timeRanges = ranges.map { frames in
            CMTimeRange(
                start: CMTime(value: CMTimeValue(frames.lowerBound), timescale: timeScale),
                duration: CMTime(value: CMTimeValue(frames.count), timescale: timeScale)
            )
        }
        if let first = timeRanges.first {
            output.supportsRandomAccess = true
            reader.timeRange = first
        }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? OfflineReadFailure.stopped(reader.status) }

        var pieces: [[Float]] = []
        for range in timeRanges.dropFirst() {
            pieces.append(try Self.readPiece(of: output, framesRead: framesRead))
            output.reset(forReadingTimeRanges: [NSValue(timeRange: range)])
        }
        pieces.append(try Self.readPiece(of: output, framesRead: framesRead))
        if !timeRanges.isEmpty {
            // A reader reading by random access finishes once told that no
            // range follows.
            output.markConfigurationAsFinal()
            while output.copyNextSampleBuffer() != nil {}
        }
        guard reader.status == .completed else { throw reader.error ?? OfflineReadFailure.stopped(reader.status) }
        return pieces
    }

    /// The samples `output` gives until it has no more for the range it
    /// reads, telling `framesRead` the count so far after each buffer.
    private static func readPiece(of output: AVAssetReaderAudioMixOutput, framesRead: ((Int) -> Void)?) throws -> [Float] {
        var samples: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            let status = chunk.withUnsafeMutableBytes { bytes -> OSStatus in
                // An empty block copies nothing.
                guard let destination = bytes.baseAddress else { return noErr }
                return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: destination)
            }
            guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
            samples += chunk
            framesRead?(samples.count)
        }
        return samples
    }
}
#endif

// MARK: - The Report

/// What one pitch tap's callbacks have done (FR81), for tests, and for the
/// log when a fault was met (`hasFaults`). Each count is the tap's whole
/// life's, as published last.
struct AudioPitchTapCounts: Equatable, Sendable {
    /// How many times AVFoundation prepared the tap for rendering.
    var prepares = 0
    /// How many times it ended a rendering: always one per prepare, in the end.
    var unprepares = 0
    /// Prepares the unit could not be set up for, after which the audio
    /// passed through unchanged; each is logged.
    var bypassedPrepares = 0
    /// The sample rate and channels of the audio the tap was last prepared
    /// for, and the most frames one call may ask for.
    var sampleRate = 0.0
    var channelCount = 0
    var maxFrames = 0
    /// The frames the unit holds back, as it reported them when last prepared.
    var latencyFrames = 0
    /// Process calls the unit rendered, and the frames of the item's audio
    /// they took.
    var renderedCalls = 0
    var renderedFrames = 0
    /// Process calls that passed the audio through unchanged, unprepared.
    var passedThroughCalls = 0
    /// Jumps in the item's time, each of which emptied the unit.
    var resets = 0
    /// Where the latest jump landed, in seconds of the item's time.
    var latestJumpTarget: Double?
    /// The furthest point of the item's time the audio rendered reached, in
    /// seconds.
    var furthestTime = 0.0
    /// Fetches of the item's audio that failed, renders that failed (whose
    /// audio passed through unchanged), pulls of the unit wanting more audio
    /// than its call fetched (made up with silence), and calls whose fetched
    /// audio the unit did not pull whole. Each stays 0: at rate 1 the unit
    /// pulls each call's frames exactly once.
    var failedFetches = 0
    var failedRenders = 0
    var shortPulls = 0
    var unpulledFetches = 0
    /// Whether the tap was finalized: no callback comes after.
    var isFinalized = false
}

extension AudioPitchTapCounts: CustomStringConvertible {
    /// Every count on one line, for a test's failure.
    var description: String {
        let jump = latestJumpTarget.map { String(format: "%.3f", $0) } ?? "none" // l10n: no (debug log text)
        return "prepares \(prepares), unprepares \(unprepares), bypassed \(bypassedPrepares); \(sampleRate) Hz, \(channelCount) channels, \(maxFrames) frames at most, latency \(latencyFrames); rendered \(renderedCalls) calls, \(renderedFrames) frames, passed through \(passedThroughCalls); resets \(resets), latest to \(jump), furthest \(String(format: "%.3f", furthestTime)) s; \(faults); finalized \(isFinalized)" // l10n: no (debug log text)
    }

    /// Whether a fault was counted: a fetch or a render that failed, or a
    /// pull of the unit unlike its call's audio. Each is a bug in the tap or
    /// the unit, which the listener met as a moment of silence or of the
    /// audio at its own pitch, so the tap's finalize logs them.
    var hasFaults: Bool {
        failedFetches + failedRenders + shortPulls + unpulledFetches > 0
    }

    /// The four fault counts on one line, for the description and the log.
    var faults: String {
        "failed fetches \(failedFetches), failed renders \(failedRenders), short pulls \(shortPulls), unpulled \(unpulledFetches)" // l10n: no (debug log text)
    }
}

/// The counts a pitch tap publishes from its callbacks off the real-time
/// thread, prepare, unprepare, and finalize, read from any thread.
final class AudioPitchTapReport: Sendable {
    /// The counts as published last, guarded by their lock.
    private let published = OSAllocatedUnfairLock(initialState: AudioPitchTapCounts())

    /// The counts as published last.
    var counts: AudioPitchTapCounts {
        published.withLock { $0 }
    }

    /// Publishes `counts`, replacing those published before.
    fileprivate func publish(_ counts: AudioPitchTapCounts) {
        published.withLock { $0 = counts }
    }
}

// MARK: - The State the Callbacks Share

/// What a pitch tap's callbacks share: the tap's storage, made by its init
/// and freed by its finalize. It holds no Swift object, only values and raw
/// memory, so the real-time thread that reads and writes it touches no
/// reference count.
///
/// Prepare and unprepare change the rendering's part of it, and the process
/// callback, which AVFoundation calls only between them
/// (MTAudioProcessingTap.h), reads that part and keeps the rest; so no two
/// threads ever use it at once, and it needs no lock.
private struct AudioPitchTapState {
    /// The time-pitch unit, made by the init and disposed of by the
    /// finalize; nil when it could not be made.
    var unit: AudioComponentInstance?
    /// The report the counts are published to, retained until the finalize.
    var report: Unmanaged<AudioPitchTapReport>?
    /// What the tap has done, published to `report` off the real-time thread.
    var counts = AudioPitchTapCounts()

    // MARK: The Rendering, Between a Prepare and Its Unprepare

    /// Whether the unit is initialized: from a prepare that set it up until
    /// the unprepare that ends the rendering.
    var isUnitInitialized = false
    /// Whether the process callback renders the unit: the unit is set up and
    /// every buffer is allocated.
    var isPrepared = false
    /// The most frames one process call may ask for, as prepare was told.
    var maxFrames = 0
    /// The audio's channels, one buffer each, as the format is
    /// non-interleaved.
    var channelCount = 0
    /// The audio fetched for the call being processed: `maxFrames` samples
    /// for each channel, one channel after another.
    var input: UnsafeMutablePointer<Float>?
    /// A buffer list naming `input`'s channels, which the fetch fills.
    var inputList: UnsafeMutablePointer<AudioBufferList>?
    /// The unit's output for the call, which the call returns, laid out as
    /// `input` is. It stays valid until the next call, as a tap's own buffers
    /// must.
    var output: UnsafeMutablePointer<Float>?
    /// The frames of `input` the call fetched (silence past the item's end),
    /// and how many of them the unit has pulled so far.
    var fetchedFrames = 0
    var pulledFrames = 0
    /// The unit's clock: the frames it has rendered since the prepare.
    var sampleTime: Float64 = 0
    /// The item's time as the fetches since the prepare follow it, to tell a
    /// jump from audio that follows on.
    var timeline = AudioPitchTapTimeline()
}

// MARK: - Following the Item's Time

/// The item's time as a pitch tap follows it from one process call to the
/// next, to tell a jump, which empties the unit, from audio that follows on
/// (FR81). It holds plain values only, since the real-time thread keeps it
/// in the tap's state.
struct AudioPitchTapTimeline {
    /// A gap or overlap in the item's time no larger than this is audio that
    /// follows on: the times a tap is handed may be rounded to their
    /// timescale. A seek, or a resume from the place being heard rather than
    /// the one fetched, moves further.
    static let jumpTolerance = 0.005

    /// What one call told of the item's time.
    struct Step {
        /// Where the call's audio starts, in seconds of the item's time, when
        /// it jumped there from where the audio before it ended; nil when it
        /// follows on, or when no end before it is known.
        var jumpTarget: Double?
        /// The furthest point of the item's time the call is known to reach.
        var reached: Double
    }

    /// Where the audio fetched last ended, in seconds of the item's time; nil
    /// before the first fetch, and after a call whose end is not known.
    private(set) var expectedStart: Double?

    /// Notes a call that covers `duration` seconds of the item's time from
    /// `start`, each nil when the call's time range gave no number for it,
    /// and returns what the call told, or nil when it told nothing to act on.
    /// Plain seconds keep its tests, which the iPhone's unit tests may share,
    /// free of any audio framework (`noteTimeRange` reads them from the
    /// call's time range).
    /// - A start that is not a number tells nothing, and the next call is not
    ///   compared with it.
    /// - A call that covers none of the item's time is passed over, and the
    ///   call after it is compared with the one before it. After the player's
    ///   effects the tap sees the item's time move at the player's rate, so a
    ///   call made as the player pauses, seeks, or stops covers none of it,
    ///   and starts a call ahead of the audio. Taken for a jump, it emptied
    ///   the unit for nothing, and the stop's last call named a jump to where
    ///   the player stopped (measured December 10, 2026: in a harness run, a
    ///   seek made three such calls and a stop one).
    /// - A duration that is not a number gives no end, so the call's start is
    ///   compared, and the next call is not. The call's frames are no measure
    ///   of its duration: after the player's effects they are the audio as
    ///   heard, which covers the item's time at the player's speed (FU51).
    mutating func note(start: Double?, duration: Double?) -> Step? {
        guard let start else {
            expectedStart = nil
            return nil
        }
        if let duration, duration <= 0 {
            return nil
        }
        var jumpTarget: Double?
        if let expected = expectedStart, abs(start - expected) > Self.jumpTolerance {
            jumpTarget = start
        }
        var end: Double?
        if let duration {
            end = start + duration
        }
        expectedStart = end
        return Step(jumpTarget: jumpTarget, reached: end ?? start)
    }
}

// MARK: - The Callbacks

/// The tap's init, called by `MTAudioProcessingTapCreate` on the creating
/// thread: makes the state, with the unit and the report, as the tap's
/// storage.
private func initPitchTap(
    _ tap: MTAudioProcessingTap,
    _ clientInfo: UnsafeMutableRawPointer?,
    _ storageOut: UnsafeMutablePointer<UnsafeMutableRawPointer?>
) {
    let state = UnsafeMutablePointer<AudioPitchTapState>.allocate(capacity: 1)
    state.initialize(to: AudioPitchTapState(
        unit: makeTimePitchUnit(),
        report: clientInfo.map { Unmanaged<AudioPitchTapReport>.fromOpaque($0).retain() }
    ))
    storageOut.pointee = UnsafeMutableRawPointer(state)
}

/// The tap's finalize, called once when the last reference to it goes:
/// ends any rendering, disposes of the unit, logs any fault the rendering
/// met, publishes the counts a last time, and frees the state.
private func finalizePitchTap(_ tap: MTAudioProcessingTap) {
    let state = MTAudioProcessingTapGetStorage(tap).assumingMemoryBound(to: AudioPitchTapState.self)
    endRendering(state)
    if let unit = state.pointee.unit {
        AudioComponentInstanceDispose(unit)
    }
    // The real-time thread only counts a fault; here, off it, the log
    // learns of them, once in the tap's life.
    let counts = state.pointee.counts
    if counts.hasFaults {
        DiagnosticLog.event(.playback, "AUDIO_PITCH_FAULTS: \(counts.faults); rendered \(counts.renderedCalls) calls")
    }
    state.pointee.counts.isFinalized = true
    publishCounts(state)
    state.pointee.report?.release()
    state.deinitialize(count: 1)
    state.deallocate()
}

/// The tap's prepare, called before its item is rendered: sets the unit up
/// for `format`, the audio's format, and allocates the buffers for calls of
/// up to `maxFrames` frames. Audio the unit cannot be set up for passes
/// through unchanged, and the failure is logged.
private func preparePitchTap(
    _ tap: MTAudioProcessingTap,
    _ maxFrames: CMItemCount,
    _ format: UnsafePointer<AudioStreamBasicDescription>
) {
    let state = MTAudioProcessingTapGetStorage(tap).assumingMemoryBound(to: AudioPitchTapState.self)
    // A prepare should follow an unprepare; should one not, this one starts
    // afresh rather than leaking the buffers before it.
    endRendering(state)
    state.pointee.counts.prepares += 1
    if let problem = startRendering(state, maxFrames: Int(maxFrames), format: format.pointee) {
        state.pointee.counts.bypassedPrepares += 1
        DiagnosticLog.event(.playback, "AUDIO_PITCH_BYPASSED: the audio plays at its own pitch: \(problem)")
    }
    publishCounts(state)
}

/// The tap's unprepare, called when its item stops being rendered: ends
/// the rendering and publishes the counts.
private func unpreparePitchTap(_ tap: MTAudioProcessingTap) {
    let state = MTAudioProcessingTapGetStorage(tap).assumingMemoryBound(to: AudioPitchTapState.self)
    endRendering(state)
    state.pointee.counts.unprepares += 1
    publishCounts(state)
}

/// The tap's process callback, on the real-time audio thread: fetches
/// `frameCount` frames of the item's audio, empties the unit at a jump in
/// the item's time, renders the unit over the audio into the tap's own
/// buffers, and returns those in `bufferList`, with as many frames as were
/// fetched and the fetch's flags. Unprepared, it passes the audio through.
///
/// It allocates nothing, takes no lock, and touches no Swift object: the
/// state is raw memory, and every buffer was allocated by the prepare.
private func processPitchTap(
    _ tap: MTAudioProcessingTap,
    _ frameCount: CMItemCount,
    _ flags: MTAudioProcessingTapFlags,
    _ bufferList: UnsafeMutablePointer<AudioBufferList>,
    _ framesOut: UnsafeMutablePointer<CMItemCount>,
    _ flagsOut: UnsafeMutablePointer<MTAudioProcessingTapFlags>
) {
    let state = MTAudioProcessingTapGetStorage(tap).assumingMemoryBound(to: AudioPitchTapState.self)
    let frames = Int(frameCount)
    let channels = state.pointee.channelCount
    guard state.pointee.isPrepared,
          let unit = state.pointee.unit,
          let input = state.pointee.input,
          let inputList = state.pointee.inputList,
          let output = state.pointee.output,
          frames > 0,
          frames <= state.pointee.maxFrames,
          Int(bufferList.pointee.mNumberBuffers) == channels
    else {
        // Unprepared, or asked for audio unlike what the tap was prepared
        // for: the source's own buffers are returned, unchanged. The list's
        // pointers are cleared first, so the fetch hands its own buffers
        // rather than copying into any left in the list.
        state.pointee.counts.passedThroughCalls += 1
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        for index in 0..<buffers.count {
            buffers[index].mData = nil
        }
        if MTAudioProcessingTapGetSourceAudio(tap, frameCount, bufferList, flagsOut, nil, framesOut) != noErr {
            framesOut.pointee = 0
        }
        return
    }
    let maxFrames = state.pointee.maxFrames
    let byteCount = UInt32(frames * MemoryLayout<Float>.size)

    // The item's audio for this call, copied into the tap's own buffers,
    // with silence after it should the item end within the call.
    let inputBuffers = UnsafeMutableAudioBufferListPointer(inputList)
    for channel in 0..<channels {
        inputBuffers[channel].mData = UnsafeMutableRawPointer(input + channel * maxFrames)
        inputBuffers[channel].mDataByteSize = byteCount
    }
    var sourceFlags: MTAudioProcessingTapFlags = 0
    var timeRange = CMTimeRange()
    var fetched: CMItemCount = 0
    guard MTAudioProcessingTapGetSourceAudio(tap, frameCount, inputList, &sourceFlags, &timeRange, &fetched) == noErr else {
        state.pointee.counts.failedFetches += 1
        framesOut.pointee = 0
        flagsOut.pointee = sourceFlags
        return
    }
    let fetchedFrames = min(max(Int(fetched), 0), frames)
    if fetchedFrames < frames {
        for channel in 0..<channels {
            (input + channel * maxFrames + fetchedFrames).update(repeating: 0, count: frames - fetchedFrames)
        }
    }
    state.pointee.fetchedFrames = frames
    state.pointee.pulledFrames = 0

    // A jump in the item's time: what the unit holds belongs before it.
    noteTimeRange(timeRange, of: state, unit: unit)

    // The unit renders over the fetched audio, pulling it through
    // `supplyFetchedAudio`, into the tap's output buffers.
    let outputBuffers = UnsafeMutableAudioBufferListPointer(bufferList)
    for channel in 0..<channels {
        outputBuffers[channel].mData = UnsafeMutableRawPointer(output + channel * maxFrames)
        outputBuffers[channel].mDataByteSize = byteCount
    }
    var timeStamp = AudioTimeStamp()
    timeStamp.mFlags = .sampleTimeValid
    timeStamp.mSampleTime = state.pointee.sampleTime
    var actionFlags = AudioUnitRenderActionFlags()
    let renderStatus = AudioUnitRender(unit, &actionFlags, &timeStamp, 0, UInt32(frames), bufferList)
    state.pointee.sampleTime += Float64(frames)
    if state.pointee.pulledFrames < frames {
        state.pointee.counts.unpulledFetches += 1
    }
    if renderStatus != noErr {
        // The listener keeps hearing the book: the fetched audio, unchanged.
        state.pointee.counts.failedRenders += 1
        for channel in 0..<channels {
            outputBuffers[channel].mData = UnsafeMutableRawPointer(input + channel * maxFrames)
            outputBuffers[channel].mDataByteSize = byteCount
        }
    }
    state.pointee.counts.renderedCalls += 1
    state.pointee.counts.renderedFrames += fetchedFrames
    framesOut.pointee = CMItemCount(fetchedFrames)
    flagsOut.pointee = sourceFlags
}

/// The unit's input, on the real-time thread inside the tap's render: the
/// audio the process callback fetched, from where the unit's last pull in
/// the call ended. At rate 1 the unit pulls each call's frames exactly once;
/// a pull wanting more is made up with silence and counted.
private func supplyFetchedAudio(
    _ refCon: UnsafeMutableRawPointer,
    _ actionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
    _ timeStamp: UnsafePointer<AudioTimeStamp>,
    _ bus: UInt32,
    _ frameCount: UInt32,
    _ ioData: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
    let state = refCon.assumingMemoryBound(to: AudioPitchTapState.self)
    guard let ioData, let input = state.pointee.input else { return kAudioUnitErr_NoConnection }
    let frames = Int(frameCount)
    let maxFrames = state.pointee.maxFrames
    let offset = state.pointee.pulledFrames
    let supplied = min(max(state.pointee.fetchedFrames - offset, 0), frames)
    if supplied < frames {
        state.pointee.counts.shortPulls += 1
    }
    let buffers = UnsafeMutableAudioBufferListPointer(ioData)
    for channel in 0..<min(buffers.count, state.pointee.channelCount) {
        // The unit hands its own buffers, as it allocates them by default.
        guard let destination = buffers[channel].mData?.assumingMemoryBound(to: Float.self) else {
            return kAudio_ParamError
        }
        destination.update(from: input + channel * maxFrames + offset, count: supplied)
        if supplied < frames {
            (destination + supplied).update(repeating: 0, count: frames - supplied)
        }
        buffers[channel].mDataByteSize = UInt32(frames * MemoryLayout<Float>.size)
    }
    state.pointee.pulledFrames = offset + supplied
    return noErr
}

// MARK: - The Rendering's Parts

/// The time-pitch unit at rate 1, its pitch left for the tap to set, or nil
/// when the system offers none.
private func makeTimePitchUnit() -> AudioComponentInstance? {
    var description = AudioComponentDescription(
        componentType: kAudioUnitType_FormatConverter,
        componentSubType: kAudioUnitSubType_NewTimePitch,
        componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0,
        componentFlagsMask: 0
    )
    guard let component = AudioComponentFindNext(nil, &description) else { return nil }
    var instance: AudioComponentInstance?
    guard AudioComponentInstanceNew(component, &instance) == noErr, let unit = instance else { return nil }
    // The player keeps the speed; the unit only shifts the pitch.
    AudioUnitSetParameter(unit, kNewTimePitchParam_Rate, kAudioUnitScope_Global, 0, 1, 0)
    return unit
}

/// Sets the unit up for `format`, the audio a prepare announced, in calls of
/// up to `maxFrames` frames, and allocates the rendering's buffers; or says
/// why it could not, leaving nothing to free. The unit takes the
/// non-interleaved 32-bit floats AVFoundation hands a tap (measured on the
/// Mac); any other format is left alone.
private func startRendering(
    _ state: UnsafeMutablePointer<AudioPitchTapState>,
    maxFrames: Int,
    format: AudioStreamBasicDescription
) -> String? {
    guard let unit = state.pointee.unit else { return "no time-pitch unit" } // l10n: no (debug log text)
    let isFloat = format.mFormatFlags & kAudioFormatFlagIsFloat != 0
    let isNonInterleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
    guard format.mFormatID == kAudioFormatLinearPCM, isFloat, isNonInterleaved, format.mBitsPerChannel == 32,
          format.mChannelsPerFrame > 0, format.mSampleRate > 0, maxFrames > 0
    else {
        return "a format the unit does not take (flags \(format.mFormatFlags), \(format.mBitsPerChannel) bits, \(format.mChannelsPerFrame) channels, \(maxFrames) frames)" // l10n: no (debug log text)
    }
    /// Sets the unit's `property` in `scope` to `value`, or says that
    /// setting `name` failed.
    func set<Value: BitwiseCopyable>(_ property: AudioUnitPropertyID, in scope: AudioUnitScope, to value: Value, naming name: String) -> String? {
        var value = value
        let status = AudioUnitSetProperty(unit, property, scope, 0, &value, UInt32(MemoryLayout<Value>.size))
        return status == noErr ? nil : "setting \(name) failed with status \(status)" // l10n: no (debug log text)
    }
    // The unit pulls its input from `supplyFetchedAudio`, handed the state.
    let callback = AURenderCallbackStruct(inputProc: supplyFetchedAudio, inputProcRefCon: UnsafeMutableRawPointer(state))
    // Each step runs only when every one before it succeeded.
    if let problem = set(kAudioUnitProperty_StreamFormat, in: kAudioUnitScope_Input, to: format, naming: "the input format") // l10n: no (debug log text)
        ?? set(kAudioUnitProperty_StreamFormat, in: kAudioUnitScope_Output, to: format, naming: "the output format") // l10n: no (debug log text)
        ?? set(kAudioUnitProperty_MaximumFramesPerSlice, in: kAudioUnitScope_Global, to: UInt32(maxFrames), naming: "the frames per slice") // l10n: no (debug log text)
        ?? set(kAudioUnitProperty_SetRenderCallback, in: kAudioUnitScope_Input, to: callback, naming: "the input callback") { // l10n: no (debug log text)
        return problem
    }
    let initialized = AudioUnitInitialize(unit)
    guard initialized == noErr else {
        return "initializing the unit failed with status \(initialized)" // l10n: no (debug log text)
    }
    state.pointee.isUnitInitialized = true

    let channels = Int(format.mChannelsPerFrame)
    let input = UnsafeMutablePointer<Float>.allocate(capacity: channels * maxFrames)
    input.initialize(repeating: 0, count: channels * maxFrames)
    let output = UnsafeMutablePointer<Float>.allocate(capacity: channels * maxFrames)
    output.initialize(repeating: 0, count: channels * maxFrames)
    let inputList = AudioBufferList.allocate(maximumBuffers: channels)
    for channel in 0..<channels {
        inputList[channel] = AudioBuffer(
            mNumberChannels: 1,
            mDataByteSize: UInt32(maxFrames * MemoryLayout<Float>.size),
            mData: UnsafeMutableRawPointer(input + channel * maxFrames)
        )
    }
    state.pointee.input = input
    state.pointee.output = output
    state.pointee.inputList = inputList.unsafeMutablePointer
    state.pointee.maxFrames = maxFrames
    state.pointee.channelCount = channels
    state.pointee.sampleTime = 0
    state.pointee.timeline = AudioPitchTapTimeline()
    state.pointee.isPrepared = true

    var latency: Float64 = 0
    var latencySize = UInt32(MemoryLayout<Float64>.size)
    AudioUnitGetProperty(unit, kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0, &latency, &latencySize)
    state.pointee.counts.sampleRate = format.mSampleRate
    state.pointee.counts.channelCount = channels
    state.pointee.counts.maxFrames = maxFrames
    state.pointee.counts.latencyFrames = Int((latency * format.mSampleRate).rounded())
    return nil
}

/// Ends the rendering a prepare started, if any: uninitializes the unit and
/// frees the buffers. Called off the real-time thread, by unprepare,
/// finalize, and a prepare.
private func endRendering(_ state: UnsafeMutablePointer<AudioPitchTapState>) {
    state.pointee.isPrepared = false
    if state.pointee.isUnitInitialized, let unit = state.pointee.unit {
        AudioUnitUninitialize(unit)
    }
    state.pointee.isUnitInitialized = false
    state.pointee.input?.deallocate()
    state.pointee.input = nil
    state.pointee.output?.deallocate()
    state.pointee.output = nil
    // `AudioBufferList.allocate` allocates with malloc, so it is freed with free.
    free(state.pointee.inputList)
    state.pointee.inputList = nil
}

/// Notes the item's time a fetch's `timeRange` covers
/// (`AudioPitchTapTimeline.note(start:duration:)`): at a jump from where the
/// last fetch ended, the unit is emptied, and the jump counted. Called on the
/// real-time thread, before the unit renders the fetch.
private func noteTimeRange(
    _ timeRange: CMTimeRange,
    of state: UnsafeMutablePointer<AudioPitchTapState>,
    unit: AudioComponentInstance
) {
    let start = timeRange.start.isNumeric ? timeRange.start.seconds : nil
    let duration = timeRange.duration.isNumeric ? timeRange.duration.seconds : nil
    guard let step = state.pointee.timeline.note(start: start, duration: duration) else { return }
    if let target = step.jumpTarget {
        AudioUnitReset(unit, kAudioUnitScope_Global, 0)
        state.pointee.counts.resets += 1
        state.pointee.counts.latestJumpTarget = target
    }
    state.pointee.counts.furthestTime = max(state.pointee.counts.furthestTime, step.reached)
}

/// Publishes the counts to the report. Called off the real-time thread.
private func publishCounts(_ state: UnsafeMutablePointer<AudioPitchTapState>) {
    state.pointee.report?.takeUnretainedValue().publish(state.pointee.counts)
}
