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
