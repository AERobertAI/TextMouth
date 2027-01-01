import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// What TextMouth's actions in Shortcuts and Siri answer (FR128), each run as
/// the system runs it, over a reader that plays nothing. Whether the system
/// finds the actions in the built app is `AppActionsMacUITests`'.
@MainActor
final class AppActionsTests: XCTestCase {
    /// The reader that the actions reach.
    private var reader: ReaderViewModel?
    /// The library that they find.
    private var library: LibraryViewModel?

    override func setUp() async throws {
        AppActions.install(AppActions.App(
            readerInReach: { [weak self] in self?.reader }, library: { [weak self] in self?.library }
        ))
        addTeardownBlock { @MainActor in AppActions.install(AppActions.App()) }
    }

    /// Opens a book of 300 characters at its second heading, a third through.
    private func openBook() -> ReaderViewModel {
        let open = makePagedReader(
            pages: [],
            chapterZeroHeadings: [
                Heading(level: 1, text: "Low Water"),
                Heading(level: 2, text: "The Tide Table", characterOffset: 100),
            ]
        )
        addTeardownBlock { @MainActor in open.close() }
        open.currentCharacterOffset = 100
        reader = open
        return open
    }

    /// Runs `action`, which should refuse, and returns the words it does it in.
    private func refusal(of action: () async throws -> Void) async -> String? {
        do {
            try await action()
            return nil
        } catch {
            return (error as? ActionRefusal)?.words ?? "\(error)"
        }
    }

    /// What Where Am I? answers.
    private func whereAmI() async throws -> String {
        let answer = try await WhereAmIIntent().perform().value
        return try XCTUnwrap(answer)
    }

    func testWhereAmIAnswersInTheWordsOfTheAppsOwnCommand() async throws {
        let open = openBook()
        let answer = try await whereAmI()
        XCTAssertEqual(answer, open.buildBriefWhereAmI())
        XCTAssertTrue(answer.hasPrefix("Paged Book. The Tide Table. Heading 2 of 2. 33 percent. "), answer)
    }

    func testWithNoBookOpenWhereAmISaysWhatTheAppSays() async throws {
        let answer = try await whereAmI()
        XCTAssertEqual(answer, "No book is loaded.")
    }

    /// The name of a heading is text of the book, and an answer can be kept or
    /// sent anywhere by the shortcut that asked.
    func testABookWithAPasswordGivesItsPlaceWithoutTheHeadingsName() async throws {
        let open = openBook()
        open.book.format = .pdf
        open.book.filePath = try makeLockedPDF().path
        XCTAssertTrue(open.book.isPasswordProtected, "The fixture needs no password")
        let answer = try await whereAmI()
        XCTAssertTrue(answer.hasPrefix("Paged Book. Heading 2 of 2. 33 percent. "), answer)
    }

    // MARK: - Continue Listening

    func testWithNoBookToGoOnWithContinueListeningSaysSo() async throws {
        library = LibraryViewModel(initializeServices: false)
        let words = await refusal { _ = try await ContinueListeningIntent().perform() }
        XCTAssertEqual(words, "No book is loaded.")
    }

    /// The system may run an action before the app it started has its library.
    func testAnActionWaitsForTheLibraryAndNotForEver() async throws {
        let late = LibraryViewModel(initializeServices: false)
        let arrival = Task { @MainActor in
            try await Task.sleep(for: .milliseconds(50))
            library = late
        }
        let found = try await AppActions.library(within: 30)
        try await arrival.value
        XCTAssertTrue(found === late)

        library = nil
        let words = await refusal { _ = try await AppActions.library(within: 0) }
        XCTAssertEqual(words, "No book is loaded.")
    }

    // MARK: - Open Book

    /// A book of the library that the actions find, opened `minutesAgo`, or
    /// never.
    private func makeBook(_ title: String, by author: String, opened minutesAgo: Double? = nil) -> Book {
        Book(
            title: title, author: author, format: .txt, filePath: "/tmp/\(UUID().uuidString).txt", md5Hash: UUID().uuidString,
            lastOpened: minutesAgo.map { Date(timeIntervalSinceNow: -60 * $0) }
        )
    }

    /// Puts `books` in the library that the actions find, and returns it.
    private func shelve(_ books: [Book]) -> LibraryViewModel {
        let shelf = LibraryViewModel(initializeServices: false)
        shelf.library = Library(books: books)
        library = shelf
        return shelf
    }

    /// A name finds what the Library's search field finds for it: part of a
    /// title, in capitals or not, or an author.
    func testABookIsFoundByNameAsInTheLibrary() async throws {
        let tide = makeBook("The Tide Table", by: "A. Wherry")
        let tow = makeBook("Towpath", by: "B. Lock")
        _ = shelve([tide, tow])
        let byTitle = try await BookQuery().entities(matching: "tide table")
        XCTAssertEqual(byTitle.map(\.id), [tide.id])
        XCTAssertEqual(byTitle.first?.title, "The Tide Table")
        XCTAssertEqual(byTitle.first?.author, "A. Wherry")
        let byAuthor = try await BookQuery().entities(matching: "lock")
        XCTAssertEqual(byAuthor.map(\.id), [tow.id])
        let none = try await BookQuery().entities(matching: "anchor")
        XCTAssertEqual(none.map(\.id), [])
    }

    /// With no name, the books opened last are offered, newest first, and none
    /// that was never opened.
    func testTheBooksOpenedLastAreOffered() async throws {
        let older = makeBook("Older", by: "A. Wherry", opened: 90)
        let newer = makeBook("Newer", by: "B. Lock", opened: 5)
        _ = shelve([older, makeBook("Unopened", by: "C. Quay"), newer])
        let offered = try await BookQuery().suggestedEntities()
        XCTAssertEqual(offered.map(\.title), ["Newer", "Older"])
    }

    /// A saved shortcut keeps a book's ID, and the book may have gone since.
    func testOpenBookOpensTheBookAndRefusesOneThatIsGone() async throws {
        let kept = makeBook("Towpath", by: "B. Lock")
        let gone = makeBook("Slipway", by: "A. Wherry")
        let shelf = shelve([kept])
        var opened: [UUID] = []
        shelf.readerOpener = { opened.append($0) }

        let found = try await BookQuery().entities(for: [gone.id, kept.id])
        XCTAssertEqual(found.map(\.id), [kept.id])
        let action = OpenBookIntent()
        action.target = BookEntity(kept)
        _ = try await action.perform()
        XCTAssertEqual(opened, [kept.id])

        action.target = BookEntity(gone)
        let words = await refusal { _ = try await action.perform() }
        XCTAssertEqual(words, "The book is no longer in the library.")
        XCTAssertEqual(opened, [kept.id])
    }

    // MARK: - Set Sleep Timer

    /// Sets a sleep timer of `minutes` as the system does, and returns what the
    /// action answers.
    private func setSleepTimer(_ minutes: Int) async throws -> String {
        let action = SetSleepTimerIntent()
        action.minutes = minutes
        let answer = try await action.perform().value
        return try XCTUnwrap(answer)
    }

    /// The timer is the reader's own, and the answer what the sheet says, which
    /// VoiceOver then doesn't say as well.
    func testASleepTimerIsSetAndToldOnce() async throws {
        let open = openBook()
        addTeardownBlock { @MainActor in open.sleepTimerService.stop() }
        var answer = ""
        let heard = try await recordingAnnouncementsWhileAwaiting { answer = try await setSleepTimer(20) }
        XCTAssertTrue(answer.hasPrefix("Timer set for 20 minutes."), answer)
        XCTAssertTrue(open.sleepTimerService.isActive)
        XCTAssertEqual(open.sleepTimerService.ownerID, open.readerID)
        XCTAssertEqual(heard.announcements.map(\.message), [], "VoiceOver said it too")
    }

    func testASleepTimerNeedsABookAndMinutesThatTheSheetTakes() async throws {
        let words = await refusal { _ = try await setSleepTimer(20) }
        XCTAssertEqual(words, "No book is loaded.")

        let open = openBook()
        for minutes in [0, 481] {
            do {
                _ = try await setSleepTimer(minutes)
                XCTFail("\(minutes) minutes were taken")
            } catch {}
        }
        XCTAssertFalse(open.sleepTimerService.isActive)
    }
}
