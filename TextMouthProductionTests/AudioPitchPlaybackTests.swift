import AVFoundation
import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The pitch tap in the player (FR81), with silent files and, on GitHub
/// alone, a muted queue of generated tones (FU50). An item made
/// at a pitch gets a tap in its audio mix, on its audio track, and the tap
/// renders while the player plays on across a queue change, a seek, a pause
/// and a resume, and a change of speed. A tap's report, published as each
/// rendering ends, says what it did; the pitch itself is measured offline
/// (`AudioPitchTapTests`).
///
/// They run on GitHub's runner too. Its failures in train 1209-0514, like the
/// development Mac's in make check on December 10, 2026, were the app's
/// (B62): a stop left each tap in its item's mix, so its rendering never
/// ended and its counts, published as it ends, read "rendered 0 calls"; a
/// tap before the player's effects held the player's clock; and a tap that
/// joined its item's mix once the player ran could go uncalled.
@MainActor
final class AudioPitchPlaybackTests: XCTestCase {
    // MARK: - The Tap in Each Item

    /// A file loaded at a pitch plays through a tap of its own, in a mix
    /// naming its audio track, which renders the file as it plays.
    func testAFileLoadedAtAPitchPlaysThroughATapOnItsAudioTrack() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        playback.setPitch(1.5)
        XCTAssertTrue(playback.load(url: try silentFile(named: "01.wav", lasting: 3)))
        let tap = try XCTUnwrap(playback._playerItemForTesting.flatMap(playback._pitchTapForTesting(of:)))
        try assertMixNamesItsAudioTrack(playback)

        XCTAssertTrue(playback.play())
        spinMainRunLoop(for: 1.5)

        // The clock moves as soon as with no tap: a tap before the player's
        // effects held it at 0 for about 1.5 seconds of this 8 kHz file.
        XCTAssertGreaterThan(try playerClock(of: playback), 0.5, "the player's clock barely moved in 1.5 seconds of play")
        let counts = finishedCounts(of: tap, stopping: playback)
        XCTAssertGreaterThan(counts.renderedFrames, 0, "\(counts)")
        XCTAssertGreaterThan(counts.furthestTime, 0.5, "\(counts)")
        assertNothingFailed(counts)
    }

    /// At the normal pitch an item is made with no tap and no mix, and plays
    /// exactly as it did before audiobooks had a pitch.
    func testAFileLoadedAtTheNormalPitchHasNoTapAndNoMix() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        playback.setPitch(1.5)
        playback.setPitch(1)
        XCTAssertEqual(playback.pitch, 1)

        XCTAssertTrue(playback.load(url: try silentFile(named: "02.wav", lasting: 1)))
        spinMainRunLoop(for: 0.3)

        let item = try XCTUnwrap(playback._playerItemForTesting)
        XCTAssertNil(playback._pitchTapForTesting(of: item))
        XCTAssertNil(item.audioMix)
    }

    /// A file started at pitch 1 still rolls on by itself. A speed key
    /// and a pause neither seek nor report a new place between ticks,
    /// and an ordinary clip still uses its observer to stop.
    func testTheNormalPitchKeepsThePlayersClockAndAutomaticAdvance() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        let url = try silentFile(named: "plain.wav", lasting: 6)
        XCTAssertTrue(playback.load(url: url))
        playback.setFileAfterCurrent(try silentFile(named: "following.wav", lasting: 2))
        let player = try XCTUnwrap(playback._playerForTesting)
        XCTAssertTrue(playback.play())
        XCTAssertTrue(eventually { playback.currentTime > 0.3 })
        XCTAssertEqual(player.actionAtItemEnd, .advance)
        let targets = seekTargets(of: playback) {
            playback.setSpeed(2)
            XCTAssertEqual(player.rate, 2)
            playback.pause()
        }
        XCTAssertEqual(targets, [])
        playback.setFileAfterCurrent(nil)
        XCTAssertEqual(player.actionAtItemEnd, .pause)

        let chain = try XCTUnwrap(AudioClipChain(clips: [.init(url: url, start: 1, end: 4)]))
        XCTAssertTrue(playback.loadClip(0, of: chain))
        let item = try XCTUnwrap(playback._playerItemForTesting)
        XCTAssertFalse(item.forwardPlaybackEndTime.isNumeric)
        playback.setPitch(1.5)
        XCTAssertEqual(item.forwardPlaybackEndTime.seconds, 4, accuracy: 0.001)
        playback.setPitch(1)
        XCTAssertEqual(item.forwardPlaybackEndTime.seconds, 4, accuracy: 0.001)
    }

    /// The guard against a second end during manual advance must not
    /// swallow the ordinary stale-notice report at pitch 1. Post and
    /// replace the item before the main queue can act on its notice.
    func testReplacingAnUntappedItemStillReportsItsEarlierEnd() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        let old = try silentFile(named: "old.wav", lasting: 2)
        let next = try silentFile(named: "new.wav", lasting: 2)
        XCTAssertTrue(playback.load(url: old))
        let item = try XCTUnwrap(playback._playerItemForTesting)
        var outcomes: [AudioEndNoticeOutcome] = []
        playback._reportHandledForTesting = {
            if case .endOfFile(let outcome) = $0 { outcomes.append(outcome) }
        }
        NotificationCenter.default.post(name: .AVPlayerItemDidPlayToEndTime, object: item)
        XCTAssertTrue(playback.load(url: next))
        XCTAssertTrue(eventually { !outcomes.isEmpty })
        XCTAssertEqual(outcomes, [.postedDuringEarlierPlay])
        XCTAssertEqual(playback.loadedURL, next.standardizedFileURL)
    }

    /// The file queued behind the loaded one has a tap of its own, and once
    /// the player rolls on into it, that tap renders it; the first file's tap
    /// rendered it to its end, and on until the last of it had come out of
    /// the unit (FU47).
    func testTheFollowingFileRendersThroughItsOwnTapOnceTheQueueMovesOn() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        playback.setPitch(0.75)
        XCTAssertTrue(playback.load(url: try silentFile(named: "03.wav", lasting: 1)))
        XCTAssertTrue(playback.play())
        playback.setFileAfterCurrent(try silentFile(named: "04.wav", lasting: 3))
        let player = try XCTUnwrap(playback._playerForTesting as? AVQueuePlayer)
        // A file named before the first file's length is known waits for it (B67).
        XCTAssertTrue(eventually { playback.duration > 0 }, "The first file's length was never learned")
        let items = player.items()
        XCTAssertEqual(items.count, 2)
        let firstTap = try XCTUnwrap(items.first.flatMap(playback._pitchTapForTesting(of:)))
        let followingItem = try XCTUnwrap(items.last)
        let followingTap = try XCTUnwrap(playback._pitchTapForTesting(of: followingItem))
        XCTAssertFalse(firstTap === followingTap)

        XCTAssertTrue(eventually { player.currentItem === followingItem }, "the queue never moved on")
        spinMainRunLoop(for: 1)

        let first = finishedCounts(of: firstTap, stopping: playback)
        let following = finishedCounts(of: followingTap, stopping: playback)
        XCTAssertGreaterThan(first.furthestTime, 1 + firstTap.delay, "the first file's tap rendered it to its end: \(first)")
        XCTAssertGreaterThan(following.renderedFrames, 0, "\(following)")
        XCTAssertGreaterThan(following.furthestTime, 0.5, "\(following)")
        assertNothingFailed(first)
        assertNothingFailed(following)
    }

    /// A play asked for before the loaded file's tap has joined its item's
    /// mix waits for it, and the tap renders the file from its first moment:
    /// a mix that joined once the player ran left the tap out of the file's
    /// start, or out of all of it (`runAtPlaybackSpeed()`). Here the tap
    /// joins half a second after the file's track loads, as a slow machine
    /// makes it join late.
    func testAPlayWaitsForTheTapToJoinItsItemsMix() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        playback._pitchMixDelayForTesting = .milliseconds(500)
        playback.setPitch(1.5)
        XCTAssertTrue(playback.load(url: try silentFile(named: "15.wav", lasting: 3)))
        let item = try XCTUnwrap(playback._playerItemForTesting)
        let tap = try XCTUnwrap(playback._pitchTapForTesting(of: item))
        let player = try XCTUnwrap(playback._playerForTesting)

        // The main actor has not yet let the tap join: the play is held.
        XCTAssertTrue(playback.play())
        XCTAssertTrue(playback.isPlaying)
        XCTAssertEqual(player.rate, 0, "the player ran before the tap joined its item's mix")
        XCTAssertTrue(eventually { item.audioMix != nil }, "the tap never joined the item's mix")
        XCTAssertEqual(player.rate, 1, "the player did not run as the tap joined its item's mix")
        spinMainRunLoop(for: 1.5)

        let counts = finishedCounts(of: tap, stopping: playback)
        XCTAssertGreaterThan(counts.furthestTime, 0.5, "\(counts)")
        // The tap took all of the file the player rendered, from its start:
        // a moment it missed would leave its frames short of that time. The
        // frames may come out ahead, never short, at speed 1: a call made
        // as the player starts or stops covers none of the item's time
        // (0.11 seconds of frames ahead on GitHub's runner, December 10).
        XCTAssertGreaterThanOrEqual(Double(counts.renderedFrames) / counts.sampleRate, counts.furthestTime - 0.05, "\(counts)")
        assertNothingFailed(counts)
    }

    #if DEBUG
    // MARK: - Measuring a Change of File and Speed (FU50)

    /// Only the quiet samples between tones count towards an internal
    /// break, even when they cross a callback boundary. A longer break
    /// before the speed change must not hide the one at the change.
    func testTheToneCounterSeparatesPaddingFromABreakBetweenBuffers() throws {
        var counts = AudioPitchTapCounts()
        counts.sampleRate = 1_000
        counts.inputTones = .init()
        counts.outputTones = .init()
        /// Each frame takes a millisecond of listening, at either speed.
        func feed(_ chunk: [Float], duration: Double?) throws {
            try chunk.withUnsafeBufferPointer { buffer in
                let samples = try XCTUnwrap(buffer.baseAddress)
                counts.noteTones(input: samples, output: samples, count: buffer.count, duration: duration)
            }
        }
        try feed([0, 0.4, 0.001, 0], duration: 0.004)
        try feed([0, -0.3, 0, 0], duration: 0.004)
        let tones = try XCTUnwrap(counts.inputTones)
        XCTAssertEqual([tones.first, tones.last], [1, 5])
        XCTAssertEqual([tones.frames, tones.gapStart, tones.longest], [8, 2, 3])
        XCTAssertEqual([counts.normalFrames, counts.doubledFrames], [8, 0])
        XCTAssertNil(tones.longestAtDoubleSpeed)

        try feed([0.4, 0, 0], duration: 0.006)
        try feed([0.4], duration: nil)
        XCTAssertEqual([counts.normalFrames, counts.doubledFrames], [8, 3])
        XCTAssertEqual(counts.inputTones, counts.outputTones)
        XCTAssertEqual(counts.outputTones?.longest, 3)
        XCTAssertEqual(counts.outputTones?.longestAtDoubleSpeed, 2)
    }

    /// Compare a plain queue with the same two items at pitch 1.5. In a
    /// third run make the second mix join late, as on a slow disk. The
    /// player is muted before starting, even in the untapped control.
    /// Change speed during the second file's steady middle tone.
    func testTheQueueMovesOnThroughTheMarkedMP3AndM4BRecordings() throws {
        try TestMachine.skipUnlessGitHubRunner("Measuring the muted player needs the runner's audio clock")
        try AudioPitchTap.$measureTonesForTesting.withValue(true) {
            for sample in AudioPitchTapTests.markedRecordings {
                try measureQueue(sample, pitch: 1)
                try measureQueue(sample, pitch: 1.5)
                try measureQueue(sample, pitch: 1.5, lateMix: true)
            }
        }
    }

    /// The player renders ahead of the clock. Estimate the end from a
    /// moving clock in the first file, then the start from a moving clock
    /// in the next. This excludes how often the test polls either clock.
    private func measureQueue(_ sample: String, pitch: Double, lateMix: Bool = false) throws {
        let label = "FU50 \(sample) pitch=\(pitch) late=\(lateMix)"
        let first = try copyOfFormatSample(sample)
        let next = try copyOfFormatSample(sample)
        guard AudioPitchTap.isTestRecording(first), AudioPitchTap.isTestRecording(next) else {
            return XCTFail("\(label) unexpected recording type")
        }
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        playback.setVolume(0)
        playback.setPitch(pitch)
        guard playback.load(url: first) else { return XCTFail("\(label) failed to load") }
        let player = try XCTUnwrap(playback._playerForTesting as? AVQueuePlayer)
        player.isMuted = true
        guard player.isMuted, player.volume == 0 else { return XCTFail("\(label) could not mute the queue") }
        let item = try XCTUnwrap(player.currentItem)
        guard playback.play(), eventually({ playback.duration > 0 && item.currentTime().seconds >= 0.25 }) else {
            return XCTFail("\(label) first clock did not run")
        }
        let length = try XCTUnwrap(AudioFollowingFilePolicy.knownLength(itemDuration: item.duration, learnedDuration: playback.duration))
        let left = length - item.currentTime().seconds
        guard (0.1...3.1).contains(left) else { return XCTFail("\(label) unexpected time left \(left)") }
        if lateMix { playback._pitchMixDelayForTesting = .seconds(left + 0.4) }
        playback.setFileAfterCurrent(next)
        let following = try XCTUnwrap(player.items().last)
        guard following !== item else { return XCTFail("\(label) next file was never queued") }
        let firstTap = playback._pitchTapForTesting(of: item)
        let nextTap = playback._pitchTapForTesting(of: following)

        /// Wall time and position sampled together on the main thread.
        func stamp(_ item: AVPlayerItem) -> (wall: Double, position: Double) {
            (ProcessInfo.processInfo.systemUptime, item.currentTime().seconds)
        }
        var handoff: Double?
        var continued = false
        playback.onPlaybackFinished = { [weak playback, weak player] in
            guard handoff == nil, let playback, let player else { return }
            handoff = ProcessInfo.processInfo.systemUptime
            // Resume the adopted item as the reader does. Never start a
            // replacement player, which would not have this one's mute.
            if playback._playerForTesting === player, player.isMuted, player.volume == 0,
               playback._playerItemForTesting === following {
                if lateMix {
                    XCTAssertNil(following.audioMix, "\(label) the second mix was already ready")
                    XCTAssertEqual(player.rate, 0, "\(label) the second file ran before its mix")
                }
                continued = playback.play(fromTime: 0)
                if lateMix { XCTAssertEqual(player.rate, 0, "\(label) Play overrode the hold") }
            }
        }
        var joined: Double?
        var arrived: Double?
        let before = stamp(item)
        guard eventually({
            if joined == nil, following.audioMix != nil { joined = ProcessInfo.processInfo.systemUptime }
            guard player.currentItem === following else { return false }
            if arrived == nil { arrived = ProcessInfo.processInfo.systemUptime }
            return following.currentTime().seconds >= 0.8 && handoff != nil && (pitch == 1 || joined != nil)
        }) else { return XCTFail("\(label) second clock or mix missing, at \(following.currentTime().seconds)") }
        let after = stamp(following)
        let arrival = try XCTUnwrap(arrived)
        let boundary = before.wall + length - before.position
        let clockGap = after.wall - after.position - boundary
        let mixTime = joined.map { milliseconds($0 - arrival) } ?? "none"
        print("\(label) clockGapMs=\(milliseconds(clockGap)) handoffToStartMs=\(milliseconds(after.wall - after.position - (handoff ?? arrival))) mixAfterArrivalMs=\(mixTime)")
        XCTAssertTrue(continued, label)
        XCTAssertTrue(player.isMuted)

        // Leave the join behind. The continuous 660 Hz lasts from
        // 0.25 to 2.75 s. At double speed each second of recording
        // should cost half a second of wall time. Report any excess
        // separately from actual quiet frames in the second tap.
        guard eventually({ following.currentTime().seconds >= 1.25 }) else { return XCTFail("\(label) stopped before change") }
        let change = stamp(following)
        guard change.position < 1.75 else { return XCTFail("\(label) too late to measure the change at \(change.position)") }
        playback.setSpeed(2)
        guard eventually({ following.currentTime().seconds >= 2.6 }) else { return XCTFail("\(label) stopped after change") }
        let end = stamp(following)
        let elapsed = end.wall - change.wall
        let expected = (end.position - change.position) / 2
        print("\(label) speedAtMs=\(milliseconds(change.position)) wallMs=\(milliseconds(elapsed)) expectedMs=\(milliseconds(expected)) speedClockGapMs=\(milliseconds(elapsed - expected))")
        XCTAssertEqual(player.rate, 2, label)
        XCTAssertTrue(player.currentItem === following, label)
        if pitch == 1 {
            XCTAssertNil(firstTap)
            XCTAssertNil(nextTap)
            return
        }
        if lateMix { XCTAssertGreaterThan(try XCTUnwrap(joined), arrival, "\(label) did not exercise a late join") }
        playback.stop()
        let firstCounts = countsOnceRenderingEnds(of: try XCTUnwrap(firstTap), after: label)
        let nextCounts = countsOnceRenderingEnds(of: try XCTUnwrap(nextTap), after: label)
        reportTones(firstCounts, label: "\(label) first")
        reportTones(nextCounts, label: "\(label) next")
        XCTAssertGreaterThan(nextCounts.furthestTime, change.position + 0.5, "\(label) tap stopped at the change")
        // A clock at 2 is no evidence of a change if the tap had already
        // rendered everything at 1. Require actual audio at both rates.
        XCTAssertGreaterThan(nextCounts.normalFrames, 0, "\(label) no audio before the change")
        XCTAssertGreaterThan(nextCounts.doubledFrames, 0, "\(label) no audio at double speed")
        XCTAssertNotNil(nextCounts.outputTones?.longestAtDoubleSpeed, "\(label) no tone at double speed")
    }

    /// The last tone of a file or a clip comes out of its tap whole, though
    /// the player comes to the end before it does, and the loud tone right
    /// behind a clip's end never reaches the tap (FU47): for a file alone, for
    /// one that another follows, and for a clip with a later one of its file
    /// after it.
    func testTheLastToneComesOutWholeAndNothingFromBeyondAClip() throws {
        try TestMachine.skipUnlessGitHubRunner("Measuring the muted player needs the runner's audio clock")
        let tone = ToneWriting.Tone(seconds: 0.5, frequency: 440, amplitude: 0.4)
        let loud = ToneWriting.Tone(seconds: 0.5, frequency: 440, amplitude: 0.9)
        let whole = try temporaryFile(named: "29.wav"), clipped = try temporaryFile(named: "30.wav")
        try ToneWriting.writeWAVE([.silence(0.5), tone], to: whole, sampleRate: 44_100)
        try ToneWriting.writeWAVE([.silence(0.5), tone, loud, .silence(1)], to: clipped, sampleRate: 44_100)
        let clips = [AudioClipChain.Clip(url: clipped, start: 0, end: 1), AudioClipChain.Clip(url: clipped, start: 1.8, end: 2.2)]
        let chain = try XCTUnwrap(AudioClipChain(clips: clips))
        try AudioPitchTap.$measureTonesForTesting.withValue(true) {
            for label in ["alone", "followed", "clips"] {
                let playback = AudioPlaybackService()
                defer { playback.stop() }
                let events = PlaybackEvents(observing: playback)
                playback.setVolume(0)
                playback.setPitch(1.5)
                if label == "clips" {
                    XCTAssertTrue(playback.playClips(chain, fromChapterTime: 0), label)
                } else {
                    XCTAssertTrue(playback.load(url: whole), label)
                    if label == "followed" { playback.setFileAfterCurrent(try silentFile(named: "31.wav", lasting: 1)) }
                    XCTAssertTrue(playback.play(), label)
                }
                // Nothing has run yet: the play waits for the tap to join.
                playback._playerForTesting?.isMuted = true
                let tap = try XCTUnwrap(playback._playerItemForTesting.flatMap(playback._pitchTapForTesting(of:)), label)
                XCTAssertTrue(eventually { events.finishedCount == 1 }, "\(label): the play never finished")

                let counts = finishedCounts(of: tap, stopping: playback)
                print("FU47 \(label) fed=\(String(describing: counts.inputTones)) given=\(String(describing: counts.outputTones)) \(counts)")
                assertNothingFailed(counts)
                let fedFirst = try XCTUnwrap(counts.inputTones?.first, label)
                let fedLast = try XCTUnwrap(counts.inputTones?.last, label)
                let givenLast = try XCTUnwrap(counts.outputTones?.last, label)
                XCTAssertEqual(Double(fedLast - fedFirst) / counts.sampleRate, tone.seconds, accuracy: 0.01, label)
                XCTAssertGreaterThan(Double(givenLast - fedLast) / counts.sampleRate, tap.delay - 0.005, "\(label): the last of the tone was cut")
            }
        }
    }

    /// A delayed mix can miss the start entirely. Give both the first
    /// item time the tap saw and where the input and output actually sound.
    private func reportTones(_ counts: AudioPitchTapCounts, label: String) {
        assertNothingFailed(counts)
        let start = counts.firstFetchTime.map(milliseconds) ?? "unknown"
        print("\(label) firstFetchMs=\(start) normalFrames=\(counts.normalFrames) doubledFrames=\(counts.doubledFrames) \(counts)")
        guard counts.sampleRate > 0 else { return XCTFail("\(label) no sample rate") }
        for (side, tones) in [("input", counts.inputTones), ("output", counts.outputTones)] {
            guard let tones, let first = tones.first, let last = tones.last else {
                XCTFail("\(label) no measurable \(side) tone")
                continue
            }
            /// Measured in the time the listener hears, even at another speed.
            func ms(_ frames: Int) -> String { milliseconds(Double(frames) / counts.sampleRate) }
            let speedBreak = tones.longestAtDoubleSpeed.map(ms) ?? "none"
            print("\(label) \(side) leadingMs=\(ms(first)) trailingMs=\(ms(tones.frames - last - 1)) longestBreakMs=\(ms(tones.longest)) breakAtMs=\(ms(tones.gapStart)) speedBreakMs=\(speedBreak)")
        }
    }
    #endif

    // MARK: - Moving and Pausing

    /// A seek empties the tap's unit, and the tap renders on from there, in a
    /// file at these tests' 8 kHz and in one at a book's rate.
    func testASeekEmptiesTheUnitAndTheTapRendersOnFromThere() throws {
        for rate in [8_000.0, 44_100] {
            let playback = AudioPlaybackService()
            defer { playback.stop() }
            let tap = try loadQuietTone(named: "05.wav", lasting: 5, sampleRate: rate, at: 1.5, into: playback)
            XCTAssertTrue(playback.play())
            spinMainRunLoop(for: 1)

            playback.seek(to: 3)
            try assertTheRecordingGoesOn(from: 3, through: tap, of: playback)
        }
    }

    /// After a pause the tap renders on from the place heard as it was made
    /// (FU47). A pause cuts off what the unit holds, and a player left where
    /// it stood would never give that again, so the pause puts it back.
    func testThePlayAfterAPauseRendersOnThroughTheTap() throws {
        for rate in [8_000.0, 44_100] {
            let playback = AudioPlaybackService()
            defer { playback.stop() }
            let tap = try loadQuietTone(named: "06.wav", lasting: 5, sampleRate: rate, at: 0.5, into: playback)
            XCTAssertTrue(playback.play())
            spinMainRunLoop(for: 1)

            let clock = try playerClock(of: playback)
            playback.pause()
            let pausedAt = playback.currentTime
            XCTAssertEqual(pausedAt, clock - tap.delay, accuracy: 0.02)
            spinMainRunLoop(for: 0.5)
            XCTAssertEqual(try playerClock(of: playback), pausedAt, accuracy: 0.002)
            XCTAssertEqual(playback.currentTime, pausedAt, "the place moved during the pause")
            // The pause has brought the player there. Another seek would only
            // add silence (docs/architecture/state/media-playback-audio-pitch.md).
            let targets = seekTargets(of: playback) { XCTAssertTrue(playback.resume()) }
            XCTAssertEqual(targets, [])
            try assertTheRecordingGoesOn(from: pausedAt, through: tap, of: playback)
        }
    }

    /// A deliberate move while paused owns the next Play. Neither a
    /// speed choice made then nor Play can restore the old pause point.
    func testMovingWhilePausedReplacesTheTapsResumeTarget() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        playback.setPitch(1.5)
        XCTAssertTrue(playback.load(url: try silentFile(named: "move.wav", lasting: 6)))
        XCTAssertTrue(playback.play())
        XCTAssertTrue(eventually { playback.currentTime > 0.3 })
        playback.pause()
        playback.seek(to: 3)
        playback.setSpeed(1.5)
        let player = try XCTUnwrap(playback._playerForTesting)
        XCTAssertTrue(eventually { abs(player.currentTime().seconds - 3) < 0.002 })
        spinMainRunLoop(for: 0.1)
        XCTAssertEqual(player.rate, 0)
        let targets = seekTargets(of: playback) { XCTAssertTrue(playback.resume()) }
        XCTAssertEqual(targets, [])
        XCTAssertEqual(player.rate, 1.5)
        XCTAssertEqual(playback.currentTime, 3, accuracy: 0.001)
        XCTAssertTrue(eventually { playback.currentTime > 3.2 })
    }

    /// The system may have stopped the player already when a call comes
    /// or the headphones go. The reader saves before another tick can
    /// arrive and a fresh player on a new route starts from that save.
    func testARoutePauseSavesTheHeardPlaceBeforeAnotherTick() throws {
        let world = try makeIntegrationWorld("Pitch route pause")
        let book = try world.makeSilentAudioBook(title: "Ticket Office", trackDurations: [8])
        let reader = world.openReader(for: book)
        defer { reader.stop() }
        reader.soundEffectService = RecordedSoundEffects()
        waitForReaderToLoad(reader)
        _ = recordingAnnouncements { reader.setAudioPitch(1.5) }
        let playback = reader.audioPlaybackService
        reader.play()
        let item = try XCTUnwrap(playback._playerItemForTesting)
        let tap = try XCTUnwrap(playback._pitchTapForTesting(of: item))

        // Hold ordinary ticks back so the cursor still names an earlier
        // place, as when the main queue hasn't handled the latest one.
        let update = try XCTUnwrap(playback.onPositionUpdate)
        playback.onPositionUpdate = nil
        XCTAssertTrue(eventually { item.currentTime().seconds > 0.7 })
        playback._pausePlayerForTesting()
        let clock = item.currentTime().seconds
        playback.onPositionUpdate = update
        reader.pauseForAudioRouteChange(playingPauseSound: false)

        let heard = playback.currentTime
        XCTAssertGreaterThan(tap.delay, 0)
        XCTAssertEqual(heard, clock - tap.delay, accuracy: 0.01)
        let saved = try XCTUnwrap(reader.libraryViewModel.bookByID(book.id)?.readingPosition)
        XCTAssertGreaterThan(saved.characterOffset, 0)
        let savedTime = AudioBookParser.time(forCharacterOffset: saved.characterOffset)
        XCTAssertLessThanOrEqual(savedTime, heard)
        XCTAssertLessThan(heard - savedTime, 1 / AudioBookParser.audioCharsPerSecond)
        reader.playOrResume()
        XCTAssertFalse(playback._playerItemForTesting === item)
        XCTAssertEqual(playback.currentTime, savedTime, accuracy: 0.001)
    }

    /// A change of speed with a pitch set leaves the pitch to the tap and the
    /// speed to the player: the tap renders on, at twice the item's time once
    /// the speed is doubled, and its unit keeps its pitch. It starts from the
    /// place heard as the speed changed, as the player would leave out the
    /// next moment (FU47). The speed it has, set again, moves nothing.
    func testASpeedChangeKeepsTheTapRenderingAtItsPitch() throws {
        for rate in [8_000.0, 44_100] {
            let playback = AudioPlaybackService()
            defer { playback.stop() }
            let tap = try loadQuietTone(named: "07.wav", lasting: 6, sampleRate: rate, at: 1.5, into: playback)
            XCTAssertTrue(playback.play())
            spinMainRunLoop(for: 0.9)

            let reported = playback.currentTime
            playback.setSpeed(1)
            XCTAssertEqual(playback.currentTime, reported, "the speed it has moved the place")
            let clock = try playerClock(of: playback)
            var reportedAtChange: TimeInterval?
            playback.onPositionUpdate = { reportedAtChange = $0 }
            playback.setSpeed(2)
            let changedAt = playback.currentTime
            XCTAssertEqual(changedAt, clock - tap.delay, accuracy: 0.02)
            XCTAssertEqual(reportedAtChange, changedAt, "a pause before the seek lands would save the old tick")
            try assertTheRecordingGoesOn(from: changedAt, through: tap, of: playback)
            XCTAssertEqual(tap.pitchInCents, AudioEngineService.pitchCents(for: 1.5), accuracy: 0.01)
        }
    }

    /// Repeated keys during the player's start can change its rate without
    /// asking for the same seek over and over. Hold it still just after
    /// landing, so the first key cannot hide behind a pending seek.
    func testFiveSpeedsAtASeekTargetDoNotSeekAgain() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        playback.setPitch(1.5)
        XCTAssertTrue(playback.load(url: try silentFile(named: "keys.wav", lasting: 6)))
        let item = try XCTUnwrap(playback._playerItemForTesting)
        let player = try XCTUnwrap(playback._playerForTesting)
        XCTAssertTrue(playback.play())
        XCTAssertTrue(eventually { item.currentTime().seconds > 0.3 })
        playback.seek(to: 2)
        playback._pausePlayerForTesting()
        XCTAssertTrue(eventually { abs(item.currentTime().seconds - 2) < 0.001 })
        spinMainRunLoop(for: 0.1)

        let targets = seekTargets(of: playback) {
            for speed in [1.1, 1.2, 1.3, 1.4, 1.5] { playback.setSpeed(speed) }
        }
        XCTAssertEqual(targets, [])
        XCTAssertTrue(eventually { player.rate == 1.5 })
        XCTAssertTrue(eventually { playback.currentTime > 2.2 })
    }

    /// Quick changes of speed reach the player one at a time, as it can
    /// stand still after changes that come closer together, and a skip
    /// doesn't bring the next one forward. The reader shows the newest at
    /// once, and that is the one the player ends at.
    func testQuickChangesOfSpeedReachThePlayerOneAtATime() throws {
        for pitch in [1.0, 1.5] {
            let playback = AudioPlaybackService()
            defer { playback.stop() }
            playback.setPitch(pitch)
            XCTAssertTrue(playback.load(url: try silentFile(named: "held.wav", lasting: 10)))
            let player = try XCTUnwrap(playback._playerForTesting)
            XCTAssertTrue(playback.play())
            XCTAssertTrue(eventually { playback.currentTime > 0.3 })

            for speed in [1.1, 1.2, 1.3, 1.4, 1.5] { playback.setSpeed(speed) }
            XCTAssertEqual(playback.playbackSpeed, 1.5)
            XCTAssertEqual(player.rate, 1.1, "pitch \(pitch)")
            playback.seek(to: 3)
            let skippedAt = ProcessInfo.processInfo.systemUptime
            XCTAssertEqual(player.rate, 1.1, "pitch \(pitch): the skip brought the next speed forward")
            XCTAssertTrue(eventually { player.rate != 1.1 }, "pitch \(pitch)")
            XCTAssertGreaterThan(ProcessInfo.processInfo.systemUptime - skippedAt, 0.09, "pitch \(pitch)")
            XCTAssertEqual(player.rate, 1.5, "pitch \(pitch)")
            XCTAssertTrue(eventually { playback.currentTime > 3.3 }, "pitch \(pitch): the player stands still")
        }
    }

    /// A pause just after two quick changes loses neither: the player starts
    /// at the newest speed, and nothing waits any longer.
    func testAResumeRunsAtTheSpeedThatWaited() throws {
        for pitch in [1.0, 1.5] {
            let playback = AudioPlaybackService()
            defer { playback.stop() }
            playback.setPitch(pitch)
            XCTAssertTrue(playback.load(url: try silentFile(named: "waited.wav", lasting: 8)))
            let player = try XCTUnwrap(playback._playerForTesting)
            XCTAssertTrue(playback.play())
            XCTAssertTrue(eventually { playback.currentTime > 0.3 })

            playback.setSpeed(1.2)
            playback.setSpeed(1.5)
            playback.pause()
            spinMainRunLoop(for: 0.2)
            XCTAssertEqual(player.rate, 0, "pitch \(pitch): the speed that waited ran a paused player")
            XCTAssertTrue(playback.resume())
            XCTAssertEqual(player.rate, 1.5, "pitch \(pitch)")
        }
    }

    /// A speed key arriving with the end notice belongs to the next file.
    /// Restarting the old one cancels that notice and repeats its ending.
    func testASpeedChangeAtTheEndTakesEffectOnTheQueuedItem() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        playback.setPitch(1.5)
        let events = PlaybackEvents(observing: playback)
        XCTAssertTrue(playback.load(url: try silentFile(named: "before.wav", lasting: 1.5)))
        let next = try silentFile(named: "after.wav", lasting: 6)
        playback.setFileAfterCurrent(next)
        let player = try XCTUnwrap(playback._playerForTesting)
        var notices = 0
        playback._endNoticeArrivedForTesting = { [weak playback] in
            notices += 1
            if notices == 1 { playback?.setSpeed(2) }
        }
        XCTAssertTrue(playback.play())
        XCTAssertTrue(eventually { events.finishedCount > 0 }, "the speed key cancelled the end")
        XCTAssertEqual(notices, 1, "the ending played twice")
        XCTAssertEqual(playback.loadedURL, next.standardizedFileURL)
        XCTAssertEqual(player.rate, 2)
        XCTAssertTrue(eventually { playback.currentTime > 0.2 })
        XCTAssertEqual(events.finishedCount, 1)
        XCTAssertEqual(events.failures, [])
    }

    // MARK: - What Is Heard (FU47)

    /// The place reported runs behind the player's clock by what the tap
    /// holds back, which is where the sound stands. That is time of listening,
    /// so at speed 2 it is twice as much of the recording.
    func testThePlaceReportedIsWhereTheSoundStands() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        playback.setPitch(1.5)
        XCTAssertTrue(playback.load(url: try silentFile(named: "23.wav", lasting: 8)))
        let item = try XCTUnwrap(playback._playerItemForTesting)
        let tap = try XCTUnwrap(playback._pitchTapForTesting(of: item))
        // How far behind the player's clock each place reported lay.
        var behind: [TimeInterval] = []
        playback.onPositionUpdate = { behind.append(item.currentTime().seconds - $0) }
        XCTAssertTrue(playback.play(fromTime: 1))
        for speed in [1.0, 2] {
            playback.setSpeed(speed)
            // The place stands still while nothing is heard yet.
            let start = playback.currentTime
            XCTAssertTrue(eventually { playback.currentTime > start }, "the place never moved at speed \(speed)")
            behind = []
            spinMainRunLoop(for: 1)
            XCTAssertGreaterThan(behind.count, 1, "speed \(speed)")
            for lag in behind {
                XCTAssertEqual(lag, tap.delay * speed, accuracy: 0.01, "speed \(speed)")
            }
        }
        // At 8 kHz the unit holds 512 frames back.
        XCTAssertEqual(tap.delay, 0.064, accuracy: 0.001)
    }

    /// No place reported after a play or a seek lies before where it began,
    /// though the clock less what the tap holds back does at first; then the
    /// place moves on.
    func testThePlaceNeverFallsBehindWhereAPlayOrASeekBegan() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        playback.setPitch(0.5)
        playback.setSpeed(2)
        XCTAssertTrue(playback.load(url: try silentFile(named: "24.wav", lasting: 6)))
        var places: [TimeInterval] = []
        playback.onPositionUpdate = { places.append($0) }

        XCTAssertTrue(playback.play(fromTime: 3))
        spinMainRunLoop(for: 0.8)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(places.min()), 3)
        XCTAssertGreaterThan(try XCTUnwrap(places.last), 3.2)

        places = []
        playback.seek(to: 1)
        spinMainRunLoop(for: 0.8)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(places.min()), 1)
        XCTAssertGreaterThan(try XCTUnwrap(places.last), 1.2)
    }

    /// In a continuous file the first mark changes the chapter without
    /// a seek. The next mark calls for a heading pause, so the player
    /// stops there and the tap gets time to finish. Neither can be early.
    func testAMarkFollowsTheSoundUntilTheNextMarkNeedsAPause() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        playback.setPitch(1.5)
        playback.setSpeed(2)
        let events = PlaybackEvents(observing: playback)
        XCTAssertTrue(playback.load(url: try silentFile(named: "marks.wav", lasting: 5)))
        let item = try XCTUnwrap(playback._playerItemForTesting)
        let tap = try XCTUnwrap(playback._pitchTapForTesting(of: item))
        playback.setClipEndTime(1)
        XCTAssertFalse(item.forwardPlaybackEndTime.isNumeric)
        var marks: [TimeInterval] = []
        playback.onChapterMark = { [weak playback] in
            marks.append(item.currentTime().seconds)
            playback?.setClipEndTime(3, beforePassage: true)
            return true
        }
        var endNotice: TimeInterval?
        playback._endNoticeArrivedForTesting = { endNotice = ProcessInfo.processInfo.systemUptime }
        XCTAssertTrue(playback.play())
        XCTAssertTrue(eventually { events.finishedCount == 1 })
        let finished = ProcessInfo.processInfo.systemUptime
        XCTAssertTrue(playback._playerItemForTesting === item)
        XCTAssertEqual(marks.count, 1)
        XCTAssertGreaterThan(tap.delay, 0)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(marks.first), 1 + 2 * tap.delay)
        XCTAssertEqual(item.currentTime().seconds, 3, accuracy: 0.002)
        XCTAssertGreaterThanOrEqual(finished - (try XCTUnwrap(endNotice)), tap.delay)
    }

    /// A pause may come after a mark but before the next periodic tick.
    /// Put the mark just behind the sound in the same main turn, so the
    /// test does not race the player. The saved place must name the new
    /// chapter and the next tick must not cross its mark again.
    func testAPausePublishesAMarkAlreadyHeardBetweenTicks() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        playback.setPitch(1.5)
        XCTAssertTrue(playback.load(url: try silentFile(named: "mark-pause.wav", lasting: 6)))
        XCTAssertTrue(playback.play())
        XCTAssertTrue(eventually { playback.currentTime > 0.5 })
        var marks = 0, chapterReported: Int?
        var place: TimeInterval?
        playback.onChapterMark = { [weak playback] in
            marks += 1
            playback?.setClipEndTime(5, beforePassage: true)
            return true
        }
        playback.onPositionUpdate = {
            chapterReported = marks
            place = $0
        }
        playback.setClipEndTime(0.5)
        playback.pause()
        XCTAssertEqual(chapterReported, 1)
        XCTAssertEqual(place, playback.currentTime)
        let paused = playback.currentTime
        XCTAssertTrue(playback.resume())
        XCTAssertTrue(eventually { playback.currentTime > paused })
        XCTAssertEqual(marks, 1)
    }

    /// The second clip starts earlier in the same recording. A tick
    /// measured as that seek lands must not put the old file time back
    /// and finish the new clip, or move the chapter time past its start.
    func testAnEarlierClipInTheSameFileResetsTheHeardPlace() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        playback.setPitch(1.5)
        let events = PlaybackEvents(observing: playback)
        let url = try silentFile(named: "reordered.wav", lasting: 5)
        let clips = [AudioClipChain.Clip(url: url, start: 3, end: 4), AudioClipChain.Clip(url: url, start: 0.25, end: 2.25)]
        var places: [TimeInterval] = []
        playback.onPositionUpdate = { places.append($0) }
        XCTAssertTrue(playback.playClips(try XCTUnwrap(AudioClipChain(clips: clips)), fromChapterTime: 0))
        let item = try XCTUnwrap(playback._playerItemForTesting)
        let tap = try XCTUnwrap(playback._pitchTapForTesting(of: item))
        XCTAssertEqual(item.forwardPlaybackEndTime.seconds, 4, accuracy: 0.001)
        XCTAssertTrue(eventually { playback.currentTime > 1.1 })
        XCTAssertEqual(events.finishedCount, 0)
        XCTAssertTrue(playback._playerItemForTesting === item)
        XCTAssertEqual(item.forwardPlaybackEndTime.seconds, 2.25, accuracy: 0.001)

        // A heading pause switched off again must leave a tapped clip
        // bounded, even during the sleep timer's fade.
        playback.setVolume(0.3)
        playback.stopsAfterLastClip = { true }
        playback.refreshClipBoundary()
        playback.stopsAfterLastClip = { false }
        playback.refreshClipBoundary()
        let clock = item.currentTime().seconds
        playback.pause()
        XCTAssertEqual(playback.currentTime, 1 + clock - tap.delay - 0.25, accuracy: 0.02)
        XCTAssertEqual(try XCTUnwrap(playback.timeLeftToPlay), 3 - playback.currentTime, accuracy: 0.001)
        XCTAssertEqual(item.forwardPlaybackEndTime.seconds, 2.25, accuracy: 0.001)
        XCTAssertEqual(playback.outputVolume, 0.3, accuracy: 0.001)
        XCTAssertEqual(places, places.sorted(), "chapter time went back at the change of file time")
        XCTAssertTrue(playback.resume())
        XCTAssertTrue(eventually { events.finishedCount == 1 })
    }

    /// A book opened, played for a moment and closed ten times stands where
    /// it stood, or later: its place is saved as the reader saves it, in
    /// tenths of a second.
    func testABookPlayedForAMomentTenTimesNeverWandersBack() throws {
        let url = try silentFile(named: "25.wav", lasting: 6)
        var saved = AudioBookParser.characterOffset(forTime: 2)
        for _ in 1...10 {
            let playback = AudioPlaybackService()
            defer { playback.stop() }
            playback.setPitch(1.5)
            playback.setSpeed(3)
            XCTAssertTrue(playback.load(url: url))
            let place = AudioBookParser.time(forCharacterOffset: saved)
            XCTAssertTrue(playback.play(fromTime: place))
            let item = try XCTUnwrap(playback._playerItemForTesting)
            XCTAssertTrue(eventually { item.currentTime().seconds > place }, "the player's clock never moved")
            playback.pause()
            spinMainRunLoop(for: 0.05)
            let left = AudioBookParser.characterOffset(forTime: playback.currentTime)
            XCTAssertGreaterThanOrEqual(left, saved)
            saved = left
        }
        XCTAssertLessThan(AudioBookParser.time(forCharacterOffset: saved), 4)
    }

    /// The play of a file finishes only once the last of it has been heard,
    /// as much later than the player's end as the tap holds the sound back,
    /// and the player moves on into a file that follows no earlier, which
    /// would cut that last off. A pause made in between puts the player back
    /// to the place heard, and the play finishes once, after the resume. A
    /// seek past the end while the file plays finishes the play too.
    func testAFilesPlayFinishesOnceTheLastOfItIsHeard() throws {
        for (isFollowed, pauses, seeks) in [
            (false, false, false), (true, false, false), (false, true, false), (true, true, false), (false, false, true), (true, false, true),
        ] {
            let label = "followed: \(isFollowed), paused: \(pauses), sought: \(seeks)"
            let playback = AudioPlaybackService()
            defer { playback.stop() }
            playback.setPitch(1.5)
            let events = PlaybackEvents(observing: playback)
            XCTAssertTrue(playback.load(url: try silentFile(named: "26.wav", lasting: 1.5)))
            let item = try XCTUnwrap(playback._playerItemForTesting)
            let tap = try XCTUnwrap(playback._pitchTapForTesting(of: item))
            let player = try XCTUnwrap(playback._playerForTesting)
            if isFollowed { playback.setFileAfterCurrent(try silentFile(named: "27.wav", lasting: 3)) }
            var ended: TimeInterval?, pausedAt: TimeInterval?, movedOn: TimeInterval?
            playback._endNoticeArrivedForTesting = { if ended == nil { ended = ProcessInfo.processInfo.systemUptime } }
            playback._reportHandledForTesting = { [weak playback] report in
                guard case .endOfFile = report, let playback, pausedAt == nil else { return }
                XCTAssertEqual(events.finishedCount, 0, "\(label): the play finished with the last of the file unheard")
                if pauses { playback.pause() }
                pausedAt = playback.currentTime
            }
            XCTAssertTrue(playback.play())
            if seeks {
                XCTAssertTrue(eventually { item.currentTime().seconds > 0.2 }, "\(label): the player's clock never moved")
                playback.seek(to: 10)
            }
            XCTAssertTrue(eventually { pausedAt != nil }, "\(label): the file's end never came")

            if pauses {
                // The clock of a file that another follows has run on a little.
                let place = try XCTUnwrap(pausedAt)
                XCTAssertEqual(place, 1.5 - tap.delay, accuracy: isFollowed ? 0.05 : 0.005, label)
                XCTAssertLessThanOrEqual(place, 1.5, label)
                spinMainRunLoop(for: 0.3)
                XCTAssertEqual(events.finishedCount, 0, "\(label): a paused play finished")
                XCTAssertEqual(try playerClock(of: playback), place, accuracy: 0.01, label)
                XCTAssertTrue(playback.resume(), label)
            }
            XCTAssertTrue(eventually {
                if movedOn == nil, player.currentItem !== item { movedOn = ProcessInfo.processInfo.systemUptime }
                return events.finishedCount == 1
            }, "\(label): the play never finished")
            let finished = ProcessInfo.processInfo.systemUptime, notice = try XCTUnwrap(ended)
            XCTAssertGreaterThanOrEqual(finished - notice, tap.delay, label)
            if isFollowed {
                XCTAssertTrue(playback._playerForTesting === player, "\(label): lost the queue during the tail")
                XCTAssertEqual(playback.loadedURL?.lastPathComponent, "27.wav", label)
                XCTAssertTrue(eventually { player.currentItem !== item }, "\(label): the queue never moved on")
                XCTAssertGreaterThanOrEqual((movedOn ?? finished) - notice, tap.delay, label)
            }
            spinMainRunLoop(for: 0.3)
            XCTAssertEqual(events.finishedCount, 1, label)
            let counts = finishedCounts(of: tap, stopping: playback)
            if !pauses, !seeks { XCTAssertGreaterThan(counts.furthestTime, 1.5 + tap.delay, "\(label): \(counts)") }
            assertNothingFailed(counts)
        }
    }

    /// Each clip of a chapter ends once the last of it has been heard, and the
    /// chapter once its last clip has (FU47), here of one file, whose player
    /// and tap go on from clip to clip: past a clip's end the tap renders
    /// silence, which brings out what its unit holds.
    func testEachClipEndsOnceTheLastOfItIsHeard() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        playback.setPitch(1.5)
        let events = PlaybackEvents(observing: playback)
        let url = try silentFile(named: "28.wav", lasting: 4)
        let clips = [AudioClipChain.Clip(url: url, start: 0, end: 0.8), AudioClipChain.Clip(url: url, start: 2, end: 2.9)]
        XCTAssertTrue(playback.playClips(try XCTUnwrap(AudioClipChain(clips: clips)), fromChapterTime: 0))
        let item = try XCTUnwrap(playback._playerItemForTesting)
        let tap = try XCTUnwrap(playback._pitchTapForTesting(of: item))
        var ends: [TimeInterval] = [], secondBegan: TimeInterval?
        playback._endNoticeArrivedForTesting = { ends.append(ProcessInfo.processInfo.systemUptime) }

        XCTAssertTrue(eventually {
            if secondBegan == nil, item.currentTime().seconds >= 2 { secondBegan = ProcessInfo.processInfo.systemUptime }
            return events.finishedCount > 0
        }, "the chapter never finished")
        let finished = ProcessInfo.processInfo.systemUptime
        XCTAssertEqual(ends.count, 2, "one end for each clip")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(secondBegan) - XCTUnwrap(ends.first), tap.delay)
        XCTAssertGreaterThanOrEqual(try finished - XCTUnwrap(ends.last), tap.delay)

        let counts = finishedCounts(of: tap, stopping: playback)
        XCTAssertEqual(events.finishedCount, 1)
        XCTAssertGreaterThan(counts.furthestTime, 2.9 + tap.delay, "\(counts)")
        assertNothingFailed(counts)
    }

    // MARK: - Changing the Pitch

    /// A pitch set while a file plays at the normal pitch reaches that file:
    /// its item gets a tap, which renders it from then on.
    func testAPitchSetWhileAFilePlaysReachesThatFile() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        XCTAssertTrue(playback.load(url: try silentFile(named: "08.wav", lasting: 4)))
        XCTAssertTrue(playback.play())
        // The pitch is set once the player's clock has moved, so the tap
        // joins a player already under way however slow the machine: a
        // fixed wait could end in a play's first moments (B63).
        let player = try XCTUnwrap(playback._playerForTesting)
        XCTAssertTrue(
            eventually(within: 5) { CMTimeGetSeconds(player.currentTime()) > 0.1 },
            "the player's clock never passed 0.1 s in 5 s of play: it stood at \(CMTimeGetSeconds(player.currentTime())) s"
        )
        let item = try XCTUnwrap(playback._playerItemForTesting)
        XCTAssertNil(playback._pitchTapForTesting(of: item))

        playback.setPitch(1.5)
        let tap = try XCTUnwrap(playback._pitchTapForTesting(of: item))
        try assertMixNamesItsAudioTrack(playback)
        let clockWithTheTap = try playerClock(of: playback)
        spinMainRunLoop(for: 1.5)

        // The clock stops only while the tap joins, and runs on through it:
        // a tap before the player's effects held it still for about 1.4
        // seconds more.
        let moved = try playerClock(of: playback) - clockWithTheTap
        XCTAssertGreaterThan(moved, 0.75, "the player's clock moved \(moved) seconds in 1.5 seconds after the tap joined")
        let counts = finishedCounts(of: tap, stopping: playback)
        XCTAssertGreaterThan(counts.renderedFrames, 0, "\(counts)")
        assertNothingFailed(counts)
    }

    // MARK: - A First Pitch Set Just After a Play (B63)

    /// A pitch first set away from 1 while a file plays gives the playing
    /// file's item a tap, and no player runs that item until the tap has
    /// joined its mix: the join runs it again, as it runs a held play (B63).
    /// A mix that joined a running player in its first moments left its tap
    /// prepared and never called, and the player's clock still. Here the tap
    /// joins half a second after the file's track loads, as on a slow
    /// machine, so that the hold lasts long enough to be seen.
    func testAFirstPitchSetWhileAFilePlaysHoldsThePlayerUntilItsTapJoins() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        // The item and player that play the file once the pitch is set.
        let (item, player) = try holdForAFirstPitch(playback, playing: try silentFile(named: "18.wav", lasting: 3))
        let tap = try XCTUnwrap(playback._pitchTapForTesting(of: item))
        XCTAssertTrue(eventually { item.audioMix != nil }, "the tap never joined the item's mix")
        XCTAssertEqual(player.rate, 1, "the player did not run again as the tap joined its item's mix")

        // The tap is called, and the clock runs on through it.
        let clockAtJoin = CMTimeGetSeconds(player.currentTime())
        /// The seconds the player's clock has run since the tap joined.
        func runSinceJoin() -> TimeInterval { CMTimeGetSeconds(player.currentTime()) - clockAtJoin }
        XCTAssertTrue(
            eventually(within: 3) { runSinceJoin() > 0.5 },
            "the player's clock moved \(runSinceJoin()) s in 3 s after the tap joined"
        )
        let counts = finishedCounts(of: tap, stopping: playback)
        XCTAssertGreaterThan(counts.renderedCalls, 0, "\(counts)")
        assertNothingFailed(counts)
    }

    // MARK: - Ways Out of the Hold (B63)

    /// A player held for a tap that never joins its mix is stopped by the
    /// watchdog's start check, which the hold arms, as stalled: the failure
    /// path every failure takes then tells the listener why the audio went
    /// quiet. The play's own start check has passed by then, and the
    /// watchdog's later checks never judge a player at rate 0, so without the
    /// hold's own check the player would sit silent, claiming to play.
    func testAPlayerHeldForATapThatNeverJoinsIsStoppedAsStalled() throws {
        let playback = AudioPlaybackService()
        let events = PlaybackEvents(observing: playback)
        defer {
            playback.stop()
            withExtendedLifetime(events) {}
        }
        playback.stallRecoveryTimeout = 1
        let url = try silentFile(named: "19.wav", lasting: 10)
        XCTAssertTrue(playback.load(url: url))
        XCTAssertTrue(playback.play())
        let player = try XCTUnwrap(playback._playerForTesting)
        // Past the play's own start check, which a moving clock passes.
        spinMainRunLoop(for: playback.stallRecoveryTimeout + 0.5)
        XCTAssertGreaterThan(CMTimeGetSeconds(player.currentTime()), 0.2, "the play never ran")
        XCTAssertEqual(events.failures, [], "the play failed before the pitch was set")

        // A join long after the test, as for a track that never loads.
        playback._pitchMixDelayForTesting = .seconds(60)
        playback.setPitch(1.5)
        XCTAssertEqual(player.rate, 0, "the player ran on while the playing file's tap had yet to join its mix")

        XCTAssertTrue(
            eventually(within: playback.stallRecoveryTimeout + 3) { !events.failures.isEmpty },
            "a player held for a tap that never joined was never stopped: rate \(player.rate), playing \(playback.isPlaying)"
        )
        XCTAssertEqual(events.failures, [AudioPlaybackFailure(reason: .stalled, url: url.standardizedFileURL)])
        XCTAssertFalse(playback.isPlaying)
    }

    /// The join of a tap that held a running player runs it again, and arms
    /// the watchdog's start check again for that run, as a play arms it. A
    /// player's clock first moves a moment after it is run, so a join in the
    /// last moments of the hold's own check left that check a player running
    /// with a clock that had not moved since the hold began, and it stopped
    /// the player as one that had stopped responding. Here the watchdog reads
    /// a clock that stands still until past the hold's check, as a player's
    /// stands until its first audio, and the tap joins half way to that check.
    func testTheJoinThatRunsAHeldPlayerArmsTheStartCheckAgain() throws {
        let playback = AudioPlaybackService()
        let events = PlaybackEvents(observing: playback)
        defer {
            playback.stop()
            withExtendedLifetime(events) {}
        }
        playback.stallRecoveryTimeout = 2
        playback.stallLimit = 1
        XCTAssertTrue(playback.load(url: try silentFile(named: "20.wav", lasting: 10)))
        XCTAssertTrue(playback.play())
        let player = try XCTUnwrap(playback._playerForTesting)
        XCTAssertTrue(
            eventually(within: 5) { CMTimeGetSeconds(player.currentTime()) > 0.1 },
            "the player's clock never passed 0.1 s in 5 s of play: it stood at \(CMTimeGetSeconds(player.currentTime())) s"
        )

        // From the set on, the watchdog reads a clock standing where it is.
        playback._frozenPlayerTimeForTesting = CMTimeGetSeconds(player.currentTime())
        playback._pitchMixDelayForTesting = .seconds(1)
        let setAt = ProcessInfo.processInfo.systemUptime
        /// The seconds since the pitch was set, on the system's steady clock.
        func sinceSet() -> TimeInterval { ProcessInfo.processInfo.systemUptime - setAt }
        playback.setPitch(1.5)
        let item = try XCTUnwrap(playback._playerItemForTesting)
        XCTAssertEqual(player.rate, 0, "the player ran on while the playing file's tap had yet to join its mix")
        XCTAssertTrue(eventually(within: 3) { item.audioMix != nil }, "the tap never joined the item's mix")
        let joinedAfter = sinceSet()
        XCTAssertLessThan(
            joinedAfter, playback.stallRecoveryTimeout - 0.3,
            "the tap joined too late to come before the hold's own check"
        )
        XCTAssertEqual(player.rate, 1, "the player did not run again as the tap joined its item's mix")

        // Past the hold's own check, the clock still standing as it reads it.
        spinMainRunLoop(for: playback.stallRecoveryTimeout + 0.5 - sinceSet())
        XCTAssertEqual(
            events.failures, [],
            String(format: "the run the join made %.3f s after the set was judged by the hold's own check", joinedAfter)
        )
        // The clock moves again as the watchdog reads it, and the run's own
        // check finds it moving.
        playback._frozenPlayerTimeForTesting = nil
        spinMainRunLoop(for: playback.stallRecoveryTimeout)
        XCTAssertEqual(events.failures, [], "the run's own check stopped a player whose clock moved")
        XCTAssertTrue(playback.isPlaying)
    }

    /// A pause while the player is held for its tap leaves it paused through
    /// the join, and a resume then runs it; a pause and a resume both made
    /// while it is held leave it held, and the join runs it. Run by the join,
    /// a player paused meanwhile would play while the listener heard it
    /// paused.
    func testAPauseWhileTheTapIsJoiningHoldsThroughTheJoin() throws {
        let url = try silentFile(named: "21.wav", lasting: 4)
        for resumesBeforeTheJoin in [false, true] {
            let playback = AudioPlaybackService()
            defer { playback.stop() }
            let (item, player) = try holdForAFirstPitch(playback, playing: url)
            let way = resumesBeforeTheJoin ? "paused and resumed while held" : "paused while held"

            playback.pause()
            if resumesBeforeTheJoin {
                XCTAssertTrue(playback.resume(), "\(way): the resume was refused")
            }
            XCTAssertEqual(player.rate, 0, "\(way): the player ran before the tap joined its item's mix")
            XCTAssertTrue(eventually { item.audioMix != nil }, "\(way): the tap never joined the item's mix")
            if !resumesBeforeTheJoin {
                spinMainRunLoop(for: 0.2)
                XCTAssertEqual(player.rate, 0, "\(way): the join ran a paused player")
                XCTAssertTrue(playback.isPaused, "\(way): the join unpaused the service")
                XCTAssertTrue(playback.resume(), "\(way): the resume was refused")
            }
            XCTAssertEqual(player.rate, 1, "\(way): the player did not run once the tap had joined and it was resumed")
        }
    }

    /// A speed change and a seek while the player is held for its tap keep
    /// it held, and the join runs it at the new speed from the seek's place:
    /// each asks the player to run, which waits for the tap as a play does.
    func testASpeedChangeAndASeekWhileTheTapIsJoiningWaitForTheJoin() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        let (item, player) = try holdForAFirstPitch(playback, playing: try silentFile(named: "22.wav", lasting: 4))
        let tap = try XCTUnwrap(playback._pitchTapForTesting(of: item))

        playback.setSpeed(2)
        XCTAssertEqual(player.rate, 0, "the speed change ran the player before the tap joined its item's mix")
        playback.seek(to: 2)
        XCTAssertEqual(player.rate, 0, "the seek ran the player before the tap joined its item's mix")
        XCTAssertTrue(eventually { item.audioMix != nil }, "the tap never joined the item's mix")
        XCTAssertEqual(player.rate, 2, "the join did not run the player at the speed set while it was held")
        XCTAssertTrue(
            eventually(within: 3) { CMTimeGetSeconds(player.currentTime()) > 2.3 },
            "the player's clock stood at \(CMTimeGetSeconds(player.currentTime())) s, not on from the seek's 2 s"
        )
        let counts = finishedCounts(of: tap, stopping: playback)
        XCTAssertGreaterThan(counts.renderedCalls, 0, "\(counts)")
        assertNothingFailed(counts)
    }

    /// A pitch first set away from 1 just after a play gives the playing
    /// file a tap whose mix joins as the player's audio starts, and the tap
    /// holds the player until it joins (`attachPitchTapIfShifted(to:)`).
    /// Before that hold the mix joined the running player and could leave
    /// its tap prepared and never called (B63): in B62's harness on the
    /// Mac's own output, a mix set 0.2 seconds after the file's track loaded
    /// did in 3 of 11 plays, the file playing at its own pitch, and on
    /// GitHub's runner this test failed in 4 of 13 train runs from December
    /// 10 to 12, 2026, 3 of them its play with the pitch set at once, the
    /// player's clock standing still in 3.
    ///
    /// Each play here is one chance to meet that race: 29 plays, the pitch
    /// set at once and every 10 ms from 0.08 to 0.28 seconds after the play,
    /// then seven more aimed at mixes joining every 10 ms from 0.19 to 0.25
    /// seconds, where the harness's mix joined, whatever the track's load
    /// takes on the machine. Each has the next file queued, as the reader
    /// queues it at each Play of a multi-file book, and each tap must be
    /// called with the player's clock running on. The log gets a line of
    /// when each mix joined, to show which moments a run covered.
    func testAPitchFirstSetJustAfterAPlayReachesTheFile() throws {
        let url = try silentFile(named: "16.wav", lasting: 3)
        let next = try silentFile(named: "17.wav", lasting: 3)
        var joins: [(set: TimeInterval, joined: TimeInterval)] = []
        var plays = 0
        var failedPlays = 0
        /// Plays once, the first pitch set `setTime` seconds after the play,
        /// and says whether to go on: three failed plays show the race, and
        /// more would only add their 3-second waits, past the test's time
        /// allowance on a broken build.
        func goesOn(settingThePitchAfter setTime: TimeInterval) throws -> Bool {
            let failuresBefore = testRun?.totalFailureCount ?? 0
            plays += 1
            if let join = try playWithAFirstPitchSet(after: setTime, of: url, followedBy: next) {
                joins.append(join)
            }
            if (testRun?.totalFailureCount ?? 0) > failuresBefore {
                failedPlays += 1
            }
            return failedPlays < 3
        }

        // At once, then every 10 ms from 0.08 to 0.28 seconds after the play.
        for setTime in [0] + (8...28).map({ Double($0) / 100 }) {
            guard try goesOn(settingThePitchAfter: setTime) else { break }
        }
        // Then seven aimed at joins every 10 ms from 0.19 to 0.25 seconds,
        // each set that much earlier than its aim as the median mix above took
        // from its set to its join: on GitHub's runner, on December 10, 2026,
        // the mixes joined 0.04 to 0.07 seconds after the moments meant.
        let joinDelays = joins.map { $0.joined - $0.set }.sorted()
        let joinDelay = joinDelays.dropFirst(joinDelays.count / 2).first ?? 0
        for aim in (19...25).map({ Double($0) / 100 }) where failedPlays < 3 {
            guard try goesOn(settingThePitchAfter: max(aim - joinDelay, 0)) else { break }
        }
        let times = joins.map { $0.joined }.sorted().map { String(format: "%.3f", $0) }.joined(separator: " ")
        let delay = String(format: "%.3f", joinDelay)
        print("B63 guard: \(plays) plays, \(failedPlays) failed; a mix joined a median \(delay) s after its set; each mix joined this many seconds after its play: \(times)")
    }

    /// One play of B63's guard: a new service plays `url`, with `next` named
    /// to follow, and the first pitch is set `setTime` seconds after the
    /// play. Asserts that the tap joins its item's mix, is called, and that
    /// the player's clock runs on after the tap's prepare; a failure says
    /// which went wrong, at which set time, and when the mix joined, so a run
    /// on the Mac can be read without another. Returns the seconds from the
    /// play to the pitch's set and to the mix's join, or nil when the mix
    /// never joined.
    ///
    /// A play that goes well ends once the clock has run 0.2 seconds past
    /// where it stood at the tap's prepare: AVFoundation calls the tap ahead
    /// of the audio it hands on, so by then the tap has been called. Only a
    /// play that fails waits out the 3-second limit.
    private func playWithAFirstPitchSet(
        after setTime: TimeInterval,
        of url: URL,
        followedBy next: URL
    ) throws -> (set: TimeInterval, joined: TimeInterval)? {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        XCTAssertTrue(playback.load(url: url))
        let item = try XCTUnwrap(playback._playerItemForTesting)
        let player = try XCTUnwrap(playback._playerForTesting)
        /// The player's own clock, in seconds into the file.
        func clock() -> TimeInterval { CMTimeGetSeconds(player.currentTime()) }

        XCTAssertTrue(playback.play())
        let played = ProcessInfo.processInfo.systemUptime
        /// The seconds since the play, on the system's steady clock.
        func sincePlay() -> TimeInterval { ProcessInfo.processInfo.systemUptime - played }
        playback.setFileAfterCurrent(next)
        let wait = setTime - sincePlay()
        if wait > 0 {
            spinMainRunLoop(for: wait)
        }
        let setAt = sincePlay()
        let clockAtSet = clock()
        playback.setPitch(1.5)
        let tap = try XCTUnwrap(playback._pitchTapForTesting(of: item))
        let play = String(format: "B63: pitch set %.3f s after the play (meant for %.2f s)", setAt, setTime)

        guard eventually(within: 2, { item.audioMix != nil }) else {
            XCTFail("\(play): its tap never joined the item's mix in 2 s")
            return nil
        }
        let joinedAt = sincePlay()
        let joined = String(format: "its mix joined at %.3f s", joinedAt)

        // The clock is read as the tap's prepare is first seen, and the play
        // goes well once it has run 0.2 seconds past that.
        var clockAtPrepare: TimeInterval?
        let ranOn = eventually(within: 3) {
            if clockAtPrepare == nil, tap.report.counts.prepares > 0 {
                clockAtPrepare = clock()
            }
            return clockAtPrepare.map { clock() - $0 > 0.2 } ?? false
        }
        let clockAtEnd = clock()
        let counts = finishedCounts(of: tap, stopping: playback)

        // What happened, in words: the tap called or not, the clock run on or
        // stalled. The file plays at its own pitch past an uncalled tap, as
        // in B62's harness, and stalls behind one, as on GitHub's runner.
        let tapStory = counts.renderedCalls > 0
            ? "the tap was called \(counts.renderedCalls) times"
            : counts.prepares > 0 ? "the tap was prepared but never called" : "the tap was never prepared or called"
        let clockStory = clockAtPrepare.map { atPrepare in
            ranOn
                ? "the player's clock ran on after the tap's prepare"
                : String(format: "the player's clock stalled: it moved %.3f s after the tap's prepare, in a wait of 3 s", clockAtEnd - atPrepare)
        } ?? String(format: "the player's clock moved %.3f s from the set with no tap prepared", clockAtEnd - clockAtSet)
        if counts.renderedCalls == 0 || !ranOn {
            XCTFail("\(play), \(joined): \(tapStory), and \(clockStory); \(counts)")
        }
        assertNothingFailed(counts)
        return (set: setAt, joined: joinedAt)
    }

    /// A change of pitch reaches every tap, the loaded file's and the
    /// following file's; back at the normal pitch each keeps its tap, its
    /// unit at 0 cents, rather than jump the audio by the unit's latency.
    func testAPitchChangeReachesEveryTapAndTheNormalPitchKeepsThem() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        playback.setPitch(1.5)
        XCTAssertTrue(playback.load(url: try silentFile(named: "09.wav", lasting: 6)))
        playback.setFileAfterCurrent(try silentFile(named: "10.wav", lasting: 2))
        // A file named before the first file's length is known waits for it (B67).
        XCTAssertTrue(eventually { playback.duration > 0 }, "The first file's length was never learned")
        let player = try XCTUnwrap(playback._playerForTesting as? AVQueuePlayer)
        let items = player.items()
        XCTAssertEqual(items.count, 2)
        let taps = items.compactMap(playback._pitchTapForTesting(of:))
        XCTAssertEqual(taps.count, 2)

        let item = try XCTUnwrap(items.first)
        let tap = try XCTUnwrap(taps.first)
        XCTAssertTrue(playback.play())
        XCTAssertTrue(eventually { playback.currentTime > 0.3 })
        let delay = tap.delay
        XCTAssertGreaterThan(delay, 0)
        playback.setPitch(0.5)
        XCTAssertEqual(taps.map(\.pitchInCents), [-1_200, -1_200])

        // Ten steps of the slider, without a seek or a replacement mix.
        for step in 11...20 { playback.setPitch(Double(step) / 20) }
        XCTAssertEqual(taps.map(\.pitchInCents), [0, 0])
        for (queued, original) in zip(items, taps) {
            XCTAssertTrue(playback._pitchTapForTesting(of: queued) === original)
        }
        XCTAssertEqual(player.actionAtItemEnd, .none)
        var lag: TimeInterval?
        playback.onPositionUpdate = { lag = item.currentTime().seconds - $0 }
        XCTAssertTrue(eventually { lag != nil })
        XCTAssertEqual(try XCTUnwrap(lag), delay, accuracy: 0.01)
        XCTAssertEqual(tap.delay, delay)

        // A fresh file at that pitch has nothing to drain.
        XCTAssertTrue(playback.load(url: try silentFile(named: "fresh.wav", lasting: 2)))
        XCTAssertNil(playback._playerItemForTesting.flatMap(playback._pitchTapForTesting(of:)))
    }

    /// A file named to follow, taken off the queue before its tap has joined
    /// its item's mix, as another file is named in its place, lets go of that
    /// tap at once: only the service held it, and the service forgets it, so
    /// the tap is finalized, its unit freed, while the two items queued keep
    /// theirs. Kept, a tap and its unit piled up at each such change, and at
    /// each Play, whose load takes the item off the same way, until the
    /// player went. Here the tap joins half a second after its track loads,
    /// so the item is taken off before the join.
    func testAFileTakenOffTheQueueBeforeItsTapJoinsLetsGoOfTheTap() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        playback._pitchMixDelayForTesting = .milliseconds(500)
        let (queue, following, report) = try queueAFollowingFileWithATap(
            playback,
            playing: try silentFile(named: "12.wav", lasting: 2),
            followedBy: try silentFile(named: "13.wav", lasting: 2)
        )
        XCTAssertNotNil(following.item)
        XCTAssertFalse(following.mixHoldsATap, "the tap joined its item's mix before the test could take the item off")

        playback.setFileAfterCurrent(try silentFile(named: "14.wav", lasting: 2))

        XCTAssertTrue(eventually { report.counts.isFinalized }, "\(report.counts)")
        assertBothQueuedItemsKeepTheirTaps(queue, playback)
    }

    /// A file named to follow, taken off the queue after its tap has joined
    /// its item's mix, lets go of that tap once the autorelease pool the
    /// change was made in drains: the item goes, with its mix, and the tap is
    /// finalized, its unit freed, while the two items queued keep theirs.
    ///
    /// The item's mix holds its tap, and `AVQueuePlayer.remove(_:)` leaves an
    /// autoreleased record of the removal holding the item (read from
    /// AVFoundation's code), so the item, its mix, and its tap stay until the
    /// change's pool drains, whatever the service lets go of. In the app each
    /// change is made in a turn of the main run loop, which gives every turn
    /// a pool that drains as the turn ends (read from Core Foundation's code).
    /// A test's own pool drains only as the test ends, and a change made in it
    /// kept the tap through the test's wait (B67, train 1213-1011). So the
    /// change is made in a pool of its own, as in the app, and the log gets
    /// what that pool kept and when the tap went.
    func testAFileTakenOffTheQueueAfterItsTapJoinedLetsGoOfTheTap() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        let (queue, following, report) = try queueAFollowingFileWithATap(
            playback,
            playing: try silentFile(named: "12.wav", lasting: 2),
            followedBy: try silentFile(named: "13.wav", lasting: 2)
        )
        XCTAssertTrue(eventually { following.mixHoldsATap }, "the tap never joined its item's mix")
        let replacement = try silentFile(named: "14.wav", lasting: 2)

        // What the change's pool keeps is read a third of a second on, still
        // inside it, past AVFoundation's own work on the removal: for the log.
        var keptInThePool = (item: false, tapFinalized: false)
        autoreleasepool {
            playback.setFileAfterCurrent(replacement)
            spinMainRunLoop(for: 0.3)
            keptInThePool = (following.item != nil, report.counts.isFinalized)
        }
        let drained = Date()

        XCTAssertTrue(eventually { report.counts.isFinalized }, "the tap outlived the pool of the change that took its item off: \(report.counts)")
        let tapWentAfter = Date().timeIntervalSince(drained)
        XCTAssertTrue(eventually { following.item == nil }, "the item taken off outlived the pool of the change that took it off")
        let itemWentAfter = Date().timeIntervalSince(drained)
        print("B67 tap: 0.3 s after its item was taken off, inside the change's pool, the item was \(keptInThePool.item ? "kept" : "gone") and the tap \(keptInThePool.tapFinalized ? "finalized" : "not finalized"); after the pool drained, the tap was finalized within \(String(format: "%.3f", tapWentAfter)) s and the item gone within \(String(format: "%.3f", itemWentAfter)) s")
        assertBothQueuedItemsKeepTheirTaps(queue, playback)
    }

    /// A player the watchdog lets go of as stuck (B07) has its tap taken out
    /// of its item's mix once it answers its pause on its own queue, as a
    /// stop takes it out, so the tap's rendering ends: a player let go of
    /// with its tap in the mix went on rendering through it and never
    /// unprepared it.
    func testAPlayerLetGoOfAsStuckEndsItsTapsRendering() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        // The watchdog's limits, shortened as PlaybackWatchdogTests shortens
        // them, so that it judges the play within two seconds.
        playback.stallRecoveryTimeout = 1
        playback.stallLimit = 0.5
        playback.progressCheckInterval = 0.1
        playback.setPitch(1.5)
        XCTAssertTrue(playback.load(url: try silentFile(named: "14.wav", lasting: 10)))
        let tap = try XCTUnwrap(playback._playerItemForTesting.flatMap(playback._pitchTapForTesting(of:)))
        try assertMixNamesItsAudioTrack(playback)
        let letGo = expectation(description: "the stuck player was let go of on its own queue")
        playback._stuckPlayerLetGoForTesting = { _ in letGo.fulfill() }
        XCTAssertTrue(playback.play())
        spinMainRunLoop(for: 1)

        // The service reads a clock that stands still from here on, so its
        // watchdog takes the player for stuck.
        playback._frozenPlayerTimeForTesting = 1
        wait(for: [letGo], timeout: 5)

        let counts = countsOnceRenderingEnds(of: tap, after: "the stuck player was let go of")
        XCTAssertGreaterThan(counts.renderedFrames, 0, "\(counts)")
        assertNothingFailed(counts)
    }

    /// A stop lets go of the taps: once its item is gone, each tap is
    /// finalized, its unit freed.
    func testAStopLetsGoOfTheTaps() throws {
        let playback = AudioPlaybackService()
        playback.setPitch(1.5)
        XCTAssertTrue(playback.load(url: try silentFile(named: "11.wav", lasting: 1)))
        let report = try XCTUnwrap(playback._playerItemForTesting.flatMap(playback._pitchTapForTesting(of:))?.report)

        playback.stop()

        XCTAssertTrue(eventually { report.counts.isFinalized }, "\(report.counts)")
    }

    // MARK: - Helpers

    /// Plays `url` on `playback` at the normal pitch, then sets a first pitch
    /// whose tap joins half a second after the file's track loads, as on a
    /// slow machine, so the player is held for it long enough to act on
    /// (`attachPitchTapIfShifted(to:)`). Returns the item playing and the
    /// player, held at rate 0 while the service still plays.
    private func holdForAFirstPitch(
        _ playback: AudioPlaybackService,
        playing url: URL,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> (item: AVPlayerItem, player: AVPlayer) {
        playback._pitchMixDelayForTesting = .milliseconds(500)
        XCTAssertTrue(playback.load(url: url), file: file, line: line)
        XCTAssertTrue(playback.play(), file: file, line: line)
        XCTAssertEqual(playback._playerForTesting?.rate, 1, "the play did not run the player", file: file, line: line)

        playback.setPitch(1.5)
        let item = try XCTUnwrap(playback._playerItemForTesting, file: file, line: line)
        let player = try XCTUnwrap(playback._playerForTesting, file: file, line: line)
        XCTAssertTrue(playback.isPlaying, file: file, line: line)
        XCTAssertEqual(player.rate, 0, "the player ran on while the playing file's tap had yet to join its mix", file: file, line: line)
        XCTAssertNil(item.audioMix, "the tap joined before the test could act while it was held", file: file, line: line)
        return (item, player)
    }

    /// An item the test holds only weakly, so that it keeps neither the item
    /// nor its mix and tap: only the service and the player can. Main-actor
    /// isolated, as an item's mix is.
    @MainActor
    private final class WeakItem {
        weak var item: AVPlayerItem?

        /// Whether the item is still about with a tap in its mix, read in a
        /// pool of its own, so that the read keeps nothing either.
        var mixHoldsATap: Bool {
            autoreleasepool { item?.audioMix?.inputParameters.first?.audioTapProcessor != nil }
        }
    }

    /// Loads `first` at a pitch with `following` named to follow it, and
    /// returns, once the following file is queued behind it with a tap of its
    /// own, the player's queue, that item held weakly, and its tap's report.
    /// The queue's items are read in a pool of their own, so the test keeps
    /// nothing else of the item.
    private func queueAFollowingFileWithATap(
        _ playback: AudioPlaybackService,
        playing first: URL,
        followedBy following: URL,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> (queue: AVQueuePlayer, following: WeakItem, report: AudioPitchTapReport) {
        playback.setPitch(1.5)
        XCTAssertTrue(playback.load(url: first), file: file, line: line)
        playback.setFileAfterCurrent(following)
        let queue = try XCTUnwrap(playback._playerForTesting as? AVQueuePlayer, file: file, line: line)
        // A file named before the first file's length is known waits for it (B67).
        XCTAssertTrue(eventually { playback.duration > 0 }, "the first file's length was never learned", file: file, line: line)
        let held = WeakItem()
        let report = try autoreleasepool { () throws -> AudioPitchTapReport in
            let items = queue.items()
            let item = try XCTUnwrap(items.count == 2 ? items.last : nil, "the file named to follow was not queued", file: file, line: line)
            held.item = item
            return try XCTUnwrap(playback._pitchTapForTesting(of: item), "the file named to follow has no tap", file: file, line: line).report
        }
        return (queue, held, report)
    }

    /// Asserts that `queue` holds two items, the loaded file's and the one
    /// named to follow it last, each with its tap.
    private func assertBothQueuedItemsKeepTheirTaps(
        _ queue: AVQueuePlayer,
        _ playback: AudioPlaybackService,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let items = queue.items()
        XCTAssertEqual(items.count, 2, file: file, line: line)
        XCTAssertEqual(items.compactMap(playback._pitchTapForTesting(of:)).count, 2, file: file, line: line)
    }

    /// Loads a tone lasting `seconds` into `playback` at `pitch`, and returns
    /// its tap. It tells the recording from the silence a player adds (FU47),
    /// and may be played on any Mac, as nobody can hear it: its peak is
    /// 16-bit audio's smallest step, in a muted player at volume 0.
    private func loadQuietTone(
        named name: String,
        lasting seconds: TimeInterval,
        sampleRate: Double = 8_000,
        at pitch: Double,
        into playback: AudioPlaybackService
    ) throws -> AudioPitchTap {
        let url = try temporaryFile(named: name)
        let tone = ToneWriting.Tone(seconds: seconds, frequency: 440, amplitude: 1 / 32_768)
        try ToneWriting.writeWAVE([tone], to: url, sampleRate: sampleRate)
        playback.setVolume(0)
        playback.setPitch(pitch)
        XCTAssertTrue(playback.load(url: url))
        try XCTUnwrap(playback._playerForTesting).isMuted = true
        return try XCTUnwrap(playback._playerItemForTesting.flatMap(playback._pitchTapForTesting(of:)))
    }

    /// Waits until `playback` has run on from `place`, where a seek, the play
    /// after a pause, or a change of speed put it, stops it, and asserts that
    /// the tap got the recording from there on and nothing before it, so that
    /// nothing is lost or heard twice (FU47).
    ///
    /// The player starts the tap's time before the place, 35 ms at a book's
    /// rate and up to 0.14 s at 8 kHz, and gives the tap silence until it is
    /// reached. It tells that time in steps of 12 ms of listening. As it
    /// starts it may leave out one round of the output device, as much as a
    /// call of the tap renders: 20 ms of listening on a Mac with a sound
    /// device, and 86 ms on GitHub's, which has none.
    private func assertTheRecordingGoesOn(
        from place: TimeInterval,
        through tap: AudioPitchTap,
        of playback: AudioPlaybackService,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let speed = playback.playbackSpeed
        let item = try XCTUnwrap(playback._playerItemForTesting, file: file, line: line)
        var clock = place, lowestPlace = place
        let ranOn = eventually(within: 1.5) {
            clock = item.currentTime().seconds
            lowestPlace = min(lowestPlace, playback.currentTime)
            return clock > place + 0.6 * speed
        }
        XCTAssertTrue(ranOn, "the player's clock came from \(place) to \(clock) only", file: file, line: line)
        XCTAssertEqual(lowestPlace, place, "a place reported lay before the one it went on from", file: file, line: line)

        let counts = finishedCounts(of: tap, stopping: playback)
        assertNothingFailed(counts, file: file, line: line)
        XCTAssertGreaterThan(counts.furthestTime, clock, "\(counts)", file: file, line: line)
        let jump = try XCTUnwrap(counts.latestJumpTarget, "\(counts)", file: file, line: line) - place
        XCTAssertGreaterThan(jump, -0.3 * speed, "the tap's time went on \(jump) s from \(place)", file: file, line: line)
        #if DEBUG
        let sound = try XCTUnwrap(counts.soundAfterJump, "\(counts)", file: file, line: line) - place
        let round = Double(counts.renderedFrames) / Double(max(counts.renderedCalls, 1)) / counts.sampleRate
        XCTAssertTrue((-0.02 * speed...(round + 0.03) * speed).contains(sound), "the recording went on \(sound) s from \(place), rounds of \(round) s", file: file, line: line)
        // Where each began, for the log, as it differs from Mac to Mac.
        print("FU47 from \(place) at \(counts.sampleRate) Hz, speed \(speed): recordingMs=\(milliseconds(sound)) tapMs=\(milliseconds(jump)) tapAheadOfClockMs=\(milliseconds(counts.furthestTime - clock)) \(counts)")
        #endif
    }

    /// A seek writes its place synchronously, even when the target
    /// hasn't changed. No periodic tick can intervene in this main turn.
    private func seekTargets(of playback: AudioPlaybackService, during action: () -> Void) -> [TimeInterval] {
        var targets: [TimeInterval] = []
        let observer = playback.$currentTime.dropFirst().sink { targets.append($0) }
        action()
        observer.cancel()
        return targets
    }

    /// Milliseconds in the test log, preserving the sign of overlaps.
    private func milliseconds(_ seconds: Double) -> String {
        String(format: "%.2f", seconds * 1_000)
    }

    /// A silent file named `name`, lasting `seconds`, in a folder of the
    /// test's own, removed after the test.
    private func silentFile(named name: String, lasting seconds: TimeInterval) throws -> URL {
        let url = try temporaryFile(named: name)
        try AudioTestFixtures.writeSilence(to: url, duration: seconds)
        return url
    }

    /// Where a file named `name` may be written: in a folder of the test's
    /// own, removed after the test.
    private func temporaryFile(named name: String) throws -> URL {
        let folder = try AudioTestFixtures.makeTemporaryDirectory()
        addTeardownBlock {
            try? FileManager.default.removeItem(at: folder)
        }
        return folder.appendingPathComponent(name)
    }

    /// Asserts that the loaded file's item gets an audio mix, a moment after
    /// its tap, with the tap on the item's audio track.
    private func assertMixNamesItsAudioTrack(
        _ playback: AudioPlaybackService,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let item = try XCTUnwrap(playback._playerItemForTesting, file: file, line: line)
        XCTAssertTrue(eventually { item.audioMix != nil }, "the tap never joined the item's mix", file: file, line: line)
        let parameters = try XCTUnwrap(item.audioMix?.inputParameters.first, file: file, line: line)
        XCTAssertNotNil(parameters.audioTapProcessor, file: file, line: line)
        waitUntilReady(item, file: file, line: line)
        let audioTrack = item.tracks.compactMap(\.assetTrack).first { $0.mediaType == .audio }
        XCTAssertEqual(parameters.trackID, try XCTUnwrap(audioTrack, file: file, line: line).trackID, file: file, line: line)
    }

    /// Stops `playback` and returns `tap`'s counts once its rendering ends
    /// (`countsOnceRenderingEnds(of:after:)`). A stop takes the tap out of
    /// its item's mix, which ends the rendering within 50 ms (measured).
    private func finishedCounts(of tap: AudioPitchTap, stopping playback: AudioPlaybackService) -> AudioPitchTapCounts {
        playback.stop()
        return countsOnceRenderingEnds(of: tap, after: "the stop")
    }

    /// Waits for `tap`'s rendering to end, when its report is published,
    /// and returns its counts; `cause` names what should have ended it.
    private func countsOnceRenderingEnds(of tap: AudioPitchTap, after cause: String) -> AudioPitchTapCounts {
        let report = tap.report
        let ended = eventually { report.counts.renderingHasEnded }
        // A rendering's counts are published as it ends, so with no end they
        // are as its prepare left them, whatever process did since.
        XCTAssertTrue(
            ended,
            "the tap's rendering never ended after \(cause), or never began; its counts as last published: \(report.counts)"
        )
        return report.counts
    }

    /// The player's own clock, in seconds into the loaded file, read from
    /// the player rather than the service, which publishes its position four
    /// times a second.
    private func playerClock(of playback: AudioPlaybackService) throws -> TimeInterval {
        CMTimeGetSeconds(try XCTUnwrap(playback._playerForTesting).currentTime())
    }

    /// Asserts that `counts` holds no failure: no fetch or render failed, no
    /// prepare was bypassed, and the unit pulled each call's audio once.
    private func assertNothingFailed(_ counts: AudioPitchTapCounts, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(
            [counts.bypassedPrepares, counts.failedFetches, counts.failedRenders, counts.shortPulls, counts.unpulledFetches],
            [0, 0, 0, 0, 0],
            "\(counts)",
            file: file,
            line: line
        )
    }
}
