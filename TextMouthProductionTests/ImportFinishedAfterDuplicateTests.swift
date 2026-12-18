import XCTest
@testable import TextMouth

/// "Finished importing …" is said once the book is in the library, never
/// before a duplicate's question is answered and never when the answer is to
/// skip the copy (B69).
///
/// The sentence used to be said as the import ended, before the library
/// asked whether to keep a copy of a book it already held, so a person who
/// then discarded the copy had heard that a book was imported when none was.
/// Both ways of importing one book are tested, a file and text typed in
/// (New from Text), since both end in the same question.
///
/// Shared with the iPhone's unit bundle. Each test imports into a library
/// folder of its own in the hosted tests' isolated library, with the
/// library index put back afterwards; a clock that moves a minute at each
/// reading makes every import run long, so the Mac says its end as the
/// iPhone does, and the announcements are recorded, never spoken.
@MainActor
final class ImportFinishedAfterDuplicateTests: XCTestCase {

    /// The hosted test root's library index, put back after each test.
    private var sandbox: LibraryIndexSandbox?
    /// The library folder this test imports into, removed when it ends.
    private let folderPath = "Finished After Duplicate \(UUID().uuidString.prefix(8))"
    /// The poster that was in place, put back when the test ends.
    private var previousPoster: VoiceOverAnnouncer.Poster?
    /// What was announced, each with how many books the library held as it
    /// was said, in order.
    private var heard: [(words: String, booksInLibrary: Int)] = []
    /// The library model under test, inert: it starts no services, so only
    /// the imports under test run.
    private let model = LibraryViewModel(initializeServices: false)

    override func setUp() async throws {
        sandbox = try LibraryIndexSandbox.capture()
        keepDeletionsOutOfTheTrash()
        useAfterImportingBehavior(.keepOriginal)
        model.library = Library()
        // Every reading of the clock is a minute later than the last, so an
        // import has run long by the time it ends.
        var seconds: TimeInterval = 0
        model.importProgress.now = {
            seconds += 60
            return Date(timeIntervalSince1970: seconds)
        }
        previousPoster = VoiceOverAnnouncer.poster
        VoiceOverAnnouncer.poster = { [weak self] announcement, _ in
            guard let self else { return }
            heard.append((announcement.message, model.library.books.count))
        }
    }

    override func tearDown() async throws {
        // Optional: tear-down also runs when set-up failed partway.
        if let previousPoster { VoiceOverAnnouncer.poster = previousPoster }
        sandbox?.restore()
        try? FileManager.default.removeItem(at: TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true))
    }

    // MARK: - The Book Is In

    /// A new book made from typed text says it finished importing once, with
    /// the book already in the library.
    func testANewBookFromTextSaysItFinishedOnceTheBookIsIn() {
        makeBookFromText("Deck Notes")

        XCTAssertEqual(heard.map(\.words), [ImportProgressWording.finished(book: "Deck Notes")])
        XCTAssertEqual(heard.map(\.booksInLibrary), [1], "the book was not in the library when its end was said")
        XCTAssertTrue(model.importDecisions.isEmpty)
    }

    /// A new file says it finished importing once, with the book already in
    /// the library.
    func testANewFileSaysItFinishedOnceTheBookIsIn() throws {
        try importFile("Atlas of Tides")

        XCTAssertEqual(heard.map(\.words), [ImportProgressWording.finished(book: "Atlas of Tides.txt")])
        XCTAssertEqual(heard.map(\.booksInLibrary), [1], "the book was not in the library when its end was said")
    }

    // MARK: - A Duplicate Skipped

    /// A copy of a book the library holds waits for its answer in silence,
    /// and discarding it (Skip) leaves the library as it was, and says
    /// nothing of finishing an import, for text typed in and for a file.
    func testASkippedDuplicateSaysNothing() throws {
        makeBookFromText("Deck Notes")
        try importFile("Atlas of Tides")
        heard = []

        makeBookFromText("Deck Notes")
        XCTAssertEqual(model.importDecisions.waiting.count, 1, "the copy was not asked about")
        try importFile("Atlas of Tides")
        XCTAssertEqual(model.importDecisions.waiting.count, 2, "the file's copy was not asked about")
        XCTAssertTrue(heard.isEmpty, "an import's end was said before its question was answered: \(heard.map(\.words))")

        XCTAssertTrue(model.answerCurrentImportDecision(.cancel).succeeded)
        XCTAssertTrue(model.answerCurrentImportDecision(.cancel).succeeded)

        XCTAssertTrue(model.importDecisions.isEmpty)
        XCTAssertEqual(model.library.books.count, 2, "a skipped copy joined the library")
        XCTAssertTrue(heard.isEmpty, "a skipped copy said it finished importing: \(heard.map(\.words))")
    }

    // MARK: - A Duplicate Kept

    /// Add Anyway (Keep Both) says the import finished once, as the copy
    /// joins the library, and not before: not as the question is asked.
    func testAKeptDuplicateSaysItFinishedOnceAfterTheCopyIsIn() throws {
        makeBookFromText("Deck Notes")
        try importFile("Atlas of Tides")
        heard = []
        makeBookFromText("Deck Notes")
        try importFile("Atlas of Tides")
        XCTAssertTrue(heard.isEmpty, "an import's end was said before its question was answered")

        XCTAssertTrue(model.answerCurrentImportDecision(.keepBoth).succeeded)
        XCTAssertEqual(heard.map(\.words), [ImportProgressWording.finished(book: "Deck Notes")])
        XCTAssertEqual(heard.map(\.booksInLibrary), [3], "the copy was not in the library when its end was said")

        XCTAssertTrue(model.answerCurrentImportDecision(.keepBoth).succeeded)
        XCTAssertEqual(
            heard.map(\.words),
            [ImportProgressWording.finished(book: "Deck Notes"), ImportProgressWording.finished(book: "Atlas of Tides.txt")],
            "each kept copy says its own end, once"
        )
        XCTAssertEqual(heard.map(\.booksInLibrary), [3, 4])
    }

    /// Replace Existing keeps the new copy in the old one's place, so it says
    /// the import finished as well, once.
    func testAReplacingDuplicateSaysItFinishedOnceAfterTheReplacement() throws {
        makeBookFromText("Deck Notes")
        heard = []
        makeBookFromText("Deck Notes")
        XCTAssertTrue(heard.isEmpty)

        XCTAssertTrue(model.answerCurrentImportDecision(.replaceExisting).succeeded)

        XCTAssertEqual(heard.map(\.words), [ImportProgressWording.finished(book: "Deck Notes")])
        XCTAssertEqual(heard.map(\.booksInLibrary), [1], "the book replaced held its place")
    }

    // MARK: - What the Import Held

    /// The words an import ends with are held, and said, whole: ending
    /// the import and holding the words says nothing and clears the
    /// overlay, and saying them is what `end` does.
    func testEndingAnImportCanHoldItsWordsInsteadOfSayingThem() {
        let progress = ImportProgress(now: ImportFinishedAfterDuplicateTests.minuteClock())
        progress.showBook("Harbour Talks.zip")

        let held = progress.endHoldingAnnouncement(.book)

        XCTAssertEqual(held, ImportProgressWording.finished(book: "Harbour Talks.zip"))
        XCTAssertTrue(heard.isEmpty, "holding the words said them")
        XCTAssertEqual(progress.state, ImportProgressState(), "the overlay still shows the import")

        progress.showBook("Harbour Talks.zip")
        progress.end(.book)
        XCTAssertEqual(heard.map(\.words), [held])
    }

    /// An import the reader cancelled holds no words for a question to say.
    func testACancelledImportHoldsNoWords() {
        let progress = ImportProgress(now: ImportFinishedAfterDuplicateTests.minuteClock())
        progress.showBook("Harbour Talks.zip")
        progress.cancel()
        heard = []

        XCTAssertNil(progress.endHoldingAnnouncement(.book))
        XCTAssertTrue(heard.isEmpty)
    }

    // MARK: - Helpers

    /// A clock that reads a minute later each time it is read.
    private static func minuteClock() -> @MainActor () -> Date {
        var seconds: TimeInterval = 0
        return {
            seconds += 60
            return Date(timeIntervalSince1970: seconds)
        }
    }

    /// Makes a book called `title` from typed text, as New from Text does,
    /// and waits for the import to end. The same title gives the same text,
    /// so a second call makes a copy of the first.
    private func makeBookFromText(_ title: String) {
        model.createBookFromText(
            title: title,
            author: "",
            text: "Notes kept for \(title): coil the line and dry it before stowing.",
            toFolder: folderPath
        )
        drainImports()
    }

    /// Imports the plain-text file named `title`, written with words of its
    /// own, as Add to Library does, and waits for the import to end. The
    /// same title gives the same file, so a second call imports a copy.
    private func importFile(_ title: String) throws {
        let directory = try makeSandboxDirectory("ImportFinished")
        let file = directory.appendingPathComponent("\(title).txt")
        try Data("Notes kept for \(title): coil the line and dry it before stowing.".utf8).write(to: file)
        model.importFiles(urls: [file], toFolder: folderPath)
        drainImports()
    }

    /// Waits until every import the model has queued so far has run, then
    /// until the main queue has run the work those imports sent it.
    private func drainImports() {
        let imported = expectation(description: "the import queue ran everything queued before")
        imported.assertForOverFulfill = false
        model.importOperationQueue.enqueue { imported.fulfill() }
        wait(for: [imported], timeout: 60)
        let mainQueue = expectation(description: "the main queue ran what the imports sent it")
        mainQueue.assertForOverFulfill = false
        DispatchQueue.main.async { mainQueue.fulfill() }
        wait(for: [mainQueue], timeout: 10)
    }
}
