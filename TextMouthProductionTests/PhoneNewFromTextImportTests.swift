import XCTest
@testable import TextMouth

/// The book New from Text… makes on the iPhone (FR85): what was typed on
/// its screen goes through the Mac's own path
/// (`LibraryViewModel.createBookFromText`), so the book has the title, the
/// author, and the text typed, and the Mac's rules for a title of blanks, an
/// author left as it was, and a text the library already holds.
///
/// Each test imports into a library folder of its own and puts the library
/// index back afterwards, as `StagedImportTests` does. Both test bundles
/// exercise the shared path for authored books, including recordings.
final class PhoneNewFromTextImportTests: XCTestCase {
    /// The hosted test root's library index, put back after each test.
    private var sandbox: LibraryIndexSandbox!
    /// The library folder this test's books go in.
    private var folderPath: String!

    override func setUpWithError() throws {
        sandbox = try LibraryIndexSandbox.capture()
        folderPath = "New from Text \(UUID().uuidString.prefix(8))"
    }

    override func tearDownWithError() throws {
        // Optional: tear-down also runs when set-up failed partway.
        sandbox?.restore()
        if let folderPath {
            try? FileManager.default.removeItem(
                at: TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
            )
        }
    }

    // MARK: - Fixtures

    /// How long a text's import may take before its test fails, in seconds.
    private static let patience: TimeInterval = 20

    /// A library with no services running and no book.
    @MainActor
    private func emptyLibrary() -> LibraryViewModel {
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        return model
    }

    /// Adds a book by the iPhone's screen (`fillIn(_:title:author:text:to:)`).
    /// An async test must wait for the screen with `waitForMainQueueTurnAsync()` instead.
    @MainActor
    private func addBook(
        title: String,
        author: String? = nil,
        text: String,
        to library: LibraryViewModel
    ) throws {
        let hub = requestScreen(for: library)
        waitForMainQueueTurn()
        try fillIn(hub, title: title, author: author, text: text, to: library)
    }

    /// Asks for New from Text…'s screen in `library`, which opens on the main queue's next turn.
    @MainActor
    private func requestScreen(for library: LibraryViewModel) -> PhoneNewFromTextHub {
        let hub = PhoneNewFromTextHub()
        hub.request(folderPath: folderPath, addsToReadingList: false)
        hub.showRequested(in: library)
        return hub
    }

    /// Types `title`, `author` (when given), and `text` on the screen that
    /// `hub` has opened, presses Add to Library, and lets the screen close, as
    /// the phone does; the book is then being made in `library`.
    @MainActor
    private func fillIn(
        _ hub: PhoneNewFromTextHub,
        title: String,
        author: String? = nil,
        text: String,
        to library: LibraryViewModel
    ) throws {
        let screen = try XCTUnwrap(hub.model, "The screen never opened")
        screen.title = title
        if let author {
            screen.author = author
        }
        screen.text = text
        hub.add(screen)
        XCTAssertNil(hub.model, "Add to Library left the screen open")
        // The screen has gone: only now is the library handed the fields.
        XCTAssertTrue(hub.screenClosed(in: library), "The closed screen set no book going")
    }

    /// The text the reader reads of `book`: its file's, as it was written.
    private func writtenText(of book: Book) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: book.filePath), encoding: .utf8)
    }

    /// Everything in this test's library folder, hidden items too.
    private func packagesInFolder() throws -> [String] {
        let folder = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        return try FileManager.default.contentsOfDirectory(atPath: folder.path)
    }

    /// A new book and a session store of this test's own for Edit Text.
    @MainActor
    private func bookToEdit() async throws -> (LibraryViewModel, Book) {
        let library = emptyLibrary()
        let hub = requestScreen(for: library)
        await waitForMainQueueTurnAsync()
        try fillIn(hub, title: "Notices", text: "The meeting starts at ten.", to: library)
        let added = await eventually(timeout: Self.patience) { library.library.books.count == 1 }
        XCTAssertTrue(added)
        let book = try XCTUnwrap(library.library.books.first)
        library.textEditSessions = BookTextEditSessions()
        return (library, book)
    }

    /// Recompose one letter during Save, leave the app with that draft and
    /// then save it on reopening. String equality would miss all three
    /// decisions, so check the bytes on disk at each step.
    @MainActor
    func testRecomposedAccentSurvivesSaveAndReopening() async throws {
        let (library, book) = try await bookToEdit()
        let url = MarkdownCacheService.cacheURL(for: book)
        let folder = try makeSandboxDirectory("EditedAccent")
        let drafts = PhoneFileEditorDrafts(folder: { folder })
        let editing = PhoneBookTextEditing(announce: { _ in })
        let opened = await editing.open(book, in: library)
        let document = try opened.get()
        let submitted = "Meet in the cafe\u{301} at ten.\n"
        let latest = "Meet in the caf\u{e9} at ten.\n"
        XCTAssertEqual(submitted, latest)
        XCTAssertNotEqual(Data(submitted.utf8), Data(latest.utf8))

        let first = PhoneFileEditorModel(document: document, drafts: drafts, announce: { _ in }, finished: { _, _ in })
        first.currentText = { latest }
        await first.save(submitted)
        XCTAssertFalse(first.isClosed)
        XCTAssertTrue(first.hasChanges(in: latest))
        XCTAssertEqual(try Data(contentsOf: url), Data(submitted.utf8))
        let kept = await drafts.draft(for: document.kind)
        XCTAssertEqual(Data(try XCTUnwrap(kept).text.utf8), Data(latest.utf8))

        // The next open ends the abandoned session. Only its draft can
        // give this new screen the composed letter.
        let hub = PhoneFileEditorHub()
        hub.drafts = drafts
        hub.announce = { _ in }
        hub.announceAfterClosing = { _ in }
        await hub.open(from: .reader) { await editing.open(book, in: library) }
        let second = try XCTUnwrap(hub.screen)
        XCTAssertEqual(Data(second.openingText.utf8), Data(latest.utf8))
        await second.save(second.openingText)
        XCTAssertTrue(second.isClosed)
        XCTAssertEqual(try Data(contentsOf: url), Data(latest.utf8))
        let remaining = await drafts.draft(for: document.kind)
        XCTAssertNil(remaining)
    }

    /// A later background write at the first suspension of Save must
    /// survive even if validation refuses the submitted text. A new
    /// draft timer might never run before the system ends the process.
    @MainActor
    func testBackgroundDraftDuringSaveKeepsTheNewerTyping() async throws {
        let folder = try makeSandboxDirectory("LaterEditorDraft")
        let drafts = PhoneFileEditorDrafts(folder: { folder })
        let kind = PhoneFileEditorDocument.Kind.bookText(UUID())
        let original = "At nine."
        let submitted = "At ten."
        let latest = "At ten, in the hall."
        // This main-actor task cannot run until Save yields. Use the
        // same synchronous write the background notification requests.
        let background = Task { @MainActor in
            drafts.keepNow(latest, openedDigest: PhoneFileEditorDrafts.digest(of: original), for: kind)
        }
        let document = PhoneFileEditorDocument(
            kind: kind, title: "Meeting", text: original,
            save: { _ in
                let failure = await background.value
                XCTAssertNil(failure, "A failed background write would not exercise the ordering of two drafts")
                return .refused("Try again.")
            },
            close: {}
        )
        let model = PhoneFileEditorModel(document: document, drafts: drafts, announce: { _ in }, finished: { _, _ in })
        await model.save(submitted)
        XCTAssertFalse(model.isClosed)
        let draft = await drafts.draft(for: kind)
        XCTAssertEqual(draft?.text, latest)
    }

    /// Stop after the atomic rename and before validation, where the parse
    /// and diff could end the process (B75). Lose the session, including
    /// its place snapshot, and recover through Kept Copies on disk alone.
    @MainActor
    func testInterruptedSaveKeepsThePreviousEditWhole() async throws {
        let (library, book) = try await bookToEdit()
        let sessions = library.textEditSessions
        let editing = PhoneBookTextEditing()
        let opened = await editing.open(book, in: library)
        let document = try opened.get()
        let earlier = document.text + "\nAmended to eleven. 🚢\n"
        let saved = await document.save(earlier)
        XCTAssertEqual(saved, .saved(announcement: BookTextEditWording.updated))
        let url = MarkdownCacheService.cacheURL(for: book)
        let before = try Data(contentsOf: url)
        XCTAssertEqual(before, Data(earlier.utf8))
        XCTAssertFalse(try PhoneKeptCopy.list(in: book.tmbDirectory).contains { $0.kind == .text })

        let unchecked = Data("   \n".utf8)
        let written = await OffMainWork.run(on: sessions.queue) {
            Result { try PhoneBookTextEditing.write(unchecked, asTextOf: book, sessions: sessions, restoring: nil, over: before) }
        }
        _ = try written.get()
        sessions.end(book.id)
        XCTAssertEqual(try Data(contentsOf: url), unchecked)
        let copies = try PhoneKeptCopy.list(in: book.tmbDirectory)
        let copy = try XCTUnwrap(copies.first { $0.kind == .text })
        XCTAssertEqual(try Data(contentsOf: copy.id), before)
        XCTAssertEqual(try copy.text(in: book.tmbDirectory), earlier)

        // A fresh editor can actually put the copy back over the invalid
        // text, without any state from the interrupted one.
        let reopened = PhoneBookTextEditing()
        let restored = await reopened.putBack(copy, for: book, in: library)
        XCTAssertEqual(restored, .saved(announcement: BookTextEditWording.updated))
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    /// Both hosts restore a text verbatim and can put the replaced text
    /// straight back. Repeating either choice must not create another file.
    @MainActor
    func testPutBackRoundTripKeepsEachVersionOnce() async throws {
        let (library, book) = try await bookToEdit()
        let package = book.tmbDirectory
        let cache = MarkdownCacheService.cacheURL(for: book)
        let before = try Data(contentsOf: cache)
        let earlier = Data("\u{feff}The meeting starts at nine.\n".utf8)
        _ = try XCTUnwrap(BookTextEditSessions.keepCopy(of: cache, bytes: earlier))
        let copy = try XCTUnwrap(PhoneKeptCopy.list(in: package).first)
        let editing = PhoneBookTextEditing()
        let restored = await editing.putBack(copy, for: book, in: library)
        XCTAssertEqual(restored, .saved(announcement: BookTextEditWording.updated))
        XCTAssertEqual(try Data(contentsOf: cache), earlier)
        let repeated = await editing.putBack(copy, for: book, in: library)
        XCTAssertEqual(repeated, .saved(announcement: "The current text is already the same as this copy."))
        let copies = try PhoneKeptCopy.list(in: package)
        XCTAssertEqual(copies.count, 2)
        let original = try XCTUnwrap(copies.first { $0.id != copy.id })
        let returned = await editing.putBack(original, for: book, in: library)
        XCTAssertEqual(returned, .saved(announcement: BookTextEditWording.updated))
        XCTAssertEqual(try Data(contentsOf: cache), before)
        XCTAssertEqual(try PhoneKeptCopy.list(in: package).map(\.id), copies.map(\.id))
        XCTAssertFalse(library.textEditSessions.isEditing(book.id))
    }

    /// Timestamps of one `saveRecording` call in
    /// `testRecordingWaitsForTheDuplicateAnswer` (Q72), recorded from the
    /// import queue's `stepObserver` and the test's own hooks so a slow run
    /// shows whether the wait was in the queue, in packaging, or on the main
    /// thread.
    private final class SaveTiming: @unchecked Sendable {
        private let lock = NSLock()
        private let label: String
        private let startedAt: CFAbsoluteTime
        private var queuedAt: CFAbsoluteTime?
        private var packagedAt: CFAbsoluteTime?
        private var lastStep: ImportStep?
        private var finishedLabel: String?
        private var finishedAt: CFAbsoluteTime?

        init(label: String) {
            self.label = label
            self.startedAt = CFAbsoluteTimeGetCurrent()
        }

        func record(step: ImportStep) {
            let now = CFAbsoluteTimeGetCurrent()
            lock.lock()
            defer { lock.unlock() }
            if queuedAt == nil {
                queuedAt = now
            }
            if step == .publishing {
                packagedAt = now
            }
            lastStep = step
        }

        func finish(_ outcome: String) {
            let now = CFAbsoluteTimeGetCurrent()
            lock.lock()
            defer { lock.unlock() }
            if finishedAt == nil {
                finishedLabel = outcome
                finishedAt = now
            }
        }

        func line() -> String {
            let now = CFAbsoluteTimeGetCurrent()
            lock.lock()
            defer { lock.unlock() }
            let queued: String
            let packaged: String
            let endLabel = finishedLabel ?? "pending"
            let end: String
            if let q = queuedAt {
                queued = Self.seconds(q - startedAt)
                if let p = packagedAt {
                    packaged = Self.seconds(p - q)
                    if let f = finishedAt {
                        end = Self.seconds(f - p)
                    } else {
                        end = "pending"
                    }
                } else {
                    packaged = "pending(\(lastStep.map { "\($0)" } ?? "none"))"
                    end = "pending"
                }
            } else {
                queued = "pending"
                packaged = "pending"
                end = "pending"
            }
            let total = Self.seconds((finishedAt ?? now) - startedAt)
            return "Q72 saveRecording[\(label)]: queued \(queued), packaged \(packaged), \(endLabel) \(end), total \(total)"
        }

        private static func seconds(_ delta: CFAbsoluteTime) -> String {
            String(format: "%.3fs", max(0, delta))
        }
    }

    /// Save the very same encoding twice. The first package keeps no
    /// original, so before an answer the working take is the only original.
    /// Cancel must not report success. Keep Both returns the indexed copy.
    @MainActor
    func testRecordingWaitsForTheDuplicateAnswer() async throws {
        let folder = try makeSandboxDirectory("RecordingAnswer")
        let url = try AppleConvertedSamples.markedCAF(in: folder)
        let bytes = try Data(contentsOf: url)
        let encoded = RecordingTakeFiles.encodingURL(for: url)
        try await RecordingEncoder.encode(take: url, to: encoded, title: "Minutes")
        let take = RecordedTake(url: url, startedAt: Date(), duration: 3, deviceName: "")
        let library = emptyLibrary()
        keepDeletionsOutOfTheTrash()
        let destination = try XCTUnwrap(folderPath)
        let queue = library.importOperationQueue
        defer { queue.stepObserver = nil }
        let first: Book
        do {
            let timing = SaveTiming(label: "first")
            queue.stepObserver = { step, _ in timing.record(step: step) }
            defer { print(timing.line()) }
            first = try await library.saveRecording(
                take, encodedAudio: encoded, title: "Minutes", toFolder: destination, policy: .delete
            )
            timing.finish("added")
        }
        for answer in [ImportDecisionAnswer.cancel, .keepBoth] {
            let timing = SaveTiming(label: answer == .cancel ? "cancel" : "keepBoth")
            queue.stepObserver = { step, _ in timing.record(step: step) }
            defer { print(timing.line()) }
            var result: Result<Book, Error>?
            var waiting = false
            Task { @MainActor in
                do {
                    let book = try await library.saveRecording(
                        take, encodedAudio: encoded, title: "Copy", toFolder: destination, policy: .deleteAfter(days: 1),
                        waitingForAnswer: {
                            waiting = true
                            timing.finish("asked")
                        }
                    )
                    timing.finish("added")
                    result = .success(book)
                } catch {
                    timing.finish("failed")
                    result = .failure(error)
                }
            }
            let asked = await eventually(timeout: Self.patience) { !library.importDecisions.isEmpty || result != nil }
            XCTAssertTrue(asked)
            let question = try XCTUnwrap(library.importDecisions.current?.duplicate)
            await waitForMainQueueTurnAsync()
            XCTAssertTrue(waiting)
            XCTAssertNil(result)
            XCTAssertEqual(question.existing.id, first.id)
            XCTAssertEqual(try Data(contentsOf: url), bytes)
            library.answerCurrentImportDecision(answer)
            let ended = await eventually(timeout: Self.patience) { result != nil }
            XCTAssertTrue(ended)
            let outcome = try XCTUnwrap(result)
            if answer == .cancel {
                XCTAssertThrowsError(try outcome.get())
                XCTAssertEqual(try Data(contentsOf: url), bytes)
            } else {
                let kept = try outcome.get()
                XCTAssertEqual(kept.id, question.book.id)
                let original = kept.tmbDirectory.appendingPathComponent(BookOrigin.originalTakeFileName)
                XCTAssertEqual(try Data(contentsOf: original), bytes)
            }
        }
    }

    /// A second attempt can change the error while VoiceOver is still
    /// landing. The old error cannot describe the new attempt.
    @MainActor
    func testReturnedEditorDropsAChangedFailureBeforeSpeaking() {
        let library = emptyLibrary()
        let hub = PhoneNewFromTextHub()
        let editor = NewFromTextModel(folderPath: folderPath)
        editor.saveFailure = "Earlier failure."
        let previous = PhoneAnnouncer.schedule
        defer { PhoneAnnouncer.schedule = previous }
        var post: (@MainActor @Sendable () -> Void)?
        PhoneAnnouncer.schedule = { delay, work in
            XCTAssertEqual(delay, VoiceOverAnnouncer.sheetOpeningDelay)
            post = work
        }
        library.textDrafts.reopen(editor, from: nil, in: library)
        library.textDrafts.present(in: hub, of: library)
        XCTAssertNotNil(post)
        editor.saveFailure = "Later failure."
        let words = VoiceOverAnnouncer.collectingAnnouncements { post?() }
        XCTAssertTrue(words.isEmpty)
    }

    /// A file where the folder should be makes publishing fail even
    /// under a privileged test host. The editor says why, once. Retry
    /// without retyping anything.
    @MainActor
    func testBlockedFolderReturnsEditorUntilIndexed() throws {
        let library = emptyLibrary()
        let store = TextDraftStore(folder: try makeSandboxDirectory("BlockedText"))
        let blocker = TextMouthPaths.libraryDir.appendingPathComponent(folderPath)
        try Data([1]).write(to: blocker)
        let hub = PhoneNewFromTextHub()
        let screen = NewFromTextModel(folderPath: folderPath, addsToReadingList: true)
        hub.model = screen
        screen.watch(in: store)
        screen.title = "  Meeting  "
        screen.author = "R. Patel"
        screen.text = "Receipt 2\n\nPaid in full."
        let token = library.textDrafts.ready.sink { _ in library.textDrafts.present(in: hub, of: library) }
        defer { token.cancel() }
        library.isScreenCovered = { true }
        let saidBefore = VoiceOverAnnouncer.recordedAnnouncements.count
        hub.add(screen)
        XCTAssertTrue(hub.screenClosed(in: library))
        waitForQueuedImports(in: library)
        store.drain()
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.file(screen.draftID).path))
        XCTAssertTrue(library.library.books.isEmpty)
        XCTAssertNil(hub.model)
        XCTAssertFalse(library.canReturnToText)
        library.isScreenCovered = { false }
        XCTAssertTrue(eventually(within: Self.patience) { hub.model != nil })
        let returned = try XCTUnwrap(hub.model)
        XCTAssertTrue(returned === screen)
        let reason = try XCTUnwrap(returned.saveFailure)
        XCTAssertFalse(reason.isEmpty)
        let said = { VoiceOverAnnouncer.recordedAnnouncements.dropFirst(saidBefore).map(\.message) }
        XCTAssertFalse(said().contains(reason), "The reason was said before VoiceOver could have landed in the editor")
        XCTAssertTrue(eventually(within: Self.patience) { said().contains(reason) }, "Nobody was told why the editor is back")
        XCTAssertEqual(said(), [reason], "The editor's reason is all the library's listener needs")
        XCTAssertEqual(returned.title, "  Meeting  ")
        XCTAssertEqual(returned.author, "R. Patel")
        XCTAssertEqual(returned.text, "Receipt 2\n\nPaid in full.")
        XCTAssertEqual(returned.folderPath, folderPath)
        XCTAssertTrue(returned.addsToReadingList)

        try FileManager.default.removeItem(at: blocker)
        hub.add(returned)
        XCTAssertTrue(hub.screenClosed(in: library))
        waitForQueuedImports(in: library)
        store.drain()
        let book = try XCTUnwrap(library.library.books.first)
        let index = try LibraryPersistenceService.decodeIndex(from: Data(contentsOf: TextMouthPaths.libraryIndexFile))
        XCTAssertEqual(index.books.first?.id, book.id)
        XCTAssertEqual(try writtenText(of: book), returned.text)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.file(screen.draftID).path))
    }

    /// A listener in another window of the Mac's, such as a reader's, sees no
    /// editor come back. They hear that the book failed, as for every import,
    /// and then why.
    @MainActor
    func testAListenerInAnotherWindowHearsThatTheBookFailedAndWhy() throws {
        let library = emptyLibrary()
        library.listenerPlace = { .elsewhere }
        try Data([1]).write(to: TextMouthPaths.libraryDir.appendingPathComponent(folderPath))
        let hub = PhoneNewFromTextHub()
        let screen = NewFromTextModel(folderPath: folderPath)
        screen.title = "Meeting"
        screen.text = "Paid in full."
        hub.model = screen
        let token = library.textDrafts.ready.sink { _ in library.textDrafts.present(in: hub, of: library) }
        defer { token.cancel() }
        let saidBefore = VoiceOverAnnouncer.recordedAnnouncements.count
        let said = { VoiceOverAnnouncer.recordedAnnouncements.dropFirst(saidBefore).map(\.message) }

        hub.add(screen)
        XCTAssertTrue(hub.screenClosed(in: library))
        waitForQueuedImports(in: library)

        XCTAssertTrue(eventually(within: Self.patience) { said().count == 2 }, "Said \(said())")
        let reason = try XCTUnwrap(screen.saveFailure)
        XCTAssertEqual(said(), ["Could not import “Meeting”.", reason])
        XCTAssertFalse(library.showError, "The alert says what the editor says")
    }

    /// A published package is insufficient when library.json could not
    /// be written. Leave the snapshot, and allow the editor to return
    /// even if the drive then disconnects.
    @MainActor
    func testRefusedIndexKeepsTheDraftAndReturnsTheEditor() throws {
        let sandbox = try XCTUnwrap(sandbox)
        let library = emptyLibrary()
        let store = TextDraftStore(folder: try makeSandboxDirectory("TextIndex"))
        let hub = PhoneNewFromTextHub()
        let screen = NewFromTextModel(folderPath: folderPath)
        screen.watch(in: store)
        screen.text = "Minutes"
        hub.model = screen
        let damaged = try sandbox.stage(.truncated, at: sandbox.indexURL)
        _ = LibraryPersistenceService.load()
        XCTAssertTrue(LibraryPersistenceService.areIndexWritesSuspended)
        hub.add(screen)
        XCTAssertTrue(hub.screenClosed(in: library))
        waitForQueuedImports(in: library)
        store.drain()
        XCTAssertEqual(try Data(contentsOf: sandbox.indexURL), damaged)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.file(screen.draftID).path))
        XCTAssertEqual(
            screen.saveFailure,
            "The library index could not be read. This is a temporary library, and library changes are not being saved."
        )
        XCTAssertTrue(library.library.books.isEmpty)
        XCTAssertEqual(try packagesInFolder(), [], "The book nobody has was left in the library's folder")
        library.noteDataDirectoryUnavailable(.folderMissing(folder: "Absent"))
        XCTAssertTrue(library.canReturnToText)
        library.textDrafts.present(in: hub, of: library)
        XCTAssertTrue(hub.model === screen)
    }

    /// A book the index can't take, as on a full disk, is taken back whole
    /// and the editor says why. Adding it again once the index can be written
    /// makes the one book: until then its row stayed in the library, and the
    /// second try asked whether to replace the first with itself.
    @MainActor
    func testABookTheIndexCannotTakeLeavesNothingToAskAboutNextTime() throws {
        let library = emptyLibrary()
        let hub = PhoneNewFromTextHub()
        let screen = NewFromTextModel(folderPath: folderPath)
        screen.title = "Meeting"
        screen.text = "Paid in full."
        hub.model = screen
        // A folder that is not empty fails every write of the index.
        let index = TextMouthPaths.libraryIndexFile
        try? FileManager.default.removeItem(at: index)
        try FileManager.default.createDirectory(at: index.appendingPathComponent("In the way"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: index) }

        hub.add(screen)
        XCTAssertTrue(hub.screenClosed(in: library))
        waitForQueuedImports(in: library)

        let reason = try XCTUnwrap(screen.saveFailure)
        XCTAssertTrue(reason.hasPrefix("Library changes could not be saved: "), reason)
        XCTAssertTrue(library.library.books.isEmpty)
        XCTAssertEqual(try packagesInFolder(), [])

        try FileManager.default.removeItem(at: index)
        library.textDrafts.present(in: hub, of: library)
        XCTAssertTrue(hub.model === screen)
        hub.add(screen)
        XCTAssertTrue(hub.screenClosed(in: library))
        waitForQueuedImports(in: library)

        XCTAssertTrue(library.importDecisions.isEmpty, "The second try was taken for a duplicate")
        XCTAssertEqual(library.library.books.map(\.title), ["Meeting"])
        XCTAssertEqual(try packagesInFolder(), library.library.books.map(\.tmbDirectoryName))
    }

    /// Cancel Import cannot withdraw the typed book's question, and the draft
    /// stays until its answer. Cancel there does what its hint says,
    /// "Discards the new copy. The library stays as it was.": the library
    /// holds the same text, so the draft goes, and no editor comes back to
    /// say that the import was cancelled. Keep Both makes the second book.
    @MainActor
    func testADuplicatesDraftStaysUntilItsAnswer() throws {
        keepDeletionsOutOfTheTrash()
        let library = emptyLibrary()
        let store = TextDraftStore(folder: try makeSandboxDirectory("DuplicateText"))
        let hub = PhoneNewFromTextHub()
        let token = library.textDrafts.ready.sink { _ in library.textDrafts.present(in: hub, of: library) }
        defer { token.cancel() }
        let text = "A typed duplicate."
        try addBook(title: "Earlier", text: text, to: library)
        waitForQueuedImports(in: library)
        for (answer, books) in [(ImportDecisionAnswer.cancel, 1), (.keepBoth, 2)] {
            let screen = NewFromTextModel(folderPath: folderPath)
            screen.watch(in: store)
            screen.text = text
            hub.model = screen
            hub.add(screen)
            XCTAssertTrue(hub.screenClosed(in: library))
            waitForQueuedImports(in: library)
            let question = try XCTUnwrap(library.importDecisions.current)
            library.cancelImports()
            XCTAssertEqual(library.importDecisions.current?.id, question.id)
            store.drain()
            XCTAssertTrue(FileManager.default.fileExists(atPath: store.file(screen.draftID).path))

            XCTAssertEqual(library.answerCurrentImportDecision(answer), .success(nil))

            store.drain()
            XCTAssertFalse(FileManager.default.fileExists(atPath: store.file(screen.draftID).path), "\(answer) kept the draft")
            XCTAssertEqual(library.library.books.count, books)
            // An editor would be back within a second or so.
            XCTAssertFalse(eventually(within: 1.5) { hub.model != nil }, "\(answer) brought the editor back")
        }
    }

    // MARK: - The Book

    /// The book has the title, the author, and the text typed, is a text
    /// book in the folder the Library showed, and nothing is refused.
    @MainActor
    func testTheBookHasTheTitleAuthorAndTextTyped() throws {
        let library = emptyLibrary()
        let text = "Tide table, week two\n\nLow water came forty minutes late — twice.\nNaïve readings were struck out."

        try addBook(title: "Tide Table: Week 2", author: "Odalys Prewitt", text: text, to: library)

        XCTAssertTrue(eventually(within: Self.patience) { library.library.books.count == 1 }, "The book was never added")
        let book = try XCTUnwrap(library.library.books.first)
        XCTAssertEqual(book.title, "Tide Table: Week 2")
        XCTAssertEqual(book.author, "Odalys Prewitt")
        XCTAssertEqual(book.format, .txt)
        XCTAssertEqual(book.folderPath, folderPath)
        XCTAssertEqual(try writtenText(of: book), text)
        XCTAssertEqual(URL(fileURLWithPath: book.filePath).lastPathComponent, "Tide Table- Week 2.txt")
        XCTAssertFalse(library.showError)
        XCTAssertTrue(library.importDecisions.isEmpty)
    }

    /// The Mac's path, given the same three fields, makes the same book:
    /// the phone adds nothing to it and takes nothing away.
    @MainActor
    func testTheMacsPathMakesTheSameBook() throws {
        let phone = emptyLibrary()
        let mac = emptyLibrary()
        let text = "A note typed once on each."

        try addBook(title: "Twin Note", author: "Odalys Prewitt", text: text, to: phone)
        XCTAssertTrue(eventually(within: Self.patience) { phone.library.books.count == 1 }, "The phone's book was never added")
        mac.createBookFromText(title: "Twin Note", author: "Odalys Prewitt", text: text, toFolder: folderPath)
        XCTAssertTrue(eventually(within: Self.patience) { mac.library.books.count == 1 }, "The Mac's book was never added")

        let fromPhone = try XCTUnwrap(phone.library.books.first)
        let fromMac = try XCTUnwrap(mac.library.books.first)
        XCTAssertEqual(fromPhone.title, fromMac.title)
        XCTAssertEqual(fromPhone.author, fromMac.author)
        XCTAssertEqual(fromPhone.format, fromMac.format)
        XCTAssertEqual(fromPhone.md5Hash, fromMac.md5Hash)
        XCTAssertEqual(fromPhone.folderPath, fromMac.folderPath)
        XCTAssertEqual(try writtenText(of: fromPhone), try writtenText(of: fromMac))
    }

    /// A title of blanks is the Mac's "Untitled", and an author left as the
    /// screen had it is the Mac's "Unknown".
    @MainActor
    func testABlankTitleAndAnUntouchedAuthorTakeTheMacsNames() throws {
        let library = emptyLibrary()

        try addBook(title: "   ", text: "A note with no name.", to: library)

        XCTAssertTrue(eventually(within: Self.patience) { library.library.books.count == 1 }, "The book was never added")
        let book = try XCTUnwrap(library.library.books.first)
        XCTAssertEqual(book.title, "Untitled")
        XCTAssertEqual(book.author, "Unknown")
        XCTAssertEqual(URL(fileURLWithPath: book.filePath).lastPathComponent, "Untitled.txt")
    }

    /// Text the library already holds is not added a second time unasked:
    /// the Mac's duplicate question is asked about the first book, under
    /// whatever title the second was typed with.
    @MainActor
    func testTextTheLibraryHoldsAsksTheMacsDuplicateQuestion() throws {
        let library = emptyLibrary()
        let text = "The same words, typed twice."

        try addBook(title: "First Copy", text: text, to: library)
        XCTAssertTrue(eventually(within: Self.patience) { library.library.books.count == 1 }, "The first book was never added")
        let first = try XCTUnwrap(library.library.books.first)
        try addBook(title: "Second Copy", text: text, to: library)

        XCTAssertTrue(eventually(within: Self.patience) { !library.importDecisions.isEmpty }, "No question was asked")
        let question = try XCTUnwrap(library.importDecisions.current?.duplicate)
        XCTAssertEqual(question.existing.id, first.id)
        XCTAssertEqual(question.book.title, "Second Copy")
        XCTAssertEqual(library.library.books.count, 1, "The second copy was added before its question was answered")
    }
}
