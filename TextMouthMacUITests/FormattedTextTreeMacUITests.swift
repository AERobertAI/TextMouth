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

    /// Opens the sample book as Finder does, which imports it and shows its reader, has the reader show formatted text,
    /// and checks what the web view's tree holds. (File, Open Book… would only add it to the library.)
    func testTheTreeHoldsTheBooksParts() throws {
        let app = try launch(opening: URL(fileURLWithPath: FormattedTreeSample.path))
        waitForReader(of: FormattedTreeSample.title, in: app)
        pressSwitchKey(in: app)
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

    /// After TextMouth was ended by force, the next launch shows no reader but that of the book it was opened for, and none
    /// when it is started by itself. macOS opens an app's windows again then, and until 0.6.21 it brought the readers back (B384).
    func testNoReaderComesBackAfterTextMouthWasEndedByForce() throws {
        let anyReader = NSPredicate(format: "title BEGINSWITH 'Book: '")
        let samples = URL(fileURLWithPath: FormattedTreeSample.path).deletingLastPathComponent().appendingPathComponent("format-samples/fb2")
        for (file, title) in [("harbour-utf8.fb2", "Harbour Notes"), ("tariff-office.fb2", "The Tariff Office")] {
            let app = try launch(opening: samples.appendingPathComponent(file))
            let reader = app.windows.matching(NSPredicate(format: "title BEGINSWITH %@", "Book: \(title)")).firstMatch
            XCTAssertTrue(reader.waitForExistence(timeout: Self.patience), "No reader:\n\(app.debugDescription)")
            let readers = app.windows.matching(anyReader).allElementsBoundByIndex
            // Each reader leaves its title and its words in the log.
            let described = readers.map { "\($0.title): \($0.staticTexts.allElementsBoundByIndex.map { "\($0.value ?? "")" })" }
            print("READERS with \(title) opened: \(described)")
            XCTAssertEqual(readers.count, 1, "Readers beside that of \(title): \(described)")
            // XCTest ends the app by force. An ordinary quit would have macOS forget its windows.
            app.terminate()
        }
        let app = try launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: Self.patience), "No window:\n\(app.debugDescription)")
        let reader = app.windows.matching(anyReader).firstMatch
        XCTAssertFalse(reader.waitForExistence(timeout: 3), "A reader came back: \(reader.title)")
        print("WINDOWS of TextMouth started by itself: \(app.windows.allElementsBoundByIndex.map(\.title))")
    }

    /// View > Show Text As chooses how the text shows, by the menu's own keys, as a VoiceOver user goes through it, and by the
    /// pointer. Each way chooses Formatted Text from Plain Text. One that fails doesn't stop the other, and its line in the log
    /// says what came of it.
    func testTheViewMenuChoosesHowTheTextShows() throws {
        // A book of its own: opened again, the tree's would bring up the question about a duplicate.
        let book = URL(fileURLWithPath: FormattedTreeSample.path).deletingLastPathComponent().appendingPathComponent("sample.md")
        let app = try launch(opening: book)
        waitForReader(of: "sample", in: app)
        choose("the menu's keys", in: app) {
            app.menuBars.menuBarItems["View"].click()
            // Show Text As is the menu's first item, and Formatted Text its submenu's.
            app.typeKey(.downArrow, modifierFlags: [])
            app.typeKey(.rightArrow, modifierFlags: [])
            app.typeKey(.return, modifierFlags: [])
        }
        choose("the pointer", in: app) {
            app.menuBars.menuBarItems["View"].click()
            // The pointer resting on an item opens its submenu. A click there left both menus open and chose nothing.
            app.menuBars.menuItems["Show Text As"].hover()
            app.menuBars.menuItems["Formatted Text"].click()
        }
    }

    /// With Headings open, the key of Bookmarks puts Bookmarks in its place, by the title the sheet itself has, and so on to
    /// the Sleep Timer; its own key then closes it, and none of the others comes up. Until 0.6.20 the second waited, unseen and
    /// unsaid, for the first to be closed. Each press leaves its line in the log.
    func testAnotherPanelsKeyTakesTheFirstPanelsPlace() throws {
        // A book of its own, as above; a reader's title names the author too.
        let title = "The Lighthouse Operator's Handbook by Harriet Pemberton"
        let book = URL(fileURLWithPath: FormattedTreeSample.path).deletingLastPathComponent().appendingPathComponent("test_book.docx")
        let app = try launch(opening: book)
        waitForReader(of: title, in: app)
        let sheet = app.sheets.firstMatch
        for (key, panel) in [("h", "Headings"), ("b", "Bookmarks"), ("t", "Sleep Timer")] {
            app.typeKey(key, modifierFlags: [.command, .shift])
            let words = NSPredicate(format: "label == %@ OR title == %@ OR value == %@", panel, panel, panel)
            let came = sheet.descendants(matching: .any).matching(words).firstMatch.waitForExistence(timeout: 20)
            print("PANEL_KEY \(panel): \(came ? "its title shows" : "NOT SHOWN"), \(app.sheets.count) sheet(s)")
            XCTAssertTrue(came, "\(panel) didn't come up:\n\(app.debugDescription)")
            XCTAssertEqual(app.sheets.count, 1, app.debugDescription)
        }
        app.typeKey("t", modifierFlags: [.command, .shift])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 20), "The Sleep Timer stays:\n\(app.debugDescription)")
        XCTAssertFalse(sheet.waitForExistence(timeout: 3), "A panel came up by itself:\n\(app.debugDescription)")
    }

    /// Makes the choice of Formatted Text with `choice`, called `way` in the log, checks that the page comes, and leaves the
    /// reader in Plain Text for the next.
    private func choose(_ way: String, in app: XCUIApplication, by choice: () -> Void) {
        let page = app.webViews.firstMatch
        choice()
        let came = page.waitForExistence(timeout: 20)
        print("SHOW_TEXT_AS by \(way): \(came ? "the page came" : "NO PAGE")")
        XCTAssertTrue(came, "No page by \(way):\n\(app.debugDescription)")
        guard came else {
            // A menu that is still open would take the next key: one Escape for the submenu, one for the menu.
            app.typeKey(.escape, modifierFlags: [])
            return app.typeKey(.escape, modifierFlags: [])
        }
        pressSwitchKey(in: app)
        XCTAssertTrue(page.waitForNonExistence(timeout: 20), "The page stays after \(way) and Option-Command-R:\n\(app.debugDescription)")
    }

    /// Waits until the reader whose window is called "Book: " and `title` shows.
    private func waitForReader(of title: String, in app: XCUIApplication) {
        XCTAssertTrue(app.windows["Book: \(title)"].waitForExistence(timeout: Self.patience), "No reader:\n\(app.debugDescription)")
    }

    /// Presses Option-Command-R, which switches between plain and formatted text. (As a launch argument the choice didn't
    /// reach the app, which XCTest launched by the file.)
    private func pressSwitchKey(in app: XCUIApplication) {
        app.typeKey("r", modifierFlags: [.option, .command])
    }

    /// Launches the app the script names, by opening `file` if there is one, tracing its debug log.
    /// Skips unless the script's variables are set.
    private func launch(opening file: URL? = nil) throws -> XCUIApplication {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment[Self.allowedVariable] == "1", "Only runner_mac_ui.py runs this, on a GitHub runner.")
        let path = try XCTUnwrap(environment[Self.appVariable], "The script names the app in \(Self.appVariable)")
        let app = XCUIApplication(url: URL(fileURLWithPath: path))
        app.launchEnvironment = ["TEXTMOUTH_TRACE_LOG": "1"]
        if let file { app.open(file) } else { app.launch() }
        return app
    }
}
