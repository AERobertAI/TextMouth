import XCTest
@testable import TextMouth
@testable import TextMouthFeeds

/// The commands on feeds that phase F4 brought to the iPhone (FR53): the one
/// seam Import OPML… and Export OPML… go through on both apps, whichever file
/// panel, importer, or exporter asked; the words of a refresh the listener
/// asked for, and the silence of one nobody asked for; and Move to Library…
/// through the phone's folder sheet. The engine is a test's own, with a stub
/// server: no test reaches the network, plays a sound, or opens a panel.
@MainActor
final class PhoneFeedCommandsTests: XCTestCase {
    // MARK: - Fixtures

    /// One episode, for a feed that needs an item.
    private static let item = FeedXML.Item(guid: "ep-1", title: "A map you can touch", enclosure: "https://atlas.example/1.mp3")

    /// A presenter whose announcements `heard` collects, and what its commands work with in `world`.
    private func makePresenter(in world: FeedTestWorld, heard: Heard) -> (LibraryFeedsPresenter, FeedCommandContext) {
        let presenter = LibraryFeedsPresenter()
        presenter.announce = { message, _ in heard.words.append(message) }
        return (presenter, FeedCommandContext(center: world.center, library: world.library, window: nil))
    }

    /// What a presenter said, in order.
    private final class Heard {
        var words: [String] = []
    }

    /// The system's word that a file importer or exporter was closed with nothing chosen.
    private static let cancelled = CocoaError(.userCancelled)

    // MARK: - Import OPML…: the File That Comes Back

    /// A file an importer hands over opens the Import sheet with its subscriptions and the folder asked for, as the
    /// Mac's Open panel's file does; a list whose markup is damaged is read after tidying.
    func testAChosenFileOpensTheImportSheet() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedCommandsChosen")
        let heard = Heard()
        let (presenter, context) = makePresenter(in: world, heard: heard)

        let reading = presenter.opmlFileChosen(.success(try requireFile("feeds/opml-subscriptions.opml")), in: context, parentPath: world.folder.path)
        await reading?.value

        XCTAssertNotNil(reading, "a chosen file was not read")
        XCTAssertEqual(presenter.opmlImport?.subscriptions.count, 3)
        XCTAssertEqual(presenter.opmlImport?.fileName, "opml-subscriptions.opml")
        XCTAssertEqual(presenter.opmlImport?.parentPath, world.folder.path)
        XCTAssertNil(presenter.notice)

        presenter.opmlImport = nil
        await presenter.opmlFileChosen(.success(try requireFile("feeds/opml-damaged.opml")), in: context, parentPath: "")?.value
        XCTAssertEqual(presenter.opmlImport?.subscriptions.map(\.feedURL.absoluteString), ["https://qa.example/feed", "https://second.example/feed"])
        XCTAssertNil(presenter.notice, "a damaged list that tidies was refused")
        XCTAssertEqual(heard.words, [], "choosing a file said something")
    }

    /// A file that is no list of subscriptions, and one that can't be read at all, each open no sheet and say why in
    /// the alert, which speaks for itself: nothing is announced besides.
    func testAFileThatIsNoListIsRefusedInAnAlert() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedCommandsRefused")
        let heard = Heard()
        let (presenter, context) = makePresenter(in: world, heard: heard)

        await presenter.opmlFileChosen(.success(try requireFile("feeds/anchor-episodic.xml")), in: context, parentPath: "")?.value
        XCTAssertNil(presenter.opmlImport)
        XCTAssertEqual(presenter.notice?.title, "Couldn't Import Subscriptions")
        XCTAssertEqual(presenter.notice?.message, OPMLReadError.notOPML.message)

        presenter.notice = nil
        let missing = try makeSandboxDirectory("PhoneFeedCommandsMissing").appendingPathComponent("gone.opml")
        await presenter.opmlFileChosen(.success(missing), in: context, parentPath: "")?.value
        XCTAssertNil(presenter.opmlImport)
        XCTAssertEqual(presenter.notice?.message, OPMLReadError.empty.message)
        XCTAssertEqual(heard.words, [], "the alert's words were announced too")
    }

    /// An empty file is refused as empty. A file far larger than any list of subscriptions is refused in the words the
    /// Mac has for it, and only as much of it is read as it takes to say so: never the whole file, which an iPhone
    /// could not hold. The large file here is sparse, 64 MB long with 27 bytes written.
    func testAnEmptyFileAndAFileTooLargeAreRefusedAndTheLargeOneIsNotReadWhole() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedCommandsSizes")
        let heard = Heard()
        let (presenter, context) = makePresenter(in: world, heard: heard)
        let folder = try makeSandboxDirectory("PhoneFeedCommandsSizesFiles")

        let empty = folder.appendingPathComponent("Empty.opml")
        try Data().write(to: empty)
        XCTAssertEqual(FeedOPML.boundedContents(ofFileAt: empty), Data())
        await presenter.opmlFileChosen(.success(empty), in: context, parentPath: "")?.value
        XCTAssertEqual(presenter.notice?.message, "That file is empty.")
        XCTAssertNil(presenter.opmlImport)

        presenter.notice = nil
        let large = folder.appendingPathComponent("Large.opml")
        try Data("<opml version=\"2.0\"><body>".utf8).write(to: large)
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: 64 * 1_024 * 1_024)
        try handle.close()
        XCTAssertEqual(FeedOPML.boundedContents(ofFileAt: large)?.count, FeedOPML.maximumBytes + 1, "more of a large file was read than says it is too large")
        await presenter.opmlFileChosen(.success(large), in: context, parentPath: "")?.value
        XCTAssertEqual(presenter.notice?.title, "Couldn't Import Subscriptions")
        XCTAssertEqual(presenter.notice?.message, "That OPML file is damaged at line 1: the file is larger than TextMouth reads.")
        XCTAssertNil(presenter.opmlImport)

        // A file within the limit is read whole, and one that isn't there gives nothing.
        let whole = try requireFile("feeds/opml-subscriptions.opml")
        XCTAssertEqual(FeedOPML.boundedContents(ofFileAt: whole), try Data(contentsOf: whole))
        XCTAssertNil(FeedOPML.boundedContents(ofFileAt: folder.appendingPathComponent("gone.opml")))
        XCTAssertEqual(heard.words, [], "the alerts' words were announced too")
    }

    /// An importer closed with no file chosen reads nothing and says nothing; an importer that fails says why in the
    /// alert a file that can't be read is refused in.
    func testACancelledImporterSaysNothingAndAFailedOneSaysWhy() throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedCommandsCancelled")
        let heard = Heard()
        let (presenter, context) = makePresenter(in: world, heard: heard)

        XCTAssertNil(presenter.opmlFileChosen(.failure(Self.cancelled), in: context, parentPath: ""))
        XCTAssertNil(presenter.notice, "a cancel was shown as a failure")
        XCTAssertNil(presenter.opmlImport)

        let failure = CocoaError(.fileReadNoPermission)
        XCTAssertNil(presenter.opmlFileChosen(.failure(failure), in: context, parentPath: ""))
        XCTAssertEqual(presenter.notice?.title, "Couldn't Import Subscriptions")
        XCTAssertEqual(presenter.notice?.message, failure.localizedDescription)
        XCTAssertEqual(heard.words, [])
        XCTAssertTrue(Self.cancelled.isUserCancellation)
        XCTAssertFalse(failure.isUserCancellation)
    }

    /// A file that lists only feeds subscribed to already subscribes to nothing, leaves them as they were, and says so.
    func testAFileOfFeedsAlreadySubscribedToSubscribesToNothing() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedCommandsAlready")
        world.server.serve("/atlas.xml", .feed(FeedXML.rss(title: "The Tactile Atlas", items: [Self.item])))
        world.server.serve("/harbour.xml", .feed(FeedXML.rss(title: "Harbour Notes", items: [Self.item])))
        _ = try await world.subscribe("/atlas.xml")
        _ = try await world.center.subscribe(to: world.server.url("/harbour.xml").absoluteString, into: .newFolder(inParentPath: world.folder.path))
        let heard = Heard()
        let (presenter, context) = makePresenter(in: world, heard: heard)
        // The subscriptions as the app itself exports them, read back as a file another reader made.
        let file = try makeSandboxDirectory("PhoneFeedCommandsAlreadyFile").appendingPathComponent("Mine.opml")
        try OPMLExport.of(world.center).data.write(to: file)
        await presenter.opmlFileChosen(.success(file), in: context, parentPath: world.folder.path)?.value
        let model = try XCTUnwrap(presenter.opmlImport)
        XCTAssertEqual(model.subscriptions.map(\.folders), [[world.folder.path], []])
        XCTAssertTrue(model.canStart)
        XCTAssertFalse(model.hasEnded)
        let requestsBefore = world.server.requests(to: "/atlas.xml").count
        let foldersBefore = world.library.library.folders

        await model.start()?.value

        XCTAssertEqual(model.summary?.subscribed, [])
        XCTAssertEqual(model.summary?.alreadySubscribed.sorted(), ["Harbour Notes", "The Tactile Atlas"])
        XCTAssertEqual(model.summary?.sentence, "No feed was subscribed to. 2 were subscribed already.")
        XCTAssertEqual(world.center.feeds.count, 2, "a feed was subscribed to twice")
        XCTAssertEqual(world.library.library.folders, foldersBefore, "reimporting added a folder")
        XCTAssertEqual(world.server.requests(to: "/atlas.xml").count, requestsBefore, "a feed subscribed to already was fetched again")
        XCTAssertTrue(model.hasEnded)
        XCTAssertFalse(model.canStart, "an ended import can start again")
        XCTAssertNil(model.start())
    }

    // MARK: - Export OPML…: What Is Written, and What Is Said

    /// An export holds every subscription and counts those left out, and what is said once it is saved names the file
    /// the exporter wrote, wherever that was.
    func testAnExportHoldsEverySubscriptionAndSaysWhereItWent() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedCommandsExport")
        world.server.serve("/atlas.xml", .feed(FeedXML.rss(title: "The Tactile Atlas", items: [Self.item])))
        world.server.serve("/harbour.xml", .feed(FeedXML.rss(title: "Harbour Notes", items: [Self.item])))
        _ = try await world.subscribe("/atlas.xml")
        let outcome = try await world.center.subscribe(to: world.server.url("/harbour.xml").absoluteString, into: .newFolder(inParentPath: world.folder.path))
        guard case .subscribed(let harbour) = outcome else { return XCTFail("\(outcome)") }
        world.center.unsubscribe(harbour.id)
        let heard = Heard()
        let (presenter, context) = makePresenter(in: world, heard: heard)

        XCTAssertTrue(presenter.canExportOPML(in: context))
        XCTAssertNil(presenter.notice)
        let export = OPMLExport.of(world.center)
        XCTAssertEqual(export.count, 1)
        XCTAssertEqual(export.unsubscribedCount, 1)
        XCTAssertEqual(try FeedOPML.subscriptions(in: export.data).map(\.title), ["The Tactile Atlas"])

        // A closed screen still owes the listener the omitted feed count.
        let destination = URL(fileURLWithPath: "/Users/reader/Files/My feeds.opml")
        presenter.opmlExportEnded(.success(destination), export, in: context, canConfirm: { false })

        XCTAssertEqual(heard.words, ["Exported 1 subscription to My feeds.opml. 1 feed you unsubscribed from was left out."])
        XCTAssertNil(presenter.notice)
    }

    /// An exporter closed with nothing saved says nothing; one that fails says why in an alert, which speaks for itself.
    func testACancelledExporterSaysNothingAndAFailedOneSaysWhy() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedCommandsExportEnds")
        world.server.serve("/atlas.xml", .feed(FeedXML.rss(title: "The Tactile Atlas", items: [Self.item])))
        _ = try await world.subscribe("/atlas.xml")
        let heard = Heard()
        let (presenter, context) = makePresenter(in: world, heard: heard)
        let export = OPMLExport.of(world.center)

        // A plain confirmation expires, unlike a refusal.
        let destination = URL(fileURLWithPath: "/Users/reader/Files/My feeds.opml")
        presenter.opmlExportEnded(.success(destination), export, in: context, canConfirm: { false })
        XCTAssertTrue(heard.words.isEmpty)
        presenter.opmlExportEnded(.failure(Self.cancelled), export, in: context)
        XCTAssertNil(presenter.notice, "a cancel was shown as a failure")

        let failure = CocoaError(.fileWriteOutOfSpace)
        presenter.opmlExportEnded(.failure(failure), export, in: context, canConfirm: { false })
        XCTAssertEqual(presenter.notice?.title, "Couldn't Export Subscriptions")
        XCTAssertEqual(presenter.notice?.message, FeedWording.exportFailed(failure.localizedDescription))
        XCTAssertEqual(heard.words, [], "the alert's words were announced too")
    }

    /// With no subscription there is nothing to ask a place for: the alert says so, and why when every feed is one the
    /// listener unsubscribed from.
    func testWithNothingToExportAnAlertSaysSo() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedCommandsNothing")
        let heard = Heard()
        let (presenter, context) = makePresenter(in: world, heard: heard)
        await world.start()

        XCTAssertFalse(presenter.canExportOPML(in: context))
        XCTAssertEqual(presenter.notice?.message, "There are no subscriptions to export.")

        world.server.serve("/atlas.xml", .feed(FeedXML.rss(title: "The Tactile Atlas", items: [Self.item])))
        let atlas = try await world.subscribe("/atlas.xml")
        world.center.unsubscribe(atlas.id)
        presenter.notice = nil
        XCTAssertFalse(presenter.canExportOPML(in: context))
        XCTAssertEqual(presenter.notice?.message, "There are no subscriptions to export: every feed in your library is unsubscribed.")
        XCTAssertNil(presenter.opmlExportRequest, "an exporter was asked for with nothing to export")
        XCTAssertEqual(heard.words, [])
    }

    // MARK: - The Word After a Refresh

    /// A refresh the listener asked for is said twice and no more: that it started, and what came. The engine's own
    /// announcement of its end says nothing on the iPhone, or it would be said a third time.
    func testARefreshAskedForIsSaidOnceAsItStartsAndOnceWithWhatCame() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedCommandsRefreshAsked")
        let first = FeedXML.Item(guid: "ep-1", title: "The first visit", published: world.day(-3), enclosure: "https://atlas.example/1.mp3")
        world.server.serve("/atlas.xml", .feed(FeedXML.rss(title: "The Tactile Atlas", items: [first])))
        _ = try await world.subscribe("/atlas.xml")
        let newer = FeedXML.Item(guid: "ep-2", title: "A map you can touch", published: world.day(1), enclosure: "https://atlas.example/2.mp3")
        world.server.serve("/atlas.xml", .feed(FeedXML.rss(title: "The Tactile Atlas", items: [newer, first])))
        world.advance(by: 2 * 86_400)
        let heard = Heard()
        let (presenter, context) = makePresenter(in: world, heard: heard)
        var ends: [FeedRefreshSummary] = []
        let listening = world.center.events.sink { event in
            if case .refreshedAll(let summary) = event { ends.append(summary) }
        }
        defer { listening.cancel() }

        await presenter.refreshAll(in: context).value

        XCTAssertEqual(heard.words, [FeedSettingsWording.refreshing, "Refreshed 1 feed: 1 new episode."])
        let end = try XCTUnwrap(ends.first, "the engine never announced the refresh's end")
        XCTAssertEqual(end.origin, .listener)
        XCTAssertNil(PhoneFeedAnnouncements.words(for: .refreshedAll(end), in: world.center, opening: []), "the refresh's end was said again")
    }

    /// A refresh nobody asked for, on the interval or in the background, says nothing at all, whatever it brought:
    /// neither through the runner nor as the engine announces its end.
    func testARefreshNobodyAskedForSaysNothing() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedCommandsRefreshSilent")
        let first = FeedXML.Item(guid: "ep-1", title: "The first visit", published: world.day(-3), enclosure: "https://atlas.example/1.mp3")
        world.server.serve("/atlas.xml", .feed(FeedXML.rss(title: "The Tactile Atlas", items: [first])))
        _ = try await world.subscribe("/atlas.xml")
        let newer = FeedXML.Item(guid: "ep-2", title: "A map you can touch", published: world.day(1), enclosure: "https://atlas.example/2.mp3")
        world.server.serve("/atlas.xml", .feed(FeedXML.rss(title: "The Tactile Atlas", items: [newer, first])))
        world.advance(by: 2 * 86_400)
        var ends: [FeedRefreshSummary] = []
        let listening = world.center.events.sink { event in
            if case .refreshedAll(let summary) = event { ends.append(summary) }
        }
        defer { listening.cancel() }

        // The interval's refresh brings the new episode; the launch's, after it, brings nothing more.
        let scheduled = await world.center.refreshAll(origin: .scheduled)
        let launch = await world.center.refreshAll(origin: .launch)

        XCTAssertEqual(scheduled.newItemCount, 1, "the refresh brought nothing to stay silent about")
        XCTAssertEqual(ends.map(\.origin), [.scheduled, .launch], "the engine announced other refreshes than those made")
        for summary in [scheduled, launch] + ends {
            for isInBackground in [true, false] {
                XCTAssertNil(
                    PhoneFeedAnnouncements.words(for: .refreshedAll(summary), in: world.center, opening: [], isInBackground: isInBackground),
                    "\(summary.origin), in the background: \(isInBackground)"
                )
            }
        }
    }

    // MARK: - Move to Library…

    /// Move to Library… from an episode's row opens the request the phone's folder sheet shows, and Move, through the
    /// library's own call, makes the episode a book of the library in the folder chosen, saying so once the sheet has
    /// closed; its feed then lists the item In Library.
    func testMoveToLibraryMovesAnEpisodeThroughThePhonesSheet() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedCommandsMove")
        let (feed, books) = try await feedWithDownloads(episodes: 2, downloading: 1, in: world)
        let book = try XCTUnwrap(books.first)
        XCTAssertTrue(world.library.createFolderReturningOutcome(name: "Keepers", parentPath: world.folder.path).succeeded)
        let keepers = "\(world.folder.path)/Keepers"
        let heard = Heard()
        let (presenter, context) = makePresenter(in: world, heard: heard)
        // The command as the phone's rows offer it, built from the engine's record as a row builds its own.
        XCTAssertTrue(PhoneFeedRows.offers(.moveToLibrary))
        let action = try XCTUnwrap(PhoneFeedRows.itemAction(.moveToLibrary, feedID: feed.id, itemID: "guid:ep-1", in: world.center))
        XCTAssertEqual(action.title, "Move to Library…")

        presenter.perform(action, in: context)

        let request = try XCTUnwrap(presenter.moveToLibrary, "the command opened no sheet")
        XCTAssertEqual(request.books.map(\.id), [book.id])
        var saidAfterClosing: [String] = []
        let model = PhoneFolderSheetModel(
            task: .moveToLibrary(request),
            library: world.library,
            announce: { XCTFail("the move failed: \($0)") },
            announceAfterClosing: { saidAfterClosing.append($0) }
        )
        XCTAssertEqual(model.title, "Move “Episode 1” to Library")
        XCTAssertEqual(model.explanation, "Moves this episode into a library folder as a book you can edit; it leaves the feed")
        XCTAssertTrue(model.destinationOptions.contains { $0.path == keepers })
        model.destination = keepers

        let result = await model.confirm()

        XCTAssertEqual(result, .movedBooks(ids: [book.id], path: keepers))
        XCTAssertEqual(saidAfterClosing, ["Moved “Episode 1” into \(keepers). It's a library book now, and its feed lists it In Library."])
        let moved = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertEqual(moved.folderPath, keepers)
        XCTAssertFalse(moved.isFeedItem, "the book is still its feed's")
        XCTAssertEqual(world.center.store.record(of: feed.id)?.item("guid:ep-1")?.state, .inLibrary(bookID: book.id))
        XCTAssertEqual(heard.words, [], "the runner said what the sheet says")
    }
}
