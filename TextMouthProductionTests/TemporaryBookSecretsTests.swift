import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// What a temporary book keeps to itself (FR131): its password is set, changed and taken off in the book's own home, and
/// nobody remembers it.
final class TemporaryBookSecretsTests: TemporaryBookTestCase {
    /// The password that a test sets first.
    private let password = Secret("utility drawer 21")

    /// The paths of the files in `folder` in which one of `words` can be read.
    private func files(in folder: URL, holding words: [String]) throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: folder.path).filter { path in
            let file = folder.appendingPathComponent(path)
            guard !file.isFolder else { return false }
            let content = try Data(contentsOf: file)
            return words.contains { content.range(of: Data($0.utf8)) != nil }
        }
    }

    /// Takes the password off the unlocked book `id` of `library`.
    /// - Returns: What the listener is told.
    @MainActor
    private func removePassword(of id: UUID, in library: LibraryViewModel) async -> OperationOutcome {
        await withCheckedContinuation { told in library.removePassword(of: id) { told.resume(returning: $0) } }
    }

    // MARK: - In the book's own home

    /// A password is set, changed and taken off while a reader has the book open. As long as the book has one, no file of its
    /// home holds the text or the note, the reader's copy of a large text included, and the reader still shows both. Nobody
    /// remembers it, though that was asked for, and no note for a recovery names the book. At the end the book is the file
    /// that was opened.
    @MainActor
    func testAPasswordIsSetChangedAndTakenOffInTheBooksOwnHome() async throws {
        let store = InMemoryCredentialStore()
        let restore = CredentialStores.use(store)
        defer { restore() }
        let (line, label) = ("The second ferry waits for the mail.\n\n", "Ask the pilot about the sandbank")
        let source = try write(
            String(repeating: line, count: ReadingTextCache.minimumContentByteCount / line.utf8.count + 1), to: "Harbour Notes.txt"
        )
        let opened = try open(source)
        let (id, library, plain) = (opened.id, opened.library, try opened.book())
        let folder = try directory(of: plain)
        let journals = MachineLocalPaths.root.appendingPathComponent("Password Changes", isDirectory: true)
        let journalsBefore = try? FileManager.default.contentsOfDirectory(atPath: journals.path)
        let reader = openReader(on: plain, in: library)
        await waitForReaderToLoadYielding(reader)
        XCTAssertTrue(library.addBookmark(bookID: id, chapterIndex: 0, characterOffset: 4, label: label))
        let copy = library.home.localFolder(MachineLocalPaths.readingTextCache)
        let hasCopy = await eventually(timeout: 20) { (try? FileManager.default.contentsOfDirectory(atPath: copy.path))?.isEmpty == false }
        XCTAssertTrue(hasCopy, "the reader kept no copy of the text that a password could make secret")
        try library.home.waitForSaves()
        let words = ["ferry waits", label]
        XCTAssertGreaterThan(try files(in: folder, holding: words).count, 3)

        try await leavingTheLibraryAlone {
            var earlier = plain
            for (changing, secret) in [(false, password), (true, Secret("receipt 83"))] {
                let told = await library.setPassword(of: id, changing: changing, current: nil, password: secret, remember: true)
                XCTAssertEqual(told, .success(ProtectionWording.passwordSet))
                let book = try opened.book()
                XCTAssertTrue(book.isKnownWrapper)
                XCTAssertNotEqual(book.md5Hash, earlier.md5Hash)
                XCTAssertEqual(try book.asStored().md5Hash, book.md5Hash)
                XCTAssertNoThrow(try SealedFile.unlock(book.bookFileURL, password: secret))
                XCTAssertEqual(try files(in: folder, holding: words), [])
                XCTAssertEqual(reader.bookmarks.map(\.label), [label])
                XCTAssertTrue(reader.canRemovePassword)
                earlier = book
            }
            let told = await removePassword(of: id, in: library)
            XCTAssertEqual(told, .success(ProtectionWording.removed))
        }
        let book = try opened.book()
        XCTAssertEqual(book.format, .txt)
        XCTAssertEqual(book.bookFileURL.path, plain.bookFileURL.path)
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), try Data(contentsOf: source))
        XCTAssertEqual(try book.asStored().bookmarks.map(\.label), [label])
        XCTAssertEqual(reader.bookmarks.map(\.label), [label])

        CredentialStores.waitForWrites()
        XCTAssertEqual(store.rememberedPasswords(), [])
        XCTAssertEqual(try? FileManager.default.contentsOfDirectory(atPath: journals.path), journalsBefore)
        let staged = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter(ImportStaging.isStagedPackageName)
        XCTAssertEqual(staged, [], "a package that was being made stayed in the book's home")
    }

    /// A password that was set counts as the listener's work, and so does one that was taken off: closing asks, and a crash
    /// doesn't lose it.
    @MainActor
    func testAPasswordCountsAsAChange() async throws {
        let restore = CredentialStores.use(InMemoryCredentialStore())
        defer { restore() }
        let plain = try open(note())
        XCTAssertFalse(plain.sessions.isChanged(plain.id))
        let set = await plain.library.setPassword(of: plain.id, changing: false, current: nil, password: password, remember: false)
        XCTAssertTrue(set.succeeded, set.message ?? "")
        XCTAssertTrue(plain.sessions.isChanged(plain.id))

        let locked = try open(makeLockedPDF(holding: "The sluice gate opens at dawn."))
        let file = try locked.book().bookFileURL
        try UnlockedSources.unlock(fileAt: file, format: .pdf, password: Secret("secret"))
        defer { UnlockedSources.release(file) }
        XCTAssertFalse(locked.sessions.isChanged(locked.id))
        let removed = await removePassword(of: locked.id, in: locked.library)
        XCTAssertTrue(removed.succeeded, removed.message ?? "")
        XCTAssertTrue(locked.sessions.isChanged(locked.id))
    }

    // MARK: - The listener's own books and passwords

    /// Taking the password off a temporary book leaves the library's book of the very same file alone: its file, and its
    /// password, which is remembered. The same on the library's book forgets that, so the comparison fails if the guard goes.
    @MainActor
    func testTakingAPasswordOffLeavesTheLibrarysBookOfTheSameFile() async throws {
        let store = InMemoryCredentialStore()
        let restore = CredentialStores.use(store)
        defer { restore() }
        let source = try makeLockedPDF(holding: "The sluice gate opens at dawn.")
        let theirs = try LibraryViewModel.importSource(
            source, asksIfIndexFile: true, toFolder: shelf, observer: nil, chapterNames: nil
        ).book
        let model = LibraryViewModel(initializeServices: false)
        model.library.books.append(theirs)
        store.remember(Secret("secret"), forBook: theirs.md5Hash)
        let opened = try open(source)
        XCTAssertEqual(try opened.book().md5Hash, theirs.md5Hash, "the two are the same file")

        for (library, id) in [(opened.library, opened.id), (model, theirs.id)] {
            let book = try XCTUnwrap(library.bookByID(id))
            try UnlockedSources.unlock(fileAt: book.bookFileURL, format: .pdf, password: Secret("secret"))
            defer { UnlockedSources.release(book.bookFileURL) }
            let isTemporary = !book.belongsToSharedLibrary
            let before = try ItemOnDisk.all(in: theirs.tmbDirectory)
            let told = await removePassword(of: id, in: library)
            XCTAssertEqual(told, .success(ProtectionWording.removed))
            XCTAssertEqual(library.bookByID(id)?.isPasswordProtected, false)
            CredentialStores.waitForWrites()
            XCTAssertEqual(store.password(forBook: theirs.md5Hash), isTemporary ? Secret("secret") : nil)
            XCTAssertEqual(try ItemOnDisk.all(in: theirs.tmbDirectory) == before, isTemporary)
        }
    }

    /// The sheet that sets a password, and the one that asks for it, say nothing of remembering it for a temporary book. The
    /// library's book is offered that in both.
    @MainActor
    func testNoSheetOffersToRememberThePasswordOfATemporaryBook() throws {
        let opened = try open(note())
        let theirs = try FileImportService.importFile(from: note("Theirs.txt"), toFolder: shelf)
        let model = LibraryViewModel(initializeServices: false)
        model.library.books.append(theirs)
        for (library, book) in [(opened.library, try opened.book()), (model, theirs)] {
            let remembers = book.belongsToSharedLibrary ? 1 : 0
            /// How many controls of `view` have `identifier`.
            func count(_ identifier: String, in view: NSView) -> Int { accessibilityElements(identified: identifier, in: view).count }
            let setting = BookPasswordPanel(request: try XCTUnwrap(BookPasswordRequest(book)), library: library)
            withHostedView(setting, until: { count("protect.show", in: $0) == 1 }) { view in
                XCTAssertEqual(count("protect.show", in: view), 1, book.title)
                XCTAssertEqual(count("protect.remember", in: view), remembers, book.title)
            }
            let asking = UnlockBookPanel(
                title: book.title, isTemporary: !book.belongsToSharedLibrary, state: UnlockPromptState(), onUnlock: { _ in }, onCancel: {}
            )
            withHostedView(asking, until: { count("unlock.remove", in: $0) == 1 }) { view in
                XCTAssertEqual(count("unlock.remove", in: view), 1, book.title)
                XCTAssertEqual(count("unlock.remember", in: view), remembers, book.title)
            }
        }
    }

    // MARK: - What is kept outside its home

    /// The choice of Narrator or Text, which the preferences keep under the book's ID, counts as work on the book. It goes with
    /// the book, and so does what the preferences keep of its manifest. Those of a book that was saved stay, since the
    /// library's book has the same ID.
    @MainActor
    func testWhatThePreferencesKeepOfABookGoesWithIt() async throws {
        let manifests = BookManifestEditSessions.shared
        /// The names of the preferences that say anything of the book `id`.
        func kept(of id: UUID) -> [String] {
            manifests.queue.sync {}
            return TextMouthRuntime.current.preferences.dictionaryRepresentation()
                .filter { "\($0)".contains(id.uuidString) }.map(\.key).sorted()
        }
        for isSaved in [false, true] {
            let opened = try open(track("Bells \(isSaved).wav", seconds: 2))
            let (id, book) = (opened.id, try opened.book())
            var transcript = try TranscriptFixtures.transcript(of: book, sentences: [:])
            transcript.source = .daisyNarration
            transcript.files[0].sentences = [TranscriptFixtures.sentence("The bell rings twice.", from: 0, to: 1_500)]
            try TranscriptStore.write(transcript, into: book.tmbDirectory)
            let transcriptInfo = try bookSettings(of: book, in: opened.library).transcript
            await transcriptInfo.load(for: book)
            XCTAssertTrue(transcriptInfo.offersNarration)
            XCTAssertFalse(opened.sessions.isChanged(id))
            transcriptInfo.choose(prefersText: true)
            XCTAssertTrue(opened.sessions.isChanged(id))
            manifests.queue.sync {
                manifests.owed.setOwed([.title], by: id)
                manifests.owed.setPassed([.title: [ManifestOwedFields.digest(of: "Evenings")]], in: id)
                manifests.owed.noteReplaced([.author: "Odalys Brennecke"], by: [:], in: id)
            }
            let before = kept(of: id)
            XCTAssertEqual(before.count, 4, "\(before)")

            if isSaved {
                opened.sessions.finishSaved(id, in: LibraryViewModel(initializeServices: false))
            } else {
                opened.sessions.end(id)
            }
            XCTAssertEqual(kept(of: id), isSaved ? before : [])
            NarrationChoice.save(prefersText: false, for: id)
            manifests.forget(id)
            XCTAssertEqual(kept(of: id), [])
        }
    }

    /// What the memory guard leaves for the next launch, when it has to quit while a book plays, names a book of the library
    /// and no temporary one.
    @MainActor
    func testTheMemoryGuardsNoteNamesNoTemporaryBook() throws {
        let opened = try open(tracks())
        let theirs = try LibraryViewModel.importSource(
            track("Theirs.wav", seconds: 1), asksIfIndexFile: true, toFolder: shelf, observer: nil, chapterNames: nil
        ).book
        let model = LibraryViewModel(initializeServices: false)
        model.library.books.append(theirs)
        for (library, book) in [(opened.library, try opened.book()), (model, theirs)] {
            let reader = openReader(on: book, in: library)
            reader.soundEffectService = RecordedSoundEffects()
            waitForReaderToLoad(reader)
            let note = LockedValue<MemoryQuitMarker?>(nil)
            var environment = PlaybackMemoryGuard.Environment()
            environment.readFootprint = { MemoryGuardPolicy.quitCeiling }
            (environment.readInterval, environment.idleReadInterval) = (3_600, 3_600)
            environment.writeMarker = { note.value = $0 }
            environment.savePendingWrites = {}
            environment.quit = {}
            environment.quitFromAnyThread = {}
            let memoryGuard = PlaybackMemoryGuard(isEnabled: true, environment: environment)
            let following = reader.followPlaybackForMemoryGuard(memoryGuard)
            reader.play()
            XCTAssertTrue(eventually { reader.isCurrentlyPlaying }, book.title)
            memoryGuard.readNow()
            XCTAssertEqual(note.value?.bookTitle, book.belongsToSharedLibrary ? book.title : "")
            following.cancel()
            reader.stop()
        }
    }

    // MARK: - Late saves and stops

    /// A row from before its book's file got another form, which a save still carries, doesn't get into the record any more.
    /// It would describe a file that has gone, with the note in plain words. The row of the file that is there is written.
    @MainActor
    func testALateSaveCannotBringTheFormerFileBack() async throws {
        let restore = CredentialStores.use(InMemoryCredentialStore())
        defer { restore() }
        let opened = try open(note())
        let (id, library, home) = (opened.id, opened.library, opened.library.home)
        XCTAssertTrue(library.addBookmark(bookID: id, chapterIndex: 0, characterOffset: 4, label: "the second ferry"))
        /// Saves `row` as a command does that took it earlier, and waits for the disk.
        func save(_ row: Book) throws {
            home.save(Library(books: [row], home: home), updating: row)
            try home.waitForSaves()
        }
        /// Saves `earlier`, then checks that the record is still of the book as it is now, which can be saved.
        func check(after earlier: Book, _ step: String) throws {
            var now = try opened.book()
            XCTAssertNotEqual(now.md5Hash, earlier.md5Hash, step)
            try save(earlier)
            XCTAssertEqual(try now.asStored().md5Hash, now.md5Hash, step)
            XCTAssertEqual(try now.asStored().bookmarks.map(\.label), now.bookmarks.map(\.label), step)
            now.localWPM = 250
            try save(now)
            XCTAssertEqual(try now.asStored().localWPM, 250, step)
        }

        let plain = try opened.book()
        let set = await library.setPassword(of: id, changing: false, current: nil, password: password, remember: false)
        XCTAssertTrue(set.succeeded, set.message ?? "")
        try check(after: plain, "set")
        let first = try opened.book()
        let changed = await library.setPassword(
            of: id, changing: true, current: password, password: Secret("receipt 83"), remember: false
        )
        XCTAssertTrue(changed.succeeded, changed.message ?? "")
        try check(after: first, "changed")
        let second = try opened.book()
        try UnlockedSources.unlock(fileAt: second.bookFileURL, format: second.format, password: Secret("receipt 83"))
        defer { UnlockedSources.release(second.bookFileURL) }
        let removed = await removePassword(of: id, in: library)
        XCTAssertTrue(removed.succeeded, removed.message ?? "")
        try check(after: second, "removed")
    }

    /// What a stop left of a password's change, a whole copy of the book beside its package or the plain file in it, is gone
    /// before the book is shown again. What another device is making in the library's folder for such copies stays.
    @MainActor
    func testACopyThatAStopLeftGoesBeforeTheBookIsShown() async throws {
        let opened = try open(note())
        let (book, manager) = (try opened.book(), FileManager.default)
        let beside = try directory(of: book).appendingPathComponent(ImportStaging.freshName(), isDirectory: true)
        try manager.copyItem(at: book.tmbDirectory, to: beside)
        let inside = book.tmbDirectory.appendingPathComponent(ProtectionRemoval.temporaryPrefix + UUID().uuidString)
        try Data("The tide turns at nine.".utf8).write(to: inside)
        // Another device's mark is in the last part of the name.
        let theirs = MachineLocalPaths.importStaging.appendingPathComponent(".import-\(UUID().uuidString).tmb", isDirectory: true)
        try manager.createDirectory(at: theirs, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: theirs) }
        XCTAssertTrue(ImportStaging.isStagedPackageName(theirs.lastPathComponent))

        await opened.library.settleAfterAStop()
        XCTAssertFalse(isThere(beside))
        XCTAssertFalse(isThere(inside))
        XCTAssertTrue(isThere(theirs))
        XCTAssertEqual(try book.asStored().md5Hash, book.md5Hash)
    }
}
