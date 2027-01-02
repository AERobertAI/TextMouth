import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// What the app does with a file or folder that a command in Terminal has it
/// import (FR132): the books that come in, what is asked and told on the way,
/// and that the file given stays as it is. Whatever fails, is declined or is
/// cancelled leaves nothing in the library.
///
/// The library is a model of the test's own in the tests' data folder. The
/// commands reach it through a socket in a temporary folder.
@MainActor
final class TerminalImportTests: XCTestCase, TerminalImportTesting {
    /// The tests' library index, put back after each test.
    private var sandbox: LibraryIndexSandbox?
    private var listener: AppChannelListener?
    private(set) var channel = FileManager.default.temporaryDirectory
    private(set) var sources = FileManager.default.temporaryDirectory
    let model = LibraryViewModel(initializeServices: false)
    let shelf = BookFolder(name: "Terminal \(UUID().uuidString.prefix(8))")

    override func setUp() async throws {
        sandbox = try LibraryIndexSandbox.capture()
        _ = cleanSharedFailureCenter()
        // What the user may have chosen for the app's own imports.
        useAfterImportingBehavior(.deleteAfterImport)
        keepDeletionsOutOfTheTrash()
        sources = try makeSandboxDirectory("terminal-import")
        channel = try TextPipelineFixtures.temporaryFolder(for: self).appendingPathComponent("Terminal", isDirectory: true)
        listener = AppChannelListener(in: channel) { [model] request, command in model.answer(request, of: command) }
        model.library = Library(folders: [shelf])
    }

    /// No question and no alert was left in the app, and nobody waits for it.
    override func tearDown() async throws {
        listener?.stop()
        let areOver = await eventually { ImportTalk.count.withLock { $0 } == 0 }
        XCTAssertTrue(areOver)
        XCTAssertTrue(model.importDecisions.isEmpty)
        XCTAssertFalse(model.showError, model.errorMessage ?? "")
        XCTAssertFalse(model.waitsForTerminal)
        XCTAssertEqual(model.importProgress.state, ImportProgressState())
        sandbox?.restore()
        try? FileManager.default.removeItem(at: shelfDirectory)
    }

    // MARK: - One File

    /// The command hears of the book once the list with it is on the disk. The
    /// file stays, though Settings delete what the app itself imports. The app
    /// says nothing aloud.
    func testAFileJoinsTheLibraryAndStaysAsItWas() async throws {
        let file = try text("Crates")
        let before = try Data(contentsOf: file)
        let spoken = try await recordingAnnouncementsWhileAwaiting {
            let news = try await importing(order(file))
            XCTAssertEqual(news, ["added Crates"])
        }
        let book = try XCTUnwrap(model.library.books.first)
        XCTAssertEqual(book.folderPath, shelf.fullPath)
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), before)
        XCTAssertEqual(try savedIDs(), [book.id])
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(spoken.announcements.map(\.message), [])
        assertOnlyListedPackages()
    }

    /// The same file again is asked about, before anything is copied. Nothing
    /// comes in without an answer; an option is one beforehand.
    func testAFileTheLibraryHasComesInAgainOnlyWhenAsked() async throws {
        let file = try text("Crates")
        _ = try await importing(order(file))
        let first = try XCTUnwrap(model.library.books.first)
        let asked = "asks about Crates, the same file: --keep-both, --replace"

        let declined = try await importing(order(file), .decline)
        XCTAssertEqual(declined, [asked, "Crates.txt, in-library, Crates, --keep-both, --replace"])
        XCTAssertEqual(model.library.books, [first])

        let kept = try await importing(order(file), .choose(.keepBoth))
        XCTAssertEqual(kept, [asked, "added Crates"])
        let keptAgain = try await importing(order(file, .keepBoth))
        XCTAssertEqual(keptAgain, ["added Crates"])
        XCTAssertEqual(Set(model.library.books.map(\.id)).count, 3)
        assertOnlyListedPackages()

        // In the place of a book, the copy keeps its ID.
        model.library.books = [first]
        let replaced = try await importing(order(file), .choose(.replace))
        XCTAssertEqual(replaced, [asked, "replaced Crates"])
        let replacedAgain = try await importing(order(file, .replace))
        XCTAssertEqual(replacedAgain, ["replaced Crates"])
        XCTAssertEqual(model.library.books.map(\.id), [first.id])
        XCTAssertNotEqual(model.library.books.first?.tmbDirectoryName, first.tmbDirectoryName)
        XCTAssertEqual(try savedIDs(), [first.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    /// A file that has changed since its book was made is another file. It
    /// takes the book's place only when asked to, with its new words.
    func testAChangedFileIsAskedAbout() async throws {
        let file = try text("Crates")
        _ = try await importing(order(file))
        let first = try XCTUnwrap(model.library.books.first)
        try Data("Forty crates now.".utf8).write(to: file)

        let news = try await importing(order(file), .choose(.replace))

        XCTAssertEqual(news, ["asks about Crates: --keep-both, --replace", "replaced Crates"])
        XCTAssertEqual(model.library.books.map(\.id), [first.id])
        XCTAssertEqual(try model.library.books.first.map { try String(contentsOf: $0.bookFileURL, encoding: .utf8) }, "Forty crates now.")
        assertOnlyListedPackages()
    }

    /// A book that is open stays, as it does for the app's own question. So
    /// does a file that lies in the package it would replace.
    func testWhatIsInUseIsNotReplaced() async throws {
        let file = try text("Crates")
        _ = try await importing(order(file))
        let book = try XCTUnwrap(model.library.books.first)

        model.audioEditActivity.setOpenInReader(book.id, true)
        let open = try await importing(order(file, .replace))
        XCTAssertEqual(open, ["Crates.txt, open, Crates"])
        model.audioEditActivity.setOpenInReader(book.id, false)

        let own = try await importing(order(book.bookFileURL, .replace))
        XCTAssertEqual(own, ["\(book.bookFileURL.lastPathComponent), in-library, Crates, --keep-both"])
        XCTAssertEqual(model.library.books, [book])
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.filePath))
        assertOnlyListedPackages()
    }

    /// A library folder in other capitals is the one that is there. One that
    /// isn't is refused before anything begins, and so is every import while
    /// the library is being moved.
    func testAnImportIsRefusedBeforeItBegins() async throws {
        let file = try text("Crates")
        var elsewhere = order(file)
        elsewhere.folder = "Cellar"
        let unknown = try await answer(to: .importItem(elsewhere))
        XCTAssertEqual(unknown, .refused(AppRefusal(code: .noFolder, words: "Your library has no folder called “Cellar”.")))
        XCTAssertEqual(model.library.folders, [shelf])

        let hold = try StorageBoundary.shared.holdWork(for: .movingDataDirectory)
        let held = try await answer(to: .importItem(order(file)))
        XCTAssertEqual(held, .refused(AppRefusal(
            code: .unavailable, words: StorageBusyError(reason: .movingDataDirectory).localizedDescription
        )))
        hold.release()
        XCTAssertEqual(model.library.books, [])

        elsewhere.folder = shelf.fullPath.lowercased()
        let news = try await importing(elsewhere)
        XCTAssertEqual(news, ["added Crates"])
        XCTAssertEqual(model.library.books.map(\.folderPath), [shelf.fullPath])
    }

    /// Without room for the library's list no book joins, and its copy goes
    /// again. So do all those of an archive. No other import begins until the
    /// list can be saved. Then the same import works.
    func testNoBookJoinsWithoutASavedList() async throws {
        let file = try text("Crates")
        for given in [file, try archive("Orders.zip", of: [file, text("Barrels")])] {
            let obstruction = try WriteObstruction.place(at: TextMouthPaths.libraryIndexFile)
            let news = try await importing(order(given))
            XCTAssertEqual(news, ["\(given.lastPathComponent), not-saved"])
            XCTAssertEqual(model.library.books, [])
            assertOnlyListedPackages()

            let next = try await answer(to: .importItem(order(given)))
            XCTAssertEqual(next, .refused(AppRefusal(code: .unavailable, words: model.reasonIndexWasNotSaved)))
            obstruction.clear()
            XCTAssertTrue(LibraryPersistenceService.saveAndWait(model.library))
        }

        let again = try await importing(order(file))
        XCTAssertEqual(again, ["added Crates"])
        XCTAssertEqual(try savedIDs(), model.library.books.map(\.id))
    }

    /// The whole way, from what is typed to the book in the library: two files,
    /// the same once more in a pipe and with an answer, and a name that isn't
    /// there.
    func testTheCommandAndTheAppTogether() throws {
        let files = try ["Crates", "Barrels"].map(text)
        let before = try files.map { try Data(contentsOf: $0) }
        /// Runs the command for `files`.
        func run(_ options: [String] = [], typing lines: [String?]? = nil) throws -> TMouthRun {
            let arguments = ["import", "--folder", shelf.fullPath.uppercased() + "/"] + options + files.map(\.path)
            let folder = try TextPipelineFixtures.temporaryFolder(for: self)
            return try runTMouth(arguments, listeningIn: folder, typing: lines) { [model] request, command in
                model.answer(request, of: command)
            }
        }
        let first = try run()
        let ids = model.library.books.map(\.id.uuidString)
        XCTAssertEqual(ids.count, 2)
        XCTAssertEqual(model.library.books.map(\.folderPath), [shelf.fullPath, shelf.fullPath])
        XCTAssertEqual(first.output, zip(["Crates", "Barrels"], ids).map { "Added “\($0)”.\n\($1)\n" }.joined())
        XCTAssertEqual(first.status, 0, first.errors)
        XCTAssertEqual(first.errors, "")

        XCTAssertEqual(try run(), TMouthRun(status: 1, errors: zip(["Crates", "Barrels"], ids)
            .map { "“\($0).txt” is already in your library, as “\($0)”.\n\($1)\n" }.joined()
            + "For a book that is in the library already, add --keep-both or --replace.\n"))
        XCTAssertEqual(model.library.books.map(\.id.uuidString), ids)

        let asked = try run(typing: ["r\n", "\n"])
        XCTAssertEqual(asked.status, 1)
        XCTAssertEqual(asked.output, "Replaced “Crates”.\n\(ids.first ?? "")\n")
        XCTAssertEqual(asked.questions.count, 2)
        XCTAssertEqual(Set(model.library.books.map(\.id.uuidString)), Set(ids))

        let both = try run(["--keep-both"])
        XCTAssertEqual(both.status, 0, both.errors)
        XCTAssertEqual(model.library.books.count, 4)
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, before)
        assertOnlyListedPackages()
    }

    // MARK: - Several Books in One

    /// An archive brings the books that are new, and names the others. An
    /// option brings in all of them.
    func testAnArchiveBringsWhatIsNew() async throws {
        let crates = try text("Crates"), barrels = try text("Barrels")
        _ = try await importing(order(crates))
        let first = try XCTUnwrap(model.library.books.first)
        let archive = try archive("Orders.zip", of: [crates, barrels])

        let news = try await importing(order(archive))
        XCTAssertEqual(news.sorted(), ["Crates.txt, in-library, Crates, --keep-both, --replace", "added Barrels"])
        let again = try await importing(order(archive, .replace))
        XCTAssertEqual(again.sorted(), ["replaced Barrels", "replaced Crates"])
        XCTAssertEqual(model.library.books.count, 2)
        XCTAssertNotNil(model.bookByID(first.id))
        let both = try await importing(order(archive, .keepBoth))
        XCTAssertEqual(both.sorted(), ["added Barrels", "added Crates"])
        XCTAssertEqual(model.library.books.count, 4)
        XCTAssertEqual(Set(try savedIDs()), Set(model.library.books.map(\.id)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path))
        assertOnlyListedPackages()
    }

    /// A folder with a book in a folder of its own and with single files is
    /// asked about, as in the app. Without an answer nothing comes in.
    func testAFolderAsksAboutItsSingleFiles() async throws {
        let folder = try DAISYPackageFixtures.writeFolder(
            DAISYPackageFixtures.entries(PublicationFolderFixtures.epub(), inFolder: "Almanac")
                .merging(["Kegs.txt": "Nine kegs."]) { first, _ in first },
            named: "Cellar", in: sources
        )
        let asked = "asks: --unpacked-books, --everything"
        let declined = try await importing(order(folder), .decline)
        XCTAssertEqual(declined, [asked, "Cellar, declined"])
        XCTAssertEqual(model.library.books, [])

        let book = "Tidal Almanac for Small Boats"
        let unpacked = try await importing(order(folder), .choose(.unpackedBooks))
        XCTAssertEqual(unpacked, [asked, "added \(book)"])
        let everything = try await importing(order(folder, .everything))
        XCTAssertEqual(everything.sorted(), ["Almanac, in-library, \(book), --keep-both, --replace", "added Kegs"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["Almanac", "Kegs.txt"])
        assertOnlyListedPackages()
    }

    /// A protected archive asks until its password fits, or there is none. The
    /// password isn't remembered.
    func testAProtectedArchiveAsksForItsPassword() async throws {
        let store = InMemoryCredentialStore()
        let restore = CredentialStores.use(store)
        defer { restore() }
        let archive = sources.appendingPathComponent("Locked.rar")
        let blocks = try ["Crates", "Barrels"].map {
            try RAR5Builder.encryptedFile("\($0).txt", data: Array("Twelve \($0).".utf8), password: "washers 11")
        }
        try Data(RAR5Builder.archive(blocks)).write(to: archive)
        let (first, second) = ("asks for the password: Locked.rar: ", "asks for the password: \(ProtectionWording.wrongPassword)")

        let declined = try await importing(order(archive), .password(Array("washers".utf8)), .decline)
        XCTAssertEqual(declined.first?.hasPrefix(first), true, "\(declined)")
        XCTAssertEqual(declined.dropFirst(), [second, "Locked.rar, declined"])
        XCTAssertEqual(model.library.books, [])

        let news = try await importing(order(archive), .password(Array("washers 11".utf8)))
        XCTAssertEqual(news.dropFirst().sorted(), ["added Barrels", "added Crates"])
        XCTAssertTrue(store.rememberedPasswords().isEmpty)
        assertOnlyListedPackages()
    }

    // MARK: - Cancelling

    /// Control-C, a Terminal window that is closed and Cancel in the Library
    /// window each end an import under way. Nothing of it stays.
    func testACancelledImportLeavesNothing() async throws {
        let file = try text("Crates")
        let queue = model.importOperationQueue
        defer { queue.stepObserver = nil }
        let ends: [(String, @MainActor (AppConnection) throws -> Void)] = [
            ("Control-C", { try $0.send(AppChannel.encode(ImportReply.cancel)) }),
            ("closed window", { $0.end() }),
            ("Cancel in the app", { [model] _ in model.cancelImports() })
        ]
        for (name, end) in ends {
            let gate = WorkGate()
            gate.arm()
            queue.stepObserver = { step, _ in
                guard step == .copying else { return }
                gate.pass()
                waitUntilImportIsCancelled()
            }
            let command = try await begin(order(file))
            let isCopying = await eventually { gate.wasReached }
            XCTAssertTrue(isCopying, name)
            try end(command)
            // The text is copied to its end all the same, as in the app.
            gate.release()
            if name != "closed window" {
                let news = try await hearAll(on: command) { _ in .decline }
                XCTAssertEqual(news, ["Crates.txt, cancelled"], name)
            }
            await waitForQueuedImports(in: model)
            XCTAssertEqual(model.library.books, [], name)
            assertOnlyListedPackages()
        }
        queue.stepObserver = nil
        let news = try await importing(order(file))
        XCTAssertEqual(news, ["added Crates"])
    }

    /// An import behind another says what it waits for. When its command goes,
    /// it never begins.
    func testAnImportCancelledInTheLineNeverBegins() async throws {
        let file = try text("Crates")
        let turn = DispatchSemaphore(value: 0)
        model.importOperationQueue.enqueue { _ = turn.wait(timeout: .now() + 30) }
        let command = try await begin(order(file))
        try command.send(AppChannel.encode(ImportReply.howFar))
        let waiting: ImportNews = try await hear(on: command)
        XCTAssertEqual(waiting, .progress(StorageWork.importing.waitingMessage))
        try command.send(AppChannel.encode(ImportReply.cancel))
        let news = try await hearAll(on: command) { _ in .decline }
        XCTAssertEqual(news, ["Crates.txt, cancelled"])

        turn.signal()
        await waitForQueuedImports(in: model)
        XCTAssertEqual(model.library.books, [])
        assertOnlyListedPackages()
    }

    /// The library can get the same book while the file is copied, as by a
    /// sync. The copy is there by then. It is marked while the question waits,
    /// so that an app which quits then doesn't list it at its next launch.
    func testACopyThatWaitsForItsAnswerIsMarked() async throws {
        let file = try text("Crates")
        _ = try await importing(order(file))
        let book = try XCTUnwrap(model.library.books.first)
        let queue = model.importOperationQueue
        queue.stepObserver = { [model] step, _ in
            if step == .copying { DispatchQueue.main.sync { model.library.books = [book] } }
        }
        defer { queue.stepObserver = nil }
        for (reply, end) in [(ImportReply.decline, "Crates.txt, in-library, Crates, --keep-both, --replace"),
                             (.cancel, "Crates.txt, cancelled"), (.choose(.keepBoth), "added Crates")] {
            model.library.books = []
            let news = try await hearAll(on: begin(order(file))) { [self] _ in
                XCTAssertTrue(model.waitsForTerminal)
                XCTAssertEqual(model.importProgress.state.message, TMouthWording.waitsForAnswer)
                let copies = packages().filter { $0 != book.tmbDirectoryName }
                XCTAssertEqual(copies.count, 1)
                for copy in copies {
                    XCTAssertTrue(DuplicateQuestionMarker.isHeld(by: shelfDirectory.appendingPathComponent(copy, isDirectory: true)))
                }
                return reply
            }
            XCTAssertEqual(news, ["asks about Crates, the same file: --keep-both, --replace", end])
            assertOnlyListedPackages()
        }
        XCTAssertEqual(model.library.books.count, 2)
        for book in model.library.books { XCTAssertFalse(DuplicateQuestionMarker.isHeld(by: book.tmbDirectory)) }
    }

    // MARK: - TextMouth Packages

    /// A package brings its book's ID along, so the library has it once, in
    /// the folder asked for.
    func testAPackageComesInOnce() async throws {
        let (book, copy) = try await package("Kegs")
        try FileManager.default.removeItem(at: book.tmbDirectory)
        model.library.books = []

        let news = try await importing(order(copy))
        XCTAssertEqual(news, ["added Kegs"])
        XCTAssertEqual(model.library.books.map(\.id), [book.id])
        XCTAssertEqual(model.library.books.map(\.folderPath), [shelf.fullPath])
        XCTAssertEqual(try savedIDs(), [book.id])
        for choices in [[], [ImportChoice.keepBoth], [.replace]] {
            var order = order(copy)
            order.choices = Set(choices)
            let again = try await importing(order)
            XCTAssertEqual(again, ["Kegs.tmb, in-library, Kegs"])
        }
        XCTAssertEqual(model.library.books.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
        assertOnlyListedPackages()
    }

    /// A package is known by its ID and its content. The file that its book was
    /// made from can be another book by now, and the package comes in beside it:
    /// there is no option that would bring it in otherwise.
    func testAPackageIsNotTakenForWhatItsFileHasBecome() async throws {
        let (book, copy) = try await package("Kegs")
        try FileManager.default.removeItem(at: book.tmbDirectory)
        model.library.books = []
        let file = try text("Kegs")
        try Data("Nine kegs are left.".utf8).write(to: file)
        let changed = try await importing(order(file))
        XCTAssertEqual(changed, ["added Kegs"])

        let news = try await importing(order(copy))
        XCTAssertEqual(news, ["added Kegs"])
        XCTAssertEqual(model.library.books.count, 2)
        XCTAssertEqual(model.library.books.last?.id, book.id)
        assertOnlyListedPackages()
    }

    /// Remove from Library Only keeps a book's package in the library's folder.
    /// An import takes it back where it is. When that fails, the package stays
    /// out of the library, and stays: it is all that the listener has of it.
    func testAPackageThatWasKeptIsTakenBackOrLeft() async throws {
        let (book, _) = try await package("Kegs")
        model.removeBooksFromLibraryOnly([book])
        LibraryPersistenceService.flushPendingSave()
        XCTAssertEqual(model.library.books, [])
        let marker = TextMouthPaths.removedFromLibraryMarkerPath(in: book.tmbDirectory)
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))

        let obstruction = try WriteObstruction.place(at: TextMouthPaths.libraryIndexFile)
        let refused = try await importing(order(book.tmbDirectory))
        XCTAssertEqual(refused, ["\(book.tmbDirectoryName), not-saved"])
        XCTAssertEqual(model.library.books, [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.filePath))
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))

        obstruction.clear()
        let news = try await importing(order(book.tmbDirectory))
        XCTAssertEqual(news, ["added Kegs"])
        XCTAssertEqual(model.library.books.map(\.id), [book.id])
        XCTAssertEqual(model.library.books.map(\.tmbDirectoryName), [book.tmbDirectoryName])
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
        assertOnlyListedPackages()
    }

    /// The shelf's folder holds the packages of the library's books and nothing
    /// else, not even a hidden half of one.
    private func assertOnlyListedPackages(line: UInt = #line) {
        XCTAssertEqual(packages(), listedPackages(), line: line)
    }
}
