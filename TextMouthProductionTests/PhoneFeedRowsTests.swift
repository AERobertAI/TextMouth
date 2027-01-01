import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthFeeds

/// Feeds on the iPhone's Library (FR53, phase F1): the Feeds section's rows, a
/// feed's folder listing its items, the commands each row offers, and the words
/// of all of them, which are the Mac's. The engine is a test's own, with a stub
/// server, and the records a test changes are changed in its store directly: no
/// test reaches the network, plays a sound, or opens a book.
@MainActor
final class PhoneFeedRowsTests: XCTestCase {
    // MARK: - The Device the Words Name

    /// Every feed sentence that names the device it runs on says "this iPhone"
    /// on the iPhone, where a row, an alert, the Add Feed sheet, or the Feed
    /// downloads card shows it, and still "this Mac" on the Mac: a refresh, a
    /// search, or a download offline, a download waiting for a network without
    /// data limits or for room, and a download with no room (checkfeedsf1).
    func testTheFeedWordsThatNameTheDeviceNameTheIPhoneOnTheIPhone() {
        let room: Int64 = 61_000_000
        let size = ByteCountFormatter.string(fromByteCount: room, countStyle: .file)
        let waits = FeedDownloadWaits(network: 2, room: 1)
        // Each sentence on the iPhone, then on the Mac.
        let pairs: [(phone: String, mac: String)] = [
            (FeedFetchError.offline.message(about: "Planet Money", isPhone: true),
             FeedFetchError.offline.message(about: "Planet Money", isPhone: false)),
            (FeedFetchError.offline.searchMessage(isPhone: true), FeedFetchError.offline.searchMessage(isPhone: false)),
            (FeedFetchError.offline.downloadMessage(about: "Ep. 368", isPhone: true),
             FeedFetchError.offline.downloadMessage(about: "Ep. 368", isPhone: false)),
            (FeedFetchError.constrainedNetwork.downloadMessage(about: "Ep. 368", isPhone: true),
             FeedFetchError.constrainedNetwork.downloadMessage(about: "Ep. 368", isPhone: false)),
            (FeedDownloadError.notEnoughSpace(bytes: room).message(about: "Ep. 368", isPhone: true),
             FeedDownloadError.notEnoughSpace(bytes: room).message(about: "Ep. 368", isPhone: false)),
            (FeedDownloadError.transfer(.offline).message(about: "Ep. 368", isPhone: true),
             FeedDownloadError.transfer(.offline).message(about: "Ep. 368", isPhone: false)),
            (FeedDownloadWait.network.reason(isPhone: true), FeedDownloadWait.network.reason(isPhone: false)),
            (FeedDownloadWait.room(bytes: room).reason(isPhone: true), FeedDownloadWait.room(bytes: room).reason(isPhone: false)),
        ] + zip(FeedDownloadProgressWording.waits(waits, isPhone: true), FeedDownloadProgressWording.waits(waits, isPhone: false))
            .map { (phone: $0, mac: $1) }
        XCTAssertEqual(pairs.count, 10, "a sentence went missing")
        for pair in pairs {
            XCTAssertFalse(pair.phone.contains("Mac"), "the iPhone hears of a Mac: \(pair.phone)")
            XCTAssertTrue(pair.phone.contains("iPhone"), "the iPhone's sentence names no device: \(pair.phone)")
            // The same sentence, the device's name aside.
            XCTAssertEqual(pair.phone.replacingOccurrences(of: "iPhone", with: "Mac"), pair.mac)
        }
        XCTAssertEqual(
            FeedDownloadWait.room(bytes: room).reason(isPhone: true),
            "it needs room for \(size) on this iPhone"
        )
        XCTAssertEqual(
            FeedDownloadProgressWording.waits(waits, isPhone: true),
            ["2 waiting until this iPhone is on a network without data limits", "1 waiting for room on this iPhone"]
        )
        // The Mac's host runs with the Mac's words.
        XCTAssertEqual(FeedDownloadWait.network.reason, "it downloads once this Mac is on a network without data limits")
    }

    /// Delete Feed…'s question sends the listener to Move to Library… for a
    /// download to keep, on the iPhone as on the Mac, since the phone's rows
    /// offer it too (FR53, phase F4; checkfeedsf1 had it left out while they
    /// did not). A feed with no download has nothing to keep, and says none.
    func testDeleteFeedsQuestionNamesMoveToLibraryWhichThePhoneOffers() {
        let message = FeedWording.deleteFeedMessage(
            downloads: 2, kept: 0, keptParts: [], noun: .episode, folderPath: "Podcasts/Atlas", mode: .deletePermanently, syncIsOn: false
        )
        let move = FeedWording.title(of: .moveToLibrary, isArticle: false)
        XCTAssertTrue(PhoneFeedRows.offers(.moveToLibrary), "the question names a command the phone's rows lack")
        XCTAssertTrue(message.hasSuffix("To keep an episode, choose \(move) on its row first."), message)
        let nothingToKeep = FeedWording.deleteFeedMessage(
            downloads: 0, kept: 0, keptParts: [], noun: .episode, folderPath: "Podcasts/Atlas", mode: .deletePermanently, syncIsOn: false
        )
        XCTAssertFalse(nothingToKeep.contains(move), nothingToKeep)
    }

    // MARK: - The Feeds Section

    /// The top of the library lists a feed under the Mac's "Feeds" heading, one
    /// row that says what the Mac's feed row says, with the Mac's commands; the
    /// feed's own folder is not also listed as a folder.
    func testTheFeedsSectionListsAFeedWithTheMacsWordsAndCommands() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedRowsSection")
        let feed = try await subscribe(world, title: "The Tactile Atlas", path: "/atlas.xml", items: [
            FeedXML.Item(guid: "ep-1", title: "A map you can touch", published: world.day(1)),
        ])
        let rows = PhoneLibraryFixture.rows(of: world.library)

        let section = try XCTUnwrap(rows.sections.first { $0.id == "feeds" })
        XCTAssertEqual(section.header, "Feeds")
        let row = try XCTUnwrap(section.rows.first)
        XCTAssertEqual(row.id, .feed(feed.id))
        XCTAssertEqual(row.kind, .feed)
        let content = try XCTUnwrap(LibraryFeedsSectionRows.rows(at: LibraryLocation(category: .folders, folderPath: ""), center: world.center).first)
        XCTAssertEqual(row.label, content.label)
        XCTAssertTrue(row.label.hasPrefix("The Tactile Atlas, Feed, 1 episode"), row.label)
        XCTAssertEqual(row.title, "The Tactile Atlas")
        XCTAssertEqual(row.hint, FeedWording.feedRowHint)
        XCTAssertEqual(row.commands.map(\.title), FeedAction.actions(for: feed.id, in: world.center).map(\.title))
        XCTAssertEqual(row.commands.map(\.action), FeedAction.actions(for: feed.id, in: world.center).map { .feed($0.command) })
        XCTAssertTrue(row.commands.last?.isDestructive == true, "Delete Feed… is destructive")
    }

    /// The folder that holds a feed's own folder says so beside its books, as
    /// the Mac's row does, and the feed's own folder is left out of its list.
    func testAFolderHoldingAFeedNamesIt() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedRowsFolder")
        _ = try await subscribe(world, title: "The Tactile Atlas", path: "/atlas.xml")
        let rows = PhoneLibraryFixture.rows(of: world.library)

        let folders = try XCTUnwrap(rows.sections.first { $0.id == "folders" })
        XCTAssertEqual(folders.rows.count, 1, "the feed's own folder was listed")
        XCTAssertEqual(folders.rows.first?.id, .folder(world.bookFolder.id))
        XCTAssertEqual(folders.rows.first?.label, "\(world.bookFolder.name), 1 feed")
        XCTAssertEqual(folders.rows.first?.detail, "1 feed")
    }

    /// A feed's own folder, which a search finds by name, offers Feed
    /// Settings, and that opens the feed's; the plain folder that holds it
    /// offers Folder Settings, for itself (FR87).
    func testAFeedsFolderFoundBySearchOffersFeedSettings() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedRowsSettings")
        let feed = try await subscribe(world, title: "The Tactile Atlas", path: "/atlas.xml")
        let feedFolder = try XCTUnwrap(world.library.library.folders.first { $0.id == feed.folderID })
        let rows = PhoneLibraryFixture.rows(of: world.library)
        /// What the row of `folder` offers first, as the list now stands.
        func firstCommand(of folder: BookFolder) -> PhoneLibraryOffer.Command? {
            rows.sections.flatMap(\.rows).first { $0.id == .folder(folder.id) }?.commands.first
        }

        XCTAssertEqual(firstCommand(of: world.bookFolder)?.title, "Folder Settings")
        XCTAssertEqual(rows.settingsTarget(for: world.bookFolder), .folder(folderID: world.bookFolder.id, name: world.bookFolder.name))

        // A nested feed is listed at the top, but only stands for its
        // folder inside the parent. Search restores the actual folder ID.
        XCTAssertEqual(rows.folderRotorEntries().map(\.id), [.folder(world.bookFolder.id)])
        rows.show(LibraryLocation(category: .folders, folderPath: world.bookFolder.fullPath))
        XCTAssertEqual(rows.folderRotorEntries().map(\.id), [.feed(feed.id)])
        rows.search(for: feedFolder.name)
        XCTAssertEqual(rows.folderRotorEntries().map(\.id), [.folder(feed.folderID)])
        XCTAssertEqual(firstCommand(of: feedFolder)?.title, "Feed Settings")
        XCTAssertEqual(firstCommand(of: feedFolder)?.action, .folderSettings)
        XCTAssertEqual(rows.settingsTarget(for: feedFolder), .feed(feedID: feed.id, title: feed.title))
    }

    /// With no feed there is no Feeds section, and a library of books lists as it did.
    func testWithNoFeedThereIsNoFeedsSection() {
        let emma = PhoneLibraryFixture.book("Emma")
        let rows = PhoneLibraryFixture.rows(of: PhoneLibraryFixture.model(books: [emma]))

        XCTAssertEqual(rows.sections.map(\.header), ["Books (1)"])
        XCTAssertEqual(rows.rowIDs, [.book(emma.id)])
    }

    /// The Mac's summary says the feeds beside the books, "2 books, 1 feed".
    func testTheSummaryCountsFeedsBesideBooks() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedRowsSummary")
        _ = try await subscribe(world, title: "The Tactile Atlas", path: "/atlas.xml")
        world.library.library.books.append(PhoneLibraryFixture.book("Emma"))
        let rows = PhoneLibraryFixture.rows(of: world.library)

        XCTAssertTrue(rows.summary?.hasPrefix("1 book, 1 feed") ?? false, rows.summary ?? "nil")
    }

    // MARK: - The Feeds View

    /// The Feeds view lists the feeds alone, with no Books heading and no note.
    func testTheFeedsViewListsOnlyFeeds() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedRowsView")
        let feed = try await subscribe(world, title: "The Tactile Atlas", path: "/atlas.xml")
        let view = try XCTUnwrap(LibraryViewDefinitionList.shipped.view(.feeds))
        let rows = PhoneLibraryFixture.rows(of: world.library, at: LibraryLocation(view: view, folderPath: ""))

        XCTAssertEqual(rows.sections.map(\.header), ["Feeds"])
        XCTAssertEqual(rows.rowIDs, [.feed(feed.id)])
        XCTAssertTrue(rows.folderRotorEntries().isEmpty)
        XCTAssertNil(rows.summary)
    }

    /// Offered the views, the sheet lists Feeds once there is a feed to list.
    func testTheViewsSheetOffersFeedsWithAFeed() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedRowsChoices")
        let list = LibraryViewDefinitionList.shipped
        XCTAssertFalse(PhoneLibraryChoices.views(in: world.library, list: list, current: .category(.folders), center: world.center).contains { $0.id == .feeds })

        _ = try await subscribe(world, title: "The Tactile Atlas", path: "/atlas.xml")

        let offered = PhoneLibraryChoices.views(in: world.library, list: list, current: .category(.folders), center: world.center)
        XCTAssertTrue(offered.contains { $0.id == .feeds }, "Feeds was not offered: \(offered.map(\.label))")
        XCTAssertEqual(offered.first { $0.id == .feeds }?.label, "Feeds")
    }

    // MARK: - A Feed's Folder

    /// Title search spans the Library. Episodes keep their actions,
    /// articles from a second feed can share an item ID, and neither a
    /// feed's name nor an item's body counts as a matching item title.
    func testTitleSearchFindsDownloadedAndUndownloadedFeedRows() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedTitleSearch")
        let feed = try await subscribe(world, title: "Atlas", path: "/atlas.xml", items: [
            FeedXML.Item(guid: "a", title: "First map", published: world.day(1)),
            FeedXML.Item(guid: "b", title: "Pilot’s map", published: world.day(-1)),
            FeedXML.Item(guid: "c", title: "Navigation", description: "map glossary"),
        ])
        let articles = try await subscribe(world, title: "Bulletin", path: "/news.xml", items: [
            FeedXML.Item(guid: "b", title: "Map scales", link: "https://atlas.example/scales"),
        ], asArticles: true)
        let book = addBook(titled: "First map", to: world, feed: feed, item: "guid:a")
        let path = try XCTUnwrap(world.library.feedFolderPath(forFolderID: feed.folderID))
        let rows = PhoneLibraryFixture.rows(of: world.library, at: LibraryLocation(category: .folders, folderPath: path))
        let episode = PhoneRowID.feedItem(feedID: feed.id, itemID: "guid:b")
        let article = PhoneRowID.feedItem(feedID: articles.id, itemID: "guid:b")
        let before = try XCTUnwrap(rows.row(.book(book.id)))

        rows.search(for: " MAP ")
        XCTAssertEqual(rows.rowIDs, [.book(book.id), episode, article])
        XCTAssertEqual(rows.row(.book(book.id))?.commands, before.commands)
        XCTAssertTrue(rows.row(episode)?.commands.contains { $0.action == .feedItem(.download) } == true)
        XCTAssertEqual(rows.searchAnnouncement, "3 items")
        XCTAssertEqual(rows.sections.first?.header, "Atlas, Episodes (2)")
        XCTAssertEqual(rows.sections.last?.header, "Bulletin, Articles (1)")
        rows.search(for: "pilot's")
        XCTAssertEqual(rows.rowIDs, [episode])
        XCTAssertEqual(rows.searchAnnouncement, "1 episode")
        rows.search(for: "scales")
        XCTAssertEqual(rows.rowIDs, [article])
        XCTAssertEqual(rows.searchAnnouncement, "1 article")
        rows.search(for: "glossary")
        XCTAssertEqual(rows.searchAnnouncement, PhoneRowWording.noMatches)
        rows.search(for: "Atlas")
        XCTAssertEqual(rows.rowIDs, [.folder(feed.folderID)])
        rows.search(for: "")
        XCTAssertEqual(rows.row(.book(book.id)), before)
        XCTAssertNil(rows.row(article))
    }

    /// Every key typed in the search field makes the list again, now with a
    /// row for each matching item of every feed. Prints what that costs
    /// (`PhoneLibraryRowsTests` prints what the other changes cost), with no
    /// limit on the time.
    func testTheCostOfATitleSearchOverAThousandEpisodes() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedSearchCost")
        let items = (0..<1_000).map { FeedXML.Item(guid: "\($0)", title: "Map \($0)") }
        _ = try await subscribe(world, title: "Atlas", path: "/atlas.xml", items: items)
        let rows = PhoneLibraryFixture.rows(of: world.library)
        let clock = ContinuousClock()
        let all = clock.measure { rows.search(for: "m") }
        XCTAssertEqual(rows.searchCounts.items, 1_000)
        let one = clock.measure { rows.search(for: "map 999") }
        XCTAssertEqual(rows.searchCounts.items, 1)
        print("PHONE_ROWS_TIMING: 1,000 listed episodes, a search that finds all \(all), one \(one)")
    }

    /// A feed's folder lists its items newest first under the Mac's heading;
    /// each item not downloaded is a row of its own whose label, notes, hint,
    /// and commands are the Mac's, less the two the phone doesn't have yet.
    func testAFeedsFolderListsItsItems() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedRowsItems")
        let feed = try await subscribe(world, title: "The Tactile Atlas", path: "/atlas.xml", items: [
            FeedXML.Item(guid: "ep-2", title: "Second map", published: world.day(1)),
            FeedXML.Item(guid: "ep-1", title: "First map", published: world.day(-3)),
        ])
        let folderPath = try XCTUnwrap(world.library.feedFolderPath(forFolderID: feed.folderID))
        let rows = PhoneLibraryFixture.rows(of: world.library, at: LibraryLocation(category: .folders, folderPath: folderPath))

        XCTAssertEqual(rows.settingsTarget(), .feed(feedID: feed.id, title: feed.title))
        XCTAssertEqual(rows.feedNoun, .episode)
        XCTAssertEqual(rows.sections.map(\.header), ["Episodes (2)"])
        XCTAssertTrue(LibraryRotors.phone(rows, target: { $0 }).books().isEmpty)
        XCTAssertEqual(rows.rowIDs, [.feedItem(feedID: feed.id, itemID: "guid:ep-2"), .feedItem(feedID: feed.id, itemID: "guid:ep-1")])
        let row = try XCTUnwrap(rows.sections.first?.rows.first)
        XCTAssertEqual(row.kind, .feedItem)
        XCTAssertEqual(row.title, "Second map")
        let item = try XCTUnwrap(world.center.store.record(of: feed.id)?.item("guid:ep-2"))
        let content = FeedItemRowContent(item, of: feed, in: world.center, wordsPerMinute: 200, defaultAudioSpeed: AudioSpeed.normal)
        XCTAssertEqual(row.label, content.label)
        XCTAssertTrue(row.label.hasPrefix("Second map, Not Downloaded"), row.label)
        XCTAssertEqual(row.hint, "Downloads it, then opens it")
        XCTAssertTrue(row.detail?.hasPrefix("Not Downloaded") ?? false, row.detail ?? "nil")
        XCTAssertEqual(row.commands.map(\.title), ["Open", "Download", "Mark Played", "Show Description…", "Delete Episode…"])
        XCTAssertEqual(
            row.commands.map(\.action),
            [.feedItem(.open), .feedItem(.download), .feedItem(.markPlayed), .feedItem(.showDescription), .feedItem(.deleteItem)]
        )
        XCTAssertTrue(row.commands.last?.isDestructive == true, "Delete Episode… is destructive")
        XCTAssertFalse(row.commands.contains { $0.action == .feedItem(.showInFinder) }, "Show in Finder is the Mac's")
        XCTAssertFalse(row.commands.contains { $0.action == .feedItem(.moveToLibrary) }, "Move to Library… waits for its sheet")
    }

    /// A downloaded item is its book's row, which says what any book's row
    /// says, and offers the item's commands beside the book's own; Delete
    /// Download stands for the removal, so Remove is not offered with it.
    func testADownloadedItemIsItsBooksRowWithTheItemsCommands() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedRowsBook")
        let feed = try await subscribe(world, title: "The Tactile Atlas", path: "/atlas.xml", items: [
            FeedXML.Item(guid: "ep-1", title: "First map", published: world.day(1)),
        ])
        let book = addBook(titled: "First map", to: world, feed: feed, item: "guid:ep-1")
        let folderPath = try XCTUnwrap(world.library.feedFolderPath(forFolderID: feed.folderID))
        let rows = PhoneLibraryFixture.rows(of: world.library, at: LibraryLocation(category: .folders, folderPath: folderPath))

        XCTAssertEqual(rows.rowIDs, [.book(book.id)])
        XCTAssertEqual(LibraryRotors.phone(rows, target: { $0 }).books().map(\.id), [.book(book.id)])
        let row = try XCTUnwrap(rows.sections.first?.rows.first)
        let titles = row.commands.map(\.title)
        XCTAssertTrue(titles.contains("Book Settings"), "\(titles)")
        XCTAssertTrue(titles.contains("Delete Download"), "\(titles)")
        XCTAssertTrue(titles.contains("Mark Played"), "\(titles)")
        XCTAssertFalse(row.commands.contains { $0.action == .remove }, "Remove stands down for Delete Download: \(titles)")
        XCTAssertFalse(row.commands.contains { $0.action == .feedItem(.open) }, "a book's row opens itself")
        XCTAssertFalse(row.commands.contains { $0.action == .feedItem(.showInFinder) })
    }

    /// The removal's key on a downloaded episode's row, once its question is answered, deletes the download and leaves
    /// focus on the episode's own row, which takes the book's place (B162). At the Reading List, where the row offers the
    /// removal itself and the episode's own row isn't listed, it asks for no focus.
    func testTheRemovalsKeyLeavesFocusOnTheEpisodesOwnRow() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedRowsKey")
        let (feed, books) = try await feedWithDownloads(episodes: 2, downloading: 1, in: world)
        let book = try XCTUnwrap(books.first)
        world.library.addToReadingList([book.id])
        let rows = PhoneLibraryFixture.rows(of: world.library, at: LibraryLocation(category: .readingList, folderPath: ""))
        /// The focus the key asks for from the list as it stands.
        func focusAsked() -> PhoneFeedFocusRequest? {
            rows.row(.book(book.id)).flatMap { PhoneFeedFocusRequest.following(removalOf: book, from: $0, among: rows.rowIDs) }
        }
        XCTAssertEqual(rows.row(.book(book.id))?.commands.contains { $0.action == .remove }, true, "the Reading List's row")
        XCTAssertNil(focusAsked())

        let folderPath = try XCTUnwrap(world.library.feedFolderPath(forFolderID: feed.folderID))
        rows.show(LibraryLocation(category: .folders, folderPath: folderPath))
        let asked = try XCTUnwrap(focusAsked(), "the feed's folder lists \(rows.rowIDs)")
        XCTAssertNotNil(world.library.removeBooksAndDelete([book]), world.library.errorMessage ?? "")
        rows.rebuild()

        let ownRow = PhoneRowID.feedItem(feedID: feed.id, itemID: "guid:ep-1")
        XCTAssertEqual(asked.resolution(in: rows.rowIDs), .focus(ownRow))
        let label = rows.row(ownRow)?.label ?? "no row"
        XCTAssertTrue(label.hasPrefix("Episode 1, Not Downloaded"), label)
    }

    /// A book the listener put in a feed's folder, which came from no item, is listed under the Mac's "Books" heading
    /// after the items, as its row always reads.
    func testABookOfNoItemIsListedAfterTheItems() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedRowsOtherBooks")
        let feed = try await subscribe(world, title: "The Tactile Atlas", path: "/atlas.xml")
        let folderPath = try XCTUnwrap(world.library.feedFolderPath(forFolderID: feed.folderID))
        let own = PhoneLibraryFixture.book("Braille Primer", in: folderPath)
        world.library.library.books.append(own)
        let rows = PhoneLibraryFixture.rows(of: world.library, at: LibraryLocation(category: .folders, folderPath: folderPath))

        XCTAssertEqual(rows.sections.map(\.header), ["Episodes (1)", "Books (1)"])
        XCTAssertEqual(rows.rowIDs, [.feedItem(feedID: feed.id, itemID: "guid:ep-1"), .book(own.id)])
        XCTAssertTrue(rows.sections.last?.rows.first?.commands.contains { $0.action == .remove } ?? false, "an own book keeps its removal")
    }

    /// A feed the listener unsubscribed from says so, and its row offers Resubscribe where a subscribed feed's offers
    /// Unsubscribe.
    func testAnUnsubscribedFeedOffersResubscribe() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedRowsUnsubscribed")
        let feed = try await subscribe(world, title: "The Tactile Atlas", path: "/atlas.xml")
        let rows = PhoneLibraryFixture.rows(of: world.library)
        let subscribed = try XCTUnwrap(rows.sections.first { $0.id == "feeds" }?.rows.first)
        XCTAssertTrue(subscribed.commands.contains { $0.action == .feed(.unsubscribe) })
        XCTAssertFalse(subscribed.commands.contains { $0.action == .feed(.resubscribe) })

        _ = world.center.unsubscribe(feed.id)
        await waitFor("the row says unsubscribed") { rows.sections.first { $0.id == "feeds" }?.rows.first?.label.contains("unsubscribed") == true }

        let unsubscribed = try XCTUnwrap(rows.sections.first { $0.id == "feeds" }?.rows.first)
        XCTAssertTrue(unsubscribed.commands.contains { $0.action == .feed(.resubscribe) })
        XCTAssertFalse(unsubscribed.commands.contains { $0.action == .feed(.unsubscribe) })
        XCTAssertEqual(unsubscribed.id, subscribed.id, "the row keeps its identity, so focus stays on it")
    }

    /// The summary of a feed's folder counts its items and says its last check,
    /// the Mac's words, even while no item is downloaded.
    func testAFeedsFolderSummarySaysItsItemsAndLastCheck() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedRowsFolderSummary")
        let feed = try await subscribe(world, title: "The Tactile Atlas", path: "/atlas.xml")
        let folderPath = try XCTUnwrap(world.library.feedFolderPath(forFolderID: feed.folderID))
        let rows = PhoneLibraryFixture.rows(of: world.library, at: LibraryLocation(category: .folders, folderPath: folderPath))

        let summary = world.center.folderSummary(of: feed.id, now: Date())
        XCTAssertEqual(rows.summary?.hasPrefix(summary.counts), true, rows.summary ?? "nil")
        XCTAssertTrue(rows.summary?.hasSuffix(summary.check.visible) ?? false, rows.summary ?? "nil")
        XCTAssertTrue(summary.counts.hasPrefix("1 episode"), summary.counts)
    }

    /// VoiceOver hears the Mac's words on arriving: a feed's folder names the feed and counts its items; the folder
    /// holding it names it beside its books.
    func testArrivingSaysFeedsAsTheMacDoes() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedRowsArrival")
        let feed = try await subscribe(world, title: "The Tactile Atlas", path: "/atlas.xml", items: [
            FeedXML.Item(guid: "ep-2", title: "Second map", published: world.day(1)),
            FeedXML.Item(guid: "ep-1", title: "First map", published: world.day(-3)),
        ])
        let feedFolders = LibraryFeedFolders(center: world.center)
        let folderPath = try XCTUnwrap(world.library.feedFolderPath(forFolderID: feed.folderID))

        let arrival = PhoneRowWording.folderArrival(at: folderPath, in: world.library.library, feedFolders: feedFolders)
        XCTAssertEqual(arrival, FeedWording.folderAnnouncement(name: "The Tactile Atlas", counts: world.center.counts(of: feed.id)))
        XCTAssertTrue(arrival.hasPrefix("The Tactile Atlas, Feed, 2 episodes"), arrival)

        let parent = PhoneRowWording.folderArrival(at: world.folder.path, in: world.library.library, feedFolders: feedFolders)
        XCTAssertTrue(parent.hasSuffix(", 1 feed"), parent)
    }

    // MARK: - What Republishes

    /// An item played, or one downloaded, is a change of the list its row says;
    /// a checkpoint of a downloaded book's reading position is not.
    func testAnItemPlayedRepublishesTheList() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedRowsRepublish")
        let feed = try await subscribe(world, title: "The Tactile Atlas", path: "/atlas.xml", items: [
            FeedXML.Item(guid: "ep-1", title: "First map", published: world.day(1)),
        ])
        let folderPath = try XCTUnwrap(world.library.feedFolderPath(forFolderID: feed.folderID))
        let rows = PhoneLibraryFixture.rows(of: world.library, at: LibraryLocation(category: .folders, folderPath: folderPath))
        XCTAssertFalse(rows.sections.first?.rows.first?.label.contains("Played") ?? true)
        let builds = rows.buildCount

        world.center.markPlayed("guid:ep-1", of: feed.id)
        await waitFor("the rows are built again") { rows.buildCount > builds }

        XCTAssertTrue(rows.sections.first?.rows.first?.label.contains("Played") ?? false, rows.sections.first?.rows.first?.label ?? "nil")
        XCTAssertEqual(rows.sections.first?.rows.first?.commands.map(\.title).contains("Mark Unplayed"), true)
    }

    /// A downloaded episode being transcribed says so in its feed's folder, and keeps the commands it has as the feed's item.
    func testAnEpisodeBeingTranscribedKeepsItsFeedsCommands() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedRowsTranscribing")
        world.server.serve("/audio/1.m4a", FeedMediaFixtures.file(try FeedMediaFixtures.silentAAC(), mimeType: "audio/mp4"))
        let feed = try await subscribe(world, title: "The Tactile Atlas", path: "/atlas.xml", items: [
            FeedXML.Item(
                guid: "ep-1", title: "First map", published: world.day(1),
                enclosure: world.server.url("/audio/1.m4a").absoluteString, enclosureType: "audio/mp4"
            ),
        ])
        world.center.download("guid:ep-1", of: feed.id)
        let book = try await downloadedBook(world, feed: feed, item: "guid:ep-1")
        let folderPath = try XCTUnwrap(world.library.feedFolderPath(forFolderID: feed.folderID))
        let transcribed = TranscribedBooks()
        let rows = PhoneLibraryFixture.rows(
            of: world.library, at: LibraryLocation(category: .folders, folderPath: folderPath), transcribedBooks: transcribed
        )
        /// The feed's own commands in the episode's row.
        func feedCommands() -> [String] {
            (rows.row(.book(book.id))?.commands ?? []).filter { if case .feedItem = $0.action { return true } else { return false } }.map(\.title)
        }
        let (before, builds) = (feedCommands(), rows.buildCount)
        XCTAssertFalse(before.isEmpty)

        transcribed.setTranscribing(book.id)
        await waitFor("the row says Transcribing") { rows.row(.book(book.id))?.label.contains("Transcribing") == true }
        XCTAssertEqual(feedCommands(), before)
        XCTAssertEqual(rows.buildCount, builds, "the whole list was built, so this shows nothing of a row built alone")
    }

    // MARK: - A Download That Waits for Wi-Fi (FR53, phase F3)

    /// On cellular data with Download on cellular off, the system holds an episode's download until Wi-Fi, and its row
    /// says only "Downloading": so the listener's own download says as it begins that it waits, and why. Off cellular
    /// data, or in the background, it says nothing more than it did.
    func testADownloadHeldOffCellularSaysItWaitsForWiFi() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedRowsWiFi")
        // The episode's file waits at a gate, so its download is still under way while the test asks.
        let gate = WorkGate()
        gate.arm()
        addTeardownBlock { gate.release() }
        var held = FeedMediaFixtures.file(try FeedMediaFixtures.silentAAC(), mimeType: "audio/mp4")
        held.answerGate = gate
        world.server.serve("/audio/1.m4a", held)
        let feed = try await subscribe(world, title: "The Tactile Atlas", path: "/atlas.xml", items: [
            FeedXML.Item(
                guid: "ep-1", title: "First map", published: world.day(1),
                enclosure: world.server.url("/audio/1.m4a").absoluteString, enclosureType: "audio/mp4"
            ),
        ])
        let started = FeedEvent.downloadStarted(feedID: feed.id, itemID: "guid:ep-1")

        world.center.download("guid:ep-1", of: feed.id)
        await waitFor("the file's request reaches the server") { gate.wasReached }

        XCTAssertEqual(
            PhoneFeedAnnouncements.words(for: started, in: world.center, opening: [], isHeldOffCellular: true),
            "First map waits for Wi-Fi: Download on cellular is off in Settings."
        )
        XCTAssertNil(PhoneFeedAnnouncements.words(for: started, in: world.center, opening: []), "said off cellular data")
        XCTAssertNil(
            PhoneFeedAnnouncements.words(for: started, in: world.center, opening: [], isInBackground: true, isHeldOffCellular: true),
            "said in the background"
        )
        XCTAssertNil(
            PhoneFeedAnnouncements.words(
                for: .downloadStarted(feedID: feed.id, itemID: "guid:other"), in: world.center, opening: [], isHeldOffCellular: true
            ),
            "said of an item whose download is not the one under way"
        )
        gate.release()
        _ = try await downloadedBook(world, feed: feed, item: "guid:ep-1")
    }

    // MARK: - How a Download Ends

    /// A download the listener asked for says how it ended in its row's own words; one Open asked for, whose end is the
    /// reader opening, and one the newest-N rule made, say nothing; and no other event says anything.
    func testADownloadTheListenerAskedForSaysHowItEnded() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedRowsEnded")
        let feed = try await subscribe(world, title: "The Tactile Atlas", path: "/atlas.xml", items: [
            FeedXML.Item(guid: "ep-1", title: "First map", published: world.day(1)),
        ])
        let key = PhoneFeedAnnouncements.ItemKey(feedID: feed.id, itemID: "guid:ep-1")
        let finished = FeedEvent.downloadFinished(feedID: feed.id, itemID: "guid:ep-1", bookID: UUID())
        let failed = FeedEvent.downloadFailed(feedID: feed.id, itemID: "guid:ep-1", reason: "the server says the file is gone")

        world.center.store.updateItem("guid:ep-1", of: feed.id) { $0.downloadOrigin = .listener }
        XCTAssertEqual(PhoneFeedAnnouncements.words(for: finished, in: world.center, opening: []), "First map, Downloaded")
        XCTAssertEqual(
            PhoneFeedAnnouncements.words(for: failed, in: world.center, opening: []),
            "First map, Download Failed, the server says the file is gone"
        )
        XCTAssertNil(PhoneFeedAnnouncements.words(for: finished, in: world.center, opening: [key]), "the reader opening says it")
        XCTAssertEqual(
            PhoneFeedAnnouncements.words(for: failed, in: world.center, opening: [key]),
            "First map, Download Failed, the server says the file is gone",
            "a failure opens nothing, so it is said"
        )
        for quiet in [FeedEvent.downloadStarted(feedID: feed.id, itemID: "guid:ep-1"), .downloadCancelled(feedID: feed.id, itemID: "guid:ep-1"), .subscribed(feedID: feed.id)] {
            XCTAssertNil(PhoneFeedAnnouncements.words(for: quiet, in: world.center, opening: []), "\(quiet)")
        }
        // In the background nothing is said (FR53, phases F2 and F3): a download that ends with the screen locked, or one
        // a refresh the system started brought, says nothing aloud; its row says how it ended when it is next read.
        for silent in [finished, failed, FeedEvent.itemPolicyApplied(global: true, feedIDs: [])] {
            XCTAssertNil(
                PhoneFeedAnnouncements.words(for: silent, in: world.center, opening: [], isInBackground: true),
                "\(silent) was spoken in the background"
            )
        }
        // On cellular data with Download on cellular off, nothing is said of a download that is not the listener's own
        // download under way (FR53, phase F3): here none runs at all.
        XCTAssertNil(PhoneFeedAnnouncements.words(
            for: .downloadStarted(feedID: feed.id, itemID: "guid:ep-1"), in: world.center, opening: [], isHeldOffCellular: true
        ))
        XCTAssertEqual(
            PhoneFeedAnnouncements.waitsForWiFi(title: "First map"),
            "First map waits for Wi-Fi: Download on cellular is off in Settings."
        )
        // A change of "List and download" is said as it takes effect, as the note under the choice promises (FR53, phase F2).
        XCTAssertEqual(
            PhoneFeedAnnouncements.words(for: .itemPolicyApplied(global: true, feedIDs: []), in: world.center, opening: []),
            FeedWording.itemPolicyApplied(global: world.center.settings.itemPolicy)
        )

        world.center.store.updateItem("guid:ep-1", of: feed.id) { $0.downloadOrigin = .window }
        XCTAssertNil(PhoneFeedAnnouncements.words(for: finished, in: world.center, opening: []), "the rule's own download was announced")
        XCTAssertNil(PhoneFeedAnnouncements.words(for: failed, in: world.center, opening: []))
        XCTAssertNil(PhoneFeedAnnouncements.words(
            for: .downloadFinished(feedID: feed.id, itemID: "guid:gone", bookID: UUID()), in: world.center, opening: []
        ), "an item that is gone")
    }

    // MARK: - Finding What a Command Acts On

    /// A command from a book's row or an item's row is built from the engine's
    /// record as it is now, in the Mac's words; none for an item that is gone.
    func testAnItemActionIsBuiltFromTheEnginesRecord() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedRowsAction")
        let feed = try await subscribe(world, title: "The Tactile Atlas", path: "/atlas.xml", items: [
            FeedXML.Item(guid: "ep-1", title: "First map", published: world.day(1)),
        ])

        let action = try XCTUnwrap(PhoneFeedRows.itemAction(.markPlayed, feedID: feed.id, itemID: "guid:ep-1", in: world.center))
        XCTAssertEqual(action.title, "Mark Played")
        XCTAssertEqual(action.itemTitle, "First map")
        XCTAssertEqual(action.feedID, feed.id)
        XCTAssertFalse(action.isArticle)
        XCTAssertNil(PhoneFeedRows.itemAction(.markPlayed, feedID: feed.id, itemID: "guid:gone", in: world.center))

        XCTAssertEqual(PhoneFeedRows.feedAction(.checkFeed, feedID: feed.id, in: world.center)?.title, "Check Feed")
        XCTAssertNil(PhoneFeedRows.feedAction(.resubscribe, feedID: feed.id, in: world.center), "a subscribed feed offers no Resubscribe")
    }

    /// The phone leaves out Show in Finder alone, which is the Mac's, and keeps
    /// the rest in the Mac's order, Move to Library… among them (FR53, phase F4).
    func testThePhoneOffersEveryItemCommandButShowInFinder() {
        let all: [FeedItemCommand] = [
            .open, .download, .cancelDownload, .deleteDownload, .markPlayed, .markUnplayed, .showDescription, .moveToLibrary, .showInFinder, .deleteItem,
        ]
        XCTAssertEqual(all.filter(PhoneFeedRows.offers), all.filter { $0 != .showInFinder })
    }

    // Where focus goes once a command has taken its row away is `PhoneFeedFocusTests`, which the iPhone's bundle runs too.

    // MARK: - Helpers

    /// Subscribes to a feed titled `title` served at `path` by the world's stub
    /// server, whose items default to one episode, in the world's library folder.
    private func subscribe(
        _ world: FeedTestWorld,
        title: String,
        path: String,
        items: [FeedXML.Item] = [FeedXML.Item(guid: "ep-1", title: "A map you can touch")],
        asArticles: Bool = false
    ) async throws -> Feed {
        let episodes = items.map { item -> FeedXML.Item in
            var episode = item
            if !asArticles, episode.enclosure == nil {
                episode.enclosure = "https://atlas.example/audio/\(item.guid ?? UUID().uuidString).mp3"
            }
            return episode
        }
        world.server.serve(path, .feed(FeedXML.rss(title: title, items: episodes)))
        if !world.center.hasStarted {
            await world.start()
        }
        let outcome = try await world.center.subscribe(to: world.server.url(path).absoluteString, into: .newFolder(inParentPath: world.folder.path))
        guard case .subscribed(let feed) = outcome else {
            throw NSError(domain: "PhoneFeedRowsTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(outcome)"])
        }
        return feed
    }

    /// A book standing for the download of the item `itemID` of `feed`, listed
    /// in the feed's folder, with the item marked downloaded as it. No package
    /// is written: nothing here reads one.
    @discardableResult
    private func addBook(titled title: String, to world: FeedTestWorld, feed: Feed, item itemID: FeedItem.ID) -> Book {
        // A feed item's row carries the link and no library folder: the feed's folder lists it by the link (FR11).
        var book = Book(
            title: title,
            format: .audio,
            filePath: "/nonexistent/\(UUID().uuidString).m4a",
            md5Hash: UUID().uuidString
        )
        book.feedLink = FeedBookLink(feedID: feed.id, itemID: itemID)
        world.library.library.books.append(book)
        world.center.store.updateItem(itemID, of: feed.id) { $0.state = .downloaded(bookID: book.id) }
        return book
    }
}

extension PhoneFeedRowsTests {
    /// Feed titles and undownloaded episodes pass through the same choice.
    func testLeadingArticlesInFeedAndItemLabels() async throws {
        let world = try FeedTestWorld(self, label: "PhoneFeedArticles")
        let feed = try await subscribe(world, title: "The Tactile Atlas", path: "/atlas.xml")
        let store = TextMouthRuntime.current.preferences
        preservePreferences([LeadingArticles.preference.key], in: store)
        LeadingArticles.preference.write(.ignoredWhenTypingAndSorting, to: store)
        let rows = PhoneLibraryFixture.rows(of: world.library)
        let row = try XCTUnwrap(rows.sections.flatMap(\.rows).first { $0.id == .feed(feed.id) })
        XCTAssertEqual(row.title, "Tactile Atlas, The")
        XCTAssertTrue(row.label.hasPrefix("Tactile Atlas, The,"), row.label)
        let path = try XCTUnwrap(world.library.feedFolderPath(forFolderID: feed.folderID))
        rows.show(LibraryLocation(category: .folders, folderPath: path))
        let episode = try XCTUnwrap(rows.sections.flatMap(\.rows).first)
        XCTAssertEqual(episode.title, "map you can touch, A")
        XCTAssertTrue(episode.label.hasPrefix("map you can touch, A,"), episode.label)
    }
}
