// Apple's AppIntentsTesting asks the Mac it runs on for parts of macOS that only the system of its own Xcode has: on
// January 2, 2027, GitHub's Macs ran macOS 27.0.1 under Xcode 27.2, and the whole bundle of the Mac's interface tests
// failed to load there for this one import, so that no test of it ran (part actions-mac-b1). These tests are therefore
// compiled only when the runner is asked for this class, which sets TEXTMOUTH_ACTIONS_TESTS
// (Scripts/agents/runner_mac_ui.py); in every other run the file is empty and the bundle loads.
#if TEXTMOUTH_ACTIONS_TESTS
import AppIntents
import AppIntentsTesting
import XCTest

/// TextMouth's actions run as Shortcuts and Siri run them on the Mac (FR128): by the system, which knows them from the built
/// app's metadata and runs them inside the app. The iPhone's are `AppActionsUITests`'.
@available(macOS 27.0, *)
@MainActor
final class AppActionsMacUITests: TextMouthMacUITestCase {
    /// What the system knows of the app: its actions, and the books they ask for.
    private let known = IntentDefinitions(bundleIdentifier: "com.textmouth.TextMouth")
    /// The app's actions.
    private var actions: IntentDefinitions.DefinitionCollection<AppIntentDefinition> { known.intents }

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

    /// Open Book finds a book by part of its title, and opens the window that was closed.
    func testOpenBookFindsABookByNameAndOpensIt() async throws {
        let app = try launch(opening: Self.ownBook("format-samples/fb2/tariff-office.fb2"))
        let reader = app.windows.matching(NSPredicate(format: "title BEGINSWITH 'Book: The Tariff Office'")).firstMatch
        XCTAssertTrue(reader.waitForExistence(timeout: Self.patience), "No reader:\n\(app.debugDescription)")
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(reader.waitForNonExistence(timeout: Self.patience), "The reader stayed open:\n\(app.debugDescription)")

        let found = try await known.entities["BookEntity"].entities(matching: "tariff")
        XCTAssertEqual(found.count, 1, "\(found)")
        _ = try await actions["OpenBookIntent"].makeIntent(target: XCTUnwrap(found.first)).run()
        XCTAssertTrue(reader.waitForExistence(timeout: Self.patience), "No reader came up:\n\(app.debugDescription)")
    }

    /// Add to Library takes a file as a shortcut gives one: the book is listed in the Library window, and Open Book's own
    /// search then finds it. The action has no phrase for Siri, so nothing but the app's own use of its type keeps it in
    /// the program. The book is a letter, "Café hours – résumé day".
    func testAddToLibraryAddsAFileThatAShortcutGives() async throws {
        let app = try launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: Self.patience), "No window:\n\(app.debugDescription)")
        let file = IntentFile(fileURL: Self.ownBook("format-samples/eml/cafe-hours.eml"))
        _ = try await actions["AddToLibraryIntent"].makeIntent(files: [file]).run()

        let named = NSPredicate(format: "label CONTAINS[cd] %@ OR value CONTAINS[cd] %@ OR title CONTAINS[cd] %@",
                                "cafe hours", "cafe hours", "cafe hours")
        let row = app.windows.descendants(matching: .any).matching(named).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: Self.patience), "The book was never listed:\n\(app.debugDescription)")
        let found = try await known.entities["BookEntity"].entities(matching: "hours")
        XCTAssertEqual(found.count, 1, "\(found)")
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
#endif
