import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Which places' own voice, speed, and pitch count for a book, and in what
/// order (FR23, `PlaybackPlaces`), and the follower that keeps them current.
@MainActor
final class PlaybackPlacesTests: XCTestCase {

    // MARK: - The Order

    /// The innermost folder counts first, then those above it; a folder
    /// beside them, or one whose settings are off, never does.
    func testTheInnermostFolderCountsFirst() {
        let fiction = Self.folder("Fiction", speech: PlaybackChoices(voiceID: "outer", speed: 200, pitch: 1.1))
        let series = Self.folder("Series", in: "Fiction", speech: PlaybackChoices(speed: 300))
        let plain = Self.folder("Plain", in: "Fiction/Series")
        let other = Self.folder("Other", speech: PlaybackChoices(speed: 100))
        // A row before its parent's, as an index may list them.
        let places = PlaybackPlaces(folders: [plain, series, other, fiction], feeds: [:])

        let layers = places.layers(around: Self.book(in: "Fiction/Series/Plain"))
        XCTAssertEqual(layers.map(\.name), ["Series", "Fiction"])
        XCTAssertEqual(layers.map(\.place), [.folder(series.id), .folder(fiction.id)])
        // Each value is looked up by itself.
        XCTAssertEqual(layers.nearest(\.speed)?.value, 300)
        XCTAssertEqual(layers.nearest(\.voiceID)?.value, "outer")
        XCTAssertEqual(layers.nearest(\.voiceID)?.layer.name, "Fiction")
        XCTAssertEqual(places.speed(around: Self.book(in: "Fiction")), 200)
        XCTAssertNil(places.speed(around: Self.book(in: "")), "the top of the library is in no folder")
        XCTAssertNil(places.speed(around: Self.book(in: "Gone")))
        // A folder that isn't there is told apart from one with no settings.
        XCTAssertFalse(places.hasFolder(of: Self.book(in: "Gone")))
        XCTAssertTrue(places.hasFolder(of: Self.book(in: "Fiction/Series/Plain")))
        XCTAssertTrue(places.hasFolder(of: Self.book(in: "")))
    }

    /// A recording follows the audio settings and a book read aloud the
    /// voice's; a folder with only the other kind on is passed over.
    func testEachKindIsLookedUpApart() {
        let outer = Self.folder("Shows", audio: PlaybackChoices(speed: 1.5))
        let inner = Self.folder("Notes", in: "Shows", speech: PlaybackChoices(speed: 250))
        let places = PlaybackPlaces(folders: [outer, inner], feeds: [:])
        XCTAssertEqual(places.layers(around: Self.book(in: "Shows/Notes", .audio)).map(\.name), ["Shows"])
        XCTAssertEqual(places.layers(around: Self.book(in: "Shows/Notes")).map(\.name), ["Notes"])
        XCTAssertEqual(places.layers(inFolderAt: "Shows", for: .audio).map(\.name), ["Shows"])
        XCTAssertEqual(places.layers(inFolderAt: "Shows", for: .speech), [])
    }

    /// The Reading List counts first for a book read from it, and not at all
    /// for the same book opened another way; what it leaves unset falls to
    /// the book's folder.
    func testTheReadingListCountsOnlyForABookReadFromIt() {
        let folder = Self.folder("Fiction", speech: PlaybackChoices(speed: 200, pitch: 1.4))
        let places = PlaybackPlaces(
            folders: [folder], feeds: [:], readingList: PlaybackScope(speech: PlaybackChoices(speed: 350))
        )
        let book = Self.book(in: "Fiction")
        let fromTheList = places.layers(around: book, fromReadingList: true)
        XCTAssertEqual(fromTheList.map(\.place), [.readingList, .folder(folder.id)])
        XCTAssertEqual(fromTheList.nearest(\.speed)?.value, 350)
        XCTAssertEqual(fromTheList.nearest(\.pitch)?.value, 1.4)
        XCTAssertEqual(places.speed(around: book), 200)
        // The list's own are for books read aloud only.
        XCTAssertEqual(places.layers(around: Self.book(in: "", .audio), fromReadingList: true), [])
        XCTAssertEqual(places.speed(around: Self.book(in: ""), fromReadingList: true), 350)
    }

    /// A feed's items follow the feed, then the folders above its folder. A
    /// book put in the feed's folder follows the feed too, whose sheet that
    /// folder's settings are in, and the folder's own wait meanwhile. An item
    /// whose feed is gone follows nothing.
    func testAFeedsItemsFollowTheFeedThenTheFoldersAbove() {
        let shows = Self.folder("Shows", audio: PlaybackChoices(speed: 1.2, pitch: 0.8))
        let holder = Self.folder("Atlas", in: "Shows", audio: PlaybackChoices(speed: 3))
        let feed = Self.feed("The Tactile Atlas", in: holder, audio: PlaybackChoices(speed: 1.7))
        let quiet = Self.feed("No Settings", in: holder)
        let places = PlaybackPlaces(
            folders: [shows, holder],
            feeds: [feed.id: .init(feed), quiet.id: .init(quiet)],
            feedIDsByFolderID: [holder.id: feed.id]
        )
        let layers = places.layers(around: Self.item(of: feed.id))
        XCTAssertEqual(layers.map(\.place), [.feed(feed.id), .folder(shows.id)])
        XCTAssertEqual(layers.first?.name, "The Tactile Atlas")
        XCTAssertEqual(layers.nearest(\.speed)?.value, 1.7)
        XCTAssertEqual(layers.nearest(\.pitch)?.value, 0.8)
        XCTAssertEqual(places.layers(around: Self.book(in: "Shows/Atlas", .audio)).map(\.place), layers.map(\.place))
        // A second feed of the same folder has its own settings, here none.
        XCTAssertEqual(places.layers(around: Self.item(of: quiet.id)).map(\.place), [.folder(shows.id)])
        XCTAssertEqual(places.layers(around: Self.item(of: UUID())), [])
    }

    /// Two spellings the volume takes for one folder are one folder here.
    func testAFolderIsFoundUnderAnySpellingOfItsPath() {
        let folder = Self.folder("Caf\u{E9}", speech: PlaybackChoices(speed: 220))
        let places = PlaybackPlaces(folders: [folder], feeds: [:])
        XCTAssertEqual(places.speed(around: Self.book(in: "Cafe\u{301}")), 220)
    }

    /// With no settings anywhere there is nothing to look up, whatever the
    /// library holds, and a scope that is off is none.
    func testALibraryWithoutSettingsHasNoPlaces() {
        var folder = Self.folder("Fiction")
        folder.playbackScope = PlaybackScope()
        let feed = Self.feed("Quiet", in: folder)
        let places = PlaybackPlaces(folders: [folder], feeds: [feed.id: .init(feed)], readingList: PlaybackScope())
        XCTAssertTrue(places.isEmpty)
        XCTAssertEqual(places, .none)
        XCTAssertEqual(places.layers(around: Self.book(in: "Fiction"), fromReadingList: true), [])
    }

    // MARK: - The Follower

    /// The places follow the library and the feeds, and nothing is published
    /// for a change that leaves them as they are.
    func testThePlacesFollowTheLibraryAndItsFeeds() throws {
        let world = try FeedTestWorld(self, label: "PlaybackPlacesFollow")
        let library = world.library
        let record = FeedRecordTests.record(itemCount: 1, folderID: world.bookFolder.id)
        world.center.store.add(record)
        var published = 0
        let counting = library.playbackScopes.$places.dropFirst().sink { _ in published += 1 }
        defer { counting.cancel() }
        let item = Self.item(of: record.feed.id)
        XCTAssertNil(library.playbackScopes.places.speed(around: item))

        library.setPlaybackScope(PlaybackScope(audio: PlaybackChoices(speed: 2)), of: .feed(record.feed.id))
        XCTAssertEqual(library.playbackScopes.places.speed(around: item), 2)
        XCTAssertEqual(published, 1)

        // Neither a download, a feed's other settings, nor a book's change counts.
        world.center.store.updateItem(record.items[0].id, of: record.feed.id) { $0.title = "Renamed" }
        world.center.setListeningOptions(ListeningOptions(skipsFinished: false), of: record.feed.id)
        library.library.books.append(Self.book(in: ""))
        XCTAssertEqual(published, 1)

        library.setPlaybackScope(PlaybackScope(speech: PlaybackChoices(speed: 320)), of: .readingList)
        XCTAssertEqual(library.playbackScopes.places.speed(around: Self.book(in: ""), fromReadingList: true), 320)
        library.setPlaybackScope(nil, of: .feed(record.feed.id))
        XCTAssertNil(library.playbackScopes.places.speed(around: item))
        XCTAssertEqual(published, 3)
    }

    /// What a place follows where it chooses nothing: the folders above it,
    /// for a feed those above its folder, and nothing for the Reading List.
    func testThePlacesOutsideOne() throws {
        let world = try FeedTestWorld(self, label: "PlaybackPlacesOutside")
        let library = world.library
        let shows = Self.folder("Shows", audio: PlaybackChoices(speed: 1.2))
        let inner = Self.folder("Atlas", in: "Shows", audio: PlaybackChoices(speed: 3))
        library.library.folders += [shows, inner]
        let record = FeedRecordTests.record(itemCount: 1, folderID: inner.id)

        XCTAssertEqual(library.playbackLayers(outside: .folder(inner.id), for: .audio).map(\.place), [.folder(shows.id)])
        world.center.store.add(record)
        XCTAssertEqual(library.playbackLayers(outside: .feed(record.feed.id), for: .audio).map(\.place), [.folder(shows.id)])
        XCTAssertEqual(library.playbackLayers(outside: .folder(shows.id), for: .audio), [])
        XCTAssertEqual(library.playbackLayers(outside: .readingList, for: .audio), [])
        XCTAssertEqual(library.playbackLayers(outside: .folder(UUID()), for: .audio), [])
    }

    // MARK: - Fixtures

    /// A folder with these settings of its own; none leaves it without.
    private static func folder(
        _ name: String, in parent: String = "", speech: PlaybackChoices? = nil, audio: PlaybackChoices? = nil
    ) -> BookFolder {
        var folder = BookFolder(name: name, parentPath: parent)
        folder.playbackScope = PlaybackScope(speech: speech, audio: audio).stored
        return folder
    }

    /// A feed listed in `folder`, with these settings of its own.
    private static func feed(_ title: String, in folder: BookFolder, audio: PlaybackChoices? = nil) -> Feed {
        var feed = Feed(feedURL: URL(fileURLWithPath: "/\(title).xml"), folderID: folder.id, subscribedDate: Date())
        feed.title = title
        feed.playbackScope = PlaybackScope(audio: audio).stored
        return feed
    }

    /// A book of the library's own in the folder at `path`.
    private static func book(in path: String, _ format: BookFormat = .txt) -> Book {
        Book(title: "A Book", format: format, filePath: "/dev/null", md5Hash: "none", folderPath: path)
    }

    /// An episode of the feed `feedID`.
    private static func item(of feedID: UUID) -> Book {
        var book = Self.book(in: "", .audio)
        book.feedLink = FeedBookLink(feedID: feedID, itemID: "guid:ep-1")
        return book
    }
}
