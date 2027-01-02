import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// What the TextMouth that runs answers to a command in Terminal (FR132):
/// which books a name stands for, what a removal would do, and the removal,
/// on exactly the terms the listener agreed to.
///
/// The library is a model of the test's own in the tests' data folder, and a
/// temporary folder stands in for the Trash, so nothing reaches the real one.
@MainActor
final class AppRequestTests: XCTestCase {
    /// The tests' library index, put back after each test.
    private var sandbox: LibraryIndexSandbox?
    /// What stands in for the Trash.
    private var bin = FileManager.default.temporaryDirectory
    private var model = LibraryViewModel(initializeServices: false)

    override func setUp() async throws {
        sandbox = try LibraryIndexSandbox.capture()
        bin = try TextPipelineFixtures.temporaryFolder(for: self)
        _ = cleanSharedFailureCenter()
    }

    override func tearDown() async throws {
        sandbox?.restore()
    }

    // MARK: - Finding Books

    /// A name is an ID or a whole title, in capitals or not and with any
    /// kind of apostrophe. Every book it fits comes back, so that the
    /// command can refuse a title that several have.
    func testANameStandsForTheBookWithThatIDOrEveryBookWithThatTitle() {
        let ledger = book("The Baker’s Ledger", author: "Ana Ruiz"), first = book("Crates"), second = book("CRATES")
        model.library = Library(books: [ledger, first, second])

        let answer = reply(to: .findBooks(["the baker's ledger", "crates", first.id.uuidString.lowercased(), "Crate", UUID().uuidString]))

        XCTAssertEqual(answer, .found([[FoundBook(ledger)], [FoundBook(first), FoundBook(second)], [FoundBook(first)], [], []]))
        XCTAssertEqual(FoundBook(ledger).titleAndAuthor, "The Baker’s Ledger, Ana Ruiz")
        XCTAssertEqual(FoundBook(first).titleAndAuthor, "Crates", "an unknown author isn't named")
    }

    /// Two books can share their title and first author. The command's list
    /// and its question name the authors as the Library's rows do, so that
    /// the listener hears which of them goes, and not by its ID alone (B410).
    func testALaterAuthorTellsTwoBooksApart() throws {
        let first = try packagedBook("Crates", author: "Ana Ruiz", and: ["Jo Duval"])
        let second = try packagedBook("Crates", author: "Ana Ruiz", and: ["Lars Lund", "Omar Haddad"])

        XCTAssertEqual(reply(to: .findBooks(["Crates"])), .found([[FoundBook(first), FoundBook(second)]]))
        XCTAssertEqual(
            [first, second].map { FoundBook($0).titleAndAuthor },
            ["Crates, Ana Ruiz and Jo Duval", "Crates, Ana Ruiz, Lars Lund, and 1 more"]
        )
        for (book, named) in [(first, "“Crates, Ana Ruiz and Jo Duval” "), (second, "“Crates, Ana Ruiz, Lars Lund, and 1 more” ")] {
            let question = try offered(book, .moveToTrash).question
            XCTAssertTrue(question.hasPrefix(named), question)
        }
        XCTAssertEqual(try remove(second, .deletePermanently), .removed(.deletePermanently, report: "Deleted “Crates” permanently."))
        assertGone(second)
        assertStays(first)
    }

    /// A book with a password names its first author alone, as its row does.
    /// That holds as soon as the protected file is there, while the row
    /// still lists the authors of the plain one.
    func testAProtectedBookNamesItsFirstAuthorAlone() throws {
        let book = try packagedBook("Crates", author: "Ana Ruiz", and: ["Jo Duval"])
        let wrapped = try BookProtection.apply(.protect(Secret("washers 11")), to: book).book
        addTeardownBlock { [id = book.id, files = [book.bookFileURL, wrapped.bookFileURL]] in
            PasswordChangeJournal.finish(id)
            files.forEach(ProtectionDetector.forget)
        }

        for (state, row) in [("before its row knows", book), ("afterwards", wrapped)] {
            model.library.books = [row]
            XCTAssertEqual(FoundBook(row).titleAndAuthor, "Crates, Ana Ruiz", state)
            let question = try offered(row, .moveToTrash).question
            XCTAssertTrue(question.hasPrefix("“Crates, Ana Ruiz” "), "\(state): \(question)")
        }
    }

    /// A file that lies only in the cloud can't tell whether it has a
    /// password, and nor can a folder. So its book names its first author
    /// alone, as `tmouth list` does.
    func testABookOnlyInTheCloudNamesItsFirstAuthorAlone() throws {
        let book = try packagedBook("Crates", author: "Ana Ruiz", and: ["Jo Duval"])
        for away in [book.tmbDirectory, book.bookFileURL] {
            XCTAssertEqual(FoundBook(book) { $0 == away }.titleAndAuthor, "Crates, Ana Ruiz", away.lastPathComponent)
        }
        XCTAssertEqual(FoundBook(book).titleAndAuthor, "Crates, Ana Ruiz and Jo Duval")
    }

    /// While the library's files still come from the cloud, the command is
    /// told to ask again. One that is away says why.
    func testALibraryThatIsNotHereAnswersNothing() {
        model.noteDataDirectoryUnavailable(.gettingFromCloud(nil, folder: "Library", files: ["library.json"]))
        XCTAssertEqual(reply(to: .findBooks(["Crates"])), .notYet)

        let away = DataDirectoryUnavailability.folderMissing(folder: "Library")
        model.noteDataDirectoryUnavailable(away)
        XCTAssertEqual(reply(to: .findBooks(["Crates"])), .refused(AppRefusal(code: .unavailable, words: away.explanation)))
    }

    /// A private book is read outside the library. No command finds it, by
    /// its title or its ID, and none opens or removes it, should it know the
    /// ID all the same: neither one that strayed into the library's list nor
    /// one in the private list of its reader.
    func testAPrivateBookIsOutOfACommandsReach() throws {
        let home = try LibraryHome.temporary()
        let folder = try XCTUnwrap(home.directory)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let hidden = Book(title: "Diary", format: .txt, filePath: "/tmp/diary.txt", md5Hash: "diary", home: home)
        model.library.books = [book("Crates"), hidden]
        let reader = LibraryViewModel(home: home)
        reader.library.books = [hidden]

        for asked in [model, reader] {
            model = asked
            let books = asked.library.books
            XCTAssertTrue(books.contains(hidden))
            XCTAssertEqual(reply(to: .findBooks(["Diary", hidden.id.uuidString])), .found([[], []]))
            asked.readerOpener = { _ in XCTFail("opened a private book") }
            XCTAssertEqual(reply(to: .openBook(hidden.id)), .refused(Self.goneBook))
            for way in RemovalMode.allCases {
                let offer = RemovalOffer(book: FoundBook(hidden), way: way, question: "Remove it?")
                for request in [AppRequest.offerRemoval(of: offer.book, way), .removeBook(offer)] {
                    guard case .refused = reply(to: request) else { return XCTFail("\(request)") }
                }
            }
            XCTAssertEqual(asked.library.books, books)
        }
    }

    /// An ID that two rows of a damaged list hold would take both along.
    func testAnIDOfTwoRowsRemovesNeither() throws {
        let first = try packagedBook("Crates"), second = try packagedBook("Barrels").withID(first.id)
        model.library.books = [first, second]
        XCTAssertEqual(reply(to: .findBooks([first.id.uuidString])), .found([[FoundBook(first), FoundBook(second)]]))
        for row in [first, second] {
            XCTAssertEqual(
                reply(to: .offerRemoval(of: FoundBook(row), .moveToTrash)),
                .refused(AppRefusal(code: .changed, words: row.title + ": " + RemovalText.libraryChanged))
            )
        }
    }

    // MARK: - Opening a Book

    /// The refusal for a book that has gone.
    private static let goneBook = AppRefusal(code: .changed, words: "The book is no longer in the library.")

    /// A book opens in its reader, also one that is open already. What can't
    /// open now opens nothing: a book that has gone, one of a library that is
    /// moved, repaired or away, and one that the command no longer waits for.
    func testABookOpensInItsReader() throws {
        let crates = book("Crates")
        model.library.books = [crates, book("Barrels")]
        let opened = OpenedBooks(recordingFor: model)
        XCTAssertEqual(reply(to: .openBook(crates.id)), .opened)
        model.audioEditActivity.setOpenInReader(crates.id, true)
        XCTAssertEqual(reply(to: .openBook(crates.id)), .opened)
        model.audioEditActivity.setOpenInReader(crates.id, false)
        XCTAssertEqual(opened.ids, [crates.id, crates.id])

        XCTAssertEqual(reply(to: .openBook(UUID())), .refused(Self.goneBook))
        XCTAssertEqual(model.answer(.openBook(crates.id), trash: putInBin, isWanted: { false }), .notYet)
        for reason in [StorageHoldReason.movingDataDirectory, .rebuildingDirectory] {
            let hold = try StorageBoundary.shared.holdWork(for: reason)
            let words = StorageBusyError(reason: reason).localizedDescription
            XCTAssertEqual(reply(to: .openBook(crates.id)), .refused(AppRefusal(code: .unavailable, words: words)))
            hold.release()
        }
        model.noteDataDirectoryUnavailable(.gettingFromCloud(nil, folder: "Library", files: ["library.json"]))
        XCTAssertEqual(reply(to: .openBook(crates.id)), .notYet)
        XCTAssertEqual(opened.ids, [crates.id, crates.id])
    }

    // MARK: - The Question

    /// The question is the app's own, naming the title and the author, and
    /// asking it changes nothing.
    func testTheQuestionSaysWhatTheAppsOwnSays() throws {
        let book = try packagedBook("Crates", author: "Ana Ruiz")
        for way in RemovalMode.allCases {
            let offer = try offered(book, way)
            XCTAssertEqual(offer, RemovalOffer(
                book: FoundBook(book), way: way,
                question: RemovalWording(way, count: 1, title: "Crates, Ana Ruiz").confirmationMessage
            ))
        }
        XCTAssertEqual(
            try offered(book, .moveToTrash).question,
            "“Crates, Ana Ruiz” will be removed from the library. "
                + "Its files go to the Trash, where you can recover them until the Trash is emptied."
        )
        assertStays(book)
    }

    // MARK: - The Removal

    /// The way the listener asked for is the way the files go. The setting
    /// "Move to Trash instead of deleting" says the opposite each time.
    func testTheFilesGoTheWayThatWasAskedFor() throws {
        let trashed = try packagedBook("Crates"), deleted = try packagedBook("Barrels"), kept = try packagedBook("Sacks")

        try withTrashPreference(movesToTrash: false) {
            XCTAssertEqual(try remove(trashed, .moveToTrash), .removed(.moveToTrash, report: "Moved “Crates” to the Trash."))
        }
        assertGone(trashed)
        XCTAssertEqual(contents(of: bin), [trashed.tmbDirectoryName])

        try withTrashPreference(movesToTrash: true) {
            XCTAssertEqual(
                try remove(deleted, .deletePermanently), .removed(.deletePermanently, report: "Deleted “Barrels” permanently.")
            )
        }
        assertGone(deleted)
        XCTAssertEqual(contents(of: bin), [trashed.tmbDirectoryName], "what is deleted for good isn't in the Trash")

        XCTAssertEqual(try remove(kept, .keepFiles), .removed(
            .keepFiles, report: "Removed “Sacks” from the library. Its files stay in the TextMouth library folder."
        ))
        XCTAssertNil(model.bookByID(kept.id))
        XCTAssertFalse(isInSavedIndex(kept))
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.filePath))
        XCTAssertTrue(RemovedFromLibraryMarker.retires(kept), "the next launch must not bring it back")
    }

    /// Where the Trash refuses, nothing is deleted in its place: the book
    /// stays, with its files, and the command says that it does. The same
    /// goes for a Trash that only claims to have taken them.
    func testAFailedTrashIsAFailureAndDeletesNothing() throws {
        let book = try packagedBook("Crates")
        let agreed = try offered(book, .moveToTrash)
        /// The refusal that gives `reason`, after what it means for the book.
        func stays(_ title: String, _ reason: String) -> AppAnswer {
            .refused(AppRefusal(
                code: .failed, words: "This book could not be moved to the Trash and remains in the library:\n\(title): \(reason)"
            ))
        }

        XCTAssertEqual(reply(to: .removeBook(agreed)) { _ in throw WriteRefused() }, stays("Crates", "The volume is read-only."))
        assertStays(book)
        XCTAssertEqual(reply(to: .removeBook(agreed)) { $0 }, stays("Crates", TMouthWording.failed))
        assertStays(book)

        // Files that have gone, but not to where the Trash says or to nobody
        // knows where: the book keeps its row, and in it the listener's place.
        for (title, place) in [("Barrels", nil), ("Sacks", bin.appendingPathComponent("Nowhere.tmb"))] as [(String, URL?)] {
            let lost = try packagedBook(title)
            let answer = reply(to: .removeBook(try offered(lost, .moveToTrash))) { url in
                try FileManager.default.removeItem(at: url)
                return place
            }
            XCTAssertEqual(answer, stays(title, TMouthWording.failed))
            XCTAssertEqual(model.bookByID(lost.id), lost)
            XCTAssertTrue(isInSavedIndex(lost))
        }
    }

    /// A package that another book uses too stays with that book, and the
    /// question and the report say so. The last one takes the files along.
    func testFilesOfTwoBooksGoWithTheLastOne() throws {
        let first = try packagedBook("Crates")
        let second = first.withID(UUID())
        model.library.books.append(second)

        let question = try offered(first, .deletePermanently).question
        XCTAssertTrue(question.contains(RemovalText.filesStay(title: "Crates")), question)
        XCTAssertFalse(question.contains(RemovalMode.deletePermanently.filesSentence(plural: false)), question)
        XCTAssertEqual(try remove(first, .deletePermanently), .removed(
            .keepFiles, report: "Removed “Crates” from the library. " + RemovalText.filesAreShared
        ))
        XCTAssertEqual(model.library.books.map(\.id), [second.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.filePath))

        XCTAssertEqual(
            try remove(second, .deletePermanently), .removed(.deletePermanently, report: "Deleted “Crates” permanently.")
        )
        assertGone(second)
    }

    /// A book whose files were gone already leaves the library, and nothing
    /// is said to be moved.
    func testMissingFilesAreNotSaidToBeMoved() throws {
        let book = try packagedBook("Crates")
        try FileManager.default.removeItem(at: book.tmbDirectory)

        let answer = reply(to: .removeBook(try offered(book, .moveToTrash))) { url in
            XCTFail("moved \(url.lastPathComponent)")
            return nil
        }

        XCTAssertEqual(answer, .removed(.keepFiles, report: "Removed “Crates” from the library."))
        assertGone(book)
    }

    /// For a command that gave up meanwhile, nothing is removed any more.
    func testACommandThatGaveUpRemovesNothing() throws {
        let book = try packagedBook("Crates")
        let agreed = try offered(book, .deletePermanently)
        XCTAssertEqual(model.answer(.removeBook(agreed), trash: putInBin, isWanted: { false }), .notYet)
        assertStays(book)
    }

    // MARK: - What Keeps a Book

    /// Whatever has a book open or works on it keeps it, for the question
    /// and for the answer alike, and nothing is closed or stopped.
    func testABookInUseStays() throws {
        let book = try packagedBook("Crates")
        let agreed = try offered(book, .moveToTrash)
        model.readerCloser = { _ in XCTFail("closed the reader") }
        let transcribing = TranscribedBooks.shared.transcribingBookID
        defer { TranscribedBooks.shared.setTranscribing(transcribing) }
        let open = "Crates: It is open in a reader. Close it, then try again."
        let busy = "Crates: " + RecentlyDeletedWording.busy
        let transcribed = TranscriptionError.busy("Crates").localizedDescription
        let sessions = BookTextEditSessions()
        model.textEditSessions = sessions
        let edit = BookTextEditSessions.Session(
            baseline: BookTextBaseline(source: nil, cache: TranscriptFixtures.fingerprint()), report: { _, _ in }
        )
        let uses: [(name: String, code: AppRefusal.Code, words: String, begin: () -> Void, end: () -> Void)] = [
            ("open", .open, open, { self.model.audioEditActivity.setOpenInReader(book.id, true) },
             { self.model.audioEditActivity.setOpenInReader(book.id, false) }),
            ("playing", .open, open, { self.model.playingBookID = { book.id } }, { self.model.playingBookID = { nil } }),
            ("audio editor", .busy, busy, { self.model.audioEditActivity.beginUse(of: book.id) },
             { self.model.audioEditActivity.endUse(of: book.id) }),
            ("unsaved edits", .busy, busy, { self.model.unsavedEditsReview = { _ in { XCTFail("asked in the app"); return true } } },
             { self.model.unsavedEditsReview = { _ in nil } }),
            ("Edit Text", .busy, busy, { sessions.begin(book.id, edit) }, { sessions.end(book.id) }),
            ("transcription", .busy, transcribed, { TranscribedBooks.shared.setTranscribing(book.id) },
             { TranscribedBooks.shared.setTranscribing(nil) }),
            ("text read again", .busy, TextRereadWork.encoding.refusal(bookTitle: "Crates"),
             { self.model.booksBeingReadAgain = [book.id] }, { self.model.booksBeingReadAgain = [] }),
            ("web reload", .busy, busy, { self.model.reloadingWebBooks = [book.id] }, { self.model.reloadingWebBooks = [] }),
            // Also while it waits its turn in the pass at launch, which nobody asked for.
            ("conversion", .busy, "Crates: " + ReaderOggWording.beingConverted,
             { self.model.oggConversion.enqueue(bookID: book.id, asked: false) { .cancelled } },
             { _ = self.model.oggConversion.cancel(book.id) }),
        ]
        for use in uses {
            use.begin()
            for request in [AppRequest.offerRemoval(of: FoundBook(book), .moveToTrash), .removeBook(agreed)] {
                XCTAssertEqual(reply(to: request), .refused(AppRefusal(code: use.code, words: use.words)), use.name)
            }
            use.end()
            assertStays(book)
        }
        XCTAssertEqual(try offered(book, .moveToTrash), agreed, "every use has ended")
    }

    /// So does one whose pictures are being described, until the last of the
    /// descriptions is saved: they go into its package.
    func testABookWhosePicturesAreDescribedStays() async throws {
        let book = try packagedBook("Crates")
        let agreed = try offered(book, .moveToTrash)
        let refused = AppAnswer.refused(AppRefusal(code: .busy, words: "Crates: " + PictureWording.waitForDescriptions))
        let ended = await PictureDescriptionJobs.shared.run(book.id) { [self] in
            XCTAssertEqual(reply(to: .offerRemoval(of: agreed.book, agreed.way)), refused)
            XCTAssertEqual(reply(to: .removeBook(agreed)), refused)
            return "saved"
        }
        XCTAssertEqual(ended, "saved")
        assertStays(book)
        XCTAssertEqual(try offered(book, .moveToTrash), agreed)
    }

    /// An episode or article belongs to its feed.
    func testAFeedsItemStays() {
        var item = book("Dispatch")
        item.feedLink = FeedBookLink(feedID: UUID(), itemID: "dispatch")
        model.library = Library(books: [item])
        XCTAssertEqual(
            reply(to: .offerRemoval(of: FoundBook(item), .keepFiles)),
            .refused(AppRefusal(code: .feedItem, words: "Dispatch: " + FeedItemPackageError.staysInItsFeed.localizedDescription))
        )
    }

    /// Nothing is removed while the library is moved or repaired, nor while
    /// its list can't be saved: the book would come back without its files.
    /// None is asked about then either.
    func testNothingGoesWhileTheLibraryCanNotChange() throws {
        let book = try packagedBook("Crates")
        let agreed = try offered(book, .deletePermanently)

        for reason in [StorageHoldReason.movingDataDirectory, .rebuildingDirectory, .movingBooksBetweenFolders] {
            let hold = try StorageBoundary.shared.holdWork(for: reason)
            let words = StorageBusyError(reason: reason).localizedDescription
            XCTAssertEqual(reply(to: .offerRemoval(of: agreed.book, agreed.way)), .refused(AppRefusal(code: .unavailable, words: words)))
            XCTAssertEqual(reply(to: .removeBook(agreed)), .refused(AppRefusal(code: .unavailable, words: words)))
            hold.release()
        }
        // While a list that couldn't be read is repaired, nobody knows which
        // other books use the files.
        model.indexRecovery = LibraryIndexRecovery(failure: LibraryIndexReadFailure(
            indexURL: TextMouthPaths.libraryIndexFile, quarantineURL: nil, error: CocoaError(.fileReadCorruptFile), byteCount: 0
        ))
        XCTAssertEqual(
            reply(to: .removeBook(agreed)), .refused(AppRefusal(code: .unavailable, words: model.reasonIndexWasNotSaved))
        )
        model.indexRecovery = nil
        assertStays(book)

        // A change of the list couldn't be saved, and still can't.
        let obstruction = try WriteObstruction.place(at: TextMouthPaths.libraryIndexFile)
        defer { obstruction.clear() }
        model.library.books.append(self.book("Barrels"))
        XCTAssertFalse(LibraryPersistenceService.saveAndWait(model.library))
        for request in [AppRequest.offerRemoval(of: agreed.book, agreed.way), .removeBook(agreed)] {
            XCTAssertEqual(reply(to: request), .refused(AppRefusal(code: .unavailable, words: model.reasonIndexWasNotSaved)))
        }
        XCTAssertEqual(model.bookByID(book.id), book)
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.filePath))

        // As soon as it can, the book goes.
        obstruction.clear()
        XCTAssertEqual(reply(to: .removeBook(agreed)), .removed(.deletePermanently, report: "Deleted “Crates” permanently."))
        XCTAssertFalse(isInSavedIndex(book))
    }

    /// The disk can fail between the files' going and the list's saving.
    /// That is no success, though the files have gone, and the listener
    /// hears where they are before why the list isn't saved. TextMouth shows
    /// its library without the book, says in its window that changes are
    /// unsaved, and is done as soon as the list can be saved.
    func testAListThatCanNotBeSavedAfterwardsIsNoSuccess() throws {
        let book = try packagedBook("Crates")
        let agreed = try offered(book, .moveToTrash)
        var obstruction: WriteObstruction?
        defer { obstruction?.clear() }

        let answer = reply(to: .removeBook(agreed)) { [self] url in
            obstruction = try WriteObstruction.place(at: TextMouthPaths.libraryIndexFile)
            return try putInBin(url)
        }

        XCTAssertEqual(answer, .refused(AppRefusal(
            code: .notSaved, words: "Moved “Crates” to the Trash. " + model.reasonIndexWasNotSaved
        )))
        XCTAssertEqual(contents(of: bin), [book.tmbDirectoryName])
        XCTAssertNil(model.bookByID(book.id))
        XCTAssertTrue(PersistenceFailureCenter.shared.unsavedFailures().contains { $0.key == .libraryIndex })
        obstruction?.clear()
        XCTAssertTrue(isInSavedIndex(book), "the old list keeps the book, with its place")
        PersistenceFailureCenter.shared.retryUnsavedChanges()
        XCTAssertFalse(isInSavedIndex(book))
        XCTAssertFalse(PersistenceFailureCenter.shared.hasUnsavedChanges)
    }

    /// The book must still be the one the listener was asked about, to the
    /// letter: its title, its author, its package, and what becomes of its
    /// files. Otherwise nothing is removed.
    func testOnlyWhatWasOfferedIsRemoved() throws {
        let book = try packagedBook("Crates", author: "Ana Ruiz")
        let agreed = try offered(book, .deletePermanently)
        let changed = AppAnswer.refused(AppRefusal(code: .changed, words: "Crates: " + RemovalText.libraryChanged))
        var renamed = book, credited = book, joined = book, moved = book, replaced = book
        renamed.title = "Crates, Revised"
        credited.author = "Ana Ruiz and Omar Haddad"
        joined.details.authors = ["Ana Ruiz", "Jo Duval"]
        moved.folderPath = "Orders"
        replaced.tmbDirectoryName = "Another.tmb"

        for (what, books) in [("title", [renamed]), ("author", [credited]), ("second author", [joined]), ("folder", [moved]), ("package", [replaced]),
                              ("a second book in its package", [book, book.withID(UUID())]), ("no book", [])] {
            model.library.books = books
            XCTAssertEqual(reply(to: .removeBook(agreed)), changed, what)
            XCTAssertEqual(model.library.books, books, what)
        }
        model.library.books = [book]
        // Another way or question under the same ID was never offered.
        for forged in [RemovalOffer(book: agreed.book, way: .moveToTrash, question: agreed.question),
                       RemovalOffer(book: agreed.book, way: agreed.way, question: "Really?")] {
            XCTAssertEqual(reply(to: .removeBook(forged)), changed)
        }
        assertStays(book)
        // The second of two commands about one book comes too late.
        XCTAssertEqual(reply(to: .removeBook(agreed)), .removed(.deletePermanently, report: "Deleted “Crates” permanently."))
        XCTAssertEqual(reply(to: .removeBook(agreed)), changed)
    }

    // MARK: - Fixtures

    /// A book without files.
    private func book(_ title: String, author: String = "Unknown") -> Book {
        Book(title: title, author: author, format: .txt, filePath: "/tmp/\(UUID().uuidString).txt", md5Hash: UUID().uuidString)
    }

    /// A book with a package of its own, in the model and its saved list.
    /// - Parameter others: The authors named after the first.
    private func packagedBook(_ title: String, author: String = "Unknown", and others: [String] = []) throws -> Book {
        var book = try makePackagedBook(title)
        book.author = author
        if !others.isEmpty { book.details.authors = [author] + others }
        model.library.books.append(book)
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(model.library))
        return book
    }

    /// Moves `url` where the real Trash would be, and says where it is there.
    private func putInBin(_ url: URL) throws -> URL? {
        let place = bin.appendingPathComponent(url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: place)
        return place
    }

    /// The model's answer to `request`, with `trash` for the Trash.
    private func reply(to request: AppRequest, trash: ((URL) throws -> URL?)? = nil) -> AppAnswer {
        model.answer(request, trash: trash ?? putInBin, isWanted: { true })
    }

    /// What the model offers for `book`.
    private func offered(_ book: Book, _ way: RemovalMode, line: UInt = #line) throws -> RemovalOffer {
        let answer = reply(to: .offerRemoval(of: FoundBook(book), way))
        guard case .offered(let offer) = answer else {
            XCTFail("\(answer)", line: line)
            throw CancellationError()
        }
        return offer
    }

    /// The model's answer when the listener agrees at once.
    private func remove(_ book: Book, _ way: RemovalMode) throws -> AppAnswer {
        reply(to: .removeBook(try offered(book, way)))
    }

    /// The names of what is in `folder`.
    private func contents(of folder: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    }

    /// Whether library.json lists `book`.
    private func isInSavedIndex(_ book: Book) -> Bool {
        (try? String(contentsOf: TextMouthPaths.libraryIndexFile, encoding: .utf8))?.contains(book.id.uuidString) == true
    }

    /// `book` is in the library as it was, with its files.
    private func assertStays(_ book: Book, line: UInt = #line) {
        XCTAssertEqual(model.bookByID(book.id), book, line: line)
        XCTAssertTrue(isInSavedIndex(book), "not in library.json", line: line)
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.filePath), "its file has gone", line: line)
        XCTAssertEqual(contents(of: bin), [], "something is in the Trash", line: line)
        XCTAssertFalse(model.showError, model.errorMessage ?? "", line: line)
    }

    /// `book` is out of the library and of library.json, and its package is
    /// no longer in the library's folder.
    private func assertGone(_ book: Book, line: UInt = #line) {
        XCTAssertNil(model.bookByID(book.id), line: line)
        XCTAssertFalse(isInSavedIndex(book), "still in library.json", line: line)
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.tmbDirectory.path), "its package is still there", line: line)
        XCTAssertFalse(model.showError, model.errorMessage ?? "", line: line)
    }
}
