import XCTest

/// Starts the iPhone app in Arabic right-to-left (`-AppleLanguages (ar)`,
/// `-AppleTextDirection YES`), opens the main screens (Reader, its sheets,
/// Library, Search Library, Settings, Shortcuts), checks element order and
/// frames, and fails if a Back button stands on the wrong side, a sheet's
/// trailing close button stands on the wrong side, or any visible element lies
/// outside the screen bounds (Q18).
///
/// Every step is named through `XCTContext.runActivity` and in assertion
/// messages so any failure names the exact screen and element. Nothing here
/// plays audio or types, so it is silent and runs on GitHub's simulator.
@MainActor
final class ArabicRTLUITests: TextMouthUITestCase {
    /// Animations off so snapshots read settled screens quickly.
    override class var showsAnimations: Bool { false }

    /// Launch arguments that start the app in Arabic with right-to-left layout.
    static let arabic = ["-AppleLanguages", "(ar)", "-AppleLocale", "ar_US", "-AppleTextDirection", "YES"]

    /// Arabic labels for the main screens and controls (from Localizable.xcstrings).
    private enum Arabic {
        static let library = "المكتبة"
        static let settings = "الإعدادات"
        static let play = "تشغيل"
        static let loading = "جارٍ التحميل"
        static let bookActions = "إجراءات الكتاب"
        static let whereAmI = "أين أنا؟"
        static let headings = "العناوين الرئيسية"
        static let goTo = "الانتقال إلى"
        static let bookmarks = "الإشارات المرجعية"
        static let sleepTimer = "مؤقت النوم"
        static let searchInBook = "بحث في الكتاب"
        static let bookSettings = "إعدادات الكتاب"
        static let searchLibrary = "بحث في المكتبة"
        static let shortcuts = "الاختصارات"
        static let addToLibrary = "إضافة إلى المكتبة"
        static let cancel = "إلغاء"
        static let close = "إغلاق"
        static let done = "تم"
        static let backToBook = "العودة إلى الكتاب"
        static let addBookmark = "إضافة إشارة مرجعية"
        static let newTimer = "مؤقت جديد"
        static let jumpToPercent = "الانتقال إلى النسبة المئوية"
        static let searchLibraryField = "البحث في المكتبة"
        static let skipForward = "تخطي للأمام"
        /// How iOS begins the name of a scroll bar, vertical or horizontal.
        static let scrollBar = "شريط تمرير"
    }

    /// Launches in Arabic into the reader with Alice loaded.
    override func launchReaderToRead(settingsAt section: SettingsSection?) throws -> XCUIApplication {
        try launchIntoTheReader(
            arguments: Self.arabic,
            settingsAt: section,
            playLabel: Arabic.play,
            loadingValue: Arabic.loading
        )
    }

    /// Only the reader offers Book Actions.
    override func readersOwnButton(in app: XCUIApplication) -> XCUIElement {
        app.buttons[Arabic.bookActions]
    }

    // MARK: - Step & Geometry Assertions

    /// Runs a named step so XCTest reports and failures name the exact screen.
    private func step(_ name: String, body: () throws -> Void) throws {
        try XCTContext.runActivity(named: name) { _ in
            try body()
        }
    }

    /// Fails unless the navigation bar's Back button exists, lies inside the
    /// screen, and stands on the right half (`midX > screen.midX`) in Arabic.
    private func assertBackOnRight(
        in bar: XCUIElement,
        of app: XCUIApplication,
        step stepName: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let screen = app.frame
        let button = bar.buttons.firstMatch
        XCTAssertTrue(
            button.appears(within: Self.patience),
            "[\(stepName)] Expected Back button in bar \(bar.identifier). Bars: \(barButtons(of: app))",
            file: file, line: line
        )
        let snap = try XCTUnwrap(
            Self.snapshot(of: button),
            "[\(stepName)] Could not snapshot Back button. Saw \(app.debugDescription)",
            file: file, line: line
        )
        XCTAssertFalse(
            snap.frame.isEmpty,
            "[\(stepName)] Back button \"\(snap.label)\" has empty frame",
            file: file, line: line
        )
        XCTAssertGreaterThan(
            snap.frame.midX, screen.midX,
            "[\(stepName)] Back button \"\(snap.label)\" stood on the wrong side at \(snap.frame), screen midX \(screen.midX)",
            file: file, line: line
        )
        XCTAssertGreaterThanOrEqual(
            snap.frame.minX, screen.minX - 2,
            "[\(stepName)] Back button \"\(snap.label)\" clipped past left edge: \(snap.frame) vs \(screen)",
            file: file, line: line
        )
        XCTAssertLessThanOrEqual(
            snap.frame.maxX, screen.maxX + 2,
            "[\(stepName)] Back button \"\(snap.label)\" clipped past right edge: \(snap.frame) vs \(screen)",
            file: file, line: line
        )
    }

    /// Fails unless a sheet's trailing toolbar button (`PhoneSheetButton`)
    /// exists, lies inside the screen, and stands on the left half
    /// (`midX < screen.midX`) in Arabic.
    private func assertTrailingSheetButtonOnLeft(
        titled buttonTitle: String,
        in bar: XCUIElement,
        of app: XCUIApplication,
        step stepName: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let screen = app.frame
        let button = bar.buttons[buttonTitle]
        XCTAssertTrue(
            button.appears(within: Self.patience),
            "[\(stepName)] Expected trailing button \"\(buttonTitle)\". Bars: \(barButtons(of: app))",
            file: file, line: line
        )
        let snap = try XCTUnwrap(
            Self.snapshot(of: button),
            "[\(stepName)] Could not snapshot \"\(buttonTitle)\"",
            file: file, line: line
        )
        XCTAssertFalse(snap.frame.isEmpty, "[\(stepName)] \"\(buttonTitle)\" has empty frame", file: file, line: line)
        XCTAssertLessThan(
            snap.frame.midX, screen.midX,
            "[\(stepName)] Trailing sheet button \"\(buttonTitle)\" stood on the wrong side at \(snap.frame), screen midX \(screen.midX)",
            file: file, line: line
        )
        XCTAssertGreaterThanOrEqual(
            snap.frame.minX, screen.minX - 2,
            "[\(stepName)] \"\(buttonTitle)\" clipped past left edge: \(snap.frame) vs \(screen)",
            file: file, line: line
        )
    }

    /// Fails if any on-screen element in `elements` has a horizontal frame that
    /// extends outside the app's screen bounds. The system's own scroll bars do in every language.
    private func assertElementsWithinScreen(
        _ elements: [Element],
        in app: XCUIApplication,
        step stepName: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let screen = app.frame
        XCTAssertFalse(elements.isEmpty, "[\(stepName)] Read no elements on screen", file: file, line: line)
        let outside = elements.filter { element in
            guard !element.frame.isEmpty, !element.label.contains(Arabic.scrollBar) else { return false }
            // Ignore lazy list rows scrolled vertically outside the viewport.
            guard element.frame.maxY > screen.minY && element.frame.minY < screen.maxY else { return false }
            return element.frame.minX < screen.minX - 2 || element.frame.maxX > screen.maxX + 2
        }
        if !outside.isEmpty {
            let report = outside.map { "\($0.label) (\($0.type.rawValue)) @ \($0.frame)" }.joined(separator: "; ")
            XCTFail("[\(stepName)] Elements outside screen \(screen): \(report)", file: file, line: line)
        }
    }

    /// Opens a reader sheet in Arabic, checks its trailing button position,
    /// expected element order, and screen bounds, then closes it.
    private func verifyReaderSheet(
        control: String,
        titled title: String,
        closeButton: String,
        expectedOrder: [String],
        in app: XCUIApplication
    ) throws {
        try step("Reader sheet: \(title)") {
            let elements = try openReaderSheet(
                control, titled: title, waitingFor: closeButton, under: Arabic.bookActions, in: app
            )
            keepScreenshot(of: app, named: "Arabic \(title)")
            try assertTrailingSheetButtonOnLeft(
                titled: closeButton, in: app.navigationBars[title], of: app, step: "Reader sheet: \(title)"
            )
            assertOrder(expectedOrder, in: elements)
            assertElementsWithinScreen(elements, in: app, step: "Reader sheet: \(title)")
            closeSheet(titled: title, with: closeButton, in: app)
        }
    }

    // MARK: - Main Screens in Arabic RTL

    /// Opens the Reader and each of its main sheets (Headings, Go To,
    /// Bookmarks, Sleep Timer, Search in Book, Book Settings) in Arabic RTL,
    /// verifying Back on the right, sheet close buttons on the left, element
    /// order, and every visible frame inside the screen.
    func testReaderAndMainSheetsInArabicRTL() throws {
        let app = try appToRead(on: .reader)

        try step("Reader screen in Arabic") {
            keepScreenshot(of: app, named: "Arabic Reader")
            let readerBar = app.navigationBars.firstMatch
            try assertBackOnRight(in: readerBar, of: app, step: "Reader screen in Arabic")
            let elements = try elementsInOrder(of: app)
            assertOrder([Arabic.play, Arabic.whereAmI, Arabic.bookActions], in: elements)
            assertElementsWithinScreen(elements, in: app, step: "Reader screen in Arabic")
        }

        try verifyReaderSheet(
            control: Arabic.headings, titled: Arabic.headings, closeButton: Arabic.backToBook,
            expectedOrder: [Arabic.headings, Arabic.backToBook], in: app
        )
        try verifyReaderSheet(
            control: Arabic.goTo, titled: Arabic.goTo, closeButton: Arabic.cancel,
            expectedOrder: [Arabic.goTo, Arabic.cancel, Arabic.jumpToPercent], in: app
        )
        try verifyReaderSheet(
            control: Arabic.bookmarks, titled: Arabic.bookmarks, closeButton: Arabic.done,
            expectedOrder: [Arabic.bookmarks, Arabic.done, Arabic.addBookmark], in: app
        )
        try verifyReaderSheet(
            control: Arabic.sleepTimer, titled: Arabic.sleepTimer, closeButton: Arabic.close,
            expectedOrder: [Arabic.sleepTimer, Arabic.close, Arabic.newTimer], in: app
        )
        try verifyReaderSheet(
            control: Arabic.searchInBook, titled: Arabic.searchInBook, closeButton: Arabic.backToBook,
            expectedOrder: [Arabic.searchInBook, Arabic.backToBook], in: app
        )
        try verifyReaderSheet(
            control: Arabic.bookSettings, titled: Arabic.bookSettings, closeButton: Arabic.done,
            expectedOrder: [Arabic.bookSettings, Arabic.done], in: app
        )

        handBack(app, on: .reader)
    }

    /// Leaves the Reader for the Library in Arabic RTL, checks Library order
    /// and frames, opens Search Library, Settings, and Shortcuts, and checks
    /// that Back stands on the right and every visible frame lies inside the
    /// screen on each screen.
    func testLibrarySearchSettingsAndShortcutsInArabicRTL() throws {
        let app = try launchReaderToRead(settingsAt: nil)
        let libraryBar = app.navigationBars[Arabic.library]

        try step("Return from Reader to Library in Arabic") {
            let readerBar = app.navigationBars.firstMatch
            try assertBackOnRight(in: readerBar, of: app, step: "Reader before Back")
            tap(readerBar.buttons.firstMatch, until: libraryBar, in: app, what: "Back to Library")
            keepScreenshot(of: app, named: "Arabic Library")
            let elements = try elementsInOrder(of: app)
            assertOrder([Arabic.library, Arabic.settings, Arabic.addToLibrary], in: elements)
            assertElementsWithinScreen(elements, in: app, step: "Library screen in Arabic")
        }

        try step("Search Library screen in Arabic") {
            let searchBar = app.navigationBars[Arabic.searchLibrary]
            tap(app.buttons[Arabic.searchLibrary], until: searchBar, in: app, what: "Search Library")
            keepScreenshot(of: app, named: "Arabic Search Library")
            try assertBackOnRight(in: searchBar, of: app, step: "Search Library screen in Arabic")
            let elements = try elementsInOrder(of: app)
            assertOrder([Arabic.searchLibrary, Arabic.searchLibraryField], in: elements)
            assertElementsWithinScreen(elements, in: app, step: "Search Library screen in Arabic")
            tap(searchBar.buttons.firstMatch, until: libraryBar, in: app, what: "Back from Search Library")
        }

        try step("Settings and Shortcuts screens in Arabic") {
            let settingsBar = app.navigationBars[Arabic.settings]
            tap(app.buttons[Arabic.settings], until: settingsBar, in: app, what: "Settings")
            keepScreenshot(of: app, named: "Arabic Settings")
            try assertBackOnRight(in: settingsBar, of: app, step: "Settings screen in Arabic")
            let settingsElements = try elementsInOrder(of: app)
            assertOrder([Arabic.settings], in: settingsElements)
            assertElementsWithinScreen(settingsElements, in: app, step: "Settings screen in Arabic")

            let shortcutsBar = app.navigationBars[Arabic.shortcuts]
            try pressInSettings(Arabic.shortcuts, until: shortcutsBar, in: app)
            keepScreenshot(of: app, named: "Arabic Shortcuts")
            try assertBackOnRight(in: shortcutsBar, of: app, step: "Shortcuts screen in Arabic")
            let shortcutsElements = try elementsInOrder(of: app)
            assertOrder([Arabic.shortcuts], in: shortcutsElements)
            assertElementsWithinScreen(shortcutsElements, in: app, step: "Shortcuts screen in Arabic")

            // Open one shortcut row to check shortcut text & Back in RTL. Its name stands between isolates (Q18).
            let skipRow = button(beginning: "\u{2068}" + Arabic.skipForward, in: app)
            try swipe(to: skipRow, towardTheEnd: true, in: app)
            let commandBar = app.navigationBars[Arabic.skipForward]
            tap(skipRow, until: commandBar, in: app, what: "Skip Forward shortcut row")
            try assertBackOnRight(in: commandBar, of: app, step: "Skip Forward shortcut screen in Arabic")
            let commandElements = try elementsInOrder(of: app)
            assertElementsWithinScreen(commandElements, in: app, step: "Skip Forward shortcut screen in Arabic")
            tap(commandBar.buttons.firstMatch, until: shortcutsBar, in: app, what: "Back from Skip Forward")
            tap(shortcutsBar.buttons.firstMatch, until: settingsBar, in: app, what: "Back from Shortcuts")
            tap(settingsBar.buttons.firstMatch, until: libraryBar, in: app, what: "Back from Settings")
        }
    }
}
