import XCTest

/// Feed Info…, Move to Library…, and the commands on every feed on the iPhone,
/// as XCUITest reads them in the simulator (FR53, phase F4): the order
/// VoiceOver moves through Feed Info in, what each of its controls says, and
/// the list of folders its folder row opens; an episode moved into the library
/// from its row; a downloaded episode's read-only Book Information (FU62); and
/// the three commands that end Settings' Feeds section, with what Export OPML…
/// says while there is nothing to export.
///
/// **No network.** The feed is the app's own stand-in (`FeedUITestSupport.swift`).
///
/// **Sound.** Subscribing types the feed's address, so the tests of Feed Info,
/// of Move to Library…, and of an episode's Book Information run only where
/// nobody is listening (`requireSound`); none presses Play. The test of Settings types nothing
/// and plays nothing. None opens the system's file picker, which belongs to
/// another process.
final class FeedInfoUITests: TextMouthUITestCase {
    // MARK: - What Feed Info Says

    /// The folder row's label, which also titles the list of folders it opens.
    private static let folderLabel = "Folder the feed's downloads go to"
    /// The "Description" heading above the feed's own description: plain `.subheadline` text in the primary color on the
    /// system's background (`FeedInfoSheet`), which the audit's pixel measure finds "nearly" high enough in contrast, as it
    /// found Settings' first header and the Add Feed sheet's Search heading (train 1213-0535, the first run of this
    /// screen's audit; its element named, "Description", the frame 370 by 40 points). The text's color is the system's own,
    /// so nothing in the view can raise it; VoiceOver and braille read it as a heading. Only its contrast is accepted, by
    /// its exact label: Dynamic Type is informed, as for every sheet.
    private static let descriptionHeading = Accepted(
        type: .contrast, label: "Description",
        why: "the Description heading, primary-color text the audit measures as nearly high enough, as it did a section header in iOS's own style"
    )
    /// The switch that makes the feed follow the global "List and download" choice, naming the standard one.
    private static let followsGlobalPolicy = "Use the global setting (Every item listed, newest 5 downloaded)"
    /// The switch that makes the feed follow the global days before a played download is deleted, naming the standard ones.
    private static let followsGlobalDays = "Use the global setting (Delete downloads after playing: 1 day)"

    /// The first choice and switches under "When an episode ends".
    private static let globalEnd = "Use the global setting (Stop)"
    private static let skipFinished = "Skip finished episodes"
    private static let downloadNext = "Download the next episode before this one ends"

    /// The sheet's elements as they stand, from its title's bar on. Feed Info shows the feed's title again further down, as
    /// the value of the folder row (a folder is named for its feed), and `elementsOfSheet` begins at the last element so
    /// titled, which cut every row above that one away (train 1213-1423: the order began at the folder's caption). So the
    /// sheet begins at the last title before its first "Address" row, the first row it has, when that is in the read; and
    /// where the read has scrolled past it, as `elementsOfSheet` says.
    private func elementsOfFeedInfo(titled title: String, in app: XCUIApplication) throws -> [Element] {
        let everything = try elementsInOrder(of: app)
        guard let address = everything.firstIndex(where: { $0.label.hasPrefix("Address, ") }),
              let start = everything[..<address].lastIndex(where: { $0.label == title && $0.type != .button })
        else { return try elementsOfSheet(titled: title, in: app) }
        return Array(everything[start...])
    }

    /// Every element of the sheet titled `title`, which is longer than the display: the sheet as it stands, then moved
    /// on a quarter of the screen at a time until a move moves nothing, which is the sheet's end, at most `limit`
    /// times. A form makes its rows lazily, so one snapshot holds only the rows near the screen. Each new element
    /// joins at the end, so the whole is in the order the sheet was met.
    ///
    /// Each move is a drag that carries no momentum (the press before it keeps it from flinging the form on, as in
    /// `scrollToTheRun`), and shorter than the screen, so no row passes between two reads unread. A swipe's momentum
    /// ends in a different place from run to run, and can carry a row past the screen before it is ever read, which
    /// the order would then report as missing. The end is known by the screen standing still, never by a read that
    /// adds nothing: a move across a tall row, the description, adds nothing and is not the end.
    private func elementsOfLongSheet(titled title: String, in app: XCUIApplication, limit: Int = 40) throws -> [Element] {
        /// What tells two elements apart, by kind and label: a moved sheet shows most of its rows in the next read too.
        func key(_ element: Element) -> String { "\(element.type.rawValue)|\(element.label)" }
        var all = try elementsOfFeedInfo(titled: title, in: app)
        var met = Set(all.map(key))
        // From 70% of the screen's height to 45%, as `scrollToTheRun` drags.
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.70))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        var still = try waitUntilStill(app)
        for _ in 0..<limit {
            from.press(forDuration: 0.1, thenDragTo: to)
            let moved = try waitUntilStill(app)
            if moved == still { break }
            still = moved
            all.append(contentsOf: try elementsOfFeedInfo(titled: title, in: app).filter { met.insert(key($0)).inserted })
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
    /// follows, then the listening choices and finally Unsubscribe and Delete Feed…. Each control says its value for the
    /// feed's episodes. The folder row opens the list of folders under its own title, and Cancel closes it. Types the
    /// feed's address, so it runs only where nobody listens.
    func testFeedInfoReadsInItsOrderAndSaysItsValues() throws {
        try requireSound("Typing the feed's address")
        let app = try launchWithTheStandInFeed()
        try openFeedInfo(in: app)
        // As it first appears, before anything is scrolled. Accepted: only the two findings every sheet of the app is
        // known to draw, each for the reason its helper gives (the bar's title, which iOS truncates and VoiceOver reads
        // whole; the bar's Done, which iOS shows in the Large Content Viewer), and the Description heading, named by
        // train 1213-0535's first run (see `descriptionHeading`). Nothing else is accepted before a run
        // has named it: a finding on a section header or on the row dimmed while the feed follows the global setting
        // fails here with its element's label, type, and frame, and is then accepted, or fixed, for what it is.
        try audit(
            app,
            screen: "Feed Info",
            informing: .dynamicType,
            accepting: [.navigationTitle(StandInFeed.title), .barItem("Done"), Self.descriptionHeading]
        )

        // The audit can leave the form scrolled down (1213-0832) or already at the top (1218-0327).
        // A downward swipe at the top dismisses the sheet and leaves its title visible in the Library.
        // Stop as soon as the first row is in the tree, whatever role it has.
        let addressLabel = "Address, \(StandInFeed.address)"
        let address = app.descendants(matching: .any)[addressLabel]
        try swipeThroughTheList(of: app, towardTheEnd: false) { address.exists }
        XCTAssertTrue(address.exists, "Missing Feed Info address after the audit:\n\(app.debugDescription)")
        let elements = try elementsOfLongSheet(titled: StandInFeed.title, in: app)
        let details = [
            addressLabel, "Web site, https://feeds.textmouth.test/", "Episodes, 2 episodes…", "Last check, …",
            "Subscribed, …",
        ]
        assertOrder([StandInFeed.title, "Done"] + details + [
            "Description",
            Self.folderLabel,
            "Choosing another folder lists the feed's episodes and articles there instead, those already downloaded too.",
            "This Feed's Settings",
            Self.followsGlobalPolicy, "List and download", "How many of the newest",
            Self.followsGlobalDays, "Delete downloads after playing", "Never delete played downloads",
            "When an episode ends", Self.globalEnd, "Play the episode below", "Play the episode above", "Stop",
            Self.skipFinished, Self.downloadNext, "Unsubscribe", "Delete Feed…",
        ], in: elements)
        // B47: the snapshot includes both the combined text ("Address, https://…") and
        // its children ("Address" and the URL). Only the combined row has the comma
        // after its name. Its label already says the value, so it needs no second value.
        let names = Set(details.map { $0.prefix { $0 != "," } })
        let rows = elements.filter { element in
            guard let comma = element.label.firstIndex(of: ",") else { return false }
            return names.contains(element.label[..<comma])
        }
        XCTAssertEqual(rows.count, details.count, "One text per detail: \(Self.describe(elements))")
        for row in rows {
            XCTAssertEqual(row.type, .staticText, row.label)
            XCTAssertEqual(row.value ?? "", "", "Value repeated after \(row.label)")
        }
        // Each control is one element that says its value: the feed's own choice and number, worded for its episodes,
        // and the two switches on, since a new feed follows the global settings.
        let values = [
            ("List and download", "Every episode listed, newest 5 downloaded"), ("How many of the newest", "5 episodes"),
            ("Delete downloads after playing", "1 day"), (Self.followsGlobalPolicy, "1"), (Self.followsGlobalDays, "1"),
            ("Never delete played downloads", "0"), (Self.skipFinished, "1"), (Self.downloadNext, "1"),
        ]
        for (label, value) in values {
            let control = elements.first { $0.label == label }
            XCTAssertEqual(control?.value, value, "\(label) does not say its value: \(Self.describe(elements))")
        }
        XCTAssertFalse(elements.contains { $0.label.hasPrefix("Open the next episode in") })
        keepScreenshot(of: app, named: "Feed Info, its end")
        checkListeningChoices(in: app)

        // The folder row opens the list of folders, a sheet of the app's own, under the row's own title.
        let folder = app.buttons[Self.folderLabel]
        // Stop at the folder on the way back, or at the first row if a swipe passed the folder.
        try swipeThroughTheList(of: app, towardTheEnd: false) { (folder.exists && folder.isHittable) || address.exists }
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

    /// At the end of the form all four choices and both switches fit on
    /// screen. Only Download dims, and its saved value survives Stop.
    private func checkListeningChoices(in app: XCUIApplication) {
        let global = app.buttons[Self.globalEnd]
        let below = app.buttons["Play the episode below"]
        let above = app.buttons["Play the episode above"]
        let stop = app.buttons["Stop"]
        let skip = app.switches[Self.skipFinished]
        let download = app.switches[Self.downloadNext]
        XCTAssertTrue(global.isSelected)
        XCTAssertFalse(download.isEnabled)
        XCTAssertTrue(skip.isEnabled)
        press(switch: skip, expecting: false, in: app)

        /// Wait for the selected trait to follow each press before
        /// reading the other choices and switches.
        func choose(_ choice: XCUIElement, enablesDownload: Bool) {
            choice.tap()
            let marked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: choice)
            XCTAssertEqual(XCTWaiter.wait(for: [marked], timeout: Self.patience), .completed, choice.label)
            XCTAssertEqual([global, below, above, stop].filter(\.isSelected).count, 1)
            XCTAssertEqual(download.isEnabled, enablesDownload)
            XCTAssertEqual(skip.value as? String, "0")
        }

        choose(below, enablesDownload: true)
        XCTAssertEqual(download.value as? String, "1")
        press(switch: download, expecting: false, in: app)
        choose(stop, enablesDownload: false)
        XCTAssertEqual(download.value as? String, "0")
        choose(above, enablesDownload: true)
        XCTAssertEqual(download.value as? String, "0")
        choose(global, enablesDownload: false)
    }

    // MARK: - Move to Library…

    /// An episode that is downloaded offers Move to Library… on its row. Its sheet is headed with the episode's title and
    /// says first what moving does; Move closes it, and the episode's row in its feed's folder then says In Library,
    /// while the other episode stays as it was. Opening the episode is what downloads it; Play is never pressed. What
    /// VoiceOver's focus does after is not read here: XCUITest reads the screen, not the focus
    /// (`PhoneFeedFocusTests` has the rule). Types the feed's address, so it runs only where nobody listens.
    func testMoveToLibraryMovesADownloadedEpisodeAndItsRowSaysInLibrary() throws {
        try requireSound("Typing the feed's address")
        let app = try launchWithTheStandInFeed()
        let notDownloaded = try openTheNewestEpisode(in: app)

        // Back returns to the feed's folder, where the episode is downloaded now.
        tap(app.navigationBars.buttons.element(boundBy: 0), until: app.navigationBars[StandInFeed.title], in: app, what: "Back")
        XCTAssertTrue(notDownloaded.waitForNonExistence(timeout: Self.patience), "The episode's row still says Not Downloaded:\n\(app.debugDescription)")

        // Its row, a downloaded book's now, offers the command, as a person holding the row down finds it.
        let episode = button(beginning: StandInFeed.newestEpisode, in: app)
        XCTAssertTrue(episode.waitForExistence(timeout: Self.patience), "No row for the downloaded episode:\n\(app.debugDescription)")
        episode.press(forDuration: 1.5)
        let command = app.buttons["Move to Library…"]
        XCTAssertTrue(command.waitForExistence(timeout: Self.patience), "The downloaded episode's row has no Move to Library…:\n\(app.debugDescription)")
        command.tap()

        // The sheet: the Mac's heading and its line saying what moving does, then Move.
        let heading = "Move “\(StandInFeed.newestEpisode)” to Library"
        XCTAssertTrue(app.navigationBars[heading].waitForExistence(timeout: Self.patience), "Move to Library…'s sheet never opened:\n\(app.debugDescription)")
        let sheet = try elementsOfSheet(titled: heading, in: app)
        assertOrder([heading, "Moves this episode into a library folder as a book you can edit; it leaves the feed", "Destination folder"], in: sheet)
        keepScreenshot(of: app, named: "Move to Library sheet")
        app.buttons["Move"].tap()
        XCTAssertTrue(app.navigationBars[heading].waitForNonExistence(timeout: Self.patience), "Move left the sheet open:\n\(app.debugDescription)")

        // The feed's folder lists the episode as its own item again, In Library, and the other as it was.
        XCTAssertTrue(
            button(beginning: "\(StandInFeed.newestEpisode), In Library", in: app).waitForExistence(timeout: Self.patience),
            "The moved episode's row does not say In Library:\n\(app.debugDescription)"
        )
        XCTAssertTrue(button(beginning: "Ridges and valleys, Not Downloaded", in: app).exists, "The other episode changed:\n\(app.debugDescription)")
    }

    /// Book Actions reaches the same sheet without leaving the episode.
    /// A successful move keeps this paused reader open and removes the command.
    func testMoveFromBookActionsLeavesTheEpisodeOpenAsALibraryBook() throws {
        try requireSound("Typing the feed's address")
        let app = try launchWithTheStandInFeed()
        _ = try openTheNewestEpisode(in: app)
        let heading = "Move “\(StandInFeed.newestEpisode)” to Library"
        let sheet = try openReaderSheet("Move to Library…", titled: heading, waitingFor: "Move", in: app)
        assertOrder([heading, "Cancel", "Move", "Destination folder"], in: sheet)
        app.buttons["Move"].tap()
        XCTAssertTrue(app.navigationBars[heading].waitForNonExistence(timeout: Self.patience), app.debugDescription)
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: Self.patience), "The paused reader was lost")
        tap(app.buttons["Book Actions"], until: app.buttons["Book Info"], in: app, what: "Book Actions after moving")
        XCTAssertFalse(app.buttons["Move to Library…"].exists, "The reader still offers to move a library book")
    }

    // MARK: - An Episode's Book Information

    /// The line under an episode's read-only Book Information, in the Mac's words: why nothing can be changed, and the
    /// way out.
    private static let episodeWhyReadOnly = "An episode's details come from its feed; Move to Library… makes it a book you can edit."

    /// A downloaded episode's Book Information only shows its details, as on the Mac (FU62). From its reader, it reads
    /// the heading, Done, the line saying why nothing can be changed, then each detail as one element that says the
    /// detail and its value ("Title, A map you can touch"). It offers no Cancel, no Save, and nothing to type into; it
    /// passes the audit; and Done closes it, back to the reader. Types the feed's address, so it runs only where nobody
    /// listens; Play is never pressed.
    func testADownloadedEpisodesBookInformationOnlyShowsItsDetails() throws {
        try requireSound("Typing the feed's address")
        let app = try launchWithTheStandInFeed()
        _ = try openTheNewestEpisode(in: app)

        let elements = try openReaderSheet("Book Info", titled: "Book Information", waitingFor: "Done", in: app)
        assertOrder(
            [
                "Book Information", "Done", Self.episodeWhyReadOnly,
                "Title, \(StandInFeed.newestEpisode)", "Feed, \(StandInFeed.title)", "Duration, …", "Format, …", "Added, …",
            ],
            in: elements
        )
        keepScreenshot(of: app, named: "An episode's Book Information")

        // Nothing to change: no Cancel or Save, and no field takes typing.
        let editing = elements.filter { element in
            element.type == .textField || element.type == .textView
                || (element.type == .button && ["Cancel", "Save"].contains(element.label))
        }
        XCTAssertTrue(editing.isEmpty, "An episode's Book Information offers editing: \(Self.describe(editing))")

        // Accepted: only the two findings every sheet of the app is known to draw (the bar's title, which iOS truncates
        // and VoiceOver reads whole; the bar's Done, which iOS shows in the Large Content Viewer). Dynamic Type is
        // reported and not failed, as for every sheet.
        try audit(
            app,
            screen: "An episode's Book Information",
            informing: .dynamicType,
            accepting: [.navigationTitle("Book Information"), .barItem("Done")]
        )

        app.buttons["Done"].tap()
        XCTAssertTrue(
            app.navigationBars["Book Information"].waitForNonExistence(timeout: Self.patience),
            "Done left the episode's Book Information open:\n\(app.debugDescription)"
        )
        XCTAssertTrue(app.buttons["Play"].exists, "Done did not return to the reader:\n\(app.debugDescription)")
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
