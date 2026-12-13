import XCTest

/// Feed Info… and the commands on every feed on the iPhone, as XCUITest reads
/// them in the simulator (FR53, phase F4): the order VoiceOver moves through
/// Feed Info in, what each of its controls says, and the list of folders its
/// folder row opens; and the three commands that end Settings' Feeds section,
/// with what Export OPML… says while there is nothing to export.
///
/// **No network.** The feed is the app's own stand-in (`FeedUITestSupport.swift`).
///
/// **Sound.** Subscribing types the feed's address, so the test of Feed Info
/// runs only where nobody is listening (`requireSound`). The test of
/// Settings types nothing and plays nothing. Neither opens the system's file
/// picker, which belongs to another process.
final class FeedInfoUITests: TextMouthUITestCase {
    // MARK: - What Feed Info Says

    /// The folder row's label, which also titles the list of folders it opens.
    private static let folderLabel = "Folder the feed's downloads go to"
    /// The switch that makes the feed follow the global "List and download" choice, naming the standard one.
    private static let followsGlobalPolicy = "Use the global setting (Every item listed, newest 5 downloaded)"
    /// The switch that makes the feed follow the global days before a played download is deleted, naming the standard ones.
    private static let followsGlobalDays = "Use the global setting (Delete downloads after playing: 1 day)"

    /// Every element of the sheet titled `title`, which is longer than the display: the sheet as it stands, then
    /// swiped up a page at a time until a page adds nothing new, at most `limit` times. A form makes its rows lazily,
    /// so one snapshot holds only the rows near the screen. Each new element joins at the end, so the whole is in the
    /// order the sheet was met.
    private func elementsOfLongSheet(titled title: String, in app: XCUIApplication, limit: Int = 10) throws -> [Element] {
        var all = try elementsOfSheet(titled: title, in: app)
        // What has been met, by kind and label: a scrolled sheet shows the same row twice at the edges.
        var met = Set(all.map { "\($0.type.rawValue)|\($0.label)" })
        for _ in 0..<limit {
            app.swipeUp()
            try waitUntilStill(app)
            let fresh = try elementsOfSheet(titled: title, in: app).filter { met.insert("\($0.type.rawValue)|\($0.label)").inserted }
            if fresh.isEmpty { break }
            all.append(contentsOf: fresh)
        }
        return all
    }

    /// Subscribes to the stand-in feed and opens Feed Info… from its row's menu, as a person holding the row down does;
    /// VoiceOver finds the same command on the row's Actions rotor.
    private func openFeedInfo(in app: XCUIApplication) throws {
        let feed = try subscribeToTheStandInFeed(in: app)
        feed.press(forDuration: 1.5)
        let command = app.buttons["Feed Info…"]
        XCTAssertTrue(command.waitForExistence(timeout: Self.patience), "The feed's row has no Feed Info…:\n\(app.debugDescription)")
        command.tap()
        XCTAssertTrue(
            app.navigationBars[StandInFeed.title].waitForExistence(timeout: Self.patience),
            "Feed Info never opened:\n\(app.debugDescription)"
        )
    }

    // MARK: - Feed Info

    /// Feed Info reads the feed's title, Done, what the feed says of itself, its description, the folder its downloads
    /// go to, the feed's two exceptions under their heading, each begun by the switch naming the global setting it
    /// follows, and last Unsubscribe and Delete Feed…. Each of the feed's own controls says its value, worded for the
    /// feed's episodes. The folder row opens the list of folders under its own title, and Cancel closes it. Types the
    /// feed's address, so it runs only where nobody listens.
    func testFeedInfoReadsInItsOrderAndSaysItsValues() throws {
        try requireSound("Typing the feed's address")
        let app = try launchWithTheStandInFeed()
        try openFeedInfo(in: app)
        // As it first appears, before anything is scrolled.
        try audit(
            app,
            screen: "Feed Info",
            informing: .dynamicType,
            accepting: [.navigationTitle(StandInFeed.title), .barItem("Done"), .dimmedButton("List and download")]
                + Accepted.sectionHeader("Description") + Accepted.sectionHeader("This Feed's Settings")
        )

        let elements = try elementsOfLongSheet(titled: StandInFeed.title, in: app)
        assertOrder([
            StandInFeed.title, "Done",
            "Address, \(StandInFeed.address)", "Web site, https://feeds.textmouth.test/", "Episodes, 2 episodes…", "Last check, …",
            "Subscribed, …",
            "Description",
            Self.folderLabel,
            "Choosing another folder lists the feed's episodes and articles there instead, those already downloaded too.",
            "This Feed's Settings",
            Self.followsGlobalPolicy, "List and download", "How many of the newest",
            Self.followsGlobalDays, "Delete downloads after playing", "Never delete played downloads",
            "Unsubscribe", "Delete Feed…",
        ], in: elements)
        // Each control is one element that says its value: the feed's own choice and number, worded for its episodes,
        // and the two switches on, since a new feed follows the global settings.
        let values = [
            ("List and download", "Every episode listed, newest 5 downloaded"), ("How many of the newest", "5 episodes"),
            ("Delete downloads after playing", "1 day"), (Self.followsGlobalPolicy, "1"), (Self.followsGlobalDays, "1"),
            ("Never delete played downloads", "0"),
        ]
        for (label, value) in values {
            let control = elements.first { $0.label == label }
            XCTAssertEqual(control?.value, value, "\(label) does not say its value: \(Self.describe(elements))")
        }
        keepScreenshot(of: app, named: "Feed Info, its end")

        // The folder row opens the list of folders, a sheet of the app's own, under the row's own title.
        try swipeThroughTheList(of: app, towardTheEnd: false)
        let folder = app.buttons[Self.folderLabel]
        try swipeThroughTheList(of: app, towardTheEnd: true) { folder.exists && folder.isHittable }
        XCTAssertTrue(folder.exists && folder.isHittable, "No folder row:\n\(app.debugDescription)")
        XCTAssertEqual(folder.value as? String, StandInFeed.title, "The folder row does not say the feed's folder as its value")
        tap(folder, until: app.navigationBars[Self.folderLabel], in: app, what: Self.folderLabel)
        let choices = try elementsOfSheet(titled: Self.folderLabel, in: app)
        assertOrder([Self.folderLabel, "Cancel", StandInFeed.title], in: choices)
        XCTAssertTrue(app.buttons[StandInFeed.title].isSelected, "The feed's folder is not marked selected")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(
            app.navigationBars[Self.folderLabel].waitForNonExistence(timeout: Self.patience),
            "Cancel left the list of folders open:\n\(app.debugDescription)"
        )
        XCTAssertEqual(folder.value as? String, StandInFeed.title, "Cancel changed the folder")

        // Done closes Feed Info, with the feed still subscribed to.
        app.buttons["Done"].tap()
        XCTAssertTrue(
            app.navigationBars[StandInFeed.title].waitForNonExistence(timeout: Self.patience),
            "Done left Feed Info open:\n\(app.debugDescription)"
        )
        XCTAssertTrue(button(beginning: "\(StandInFeed.title), Feed", in: app).exists, "Done took the feed away")
    }

    // MARK: - Settings, Feeds: the Commands on Every Feed

    /// Settings' Feeds section ends with Refresh All Feeds Now, Import OPML…, and Export OPML…, in that order, after
    /// Download on cellular. With no feed, Refresh All Feeds Now is dimmed, and Export OPML… opens no exporter: an
    /// alert says there are no subscriptions to export, and OK closes it. Nothing is typed, and nothing sounds.
    func testSettingsFeedsSectionEndsWithTheCommandsOnEveryFeed() throws {
        let app = try launch(sendingTheBook: false)
        tap(app.buttons["Settings"], until: app.navigationBars["Settings"], in: app, what: "Settings")
        let refresh = app.buttons["Refresh All Feeds Now"]
        let export = app.buttons["Export OPML…"]
        try scrollToTheRun(from: refresh, through: export, in: app)

        assertOrder(["Refresh All Feeds Now", "Import OPML…", "Export OPML…"], in: try elementsInOrder(of: app))
        XCTAssertFalse(refresh.isEnabled, "Refresh All Feeds Now can be pressed with no feed to refresh")
        XCTAssertTrue(app.buttons["Import OPML…"].isEnabled)
        keepScreenshot(of: app, named: "Settings, Feeds, the commands")

        export.tap()
        let alert = app.alerts["Couldn't Export Subscriptions"]
        XCTAssertTrue(alert.waitForExistence(timeout: Self.patience), "Export OPML… said nothing with no subscription:\n\(app.debugDescription)")
        XCTAssertTrue(alert.staticTexts["There are no subscriptions to export."].exists, "The alert does not say why:\n\(app.debugDescription)")
        alert.buttons["OK"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: Self.patience), "OK left the alert open:\n\(app.debugDescription)")
        XCTAssertTrue(export.exists, "The alert's closing took Settings away:\n\(app.debugDescription)")
    }
}
