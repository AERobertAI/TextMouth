import AppIntentsTesting
import XCTest

/// TextMouth's actions run as Shortcuts and Siri run them on the iPhone (FR128): by the system, which knows them from the
/// built app's metadata and runs them inside the app. What an action answers is `AppActionsTests`'; only a run like this one
/// tells whether the system finds it. The Mac's are `AppActionsMacUITests`'.
@available(iOS 27.0, *)
final class AppActionsUITests: TextMouthUITestCase {
    /// The app's actions, as the system knows them.
    private let actions = IntentDefinitions(bundleIdentifier: "com.textmouth.TextMouth.iOS").intents

    /// What Where Am I? answers, printed for the run's report.
    private func whereAmI(_ moment: String) async throws -> String {
        let began = Date()
        let answer: String = try await actions["WhereAmIIntent"].makeIntent().run().value
        print("APP_ACTION iphone, \(moment): \(answer) (\(Date().timeIntervalSince(began)) s)")
        return answer
    }

    /// With a book open, the answer is the book's, and the reader stays as it was.
    func testWhereAmIAnswersForTheOpenBook() async throws {
        let app = try launchIntoTheReader()
        let answer = try await whereAmI("a book open")
        XCTAssertTrue(answer.hasPrefix("\(Self.bookTitle). "), answer)
        XCTAssertTrue(answer.contains(" percent. "), answer)
        XCTAssertTrue(app.buttons["Play"].exists, "The answer changed the screen:\n\(app.debugDescription)")
    }

    /// The system starts TextMouth for the action, in the background, and no screen comes up. It starts it as a person's
    /// own app is started, so the library is the simulator's, and empty.
    func testWhereAmIAnswersWithTextMouthNotRunning() async throws {
        let app = try launch(sendingTheBook: false)
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: Self.patience))
        app.terminate()

        let answer = try await whereAmI("not running")
        let cameForward = app.wait(for: .runningForeground, timeout: 5)

        print("APP_ACTION iphone, after the launch for it: state \(app.state.rawValue)")
        XCTAssertEqual(answer, "No book is loaded.")
        XCTAssertFalse(cameForward, "TextMouth came to the front for an answer")
    }
}
