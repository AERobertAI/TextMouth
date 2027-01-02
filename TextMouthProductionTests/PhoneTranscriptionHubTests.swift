import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The iPhone's transcription hub (DR27), driven as the iPhone's screens drive it: a row's or the reader's command
/// opening the Mac's sheet, the system's continued task that a transcription asks for and ends, the card of a
/// transcription whose sheet is closed, iOS ending the task, a missing speech model, Delete Transcript, Attach
/// Transcript with each kind of file, and the offer accepted after an import.
///
/// The hub is shared code (`TextMouth/Phone`), so the Mac's test host runs it, with what the Mac's own transcription
/// tests use: a library in a sandbox folder, silent audio, a scripted recognizer that hears nothing, scripted speech
/// models, and a task that only records (`RecordedTasks`). Nothing reaches the system's recognizer, its task
/// scheduler, the network, or a microphone, and nothing is played. Every wait has a limit (`eventuallyHolds`).
@MainActor
final class PhoneTranscriptionHubTests: XCTestCase {

    // MARK: - Fixtures

    /// A hub of the test's own, with what it works with and what it said.
    private struct Scene {
        /// The library world: its folder, and its model.
        let world: IntegrationWorld
        /// The transcriptions, heard by a scripted recognizer.
        let center: TranscriptionJobCenter
        /// Which books the rows call transcribed, the test's own record.
        let transcribedBooks: TranscribedBooks
        /// The hub under test.
        let hub: PhoneTranscriptionHub
        /// The system's task, recorded.
        let tasks: RecordedTasks
        /// What the hub noted as it worked.
        let notes: Notes
    }

    /// What a hub held and published, in order.
    private final class Notes {
        /// The holds begun, by name, and how many were ended.
        var holdsBegun: [String] = []
        var holdsEnded = 0
        /// The card's events.
        var cardEvents: [PhoneExportSession.CardEvent] = []
        /// The closings published.
        var closings: [PhoneTranscriptionClosing] = []
        /// What listens to the hub.
        var listening: Set<AnyCancellable> = []
    }

    /// A scene whose recognizer follows `script`, stopping after each file's first sentence until the test opens `gate`
    /// when one is given (a transcription the test cancels never needs it opened), and whose speech models are
    /// `statuses` (US English installed unless given), downloaded by `installer` (a scripted one unless given). Its
    /// center shows every report of progress, so the first sentence's shows while the gate holds the rest: the app's
    /// quarter-second gap would drop it, since it comes right after the file's start (train 1212-2111). `editor` stands
    /// for the app's own.
    private func makeScene(
        _ label: String,
        script: [String: [TranscriptSentence]] = TranscriptionUIScripts.twoTracks,
        gate: TranscriptionGate? = nil,
        statuses: ScriptedModelStatuses = ScriptedModelStatuses(["en-US": .installed(Locale(identifier: "en-US"))]),
        installer: ScriptedModelInstaller? = nil,
        editor: PhoneFileEditorHub = PhoneFileEditorHub()
    ) throws -> Scene {
        let world = try makeIntegrationWorld(label)
        let transcribedBooks = TranscribedBooks()
        let center = makeScriptedCenter(script: script, gate: gate, transcribedBooks: transcribedBooks, progressGap: .zero)
        // The Mac's test host says quarters; the iPhone's wiring turns them off, which the last test checks.
        let presenter = TranscriptionPresenter(services: {
            var services = self.makeSheetServices(statuses: statuses, installer: installer, center: center, transcribedBooks: transcribedBooks)
            // What the book holds now, as the app's own services read it.
            services.readTranscript = { book in TranscriptStore.review(from: book.tmbDirectory) }
            return services
        })
        let hub = PhoneTranscriptionHub(presenter: presenter, center: center, editor: editor)
        let tasks = RecordedTasks()
        let notes = Notes()
        hub.tasking = tasks.tasking
        hub.beginHold = { name in
            notes.holdsBegun.append(name)
            return { notes.holdsEnded += 1 }
        }
        hub.cardEvents.sink { notes.cardEvents.append($0) }.store(in: &notes.listening)
        hub.closedBooks.sink { notes.closings.append($0) }.store(in: &notes.listening)
        return Scene(world: world, center: center, transcribedBooks: transcribedBooks, hub: hub, tasks: tasks, notes: notes)
    }

    /// Opens the Transcribe Audio sheet for `book` from a Library row, loads it, and returns it.
    private func openSheet(for book: Book, in scene: Scene) async throws -> TranscriptionSheetModel {
        scene.hub.perform(.transcribe([book]), in: scene.world.library, from: .library)
        let sheet = try XCTUnwrap(scene.hub.presenter.sheet, "the command opened no sheet")
        await sheet.load()
        return sheet
    }

    /// Waits for the transcription under way to end, and returns how it ended.
    private func ending(in scene: Scene) async throws -> TranscriptionJobEnding {
        let ended = await eventuallyHolds { scene.center.current == nil && scene.center.lastEnding != nil }
        XCTAssertTrue(ended, "the transcription never ended")
        return try XCTUnwrap(scene.center.lastEnding?.ending)
    }

    // MARK: - The System's Task

    /// Pressing Transcribe asks the system for a continued task, titled as the sheet is and saying it is starting,
    /// and holds the app; the task hears the progress, never going back, and ends as a success once the transcript is
    /// saved, when the hold is let go. With the sheet open and the app on screen, no card is left: the sheet closed
    /// itself and VoiceOver heard the end. The transcript saved is the Mac's, by the Mac's own store.
    func testATranscriptionAsksForTheSystemsTaskAndEndsItSaved() async throws {
        let scene = try makeScene("Phone Transcribe Task")
        let book = try scene.world.makeSilentAudioBook(title: "Harbour Bells", trackDurations: [3, 2])
        let sheet = try await openSheet(for: book, in: scene)
        XCTAssertTrue(sheet.canTranscribe)
        XCTAssertTrue(scene.tasks.begun.isEmpty, "a task was asked for before Transcribe was pressed")

        sheet.transcribe()

        // Asked for within the press itself, which is the person's action the system requires.
        XCTAssertEqual(scene.tasks.begun.map(\.title), ["Transcribing Harbour Bells"])
        XCTAssertEqual(scene.tasks.begun.map(\.subtitle), ["Starting"])
        XCTAssertEqual(scene.notes.holdsBegun, ["Transcribing audio"])
        XCTAssertEqual(scene.notes.holdsEnded, 0)
        XCTAssertNil(scene.hub.card, "the sheet shows the transcription; a card would show it twice")

        let ended = try await ending(in: scene)
        guard case .finished(let wordCount, _) = ended else { return XCTFail("it ended as \(ended)") }
        XCTAssertGreaterThan(wordCount, 0)
        XCTAssertEqual(scene.tasks.task.finishes, [true], "the task ends once, as a success")
        XCTAssertEqual(scene.notes.holdsEnded, 1)
        let units = scene.tasks.task.updates.map(\.completedUnits)
        XCTAssertEqual(units, units.sorted(), "the task's bar went back")
        XCTAssertGreaterThan(units.last ?? 0, 0, "the task never heard the transcription move")
        XCTAssertTrue(scene.tasks.task.updates.allSatisfy { $0.title == "Transcribing Harbour Bells" })
        XCTAssertNil(scene.hub.presenter.sheet, "the sheet stayed open after its transcription was saved")
        XCTAssertNil(scene.hub.card)

        // The transcript is the one the Mac's store saves, read back by the Mac's reader.
        guard case .found(let transcript) = TranscriptStore.read(from: book.tmbDirectory) else {
            return XCTFail("no transcript was saved")
        }
        XCTAssertEqual(transcript.files.map(\.path), ["01.wav", "02.wav"])
        XCTAssertEqual(transcript.files.map { $0.sentences.map(\.text) }, TranscriptionUIScripts.twoTracks.sorted { $0.key < $1.key }.map { $0.value.map(\.text) })
        XCTAssertEqual(transcript.wordCount, wordCount)
        XCTAssertTrue(scene.transcribedBooks.contains(book.id))
    }

    /// With no task from the system (it refused, or there is none), the transcription runs all the same, under the
    /// plain hold, and is saved.
    func testATranscriptionRunsWithoutTheSystemsTask() async throws {
        let scene = try makeScene("Phone Transcribe No Task")
        scene.hub.tasking = .none
        let book = try scene.world.makeSilentAudioBook(title: "Harbour Bells", trackDurations: [3, 2])
        let sheet = try await openSheet(for: book, in: scene)

        sheet.transcribe()
        let ended = try await ending(in: scene)

        guard case .finished = ended else { return XCTFail("it ended as \(ended)") }
        XCTAssertEqual(scene.notes.holdsBegun.count, 1)
        XCTAssertEqual(scene.notes.holdsEnded, 1)
        XCTAssertTrue(scene.tasks.task.finishes.isEmpty)
    }

    // MARK: - The Card, and Cancel

    /// Closing the sheet on a transcription under way leaves it running, with a card in the Library that says how far
    /// it has come; the sheet opened again takes the card away, since it shows the same. Cancel on the card stops the
    /// transcription: the book stays as it was, the task ends as no success, and the card says how it ended, with
    /// Close, which takes the card away.
    func testClosingTheSheetLeavesACardWhoseCancelStopsTheTranscription() async throws {
        let scene = try makeScene("Phone Transcribe Card", script: TranscriptionUIScripts.longTrack, gate: TranscriptionGate())
        let book = try scene.world.makeSilentAudioBook(title: "Tide Clock", trackDurations: [20])
        let sheet = try await openSheet(for: book, in: scene)
        sheet.transcribe()
        XCTAssertNil(scene.hub.card)

        sheet.close()

        XCTAssertNil(scene.hub.presenter.sheet)
        XCTAssertNotNil(scene.center.current, "closing the sheet stopped the transcription")
        let card = try XCTUnwrap(scene.hub.card, "the transcription goes on with no card")
        XCTAssertTrue(card.isRunning)
        XCTAssertEqual(card.title, "Transcribing Tide Clock")
        XCTAssertEqual(card.bookID, book.id)
        XCTAssertEqual(scene.notes.cardEvents, [.appeared])
        // The sheet's dismissal returns focus to the row the command was chosen on.
        scene.hub.presentationClosed()
        XCTAssertEqual(scene.notes.closings, [PhoneTranscriptionClosing(bookID: book.id, origin: .library)])

        // The card follows the progress.
        let moved = await eventuallyHolds { scene.hub.card?.fraction ?? 0 > 0 }
        XCTAssertTrue(moved, "the card never moved")
        XCTAssertEqual(scene.hub.card?.status, TranscriptionWording.progressValue(scene.center.current?.progress))

        // Opened again from the reader's Book Actions, the sheet shows the transcription, and the card steps aside.
        scene.hub.perform(.transcribe([book]), in: scene.world.library, from: .reader)
        XCTAssertNil(scene.hub.card, "the card and the sheet both show the transcription")
        scene.hub.presenter.sheet?.close()
        XCTAssertEqual(scene.hub.card?.isRunning, true)

        scene.hub.cancelFromCard()
        let ended = try await ending(in: scene)

        XCTAssertEqual(ended, .cancelled)
        let endedCard = try XCTUnwrap(scene.hub.card, "the card went before its end was read")
        XCTAssertFalse(endedCard.isRunning)
        XCTAssertEqual(endedCard.status, TranscriptionJobEnding.cancelled.announcement(bookTitle: "Tide Clock"))
        XCTAssertEqual(scene.notes.cardEvents.last, .ended)
        XCTAssertEqual(scene.tasks.task.finishes, [false])
        XCTAssertEqual(scene.notes.holdsEnded, 1)
        XCTAssertEqual(scene.center.lastEnding?.words, endedCard.status, "the person's own Cancel is not iOS's")
        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .missing, "a cancelled transcription saved a transcript")
        XCTAssertFalse(scene.transcribedBooks.contains(book.id))

        // Cancel has gone with the end; Close takes the card away.
        scene.hub.cancelFromCard()
        scene.hub.closeCard()
        XCTAssertNil(scene.hub.card)
        XCTAssertEqual(scene.notes.cardEvents.last, .closed)
    }

    /// A temporary book that is deleted takes its card along (FR131). No card tells how its transcription ended, and no event
    /// moves VoiceOver, since the listener has just answered the question about the book.
    func testDeletingATemporaryBookTakesItsCardAway() async throws {
        let scene = try makeScene("Phone Transcribe Temporary", script: TranscriptionUIScripts.longTrack, gate: TranscriptionGate())
        let file = try makeSandboxDirectory("Phone Transcribe Temporary Source").appendingPathComponent("01.wav")
        try ToneWriting.writeWAVE([.silence(20)], to: file, sampleRate: 8_000)
        let sessions = TemporaryBookSessions()
        defer { sessions.endAll() }
        let id = try XCTUnwrap(sessions.begin(try TemporaryBook.make(from: file)))
        let own = try XCTUnwrap(sessions.library(ofBook: id))
        own.transcriptions = { scene.center }
        XCTAssertTrue(scene.center.start(try XCTUnwrap(own.bookByID(id)), language: "en-US", library: own, window: nil))
        XCTAssertEqual(scene.hub.card?.bookID, id)

        sessions.end(id)
        let ended = try await ending(in: scene)
        XCTAssertEqual(ended, .cancelled)
        XCTAssertNil(scene.hub.card)
        XCTAssertEqual(scene.notes.cardEvents, [.appeared])
        XCTAssertEqual(scene.tasks.task.finishes, [false])
        XCTAssertEqual(scene.notes.holdsEnded, 1)
    }

    /// A card still running can't be closed; a transcription that finishes with its sheet closed leaves its card saying
    /// so, with Close; and a new transcription takes the place of a card whose own has ended.
    func testACardStaysWhileItRunsAndGivesWayToTheNextTranscription() async throws {
        let gate = TranscriptionGate()
        let scene = try makeScene("Phone Transcribe Next", script: TranscriptionUIScripts.longTrack, gate: gate)
        let book = try scene.world.makeSilentAudioBook(title: "Tide Clock", trackDurations: [20])
        let sheet = try await openSheet(for: book, in: scene)
        sheet.transcribe()
        sheet.close()

        scene.hub.closeCard()
        XCTAssertEqual(scene.hub.card?.isRunning, true, "Close took a running card away")

        // The test lets the transcription go on, and it finishes with its sheet closed.
        gate.open()
        let finished = try await ending(in: scene)
        guard case .finished = finished else { return XCTFail("it ended as \(finished)") }
        let endedCard = try XCTUnwrap(scene.hub.card, "the card went before its end was read")
        XCTAssertFalse(endedCard.isRunning)
        XCTAssertEqual(endedCard.status, finished.announcement(bookTitle: "Tide Clock"))
        XCTAssertEqual(scene.notes.cardEvents.last, .ended)
        XCTAssertEqual(scene.tasks.task.finishes, [true])

        let again = try await openSheet(for: book, in: scene)
        again.transcribe()
        XCTAssertNil(scene.hub.card, "the ended card stayed beside the new transcription's sheet")
        XCTAssertEqual(scene.notes.cardEvents.last, .replaced)
        XCTAssertEqual(scene.tasks.begun.count, 2, "the second transcription asked for no task of its own")
        // Cancelled before the test lets go of the main actor, so before its first sentence: the gate is open now.
        again.cancelTranscription()
        let cancelled = try await ending(in: scene)
        XCTAssertEqual(cancelled, .cancelled)
    }

    // MARK: - iOS Ending the Task

    /// iOS ending the task, by its expiry or by Cancel in the Live Activity, cancels the transcription. Nothing of a
    /// transcription is kept until it is whole, so the book is as it was, and the end says that iOS stopped it and
    /// that transcribing again starts over: said once, in the center's one announcement of the end, never after a
    /// "cancelled" of its own, and left on a card, even with the sheet open, since the phone may be locked. The
    /// person's own Cancel of the next transcription says the center's words again.
    func testIOSEndingTheTaskCancelsTheTranscriptionAndSaysSo() async throws {
        let scene = try makeScene("Phone Transcribe Expiry", script: TranscriptionUIScripts.longTrack, gate: TranscriptionGate())
        let book = try scene.world.makeSilentAudioBook(title: "Tide Clock", trackDurations: [20])
        var ended = TranscriptionJobEnding.finished(wordCount: 0, seconds: 0)
        let heard = try await recordingAnnouncementsWhileAwaiting {
            let sheet = try await openSheet(for: book, in: scene)
            sheet.transcribe()
            scene.tasks.expire()
            ended = try await ending(in: scene)
        }

        let words = PhoneTranscriptionWording.stoppedBySystem(bookTitle: "Tide Clock")
        XCTAssertEqual(ended, .cancelled)
        // The start and the end, each said once: iOS's words are the end's.
        XCTAssertEqual(
            heard.announcements.map(\.message),
            [TranscriptionWording.started(bookTitle: "Tide Clock", audioSeconds: book.audioDuration), words]
        )
        let stopped = try XCTUnwrap(scene.center.lastEnding?.job)
        XCTAssertEqual(scene.center.lastEnding?.words, words)
        XCTAssertEqual(scene.hub.card, .ended(stopped, saying: words))
        XCTAssertEqual(scene.tasks.task.finishes, [false])
        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .missing, "the book is not as it was")
        XCTAssertNil(scene.hub.presenter.sheet, "the sheet of a cancelled transcription stayed open")

        // An expiry that arrives after the end, or for another transcription, cancels nothing.
        scene.hub.stopBySystem(UUID())
        scene.tasks.expire()
        let again = try await openSheet(for: book, in: scene)
        XCTAssertTrue(again.canTranscribe, "the book can be transcribed again")

        // iOS's words went with the transcription they were for: the person's own Cancel says the center's.
        again.transcribe()
        again.cancelTranscription()
        let cancelled = try await ending(in: scene)
        XCTAssertEqual(cancelled, .cancelled)
        XCTAssertEqual(scene.center.lastEnding?.words, TranscriptionJobEnding.cancelled.announcement(bookTitle: "Tide Clock"))
    }

    /// An end heard while the app is off the screen stays on a card, since its announcement reached nobody: here a
    /// transcription that finished with its sheet open and the phone locked.
    func testAnEndHeardWhileTheAppIsAwayStaysOnACard() async throws {
        let scene = try makeScene("Phone Transcribe Away")
        let book = try scene.world.makeSilentAudioBook(title: "Harbour Bells", trackDurations: [3, 2])
        let sheet = try await openSheet(for: book, in: scene)
        scene.hub.appChanged(isActive: false)

        sheet.transcribe()
        let ended = try await ending(in: scene)

        let card = try XCTUnwrap(scene.hub.card, "nothing says how the transcription ended")
        XCTAssertFalse(card.isRunning)
        XCTAssertEqual(card.status, ended.announcement(bookTitle: "Harbour Bells"))
        XCTAssertTrue(card.status.hasPrefix("Transcribed Harbour Bells"), card.status)
        // Back on screen, the next plain end leaves no card behind it.
        scene.hub.appChanged(isActive: true)
        scene.hub.closeCard()
        XCTAssertNil(scene.hub.card)
    }

    // MARK: - A Missing Model

    /// A language whose speech model is not on the iPhone offers its download and nothing else: Transcribe is
    /// unavailable, pressing it starts nothing and asks for no task, and nothing downloads until Download is pressed.
    /// Once the model is installed, the book can be transcribed.
    func testAMissingModelOffersItsDownloadAndTranscribesNothing() async throws {
        let statuses = ScriptedModelStatuses(["en-US": .needsDownload(Locale(identifier: "en-US"))])
        let installer = ScriptedModelInstaller(statuses: statuses)
        let scene = try makeScene("Phone Transcribe Model", statuses: statuses, installer: installer)
        let book = try scene.world.makeSilentAudioBook(title: "Harbour Bells", trackDurations: [3, 2])

        let sheet = try await openSheet(for: book, in: scene)

        XCTAssertEqual(sheet.phase, .ready)
        XCTAssertTrue(sheet.offersDownload)
        XCTAssertFalse(sheet.canTranscribe)
        XCTAssertEqual(
            sheet.languageLine,
            TranscriptionWording.languageLine(name: TranscriptionLanguage.name(of: "en-US"), status: TranscriptionWording.modelNeedsDownload)
        )
        sheet.transcribe()
        XCTAssertNil(scene.center.current, "a transcription began without its model")
        XCTAssertTrue(scene.tasks.begun.isEmpty)
        XCTAssertTrue(installer.requestedLanguages.isEmpty, "a model was downloaded that nobody asked for")

        sheet.downloadModel()
        let installed = await eventuallyHolds { sheet.canTranscribe }

        XCTAssertTrue(installed, "the model never installed")
        XCTAssertEqual(installer.requestedLanguages, ["en-US"])
        XCTAssertFalse(sheet.offersDownload)
        sheet.close()
    }

    // MARK: - Clean Up Transcript

    /// Clean Up Transcript (Experimental)… opens the Mac's sheet for its book, for the root to show, and its closing
    /// returns focus to where the command was chosen (FR96). The editor of its rules can open only between the two.
    func testCleanUpTranscriptOpensItsSheetAndReturnsFocus() throws {
        let editor = PhoneFileEditorHub()
        let scene = try makeScene("Phone Clean Up Transcript", editor: editor)
        let book = try scene.world.makeSilentAudioBook(title: "Harbour Bells", trackDurations: [1])

        scene.hub.perform(.cleanUpTranscript(book), in: scene.world.library, from: .reader)

        let sheet = try XCTUnwrap(scene.hub.presenter.cleanup, "the command opened no sheet")
        XCTAssertEqual(sheet.book.id, book.id)
        XCTAssertTrue(editor.isCleanUpSheetOpen)
        scene.hub.presentationClosed()
        XCTAssertEqual(scene.notes.closings, [], "focus was asked back while the sheet still showed")

        sheet.close()
        scene.hub.presentationClosed()

        XCTAssertNil(scene.hub.presenter.cleanup)
        XCTAssertFalse(editor.isCleanUpSheetOpen)
        XCTAssertEqual(scene.notes.closings, [PhoneTranscriptionClosing(bookID: book.id, origin: .reader)])
    }

    // MARK: - Delete Transcript

    /// Delete Transcript… asks first, in the iPhone's one alert with the Mac's words, and deletes only once
    /// confirmed: the transcript goes, the row stops saying Transcribed, and focus is asked back to the row. While the
    /// book is being transcribed, a notice says to cancel first.
    func testDeleteTranscriptAsksThenDeletes() async throws {
        let scene = try makeScene("Phone Delete Transcript", script: TranscriptionUIScripts.longTrack, gate: TranscriptionGate())
        let book = try scene.world.makeSilentAudioBook(title: "Tide Clock", trackDurations: [20])
        _ = try TranscriptStore.install(TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.longTrack), for: book)
        scene.transcribedBooks.record(book.id, isTranscribed: true)
        let presenter = scene.hub.presenter

        scene.hub.perform(.deleteTranscript(book), in: scene.world.library, from: .library)
        let asked = await eventuallyHolds { presenter.deletion != nil }
        XCTAssertTrue(asked, "nothing asked before deleting")
        let request = try XCTUnwrap(presenter.deletion)
        let alert = PhoneTranscriptionAlert(notice: presenter.notice, deletion: presenter.deletion, replacement: presenter.attachReplacement)
        XCTAssertEqual(alert, .deletion(request))
        XCTAssertEqual(alert?.title, TranscriptionWording.deleteConfirmationTitle(bookTitle: "Tide Clock"))
        guard case .found = TranscriptStore.read(from: book.tmbDirectory) else {
            return XCTFail("the transcript went before the question was answered")
        }

        await presenter.deleteConfirmed(request)

        XCTAssertNil(presenter.notice, presenter.notice?.message ?? "")
        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .missing)
        XCTAssertFalse(scene.transcribedBooks.contains(book.id))
        scene.hub.presentationClosed()
        XCTAssertEqual(scene.notes.closings, [PhoneTranscriptionClosing(bookID: book.id, origin: .library)])

        // While the book is being transcribed, the command only says to cancel first.
        let sheet = try await openSheet(for: book, in: scene)
        sheet.transcribe()
        sheet.close()
        scene.hub.perform(.deleteTranscript(book), in: scene.world.library, from: .reader)
        let noticed = await eventuallyHolds { presenter.notice != nil }
        XCTAssertTrue(noticed)
        XCTAssertEqual(presenter.notice?.message, TranscriptionWording.deleteWhileTranscribing(bookTitle: "Tide Clock"))
        XCTAssertNil(presenter.deletion)
        presenter.notice = nil
        scene.hub.cancelFromCard()
        _ = try await ending(in: scene)
    }

    // MARK: - Attach Transcript

    /// Attach Transcript… opens the file picker for the book, and the file it gives becomes the book's transcript,
    /// for each kind the Mac attaches: a WebVTT file and a SubRip file. The book is handed to one file only.
    func testAttachTakesAWebVTTFileAndASubRipFile() async throws {
        let scene = try makeScene("Phone Attach Transcript")
        for (sample, format) in [("vtt/tone4.vtt", TimedTextFormat.webVTT), ("srt/tone4.srt", .subRip)] {
            let book = try scene.world.makeSilentAudioFileBook(title: "Four Tones \(format.rawValue)", duration: 4)
            let url = try copyOfFormatSample(sample)

            scene.hub.chooseTranscriptFile(for: book, from: .reader)
            XCTAssertEqual(scene.hub.attachChoice?.book.id, book.id, "no picker opened for \(sample)")
            // The picker closes, then hands its file over.
            scene.hub.attachChoice = nil
            let chosenFor = try XCTUnwrap(scene.hub.takeAttachBook())
            XCTAssertNil(scene.hub.takeAttachBook(), "a file handed over twice would be attached twice")
            await scene.hub.attach(fileAt: url, to: chosenFor, in: scene.world.library)

            XCTAssertNil(scene.hub.presenter.notice, scene.hub.presenter.notice?.message ?? "")
            guard case .found(let transcript) = TranscriptStore.read(from: book.tmbDirectory) else {
                XCTFail("no transcript was saved from \(sample)")
                continue
            }
            XCTAssertEqual(transcript.source, TranscriptSource(origin: .attached, format: format, fileName: url.lastPathComponent))
            XCTAssertEqual(transcript.files.first?.sentences.count, 4, sample)
            XCTAssertTrue(scene.transcribedBooks.contains(book.id))
            XCTAssertFalse(TranscriptAttachments.shared.bookIDs.contains(book.id), "the book is still being attached to")
            scene.hub.presentationClosed()
            XCTAssertEqual(scene.notes.closings.last, PhoneTranscriptionClosing(bookID: book.id, origin: .reader))
        }
    }

    /// A file of another kind is refused with the Mac's sentence and changes nothing; a book being transcribed opens
    /// no picker and says to wait; and a text book is offered no picker at all.
    func testAttachRefusesWhatTheMacRefuses() async throws {
        let scene = try makeScene("Phone Attach Refusals", script: TranscriptionUIScripts.longTrack, gate: TranscriptionGate())
        let book = try scene.world.makeSilentAudioBook(title: "Tide Clock", trackDurations: [20])
        let notes = try makeSandboxDirectory("PhoneAttachNotes").appendingPathComponent("notes.txt")
        try Data("Not a transcript.".utf8).write(to: notes)

        await scene.hub.attach(fileAt: notes, to: book, in: scene.world.library)
        XCTAssertEqual(
            scene.hub.presenter.notice?.message,
            TranscriptionWording.attachFailed(fileName: "notes.txt", bookTitle: "Tide Clock", reason: TranscriptionWording.attachedFormats)
        )
        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .missing)
        scene.hub.presenter.notice = nil

        let textBook = Book(title: "Lock Keeper", format: .markdown, filePath: "/nonexistent/lock.md", md5Hash: "lock", tmbDirectoryName: "lock.tmb")
        scene.hub.chooseTranscriptFile(for: textBook, from: .reader)
        XCTAssertNil(scene.hub.attachChoice)
        XCTAssertNil(scene.hub.presenter.notice)

        let sheet = try await openSheet(for: book, in: scene)
        sheet.transcribe()
        sheet.close()
        scene.hub.chooseTranscriptFile(for: book, from: .reader)
        XCTAssertNil(scene.hub.attachChoice, "a picker opened for a book being transcribed")
        XCTAssertEqual(scene.hub.presenter.notice?.message, TranscriptionWording.attachWhileTranscribing(bookTitle: "Tide Clock"))
        scene.hub.presenter.notice = nil
        scene.hub.cancelFromCard()
        _ = try await ending(in: scene)
    }

    // MARK: - The Offer After an Import

    /// An import's offer was for a first transcript. By the time the listener
    /// answers, captions may be there. Only Retranscribe may replace them.
    func testAnOfferDoesNotApproveReplacingCaptionsThatArrivedMeanwhile() async throws {
        let scene = try makeScene("Captions before acceptance")
        let library = scene.world.library
        let book = try scene.world.makeSilentAudioBook(title: "Receipts", trackDurations: [3, 2])
        scene.hub.listen(to: library)
        let offer = TranscriptionOfferAcceptance(bookID: book.id, origin: nil)
        var captions = try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks)
        captions.source = TranscriptSource(origin: .attached, format: .webVTT, fileName: "Receipts.vtt")
        captions.editedAt = TranscriptFixtures.date
        try TranscriptStore.install(captions, for: book)

        library.acceptedTranscriptionOffers.send(offer)
        scene.hub.showAcceptedOffer(in: library, questionWaiting: false)
        let opened = await eventuallyHolds { scene.hub.presenter.sheet != nil }
        XCTAssertTrue(opened)
        let sheet = try XCTUnwrap(scene.hub.presenter.sheet)
        await sheet.load()
        XCTAssertEqual(sheet.phase, .ready)
        XCTAssertNotNil(sheet.editedLine)
        XCTAssertTrue(scene.tasks.begun.isEmpty, "the offer started a replacement")
        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .found(captions))

        sheet.transcribe()
        let result = try await ending(in: scene)
        guard case .finished = result else { return XCTFail("Retranscribe ended as \(result)") }
        guard case .found(let replacement) = TranscriptStore.read(from: book.tmbDirectory) else {
            return XCTFail("Retranscribe left no transcript")
        }
        XCTAssertNil(replacement.source)
        XCTAssertNil(replacement.editedAt)
    }

    /// An unreadable arrival can still contain corrections. Even when
    /// TextMouth can keep a copy aside, a first offer must leave it alone.
    func testAnOfferWaitsForTranscribeWhenTheNewFileCannotBeRead() async throws {
        let scene = try makeScene("Unreadable arrival")
        let book = try scene.world.makeSilentAudioBook(title: "Receipts", trackDurations: [3, 2])
        let path = TextMouthPaths.transcriptPath(in: book.tmbDirectory)
        let damaged = Data("{\"version\":1,".utf8)
        try damaged.write(to: path)
        scene.hub.presenter.transcribe([book], library: scene.world.library, window: nil, startsAtOnce: true)
        let sheet = try XCTUnwrap(scene.hub.presenter.sheet)
        await sheet.load()
        XCTAssertTrue(sheet.canTranscribe)
        XCTAssertNil(scene.center.current)
        XCTAssertEqual(try Data(contentsOf: path), damaged)
    }

    /// The listener agreed to replace only the version the sheet described.
    /// A later edit can keep every displayed date, even down to the second.
    func testAFirstTranscriptionAndARetranscriptionBothKeepNewerWords() async throws {
        for replacing in [false, true] {
            let gate = TranscriptionGate()
            defer { gate.open() }
            let scene = try makeScene("Newer words", gate: gate)
            let book = try scene.world.makeSilentAudioBook(title: "Inventory", trackDurations: [3, 2])
            if replacing {
                try TranscriptStore.install(TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks), for: book)
            }
            let sheet = try await openSheet(for: book, in: scene)
            XCTAssertEqual(sheet.hasTranscript, replacing)
            sheet.transcribe()
            let started = await eventuallyHolds { (scene.center.current?.progress?.secondsDone ?? 0) > 0 }
            XCTAssertTrue(started)
            let edited = try TranscriptFixtures.transcript(of: book, sentences: [
                "01.wav": [TranscriptFixtures.sentence("Count the cartons again.", from: 0, to: 1_500)],
            ])
            try TranscriptStore.install(edited, for: book)
            gate.open()
            let result = try await ending(in: scene)
            let refusal: OutsideTranscriptError = replacing ? .changedMeanwhile : .alreadyTranscribed
            XCTAssertEqual(result, .failed(TranscriptionWording.failed(refusal)))
            XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .found(edited))
        }
    }

    /// An offer to transcribe accepted after an import opens the Transcribe Audio sheet for its book, pressing
    /// Transcribe for the person, once the question's sheet has closed and no other question waits; once only. The
    /// hub also looks for the books' transcripts as it starts to follow the library.
    func testAnAcceptedOfferOpensTheSheetOnceNoQuestionWaits() async throws {
        let scene = try makeScene("Phone Transcribe Offer")
        let book = try scene.world.makeSilentAudioBook(title: "Harbour Bells", trackDurations: [3, 2])
        var looks: [Int] = []
        scene.hub.lookAtAudiobooks = { looks.append($0.library.books.count) }
        scene.hub.listen(to: scene.world.library)
        scene.hub.listen(to: scene.world.library)

        scene.world.library.acceptedTranscriptionOffers.send(TranscriptionOfferAcceptance(bookID: book.id, origin: nil))
        scene.hub.showAcceptedOffer(in: scene.world.library, questionWaiting: true)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(scene.hub.presenter.sheet, "the sheet opened over a question still waiting")

        scene.hub.showAcceptedOffer(in: scene.world.library, questionWaiting: false)
        let opened = await eventuallyHolds { scene.hub.presenter.sheet != nil }
        XCTAssertTrue(opened, "the accepted offer opened no sheet")
        let sheet = try XCTUnwrap(scene.hub.presenter.sheet)
        XCTAssertEqual(sheet.book?.id, book.id)
        XCTAssertTrue(sheet.startsAtOnce)

        // It starts by itself once it can, as on the Mac, and asks for the task as any transcription does.
        await sheet.load()
        XCTAssertEqual(scene.tasks.begun.count, 1)
        _ = try await ending(in: scene)

        scene.hub.showAcceptedOffer(in: scene.world.library, questionWaiting: false)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(scene.hub.presenter.sheet, "one acceptance opened two sheets")
        let looked = await eventuallyHolds { !looks.isEmpty }
        XCTAssertTrue(looked, "the books' transcripts were never looked for")
        XCTAssertEqual(looks.last, 1)
    }

    // MARK: - The Quarters

    // (A row's Transcribed and Transcribing, and its commands, are `PhoneLibraryRowsTests`', with a store of that
    // test's own, on both apps.)

    /// The Mac says each quarter a transcription passes; a center told not to, as the iPhone's wiring tells the
    /// app's, says only the start and the end.
    func testACenterToldNotToSaysNoQuarters() async throws {
        let scene = try makeScene("Phone Transcribe Quarters")
        let book = try scene.world.makeSilentAudioBook(title: "Harbour Bells", trackDurations: [3, 2])
        XCTAssertTrue(scene.center.announcesMilestones, "the Mac says the quarters")
        scene.center.announcesMilestones = false
        var ended = TranscriptionJobEnding.cancelled
        let heard = try await recordingAnnouncementsWhileAwaiting {
            let sheet = try await openSheet(for: book, in: scene)
            sheet.transcribe()
            ended = try await ending(in: scene)
        }

        XCTAssertEqual(
            heard.announcements.map(\.message),
            [TranscriptionWording.started(bookTitle: "Harbour Bells", audioSeconds: book.audioDuration), ended.announcement(bookTitle: "Harbour Bells")]
        )
    }
}
