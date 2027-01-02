import AppIntents
import AppIntentsTesting
import XCTest

/// TextMouth's actions run as Shortcuts and Siri run them on the iPhone (FR128): by the system, which knows them from the
/// built app's metadata and runs them inside the app. What an action answers is `AppActionsTests`'; only a run like this one
/// tells whether the system finds it. The Mac's are `AppActionsMacUITests`'.
@available(iOS 27.0, *)
final class AppActionsUITests: TextMouthUITestCase {
    /// What the system knows of the app: its actions, and the books they ask for.
    private let known = IntentDefinitions(bundleIdentifier: "com.textmouth.TextMouth.iOS")
    /// The app's actions.
    private var actions: IntentDefinitions.DefinitionCollection<AppIntentDefinition> { known.intents }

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

    /// Continue Listening plays the open book and, asked again, leaves it playing; Pause pauses it; and a timer plays it, and
    /// says what its sheet says.
    func testTheListeningActionsWorkOnTheOpenBook() async throws {
        try requireSound("Playing the book by an action")
        let app = try launchIntoTheReader()
        let pause = app.buttons["Pause"], play = app.buttons["Play"]

        _ = try await actions["ContinueListeningIntent"].makeIntent().run()
        XCTAssertTrue(pause.appears(within: Self.patience), "Continue Listening played nothing:\n\(app.debugDescription)")
        _ = try await actions["ContinueListeningIntent"].makeIntent().run()
        XCTAssertFalse(play.appears(within: 3), "Asked again, Continue Listening paused the book")
        _ = try await actions["PauseIntent"].makeIntent().run()
        XCTAssertTrue(play.appears(within: Self.patience), "Pause left the book playing:\n\(app.debugDescription)")

        let said: String = try await actions["SetSleepTimerIntent"].makeIntent(minutes: 15).run().value
        print("APP_ACTION iphone, a sleep timer: \(said)")
        XCTAssertTrue(said.hasPrefix("Timer set for 15 minutes."), said)
        XCTAssertTrue(pause.appears(within: Self.patience), "The timer played nothing:\n\(app.debugDescription)")
        _ = try await actions["PauseIntent"].makeIntent().run()
    }

    /// Open Book finds a book by part of its title, and opens its reader over the Library.
    func testOpenBookFindsABookByNameAndOpensIt() async throws {
        let app = try launchIntoTheReader()
        let row = button(beginning: Self.bookTitle, in: app)
        tap(app.navigationBars.buttons.element(boundBy: 0), until: row, in: app, what: "Back to the Library")

        let found = try await known.entities["BookEntity"].entities(matching: "wonderland")
        XCTAssertEqual(found.count, 1, "\(found)")
        _ = try await actions["OpenBookIntent"].makeIntent(target: XCTUnwrap(found.first)).run()
        XCTAssertTrue(app.buttons["Play"].appears(within: Self.patience), "No reader came up:\n\(app.debugDescription)")
    }

    /// Add to Library takes a file as a shortcut in the share sheet gives one, and the book is listed in the Library, which
    /// stays on screen. The action has no phrase for Siri, so nothing but the app's own use of its type keeps it in the
    /// program.
    func testAddToLibraryAddsAFileThatAShortcutGives() async throws {
        let app = try launch(sendingTheBook: false)
        XCTAssertTrue(app.buttons["Add to Library"].becomesHittable(within: Self.patience), "No Library:\n\(app.debugDescription)")
        let file = IntentFile(fileURL: URL(fileURLWithPath: try Self.bookPath()))
        _ = try await actions["AddToLibraryIntent"].makeIntent(files: [file]).run()
        XCTAssertTrue(button(beginning: Self.bookTitle, in: app).appears(within: Self.patience),
                      "The book was never listed:\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons["Play"].exists, "The book opened")
    }

    /// Add from URL fetches the page at an address, from the tests' own server, and the page is listed in the Library. No
    /// sheet comes up for it: the action presses the app's own Add.
    func testAddFromURLAddsThePageAtAnAddress() async throws {
        let app = try launchWithTheStandInFeed(episodeSeconds: 1)
        XCTAssertTrue(app.buttons["Add to Library"].becomesHittable(within: Self.patience), "No Library:\n\(app.debugDescription)")
        let page = try XCTUnwrap(URL(string: "https://feeds.textmouth.test/hours.html"))
        _ = try await actions["AddFromURLIntent"].makeIntent(address: page).run()
        XCTAssertTrue(button(beginning: "Depot hours", in: app).appears(within: Self.patience),
                      "The page was never listed:\n\(app.debugDescription)")
        XCTAssertFalse(app.navigationBars["Add from URL"].exists, "The action opened the sheet")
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
