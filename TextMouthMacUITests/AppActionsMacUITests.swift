import AppIntentsTesting
import XCTest

/// TextMouth's actions run as Shortcuts and Siri run them on the Mac (FR128): by the system, which knows them from the built
/// app's metadata and runs them inside the app. The iPhone's are `AppActionsUITests`'.
@available(macOS 27.0, *)
@MainActor
final class AppActionsMacUITests: TextMouthMacUITestCase {
    /// The app's actions, as the system knows them.
    private let actions = IntentDefinitions(bundleIdentifier: "com.textmouth.TextMouth").intents

    /// What Where Am I? answers, printed for the run's report.
    private func whereAmI(_ moment: String) async throws -> String {
        let began = Date()
        let answer: String = try await actions["WhereAmIIntent"].makeIntent().run().value
        print("APP_ACTION mac, \(moment): \(answer) (\(Date().timeIntervalSince(began)) s)")
        return answer
    }

    /// With a book open, the answer is the book's.
    func testWhereAmIAnswersForTheOpenBook() async throws {
        let app = try launch(opening: Self.ownBook("format-samples/odt/headings.odt"))
        let reader = app.windows.matching(NSPredicate(format: "title BEGINSWITH 'Book: '")).firstMatch
        XCTAssertTrue(reader.waitForExistence(timeout: Self.patience), "No reader:\n\(app.debugDescription)")
        let answer = try await whereAmI("a book open")
        XCTAssertTrue(answer.contains("percent"), answer)
    }

    /// The system starts TextMouth for the action. What comes up then is printed: no window may come to the front for an
    /// answer, not even the Library window that a launch without one opens two seconds later
    /// (`LibraryWindowRouter.openLibraryWindowIfNoneCame()`).
    func testWhereAmIAnswersWithTextMouthNotRunning() async throws {
        let app = try launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: Self.patience), "No window:\n\(app.debugDescription)")
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: Self.patience), "TextMouth didn't quit")

        let answer = try await whereAmI("not running")
        let cameForward = app.wait(for: .runningForeground, timeout: 6)

        print("APP_ACTION mac, after the launch for it: state \(app.state.rawValue), \(app.windows.count) window(s)")
        XCTAssertEqual(answer, "No book is loaded.")
        XCTAssertFalse(cameForward, "TextMouth came to the front for an answer")
    }
}
