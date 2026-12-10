import AVFoundation
import XCTest
@testable import TextMouth

/// The pitch tap in the player (FR81), with silent files only: an item made
/// at a pitch gets a tap in its audio mix, on its audio track, and the tap
/// renders while the player plays on across a queue change, a seek, a pause
/// and a resume, and a change of speed. A tap's report, published as each
/// rendering ends, says what it did; the pitch itself is measured offline
/// (`AudioPitchTapTests`), as these files hold nothing to measure.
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

    /// The file queued behind the loaded one has a tap of its own, and once
    /// the player rolls on into it, that tap renders it; the first file's tap
    /// rendered it to its end.
    func testTheFollowingFileRendersThroughItsOwnTapOnceTheQueueMovesOn() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        playback.setPitch(0.75)
        XCTAssertTrue(playback.load(url: try silentFile(named: "03.wav", lasting: 1)))
        XCTAssertTrue(playback.play())
        playback.setFileAfterCurrent(try silentFile(named: "04.wav", lasting: 3))
        let player = try XCTUnwrap(playback._playerForTesting as? AVQueuePlayer)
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
        XCTAssertGreaterThan(first.furthestTime, 0.9, "the first file's tap rendered it to its end: \(first)")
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

    // MARK: - Moving and Pausing

    /// A seek empties the tap's unit, counted where it landed, and the tap
    /// renders on from there.
    func testASeekEmptiesTheUnitAndTheTapRendersOnFromThere() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        playback.setPitch(1.5)
        XCTAssertTrue(playback.load(url: try silentFile(named: "05.wav", lasting: 5)))
        let tap = try XCTUnwrap(playback._playerItemForTesting.flatMap(playback._pitchTapForTesting(of:)))
        XCTAssertTrue(playback.play())
        spinMainRunLoop(for: 1)

        playback.seek(to: 3)
        spinMainRunLoop(for: 1)

        let counts = finishedCounts(of: tap, stopping: playback)
        XCTAssertGreaterThanOrEqual(counts.resets, 1, "\(counts)")
        XCTAssertEqual(try XCTUnwrap(counts.latestJumpTarget, "\(counts)"), 3, accuracy: 0.3, "\(counts)")
        XCTAssertGreaterThan(counts.furthestTime, 3.5, "\(counts)")
        assertNothingFailed(counts)
    }

    /// After a pause and a resume the tap renders on past the place paused
    /// at.
    func testThePlayAfterAPauseRendersOnThroughTheTap() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        playback.setPitch(0.5)
        XCTAssertTrue(playback.load(url: try silentFile(named: "06.wav", lasting: 5)))
        let tap = try XCTUnwrap(playback._playerItemForTesting.flatMap(playback._pitchTapForTesting(of:)))
        XCTAssertTrue(playback.play())
        spinMainRunLoop(for: 1)

        playback.pause()
        spinMainRunLoop(for: 0.5)
        let pausedAt = playback.currentTime
        XCTAssertTrue(playback.resume())
        spinMainRunLoop(for: 1.2)

        let counts = finishedCounts(of: tap, stopping: playback)
        XCTAssertGreaterThan(counts.furthestTime, pausedAt + 0.5, "paused at \(pausedAt): \(counts)")
        assertNothingFailed(counts)
    }

    /// A change of speed with a pitch set leaves the pitch to the tap and the
    /// speed to the player: the tap renders on, at twice the item's time
    /// once the speed is doubled, and its unit keeps its pitch.
    func testASpeedChangeKeepsTheTapRenderingAtItsPitch() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        playback.setPitch(1.5)
        XCTAssertTrue(playback.load(url: try silentFile(named: "07.wav", lasting: 6)))
        let tap = try XCTUnwrap(playback._playerItemForTesting.flatMap(playback._pitchTapForTesting(of:)))
        XCTAssertTrue(playback.play())
        spinMainRunLoop(for: 0.8)

        let changedAt = playback.currentTime
        playback.setSpeed(2)
        spinMainRunLoop(for: 1.2)

        XCTAssertEqual(tap.pitchInCents, AudioEngineService.pitchCents(for: 1.5), accuracy: 0.01)
        let counts = finishedCounts(of: tap, stopping: playback)
        XCTAssertGreaterThan(counts.furthestTime, changedAt + 1.6, "changed at \(changedAt): \(counts)")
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
        XCTAssertTrue(eventually { CMTimeGetSeconds(player.currentTime()) > 0.1 }, "the player's clock never moved")
        let item = try XCTUnwrap(playback._playerItemForTesting)
        XCTAssertNil(playback._pitchTapForTesting(of: item))

        playback.setPitch(1.5)
        let tap = try XCTUnwrap(playback._pitchTapForTesting(of: item))
        try assertMixNamesItsAudioTrack(playback)
        let clockWithTheTap = try playerClock(of: playback)
        spinMainRunLoop(for: 1.5)

        // The tap joins without stopping the clock: one before the player's
        // effects held it still for about 1.4 seconds.
        let moved = try playerClock(of: playback) - clockWithTheTap
        XCTAssertGreaterThan(moved, 0.75, "the player's clock moved \(moved) seconds in 1.5 seconds after the tap joined")
        let counts = finishedCounts(of: tap, stopping: playback)
        XCTAssertGreaterThan(counts.renderedFrames, 0, "\(counts)")
        assertNothingFailed(counts)
    }

    // MARK: - A First Pitch Set Just After a Play (B63)

    /// A pitch first set away from 1 in the first quarter second of a play
    /// gives the playing file a tap that joins a running player, which the
    /// hold of a play cannot cover (`runAtPlaybackSpeed()`). Every such tap
    /// must be called, and the player's clock must run on (B63): B62's
    /// harness saw a mix that joined 0.2 seconds after the player ran leave
    /// its tap uncalled in 3 of 11 plays.
    func testAPitchFirstSetInAPlaysFirstQuarterSecondReachesTheFileEveryTime() throws {
        try assertEveryFirstPitchSetReachesTheFile(after: [0, 0.05, 0.1, 0.15, 0.2, 0.25], rounds: 4, fileNamed: "16.wav")
    }

    /// As the test before, for a pitch first set in the second quarter
    /// second of a play, as the player's clock starts to move.
    func testAPitchFirstSetInAPlaysSecondQuarterSecondReachesTheFileEveryTime() throws {
        try assertEveryFirstPitchSetReachesTheFile(after: [0.3, 0.35, 0.4, 0.45, 0.5], rounds: 4, fileNamed: "17.wav")
    }

    /// As the tests before, closer together in the window B62's harness
    /// found, 0.1 to 0.3 seconds after the play.
    func testMeasureAPitchFirstSetInTheWindowB62Found() throws {
        try assertEveryFirstPitchSetReachesTheFile(
            after: [0.1, 0.12, 0.14, 0.16, 0.18, 0.2, 0.22, 0.24, 0.26, 0.28, 0.3], rounds: 3, fileNamed: "18.wav"
        )
    }

    /// As the tests before, with the next file named to follow just after
    /// the play, as the reader names it at each Play of a multi-file book
    /// (`setFileAfterCurrent(_:)`): the first pitch set gives both items a
    /// tap at once. B62's stall on GitHub's runner had a file queued behind.
    func testMeasureAPitchFirstSetWithTheNextFileQueuedBehind() throws {
        try assertEveryFirstPitchSetReachesTheFile(
            after: [0, 0.05, 0.1, 0.15, 0.2, 0.25, 0.3, 0.35, 0.4, 0.45, 0.5], rounds: 3, fileNamed: "19.wav", followedBy: "20.wav"
        )
    }

    /// A change of pitch reaches every tap, the loaded file's and the
    /// following file's; back at the normal pitch each keeps its tap, its
    /// unit at 0 cents, rather than jump the audio by the unit's latency.
    func testAPitchChangeReachesEveryTapAndTheNormalPitchKeepsThem() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        playback.setPitch(1.5)
        XCTAssertTrue(playback.load(url: try silentFile(named: "09.wav", lasting: 2)))
        playback.setFileAfterCurrent(try silentFile(named: "10.wav", lasting: 2))
        let items = try XCTUnwrap(playback._playerForTesting as? AVQueuePlayer).items()
        XCTAssertEqual(items.count, 2)
        let taps = items.compactMap(playback._pitchTapForTesting(of:))
        XCTAssertEqual(taps.count, 2)

        playback.setPitch(0.5)
        XCTAssertEqual(taps.map(\.pitchInCents), [-1_200, -1_200])

        playback.setPitch(1)
        XCTAssertEqual(taps.map(\.pitchInCents), [0, 0])
        XCTAssertEqual(items.compactMap(playback._pitchTapForTesting(of:)).count, 2)
    }

    /// A file named to follow and named again, as each Play in a chapter of
    /// a multi-file audiobook names it, lets go of the tap of the item it
    /// took off the queue: that tap is finalized, its unit freed, while the
    /// two items queued keep theirs. Kept, a tap and its unit piled up at
    /// each Play until the player went.
    func testAFileNamedAgainLetsGoOfTheTapOfTheItemItTookOff() throws {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        playback.setPitch(1.5)
        XCTAssertTrue(playback.load(url: try silentFile(named: "12.wav", lasting: 2)))
        let following = try silentFile(named: "13.wav", lasting: 2)
        playback.setFileAfterCurrent(following)
        let queue = try XCTUnwrap(playback._playerForTesting as? AVQueuePlayer)
        // The test keeps the report alone, never the item taken off, so
        // nothing but the service can keep its tap.
        let report = try autoreleasepool {
            try XCTUnwrap(queue.items().last.flatMap(playback._pitchTapForTesting(of:))).report
        }

        playback.setFileAfterCurrent(following)

        let items = queue.items()
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items.compactMap(playback._pitchTapForTesting(of:)).count, 2)
        XCTAssertTrue(eventually { report.counts.isFinalized }, "\(report.counts)")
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

    /// A silent file named `name`, lasting `seconds`, in a folder of the
    /// test's own, removed after the test.
    private func silentFile(named name: String, lasting seconds: TimeInterval) throws -> URL {
        let folder = try AudioTestFixtures.makeTemporaryDirectory()
        addTeardownBlock {
            try? FileManager.default.removeItem(at: folder)
        }
        let url = folder.appendingPathComponent(name)
        try AudioTestFixtures.writeSilence(to: url, duration: seconds)
        return url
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
        let ended = eventually { report.counts.prepares > 0 && report.counts.unprepares == report.counts.prepares }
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

    // MARK: - Helpers for a First Pitch Set Just After a Play (B63)

    /// One play of a silent file whose first pitch away from 1 was set a
    /// moment after the play began: when it was set, what the player's clock
    /// did in the watch after it, and what the tap the pitch made did.
    private struct FirstPitchSetPlay: CustomStringConvertible {
        /// How long the player's clock is watched after the pitch is set.
        static let watch: TimeInterval = 1.5
        /// The least the clock moves in the watch unless the player stalls:
        /// a player started afresh moves its clock about 0.4 seconds after it
        /// runs, and B62's own test of a pitch set while a file plays asks
        /// for 0.75 seconds in 1.5.
        static let leastMove: TimeInterval = 0.5

        /// The moment asked for, in seconds after the play, and the moment
        /// the pitch was set, as the run loop let it.
        let delay: TimeInterval
        let setAt: TimeInterval
        /// The player's clock as the pitch was set.
        let clockAtSet: TimeInterval
        /// How far the clock moved in the watch, and how long after the set
        /// it first stood 50 ms past where it stood then, or nil if it never
        /// did: the time the listener waited for the audio to go on.
        let clockMoved: TimeInterval
        let clockWentOnAfter: TimeInterval?
        /// Whether the tap's rendering ended once the player was stopped, and
        /// the tap's counts as last published.
        let renderingEnded: Bool
        let counts: AudioPitchTapCounts

        /// Whether the tap rendered any of the file.
        var tapWasCalled: Bool { counts.renderedCalls > 0 }
        /// Whether the clock barely moved in the watch.
        var stalled: Bool { clockMoved < Self.leastMove }
        /// Whether the play went as it must: its tap called and its clock
        /// running on.
        var wentWell: Bool { tapWasCalled && !stalled }

        /// The play on one line of numbers, for the log and a failure.
        var description: String {
            let wentOn = clockWentOnAfter.map(Self.fixed) ?? "never"
            return "delay \(Self.fixed(delay)) s, set at \(Self.fixed(setAt)) s, clock at set \(Self.fixed(clockAtSet)) s, "
                + "clock moved \(Self.fixed(clockMoved)) s, went on after \(wentOn) s, rendering ended \(renderingEnded); \(counts)"
        }

        /// `value` with three decimals.
        static func fixed(_ value: Double) -> String {
            String(format: "%.3f", value)
        }
    }

    /// Plays a silent file `rounds` times for each of `delays`, each play on
    /// a new service at the normal pitch, sets the pitch to 1.5 that many
    /// seconds after the play, and asserts that every tap so made was called
    /// with the player's clock running on (B63). Each play is printed to the
    /// log, with a line of totals by delay, so a run that passes still gives
    /// its numbers.
    ///
    /// With `followingName`, a second silent file of that name is named to
    /// follow each play just after it begins, as the reader names the next
    /// file of a multi-file book.
    private func assertEveryFirstPitchSetReachesTheFile(
        after delays: [TimeInterval],
        rounds: Int,
        fileNamed name: String,
        followedBy followingName: String? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let url = try silentFile(named: name, lasting: 3)
        let following = try followingName.map { try silentFile(named: $0, lasting: 3) }
        var plays: [FirstPitchSetPlay] = []
        for _ in 0..<rounds {
            for delay in delays {
                plays.append(try firstPitchSetPlay(of: url, followedBy: following, after: delay))
            }
        }
        let label = "B63 \(name) \(following == nil ? "alone" : "with a file queued behind")"
        for play in plays {
            print("\(label) play: \(play)")
        }
        let totals = delays.map { delay -> String in
            let atDelay = plays.filter { $0.delay == delay }
            let uncalled = atDelay.filter { !$0.tapWasCalled }.count
            let stalled = atDelay.filter(\.stalled).count
            return "\(FirstPitchSetPlay.fixed(delay)) s: \(atDelay.count) plays, \(uncalled) uncalled, \(stalled) stalled"
        }
        let failed = plays.filter { !$0.wentWell }
        let summary = "\(label): \(plays.count) plays, \(failed.count) went wrong; " + totals.joined(separator: "; ")
        print(summary)
        XCTAssertTrue(
            failed.isEmpty,
            "\(summary). The plays that went wrong: " + failed.map(\.description).joined(separator: " | "),
            file: file,
            line: line
        )
    }

    /// One play of `url` on a new service at the normal pitch, with the pitch
    /// set to 1.5 `delay` seconds after the play, and the player's clock
    /// watched for `FirstPitchSetPlay.watch` after that. The player is then
    /// stopped, which takes the tap out of its item's mix, and the tap's
    /// counts are read once its rendering ends, or after two seconds when it
    /// never began. With `following`, that file is named to follow just after
    /// the play, so the pitch gives its item a tap too.
    private func firstPitchSetPlay(
        of url: URL,
        followedBy following: URL?,
        after delay: TimeInterval
    ) throws -> FirstPitchSetPlay {
        let playback = AudioPlaybackService()
        defer { playback.stop() }
        XCTAssertTrue(playback.load(url: url))
        let item = try XCTUnwrap(playback._playerItemForTesting)
        let player = try XCTUnwrap(playback._playerForTesting)
        XCTAssertTrue(playback.play())
        let played = Date()
        if let following {
            playback.setFileAfterCurrent(following)
        }
        if delay > 0 {
            spinMainRunLoop(for: delay)
        }
        let setAt = Date().timeIntervalSince(played)
        let clockAtSet = CMTimeGetSeconds(player.currentTime())
        playback.setPitch(1.5)
        let tap = try XCTUnwrap(playback._pitchTapForTesting(of: item))

        let set = Date()
        var clockWentOnAfter: TimeInterval?
        while Date().timeIntervalSince(set) < FirstPitchSetPlay.watch {
            spinMainRunLoop(for: 0.01)
            if clockWentOnAfter == nil, CMTimeGetSeconds(player.currentTime()) > clockAtSet + 0.05 {
                clockWentOnAfter = Date().timeIntervalSince(set)
            }
        }
        let clockMoved = CMTimeGetSeconds(player.currentTime()) - clockAtSet

        playback.stop()
        let report = tap.report
        // The condition `countsOnceRenderingEnds(of:after:)` waits on, with a
        // shorter limit, since a tap never prepared waits it out.
        let renderingEnded = eventually(within: 2) {
            report.counts.prepares > 0 && report.counts.unprepares == report.counts.prepares
        }
        return FirstPitchSetPlay(
            delay: delay,
            setAt: setAt,
            clockAtSet: clockAtSet,
            clockMoved: clockMoved,
            clockWentOnAfter: clockWentOnAfter,
            renderingEnded: renderingEnded,
            counts: report.counts
        )
    }
}
