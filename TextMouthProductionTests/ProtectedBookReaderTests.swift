#if os(macOS)
import Combine
import PDFKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// A reader of a password-protected book (FR41): it asks for the password in
/// place of the book, says aloud when one is wrong and keeps the person at
/// the field, opens with a remembered password without asking, reads the
/// book from memory, writes nothing, and lets go of the plain book when it
/// closes. The PDF is locked by PDFKit in this test's own folder, and the
/// credential store is the in-memory one, so no test touches the Keychain.
@MainActor
final class ProtectedBookReaderTests: XCTestCase {

    /// The folder holding the book, and only the book.
    private var folder = FileManager.default.temporaryDirectory
    /// The locked PDF's book row.
    private var book = Book(title: "", format: .pdf, filePath: "/Users/reader/none.pdf", md5Hash: "none")
    /// What was in the folder when the book was made.
    private var listingAtStart: [String] = []
    /// The store this test uses, in memory.
    private let store = InMemoryCredentialStore()
    /// Puts the default store back.
    private var restoreStore: (() -> Void)?
    /// The announcements made before the test, so only its own are read.
    private var announcementsBefore = 0

    /// Makes the book and puts the in-memory store in use; each test begins
    /// with it (a main-actor setUp is not available to a main-actor class).
    /// - Parameter hasPackage: Whether the book has a package in the test's
    ///   library, for its records: only then may its file be rewritten.
    private func prepare(hasPackage: Bool = false, initiallyLocked: Bool = true) throws {
        restoreStore = CredentialStores.use(store)
        addTeardownBlock { @MainActor [weak self] in self?.restoreStore?() }
        folder = try makeSandboxDirectory("ProtectedBookReaderTests")
        let open = try PDFFixtures.makePDF(for: self) { context, _ in
            PDFFixtures.drawText("The sluice gate opens at dawn.", size: 14, at: CGPoint(x: 72, y: 700), in: context)
        }
        let url = folder.appendingPathComponent("Sluice Notes.pdf")
        let document = try XCTUnwrap(PDFDocument(url: open))
        if initiallyLocked {
            XCTAssertTrue(document.write(to: url, withOptions: [.userPasswordOption: "secret", .ownerPasswordOption: "owner"]))
        } else {
            try FileManager.default.copyItem(at: open, to: url)
        }
        let package = hasPackage ? "Sluice Notes-\(UUID().uuidString).tmb" : ""
        book = Book(title: "Sluice Notes", format: .pdf, filePath: url.path, md5Hash: "hash-\(UUID().uuidString)", tmbDirectoryName: package)
        if hasPackage {
            try TextMouthPaths.ensureDirectoryStructure()
            let directory = book.tmbDirectory
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
            // Removal must be authorized by a real package. Keep these
            // memory-only tests independent of the optional text copy.
            folder = directory
            let file = directory.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.copyItem(at: url, to: file)
            book.filePath = file.path
            try book.makeBookInfo().save(to: directory)
            let preferences = TextMouthRuntime.current.preferences
            let before = preferences.object(forKey: SealedText.preference.key)
            SealedText.preference.write(false, to: preferences)
            addTeardownBlock { @MainActor in preferences.set(before, forKey: SealedText.preference.key) }
        }
        listingAtStart = try listing()
        announcementsBefore = VoiceOverAnnouncer.recordedAnnouncements.count
    }

    /// The names in the folder.
    private func listing() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    /// A library that holds `book`, with busy marks of its own. The launch's work is left out: on a slower Mac it adopts the
    /// book's package once more while a test changes the password.
    private func makeLibrary() -> LibraryViewModel {
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        library.textRereads = TextRereads()
        return library
    }

    /// A reader of `book`, in `library` or one of its own, closed when the test ends.
    private func makeReader(in library: LibraryViewModel? = nil) -> ReaderViewModel {
        let library = library ?? makeLibrary()
        let reader = ReaderViewModel(
            book: book,
            libraryViewModel: library,
            settingsViewModel: SettingsViewModel(notificationCenter: NotificationCenter(), initializeServices: false)
        )
        addTeardownBlock { @MainActor in reader.close() }
        return reader
    }

    /// Waits until `condition` holds of `reader`, checked at each change it publishes.
    private func wait(for reader: ReaderViewModel, _ description: String, until condition: @escaping (ReaderViewModel) -> Bool) {
        if condition(reader) { return }
        let reached = expectation(description: description)
        reached.assertForOverFulfill = false
        let watch = reader.objectWillChange.sink { _ in
            // The change is published before it is made: look on the next turn.
            DispatchQueue.main.async { if condition(reader) { reached.fulfill() } }
        }
        wait(for: [reached], timeout: 30)
        watch.cancel()
    }

    /// A reader that unlocked `book` with a password remembered on this
    /// device, with no panel, and shows it.
    private func openWithRememberedPassword(in library: LibraryViewModel? = nil) -> ReaderViewModel {
        XCTAssertTrue(store.remember(Secret("secret"), forBook: book.md5Hash))
        let reader = makeReader(in: library)
        wait(for: reader, "the book") { $0.content != nil }
        return reader
    }

    /// Waits until VoiceOver has been given `message` in this test.
    private func assertSaid(_ message: String, file: StaticString = #filePath, line: UInt = #line) {
        /// What was said since the test began.
        @MainActor func spoken() -> [String] {
            VoiceOverAnnouncer.recordedAnnouncements.dropFirst(announcementsBefore).map(\.message)
        }
        XCTAssertTrue(waitUntil(timeout: 10) { spoken().contains(message) }, "\(spoken())", file: file, line: line)
    }

    // MARK: - The Prompt

    /// Both editors keep a refused draft open. Neither the toggle nor a
    /// phone confirmation may announce that the existing note was removed.
    func testChangingAPasswordRefusesNoteEditsWithoutReportingSuccess() throws {
        try prepare(hasPackage: true, initiallyLocked: false)
        let mark = Bookmark(number: 1, chapterIndex: 0, characterOffset: 0, label: "Keep this")
        book.bookmarks = [mark]
        let library = makeLibrary()
        let reader = makeReader(in: library)
        reader.bookmarks = [mark]
        library.textRereads.begin(book.id, for: .passwordChange)
        defer { library.textRereads.end(book.id) }
        let question = PhoneBookmarkRemoval(bookID: book.id, bookmark: mark)
        let said = VoiceOverAnnouncer.collectingAnnouncements {
            XCTAssertNil(BookmarkPanelView.add(note: "New note", at: reader.cursorPlace, to: reader))
            XCTAssertNil(BookmarkPanelView.saveNote("Edited", for: mark, in: reader))
            XCTAssertNil(reader.addBookmark(at: PhoneBookmarkPlace(readingIn: reader), note: "From phone"))
            reader.toggleBookmarkAtCurrentPosition()
            XCTAssertEqual(question.remove(from: reader), ProtectionWording.changing)
        }
        // Only the four direct commands speak now. The fifth returns
        // the same answer to deliver after the confirmation closes.
        XCTAssertEqual(said.map(\.message), Array(repeating: ProtectionWording.changing, count: 4))
        XCTAssertEqual(reader.bookmarks, [mark])
        XCTAssertEqual(library.bookByID(book.id)?.bookmarks, [mark])
    }

    /// A native PDF can already have notes made by an older TextMouth.
    /// The key is available on first unlock even with text copies off.
    func testAnOldNoteAndAnEditRemainReadableOnlyWhileOpen() throws {
        try prepare(hasPackage: true)
        let initial = "Mind the trip lever"
        book.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 3, label: initial)]
        try book.makeBookInfo().save(to: book.tmbDirectory)
        let library = makeLibrary()
        let reader = openWithRememberedPassword(in: library)
        let old = try XCTUnwrap(reader.bookmarks.first)
        XCTAssertEqual(old.label, initial)
        XCTAssertTrue(try XCTUnwrap(library.bookByID(book.id)?.bookmarks.first).hasSealedWords)
        let replacement = "Mind the release lever"
        reader.updateBookmarkLabel(old, label: replacement)
        XCTAssertEqual(reader.bookmarks.first?.label, replacement)
        LibraryPersistenceService.writePendingBookInfoNow(bookID: book.id)
        let info = try BookInfo.load(from: book.tmbDirectory)
        XCTAssertTrue(try XCTUnwrap(info.bookmarks.first).hasSealedWords)
        reader.close()
        XCTAssertEqual(library.bookmarksForBook(book.id).first?.label, "")
        let another = openWithRememberedPassword(in: library)
        XCTAssertEqual(another.bookmarks.first?.label, replacement)
    }

    /// A Reading List handoff goes through the same password panel as
    /// opening the book itself, without starting playback or reading text.
    func testReadingListCannotReadThroughThePassword() throws {
        try prepare()
        let library = makeLibrary()
        _ = library.addToReadingList([book.id])
        let requests = ReadingListOpenRequests()
        requests.request(for: book.id)
        let reader = ReaderViewModel(
            book: book, libraryViewModel: library,
            settingsViewModel: SettingsViewModel(notificationCenter: NotificationCenter(), initializeServices: false),
            readingListRequests: requests
        )
        defer { reader.close() }
        wait(for: reader, "the password on a reading list book") { $0.unlockPrompt != nil }
        XCTAssertTrue(reader.isOpenedFromReadingList)
        XCTAssertNil(reader.content)
        XCTAssertFalse(reader.speechService.isSpeaking)
    }

    /// A locked book shows the password panel, not the book, and reads nothing.
    func testALockedBookAsksForItsPassword() {
        XCTAssertNoThrow(try prepare())
        let reader = makeReader()
        wait(for: reader, "the prompt") { $0.unlockPrompt != nil }
        XCTAssertNil(reader.content)
        XCTAssertNil(reader.loadErrorMessage, "a locked book is asked about, not failed")
        XCTAssertTrue(reader.isYetToLoad, "a press of Play would not wait for the password")
        XCTAssertFalse(UnlockedSources.isUnlocked(book.bookFileURL))
    }

    /// A sleep timer set over the password panel asks that the book play once it is unlocked and has loaded, as its
    /// button says (B148).
    func testATimerSetOverThePasswordPanelAsksForThePlay() {
        preserveSleepTimers()
        XCTAssertNoThrow(try prepare())
        let reader = makeReader()
        wait(for: reader, "the prompt") { $0.unlockPrompt != nil }

        reader.startSleepTimer(duration: .minutes(15), startPlaybackIfNeeded: true)

        XCTAssertTrue(reader.autoplayRequests.hasRequest(for: book.id), "the book would not play once unlocked")
        reader.cancelSleepTimer()
        XCTAssertFalse(reader.autoplayRequests.hasRequest(for: book.id), "a request was left")
    }

    /// A wrong password is said aloud and shown, the field is asked to take focus again, and the book stays locked.
    func testAWrongPasswordIsSaidAndKeepsTheField() {
        XCTAssertNoThrow(try prepare())
        let reader = makeReader()
        wait(for: reader, "the prompt") { $0.unlockPrompt != nil }
        reader.submitUnlock(UnlockChoice(password: Secret("nope"), remember: true, removePassword: false))
        wait(for: reader, "the refusal") { $0.unlockPrompt?.failure != nil }
        XCTAssertEqual(reader.unlockPrompt?.failure, ProtectionWording.wrongPassword)
        XCTAssertEqual(reader.unlockPrompt?.wrongAttempts, 1)
        XCTAssertEqual(reader.unlockPrompt?.isWorking, false, "the field can be tried again")
        XCTAssertNil(reader.content)
        XCTAssertNil(store.password(forBook: book.md5Hash), "a wrong password is never remembered")
        let spoken = VoiceOverAnnouncer.recordedAnnouncements.dropFirst(announcementsBefore).map(\.message)
        XCTAssertTrue(spoken.contains(ProtectionWording.wrongPassword), "\(spoken)")
    }

    /// Ask the field editor, so clearing the field cannot pass for
    /// selecting the previous attempt for replacement.
    func testWrongPasswordSelectsWhatWasTyped() throws {
        try TestMachine.skipUnlessGitHubRunner("The password field needs a key window")
        struct Retry: View {
            @State private var prompt = UnlockPromptState()

            /// Deliver the same change the reader sends on refusal.
            var body: some View {
                UnlockBookPanel(title: "Sluice Notes", state: prompt, onUnlock: { _ in
                    prompt.failure = ProtectionWording.wrongPassword
                    prompt.wrongAttempts += 1
                }, onCancel: {})
            }
        }
        try withHostedView(Retry(), until: { !self.editableTextFields(in: $0).isEmpty }) { hosting in
            let window = try XCTUnwrap(hosting.window)
            window.makeKeyAndOrderFront(nil)
            let field = try XCTUnwrap(editableTextFields(in: hosting).first)
            let attempt = "rigolé"
            try typeReplacingText(attempt, in: field, of: hosting)
            XCTAssertTrue(pressKeyEquivalent(.return, in: hosting))
            let whole = NSRange(location: 0, length: attempt.utf16.count)
            XCTAssertTrue(waitUntil(timeout: 5) { field.currentEditor()?.selectedRange == whole })
        }
    }

    /// Route the actual Book command into the reader's sheet. Escape
    /// before typing must close it without changing the file or its key.
    func testProtectCommandShowsTheWarningAndEscapeLeavesTheBookAlone() throws {
        try TestMachine.skipUnlessGitHubRunner("The password sheet opens on screen")
        try prepare(hasPackage: true, initiallyLocked: false)
        let reader = makeReader()
        wait(for: reader, "a plain book") { $0.content != nil }
        let source = book.bookFileURL
        let before = try Data(contentsOf: source)
        let commands = Text("The book")
            .modifier(ReaderBookCommandsSupport(viewModel: reader, exportModel: .constant(nil), transcription: TranscriptionPresenter()))
        try withHostedView(commands, until: { _ in true }) { hosting in
            let window = try XCTUnwrap(hosting.window)
            reader.hostWindow = window
            window.orderFrontRegardless()
            NotificationCenter.default.post(name: .setBookPassword, object: nil, userInfo: ["sourceWindow": window])
            XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet?.contentView != nil }, "No password sheet")
            let sheet = try XCTUnwrap(window.attachedSheet?.contentView)
            XCTAssertTrue(waitUntil(timeout: 10) { !self.accessibilityElements(identified: "protect.new", in: sheet).isEmpty })
            let controls = clientElements(in: sheet)
            let ids = controls.map { $0.accessibilityIdentifier() }
            self.assertSaid("TextMouth cannot recover a forgotten password.")
            XCTAssertLessThan(try XCTUnwrap(ids.firstIndex(of: "protect.warning")), try XCTUnwrap(ids.firstIndex(of: "protect.new")))
            for name in ["protect.repeat", "protect.show", "protect.remember", "protect.cancel", "protect.save"] {
                XCTAssertTrue(ids.contains(name), name)
            }
            XCTAssertFalse(ids.contains("protect.current"))
            XCTAssertTrue(pressKeyEquivalent(.escape, in: sheet))
            XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet == nil }, "Escape left the sheet open")
        }
        XCTAssertEqual(try Data(contentsOf: source), before)
        XCTAssertFalse(book.isPasswordProtected)
        XCTAssertNil(store.password(forBook: book.md5Hash))
    }

    /// A password supplied in the library belongs to that command. An
    /// unanswered prompt must not inherit its key or reveal the notes.
    func testChangingInTheLibraryLeavesAWaitingReaderLocked() async throws {
        try prepare(hasPackage: true, initiallyLocked: false)
        book.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 0, label: "Gauge setting")]
        try book.makeBookInfo().save(to: book.tmbDirectory)
        let library = makeLibrary()
        let first = Secret("pressure dial")
        let result = await library.setPassword(of: book.id, changing: false, current: nil, password: first, remember: false)
        guard result.succeeded else { return XCTFail(result.message ?? "Protection failed") }
        book = try XCTUnwrap(library.bookByID(book.id))
        let reader = makeReader(in: library)
        let waiting = await eventually(timeout: 30) { reader.unlockPrompt != nil }
        guard waiting else { return XCTFail("The reader never asked for the password") }
        let second = Secret("regulator")
        let changed = await library.setPassword(of: book.id, changing: true, current: first, password: second, remember: false)
        XCTAssertTrue(changed.succeeded, changed.message ?? "")
        XCTAssertNotNil(reader.unlockPrompt)
        XCTAssertNil(reader.content)
        XCTAssertEqual(reader.bookmarks.first?.label, "")
        XCTAssertFalse(reader.canRemovePassword)
        XCTAssertTrue(reader.book.isLocked)
        reader.submitUnlock(UnlockChoice(password: second, remember: false, removePassword: false))
        let ready = await eventually(timeout: 30) { reader.content != nil }
        XCTAssertTrue(ready)
        XCTAssertEqual(reader.bookmarks.first?.label, "Gauge setting")
    }

    /// While the panel shows, Return is Unlock's and Escape is Cancel's wherever the keyboard is, whatever shortcut has
    /// them elsewhere (B143).
    func testThePasswordPanelKeepsReturnAndEscapeForItsButtons() throws {
        try prepare()
        let reader = makeReader()
        wait(for: reader, "the prompt") { $0.unlockPrompt != nil }
        let hosted = hostOffscreen(
            ReaderView(viewModel: reader)
                .environmentObject(SoundEffectService(player: SilentSoundEffectPlayer()))
                .environmentObject(reader.settingsViewModel)
        )
        defer { takeDown(hosted.window) }
        XCTAssertTrue(waitUntil(timeout: 5) {
            hosted.hostingView.layoutSubtreeIfNeeded()
            return !self.descendants(of: hosted.hostingView, as: KeptWindowKeysView.self).isEmpty
        }, "the reader never drew its password panel")
        try assertWindow(of: hosted.hostingView, keeps: KeyBinding.buttonKeys)
    }

    // MARK: - Unlocking

    /// The right password loads the book from memory, remembers the password, and writes nothing.
    func testTheRightPasswordOpensTheBookAndWritesNothing() throws {
        try prepare()
        let reader = makeReader()
        wait(for: reader, "the prompt") { $0.unlockPrompt != nil }
        reader.submitUnlock(UnlockChoice(password: Secret("secret"), remember: true, removePassword: false))
        wait(for: reader, "the book") { $0.content != nil }
        XCTAssertNil(reader.unlockPrompt)
        XCTAssertFalse(reader.isYetToLoad, "a press of Play would wait for a book already here")
        let text = reader.content?.chapters.map(\.text).joined() ?? ""
        XCTAssertTrue(text.contains("sluice gate"), text)
        XCTAssertEqual(store.password(forBook: book.md5Hash), Secret("secret"))
        XCTAssertEqual(try listing(), listingAtStart, "nothing was written beside the book")
        let spoken = VoiceOverAnnouncer.recordedAnnouncements.dropFirst(announcementsBefore).map(\.message)
        XCTAssertTrue(spoken.contains(ProtectionWording.unlocked), "\(spoken)")
    }

    /// The reader's ordinary cache version is empty for a protected
    /// book. It must still use the reading sealed by the current parser.
    func testReaderUsesTheCurrentSealedReadingWithoutMarkdown() throws {
        try prepare(hasPackage: true)
        SealedText.preference.write(true, to: TextMouthRuntime.current.preferences)
        let source = book.bookFileURL
        try UnlockedSources.unlock(fileAt: source, format: .pdf, password: Secret("secret"))
        do {
            defer { UnlockedSources.release(source) }
            let chapter = Chapter(title: "Paddle", text: "The lift rod is on the left.")
            _ = SealedText.load(book, regenerate: false) {
                DocumentContent(title: book.title, author: book.author, chapters: [chapter])
            }
        }
        let url = folder.appendingPathComponent(SealedText.name)
        let sealed = try Data(contentsOf: url)
        XCTAssertNil(book.cacheFormatVersion)
        let reader = openWithRememberedPassword()
        XCTAssertTrue(reader.content?.chapters.first?.text.contains("lift rod") == true)
        XCTAssertEqual(try Data(contentsOf: url), sealed)
        XCTAssertFalse(MarkdownCacheService.cacheExists(for: book))
    }

    /// Both open windows follow a password set in the Library. Closing
    /// one cannot release the other's hold or start a second unlock.
    func testProtectingAnOpenBookKeepsBothReadersUnlocked() async throws {
        try prepare(hasPackage: true, initiallyLocked: false)
        let library = makeLibrary()
        let first = makeReader(in: library)
        let firstLoaded = await eventually(timeout: 30) { first.content != nil }
        guard firstLoaded else { return XCTFail("The first reader did not open") }
        let second = makeReader(in: library)
        let secondLoaded = await eventually(timeout: 30) { second.content != nil }
        guard secondLoaded else { return XCTFail("The second reader did not open") }
        LibraryPersistenceService.flushPendingSave()
        let result = await library.setPassword(
            of: book.id, changing: false, current: nil, password: Secret("pressure dial"), remember: false
        )
        XCTAssertTrue(result.succeeded, result.message ?? "")
        let current = try XCTUnwrap(library.bookByID(book.id))
        for reader in [first, second] {
            XCTAssertTrue(reader.canRemovePassword)
            XCTAssertEqual(reader.book.md5Hash, current.md5Hash)
            XCTAssertNil(reader.unlockPrompt)
            XCTAssertNotNil(reader.content)
        }
        first.close()
        XCTAssertFalse(current.isLocked)
        second.close()
        XCTAssertTrue(current.isLocked)
    }

    /// With Remember off, the password is not kept.
    func testRememberOffKeepsNothing() {
        XCTAssertNoThrow(try prepare())
        let reader = makeReader()
        wait(for: reader, "the prompt") { $0.unlockPrompt != nil }
        reader.submitUnlock(UnlockChoice(password: Secret("secret"), remember: false, removePassword: false))
        wait(for: reader, "the book") { $0.content != nil }
        XCTAssertNil(store.password(forBook: book.md5Hash))
        XCTAssertTrue(store.rememberedPasswords().isEmpty)
    }

    /// A remembered password opens the book at once, with no prompt, and another book's remembered password serves too.
    func testARememberedPasswordOpensWithoutAsking() {
        XCTAssertNoThrow(try prepare())
        store.remember(Secret("other"), forBook: "another-book")
        store.remember(Secret("secret"), forBook: "a-third-book")
        let reader = makeReader()
        wait(for: reader, "the book") { $0.content != nil }
        XCTAssertNil(reader.unlockPrompt)
    }

    /// Closing the last reader locks the book again, and the reader itself drops its hold once.
    func testClosingTheReaderLocksTheBookAgain() {
        XCTAssertNoThrow(try prepare())
        let reader = makeReader()
        wait(for: reader, "the prompt") { $0.unlockPrompt != nil }
        reader.submitUnlock(UnlockChoice(password: Secret("secret"), remember: false, removePassword: false))
        wait(for: reader, "the book") { $0.content != nil }
        XCTAssertTrue(UnlockedSources.isUnlocked(book.bookFileURL))
        reader.close()
        XCTAssertFalse(UnlockedSources.isUnlocked(book.bookFileURL))
        XCTAssertTrue(book.isLocked)
    }

    /// A password that opens the book after its reader has gone, the window closed meanwhile, leaves it locked.
    func testAPasswordTriedAsTheReaderGoesLeavesTheBookLocked() throws {
        try prepare()
        let password = Secret("secret")
        try UnlockedSources.unlock(fileAt: book.bookFileURL, format: .pdf, password: password)
        XCTAssertTrue(UnlockedSources.isUnlocked(book.bookFileURL))
        let choice = UnlockChoice(password: password, remember: true, removePassword: true)
        ReaderViewModel.unlockEnded(.failure(.wrongPassword), choice: choice, book: book, for: nil)
        XCTAssertTrue(UnlockedSources.isUnlocked(book.bookFileURL), "a wrong one lets go of another window's hold")
        ReaderViewModel.unlockEnded(.success(()), choice: choice, book: book, for: nil)
        XCTAssertFalse(UnlockedSources.isUnlocked(book.bookFileURL))
    }

    // MARK: - Removing the Password

    /// Remove the password rewrites the book's own file, in place, with no second copy,
    /// and the book is an ordinary book afterwards that opens without a password.
    func testRemovingThePasswordRewritesTheFileInPlace() throws {
        try prepare(hasPackage: true)
        let reader = makeReader()
        wait(for: reader, "the prompt") { $0.unlockPrompt != nil }
        reader.submitUnlock(UnlockChoice(password: Secret("secret"), remember: true, removePassword: true))
        wait(for: reader, "the book") { $0.content != nil }
        // An ordinary PDF may already have its reading cache after it
        // loads. The package must contain no other unprotected copy.
        let caches = [PackageFileNames.contentMarkdownFileName, PackageFileNames.contentIndexFileName]
        XCTAssertEqual(try listing().filter { !caches.contains($0) }, listingAtStart)
        XCTAssertNil(ProtectionDetector.scheme(ofFileAt: book.bookFileURL, format: .pdf))
        XCTAssertFalse(book.isPasswordProtected)
        CredentialStores.waitForWrites()
        XCTAssertNil(store.password(forBook: book.md5Hash), "a book with no password has none to remember")
        // The book is a new file now: known by its new checksum, with its metadata to be read afresh.
        XCTAssertNotEqual(reader.book.md5Hash, book.md5Hash)
        XCTAssertEqual(reader.book.md5Hash, try FileImportService.importHash(of: book.bookFileURL))
        XCTAssertNil(reader.book.metadataReaderVersion)
        assertSaid(ProtectionWording.removed)
        let document = try XCTUnwrap(PDFDocument(url: book.bookFileURL))
        XCTAssertFalse(document.isLocked)
        XCTAssertTrue(document.string?.contains("sluice gate") == true)
    }

    /// The command for a book that opened with its remembered password, which
    /// shows no panel (FU09): the file is rewritten as the panel's choice
    /// rewrites it, the book on screen stays, and the command is then gone.
    func testTheCommandRemovesThePasswordOfAnOpenBook() throws {
        try prepare(hasPackage: true)
        let reader = openWithRememberedPassword()
        // Releasing the iPhone's background hold can suspend the app. At
        // that instant the library must already describe the plain file.
        let library = reader.libraryViewModel
        let id = book.id
        var checksumAtRelease: String?
        library.textRereads.beginHold = { [weak library] _ in
            { checksumAtRelease = library?.bookByID(id)?.md5Hash }
        }
        XCTAssertTrue(reader.canRemovePassword)
        reader.removePassword()
        XCTAssertFalse(reader.canRemovePassword, "not offered again while it runs")
        wait(for: reader, "the removal") { !$0.isRemovingPassword }
        XCTAssertNotNil(reader.content, "the book stays on screen")
        XCTAssertFalse(reader.canRemovePassword)
        XCTAssertFalse(book.isPasswordProtected)
        XCTAssertEqual(try listing(), listingAtStart, "the same one file, and no copy")
        CredentialStores.waitForWrites()
        XCTAssertNil(store.password(forBook: book.md5Hash))
        let plainHash = try FileImportService.importHash(of: book.bookFileURL)
        XCTAssertEqual(checksumAtRelease, plainHash)
        XCTAssertEqual(library.bookByID(id)?.md5Hash, plainHash)
        XCTAssertEqual(reader.libraryViewModel.textRereads.begun, 1, "nothing else was kept off the book meanwhile")
        XCTAssertFalse(reader.libraryViewModel.textRereads.isReadingAgain(), "the book was left marked")
        assertSaid(ProtectionWording.removed)
    }

    /// The question names the book, and only Remove Password in it takes the
    /// password off: Return and Escape both leave the book as it is.
    func testTheCommandAsksFirst() throws {
        try prepare(hasPackage: true)
        let reader = openWithRememberedPassword()
        let commands = Text("The book")
            .modifier(ReaderBookCommandsSupport(viewModel: reader, exportModel: .constant(nil), transcription: TranscriptionPresenter()))
        try withHostedView(commands, until: { _ in true }) { hostingView in
            let window = try XCTUnwrap(hostingView.window)
            reader.hostWindow = window
            try assertOnlyTheAnswerActs(
                "Remove Password", to: "Remove the password from “Sluice Notes”?", over: hostingView,
                isDone: { !self.book.isPasswordProtected && !reader.isRemovingPassword }
            ) {
                NotificationCenter.default.post(name: .removeBookPassword, object: nil, userInfo: ["sourceWindow": window])
            }
        }
        assertSaid(ProtectionWording.removed)
    }

    /// A removal goes on when its window closes, holding the plain form
    /// itself, and says what came of it.
    func testARemovalOutlivesItsWindow() throws {
        try prepare(hasPackage: true)
        let library = makeLibrary()
        let reader = openWithRememberedPassword(in: library)
        reader.removePassword()
        reader.close()
        assertSaid(ProtectionWording.removed)
        XCTAssertFalse(book.isPasswordProtected)
        XCTAssertFalse(UnlockedSources.isUnlocked(book.bookFileURL), "the plain form is still held")
        XCTAssertEqual(try listing(), listingAtStart, "the same one file, and no copy")
        XCTAssertEqual(library.bookByID(book.id)?.md5Hash, try FileImportService.importHash(of: book.bookFileURL))
    }

    /// A window that has closed takes no password off, as when its question
    /// was still up.
    func testAClosedReaderRemovesNothing() throws {
        try prepare(hasPackage: true)
        let library = makeLibrary()
        let reader = openWithRememberedPassword(in: library)
        reader.close()
        reader.removePassword()
        XCTAssertFalse(reader.isRemovingPassword)
        XCTAssertEqual(library.textRereads.begun, 0)
        XCTAssertTrue(book.isPasswordProtected)
    }

    /// Every window of the book is told: one that had it unlocked offers the
    /// command no longer, and one that asks for the password opens the book.
    func testEveryWindowFollowsARemovedPassword() throws {
        try prepare(hasPackage: true)
        let library = makeLibrary()
        let asking = makeReader(in: library)
        wait(for: asking, "the prompt") { $0.unlockPrompt != nil }
        let first = openWithRememberedPassword(in: library)
        let second = makeReader(in: library)
        wait(for: second, "the book in a second window") { $0.content != nil }
        XCTAssertTrue(second.canRemovePassword, "a book unlocked in another window")

        first.removePassword()
        wait(for: asking, "the book where the password was asked for") { $0.content != nil }
        XCTAssertNil(asking.unlockPrompt)
        for reader in [first, second, asking] {
            XCTAssertFalse(reader.canRemovePassword)
            XCTAssertEqual(reader.book.md5Hash, library.bookByID(book.id)?.md5Hash)
        }
        XCTAssertFalse(UnlockedSources.isUnlocked(book.bookFileURL), "the plain form is still held")
    }

    /// A book whose password came off on another device arrives as a plain
    /// file, and its row in the Library stops saying "Locked". The iPhone's
    /// row says it as soon as the look at the file has found the password, and
    /// looks at no file itself: its Edit Text… did, so the look found nothing
    /// new, and the row never said it.
    func testARowStopsSayingLockedWhenAnotherDeviceTookThePasswordOff() throws {
        try prepare(hasPackage: true)
        let file = book.bookFileURL
        // Without the launch's work, whose own look would find the password in the package before the rows are asked.
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let phone = PhoneLibraryFixture.rows(of: library)
        /// Whether the iPhone's row of the book says "Locked".
        func phoneSaysLocked() -> Bool? { phone.row(.book(book.id))?.label.contains(ProtectionWording.lockedState) }
        XCTAssertEqual(phoneSaysLocked(), false)
        XCTAssertNil(ProtectionDetector.keptScheme(ofFileAt: file), "building the rows looked at the book's file")
        library.lookForProtectedBooks()
        XCTAssertTrue(waitUntil(timeout: 10) { self.book.isLockedForDisplay })
        XCTAssertTrue(waitUntil(timeout: 10) { phoneSaysLocked() == true }, "the iPhone's row doesn't say Locked")
        XCTAssertEqual(phone.row(.book(book.id))?.commands.map(\.title).contains(PhoneFileEditorWording.editText), false)

        let document = try XCTUnwrap(PDFDocument(url: file))
        XCTAssertTrue(document.unlock(withPassword: "secret"))
        let plain = folder.appendingPathComponent("Plain.pdf")
        XCTAssertTrue(document.write(to: plain, withOptions: [.userPasswordOption: "", .ownerPasswordOption: ""]))
        try Data(contentsOf: plain).write(to: file, options: .atomic)
        var content = SyncContent(manifest: "manifest", of: book)
        content.md5Hash = try FileImportService.importHash(of: file)
        let outcome = StoreUpdateOutcome(contentPath: file.lastPathComponent, changedPaths: [file.lastPathComponent], changedContent: true)
        library.syncDidUpdateContent(bookID: book.id, content: content, outcome: outcome)
        XCTAssertTrue(waitUntil(timeout: 10) { !self.book.isLockedForDisplay }, "the row still says Locked")
        XCTAssertTrue(waitUntil(timeout: 10) { phoneSaysLocked() == false }, "the iPhone's row still says Locked")
    }

    /// Word removal changes the checksum but preserves every stream
    /// length. Sync may also restore the old date. Both changes of the
    /// Locked note must reach the iPhone without a launch in between.
    func testSyncRefreshesALockedWordRowEvenWhenSizeAndDateMatch() throws {
        let restore = CredentialStores.use(store)
        defer { restore() }
        let source = try copyOfFormatSample("protected/poi-rc4.doc")
        book = try FileImportService.importFileWithReport(from: source).book
        let package = book.tmbDirectory
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        let file = book.bookFileURL
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        XCTAssertTrue(book.isLocked)
        let library = makeLibrary()
        let phone = PhoneLibraryFixture.rows(of: library)
        let encrypted = try Data(contentsOf: file)
        let plain = try LegacyWordEncryption.decrypt(encrypted, password: Secret("tika"))
        XCTAssertEqual(plain.count, encrypted.count)
        let outcome = StoreUpdateOutcome(contentPath: file.lastPathComponent, changedPaths: [file.lastPathComponent], changedContent: true)
        for (bytes, locked) in [(plain, false), (encrypted, true)] {
            try bytes.write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
            var content = SyncContent(manifest: "manifest", of: book)
            content.md5Hash = try FileImportService.importHash(of: file)
            library.syncDidUpdateContent(bookID: book.id, content: content, outcome: outcome)
            XCTAssertTrue(waitUntil(timeout: 10) {
                self.book.isLockedForDisplay == locked
                    && phone.row(.book(self.book.id))?.label.contains(ProtectionWording.lockedState) == locked
            })
        }
    }

    /// A book that another window unlocked stays unlocked in this one after
    /// that window closes.
    func testASecondWindowHoldsTheUnlockedBookToo() throws {
        try prepare()
        let library = makeLibrary()
        let first = openWithRememberedPassword(in: library)
        let second = makeReader(in: library)
        wait(for: second, "the book in a second window") { $0.content != nil }
        first.close()
        XCTAssertTrue(UnlockedSources.isUnlocked(book.bookFileURL))
        second.close()
        XCTAssertFalse(UnlockedSources.isUnlocked(book.bookFileURL))
    }

    /// While something else rewrites the book's text the removal waits, in
    /// that work's words.
    func testARemovalWaitsForOtherWorkOnTheBook() throws {
        try prepare(hasPackage: true)
        let library = makeLibrary()
        let reader = openWithRememberedPassword(in: library)
        library.textRereads.begin(book.id, for: .encoding)
        reader.removePassword()
        assertSaid(TextRereadWork.encoding.refusal(bookTitle: book.title))
        XCTAssertTrue(book.isPasswordProtected)
        library.textRereads.end(book.id)
        XCTAssertTrue(reader.canRemovePassword, "it can be tried again")
    }

    /// A book with no package is read from the listener's own file, which is
    /// never rewritten.
    func testTheListenersOwnFileIsNeverRewritten() throws {
        try prepare()
        let reader = openWithRememberedPassword()
        let own = try Data(contentsOf: book.bookFileURL)
        reader.removePassword()
        assertSaid(ProtectionWording.removeFailed)
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), own)
    }

    /// A rename that fails, here onto a file the system refuses to replace,
    /// leaves the protected book as it was and no copy without its password.
    func testARemovalThatCannotReplaceTheFileLeavesNoPlainCopy() throws {
        try prepare(hasPackage: true)
        let reader = openWithRememberedPassword()
        let protected = try Data(contentsOf: book.bookFileURL)
        let path = book.bookFileURL.path
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: path)
        addTeardownBlock { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: path) }

        reader.removePassword()
        wait(for: reader, "the removal") { !$0.isRemovingPassword }
        XCTAssertEqual(try listing(), listingAtStart, "no copy without its password")
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), protected, "the book as it was")
        XCTAssertTrue(reader.canRemovePassword, "it can be tried again")
        XCTAssertNotNil(store.password(forBook: book.md5Hash), "its password is still kept")
        assertSaid(ProtectionWording.removeFailed)
    }

    /// A write that fails, here into a folder that takes no new file, changes nothing. The book's record can't be saved
    /// there either, which would show in the status that a later test reads.
    func testARemovalThatCannotWriteLeavesTheBookAsItWas() throws {
        _ = cleanSharedFailureCenter()
        try prepare(hasPackage: true)
        let reader = openWithRememberedPassword()
        let protected = try Data(contentsOf: book.bookFileURL)
        let path = folder.path
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path) }

        reader.removePassword()
        wait(for: reader, "the removal") { !$0.isRemovingPassword }
        XCTAssertEqual(try listing(), listingAtStart)
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), protected)
    }

    /// A section of a protected book cannot be skipped: a skipped heading is saved with its words.
    func testASectionOfAProtectedBookCannotBeSkipped() {
        XCTAssertNoThrow(try prepare())
        let reader = makeReader()
        wait(for: reader, "the prompt") { $0.unlockPrompt != nil }
        reader.submitUnlock(UnlockChoice(password: Secret("secret"), remember: false, removePassword: false))
        wait(for: reader, "the book") { $0.content != nil }
        reader.toggleHeadingSkip(Heading(level: 1, text: "Zebra Heading", chapterIndex: 0, characterOffset: 0))
        XCTAssertTrue(reader.book.skippedHeadings?.isEmpty ?? true)
        XCTAssertTrue(reader.book.skippedHeadingIDs?.isEmpty ?? true)
        let spoken = VoiceOverAnnouncer.recordedAnnouncements.dropFirst(announcementsBefore).map(\.message)
        XCTAssertTrue(spoken.contains(ProtectionWording.cannotSkipSections), "\(spoken)")
    }

    /// The package metadata read from a protected EPUB's file is kept nowhere: its package
    /// document is one of the entries the password encrypts. The reader kept the publisher,
    /// the identifier, and the rest on the book's row and in its record, in plain text.
    func testAProtectedEPUBsMetadataIsNotKeptOnItsRow() throws {
        try prepare()
        let made = try makeTemporaryZip(prefix: "ProtectedEPUB", orderedEntries: [
            TestZIPEntry("mimetype", Data("application/epub+zip".utf8)),
            TestZIPEntry("OEBPS/content.opf", Data("<package/>".utf8))
        ])
        let url = folder.appendingPathComponent("Weir Log.epub")
        try FileManager.default.moveItem(at: made, to: url)
        try markEncrypted(["OEBPS/content.opf"], in: url)
        book = Book(title: "Weir Log", format: .epub, filePath: url.path, md5Hash: "hash-\(UUID().uuidString)")
        XCTAssertTrue(book.isPasswordProtected)
        let reader = makeReader()

        reader.keepEPUBMetadataReadFromFile(EPUBMetadata(
            title: "Weir Log", author: "A. Keeper", publisher: "Zebra House", publicationDate: "2001",
            isbn: "9780000000002", language: "en", identifier: "urn:zebra:1", epubVersion: "3.0"
        ))
        let row = try XCTUnwrap(reader.libraryViewModel.bookByID(book.id))
        XCTAssertNil(row.epubPublisher, "the row kept the protected book's publisher")
        XCTAssertNil(row.epubIdentifier)
        XCTAssertNil(row.epubISBN)
        XCTAssertNil(reader.book.epubPublisher, "the reader's copy, which its saves write, kept it")
    }

    /// An attempt is announced as it begins, so a person who hears nothing else knows it is working.
    func testTryingAPasswordIsAnnounced() {
        XCTAssertNoThrow(try prepare())
        let reader = makeReader()
        wait(for: reader, "the prompt") { $0.unlockPrompt != nil }
        reader.submitUnlock(UnlockChoice(password: Secret("nope"), remember: false, removePassword: false))
        wait(for: reader, "the refusal") { $0.unlockPrompt?.failure != nil }
        let spoken = VoiceOverAnnouncer.recordedAnnouncements.dropFirst(announcementsBefore).map(\.message)
        XCTAssertEqual(spoken.firstIndex(of: ProtectionWording.unlocking).map { $0 < (spoken.firstIndex(of: ProtectionWording.wrongPassword) ?? 0) }, true, "\(spoken)")
    }

    /// A Keychain that will not keep the password says so once, and the book is open all the same.
    func testAKeychainThatRefusesIsSaidAndTheBookStaysOpen() {
        XCTAssertNoThrow(try prepare())
        let restore = CredentialStores.use(RefusingCredentialStore())
        addTeardownBlock { @MainActor in restore() }
        let reader = makeReader()
        wait(for: reader, "the prompt") { $0.unlockPrompt != nil }
        reader.submitUnlock(UnlockChoice(password: Secret("secret"), remember: true, removePassword: false))
        wait(for: reader, "the book") { $0.content != nil }
        let spoken = VoiceOverAnnouncer.recordedAnnouncements.dropFirst(announcementsBefore).map(\.message)
        XCTAssertTrue(spoken.contains(ProtectionWording.rememberFailed), "\(spoken)")
        XCTAssertTrue(UnlockedSources.isUnlocked(book.bookFileURL))
    }

    // MARK: - The Backstops

    /// A locked book asked for its text by any other reader is refused, and writes no cache.
    func testALockedBookIsRefusedByTheAnalysisAndGetsNoCache() throws {
        try prepare()
        XCTAssertThrowsError(try BookContentAnalysisService.load(book: book)) { XCTAssertTrue($0 is BookLockedError) }
        XCTAssertEqual(try listing(), listingAtStart)
        XCTAssertNil(try MarkdownCacheService.generateReportedCacheContent(for: book))
    }

    /// The launch passes leave a protected book out.
    func testBackgroundPassesSkipAProtectedBook() {
        XCTAssertNoThrow(try prepare())
        let protected = Book(title: book.title, format: .pdf, filePath: book.filePath, md5Hash: book.md5Hash, tmbDirectoryName: "Sluice.tmb")
        XCTAssertFalse(LibraryViewModel.needsMetadataRefresh(protected))
        XCTAssertTrue(LibraryViewModel.booksNeedingCacheUpdate([protected], access: .live).isEmpty)
        XCTAssertNil(try? MarkdownCacheService.generateReportedCacheContent(for: protected))
    }
}

/// A credential store whose Keychain refuses every item, as a locked or damaged one does.
private final class RefusingCredentialStore: CredentialStore {
    func password(forBook key: String) -> Secret? { nil }
    func rememberedPasswords() -> [Secret] { [] }
    func remember(_ secret: Secret, forBook key: String) -> Bool { false }
    func forget(forBook key: String) {}
}
#endif
