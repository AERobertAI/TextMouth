import XCTest

/// The stand-in feed the iPhone's interface tests subscribe to without the
/// network (FR53), as the app's own stand-in server words it
/// (`PhoneUITestFeedStub`): its address, its title, and its newest episode.
enum StandInFeed {
    /// The feed's address, typed into Add Feed (`PhoneUITestFeedStub.feedAddress`).
    static let address = "https://feeds.textmouth.test/atlas.xml"
    /// The feed's title.
    static let title = "The Tactile Atlas"
    /// The title of its newest episode.
    static let newestEpisode = "A map you can touch"
    /// The Add Feed sheet's address field, by its label.
    static let addressLabel = "Feed or web page address"
}

/// What the interface tests of feeds share (`FeedUITests`, `FeedInfoUITests`):
/// a launch that serves the stand-in feed, the way into the Add Feed sheet,
/// a subscription to the stand-in feed, and its newest episode open in the
/// reader.
///
/// **No network.** The app a UI test launches answers one address of its own
/// and serves every episode as the silent audio file the launch names
/// (`PhoneUITestFeedStub`, debug builds, a sandboxed launch only).
extension TextMouthUITestCase {
    /// Launches with an empty library and the stand-in feed's episode file: a silent WAV of `episodeSeconds`, long enough
    /// that Play finds it still playing. `arguments` and `environment` are added to the launch's.
    func launchWithTheStandInFeed(
        arguments: [String] = [], environment: [String: String] = [:], episodeSeconds: Int = 30
    ) throws -> XCUIApplication {
        let episode = try writeSilentWAV(named: "feed-episode-\(UUID().uuidString).wav", seconds: episodeSeconds)
        return try launch(
            sendingBookAt: nil, arguments: arguments,
            environment: environment.merging(["TEXTMOUTH_UI_FEED_EPISODE": episode]) { _, new in new }
        )
    }

    /// Opens Add to Library, then Add Feed…, and waits for the sheet.
    func openAddFeed(in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["Add to Library"].appears(within: Self.patience), "No Add to Library:\n\(app.debugDescription)")
        app.buttons["Add to Library"].tap()
        XCTAssertTrue(app.buttons["Add Feed…"].appears(within: Self.patience), "No Add Feed… in the sheet:\n\(app.debugDescription)")
        app.buttons["Add Feed…"].tap()
        XCTAssertTrue(
            app.textFields[StandInFeed.addressLabel].waitForExistence(timeout: Self.patience),
            "The Add Feed sheet never opened:\n\(app.debugDescription)"
        )
    }

    /// Open a feed picker, make a folder and verify the value VoiceOver
    /// gets back on the original row. Callers opt in to keyboard sound.
    func makeFeedFolder(_ name: String, from label: String, title: String, in app: XCUIApplication) throws {
        let row = app.buttons[label]
        try swipe(to: row, towardTheEnd: true, in: app)
        let choices = app.navigationBars[title]
        tap(row, until: choices, in: app, what: label)
        let make = choices.buttons["New Folder..."]
        let form = app.navigationBars["New Folder"]
        tap(make, until: form, in: app, what: "New Folder in \(title)")
        // The sheet has one field. XCTest may identify it by the placeholder
        // "Folder name" or the spoken label "New folder name".
        try type(name, into: app.textFields.firstMatch, named: "New folder name", in: app)
        form.buttons["Create"].tap()
        XCTAssertTrue(form.disappears(within: Self.patience), "Create did not close New Folder")
        XCTAssertTrue(choices.disappears(within: Self.patience), "The folder picker stayed open")
        XCTAssertTrue(row.appears(within: Self.patience), "The sheet closed with its picker")
        XCTAssertEqual(row.value as? String, name, "The new folder was not selected")
    }

    /// Subscribes to the stand-in feed through the Add Feed sheet, and returns its row in the Library's Feeds section
    /// once the sheet has closed and the feed is listed. It types the address, so the caller first asks whether sound
    /// is allowed (`requireSound`).
    func subscribeToTheStandInFeed(in app: XCUIApplication) throws -> XCUIElement {
        openAddFeed(in: app)
        try type(StandInFeed.address, intoFieldLabeled: StandInFeed.addressLabel, in: app)
        app.buttons["Subscribe"].tap()
        let feed = button(beginning: "\(StandInFeed.title), Feed", in: app)
        XCTAssertTrue(feed.waitForExistence(timeout: Self.patience), "The feed was not listed after Subscribe:\n\(app.debugDescription)")
        return feed
    }

    /// Subscribes to the stand-in feed, opens its folder, and opens its newest episode, which downloads it and opens the
    /// reader on it; Play is never pressed. Returns the episode's row as it was before the download, "Not Downloaded",
    /// for a test that goes back to the folder to wait for that row to go.
    func openTheNewestEpisode(in app: XCUIApplication) throws -> XCUIElement {
        let feed = try subscribeToTheStandInFeed(in: app)
        feed.tap()
        let notDownloaded = button(beginning: "\(StandInFeed.newestEpisode), Not Downloaded", in: app)
        XCTAssertTrue(notDownloaded.appears(within: Self.patience), "No row for the newest episode:\n\(app.debugDescription)")
        notDownloaded.tap()
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: Self.patience), "The reader never opened on the episode:\n\(app.debugDescription)")
        return notDownloaded
    }

    /// Waits until the episode the reader opened has loaded, and plays it. Skips the test where sound isn't allowed.
    func playTheOpenEpisode(in app: XCUIApplication) throws {
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == nil OR value != %@", "Loading"), object: app.buttons["Play"])
        XCTAssertEqual(XCTWaiter().wait(for: [loaded], timeout: Self.patience), .completed, "The episode never finished loading")
        try pressPlay(in: app)
    }

    /// Downloads the stand-in feed's newest episode by opening it, plays it when `playing`, goes back to the feed's folder,
    /// and returns the episode's row there, which is a downloaded book's now.
    func downloadTheNewestEpisode(in app: XCUIApplication, playing: Bool = false) throws -> XCUIElement {
        let notDownloaded = try openTheNewestEpisode(in: app)
        if playing { try playTheOpenEpisode(in: app) }
        tap(app.navigationBars.buttons.element(boundBy: 0), until: app.navigationBars[StandInFeed.title], in: app, what: "Back")
        XCTAssertTrue(notDownloaded.waitForNonExistence(timeout: Self.patience), "The episode's row still says Not Downloaded:\n\(app.debugDescription)")
        let episode = button(beginning: StandInFeed.newestEpisode, in: app)
        XCTAssertTrue(episode.waitForExistence(timeout: Self.patience), "No row for the downloaded episode:\n\(app.debugDescription)")
        return episode
    }
}
