import XCTest
@testable import TextMouth
@testable import TextMouthParsers

extension AudioPitchTap {
    /// Only the kinds of recording the tests make. Require the expected
    /// bytes as well as the name, and refuse disguised Ogg before opening
    /// an asset. Keep all file identification outside the asset reader.
    static func isTestRecording(_ url: URL) -> Bool {
        let kinds: [String: AudioContentSniffer.Kind] = [
            "wav": .wave, "m4a": .mpeg4, "m4b": .mpeg4, "mp3": .mpegLayerIII,
        ]
        guard let kind = kinds[url.pathExtension.lowercased()] else { return false }
        return AudioContentSniffer.kind(of: url) == kind && !ImportAudioConverter.isNeverDecodedInApp(url)
    }
}

/// The pitch tap (FR81), measured without a sound: a generated tone is read
/// through the tap's own audio mix by `AVAssetReaderAudioMixOutput`, as the
/// player plays it, and the processed samples are measured. Nothing is
/// played to an output device.
///
/// The iPhone's unit bundle shares this file (FU49), so it names no audio
/// framework: the tones are WAVE files written by hand (`ToneWriting`), the
/// compressed audio is the AAC the app's own recorder writes
/// (`RecordingEncoder`) and the generated MP3 and M4B samples. The read
/// is the tests' own (`AudioPitchTap.samples(readingFileAt:sampleRate:ranges:shifting:framesRead:)`, in
/// AudioPitchTapReading.swift, the one file the iPhone's no-sound check lets
/// name the reading names).
@MainActor
final class AudioPitchTapTests: XCTestCase {
    /// The tones' sample rate, at which the unit holds back 4,096 frames.
    private static let sampleRate = 44_100.0

    /// A second of silence, a second and a half of 440 Hz at half scale, and
    /// half a second of silence: 132,300 frames.
    private static let toneSignal: [ToneWriting.Tone] = [
        .silence(1), ToneWriting.Tone(seconds: 1.5, frequency: 440, amplitude: 0.5), .silence(0.5),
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
        let url = try writeToneSignal(named: "mono.wav")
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
        let stereo = try writeToneSignal(named: "stereo.wav", channels: 2)
        let compressed = try await writeCompressedToneSignal()
        for (url, channels) in [(stereo, 2), (compressed, 1)] {
            let tap = try XCTUnwrap(AudioPitchTap(pitch: 1.5))
            let samples = try await Self.readWhole(url, through: tap)

            XCTAssertEqual(samples.count, Self.toneSignalFrames, url.lastPathComponent)
            let middle = try XCTUnwrap(samples[checked: Self.toneMiddle], url.lastPathComponent)
            XCTAssertEqual(ToneMeasurement.toneFrequency(middle, sampleRate: Self.sampleRate), 660, accuracy: 6.6, url.lastPathComponent)
            XCTAssertEqual(tap.report.counts.channelCount, channels, url.lastPathComponent)
        }
    }

    /// Three seconds without a break, 440 Hz for the first quarter
    /// second, 660 in the middle and 880 in the final quarter second.
    /// Measure the codec's own padding separately from the pitch unit's
    /// delay at a join. The Mac queue test uses these same files (FU50).
    func testTheEndsOfMP3AndM4BAtAPitch() async throws {
        for sample in Self.markedRecordings {
            let url = try copyOfFormatSample(sample)
            let tap = try XCTUnwrap(AudioPitchTap(pitch: 1.5))
            let raw = try await tap.samples(readingFileAt: url, sampleRate: Self.sampleRate, shifting: false)
            let input = try XCTUnwrap(raw.first)
            let output = try await Self.readWhole(url, through: tap)
            let counts = await countsOnceRenderingEnds(of: tap)
            XCTAssertEqual(counts.sampleRate, Self.sampleRate)
            XCTAssertEqual(counts.resets, 0, "\(counts)")
            XCTAssertFalse(counts.hasFaults, "\(counts)")
            // With a mix set, iOS 27.2 gives an MP3 file its decoder's own delay too, 529 samples more than without.
            XCTAssertLessThanOrEqual(abs(output.count - input.count), 529, sample)
            XCTAssertEqual(Double(input.count) / Self.sampleRate, 3, accuracy: 0.05)

            // Check each marker clear of its edges. The shifted tone at
            // the end is deliberately measured inside the final 50 ms.
            for (span, hertz) in [(6_615..<9_261, 440.0), (44_100..<88_200, 660.0), (130_095..<132_000, 880.0)] {
                let original = try XCTUnwrap(input[checked: span], sample)
                let shifted = try XCTUnwrap(output[checked: span], sample)
                XCTAssertEqual(ToneMeasurement.toneFrequency(original, sampleRate: Self.sampleRate), hertz, accuracy: 20, sample)
                XCTAssertEqual(ToneMeasurement.toneFrequency(shifted, sampleRate: Self.sampleRate), hertz * 1.5, accuracy: 20, sample)
            }

            // Two identical items abut at the last non-quiet sample of
            // the first and the first non-quiet sample of the second.
            let plain = try quietFramesAtJoin(input)
            let pitched = try quietFramesAtJoin(output)
            let ms = 1_000 / Self.sampleRate
            print("FU50 offline \(sample) frames=\(input.count) plainJoinMs=\(Double(plain) * ms) pitchedJoinMs=\(Double(pitched) * ms) latencyFrames=\(counts.latencyFrames)")
            XCTAssertLessThanOrEqual(pitched - plain, counts.latencyFrames + 441, sample)
        }
    }

    /// A sample over one percent of full scale marks the edge of a tone.
    /// A silent recording is an error, not a zero-length gap.
    private func quietFramesAtJoin(_ samples: [Float]) throws -> Int {
        let first = try XCTUnwrap(samples.firstIndex { abs($0) > 0.01 })
        let last = try XCTUnwrap(samples.lastIndex { abs($0) > 0.01 })
        return first + samples.count - 1 - last
    }

    /// The same mono recording in the two compressed audiobook formats.
    static let markedRecordings = ["pitch/markers.mp3", "pitch/markers.m4b"]

    /// The unit shifts by the cents speech's engine shifts the same pitch by,
    /// the one mapping both share, clamped to half and twice: 1,200 cents to
    /// the octave. The mapping is written out, since the iPhone's unit tests
    /// may not name speech's engine (`AudioEngineService.pitchCents(for:)`):
    /// LegacyBookStateTests holds that engine to the same cents, and
    /// AudioPitchPlaybackTests compares the tap with it on the Mac.
    func testTheUnitShiftsBySpeechsCents() throws {
        for pitch in [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 0.25, 3.0] {
            let tap = try XCTUnwrap(AudioPitchTap(pitch: pitch))
            XCTAssertEqual(tap.pitchInCents, 1_200 * log2(min(max(pitch, 0.5), 2)), accuracy: 0.01, "at \(pitch)")
        }
        let tap = try XCTUnwrap(AudioPitchTap(pitch: 1))
        tap.setPitch(2)
        XCTAssertEqual(tap.pitchInCents, 1_200, accuracy: 0.01)
        tap.setPitch(0.5)
        XCTAssertEqual(tap.pitchInCents, -1_200, accuracy: 0.01)
    }

    /// A pitch changed while the unit renders takes effect within the
    /// rendering: the tone is twice its pitch before the change and half
    /// after it. The reader renders ahead of what was read, once a third of
    /// a second (Q78), so the tone goes on long after the change, and its
    /// last second is measured.
    func testAPitchChangedWhileTheUnitRendersTakesEffect() async throws {
        let url = try writeToneSignal([.silence(1), ToneWriting.Tone(seconds: 5, frequency: 440, amplitude: 0.5)], named: "mono.wav")
        let tap = try XCTUnwrap(AudioPitchTap(pitch: 2))
        // 1.75 seconds in, early in the tone.
        var changed = false
        let samples = try await Self.readWhole(url, through: tap) { framesRead in
            if !changed, framesRead >= 77_175 {
                changed = true
                tap.setPitch(0.5)
            }
        }

        XCTAssertTrue(changed)
        let before = try XCTUnwrap(samples[checked: 50_000..<70_000])
        let after = try XCTUnwrap(samples[checked: 220_500..<260_000])
        XCTAssertEqual(ToneMeasurement.toneFrequency(before, sampleRate: Self.sampleRate), 880, accuracy: 8.8)
        XCTAssertEqual(ToneMeasurement.toneFrequency(after, sampleRate: Self.sampleRate), 220, accuracy: 2.2)
    }

    // MARK: - The Rendering

    /// One read renders every frame once, in one prepare and its unprepare:
    /// the unit pulls each call's audio exactly once, no fetch or render
    /// fails, the item's time runs on with no jump, and the report names
    /// the format, the call size, and the unit's latency.
    func testTheUnitRendersEveryFrameOnceAndTheReportSaysSo() async throws {
        let url = try writeToneSignal(named: "mono.wav")
        let tap = try XCTUnwrap(AudioPitchTap(pitch: 1.5))
        _ = try await Self.readWhole(url, through: tap)
        let counts = await countsOnceRenderingEnds(of: tap)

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
        XCTAssertEqual(tap.delay, 4_096 / Self.sampleRate, accuracy: 1e-9)
        XCTAssertFalse(counts.isFinalized, "the test still holds the tap")
    }

    /// A jump in the item's time empties the unit: what it held from before
    /// the jump is not heard after it, the jump is counted where it landed,
    /// and the audio after it is shifted as before. A seek jumps, and so does
    /// the short step back of a pause. The 30 ms a change of speed leaves out
    /// are no jump, and what the unit held is heard (FU47). The reader moves
    /// by reading two time ranges, as a player seeks.
    func testAJumpInTheItemsTimeEmptiesTheUnit() async throws {
        let url = try writeToneSignal(named: "mono.wav")
        for (start, isJump) in [(88_200, true), (61_740, true), (71_883, false)] {
            let tap = try XCTUnwrap(AudioPitchTap(pitch: 1.5))
            // 0 to 1.6 seconds, the tone playing at its end, then from 2.0,
            // 1.4, or 1.63 to 3.0.
            let pieces = try await Self.read(url, through: tap, ranges: [0..<70_560, start..<Self.toneSignalFrames])
            // The resets and the jump are the process callback's counts, which
            // only the read's unprepare publishes.
            let counts = await countsOnceRenderingEnds(of: tap)

            XCTAssertEqual(pieces.map(\.count), [70_560, Self.toneSignalFrames - start])
            XCTAssertEqual(counts.resets, isJump ? 1 : 0, "\(counts)")
            XCTAssertEqual(counts.latestJumpTarget ?? 0, isJump ? Double(start) / Self.sampleRate : 0, accuracy: 0.001, "\(counts)")
            let afterMove = try XCTUnwrap(pieces[checked: 1])
            // The unit's latency after a jump is quiet: the tone it held from
            // before the jump is gone. Then the tone after it is heard.
            let held = ToneMeasurement.peak(afterMove.prefix(4_000))
            XCTAssertTrue(isJump ? held < 0.05 : held > 0.4, "a peak of \(held) after a move to frame \(start)")
            XCTAssertGreaterThan(ToneMeasurement.peak(try XCTUnwrap(afterMove[checked: 4_200..<8_000])), 0.4)
            let toneAfterMove = try XCTUnwrap(afterMove[checked: 4_410..<17_640])
            XCTAssertEqual(ToneMeasurement.toneFrequency(toneAfterMove, sampleRate: Self.sampleRate), 660, accuracy: 6.6)
        }
    }

    /// The tap tells a jump in the item's time from audio that follows on,
    /// call by call, by the steps a live player was seen to make on December
    /// 29, 2026 (`AudioPitchTapStretch`). A time that is not a number, as a
    /// play's first call has, is no jump and leaves the next call uncompared
    /// (FU51), and a call that covers no time is passed over.
    func testTheTapTellsAJumpInTheItemsTimeFromAudioThatFollowsOn() {
        let call = AudioPitchTapStretch(start: 2, end: 2.093)
        // In seconds from the call's end: audio that follows on, a pause, two
        // changes of speed, an offline read at speed 2; then a pause that
        // steps back to the place heard, and seeks back and forward.
        let steps = [(0.0, false), (0.024, false), (-0.009, false), (0.03, false), (-0.047, false),
                     (-0.279, true), (-0.311, true), (0.66, true), (Double.nan, false)]
        for (step, isJump) in steps {
            let next = AudioPitchTapStretch(start: call.end + step, end: call.end + step + 0.093)
            XCTAssertEqual(call.jumps(to: next), isJump, "a step of \(step) s")
            XCTAssertFalse(next.isEmpty, "a step of \(step) s")
        }
        XCTAssertFalse(AudioPitchTapStretch().jumps(to: call), "nothing came before the first call")
        XCTAssertFalse(AudioPitchTapStretch(start: 2, end: .nan).jumps(to: AudioPitchTapStretch(start: 3, end: 4)))
        XCTAssertTrue(AudioPitchTapStretch(start: 2.4, end: 2.4).isEmpty)
    }

    /// A 30 ms break at triple speed spans 90 ms of the recording. The
    /// faster call can be on either side when the listener changes speed.
    /// A real seek still clears the unit, even at the highest speed.
    func testTheTapMeasuresAForwardGapAtTheSpeedOfTheAudio() {
        for speed in [2.0, 3, 4] {
            for (before, after) in [(speed, speed), (speed, 1), (1, speed)] {
                let previous = AudioPitchTapStretch(start: 0, end: 0.02 * before, listeningTime: 0.02)
                for (gap, jumps) in [(0.03, false), (0.06, true)] {
                    let start = previous.end + gap * speed
                    let next = AudioPitchTapStretch(start: start, end: start + 0.02 * after, listeningTime: 0.02)
                    XCTAssertEqual(previous.jumps(to: next), jumps, "\(before) to \(after), gap \(gap)")
                }
            }
        }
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

    /// At every pitch and speed a click comes out of the tap as much later
    /// than without one as the tap says it holds audio back (`delay`), which
    /// the service takes off the player's clock (FU47), within the 10 ms a
    /// place may be off. The last click ends 20 ms before the file does, and
    /// comes out whole. Each read is compared with one that has no tap, as the
    /// player's own change of speed moves a click by up to 40 ms.
    func testEachClickComesOutTheTapsDelayLaterAtEverySpeed() async throws {
        let click = ToneWriting.Tone(seconds: 0.02, frequency: 1_000, amplitude: 0.5)
        // Clicks at 0.25 s and every half second after it, and one at 2.96 s of 3.
        let signal: [ToneWriting.Tone] = [.silence(0.25), click] + (1...4).flatMap { _ in [.silence(0.48), click] } + [.silence(0.69), click, .silence(0.02)]
        let clicks = [0.25, 0.75, 1.25, 1.75, 2.25, 2.96].map { $0 + click.seconds / 2 }
        let url = try writeToneSignal(signal, named: "clicks.wav")
        let silence = try writeToneSignal([.silence(1)], named: "silence.wav")
        for speed in [0.5, 1, 2] {
            /// Each click's middle, with the tap's delay taken off, and its
            /// energy, as a tap at `pitch` gives them or, at nil, without one.
            func heard(at pitch: Double?) async throws -> [(middle: Double, energy: Double)] {
                let tap = try XCTUnwrap(AudioPitchTap(pitch: pitch ?? 1))
                let samples = try await tap.samples(
                    readingFileAt: url, at: speed, followedBy: silence, sampleRate: Self.sampleRate, shifting: pitch != nil
                )
                return clicks.map { place in
                    let found = ToneMeasurement.middle(
                        of: samples, near: place / speed + tap.delay, within: 0.1, sampleRate: Self.sampleRate
                    )
                    return (found.middle - tap.delay, found.energy)
                }
            }
            let plain = try await heard(at: nil)
            // Slowed down, a click is two copies of itself, which a shift can
            // set against each other.
            let leastEnergy = speed < 1 ? 0.2 : 0.6
            // Returning the slider to 1 leaves the unit in the mix at
            // zero cents. That unit must still delay the sound as much.
            for pitch in [0.5, 0.8, 1.0, 1.25, 2] {
                for (index, (before, after)) in zip(plain, try await heard(at: pitch)).enumerated() {
                    let place = "click \(index) at pitch \(pitch), speed \(speed)"
                    XCTAssertGreaterThan(before.energy, 0, place)
                    XCTAssertGreaterThan(after.energy, before.energy * leastEnergy, "\(place) is missing or cut")
                    XCTAssertEqual(after.middle, before.middle, accuracy: 0.01, place)
                }
            }
        }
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

    /// The tests' reader opens only the kinds of file the tests write, so an
    /// Ogg file never reaches Apple's reader, whose Vorbis decoder once hung
    /// a player (B06). An allowed extension with no matching audio bytes
    /// also fails here, before the asset reader is created.
    func testTheReaderOpensOnlyTheKindsOfFileTheTestsWrite() async throws {
        // Exercise the byte check alone, so even a regression cannot
        // take a mislabeled Ogg file to Apple's reader.
        let disguised = try makeSandboxDirectory("PitchKinds").appendingPathComponent("book.mp3")
        try Data("OggS".utf8).write(to: disguised)
        XCTAssertFalse(AudioPitchTap.isTestRecording(disguised))
        let tap = try XCTUnwrap(AudioPitchTap(pitch: 1))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AudioPitchTapTests-none")
        for name in ["book.ogg", "book.OGA", "book.opus", "book.mp3", "book.m4b", "book"] {
            do {
                _ = try await Self.read(folder.appendingPathComponent(name), through: tap)
                XCTFail("\(name) was read")
            } catch AudioPitchTap.OfflineReadFailure.notATestFile(let refused) {
                XCTAssertEqual(refused, name)
            }
        }
    }

    // MARK: - Helpers

    /// Writes `signal` as a WAVE file of float linear PCM named `name`, in
    /// `channels` channels, in a folder of the test's own, removed after the
    /// test.
    private func writeToneSignal(_ signal: [ToneWriting.Tone] = AudioPitchTapTests.toneSignal, named name: String, channels: Int = 1) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("AudioPitchTapTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: folder)
        }
        let url = folder.appendingPathComponent(name)
        try ToneWriting.writeWAVE(signal, to: url, sampleRate: Self.sampleRate, channels: channels)
        return url
    }

    /// `toneSignal` as compressed audio: written in mono, then encoded as the
    /// app's own recorder encodes a take, as AAC in an MPEG-4 audio file at
    /// its bit rate for speech (`RecordingEncoder`), beside the take.
    private func writeCompressedToneSignal() async throws -> URL {
        let take = try writeToneSignal(named: "take.wav")
        let compressed = take.deletingLastPathComponent().appendingPathComponent("mono.m4a")
        try await RecordingEncoder.encode(take: take, to: compressed, title: "Pitch tap test tone")
        return compressed
    }

    /// What `tap` counted once the rendering of a read has ended. The
    /// unprepare that ends it publishes what the process callback counted
    /// (the frames, the resets, the jumps); the Mac unprepares before a read
    /// returns, but the iPhone unprepared only after a read of the whole
    /// file had returned (train 1210-0720: prepares 1, unprepares 0). So
    /// this waits, within a limit, for every prepare's unprepare, as
    /// AudioPitchPlaybackTests waits after a stop, and fails the calling
    /// test if the rendering never ends.
    private func countsOnceRenderingEnds(
        of tap: AudioPitchTap,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async -> AudioPitchTapCounts {
        let report = tap.report
        let ended = await eventually(timeout: 10) { report.counts.renderingHasEnded }
        let counts = report.counts
        XCTAssertTrue(ended, "the read's rendering never ended, or never began: \(counts)", file: file, line: line)
        return counts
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
    /// through `tap`'s audio mix: the whole file, or each of `ranges`, in
    /// frames, in turn, as a player seeking from one to the next, a piece
    /// for each. `framesRead` hears the count of the piece's frames read so
    /// far as they arrive. The tests' reader does it
    /// (AudioPitchTapReading.swift).
    private static func read(
        _ url: URL,
        through tap: AudioPitchTap,
        ranges: [Range<Int>] = [],
        framesRead: ((Int) -> Void)? = nil
    ) async throws -> [[Float]] {
        try await tap.samples(readingFileAt: url, sampleRate: sampleRate, ranges: ranges, framesRead: framesRead)
    }
}

// MARK: - The End of a Rendering

extension AudioPitchTapCounts {
    /// Whether the rendering a read or a play began has ended, so these
    /// counts are final: every prepare has had its unprepare, which
    /// publishes what the process callback counted. Read from one snapshot
    /// of the counts. AudioPitchTapTests (on the Mac and the iPhone) and
    /// AudioPitchPlaybackTests (on the Mac) wait on it.
    var renderingHasEnded: Bool {
        prepares > 0 && unprepares == prepares
    }
}
