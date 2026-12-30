import XCTest

/// The Sync section of the iPhone's Settings (FR43), as VoiceOver reads it before sync is set up: the heading, what sync does,
/// the status "Sync is off.", and the two buttons that begin it. The library offers no Sync Now yet. The setup test
/// supplies its own temporary folder, so there is no system picker to dismiss.
///
/// The app runs in a sandbox of its own (TEXTMOUTH_UI_TEST). Nothing here makes sound or types.
@MainActor
final class SyncSettingsUITests: TextMouthUITestCase {
    /// The checks read Sync's controls and saved state. The system picker still opens with motion in FilePickerUITests.
    override class var showsAnimations: Bool { false }

    /// The first button of the section with sync off.
    private static let setUp = "Set Up Sync…"
    /// The second.
    private static let join = "Join Sync Folder…"
    /// The reading list's Keep switch, which the section shows only while sync is on (FU08).
    private static let keepReadingList = "Keep the reading list's books on this iPhone"

    /// Opens Settings from the library and scrolls until both of the section's buttons show, Set Up Sync… through Join Sync
    /// Folder…, which wait at the end of the screen: a list stopped as soon as the first could be touched had not yet made
    /// the second (train 1128-2138).
    private func openSettingsAtTheSyncSection() throws -> XCUIApplication {
        let app = try appToRead(on: .emptyLibrary, settingsAt: .sync)
        tap(app.buttons["Settings"], until: app.navigationBars["Settings"], in: app, what: "Settings")
        try scrollToTheRun(from: app.buttons[Self.setUp], through: app.buttons[Self.join], in: app)
        return app
    }

    /// The section reads in order after About: its heading, what it does, the status, and the two buttons, each a button with its
    /// own label.
    func testTheSectionReadsRightWithSyncOff() throws {
        let app = try openSettingsAtTheSyncSection()
        let elements = try elementsInOrder(of: app)
        assertOrder(
            [
                "About",
                "Sync",
                "Keeps your books, places, and bookmarks the same on your Mac and iPhone, through iCloud Drive.",
                "Sync is off.",
                Self.setUp,
                Self.join,
            ],
            in: elements
        )
        for label in [Self.setUp, Self.join] {
            XCTAssertTrue(
                elements.contains { $0.label == label && $0.type == .button },
                "\"\(label)\" is not a button:\n\(Self.describe(elements))"
            )
        }
        XCTAssertFalse(elements.contains { $0.label == "Sync Now" }, "Sync Now is offered before sync is set up")
        XCTAssertFalse(
            elements.contains { $0.label == Self.keepReadingList },
            "The reading list's Keep switch shows before sync is set up:\n\(Self.describe(elements))"
        )
        keepScreenshot(of: app, named: "Settings, Sync off")
        leaveSettings(in: app)
    }

    /// Use a temporary folder in place of the system picker. Where a book
    /// is wanted, import it before setting up sync. Nothing touches iCloud.
    private func setUpInSandbox(withBook: Bool) throws -> XCUIApplication {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent("sync-ui-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let environment = ["TEXTMOUTH_SYNC_FOLDER": parent.path]
        let app: XCUIApplication
        if withBook {
            app = try launchIntoTheReader(environment: environment, settingsAt: .sync)
            tap(app.navigationBars.buttons.element(boundBy: 0), until: app.buttons["Settings"], in: app, what: "Back")
        } else {
            app = try launch(sendingBookAt: nil, environment: environment, settingsAt: .sync)
        }
        openSettings(in: app)
        let setUp = app.buttons[Self.setUp]
        // Scrolled with the screen left still: a tap while the list still coasts from a swipe only stops the scroll, and
        // Set Up Sync… is never pressed (train 1129-0333, where the section still said "Sync is off." after the tap).
        try scrollToTheRun(from: setUp, through: app.buttons[Self.join], in: app)
        setUp.tap()
        // Sync turning on takes Set Up Sync… away. A tap a slow simulator lost leaves it there, and is made once more.
        if !setUp.waitForNonExistence(timeout: 10), setUp.exists, setUp.isHittable {
            setUp.tap()
        }

        // Sync is on: its two buttons are there, and the section no longer says it is off.
        let syncNow = app.buttons["Sync Now"]
        // Sync's two settings (Books on this device, and the days) now come before the buttons, which a list may not have
        // drawn yet: scroll until Sync Now is there.
        Self.repeatUntil(syncNow.waitForExistence(timeout: 3), atMost: 20) {
            app.swipeUp()
        }
        XCTAssertTrue(syncNow.appears(within: 60), "Sync Now never appeared:\n\(app.debugDescription)")
        return app
    }

    /// Once sync is on, a reader without a keyboard can ask for a sync
    /// without leaving the book or starting playback.
    func testSyncNowInBookActionsLeavesTheBookOpen() throws {
        let app = try setUpInSandbox(withBook: true)
        let row = button(beginning: Self.bookTitle, in: app)
        tap(app.navigationBars["Settings"].buttons.element(boundBy: 0), until: row, in: app, what: "Back")
        tap(row, until: app.buttons["Play"], in: app, what: Self.bookTitle)
        waitForTheReader(in: app)
        let sync = app.buttons["Sync Now"]
        openBookActions(until: sync, in: app)
        assertOrder(["Search Library…", "Sync Now", "Speak Info"], in: try elementsInOrder(of: app))
        sync.tap()
        XCTAssertTrue(sync.disappears(within: Self.patience), "The menu stayed open")
        XCTAssertTrue(app.buttons["Play"].becomesHittable(within: Self.patience), "Sync Now left the paused book")
    }

    /// The controls become Sync Now and Stop Syncing…, the status stops
    /// saying "Sync is off.", and Stop Syncing… asks before stopping.
    func testSetUpAndStopThroughASandboxFolder() throws {
        let app = try setUpInSandbox(withBook: false)
        let stop = app.buttons["Stop Syncing…"]
        // The reading list's Keep switch came with sync (FU08), directly before Sync Now, and is on, as the choice starts.
        // A list makes its rows as they near the screen, so a switch just above it is scrolled back to.
        let keep = app.switches[Self.keepReadingList]
        if !keep.waitForExistence(timeout: 3) {
            app.swipeDown()
        }
        XCTAssertTrue(keep.appears(within: Self.patience), "No Keep switch for the reading list with sync on:\n\(app.debugDescription)")
        XCTAssertEqual(keep.value as? String, "1", "The reading list's books are not kept to begin with")
        assertOrder([Self.keepReadingList, "Sync Now"], in: try elementsInOrder(of: app))
        Self.repeatUntil(stop.waitForExistence(timeout: 3), atMost: 20) {
            app.swipeUp()
        }
        XCTAssertTrue(stop.appears(within: Self.patience), "Stop Syncing… never appeared:\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons[Self.setUp].exists, "Set Up Sync… is still offered with sync on")
        let on = try elementsInOrder(of: app)
        XCTAssertFalse(on.contains { $0.label == "Sync is off." }, Self.describe(on))
        keepScreenshot(of: app, named: "Settings, Sync on")

        // Stop Syncing… asks first; Cancel changes nothing.
        stop.tap()
        let cancel = app.alerts.buttons["Cancel"]
        XCTAssertTrue(cancel.appears(within: Self.patience), "No question before stopping:\n\(app.debugDescription)")
        cancel.tap()
        XCTAssertTrue(app.buttons["Sync Now"].appears(within: Self.patience), "Cancel stopped sync")
        // Answering yes stops it, and the section is as it was.
        app.buttons["Stop Syncing…"].tap()
        let confirm = app.alerts.buttons["Stop Syncing"]
        XCTAssertTrue(confirm.appears(within: Self.patience), "No Stop Syncing in the question:\n\(app.debugDescription)")
        confirm.tap()
        XCTAssertTrue(app.buttons[Self.setUp].appears(within: Self.patience), "Stopping did not bring back Set Up Sync…")
        let off = try elementsInOrder(of: app)
        XCTAssertTrue(off.contains { $0.label.contains("Sync is off.") }, Self.describe(off))
    }

    /// Nothing called Sync Now is on the library's screen while sync is off, of any kind: a VoiceOver action is never a
    /// button, so every element's label is read, and the test fails if one says it. (That the summary line carries no such
    /// action is `PhoneSyncSettingsTests`'s: this screen can't list a line's actions.)
    func testTheLibraryShowsNothingCalledSyncNowWhileOff() throws {
        // Leave the next test the same empty library, ready for its visit to Settings.
        let app = try appToRead(on: .emptyLibrary, settingsAt: .sync)
        XCTAssertTrue(app.buttons["Settings"].appears(within: Self.patience), "No library:\n\(app.debugDescription)")
        let elements = try elementsInOrder(of: app)
        XCTAssertFalse(elements.contains { $0.label.contains("Sync Now") }, Self.describe(elements))
        handBack(app, on: .emptyLibrary)
    }
}
