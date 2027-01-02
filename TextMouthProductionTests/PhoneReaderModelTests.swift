import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthSearch
@testable import TextMouthParsers

/// `PhoneReaderModel`: the state its controls read, and the one move path,
/// over a real reader of a text book held in memory: nothing plays, nothing
/// is read from disk, and every announcement is caught, never posted.
@MainActor
final class PhoneReaderModelTests: XCTestCase {
    /// What the model posted, oldest first.
    private var posted: [VoiceOverAnnouncement] = []
    /// The delays the model asked to wait before posting.
    private var delays: [TimeInterval] = []
    /// How many times the model said the book was engaged.
    private var engagements = 0
    /// How many times the model asked for Play or Pause.
    private var playPresses = 0
    /// How many times the model asked the session to play.
    private var plays = 0
    /// The preferences the last model made reads, sandboxed.
    private var preferences: UserDefaults?
    /// What the model's Speak Info said, oldest first (FR86).
    private var infoSaid: [String] = []

    /// Play must never take a late retry away from a password, a failure, or another book.
    func testPlayArrivalBelongsToTheUncoveredReaderOnly() {
        let (model, reader) = makeModel()
        XCTAssertTrue(model.canLandOnPlay(for: reader))
        XCTAssertFalse(model.canLandOnPlay(for: makeReader()))
        reader.unlockPrompt = UnlockPromptState()
        XCTAssertFalse(model.canLandOnPlay(for: reader))
        reader.unlockPrompt = nil
        XCTAssertTrue(model.canLandOnPlay(for: reader))
        reader.content = nil
        reader.errorMessage = "Could not open book."
        XCTAssertFalse(model.canLandOnPlay(for: reader))
    }

    // MARK: - Removing a bookmark with a note

    /// Playback can reach a different note while the question is up. Remove
    /// must act on the bookmark the listener heard, even over another sheet.
    func testRemoveActsOnTheBookmarkInTheQuestionAfterPlaybackMoves() throws {
        let (model, reader) = makeModel()
        let library = reader.libraryViewModel
        library.library.addBookmark(bookID: reader.book.id, chapterIndex: 0, characterOffset: 0, label: "First note")
        library.library.addBookmark(bookID: reader.book.id, chapterIndex: 1, characterOffset: 0, label: "Second note")
        reader.bookmarks = library.bookmarksForBook(reader.book.id)
        let question = try XCTUnwrap(model.bookmarkToConfirmRemoving)
        reader.currentChapterIndex = 1

        model.confirmBookmarkRemoval(question)

        XCTAssertEqual(library.bookmarksForBook(reader.book.id).map(\.label), ["Second note"])
        XCTAssertEqual(reader.bookmarks.map(\.label), ["Second note"])
        XCTAssertEqual(posted.map(\.message), [ReaderViewModel.bookmarkRemovedAnnouncement(number: 1)])
        XCTAssertEqual(delays, [VoiceOverAnnouncer.afterSheetDelay], "Wait for the question to close")
        XCTAssertEqual(posted.map(\.priority), [.low], "Let VoiceOver finish reading the control it returned to")
    }

    /// A note can change on another device while the listener decides. The
    /// reader may still hold the old words when the library has the new ones.
    func testRemoveKeepsANoteChangedSinceTheQuestion() throws {
        let (model, reader) = makeModel()
        let library = reader.libraryViewModel
        library.library.addBookmark(bookID: reader.book.id, chapterIndex: 0, characterOffset: 0, label: "First note")
        reader.bookmarks = library.bookmarksForBook(reader.book.id)
        let question = try XCTUnwrap(model.bookmarkToConfirmRemoving)
        library.library.updateBookmarkLabel(bookID: reader.book.id, bookmark: question.bookmark, label: "Revised note")

        model.confirmBookmarkRemoval(question)

        XCTAssertEqual(library.bookmarksForBook(reader.book.id).map(\.label), ["Revised note"])
        // The sentence is the bookmark's own: the reader has no selection to check.
        XCTAssertEqual(posted.map(\.message), ["Bookmark 1 changed. Nothing was removed."])
        XCTAssertEqual(question.refusal, PhoneBookmarksWording.notRemoved(number: 1))
        XCTAssertEqual(delays, [VoiceOverAnnouncer.afterSheetDelay])
        XCTAssertEqual(posted.map(\.priority), [.low])
    }

    /// A protected note that could not be removed did not change.
    /// Wait for the alert to close and say only why the save was refused.
    func testPasswordChangeRefusesBookmarkRemovalOnce() throws {
        let (model, reader) = makeModel()
        let library = reader.libraryViewModel
        let id = reader.book.id
        library.library.addBookmark(bookID: id, chapterIndex: 0, characterOffset: 0, label: "First note")
        reader.bookmarks = library.bookmarksForBook(id)
        let question = try XCTUnwrap(model.bookmarkToConfirmRemoving)
        library.textRereads.begin(id, for: .passwordChange)
        defer { library.textRereads.end(id) }

        model.confirmBookmarkRemoval(question)

        XCTAssertEqual(library.bookmarksForBook(id), [question.bookmark])
        XCTAssertEqual(posted.map(\.message), [ProtectionWording.changing])
        XCTAssertEqual(delays, [VoiceOverAnnouncer.afterSheetDelay])
    }

    // MARK: - Moving While Paused

    /// Adjusting Play by sentence while paused moves to the next sentence,
    /// puts that sentence in Play's value, and announces nothing: the value
    /// is the adjustment's answer. The Mac's "Next sentence" isn't said.
    func testAPausedSentenceMovePutsTheSentenceInPlaysValue() {
        let (model, reader) = makeModel()

        model.moveOnScreen(forward: true, source: .adjustingPlay)

        XCTAssertEqual(reader.currentChapterIndex, 0)
        XCTAssertEqual(reader.currentCharacterOffset, 19)
        XCTAssertEqual(model.description(of: .play)?.value, "The wind rose at noon.")
        XCTAssertEqual(posted, [])
        XCTAssertEqual(engagements, 1, "A first move engages the book")
    }

    /// A paused move by heading from a button says the Mac's heading words,
    /// in Play's value and, a moment later, announced.
    func testAPausedHeadingMoveFromAButtonIsAlsoAnnounced() {
        let (model, reader) = makeModel()

        model.moveOnScreen(forward: true, unit: .heading, source: .command)

        XCTAssertEqual(reader.currentChapterIndex, 1)
        XCTAssertEqual(model.description(of: .play)?.value, "Heading: The Crossing")
        XCTAssertEqual(posted.map(\.message), ["Heading: The Crossing"])
        XCTAssertEqual(delays, [PhoneAnnouncer.delay])
    }

    /// A move with nothing that way says so, and the cursor stays.
    func testAMoveWithNothingThatWaySaysSo() {
        let (model, reader) = makeModel()

        model.moveOnScreen(forward: false, unit: .heading, source: .adjustingPlay)

        XCTAssertEqual(reader.currentChapterIndex, 0)
        XCTAssertEqual(reader.currentCharacterOffset, 0)
        XCTAssertEqual(model.description(of: .play)?.value, "No previous heading.")
    }

    /// Play forgets what the last move said, and asks the session to play.
    func testPlayForgetsTheMovesWords() {
        let (model, _) = makeModel()
        model.moveOnScreen(forward: true, source: .adjustingPlay)

        model.togglePlayPause()

        XCTAssertEqual(playPresses, 1)
        XCTAssertEqual(model.description(of: .play)?.value, "")
    }

    /// The next move's words replace the last one's.
    func testTheNextMoveReplacesTheWords() {
        let (model, _) = makeModel()
        model.moveOnScreen(forward: true, source: .adjustingPlay)
        model.moveOnScreen(forward: true, source: .adjustingPlay)

        XCTAssertEqual(model.description(of: .play)?.value, "It fell by evening.")
    }

    /// A move while the book loads does nothing.
    func testAMoveWhileLoadingDoesNothing() {
        let (model, reader) = makeModel()
        reader.isLoading = true

        model.moveOnScreen(forward: true, source: .command)

        XCTAssertEqual(reader.currentCharacterOffset, 0)
        XCTAssertEqual(posted, [])
        XCTAssertEqual(engagements, 0)
    }

    /// The keys Next and Previous Bookmark leave VoiceOver where it is in
    /// formatted text, as on the Mac; a skip by bookmark, and Next Heading,
    /// take it along (FR95).
    func testNextBookmarkLeavesVoiceOverInTheText() {
        for (unit, asSkip, lands) in [(SkipUnit.bookmark, false, false), (.bookmark, true, true), (.heading, false, true)] {
            let (model, reader) = makeModel()
            let text = FormattedTextHost(chapters: reader.content?.chapters ?? [])
            defer { text.takeDown() }
            text.focusIsInView = true
            text.coordinator.landingDelay = 3_600
            reader.formattedText = text.coordinator
            reader.currentChapterIndex = 1
            reader.addBookmarkAtCurrentPosition()
            reader.currentChapterIndex = 0
            if asSkip { model.choose(unit) }
            XCTAssertTrue(model.moveOnScreen(forward: true, unit: asSkip ? nil : unit, source: .command), "\(unit)")
            XCTAssertEqual(text.coordinator.landing != nil, lands, "\(unit), as a skip: \(asSkip)")
            text.coordinator.focusWentElsewhere()
        }
    }

    /// A paused skip in formatted text leaves its sentence to VoiceOver, which
    /// is on its way to the paragraph, and announces it only once VoiceOver
    /// turns out to have been there (FR95).
    func testASentenceLeftToVoiceOverIsAnnouncedWhereItStays() throws {
        let (model, reader) = makeModel()
        let text = FormattedTextHost(chapters: reader.content?.chapters ?? [])
        defer { text.takeDown() }
        text.focusIsInView = true
        text.coordinator.landingDelay = 3_600
        reader.formattedText = text.coordinator
        XCTAssertTrue(model.moveOnScreen(forward: true, source: .command))
        XCTAssertEqual(posted, [])
        try XCTUnwrap(text.coordinator.sayIfVoiceOverStays)()
        XCTAssertEqual(posted.map(\.message), ["The wind rose at noon."])
        text.coordinator.focusWentElsewhere()
        XCTAssertNil(text.coordinator.sayIfVoiceOverStays, "it would be said though the listener went elsewhere")
    }

    /// The reader, including the value read immediately after an edit, uses
    /// the chosen direction. Neither boundary borrows the opposite step.
    func testDifferentStepsOnPlayAndButtons() {
        let (model, reader) = makeModel()
        let before = PhoneReaderSnapshot(of: reader)
        model.choose(.heading, direction: .backward)
        XCTAssertNotEqual(PhoneReaderSnapshot(of: reader), before)
        XCTAssertEqual(reader.book.localSkipForwardUnit, "Sentence")
        XCTAssertEqual(reader.book.localSkipBackwardUnit, "Heading")
        XCTAssertEqual(model.description(of: .skipBackward)?.label, "Skip backward: Heading")
        XCTAssertEqual(model.description(of: .skipForward)?.label, "Skip forward: Sentence")
        let both = "Skip backward: Heading, Skip forward: Sentence"
        XCTAssertEqual(model.description(of: .play)?.hint, both)
        XCTAssertEqual(model.description(of: .navigationUnit)?.value, both)
        XCTAssertFalse(model.moveOnScreen(forward: false, source: .adjustingPlay))
        XCTAssertEqual(model.description(of: .play)?.value, "No previous heading.")
        XCTAssertTrue(model.moveOnScreen(forward: true, source: .command))
        XCTAssertEqual(reader.currentCharacterOffset, 19)

        model.choose(.heading, direction: .forward)
        model.choose(.sentence, direction: .backward)
        XCTAssertTrue(model.moveOnScreen(forward: true, source: .adjustingPlay))
        XCTAssertEqual(reader.currentChapterIndex, 1)
        XCTAssertTrue(model.moveOnScreen(forward: true, source: .command))
        XCTAssertFalse(model.moveOnScreen(forward: true, source: .command))
        XCTAssertEqual(model.description(of: .play)?.value, "No next heading.")
        model.choose(.paragraph)
        XCTAssertEqual(model.state?.steps, PhoneSkipPair(forward: .paragraph, backward: .paragraph))
    }

    /// The screen draws anew as a book turns out to be read without its
    /// file, and again as the file comes (FR115).
    func testTheSnapshotTellsOfAMissingFile() {
        let (_, reader) = makeModel()
        let before = PhoneReaderSnapshot(of: reader)
        reader.missingFiles = .undownloadedFile
        XCTAssertNotEqual(PhoneReaderSnapshot(of: reader), before)
        reader.missingFiles = nil
        XCTAssertEqual(PhoneReaderSnapshot(of: reader), before)
    }

    /// The note that pages are not read yet (B252) goes when the launch's
    /// batch gives the open book a text that has them, not before.
    func testTheNoteOfUnreadPagesGoesWithTheTextThatHasThem() throws {
        let (_, reader) = makeModel()
        reader.missingFiles = .pageTexts
        XCTAssertEqual(
            reader.savedTextNote,
            "Some pages of this book haven't been read yet, because text recognition stopped working. "
                + "TextMouth reads those pages the next time it starts."
        )
        let text = try XCTUnwrap(reader.content)
        for (stamp, note) in [("1.0.0+pages-unread", MissingBookFiles.pageTexts), ("1.0.0", nil)] {
            reader.book.pageReaderVersion = stamp
            reader.handleLibraryEvent(.textReplaced(bookID: reader.book.id, content: text, movedPlaces: nil))
            XCTAssertEqual(reader.missingFiles, note, stamp)
        }
    }

    /// Invoke the actual named actions on a paused book, then replay a
    /// stale action. A second skip leaves both primary steps alone.
    func testSecondaryActionMovesByItsOwnStep() throws {
        let (model, reader) = makeModel()
        let store = try XCTUnwrap(preferences)
        PhoneDefaults.setStep(.heading, isAudio: false, forward: true, secondary: true, in: store)
        PhoneDefaults.setStep(.sentence, isAudio: false, forward: false, secondary: true, in: store)
        model.choose(.bookmark)
        let forward = try XCTUnwrap(model.description(of: .skipForward)?.actions.first)
        model.perform(forward)
        XCTAssertEqual(reader.currentChapterIndex, 1)
        XCTAssertEqual(model.description(of: .play)?.value, "Heading: The Crossing")
        XCTAssertEqual(model.state?.steps, PhoneSkipPair(forward: .bookmark, backward: .bookmark))
        PhoneDefaults.setStep(.sentence, isAudio: false, forward: true, secondary: true, in: store)
        model.perform(forward)
        XCTAssertEqual(reader.currentChapterIndex, 1)
        XCTAssertEqual(reader.currentCharacterOffset, 0)
        // From a chapter start a backward sentence crosses to the prior
        // chapter's final sentence, while a heading would land at its start.
        model.perform(try XCTUnwrap(model.description(of: .skipBackward)?.actions.first))
        XCTAssertEqual(reader.currentChapterIndex, 0)
        XCTAssertEqual(model.description(of: .play)?.value, "It fell by evening.")
    }

    /// Each skip asks for its sound, whether it comes from Play, a skip
    /// button, the AirPods, or the second skip's action, as a skip does on the
    /// Mac. A move by heading makes none there, and none here (B49).
    func testEverySkipMakesItsSoundAndAMoveByHeadingMakesNone() throws {
        let (model, reader) = makeModel()
        let sounds = RecordedSoundEffects(
            preferences: makeSandboxedPreferences("phone-skip-sounds"), player: SilentSoundEffectPlayer()
        )
        reader.soundEffectService = sounds

        model.moveOnScreen(forward: true, source: .adjustingPlay)
        model.moveOnScreen(forward: false, source: .command)
        XCTAssertEqual(sounds.played, [.skipForward, .skipBackward])

        sounds.played = []
        model.perform(try XCTUnwrap(model.description(of: .skipForward)?.actions.first))
        model.perform(try XCTUnwrap(model.description(of: .skipBackward)?.actions.first))
        XCTAssertEqual(sounds.played, [.skipForward, .skipBackward], "the second skip")

        sounds.played = []
        model.moveOnScreen(forward: true, unit: .heading, source: .command)
        XCTAssertEqual(sounds.played, [])
        reader.isLoading = true
        model.moveOnScreen(forward: true, source: .command)
        XCTAssertEqual(sounds.played, [], "a book still loading moved nowhere, with a sound")
    }

    /// At the end of a book, forward stays at the end while backward moves
    /// back by its own step (and never borrows the forward step).
    func testEndOfBookUsesBackwardStepIndependently() throws {
        let (model, reader) = makeModel()
        let lastChapter = try XCTUnwrap(reader.content?.chapters.last)
        reader.currentChapterIndex = 2
        reader.currentCharacterOffset = lastChapter.text.count
        XCTAssertTrue(reader.cursorRestsAtEnd)

        model.choose(.heading, direction: .forward)
        model.choose(.sentence, direction: .backward)
        XCTAssertFalse(model.moveOnScreen(forward: true, source: .command))
        XCTAssertTrue(reader.cursorRestsAtEnd)

        XCTAssertTrue(model.moveOnScreen(forward: false, source: .command))
        XCTAssertFalse(reader.cursorRestsAtEnd)
        XCTAssertEqual(reader.currentChapterIndex, 2)
        XCTAssertEqual(model.description(of: .play)?.value, "The day was done.")
    }

    // MARK: - Navigation Unit and Speed

    /// The unit in force is the kind's default until the book has its own;
    /// adjusting Navigation unit makes the next one the book's own, says
    /// nothing, and the value reads the new unit at once.
    func testAdjustingTheUnitChangesTheValueAtOnceAndSaysNothing() {
        let (model, reader) = makeModel()
        XCTAssertEqual(model.description(of: .navigationUnit)?.value, "Sentence")

        model.adjustUnit(up: true)

        XCTAssertEqual(model.description(of: .navigationUnit)?.value, "Paragraph")
        XCTAssertEqual(model.description(of: .play)?.hint, "Moves back or forward by paragraph.")
        XCTAssertEqual(model.description(of: .skipForward)?.label, "Skip forward: Paragraph")
        XCTAssertEqual(reader.book.localSkipForwardUnit, "Paragraph")
        XCTAssertEqual(posted, [], "The shared \"Navigation unit: Paragraph\" isn't posted")
    }

    /// Adjusting down from the first unit wraps to the last offered: a book
    /// without pages offers no Page.
    func testAdjustingTheUnitDownWraps() {
        let (model, _) = makeModel()
        model.choose(.seconds10)

        model.adjustUnit(up: false)

        XCTAssertEqual(model.description(of: .navigationUnit)?.value, "Bookmark")
    }

    /// Adjusting Speed steps by 25 words per minute, says nothing, and the
    /// value reads the new speed at once.
    func testAdjustingSpeedChangesTheValueAtOnceAndSaysNothing() {
        let (model, reader) = makeModel()
        let before = reader.speechService.wordsPerMinute

        model.adjustSpeed(up: true)

        XCTAssertEqual(reader.speechService.wordsPerMinute, min(before + 25, reader.speechService.maximumWPM))
        XCTAssertEqual(
            model.description(of: .speed)?.value,
            "\(Int(reader.speechService.wordsPerMinute)) words per minute"
        )
        XCTAssertEqual(posted, [])
    }

    /// While a folder around the book has settings of its own, Speed's value
    /// says whose speed a step changes (FR23): the folder's, then the book's
    /// once it keeps its own. The value is all that is said of it.
    func testSpeedsValueSaysWhoseSpeedAStepChanges() {
        let (model, reader) = makeModel()
        reader.playbackLayers = [
            PlaybackLayer(place: .folder(UUID()), name: "Field Notes", choices: PlaybackChoices(speed: 200))
        ]
        XCTAssertEqual(
            model.description(of: .speed)?.value,
            "\(Int(reader.speechService.wordsPerMinute)) words per minute, for the folder Field Notes"
        )

        reader.keepsOwnPlayback = true
        model.adjustSpeed(up: true)
        XCTAssertEqual(
            model.description(of: .speed)?.value,
            "\(Int(reader.speechService.wordsPerMinute)) words per minute, for this book only"
        )
        XCTAssertEqual(posted, [])
    }

    // MARK: - The Sleep Timer Under Play (FR55)

    /// The Sleep Timer's Reset Timer starts the running timer again at its
    /// full length and asks the session to play, as the Mac's Reset Timer
    /// does, and says the Mac's "Timer reset: 10:00 remaining." a moment
    /// later, once.
    func testResetTimerRestartsItAtItsFullLength() {
        let (model, reader) = makeModel()
        reader.startSleepTimer(duration: .minutes(10))
        defer { reader.sleepTimerService.stop() }
        reader.sleepTimerService.remainingSeconds = 30

        // Picked on the Actions rotor, as the control's description lists it.
        model.perform(.resetSleepTimer)

        XCTAssertTrue(reader.sleepTimerService.isActive)
        XCTAssertEqual(reader.sleepTimerService.duration, .minutes(10))
        XCTAssertEqual(reader.sleepTimerService.remainingSeconds, 600)
        XCTAssertEqual(plays, 1, "The book plays, as Reset Timer plays it")
        let status = reader.sleepTimerService.spokenStatus
        XCTAssertTrue(status.hasSuffix("remaining"), status)
        XCTAssertEqual(posted.map(\.message), ["Timer reset: \(status)."])
        XCTAssertEqual(posted.map(\.priority), [.high])
        XCTAssertEqual(delays, [PhoneAnnouncer.delay])
    }

    /// The Sleep Timer's Cancel Timer cancels the timer, and the Mac's
    /// "Sleep timer cancelled." is said once, at low priority, after the
    /// moment a closing sheet waits, so it follows focus going to Play.
    func testCancelTimerCancelsItAndSaysSoOnce() {
        let (model, reader) = makeModel()
        reader.startSleepTimer(duration: .endOfBook)
        defer { reader.sleepTimerService.stop() }

        // Picked on the Actions rotor, as the control's description lists it.
        model.perform(.cancelSleepTimer)

        XCTAssertFalse(reader.sleepTimerService.isActive)
        XCTAssertEqual(posted, [VoiceOverAnnouncement(message: "Sleep timer cancelled.", priority: .low)])
        XCTAssertEqual(delays, [VoiceOverAnnouncer.afterSheetDelay])
        XCTAssertEqual(plays, 0)
    }

    /// With no timer running, Reset Timer and Cancel Timer do nothing and
    /// say nothing: no timer is started, and the book stays.
    func testTheTimersActionsWithNoTimerDoNothing() {
        let (model, reader) = makeModel()

        model.restartSleepTimer()
        model.cancelSleepTimer()

        XCTAssertFalse(reader.sleepTimerService.isActive)
        XCTAssertEqual(posted, [])
        XCTAssertEqual(plays, 0)
    }

    /// Restart Sleep Timer from a keyboard, once the timer has ended, starts
    /// the one last used again, plays the book, and says which timer it is, as
    /// on the Mac. It did nothing then. While a timer runs it is Reset Timer.
    func testRestartSleepTimerStartsTheLastTimerAgainOnceItHasEnded() {
        let (model, reader) = makeModel()
        reader.startSleepTimer(duration: .minutes(10))
        reader.cancelSleepTimer()
        defer { reader.sleepTimerService.stop() }

        model.restartOrStartLastSleepTimer()

        XCTAssertTrue(reader.sleepTimerService.isActive, "No timer runs")
        XCTAssertEqual(reader.sleepTimerService.duration, .minutes(10))
        XCTAssertEqual(plays, 1, "The book plays, as on the Mac")
        XCTAssertEqual(posted, [VoiceOverAnnouncement(message: "Timer restarted: 10 minutes.", priority: .high)])
        XCTAssertEqual(delays, [PhoneAnnouncer.delay])

        posted = []
        reader.sleepTimerService.remainingSeconds = 30
        model.restartOrStartLastSleepTimer()
        XCTAssertEqual(reader.sleepTimerService.remainingSeconds, 600)
        XCTAssertEqual(posted.map(\.message), ["Timer reset: 10:00 remaining."])
    }

    /// With no timer ever set, Restart Sleep Timer says so, in the Mac's
    /// words, and neither starts one nor plays the book.
    func testRestartSleepTimerWithNoneEverSetSaysSo() {
        preserveSleepTimers()
        let (model, reader) = makeModel()
        reader.sleepTimerService._resetForTesting()

        model.restartOrStartLastSleepTimer()

        XCTAssertEqual(posted.map(\.message), ["No previous sleep timer to restart."])
        XCTAssertFalse(reader.sleepTimerService.isActive)
        XCTAssertEqual(plays, 0)
    }

    // MARK: - Focus on the Sleep Timer Under Play (FR55)

    /// Reset Timer, picked on the running Sleep Timer's Actions rotor, starts
    /// the timer again, which stops it for an instant first. Focus stays on
    /// the control: the move to Play the stop asks for is skipped, since a
    /// timer runs again at its moment. A timer that really ends moves focus
    /// to Play, once.
    func testResettingTheTimerKeepsFocusOnItsControl() {
        let timer = SleepTimerService(userDefaults: makeSandboxedPreferences("PhoneSleepTimerWatcher"), registry: SleepTimerRegistry())
        defer { timer.stop() }
        var requests: [(kind: PhoneControlKind, unless: @MainActor () -> Bool)] = []
        let watcher = PhoneSleepTimerWatcher(isFocusedOnTimer: { true }, requestFocus: { requests.append(($0, $1)) })
        timer.start(duration: .minutes(10), onExpire: {})
        watcher.watch(timer)
        XCTAssertTrue(watcher.runs)

        // Reset Timer: the reader's restart starts the same timer again.
        timer.start(duration: .minutes(10), onExpire: {})
        XCTAssertTrue(watcher.runs)
        XCTAssertTrue(requests.allSatisfy { $0.unless() }, "Focus left the Sleep Timer for Play after Reset Timer")

        // Cancel Timer: the control goes, and focus goes to Play.
        requests = []
        timer.stop()
        XCTAssertFalse(watcher.runs)
        XCTAssertEqual(requests.map(\.kind), [.play])
        XCTAssertEqual(requests.map { $0.unless() }, [false])
    }

    /// A timer that ends with focus elsewhere moves nothing.
    func testATimerEndingWithFocusElsewhereMovesNothing() {
        let timer = SleepTimerService(userDefaults: makeSandboxedPreferences("PhoneSleepTimerWatcher"), registry: SleepTimerRegistry())
        var requests: [PhoneControlKind] = []
        let watcher = PhoneSleepTimerWatcher(isFocusedOnTimer: { false }, requestFocus: { kind, _ in requests.append(kind) })
        timer.start(duration: .minutes(10), onExpire: {})
        watcher.watch(timer)

        timer.stop()

        XCTAssertFalse(watcher.runs)
        XCTAssertEqual(requests, [])
    }

    // MARK: - Shaking to Restart the Sleep Timer (FR55)

    /// Within a minute of a shake, the timer last used starts again, the
    /// words to say are returned, and the book is left for the caller to
    /// start once they have been said.
    func testAShakeSoonAfterTheTimerEndedStartsItAgain() throws {
        let (model, reader) = makeModel()
        let ended = try endHeadingTimer(of: reader)
        defer { reader.sleepTimerService.stop() }

        let words = model.restartSleepTimerAfterShake(at: ended.advanced(by: .seconds(30)))

        XCTAssertEqual(words, "Timer restarted: End of heading.")
        XCTAssertTrue(reader.sleepTimerService.isActive)
        XCTAssertEqual(reader.sleepTimerService.duration, .endOfHeading)
        XCTAssertNil(reader.sleepTimerService.endedByItselfAt, "A second shake would restart it again")
        XCTAssertEqual(plays, 0, "The book started before the words were said")
        XCTAssertEqual(posted, [], "The caller says the words, once")

        XCTAssertNil(model.restartSleepTimerAfterShake(at: ended.advanced(by: .seconds(31))), "A running timer was restarted by a shake")
        let play = try XCTUnwrap(model.playAfterTimerWords())
        play()
        XCTAssertEqual(plays, 1)
    }

    /// A shake waits for its own words as the sheet does. Once cancelled it
    /// cannot speak for the next timer, even on the same book (B414).
    func testCancellingAShakeDuringItsWordsDoesNotPlayTheBook() throws {
        let (model, reader) = makeModel()
        let ended = try endHeadingTimer(of: reader)
        defer { reader.sleepTimerService.stop() }
        XCTAssertNotNil(model.restartSleepTimerAfterShake(at: ended.advanced(by: .seconds(5))))
        let play = try XCTUnwrap(model.playAfterTimerWords())
        reader.cancelSleepTimer()
        reader.startSleepTimer(duration: .endOfHeading)
        play()
        XCTAssertEqual(plays, 0)
    }

    /// The AirPods' restart gesture starts an ended timer again and leaves the
    /// book for after the words (B131), however long ago the timer ended. With
    /// none ever set, while one runs, or while the book loads, it returns
    /// nothing and changes nothing: the reader's own command answers.
    func testTheRestartGesturesWordsComeBeforeTheBook() throws {
        preserveSleepTimers()
        let (model, reader) = makeModel()
        reader.sleepTimerService._resetForTesting()
        XCTAssertNil(model.restartEndedSleepTimer(in: reader), "No timer was ever set")
        _ = try endHeadingTimer(of: reader)

        reader.isLoading = true
        XCTAssertNil(model.restartEndedSleepTimer(in: reader), "The book has still to load")
        XCTAssertFalse(reader.sleepTimerService.isActive)
        reader.isLoading = false

        XCTAssertEqual(model.restartEndedSleepTimer(in: reader), "Timer restarted: End of heading.")
        XCTAssertEqual(reader.sleepTimerService.duration, .endOfHeading)
        XCTAssertTrue(reader.sleepTimerService.isActive)
        XCTAssertEqual(plays, 0, "The book started before the words were said")
        XCTAssertEqual(posted, [], "The caller says the words, once")
        XCTAssertNil(model.restartEndedSleepTimer(in: reader), "A running timer is reset, not restarted")
    }

    /// With the iPhone locked the book's voice says that the timer has started
    /// again, one that had ended and one still running, and VoiceOver is given
    /// nothing (B131). With none ever set, or the book still to load, the
    /// reader's own command answers and no voice speaks.
    func testTheRestartGestureOfALockedPhoneSpeaksInTheBooksVoice() throws {
        preserveSleepTimers()
        let (model, reader) = makeModel()
        reader.sleepTimerService._resetForTesting()
        var spoken: [String] = []
        reader._whereAmIUtteranceRecorderForTesting = { spoken.append($0.speechString) }
        defer {
            reader.sleepTimerService.stop()
            reader.stop()
        }

        model.restartSleepTimerAloud(in: reader)
        XCTAssertEqual(spoken, [], "No timer was ever set")
        _ = try endHeadingTimer(of: reader)

        model.restartSleepTimerAloud(in: reader)
        XCTAssertEqual(spoken, ["Timer restarted: End of heading."])
        XCTAssertEqual(reader.sleepTimerService.duration, .endOfHeading)
        XCTAssertTrue(reader.sleepTimerService.isActive)
        XCTAssertTrue(reader.whereAmIWillPlayBook, "The book does not follow the words")

        reader.startSleepTimer(duration: .minutes(30))
        model.restartSleepTimerAloud(in: reader)
        XCTAssertEqual(spoken.last, "Timer restarted: 30 minutes.")
        XCTAssertEqual(reader.sleepTimerService.duration, .minutes(30))
        XCTAssertEqual(posted, [], "VoiceOver was given the words too")
    }

    /// The Sleep Timer sheet's play, which comes once its words have been
    /// said, starts the book the sheet was over and no other: another book may
    /// have taken the screen by then (B148).
    func testTheSleepTimerSheetsPlayStartsOnlyTheBookItWasOver() {
        let (_, left) = makeModel()
        let (model, reader) = makeModel()

        model.playScreenBookUnlessUnderWay(ifItIs: left)
        XCTAssertEqual(plays, 0)
        model.playScreenBookUnlessUnderWay(ifItIs: reader)
        XCTAssertEqual(plays, 1)
    }

    /// A shake more than a minute after the timer ended, or with Settings'
    /// switch off, does nothing.
    func testAShakeTooLateOrSwitchedOffDoesNothing() throws {
        let (model, reader) = makeModel()
        let ended = try endHeadingTimer(of: reader)
        defer { reader.sleepTimerService.stop() }

        XCTAssertNil(model.restartSleepTimerAfterShake(at: ended.advanced(by: .seconds(61))))
        let store = try XCTUnwrap(preferences)
        PhoneDefaults.setShakeRestartsSleepTimer(false, in: store)
        XCTAssertNil(model.restartSleepTimerAfterShake(at: ended.advanced(by: .seconds(5))))
        XCTAssertFalse(reader.sleepTimerService.isActive)
        XCTAssertEqual(plays, 0)
    }

    /// A timer the listener cancelled is never brought back by a shake.
    func testAShakeAfterACancelDoesNothing() {
        let (model, reader) = makeModel()
        reader.startSleepTimer(duration: .minutes(10))
        reader.cancelSleepTimer()

        XCTAssertNil(model.restartSleepTimerAfterShake(at: .now))
        XCTAssertFalse(reader.sleepTimerService.isActive)
    }

    /// The window: from the moment the timer ended to a minute after, with
    /// the switch on and no timer running; never before the end, as a clock
    /// read out of order would put it.
    func testTheShakesWindow() {
        let ended = ContinuousClock.now
        func restarts(after seconds: Int, isEnabled: Bool = true, timerRuns: Bool = false) -> Bool {
            PhoneShakeRestart.restarts(
                isEnabled: isEnabled, timerRuns: timerRuns, endedAt: ended, now: ended.advanced(by: .seconds(seconds))
            )
        }
        XCTAssertEqual(PhoneShakeRestart.window, .seconds(60))
        XCTAssertTrue(restarts(after: 0))
        XCTAssertTrue(restarts(after: 60))
        XCTAssertFalse(restarts(after: 61))
        XCTAssertFalse(restarts(after: -1))
        XCTAssertFalse(restarts(after: 10, isEnabled: false))
        XCTAssertFalse(restarts(after: 10, timerRuns: true))
        XCTAssertFalse(PhoneShakeRestart.restarts(isEnabled: true, timerRuns: false, endedAt: nil, now: ended))
    }

    /// Starts a timer for the end of the heading on `reader` and ends it as
    /// playback reaching the heading's end does, saying nothing and pausing
    /// nothing; returns the moment it ended.
    private func endHeadingTimer(of reader: ReaderViewModel) throws -> ContinuousClock.Instant {
        reader.startSleepTimer(duration: .endOfHeading)
        XCTAssertTrue(reader.sleepTimerService.expireAtHeadingEnd(by: reader.readerID))
        return try XCTUnwrap(reader.sleepTimerService.endedByItselfAt)
    }

    // MARK: - Answers

    /// Return with no place to return to says the Mac's words, a moment
    /// later.
    func testReturnWithNoPlaceSaysSo() {
        let (model, _) = makeModel()

        model.returnToPreviousPlace()

        XCTAssertEqual(posted.map(\.message), [BookSearchWording.nothingToGoBackTo])
        XCTAssertEqual(delays, [PhoneAnnouncer.delay])
    }

    /// Return after a heading move goes back, and says the Mac's words.
    func testReturnAfterAJumpGoesBack() {
        let (model, reader) = makeModel()
        model.moveOnScreen(forward: true, unit: .heading, source: .adjustingPlay)
        posted = []

        model.returnToPreviousPlace()

        XCTAssertEqual(reader.currentChapterIndex, 0)
        XCTAssertEqual(reader.currentCharacterOffset, 0)
        XCTAssertEqual(posted.map(\.message), ["Returned to previous position"])
    }

    // MARK: - Moves to Another Book (FR88)

    /// Next in Folder and Previous in Folder with no book that way say why
    /// nothing moved, a moment later and once each, and the book stays open.
    /// (A move that finds a book is `PhoneListeningFlowTests`', whose readers
    /// ask on a notification center of their own.)
    func testAFolderMoveWithNoBookThatWaySaysWhy() {
        let (model, reader) = makeModel()

        for direction in [ReadingList.Direction.down, .up] {
            model.go(PhoneBookMove(route: .folder, direction: direction))
        }

        XCTAssertEqual(posted.map(\.message), ["No more books in folder.", "No more books in folder."])
        XCTAssertEqual(delays, [PhoneAnnouncer.delay, PhoneAnnouncer.delay])
        XCTAssertFalse(reader.hasClosed)
        XCTAssertEqual(engagements, 0, "A move that went nowhere counted the book as opened")
    }

    /// The Reading List's moves on a book that is not read from the list say
    /// the Mac's words for it, as a key given to the command says them on
    /// the Mac; the screen shows their buttons only for a book read from the
    /// list.
    func testAReadingListMoveOnABookNotReadFromTheListSaysSo() {
        let (model, reader) = makeModel()
        XCTAssertFalse(reader.isOpenedFromReadingList)

        model.go(PhoneBookMove(route: .readingList, direction: .down))

        XCTAssertEqual(posted.map(\.message), ["This book was not opened from the reading list."])
        XCTAssertEqual(delays, [PhoneAnnouncer.delay])
    }

    /// A move to another book forgets what the last paused move said, which
    /// was said of the book being left, so Play's value never holds it over
    /// the next book.
    func testAMoveToAnotherBookForgetsPlaysValue() {
        let (model, _) = makeModel()
        model.moveOnScreen(forward: true, source: .adjustingPlay)
        XCTAssertNotEqual(model.description(of: .play)?.value, "")

        model.go(PhoneBookMove(route: .folder, direction: .down))

        XCTAssertEqual(model.description(of: .play)?.value, "")
    }

    // MARK: - Show Text As and Go to Spoken Passage

    /// Option-Command-R never hides text, including when restoring it.
    func testKeyboardSwitchKeepsTextVisible() {
        let (model, reader) = makeModel()
        let settings = reader.settingsViewModel
        let before = settings.bookContentMode
        defer { settings.bookContentMode = before }
        settings.bookContentMode = .hidden
        model.showTextTheNextWay(byShortcut: true)
        XCTAssertEqual(settings.bookContentMode, .formatted)
        model.showTextTheNextWay(byShortcut: true)
        XCTAssertEqual(settings.bookContentMode, .plain)
        XCTAssertEqual(posted.map(\.message), ["Formatted text", "Plain text"])
    }

    /// Show text as shows the text the next of the three ways at each press,
    /// its value following at once, and says the new way a moment later.
    func testShowTextAsGoesRoundTheThreeWaysAndSaysEach() {
        let (model, reader) = makeModel()
        let settings = reader.settingsViewModel
        let before = settings.bookContentMode
        defer { settings.bookContentMode = before }
        settings.bookContentMode = .plain
        model.invalidate()
        XCTAssertEqual(model.description(of: .showTextAs)?.value, "Plain text")

        let expected: [(BookContentMode, String)] = [(.formatted, "Formatted text"), (.hidden, "Hidden"), (.plain, "Plain text")]
        for (mode, words) in expected {
            model.showTextTheNextWay()
            XCTAssertEqual(settings.bookContentMode, mode)
            XCTAssertEqual(model.description(of: .showTextAs)?.value, words)
        }
        XCTAssertEqual(posted.map(\.message), expected.map { $0.1 })
        XCTAssertEqual(posted.map(\.priority), [.high, .high, .high])
        XCTAssertEqual(delays, Array(repeating: PhoneAnnouncer.delay, count: 3))
        XCTAssertEqual(engagements, 0, "changing how the text is shown is not reading the book")
    }

    /// An audiobook's text stays plain: the button's value says so whatever
    /// the choice, and a press leaves the choice alone and says "Plain
    /// text", as the Mac's switching key does.
    func testShowTextAsLeavesAnAudiobooksTextPlain() {
        let (model, reader) = makeModel(format: .audio)
        let settings = reader.settingsViewModel
        let before = settings.bookContentMode
        defer { settings.bookContentMode = before }
        settings.bookContentMode = .formatted
        model.invalidate()
        XCTAssertEqual(model.description(of: .showTextAs)?.value, "Plain text")

        model.showTextTheNextWay()

        XCTAssertEqual(settings.bookContentMode, .formatted, "an audiobook's button changed the choice")
        XCTAssertEqual(posted.map(\.message), ["Plain text"])
    }

    /// Show text by changes this book's choice at each press, its value
    /// following at once and the screen with it, and says the new one a
    /// moment later (FR95). A book without several pages has no choice, and a
    /// press changes and says nothing.
    func testShowTextByGoesFromChapterToPageAndBackAndSaysEach() throws {
        let (model, reader) = makeModel()
        XCTAssertNil(PhoneReaderSnapshot(of: reader).textScope, "a book without pages offers Show text by")
        model.showTextByTheNextScope()
        XCTAssertNil(reader.book.formattedTextScope)
        XCTAssertEqual(posted, [])

        reader.content?.chapters[0].pages = [PageBreak(label: "1", characterOffset: 0), PageBreak(label: "2", characterOffset: 19)]
        let content = try XCTUnwrap(reader.content)
        reader.content = DocumentContent(title: content.title, author: content.author, chapters: content.chapters)
        model.invalidate()
        XCTAssertEqual(PhoneReaderSnapshot(of: reader).textScope, .chapter)
        XCTAssertEqual(model.description(of: .showTextBy)?.value, "Chapter")
        for (scope, words) in [(FormattedTextScope.page, "Page"), (.chapter, "Chapter")] {
            model.showTextByTheNextScope()
            XCTAssertEqual(reader.book.formattedTextScope, scope.rawValue)
            XCTAssertEqual(PhoneReaderSnapshot(of: reader).textScope, scope)
            XCTAssertEqual(model.description(of: .showTextBy)?.value, words)
        }
        XCTAssertEqual(posted.map(\.message), ["Page", "Chapter"])
        XCTAssertEqual(posted.map(\.priority), [.high, .high])
        XCTAssertEqual(engagements, 0, "changing how much text is shown is not reading the book")
    }

    /// Go to Spoken Passage, with no formatted text on the screen (plain
    /// text, no text, or an audiobook), says where it works, a moment later,
    /// and moves nothing.
    func testGoToSpokenPassageSaysWhereItWorksWithoutFormattedText() {
        for format in [BookFormat.txt, .audio] {
            for mode in BookContentMode.allCases {
                posted = []
                delays = []
                let (model, reader) = makeModel(format: format)
                let settings = reader.settingsViewModel
                let before = settings.bookContentMode
                defer { settings.bookContentMode = before }
                settings.bookContentMode = mode
                XCTAssertNil(reader.formattedText)

                model.goToSpokenPassage()

                XCTAssertEqual(posted.map(\.message), ["Go to Spoken Passage works in formatted text."], "\(format) \(mode)")
                // A keyboard shortcut has no menu. Only the answer has a timed delay.
                XCTAssertEqual(delays, [PhoneAnnouncer.delay])
                XCTAssertEqual(reader.currentChapterIndex, 0)
                XCTAssertEqual(reader.currentCharacterOffset, 0)
            }
        }
    }

    /// Go to Spoken Passage waits for the Book Actions menu to close
    /// (a landing, not a timed command), since its request for
    /// VoiceOver's focus would be lost to the menu's own return of focus;
    /// meanwhile nothing happens, and a book left in that moment is not
    /// answered for. (Run at once, as built, the request went while the menu
    /// closed.)
    func testGoToSpokenPassageWaitsForTheMenuToClose() {
        // The screen's book and the work waiting, which the test changes
        // after the model's closures have taken them.
        @MainActor final class Stage {
            var onScreen: ReaderViewModel?
            var waiting: [@MainActor @Sendable () -> Void] = []

            /// Runs the work that has waited longest; with none waiting the
            /// test fails, where removing from an empty list would trap.
            func runNext(file: StaticString = #filePath, line: UInt = #line) {
                guard !waiting.isEmpty else { return XCTFail("nothing waits", file: file, line: line) }
                waiting.removeFirst()()
            }
        }
        let stage = Stage()
        let first = makeReader()
        stage.onScreen = first
        let preferences = makeSandboxedPreferences("PhoneReaderModel")
        self.preferences = preferences
        let model = PhoneReaderModel(
            currentReader: { stage.onScreen },
            readers: Just(first).map(Optional.some).eraseToAnyPublisher(),
            playOrPause: {},
            preferences: preferences,
            post: { [weak self] in self?.posted.append($0) },
            schedule: { [weak self] delay, work in
                self?.delays.append(delay)
                stage.waiting.append(work)
            }
        )

        model.goToSpokenPassage { stage.waiting.append($0) }
        XCTAssertEqual(delays, [])
        XCTAssertEqual(posted, [], "the command ran while the menu closed")

        // The menu closed, the book still on the screen: the command runs,
        // and says, a moment later, where it works.
        stage.runNext()
        XCTAssertEqual(delays, [PhoneAnnouncer.delay])
        stage.runNext()
        XCTAssertEqual(posted.map(\.message), ["Go to Spoken Passage works in formatted text."])

        // Chosen, then the book left before the menu had closed.
        posted = []
        delays = []
        model.goToSpokenPassage { stage.waiting.append($0) }
        stage.onScreen = makeReader()
        stage.runNext()
        XCTAssertEqual(delays, [], "the next book was answered for")
        XCTAssertEqual(posted, [])
        XCTAssertTrue(stage.waiting.isEmpty)
    }

    // MARK: - The State

    /// The state is built once per turn of the main queue: a change from
    /// outside the model shows only after the turn, or after `invalidate()`.
    func testTheStateIsKeptForATurn() {
        let (model, reader) = makeModel()
        XCTAssertEqual(model.state?.bookmarkCount, 0)

        reader.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 0)]
        XCTAssertEqual(model.state?.bookmarkCount, 0, "Rebuilt within the turn")

        model.invalidate()
        XCTAssertEqual(model.state?.bookmarkCount, 1)
    }

    /// The state reads the real cursor and the book: a paused text book at
    /// its first heading, with no timer.
    func testTheStateReadsTheReader() throws {
        let (model, _) = makeModel()
        let state = try XCTUnwrap(model.state)

        XCTAssertEqual(state.bookTitle, "Weather Notes")
        XCTAssertFalse(state.isPlaying)
        XCTAssertFalse(state.isAudioBook)
        XCTAssertEqual(state.steps, PhoneSkipPair(forward: .sentence, backward: .sentence))
        XCTAssertEqual(state.headingPosition.number, 1)
        XCTAssertEqual(state.whereAmI.heading, "Morning")
        XCTAssertEqual(model.description(of: .headings)?.value, "Morning, 1 of 3")
    }

    /// Play's rotors are offered only where the book has what they move by:
    /// headings here, bookmarks once there's one, pages never in a book
    /// without them.
    func testPlaysRotorsFollowWhatTheBookHas() {
        let (model, reader) = makeModel()
        XCTAssertEqual(model.playRotorUnits, [.heading])

        reader.bookmarks = [Bookmark(number: 1, chapterIndex: 1, characterOffset: 0)]

        XCTAssertEqual(model.playRotorUnits, [.heading, .bookmark])
    }

    /// A move says whether the place changed, as a rotor's search needs.
    func testAMoveSaysWhetherThePlaceChanged() {
        let (model, _) = makeModel()
        XCTAssertTrue(model.moveOnScreen(forward: true, unit: .heading, source: .command))
        XCTAssertTrue(model.moveOnScreen(forward: true, unit: .heading, source: .command))
        XCTAssertFalse(model.moveOnScreen(forward: true, unit: .heading, source: .command), "There's no fourth heading")
    }

    /// With no book open, nothing is described, and moves do nothing.
    func testWithNoBookNothingIsDescribed() {
        let model = PhoneReaderModel(
            currentReader: { nil },
            readers: Empty<ReaderViewModel?, Never>().eraseToAnyPublisher(),
            playOrPause: {}
        )
        XCTAssertNil(model.state)
        XCTAssertNil(model.description(of: .play))
        model.moveOnScreen(forward: true, source: .command)
        model.adjustUnit(up: true)
        model.returnToPreviousPlace()
    }

    // MARK: - Search in Book

    /// A text book's search result moves the place to the match itself,
    /// keeping where the reader was for Return, and says nothing; a transcript's
    /// path is not taken.
    func testGoingToATextResultMovesToTheMatchAndKeepsTheReturnPlace() {
        let (_, reader) = makeModel()
        XCTAssertFalse(reader.hasSavedPosition)

        reader.goToSearchResult(chapterIndex: 1, characterOffset: 4, inTranscript: false)

        XCTAssertEqual(reader.currentChapterIndex, 1)
        XCTAssertEqual(reader.currentCharacterOffset, 4)
        XCTAssertTrue(reader.hasSavedPosition, "The old place wasn't kept for Return")
        XCTAssertNil(reader.pendingJumpAnnouncement, "A text result left a transcript's \"Moved to\" waiting")
    }

    /// A text book with its text loaded opens the search, and says nothing.
    func testSearchInBookOpensForABookWithText() {
        let (model, _) = makeModel()

        XCTAssertTrue(model.openSearch())
        XCTAssertEqual(posted, [], "Opening the sheet said something")
    }

    /// While the book loads, the button doesn't open the sheet, and says the
    /// Mac's "Loading" words, so a press is never met with silence.
    func testSearchInBookWhileLoadingSaysSo() {
        let (model, reader) = makeModel()
        reader.isLoading = true
        reader.content = nil

        XCTAssertFalse(model.openSearch())
        XCTAssertEqual(posted.map(\.message), ["Loading Weather Notes"])
        XCTAssertEqual(posted.map(\.priority), [.high])
        XCTAssertEqual(delays, [PhoneAnnouncer.delay], "The words didn't wait for the activation's own sounds")
    }

    /// An audiobook with no transcript text doesn't open the sheet, and says
    /// why and how to make one: an imported audiobook is in a package of its
    /// own, so the phone's Book Actions offer Transcribe Audio… for it (DR27),
    /// and the words say where that is, even in this test on the Mac.
    func testSearchInBookForAnUntranscribedAudiobookSaysToTranscribeItInBookActions() {
        let (model, reader) = makeModel(format: .audio, packaged: true)
        XCTAssertTrue(LibraryAudioCommand.isTranscribable(reader.book), "The test's book isn't one the phone could transcribe")
        XCTAssertTrue(PhoneBookActionCommand.commands(for: reader.book).contains(.transcribe), "Book Actions don't offer Transcribe Audio…")

        XCTAssertFalse(model.openSearch())

        XCTAssertEqual(
            posted.map(\.message),
            ["Weather Notes has no transcript to search. Transcribe it first, with Transcribe Audio in Book Actions."]
        )
    }

    /// The Mac's words for a book with no transcript name the command, and
    /// the phone's say where its command is; a book that can't be
    /// transcribed is told of none; and a stale transcript is to be made
    /// again on either, since both now can (DR27).
    func testTheMacsAndThePhonesSearchWordsEachNameTranscribing() {
        let none = { (isPhone: Bool, canTranscribe: Bool) in
            BookSearchWording.noTextToSearch(
                bookTitle: "Weather Notes", canTranscribe: canTranscribe, hasTranscript: false, withheld: nil, isPhone: isPhone
            )
        }
        XCTAssertEqual(none(false, true), "Weather Notes has no transcript to search. Transcribe it first, with Transcribe Audio.")
        XCTAssertEqual(
            none(true, true),
            "Weather Notes has no transcript to search. Transcribe it first, with Transcribe Audio in Book Actions."
        )
        XCTAssertEqual(none(false, false), "Weather Notes has no transcript to search.")
        XCTAssertEqual(none(true, false), "Weather Notes has no transcript to search.")

        for isPhone in [false, true] {
            let stale = BookSearchWording.noTextToSearch(
                bookTitle: "Weather Notes", canTranscribe: true, hasTranscript: true, withheld: .audioChanged, isPhone: isPhone
            )
            XCTAssertTrue(stale.hasPrefix("Weather Notes has no transcript text to search now, because "), stale)
            XCTAssertTrue(stale.hasSuffix("Transcribe it again, then search the new transcript."), stale)
        }
    }

    /// With no book open, the button does nothing and says nothing.
    func testSearchInBookWithNoBookDoesNothing() {
        let model = PhoneReaderModel(
            currentReader: { nil },
            readers: Empty<ReaderViewModel?, Never>().eraseToAnyPublisher(),
            playOrPause: {},
            post: { [weak self] in self?.posted.append($0) }
        )

        XCTAssertFalse(model.openSearch())
        XCTAssertEqual(posted, [])
    }

    // MARK: - Helpers

    /// A model over a paused reader of "Weather Notes", three chapters of
    /// two sentences each, a heading at each chapter's start, moving by
    /// Sentence, its announcements caught here and posted at once.
    private func makeModel(format: BookFormat = .txt, packaged: Bool = false) -> (PhoneReaderModel, ReaderViewModel) {
        let reader = makeReader(format: format, packaged: packaged)
        let preferences = makeSandboxedPreferences("PhoneReaderModel")
        self.preferences = preferences
        let model = PhoneReaderModel(
            currentReader: { reader },
            readers: Just(reader).map(Optional.some).eraseToAnyPublisher(),
            playOrPause: { [weak self] in self?.playPresses += 1 },
            play: { [weak self] in self?.plays += 1 },
            preferences: preferences,
            post: { [weak self] in self?.posted.append($0) },
            schedule: { [weak self] delay, work in
                self?.delays.append(delay)
                work()
            },
            noteEngaged: { [weak self] in self?.engagements += 1 }
        )
        // VoiceOver counts as on, a speaker's start: a summary is said
        // through this, and the app's own voice is never reached.
        model.infoSpeaker = PhoneSpeakInfo(say: { [weak self] in self?.infoSaid.append($0) })
        return (model, reader)
    }

    // MARK: - Speak Info and Speak Full Info (FR86)

    /// The moment the reader's summaries are worded as of.
    private static let infoMoment = Date(timeIntervalSince1970: 1_800_000_000)

    /// What the Mac's reader says for `reader`'s book (`ReaderViewModel
    /// .speakInfo(_:now:)`'s words), less the two notes only the Mac has.
    private func macInfoWords(_ detail: SummaryDetail, of reader: ReaderViewModel) -> String {
        let subject = PhoneSpeakInfo.onPhone(reader.infoSubject(detail, now: Self.infoMoment))
        return LibraryInfoSpeaker.text(for: subject, detail: detail, now: Self.infoMoment)
    }

    /// Speak Info says the book's brief summary, in the words the Mac's
    /// reader says, once, and nothing else is posted; the place stays.
    func testSpeakInfoSaysTheMacsBriefSummaryOnce() {
        let (model, reader) = makeModel()

        let said = model.speakInfo(.brief, now: Self.infoMoment)

        XCTAssertEqual(said, macInfoWords(.brief, of: reader))
        XCTAssertEqual(infoSaid, [macInfoWords(.brief, of: reader)])
        XCTAssertTrue(said?.hasPrefix("Weather Notes. Plain Text. Not in a folder. ") == true, said ?? "nothing")
        XCTAssertEqual(posted, [], "the summary is said by Speak Info's speaker alone")
        XCTAssertEqual(reader.currentChapterIndex, 0)
        XCTAssertEqual(reader.currentCharacterOffset, 0)
        XCTAssertEqual(engagements, 0, "hearing about a book is not reading it")
        XCTAssertEqual(playPresses + plays, 0)
    }

    /// Speak Full Info says the full summary, which begins with the brief
    /// one and adds when the book was added; on the iPhone it never says
    /// "Open in a reader window", which the Mac's reader says of itself.
    func testSpeakFullInfoSaysTheFullSummaryWithoutTheMacsWindowNote() throws {
        let (model, reader) = makeModel()
        reader.libraryViewModel.openBookIDs.insert(reader.book.id)
        let onMac = LibraryInfoSpeaker.text(for: reader.infoSubject(.full, now: Self.infoMoment), detail: .full, now: Self.infoMoment)
        XCTAssertTrue(onMac.contains(LibraryInfoWording.openInWindowNote), onMac)

        let said = try XCTUnwrap(model.speakInfo(.full, now: Self.infoMoment))

        XCTAssertEqual(said, macInfoWords(.full, of: reader))
        XCTAssertEqual(infoSaid, [said])
        XCTAssertTrue(said.hasPrefix(String(macInfoWords(.brief, of: reader).dropLast())), said)
        XCTAssertTrue(said.contains(" Added "), said)
        XCTAssertFalse(said.contains(LibraryInfoWording.openInWindowNote), said)
    }

    /// An item of the Book Actions menu, which closes as it is pressed, says
    /// its summary the way a menu's press does, after the wait for
    /// VoiceOver's focus to return to the button; the same press from the
    /// rotor does not wait that long.
    func testTheMenusPressWaitsAndTheRotorsDoesNot() {
        let (model, reader) = makeModel()
        var afterMenu: [String] = []
        var direct: [String] = []
        model.infoSpeaker = PhoneSpeakInfo(say: { direct.append($0) }, sayAfterMenu: { afterMenu.append($0) })

        model.speakInfo(.brief, now: Self.infoMoment, afterMenu: true)
        model.speakInfo(.brief, now: Self.infoMoment)

        XCTAssertEqual(afterMenu, [macInfoWords(.brief, of: reader)])
        XCTAssertEqual(direct, [macInfoWords(.brief, of: reader)])
    }

    /// An automatic advance closes the first reader. Its open menu
    /// still describes that book, while the rotor describes the new one.
    func testSpeakInfoAfterAutomaticAdvanceKeepsTheMenusBook() {
        let original = makeReader()
        original.close()
        var saved = original.book
        saved.title = "Sunday departures"
        original.libraryViewModel.library = Library(books: [saved])
        let (model, current) = makeModel()
        var afterMenu: [String] = []
        var direct: [String] = []
        model.infoSpeaker = PhoneSpeakInfo(say: { direct.append($0) }, sayAfterMenu: { afterMenu.append($0) })

        model.speakInfo(.brief, now: Self.infoMoment, afterMenu: true, for: original)
        model.speakInfo(.brief, now: Self.infoMoment)

        XCTAssertEqual(afterMenu, [macInfoWords(.brief, of: original)])
        XCTAssertTrue(afterMenu.first?.hasPrefix(saved.title) == true)
        XCTAssertEqual(direct, [macInfoWords(.brief, of: current)])
        XCTAssertNotEqual(afterMenu, direct)
    }

    /// Book Actions' two actions on the Actions rotor reach the same words:
    /// the brief summary, then the full one, each said once.
    func testBookActionsActionsSayTheSummaries() {
        let (model, reader) = makeModel()
        let actions = model.description(of: .bookActions)?.actions ?? []
        XCTAssertEqual(actions, [.spokenInfo(.brief), .spokenInfo(.full)])

        actions.forEach(model.perform)

        XCTAssertEqual(infoSaid.count, 2)
        XCTAssertEqual(infoSaid.first, LibraryInfoSpeaker.text(
            for: PhoneSpeakInfo.onPhone(reader.infoSubject(.brief)), detail: .brief, now: Date()
        ))
        XCTAssertTrue(infoSaid.last?.contains(" Added ") == true, infoSaid.last ?? "nothing")
        XCTAssertEqual(posted, [])
    }

    /// A jump from the Headings, Bookmarks, or Go To sheet engages the book.
    func testAJumpFromASheetEngagesTheBook() {
        let (model, _) = makeModel()
        XCTAssertEqual(engagements, 0)
        model.noteJumped()
        XCTAssertEqual(engagements, 1)
    }

    /// A stopped reader of a text book held in memory: nothing plays, and
    /// nothing is read from disk.
    private func makeReader(format: BookFormat = .txt, packaged: Bool = false) -> ReaderViewModel {
        let book = Book(
            title: "Weather Notes",
            format: format,
            filePath: "/tmp/\(UUID().uuidString)-weather-notes.txt",
            md5Hash: UUID().uuidString,
            tmbDirectoryName: packaged ? "weather-notes.tmb" : ""
        )
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let reader = ReaderViewModel(
            book: book,
            libraryViewModel: library,
            settingsViewModel: SettingsViewModel(initializeServices: false)
        )
        reader.silenceSpeechForTesting()
        let texts = [
            ("Morning", "Clouds came early. The wind rose at noon. It fell by evening."),
            ("The Crossing", "The ferry left late. Nobody minded the wait."),
            ("Harbor", "Lamps were lit. The day was done."),
        ]
        let chapters = texts.enumerated().map { index, entry in
            Chapter(
                title: entry.0,
                text: entry.1,
                headings: [Heading(level: 1, text: entry.0, chapterIndex: index, characterOffset: 0)]
            )
        }
        reader.content = DocumentContent(title: book.title, author: book.author, chapters: chapters)
        reader.isLoading = false
        return reader
    }
}
