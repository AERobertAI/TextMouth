import XCTest

/// The accessibility tree of the Mac's Formatted Text, read through `XCUIElement` (FU42): WebKit's process answers a
/// UI test runner, which the hosted tests' host may not be, so only a UI-testing bundle can read it on GitHub.
///
/// It is no part of TextMouth.xcodeproj: `Scripts/agents/runner_mac_ui.py` generates its project
/// (`Scripts/agents/mac-ui/MacUITests.yml`), builds the Mac app, and runs it on a GitHub runner for a request that
/// names `mac_ui_classes`. It opens a book in that app, so it skips unless the script's variables are set, and
/// never runs on the user's Mac. It turns nothing on: VoiceOver is not used.
@MainActor
final class FormattedTextTreeMacUITests: XCTestCase {
    /// The variable that lets the test open the app, which only the script sets, on a GitHub runner.
    static let allowedVariable = "TEXTMOUTH_MAC_UI_TESTS"

    /// The variable that holds the path of the app to launch.
    static let appVariable = "TEXTMOUTH_MAC_UI_APP"

    /// How long the app has to show its window and the page.
    static let patience: TimeInterval = 60

    /// How long a launch by a file has to show a window: five of them must fit into the time one test may take.
    static let launchPatience: TimeInterval = 30

    /// Opens the sample book with File, Open Book, as formatted text, and checks what the web view's tree holds.
    func testTheTreeHoldsTheBooksParts() throws {
        let app = try launch(arguments: ["-bookContentMode", "formatted"])
        let library = app.windows.firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: Self.patience), "No Library window:\n\(app.debugDescription)")

        // The Open panel: Command-Shift-G takes a whole path, the first Return chooses the file, the second opens it.
        app.menuBars.menuBarItems["File"].click()
        app.menuItems["Open Book…"].click()
        XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: Self.patience), "No Open panel:\n\(app.debugDescription)")
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(FormattedTreeSample.path + "\r")
        app.typeKey(.return, modifierFlags: [])

        let web = app.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: Self.patience), "No web view:\n\(app.debugDescription)")
        let first = web.staticTexts.firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: Self.patience), "The web view holds no words:\n\(app.debugDescription)")

        let elements = try FormattedTreeSample.elements(below: web)
        print("FORMATTED_TREE mac\n\(FormattedTreeSample.described(elements))")
        FormattedTreeSample.assertHoldsTheBook(elements)
    }

    /// A book opened while TextMouth isn't running, as from Finder, shows a window, each time: the first launch finds an
    /// empty library, the later ones a library with books and windows that must not come back. The books are the
    /// repository's, not the tree's, so the two tests import nothing twice; the first comes again at the end, as a book
    /// that the library has already.
    func testABookOpenedWhileNotRunningShowsAWindow() throws {
        let folder = URL(fileURLWithPath: FormattedTreeSample.path).deletingLastPathComponent()
        var windowless: [String] = []
        for name in ["alice.epub", "pride.txt", "frankenstein.html", "alice.docx", "alice.epub"] {
            let app = try launch(opening: folder.appendingPathComponent(name))
            let began = Date()
            let came = app.windows.firstMatch.waitForExistence(timeout: Self.launchPatience)
            // Each launch leaves its line in the log, so that a slow window is seen as well as a missing one.
            print("LAUNCH_BY_FILE \(name): \(came ? "a window" : "NO WINDOW") after \(Date().timeIntervalSince(began)) s")
            if !came { windowless.append("\(name):\n\(app.debugDescription)") }
            app.terminate()
        }
        XCTAssertTrue(windowless.isEmpty, "No window for \(windowless.count) of 5 launches:\n\(windowless.joined(separator: "\n"))")
    }

    /// Launches the app the script names with `arguments`, or by opening `file`, tracing its debug log, without
    /// what was open last time. Skips unless the script's variables are set.
    private func launch(arguments: [String] = [], opening file: URL? = nil) throws -> XCUIApplication {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment[Self.allowedVariable] == "1", "Only runner_mac_ui.py runs this, on a GitHub runner.")
        let path = try XCTUnwrap(environment[Self.appVariable], "The script names the app in \(Self.appVariable)")
        let app = XCUIApplication(url: URL(fileURLWithPath: path))
        app.launchEnvironment = ["TEXTMOUTH_TRACE_LOG": "1"]
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"] + arguments
        if let file {
            app.open(file)
        } else {
            app.launch()
        }
        return app
    }
}
