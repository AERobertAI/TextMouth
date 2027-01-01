import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The iPhone's audio editor as the app holds it (FR53, phase E1): Edit
/// Audio… through the launcher's shared steps and the phone's own services;
/// one editor at a time; the track question and the start-over question
/// answered from the root's sheet and alert; audio that is never decoded in
/// the app (Ogg) refused before a session opens; closing, which asks about
/// unsaved edits as the Mac does; and the player that asks the audio session
/// before each play. No test makes an `AVPlayer`, plays a sound, or lists a
/// microphone: the hub is given a silent player and recorder.
@MainActor
final class PhoneAudioEditorHubTests: XCTestCase {

    // MARK: - A Hub for a Test

    /// What a test's hub was asked of the app around it.
    @MainActor
    private final class World {
        /// The hub.
        let hub = PhoneAudioEditorHub()
        /// The players the hub made, each silent.
        var players: [FakeAudioEditorPlayer] = []
        /// The readers asked to close.
        var closedReaders: [UUID] = []
        /// How many times the playing book was paused.
        var pauses = 0
        /// How many times the audio session was let go.
        var audioEnds = 0
        /// The holds begun, by name, and how many have ended.
        var holds: [String] = []
        var holdsEnded = 0
        /// Whether the audio session lets audio start.
        var audioMayStart = true
        /// The holds for recording, begun and ended, in order.
        var recordingHolds: [String] = []
        /// What the hub said.
        var said: [String] = []
        /// The books whose editors closed.
        var closedBooks: [UUID] = []
        /// Follows the hub's closings.
        private var closings: AnyCancellable?

        /// A hub joined to this world, with a silent player and recorder.
        init(for test: XCTestCase) throws {
            let recorder = try SilentEditorRecorder(for: test).recorder
            hub.makeRecorder = { recorder }
            hub.makePlayer = { [weak self] in
                let player = FakeAudioEditorPlayer()
                self?.players.append(player)
                return player
            }
            hub.closeReader = { [weak self] in self?.closedReaders.append($0) }
            hub.pausePlayingBook = { [weak self] in self?.pauses += 1 }
            hub.audioEnded = { [weak self] in self?.audioEnds += 1 }
            hub.audioMayStart = { [weak self] in self?.audioMayStart ?? true }
            hub.announce = { [weak self] in self?.said.append($0) }
            hub.beginRecordingHold = { [weak self] in self?.recordingHolds.append("begin") }
            hub.endRecordingHold = { [weak self] in self?.recordingHolds.append("end") }
            hub.beginHold = { [weak self] name in
                self?.holds.append(name)
                return { [weak self] in self?.holdsEnded += 1 }
            }
            closings = hub.closedBooks.sink { [weak self] in self?.closedBooks.append($0) }
            // An editor a test left open is closed, its session with it,
            // before the book's folder goes.
            test.addTeardownBlock { @MainActor [hub] in
                await hub.screen?.model.session.markersKept()
                hub.close()
            }
        }

        /// Opens `book` through the launcher's shared steps and the phone's
        /// services, as a Library row's Edit Audio… does.
        func edit(_ book: Book, in library: LibraryViewModel) async -> AudioEditorLauncher.Outcome {
            await AudioEditorLauncher.open(book, in: library, from: nil, controller: hub, services: .phone(hub))
        }
    }

    // MARK: - Opening

    /// Edit Audio… on a book of one file opens the editor's screen at once:
    /// whichever book plays is paused, the preview is loaded into a player
    /// the audio session is asked about, and a second Edit Audio… meanwhile
    /// opens nothing more.
    func testEditAudioOpensTheEditorsScreen() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 2, for: self)
        let world = try World(for: self)

        let outcome = await world.edit(fixture.book, in: fixture.library)

        XCTAssertEqual(outcome, .opened(track: nil))
        let screen = try XCTUnwrap(world.hub.screen)
        XCTAssertEqual(screen.model.bookID, fixture.book.id)
        XCTAssertEqual(screen.model.windowTitle, "Edit Audio: Harbour Survey")
        XCTAssertTrue(world.hub.isOpen(fixture.book.id))
        XCTAssertEqual(world.pauses, 1, "the book that plays is paused once as the editor opens")
        XCTAssertEqual(world.players.count, 1)
        let loaded = await eventually { screen.model.hasPreview }
        XCTAssertTrue(loaded, "the preview never loaded")
        XCTAssertEqual(world.players.first?.loadedAt, [0])

        // The open editor covers the screen: it "comes forward", and no second opens.
        let again = await world.edit(fixture.book, in: fixture.library)
        XCTAssertEqual(again, .broughtForward)
        XCTAssertEqual(world.said.last, AudioEditorWording.alreadyOpen(book: "Harbour Survey"))
        XCTAssertFalse(world.hub.beginOpening(UUID()), "one editor at a time")
        XCTAssertEqual(world.players.count, 1)
    }

    /// A book of several tracks asks which in the phone's sheet of choices,
    /// numbered by chapter name; the answer is handed on once the sheet has
    /// closed, and the editor opens on the track chosen. Cancel opens
    /// nothing.
    func testABookOfSeveralTracksAsksWhichInASheet() async throws {
        let manifest = AudioManifest(chapters: ["a.wav": "First Crossing", "b.wav": "Second Crossing"])
        let fixture = try AudioEditorTestBook.tracks(manifest: manifest, for: self)
        let world = try World(for: self)
        let hub = world.hub

        async let opening = world.edit(fixture.book, in: fixture.library)
        let asked = await eventually { hub.trackQuestion != nil }
        XCTAssertTrue(asked, "the track question was never asked")
        XCTAssertEqual(hub.trackQuestion?.choices.map(\.label), ["1. First Crossing", "2. Second Crossing"])
        XCTAssertNil(hub.screen, "the editor opened before the question was answered")
        // The sheet dismisses itself, which clears the question, and only then hands over the choice.
        hub.trackQuestion = nil
        hub.chooseTrack(at: 1)
        XCTAssertNil(hub.screen, "the editor opened over a sheet still on screen")
        hub.trackQuestionClosed()
        let outcome = await opening

        XCTAssertEqual(outcome, .opened(track: "Second Crossing"))
        XCTAssertEqual(hub.screen?.model.session.audioFile, "audio/b.wav")
        XCTAssertEqual(hub.screen?.model.windowTitle, "Edit Audio: audio, Second Crossing")
        XCTAssertNil(hub.trackQuestion)
        hub.close()

        // Cancel: the sheet closes with nothing chosen.
        async let cancelling = world.edit(fixture.book, in: fixture.library)
        let askedAgain = await eventually { hub.trackQuestion != nil }
        XCTAssertTrue(askedAgain)
        hub.trackQuestionClosed()
        let cancelled = await cancelling
        XCTAssertEqual(cancelled, .cancelled)
        XCTAssertNil(hub.screen)
        // A second closing answers nothing more.
        hub.trackQuestionClosed()
    }

    /// The start-over question is an alert in the Mac's words, answered by
    /// its button, or with no when the alert goes without one.
    func testTheStartOverQuestionIsAnsweredFromItsAlert() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self)
        let hub = try World(for: self).hub

        async let yes = hub.confirmStartOver(for: fixture.book, reason: .historyUnreadable)
        let asked = await eventually { hub.alert != nil }
        XCTAssertTrue(asked)
        XCTAssertEqual(hub.alert, .startOver(bookTitle: "Harbour Survey", reason: .historyUnreadable))
        XCTAssertEqual(hub.alert?.title, AudioEditorWording.historyUnusableQuestion(book: "Harbour Survey"))
        XCTAssertEqual(hub.alert?.message, AudioEditorWording.historyUnusableExplanation)
        // What goes and what stays, and no claim that a copy exists already (FU110).
        for words in ["markers of every track", "recordings stay", "is kept there first"] {
            XCTAssertTrue(AudioEditorWording.historyUnusableExplanation.contains(words), "no \"\(words)\"")
        }
        XCTAssertFalse(AudioEditError.historyUnusable("damaged").localizedDescription.contains("copy"))
        // The alert may be told closed before its button's action runs: the button's answer still wins.
        hub.alertClosed()
        hub.answerStartOver(true)
        let startsOver = await yes
        XCTAssertTrue(startsOver)
        XCTAssertNil(hub.alert)

        async let no = hub.confirmStartOver(for: fixture.book, reason: .historyUnreadable)
        let askedAgain = await eventually { hub.alert != nil }
        XCTAssertTrue(askedAgain)
        hub.alertClosed()
        let declined = await no
        XCTAssertFalse(declined)
    }

    /// A book whose audio is Ogg is refused before a session opens, in an
    /// alert that says why: Apple's decoder never sees the file, which here
    /// holds no sound, and no player is made. As the alert says, the library
    /// converts the book then, and Edit Audio… opens it once that has ended
    /// (B88).
    func testOggAudioIsConvertedBeforeASessionOpens() async throws {
        let fixture = try AudioEditorTestBook.make(named: "Harbour Survey.ogg", for: self) { url in
            try Data(OggStreamBuilder.opusStream(granule: 48_312)).write(to: url)
        }
        let library = fixture.library
        library.oggConversion.tool = try .writingSilence(
            at: makeSandboxDirectory("Harbour Survey Converter").appendingPathComponent("silence.m4a")
        )
        XCTAssertTrue(ImportAudioConverter.isNeverDecodedInApp(fixture.book.bookFileURL))
        let world = try World(for: self)

        let outcome = await world.edit(fixture.book, in: library)

        let sentence = AudioEditorWording.openFailed(book: "Harbour Survey", reason: ReaderOggWording.needsConverting)
        XCTAssertEqual(outcome, .refused(sentence))
        XCTAssertEqual(world.hub.alert, .failure(sentence))
        XCTAssertEqual(world.hub.alert?.title, AudioEditorWording.openFailedTitle)
        XCTAssertNil(world.hub.screen)
        XCTAssertTrue(world.players.isEmpty, "a player was made for audio that is never decoded")
        XCTAssertFalse(world.hub.isOpen(fixture.book.id))
        XCTAssertTrue(world.hub.beginOpening(fixture.book.id), "the book stayed marked as opening")
        world.hub.endOpening(fixture.book.id)

        let ended = await eventually(timeout: 30) { !library.oggConversion.isConverting(fixture.book.id) }
        XCTAssertTrue(ended, "the conversion never ended")
        let converted = try XCTUnwrap(library.bookByID(fixture.book.id))
        let afterwards = await world.edit(converted, in: library)
        XCTAssertEqual(afterwards, .opened(track: nil))
    }

    /// A book open in a reader has that reader closed first, by the
    /// session, with the Mac's sentence.
    func testABookOpenInAReaderHasItClosedFirst() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self)
        let world = try World(for: self)
        let library = fixture.library
        let bookID = fixture.book.id
        library.audioEditActivity.setOpenInReader(bookID, true)
        addTeardownBlock { @MainActor in library.audioEditActivity.setOpenInReader(bookID, false) }
        // The session's reader closes when asked.
        world.hub.closeReader = { [weak world, weak library] id in
            world?.closedReaders.append(id)
            library?.audioEditActivity.setOpenInReader(id, false)
        }

        let outcome = await world.edit(fixture.book, in: library)

        XCTAssertEqual(outcome, .opened(track: nil))
        XCTAssertEqual(world.closedReaders, [bookID])
        XCTAssertEqual(world.said.first, AudioEditorWording.closingReader(book: "Harbour Survey"))
    }

    // MARK: - Closing

    /// Close with nothing to save closes at once: the player and the
    /// session are let go, the audio session too, and the Library hears
    /// which book's editor closed.
    func testCloseWithNothingToSaveClosesAtOnce() async throws {
        let harness = try await openRamp(seconds: 4)
        let world = try World(for: self)
        world.hub.present(harness.model)
        XCTAssertTrue(world.hub.isOpen(harness.model.bookID))

        world.hub.requestClose()

        XCTAssertNil(world.hub.screen)
        XCTAssertFalse(world.hub.isAskingAboutUnsavedEdits)
        XCTAssertTrue(harness.player.isClosed)
        XCTAssertEqual(world.audioEnds, 1)
        XCTAssertTrue(world.closedBooks.isEmpty, "the Library was told before the screen had gone")
        world.hub.screenDismissed()
        XCTAssertEqual(world.closedBooks, [harness.model.bookID])
        // Closing again, or a second report of the screen going, does nothing.
        world.hub.requestClose()
        world.hub.close()
        world.hub.screenDismissed()
        XCTAssertEqual(world.closedBooks.count, 1)
        XCTAssertEqual(world.audioEnds, 1)
    }

    /// Close with unsaved edits asks first, as the Mac's window does: Cancel
    /// keeps the editor open, and Discard closes it with the audio as saved.
    func testCloseWithUnsavedEditsAsksFirst() async throws {
        let harness = try await openRamp(seconds: 6)
        let model = harness.model
        let world = try World(for: self)
        world.hub.present(model)
        model.select(AudioTimeRange(start: 1, end: 3))
        await model.cut()
        XCTAssertEqual(model.closeNeed, .unsavedEdits)

        world.hub.requestClose()
        XCTAssertTrue(world.hub.isAskingAboutUnsavedEdits)
        XCTAssertNotNil(world.hub.screen, "the editor closed before its question was answered")

        await world.hub.answerUnsavedEdits(.cancel)
        XCTAssertFalse(world.hub.isAskingAboutUnsavedEdits)
        XCTAssertNotNil(world.hub.screen, "Cancel closed the editor")
        XCTAssertTrue(world.closedBooks.isEmpty)

        world.hub.requestClose()
        await world.hub.answerUnsavedEdits(.discard)
        XCTAssertNil(world.hub.screen)
        world.hub.screenDismissed()
        XCTAssertEqual(world.closedBooks, [model.bookID])
        XCTAssertTrue(harness.player.isClosed)
    }

    /// Close with unsaved edits and Save writes them into the book's file,
    /// then closes.
    func testCloseAndSaveSavesThenCloses() async throws {
        let harness = try await openRamp(seconds: 6)
        let model = harness.model
        let world = try World(for: self)
        world.hub.present(model)
        model.select(AudioTimeRange(start: 1, end: 3))
        await model.cut()

        world.hub.requestClose()
        await world.hub.answerUnsavedEdits(.save)

        XCTAssertNil(world.hub.screen)
        XCTAssertFalse(model.session.hasUnsavedEdits)
        world.hub.screenDismissed()
        XCTAssertEqual(world.closedBooks, [model.bookID])
    }

    /// The app is held running through each stretch of the editor's work,
    /// an edit or a save, so it goes on when the phone is locked, and each
    /// hold ends with its work.
    func testTheAppIsHeldRunningWhileTheEditorWorks() async throws {
        let harness = try await openRamp(seconds: 6)
        let model = harness.model
        let world = try World(for: self)
        world.hub.present(model)
        XCTAssertTrue(world.holds.isEmpty)

        model.select(AudioTimeRange(start: 1, end: 3))
        await model.cut()

        XCTAssertEqual(world.holds, ["Editing audio"])
        XCTAssertEqual(world.holdsEnded, 1)
    }

    /// Leaving the foreground, or an interruption such as a call, pauses
    /// audio the editor plays, where it is, and says where in the Mac's
    /// words; with nothing playing, nothing happens.
    func testLeavingTheForegroundPausesWhatTheEditorPlays() async throws {
        let harness = try await openRamp(seconds: 6)
        let model = harness.model
        let world = try World(for: self)
        world.hub.present(model)
        let saidBefore = harness.announcements.sentences.count
        world.hub.appLeftForeground()
        XCTAssertEqual(harness.announcements.sentences.count, saidBefore)

        model.togglePlay()
        harness.player.tick(to: 2.5)
        XCTAssertTrue(model.isPlaying)
        world.hub.audioInterrupted()

        XCTAssertFalse(model.isPlaying)
        XCTAssertEqual(model.cursor, 2.5, accuracy: 0.000_1)
        XCTAssertEqual(harness.announcements.sentences.last, AudioEditorWording.paused(at: 2.5))
    }

    // MARK: - A Save in the Background

    /// A save asks the system for one continued processing task as it
    /// begins, titled as its progress sheet and subtitled with the book, moves
    /// its bar forward only, and ends it with the save; an edit, which shows
    /// no progress, asks for none.
    func testASaveRunsInTheSystemsTask() async throws {
        let harness = try await openRamp(seconds: 6)
        let model = harness.model
        let world = try World(for: self)
        let tasks = RecordedTasks()
        world.hub.tasking = tasks.tasking
        world.hub.present(model)

        model.select(AudioTimeRange(start: 1, end: 3))
        await model.cut()
        XCTAssertTrue(tasks.begun.isEmpty, "an edit asked for a task")

        let saved = await model.save()
        XCTAssertTrue(saved)

        XCTAssertEqual(tasks.begun.map(\.title), [AudioEditorWording.savingTitle])
        XCTAssertEqual(tasks.begun.map(\.subtitle), ["Harbour Survey"])
        let units = tasks.task.updates.map(\.completedUnits)
        XCTAssertFalse(units.isEmpty, "the task was never told how far the save was")
        XCTAssertEqual(units, units.sorted(), "the task's bar went back")
        XCTAssertEqual(tasks.task.finishes, [true])

        // The editor closing ends nothing twice.
        world.hub.close()
        XCTAssertEqual(tasks.task.finishes, [true])
    }

    /// The listener and the system each hear how Save ended (B464).
    /// A reader's refusal and Cancel leave the same edit ready to retry.
    func testFailedCancelledAndRetriedSavesTellTheTaskTheirResults() async throws {
        let section = AudioSegment(title: "Entry", file: "a.wav", startTime: 0, endTime: 0.25)
        let fixture = try AudioEditorTestBook.tracks(manifest: AudioManifest(segments: [section]), for: self)
        let harness = try await EditorHarness.open(fixture, for: self, track: .init(path: "audio/a.wav", title: "a"))
        let model = harness.model, world = try World(for: self), tasks = RecordedTasks()
        world.hub.tasking = tasks.tasking
        world.hub.present(model)
        try await model.session.perform(.cut(.init(start: 0.05, end: 0.1)))

        fixture.library.openBookIDs = [fixture.book.id]
        let refused = await model.save()
        fixture.library.openBookIDs = []
        XCTAssertFalse(refused)
        XCTAssertEqual(tasks.task.finishes, [false])
        XCTAssertEqual(model.lastMessage, AudioEditorWording.saveFailed(AudioEditError.bookIsOpen.localizedDescription))

        let cancel = model.$progress.sink { [weak model] progress in
            if progress != nil { model?.cancelSectionSave() }
        }
        let stopped = await model.save()
        cancel.cancel()
        XCTAssertFalse(stopped)
        XCTAssertEqual(tasks.task.finishes, [false, false])
        XCTAssertEqual(harness.announcements.sentences.last, AudioEditorWording.saveCancelled)
        XCTAssertTrue(model.session.hasUnsavedEdits)

        let saved = await model.save()
        XCTAssertTrue(saved, model.lastMessage)
        XCTAssertEqual(tasks.task.finishes, [false, false, true])
        XCTAssertEqual(tasks.begun.count, 3)
        XCTAssertEqual(model.lastMessage, AudioEditorWording.saved(model.duration, renamedTo: nil))
    }

    /// The same progress sheet covers exports, including a refused name.
    func testTaskOnlyReportsAnExportDeliveredToItsFile() async throws {
        let harness = try await openRamp(seconds: 1)
        let model = harness.model, world = try World(for: self), tasks = RecordedTasks()
        world.hub.tasking = tasks.tasking
        world.hub.present(model)
        let folder = try makeSandboxDirectory("export-task")
        let target = folder.appendingPathComponent("Recording.wav")
        await model.export(as: .wav, to: target)
        XCTAssertEqual(tasks.task.finishes, [true])
        XCTAssertEqual(model.lastMessage, AudioEditorWording.exported(file: target.lastPathComponent))
        await model.export(as: .wav, to: target)
        XCTAssertEqual(tasks.task.finishes, [true, false])
        XCTAssertTrue(model.lastMessage.hasPrefix("The audio couldn't be exported."))
        XCTAssertNil(model.progress)
    }

    /// A task the system ends early, by its expiry or Cancel on the Lock
    /// Screen, is let go once and not asked for again for that save, which
    /// goes on; the next save asks anew.
    func testATaskTheSystemEndsIsLetGoOnce() async throws {
        let harness = try await openRamp(seconds: 6)
        let model = harness.model
        let world = try World(for: self)
        let tasks = RecordedTasks()
        world.hub.tasking = tasks.tasking
        world.hub.present(model)

        // A save under way, as its progress says, moved on by hand.
        model.progress = AudioEditorProgress(title: AudioEditorWording.savingTitle, detail: "", fraction: 0.2)
        XCTAssertEqual(tasks.begun.count, 1)
        tasks.expire()
        let letGo = await eventually { tasks.task.finishes == [false] }
        XCTAssertTrue(letGo, "the expired task was not ended: \(tasks.task.finishes)")
        let toldBefore = tasks.task.updates.count

        model.progress?.fraction = 0.6
        model.progress = nil
        XCTAssertEqual(tasks.begun.count, 1, "a task the system ended was asked for again")
        XCTAssertEqual(tasks.task.updates.count, toldBefore, "a task that had ended was told more")
        XCTAssertEqual(tasks.task.finishes, [false])

        model.progress = AudioEditorProgress(title: AudioEditorWording.exportingTitle, detail: "", fraction: 0)
        XCTAssertEqual(tasks.begun.map(\.title), [AudioEditorWording.savingTitle, AudioEditorWording.exportingTitle])
        model.endProgress(success: true)
        XCTAssertEqual(tasks.task.finishes, [false, true])
    }

    /// An expiry may be waiting for the main actor when a save ends.
    /// Only the second task can cancel the second section save (B465).
    func testExpiredTaskCannotCancelTheNextSectionSave() async throws {
        let harness = try await openRamp(seconds: 1)
        let model = harness.model, world = try World(for: self)
        let first = RecordedTasks(), second = RecordedTasks()
        world.hub.tasking = first.tasking
        world.hub.present(model)
        model.progress = AudioEditorProgress(title: "Save", detail: "", fraction: 0.9)
        first.expire()
        model.endProgress(success: true)

        world.hub.tasking = second.tasking
        let stop = ImportCancellation()
        model.sectionSave = stop
        model.progress = AudioEditorProgress(title: "Save", detail: "", fraction: 0)
        await waitForMainQueueTurnAsync()
        XCTAssertFalse(stop.isCancelled)
        XCTAssertTrue(model.sectionSave === stop)
        XCTAssertEqual(first.task.finishes, [true])
        XCTAssertEqual(second.task.finishes, [])

        second.expire()
        second.expire()
        await waitForMainQueueTurnAsync()
        XCTAssertTrue(stop.isCancelled)
        XCTAssertNil(model.sectionSave)
        model.endProgress(success: false)
        XCTAssertEqual(second.task.finishes, [false])
    }

    // MARK: - Keys

    /// A key for a command that can't act now says why, as on the Mac: the iPhone's did nothing, so Command-S with nothing to
    /// save sounded like a save that never ended. While a punch-in records it stays silent, since the microphone would hear it.
    func testTheKeyOfACommandThatCannotActSaysWhy() async throws {
        let harness = try await openRamp(seconds: 6)
        let world = try World(for: self)
        world.hub.present(harness.model)
        let reasons: [(ShortcutAction, String)] = [
            (.editorStop, AudioEditorWording.notPlaying),
            (.editorPlaySelection, AudioEditorWording.noSelection),
            (.editorCut, AudioEditorWording.noSelection),
            (.editorPaste, AudioEditorWording.nothingToPaste),
            (.editorSave, AudioEditorWording.nothingToSave),
            (.editorRevert, AudioEditorWording.nothingToRevert)
        ]
        for (command, reason) in reasons {
            let press = try XCTUnwrap(world.hub.handler(for: command), "\(command.rawValue) does nothing")
            let before = harness.announcements.sentences.count
            press()
            let spoke = await eventually { harness.announcements.sentences.count > before }
            XCTAssertTrue(spoke, "\(command.rawValue) said nothing")
            XCTAssertEqual(harness.announcements.sentences.last, reason, command.rawValue)
        }

        world.hub.perform(.editorPunchIn)
        let recording = await eventually { harness.model.punchIn?.isRecording == true }
        XCTAssertTrue(recording, "the punch-in never began recording")
        XCTAssertNil(world.hub.handler(for: .editorSave), "Save's key would speak into the take")
        XCTAssertNotNil(world.hub.handler(for: .editorPunchIn), "the take's own key must end it")
        world.hub.perform(.editorClearSelection)
        let ended = await eventually { harness.model.punchIn == nil && !harness.model.isWorking }
        XCTAssertTrue(ended, "the take was not discarded")
    }

    // MARK: - Punch In (Phase E3)

    /// Punch In from the screen holds the audio session for recording from
    /// before the microphones are read until the take has ended and is in
    /// the audio; every other command goes straight to the Mac's model.
    func testPunchInHoldsTheAudioSessionForItsTake() async throws {
        let harness = try await openRamp(seconds: 6)
        let model = harness.model
        let world = try World(for: self)
        world.hub.present(model)

        world.hub.perform(.editorSelectAll)
        XCTAssertEqual(model.selection, AudioTimeRange(start: 0, end: 6))
        XCTAssertTrue(world.recordingHolds.isEmpty, "a command that records nothing held the session")
        model.select(AudioTimeRange(start: 2, end: 3))

        world.hub.perform(.editorPunchIn)
        XCTAssertEqual(world.recordingHolds, ["begin"], "the hold must begin before the microphones are read")
        let recording = await eventually { model.punchIn?.isRecording == true }
        XCTAssertTrue(recording, "the punch-in never began recording")
        XCTAssertTrue(world.hub.holdsRecording)
        await harness.backend.record(seconds: 1.5)

        // While it records, Close is refused in the Mac's words.
        world.hub.requestClose()
        XCTAssertNotNil(world.hub.screen)
        XCTAssertEqual(harness.announcements.sentences.last, AudioEditorWording.closeWhileRecording)

        // Punch In again is Stop Recording: the take replaces the selection.
        world.hub.perform(.editorPunchIn)
        let kept = await eventually { model.punchIn == nil && !model.isWorking && abs(model.duration - 6.5) < 0.001 }
        XCTAssertTrue(kept, "the take was not kept")
        XCTAssertEqual(world.recordingHolds, ["begin", "end"])
        XCTAssertFalse(world.hub.holdsRecording)
    }

    /// A punch-in that never begins, its microphone refused, lets the hold
    /// go at once and says why; one abandoned as the editor closes lets it
    /// go too.
    func testAPunchInThatNeverBeginsOrIsAbandonedLetsTheHoldGo() async throws {
        let refusing = try await EditorHarness.open(
            try AudioEditorTestBook.ramp(seconds: 2, for: self), for: self, permission: FakeMicrophonePermission(.denied)
        )
        let world = try World(for: self)
        world.hub.present(refusing.model)

        world.hub.perform(.editorPunchIn)
        let letGo = await eventually { world.recordingHolds == ["begin", "end"] }
        XCTAssertTrue(letGo, "a refused punch-in kept the session held: \(world.recordingHolds)")
        XCTAssertNil(refusing.model.punchIn)
        XCTAssertEqual(refusing.announcements.sentences.last, RecordingFailure.permission(.denied).errorDescription)
        world.hub.close()

        let harness = try await openRamp(seconds: 4)
        let second = try World(for: self)
        second.hub.present(harness.model)
        second.hub.perform(.editorPunchIn)
        let recording = await eventually { harness.model.punchIn?.isRecording == true }
        XCTAssertTrue(recording)
        second.hub.close()
        XCTAssertEqual(second.recordingHolds, ["begin", "end"])
        XCTAssertNil(harness.model.punchIn)
    }

    /// A punch-in discarded during its count-in keeps the session held until
    /// its recorder has started and been stopped: the recorder opens the
    /// microphone once the count-in ends, and a hold let go before that
    /// would leave the session in the recording's category for every later
    /// play.
    func testAPunchInDiscardedDuringItsCountInHoldsTheSessionUntilItsRecorderHasStopped() async throws {
        let countIn = HeldCountIn(for: self)
        let harness = try await EditorHarness.open(
            try AudioEditorTestBook.ramp(seconds: 4, for: self), for: self, countIn: { await countIn.hold() }
        )
        let model = harness.model
        let world = try World(for: self)
        world.hub.present(model)

        world.hub.perform(.editorPunchIn)
        let waiting = await eventually { countIn.isWaiting }
        XCTAssertTrue(waiting, "the punch-in never reached its count-in")
        // Clear Selection discards a punch-in, here before it records.
        world.hub.perform(.editorClearSelection)
        let discarded = await eventually { model.punchIn == nil }
        XCTAssertTrue(discarded)
        XCTAssertEqual(world.recordingHolds, ["begin"], "the hold was let go while the recorder was still starting")
        XCTAssertTrue(world.hub.holdsRecording)

        countIn.end()
        let letGo = await eventually { world.recordingHolds == ["begin", "end"] }
        XCTAssertTrue(letGo, "the hold was never let go: \(world.recordingHolds)")
        XCTAssertFalse(world.hub.holdsRecording)
        let calls = await harness.backend.calls
        XCTAssertEqual(calls.last, "stop", "the capture that began after the discard was not stopped")
        XCTAssertTrue(model.recorder.service.canStart)
        XCTAssertEqual(model.duration, 4, accuracy: 0.000_1)
    }

    /// Punch In pauses a book that plays before its take: one can have begun
    /// since the editor opened, from the lock screen or a headset, and no
    /// book may play into a take.
    func testPunchInPausesABookThatPlays() async throws {
        let harness = try await openRamp(seconds: 4)
        let world = try World(for: self)
        world.hub.present(harness.model)
        XCTAssertEqual(world.pauses, 1, "the book is paused once as the editor opens")

        world.hub.perform(.editorWhereAmI)
        XCTAssertEqual(world.pauses, 1, "a command that records nothing paused the book")

        world.hub.perform(.editorPunchIn)
        XCTAssertEqual(world.pauses, 2, "a book could play into the take")
        let recording = await eventually { harness.model.punchIn?.isRecording == true }
        XCTAssertTrue(recording)
        // Stop Recording pauses nothing more.
        world.hub.perform(.editorPunchIn)
        let ended = await eventually { harness.model.punchIn == nil && !harness.model.isWorking }
        XCTAssertTrue(ended)
        XCTAssertEqual(world.pauses, 2)
    }

    // MARK: - What the System Does to a Punch-In

    /// An editor recording a punch-in over the selection from 2 to 3 seconds
    /// of a 6-second ramp, with 1.5 seconds recorded, in a hub of its own.
    private func punchingIn() async throws -> (harness: EditorHarness, world: World) {
        let harness = try await openRamp(seconds: 6)
        let world = try World(for: self)
        world.hub.present(harness.model)
        harness.model.select(AudioTimeRange(start: 2, end: 3))
        world.hub.perform(.editorPunchIn)
        let recording = await eventually { harness.model.punchIn?.isRecording == true }
        XCTAssertTrue(recording, "the punch-in never began recording")
        await harness.backend.record(seconds: 1.5)
        return (harness, world)
    }

    /// Whether `harness`'s punch-in has ended with its 1.5 seconds kept in
    /// place of the selected second, and `world`'s hold let go.
    private func takeWasKept(_ harness: EditorHarness, _ world: World) async -> Bool {
        await eventually {
            harness.model.punchIn == nil && !harness.model.isWorking && abs(harness.model.duration - 6.5) < 0.001
                && world.recordingHolds == ["begin", "end"]
        }
    }

    /// What `harness`'s capture backend was asked, read until it holds a
    /// "resume" or two seconds have gone: the hub asks from a task of its
    /// own.
    private func callsOnceCaptureWasLookedAt(_ harness: EditorHarness) async throws -> [String] {
        var calls = await harness.backend.calls
        for _ in 0..<100 where !calls.contains("resume") {
            try await Task.sleep(for: .milliseconds(20))
            calls = await harness.backend.calls
        }
        return calls
    }

    /// A change of the audio hardware under a punch-in, as choosing a
    /// Bluetooth microphone makes a moment after the take began, starts its
    /// capture again: the system stops the engine over such a change, and
    /// the take would count as recording and hear nothing. The editor's own
    /// change of category, and an event with no punch-in, do nothing.
    func testAHardwareChangeDuringAPunchInStartsItsCaptureAgain() async throws {
        let (harness, world) = try await punchingIn()

        world.hub.heard(.routeChanged(.categoryChange))
        world.hub.heard(.engineConfigurationChanged)
        let calls = try await callsOnceCaptureWasLookedAt(harness)
        XCTAssertEqual(calls.filter { $0 == "resume" }.count, 1, "capture was not started again, once: \(calls)")
        XCTAssertEqual(harness.model.punchIn?.isRecording, true, "the take ended over a change it could go on through")
        XCTAssertEqual(world.recordingHolds, ["begin"])

        world.hub.perform(.editorPunchIn)
        let kept = await takeWasKept(harness, world)
        XCTAssertTrue(kept, "the take was not kept")
        // With no punch-in, an event is nobody's.
        world.hub.heard(.engineConfigurationChanged)
        world.hub.heard(.interruptionBegan(becauseRouteDisconnected: false))
        XCTAssertNil(harness.model.punchIn)
    }

    /// A punch-in whose capture can't start again after a change of
    /// hardware, or whose microphone has gone, ends with its take kept: the
    /// editor has no Resume for a take the recorder paused.
    func testAPunchInWhoseCaptureCannotGoOnEndsWithItsTakeKept() async throws {
        let (harness, world) = try await punchingIn()
        await harness.backend.failResumes(with: RecordingCaptureError.didNotStart("the input is in use"))
        world.hub.heard(.routeChanged(.newDeviceAvailable))
        let kept = await takeWasKept(harness, world)
        XCTAssertTrue(kept, "a take whose capture stopped was not ended and kept: \(world.recordingHolds)")
        XCTAssertEqual(harness.model.selection, AudioTimeRange(start: 2, end: 3.5))

        // The microphone itself gone: the take ends, kept, with no try at capture.
        let (second, secondWorld) = try await punchingIn()
        second.catalog.connected = [TestMicrophones.airPods]
        secondWorld.hub.heard(.routeChanged(.oldDeviceUnavailable))
        let keptToo = await takeWasKept(second, secondWorld)
        XCTAssertTrue(keptToo, "a take whose microphone left was not ended and kept")
        let calls = await second.backend.calls
        XCTAssertFalse(calls.contains("resume"), "capture was tried from a microphone that had gone: \(calls)")
    }

    /// A call or Siri during a punch-in ends it with its take kept, as does
    /// the media services' reset: the system has stopped the microphone, and
    /// the user's rule is that a call keeps the take.
    func testAnInterruptionDuringAPunchInKeepsItsTake() async throws {
        let (harness, world) = try await punchingIn()
        world.hub.heard(.interruptionBegan(becauseRouteDisconnected: false))
        let kept = await takeWasKept(harness, world)
        XCTAssertTrue(kept, "the take a call interrupted was not kept")
        XCTAssertEqual(harness.announcements.sentences.last, AudioEditorWording.punchedIn(1.5, replacing: 1, now: 6.5))
        // The interruption's end resumes nothing and says nothing more.
        let said = harness.announcements.sentences.count
        world.hub.heard(.interruptionEnded(shouldResume: true))
        XCTAssertEqual(harness.announcements.sentences.count, said)

        let (second, secondWorld) = try await punchingIn()
        secondWorld.hub.heard(.mediaServicesReset)
        let keptToo = await takeWasKept(second, secondWorld)
        XCTAssertTrue(keptToo, "the take a media reset stopped was not kept")
    }

    /// A change of hardware while a punch-in is still starting, in its
    /// count-in, is acted on once it has started: capture can stop in that
    /// moment too.
    func testAHardwareChangeWhileAPunchInStartsIsActedOnOnceItHasStarted() async throws {
        let countIn = HeldCountIn(for: self)
        let harness = try await EditorHarness.open(
            try AudioEditorTestBook.ramp(seconds: 4, for: self), for: self, countIn: { await countIn.hold() }
        )
        let world = try World(for: self)
        world.hub.present(harness.model)
        world.hub.perform(.editorPunchIn)
        let waiting = await eventually { countIn.isWaiting }
        XCTAssertTrue(waiting, "the punch-in never reached its count-in")

        world.hub.heard(.engineConfigurationChanged)
        let early = await harness.backend.calls
        XCTAssertFalse(early.contains("resume"), "capture was looked at before it had started")

        countIn.end()
        let recording = await eventually { harness.model.punchIn?.isRecording == true }
        XCTAssertTrue(recording)
        let calls = try await callsOnceCaptureWasLookedAt(harness)
        XCTAssertEqual(calls.filter { $0 == "resume" }.count, 1, "capture was not looked at once the take had started: \(calls)")
        XCTAssertEqual(harness.model.punchIn?.isRecording, true)
    }

    // MARK: - The Magic Tap

    /// VoiceOver's magic tap while the editor shows is the editor's
    /// Play/Pause, and never the book's: with no editor it is left to the
    /// book; under one of the editor's sheets it is taken and does nothing;
    /// during a punch-in it ends the take, kept.
    func testTheMagicTapIsTheEditorsPlayPause() async throws {
        let harness = try await openRamp(seconds: 6)
        let model = harness.model
        let world = try World(for: self)
        XCTAssertFalse(world.hub.performMagicTap(), "with no editor open the tap is the book's")

        world.hub.present(model)
        XCTAssertTrue(world.hub.performMagicTap())
        XCTAssertTrue(model.isPlaying, "the tap did not play the editor's audio")
        harness.player.tick(to: 1.5)
        XCTAssertTrue(world.hub.performMagicTap())
        XCTAssertFalse(model.isPlaying, "the tap did not pause the editor's audio")
        XCTAssertEqual(model.cursor, 1.5, accuracy: 0.000_1)

        // Under a sheet the tap is taken, so no book plays, and plays nothing.
        model.sheet = .info
        XCTAssertTrue(world.hub.performMagicTap())
        XCTAssertFalse(model.isPlaying)
        model.sheet = nil
        world.hub.isAskingAboutUnsavedEdits = true
        XCTAssertTrue(world.hub.performMagicTap())
        XCTAssertFalse(model.isPlaying)
        world.hub.isAskingAboutUnsavedEdits = false

        // During a punch-in it ends the take and keeps it.
        model.select(AudioTimeRange(start: 2, end: 3))
        world.hub.perform(.editorPunchIn)
        let recording = await eventually { model.punchIn?.isRecording == true }
        XCTAssertTrue(recording)
        await harness.backend.record(seconds: 1.5)
        XCTAssertTrue(world.hub.performMagicTap())
        let kept = await eventually { model.punchIn == nil && !model.isWorking && abs(model.duration - 6.5) < 0.001 }
        XCTAssertTrue(kept, "the tap did not end the punch-in with its take kept")
        XCTAssertEqual(world.recordingHolds, ["begin", "end"])
    }

    // MARK: - The Lock Screen and Headphones

    /// A coordinator that never touches the system's media session, with
    /// `world`'s editor joined to it as the app joins its own, and one reader
    /// whose commands are noted. A command is carried out as it is accepted.
    @MainActor
    private final class MediaCommands {
        /// What the reader was asked to do, in order.
        private(set) var reader: [String] = []
        /// The coordinator the commands arrive at.
        let coordinator: NowPlayingService
        /// The reader, as the coordinator knows it.
        private let owner = UUID()

        /// Commands that reach `world`'s editor, and a reader when `hasReader`.
        init(for world: World, hasReader: Bool = true) {
            coordinator = NowPlayingService(
                installsSystemIntegrations: false,
                diagnosticSink: { _ in },
                scheduleRemoteCommandAction: { action in MainActor.assumeIsolated { action() } }
            )
            coordinator.actionBeforeReaders = { [hub = world.hub] in hub.action(for: $0) }
            guard hasReader else { return }
            /// Notes `command` as the reader's.
            func note(_ command: String) -> () -> Void {
                { [weak self] in self?.reader.append(command) }
            }
            coordinator.setup(
                ownerID: owner,
                onPlay: note("play"),
                onPause: note("pause"),
                onAudioRouteInvalidated: {},
                onAudioRouteChangePause: {},
                onTogglePlayPause: note("toggle"),
                onSkipForward: note("forward"),
                onSkipBackward: note("backward"),
                isCurrentlyPlaying: { false },
                bluetoothMonitoring: false
            )
        }

        /// The reader's book has begun to play. The reader answers no command
        /// with sound, so after any one the book counts as paused.
        func bookPlays() {
            coordinator.updateNowPlayingInfo(ownerID: owner, title: "Notices", author: "", isPlaying: true)
        }
    }

    /// Play, Pause, and Play/Pause from the lock screen, headphones, or
    /// AirPods are the editor's while it is open, over a paused book and with
    /// none open, and the reader's before it opens and once it has closed.
    /// Play never pauses, and Pause never plays.
    func testPlayAndPauseFromTheLockScreenAreTheEditorsWhileItIsOpen() async throws {
        let harness = try await openRamp(seconds: 6)
        let model = harness.model
        let world = try World(for: self)
        let media = MediaCommands(for: world)

        XCTAssertEqual(media.coordinator.acceptRemoteCommand(.togglePlayPause), .success)
        XCTAssertEqual(media.reader, ["toggle"], "with no editor open the press is the book's")

        world.hub.present(model)
        XCTAssertEqual(media.coordinator.acceptRemoteCommand(.pause), .success)
        XCTAssertFalse(model.isPlaying, "Pause played the editor's audio")
        XCTAssertEqual(media.coordinator.acceptRemoteCommand(.play), .success)
        XCTAssertTrue(model.isPlaying, "Play did not play the editor's audio")
        XCTAssertEqual(media.coordinator.acceptRemoteCommand(.play), .success)
        XCTAssertTrue(model.isPlaying, "a second Play paused the editor's audio")
        harness.player.tick(to: 1.5)
        XCTAssertEqual(media.coordinator.acceptRemoteCommand(.pause), .success)
        XCTAssertFalse(model.isPlaying, "Pause did not pause the editor's audio")
        XCTAssertEqual(model.cursor, 1.5, accuracy: 0.000_1)
        XCTAssertEqual(media.coordinator.acceptRemoteCommand(.togglePlayPause), .success)
        XCTAssertTrue(model.isPlaying, "a press of the AirPods did not play the editor's audio")
        XCTAssertEqual(media.reader, ["toggle"], "the book behind the editor heard a command of the editor's")

        // Under a sheet, sound can still be paused, and nothing starts.
        model.sheet = .info
        XCTAssertEqual(media.coordinator.acceptRemoteCommand(.pause), .success)
        XCTAssertFalse(model.isPlaying, "Pause did nothing under a sheet")
        XCTAssertEqual(media.coordinator.acceptRemoteCommand(.play), .success)
        XCTAssertFalse(model.isPlaying, "Play played under a sheet")
        model.sheet = nil

        // With no book open a Play opened the last one over the editor.
        let alone = MediaCommands(for: world, hasReader: false)
        XCTAssertEqual(alone.coordinator.acceptRemoteCommand(.play), .success)
        XCTAssertTrue(model.isPlaying, "with no book open Play did not play the editor's audio")

        world.hub.close()
        XCTAssertEqual(media.coordinator.acceptRemoteCommand(.play), .success)
        XCTAssertEqual(media.reader, ["toggle", "play"], "the closed editor kept the book's Play")
    }

    /// The skips and the tracks move ten seconds in the open editor's sound,
    /// playing or paused, and never in the paused book behind it (the user's
    /// answer of December 25, 2026). The lock screen offers those ten seconds,
    /// and the book's own again once the editor has closed. At the start and
    /// the end, under a sheet, and during a question there is no move.
    func testSkipsAndTracksFromTheLockScreenMoveInTheEditorsSound() async throws {
        let harness = try await openRamp(seconds: 25)
        let model = harness.model
        let world = try World(for: self)
        let media = MediaCommands(for: world)
        var changes = 0
        world.hub.mediaCommandsChanged = { changes += 1 }
        /// Sends each of `requests` in turn.
        func send(_ requests: RemoteMediaCommandRequest...) {
            for request in requests { XCTAssertEqual(media.coordinator.acceptRemoteCommand(request), .success, request.rawValue) }
        }
        XCTAssertNil(world.hub.mediaCommands, "with no editor open the lock screen shows the book's skips")

        world.hub.present(model)
        XCTAssertEqual(changes, 1)
        let step = try XCTUnwrap(world.hub.mediaCommands?.skipForwardSeconds)
        XCTAssertEqual(world.hub.mediaCommands?.skipBackwardSeconds, step)
        XCTAssertEqual(step, 10)
        send(.skipForward)
        XCTAssertEqual(model.cursor, step, accuracy: 0.000_1)
        send(.nextTrack)
        XCTAssertEqual(model.cursor, 2 * step, accuracy: 0.000_1)
        send(.skipBackward)
        XCTAssertEqual(model.cursor, step, accuracy: 0.000_1)
        send(.previousTrack, .previousTrack)
        XCTAssertEqual(model.cursor, 0, "a move back from the start went elsewhere")

        // It plays on from the new place.
        send(.play, .nextTrack)
        XCTAssertTrue(model.isPlaying, "a skip stopped the editor's audio")
        XCTAssertEqual(model.cursor, step, accuracy: 0.000_1)
        send(.pause)

        // A sheet may be about the place, as Insert Silence is.
        model.sheet = .prompt(.insertSilence)
        send(.nextTrack)
        model.sheet = nil
        world.hub.isAskingAboutUnsavedEdits = true
        send(.skipForward)
        world.hub.isAskingAboutUnsavedEdits = false
        XCTAssertEqual(model.cursor, step, accuracy: 0.000_1, "a skip moved under a sheet or a question")
        XCTAssertEqual(media.reader, [], "the book behind the editor moved")

        world.hub.close()
        XCTAssertEqual(changes, 2)
        XCTAssertNil(world.hub.mediaCommands)
        send(.nextTrack)
        XCTAssertEqual(media.reader, ["forward"], "the closed editor kept the book's skips")
    }

    /// A book can play behind the open editor. Its commands are its own then:
    /// Pause stops what is heard, and Play/Pause starts nothing over it. Once
    /// it has paused, they are the editor's.
    func testPauseFromTheLockScreenStopsABookThatPlaysBehindTheEditor() async throws {
        let harness = try await openRamp(seconds: 6)
        let world = try World(for: self)
        let media = MediaCommands(for: world)
        world.hub.present(harness.model)

        media.bookPlays()
        XCTAssertEqual(media.coordinator.acceptRemoteCommand(.togglePlayPause), .success)
        XCTAssertFalse(harness.model.isPlaying, "the editor played over the book")
        media.bookPlays()
        XCTAssertEqual(media.coordinator.acceptRemoteCommand(.pause), .success)
        XCTAssertEqual(media.reader, ["toggle", "pause"], "the book that plays did not hear its commands")

        XCTAssertEqual(media.coordinator.acceptRemoteCommand(.togglePlayPause), .success)
        XCTAssertEqual(media.reader, ["toggle", "pause"])
        XCTAssertTrue(harness.model.isPlaying)
    }

    /// During a punch-in Play and the skips change nothing and say nothing,
    /// which the microphone could hear. Pause ends the take and keeps it, as
    /// the editor's own Play/Pause does.
    func testPauseFromTheLockScreenEndsAPunchInKeepingItsTake() async throws {
        let harness = try await openRamp(seconds: 6)
        let model = harness.model
        let world = try World(for: self)
        let media = MediaCommands(for: world)
        world.hub.present(model)
        model.select(AudioTimeRange(start: 2, end: 3))
        world.hub.perform(.editorPunchIn)
        let recording = await eventually { model.punchIn?.isRecording == true }
        XCTAssertTrue(recording)
        await harness.backend.record(seconds: 1.5)

        let said = harness.announcements.sentences.count
        for request in [RemoteMediaCommandRequest.play, .nextTrack, .previousTrack, .skipForward, .skipBackward] {
            XCTAssertEqual(media.coordinator.acceptRemoteCommand(request), .success)
            XCTAssertEqual(model.punchIn?.isRecording, true, "\(request.rawValue) ended the punch-in")
        }
        XCTAssertEqual(harness.announcements.sentences.count, said, "a command spoke into the microphone")
        XCTAssertEqual(media.coordinator.acceptRemoteCommand(.pause), .success)
        let kept = await eventually { model.punchIn == nil && !model.isWorking && abs(model.duration - 6.5) < 0.001 }
        XCTAssertTrue(kept, "Pause did not end the punch-in with its take kept")
        XCTAssertEqual(media.reader, [])
    }

    // MARK: - The Player

    /// The phone's player asks the audio session before each play: allowed,
    /// it plays; refused, as during a call, it plays nothing, keeps the
    /// place, and tells the editor the play ended, so the editor never
    /// believes audio is playing that isn't.
    func testThePlayerAsksTheAudioSessionBeforeEachPlay() async throws {
        let inner = FakeAudioEditorPlayer()
        let session = AudioSessionStandIn()
        let player = PhoneAudioEditorPlayer(wrapping: inner) { session.ask() }
        let stops = Counter()
        player.onStop = { stops.count += 1 }

        player.play(from: 1, until: 2)
        XCTAssertEqual(session.asked, 1)
        XCTAssertEqual(inner.plays, [.init(from: 1, until: 2)])
        XCTAssertTrue(player.isPlaying)
        player.pause()
        XCTAssertFalse(player.isPlaying)

        session.mayStart = false
        player.play(from: 3, until: nil)
        XCTAssertEqual(session.asked, 2)
        XCTAssertEqual(inner.plays.count, 1, "a refused play played")
        XCTAssertEqual(inner.seeks.last, 3)
        XCTAssertEqual(player.currentTime, 3)
        let stopped = await eventually { stops.count == 1 }
        XCTAssertTrue(stopped, "the editor was never told the refused play ended")

        player.seek(to: 4)
        XCTAssertEqual(inner.seeks.last, 4)
        player.close()
        XCTAssertTrue(inner.isClosed)
    }

    /// Counts something a closure is told of.
    @MainActor
    private final class Counter {
        var count = 0
    }

    /// The audio session, as far as the player asks it: whether audio may
    /// start, and how often it was asked.
    @MainActor
    private final class AudioSessionStandIn {
        var mayStart = true
        private(set) var asked = 0

        /// Asks whether audio may start, counting the question.
        func ask() -> Bool {
            asked += 1
            return mayStart
        }
    }

    /// A play the audio session refuses leaves the editor paused where it
    /// was, not playing.
    func testARefusedPlayLeavesTheEditorPaused() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 4, for: self)
        let world = try World(for: self)
        let outcome = await world.edit(fixture.book, in: fixture.library)
        XCTAssertEqual(outcome, .opened(track: nil))
        let model = try XCTUnwrap(world.hub.screen?.model)
        let loaded = await eventually { model.hasPreview }
        XCTAssertTrue(loaded)
        world.audioMayStart = false

        model.perform(.editorPlayPause)
        let settled = await eventually { !model.isPlaying }

        XCTAssertTrue(settled, "the editor still says it plays")
        XCTAssertEqual(world.players.first?.plays, [])
        XCTAssertEqual(model.cursor, 0)
    }
}
