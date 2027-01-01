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

    override func setUp() async throws {
        AppActions.install { [weak self] in self?.reader }
        addTeardownBlock { @MainActor in AppActions.install { nil } }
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
}
