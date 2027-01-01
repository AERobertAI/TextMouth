import XCTest

/// What the Mac's interface tests share: a launch of the app that `Scripts/agents/runner_mac_ui.py` names, by a book of the
/// repository's or without one, and the wait for that book's reader. Every launch skips unless the script's variables are
/// set, so none of these tests ever runs on the user's Mac.
@MainActor
class TextMouthMacUITestCase: XCTestCase {
    /// The variable that lets a test open the app, which only the script sets, on a GitHub runner.
    static let allowedVariable = "TEXTMOUTH_MAC_UI_TESTS"

    /// The variable that holds the path of the app to launch.
    static let appVariable = "TEXTMOUTH_MAC_UI_APP"

    /// How long the app has to show its window and the page.
    static let patience: TimeInterval = 60

    /// The names given to `ownBook(_:)`: the tests of a run share a library.
    private static var opened: Set<String> = []

    /// The repository's sample `name`, for one test and one launch alone. Opened again, a book brings up the question about a
    /// duplicate, and no reader.
    static func ownBook(_ name: String) -> URL {
        XCTAssertTrue(opened.insert(name).inserted, "\(name) has been opened before, so TextMouth asks about a duplicate")
        return URL(fileURLWithPath: FormattedTreeSample.path).deletingLastPathComponent().appendingPathComponent(name)
    }

    /// Launches the app the script names, by opening `file` if there is one, tracing its debug log.
    /// Skips unless the script's variables are set.
    func launch(opening file: URL? = nil) throws -> XCUIApplication {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment[Self.allowedVariable] == "1", "Only runner_mac_ui.py runs this, on a GitHub runner.")
        let path = try XCTUnwrap(environment[Self.appVariable], "The script names the app in \(Self.appVariable)")
        let app = XCUIApplication(url: URL(fileURLWithPath: path))
        app.launchEnvironment = ["TEXTMOUTH_TRACE_LOG": "1"]
        if let file { app.open(file) } else { app.launch() }
        return app
    }

    /// Waits until the reader whose window is called "Book: " and `title` shows.
    func waitForReader(of title: String, in app: XCUIApplication) {
        XCTAssertTrue(app.windows["Book: \(title)"].waitForExistence(timeout: Self.patience), "No reader:\n\(app.debugDescription)")
    }
}
