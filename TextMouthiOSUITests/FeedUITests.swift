import XCTest

/// Feeds on the iPhone, as XCUITest reads them in the simulator (FR53, phase
/// F1): the Add Feed sheet's order and audit; and, from a subscription to a
/// stand-in feed, the feed in the Library, its folder's items, one episode
/// downloaded and opened in the reader, Play, and the download deleted while
/// it plays.
///
/// **No network.** The app a UI test launches answers one address of its own,
/// `https://feeds.textmouth.test/atlas.xml`, and serves every episode as the
/// silent audio file the launch names (`PhoneUITestFeedStub`, debug builds, a
/// sandboxed launch only).
///
/// **Sound.** Subscribing types the address and playing presses Play, so the
/// tests that do both run only where nobody is listening, as every test of
/// the app that types or plays does (`requireSound`); the file they play is
/// silent, but the keyboard clicks and the simulator plays through the Mac's
/// speakers.
final class FeedUITests: TextMouthUITestCase {
    // The stand-in feed, the launch that serves it, and the way into Add Feed are shared with Feed Settings' tests
    // (`FeedUITestSupport.swift`).

    // MARK: - Add Feed

    /// The Add Feed sheet reads its heading, Cancel, the address field with its help line, Subscribe, the row for the
    /// feed's folder, then the search, and passes the audit; Cancel closes it with nothing subscribed.
    func testTheAddFeedSheetHasItsOrder() throws {
        let app = try launchWithTheStandInFeed(environment: Self.withoutAnimations)
        openAddFeed(in: app)

        let elements = try elementsOfSheet(titled: "Add Feed", in: app)
        assertOrder([
            "Add Feed", "Cancel", StandInFeed.addressLabel, "A feed address, such as a link ending in .rss or .xml…", "Subscribe",
            "Folder to hold the feed's own folder", "Search for a podcast",
        ], in: elements)
        let accepted: [Accepted] = [
            .navigationTitle("Add Feed"), .barItem("Cancel"), .dimmedButton("Subscribe"), .dimmedButton("Search"),
            .clippedField(StandInFeed.addressLabel),
        ] + Accepted.sectionHeader("Search for a podcast")
        try audit(app, screen: "Add Feed sheet", accepting: accepted)

        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: Self.patience), "Cancel did not return to the Library:\n\(app.debugDescription)")
        XCTAssertFalse(button(beginning: StandInFeed.title, in: app).exists, "Cancel subscribed")
    }

    /// A cancelled New Folder keeps the picker open. Create returns to
    /// Add Feed, which can be cancelled without undoing the new folder.
    func testAddFeedCanMakeItsParentWithoutSubscribing() throws {
        try requireSound("Typing a folder name")
        let app = try launchWithTheStandInFeed()
        openAddFeed(in: app)
        let label = "Folder to hold the feed's own folder"
        let title = "Put the feed's folder in"
        let folder = app.buttons[label]
        let choices = app.navigationBars[title]
        try swipe(to: folder, towardTheEnd: true, in: app)
        let previous = folder.value as? String
        tap(folder, until: choices, in: app, what: label)
        let form = app.navigationBars["New Folder"]
        tap(choices.buttons["New Folder..."], until: form, in: app, what: "New Folder")
        closeSheet(titled: "New Folder", with: "Cancel New Folder", in: app)
        XCTAssertTrue(choices.appears(within: Self.patience), "Cancel closed both sheets")
        closeSheet(titled: title, with: "Cancel", in: app)
        XCTAssertEqual(folder.value as? String, previous)

        try makeFeedFolder("Lectures", from: label, title: title, in: app)
        closeSheet(titled: "Add Feed", with: "Cancel", in: app)
        XCTAssertTrue(app.buttons["Lectures, 0 books"].appears(within: Self.patience))
        XCTAssertFalse(button(beginning: StandInFeed.title, in: app).exists)
    }

    // MARK: - Subscribe, List, Download, Play

    /// Subscribing to the stand-in feed lists it in the Library's Feeds section, the Feeds view lists it alone, its folder
    /// lists its two episodes, each said in the Mac's words and offering its commands, and opening one downloads it, opens
    /// it in the reader, and plays. Types and plays, so it runs only where nobody listens.
    func testSubscribingListsTheFeedItsEpisodesAndPlaysOne() throws {
        try requireSound("Typing the feed's address, and pressing Play")
        let app = try launchWithTheStandInFeed()
        // The sheet closes, and the feed is a row of the Library's Feeds section.
        _ = try subscribeToTheStandInFeed(in: app)
        let top = try elementsInOrder(of: app)
        assertOrder(["Library", "Feeds", "\(StandInFeed.title), Feed…", "Settings", "Sort books by…", "Add to Library"], in: top)
        try audit(app, screen: "Library with a feed", informing: .dynamicType, accepting: LibraryUITests.systemParts)

        // The Feeds view lists the feed alone.
        app.buttons["Library view"].tap()
        XCTAssertTrue(app.buttons["Feeds"].appears(within: Self.patience), "The Library view sheet offered no Feeds:\n\(app.debugDescription)")
        app.buttons["Feeds"].tap()
        XCTAssertTrue(
            button(beginning: "\(StandInFeed.title), Feed", in: app).waitForExistence(timeout: Self.patience),
            "The Feeds view lists no feed:\n\(app.debugDescription)"
        )
        XCTAssertTrue(app.navigationBars["Library: Feeds"].exists, "The Feeds view's title is missing:\n\(app.debugDescription)")

        // The feed's folder lists its items, newest first, each one element.
        button(beginning: "\(StandInFeed.title), Feed", in: app).tap()
        let episode = button(beginning: "\(StandInFeed.newestEpisode), Not Downloaded", in: app)
        XCTAssertTrue(episode.waitForExistence(timeout: Self.patience), "No row for the newest episode:\n\(app.debugDescription)")
        let items = try elementsInOrder(of: app)
        assertOrder([
            StandInFeed.title, "Episodes (2)", "\(StandInFeed.newestEpisode), Not Downloaded…", "Ridges and valleys, Not Downloaded…",
            "2 episodes…", "Sort books by…", "Add to Library",
        ], in: items)
        // Beside Search Library, Enter Edit Mode and Go Forward the bar has less room for the folder's title than the
        // Library's own short one needs, so the audit warns of it here too.
        try audit(
            app, screen: "A feed's folder", informing: .dynamicType,
            accepting: LibraryUITests.systemParts + [.navigationTitle(StandInFeed.title)]
        )

        // Opening the episode downloads it, and the reader opens on it; Play plays it.
        episode.tap()
        XCTAssertTrue(app.buttons["Play"].appears(within: Self.patience), "The reader never opened on the episode:\n\(app.debugDescription)")
        try playTheOpenEpisode(in: app)
        try pressPause(in: app)
    }

    // MARK: - Delete

    /// An episode goes on playing behind the Library, and nothing there closes it. Delete Download on its row asks first,
    /// saying that it stops (B273), and then deletes it all the same: the Library plays nothing any more, and the row says
    /// Not Downloaded (B184). Types and plays, so it runs only where nobody listens.
    func testDeletingTheDownloadOfThePlayingEpisodeStopsIt() throws {
        try requireSound("Typing the feed's address, and pressing Play")
        // Five minutes: a slow runner must still find it playing.
        let app = try launchWithTheStandInFeed(episodeSeconds: 300)
        let episode = try downloadTheNewestEpisode(in: app, playing: true)
        let playing = button(beginning: "Now Playing: \(StandInFeed.newestEpisode)", in: app)
        XCTAssertTrue(playing.appears(within: Self.patience), "The episode doesn't play on behind the Library:\n\(app.debugDescription)")

        episode.press(forDuration: 1.5)
        let delete = button(beginning: "Delete Download", in: app)
        XCTAssertTrue(delete.appears(within: Self.patience), "The playing episode's row has no Delete Download:\n\(app.debugDescription)")
        delete.tap()
        let question = app.alerts["Delete Download?"]
        XCTAssertTrue(question.appears(within: Self.patience), "The playing episode was not asked about:\n\(app.debugDescription)")
        let says = NSPredicate(format: "label CONTAINS %@", "“\(StandInFeed.newestEpisode)” stops playing and closes.")
        XCTAssertTrue(question.staticTexts.matching(says).firstMatch.exists, "Nothing says that it stops:\n\(app.debugDescription)")
        question.buttons["Delete Download"].tap()

        XCTAssertTrue(
            button(beginning: "\(StandInFeed.newestEpisode), Not Downloaded", in: app).appears(within: Self.patience),
            "The playing episode's download was not deleted:\n\(app.debugDescription)"
        )
        XCTAssertTrue(playing.waitForNonExistence(timeout: Self.patience), "The deleted episode plays on:\n\(app.debugDescription)")
    }
}
