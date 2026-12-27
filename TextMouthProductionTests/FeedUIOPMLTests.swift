import AppKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthFeeds

/// Subscriptions in OPML (FR03): reading the lists other feed readers
/// export, nested categories, letter case, duplicates, and damaged markup
/// included, never loading an external entity; writing them, so a list
/// TextMouth exports reads back the same; importing a list into a folder the
/// listener picks, each feed into a folder of its own, saying how it went,
/// the picker's Create taking the Return key from Import while its New
/// Folder fields are shown; and exporting to a file. Feeds are served by a
/// stub server.
@MainActor
final class FeedUIOPMLTests: XCTestCase {

    // MARK: - Reading

    /// A reader's export gives each feed once, in document order, from any
    /// depth of categories, whatever the letter case of its address's
    /// attribute; categories and addresses that are not web addresses give
    /// nothing, and a feed: link is read as https.
    func testReadingAnotherReadersExport() throws {
        let data = try Data(contentsOf: try requireFile("feeds/opml-subscriptions.opml"))

        let subscriptions = try FeedOPML.subscriptions(in: data)

        XCTAssertEqual(subscriptions.map(\.title), ["The Tactile Atlas", "Harbour Notes & Tides", "Night Trams"])
        XCTAssertEqual(subscriptions.map(\.feedURL.absoluteString), [
            "https://atlas.example/feed.xml",
            "http://harbour.example/rss",
            "https://trams.example/atom",
        ])
        XCTAssertEqual(subscriptions.first?.siteURL?.absoluteString, "https://atlas.example/")
        XCTAssertNil(subscriptions.last?.siteURL)
        XCTAssertEqual(subscriptions.map(\.folders), [["Podcasts"], ["Podcasts", "Ships"], []])
    }

    /// A folder is named by its text, even if marked rss. The first
    /// address keeps its title and group, an empty group supplies nothing,
    /// and neither a link nor an unnamed outline adds a level.
    func testNestedOPMLGroupsAndRepeatedAddresses() throws {
        let data = Data("""
        <opml><body>
          <outline text=" Café &amp; Co " title="Wrong">
            <outline type="rss" TEXT="朝">
              <outline title="First" text="Caption" XMLURL="https://one.example/feed"/>
            </outline>
            <outline text="Empty"/>
            <outline text=" " title=" Archives ">
              <outline xmlUrl="https://two.example/feed"/>
            </outline>
          </outline>
          <outline text="Other">
            <outline text="Second copy" xmlUrl="http://ONE.example/feed/"/>
            <outline type="link" url="https://page.example/" text="Not a folder">
              <outline><outline text="Three" xmlUrl="https://three.example/"/></outline>
            </outline>
          </outline>
          <outline text="Four" xmlUrl="https://four.example/"/>
        </body></opml>
        """.utf8)
        let subscriptions = try FeedOPML.subscriptions(in: data)
        XCTAssertEqual(subscriptions.map(\.title), ["First", "two.example", "Three", "Four"])
        XCTAssertEqual(subscriptions.map(\.folders), [
            ["Café & Co", "朝"], ["Café & Co", "Archives"], ["Other"], []
        ])
    }

    /// A feed at each of 5,000 depths once retained 12,502,500 group
    /// names. Keep the full path available, and close every group before
    /// the following subscription at the root. Exercise the repair reader.
    func testAFeedAtEveryDepthKeepsItsAncestorsWithoutCopyingTheTree() throws {
        try TestMachine.skipUnlessGitHubRunner("Releasing a deep XML tree recursively could exhaust the stack")
        let depth = 5_000
        let nested = (1...depth).map { number in
            "<outline text='Group \(number)'><outline xmlUrl='https://example.org/\(number)'/>"
        }.joined()
        let input = """
        <opml><head><title>Print & audio</title></head><body>
        \(nested)\(String(repeating: "</outline>", count: depth))
        <outline xmlUrl='https://example.org/sibling'/></body></opml>
        """
        let subscriptions = try FeedOPML.subscriptions(in: Data(input.utf8))
        XCTAssertEqual(subscriptions.count, depth + 1)
        XCTAssertEqual(subscriptions.first?.folders, ["Group 1"])
        let deepest = try XCTUnwrap(subscriptions.dropLast().last)
        XCTAssertEqual(deepest.folders.count, depth)
        XCTAssertEqual(deepest.folders.last, "Group \(depth)")
        XCTAssertEqual(subscriptions.last?.folders, [])
        let names = FeedFolderNaming.names(for: deepest.title, groups: deepest.folders, in: "")
        XCTAssertEqual(names.groups.count, BookFolder.maxDepth - 1)
        XCTAssertTrue(names.groups.last?.hasPrefix("Group 3 – Group 4") == true)
    }

    /// A bare ampersand sends the document through the repair reader.
    /// Both readers must close every group at the right sibling.
    func testRepairedOPMLKeepsTheSameGroupingAsWellFormedXML() throws {
        let damaged = """
        <opml><head><title>Music & words</title></head><body>
          <outline text="Programmes"><outline text="En français">
            <outline text="One" xmlUrl="https://one.example/"/>
          </outline><outline text="Two" xmlUrl="https://two.example/"/></outline>
          <outline text="Three" xmlUrl="https://three.example/"/>
        </body></opml>
        """
        let clean = damaged.replacingOccurrences(of: "&", with: "&amp;")
        let repaired = try FeedOPML.subscriptions(in: Data(damaged.utf8))
        XCTAssertEqual(repaired, try FeedOPML.subscriptions(in: Data(clean.utf8)))
        XCTAssertEqual(repaired.map(\.folders), [["Programmes", "En français"], ["Programmes"], []])
    }

    /// The format sample includes an rss group without an address, which
    /// shares its parents with two other subscriptions.
    func testTheFormatSampleKeepsEveryContainingFolder() throws {
        let file = try requireFile("format-samples/opml/subscriptions.opml")
        let read = try FeedOPML.subscriptions(in: Data(contentsOf: file))
        XCTAssertEqual(read.map(\.folders), [
            ["Podcasts"], ["Podcasts", "Fiction"], ["Podcasts", "Fiction", "Nested again"], ["News"], []
        ])
    }

    /// A list whose markup is not well-formed, as with a bare "&" in a
    /// title, is read after XMLDocument's tidying.
    func testADamagedListIsReadAfterTidying() throws {
        let data = try Data(contentsOf: try requireFile("feeds/opml-damaged.opml"))

        let subscriptions = try FeedOPML.subscriptions(in: data)

        XCTAssertEqual(subscriptions.map(\.feedURL.absoluteString), ["https://qa.example/feed", "https://second.example/feed"])
        XCTAssertEqual(subscriptions.last?.title, "Second Show")
        XCTAssertTrue(subscriptions.first?.title.hasPrefix("Q") ?? false, subscriptions.first?.title ?? "")
    }

    /// A feed, an empty file, and a list with no feeds are each said
    /// plainly.
    func testWhatIsNoListIsSaidPlainly() throws {
        let feed = try Data(contentsOf: try requireFile("feeds/anchor-episodic.xml"))
        XCTAssertThrowsError(try FeedOPML.subscriptions(in: feed)) { error in
            XCTAssertEqual(error as? OPMLReadError, .notOPML)
        }
        XCTAssertThrowsError(try FeedOPML.subscriptions(in: Data("  \n".utf8))) { error in
            XCTAssertEqual(error as? OPMLReadError, .empty)
        }
        let empty = Data("<opml version=\"2.0\"><head/><body><outline text=\"Category\"/></body></opml>".utf8)
        XCTAssertThrowsError(try FeedOPML.subscriptions(in: empty)) { error in
            XCTAssertEqual(error as? OPMLReadError, .noFeeds)
        }
        XCTAssertEqual(OPMLReadError.notOPML.message, "That file isn't an OPML list of subscriptions.")
        XCTAssertEqual(OPMLReadError.noFeeds.message, "That OPML file lists no feeds.")
    }

    /// An external entity is never loaded, however the list names it.
    func testAnExternalEntityIsNeverLoaded() throws {
        let markup = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE opml [<!ENTITY secret SYSTEM "file:///etc/hosts">]>
        <opml version="2.0"><body>
        <outline type="rss" text="Leak &secret;" xmlUrl="https://leak.example/feed"/>
        </body></opml>
        """
        let subscriptions = (try? FeedOPML.subscriptions(in: Data(markup.utf8))) ?? []
        for subscription in subscriptions {
            XCTAssertFalse(subscription.title.contains("localhost"), "an external entity was loaded: \(subscription.title)")
        }
    }

    // MARK: - Writing

    /// The exported document lists each feed as an outline of type "rss",
    /// with its title as text and title, its address, and its web site,
    /// every character escaped.
    func testTheExportedDocument() throws {
        var feed = Feed(feedURL: try XCTUnwrap(URL(string: "https://atlas.example/feed.xml?a=1&b=2")), folderID: UUID(), subscribedDate: Date())
        feed.title = "Maps & \"Tides\" <Live>"
        feed.siteLink = URL(string: "https://atlas.example/")
        let date = Date(timeIntervalSince1970: 1_791_000_000)

        let text = String(decoding: FeedOPML.document(listing: [feed], title: "TextMouth Subscriptions", date: date), as: UTF8.self)

        XCTAssertTrue(text.hasPrefix("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<opml version=\"2.0\">"), text)
        XCTAssertTrue(text.contains("<title>TextMouth Subscriptions</title>"), text)
        XCTAssertTrue(text.contains("<dateCreated>\(FeedOPML.rfc822(date))</dateCreated>"), text)
        XCTAssertTrue(text.contains(
            "<outline type=\"rss\" text=\"Maps &amp; &quot;Tides&quot; &lt;Live&gt;\" title=\"Maps &amp; &quot;Tides&quot; &lt;Live&gt;\" "
                + "xmlUrl=\"https://atlas.example/feed.xml?a=1&amp;b=2\" htmlUrl=\"https://atlas.example/\"/>"
        ), text)
        XCTAssertEqual(FeedOPML.rfc822(date), "Sat, 03 Oct 2026 04:00:00 GMT")
        // Tabs and line breaks are written as character references, which an attribute keeps;
        // the shared writer (XMLEscaping) leaves an apostrophe, which a double-quoted attribute may hold.
        feed.title = "a\tb\nc'"
        let written = String(decoding: FeedOPML.document(listing: [feed], title: "t", date: date), as: UTF8.self)
        XCTAssertTrue(written.contains("text=\"a&#9;b&#10;c'\""), written)
    }

    /// A list TextMouth exports reads back as the same subscriptions.
    func testAnExportReadsBackTheSame() throws {
        let folderID = UUID()
        var first = Feed(feedURL: try XCTUnwrap(URL(string: "https://atlas.example/feed.xml")), folderID: folderID, subscribedDate: Date())
        first.title = "The Tactile Atlas"
        first.siteLink = URL(string: "https://atlas.example/")
        var second = Feed(feedURL: try XCTUnwrap(URL(string: "http://harbour.example/rss?x=1&y=2")), folderID: folderID, subscribedDate: Date())
        second.title = "Harbour Notes & Tides\tby the 'Pier'"

        let data = FeedOPML.document(listing: [first, second], title: "Round trip", date: Date())
        let read = try FeedOPML.subscriptions(in: data)

        XCTAssertEqual(read, [
            OPMLSubscription(title: first.title, feedURL: first.feedURL, siteURL: first.siteLink),
            OPMLSubscription(title: second.title, feedURL: second.feedURL, siteURL: nil),
        ])
    }

    /// Nonadjacent feeds in the same group are written together, while
    /// the same name under another parent starts a different group.
    /// Quotes, accents and XML markup read back in the folder name.
    func testExportGroupsInOrderOfFirstAppearance() throws {
        let cafe = "Café & \"<radio>\""
        let paths = ["A": [cafe, "Talk"], "B": ["朝", "Talk"], "C": [cafe, "Talk"], "D": [cafe]]
        let feeds = try ["A", "B", "C", "D", "E"].map { name in
            let url = try XCTUnwrap(URL(string: "https://example.test/\(name)"))
            var feed = Feed(feedURL: url, folderID: UUID(), subscribedDate: Date())
            feed.title = name
            return feed
        }
        let data = FeedOPML.document(listing: feeds, title: "Groups", date: Date()) { paths[$0.title] ?? [] }
        let xml = String(decoding: data, as: UTF8.self)
        XCTAssertEqual(xml.components(separatedBy: "<outline text=\"Café &amp; &quot;&lt;radio&gt;&quot;\">").count - 1, 1)
        XCTAssertEqual(xml.components(separatedBy: "<outline text=\"Talk\">").count - 1, 2)
        let read = try FeedOPML.subscriptions(in: data)
        XCTAssertEqual(read.map(\.title), ["A", "C", "D", "B", "E"])
        for subscription in read {
            XCTAssertEqual(subscription.folders, paths[subscription.title] ?? [])
        }
    }

    /// A wide export keeps one group per feed. Look up all its addresses
    /// as if the list were being imported again, without fetching or writing.
    func testThousandsOfGroupsAndAlreadyKnownAddresses() throws {
        let date = Date(timeIntervalSince1970: 1_791_000_000)
        let feeds = try (1...3_000).map { number in
            let url = try XCTUnwrap(URL(string: "https://example.org/audio/\(number)/"))
            var feed = Feed(feedURL: url, folderID: UUID(), subscribedDate: date)
            feed.title = "Série \(number)"
            return feed
        }
        let data = FeedOPML.document(listing: feeds, title: "Groups", date: date) { [$0.title] }
        let read = try FeedOPML.subscriptions(in: data)
        let lookup = FeedStore.SubscriptionLookup(feeds)
        let displayed = LibraryFeedFolders.feedIDsByFolderID(of: feeds)
        XCTAssertEqual(read.count, feeds.count)
        for (feed, subscription) in zip(feeds, read) {
            XCTAssertEqual(subscription.folders, [feed.title])
            XCTAssertEqual(lookup.ids(at: subscription.feedURL), [feed.id])
            XCTAssertEqual(lookup.ids(in: feed.folderID), [feed.id])
            XCTAssertEqual(displayed[feed.folderID], feed.id)
        }
    }

    /// Redirects, moves and removal during import change which addresses
    /// and groups are taken. Where two records match, keep the title order
    /// the library used before the lookup. Unsubscribe still reserves both.
    func testImportSeesTheCurrentOwnerOfEachAddressAndFolder() async throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLAddresses")
        await world.start()
        let center = world.center
        let displayed = LibraryFeedFolders(center: center)
        let firstURL = world.server.url("/first")
        let firstFolder = world.bookFolder.id
        XCTAssertNil(center.subscribedFeed(at: firstURL))
        var first = Feed(feedURL: firstURL, folderID: firstFolder, subscribedDate: Date())
        first.title = "B"
        center.store.add(FeedRecord(feed: first))
        var second = Feed(feedURL: world.server.insecureURL("/first/"), folderID: firstFolder, subscribedDate: Date())
        second.title = "A"
        second.unsubscribedDate = Date()
        center.store.add(FeedRecord(feed: second))
        XCTAssertEqual(center.subscribedFeed(at: firstURL)?.id, second.id)
        XCTAssertEqual(center.feed(inFolder: firstFolder)?.id, second.id)
        XCTAssertEqual(displayed.feedID(inFolder: firstFolder), second.id)
        // The displayed owner of a tie is independent of dictionary order.
        center.store.update(second.id) { $0.feed.title = "B" }
        let tie = first.id.uuidString < second.id.uuidString ? first.id : second.id
        XCTAssertEqual(displayed.feedID(inFolder: firstFolder), tie)
        center.store.update(second.id) { $0.feed.title = "C" }
        XCTAssertEqual(center.subscribedFeed(at: firstURL)?.id, first.id)
        XCTAssertEqual(displayed.feedID(inFolder: firstFolder), first.id)
        let newURL = world.server.url("/moved")
        let newFolder = UUID()
        center.store.update(first.id) { record in
            record.feed.feedURL = newURL
            record.feed.folderID = newFolder
        }
        XCTAssertEqual(center.subscribedFeed(at: firstURL)?.isSubscribed, false)
        XCTAssertEqual(center.feed(inFolder: firstFolder)?.id, second.id)
        XCTAssertEqual(center.subscribedFeed(at: newURL)?.id, first.id)
        XCTAssertEqual(center.feed(inFolder: newFolder)?.id, first.id)
        XCTAssertEqual(displayed.feedID(inFolder: firstFolder), second.id)
        XCTAssertEqual(displayed.feedID(inFolder: newFolder), first.id)
        center.store.remove(first.id)
        XCTAssertNil(center.subscribedFeed(at: newURL))
        XCTAssertNil(center.feed(inFolder: newFolder))
        XCTAssertNil(displayed.feedID(inFolder: newFolder))
    }

    /// A title holding a Windows line break (CR LF, one Character in Swift)
    /// reads back with it, as do an old Mac one (CR) and a line feed: each is
    /// written as character references, which XML keeps, where a raw break
    /// in an attribute reads back as a space. So does a title whose "&",
    /// "<", or quote has a combining accent after it, making one Character
    /// with it, which written raw would break the markup.
    func testLineBreaksAndAccentedMarkupInATitleReadBackTheSame() throws {
        var feed = Feed(feedURL: try XCTUnwrap(URL(string: "https://locks.example/feed.xml")), folderID: UUID(), subscribedDate: Date())
        // Each title in a list of its own, so a title that breaks the markup
        // can't hide what happens to the other.
        for title in ["Locks\r\nand Weirs\rof the\nCanal", "Weirs &\u{301} Locks <\u{301} \"\u{301}"] {
            feed.title = title
            let data = FeedOPML.document(listing: [feed], title: "Line\r\nbreaks", date: Date())

            XCTAssertEqual(try FeedOPML.subscriptions(in: data).map(\.title), [title], String(decoding: data, as: UTF8.self))
        }
        // A form feed or another character XML forbids is left out, so the document still reads.
        feed.title = "Locks\u{0C}and\u{01}Weirs\r\nof"
        let written = String(decoding: FeedOPML.document(listing: [feed], title: "t", date: Date()), as: UTF8.self)
        XCTAssertTrue(written.contains("text=\"Locks andWeirs&#13;&#10;of\""), written)
        XCTAssertEqual(try FeedOPML.subscriptions(in: Data(written.utf8)).map(\.title), ["Locks andWeirs\r\nof"])
    }

    // MARK: - Importing

    /// Real library folders carry the grouping. Two spellings of Café
    /// share an existing folder, Articles under another parent stays
    /// separate, and the first occurrence of a feed wins.
    func testImportKeepsTheGroupsUnderTheChosenParent() async throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLGroups")
        await world.start()
        let parent = world.folder.path
        let cafe = try world.library.createFolderReturningFolder(name: "Café", parentPath: parent)
        for name in ["One", "Two", "Three"] {
            world.server.serve("/\(name).xml", .feed(FeedXML.rss(title: name, items: [Self.item])))
        }
        let data = Data("""
        <opml><body>
          <outline text="Café"><outline text="Articles">
            <outline xmlUrl="\(world.server.url("/One.xml"))"/>
          </outline></outline>
          <outline text="Cafe\u{301}"><outline text="Articles">
            <outline xmlUrl="\(world.server.url("/Two.xml"))"/>
          </outline></outline>
          <outline text="読書"><outline text="Articles">
            <outline xmlUrl="\(world.server.url("/One.xml"))"/>
            <outline xmlUrl="\(world.server.url("/Three.xml"))"/>
          </outline></outline>
          <outline text="Empty"/>
        </body></opml>
        """.utf8)
        let model = OPMLImportModel(
            fileName: "groups.opml", subscriptions: try FeedOPML.subscriptions(in: data),
            center: world.center, parentPath: parent, announce: { _ in }
        )
        await model.start()?.value

        XCTAssertEqual(model.summary?.subscribed, ["One", "Two", "Three"])
        let folders = world.library.library.folders
        XCTAssertEqual(folders.filter { $0.fullPath == "\(parent)/Café" }.map(\.id), [cafe.id])
        XCTAssertEqual(folders.filter { $0.name == "Articles" }.count, 2)
        XCTAssertFalse(folders.contains { $0.name == "Empty" })
        for feed in world.center.feeds {
            let group = feed.title == "Three" ? "読書" : "Café"
            let path = "\(group)/Articles/\(feed.title)"
            XCTAssertEqual(world.library.feedFolderPath(forFolderID: feed.folderID), "\(parent)/\(path)")
            XCTAssertTrue(FileManager.default.fileExists(atPath: world.folder.url.appendingPathComponent(path).path))
        }
        let exported = try FeedOPML.subscriptions(in: OPMLExport.of(world.center).data)
        XCTAssertEqual(exported.count, 3)
        for subscription in exported {
            let group = subscription.title == "Three" ? "読書" : "Café"
            XCTAssertEqual(subscription.folders, [parent, group, "Articles"])
        }
    }

    /// An OPML group never takes a feed's folder, even a feed kept after
    /// Unsubscribe. Both feeds get their own numbered leaf if necessary.
    func testAGroupAndItsFeedsDoNotShareAFeedsFolder() async throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLOccupied")
        let parent = world.folder.path
        await world.start()
        world.server.serve("/old.xml", .feed(FeedXML.rss(title: "Serials", items: [Self.item])))
        let old = try await world.center.subscribe(to: world.server.url("/old.xml").absoluteString, into: .newFolder(inParentPath: parent))
        guard case .subscribed(let feed) = old else { return XCTFail("missing original subscription") }
        world.center.unsubscribe(feed.id)
        for n in 1...2 {
            let path = "/new\(n).xml"
            world.server.serve(path, .feed(FeedXML.rss(title: "Weekly", items: [Self.item])))
            let outcome = try await world.center.subscribe(
                to: world.server.url(path).absoluteString, into: .newFolder(inParentPath: parent, groups: ["Serials"])
            )
            guard case .subscribed(let added) = outcome else { return XCTFail("missing weekly subscription") }
            let leaf = n == 1 ? "Weekly" : "Weekly 2"
            XCTAssertEqual(world.library.feedFolderPath(forFolderID: added.folderID), "\(parent)/Serials 2/\(leaf)")
        }
        XCTAssertEqual(world.library.feedFolderPath(forFolderID: feed.folderID), "\(parent)/Serials")
    }

    /// A category's private key and a package name cannot become groups
    /// or silently send their feeds into an unrelated folder named Feed.
    func testReservedOPMLNamesKeepTheirOwnGroups() throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLReserved")
        let parent = world.folder.path
        let feed = try world.library.createFolderReturningFolder(name: "Feed", parentPath: parent)
        let reserved = try XCTUnwrap(LibraryCategory.allItems.sortSettingsKey)
        try FolderPathEquivalence.withLibraryRule(.caseInsensitive) {
            for (n, group) in [reserved, reserved.uppercased(), "Talks.TMB"].enumerated() {
                let id = try world.library.makeFeedFolder(named: "New \(n)", inParentPath: parent, groups: [group])
                let expected = n == 2 ? "Talks.TMB 2" : "\(reserved) 2"
                XCTAssertEqual(world.library.feedFolderPath(forFolderID: id), "\(parent)/\(expected)/New \(n)")
            }
        }
        XCTAssertFalse(world.library.library.folders.contains { $0.parentPath == feed.fullPath })
    }

    /// A hidden group could be taken for an interrupted library rename
    /// at the next launch. An ordinary hidden leaf also evades a scan.
    func testOPMLNamesCannotBeMistakenForTemporaryLibraryFolders() throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLHidden")
        let parent = world.folder.path
        let id = try world.library.makeFeedFolder(
            named: ".Weekly", inParentPath: parent, groups: [".textmouth-rename-Radio"]
        )
        let path = "_.textmouth-rename-Radio/_.Weekly"
        XCTAssertEqual(world.library.feedFolderPath(forFolderID: id), "\(parent)/\(path)")
        TextMouthPaths.undoStoppedRespellings(in: [""], libraryDirectory: world.folder.url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: world.folder.url.appendingPathComponent(path).path))
        XCTAssertEqual(FeedFolderNaming.groupName(for: " .\u{301}New "), "_.\u{301}New")
        XCTAssertEqual(FeedFolderNaming.groupName(for: "."), "_.")
        XCTAssertEqual(FeedFolderNaming.groupName(for: ".."), "_..")
    }

    /// Reuse the existing spelling on an insensitive volume. A missing
    /// accent is a different name even when both names ignore capitals.
    func testOPMLGroupsUseTheVolumeRuleForCapitalsAndKeepAccents() throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLCase")
        let parent = world.folder.path
        let cafe = try world.library.createFolderReturningFolder(name: "Café", parentPath: parent)
        try FolderPathEquivalence.withLibraryRule(.caseInsensitive) {
            let same = try world.library.makeFeedFolder(named: "One", inParentPath: parent, groups: ["CAFE\u{301}"])
            let another = try world.library.makeFeedFolder(named: "Two", inParentPath: parent, groups: ["Cafe"])
            XCTAssertEqual(world.library.feedFolderPath(forFolderID: same), "\(cafe.fullPath)/One")
            XCTAssertEqual(world.library.feedFolderPath(forFolderID: another), "\(parent)/Cafe/Two")
        }
    }

    /// Each subscription can add a path, but a rename by another window,
    /// a volume change, or another edit during publication invalidates it.
    func testAGroupLookupTracksTheLibraryBetweenSubscriptions() {
        let lookup = FeedFolderLookup()
        let original = BookFolder(name: "Café")
        var folders = [original, BookFolder(name: "CAFÉ")]
        lookup.refresh(folders, revision: 0, rule: .caseInsensitive)
        XCTAssertEqual(lookup.folder(at: "CAFE\u{301}")?.id, original.id)
        for revision in 1...3_000 {
            let group = BookFolder(name: "Series \(revision)")
            let leaf = BookFolder(name: "Daily", parentPath: group.name)
            folders.append(contentsOf: [group, leaf])
            lookup.published([group, leaf], revision: revision)
            lookup.refresh(folders, revision: revision, rule: .caseInsensitive)
            XCTAssertEqual(lookup.folder(at: leaf.fullPath.lowercased())?.id, leaf.id)
        }
        XCTAssertEqual(lookup.folder(at: "Series 1")?.name, "Series 1")
        lookup.refresh(folders, revision: 3_000, rule: .caseSensitive)
        XCTAssertNil(lookup.folder(at: "series 1"))
        XCTAssertNotEqual(lookup.folder(at: "CAFÉ")?.id, original.id)

        // Two edits since refresh. Trust the library's final spelling.
        let moved = BookFolder(name: "Moved")
        lookup.published([BookFolder(name: "Stale")], revision: 3_002)
        lookup.refresh([moved], revision: 3_002, rule: .caseSensitive)
        XCTAssertNil(lookup.folder(at: "Stale"))
        XCTAssertNil(lookup.folder(at: "Café"))
        XCTAssertEqual(lookup.folder(at: "Moved")?.id, moved.id)
    }

    /// An adopted spelling applies to all descendants too. A change to
    /// the chosen parent while a feed is fetched still refuses the path.
    func testOPMLReusesTheStoredParentUntilItIsRemoved() throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLSpelling")
        let parent = world.folder.path
        try FolderPathEquivalence.withLibraryRule(.caseInsensitive) {
            let id = try world.library.makeFeedFolder(
                named: "Weekly", inParentPath: parent.uppercased(), groups: ["Archives"]
            )
            XCTAssertEqual(world.library.feedFolderPath(forFolderID: id), "\(parent)/Archives/Weekly")
            world.library.library.folders.removeAll()
            XCTAssertThrowsError(try world.library.makeFeedFolder(
                named: "Monthly", inParentPath: parent, groups: ["Archives"]
            ))
            XCTAssertTrue(world.library.library.folders.isEmpty)
        }
    }

    /// Eighty characters can cost more than a directory name permits.
    /// Keep whole characters and space for the number of a second feed.
    func testOPMLFolderNamesFitOnDiskWithTheirNumber() throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLUnicode")
        let title = String(repeating: "📻", count: 80)
        let base = FeedFolderNaming.baseName(for: title)
        XCTAssertTrue(title.hasPrefix(base))
        XCTAssertFalse(base.isEmpty)
        XCTAssertTrue(FileNameLength(of: base + " 99").fits(in: .limit))
        let parent = world.folder.path
        let first = try world.library.makeFeedFolder(named: title, inParentPath: parent, groups: ["Read"])
        let second = try world.library.makeFeedFolder(named: title, inParentPath: parent, groups: ["Read"])
        XCTAssertEqual(world.library.feedFolderPath(forFolderID: first), "\(parent)/Read/\(base)")
        XCTAssertEqual(world.library.feedFolderPath(forFolderID: second), "\(parent)/Read/\(base) 2")
    }

    /// A long path keeps the outer groups and joins only the levels that
    /// cannot fit. A slash in a label never becomes a path separator.
    func testGroupsAtTheLibraryDepthLimit() throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLDepth")
        let parent = world.folder.path
        let id = try world.library.makeFeedFolder(
            named: "Weekly", inParentPath: parent, groups: ["A/B", "Second", "Third", "Fourth"]
        )
        let deepestGroup = "\(parent)/A-B/Second – Third – Fourth"
        XCTAssertEqual(world.library.feedFolderPath(forFolderID: id), "\(deepestGroup)/Weekly")
        let other = try world.library.makeFeedFolder(named: "Daily", inParentPath: deepestGroup, groups: ["Local", "Notes"])
        XCTAssertEqual(world.library.feedFolderPath(forFolderID: other), "\(deepestGroup)/Daily – Local – Notes")

        // A parent already four levels deep leaves no room for the feed.
        let before = world.library.library.folders
        XCTAssertThrowsError(try world.library.makeFeedFolder(
            named: "Extra", inParentPath: "\(deepestGroup)/Weekly", groups: ["Do not create"]
        ))
        XCTAssertEqual(world.library.library.folders, before)
    }

    /// The library must not announce or sync an empty group if a file
    /// on disk prevents the creation of the feed's folder.
    func testAFileInTheWayLeavesNoGroupInTheLibrary() throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLFile")
        let before = world.library.library.folders
        try TextMouthPaths.ensureLibrarySubfolder(world.folder.path)
        let file = world.folder.url.appendingPathComponent("Occupied")
        try Data("keep".utf8).write(to: file)
        XCTAssertThrowsError(try world.library.makeFeedFolder(
            named: "Weekly", inParentPath: world.folder.path, groups: ["Occupied"]
        ))
        XCTAssertEqual(world.library.library.folders, before)
        XCTAssertEqual(try Data(contentsOf: file), Data("keep".utf8))
    }

    /// A combining mark can join the preceding slash into one Character.
    /// The file system still expects two individual folder operations.
    func testAnInitialAccentDoesNotHideAFolderSeparator() throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLInitialAccent")
        let name = "\u{301}Weekly"
        let id = try world.library.makeFeedFolder(named: name, inParentPath: world.folder.path, groups: ["Radio"])
        let path = "Radio/\(name)"
        XCTAssertEqual(world.library.feedFolderPath(forFolderID: id), "\(world.folder.path)/\(path)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: world.folder.url.appendingPathComponent(path).path))
    }

    /// A link at a proposed group or the feed itself must never lead
    /// later downloads or a newly created subfolder out of the library.
    func testAnOPMLGroupCannotCreateFoldersThroughALink() throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLLink")
        let before = world.library.library.folders
        let outside = try makeSandboxDirectory("FeedUIOPMLLinkTarget")
        try TextMouthPaths.ensureLibrarySubfolder(world.folder.path)
        let link = world.folder.url.appendingPathComponent("Weekly")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        for (title, groups) in [("Talks", ["Weekly"]), ("\u{301}Talks", ["Weekly"]), ("Weekly", [])] {
            XCTAssertThrowsError(try world.library.makeFeedFolder(
                named: title, inParentPath: world.folder.path, groups: groups
            ))
        }
        XCTAssertEqual(world.library.library.folders, before)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
        XCTAssertTrue(FileImportService.isSymbolicLink(link))
    }

    /// A remote subscription can arrive between the first check and a
    /// permanent redirect's answer. Neither address may create a new group.
    func testRedirectRechecksBothAddressesBeforeMakingAGroup() async throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLRedirect")
        await world.start()
        for original in [true, false] {
            let alias = original ? "/first" : "/second"
            let target = alias + ".xml"
            let gate = WorkGate()
            gate.arm()
            defer { gate.release() }
            var held = StubResponse.feed(FeedXML.rss(title: "Dispatch", items: [Self.item]))
            held.answerGate = gate
            world.server.serve(alias, .redirect(301, to: world.server.url(target)))
            world.server.serve(target, held)
            let subscription = OPMLSubscription(
                title: "Dispatch", feedURL: world.server.url(alias), siteURL: nil, folders: ["Unneeded"]
            )
            let model = OPMLImportModel(
                fileName: "redirect.opml", subscriptions: [subscription], center: world.center,
                parentPath: world.folder.path, announce: { _ in }
            )
            let task = try XCTUnwrap(model.start())
            await waitFor("the redirected feed is being fetched") { gate.wasReached }
            let kept = Feed(
                feedURL: world.server.url(original ? alias : target),
                folderID: world.bookFolder.id, subscribedDate: Date()
            )
            world.center.store.add(FeedRecord(feed: kept))
            gate.release()
            await task.value
            XCTAssertEqual(model.summary?.alreadySubscribed, ["Dispatch"])
            XCTAssertEqual(model.summary?.subscribed, [])
            XCTAssertEqual(world.center.store.record(of: kept.id)?.feed.folderID, kept.folderID)
            XCTAssertFalse(world.library.library.folders.contains { $0.name == "Unneeded" })
        }
        XCTAssertEqual(world.center.feeds.count, 2)
    }

    /// An import subscribes to each feed in turn, each into a folder of its
    /// own inside the folder picked, leaves a feed subscribed already as it
    /// was, names the failures and the plain-http feeds, and says how it
    /// went.
    func testImportingSubscribesEachIntoAFolderOfItsOwn() async throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLImport")
        world.server.serve("/atlas.xml", .feed(FeedXML.rss(title: "The Tactile Atlas", items: [Self.item])))
        world.server.serve("/harbour.xml", .feed(FeedXML.rss(title: "Harbour Notes", items: [Self.item])))
        world.server.serve("/old.xml", .feed(FeedXML.rss(title: "Old Friend", items: [Self.item])))
        world.server.serve("/gone.xml", StubResponse(status: 410))
        let old = try await world.subscribe("/old.xml")
        let subscriptions = [
            OPMLSubscription(title: "The Tactile Atlas", feedURL: world.server.url("/atlas.xml"), siteURL: nil),
            OPMLSubscription(title: "Old Friend", feedURL: world.server.url("/old.xml"), siteURL: nil, folders: ["Elsewhere"]),
            OPMLSubscription(title: "Gone Show", feedURL: world.server.url("/gone.xml"), siteURL: nil, folders: ["Missing"]),
            OPMLSubscription(title: "Harbour Notes", feedURL: world.server.insecureURL("/harbour.xml"), siteURL: nil),
        ]
        var heard: [String] = []
        let model = OPMLImportModel(
            fileName: "subscriptions.opml",
            subscriptions: subscriptions,
            center: world.center,
            parentPath: world.folder.path,
            announce: { heard.append($0) }
        )

        await model.start()?.value

        let summary = try XCTUnwrap(model.summary)
        XCTAssertEqual(summary.subscribed, ["The Tactile Atlas", "Harbour Notes"])
        XCTAssertEqual(summary.alreadySubscribed, ["Old Friend"])
        XCTAssertEqual(summary.failed.map(\.title), ["Gone Show"])
        XCTAssertEqual(world.center.store.record(of: old.id)?.feed.folderID, world.bookFolder.id)
        XCTAssertFalse(world.library.library.folders.contains { ["Elsewhere", "Missing"].contains($0.name) })
        XCTAssertEqual(summary.insecure, ["Harbour Notes"])
        XCTAssertFalse(summary.stopped)
        XCTAssertNil(model.progress)
        XCTAssertEqual(heard, [summary.sentence])
        XCTAssertTrue(summary.sentence.hasPrefix("Subscribed to 2 feeds. 1 was subscribed already. Couldn't subscribe to Gone Show ("), summary.sentence)
        for title in ["The Tactile Atlas", "Harbour Notes"] {
            let feed = try XCTUnwrap(world.center.feeds.first { $0.title == title })
            XCTAssertEqual(world.library.feedFolderPath(forFolderID: feed.folderID), "\(world.folder.path)/\(title)")
        }
        XCTAssertNil(model.start(), "an ended import started again")
    }

    /// A feed the file lists that is in the library already, unsubscribed
    /// from (FR11, branch D), stays as the listener chose, unsubscribed, and
    /// the import names it by the library's title, saying Resubscribe checks
    /// it again, rather than calling it subscribed already (REV11, board
    /// #1814).
    func testAnImportNamesAFeedYouUnsubscribedFrom() async throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLUnsubscribed")
        world.server.serve("/old.xml", .feed(FeedXML.rss(title: "Old Friend", items: [Self.item])))
        let old = try await world.subscribe("/old.xml")
        world.center.unsubscribe(old.id)
        var heard: [String] = []
        let model = OPMLImportModel(
            fileName: "subscriptions.opml",
            subscriptions: [OPMLSubscription(title: "Old Friend, from my other reader", feedURL: world.server.url("/old.xml"), siteURL: nil)],
            center: world.center,
            parentPath: world.folder.path,
            announce: { heard.append($0) }
        )

        await model.start()?.value

        let summary = try XCTUnwrap(model.summary)
        XCTAssertEqual(summary.unsubscribed, ["Old Friend"])
        XCTAssertEqual(summary.alreadySubscribed, [])
        XCTAssertEqual(summary.subscribed, [])
        XCTAssertEqual(
            summary.sentence,
            "No feed was subscribed to. Old Friend is in your library, unsubscribed. "
                + "Choose Resubscribe on its row, or in its Feed Settings, to check it again."
        )
        XCTAssertEqual(heard, [summary.sentence])
        XCTAssertEqual(world.center.store.record(of: old.id)?.feed.isSubscribed, false, "the import resubscribed the feed")
        XCTAssertEqual(
            FeedWording.importFoundUnsubscribed(["Old Friend", "Night Trams"]),
            "Old Friend and Night Trams are in your library, unsubscribed. "
                + "Choose Resubscribe on a feed's row, or in its Feed Settings, to check it again."
        )
    }

    /// Stopped before it starts, an import subscribes to nothing and says
    /// it was stopped.
    func testStoppingAnImport() async throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLStop")
        world.server.serve("/atlas.xml", .feed(FeedXML.rss(title: "The Tactile Atlas", items: [Self.item])))
        let model = OPMLImportModel(
            fileName: "subscriptions.opml",
            subscriptions: [OPMLSubscription(title: "The Tactile Atlas", feedURL: world.server.url("/atlas.xml"), siteURL: nil)],
            center: world.center,
            parentPath: world.folder.path,
            announce: { _ in }
        )

        let work = model.start()
        model.stop()
        await work?.value

        XCTAssertEqual(model.summary?.stopped, true)
        XCTAssertEqual(model.summary?.subscribed, [])
        XCTAssertTrue(world.center.feeds.isEmpty)
        XCTAssertEqual(model.summary?.sentence, "No feed was subscribed to. The import was stopped before its end.")
    }

    /// Choosing a list opens the Import OPML sheet with its subscriptions;
    /// a file that is no list is said plainly instead.
    func testChoosingAListOpensTheSheetOrSaysWhy() async throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLChoose")
        let presenter = LibraryFeedsPresenter()
        var heard: [String] = []
        presenter.announce = { message, _ in heard.append(message) }
        let context = FeedCommandContext(center: world.center, library: world.library, window: nil)

        await presenter.readOPMLFile(try requireFile("feeds/opml-subscriptions.opml"), in: context, parentPath: world.folder.path).value

        XCTAssertEqual(presenter.opmlImport?.subscriptions.count, 3)
        XCTAssertEqual(presenter.opmlImport?.fileName, "opml-subscriptions.opml")
        XCTAssertEqual(presenter.opmlImport?.parentPath, world.folder.path)

        presenter.opmlImport = nil
        await presenter.readOPMLFile(try requireFile("feeds/anchor-episodic.xml"), in: context, parentPath: "").value
        XCTAssertNil(presenter.opmlImport)
        XCTAssertEqual(presenter.notice?.message, OPMLReadError.notOPML.message)
        // The alert speaks for itself (REV14 feeds 6).
        XCTAssertEqual(heard, [], "the alert's words were announced too")
    }

    // MARK: - Exporting

    /// Exporting writes every subscription to the file chosen and says how
    /// many went where; with none, it says there is nothing to export.
    func testExportingWritesEverySubscription() async throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLExport")
        let presenter = LibraryFeedsPresenter()
        var heard: [String] = []
        presenter.announce = { message, _ in heard.append(message) }
        let context = FeedCommandContext(center: world.center, library: world.library, window: nil)
        await world.start()

        presenter.chooseOPMLDestination(in: context)
        XCTAssertEqual(presenter.notice?.message, FeedWording.nothingToExport)
        XCTAssertEqual(heard, [], "the alert's words were announced too")

        world.server.serve("/atlas.xml", .feed(FeedXML.rss(title: "The Tactile Atlas", items: [Self.item])))
        world.server.serve("/harbour.xml", .feed(FeedXML.rss(title: "Harbour Notes", items: [Self.item])))
        _ = try await world.subscribe("/atlas.xml")
        _ = try await world.center.subscribe(to: world.server.url("/harbour.xml").absoluteString, into: .newFolder(inParentPath: world.folder.path))
        let file = try makeSandboxDirectory("FeedUIOPMLExportFolder").appendingPathComponent("Mine.opml")

        presenter.exportOPML(to: file, in: context)

        let read = try FeedOPML.subscriptions(in: Data(contentsOf: file))
        XCTAssertEqual(read.map(\.title), ["Harbour Notes", "The Tactile Atlas"])
        XCTAssertEqual(read.map(\.folders), [[world.folder.path], []])
        XCTAssertEqual(heard.last, "Exported 2 subscriptions to Mine.opml.")
    }

    /// An export leaves out a feed the listener unsubscribed from (FR11,
    /// branch D), which is no subscription, so another reader importing the
    /// file never subscribes to it again, and says how many it left out;
    /// with every feed unsubscribed from, it says there is nothing to export
    /// and why (REV11, board #1814).
    func testAnExportLeavesOutTheFeedsYouUnsubscribedFrom() async throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLExportUnsubscribed")
        let presenter = LibraryFeedsPresenter()
        var heard: [String] = []
        presenter.announce = { message, _ in heard.append(message) }
        let context = FeedCommandContext(center: world.center, library: world.library, window: nil)
        world.server.serve("/atlas.xml", .feed(FeedXML.rss(title: "The Tactile Atlas", items: [Self.item])))
        world.server.serve("/harbour.xml", .feed(FeedXML.rss(title: "Harbour Notes", items: [Self.item])))
        let atlas = try await world.subscribe("/atlas.xml")
        let outcome = try await world.center.subscribe(
            to: world.server.url("/harbour.xml").absoluteString,
            into: .newFolder(inParentPath: world.folder.path)
        )
        guard case .subscribed(let harbour) = outcome else { return XCTFail("\(outcome)") }
        world.center.unsubscribe(harbour.id)
        let file = try makeSandboxDirectory("FeedUIOPMLExportUnsubscribedFolder").appendingPathComponent("Mine.opml")

        presenter.exportOPML(to: file, in: context)

        let read = try FeedOPML.subscriptions(in: Data(contentsOf: file))
        XCTAssertEqual(read.map(\.title), ["The Tactile Atlas"])
        XCTAssertFalse(String(decoding: try Data(contentsOf: file), as: UTF8.self).contains(world.folder.path))
        XCTAssertEqual(heard.last, "Exported 1 subscription to Mine.opml. 1 feed you unsubscribed from was left out.")
        XCTAssertEqual(
            FeedWording.exported(count: 0, fileName: "Mine.opml", unsubscribedCount: 2),
            "Exported 0 subscriptions to Mine.opml. 2 feeds you unsubscribed from were left out."
        )

        world.center.unsubscribe(atlas.id)
        presenter.chooseOPMLDestination(in: context)
        XCTAssertEqual(presenter.notice?.message, "There are no subscriptions to export: every feed in your library is unsubscribed.")
        XCTAssertEqual(FeedWording.nothingSubscribedToExport, presenter.notice?.message)
        XCTAssertFalse(heard.contains(FeedWording.nothingSubscribedToExport), "the alert's words were announced too")
    }

    // MARK: - The Sheet as Drawn

    /// The Import OPML sheet draws the folder picker, labelled, offering the
    /// top level and the library's folders.
    func testTheImportSheetDrawsItsFolderPicker() throws {
        try skipUnlessMenusMayOpen()
        let world = try FeedTestWorld(self, label: "FeedUIOPMLDrawn")
        let model = OPMLImportModel(
            fileName: "subscriptions.opml",
            subscriptions: [OPMLSubscription(title: "Atlas", feedURL: world.server.url("/atlas.xml"), siteURL: nil)],
            center: world.center,
            parentPath: "",
            announce: { _ in }
        )
        let sheet = OPMLImportSheet(
            model: model,
            library: world.library.library,
            feedFolders: LibraryFeedFolders(center: world.center),
            onCreateFolder: { _, _ in .success(nil) },
            onClose: {}
        )

        withHostedView(sheet, size: NSSize(width: 520, height: 360), until: {
            !self.clientPopUps(in: $0).isEmpty
        }) { hosting in
            XCTAssertEqual(clientPopUps(in: hosting).first?.itemTitles, [LibraryFolderOption.rootLabel, world.folder.path])
            let controls = accessibleControls(in: hosting)
            XCTAssertFalse(controls.isEmpty, "VoiceOver found no control")
            XCTAssertNotNil(controls.first { $0.label == FeedWording.importFolderLabel }, "\(controls.map(\.label))")
        }
        XCTAssertEqual(
            FeedWording.importLists(fileName: "subscriptions.opml", count: 1),
            "subscriptions.opml lists 1 feed. Each gets its own folder, named after it."
        )
    }

    // MARK: - The Return Key

    /// With the new folder's fields shown and keyboard focus in the name
    /// field, Return presses the picker's Create and never Import: a folder
    /// that can't be made keeps the fields, and Return tries again; with no
    /// name typed, Return imports nothing; once the folder is made and the
    /// fields close, Return imports into it.
    func testReturnCreatesTheNewFolderWhileItsFieldsAreShownAndImportsOtherwise() throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLReturn")
        world.server.serve("/atlas.xml", .feed(FeedXML.rss(title: "The Tactile Atlas", items: [Self.item])))
        guard startTurningTheRunLoop(world) else { return }
        var heard: [String] = []
        let model = OPMLImportModel(
            fileName: "subscriptions.opml",
            subscriptions: [OPMLSubscription(title: "The Tactile Atlas", feedURL: world.server.url("/atlas.xml"), siteURL: nil)],
            center: world.center,
            parentPath: "",
            announce: { heard.append($0) }
        )
        let creates = CallLog<String>()
        // The world's own folder stands for the folder made, as in the Add
        // Feed test: in the pop-up from the start, so it can show as chosen
        // once "made", and the feed's folder really goes inside it. The
        // first try is refused, as a name in use is, and the second works.
        let folderName = world.folder.path
        let sheet = OPMLImportSheet(
            model: model,
            library: world.library.library,
            feedFolders: LibraryFeedFolders(center: world.center),
            onCreateFolder: { name, parent in
                creates.record(parent.isEmpty ? name : "\(parent)/\(name)")
                return creates.calls.count == 1
                    ? .failure("Could not create folder: refused once for the test")
                    : .success(nil)
            },
            onClose: {},
            makingFolder: true
        )

        try withHostedView(sheet, size: NSSize(width: 520, height: 480), until: { !self.newFolderNameFields(in: $0).isEmpty }) { hosting in
            try typeNewFolderName(folderName, in: hosting)
            guard pressReturnKey(in: hosting) else {
                throw XCTSkip("This macOS hands an offscreen window no key equivalents")
            }
            XCTAssertEqual(creates.calls, [folderName], "Return did not press Create")
            settleHostedView(hosting)
            XCTAssertFalse(model.isRunning || model.summary != nil, "Return pressed Import as well")

            // Refused, the fields stay with the name. With the name cleared,
            // Create is unavailable, and Return imports nothing.
            XCTAssertEqual(newFolderNameFields(in: hosting).count, 1, "the refused folder's fields closed")
            try typeNewFolderName("", in: hosting)
            XCTAssertFalse(pressReturnKey(in: hosting), "a button took Return with no name typed")
            settleHostedView(hosting)
            XCTAssertEqual(creates.calls.count, 1, "Return pressed Create with no name")
            XCTAssertFalse(model.isRunning || model.summary != nil, "Return pressed Import with the fields shown")

            // Typed again, the name makes the folder, which is the place
            // chosen, and the fields are gone, so Return imports into it.
            try typeNewFolderName(folderName, in: hosting)
            XCTAssertTrue(pressReturnKey(in: hosting))
            XCTAssertEqual(creates.calls, [folderName, folderName], "Return did not press Create again")
            XCTAssertTrue(waitUntil {
                hosting.layoutSubtreeIfNeeded()
                return self.newFolderNameFields(in: hosting).isEmpty
            }, "the made folder's fields stayed open")
            let popUp = clientPopUps(in: hosting).first
            XCTAssertTrue(waitUntil { popUp?.titleOfSelectedItem == folderName }, "the place chosen is \(popUp?.titleOfSelectedItem ?? "none")")
            settleHostedView(hosting)
            XCTAssertTrue(pressReturnKey(in: hosting))
            XCTAssertTrue(waitUntil(timeout: 10) { model.summary != nil }, "Return did not press Import once the fields closed")
            XCTAssertEqual(creates.calls.count, 2, "Return pressed Create once the fields closed")
        }
        let summary = try XCTUnwrap(model.summary)
        XCTAssertEqual(summary.subscribed, ["The Tactile Atlas"])
        XCTAssertEqual(heard, [summary.sentence])
        let feed = try XCTUnwrap(world.center.feeds.first { $0.title == "The Tactile Atlas" })
        XCTAssertEqual(world.library.feedFolderPath(forFolderID: feed.folderID), "\(folderName)/The Tactile Atlas")
    }

    /// Once the import has ended, Return and Escape press Done even with
    /// the new folder's fields shown. The picker is disabled then.
    func testReturnPressesDoneOnceTheImportHasEnded() throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLDone")
        world.server.serve("/atlas.xml", .feed(FeedXML.rss(title: "The Tactile Atlas", items: [Self.item])))
        guard startTurningTheRunLoop(world) else { return }
        let model = OPMLImportModel(
            fileName: "subscriptions.opml",
            subscriptions: [OPMLSubscription(title: "The Tactile Atlas", feedURL: world.server.url("/atlas.xml"), siteURL: nil)],
            center: world.center,
            parentPath: world.folder.path,
            announce: { _ in }
        )
        var closes = 0
        let sheet = OPMLImportSheet(
            model: model,
            library: world.library.library,
            feedFolders: LibraryFeedFolders(center: world.center),
            onCreateFolder: { _, _ in .success(nil) },
            onClose: { closes += 1 },
            makingFolder: true
        )

        try withHostedView(sheet, size: NSSize(width: 520, height: 480), until: { !self.newFolderNameFields(in: $0).isEmpty }) { hosting in
            try typeNewFolderName("Shows", in: hosting)

            // Import pressed as a click presses it, with the fields shown.
            model.start()
            XCTAssertTrue(waitUntil(timeout: 10) { model.summary != nil }, "the import did not end")
            settleHostedView(hosting)
            guard pressReturnKey(in: hosting) else {
                throw XCTSkip("This macOS hands an offscreen window no key equivalents")
            }
            XCTAssertEqual(closes, 1, "Return did not press Done")
            XCTAssertTrue(pressKeyEquivalent(.escape, in: hosting), "nothing took Escape at the summary")
            XCTAssertEqual(closes, 2, "Escape did not press Done exactly once")
        }
    }

    /// During an import Cancel New Folder is disabled. A single Escape
    /// stops the import and closes its sheet.
    func testEscapeStopsImportWithDisabledFolderFields() throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLRunningEscape")
        guard startTurningTheRunLoop(world) else { return }
        let model = OPMLImportModel(
            fileName: "subscriptions.opml",
            subscriptions: [OPMLSubscription(title: "Interviews", feedURL: world.server.url("/pending.xml"), siteURL: nil)],
            center: world.center,
            parentPath: world.folder.path,
            announce: { _ in }
        )
        var closes = 0
        let sheet = OPMLImportSheet(
            model: model,
            library: world.library.library,
            feedFolders: LibraryFeedFolders(center: world.center),
            onCreateFolder: { _, _ in .success(nil) },
            onClose: { closes += 1 },
            makingFolder: true
        )
        try withHostedView(sheet, size: NSSize(width: 520, height: 480), until: {
            !self.newFolderNameFields(in: $0).isEmpty
        }) { hosting in
            try pressEscapeDuringFeedWork(in: hosting, world: world, path: "/pending.xml", start: model.start)
            XCTAssertEqual(closes, 1)
        }
        XCTAssertTrue(waitUntil { model.hasEnded })
    }

    /// While the new folder's fields are shown, Escape closes them, says
    /// so, and keeps the place chosen, rather than closing the sheet; once
    /// they are closed, a second Escape presses Cancel. Until October 10,
    /// 2026 the first Escape pressed Cancel.
    func testEscapeClosesTheNewFolderFieldsBeforeTheSheet() throws {
        let world = try FeedTestWorld(self, label: "FeedUIOPMLEscape")
        guard startTurningTheRunLoop(world) else { return }
        let model = OPMLImportModel(
            fileName: "subscriptions.opml",
            subscriptions: [OPMLSubscription(title: "The Tactile Atlas", feedURL: world.server.url("/atlas.xml"), siteURL: nil)],
            center: world.center,
            parentPath: world.folder.path,
            announce: { _ in }
        )
        var closes = 0
        let sheet = OPMLImportSheet(
            model: model,
            library: world.library.library,
            feedFolders: LibraryFeedFolders(center: world.center),
            onCreateFolder: { _, _ in .success(nil) },
            onClose: { closes += 1 },
            makingFolder: true
        )

        try withHostedView(sheet, size: NSSize(width: 520, height: 480), until: { !self.newFolderNameFields(in: $0).isEmpty }) { hosting in
            try typeNewFolderName("Shows", in: hosting)
            let recorder = try recordingAnnouncements {
                guard pressKey(.escape, in: hosting) else {
                    throw XCTSkip("This macOS hands an offscreen window no key equivalents")
                }
                XCTAssertTrue(waitUntil {
                    hosting.layoutSubtreeIfNeeded()
                    return self.newFolderNameFields(in: hosting).isEmpty
                }, "Escape left the fields open")
            }
            XCTAssertEqual(closes, 0, "Escape pressed Cancel with the fields open")
            XCTAssertEqual(recorder.announcements.map(\.message), [
                LibraryFolderPicker.newFolderCancelledAnnouncement(pickerLabel: FeedWording.importFolderLabel, chosen: world.folder.path)
            ])

            settleHostedView(hosting)
            XCTAssertTrue(pressKey(.escape, in: hosting), "nothing took the second Escape")
            XCTAssertEqual(closes, 1, "the second Escape did not press Cancel")
        }
        XCTAssertFalse(model.isRunning, "an import started")
        XCTAssertNil(model.summary)
    }

    // MARK: - Helpers

    /// An episode every test feed lists.
    private static let item = FeedXML.Item(guid: "ep-1", title: "A map you can touch", enclosure: "https://atlas.example/1.mp3")
}
