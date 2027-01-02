import AppKit
import AVFoundation
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// Removing a book closes the Mac's windows that show it (B273): a reader's
/// with its place saved, and the audio editor's once its unsaved edits have
/// been asked about, so that no edit is lost unasked, and nothing plays or
/// writes into a book that is gone.
///
/// Only the test of the sheets shows a window, and nothing here is heard: the
/// audiobooks are silent, and the editors play through a player without sound.
@MainActor
final class BookWindowsTests: XCTestCase {
    // MARK: - Continue Listening and Pause from Outside (FR128)

    /// Continue Listening plays the open book, and never pauses one that plays.
    func testContinueListeningPlaysTheOpenBookAndLeavesItPlaying() async throws {
        let world = try makeWorld("Book Windows Continue")
        let (_, reader, _) = try await openBook("Slipway", in: world)
        reader.play()
        let plays = await eventually(timeout: 30) { reader.isHeard }
        XCTAssertTrue(plays, "The book never played")
        XCTAssertTrue(BookWindows.shared.playFromAnywhere())
        XCTAssertTrue(reader.isPlaybackUnderWay, "The book was paused")

        BookWindows.shared.pauseFromAnywhere()
        XCTAssertFalse(reader.isPlaybackUnderWay, "Pause left the book playing")
    }

    /// With no window open, the book last read opens and is to play once it has
    /// loaded; Pause takes that play back, and the book opens in silence.
    func testContinueListeningOpensTheBookLastReadToPlay() throws {
        let world = try makeIntegrationWorld("Book Windows Last Read")
        let book = try world.makeSilentAudioBook(title: "Towpath", trackDurations: [30])
        let saved = ConfigService.shared.config.lastOpenedBookID
        defer { ConfigService.shared.config.lastOpenedBookID = saved }
        ConfigService.shared.config.lastOpenedBookID = book.id.uuidString
        let router = LibraryWindowRouter()
        let windows = BookWindows(
            editors: AudioEditorWindowController(), router: router, autoplayRequests: world.autoplayRequests
        )
        XCTAssertFalse(windows.playFromAnywhere(), "A library that has not come up yet named a book")

        windows.attach(to: world.library)
        XCTAssertTrue(windows.playFromAnywhere())
        XCTAssertEqual(router.waitingActions, [.openBookWindow(book.id)])
        XCTAssertTrue(world.autoplayRequests.hasRequest(for: book.id), "The book would open in silence")
        XCTAssertTrue(windows.aPlayWaits, "The action would end before the book plays")

        windows.pauseFromAnywhere()
        XCTAssertFalse(windows.aPlayWaits, "Pause left a play waiting")
    }

    // MARK: - The Reader in Reach (FR128)

    /// A command from outside the windows reaches the book that is heard,
    /// wherever its window is, and with none heard the one in front. A closed
    /// book is out of reach.
    func testACommandFromOutsideReachesTheHeardBookAndElseTheOneInFront() async throws {
        let world = try makeWorld("Book Windows Reach")
        let behind = try await openBook("Slipway", in: world)
        let front = try await openBook("Towpath", in: world)
        let reached = { BookWindows.shared.readerInReach(frontToBack: [front.window, behind.window])?.book.title }
        XCTAssertEqual(reached(), "Towpath")

        behind.reader.play()
        let plays = await eventually(timeout: 30) { behind.reader.isHeard }
        XCTAssertTrue(plays, "The book behind never played")
        XCTAssertEqual(reached(), "Slipway")

        behind.reader.pause()
        XCTAssertEqual(reached(), "Towpath")
        front.reader.close()
        XCTAssertEqual(reached(), "Slipway")
    }

    // MARK: - Readers

    /// The removed book's window closes, and its reader has stopped and saved
    /// its place by the time the files go, in the package too, which can come
    /// back from the Trash. Another book's window stays.
    func testTheWindowClosesWithItsPlaceSavedBeforeTheBookGoes() async throws {
        let world = try makeWorld("Book Windows Delete")
        let going = try await openBook("Slipway", in: world)
        let staying = try await openBook("Towpath", in: world)
        going.reader.nextHeading()
        XCTAssertEqual(going.reader.currentChapterIndex, 1)
        var atRemoval: (chapter: Int?, recorded: Int?, closings: Int, hasClosed: Bool)?

        let outcome = world.library.removeBooksAndDeleteReturningOutcome([going.book]) { book in
            atRemoval = (
                book.readingPosition?.chapterIndex, book.ownStoredRecord()?.state.readingPosition?.chapterIndex,
                going.window.closings, going.reader.hasClosed
            )
            try FileManager.default.removeItem(at: book.tmbDirectory)
        }

        XCTAssertTrue(outcome.succeeded, outcome.message ?? "")
        XCTAssertEqual(atRemoval?.chapter, 1, "The place reached was not saved first")
        XCTAssertEqual(atRemoval?.recorded, 1, "The package went with an older place")
        XCTAssertEqual(atRemoval?.closings, 1)
        XCTAssertEqual(atRemoval?.hasClosed, true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: going.book.tmbDirectory.path), "The closed reader made the package again")
        XCTAssertFalse(staying.reader.hasClosed)
        XCTAssertEqual(staying.window.closings, 0)
    }

    /// Remove from Library Only closes the window too, and keeps the files.
    func testRemoveFromLibraryOnlyClosesTheWindowAndKeepsTheFiles() async throws {
        let world = try makeWorld("Book Windows Library Only")
        let open = try await openBook("Slipway", in: world)

        world.library.removeBooksFromLibraryOnly([open.book])

        XCTAssertNil(world.library.bookByID(open.book.id), world.library.errorMessage ?? "")
        XCTAssertTrue(open.reader.hasClosed)
        XCTAssertEqual(open.window.closings, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: open.book.filePath))
    }

    /// A book that is transcribed or exported stays, since its removal would
    /// throw that work away, and so does its window. Remove says so without
    /// asking first, and a question about more books doesn't say that it
    /// closes. Once the work has ended both go.
    func testABookBeingTranscribedOrExportedStaysWithItsWindow() async throws {
        keepDeletionsOutOfTheTrash()
        let world = try makeWorld("Book Windows At Work")
        let library = world.library
        let open = try await openBook("Slipway", in: world)
        let id = open.book.id
        let transcribedBefore = TranscribedBooks.shared.transcribingBookID
        let works: [(name: String, begin: @MainActor () -> Void, end: @MainActor () -> Void)] = [
            ("transcribed", { TranscribedBooks.shared.setTranscribing(id) }, { TranscribedBooks.shared.setTranscribing(transcribedBefore) }),
            ("exported", { BookExportModel.noteExportStarted([id]) }, { BookExportModel.noteExportEnded([id]) }),
        ]
        for work in works {
            work.begin()
            let question = library.deletionMessage("It goes.", deleting: [open.book])
            let deletion = library.removeBooksAndDeleteReturningOutcome([open.book])
            library.removeBooksFromLibraryOnly([open.book])
            library.removeBooks([open.book])
            work.end()

            XCTAssertFalse(library.showRemoveBookDialog, "It asked about a book that stays while it is \(work.name)")
            XCTAssertEqual(question, "It goes.", work.name)
            XCTAssertFalse(deletion.succeeded, "It was deleted while it was \(work.name)")
            XCTAssertNotNil(library.errorMessage, "Remove from Library Only gave no reason while it was \(work.name)")
            XCTAssertNotNil(library.bookByID(id), work.name)
            XCTAssertFalse(open.reader.hasClosed, work.name)
            XCTAssertEqual(open.window.closings, 0, work.name)
        }

        let outcome = library.removeBooksAndDeleteReturningOutcome([open.book])
        XCTAssertTrue(outcome.succeeded, outcome.message ?? "")
        XCTAssertEqual(open.window.closings, 1)
    }

    /// A window that has gone on to the next book is that book's: the reader
    /// it had before closes without it.
    func testAWindowThatWentOnToAnotherBookStaysOpen() async throws {
        let world = try makeWorld("Book Windows Switched")
        let open = try await openBook("Slipway", in: world)
        open.reader.hasSwitchedWindow = true

        BookWindows.shared.close(open.book.id)

        XCTAssertTrue(open.reader.hasClosed)
        XCTAssertEqual(open.window.closings, 0)
    }

    /// The question before a removal names the book that a window plays, and
    /// counts the others that are open.
    func testTheQuestionNamesTheBookThatAWindowPlays() async throws {
        let world = try makeWorld("Book Windows Question")
        let library = world.library
        let playing = try await openBook("Slipway", in: world)
        let open = try await openBook("Towpath", in: world)
        playing.reader.play()
        let plays = await eventually(timeout: 30) { playing.reader.isHeard }
        XCTAssertTrue(plays, "The book never played")

        XCTAssertEqual(library.deletionMessage("It goes.", deleting: [open.book]), "It goes. “Towpath”, which is open, closes.")
        XCTAssertEqual(
            library.deletionMessage("They go.", deleting: [open.book, playing.book]),
            "They go. “Slipway” stops playing and closes; 1 other open book closes."
        )
        playing.reader.pause(playingPauseSound: false)
        let isQuiet = await eventually { !playing.reader.isHeard }
        XCTAssertTrue(isQuiet, "The book never paused")
        XCTAssertEqual(library.deletionMessage("They go.", deleting: [open.book, playing.book]), "They go. 2 open books close.")
    }

    /// A window's sheets, and the sheets on them, go with the window.
    func testAWindowTakesItsSheetsWithIt() throws {
        try TestMachine.skipUnlessGitHubRunner("It shows a window with two sheets")
        let window = CountingWindow.make(), sheet = CountingWindow.make(), sheetOnTheSheet = CountingWindow.make()
        window.orderFrontRegardless()
        window.beginSheet(sheet)
        XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet === sheet }, "The first sheet never opened")
        sheet.beginSheet(sheetOnTheSheet)
        XCTAssertTrue(waitUntil(timeout: 10) { sheet.attachedSheet === sheetOnTheSheet }, "The second sheet never opened")

        window.closeWithSheets()

        XCTAssertTrue(
            waitUntil(timeout: 10) { !window.isVisible && !sheet.isVisible && !sheetOnTheSheet.isVisible },
            "Left on the screen: window \(window.isVisible), sheet \(sheet.isVisible), its sheet \(sheetOnTheSheet.isVisible)"
        )
    }

    // MARK: - Find Duplicate Books

    /// Selects just the open book in a same-title pair. The Mac finder must give the Library's warning before it acts.
    private func finderRemoving(_ book: Book, from library: LibraryViewModel) throws -> DuplicateFinderModel {
        keepDeletionsOutOfTheTrash()
        library.library.addBook(try makePackagedBook(book.title))
        let finder = DuplicateFinderModel(library: library, sayOutcome: { _ in })
        finder.setFilter(.md5Hash, isOn: false)
        finder.setFilter(.title, isOn: true)
        _ = recordingAnnouncements { finder.performScan() }
        XCTAssertEqual(finder.scanResults.first?.books.count, 2)
        finder.selectedForRemoval = [book.id]
        finder.requestRemoval(preferences: RemovalPreferences(confirmsFirst: true, movesToTrash: false))
        let question = try XCTUnwrap(finder.pendingRemoval).question
        XCTAssertTrue(question.hasSuffix("“\(book.title)”, which is open, closes."), question)
        XCTAssertNotNil(library.bookByID(book.id))
        return finder
    }

    /// The finder goes through the same close as Remove, even when the book is open but paused.
    func testRemovingADuplicateClosesItsReaderAfterConfirmation() async throws {
        let world = try makeWorld("Duplicate Reader")
        let open = try await openBook("Slipway", in: world)
        let finder = try finderRemoving(open.book, from: world.library)
        XCTAssertFalse(open.reader.hasClosed)

        finder.confirm(try XCTUnwrap(finder.pendingRemoval))

        XCTAssertTrue(open.reader.hasClosed)
        XCTAssertEqual(open.window.closings, 1)
        XCTAssertNil(world.library.bookByID(open.book.id))
        XCTAssertEqual(world.library.library.books.count, 1)
    }

    /// Confirming the duplicate does not authorize discarding the editor's unsaved work.
    func testCancellingTheEditorsQuestionKeepsTheDuplicateAndItsEdits() async throws {
        let editor = try await openEditor()
        editor.answer = .cancel
        let finder = try finderRemoving(editor.book, from: editor.library)
        XCTAssertTrue(editor.asked.isEmpty)

        finder.confirm(try XCTUnwrap(finder.pendingRemoval))

        let asked = await eventually(timeout: 10) { !editor.asked.isEmpty }
        XCTAssertTrue(asked)
        XCTAssertEqual(editor.asked, [editor.book.title])
        XCTAssertTrue(editor.model.session.hasUnsavedEdits)
        XCTAssertEqual(editor.window.closings, 0)
        XCTAssertEqual(editor.library.library.books.count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: editor.book.filePath))
    }

    // MARK: - The Audio Editor

    /// Unsaved edits are asked about before anything is stopped, and Cancel
    /// keeps every book of the removal: the edits and their window stay, and
    /// the other book goes on being converted.
    func testCancelKeepsEveryBookAndStopsNothing() async throws {
        let editor = try await openEditor()
        let library = editor.library
        let other = Book(title: "Weir Log", format: .audio, filePath: "", md5Hash: "weir")
        library.library.addBook(other)
        await startConversionUntilCancelled(of: other, in: library) {}
        defer { _ = library.oggConversion.cancel(other.id) }
        editor.answer = .cancel
        var isRemoved = false

        library.whenReadyForRemoval(of: [other, editor.book]) { isRemoved = true }

        let wasAsked = await eventually(timeout: 10) { !editor.asked.isEmpty }
        XCTAssertTrue(wasAsked, "The unsaved edits were not asked about")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(isRemoved, "The books went after Cancel")
        XCTAssertEqual(editor.asked, ["Ferry Log"])
        XCTAssertEqual(editor.window.closings, 0)
        XCTAssertTrue(editor.model.session.hasUnsavedEdits)
        XCTAssertTrue(library.oggConversion.holds(other.id), "The other book's conversion was stopped for nothing")
    }

    /// Save writes the edits into the book's file and Discard leaves it as it
    /// was. Either closes the editor, without the reader that it was opened
    /// from coming back, and lets the book go.
    func testSaveAndDiscardCloseTheEditorAndLetTheBookGo() async throws {
        keepDeletionsOutOfTheTrash()
        let reopened = LockedValue(false)
        let observer = NotificationCenter.default.addObserver(forName: .openBookWindow, object: nil, queue: nil) { _ in
            reopened.value = true
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        for (answer, seconds) in [(AudioEditorUnsavedEditsAnswer.save, 5.0), (.discard, 4.0)] {
            let editor = try await openEditor()
            editor.answer = answer
            editor.model.reopensReaderOnClose = true

            let goesOn = await editor.library.readyForRemoval([editor.book])

            XCTAssertTrue(goesOn, "\(answer) kept the book: \(editor.harness.announcements.sentences)")
            XCTAssertEqual(editor.asked, ["Ferry Log"], "\(answer)")
            let length = try AVAudioFile(forReading: editor.book.bookFileURL).length
            XCTAssertEqual(Double(length) / AudioEditorTestBook.rate, seconds, "\(answer)")
            XCTAssertEqual(editor.window.closings, 1, "\(answer)")
            let outcome = editor.library.removeBooksAndDeleteReturningOutcome([editor.book])
            XCTAssertTrue(outcome.succeeded, "\(answer): \(outcome.message ?? "")")
            XCTAssertFalse(FileManager.default.fileExists(atPath: editor.book.tmbDirectory.path), "\(answer)")
        }
        XCTAssertFalse(reopened.value, "The reader of a book that goes was opened again")
    }

    /// An editor that has begun to record since it was asked about, as one can
    /// while another book's edits are saved, stays open, and keeps its book.
    func testAnEditorThatRecordsSinceItWasAskedAboutStays() async throws {
        keepDeletionsOutOfTheTrash()
        let editor = try await openEditor()
        editor.answer = .discard
        editor.whileAsked = { await $0.startPunchIn() }

        _ = await editor.library.readyForRemoval([editor.book])
        let outcome = editor.library.removeBooksAndDeleteReturningOutcome([editor.book])

        XCTAssertEqual(editor.asked, ["Ferry Log"])
        XCTAssertEqual(editor.model.closeNeed, .recording)
        XCTAssertEqual(editor.window.closings, 0, "The recording was thrown away")
        XCTAssertFalse(outcome.succeeded)
        XCTAssertTrue(FileManager.default.fileExists(atPath: editor.book.filePath))
        await editor.model.cancelPunchIn()
    }

    /// An editor with nothing to lose closes, and nothing is asked.
    func testAnEditorWithNothingToLoseClosesUnasked() async throws {
        keepDeletionsOutOfTheTrash()
        let editor = try await openEditor(isEdited: false)

        XCTAssertNil(editor.library.unsavedEditsReview([editor.book.id]))
        let outcome = editor.library.removeBooksAndDeleteReturningOutcome([editor.book])

        XCTAssertTrue(outcome.succeeded, outcome.message ?? "")
        XCTAssertEqual(editor.window.closings, 1)
        XCTAssertEqual(editor.asked, [])
    }

    /// Edits that nobody was asked about, work under way, and a recording
    /// each keep the book, its file, and the editor, whichever removal it is.
    /// While it works or records, no question promises that it closes, and
    /// Remove refuses before it asks.
    func testAnEditorThatWouldLoseSomethingKeepsItsBook() async throws {
        keepDeletionsOutOfTheTrash()
        let editor = try await openEditor()
        let library = editor.library
        /// Checks that neither removal takes the book, because of `reason`.
        func assertStays(_ reason: String, line: UInt = #line) {
            let deletion = library.removeBooksAndDeleteReturningOutcome([editor.book])
            XCTAssertTrue(deletion.message?.contains(RecentlyDeletedWording.busy) == true, "\(reason): \(deletion)", line: line)
            XCTAssertFalse(deletion.succeeded, reason, line: line)
            library.removeBooksFromLibraryOnly([editor.book])
            XCTAssertNotNil(library.bookByID(editor.book.id), reason, line: line)
            XCTAssertTrue(FileManager.default.fileExists(atPath: editor.book.filePath), reason, line: line)
            XCTAssertEqual(editor.window.closings, 0, reason, line: line)
        }
        /// Checks that no question promises that the editor closes, because of `reason`.
        func assertRefusedUnasked(_ reason: String, line: UInt = #line) {
            XCTAssertEqual(library.deletionMessage("It goes.", deleting: [editor.book]), "It goes.", reason, line: line)
            library.removeBooks([editor.book])
            XCTAssertFalse(library.showRemoveBookDialog, "Remove asked during \(reason)", line: line)
            XCTAssertNotNil(library.bookByID(editor.book.id), reason, line: line)
        }

        assertStays("edits nobody was asked about")
        XCTAssertFalse(library.refusesRemoval(of: [editor.book]), "Edits can be asked about")
        editor.model.isWorking = true
        assertRefusedUnasked("work under way")
        let goesOnWhileWorking = await library.readyForRemoval([editor.book])
        XCTAssertTrue(goesOnWhileWorking, "An editor at work can't be asked anything")
        assertStays("work under way")
        editor.model.isWorking = false
        await editor.model.startPunchIn()
        XCTAssertEqual(editor.model.closeNeed, .recording)
        assertRefusedUnasked("a recording")
        assertStays("a recording")
        await editor.model.cancelPunchIn()
        XCTAssertEqual(editor.asked, [])
    }

    // MARK: - Support

    /// A world whose library the app's windows are attached to, as the Mac's is.
    private func makeWorld(_ label: String) throws -> IntegrationWorld {
        let world = try makeIntegrationWorld(label)
        BookWindows.shared.attach(to: world.library)
        return world
    }

    /// A silent audiobook of two tracks open in a window that is never shown.
    private func openBook(
        _ title: String, in world: IntegrationWorld
    ) async throws -> (book: Book, reader: ReaderViewModel, window: CountingWindow) {
        let book = try world.makeSilentAudioBook(title: title, trackDurations: [30, 30])
        let reader = world.openReader(for: book, nowPlaying: NowPlayingService(installsSystemIntegrations: false))
        await waitForReaderToLoadYielding(reader)
        let window = CountingWindow.make()
        reader.attach(to: window)
        return (book, reader, window)
    }

    /// An editor on a silent-player copy of a 4-second book, "Ferry Log", in a
    /// window that is never shown; with a second of silence inserted, unless
    /// `isEdited` is false.
    private func openEditor(isEdited: Bool = true) async throws -> OpenEditor {
        let fixture = try AudioEditorTestBook.ramp(seconds: 4, named: "Ferry Log.wav", for: self)
        let harness = try await EditorHarness.open(fixture, for: self)
        AudioEditorPreferences.playAfterMoves.write(false, to: harness.store)
        await harness.model.loadPreview()
        addTeardownBlock { @MainActor in harness.model.windowClosed() }
        if isEdited { await harness.model.insertSilence(1) }
        XCTAssertEqual(harness.model.session.hasUnsavedEdits, isEdited)
        return OpenEditor(harness)
    }
}

/// An audio editor in a window of its own, through a controller of its own,
/// and the answer to the question about its unsaved edits.
@MainActor
private final class OpenEditor {
    let harness: EditorHarness
    let window = CountingWindow.make()
    /// The answer that a removal's question gets.
    var answer = AudioEditorUnsavedEditsAnswer.cancel
    /// What happens in the editor before that answer comes.
    var whileAsked: @MainActor (AudioEditorModel) async -> Void = { _ in }
    /// The books asked about, by title.
    private(set) var asked: [String] = []
    /// What the library reaches the editor through, kept for as long as this.
    private let windows: BookWindows

    var model: AudioEditorModel { harness.model }
    var library: LibraryViewModel { harness.fixture.library }
    var book: Book { harness.fixture.book }

    /// Opens the editor of `harness`, for its library's removals to find.
    init(_ harness: EditorHarness) {
        self.harness = harness
        let editors = AudioEditorWindowController()
        windows = BookWindows(editors: editors)
        editors.attach(harness.model, to: window)
        windows.attach(to: harness.fixture.library)
        editors.askBeforeRemoving = { [weak self] model, _ in
            self?.asked.append(model.bookTitle)
            await self?.whileAsked(model)
            return self?.answer ?? .cancel
        }
    }
}

/// A window that counts how often it was closed.
private final class CountingWindow: SilentTestWindow {
    /// How often it was closed.
    private(set) var closings = 0

    /// A small window, not on the screen, which lasts as long as it is held.
    static func make() -> CountingWindow {
        let window = CountingWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true
        )
        window.isReleasedWhenClosed = false
        return window
    }

    override func close() {
        closings += 1
        super.close()
    }
}
