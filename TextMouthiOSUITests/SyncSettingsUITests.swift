import XCTest

/// The Sync section of the iPhone's Settings (FR43), as VoiceOver reads it before sync is set up: the heading, what sync does,
/// the status "Sync is off.", and the two buttons that begin it. Nothing is chosen, so no folder is made, no picker opens, and no
/// file is touched; and the library's summary offers no Sync Now yet (nothing is added before a folder is chosen).
///
/// The app runs in a sandbox of its own (TEXTMOUTH_UI_TEST). Nothing here makes sound or types.
@MainActor
final class SyncSettingsUITests: TextMouthUITestCase {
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
        let app = try launch(sendingTheBook: false)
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
    }

    /// Turns sync on in Settings through a sandbox folder: the Debug seam (TEXTMOUTH_SYNC_FOLDER) takes the test's folder for
    /// the one the picker would give, since a test can't drive the system's picker. Nothing here touches iCloud Drive or the
    /// person's library: the folder is made in the test's own temporary folder.
    private func setUpSyncInASandboxFolder(textSize: String? = nil) throws -> XCUIApplication {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent("sync-ui-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let app = try launch(sendingBookAt: nil, textSize: textSize, environment: ["TEXTMOUTH_SYNC_FOLDER": parent.path])
        tap(app.buttons["Settings"], until: app.navigationBars["Settings"], in: app, what: "Settings")
        let setUp = app.buttons[Self.setUp]
        // Scrolled with the screen left still: a tap while the list still coasts from a swipe only stops the scroll, and
        // Set Up Sync… is never pressed (train 1129-0333, where the section still said "Sync is off." after the tap).
        try scrollToTheRun(from: setUp, through: app.buttons[Self.join], in: app)
        setUp.tap()
        // Sync turning on takes Set Up Sync… away. A tap a slow simulator lost leaves it there, and is made once more.
        if !setUp.waitForNonExistence(timeout: 10), setUp.exists, setUp.isHittable {
            setUp.tap()
        }
        return app
    }

    /// Set Up through a sandbox folder, then Stop, as VoiceOver reads them: sync turns on, the controls become Sync Now and
    /// Stop Syncing…, the status stops saying "Sync is off.", and Stop Syncing… asks first and puts the section back.
    func testSetUpAndStopThroughASandboxFolder() throws {
        let app = try setUpSyncInASandboxFolder()
        // Sync is on: its two buttons are there, and the section no longer says it is off.
        let syncNow = app.buttons["Sync Now"]
        let stop = app.buttons["Stop Syncing…"]
        // Sync's two settings (Books on this device, and the days) now come before the buttons, which a list may not have
        // drawn yet: scroll until Sync Now is there.
        Self.repeatUntil(syncNow.waitForExistence(timeout: 3), atMost: 20) {
            app.swipeUp()
        }
        XCTAssertTrue(syncNow.appears(within: 60), "Sync Now never appeared:\n\(app.debugDescription)")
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

    /// Stop Syncing… asks at the largest text too, where the section's first row is a screen or more above it. The question
    /// hung on that row, which the list had let go of by then, so pressing the button did nothing (FR107).
    func testStopSyncingAsksAtTheLargestText() throws {
        let app = try setUpSyncInASandboxFolder(textSize: Self.largestText)
        let stop = app.buttons["Stop Syncing…"]
        try Self.repeatUntil(stop.exists && stop.isHittable, atMost: 30) {
            app.swipeUp()
            try waitUntilStill(app)
        }
        let cancel = app.alerts.buttons["Cancel"]
        tap(stop, until: cancel, in: app, what: "Stop Syncing…")
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: Self.patience), "Cancel left the question up:\n\(app.debugDescription)")
        XCTAssertTrue(stop.exists, "Cancel stopped sync:\n\(app.debugDescription)")
    }

    /// Nothing called Sync Now is on the library's screen while sync is off, of any kind: a VoiceOver action is never a
    /// button, so every element's label is read, and the test fails if one says it. (That the summary line carries no such
    /// action is `PhoneSyncSettingsTests`'s: this screen can't list a line's actions.)
    func testTheLibraryShowsNothingCalledSyncNowWhileOff() throws {
        let app = try launch(sendingTheBook: false)
        XCTAssertTrue(app.buttons["Settings"].appears(within: Self.patience), "No library:\n\(app.debugDescription)")
        let elements = try elementsInOrder(of: app)
        XCTAssertFalse(elements.contains { $0.label.contains("Sync Now") }, Self.describe(elements))
    }
}
