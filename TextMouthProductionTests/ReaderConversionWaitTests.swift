import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// A Play that must wait for its book's audio to be converted starts the book
/// once that is done (FU81), unless something said meanwhile that the listener
/// no longer wants it, and the conversion can be cancelled (FR118).
///
/// Nothing here is heard or decoded: the "Opus" is a made header, and what
/// converts it copies silent AAC (`OpusConversionTestCase`). Each conversion
/// waits for the test to let it finish.
@MainActor
final class ReaderConversionWaitTests: OpusConversionTestCase {
    /// What VoiceOver hears as Play begins to wait.
    private static let starts = "Converting this book's audio. The book starts when that finishes."
    /// What it hears once a book nobody waits for any more is converted.
    private static let ready = "“Slipway” is ready to play."
    /// What it hears once the conversion was cancelled.
    private static let cancelled = "Conversion cancelled. “Slipway” is unchanged."

    // MARK: - The Book Starts

    /// Play pressed once: the reader shows Playing and says what it does,
    /// plays nothing until the audio is converted, and then plays it from its
    /// place, with no further word.
    func testTheBookStartsAtItsPlaceOnceItsAudioIsReady() async throws {
        let scene = try await makeScene("Wait Starts")

        scene.reader.play()

        XCTAssertTrue(scene.reader.isWaitingForConversion)
        XCTAssertTrue(scene.reader.isCurrentlyPlaying)
        XCTAssertFalse(scene.reader.isCurrentlyPaused)
        XCTAssertNil(scene.reader.audioPlaybackService.loadedURL, "Something was handed to the player")
        XCTAssertEqual(scene.reader.currentCharacterOffset, 5)

        try scene.finishConversion()
        await waitForConversion(of: scene.book, in: scene.world)

        XCTAssertFalse(scene.reader.isWaitingForConversion)
        XCTAssertEqual(scene.reader.audioPlaybackService.loadedURL?.lastPathComponent, "Slipway.m4a", "The book did not start")
        XCTAssertEqual(scene.heard(), [Self.starts])
        XCTAssertNil(scene.reader.errorMessage)
        scene.reader.stop()
    }

    /// While it waits, VoiceOver hears a quarter, a half, and three quarters,
    /// each once, and only the furthest of two passed at once.
    func testTheMilestonesAreHeardOnce() async throws {
        let scene = try await makeScene("Wait Milestones")
        scene.reader.play()
        await waitUntilConverting(scene.book, in: scene.world)

        for bytes: Int64 in [100, 260, 300, 800, 900] {
            scene.conversion.reach(bytes: bytes, of: 1_000)
        }

        XCTAssertEqual(scene.heard(), [Self.starts, "25 percent converted", "75 percent converted"])
        scene.reader.stop()
        try scene.finishConversion()
        await waitForConversion(of: scene.book, in: scene.world)
    }

    /// A Play during a conversion that is under way already says how far it
    /// is, and a book behind another says which it waits for.
    func testPlaySaysHowFarTheConversionIsOrWhichBookIsAhead() async throws {
        let scene = try await makeScene("Wait Behind")
        scene.reader.play()
        await waitUntilConverting(scene.book, in: scene.world)
        scene.reader.pause()
        scene.conversion.reach(bytes: 420, of: 1_000)
        scene.reader.togglePlayPause()
        XCTAssertEqual(
            scene.heard().last,
            "Converting this book's audio, 42 percent done. The book starts when that finishes."
        )

        let (second, file) = try makeBook("Breakwater.m4a", from: scene.aac, in: scene.world)
        try Self.opus.write(to: file)
        let behind = scene.world.openReader(for: second, nowPlaying: scene.nowPlaying)
        await waitForReaderToLoadYielding(behind)
        behind.play()
        XCTAssertEqual(
            scene.heard().last,
            "This book's audio will be converted after that of “Slipway”. The book starts when that finishes."
        )

        // One whose turn has not come is cancelled at once, and the other goes on.
        scene.world.library.cancelConversion(ofBook: second.id)
        XCTAssertFalse(scene.conversion.isConverting(second.id))
        XCTAssertFalse(behind.isCurrentlyPlaying)
        XCTAssertTrue(scene.conversion.isConverting(scene.book.id))
        XCTAssertEqual(try Data(contentsOf: file), Self.opus)
        await waitUntilHeard(OggConversionWording.cancelled(title: "Breakwater"), after: scene.mark)
        try scene.finishConversion()
        await waitForConversion(of: scene.book, in: scene.world)
    }

    // MARK: - The Book Doesn't Start

    /// Whatever pauses, stops, or closes a book that plays keeps one that
    /// waits from starting: the conversion goes on, nothing reaches the
    /// player, and VoiceOver hears once that the book can be played.
    func testTheBookDoesNotStartOnceSomethingStoppedIt() async throws {
        preserveSleepTimers()
        let cases: [(name: String, act: @MainActor (Scene) async throws -> Void)] = [
            ("Pause", { $0.reader.pause() }),
            ("Play/Pause", { $0.reader.togglePlayPause() }),
            ("Stop", { $0.reader.stop() }),
            ("its window closes", { $0.reader.close() }),
            // The AirPods taken out, a recording that begins, and Release
            // Media Controls pause every book that counts as playing.
            ("the system pauses every book", { XCTAssertEqual($0.nowPlaying.pauseEveryPlayingReader(), 1) }),
            ("another book starts", { scene in
                let other = try scene.world.makeSilentAudioBook(title: "Towpath", trackDurations: [0.2])
                let reader = scene.world.openReader(for: other, nowPlaying: scene.nowPlaying)
                await self.waitForReaderToLoadYielding(reader)
                reader.play()
                reader.stop()
            }),
            ("the sleep timer runs out", { scene in
                scene.world.settings.sleepFadeOutDuration = 0
                scene.reader.startSleepTimer(duration: .minutes(5))
                scene.reader.sleepTimerService._expireForTesting()
            }),
        ]
        for (name, act) in cases {
            let scene = try await makeScene("Wait Stopped")
            scene.reader.play()
            XCTAssertTrue(scene.reader.isWaitingForConversion, name)

            try await act(scene)
            XCTAssertFalse(scene.reader.isWaitingForConversion, name)
            try scene.finishConversion()
            await waitForConversion(of: scene.book, in: scene.world)
            await waitUntilHeard(Self.ready, after: scene.mark, name)

            XCTAssertNil(scene.reader.audioPlaybackService.loadedURL, "\(name): the book started unasked")
            XCTAssertEqual(scene.heard().filter { $0 == Self.ready }.count, 1, name)
            XCTAssertEqual(try Data(contentsOf: scene.file), scene.aac, name)
        }
    }

    /// A sheet over the reader's window, a Go To field being typed in, and a
    /// locked Mac each keep the book from talking: it is paused, and VoiceOver
    /// hears that it can be played. A minimized window doesn't: the book was
    /// asked for, and is heard without its window.
    func testTheBookDoesNotStartOverASheetOrOnALockedMac() async throws {
        var sheet = NextBookWindowStanding.onScreen, typing = sheet, locked = sheet, minimized = sheet
        sheet.hasSheet = true
        typing.fieldIsBeingEdited = true
        locked.screenIsLocked = true
        minimized.isVisible = false
        minimized.isMiniaturized = true
        for (name, standing, starts) in [
            ("a sheet", sheet, false), ("typing", typing, false), ("locked", locked, false), ("minimized", minimized, true),
        ] {
            let scene = try await makeScene("Wait Covered")
            scene.reader.play()
            await waitUntilConverting(scene.book, in: scene.world)

            scene.reader.windowStandingOverride = standing
            try scene.finishConversion()
            await waitForConversion(of: scene.book, in: scene.world)

            XCTAssertEqual(scene.reader.audioPlaybackService.loadedURL != nil, starts, name)
            XCTAssertEqual(scene.reader.isCurrentlyPaused, !starts, name)
            XCTAssertFalse(scene.reader.isWaitingForConversion, name)
            if !starts {
                await waitUntilHeard(Self.ready, after: scene.mark, name)
            }
            XCTAssertEqual(scene.heard(), starts ? [Self.starts] : [Self.starts, Self.ready], name)
            scene.reader.stop()
        }
    }

    /// After half a minute in which TextMouth could not run, as on a Mac that
    /// slept, the book doesn't start by itself: the reader is paused,
    /// VoiceOver says why, and the conversion goes on.
    func testTheBookDoesNotStartAfterTheMacSlept() async throws {
        let scene = try await makeScene("Wait Asleep")
        var time = ContinuousClock.now
        scene.conversion.now = { time }
        scene.conversion.lookInterval = .milliseconds(20)
        scene.reader.play()
        await waitUntilConverting(scene.book, in: scene.world)

        time = time.advanced(by: .seconds(30))

        let isPaused = await eventually(timeout: 10) { scene.reader.isCurrentlyPaused }
        XCTAssertTrue(isPaused, "The reader still waits")
        let words = OggConversionWording.stoodStill(title: "Slipway")
        await waitUntilHeard(words, after: scene.mark)
        try scene.finishConversion()
        await waitForConversion(of: scene.book, in: scene.world)
        XCTAssertNil(scene.reader.audioPlaybackService.loadedURL, "The book started unasked")
        XCTAssertEqual(scene.heard().filter { $0 == words }.count, 1)
    }

    /// A sleep noticed only as the conversion ends keeps the book from
    /// starting too, and VoiceOver hears one sentence, that it can be played.
    func testASleepNoticedAtTheEndIsNotToldOfTwice() async throws {
        let scene = try await makeScene("Wait Asleep at the End")
        var time = ContinuousClock.now
        scene.conversion.now = { time }
        scene.conversion.lookInterval = .seconds(600)
        scene.reader.play()
        await waitUntilConverting(scene.book, in: scene.world)

        time = time.advanced(by: .seconds(30))
        try scene.finishConversion()
        await waitForConversion(of: scene.book, in: scene.world)

        await waitUntilHeard(Self.ready, after: scene.mark)
        XCTAssertEqual(scene.heard(), [Self.starts, Self.ready])
        XCTAssertTrue(scene.reader.isCurrentlyPaused)
        XCTAssertNil(scene.reader.audioPlaybackService.loadedURL, "The book started unasked")
    }

    /// A reader whose book waits behind another's hears its own book named.
    func testAfterASleepTheBookThatWaitsIsNamed() async throws {
        let scene = try await makeScene("Wait Asleep Behind")
        var time = ContinuousClock.now
        scene.conversion.now = { time }
        scene.conversion.lookInterval = .milliseconds(20)
        let ahead = try await convertAnotherBook(in: scene)
        scene.reader.play()

        time = time.advanced(by: .seconds(30))

        let words = OggConversionWording.stoodStill(title: "Slipway")
        await waitUntilHeard(words, after: scene.mark)
        XCTAssertTrue(scene.reader.isCurrentlyPaused)
        try scene.finishConversion()
        await waitForConversion(of: ahead, in: scene.world)
        await waitForConversion(of: scene.book, in: scene.world)
        XCTAssertNil(scene.reader.audioPlaybackService.loadedURL, "The book started unasked")
    }

    // MARK: - Cancel

    /// Cancel leaves the book as it was, with no hidden file, and says so
    /// once; the reader stops at its place, and the next Play converts the
    /// book again and starts it.
    func testCancelLeavesTheBookAsItWasAndTheNextPlayConvertsItAgain() async throws {
        let scene = try await makeScene("Wait Cancel")
        scene.reader.play()
        await waitUntilConverting(scene.book, in: scene.world)

        scene.world.library.cancelConversionUnderWay()

        XCTAssertFalse(scene.reader.isWaitingForConversion)
        XCTAssertFalse(scene.reader.isCurrentlyPlaying)
        await waitForConversion(of: scene.book, in: scene.world)
        await waitUntilHeard(Self.cancelled, after: scene.mark)
        XCTAssertEqual(scene.heard(), [Self.starts, Self.cancelled])
        XCTAssertEqual(try Data(contentsOf: scene.file), Self.opus)
        XCTAssertEqual(hiddenFiles(beside: scene.file), [])
        XCTAssertEqual(scene.world.library.bookByID(scene.book.id)?.filePath, scene.book.filePath)
        XCTAssertEqual(scene.reader.currentCharacterOffset, 5)
        XCTAssertNil(scene.world.library.errorMessage)

        try scene.finishConversion()
        scene.reader.play()
        await waitForConversion(of: scene.book, in: scene.world)
        XCTAssertNotNil(scene.reader.audioPlaybackService.loadedURL, "The next Play did not start the book")
        XCTAssertEqual(try Data(contentsOf: scene.file), scene.aac)
        scene.reader.stop()
    }

    /// A Play while the cancelled conversion still clears up waits for the
    /// next one, which starts the book. It counts from the beginning again,
    /// and nothing says that the conversion was cancelled.
    func testAPlayRightAfterCancelStartsTheBook() async throws {
        let scene = try await makeScene("Wait Replay")
        scene.reader.play()
        await waitUntilConverting(scene.book, in: scene.world)
        scene.conversion.reach(bytes: 420, of: 1_000)
        let overlay = LibraryWindowView.conversionProgressOverlay(for: scene.conversion, in: scene.world.library)
        let cancel = try XCTUnwrap(overlay.onCancel)

        cancel()
        scene.reader.play()
        // A second press on the departing overlay must not reach the new Play, even for the very same book.
        cancel()

        XCTAssertTrue(scene.reader.isWaitingForConversion)
        try scene.finishConversion()
        await waitForConversion(of: scene.book, in: scene.world)
        XCTAssertNotNil(scene.reader.audioPlaybackService.loadedURL, "The cancelled conversion's end stopped the new Play")
        XCTAssertEqual(scene.heard(), [Self.starts, "25 percent converted", Self.starts])
        scene.reader.stop()
    }

    /// A book cancelled while it waits its turn, and played again, starts in
    /// its turn: the end of the one ahead brings the cancelled conversion's
    /// own end, which is no longer anybody's.
    func testABookCancelledInLineAndPlayedAgainStartsInItsTurn() async throws {
        let scene = try await makeScene("Wait Replay Behind")
        _ = try await convertAnotherBook(in: scene)

        scene.reader.play()
        scene.world.library.cancelConversion(ofBook: scene.book.id)
        XCTAssertFalse(scene.reader.isCurrentlyPlaying)
        scene.reader.play()
        try scene.finishConversion()
        await waitForConversion(of: scene.book, in: scene.world)

        XCTAssertNotNil(scene.reader.audioPlaybackService.loadedURL, "The book did not start in its turn")
        scene.reader.stop()
    }

    /// A Cancel that comes once the book is converted, as the end of the
    /// iPhone's system task may, doesn't say that the book is unchanged.
    func testACancelAfterTheEndClaimsNothing() async throws {
        let scene = try await makeScene("Wait Late Cancel")
        try scene.finishConversion()
        scene.reader.play()
        await waitForConversion(of: scene.book, in: scene.world)

        let isUnchanged = await scene.conversion.cancel(scene.book.id).value

        XCTAssertFalse(isUnchanged)
        XCTAssertEqual(try Data(contentsOf: scene.file), scene.aac)
        scene.reader.stop()
    }

    /// A reader whose book left the library while it waited doesn't show
    /// Playing for ever.
    func testAReaderOfARemovedBookWaitsNoMore() async throws {
        let scene = try await makeScene("Wait Removed")
        scene.reader.play()
        await waitUntilConverting(scene.book, in: scene.world)

        scene.world.library.library.books.removeAll { $0.id == scene.book.id }
        try scene.finishConversion()
        await waitForConversion(of: scene.book, in: scene.world)

        XCTAssertFalse(scene.reader.isWaitingForConversion)
        XCTAssertFalse(scene.reader.isCurrentlyPlaying)
        XCTAssertNil(scene.reader.audioPlaybackService.loadedURL)
        XCTAssertEqual(hiddenFiles(beside: scene.file), [])
    }

    /// Cancel during the pass over the library at launch ends the pass and
    /// leaves it for the next launch, every book as it was.
    func testCancelEndsThePassAtLaunchUntilTheNext() async throws {
        let mark = VoiceOverAnnouncer.recordedAnnouncements.count
        let (world, _) = try makeWorld("Wait Launch")
        let (_, first) = try makeBookOfTracks(endingWith: "03.ogg", holding: Self.ogg, in: world)
        let (_, second) = try makeBookOfTracks(endingWith: "03.ogg", holding: Self.ogg, in: world)
        _ = try holdConversions(in: world)
        let preferences = makeSandboxedPreferences("Wait Launch")
        var outcome: LibraryViewModel.OggConversionOutcome?
        world.library.convertOggBooksOnce(preferences: preferences) { outcome = $0 }
        let begun = await eventually(timeout: 30) { world.library.oggConversion.isConverting }
        XCTAssertTrue(begun, "The pass never began")

        world.library.cancelConversionUnderWay()

        let ended = await eventually(timeout: 30) { outcome != nil }
        XCTAssertTrue(ended, "The pass never ended")
        XCTAssertEqual(outcome, LibraryViewModel.OggConversionOutcome(converted: 0, waiting: 2))
        XCTAssertEqual(preferences.integer(forKey: LibraryViewModel.oggAudioConvertedKey(in: preferences)), 0)
        for tracks in [first, second] {
            XCTAssertEqual(OggTestFixtures.names(in: tracks), ["01.wav", "02.m4a", "03.ogg", "manifest.json"])
        }
        await waitUntilHeard(OggConversionWording.cancelled(title: "Harbor Dramas"), after: mark)
    }

    /// The iPhone's system task follows a conversion Play asked for from
    /// beginning to end, and its end by the system cancels the conversion and
    /// says that iOS did it (FU81). The pass at launch has none.
    func testTheSystemsTaskFollowsWhatPlayAskedFor() async throws {
        let scene = try await makeScene("Wait System")
        let system = RecordedTasks()
        let library = scene.world.library
        let task = PhoneConversionTask(tasking: system.tasking) { bookID in
            library.cancelConversion(ofBook: bookID, saying: OggConversionWording.stoppedBySystem(title:))
        }
        scene.conversion.onAskedStep = { task.follow($0, of: library.oggConversion) }

        let unasked = UUID()
        scene.conversion.begin(bookID: unasked, title: "Towpath", tracks: 1)
        scene.conversion.end(bookID: unasked)
        XCTAssertEqual(system.titles, [])

        scene.reader.play()
        await waitUntilConverting(scene.book, in: scene.world)
        XCTAssertEqual(system.titles, ["Converting Audio"])
        system.expire?()

        let words = OggConversionWording.stoppedBySystem(title: "Slipway")
        // The listener's Cancel on the lock screen ends the task this way too,
        // so the words name nobody (FU110).
        XCTAssertFalse(words.contains("iOS"))
        await waitUntilHeard(words, after: scene.mark)
        XCTAssertFalse(scene.reader.isCurrentlyPlaying)
        XCTAssertEqual(system.endings, [false])
        XCTAssertEqual(try Data(contentsOf: scene.file), Self.opus)
    }

    /// The end of a system task that is delivered late cancels neither the
    /// book's next conversion waiting behind the cancelled one, nor that one
    /// under way; its own task's end still does (B477). No files or sound.
    func testALateEndOfTheSystemsTaskLeavesTheNextConversionAlone() async throws {
        let progress = OggConversionProgress()
        progress.beginHold = { _ in {} }
        let system = RecordedTasks()
        let book = UUID()
        var stops = 0
        let task = PhoneConversionTask(tasking: system.tasking) { bookID in
            stops += 1
            _ = progress.cancel(bookID)
        }
        progress.onAskedStep = { task.follow($0, of: progress) }
        var next: Task<Void, Never>?
        await progress.enqueue(bookID: book) {
            progress.begin(bookID: book, title: "Slipway", tracks: 1)
            let late = system.expire
            // The listener cancels, and presses Play again at once.
            _ = progress.cancel(book)
            next = progress.enqueue(bookID: book) {
                progress.begin(bookID: book, title: "Slipway", tracks: 1)
                late?()
                await Task { @MainActor in }.value
                XCTAssertTrue(progress.isAskedFor(book), "The earlier task's end cancelled the conversion under way")
                system.expire?()
                await Task { @MainActor in }.value
                XCTAssertFalse(progress.isAskedFor(book), "Its own task's end left it running")
                progress.end(bookID: book)
                return .cancelled
            }
            late?()
            await Task { @MainActor in }.value
            XCTAssertTrue(progress.isAskedFor(book), "The earlier task's end cancelled the conversion in line")
            progress.end(bookID: book)
            return .cancelled
        }.value
        await next?.value
        XCTAssertEqual(stops, 1)
        XCTAssertEqual(system.endings, [false, false])
    }

    // MARK: - A Failure

    /// A conversion that fails stops the reader and says why once; the next
    /// Play tries again, without reopening TextMouth.
    func testTheNextPlayTriesAgainAfterAFailure() async throws {
        let scene = try await makeScene("Wait Failure")
        try scene.finishConversion()
        let works = scene.conversion.tool.command
        scene.conversion.tool.command = { _, _, _, _ in (URL(fileURLWithPath: "/usr/bin/false"), []) }

        scene.reader.play()
        await waitForConversion(of: scene.book, in: scene.world)

        XCTAssertFalse(scene.reader.isWaitingForConversion)
        XCTAssertFalse(scene.reader.isCurrentlyPlaying)
        XCTAssertEqual(scene.reader.errorMessage, ReaderOggWording.conversionFailed)
        XCTAssertEqual(scene.heard(), [Self.starts, ReaderOggWording.conversionFailed])
        XCTAssertNil(scene.world.library.errorMessage, "The library says it too")

        scene.conversion.tool.command = works
        scene.reader.play()
        XCTAssertNil(scene.reader.errorMessage)
        await waitForConversion(of: scene.book, in: scene.world)
        XCTAssertNotNil(scene.reader.audioPlaybackService.loadedURL, "The next Play did not start the book")
        scene.reader.stop()
    }

    // MARK: - What the Screen Shows

    /// The Library's overlay counts the percent and has a Cancel of its own
    /// words, which reaches the library.
    func testTheLibrarysOverlayHasACancel() async throws {
        let scene = try await makeScene("Wait Overlay")
        scene.reader.play()
        await waitUntilConverting(scene.book, in: scene.world)
        scene.conversion.reach(bytes: 420, of: 1_000)

        let overlay = LibraryWindowView.conversionProgressOverlay(for: scene.conversion, in: scene.world.library)

        XCTAssertEqual(overlay.title, "Converting Audio")
        XCTAssertEqual(overlay.shownCount, "42 percent converted")
        // The Library can also be importing or downloading. And a converted track may already be in use (FU107).
        XCTAssertEqual(overlay.cancelLabel, "Cancel Audio Conversion")
        XCTAssertEqual(overlay.cancelHint, "Stops converting this book's audio.")
        try XCTUnwrap(overlay.onCancel)()
        XCTAssertFalse(scene.conversion.isAskedFor(scene.book.id))
        await waitForConversion(of: scene.book, in: scene.world)
        await waitUntilHeard(Self.cancelled, after: scene.mark)
    }

    /// A queued command for the old overlay must not cancel the book that just took its place. No files or sound.
    func testTheLibrarysCancelOnlyAnswersForTheConversionItShowed() async throws {
        let library = LibraryViewModel(initializeServices: false)
        let progress = library.oggConversion
        progress.beginHold = { _ in {} }
        let first = UUID(), second = UUID()
        var latePress: (@MainActor () -> Void)?
        await progress.enqueue(bookID: first, asked: false) {
            progress.begin(bookID: first, title: "First", tracks: 1)
            latePress = LibraryWindowView.conversionProgressOverlay(for: progress, in: library).onCancel
            progress.end(bookID: first)
            return .cancelled
        }.value
        let press = try XCTUnwrap(latePress)
        await progress.enqueue(bookID: second) {
            progress.begin(bookID: second, title: "Second", tracks: 1)
            press()
            XCTAssertTrue(progress.isAskedFor(second), "The first book's Cancel stopped the second book")
            progress.end(bookID: second)
            return .cancelled
        }.value
    }

    /// The reader shows, above its controls, how far the conversion is, and
    /// Cancel, both within VoiceOver's reach; the strip goes with Cancel.
    func testTheReadersStripHasTheProgressAndCancel() async throws {
        let scene = try await makeScene("Wait Strip")
        scene.reader.play()
        await waitUntilConverting(scene.book, in: scene.world)
        scene.conversion.reach(bytes: 420, of: 1_000)

        withHostedView(ReaderConversionStrip(reader: scene.reader), until: { !self.buttons(in: $0).isEmpty }) { hostingView in
            let progress = accessibilityElements(labelled: "Converting Audio", in: hostingView)
            XCTAssertEqual(progress.count, 1)
            // SwiftUI keeps the words of a value here, and VoiceOver speaks them for the value; the value itself is a number's alone.
            XCTAssertEqual(progress.first?.accessibilityValueDescription(), "42 percent converted", progress.first?.attributeDump ?? "")
            let found = buttons(in: hostingView)
            XCTAssertEqual(found.map(\.label), ["Cancel"])
            XCTAssertEqual(found.first?.hint, OggConversionWording.cancelHint)

            XCTAssertEqual(found.first?.element.accessibilityPerformPress(), true)

            XCTAssertTrue(waitUntil { self.buttons(in: hostingView).isEmpty }, "The strip stayed after Cancel")
        }
        XCTAssertFalse(scene.conversion.isAskedFor(scene.book.id))
        await waitForConversion(of: scene.book, in: scene.world)
        await waitUntilHeard(Self.cancelled, after: scene.mark)
    }

    // MARK: - Where VoiceOver Goes after Cancel

    /// Hosts the strip of `scene`'s reader, presses its Cancel, and returns
    /// how often VoiceOver was sent to Play as the strip went, which must be
    /// after the conversion's end and before the words that tell of it.
    private func movesToPlayAfterCancel(in scene: Scene, file: StaticString = #filePath, line: UInt = #line) -> Int {
        var moves = 0
        let strip = ReaderConversionStrip(reader: scene.reader) {
            moves += 1
            XCTAssertFalse(scene.conversion.isAskedFor(scene.book.id), "VoiceOver moved before the strip went", file: file, line: line)
            XCTAssertFalse(scene.heard().contains(Self.cancelled), "The words came before the move", file: file, line: line)
        }
        withHostedView(strip, until: { !self.buttons(in: $0).isEmpty }) { hostingView in
            XCTAssertEqual(buttons(in: hostingView).first?.element.accessibilityPerformPress(), true, file: file, line: line)
            XCTAssertTrue(waitUntil { self.buttons(in: hostingView).isEmpty }, "The strip stayed after Cancel", file: file, line: line)
        }
        return moves
    }

    /// Cancel takes VoiceOver to Play when Play started the conversion (FR118),
    /// also when the listener has paused the book since, and the words that
    /// tell of the cancel come after.
    func testCancelGoesToPlayWhenPlayStartedTheConversion() async throws {
        for pauses in [false, true] {
            let scene = try await makeScene("Wait Back To Play")
            scene.reader.play()
            await waitUntilConverting(scene.book, in: scene.world)
            if pauses { scene.reader.pause() }

            XCTAssertEqual(movesToPlayAfterCancel(in: scene), 1, "paused first: \(pauses)")

            await waitForConversion(of: scene.book, in: scene.world)
            await waitUntilHeard(Self.cancelled, after: scene.mark)
        }
    }

    /// Cancel leaves VoiceOver where it is when something else started the
    /// conversion, as the audio editor and a transcription do, though Play
    /// waits for it since.
    func testCancelMovesNothingWhenPlayDidNotStartTheConversion() async throws {
        let scene = try await makeScene("Wait Not Play")
        XCTAssertEqual(scene.world.library.askForConversion(ofBook: scene.book.id), .begun)
        await waitUntilConverting(scene.book, in: scene.world)
        scene.reader.play()
        XCTAssertTrue(scene.reader.isWaitingForConversion)

        XCTAssertEqual(movesToPlayAfterCancel(in: scene), 0)

        await waitForConversion(of: scene.book, in: scene.world)
        await waitUntilHeard(Self.cancelled, after: scene.mark)
    }

    /// The strip goes without a move of VoiceOver's when its own Cancel wasn't
    /// pressed: the Library's was, whose window has no Play, or the book is
    /// ready.
    func testTheStripThatGoesByItselfMovesNothing() async throws {
        let scene = try await makeScene("Wait Goes By Itself")
        scene.reader.play()
        await waitUntilConverting(scene.book, in: scene.world)
        XCTAssertTrue(scene.conversion.isStartedByPlay(scene.book.id))
        var moves = 0
        withHostedView(ReaderConversionStrip(reader: scene.reader) { moves += 1 }, until: { !self.buttons(in: $0).isEmpty }) { hostingView in
            scene.world.library.cancelConversionUnderWay()
            XCTAssertTrue(waitUntil { self.buttons(in: hostingView).isEmpty }, "The strip stayed after the Library's Cancel")
        }
        XCTAssertEqual(moves, 0)
        XCTAssertFalse(scene.conversion.isStartedByPlay(scene.book.id), "A cancelled conversion still counts as Play's")
        await waitForConversion(of: scene.book, in: scene.world)
        await waitUntilHeard(Self.cancelled, after: scene.mark)
    }

    /// In the Mac's window VoiceOver goes to the control marked for it, which
    /// is Play, as after Control-Tab; without VoiceOver the keyboard stays
    /// where it is. Recorders stand in for what moves either.
    func testTheMacsStripGoesToItsWindowsPlay() async throws {
        let scene = try await makeScene("Wait Window")
        let window = OffscreenTestWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        let play = NSButton(title: "Play", target: nil, action: nil)
        play.setAccessibilityIdentifier(voiceOverFocusID)
        window.contentView?.addSubview(play)
        scene.reader.hostWindow = window
        var targets: [NSView?] = []
        let (front, runs) = (VoiceOverLanding.isFront, VoiceOverLanding.voiceOverRuns)
        let (mover, keyboardMover) = (VoiceOverLanding.mover, VoiceOverLanding.keyboardMover)
        VoiceOverLanding.isFront = { _ in true }
        VoiceOverLanding.voiceOverRuns = { false }
        VoiceOverLanding.mover = { target, _ in targets.append(target as? NSView) }
        VoiceOverLanding.keyboardMover = VoiceOverLanding.mover
        defer {
            VoiceOverLanding.shared.listenerActed(in: window)
            (VoiceOverLanding.isFront, VoiceOverLanding.voiceOverRuns) = (front, runs)
            (VoiceOverLanding.mover, VoiceOverLanding.keyboardMover) = (mover, keyboardMover)
            window.close()
        }
        let strip = ReaderConversionStrip(reader: scene.reader)

        strip.goToPlay()
        XCTAssertEqual(targets.count, 0, "The keyboard was moved without VoiceOver")
        VoiceOverLanding.voiceOverRuns = { true }
        strip.goToPlay()

        let moved = await eventually { !targets.isEmpty }
        XCTAssertTrue(moved, "VoiceOver was not sent to Play")
        XCTAssertTrue(targets.first ?? nil === play)
    }

    /// Escape presses the strip's Cancel.
    func testEscapeCancelsFromTheReader() async throws {
        let scene = try await makeScene("Wait Escape")
        scene.reader.play()
        await waitUntilConverting(scene.book, in: scene.world)

        try withHostedView(ReaderConversionStrip(reader: scene.reader), until: { $0.fittingSize.height > 0 }) { hostingView in
            guard pressKeyEquivalent(.escape, in: hostingView) else {
                throw XCTSkip("This macOS hands an offscreen window no key equivalents")
            }
            XCTAssertTrue(waitUntil { !scene.conversion.isAskedFor(scene.book.id) }, "Escape did not cancel")
        }
        await waitForConversion(of: scene.book, in: scene.world)
        await waitUntilHeard(Self.cancelled, after: scene.mark)
    }

    /// With a Go To panel open in the reader, Escape closes the panel and
    /// leaves the conversion alone.
    func testEscapeClosesAnOpenGoToPanelFirst() async throws {
        let scene = try await makeScene("Wait Go To Panel")
        scene.reader.play()
        await waitUntilConverting(scene.book, in: scene.world)
        let view = ReaderView(viewModel: scene.reader)
            .environmentObject(SoundEffectService(player: SilentSoundEffectPlayer()))
            .environmentObject(scene.reader.settingsViewModel)
        /// The button that opens Go to Percent.
        func percentButton(in root: NSView) -> AccessibleControl? {
            buttons(in: root).first { $0.label.hasSuffix("through the book") }
        }
        /// Whether a Go To panel is open.
        func isPanelOpen(in root: NSView) -> Bool {
            buttons(in: root).contains { $0.label == JumpInputValidator.jumpTitle }
        }

        try withHostedView(view, size: NSSize(width: 900, height: 600), until: { percentButton(in: $0) != nil }) { hostingView in
            let percent = try XCTUnwrap(percentButton(in: hostingView), "The reader drew no info bar")
            XCTAssertTrue(percent.element.accessibilityPerformPress())
            XCTAssertTrue(waitUntil { isPanelOpen(in: hostingView) }, "The panel never opened")

            guard pressKeyEquivalent(.escape, in: hostingView) else {
                throw XCTSkip("This macOS hands an offscreen window no key equivalents")
            }

            XCTAssertTrue(waitUntil { !isPanelOpen(in: hostingView) }, "Escape left the panel open")
            XCTAssertTrue(scene.conversion.isAskedFor(scene.book.id), "Escape cancelled the conversion behind the panel")
        }
        scene.reader.stop()
        try scene.finishConversion()
        await waitForConversion(of: scene.book, in: scene.world)
    }

    // MARK: - The Scene

    /// "Slipway", a book of one file of Opus read up to its fifth character,
    /// open in a reader, in a library whose conversions wait for the test.
    @MainActor
    private struct Scene {
        let world: IntegrationWorld
        /// What the conversion writes.
        let aac: Data
        let book: Book
        let file: URL
        let reader: ReaderViewModel
        /// The Now Playing coordinator of the scene's readers alone.
        let nowPlaying: NowPlayingService
        /// The file whose coming lets each conversion finish.
        let gate: URL
        /// How many announcements there were before this scene.
        let mark = VoiceOverAnnouncer.recordedAnnouncements.count

        /// The library's conversions.
        var conversion: OggConversionProgress { world.library.oggConversion }

        /// What VoiceOver heard in this scene, in order.
        func heard() -> [String] {
            VoiceOverAnnouncer.recordedAnnouncements.dropFirst(mark).map(\.message)
        }

        /// Lets the conversion under way, and every later one, finish.
        func finishConversion() throws {
            try Data().write(to: gate)
        }
    }

    /// Makes the scene, its world labelled `label`.
    private func makeScene(_ label: String) async throws -> Scene {
        let (world, aac) = try makeWorld(label)
        let gate = try holdConversions(in: world)
        let (book, file) = try makeBook("Slipway.m4a", from: aac, in: world)
        try Self.opus.write(to: file)
        let nowPlaying = NowPlayingService(installsSystemIntegrations: false)
        let reader = world.openReader(for: book, nowPlaying: nowPlaying)
        await waitForReaderToLoadYielding(reader)
        return Scene(world: world, aac: aac, book: book, file: file, reader: reader, nowPlaying: nowPlaying, gate: gate)
    }

    /// Puts "Breakwater" ahead of the scene's book: its conversion, which
    /// nobody waits for, is under way when this returns.
    private func convertAnotherBook(in scene: Scene) async throws -> Book {
        let (book, file) = try makeBook("Breakwater.m4a", from: scene.aac, in: scene.world)
        try Self.opus.write(to: file)
        scene.world.library.requestOggConversion(ofBook: book.id)
        let begun = await eventually(timeout: 30) { scene.conversion.underWay?.id == book.id }
        XCTAssertTrue(begun, "The conversion ahead never began")
        return book
    }

    /// The system's continued tasks, recorded in place of the iPhone's.
    @MainActor
    private final class RecordedTasks {
        /// The title each task began with.
        private(set) var titles: [String] = []
        /// Whether each task that ended had succeeded.
        private(set) var endings: [Bool] = []
        /// Ends the last task begun, as the system does.
        private(set) var expire: (@Sendable () -> Void)?

        /// Begins tasks that are recorded here.
        var tasking: PhoneExportTasking {
            PhoneExportTasking { title, _, onExpire in
                self.titles.append(title)
                self.expire = onExpire
                return Handle { self.endings.append($0) }
            }
        }

        /// One such task, which hands its end to `ended`.
        private final class Handle: PhoneExportTaskHandle {
            private let ended: @MainActor @Sendable (Bool) -> Void
            init(_ ended: @escaping @MainActor @Sendable (Bool) -> Void) { self.ended = ended }
            func update(_ update: PhoneExportTaskMirror.Update) {}
            func finish(success: Bool) { MainActor.assumeIsolated { ended(success) } }
        }
    }

    /// The buttons VoiceOver can land on in the window that holds `root`.
    private func buttons(in root: NSView) -> [AccessibleControl] {
        accessibleControls(in: root).filter { $0.role == .button }
    }
}
