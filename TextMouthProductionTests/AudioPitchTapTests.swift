import AVFoundation
import XCTest
@testable import TextMouth

/// The pitch tap (FR81), measured without a sound: a generated tone is read
/// through the tap's own audio mix by `AVAssetReaderAudioMixOutput`, as the
/// player plays it, and the processed samples are measured. Nothing is
/// played to an output device.
@MainActor
final class AudioPitchTapTests: XCTestCase {
    /// The tones' sample rate, at which the unit holds back 4,096 frames.
    private static let sampleRate = 44_100.0

    /// A second of silence, a second and a half of 440 Hz at half scale, and
    /// half a second of silence: 132,300 frames.
    private static let toneSignal: [AudioTestFixtures.Tone] = [
        .silence(1), AudioTestFixtures.Tone(seconds: 1.5, frequency: 440, amplitude: 0.5), .silence(0.5),
    ]

    /// The frames `toneSignal` lasts.
    private static let toneSignalFrames = 132_300

    /// The middle of the tone, 1.5 to 2.0 seconds in: clear of its edges and
    /// of the unit's latency.
    private static let toneMiddle = 66_150..<88_200

    // MARK: - The Pitch

    /// Each pitch moves a 440 Hz tone to 440 times its multiple, and the
    /// audio keeps its length, frame for frame: the unit runs at rate 1.
    func testEachPitchShiftsAToneByItsMultipleAndKeepsItsLength() async throws {
        let url = try writeToneSignal(named: "mono.caf")
        for (pitch, hertz) in [(2.0, 880.0), (0.5, 220.0), (1.5, 660.0), (1.25, 550.0), (1.0, 440.0)] {
            let tap = try XCTUnwrap(AudioPitchTap(pitch: pitch))
            let samples = try await Self.readWhole(url, through: tap)

            XCTAssertEqual(samples.count, Self.toneSignalFrames, "at \(pitch)")
            let middle = try XCTUnwrap(samples[checked: Self.toneMiddle], "at \(pitch)")
            XCTAssertEqual(ToneMeasurement.toneFrequency(middle, sampleRate: Self.sampleRate), hertz, accuracy: hertz * 0.01, "at \(pitch)")
        }
    }

    /// Stereo audio and compressed audio, the shapes most audiobooks have,
    /// are shifted as mono linear PCM is: each channel has a buffer of its
    /// own, and AAC is decoded before the tap.
    func testStereoAndCompressedAudioShiftAlike() async throws {
        let stereo = try writeToneSignal(named: "stereo.caf", channels: 2)
        let compressed = try writeToneSignal(
            named: "mono.m4a",
            encoding: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVEncoderBitRateKey: 96_000]
        )
        for (url, channels) in [(stereo, 2), (compressed, 1)] {
            let tap = try XCTUnwrap(AudioPitchTap(pitch: 1.5))
            let samples = try await Self.readWhole(url, through: tap)

            XCTAssertEqual(samples.count, Self.toneSignalFrames, url.lastPathComponent)
            let middle = try XCTUnwrap(samples[checked: Self.toneMiddle], url.lastPathComponent)
            XCTAssertEqual(ToneMeasurement.toneFrequency(middle, sampleRate: Self.sampleRate), 660, accuracy: 6.6, url.lastPathComponent)
            XCTAssertEqual(tap.report.counts.channelCount, channels, url.lastPathComponent)
        }
    }

    /// The unit shifts by the cents speech's engine shifts the same pitch by,
    /// the one mapping both share, clamped to half and twice.
    func testTheUnitShiftsBySpeechsCents() throws {
        for pitch in [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 0.25, 3.0] {
            let tap = try XCTUnwrap(AudioPitchTap(pitch: pitch))
            XCTAssertEqual(tap.pitchInCents, AudioEngineService.pitchCents(for: pitch), accuracy: 0.01, "at \(pitch)")
        }
        let tap = try XCTUnwrap(AudioPitchTap(pitch: 1))
        tap.setPitch(2)
        XCTAssertEqual(tap.pitchInCents, 1_200, accuracy: 0.01)
        tap.setPitch(0.5)
        XCTAssertEqual(tap.pitchInCents, -1_200, accuracy: 0.01)
    }

    /// A pitch changed while the unit renders takes effect within the
    /// rendering: the tone is twice its pitch before the change and half
    /// after it.
    func testAPitchChangedWhileTheUnitRendersTakesEffect() async throws {
        let url = try writeToneSignal(named: "mono.caf")
        let tap = try XCTUnwrap(AudioPitchTap(pitch: 2))
        // 1.75 seconds in, the middle of the tone.
        var changed = false
        let samples = try await Self.readWhole(url, through: tap) { framesRead in
            if !changed, framesRead >= 77_175 {
                changed = true
                tap.setPitch(0.5)
            }
        }

        XCTAssertTrue(changed)
        let before = try XCTUnwrap(samples[checked: 50_000..<70_000])
        let after = try XCTUnwrap(samples[checked: 90_000..<108_000])
        XCTAssertEqual(ToneMeasurement.toneFrequency(before, sampleRate: Self.sampleRate), 880, accuracy: 8.8)
        XCTAssertEqual(ToneMeasurement.toneFrequency(after, sampleRate: Self.sampleRate), 220, accuracy: 2.2)
    }

    // MARK: - The Rendering

    /// One read renders every frame once, in one prepare and its unprepare:
    /// the unit pulls each call's audio exactly once, no fetch or render
    /// fails, the item's time runs on with no jump, and the report names
    /// the format, the call size, and the unit's latency.
    func testTheUnitRendersEveryFrameOnceAndTheReportSaysSo() async throws {
        let url = try writeToneSignal(named: "mono.caf")
        let tap = try XCTUnwrap(AudioPitchTap(pitch: 1.5))
        _ = try await Self.readWhole(url, through: tap)
        let counts = tap.report.counts

        XCTAssertEqual([counts.prepares, counts.unprepares, counts.bypassedPrepares], [1, 1, 0], "\(counts)")
        XCTAssertEqual(counts.renderedFrames, Self.toneSignalFrames, "\(counts)")
        XCTAssertGreaterThan(counts.renderedCalls, 0, "\(counts)")
        XCTAssertEqual(counts.passedThroughCalls, 0, "\(counts)")
        XCTAssertEqual(counts.resets, 0, "\(counts)")
        XCTAssertNil(counts.latestJumpTarget, "\(counts)")
        XCTAssertEqual(counts.furthestTime, 3, accuracy: 0.001, "\(counts)")
        XCTAssertEqual(
            [counts.failedFetches, counts.failedRenders, counts.shortPulls, counts.unpulledFetches],
            [0, 0, 0, 0],
            "\(counts)"
        )
        XCTAssertEqual(counts.sampleRate, Self.sampleRate, "\(counts)")
        XCTAssertEqual(counts.channelCount, 1, "\(counts)")
        XCTAssertGreaterThan(counts.maxFrames, 0, "\(counts)")
        XCTAssertEqual(counts.latencyFrames, 4_096, "\(counts)")
        XCTAssertFalse(counts.isFinalized, "the test still holds the tap")
    }

    /// A jump in the item's time, as a seek makes, empties the unit: what it
    /// held from before the jump is not heard after it, the jump is counted
    /// where it landed, and the audio after it is shifted as before. The
    /// reader jumps by reading two time ranges, as a player seeks.
    func testAJumpInTheItemsTimeEmptiesTheUnit() async throws {
        let url = try writeToneSignal(named: "mono.caf")
        let tap = try XCTUnwrap(AudioPitchTap(pitch: 1.5))
        // 0 to 1.6 seconds, the tone playing at its end, then 2.0 to 3.0.
        let pieces = try await Self.read(url, through: tap, ranges: [
            CMTimeRange(start: .zero, duration: CMTime(value: 70_560, timescale: 44_100)),
            CMTimeRange(start: CMTime(value: 88_200, timescale: 44_100), duration: CMTime(value: 44_100, timescale: 44_100)),
        ])
        let counts = tap.report.counts

        XCTAssertEqual(pieces.map(\.count), [70_560, 44_100])
        XCTAssertEqual(counts.resets, 1, "\(counts)")
        XCTAssertEqual(try XCTUnwrap(counts.latestJumpTarget, "\(counts)"), 2, accuracy: 0.001)
        let afterJump = try XCTUnwrap(pieces[checked: 1])
        // The unit's latency after the jump is quiet: the tone it held from
        // before the jump is gone. Then the tone after the jump is heard.
        XCTAssertLessThan(AudioTestFixtures.peak(afterJump.prefix(4_000)), 0.05)
        XCTAssertGreaterThan(AudioTestFixtures.peak(try XCTUnwrap(afterJump[checked: 4_200..<8_000])), 0.4)
        let toneAfterJump = try XCTUnwrap(afterJump[checked: 4_410..<17_640])
        XCTAssertEqual(ToneMeasurement.toneFrequency(toneAfterJump, sampleRate: Self.sampleRate), 660, accuracy: 6.6)
    }

    /// A tap let go of is finalized: its unit and state are freed, and its
    /// report says so last.
    func testATapLetGoOfIsFinalized() throws {
        var tap: AudioPitchTap? = try XCTUnwrap(AudioPitchTap(pitch: 1.5))
        let report = try XCTUnwrap(tap?.report)
        XCTAssertFalse(report.counts.isFinalized)

        tap = nil

        XCTAssertNil(tap)
        XCTAssertTrue(report.counts.isFinalized)
        XCTAssertEqual(report.counts.prepares, 0, "never rendered")
    }

    /// The tap tells a jump in the item's time from audio that follows on,
    /// call by call (`AudioPitchTapTimeline`): a start over 5 ms from where
    /// the call before ended is a jump; a call that covers none of the item's
    /// time is passed over; and a call whose start or duration is not a
    /// number leaves the next call uncompared. At speed 2, after the player's
    /// effects, a call of 1,024 frames covers 2,048 frames of the item's time,
    /// so a call whose duration is not a number, once taken to end where its
    /// frames did, was taken to end 23 ms short of the call after it, a jump
    /// that emptied the unit for nothing (FU51).
    func testTheTapTellsAJumpInTheItemsTimeFromAudioThatFollowsOn() throws {
        /// Notes a call from `start` frames into the item's time at 44.1 kHz,
        /// covering `frames` of it, or with a duration that is not a number
        /// when `frames` is nil, and asserts that it jumped to `target`
        /// seconds, or followed on when `target` is nil, and reached
        /// `reached` seconds.
        func assertCall(
            at start: Double,
            covering frames: Double?,
            jumpsTo target: Double?,
            reaches reached: Double,
            on timeline: inout AudioPitchTapTimeline,
            line: UInt = #line
        ) throws {
            let note = timeline.note(start: start / 44_100, duration: frames.map { $0 / 44_100 })
            let step = try XCTUnwrap(note, "the call told nothing", line: line)
            XCTAssertEqual(step.jumpTarget == nil, target == nil, "jumped to \(String(describing: step.jumpTarget))", line: line)
            XCTAssertEqual(step.jumpTarget ?? 0, target ?? 0, accuracy: 1e-9, line: line)
            XCTAssertEqual(step.reached, reached / 44_100, accuracy: 1e-9, line: line)
        }
        var timeline = AudioPitchTapTimeline()

        try assertCall(at: 0, covering: 1_024, jumpsTo: nil, reaches: 1_024, on: &timeline)
        try assertCall(at: 1_024, covering: 1_024, jumpsTo: nil, reaches: 2_048, on: &timeline)
        // A seek to 1 second.
        try assertCall(at: 44_100, covering: 1_024, jumpsTo: 1, reaches: 45_124, on: &timeline)
        // A pause's call covers none of the item's time and starts ahead of
        // the audio: it is passed over, and the call after it follows on.
        XCTAssertNil(timeline.note(start: 46_148 / 44_100, duration: 0))
        try assertCall(at: 45_124, covering: 1_024, jumpsTo: nil, reaches: 46_148, on: &timeline)
        // At speed 2: a call of 1,024 frames with no duration, then the call
        // that follows on, 2,048 frames of the item's time later.
        try assertCall(at: 46_148, covering: nil, jumpsTo: nil, reaches: 46_148, on: &timeline)
        XCTAssertNil(timeline.expectedStart, "a call with no duration gave the next call an end to meet")
        try assertCall(at: 48_196, covering: 2_048, jumpsTo: nil, reaches: 50_244, on: &timeline)
        // A start that is not a number tells nothing, and the call after it
        // is compared with nothing.
        XCTAssertNil(timeline.note(start: nil, duration: nil))
        try assertCall(at: 88_200, covering: 1_024, jumpsTo: nil, reaches: 89_224, on: &timeline)
    }

    /// A tap's counts hold a fault for the log, which its finalize writes
    /// (AUDIO_PITCH_FAULTS), when any one of the four fault counts is above
    /// 0, and none after a clean rendering, whatever else it counted; the
    /// line names each of the four. No unit can be made to fail here, so
    /// the finalize's line itself is left to a listener's log.
    func testAnyOneFaultCountIsAFaultForTheLog() {
        let clean = AudioPitchTapCounts(prepares: 1, unprepares: 1, renderedCalls: 40, renderedFrames: 40_960, resets: 2)
        XCTAssertFalse(clean.hasFaults, "\(clean)")
        let faultCounts: [WritableKeyPath<AudioPitchTapCounts, Int>] = [
            \.failedFetches, \.failedRenders, \.shortPulls, \.unpulledFetches,
        ]
        for fault in faultCounts {
            var counts = clean
            counts[keyPath: fault] = 1
            XCTAssertTrue(counts.hasFaults, "\(counts)")
        }

        var counts = clean
        counts.failedRenders = 2
        counts.shortPulls = 1
        XCTAssertEqual(counts.faults, "failed fetches 0, failed renders 2, short pulls 1, unpulled 0")
    }

    // MARK: - Helpers

    /// Writes `toneSignal` to a file named `name` in a folder of the test's
    /// own, removed after the test, in `channels` channels, stored as
    /// `encoding` describes or as float linear PCM.
    private func writeToneSignal(named name: String, channels: Int = 1, encoding: [String: Any]? = nil) throws -> URL {
        let folder = try AudioTestFixtures.makeTemporaryDirectory()
        addTeardownBlock {
            try? FileManager.default.removeItem(at: folder)
        }
        let url = folder.appendingPathComponent(name)
        try AudioTestFixtures.writeTones(
            Self.toneSignal,
            to: url,
            sampleRate: Self.sampleRate,
            channels: channels,
            encoding: encoding
        )
        return url
    }

    /// The first channel of the whole audio file at `url`, read through
    /// `tap`'s audio mix, as `read(_:through:ranges:framesRead:)` reads it.
    private static func readWhole(
        _ url: URL,
        through tap: AudioPitchTap,
        framesRead: ((Int) -> Void)? = nil
    ) async throws -> [Float] {
        try await read(url, through: tap, framesRead: framesRead).first ?? []
    }

    /// The first channel of the audio file at `url`, read at `sampleRate`
    /// through `tap`'s audio mix: the whole file, or each of `ranges` in
    /// turn, as a player seeking from one to the next, a piece for each.
    /// `framesRead` hears the count of the piece's frames read so far as
    /// they arrive.
    private static func read(
        _ url: URL,
        through tap: AudioPitchTap,
        ranges: [CMTimeRange] = [],
        framesRead: ((Int) -> Void)? = nil
    ) async throws -> [[Float]] {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.first, "no audio track")
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
        ])
        output.audioMix = tap.audioMix(for: track)
        if let first = ranges.first {
            output.supportsRandomAccess = true
            reader.timeRange = first
        }
        reader.add(output)
        XCTAssertTrue(reader.startReading(), "\(String(describing: reader.error))")

        var pieces: [[Float]] = []
        for (index, range) in ranges.enumerated() where index > 0 {
            pieces.append(try readPiece(of: output, framesRead: framesRead))
            output.reset(forReadingTimeRanges: [NSValue(timeRange: range)])
        }
        pieces.append(try readPiece(of: output, framesRead: framesRead))
        if !ranges.isEmpty {
            // A reader reading by random access finishes once told that no
            // range follows.
            output.markConfigurationAsFinal()
            while output.copyNextSampleBuffer() != nil {}
        }
        XCTAssertEqual(reader.status, .completed, "\(String(describing: reader.error))")
        return pieces
    }

    /// The samples `output` gives until it has no more for the range it reads.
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
            XCTAssertEqual(status, noErr)
            samples += chunk
            framesRead?(samples.count)
        }
        return samples
    }
}
