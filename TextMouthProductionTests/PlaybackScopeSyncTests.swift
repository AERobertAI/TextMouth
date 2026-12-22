import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// The voice, speed, and pitch that a feed, a folder, or the Reading List has
/// of its own, between devices (FR23): what is sent and when, what another
/// device's choices do here, and what never travels. No network, no iCloud,
/// and no file but those of one test's two devices, in a sandbox.
final class PlaybackScopeSyncTests: XCTestCase {
    private typealias Fixtures = SyncTestFixtures

    /// The three places of a library, a folder, the Reading List, and a feed
    /// listing in the folder, each with the settings `scope`.
    private struct Places {
        var library: Library
        var feed: Feed
        /// The places, in the order `scopes(of:)` gives their settings.
        let all: [PlaybackPlace]

        init(_ scope: PlaybackScope?) {
            let folder = BookFolder(name: "Interviews")
            library = Fixtures.library(folders: [folder])
            feed = Feed(
                feedURL: URL(string: "https://example.com/show.xml") ?? URL(fileURLWithPath: "/"), folderID: folder.id,
                subscribedDate: Date(timeIntervalSince1970: 1_000)
            )
            all = [.folder(folder.id), .readingList, .feed(feed.id)]
            set(scope)
        }

        /// Gives each place the settings `scope`.
        mutating func set(_ scope: PlaybackScope?) {
            library.folders[0].playbackScope = scope
            library.readingList.playbackScope = scope
            feed.playbackScope = scope
        }

        /// The places projected, as a device records them.
        var projection: SyncProjection { SyncProjection.of(library, contents: [:], feeds: [feed]) }

        /// The settings of each place once the merge `application` is applied.
        func scopes(after application: SyncApplication) -> [PlaybackScope?] {
            [
                application.library.folders.first?.playbackScope, application.library.readingList.playbackScope,
                (application.feeds.feedsToChange.first ?? feed).playbackScope,
            ]
        }

        /// The merge of `value`, another device's choices for `kind`, at every place.
        func applying(_ value: JSONValue, for kind: PlaybackKind) -> SyncApplication {
            let entries = all.map { Fixtures.entry(SyncPlaybackValues.key(of: $0, for: kind), value, wall: 5, device: "b") }
            return SyncMerge.apply(Fixtures.registers(entries), to: library, feeds: [feed], voices: ["a voice of this device's"])
        }

        /// The key of each place for `kind`.
        func keys(for kind: PlaybackKind) -> Set<SyncKey> { Set(all.map { SyncPlaybackValues.key(of: $0, for: kind) }) }

        /// What is sent when `kind` is switched off at every place.
        func switchedOff(_ kind: PlaybackKind) -> [SyncKey: JSONValue] {
            Dictionary(uniqueKeysWithValues: keys(for: kind).map { ($0, JSONValue.null) })
        }
    }

    /// What is sent about the places' own settings between `before` and `after`.
    private func changes(from before: SyncProjection, to after: Places) -> [SyncKey: JSONValue] {
        SyncMerge.changes(from: before, to: after.projection, atLaunch: false)
    }

    // MARK: Sending

    /// A place that never had settings of its own sends nothing about them,
    /// and so nothing new for a library that doesn't use them; one switched on
    /// sends the choices of that kind alone, even with none made yet.
    func testOnlyAKindThatIsOnIsSent() {
        XCTAssertFalse(Places(nil).projection.values.keys.contains { SyncPlaybackValues.kind(of: $0) != nil })

        let on = Places(PlaybackScope(speech: PlaybackChoices(voiceID: "voice.orla", speed: 300)))
        for place in on.all {
            XCTAssertEqual(
                on.projection.values[SyncPlaybackValues.key(of: place, for: .speech)],
                .object(["voiceID": .string("voice.orla"), "speed": .integer(300)]), "\(place)"
            )
            XCTAssertNil(on.projection.values[SyncPlaybackValues.key(of: place, for: .audio)], "\(place)")
        }
        let empty = Places(PlaybackScope(audio: PlaybackChoices()))
        for key in empty.keys(for: .audio) { XCTAssertEqual(empty.projection.values[key], .object([:]), key.text) }
    }

    /// Switching a kind off is sent once, as null, and not again; switching it
    /// on again is sent as any choice is.
    func testSwitchingOffIsSentOnce() {
        var places = Places(PlaybackScope(speech: PlaybackChoices(speed: 300), audio: PlaybackChoices(speed: 1.5)))
        var baseline = places.projection
        places.set(PlaybackScope(audio: PlaybackChoices(speed: 1.5)))

        let off = changes(from: baseline, to: places)
        XCTAssertEqual(off, places.switchedOff(.speech))
        baseline.absorb(off.map { Fixtures.entry($0.key, $0.value, wall: 2) })
        XCTAssertEqual(changes(from: baseline, to: places), [:])

        places.library.folders[0].playbackScope?.speech = PlaybackChoices(pitch: 1.2)
        XCTAssertEqual(
            changes(from: baseline, to: places),
            [SyncPlaybackValues.key(of: places.all[0], for: .speech): .object(["pitch": .number(1.2)])]
        )
    }

    /// A folder or a feed that is gone takes its settings with it, and a
    /// device that hasn't loaded its feeds says nothing of theirs.
    func testAPlaceThatIsGoneSendsNoSwitchOff() {
        let places = Places(PlaybackScope(speech: PlaybackChoices(speed: 300)))
        let baseline = places.projection
        var list = Library()
        list.readingList = places.library.readingList

        let gone = SyncMerge.changes(from: baseline, to: SyncProjection.of(list, contents: [:], feeds: []), atLaunch: false)
        XCTAssertEqual(gone, [.folder(places.library.folders[0].id, .presence): .null, .feed(places.feed.id, .presence): .null])
        let notLoaded = SyncProjection.of(places.library, contents: [:])
        XCTAssertEqual(SyncMerge.changes(from: baseline, to: notLoaded, atLaunch: false), [:])
    }

    // MARK: Missing at launch

    /// Nobody switched off the settings a place lacks when TextMouth starts:
    /// an older TextMouth saved the feed without them, or TextMouth stopped
    /// before they were saved. Nothing is sent of them, the feeds' neither,
    /// which load later. Once they are back, switching them off is sent; those
    /// that never come back are forgotten.
    func testSettingsMissingAtLaunchAreNotSentAsSwitchedOff() {
        let scope = PlaybackScope(speech: PlaybackChoices(speed: 300))
        var places = Places(scope)
        let baseline = places.projection
        places.set(nil)
        var hold = SyncLaunchHold()
        for now in [SyncProjection.of(places.library, contents: [:]), places.projection] {
            hold.observeLaunch(baseline: baseline, now: now)
            XCTAssertEqual(SyncMerge.changes(from: baseline, to: now, hold: hold), [:])
        }
        XCTAssertEqual(hold.held, places.keys(for: .speech))

        var ended = hold, forgetting = baseline
        ended.settle(baseline: &forgetting, now: places.projection)
        XCTAssertEqual(SyncMerge.changes(from: forgetting, to: places.projection, hold: ended), [:])

        places.set(scope)
        hold.observeLaunch(baseline: baseline, now: places.projection)
        places.set(nil)
        hold.observeLaunch(baseline: baseline, now: places.projection)
        XCTAssertEqual(SyncMerge.changes(from: baseline, to: places.projection, hold: hold), places.switchedOff(.speech))
    }

    /// The whole way of it: a Mac goes back to an older TextMouth, which saves
    /// its library without the settings, and then takes the update again. The
    /// other devices keep theirs, and the Mac gets its own back from them.
    func testAnOlderTextMouthSwitchesNothingOffElsewhere() async throws {
        let scope = PlaybackScope(speech: PlaybackChoices(speed: 300))
        var places = Places(scope)
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("scopes-older-version"))
        try await world.mac.engine.record(library: places.library, feeds: [places.feed])
        _ = try await world.mac.engine.exchange(in: world.folder)

        places.set(nil)
        try world.restart(\.mac)
        let atLaunch = try await world.mac.engine.record(library: places.library, feeds: [places.feed])
        XCTAssertEqual(atLaunch.recorded, 0, "their loss was sent as if they had been switched off")
        let application = await world.mac.engine.application(for: places.library, feeds: [places.feed], voices: nil)
        XCTAssertEqual(places.scopes(after: application), [scope, scope, scope])

        places.set(scope)
        try await world.mac.engine.didApply(application, keys: application.appliedKeys)
        try await world.mac.engine.settleLaunch(library: places.library, feeds: [places.feed])
        let nothing = try await world.mac.engine.record(library: places.library, feeds: [places.feed])
        XCTAssertEqual(nothing.recorded, 0)
        places.set(nil)
        let switchedOff = try await world.mac.engine.record(library: places.library, feeds: [places.feed])
        XCTAssertEqual(switchedOff.recorded, places.all.count, "a person's own switch is sent")
    }

    // MARK: Applying

    /// Another device's choices become each place's, with a voice this device
    /// lacks among them, which a reader here passes over; applied again they
    /// change nothing, and there is nothing to send back. Null switches the
    /// kind off and leaves the other alone.
    func testAnotherDevicesChoicesAreApplied() {
        let audio = PlaybackChoices(speed: 1.5)
        var places = Places(PlaybackScope(audio: audio))
        let theirs = PlaybackChoices(voiceID: "a voice of another device's", speed: 300, pitch: 0.8)
        let application = places.applying(SyncValueCoding.json(theirs), for: .speech)
        let both = PlaybackScope(speech: theirs, audio: audio)
        XCTAssertEqual(places.scopes(after: application), [both, both, both])
        XCTAssertTrue(places.keys(for: .speech).isSubset(of: application.appliedKeys))
        XCTAssertTrue(places.keys(for: .speech).isDisjoint(with: application.ownValues.keys))
        XCTAssertFalse(application.movesPackages, "no package moves for a folder's settings")

        places.library = application.library
        places.feed = application.feeds.feedsToChange.first ?? places.feed
        let again = places.applying(SyncValueCoding.json(theirs), for: .speech)
        XCTAssertEqual(again.library.folders, places.library.folders)
        XCTAssertTrue(again.feeds.isEmpty)

        let off = PlaybackScope(audio: audio)
        XCTAssertEqual(places.scopes(after: places.applying(.null, for: .speech)), [off, off, off])
    }

    /// A folder's settings go into the library with the rows, by no
    /// transition, which looks through the whole library on disk; a folder's
    /// new name does take one.
    func testAFoldersSettingsTakeNoTransition() {
        let places = Places(nil), start = places.library
        func moves(_ application: SyncApplication) -> SyncRowMerge.FolderMoves {
            SyncRowMerge.folderMoves(applying: application, start: start, current: start, added: [])
        }
        let faster = places.applying(.object(["speed": .integer(300)]), for: .speech)
        XCTAssertFalse(moves(faster).needTransition(from: start))
        let merge = SyncRowMerge.make(applying: faster, start: start, current: start, added: [])
        XCTAssertEqual(merge.library.folders.first?.playbackScope?.speech?.speed, 300)
        XCTAssertTrue(merge.appliedKeys(of: faster, failed: []).contains(.folder(start.folders[0].id, .speechPlayback)))

        let name = Fixtures.entry(.folder(start.folders[0].id, .name), .string("Talks"), wall: 5)
        let renamed = SyncMerge.apply(Fixtures.registers([name]), to: start, voices: nil)
        XCTAssertTrue(moves(renamed).needTransition(from: start))
    }

    /// A choice this TextMouth can't read leaves the place's own and is
    /// offered again; one it can read, with something of a later TextMouth's
    /// beside it, is taken without that, and is then the same value.
    func testALaterTextMouthsChoices() {
        let own = PlaybackScope(speech: PlaybackChoices(speed: 200))
        let places = Places(own)
        let unreadable = places.applying(.object(["speed": .string("brisk")]), for: .speech)
        XCTAssertEqual(places.scopes(after: unreadable), [own, own, own])
        XCTAssertTrue(places.keys(for: .speech).isDisjoint(with: unreadable.appliedKeys))

        let extended: JSONValue = .object(["speed": .integer(300), "volume": .number(0.5)])
        let taken = places.applying(extended, for: .speech)
        let known = PlaybackScope(speech: PlaybackChoices(speed: 300))
        XCTAssertEqual(places.scopes(after: taken), [known, known, known])
        for key in places.keys(for: .speech) {
            XCTAssertTrue(SyncValueCoding.isSame(extended, .object(["speed": .integer(300)]), for: key), key.text)
        }
    }

    /// Settings a later TextMouth saved on this device, which this one can't
    /// use, are not sent, are not taken for switched off, and are not replaced.
    func testSavedSettingsThatCantBeReadStay() throws {
        let before = Places(PlaybackScope(speech: PlaybackChoices(speed: 200))).projection
        let later = try JSONDecoder().decode(PlaybackScope.self, from: Data(#"{"speech":{"speed":"brisk"}}"#.utf8))
        var places = Places(nil)
        // The same places as recorded before: only their settings differ.
        let folderID = try XCTUnwrap(before.values.keys.compactMap(\.folderID).first)
        places.library.folders = [places.library.folders[0].withID(folderID)]
        places.library.folders[0].playbackScope = later
        places.library.readingList.playbackScope = later
        let now = SyncProjection.of(places.library, contents: [:])
        XCTAssertEqual(SyncMerge.changes(from: before, to: now, atLaunch: false), [:])

        let entries = [PlaybackPlace.folder(folderID), .readingList].map {
            Fixtures.entry(SyncPlaybackValues.key(of: $0, for: .speech), .object(["speed": .integer(300)]), wall: 5)
        }
        let application = SyncMerge.apply(Fixtures.registers(entries), to: places.library, voices: nil)
        XCTAssertTrue(application.appliedKeys.isDisjoint(with: entries.map(\.key)))
        XCTAssertEqual(application.library.folders.first?.playbackScope?.speech?.unreadable.fields["speed"], .string("brisk"))
        XCTAssertEqual(application.library.readingList.playbackScope?.speech?.unreadable.fields["speed"], .string("brisk"))
    }

    /// A folder another device removed stays removed when its settings were
    /// changed later still: they are no reason to have the folder.
    func testLaterSettingsDontBringARemovedFolderBack() {
        let places = Places(nil)
        let id = places.library.folders[0].id
        let application = SyncMerge.apply(
            Fixtures.registers([
                Fixtures.entry(.folder(id, .presence), .null, wall: 5),
                Fixtures.entry(.folder(id, .speechPlayback), .object(["speed": .integer(300)]), wall: 9),
            ]),
            to: places.library, voices: nil
        )
        XCTAssertEqual(application.library.folders, [])
    }

    // MARK: After the library's index was lost

    /// A library made again from the books' own files takes each folder's and
    /// the list's settings from what the sync remembers, the baseline or,
    /// without one, the store's entries, so the loss is not sent as every
    /// place's switched off.
    func testALibraryMadeAgainTakesTheSettingsBack() throws {
        let scope = PlaybackScope(speech: PlaybackChoices(speed: 300), audio: PlaybackChoices(speed: 1.5))
        let library = Places(scope).library
        let recorded = SyncProjection.of(library, contents: [:])
        let entries = recorded.values.map { Fixtures.entry($0.key, $0.value, wall: 1) }
        var baseline = SyncProjection()
        baseline.absorb(entries)
        let madeAgain = Fixtures.library(folders: [BookFolder(name: "Interviews")])
        let arranged = try XCTUnwrap(SyncProjection.arrangement(from: Fixtures.registers(entries)))

        for remembered in [baseline, arranged] {
            let restored = remembered.restoringArrangement(of: madeAgain, readingList: true)
            XCTAssertEqual(restored.folders.first?.id, library.folders[0].id)
            XCTAssertEqual(restored.folders.first?.playbackScope, scope)
            XCTAssertEqual(restored.readingList.playbackScope, scope)
            XCTAssertEqual(SyncMerge.changes(from: baseline, to: SyncProjection.of(restored, contents: [:]), atLaunch: true), [:])
        }
    }
}
