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

    /// Types `title`, `author` (when given), and `text` on the iPhone's
    /// screen, presses Add to Library, and lets the screen close, as the
    /// phone does; the book is then being made in `library`.
    @MainActor
    private func addBook(
        title: String,
        author: String? = nil,
        text: String,
        to library: LibraryViewModel
    ) throws {
        let hub = PhoneNewFromTextHub()
        hub.request(folderPath: folderPath, addsToReadingList: false)
        hub.showRequested()
        waitForMainQueueTurn()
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
        let first = try await library.saveRecording(
            take, encodedAudio: encoded, title: "Minutes", toFolder: destination, policy: .delete
        )
        for answer in [ImportDecisionAnswer.cancel, .keepBoth] {
            var result: Result<Book, Error>?
            var waiting = false
            Task { @MainActor in
                do {
                    let book = try await library.saveRecording(
                        take, encodedAudio: encoded, title: "Copy", toFolder: destination, policy: .deleteAfter(days: 1),
                        waitingForAnswer: { waiting = true }
                    )
                    result = .success(book)
                } catch {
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
