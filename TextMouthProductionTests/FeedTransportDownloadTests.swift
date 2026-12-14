import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthFeeds

/// The download manager with a transport for its episodes' files (FR53, phase
/// F3), as the iPhone's app has one: a stand-in transport hands over files
/// the test prepared, so nothing here is a URL session's doing. The file is
/// imported into its item's package through the manager's one import path;
/// the transport hears which files are wanted as the queue changes; a
/// download that outlived the app's last run is asked for again; and the
/// downloads asked for are listed as they change, since the iPhone's app is
/// ended without a word. The stub server serves the feed alone: a request
/// for an episode's file there would mean the network's own session ran.
@MainActor
final class FeedTransportDownloadTests: XCTestCase {
    /// A stand-in transport: it notes what it is told, and hands over the
    /// file prepared for each item when the test lets it.
    private final class FakeTransport: FeedEpisodeTransport {
        /// The file each item's download returns, by the item's identity.
        var files: [FeedItem.ID: Data] = [:]
        /// The items whose downloads wait until the test releases them.
        var held: Set<FeedItem.ID> = []
        /// The tickets downloaded, in order.
        private(set) var downloads: [FeedTransferTicket] = []
        /// What was wanted, at each change.
        private(set) var kept: [[FeedTransferTicket]] = []
        /// The items the manager said it had finished with, in order.
        private(set) var settledKeys: [FeedTransferKey] = []
        /// What the manager gave to be told of earlier transfers.
        private(set) var adopt: (@MainActor ([FeedTransferName]) -> Void)?
        /// The downloads waiting to be released, by item.
        private var releases: [FeedItem.ID: CheckedContinuation<Void, Never>] = [:]

        func activate(adopting adopt: @escaping @MainActor ([FeedTransferName]) -> Void) {
            self.adopt = adopt
        }

        func download(
            _ ticket: FeedTransferTicket,
            resumingFrom resumeData: Data?,
            to destination: URL,
            progress: @escaping @Sendable (_ written: Int64, _ expected: Int64) -> Void
        ) async throws -> FeedDownloadedFile {
            downloads.append(ticket)
            if held.contains(ticket.name.itemID) {
                await withCheckedContinuation { releases[ticket.name.itemID] = $0 }
            }
            if Task.isCancelled {
                throw FeedTransferFailure(error: .cancelled, resumeData: nil)
            }
            guard let data = files[ticket.name.itemID] else {
                throw FeedTransferFailure(error: .notFound, resumeData: nil)
            }
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: destination)
            return FeedDownloadedFile(file: destination, mimeType: "audio/mp4", finalURL: ticket.url)
        }

        func keep(_ tickets: [FeedTransferTicket]) {
            if kept.last != tickets {
                kept.append(tickets)
            }
        }

        func settled(_ key: FeedTransferKey) {
            settledKeys.append(key)
        }

        /// The resume data files the manager said it was removing, each with
        /// whether it was still there to be read when the transport was told.
        private(set) var released: [(file: URL, wasThere: Bool)] = []

        func releasePartialFile(ofResumeDataAt file: URL) {
            released.append((file, FileManager.default.fileExists(atPath: file.path)))
        }

        /// Whether the download of `itemID` waits to be released.
        func isWaiting(_ itemID: FeedItem.ID) -> Bool {
            releases[itemID] != nil
        }

        /// Lets the held download of `itemID` go on.
        func release(_ itemID: FeedItem.ID) {
            held.remove(itemID)
            releases.removeValue(forKey: itemID)?.resume()
        }

        /// Lets every held download go on, as a test's end does.
        func releaseAll() {
            held = []
            for itemID in Array(releases.keys) {
                release(itemID)
            }
        }
    }

    /// A world's second engine, whose episodes come through `transport`,
    /// started, and the library's own for the test.
    private func makeEngine(_ world: FeedTestWorld, transport: FakeTransport) async -> FeedCenter {
        var environment = world.environment
        environment.transfers = transport
        let center = world.engine(self, on: environment)
        world.library.feedEngine = center
        // Registered after the engine's own teardown, so it runs first:
        // nothing is left waiting as the engine stops.
        addTeardownBlock { @MainActor in transport.releaseAll() }
        await center.start(library: world.library)?.value
        return center
    }

    /// Subscribes `center` to a feed of `count` episodes, "Episode 1"
    /// ("guid:ep-1") the newest, each a second of silence the transport
    /// holds ready; their files' addresses are served by nobody.
    private func subscribe(_ center: FeedCenter, in world: FeedTestWorld, episodes count: Int, transport: FakeTransport) async throws -> Feed {
        // Downloads by hand keep the newest-N rule (FR11) out of these tests.
        FeedSettings.itemsPreference.write(.everyListedDownloadsByHand, to: world.preferences)
        let audio = try FeedMediaFixtures.silentAAC()
        let items = (1...count).map { number in
            transport.files["guid:ep-\(number)"] = audio
            return FeedXML.Item(
                guid: "ep-\(number)",
                title: "Episode \(number)",
                published: world.day(Double(-number)),
                enclosure: world.server.url("/audio/\(number).m4a").absoluteString,
                enclosureType: "audio/mp4",
                enclosureLength: audio.count
            )
        }
        world.server.serve("/feed.xml", .feed(FeedXML.rss(items: items)))
        let outcome = try await center.subscribe(to: world.server.url("/feed.xml").absoluteString, folderID: world.bookFolder.id)
        guard case .subscribed(let feed) = outcome else {
            throw NSError(domain: "FeedTransportDownloadTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(outcome)"])
        }
        return feed
    }

    /// The names of the items `tickets` are for, in order.
    private func items(_ tickets: [FeedTransferTicket]?) -> [FeedItem.ID] {
        (tickets ?? []).map(\.name.itemID)
    }

    // MARK: - The Move Into the Package

    /// A file the transport brings is imported into its item's package, as a
    /// file of the network's own session is: the item reads downloaded, its
    /// book's file is inside its package in its feed's folder, the holding
    /// folder is empty again, and the transport hears the manager has
    /// finished with the file. The network's session downloaded nothing.
    func testAFileTheTransportBringsIsImportedIntoItsItemsPackage() async throws {
        let world = try FeedTestWorld(self, label: "FeedTransportImport")
        let transport = FakeTransport()
        let center = await makeEngine(world, transport: transport)
        let feed = try await subscribe(center, in: world, episodes: 1, transport: transport)

        center.download("guid:ep-1", of: feed.id)
        let book = try await downloadedBook(world, center: center, feed: feed, item: "guid:ep-1")

        XCTAssertEqual(center.store.record(of: feed.id)?.item("guid:ep-1")?.state, .downloaded(bookID: book.id))
        XCTAssertTrue(book.tmbDirectory.path.hasPrefix(FeedPaths.itemsFolder(of: feed.id, in: TextMouthPaths.root).path + "/"))
        XCTAssertTrue(book.bookFileURL.path.hasPrefix(book.tmbDirectory.path + "/"), "the file is not in its item's package")
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), transport.files["guid:ep-1"])
        XCTAssertEqual(book.bookFileURL.pathExtension, "m4a")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: world.downloadsFolder.path), [])

        let key = FeedTransferKey(feedID: feed.id, itemID: "guid:ep-1")
        XCTAssertEqual(transport.downloads.map(\.name), [FeedTransferName(feedID: feed.id, itemID: "guid:ep-1", origin: .listener)])
        XCTAssertEqual(transport.downloads.first?.url, world.server.url("/audio/1.m4a"))
        await waitFor("the transport hears the file is imported") { transport.settledKeys == [key] }
        XCTAssertEqual(world.server.requests(to: "/audio/1.m4a"), [], "the network's own session downloaded the file too")
    }

    /// A failure of the transport's is the item's failure, in the sentence a
    /// download of the network's own session has for it.
    func testATransportsFailureIsTheItemsFailure() async throws {
        let world = try FeedTestWorld(self, label: "FeedTransportFailure")
        let transport = FakeTransport()
        let center = await makeEngine(world, transport: transport)
        let feed = try await subscribe(center, in: world, episodes: 1, transport: transport)
        transport.files = [:]

        center.download("guid:ep-1", of: feed.id)
        await waitFor("the download fails") { center.store.record(of: feed.id)?.item("guid:ep-1")?.state.failureReason != nil }

        XCTAssertEqual(
            center.store.record(of: feed.id)?.item("guid:ep-1")?.state,
            .failed("The server says the file is gone.")
        )
        XCTAssertEqual(transport.settledKeys, [FeedTransferKey(feedID: feed.id, itemID: "guid:ep-1")])
    }

    // MARK: - What Is Wanted

    /// The transport hears which episodes' files are wanted, in the order
    /// their downloads run, at every change: asked for, cancelled while
    /// waiting, and finished.
    func testTheTransportHearsWhichFilesAreWantedAsTheQueueChanges() async throws {
        let world = try FeedTestWorld(self, label: "FeedTransportWanted")
        let transport = FakeTransport()
        let center = await makeEngine(world, transport: transport)
        let feed = try await subscribe(center, in: world, episodes: 3, transport: transport)
        transport.held = ["guid:ep-1"]

        center.download("guid:ep-1", of: feed.id)
        center.download("guid:ep-2", of: feed.id)
        center.download("guid:ep-3", of: feed.id)
        await waitFor("the first download waits on its file") { transport.isWaiting("guid:ep-1") }
        XCTAssertEqual(items(transport.kept.last), ["guid:ep-1", "guid:ep-2", "guid:ep-3"])
        XCTAssertEqual(transport.kept.last?.first?.name.origin, .listener)

        XCTAssertEqual(center.cancelDownload("guid:ep-2", of: feed.id), .stopped)
        XCTAssertEqual(items(transport.kept.last), ["guid:ep-1", "guid:ep-3"], "a cancelled download's file is still wanted")

        transport.release("guid:ep-1")
        _ = try await downloadedBook(world, center: center, feed: feed, item: "guid:ep-3")
        await waitFor("nothing is wanted once every download has ended") { transport.kept.last == [] }
        XCTAssertEqual(transport.downloads.map(\.name.itemID), ["guid:ep-1", "guid:ep-3"], "the manager no longer downloads one at a time, in order")
    }

    /// A file too large for the room left on the library's disk, after the
    /// files ahead of it, is not wanted early: it waits for its own turn,
    /// where the manager measures it as it always has.
    func testAFileThatWouldNotFitIsNotWantedEarly() async throws {
        let world = try FeedTestWorld(self, label: "FeedTransportRoom")
        let transport = FakeTransport()
        let center = await makeEngine(world, transport: transport)
        let feed = try await subscribe(center, in: world, episodes: 3, transport: transport)
        let size = Int64(try XCTUnwrap(transport.files["guid:ep-1"]).count)
        // Room, beyond what TextMouth keeps free, for two files and no third.
        world.freeSpace.value = ArchiveLimits.standard.freeSpaceReserve + size * 2 + 1
        transport.held = ["guid:ep-1"]

        center.download("guid:ep-1", of: feed.id)
        center.download("guid:ep-2", of: feed.id)
        center.download("guid:ep-3", of: feed.id)
        await waitFor("the first download waits on its file") { transport.isWaiting("guid:ep-1") }

        XCTAssertEqual(items(transport.kept.last), ["guid:ep-1", "guid:ep-2"])
    }

    // MARK: - After a Launch

    /// An engine that works on its own, as the app's does, asks the
    /// transport for the transfers that outlived the app's last run as it
    /// starts, and asks again for each the transport tells of; one whose
    /// item is gone is asked for by nobody.
    func testTheEnginesStartAsksForEarlierTransfersAgain() async throws {
        let world = try FeedTestWorld(self, label: "FeedTransportAdopt", worksOnItsOwn: true)
        FeedSettings.refreshAtLaunchPreference.write(false, to: world.preferences)
        let transport = FakeTransport()
        let center = await makeEngine(world, transport: transport)
        let feed = try await subscribe(center, in: world, episodes: 1, transport: transport)
        let adopt = try XCTUnwrap(transport.adopt, "the engine's start did not ask the transport for earlier transfers")

        adopt([
            FeedTransferName(feedID: feed.id, itemID: "guid:ep-1", origin: .listener),
            FeedTransferName(feedID: feed.id, itemID: "guid:gone", origin: .listener),
        ])
        let book = try await downloadedBook(world, center: center, feed: feed, item: "guid:ep-1")

        XCTAssertEqual(transport.downloads.map(\.name.itemID), ["guid:ep-1"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.bookFileURL.path))
    }

    /// A transfer asked for again is whoever's it first was: the newest-N
    /// rule's stays the rule's, so the rule may remove it again by itself.
    /// (This world does not work on its own, so no pass of the rule runs.)
    func testATransferAskedForAgainKeepsWhoAsked() async throws {
        let world = try FeedTestWorld(self, label: "FeedTransportAdoptOrigin")
        let transport = FakeTransport()
        let center = await makeEngine(world, transport: transport)
        let feed = try await subscribe(center, in: world, episodes: 1, transport: transport)
        XCTAssertNil(transport.adopt, "an engine that does not work on its own asked for earlier transfers")

        center.downloads.adoptTransfers()
        try XCTUnwrap(transport.adopt)([FeedTransferName(feedID: feed.id, itemID: "guid:ep-1", origin: .window)])
        _ = try await downloadedBook(world, center: center, feed: feed, item: "guid:ep-1")

        XCTAssertEqual(center.store.record(of: feed.id)?.item("guid:ep-1")?.downloadOrigin, .window)
        XCTAssertEqual(transport.downloads.map(\.name.origin), [.window])
    }

    // MARK: - Cancel and the Partial Files

    /// Cancel, and Cancel for every download, remove an item's resume data
    /// for good (FR14), and the transport hears of each file first, while it
    /// can still read it, so its session may remove the partial file the
    /// resume data names, which that session keeps where the app does not.
    func testRemovedResumeDataIsHandedToTheTransportFirst() async throws {
        let world = try FeedTestWorld(self, label: "FeedTransportRelease")
        let transport = FakeTransport()
        let center = await makeEngine(world, transport: transport)
        let feed = try await subscribe(center, in: world, episodes: 2, transport: transport)
        let first = center.downloads.resumeDataFile(for: "guid:ep-1", of: feed.id)
        let second = center.downloads.resumeDataFile(for: "guid:ep-2", of: feed.id)
        try FileManager.default.createDirectory(at: world.resumeFolder, withIntermediateDirectories: true)
        for file in [first, second] {
            try Data("where it stopped".utf8).write(to: file)
        }

        XCTAssertEqual(center.cancelDownload("guid:ep-1", of: feed.id), .stopped)
        XCTAssertEqual(transport.released.map(\.file), [first])
        XCTAssertEqual(transport.released.map(\.wasThere), [true], "the transport was told once the resume data was gone")
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))

        center.cancelEveryDownload()
        XCTAssertEqual(transport.released.map(\.file), [first, second])
        XCTAssertEqual(transport.released.map(\.wasThere), [true, true])
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.path))
    }

    // MARK: - The List of Downloads Asked For

    /// With a transport, the downloads asked for are listed as they change,
    /// in the file a quit writes on the Mac, and the list goes once nothing
    /// is asked for: the next launch then asks for each again.
    func testTheDownloadsAskedForAreListedAsTheyChange() async throws {
        let world = try FeedTestWorld(self, label: "FeedTransportList")
        let transport = FakeTransport()
        let center = await makeEngine(world, transport: transport)
        let feed = try await subscribe(center, in: world, episodes: 2, transport: transport)
        let list = center.downloads.savedAtQuitFile
        transport.held = ["guid:ep-1"]

        center.download("guid:ep-1", of: feed.id)
        center.download("guid:ep-2", of: feed.id)
        await waitFor("the first download waits on its file") { transport.isWaiting("guid:ep-1") }

        let listed = try JSONDecoder().decode([FeedDownloadManager.SavedDownload].self, from: Data(contentsOf: list))
        XCTAssertEqual(listed.map(\.itemID), ["guid:ep-1", "guid:ep-2"])
        XCTAssertEqual(listed.map(\.origin), [.listener, .listener])

        transport.release("guid:ep-1")
        _ = try await downloadedBook(world, center: center, feed: feed, item: "guid:ep-2")
        await waitFor("the list goes once nothing is asked for") { !FileManager.default.fileExists(atPath: list.path) }
    }

    /// Without a transport, as on the Mac, nothing is listed while TextMouth
    /// runs: the list is a quit's alone.
    func testWithoutATransportNothingIsListedWhileTextMouthRuns() async throws {
        let world = try FeedTestWorld(self, label: "FeedTransportNoList")
        var slow = FeedMediaFixtures.file(try FeedMediaFixtures.silentAAC(), mimeType: "audio/mp4")
        let gate = WorkGate()
        gate.arm()
        addTeardownBlock { gate.release() }
        slow.answerGate = gate
        world.server.serve("/audio/1.m4a", slow)
        let item = FeedXML.Item(guid: "ep-1", title: "Episode One", published: world.day(-1),
                                enclosure: world.server.url("/audio/1.m4a").absoluteString, enclosureType: "audio/mp4")
        world.server.serve("/feed.xml", .feed(FeedXML.rss(items: [item])))
        let feed = try await world.subscribe("/feed.xml")

        world.center.download("guid:ep-1", of: feed.id)
        await waitFor("the file's request reaches the server") { gate.wasReached }

        XCTAssertNil(world.center.environment.transfers)
        XCTAssertFalse(FileManager.default.fileExists(atPath: world.center.downloads.savedAtQuitFile.path))
        gate.release()
        _ = try await downloadedBook(world, feed: feed, item: "guid:ep-1")
    }
}
