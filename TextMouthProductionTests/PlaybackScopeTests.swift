import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// The voice, speed, and pitch that a feed, a folder, or the Reading List has
/// of its own, as data (FR23): how each record keeps them, how they read, the
/// setters, and the rule for which place counts for a book.
@MainActor
final class PlaybackScopeTests: XCTestCase {

    /// Settings of both kinds, each value set.
    private static let full = PlaybackScope(
        speech: PlaybackChoices(voiceID: "voice.one", speed: 275, pitch: 1.2),
        audio: PlaybackChoices(speed: 1.5, pitch: 0.9)
    )

    // MARK: - The Type

    /// A kind that is switched on with nothing chosen yet counts as on; a
    /// scope with neither kind is off, and nothing of it is stored.
    func testAPresentKindIsOnAndAnAbsentOneIsOff() {
        XCTAssertFalse(PlaybackScope().isOn)
        XCTAssertNil(PlaybackScope().stored, "a scope that is off would be written")

        var scope = PlaybackScope(audio: PlaybackChoices())
        XCTAssertTrue(scope.isOn)
        XCTAssertEqual(scope.stored, scope)
        XCTAssertNil(scope[.speech])
        XCTAssertEqual(scope[.audio], PlaybackChoices())
        XCTAssertEqual(scope[.audio]?.isEmpty, true)

        scope[.speech] = PlaybackChoices(speed: 300)
        XCTAssertEqual(scope.speech?.speed, 300)
        XCTAssertEqual(scope[.speech]?.isEmpty, false)
        scope[.speech] = nil
        scope[.audio] = nil
        XCTAssertNil(scope.stored)
    }

    /// Settings round-trip, and a value that isn't chosen writes no key.
    func testScopesRoundTrip() throws {
        let data = try JSONEncoder().encode(Self.full)
        XCTAssertEqual(try JSONDecoder().decode(PlaybackScope.self, from: data), Self.full)

        let sparse = PlaybackScope(speech: PlaybackChoices(speed: 300))
        let object = try Self.object(JSONEncoder().encode(sparse))
        XCTAssertEqual(object.keys.sorted(), ["speech"])
        XCTAssertEqual((object["speech"] as? [String: Any])?.keys.sorted(), ["speed"])
        // Switched on with nothing chosen is kept, or it would be off after a restart.
        let empty = try Self.object(JSONEncoder().encode(PlaybackScope(audio: PlaybackChoices())))
        XCTAssertEqual((empty["audio"] as? [String: Any])?.count, 0)
    }

    /// A speed or a pitch outside its kind's range is brought into it, one
    /// that can't be a speed is left out, and what this version can't read is
    /// passed over and written back as it was.
    func testSettingsAreReadLenientlyAndBroughtIntoRange() throws {
        let json = #"{"speech":{"voiceID":7,"speed":9000,"pitch":0},"audio":{"speed":99,"pitch":-1}}"#
        let scope = try JSONDecoder().decode(PlaybackScope.self, from: Data(json.utf8))
        XCTAssertNil(scope.speech?.voiceID)
        XCTAssertEqual(scope.speech?.speed, SettingsPolicy.validatedLocalSpeed(9_000, isAudio: false))
        XCTAssertNil(scope.speech?.pitch, "zero can't be a pitch")
        XCTAssertEqual(scope.audio?.speed, SettingsPolicy.validatedLocalSpeed(99, isAudio: true))
        XCTAssertNil(scope.audio?.pitch)
        let kept = try Self.object(JSONEncoder().encode(scope))
        XCTAssertEqual((kept["speech"] as? [String: Any])?["voiceID"] as? Int, 7, "a later version's voice was lost")

        for damaged in ["5", "\"x\"", "[1]", "true"] {
            let scope = try JSONDecoder().decode(PlaybackScope.self, from: Data(damaged.utf8))
            XCTAssertFalse(scope.isOn, damaged)
        }
        let halfDamaged = try JSONDecoder().decode(PlaybackScope.self, from: Data(#"{"speech":4,"audio":{}}"#.utf8))
        XCTAssertNil(halfDamaged.speech)
        XCTAssertNotNil(halfDamaged.audio, "one damaged kind took the other with it")
    }

    /// Keys a later TextMouth adds, beside the kinds and inside one, survive
    /// a change here, and switching both kinds off here.
    func testALaterVersionsKeysAreKept() throws {
        let json = #"{"speech":{"speed":200,"volume":0.5},"audio":{"speed":2},"music":{"speed":1}}"#
        var scope = try JSONDecoder().decode(PlaybackScope.self, from: Data(json.utf8))
        scope.speech?.speed = 250
        var saved = try Self.object(JSONEncoder().encode(scope))
        let speech = try XCTUnwrap(saved["speech"] as? [String: Any])
        XCTAssertEqual(speech["speed"] as? Double, 250)
        XCTAssertEqual(speech["volume"] as? Double, 0.5)
        XCTAssertNotNil(saved["music"])

        scope.speech = nil
        scope.audio = nil
        saved = try Self.object(JSONEncoder().encode(XCTUnwrap(scope.stored, "the later version's kind was dropped")))
        XCTAssertEqual(saved.keys.sorted(), ["music"])
    }

    // MARK: - Where It Is Kept

    /// A feed's record, a folder's row, and the reading list each keep their
    /// own settings, write no key while they are off, and read a file from
    /// before the key as off.
    func testEachPlaceKeepsItsOwnSettings() throws {
        var record = FeedRecordTests.record(itemCount: 1)
        XCTAssertNil(try Self.feedObject(of: record)["playbackScope"])
        record.feed.playbackScope = Self.full
        let recordData = try FeedRecordCoding.encoder().encode(record)
        XCTAssertEqual(try FeedRecordCoding.decoder().decode(FeedRecord.self, from: recordData), record)

        var folder = BookFolder(name: "Dramas")
        folder.playbackScope = Self.full
        var library = Library(folders: [folder, BookFolder(name: "Plain")])
        let plainIndex = try Self.object(LibraryIndexSandbox.encoded(library))
        XCTAssertNil((plainIndex["readingList"] as? [String: Any])?["playbackScope"])
        let rows = try XCTUnwrap(plainIndex["folders"] as? [[String: Any]])
        XCTAssertEqual(rows.map { $0["playbackScope"] != nil }, [true, false], "a folder with none writes no key")

        library.readingList.playbackScope = Self.full
        let loaded = try Self.decodeIndex(LibraryIndexSandbox.encoded(library))
        XCTAssertEqual(loaded.folders.map(\.playbackScope), [Self.full, nil])
        XCTAssertEqual(loaded.readingList.playbackScope, Self.full)
    }

    /// A damaged scope costs neither the feed, the folder, nor the list.
    func testADamagedScopeCostsNothingElse() throws {
        var library = Library(folders: [BookFolder(name: "Dramas")])
        library.readingList = ReadingList(bookIDs: [UUID()], continuation: .stop)
        var index = try Self.object(LibraryIndexSandbox.encoded(library))
        var rows = try XCTUnwrap(index["folders"] as? [[String: Any]])
        for position in rows.indices { rows[position]["playbackScope"] = 5 }
        index["folders"] = rows
        var list = try XCTUnwrap(index["readingList"] as? [String: Any])
        list["playbackScope"] = "x"
        index["readingList"] = list
        let loaded = try Self.decodeIndex(JSONSerialization.data(withJSONObject: index))
        XCTAssertEqual(loaded.folders.count, 1)
        XCTAssertNotEqual(loaded.folders.first?.playbackScope?.isOn, true)
        XCTAssertEqual(loaded.readingList.bookIDs, library.readingList.bookIDs)
        XCTAssertEqual(loaded.readingList.continuation, .stop)
        XCTAssertNotEqual(loaded.readingList.playbackScope?.isOn, true)
    }

    /// Renaming and moving a folder keep its settings; merging the rows of
    /// one directory keeps the survivor's, else the first duplicate's.
    func testAFoldersSettingsFollowIt() throws {
        var folder = BookFolder(name: "Dramas")
        folder.playbackScope = Self.full
        var library = Library(folders: [folder, BookFolder(name: "Archive")])
        XCTAssertTrue(library.renameFolder(id: folder.id, to: "Radio Dramas"))
        XCTAssertTrue(library.moveFolder(id: folder.id, toParentPath: "Archive"))
        XCTAssertEqual(library.folders.first { $0.id == folder.id }?.playbackScope, Self.full)

        let slow = PlaybackScope(speech: PlaybackChoices(speed: 100))
        for (scopes, expected) in [([Self.full, slow], Self.full), ([nil, slow], slow), ([nil, nil], nil)] as [([PlaybackScope?], PlaybackScope?)] {
            var duplicates = Library(folders: zip(["Reports", "reports"], scopes).map { name, scope in
                var row = BookFolder(name: name)
                row.playbackScope = scope
                return row
            })
            _ = duplicates.mergeEquivalentFolders(equivalence: .caseInsensitive)
            XCTAssertEqual(duplicates.folders.map(\.playbackScope), [expected])
        }
    }

    // MARK: - The Setters

    /// Each place takes its settings through one setter, which saves once,
    /// changes nothing for what the place already has or a place that is
    /// gone, and stores none for a scope that is off.
    func testSettingAPlacesSettings() async throws {
        let world = try FeedTestWorld(self, label: "PlaybackScopeSetters")
        let record = FeedRecordTests.record(itemCount: 1, folderID: world.bookFolder.id)
        world.center.store.add(record)
        let library = world.library
        let changes = LibraryChangeCounter(library)

        for place in [PlaybackPlace.folder(world.bookFolder.id), .readingList] {
            let before = changes.count
            library.setPlaybackScope(Self.full, of: place)
            library.setPlaybackScope(Self.full, of: place)
            XCTAssertEqual(library.playbackScope(of: place), Self.full)
            XCTAssertEqual(changes.count, before + 1, "\(place)")
            library.setPlaybackScope(PlaybackScope(), of: place)
            XCTAssertNil(library.playbackScope(of: place), "a scope that is off was stored")
            library.setPlaybackScope(nil, of: place)
            XCTAssertEqual(changes.count, before + 2, "\(place)")
        }
        let feed = PlaybackPlace.feed(record.feed.id)
        library.setPlaybackScope(Self.full, of: feed)
        XCTAssertEqual(library.playbackScope(of: feed), Self.full)
        library.setPlaybackScope(PlaybackScope(), of: feed)
        XCTAssertNil(library.playbackScope(of: feed))

        let changesBefore = changes.count
        library.setPlaybackScope(Self.full, of: .folder(UUID()))
        library.setPlaybackScope(Self.full, of: .feed(UUID()))
        XCTAssertNil(library.playbackScope(of: .folder(UUID())))
        XCTAssertNil(library.playbackScope(of: .feed(UUID())))
        XCTAssertEqual(changes.count, changesBefore)
    }

    // MARK: - Before the Feeds' Records Are Read

    /// An episode played as TextMouth opens has its feed's speed from the
    /// first word: the device keeps what counts of the feeds, which counts
    /// until their records are read. It keeps nothing while no place has
    /// settings, as for a listener who never uses them.
    func testAFeedsSettingsCountBeforeItsRecordIsRead() async throws {
        let world = try FeedTestWorld(self, label: "PlaybackScopeLaunch")
        let record = FeedRecordTests.record(itemCount: 1, folderID: world.bookFolder.id)
        world.center.store.add(record)
        let feed = PlaybackPlace.feed(record.feed.id)
        var episode = PlaybackScopeShelf.book("Episode", .audio, in: "")
        episode.feedLink = FeedBookLink(feedID: record.feed.id, itemID: record.items[0].id)
        func isKept() -> Bool { world.preferences.object(forKey: PlaybackFeedPlaces.preference.key) != nil }

        _ = world.library.playbackScopes
        await world.center.store.load()
        XCTAssertFalse(isKept())
        world.library.setPlaybackScope(Self.full, of: feed)
        XCTAssertTrue(isKept())

        // The next launch, which has the library and has read no record.
        let next = LibraryViewModel(initializeServices: false)
        next.library = world.library.library
        next.feedEngine = world.engine(self, on: world.environment)
        XCTAssertEqual(next.playbackScopes.places.speed(around: episode), 1.5)

        // The records count once they are read, whatever was kept.
        world.library.setPlaybackScope(PlaybackScope(audio: PlaybackChoices(speed: 2)), of: feed)
        await world.center.store.flush()
        await next.feeds.store.load()
        XCTAssertEqual(next.playbackScopes.places.speed(around: episode), 2)
        next.setPlaybackScope(nil, of: feed)
        XCTAssertNil(next.playbackScopes.places.speed(around: episode))
        XCTAssertFalse(isKept(), "kept though no place has settings")
    }

    // MARK: - Fixtures

    /// The top-level object of a JSON document.
    private static func object(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// The feed object of a record as its file writes it.
    private static func feedObject(of record: FeedRecord) throws -> [String: Any] {
        try XCTUnwrap(object(FeedRecordCoding.encoder().encode(record))["feed"] as? [String: Any])
    }

    /// An index read the way every index read reads it.
    private static func decodeIndex(_ data: Data) throws -> Library {
        try LibraryPersistenceService.makeIndexDecoder().decode(Library.self, from: data)
    }
}
