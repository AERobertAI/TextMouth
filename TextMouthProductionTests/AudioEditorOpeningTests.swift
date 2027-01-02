import AppKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Opening the audio editor (FR04): Edit Audio… in a library row's commands
/// and the reader's Book menu; a book of several tracks asks which, by
/// chapter name; a book open in a reader is closed there first, with a
/// sentence; an edit history that can't be read is started over only when
/// the user says so; and the window, titled by the book and the track,
/// starts VoiceOver on its time display. No test opens a real window or
/// plays a sound.
@MainActor
final class AudioEditorOpeningTests: XCTestCase {

    // MARK: - Words

    /// The window names the book, and the track of a book of several.
    func testTheWindowIsTitledByTheBookAndTheTrack() {
        XCTAssertEqual(AudioEditorWording.windowTitle(book: "Ferry Log", track: nil), "Edit Audio: Ferry Log")
        XCTAssertEqual(AudioEditorWording.windowTitle(book: "Ferry Log", track: "Second Crossing"), "Edit Audio: Ferry Log, Second Crossing")
        XCTAssertEqual(AudioEditorWording.editAudioCommand, "Edit Audio…")
    }

    /// Times show as clocks, to the tenth when there is one, and VoiceOver
    /// speaks them in words.
    func testTimesShowAsClocksAndAreSpokenInWords() {
        XCTAssertEqual(AudioEditorWording.clock(0), "0:00")
        XCTAssertEqual(AudioEditorWording.clock(724.3), "12:04.3")
        XCTAssertEqual(AudioEditorWording.clock(724.04), "12:04")
        XCTAssertEqual(AudioEditorWording.clock(3_723.5), "1:02:03.5")
        XCTAssertEqual(AudioEditorWording.clock(59.96), "1:00")
        XCTAssertEqual(AudioEditorWording.clock(.nan), "--:--")
        XCTAssertEqual(AudioEditorWording.clock(-1), "--:--")
        XCTAssertEqual(AudioEditorWording.positionText(724.3, of: 2_880), "12:04.3 of 48:00")
        XCTAssertEqual(AudioEditorWording.positionValue(724.3, of: 2_880), "12 minutes, 4.3 seconds of 48 minutes")
        XCTAssertEqual(
            AudioEditorWording.status(["1 second of 2 seconds", AudioEditorWording.inChapter(number: 3, title: "Tide Tables")]),
            "1 second of 2 seconds; in chapter 3: Tide Tables"
        )
    }

    // MARK: - Tracks

    /// A book kept in one file has no track to choose.
    func testABookOfOneFileHasNoTrackToChoose() throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self)
        XCTAssertEqual(try AudioEditorTracks.of(fixture.book), .oneFile)
    }

    /// A folder of tracks lists them in the order the book plays them, by
    /// their chapter names from the manifest, or else by their files' names,
    /// each with its path inside the package.
    func testAFolderOfTracksListsThemInTheBooksOrderByChapterName() throws {
        let fixture = try trackBook(manifest: AudioManifest(
            title: "Ferry Log",
            chapters: ["b.wav": "Second Crossing"],
            order: ["b.wav", "a.wav"]
        ))

        XCTAssertEqual(try AudioEditorTracks.of(fixture.book), .tracks([
            AudioEditorTrack(path: "audio/b.wav", title: "Second Crossing"),
            AudioEditorTrack(path: "audio/a.wav", title: "a"),
        ]))
    }

    /// List each file once in order of first use, including the second
    /// clip in a section. The launcher opens exactly the chosen file.
    func testSectionFilesOpenInOrderOfFirstUse() async throws {
        let part = try XCTUnwrap(AudioSegment(title: "Opening", clips: [
            AudioClip(file: "b.wav", startTime: 0, endTime: 0.1),
            AudioClip(file: "a.wav", startTime: 0, endTime: 0.2)
        ]))
        let tail = AudioSegment(title: "Return", file: "b.wav", startTime: 0.1, endTime: 0)
        let fixture = try trackBook(manifest: AudioManifest(title: "Ferry Log", segments: [part, tail]))
        let script = LauncherScript()
        script.choose = { $0.first }
        let outcome = await AudioEditorLauncher.open(fixture.book, in: fixture.library, from: nil,
                                                     controller: script.windows, services: script.services)
        XCTAssertEqual(script.questions, ["b|a"])
        XCTAssertEqual(outcome, .opened(track: "b"))
        let session = try XCTUnwrap(script.presented.first?.session)
        defer { session.close() }
        XCTAssertEqual(session.audioFile, "audio/b.wav")
        XCTAssertEqual(session.sectionMarks.map(\.name), ["Opening", "Return"])
    }

    /// A section start can be reached and heard by name through the same
    /// commands on both platforms. The listener cannot erase it as a mark.
    func testSectionMarksSpeakAndFollowAnEditWithoutBecomingUserMarkers() async throws {
        let section = AudioSegment(title: "Boarding", file: "a.wav", startTime: 0.1, endTime: 0.25)
        let fixture = try trackBook(manifest: AudioManifest(segments: [section]))
        let track = AudioEditorTrack(path: "audio/a.wav", title: "a")
        XCTAssertEqual(try AudioEditorTracks.of(fixture.book), .tracks([track]))
        let harness = try await EditorHarness.open(fixture, for: self, track: track)
        let model = harness.model
        defer { model.windowClosed() }
        let mark = try XCTUnwrap(model.orderedMarkers.first)
        XCTAssertTrue(PhoneAudioEditorRotor.offered(by: model).contains(.markers))
        XCTAssertTrue(PhoneAudioEditorRotor.markers.move(model, forward: true))
        XCTAssertEqual(model.cursor, 0.1, accuracy: 0.0001)
        XCTAssertEqual(harness.announcements.sentences.last, AudioEditorWording.marker(1, named: "Boarding", at: 0.1))
        model.renameMarker(mark.id, to: "Another")
        model.deleteMarker(mark.id)
        XCTAssertEqual(model.orderedMarkers, [mark])
        try await model.session.perform(.insertSilence(at: 0, duration: 0.1))
        model.goToMarker(mark.id)
        XCTAssertEqual(model.cursor, 0.2, accuracy: 0.0001)
        XCTAssertTrue(model.markers.isEmpty)
        XCTAssertTrue(model.session.list.markers.isEmpty)
        XCTAssertEqual(model.markerTimes, [0.2])
        try await model.session.undo()
        XCTAssertEqual(model.orderedMarkers, [mark])
        XCTAssertEqual(model.markerTimes, [0.1])
    }

    // MARK: - Opening

    /// Only an audiobook kept in a package of its own can be edited; any
    /// other book is refused with a sentence, and nothing opens.
    func testOnlyAnAudiobookInAPackageCanBeEdited() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self)
        let textBook = Book(title: "Lock Keeper", format: .markdown, filePath: "/nonexistent/lock.md", md5Hash: "lock",
                            tmbDirectoryName: "lock.tmb")
        let script = LauncherScript()

        let outcome = await AudioEditorLauncher.open(textBook, in: fixture.library, from: nil, controller: script.windows, services: script.services)

        XCTAssertEqual(outcome, .refused(AudioEditorWording.notAnAudiobook))
        XCTAssertEqual(script.announced, [AudioEditorWording.notAnAudiobook])
        XCTAssertTrue(script.presented.isEmpty)
        XCTAssertTrue(AudioEditorLauncher.canEdit(fixture.book))
        XCTAssertFalse(AudioEditorLauncher.canEdit(textBook))
    }

    /// A book whose editor is open comes forward, with a sentence, and no
    /// second editor opens.
    func testAnOpenEditorComesForwardInsteadOfASecond() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self)
        let script = LauncherScript()
        script.windows.open.insert(fixture.book.id)

        let outcome = await AudioEditorLauncher.open(fixture.book, in: fixture.library, from: nil, controller: script.windows, services: script.services)

        XCTAssertEqual(outcome, .broughtForward)
        XCTAssertEqual(script.windows.broughtForward, [fixture.book.id])
        XCTAssertEqual(script.announced, ["The audio editor for Harbour Survey is already open."])
        XCTAssertTrue(script.presented.isEmpty)
    }

    /// A book of one file opens at once on its own file, through a real
    /// edit session, and nothing is asked.
    func testABookOfOneFileOpensAtOnce() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self)
        let script = LauncherScript()

        let outcome = await AudioEditorLauncher.open(fixture.book, in: fixture.library, from: nil, controller: script.windows, services: script.services)

        XCTAssertEqual(outcome, .opened(track: nil))
        XCTAssertEqual(script.questions, [])
        XCTAssertEqual(script.presented.first?.closedReader, false)
        let session = try XCTUnwrap(script.presented.first?.session)
        XCTAssertEqual(session.audioFile, "Harbour Survey.wav")
        XCTAssertEqual(session.duration, 1, accuracy: 0.000_1)
        XCTAssertFalse(script.windows.opening.contains(fixture.book.id), "the book stayed marked as opening")
        session.close()
    }

    /// A book of several tracks asks which, listing them by chapter name,
    /// and opens the one chosen; cancelling the question opens nothing.
    func testABookOfSeveralTracksAsksWhichAndOpensTheOneChosen() async throws {
        let fixture = try trackBook(manifest: AudioManifest(chapters: ["a.wav": "First Crossing", "b.wav": "Second Crossing"]))
        let script = LauncherScript()
        script.choose = { $0.last }

        let outcome = await AudioEditorLauncher.open(fixture.book, in: fixture.library, from: nil, controller: script.windows, services: script.services)

        XCTAssertEqual(outcome, .opened(track: "Second Crossing"))
        XCTAssertEqual(script.questions, ["First Crossing|Second Crossing"])
        let session = try XCTUnwrap(script.presented.first?.session)
        XCTAssertEqual(session.audioFile, "audio/b.wav")
        session.close()

        let cancelling = LauncherScript()
        cancelling.choose = { _ in nil }
        let cancelled = await AudioEditorLauncher.open(fixture.book, in: fixture.library, from: nil, controller: cancelling.windows, services: cancelling.services)
        XCTAssertEqual(cancelled, .cancelled)
        XCTAssertTrue(cancelling.presented.isEmpty)
    }

    /// A book open in a reader is closed there first, with a sentence
    /// saying why, then the editor opens.
    func testABookOpenInAReaderIsClosedFirstWithASentence() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self)
        fixture.library.openBookIDs = [fixture.book.id]
        let script = LauncherScript()
        script.closesReaders = { fixture.library.openBookIDs.remove($0) }

        let outcome = await AudioEditorLauncher.open(fixture.book, in: fixture.library, from: nil, controller: script.windows, services: script.services)

        XCTAssertEqual(outcome, .opened(track: nil))
        XCTAssertEqual(script.closedReaders, [fixture.book.id])
        XCTAssertEqual(script.presented.first?.closedReader, true, "the reader wouldn't open the book again")
        XCTAssertEqual(script.announced, ["Closing the reader of Harbour Survey, since editing changes its audio."])
        script.presented.first?.session.close()
    }

    /// A reader that does not close is said, and nothing opens.
    func testAReaderThatStaysOpenIsSaidAndNothingOpens() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self)
        fixture.library.openBookIDs = [fixture.book.id]
        let script = LauncherScript()
        script.readerCloseTimeout = 0.2

        let outcome = await AudioEditorLauncher.open(fixture.book, in: fixture.library, from: nil, controller: script.windows, services: script.services)

        let sentence = "Harbour Survey is open in a reader. Close it, then choose Edit Audio again."
        XCTAssertEqual(outcome, .refused(sentence))
        XCTAssertEqual(script.announced.last, sentence)
        XCTAssertTrue(script.presented.isEmpty)
    }

    /// An edit history that can't be read is started over only when the
    /// user says so; declining opens nothing.
    func testAnUnreadableHistoryIsStartedOverOnlyWhenTheUserSaysSo() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self)
        let script = LauncherScript()
        script.historyIsUnusable = true
        script.startsOver = true

        let outcome = await AudioEditorLauncher.open(fixture.book, in: fixture.library, from: nil, controller: script.windows, services: script.services)

        XCTAssertEqual(outcome, .opened(track: nil))
        XCTAssertEqual(script.sessionsAskedFor, [false, true])
        XCTAssertEqual(script.questions, ["start over"])
        script.presented.first?.session.close()

        let declining = LauncherScript()
        declining.historyIsUnusable = true
        declining.startsOver = false
        let declined = await AudioEditorLauncher.open(fixture.book, in: fixture.library, from: nil, controller: declining.windows, services: declining.services)
        XCTAssertEqual(declined, .cancelled)
        XCTAssertEqual(declining.sessionsAskedFor, [false])
        XCTAssertTrue(declining.presented.isEmpty)
    }

    /// Starting over an edit history that can't be read keeps the recorded
    /// takes, which are removed from the takes' folder as no edit's.
    func testStartingOverAnUnreadableHistoryKeepsTheRecordedTakes() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 4, for: self)
        let rate = AudioEditorTestBook.rate
        let take = try makeSandboxDirectory("Harbour Survey Lost History").appendingPathComponent("take.wav")
        try AudioTestFixtures.writeIdentityRamp(to: take, frames: Int(rate), sampleRate: rate)
        let session = try await AudioEditSession.open(bookID: fixture.book.id, in: fixture.library)
        try await session.punchIn(replacing: AudioTimeRange(start: 1, end: 2), withTakeAt: take)
        session.close()
        let package = fixture.book.tmbDirectory
        let takes = package.appendingPathComponent(AudioEditPackage.takesFolder)
        let history = AudioEditPackage.historyURL(in: package)
        let recorded = try FileManager.default.contentsOfDirectory(atPath: takes.path)
        XCTAssertEqual(recorded.count, 1)
        try Data("not a history".utf8).write(to: history)

        let opened = try await AudioEditSession.open(bookID: fixture.book.id, in: fixture.library, startingOver: true)
        opened.close()

        let kept = history.deletingLastPathComponent().appendingPathComponent("takes-set-aside")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: kept.path), recorded)
    }

    /// Audio that can't be opened is shown in an alert with the engine's
    /// own sentence, and nothing opens.
    func testAudioThatCantBeOpenedIsShownWithItsReason() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self)
        try FileManager.default.removeItem(at: fixture.book.bookFileURL)
        let script = LauncherScript()

        let outcome = await AudioEditorLauncher.open(fixture.book, in: fixture.library, from: nil, controller: script.windows, services: script.services)

        let sentence = "The audio of Harbour Survey couldn't be opened for editing. "
            + "The audio file “Harbour Survey.wav” that the edits need is missing from the book."
        XCTAssertEqual(outcome, .refused(sentence))
        XCTAssertEqual(script.failures, [sentence])
        XCTAssertTrue(script.presented.isEmpty)
        XCTAssertEqual(AudioEditorLauncher.describe(AudioEditError.missingAudio("Harbour Survey.wav")), "missingAudio")
    }

    /// Saved edits that the book's audio no longer holds, another program
    /// having shortened the file since, are asked about, and set aside only
    /// when the user says so (B208): the audio stays as it is, and a copy of
    /// the history and of the recorded take stays in the package. The podcast
    /// chapters set aside for the audio before those edits go, so that no
    /// later undo gives them to audio they don't fit.
    func testASavedEditThatNoLongerFitsCanBeStartedOver() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 10, for: self)
        let rate = AudioEditorTestBook.rate
        let take = try makeSandboxDirectory("Harbour Survey Take").appendingPathComponent("take.wav")
        try AudioTestFixtures.writeIdentityRamp(to: take, frames: Int(rate), sampleRate: rate)
        let session = try await AudioEditSession.open(bookID: fixture.book.id, in: fixture.library)
        try await session.punchIn(replacing: AudioTimeRange(start: 8, end: 9), withTakeAt: take)
        session.close()
        try FileManager.default.removeItem(at: fixture.book.bookFileURL)
        try AudioTestFixtures.writeIdentityRamp(to: fixture.book.bookFileURL, frames: Int(5 * rate), sampleRate: rate)
        let audio = try Data(contentsOf: fixture.book.bookFileURL)
        let package = fixture.book.tmbDirectory
        let history = AudioEditPackage.historyURL(in: package)
        let takes = package.appendingPathComponent(AudioEditPackage.takesFolder)
        let kept = history.deletingLastPathComponent().appendingPathComponent("takes-set-aside")
        func names(in folder: URL) -> [String] {
            (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        }
        let recorded = names(in: takes)
        XCTAssertEqual(recorded.count, 1)
        let old = try Data(contentsOf: history)
        let chapters = TextMouthPaths.podcastChaptersSetAsidePath(in: package)
        try Data("{}".utf8).write(to: chapters)

        let declining = LauncherScript()
        declining.startsOver = false
        let declined = await AudioEditorLauncher.open(fixture.book, in: fixture.library, from: nil, controller: declining.windows, services: declining.services)
        XCTAssertEqual(declined, .cancelled)
        XCTAssertEqual(declining.questions, ["set aside"])
        XCTAssertEqual(try Data(contentsOf: history), old, "declining changed the history")
        XCTAssertTrue(FileManager.default.fileExists(atPath: chapters.path))

        let script = LauncherScript()
        script.startsOver = true
        let outcome = await AudioEditorLauncher.open(fixture.book, in: fixture.library, from: nil, controller: script.windows, services: script.services)

        XCTAssertEqual(outcome, .opened(track: nil))
        XCTAssertEqual(script.sessionsAskedFor, [false, true])
        let opened = try XCTUnwrap(script.presented.first?.session)
        XCTAssertFalse(opened.canUndo)
        XCTAssertEqual(opened.duration, 5, accuracy: 0.001)
        opened.close()
        XCTAssertEqual(try Data(contentsOf: fixture.book.bookFileURL), audio)
        XCTAssertEqual(names(in: kept), recorded, "the recorded take was lost")
        XCTAssertFalse(FileManager.default.fileExists(atPath: chapters.path))
        XCTAssertFalse(fixture.library.audioEditActivity.isBeingEdited(fixture.book.id))
        let copies = names(in: history.deletingLastPathComponent()).filter { $0.contains(".set-aside-") }
        XCTAssertEqual(copies.count, 1)
        let copy = history.deletingLastPathComponent().appendingPathComponent(try XCTUnwrap(copies.first))
        XCTAssertEqual(try Data(contentsOf: copy), old)
    }

    // MARK: - The Window

    /// The model plays the edited audio through its player, loaded at the
    /// cursor, and makes no sound in a test; its status names the chapter
    /// the cursor is in; closing lets go of the player and the session.
    func testTheModelLoadsItsPreviewAndSaysWhereItIs() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 2, for: self)
        let harness = try await EditorHarness.open(fixture, for: self)

        await harness.model.loadPreview()

        XCTAssertEqual(harness.player.loadedFrames, [16_000])
        XCTAssertEqual(harness.player.loadedAt, [0])
        XCTAssertEqual(harness.model.positionText, "0:00 of 0:02")
        XCTAssertEqual(harness.model.positionValue, "0 seconds of 2 seconds")
        XCTAssertEqual(harness.model.statusSentence, "0 seconds of 2 seconds")
        try await harness.model.session.perform(.setChapter(at: 0, title: "Tide Tables"))
        XCTAssertEqual(harness.model.statusSentence, "0 seconds of 2 seconds; in chapter 1: Tide Tables")

        harness.model.windowClosed()
        XCTAssertTrue(harness.player.isClosed)
    }

    /// VoiceOver starts on the time display: the window makes exactly one
    /// focus request, and, where SwiftUI exposes its elements, the one
    /// element carrying the identifier that request looks for is the time
    /// display.
    func testVoiceOverStartsOnTheTimeDisplay() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self)
        let harness = try await EditorHarness.open(fixture, for: self)
        defer { harness.model.windowClosed() }

        checkVoiceOverStarts(on: AudioEditorWording.positionLabel, in: AudioEditorView(model: harness.model), size: NSSize(width: 760, height: 640))
    }

    // MARK: - Menus

    /// The reader's Book menu offers Edit Audio…, after Delete Transcript….
    func testTheBookMenuOffersEditAudio() throws {
        let menu = try XCTUnwrap(NSApp.mainMenu)
        let book = try XCTUnwrap(menu.items.first { $0.title == "Book" }?.submenu)
        let titles = book.items.map(\.title)
        let delete = try XCTUnwrap(titles.firstIndex(of: TranscriptionWording.deleteCommandTitle))
        let edit = try XCTUnwrap(titles.firstIndex(of: AudioEditorWording.editAudioCommand))
        XCTAssertGreaterThan(edit, delete)
    }

    /// An editor window shows neither the Library's nor a reader's menus.
    func testTheEditorWindowShowsNoContextMenus() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier(AudioEditorWindowController.windowIdentifier)
        window.title = AudioEditorWording.windowTitle(book: "Ferry Log", track: nil)

        XCTAssertNil(MenuVisibilityManager.detectWindowType(for: window))
    }

    // MARK: - Helpers

    /// A book of two 0.25-second tracks, "a.wav" and "b.wav", in an
    /// "audio" folder with `manifest`.
    private func trackBook(manifest: AudioManifest) throws -> AudioEditorTestBook {
        try AudioEditorTestBook.tracks(manifest: manifest, for: self)
    }
}

// MARK: - The Launcher's Stand-Ins

/// The editor's windows, without any: which books are open or opening, and
/// which were brought forward.
@MainActor
final class FakeEditorWindows: AudioEditorWindowing {
    var open: Set<UUID> = []
    private(set) var opening: Set<UUID> = []
    private(set) var broughtForward: [UUID] = []

    func isOpen(_ bookID: UUID) -> Bool { open.contains(bookID) }
    func window(for bookID: UUID) -> NSWindow? { nil }
    func bringForward(_ bookID: UUID) { broughtForward.append(bookID) }

    func beginOpening(_ bookID: UUID) -> Bool {
        guard !open.contains(bookID), !opening.contains(bookID) else { return false }
        opening.insert(bookID)
        return true
    }

    func endOpening(_ bookID: UUID) { opening.remove(bookID) }
}

/// What a test has the launcher meet: answers to its questions, readers
/// that close or not, an edit history that can be read or not, and logs of
/// everything it said and opened.
@MainActor
final class LauncherScript {
    /// The editor's windows.
    let windows = FakeEditorWindows()
    /// Picks the track to edit; the first by default.
    var choose: ([AudioEditorTrack]) -> AudioEditorTrack? = { $0.first }
    /// What closing a reader does; nothing by default.
    var closesReaders: (UUID) -> Void = { _ in }
    /// Whether the first session opened finds the history unusable.
    var historyIsUnusable = false
    /// The answer to "start over?".
    var startsOver = false
    /// How long a reader is given to close.
    var readerCloseTimeout: TimeInterval = 3

    /// The questions asked: a track question as its tracks' titles joined by
    /// "|", or "start over".
    private(set) var questions: [String] = []
    /// The readers asked to close.
    private(set) var closedReaders: [UUID] = []
    /// `startingOver` for each session asked for.
    private(set) var sessionsAskedFor: [Bool] = []
    /// What was announced.
    private(set) var announced: [String] = []
    /// What was shown in an alert.
    private(set) var failures: [String] = []
    /// The editors presented: the book, the track, the session, and
    /// whether the book's reader was closed to open it.
    private(set) var presented: [(book: Book, track: AudioEditorTrack?, session: AudioEditSession, closedReader: Bool)] = []

    /// The services to hand the launcher. Each holds the script weakly, so
    /// a service called after the script is gone does nothing, or declines,
    /// and never stops the test host.
    var services: AudioEditorLauncher.Services {
        AudioEditorLauncher.Services(
            readTracks: { try AudioEditorTracks.of($0) },
            chooseTrack: { [weak self] _, tracks, _ in
                guard let self else { return nil }
                questions.append(tracks.map(\.title).joined(separator: "|"))
                return choose(tracks)
            },
            confirmStartOver: { [weak self] _, reason, _ in
                guard let self else { return false }
                questions.append(reason == .editsDoNotFit ? "set aside" : "start over")
                return startsOver
            },
            closeReader: { [weak self] bookID in
                guard let self else { return }
                closedReaders.append(bookID)
                closesReaders(bookID)
            },
            openSession: { [weak self] bookID, audioFile, library, startingOver in
                guard let self else { throw CancellationError() }
                sessionsAskedFor.append(startingOver)
                if historyIsUnusable, !startingOver {
                    throw AudioEditError.historyUnusable("a test said so")
                }
                return try await AudioEditSession.open(bookID: bookID, audioFile: audioFile, in: library, startingOver: startingOver)
            },
            present: { [weak self] book, track, session, closedReader in
                self?.presented.append((book, track, session, closedReader))
            },
            announce: { [weak self] sentence, _ in self?.announced.append(sentence) },
            showFailure: { [weak self] message, _ in self?.failures.append(message) },
            readerCloseTimeout: readerCloseTimeout
        )
    }
}

// MARK: - An Open Editor

/// An editor model over a real edit session of a test book, playing
/// through a player that makes no sound, recording through a capture
/// backend that needs no microphone, with its announcements caught.
@MainActor
struct EditorHarness {
    let model: AudioEditorModel
    let player: FakeAudioEditorPlayer
    let announcements: EditorAnnouncements
    let store: UserDefaults
    let fixture: AudioEditorTestBook
    /// The capture backend punch-ins record through.
    let backend: FakeCaptureBackend
    /// The microphones punch-ins choose from.
    let catalog: FakeRecordingInputCatalog
    /// The permission punch-ins ask.
    let permission: FakeMicrophonePermission

    /// A disk reading that leaves room for any clip: a terabyte.
    static let plentyOfSpace: Int64 = 1_000_000_000_000

    /// Opens `fixture`'s book, or its `track`, in a model of its own, with
    /// `test`'s own sandboxed preferences store, and microphones that say
    /// yes unless `permission` says otherwise. The disk reads as having
    /// `freeSpace` bytes free, plenty unless a test says otherwise, so no
    /// result depends on the disk the tests run on.
    static func open(
        _ fixture: AudioEditorTestBook,
        for test: XCTestCase,
        track: AudioEditorTrack? = nil,
        permission: FakeMicrophonePermission = FakeMicrophonePermission(.authorized),
        freeSpace: Int64 = EditorHarness.plentyOfSpace,
        readers: NowPlayingService? = nil,
        countIn: @escaping @MainActor () async -> Void = {}
    ) async throws -> EditorHarness {
        let session = try await AudioEditSession.open(bookID: fixture.book.id, audioFile: track?.path, in: fixture.library)
        return try make(
            session: session, of: fixture, for: test, track: track, permission: permission, freeSpace: freeSpace,
            readers: readers, countIn: countIn
        )
    }

    /// A model of its own for `session`, an edit session of `fixture`'s
    /// book, or its `track`, already open, as the launcher opens one, with
    /// `test`'s own sandboxed preferences store, and microphones that say
    /// yes unless `permission` says otherwise, and a disk with `freeSpace`
    /// bytes free.
    static func make(
        session: AudioEditSession,
        of fixture: AudioEditorTestBook,
        for test: XCTestCase,
        track: AudioEditorTrack? = nil,
        permission: FakeMicrophonePermission = FakeMicrophonePermission(.authorized),
        freeSpace: Int64 = EditorHarness.plentyOfSpace,
        readers: NowPlayingService? = nil,
        countIn: @escaping @MainActor () async -> Void = {}
    ) throws -> EditorHarness {
        let player = FakeAudioEditorPlayer()
        let announcements = EditorAnnouncements()
        let store = test.makeSandboxedPreferences("audio-editor")
        let silent = try SilentEditorRecorder(for: test, permission: permission, readers: readers, countIn: countIn)
        let (backend, catalog) = (silent.backend, silent.catalog)
        let model = AudioEditorModel(
            bookID: fixture.book.id,
            bookTitle: fixture.book.title,
            trackTitle: track?.title,
            session: session,
            player: player,
            store: store,
            recorder: silent.recorder,
            freeSpace: { _ in freeSpace },
            announce: announcements.announce
        )
        // The markers asked to be kept are written before the book's folder,
        // which the fixture's own teardown removes, is gone: teardowns run
        // newest first, so this runs after the test's own and before that.
        test.addTeardownBlock { @MainActor in await session.markersKept() }
        return EditorHarness(
            model: model,
            player: player,
            announcements: announcements,
            store: store,
            fixture: fixture,
            backend: backend,
            catalog: catalog,
            permission: permission
        )
    }
}
