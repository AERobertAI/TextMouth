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

    /// Opens the sample book, chooses View, Show Text As, Formatted Text, and checks what the web view's tree holds,
    /// with the headings' levels as their values, which AppKit gives.
    func testTheTreeHoldsTheBooksPartsWithHeadingLevels() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment[Self.allowedVariable] == "1", "Only runner_mac_ui.py runs this, on a GitHub runner.")
        let path = try XCTUnwrap(environment[Self.appVariable], "The script names the app in \(Self.appVariable)")
        let app = XCUIApplication(url: URL(fileURLWithPath: path))
        // AppKit opens a file named among the arguments, as a double-click in Finder does.
        app.launchArguments = [FormattedTreeSample.path]
        app.launch()
        let reader = app.windows.matching(NSPredicate(format: "title CONTAINS %@", FormattedTreeSample.title)).firstMatch
        XCTAssertTrue(reader.waitForExistence(timeout: Self.patience), "The book's window never opened:\n\(app.debugDescription)")

        app.menuBars.menuBarItems["View"].click()
        app.menuItems["Show Text As"].click()
        app.menuItems["Formatted Text"].click()
        let web = reader.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: Self.patience), "No web view:\n\(app.debugDescription)")
        let first = web.staticTexts.firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: Self.patience), "The web view holds no words:\n\(app.debugDescription)")

        let elements = try FormattedTreeSample.elements(below: web)
        print("FORMATTED_TREE mac\n\(FormattedTreeSample.described(elements))")
        FormattedTreeSample.assertHoldsTheBook(elements)
        // A heading's value is its level.
        for heading in FormattedTreeSample.headings {
            XCTAssertTrue(
                elements.contains {
                    FormattedTreeSample.words(of: $0).contains { $0 == heading.level }
                        && FormattedTreeSample.words(of: $0).contains { $0.contains(heading.words) }
                },
                "No heading \(heading.words) of level \(heading.level):\n\(FormattedTreeSample.described(elements))"
            )
        }
    }
}
