import Combine
import UniformTypeIdentifiers
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthFeeds
@testable import TextMouthParsers

/// Downloading feed items (FR03), against a stub server: an episode becomes
/// an audiobook in its feed's folder through the import pipeline, a video
/// episode too, and an article an HTML book; progress is published as the
/// bytes arrive; a download that stops partway goes on from where it
/// stopped; failures keep their reason; downloads run one at a time;
/// opening an item downloads it first; and quitting keeps each download's
/// place for the next launch. No episode is ever played.
@MainActor
final class FeedDownloadTests: XCTestCase {

    // MARK: - Episodes

    /// An episode downloads into the feed's folder as an audiobook, named
    /// after the item and its show, its record linking it to the item, and
    /// the item linking to it.
    func testAnEpisodeBecomesAnAudiobookInTheFeedsFolder() async throws {
        let world = try FeedTestWorld(self, label: "FeedEpisode")
        let audio = try FeedMediaFixtures.silentAAC()
        world.server.serve("/audio/1.m4a", FeedMediaFixtures.file(audio, mimeType: "audio/mp4"))
        let feed = try await subscribe(world, enclosure: "/audio/1.m4a", type: "audio/x-m4a")
        var events: [FeedEvent] = []
        let subscription = world.center.events.sink { events.append($0) }
        defer { subscription.cancel() }
        // Other tests download an "Episode One" too, so the lines are
        // counted before and after.
        let finished = "FEED_DOWNLOAD_FINISHED: \(feed.episodeTag("guid:ep-1"))"
        let finishedBefore = debugLogLines(containing: finished).count

        world.center.download("guid:ep-1", of: feed.id)
        let book = try await downloadedBook(world, feed: feed, item: "guid:ep-1")

        XCTAssertEqual(book.title, "Episode One")
        XCTAssertEqual(book.author, "The Tactile Atlas")
        XCTAssertEqual(book.audioAlbum, "The Tactile Atlas")
        XCTAssertEqual(book.format, .audio)
        // A feed item's: in its feed's own folder, outside the Library
        // folder, its row naming its feed and item and no folder (FR11).
        XCTAssertEqual(book.folderPath, "")
        XCTAssertEqual(book.feedLink, FeedBookLink(feedID: feed.id, itemID: "guid:ep-1"))
        XCTAssertEqual(book.bookFileURL.pathExtension, "m4a")
        XCTAssertEqual(book.dateAdded, world.clock.value)
        XCTAssertGreaterThan(book.audioDuration ?? 0, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.tmbDirectory.path))
        XCTAssertTrue(book.tmbDirectory.path.hasPrefix(FeedPaths.itemsFolder(of: feed.id, in: TextMouthPaths.root).path + "/"))
        XCTAssertTrue(book.bookFileURL.path.hasPrefix(book.tmbDirectory.path + "/"))
        let record = try BookInfo.load(from: book.tmbDirectory)
        XCTAssertEqual(record.metadata.feedLink, FeedBookLink(feedID: feed.id, itemID: "guid:ep-1"))
        // Saved to the feed's index, never to library.json.
        LibraryPersistenceService.flushPendingSave()
        let index = try FeedIndexFiles.decoded(Data(contentsOf: FeedPaths.indexFile(of: feed.id, in: TextMouthPaths.root)))
        XCTAssertEqual(index.books.map(\.id), [book.id])
        let libraryJSON = try String(contentsOf: TextMouthPaths.libraryIndexFile, encoding: .utf8)
        XCTAssertFalse(libraryJSON.contains(book.id.uuidString), "library.json holds the download")
        XCTAssertEqual(world.center.store.record(of: feed.id)?.item("guid:ep-1")?.state, .downloaded(bookID: book.id))
        XCTAssertEqual(events, [
            .downloadStarted(feedID: feed.id, itemID: "guid:ep-1"),
            .downloadFinished(feedID: feed.id, itemID: "guid:ep-1", bookID: book.id),
        ])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: world.downloadsFolder.path), [])
        XCTAssertEqual(debugLogLines(containing: finished).count, finishedBefore + 1)
    }

    /// An episode with a stretch that can't be decoded is added, and VoiceOver
    /// hears so once, in an import's words, without an alert (B186). The
    /// episode is FLAC in Matroska under an MP3's name, 900 of its packets
    /// damaged, which TextMouth's own decoder converts.
    func testAnEpisodeDecodedInPartIsToldOfOnceWithoutAnAlert() async throws {
        let world = try FeedTestWorld(self, label: "FeedDamagedEpisode")
        let damaged = try Data(contentsOf: copyOfFormatSample("ffmpeg-edge/flac-900-bad-packets.mka"))
        world.server.serve("/audio/1.mp3", FeedMediaFixtures.file(damaged, mimeType: "audio/mpeg"))
        let feed = try await subscribe(world, enclosure: "/audio/1.mp3", type: "audio/mpeg")
        let mark = VoiceOverAnnouncer.recordedAnnouncements.count
        let words = "Part of “Episode One.mp3” could not be decoded and is kept as silence."

        world.center.download("guid:ep-1", of: feed.id)
        _ = try await downloadedBook(world, feed: feed, item: "guid:ep-1")

        /// What VoiceOver heard of the damage.
        func heard() -> [String] {
            VoiceOverAnnouncer.recordedAnnouncements.dropFirst(mark).map(\.message).filter { $0.contains("decoded") }
        }
        await waitFor("the damage to be told of") { !heard().isEmpty }
        XCTAssertEqual(heard(), [words])
        XCTAssertFalse(world.library.showError)
    }

    /// What is told of a download names its book when the words don't, and
    /// says nothing of an original, which a download leaves none of. A whole
    /// one is not told of (B186).
    func testWhatADownloadLacksIsWordedWithItsTitle() {
        let book = Book(title: "Tide Tables", format: .html, filePath: "/Tide Tables.html", md5Hash: "", folderPath: "")
        var imported = ImportedBook(book: book)
        XCTAssertNil(imported.missingFromDownload)

        imported.report.missingPictureCount = 3
        XCTAssertEqual(imported.missingFromDownload, SentenceWording.labelled("Tide Tables", imported.report.message))

        imported.report = ExtractionReport()
        imported.notice = "Part of “Tide Tables.mp3” could not be decoded and is kept as silence."
        XCTAssertEqual(imported.missingFromDownload, imported.notice)
    }

    /// A video episode downloads as an audiobook whose sound plays, and its
    /// package imports again, as a library rebuilt or a package added does:
    /// its video file is an audiobook's content, as Open Book reads it.
    func testAVideoEpisodeBecomesAnAudiobookWhosePackageImportsAgain() async throws {
        let world = try FeedTestWorld(self, label: "FeedVideo")
        let video = try await FeedMediaFixtures.silentVideo()
        world.server.serve("/video/tour.mp4", FeedMediaFixtures.file(video, mimeType: "video/mp4"))
        let feed = try await subscribe(world, enclosure: "/video/tour.mp4", type: "video/mp4")

        world.center.download("guid:ep-1", of: feed.id)
        let book = try await downloadedBook(world, feed: feed, item: "guid:ep-1")

        XCTAssertEqual(book.format, .audio)
        XCTAssertEqual(book.bookFileURL.pathExtension, "mp4")
        XCTAssertGreaterThan(book.audioDuration ?? 0, 0)
        XCTAssertEqual(BookFormat.detect(from: book.bookFileURL), .audio)
        let inspection = try FileImportService.inspectTMBPackage(at: book.tmbDirectory)
        XCTAssertEqual(inspection.info.metadata.feedLink, FeedBookLink(feedID: feed.id, itemID: "guid:ep-1"))

        // A copy of the package, taken elsewhere, imports as a book of its own.
        let elsewhere = try makeSandboxDirectory("FeedVideoPackage").appendingPathComponent(book.tmbDirectoryName)
        try FileManager.default.copyItem(at: book.tmbDirectory, to: elsewhere)
        try FileManager.default.removeItem(at: book.tmbDirectory)
        let imported = try FileImportService.importTMBPackageWithReport(from: elsewhere).book
        addTeardownBlock { try? FileManager.default.removeItem(at: imported.tmbDirectory) }

        XCTAssertEqual(imported.id, book.id)
        XCTAssertEqual(imported.format, .audio)
        XCTAssertEqual(imported.bookFileURL.pathExtension, "mp4")
        XCTAssertEqual(try Data(contentsOf: imported.bookFileURL), video)
    }

    /// Open Book takes a video file, MPEG-4, M4V, or QuickTime, and imports
    /// it as an audiobook whose sound plays; feeds still tell a video
    /// enclosure from an audio one by its extension alone.
    func testAVideoFileOpensAsAnAudiobook() async throws {
        let world = try FeedTestWorld(self, label: "FeedVideoOpen")
        let video = try await FeedMediaFixtures.silentVideo()
        let source = try makeSandboxDirectory("FeedVideoSource").appendingPathComponent("Harbour Tour.mp4")
        try video.write(to: source)

        let book = try FileImportService.importFileWithReport(from: source, toFolder: world.folder.path).book

        XCTAssertEqual(book.format, .audio)
        XCTAssertEqual(book.bookFileURL.pathExtension, "mp4")
        XCTAssertEqual(book.folderPath, world.folder.path)
        XCTAssertGreaterThan(book.audioDuration ?? 0, 0)
        for name in ["Tour.mp4", "Tour.M4V", "Tour.mov"] {
            XCTAssertEqual(BookFormat.detect(from: URL(fileURLWithPath: "/Videos/\(name)")), .audio, name)
        }
        let types = FileImportService.supportedTypes
        XCTAssertTrue(types.contains(.mpeg4Movie))
        XCTAssertTrue(types.contains(.quickTimeMovie))
        XCTAssertTrue(types.contains { $0.identifier == "com.apple.m4v-video" })
        let address = try XCTUnwrap(URL(string: "https://atlas.example/video/tour.mp4"))
        XCTAssertEqual(FeedMediaKind.of(mimeType: nil, url: address), .video)
        XCTAssertEqual(FeedMediaKind.of(mimeType: "audio/mp4", url: address), .audio)
        XCTAssertFalse(FeedMediaKind.audioExtensions.contains("mp4"))
    }

    /// A download's bytes reach the downloads' progress alone, never its
    /// item (FR10): the item says it downloads from the moment it is asked
    /// for until its book is in, so its record changes at those two moments
    /// only, however many reports its bytes make, and the progress, which
    /// counts them, publishes only as the download begins, as its book is
    /// being added, and as it ends.
    func testABytesProgressReachesTheProgressAloneAndNeverItsItem() async throws {
        let world = try FeedTestWorld(self, label: "FeedProgress")
        let audio = try FeedMediaFixtures.silentAAC(duration: 2)
        var file = FeedMediaFixtures.file(audio, mimeType: "audio/mp4")
        file.chunkSize = max(1, audio.count / 20 + 1)
        world.server.serve("/audio/1.m4a", file)
        let feed = try await subscribe(world, enclosure: "/audio/1.m4a", type: "audio/mp4")
        let progress = world.center.downloads.progress
        var states: [FeedItemState] = []
        var progressPublishes = 0
        var bytesAtCommit: Int64?
        let watchers = [
            world.center.store.$records.sink { records in
                guard let state = records[feed.id]?.item("guid:ep-1")?.state, states.last != state else { return }
                states.append(state)
            },
            progress.objectWillChange.sink { progressPublishes += 1 },
        ]
        defer { watchers.forEach { $0.cancel() } }
        world.center.downloads.beforeCommit = { _ in bytesAtCommit = progress.state.download?.transfer?.completedBytes }

        world.center.download("guid:ep-1", of: feed.id)
        let book = try await downloadedBook(world, feed: feed, item: "guid:ep-1")

        XCTAssertEqual(states, [.notDownloaded, .downloading, .downloaded(bookID: book.id)], "the item's state followed the bytes")
        XCTAssertEqual(bytesAtCommit, Int64(audio.count), "the bytes never reached the downloads' progress")
        XCTAssertEqual(progressPublishes, 3, "the downloads' progress published as the bytes arrived")
    }

    /// A download that stops partway keeps its resume data in this Mac's
    /// folder and fails with its reason; the next download goes on from where
    /// it stopped, asking only for the rest, and the resume data goes. The
    /// stub drops the connection only once the first half is written, as a
    /// real connection's bytes arrive before it drops.
    func testADownloadThatStopsPartwayGoesOnFromWhereItStopped() async throws {
        let world = try FeedTestWorld(self, label: "FeedResume")
        let audio = try FeedMediaFixtures.silentAAC(duration: 2)
        let dropsTheConnection = WorkGate()
        dropsTheConnection.arm()
        // Never leave the stub's thread waiting at the gate, whatever fails below.
        addTeardownBlock { dropsTheConnection.release() }
        var broken = FeedMediaFixtures.file(audio, mimeType: "audio/mp4")
        broken.chunkSize = audio.count / 2
        broken.failAfterBytes = audio.count / 2
        broken.failureGate = dropsTheConnection
        world.server.serve("/audio/1.m4a", broken, FeedMediaFixtures.file(audio, mimeType: "audio/mp4"))
        let feed = try await subscribe(world, enclosure: "/audio/1.m4a", type: "audio/mp4")
        let resumeFile = world.center.downloads.resumeDataFile(for: "guid:ep-1", of: feed.id)

        world.center.download("guid:ep-1", of: feed.id)
        // The bytes the session reports written are in its file, so the
        // resume data the failure leaves holds them.
        await waitFor("the first half was written") {
            (world.center.downloads.progress.state.download?.transfer?.completedBytes ?? 0) >= Int64(audio.count / 2)
        }
        dropsTheConnection.release()
        await waitFor("the download fails") {
            world.center.store.record(of: feed.id)?.item("guid:ep-1")?.state.failureReason != nil
        }
        XCTAssertEqual(
            world.center.store.record(of: feed.id)?.item("guid:ep-1")?.state.failureReason?.hasPrefix("\(world.server.host) couldn't be reached"),
            true
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: resumeFile.path), "no resume data was kept")
        XCTAssertTrue(resumeFile.path.hasPrefix(world.resumeFolder.path))

        world.center.download("guid:ep-1", of: feed.id)
        let book = try await downloadedBook(world, feed: feed, item: "guid:ep-1")

        let resumed = try XCTUnwrap(world.server.requests(to: "/audio/1.m4a").last)
        XCTAssertEqual(resumed.value(forHTTPHeaderField: "Range"), "bytes=\(audio.count / 2)-")
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), audio, "the resumed file differs from the original")
        XCTAssertFalse(FileManager.default.fileExists(atPath: resumeFile.path), "the resume data stayed")
    }

    /// A download that fails keeps its reason, in the record too, and can be
    /// tried again.
    func testAFailedDownloadKeepsItsReasonAndCanBeTriedAgain() async throws {
        let world = try FeedTestWorld(self, label: "FeedFailedDownload")
        world.server.serve(
            "/audio/1.m4a",
            StubResponse(status: 404),
            FeedMediaFixtures.file(try FeedMediaFixtures.silentAAC(), mimeType: "audio/mp4")
        )
        let feed = try await subscribe(world, enclosure: "/audio/1.m4a", type: "audio/mp4")

        world.center.download("guid:ep-1", of: feed.id)
        await waitFor("the download fails") {
            world.center.store.record(of: feed.id)?.item("guid:ep-1")?.state.failureReason != nil
        }
        let failed = world.center.store.record(of: feed.id)?.item("guid:ep-1")?.state
        XCTAssertEqual(failed, .failed("The server says the file is gone."))
        XCTAssertEqual(failed?.visibleNote, "Download Failed")
        await world.center.store.flush()
        let saved = try FeedRecordCoding.decoder().decode(
            FeedRecord.self,
            from: Data(contentsOf: FeedPaths.recordFile(of: feed.id, in: world.recordsFolder))
        )
        XCTAssertEqual(saved.item("guid:ep-1")?.state, failed)

        world.center.download("guid:ep-1", of: feed.id)
        _ = try await downloadedBook(world, feed: feed, item: "guid:ep-1")
    }

    /// Without room on the library's disk for the episode and the space
    /// TextMouth keeps free, the download fails before anything is fetched;
    /// a file of a kind TextMouth does not play, such as Windows Media
    /// Audio, fails before it is fetched too. (Until October 13, 2026 Ogg
    /// audio was this test's example; TextMouth plays it now.)
    func testDownloadsThatCannotBeKeptFailBeforeTheyStart() async throws {
        let world = try FeedTestWorld(self, label: "FeedNoRoom")
        world.freeSpace.value = 1_500_000_000
        let items = [
            FeedXML.Item(guid: "big", title: "Big", published: world.day(-1),
                         enclosure: world.server.url("/audio/big.mp3").absoluteString, enclosureLength: 600_000_000),
            FeedXML.Item(guid: "wma", title: "WMA", published: world.day(-2),
                         enclosure: world.server.url("/audio/talk.wma").absoluteString, enclosureType: "audio/x-ms-wma"),
        ]
        world.server.serve("/feed.xml", .feed(FeedXML.rss(items: items)))
        let feed = try await world.subscribe("/feed.xml")

        world.center.download("guid:big", of: feed.id)
        world.center.download("guid:wma", of: feed.id)
        await waitFor("both downloads fail") {
            world.center.listedItems(of: feed.id).allSatisfy { $0.state.failureReason != nil }
        }

        let items2 = world.center.store.record(of: feed.id)
        XCTAssertEqual(items2?.item("guid:big")?.state.failureReason, "There isn't room on this Mac for this episode (600 MB).")
        XCTAssertEqual(items2?.item("guid:wma")?.state.failureReason, "TextMouth can't play this kind of file (audio/x-ms-wma).")
        XCTAssertEqual(world.server.requests(to: "/audio/big.mp3"), [])
        XCTAssertEqual(world.server.requests(to: "/audio/talk.wma"), [])
    }

    /// An Ogg episode is kept under an Ogg extension, whether its type or
    /// its address names it, so AVFoundation reads it as Ogg; a type that
    /// may hold Ogg video names none.
    func testAnOggEpisodeIsKeptUnderItsOwnExtension() throws {
        func kept(_ address: String, type: String?, served: String? = nil) throws -> String? {
            let enclosure = FeedEnclosure(url: try XCTUnwrap(URL(string: address)), mimeType: type, length: nil)
            return FeedEpisodeImporter.fileExtension(responseMIMEType: served, enclosure: enclosure)
        }
        XCTAssertEqual(try kept("https://radio.example/play?id=7", type: "audio/ogg"), "ogg")
        XCTAssertEqual(try kept("https://radio.example/play?id=7", type: "audio/ogg; codecs=opus"), "ogg")
        XCTAssertEqual(try kept("https://radio.example/play?id=7", type: nil, served: "audio/opus"), "opus")
        XCTAssertEqual(try kept("https://radio.example/elegy.oga", type: nil), "oga")
        XCTAssertNil(try kept("https://radio.example/play?id=7", type: "application/ogg"))
    }

    // MARK: - Articles

    /// One credit per writer reaches the book and its saved record.
    /// The article itself still carries the full original byline.
    func testArticleDownloadKeepsEachAuthorAndItsFullByline() async throws {
        let world = try FeedTestWorld(self, label: "FeedArticleCredits")
        let document = """
        <rss version="2.0" xmlns:dc="http://purl.org/dc/elements/1.1/">
        <channel><title>Bus Archive</title><item><guid isPermaLink="false">post-1</guid>
        <title>Tickets</title><description>A paper ticket from 1932.</description>
        <dc:creator>Unknown</dc:creator><dc:creator>Reddy, V.</dc:creator><dc:creator>L. Abbas</dc:creator>
        <dc:creator>F. Mendes</dc:creator></item></channel></rss>
        """
        world.server.serve("/feed.xml", .feed(document))
        let feed = try await world.subscribe("/feed.xml")
        world.center.download("guid:post-1", of: feed.id)
        let book = try await downloadedBook(world, feed: feed, item: "guid:post-1")
        XCTAssertEqual(book.author, "Reddy, V.")
        XCTAssertEqual(book.authorNames, ["Reddy, V.", "L. Abbas", "F. Mendes"])
        let saved = try BookInfo.load(from: book.tmbDirectory)
        XCTAssertEqual(saved.metadata.author, book.author)
        XCTAssertEqual(saved.metadata.details?.authors, book.authorNames)
        let html = try String(contentsOf: book.bookFileURL, encoding: .utf8)
        XCTAssertTrue(html.contains("Reddy, V., L. Abbas, F. Mendes"))
    }

    /// An article whose feed gives its whole text becomes an HTML book: its
    /// title as a heading, the show and date, the text, and its link.
    func testAnArticleBecomesAnHTMLBook() async throws {
        let world = try FeedTestWorld(self, label: "FeedArticle")
        let paragraphs = (1...30).map { "<p>Paragraph \($0) of the release notes says what changed and why it matters.</p>" }
        let items = [FeedXML.Item(guid: "post-1", title: "Corkboard 7.1.2 Released", published: world.day(-1),
                                  description: paragraphs.joined(), link: "https://news.example/corkboard-7-1-2")]
        world.server.serve("/feed.xml", .feed(FeedXML.rss(title: "Corkboard News", items: items)))
        let feed = try await world.subscribe("/feed.xml")

        world.center.download("guid:post-1", of: feed.id)
        let book = try await downloadedBook(world, feed: feed, item: "guid:post-1")

        XCTAssertEqual(book.format, .html)
        XCTAssertEqual(book.title, "Corkboard 7.1.2 Released")
        let html = try String(contentsOf: book.bookFileURL, encoding: .utf8)
        XCTAssertTrue(html.contains("<h1>Corkboard 7.1.2 Released</h1>"))
        XCTAssertTrue(html.contains("Paragraph 30 of the release notes"))
        XCTAssertTrue(html.contains("<a href=\"https://news.example/corkboard-7-1-2\">news.example</a>"))
        let markdown = try String(contentsOf: TextMouthPaths.contentMarkdownPath(in: book.tmbDirectory), encoding: .utf8)
        XCTAssertTrue(markdown.contains("Paragraph 1 of the release notes"))
        XCTAssertEqual(world.server.requests.filter { $0.url?.host == "news.example" }, [], "a whole article fetched its page")
    }

    /// B431. An Atom ID can look like a page that serves more words
    /// than the article. Only an alternate link invites a page request.
    func testAnAtomDownloadNeverUsesTheIdentifierAsAnArticlePage() async throws {
        let world = try FeedTestWorld(self, label: "FeedAtomID")
        let identifier = world.server.url("/unrelated").absoluteString
        let xml = """
            <feed xmlns="http://www.w3.org/2005/Atom"><title>Routes</title>
            <entry><id>\(identifier)</id><title>Arrivals</title><content>Platform seven.</content></entry>
            <entry><id>urn:train:2</id><title>Departures</title><summary>Later</summary>
            <link rel="alternate" href="\(world.server.url("/linked").absoluteString)"/></entry></feed>
            """
        let words = (1...300).map { "word\($0)" }.joined(separator: " ")
        let page = "<html><body><article><p>\(words)</p></article></body></html>"
        let longer = StubResponse(headers: ["Content-Type": "text/html"], body: Data(page.utf8))
        world.server.serve("/unrelated", longer)
        world.server.serve("/linked", longer)
        world.server.serve("/feed.xml", .feed(xml))
        let feed = try await world.subscribe("/feed.xml")

        world.center.download("guid:" + identifier, of: feed.id)
        world.center.download("guid:urn:train:2", of: feed.id)
        let first = try await downloadedBook(world, feed: feed, item: "guid:" + identifier)
        let second = try await downloadedBook(world, feed: feed, item: "guid:urn:train:2")
        let inline = try String(contentsOf: first.bookFileURL, encoding: .utf8)
        XCTAssertTrue(inline.contains("Platform seven."))
        XCTAssertFalse(inline.contains("word300"))
        XCTAssertTrue(world.server.requests(to: "/unrelated").isEmpty)
        XCTAssertEqual(world.server.requests(to: "/linked").count, 1)
        XCTAssertTrue(try String(contentsOf: second.bookFileURL, encoding: .utf8).contains("word300"))
    }

    /// An article the feed gives only a summary of reads its web page's
    /// article instead, when that is longer; when the page can't be fetched,
    /// the summary is its book.
    func testAShortArticleReadsItsWebPage() async throws {
        let world = try FeedTestWorld(self, label: "FeedArticlePage")
        let words = (1...300).map { "word\($0)" }.joined(separator: " ")
        let page = "<html><body><nav>Home About</nav><article><h2>The whole story</h2><p>\(words)</p></article></body></html>"
        world.server.serve("/posts/1", StubResponse(headers: ["Content-Type": "text/html"], body: Data(page.utf8)))
        world.server.serve("/posts/2", StubResponse(status: 500))
        let items = [
            FeedXML.Item(guid: "post-1", title: "First", published: world.day(-1), description: "A short summary [...]",
                         link: world.server.url("/posts/1").absoluteString),
            FeedXML.Item(guid: "post-2", title: "Second", published: world.day(-2), description: "Another short summary",
                         link: world.server.url("/posts/2").absoluteString),
        ]
        world.server.serve("/feed.xml", .feed(FeedXML.rss(items: items)))
        let feed = try await world.subscribe("/feed.xml")

        world.center.download("guid:post-1", of: feed.id)
        world.center.download("guid:post-2", of: feed.id)
        let first = try await downloadedBook(world, feed: feed, item: "guid:post-1")
        let second = try await downloadedBook(world, feed: feed, item: "guid:post-2")

        let firstHTML = try String(contentsOf: first.bookFileURL, encoding: .utf8)
        XCTAssertTrue(firstHTML.contains("word300"))
        XCTAssertTrue(firstHTML.contains("The whole story"))
        XCTAssertFalse(firstHTML.contains("Home About"), "the page's navigation was read")
        let secondHTML = try String(contentsOf: second.bookFileURL, encoding: .utf8)
        XCTAssertTrue(secondHTML.contains("Another short summary"))
    }

    /// The rule's download of an article whose feed gives only a summary
    /// waits when a network with data limits refuses its web page, as the
    /// rule's episodes wait, rather than be written for good from its
    /// summary; once a refresh TextMouth makes by itself reaches the
    /// network, it downloads from its page (feed review item 14).
    func testTheRulesArticleWaitsForItsPageOnAMeteredNetwork() async throws {
        let world = try FeedTestWorld(self, label: "FeedArticlePageMetered")
        let words = (1...300).map { "word\($0)" }.joined(separator: " ")
        let page = StubResponse(headers: ["Content-Type": "text/html"], body: Data("<html><body><article><p>\(words)</p></article></body></html>".utf8))
        world.server.serve("/posts/1", .refusedOnAMeteredNetwork(), page)
        let item = FeedXML.Item(guid: "post-1", title: "First", published: world.day(-1), description: "A short summary [...]",
                                link: world.server.url("/posts/1").absoluteString)
        world.server.serve("/feed.xml", .feed(FeedXML.rss(items: [item])))
        let feed = try await world.subscribe("/feed.xml")

        world.center.downloads.download("guid:post-1", of: feed.id, origin: .window)
        await waitFor("the article's download waits") {
            world.center.store.record(of: feed.id)?.item("guid:post-1")?.state.waitingReason != nil
                && world.center.downloads.current == nil
        }
        XCTAssertEqual(world.center.downloads.putOff.map(\.itemID), ["guid:post-1"])
        XCTAssertEqual(world.library.feedItemRows(of: feed.id).downloaded, [:], "the article was written from its summary")

        _ = await world.center.refreshAll(origin: .scheduled)
        let article = try await downloadedBook(world, feed: feed, item: "guid:post-1")
        XCTAssertTrue(try String(contentsOf: article.bookFileURL, encoding: .utf8).contains("word300"), "the page was not read")
        XCTAssertEqual(world.server.requests(to: "/posts/1").count, 2)
    }

    // MARK: - The Queue

    /// Downloads run one at a time, in the order asked: every one waiting
    /// says Downloading, how far each has got being the feed downloads
    /// section's (FR10), and each request starts once the one before it has
    /// finished.
    func testDownloadsRunOneAtATime() async throws {
        let world = try FeedTestWorld(self, label: "FeedQueue")
        let audio = try FeedMediaFixtures.silentAAC()
        var slow = FeedMediaFixtures.file(audio, mimeType: "audio/mp4")
        slow.pause = 0.1
        let items = (1...3).map { number -> FeedXML.Item in
            world.server.serve("/audio/\(number).m4a", slow)
            return FeedXML.Item(guid: "ep-\(number)", title: "Episode \(number)", published: world.day(-Double(number)),
                                enclosure: world.server.url("/audio/\(number).m4a").absoluteString, enclosureType: "audio/mp4")
        }
        world.server.serve("/feed.xml", .feed(FeedXML.rss(items: items)))
        let feed = try await world.subscribe("/feed.xml")

        for number in 1...3 {
            world.center.download("guid:ep-\(number)", of: feed.id)
        }
        XCTAssertEqual(world.center.downloads.queue.map(\.itemID), ["guid:ep-2", "guid:ep-3"])
        XCTAssertEqual(world.center.downloads.current?.itemID, "guid:ep-1")
        for item in world.center.listedItems(of: feed.id) {
            XCTAssertEqual(item.state.visibleNote, "Downloading")
        }
        for number in 1...3 {
            _ = try await downloadedBook(world, feed: feed, item: "guid:ep-\(number)")
        }

        let order = world.server.requests.compactMap(\.url?.path).filter { $0.hasPrefix("/audio/") }
        XCTAssertEqual(order, ["/audio/1.m4a", "/audio/2.m4a", "/audio/3.m4a"])
    }

    /// Opening an item that is not downloaded downloads it first, ahead of
    /// those waiting, and opens its book once it is in the library; opening
    /// it again opens it at once.
    func testOpeningAnItemDownloadsItFirst() async throws {
        let world = try FeedTestWorld(self, label: "FeedOpen")
        let audio = try FeedMediaFixtures.silentAAC()
        world.server.serve("/audio/1.m4a", FeedMediaFixtures.file(audio, mimeType: "audio/mp4"))
        let feed = try await subscribe(world, enclosure: "/audio/1.m4a", type: "audio/mp4")
        var opened: [UUID] = []
        world.library.readerOpener = { opened.append($0) }

        world.center.open("guid:ep-1", of: feed.id)
        let book = try await downloadedBook(world, feed: feed, item: "guid:ep-1")
        await waitFor("the book opens") { !opened.isEmpty }
        XCTAssertEqual(opened, [book.id])
        let asked = world.server.requests.count

        world.center.open("guid:ep-1", of: feed.id)
        XCTAssertEqual(opened, [book.id, book.id])
        XCTAssertEqual(world.server.requests.count, asked)
    }

    /// A world whose feed lists three episodes, each a slow file so the
    /// queue holds still while the test asks. Nothing is asked for yet.
    /// - Parameter chunked: Whether each file arrives in ten pauses, so a
    ///   download is still under way a second after it starts.
    private func threeSlowEpisodes(label: String, chunked: Bool = false) async throws -> (world: FeedTestWorld, feed: Feed) {
        let world = try FeedTestWorld(self, label: label)
        let audio = try FeedMediaFixtures.silentAAC(duration: chunked ? 2 : 1)
        var slow = FeedMediaFixtures.file(audio, mimeType: "audio/mp4")
        if chunked {
            slow.chunkSize = max(1, audio.count / 10)
        }
        slow.pause = 0.1
        let items = (1...3).map { number -> FeedXML.Item in
            world.server.serve("/audio/\(number).m4a", slow)
            return FeedXML.Item(guid: "ep-\(number)", title: "Episode \(number)", published: world.day(-Double(number)),
                                enclosure: world.server.url("/audio/\(number).m4a").absoluteString, enclosureType: "audio/mp4")
        }
        world.server.serve("/feed.xml", .feed(FeedXML.rss(items: items)))
        return (world, try await world.subscribe("/feed.xml"))
    }

    /// Asks for the first `count` of the three episodes in order, so the
    /// first runs and the others wait.
    private func ask(_ count: Int, of world: FeedTestWorld, in feed: Feed) {
        for number in 1...count {
            world.center.download("guid:ep-\(number)", of: feed.id)
        }
    }

    /// Waits for all three episodes to download, and returns the audio files
    /// the server served, in the order asked for, as their names ("1.m4a").
    private func downloadAllThree(_ world: FeedTestWorld, in feed: Feed) async throws -> [String] {
        for number in 1...3 {
            _ = try await downloadedBook(world, feed: feed, item: "guid:ep-\(number)")
        }
        return world.server.requests.compactMap(\.url?.path).filter { $0.hasPrefix("/audio/") }
            .map { String($0.dropFirst("/audio/".count)) }
    }

    /// Asking again for an episode already waiting leaves it where it was:
    /// a listener who presses Play again and again does not send it behind
    /// the downloads queued after it (REV18a finding 3).
    func testAskingAgainForAQueuedItemKeepsItsPlace() async throws {
        let (world, feed) = try await threeSlowEpisodes(label: "FeedQueueKeep")
        ask(3, of: world, in: feed)
        XCTAssertEqual(world.center.downloads.queue.map(\.itemID), ["guid:ep-2", "guid:ep-3"])

        world.center.download("guid:ep-2", of: feed.id)
        XCTAssertEqual(world.center.downloads.queue.map(\.itemID), ["guid:ep-2", "guid:ep-3"])
        let served = try await downloadAllThree(world, in: feed)
        XCTAssertEqual(served, ["1.m4a", "2.m4a", "3.m4a"])
    }

    /// A request that starts next goes to the front of the queue, as the
    /// listener's, and the others follow (REV18a finding 3).
    func testAQueuedItemAskedToStartNextGoesFirst() async throws {
        let (world, feed) = try await threeSlowEpisodes(label: "FeedQueueNext")
        ask(3, of: world, in: feed)

        world.center.download("guid:ep-3", of: feed.id, startingNext: true)
        XCTAssertEqual(world.center.downloads.queue.map(\.itemID), ["guid:ep-3", "guid:ep-2"])
        XCTAssertEqual(world.center.downloads.queue.first?.origin, .listener)
        let served = try await downloadAllThree(world, in: feed)
        XCTAssertEqual(served, ["1.m4a", "3.m4a", "2.m4a"])
        XCTAssertEqual(world.center.store.record(of: feed.id)?.item("guid:ep-3")?.downloadOrigin, .listener)
    }

    /// An item not queued yet, asked to start next, goes to the front, and
    /// opens nothing when it arrives: the reader's wait hands over to the
    /// book itself.
    func testAnItemNotQueuedYetStartsNextWithoutOpening() async throws {
        let (world, feed) = try await threeSlowEpisodes(label: "FeedQueueNextNew")
        var opened: [UUID] = []
        world.library.readerOpener = { opened.append($0) }
        ask(2, of: world, in: feed)

        world.center.download("guid:ep-3", of: feed.id, startingNext: true)
        XCTAssertEqual(world.center.downloads.queue.map(\.itemID), ["guid:ep-3", "guid:ep-2"])
        XCTAssertEqual(world.center.downloads.queue.map(\.opensWhenDone), [false, false])
        let served = try await downloadAllThree(world, in: feed)
        XCTAssertEqual(served, ["1.m4a", "3.m4a", "2.m4a"])
        XCTAssertEqual(opened, [], "starting next does not open the book")
    }

    /// Asking again for the download under way changes nothing in the queue.
    func testAskingAgainForTheDownloadUnderWayLeavesTheQueue() async throws {
        let (world, feed) = try await threeSlowEpisodes(label: "FeedQueueRunning")
        ask(3, of: world, in: feed)

        world.center.download("guid:ep-1", of: feed.id, startingNext: true)
        XCTAssertEqual(world.center.downloads.current?.itemID, "guid:ep-1")
        XCTAssertEqual(world.center.downloads.queue.map(\.itemID), ["guid:ep-2", "guid:ep-3"])
        let served = try await downloadAllThree(world, in: feed)
        XCTAssertEqual(served, ["1.m4a", "2.m4a", "3.m4a"])
    }

    /// Cancelling a download under way stops it, keeps nothing of it, and
    /// leaves the item not downloaded; one waiting leaves the queue.
    func testCancellingStopsADownload() async throws {
        let world = try FeedTestWorld(self, label: "FeedCancel")
        var slow = FeedMediaFixtures.file(try FeedMediaFixtures.silentAAC(duration: 2), mimeType: "audio/mp4")
        slow.chunkSize = max(1, slow.body.count / 10)
        slow.pause = 0.1
        world.server.serve("/audio/1.m4a", slow)
        let feed = try await subscribe(world, enclosure: "/audio/1.m4a", type: "audio/mp4")

        world.center.download("guid:ep-1", of: feed.id)
        await waitFor("the download is under way") { world.server.requests(to: "/audio/1.m4a").count == 1 }
        world.center.cancelDownload("guid:ep-1", of: feed.id)
        await waitFor("the download stops") { world.center.downloads.current == nil }

        XCTAssertEqual(world.center.store.record(of: feed.id)?.item("guid:ep-1")?.state, .notDownloaded)
        XCTAssertEqual(world.library.library.books, [])
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: world.center.downloads.resumeDataFile(for: "guid:ep-1", of: feed.id).path
        ))
    }

    // MARK: - Cancel Download Too Late

    /// Cancel Download of the newest-N rule's download while its file is
    /// still arriving stops it, and leaves the item to the listener, so the
    /// rule never downloads it again by itself (FR11).
    func testCancellingADownloadStillArrivingStopsItForTheListener() async throws {
        let world = try FeedTestWorld(self, label: "FeedCancelArriving")
        let feed = try await subscribeSlowly(world)

        world.center.downloads.download("guid:ep-1", of: feed.id, origin: .window)
        await waitFor("the download is under way") { world.server.requests(to: "/audio/1.m4a").count == 1 }
        let outcome = world.center.cancelDownload("guid:ep-1", of: feed.id)
        await waitFor("the download stops") { world.center.downloads.current == nil }

        XCTAssertEqual(outcome, .stopped)
        let item = try XCTUnwrap(world.center.store.record(of: feed.id)?.item("guid:ep-1"))
        XCTAssertEqual(item.state, .notDownloaded)
        XCTAssertEqual(item.downloadOrigin, .listener)
        XCTAssertEqual(world.library.library.books, [])
    }

    /// Cancel Download chosen once the episode's book is already being
    /// added to the library comes too late, as an import is never stopped
    /// partway: it finishes, its book in the library, and a download the
    /// newest-N rule asked for stays the rule's, to remove once it is no
    /// longer among the newest, rather than becoming the listener's for
    /// good.
    func testCancellingADownloadBeingAddedLetsItFinishAsTheRules() async throws {
        let world = try FeedTestWorld(self, label: "FeedCancelFinishing")
        world.server.serve("/audio/1.m4a", FeedMediaFixtures.file(try FeedMediaFixtures.silentAAC(), mimeType: "audio/mp4"))
        let feed = try await subscribe(world, enclosure: "/audio/1.m4a", type: "audio/mp4")
        let downloads = world.center.downloads
        var outcomes: [FeedDownloadManager.CancelOutcome] = []
        downloads.beforeCommit = { [weak world] request in
            guard let world else { return }
            outcomes.append(world.center.cancelDownload(request.itemID, of: request.feedID))
        }
        defer { downloads.beforeCommit = nil }

        downloads.download("guid:ep-1", of: feed.id, origin: .window)
        let book = try await downloadedBook(world, feed: feed, item: "guid:ep-1")

        XCTAssertEqual(outcomes, [.finishing])
        let item = try XCTUnwrap(world.center.store.record(of: feed.id)?.item("guid:ep-1"))
        XCTAssertEqual(item.state, .downloaded(bookID: book.id))
        XCTAssertEqual(item.downloadOrigin, .window, "Cancel Download that came too late made the download the listener's")
    }

    /// Cancel Download that comes too late says so in the words the feed
    /// downloads section's Cancel says of a download it lets finish.
    func testCancelDownloadTooLateIsWordedAsTheSectionsCancelSaysIt() {
        XCTAssertEqual(FeedWording.alreadyBeingAdded(title: "Ep. 3"), "“Ep. 3” is already being added to the library.")
        XCTAssertEqual(
            FeedDownloadProgressWording.cancelled(stopped: [], finishing: "Ep. 3", comingBack: FeedCancelReturn()),
            FeedWording.alreadyBeingAdded(title: "Ep. 3")
        )
    }

    // MARK: - Asked For Again As It Stops

    /// Opening an episode whose download Cancel Download has just stopped,
    /// before the stopped download has ended, downloads it again and opens
    /// it: the new ask is not lost as the stopped download ends, which
    /// leaves the item downloading and says nothing of itself.
    func testOpeningAnEpisodeAsItsDownloadStopsDownloadsAndOpensIt() async throws {
        let world = try FeedTestWorld(self, label: "FeedCancelThenOpen")
        var opened: [UUID] = []
        world.library.readerOpener = { opened.append($0) }

        let heard = try await cancelAndAskAgain(in: world) { world.center.open("guid:ep-1", of: $0.id) }
        await waitFor("the book opens") { !opened.isEmpty }

        XCTAssertEqual(opened, [heard.book.id])
        XCTAssertEqual(heard.states, [.downloading, .downloaded(bookID: heard.book.id)], "the item read otherwise meanwhile")
        XCTAssertEqual(heard.cancelled, [], "the stopped download said it was cancelled")
    }

    /// Choosing Download for an episode whose download Cancel Download has
    /// just stopped, before the stopped download has ended, downloads it
    /// again.
    func testDownloadingAnEpisodeAsItsDownloadStopsDownloadsIt() async throws {
        let world = try FeedTestWorld(self, label: "FeedCancelThenDownload")

        let heard = try await cancelAndAskAgain(in: world) { world.center.download("guid:ep-1", of: $0.id) }

        XCTAssertEqual(heard.states, [.downloading, .downloaded(bookID: heard.book.id)], "the item read otherwise meanwhile")
        XCTAssertEqual(heard.cancelled, [], "the stopped download said it was cancelled")
    }

    /// A download Cancel Download stopped that ends otherwise than as
    /// cancelled, as the newest-N rule's that finds too little room for its
    /// file before it heeds the cancel, leaves its item to the ask that came
    /// meanwhile: the item is never said to wait, and ends as the new ask
    /// does, here failing for want of room.
    func testADownloadAskedForAgainAsItStopsLeavesTheItemToTheNewAsk() async throws {
        let world = try FeedTestWorld(self, label: "FeedCancelThenNoRoom")
        world.freeSpace.value = 1_500_000_000
        let big = FeedXML.Item(guid: "big", title: "Big", published: world.day(-1),
                               enclosure: world.server.url("/audio/big.mp3").absoluteString, enclosureLength: 600_000_000)
        world.server.serve("/feed.xml", .feed(FeedXML.rss(items: [big])))
        let feed = try await world.subscribe("/feed.xml")
        let log = StateLog()
        let watcher = watchStates(of: "guid:big", in: feed, of: world, into: log)
        defer { watcher.cancel() }

        // Asked for, stopped, and asked for again, all before the stopped
        // download has even begun.
        world.center.downloads.download("guid:big", of: feed.id, origin: .window)
        world.center.cancelDownload("guid:big", of: feed.id)
        world.center.download("guid:big", of: feed.id)
        await waitFor("both downloads end") {
            world.center.downloads.current == nil && world.center.downloads.queue.isEmpty
        }

        let noRoom = FeedDownloadError.notEnoughSpace(bytes: 600_000_000).message(about: "Big")
        XCTAssertEqual(log.states, [.notDownloaded, .downloading, .failed(noRoom)], "the item read otherwise meanwhile")
        XCTAssertEqual(world.server.requests(to: "/audio/big.mp3"), [])
    }

    // MARK: - A Transfer Cancelled Before It Begins (board #4438)

    /// A transfer whose task is cancelled before it first suspends, as
    /// Cancel Download can cancel a download's task before it first runs,
    /// fails as cancelled at once, never waiting for good, and fetches
    /// nothing; being cancelled comes first, so it does so offline too.
    func testATransferCancelledBeforeItBeginsFailsAsCancelledAtOnce() async throws {
        let world = try FeedTestWorld(self, label: "FeedTransferCancelledFirst")
        world.server.serve("/audio/1.m4a", FeedMediaFixtures.file(try FeedMediaFixtures.silentAAC(), mimeType: "audio/mp4"))
        let transfer = downloading("/audio/1.m4a", in: world, through: world.environment.network)

        let online = await ending(of: transfer, cancelledFirst: true)
        world.online.value = false
        let offline = await ending(of: transfer, cancelledFirst: true)

        XCTAssertEqual(online, .cancelled)
        XCTAssertEqual(offline, .cancelled, "a transfer cancelled before it began failed for this Mac being offline")
        XCTAssertEqual(world.server.requests(to: "/audio/1.m4a"), [], "a cancelled transfer was fetched")
    }

    /// A transfer whose task is cancelled once it has begun but before its
    /// URLSession task has a delegate, as Cancel Download on the main
    /// thread can cancel it while it begins on another, fails as cancelled
    /// at once too: the transfer ends itself as cancelled, once, however
    /// URLSession then reports the end of the task cancelled meanwhile.
    func testATransferCancelledAsItBeginsFailsAsCancelledOnce() async throws {
        let world = try FeedTestWorld(self, label: "FeedTransferCancelledAsItBegins")
        world.server.serve("/audio/1.m4a", FeedMediaFixtures.file(try FeedMediaFixtures.silentAAC(), mimeType: "audio/mp4"))
        let transfer = downloading("/audio/1.m4a", in: world, through: networkCancellingAsItBegins())

        let ended = await ending(of: transfer, cancelledFirst: false)

        XCTAssertEqual(ended, .cancelled)
        XCTAssertEqual(world.server.requests(to: "/audio/1.m4a"), [], "a cancelled transfer was fetched")
    }

    /// A fetch whose task is cancelled before it first suspends, as a feed's
    /// refresh or an article's page can be cancelled before its task first
    /// runs, fails as cancelled at once too, never waiting for good, and
    /// asks for nothing, offline as well.
    func testAFetchCancelledBeforeItBeginsFailsAsCancelledAtOnce() async throws {
        let world = try FeedTestWorld(self, label: "FeedFetchCancelledFirst")
        world.server.serve("/feed.xml", .feed(FeedXML.rss(items: [])))
        let fetch = fetching("/feed.xml", in: world, through: world.environment.network)

        let online = await ending(of: fetch, cancelledFirst: true)
        world.online.value = false
        let offline = await ending(of: fetch, cancelledFirst: true)

        XCTAssertEqual(online, .cancelled)
        XCTAssertEqual(offline, .cancelled, "a fetch cancelled before it began failed for this Mac being offline")
        XCTAssertEqual(world.server.requests(to: "/feed.xml"), [], "a cancelled fetch asked for the feed")
    }

    /// A fetch whose task is cancelled once it has begun but before its
    /// URLSession task has a delegate fails as cancelled at once too, once,
    /// however URLSession then reports the end of the task cancelled
    /// meanwhile.
    func testAFetchCancelledAsItBeginsFailsAsCancelledOnce() async throws {
        let world = try FeedTestWorld(self, label: "FeedFetchCancelledAsItBegins")
        world.server.serve("/feed.xml", .feed(FeedXML.rss(items: [])))
        let fetch = fetching("/feed.xml", in: world, through: networkCancellingAsItBegins())

        let ended = await ending(of: fetch, cancelledFirst: false)

        XCTAssertEqual(ended, .cancelled)
        XCTAssertEqual(world.server.requests(to: "/feed.xml"), [], "a cancelled fetch asked for the feed")
    }

    // MARK: - The Cancelled Event (REV18a finding 6)

    /// What a test heard of `.downloadCancelled`: the item of each event,
    /// and the state its record read at the moment the event came.
    private final class CancelledLog {
        var itemIDs: [FeedItem.ID] = []
        var statesAtTheTime: [FeedItemState?] = []
    }

    /// Listens to `world`'s engine, noting each `.downloadCancelled` in `log`
    /// together with the state the item read when it came.
    private func listenForCancelled(in world: FeedTestWorld, into log: CancelledLog) -> AnyCancellable {
        world.center.events.sink { [weak center = world.center] event in
            guard case .downloadCancelled(let feedID, let itemID) = event else { return }
            log.itemIDs.append(itemID)
            log.statesAtTheTime.append(center?.store.record(of: feedID)?.item(itemID)?.state)
        }
    }

    /// Cancel Download of the download under way sends exactly one event for
    /// it, once the item reads not downloaded; of one waiting in the queue,
    /// exactly one too.
    func testCancellingADownloadAnnouncesItOnce() async throws {
        let (world, feed) = try await threeSlowEpisodes(label: "FeedCancelledEvent", chunked: true)
        let log = CancelledLog()
        let subscription = listenForCancelled(in: world, into: log)
        defer { subscription.cancel() }
        ask(2, of: world, in: feed)
        await waitFor("the first download is under way") { world.server.requests(to: "/audio/1.m4a").count == 1 }

        world.center.cancelDownload("guid:ep-2", of: feed.id)
        XCTAssertEqual(log.itemIDs, ["guid:ep-2"], "the queued request is announced when it leaves the queue")
        world.center.cancelDownload("guid:ep-1", of: feed.id)
        await waitFor("the download under way stops") { world.center.downloads.current == nil }

        XCTAssertEqual(log.itemIDs, ["guid:ep-2", "guid:ep-1"])
        XCTAssertEqual(log.statesAtTheTime, [.notDownloaded, .notDownloaded])
    }

    /// The feed downloads section's Cancel announces every download it
    /// stops, one each: the one under way and those waiting.
    func testCancellingEveryDownloadAnnouncesEachOne() async throws {
        let (world, feed) = try await threeSlowEpisodes(label: "FeedCancelledAll", chunked: true)
        let log = CancelledLog()
        let subscription = listenForCancelled(in: world, into: log)
        defer { subscription.cancel() }
        ask(3, of: world, in: feed)
        await waitFor("the first download is under way") { world.server.requests(to: "/audio/1.m4a").count == 1 }

        world.center.cancelEveryDownload()
        await waitFor("the download under way stops") { world.center.downloads.current == nil }

        XCTAssertEqual(log.itemIDs.sorted(), ["guid:ep-1", "guid:ep-2", "guid:ep-3"])
        XCTAssertEqual(log.statesAtTheTime, Array(repeating: FeedItemState.notDownloaded, count: 3))
    }

    /// Closing a feed for Delete Feed… announces its downloads, the one
    /// under way and those waiting, and none of another feed's.
    func testClosingAFeedAnnouncesItsDownloadsOnly() async throws {
        let (world, feed) = try await threeSlowEpisodes(label: "FeedCancelledClose", chunked: true)
        let other = try await subscribeSecondFeed(in: world)
        let log = CancelledLog()
        let subscription = listenForCancelled(in: world, into: log)
        defer { subscription.cancel() }
        ask(2, of: world, in: feed)
        world.center.download("guid:b-1", of: other.id)
        world.center.download("guid:ep-3", of: feed.id)
        await waitFor("the first download is under way") { world.server.requests(to: "/audio/1.m4a").count == 1 }

        world.center.downloads.closeFeed(feed.id)
        await waitFor("the download under way stops") { world.center.downloads.current == nil }

        XCTAssertEqual(log.itemIDs.sorted(), ["guid:ep-1", "guid:ep-2", "guid:ep-3"])
        XCTAssertEqual(log.statesAtTheTime, Array(repeating: FeedItemState.notDownloaded, count: 3))
        // The other feed's download goes on.
        _ = try await downloadedBook(world, feed: other, item: "guid:b-1")
        XCTAssertEqual(log.itemIDs.count, 3)
    }

    /// A download that fails, one that finishes, and one that stops for
    /// quitting announce no cancellation: nobody cancelled them.
    func testNoCancellationIsAnnouncedForAnEndThatIsNotACancel() async throws {
        let world = try FeedTestWorld(self, label: "FeedCancelledNone")
        let audio = try FeedMediaFixtures.silentAAC(duration: 4)
        var slow = FeedMediaFixtures.file(audio, mimeType: "audio/mp4")
        slow.chunkSize = max(1, audio.count / 20)
        slow.pause = 0.1
        world.server.serve("/audio/1.m4a", StubResponse(status: 404), FeedMediaFixtures.file(audio, mimeType: "audio/mp4"))
        world.server.serve("/audio/2.m4a", slow)
        await world.start()
        let items = (1...2).map { number in
            FeedXML.Item(guid: "ep-\(number)", title: "Episode \(number)", published: world.day(-Double(number)),
                         enclosure: world.server.url("/audio/\(number).m4a").absoluteString, enclosureType: "audio/mp4")
        }
        world.server.serve("/feed.xml", .feed(FeedXML.rss(items: items)))
        let feed = try await world.subscribe("/feed.xml")
        let log = CancelledLog()
        let subscription = listenForCancelled(in: world, into: log)
        defer { subscription.cancel() }

        // It fails, then finishes when asked for again.
        world.center.download("guid:ep-1", of: feed.id)
        await waitFor("the download fails") {
            world.center.store.record(of: feed.id)?.item("guid:ep-1")?.state.failureReason != nil
        }
        world.center.download("guid:ep-1", of: feed.id)
        _ = try await downloadedBook(world, feed: feed, item: "guid:ep-1")
        // It stops for quitting, partway.
        world.center.download("guid:ep-2", of: feed.id)
        await waitFor("some of the second episode arrives") {
            (world.center.downloads.progress.state.download?.transfer?.completedBytes ?? 0) > 0
        }
        var replies: [Bool] = []
        XCTAssertTrue(FeedQuitHold.hold(world.center.downloads) { replies.append($0) })
        await waitFor("the quit is answered") { !replies.isEmpty }

        XCTAssertEqual(log.itemIDs, [])
    }

    /// The newest-N rule taking back its queued downloads announces
    /// nothing: nobody waits on a download the rule alone asked for.
    func testTheRulesDownloadsTakenBackAreNotAnnounced() async throws {
        let (world, feed) = try await threeSlowEpisodes(label: "FeedCancelledRule", chunked: false)
        let log = CancelledLog()
        let subscription = listenForCancelled(in: world, into: log)
        defer { subscription.cancel() }
        world.center.download("guid:ep-1", of: feed.id)
        world.center.downloads.download("guid:ep-2", of: feed.id, origin: .window)
        world.center.downloads.download("guid:ep-3", of: feed.id, origin: .window)

        let withdrawn = world.center.downloads.withdrawRuleDownloads(of: feed.id) { $0 == "guid:ep-2" }

        XCTAssertEqual(withdrawn, ["guid:ep-2"])
        XCTAssertEqual(world.center.downloads.queue.map(\.itemID), ["guid:ep-3"])
        XCTAssertEqual(log.itemIDs, [])
        _ = try await downloadedBook(world, feed: feed, item: "guid:ep-1")
        _ = try await downloadedBook(world, feed: feed, item: "guid:ep-3")
        XCTAssertEqual(log.itemIDs, [])
    }

    /// Subscribes `world` to a second feed of one slow episode, "guid:b-1",
    /// whose download lasts as long as the first feed's.
    private func subscribeSecondFeed(in world: FeedTestWorld) async throws -> Feed {
        var slow = FeedMediaFixtures.file(try FeedMediaFixtures.silentAAC(), mimeType: "audio/mp4")
        slow.pause = 0.1
        world.server.serve("/audio/b1.m4a", slow)
        let item = FeedXML.Item(guid: "b-1", title: "Other Episode", published: world.day(-1),
                                enclosure: world.server.url("/audio/b1.m4a").absoluteString, enclosureType: "audio/mp4")
        world.server.serve("/feed2.xml", .feed(FeedXML.rss(items: [item])))
        return try await world.subscribe("/feed2.xml")
    }

    // MARK: - Downloads by Themselves (FR11)

    /// Under the default choice, "Every item listed, newest 5 downloaded",
    /// the newest-N rule downloads a feed's newest by itself, as
    /// discretionary work, on a network without data limits: here the
    /// newest 1. A refresh that brings a newer one downloads it, and once it
    /// has, the older one, no longer the newest, goes. The world does not
    /// work on its own, so the test runs each pass the engine would.
    func testTheNewestDownloadByThemselves() async throws {
        let world = try FeedTestWorld(self, label: "FeedAutoDownload")
        FeedSettings.newestCountPreference.write(1, to: world.preferences)
        let audio = try FeedMediaFixtures.silentAAC()
        world.server.serve("/audio/old.m4a", FeedMediaFixtures.file(audio, mimeType: "audio/mp4"))
        world.server.serve("/audio/new.m4a", FeedMediaFixtures.file(audio, mimeType: "audio/mp4"))
        let old = FeedXML.Item(guid: "old", title: "Old", published: world.day(-1),
                               enclosure: world.server.url("/audio/old.m4a").absoluteString, enclosureType: "audio/mp4")
        let new = FeedXML.Item(guid: "new", title: "New", published: world.day(0.5),
                               enclosure: world.server.url("/audio/new.m4a").absoluteString, enclosureType: "audio/mp4")
        world.server.serve("/feed.xml", .feed(FeedXML.rss(items: [old])), .feed(FeedXML.rss(items: [new, old])))
        let feed = try await world.subscribe("/feed.xml")
        // The pass subscribing asks for.
        _ = await world.center.applyItemPolicy(to: [feed.id])
        let oldBook = try await downloadedBook(world, feed: feed, item: "guid:old")
        world.advance(by: 86_400)

        _ = await world.center.refreshAll(origin: .scheduled)
        // The pass that follows the refresh, and the one the finished
        // download asks for.
        _ = await world.center.applyItemPolicy(to: [feed.id], retrying: [feed.id])
        _ = try await downloadedBook(world, feed: feed, item: "guid:new")
        let finished = await world.center.applyItemPolicy(to: [feed.id])

        XCTAssertEqual(finished.removedBookIDs, [oldBook.id])
        XCTAssertEqual(world.center.store.record(of: feed.id)?.item("guid:old")?.state, .notDownloaded)
        XCTAssertEqual(world.server.requests(to: "/audio/old.m4a").map(\.allowsExpensiveNetworkAccess), [false])
        XCTAssertEqual(world.server.requests(to: "/audio/new.m4a").map(\.allowsExpensiveNetworkAccess), [false])
    }

    /// The rule's download a network with data limits refuses waits (FR11),
    /// saying it downloads on a network without them, never written so,
    /// and is tried again at the next refresh TextMouth makes by itself that
    /// reaches the network, since such a refresh is refused on that network
    /// too. A refresh the listener asks for says nothing of the network's
    /// limits, and one put off by them shows they are still there: neither
    /// tries it again, and the rule's passes leave it to them.
    func testARuleDownloadPutOffByAMeteredNetworkIsTriedAgainLater() async throws {
        let world = try FeedTestWorld(self, label: "FeedMetered")
        let audio = try FeedMediaFixtures.silentAAC()
        world.server.serve("/audio/old.m4a", FeedMediaFixtures.file(audio, mimeType: "audio/mp4"))
        world.server.serve("/audio/new.m4a", .refusedOnAMeteredNetwork(), FeedMediaFixtures.file(audio, mimeType: "audio/mp4"))
        let old = FeedXML.Item(guid: "old", title: "Old", published: world.day(-1),
                               enclosure: world.server.url("/audio/old.m4a").absoluteString, enclosureType: "audio/mp4")
        let new = FeedXML.Item(guid: "new", title: "New", published: world.day(0.5),
                               enclosure: world.server.url("/audio/new.m4a").absoluteString, enclosureType: "audio/mp4")
        let withNew = StubResponse.feed(FeedXML.rss(items: [new, old]))
        world.server.serve(
            "/feed.xml",
            .feed(FeedXML.rss(items: [old])), withNew, withNew, .refusedOnAMeteredNetwork(), withNew
        )
        let feed = try await world.subscribe("/feed.xml")
        _ = await world.center.applyItemPolicy(to: [feed.id])
        _ = try await downloadedBook(world, feed: feed, item: "guid:old")
        world.advance(by: 86_400)

        _ = await world.center.refreshAll(origin: .scheduled)
        _ = await world.center.applyItemPolicy(to: [feed.id], retrying: [feed.id])
        await waitFor("the new episode's download is put off") {
            world.center.store.record(of: feed.id)?.item("guid:new")?.state.waitingReason != nil
                && world.center.downloads.current == nil
        }
        let waiting = try XCTUnwrap(world.center.store.record(of: feed.id)?.item("guid:new")?.state)
        XCTAssertEqual(waiting, .waiting("it downloads once this Mac is on a network without data limits"))
        XCTAssertEqual(waiting.visibleNote, "Waiting to Download")
        XCTAssertEqual(world.center.downloads.putOff.map(\.itemID), ["guid:new"])
        await world.center.store.flush()
        let onDisk = try FeedRecordCoding.decoder().decode(
            FeedRecord.self,
            from: Data(contentsOf: FeedPaths.recordFile(of: feed.id, in: world.recordsFolder))
        )
        XCTAssertEqual(onDisk.item("guid:new")?.state, .notDownloaded, "a wait was written to disk")

        _ = await world.center.refresh(feed.id)
        let afterTheListenersRefresh = await world.center.applyItemPolicy(to: [feed.id], retrying: [feed.id])
        XCTAssertEqual(afterTheListenersRefresh.requestedItemIDs, [], "a pass asked for a download put off by the network")
        let skipped = await world.center.refreshAll(origin: .scheduled)
        XCTAssertEqual(skipped.reports.map(\.outcome), [.skipped])
        XCTAssertEqual(world.server.requests(to: "/audio/new.m4a").count, 1, "the download was tried again too soon")
        XCTAssertEqual(world.center.downloads.putOff.map(\.itemID), ["guid:new"])

        _ = await world.center.refreshAll(origin: .scheduled)
        _ = try await downloadedBook(world, feed: feed, item: "guid:new")

        XCTAssertEqual(world.server.requests(to: "/audio/new.m4a").map(\.allowsExpensiveNetworkAccess), [false, false])
        XCTAssertTrue(world.center.downloads.putOff.isEmpty)
        XCTAssertEqual(world.server.requests(to: "/audio/old.m4a").count, 1)
    }

    /// A download refused on a network with data limits is worded as the
    /// one wait FR14 settled on, as a waiting item's row says it (REV13 item
    /// 4): it downloads once this Mac is on a network without data limits.
    func testAConstrainedNetworksRefusalIsWordedAsTheOneWait() {
        XCTAssertEqual(
            FeedFetchError.constrainedNetwork.downloadMessage(about: "Ep. 368"),
            "“Ep. 368” downloads once this Mac is on a network without data limits."
        )
        XCTAssertEqual(FeedDownloadWait.network.reason, "it downloads once this Mac is on a network without data limits")
    }

    // MARK: - Quitting

    /// Quitting while an episode downloads and another waits holds the quit
    /// until both have kept their place: the one under way keeps its resume
    /// data in this Mac's folder, both are listed there in order, and the
    /// quit is answered once, with yes. At the next launch both download
    /// again, the first going on from where it stopped, asking only for the
    /// rest, and the list is gone.
    func testDownloadsUnderWayAtQuitGoOnAtTheNextLaunch() async throws {
        let world = try FeedTestWorld(self, label: "FeedQuitResume")
        // The relaunched engine works on its own: downloads by hand keep the
        // newest-N rule (FR11) out of this test of the list kept at quit.
        FeedSettings.itemsPreference.write(.everyListedDownloadsByHand, to: world.preferences)
        let audio = try FeedMediaFixtures.silentAAC(duration: 4)
        var slow = FeedMediaFixtures.file(audio, mimeType: "audio/mp4")
        slow.chunkSize = max(1, audio.count / 20)
        slow.pause = 0.1
        world.server.serve("/audio/1.m4a", slow, FeedMediaFixtures.file(audio, mimeType: "audio/mp4"))
        world.server.serve("/audio/2.m4a", FeedMediaFixtures.file(audio, mimeType: "audio/mp4"))
        await world.start()
        let items = (1...2).map { number in
            FeedXML.Item(guid: "ep-\(number)", title: "Episode \(number)", published: world.day(-Double(number)),
                         enclosure: world.server.url("/audio/\(number).m4a").absoluteString, enclosureType: "audio/mp4")
        }
        world.server.serve("/feed.xml", .feed(FeedXML.rss(items: items)))
        let feed = try await world.subscribe("/feed.xml")
        world.center.download("guid:ep-1", of: feed.id)
        world.center.download("guid:ep-2", of: feed.id)
        // Its bytes are the downloads' progress's alone (FR10).
        await waitFor("some of the first episode arrives") {
            (world.center.downloads.progress.state.download?.transfer?.completedBytes ?? 0) > 0
        }

        var replies: [Bool] = []
        XCTAssertTrue(FeedQuitHold.hold(world.center.downloads) { replies.append($0) })
        await waitFor("the quit is answered") { !replies.isEmpty }

        XCTAssertEqual(replies, [true])
        let downloads = world.center.downloads
        XCTAssertTrue(downloads.isStoppedForQuit)
        let resumeFile = downloads.resumeDataFile(for: "guid:ep-1", of: feed.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: resumeFile.path), "the download under way kept no resume data")
        let listed = try JSONDecoder().decode(
            [FeedDownloadManager.SavedDownload].self,
            from: Data(contentsOf: downloads.savedAtQuitFile)
        )
        XCTAssertEqual(listed, [
            FeedDownloadManager.SavedDownload(feedID: feed.id, itemID: "guid:ep-1", origin: .listener),
            FeedDownloadManager.SavedDownload(feedID: feed.id, itemID: "guid:ep-2", origin: .listener),
        ])
        XCTAssertEqual(world.server.requests(to: "/audio/2.m4a"), [], "a download started while TextMouth quit")
        // A second hold finds nothing left to hold.
        XCTAssertFalse(FeedQuitHold.hold(downloads) { _ in XCTFail("a stopped engine held the quit again") })
        await world.center.store.flush()

        let relaunched = await world.relaunch(self)
        let first = try await downloadedBook(world, center: relaunched, feed: feed, item: "guid:ep-1")
        let second = try await downloadedBook(world, center: relaunched, feed: feed, item: "guid:ep-2")

        let resumed = try XCTUnwrap(world.server.requests(to: "/audio/1.m4a").last)
        let range = try XCTUnwrap(resumed.value(forHTTPHeaderField: "Range"), "the download started over")
        XCTAssertTrue(range.hasPrefix("bytes=") && range != "bytes=0-", range)
        XCTAssertEqual(try Data(contentsOf: first.bookFileURL), audio, "the resumed file differs from the original")
        XCTAssertEqual(try Data(contentsOf: second.bookFileURL), audio)
        XCTAssertFalse(FileManager.default.fileExists(atPath: relaunched.downloads.savedAtQuitFile.path), "the list stayed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: resumeFile.path), "the resume data stayed")
    }

    /// A quit with no download waiting or running is not held, and the next
    /// launch finds nothing to ask for again.
    func testAQuitWithNoDownloadIsNotHeld() async throws {
        let world = try FeedTestWorld(self, label: "FeedQuitIdle")
        await world.start()

        XCTAssertFalse(FeedQuitHold.hold(world.center.downloads) { _ in XCTFail("an idle engine held the quit") })
        XCTAssertFalse(world.center.downloads.isStoppedForQuit)
        XCTAssertFalse(FileManager.default.fileExists(atPath: world.center.downloads.savedAtQuitFile.path))

        let relaunched = await world.relaunch(self)
        XCTAssertNil(relaunched.downloads.current)
        XCTAssertTrue(relaunched.downloads.queue.isEmpty)
    }

    /// A download the newest-N rule asked for that was under way at quit
    /// goes on at the next launch as the rule's (FR11): listed so, asked for
    /// again as discretionary work, as it began, from where it stopped, and
    /// recorded as the rule's once it finishes.
    func testARuleDownloadUnderWayAtQuitGoesOnAsTheRules() async throws {
        let world = try FeedTestWorld(self, label: "FeedQuitRule")
        FeedSettings.refreshAtLaunchPreference.write(false, to: world.preferences)
        FeedSettings.refreshIntervalHoursPreference.write(0, to: world.preferences)
        FeedSettings.newestCountPreference.write(1, to: world.preferences)
        let audio = try FeedMediaFixtures.silentAAC(duration: 4)
        var slow = FeedMediaFixtures.file(audio, mimeType: "audio/mp4")
        slow.chunkSize = max(1, audio.count / 20)
        slow.pause = 0.1
        world.server.serve("/audio/1.m4a", slow, FeedMediaFixtures.file(audio, mimeType: "audio/mp4"))
        await world.start()
        let episode = FeedXML.Item(guid: "ep-1", title: "Episode 1", published: world.day(-1),
                                   enclosure: world.server.url("/audio/1.m4a").absoluteString, enclosureType: "audio/mp4")
        world.server.serve("/feed.xml", .feed(FeedXML.rss(items: [episode])))
        let feed = try await world.subscribe("/feed.xml")
        _ = await world.center.applyItemPolicy(to: [feed.id])
        // Its bytes are the downloads' progress's alone (FR10).
        await waitFor("some of the episode arrives") {
            (world.center.downloads.progress.state.download?.transfer?.completedBytes ?? 0) > 0
        }

        var replies: [Bool] = []
        XCTAssertTrue(FeedQuitHold.hold(world.center.downloads) { replies.append($0) })
        await waitFor("the quit is answered") { !replies.isEmpty }
        let listed = try JSONDecoder().decode(
            [FeedDownloadManager.SavedDownload].self,
            from: Data(contentsOf: world.center.downloads.savedAtQuitFile)
        )
        XCTAssertEqual(listed, [FeedDownloadManager.SavedDownload(feedID: feed.id, itemID: "guid:ep-1", origin: .window)])
        await world.center.store.flush()

        let relaunched = await world.relaunch(self)
        _ = try await downloadedBook(world, center: relaunched, feed: feed, item: "guid:ep-1")

        XCTAssertEqual(relaunched.store.record(of: feed.id)?.item("guid:ep-1")?.downloadOrigin, .window)
        let requests = world.server.requests(to: "/audio/1.m4a")
        XCTAssertEqual(requests.map(\.allowsExpensiveNetworkAccess), [false, false])
        XCTAssertNotNil(requests.last?.value(forHTTPHeaderField: "Range"), "the download started over")
        await waitFor("the engine's own work ends") { !relaunched.isSweeping }
    }

    /// A download listed at quit is not asked for again at the next launch
    /// when its item was deleted meanwhile, or its feed is no longer
    /// subscribed; the list goes either way.
    func testTheNextLaunchSkipsItemsNoLongerWanted() async throws {
        let world = try FeedTestWorld(self, label: "FeedQuitSkipped")
        // The relaunched engine works on its own: downloads by hand keep the
        // newest-N rule (FR11) out of this test of the list kept at quit.
        FeedSettings.itemsPreference.write(.everyListedDownloadsByHand, to: world.preferences)
        let items = (1...2).map { number in
            FeedXML.Item(guid: "ep-\(number)", title: "Episode \(number)", published: world.day(-Double(number)),
                         enclosure: world.server.url("/audio/\(number).m4a").absoluteString, enclosureType: "audio/mp4")
        }
        world.server.serve("/feed.xml", .feed(FeedXML.rss(items: items)))
        let feed = try await world.subscribe("/feed.xml")
        let list = world.center.downloads.savedAtQuitFile
        try FileManager.default.createDirectory(at: list.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode([
            FeedDownloadManager.SavedDownload(feedID: feed.id, itemID: "guid:ep-1", origin: .window),
            FeedDownloadManager.SavedDownload(feedID: UUID(), itemID: "guid:ep-1", origin: .listener),
        ]).write(to: list)
        try world.center.deleteItem("guid:ep-1", of: feed.id)
        await world.center.store.flush()

        let relaunched = await world.relaunch(self)

        XCTAssertNil(relaunched.downloads.current, "a deleted item downloaded again")
        XCTAssertTrue(relaunched.downloads.queue.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: list.path), "the list stayed")
        XCTAssertEqual(world.server.requests(to: "/audio/1.m4a"), [])
    }

    // MARK: - Leftovers

    /// At start, the engine removes the finished downloads an interrupted
    /// import left waiting, and resume data older than a week.
    func testLeftoversAreSweptAtStart() async throws {
        let world = try FeedTestWorld(self, label: "FeedLeftovers")
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: world.downloadsFolder, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: world.resumeFolder, withIntermediateDirectories: true)
        let leftover = world.downloadsFolder.appendingPathComponent("\(UUID().uuidString).download")
        try Data("partial".utf8).write(to: leftover)
        let stale = world.resumeFolder.appendingPathComponent("stale.resume")
        let fresh = world.resumeFolder.appendingPathComponent("fresh.resume")
        try Data("old".utf8).write(to: stale)
        try Data("new".utf8).write(to: fresh)
        try fileManager.setAttributes([.modificationDate: world.clock.value.addingTimeInterval(-8 * 86_400)], ofItemAtPath: stale.path)
        try fileManager.setAttributes([.modificationDate: world.clock.value.addingTimeInterval(-86_400)], ofItemAtPath: fresh.path)

        await world.start()

        XCTAssertFalse(fileManager.fileExists(atPath: leftover.path))
        XCTAssertFalse(fileManager.fileExists(atPath: stale.path))
        XCTAssertTrue(fileManager.fileExists(atPath: fresh.path))
    }

    // MARK: - Helpers

    /// Starts `world`'s engine and subscribes it to a feed of one episode,
    /// "Episode One", whose file is at `enclosure` on the world's server.
    private func subscribe(_ world: FeedTestWorld, enclosure: String, type: String) async throws -> Feed {
        await world.start()
        let item = FeedXML.Item(guid: "ep-1", title: "Episode One", published: world.day(-1),
                                enclosure: world.server.url(enclosure).absoluteString, enclosureType: type)
        world.server.serve("/feed.xml", .feed(FeedXML.rss(items: [item])))
        return try await world.subscribe("/feed.xml")
    }

    /// Starts `world`'s engine and subscribes it to a feed of one episode,
    /// "Episode One", whose file arrives at first in ten parts a tenth of a
    /// second apart, so its download is still under way a moment after it
    /// starts, and whole when asked for again.
    private func subscribeSlowly(_ world: FeedTestWorld) async throws -> Feed {
        let audio = try FeedMediaFixtures.silentAAC(duration: 2)
        var slow = FeedMediaFixtures.file(audio, mimeType: "audio/mp4")
        slow.chunkSize = max(1, audio.count / 10)
        slow.pause = 0.1
        world.server.serve("/audio/1.m4a", slow, FeedMediaFixtures.file(audio, mimeType: "audio/mp4"))
        return try await subscribe(world, enclosure: "/audio/1.m4a", type: "audio/mp4")
    }

    /// The states an item read, in turn, each once, as a test watched them
    /// (`watchStates(of:in:of:into:)`).
    private final class StateLog {
        var states: [FeedItemState] = []
    }

    /// Watches the item `itemID` of `feed` in `world` from now on, noting in
    /// `log` each state its record reads, in turn, each once.
    private func watchStates(of itemID: FeedItem.ID, in feed: Feed, of world: FeedTestWorld, into log: StateLog) -> AnyCancellable {
        world.center.store.$records.sink { records in
            guard let state = records[feed.id]?.item(itemID)?.state, log.states.last != state else { return }
            log.states.append(state)
        }
    }

    /// What a test of an episode asked for again as its download stopped
    /// heard (`cancelAndAskAgain(in:_:)`).
    private struct AskedAgain {
        /// The book the episode downloaded as.
        let book: Book
        /// Each state its item read from the cancel on, in turn, each once.
        let states: [FeedItemState]
        /// The items of the `.downloadCancelled` events sent meanwhile.
        let cancelled: [FeedItem.ID]
    }

    /// Starts the download of "Episode One" in `world`, whose file arrives
    /// slowly (`subscribeSlowly(_:)`), and once the file is arriving chooses
    /// Cancel Download and, at once, before the stopped download has ended,
    /// asks for the episode again as `askAgain` does; returns what was heard
    /// until the episode had downloaded.
    private func cancelAndAskAgain(
        in world: FeedTestWorld,
        _ askAgain: @MainActor (Feed) -> Void
    ) async throws -> AskedAgain {
        let feed = try await subscribeSlowly(world)
        world.center.download("guid:ep-1", of: feed.id)
        await waitFor("the download is under way") { world.server.requests(to: "/audio/1.m4a").count == 1 }
        let states = StateLog()
        let cancelled = CancelledLog()
        let watchers = [
            watchStates(of: "guid:ep-1", in: feed, of: world, into: states),
            listenForCancelled(in: world, into: cancelled),
        ]
        defer { watchers.forEach { $0.cancel() } }

        world.center.cancelDownload("guid:ep-1", of: feed.id)
        askAgain(feed)
        let book = try await downloadedBook(world, feed: feed, item: "guid:ep-1")
        return AskedAgain(book: book, states: states.states, cancelled: cancelled.itemIDs)
    }

    /// A download's transfer of `path` from `world`'s server through
    /// `network`, into a file of its own, for `ending(of:cancelledFirst:)`.
    private func downloading(_ path: String, in world: FeedTestWorld, through network: FeedNetwork) -> @Sendable () async throws -> Void {
        let url = world.server.url(path)
        let destination = world.downloadsFolder.appendingPathComponent("\(UUID().uuidString).download")
        return {
            _ = try await network.download(url, resumingFrom: nil, to: destination, discretionary: false) { _, _ in }
        }
    }

    /// A fetch of `path` from `world`'s server through `network`, as a
    /// refresh or an article's page makes one, for
    /// `ending(of:cancelledFirst:)`.
    private func fetching(_ path: String, in world: FeedTestWorld, through network: FeedNetwork) -> @Sendable () async throws -> Void {
        let url = world.server.url(path)
        return {
            _ = try await network.fetch(url, discretionary: false)
        }
    }

    /// A network answering from the stub servers that cancels the task
    /// asking it whether this Mac is online: a transfer's own task, after
    /// the transfer's first check of being cancelled, before its URLSession
    /// task exists.
    private func networkCancellingAsItBegins() -> FeedNetwork {
        FeedNetwork.stubbed(protocolClasses: [FeedStubProtocol.self], reachability: NetworkReachability {
            withUnsafeCurrentTask { $0?.cancel() }
            return true
        })
    }

    /// How `transfer` ended, run in a task of its own, cancelled before it
    /// first suspends when `cancelledFirst`: nil when it went through,
    /// otherwise why it failed, whether it threw a download's
    /// `FeedTransferFailure` or a fetch's `FeedFetchError`. Waits a few
    /// seconds at most, failing the test rather than waiting for good for a
    /// transfer that never ends (board #4438).
    private func ending(of transfer: @escaping @Sendable () async throws -> Void, cancelledFirst: Bool) async -> FeedFetchError? {
        let ended = LockedValue(false)
        let failure = LockedValue<FeedFetchError?>(nil)
        let running = Task { @MainActor in
            defer { ended.value = true }
            do {
                try await transfer()
            } catch let stopped as FeedTransferFailure {
                failure.value = stopped.error
            } catch let stopped as FeedFetchError {
                failure.value = stopped
            } catch {
                XCTFail("the transfer threw \(error), neither a FeedTransferFailure nor a FeedFetchError")
            }
        }
        if cancelledFirst {
            // Before the task first runs: it begins on the main actor, which
            // this test holds until it waits below.
            running.cancel()
        }
        await waitFor("the transfer ends", timeout: 5) { ended.value }
        return failure.value
    }
}
