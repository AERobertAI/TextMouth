import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// Removing a book stops the conversion of its audio first (FU81), so that
/// nothing writes into a book that is gone: the conversion has taken its own
/// files away, and the book's are as they were, by the time the book goes.
///
/// Nothing here is heard or decoded (`OpusConversionTestCase`), and nothing
/// reaches the real Trash: each test's own closure deletes the packages.
@MainActor
final class RemovalStopsConversionTests: OpusConversionTestCase {
    // MARK: - The Conversion Ends First

    /// The removal waits for the conversion to clear up. The reader that
    /// waited for it stops, VoiceOver hears neither that it was cancelled nor
    /// that the book can be played, and nothing makes the package again.
    func testTheConversionHasClearedUpBeforeItsBookGoes() async throws {
        let (world, aac) = try makeWorld("Removal Converting")
        let gate = try holdConversions(in: world)
        let (book, file) = try makeBook("Slipway.m4a", from: aac, in: world)
        try Self.opus.write(to: file)
        let reader = world.openReader(for: book, nowPlaying: NowPlayingService(installsSystemIntegrations: false))
        await waitForReaderToLoadYielding(reader)
        let mark = VoiceOverAnnouncer.recordedAnnouncements.count
        reader.play()
        await waitUntilConverting(book, in: world)
        let hasWritten = await eventually(timeout: 30) { !self.hiddenFiles(beside: file).isEmpty }
        XCTAssertTrue(hasWritten, "The conversion writes no file to clear up")

        var atRemoval: (hidden: [String], audio: Data?)?
        await remove([book], from: world) { _ in atRemoval = (self.hiddenFiles(beside: file), try? Data(contentsOf: file)) }

        XCTAssertEqual(atRemoval?.hidden, [], "The conversion left a file")
        XCTAssertEqual(atRemoval?.audio, Self.opus)
        XCTAssertNil(world.library.bookByID(book.id))
        XCTAssertFalse(reader.isWaitingForConversion)
        XCTAssertFalse(reader.isCurrentlyPlaying)
        try Data().write(to: gate)
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.tmbDirectory.path), "Something made the package again")
        XCTAssertEqual(
            VoiceOverAnnouncer.recordedAnnouncements.dropFirst(mark).map(\.message), [ReaderOggWording.converting(percent: 0)]
        )
        XCTAssertNil(world.library.errorMessage)
    }

    /// Remove from Library Only leaves the book's file as it was, and nothing
    /// of the conversion beside it.
    func testRemoveFromLibraryOnlyKeepsTheFileAsItWas() async throws {
        let (world, aac) = try makeWorld("Removal Keeping Files")
        _ = try holdConversions(in: world)
        let (book, file) = try makeBook("Slipway.m4a", from: aac, in: world)
        try Self.opus.write(to: file)
        world.library.requestOggConversion(ofBook: book.id)
        await waitUntilConverting(book, in: world)

        world.library.whenReadyForRemoval(of: [book]) { world.library.removeBooksFromLibraryOnly([book]) }

        let isGone = await eventually(timeout: 30) { world.library.bookByID(book.id) == nil }
        XCTAssertTrue(isGone, world.library.errorMessage ?? "The book stayed")
        XCTAssertEqual(try Data(contentsOf: file), Self.opus)
        XCTAssertEqual(hiddenFiles(beside: file), [])
        XCTAssertFalse(world.library.oggConversion.holds(book.id))
    }

    /// A conversion that is already changing the book's files finishes before
    /// the book goes, so none of them is lost halfway. That the book can be
    /// played now is not said.
    func testAConversionThatChangesTheBookFinishesFirst() async throws {
        let (world, _) = try makeWorld("Removal Committing")
        let (book, tracks) = try makeBookOfTracks(endingWith: "03.ogg", holding: Self.ogg, in: world)
        let mark = VoiceOverAnnouncer.recordedAnnouncements.count
        // The commit waits its turn here, with every track converted.
        let mayCommit = DispatchSemaphore(value: 0)
        BookManifestEditSessions.shared.queue.async { _ = mayCommit.wait(timeout: .now() + 60) }
        defer { mayCommit.signal() }
        let journals = OggTestFixtures.names(in: MachineLocalPaths.conversionJournals)
        world.library.requestOggConversion(ofBook: book.id)
        let isCommitting = await eventually(timeout: 30) { OggTestFixtures.names(in: MachineLocalPaths.conversionJournals) != journals }
        XCTAssertTrue(isCommitting, "The conversion never came as far as the book's files")

        var isRemoved = false
        var names: [String] = []
        world.library.whenReadyForRemoval(of: [book]) {
            names = OggTestFixtures.names(in: tracks)
            isRemoved = world.library.removeBooksAndDeleteReturningOutcome([book], deletePackage: Self.delete).succeeded
        }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(isRemoved, "The book went while its files were being changed")
        XCTAssertNotNil(world.library.bookByID(book.id))
        mayCommit.signal()

        let isGone = await eventually(timeout: 30) { isRemoved }
        XCTAssertTrue(isGone, "The book stayed")
        XCTAssertEqual(names, ["01.wav", "02.m4a", "03.m4a", "manifest.json"])
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.dropFirst(mark).map(\.message), [])
        XCTAssertNil(world.library.errorMessage)
    }

    // MARK: - The Other Conversions Go On

    /// The pass over the library at launch goes on with the books that stay,
    /// and never touches one of those that go, whichever it had come to.
    func testThePassAtLaunchGoesOnWithTheBooksThatStay() async throws {
        let (world, _) = try makeWorld("Removal Launch")
        let gate = try holdConversions(in: world)
        let made = try (0..<3).map { _ in try makeBookOfTracks(endingWith: "03.ogg", holding: Self.ogg, in: world) }
        let books = world.library.library.books.filter { book in made.contains { $0.book.id == book.id } }
        let going = Array(books.prefix(2))
        let staying = try XCTUnwrap(made.first { made in !going.contains { $0.id == made.book.id } })
        var outcome: LibraryViewModel.OggConversionOutcome?
        world.library.convertOggBooksOnce(preferences: makeSandboxedPreferences("Removal Launch")) { outcome = $0 }
        await waitUntilConverting(going[0], in: world)

        // The second is named first: the pass comes to it once the first is stopped.
        var atRemoval: [[String]] = []
        await remove(going.reversed(), from: world) { atRemoval.append(OggTestFixtures.names(in: URL(fileURLWithPath: $0.filePath))) }

        XCTAssertEqual(atRemoval, Array(repeating: ["01.wav", "02.m4a", "03.ogg", "manifest.json"], count: 2))
        try Data().write(to: gate)
        let hasEnded = await eventually(timeout: 30) { outcome != nil }
        XCTAssertTrue(hasEnded, "The pass never ended")
        XCTAssertEqual(outcome?.converted, 1)
        XCTAssertEqual(OggTestFixtures.names(in: staying.tracks), ["01.wav", "02.m4a", "03.m4a", "manifest.json"])
    }

    /// A book that can't be removed, here because another book's row names
    /// the same package, goes on being converted.
    func testARefusedRemovalLeavesTheConversionAlone() async throws {
        let (world, aac) = try makeWorld("Removal Refused")
        let gate = try holdConversions(in: world)
        let (book, file) = try makeBook("Slipway.m4a", from: aac, in: world)
        try Self.opus.write(to: file)
        var other = Book(title: "Slipway Again", format: book.format, filePath: book.filePath, md5Hash: "again", folderPath: book.folderPath)
        other.tmbDirectoryName = book.tmbDirectoryName
        world.library.library.books.append(other)
        world.library.requestOggConversion(ofBook: book.id)
        await waitUntilConverting(book, in: world)

        await remove([book], from: world) { _ in XCTFail("The book went") }

        XCTAssertNotNil(world.library.bookByID(book.id))
        XCTAssertTrue(world.library.errorMessage?.contains(RemovalText.filesAreShared) == true, world.library.errorMessage ?? "no refusal")
        XCTAssertTrue(world.library.oggConversion.isAskedFor(book.id), "The conversion was stopped for nothing")
        try Data().write(to: gate)
        await waitForConversion(of: book, in: world)
    }

    // MARK: - Every Command

    /// Remove, where the listener has it ask nothing, and a folder's Delete
    /// Everything stop the conversion first, as Find Duplicate Books
    /// (`RemovalOutcomeTests`) and the feeds' deletions
    /// (`PhoneFeedDeletionTests`) do.
    func testEachCommandStopsTheConversionFirst() async throws {
        keepDeletionsOutOfTheTrash()
        let service = ConfigService.shared
        let confirmsFirst = service.config.confirmBeforeDelete
        service.config.confirmBeforeDelete = false
        defer { service.config.confirmBeforeDelete = confirmsFirst }
        let commands: [(name: String, run: @MainActor (LibraryViewModel, Book) async -> Void)] = [
            ("Remove, which asks nothing", { library, book in library.removeBooks([book]) }),
            ("a folder's Delete Everything", { library, book in
                let folder = BookFolder(name: book.folderPath)
                library.library.folders = [folder]
                await PhoneFolderOperations.calling(library).removeFolderAndEverything(folder)
            }),
        ]
        for (name, run) in commands {
            let world = try makeIntegrationWorld("Removal Commands")
            let book = try world.makeSilentAudioBook(title: "Towpath", trackDurations: [0.2])
            var wasThere: Bool?
            await startConversionUntilCancelled(of: book, in: world.library) {
                wasThere = FileManager.default.fileExists(atPath: book.tmbDirectory.path)
            }

            await run(world.library, book)

            let isGone = await eventually(timeout: 10) { world.library.bookByID(book.id) == nil }
            XCTAssertTrue(isGone, "\(name): \(world.library.errorMessage ?? "the book stayed")")
            XCTAssertEqual(wasThere, true, "\(name): the files went before the conversion had ended")
            XCTAssertFalse(FileManager.default.fileExists(atPath: book.tmbDirectory.path), name)
        }
    }

    /// A folder's Delete Everything may wait, as here for the answer about
    /// unsaved edits. A book that comes into the folder meanwhile was not in
    /// the question's count, so it stays, its files and the folder with it,
    /// and the alert names it. The books that were counted go.
    func testABookThatComesWhileAFolderWaitsToBeDeletedStays() async throws {
        keepDeletionsOutOfTheTrash()
        let world = try makeIntegrationWorld("Removal Late Book")
        let library = world.library
        let counted = try world.makeSilentAudioBook(title: "Towpath", trackDurations: [0.2])
        let late = try world.makeSilentAudioBook(title: "Slipway", trackDurations: [0.2])
        let folder = BookFolder(name: counted.folderPath)
        library.library.folders = [folder]
        library.library.books.removeAll { $0.id == late.id }
        library.unsavedEditsReview = { _ in
            {
                library.library.books.append(late)
                return true
            }
        }

        await PhoneFolderOperations.calling(library).removeFolderAndEverything(folder)

        XCTAssertNil(library.bookByID(counted.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: counted.tmbDirectory.path))
        XCTAssertNotNil(library.bookByID(late.id), "A book that the question never counted went")
        XCTAssertTrue(FileManager.default.fileExists(atPath: late.filePath))
        XCTAssertEqual(library.library.folders.map(\.id), [folder.id])
        XCTAssertTrue(library.errorMessage?.contains("Slipway") == true, library.errorMessage ?? "Nothing was said")

        // Asked again, now that it counts that book too, the folder goes.
        library.unsavedEditsReview = { _ in nil }
        await PhoneFolderOperations.calling(library).removeFolderAndEverything(folder)

        XCTAssertNil(library.bookByID(late.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: late.tmbDirectory.path))
        XCTAssertEqual(library.library.folders.map(\.id), [])
    }

    /// A sync or import can arrive while the listener is still hearing the
    /// question. Replace Existing even retains the ID the question counted.
    /// Neither new package belongs to that answer.
    func testDeleteEverythingKeepsArrivalsAndReplacementsWhileTheQuestionIsOpen() async throws {
        keepDeletionsOutOfTheTrash()
        let world = try makeIntegrationWorld("Removal During Question")
        let library = world.library
        let before = try world.makeSilentAudioBook(title: "Towpath", trackDurations: [0.2])
        let folder = BookFolder(name: before.folderPath)
        library.library.folders = [folder]
        let sheet = PhoneFolderSheetModel(task: .deleteFolder(folder), library: library)
        XCTAssertEqual(sheet.deleteWording?.bookCount, 1)

        let late = try world.makeSilentAudioBook(title: "Slipway", trackDurations: [0.2])
        let revised = try world.makeSilentAudioBook(title: "Towpath revised", trackDurations: [0.2])
        library.library.books = [revised.withID(before.id), late]
        XCTAssertEqual(sheet.deleteWording?.bookCount, 1)
        let result = await sheet.deleteEverything()

        XCTAssertNil(result)
        XCTAssertEqual(library.library.books.map(\.id), [before.id, late.id])
        for book in [late, revised] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: book.filePath))
            XCTAssertTrue(library.errorMessage?.contains(book.title) == true)
        }
    }

    /// The preference can change in another window while the question is
    /// open. A move to Trash cannot become a permanent delete.
    func testDeleteEverythingStopsIfTheTrashSettingChangesBeforeTheAnswer() async throws {
        keepDeletionsOutOfTheTrash()
        let world = try makeIntegrationWorld("Removal Preference Change")
        let library = world.library
        let book = try world.makeSilentAudioBook(title: "Index", trackDurations: [0.2])
        let folder = BookFolder(name: book.folderPath)
        library.library.folders = [folder]
        ConfigService.shared.config.moveToTrashInsteadOfDeleting = true
        let sheet = PhoneFolderSheetModel(task: .deleteFolder(folder), library: library)
        ConfigService.shared.config.moveToTrashInsteadOfDeleting = false

        let result = await sheet.deleteEverything()
        XCTAssertNil(result)
        XCTAssertEqual(library.errorMessage, RemovalText.libraryChanged)
        XCTAssertNotNil(library.bookByID(book.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.filePath))
    }

    /// Even a request with the right books must stop when its sync warning
    /// no longer matches. Simulate the earlier state without starting sync.
    func testDeleteEverythingRefusesAChangeInSync() throws {
        keepDeletionsOutOfTheTrash()
        let world = try makeIntegrationWorld("Removal Sync Change")
        let library = world.library
        let book = try world.makeSilentAudioBook(title: "Index", trackDurations: [0.2])
        let folder = BookFolder(name: book.folderPath)
        library.library.folders = [folder]
        let now = library.folderDeletion(folder)
        let before = LibraryViewModel.FolderDeletion(
            books: now.books, mode: now.mode, syncIsOn: !now.syncIsOn, retention: now.retention
        )

        library.removeFolderAndEverything(folder, confirmed: before)
        XCTAssertEqual(library.errorMessage, RemovalText.libraryChanged)
        XCTAssertNotNil(library.bookByID(book.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.filePath))
    }

    /// Delete Folder asks in the window it was chosen in, and in no other:
    /// a second Library window once asked too, about 0 books, and its button
    /// did nothing. The answer takes the books that the question counted,
    /// Cancel forgets them, and an empty folder goes unasked.
    func testDeleteFolderAsksInTheWindowThatAsked() async throws {
        keepDeletionsOutOfTheTrash()
        let world = try makeIntegrationWorld("Removal Two Windows")
        let library = world.library
        let book = try world.makeSilentAudioBook(title: "Causeway", trackDurations: [0.2])
        let folder = BookFolder(name: book.folderPath)
        let empty = BookFolder(name: "Nothing Here")
        library.library.folders = [folder, empty]
        var (asking, other) = (LibraryViewModel.FolderDeletionQuestion(), LibraryViewModel.FolderDeletionQuestion())

        asking.ask(about: empty, in: library)
        XCTAssertFalse(asking.asksWhatBecomes, "An empty folder was asked about")
        await waitFor("the empty folder to go") { library.library.folders.map(\.id) == [folder.id] }

        asking.ask(about: folder, in: library)
        XCTAssertTrue(asking.asksWhatBecomes)
        XCTAssertEqual(asking.deletion?.books.map(\.id), [book.id])
        XCTAssertFalse(other.asksWhatBecomes, "The other window asks too")
        other.deleteEverything(in: library)
        asking.end()
        XCTAssertNil(asking.deletion)
        asking.deleteEverything(in: library)
        XCTAssertNotNil(library.bookByID(book.id), "A book went after Cancel, or from a window that never asked")

        asking.ask(about: folder, in: library)
        asking.deleteEverything(in: library)
        await waitFor("the folder to go") { library.library.folders.isEmpty }
        XCTAssertNil(library.bookByID(book.id))
        XCTAssertNil(asking.folder)
        XCTAssertNil(library.errorMessage)
    }

    // MARK: - The Question

    /// The question says in one sentence which book stops playing, that open
    /// ones close, in a reader or the audio editor, and that conversions stop.
    /// A reader that only waits for its book's conversion isn't said to play.
    func testTheQuestionSaysWhatStopsAndCloses() {
        let library = LibraryViewModel(initializeServices: false)
        let books = ["Slipway", "Towpath", "Breakwater"].map { Book(title: $0, format: .audio, filePath: "", md5Hash: $0) }
        library.library = Library(books: books)
        /// The question's end while the first `converting` books are converted,
        /// those at `open` are open, and the one at `playing` plays.
        func end(removing count: Int, converting: Int, open: [Int] = [], playing: Int?) -> String {
            for book in books.prefix(converting) { library.oggConversion.enqueue(bookID: book.id) { .cancelled } }
            defer { for book in books { _ = library.oggConversion.cancel(book.id) } }
            library.openBookIDs = Set((open + [playing].compactMap { $0 }).map { books[$0].id })
            library.playingBookID = { playing.map { books[$0].id } }
            return String(library.deletionMessage("It goes.", deleting: books.prefix(count)).dropFirst("It goes.".count))
        }

        XCTAssertEqual(end(removing: 1, converting: 0, playing: nil), "")
        XCTAssertEqual(end(removing: 1, converting: 1, playing: nil), " The conversion of its audio stops.")
        XCTAssertEqual(end(removing: 1, converting: 0, playing: 0), " “Slipway” stops playing and closes.")
        XCTAssertEqual(end(removing: 1, converting: 0, open: [0], playing: 1), " “Slipway”, which is open, closes.")
        XCTAssertEqual(
            end(removing: 1, converting: 1, playing: 0), " “Slipway”, which is open, closes; the conversion of its audio stops."
        )
        XCTAssertEqual(end(removing: 3, converting: 1, playing: nil), " The conversion of the audio of 1 book stops.")
        XCTAssertEqual(
            end(removing: 3, converting: 2, playing: 2),
            " “Breakwater” stops playing and closes; the conversion of the audio of 2 books stops."
        )
        XCTAssertEqual(end(removing: 3, converting: 0, open: [0], playing: nil), " 1 open book closes.")
        XCTAssertEqual(end(removing: 2, converting: 0, open: [0, 1, 2], playing: nil), " 2 open books close.")
        XCTAssertEqual(
            end(removing: 3, converting: 1, open: [0, 1], playing: 2),
            " “Breakwater” stops playing and closes; 2 other open books close; the conversion of the audio of 1 book stops."
        )

        library.audioEditActivity.beginUse(of: books[0].id)
        defer { library.audioEditActivity.endUse(of: books[0].id) }
        XCTAssertEqual(end(removing: 1, converting: 0, playing: nil), " “Slipway”, which is open, closes.")
    }

    // MARK: - Support

    /// Deletes the package of `book` for good, as the removals here do.
    private static func delete(_ book: Book) throws {
        try FileManager.default.removeItem(at: book.tmbDirectory)
    }

    /// Removes `books` from the library of `world` as the listener's commands
    /// do, with a `look` at each as it goes, and shows a refusal.
    private func remove(_ books: [Book], from world: IntegrationWorld, look: @escaping @MainActor (Book) -> Void) async {
        var outcome: OperationOutcome?
        world.library.whenReadyForRemoval(of: books) {
            outcome = world.library.removeBooksAndDeleteReturningOutcome(books) { book in
                look(book)
                try Self.delete(book)
            }
        }
        let hasEnded = await eventually(timeout: 30) { outcome != nil }
        XCTAssertTrue(hasEnded, "The removal never came")
        if let outcome { world.library.presentFailure(of: outcome) }
    }

    /// Waits until the conversion of `book` is under way.
    private func waitUntilConverting(_ book: Book, in world: IntegrationWorld) async {
        let hasBegun = await eventually(timeout: 30) { world.library.oggConversion.underWay?.id == book.id }
        XCTAssertTrue(hasBegun, "The conversion of \(book.title) never began")
    }
}
