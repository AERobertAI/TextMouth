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
        let app = try launch(opening: Self.ownBook("FormattedTreeSample.md"))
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
    /// empty library, the later ones a library with books and windows that must not come back. The first book comes again
    /// at the end, as one that the library has already.
    func testABookOpenedWhileNotRunningShowsAWindow() throws {
        let books = ["alice.epub", "pride.txt", "frankenstein.html", "alice.docx"].map { ($0, Self.ownBook($0)) }
        var windowless: [String] = []
        for (name, book) in books + books.prefix(1) {
            let app = try launch(opening: book)
            let began = Date()
            let came = app.windows.firstMatch.waitForExistence(timeout: Self.launchPatience)
            // Each launch leaves its line in the log, so that a slow window is seen as well as a missing one.
            print("LAUNCH_BY_FILE \(name): \(came ? "a window" : "NO WINDOW") after \(Date().timeIntervalSince(began)) s")
            if !came { windowless.append("\(name):\n\(app.debugDescription)") }
            app.terminate()
        }
        XCTAssertTrue(windowless.isEmpty, "No window for \(windowless.count) of 5 launches:\n\(windowless.joined(separator: "\n"))")
    }

    /// After TextMouth was ended by force, macOS opens its windows again at the next launch, whatever the app asks for at an
    /// ordinary quit: a reader that had been open for 20 s or longer came back alone, without the Library (B384). After 3 and
    /// 10 s none did, so the reader stays open for 30 here.
    func testNoReaderComesBackAfterTextMouthWasEndedByForce() throws {
        // An ordinary quit first, so that no window of an earlier test is running or remembered.
        let earlier = try launch()
        XCTAssertTrue(earlier.windows.firstMatch.waitForExistence(timeout: Self.patience), "No window:\n\(earlier.debugDescription)")
        earlier.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(earlier.wait(for: .notRunning, timeout: Self.patience), "TextMouth didn't quit")

        let read = try launch(opening: Self.ownBook("format-samples/fb2/harbour-utf8.fb2"))
        waitForReader(of: "Harbour Notes by A. Sample", in: read)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 30))
        // XCTest ends the app by force.
        read.terminate()
        XCTAssertTrue(read.wait(for: .notRunning, timeout: Self.patience), "TextMouth didn't end")

        let app = try launch()
        let library = app.windows.matching(NSPredicate(format: "title BEGINSWITH 'Library'")).firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: Self.patience), "No Library:\n\(app.debugDescription)")
        let reader = app.windows.matching(NSPredicate(format: "title BEGINSWITH 'Book: '")).firstMatch
        XCTAssertFalse(reader.waitForExistence(timeout: 3), "The reader came back")
    }

    /// The Library and a book's window open where and as large as they were left (B385). SwiftUI forgets that for windows that
    /// don't come back by themselves, as these don't (B384), and it centers a new window, so the place is looked at too.
    func testWindowsOpenAsTheyWereLeft() throws {
        var left: [String: CGRect] = [:]
        for book in ["format-samples/fb2/tariff-office.fb2", "format-samples/odt/handwritten.odt"].map(Self.ownBook) {
            let app = try launch()
            for title in ["Library", "Book: "] {
                if title != "Library" { app.open(book) }
                let window = app.windows.matching(NSPredicate(format: "title BEGINSWITH %@", title)).firstMatch
                XCTAssertTrue(window.waitForExistence(timeout: Self.launchPatience), "No window \(title):\n\(app.debugDescription)")
                // A window that has just come may still move.
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 3))
                if let frame = left[title] {
                    XCTAssertEqual(window.frame, frame, title)
                    continue
                }
                let opened = window.frame
                let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
                corner.click(forDuration: 0.4, thenDragTo: corner.withOffset(CGVector(dx: -90, dy: 60)))
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
                left[title] = window.frame
                XCTAssertNotEqual(window.frame.size, opened.size, "\(title) kept its size, so nothing is proven")
            }
            app.typeKey("q", modifierFlags: .command)
            XCTAssertTrue(app.wait(for: .notRunning, timeout: 20), "TextMouth didn't quit")
        }
    }

    /// View > Show Text As chooses how the text shows, by the menu's own keys, as a VoiceOver user goes through it, and by the
    /// pointer. Each way chooses Formatted Text from Plain Text. One that fails doesn't stop the other, and its line in the log
    /// says what came of it.
    func testTheViewMenuChoosesHowTheTextShows() throws {
        let app = try launch(opening: Self.ownBook("sample.md"))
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
        // A reader's title names the author too.
        let title = "The Lighthouse Operator's Handbook by Harriet Pemberton"
        let app = try launch(opening: Self.ownBook("test_book.docx"))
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

    /// Ask for the Stats tree from another process, as VoiceOver does
    /// (B500). The hosted test exercises the same rows with a finished
    /// book and a live refresh. This one includes the Settings toolbar.
    func testOpeningStatsInSettingsExposesAllSixFigures() throws {
        let app = try launch()
        continueAfterFailure = false
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: Self.patience), "No Library window")
        let identifiers = [
            "today", "thisWeek", "allTime", "currentStreak", "booksFinishedThisYear", "booksFinishedAllTime",
        ].map { "readingStats." + $0 }
        let stats = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@ OR title == %@", "Stats", "Stats")
        ).firstMatch
        let today = app.descendants(matching: .any).matching(identifier: "readingStats.today").firstMatch

        // Check a fresh window and a return to the tab remembered by Settings.
        for _ in 0..<2 {
            app.typeKey(",", modifierFlags: .command)
            XCTAssertTrue(stats.waitForExistence(timeout: 20), app.debugDescription)
            stats.click()
            XCTAssertTrue(today.waitForExistence(timeout: 20), app.debugDescription)
            let rows = try FormattedTreeSample.elements(below: app).filter { identifiers.contains($0.identifier) }
            XCTAssertEqual(rows.map(\.identifier), identifiers, FormattedTreeSample.described(rows))
            for row in rows {
                XCTAssertFalse(FormattedTreeSample.words(of: row).isEmpty, row.identifier)
            }
            app.typeKey("w", modifierFlags: .command)
            XCTAssertTrue(today.waitForNonExistence(timeout: 20), "Stats stayed open")
        }
    }

    /// The tabs of Settings in their order, each with a control or a text that it alone shows, by its label or its identifier.
    private static let settingsTabs: [(name: String, own: String)] = [
        ("Voice", "Preview selected voice"), ("Playback", "Skip forward unit"), ("Shortcuts", "Try a Double Press"),
        ("Text", "Add a new substitution rule"), ("Braille", "Braille file characters"),
        ("Sounds", "Reset all sound effects to defaults"), ("Stats", "readingStats.today"), ("Library", "New View…"),
        ("Feeds", "Refresh All Feeds Now"), ("Storage", "Rebuild TextMouth directory"), ("Miscellaneous", "Edit Interface Text…"),
    ]

    /// Every tab of Settings can be read whole from another process, as VoiceOver reads it: the label, value and identifier
    /// of each element. Reading Stats ended TextMouth once (B500), by a label that SwiftUI and AppKit asked each other for
    /// without end, and no test read the other tabs (B502). Each tab leaves its line in the log.
    func testEveryTabOfSettingsCanBeReadWhole() throws {
        let app = try launch()
        continueAfterFailure = false
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: Self.patience), "No Library window")
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows["com_apple_SwiftUI_Settings_window"]
        XCTAssertTrue(settings.waitForExistence(timeout: 20), "No Settings:\n\(app.debugDescription)")

        // From here on each failure names its tab, and the tabs after it are read all the same.
        continueAfterFailure = true
        // The window's own toolbar says which tabs there are, so a tab that is added later can't be passed over in silence.
        let toolbar = settings.toolbars.buttons.allElementsBoundByIndex.map { $0.label.isEmpty ? $0.title : $0.label }
        XCTAssertEqual(
            Set(toolbar), Set(Self.settingsTabs.map(\.name)),
            "The tabs are not the ones this test reads: give settingsTabs the new one.\n\(settings.debugDescription)"
        )
        for (name, own) in Self.settingsTabs {
            settings.buttons[name].firstMatch.click()
            let words = NSPredicate(format: "label == %@ OR title == %@ OR identifier == %@", own, own, own)
            let came = settings.descendants(matching: .any).matching(words).firstMatch.waitForExistence(timeout: 20)
            guard came, let elements = try? FormattedTreeSample.elements(below: settings) else {
                // A program that crashed counts as running until its crash report is written.
                let ended = app.wait(for: .notRunning, timeout: 30)
                print("SETTINGS_TAB \(name): \(ended ? "TEXTMOUTH ENDED" : "NOT SHOWN")")
                XCTFail(ended ? "TextMouth ended while \(name) was read" : "\(name) doesn't show \(own):\n\(app.debugDescription)")
                if ended { return }
                continue
            }
            print("SETTINGS_TAB \(name): \(elements.count) elements read")
            XCTAssertTrue(settings.exists, "TextMouth doesn't answer any more after \(name) was read")
            if name == "Storage" { checkLocationRow(among: elements) }
        }
    }

    /// The Location row of Settings, Storage, says the library's path and whether that is the default place, each once.
    private func checkLocationRow(among elements: [any XCUIElementSnapshot]) {
        // The tests of a run share the library in its default place, and no test moves it. The Logs section's line names a
        // folder inside it, which is no second reading.
        for parts in [["/.TextMouth"], ["Default location", "Custom location"]] {
            let saying = elements.filter { element in
                FormattedTreeSample.words(of: element).contains { words in
                    !words.contains("/.TextMouth/") && parts.contains { words.contains($0) }
                }
            }
            XCTAssertEqual(
                saying.count, 1,
                "Storage says \(parts.joined(separator: " or ")) \(saying.count) times:\n\(FormattedTreeSample.described(elements))"
            )
        }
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

    /// The names given to `ownBook(_:)`: the tests of a run share a library.
    private static var opened: Set<String> = []

    /// The repository's sample `name`, for one test and one launch alone. Opened again, a book brings up the question about a
    /// duplicate, and no reader.
    private static func ownBook(_ name: String) -> URL {
        XCTAssertTrue(opened.insert(name).inserted, "\(name) has been opened before, so TextMouth asks about a duplicate")
        return URL(fileURLWithPath: FormattedTreeSample.path).deletingLastPathComponent().appendingPathComponent(name)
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
