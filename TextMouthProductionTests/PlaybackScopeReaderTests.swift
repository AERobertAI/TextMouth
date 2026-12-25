import AVFoundation
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// A reader whose book lies in a feed, a folder, or the Reading List with a
/// voice, speed, and pitch of its own (FR23): what it plays at, where it
/// keeps what the listener changes, and what it says of that.
///
/// No book here has a file, so none is read or heard: a reader takes its
/// settings from its book's row and the library alone.
@MainActor
final class PlaybackScopeReaderTests: XCTestCase {
    private typealias Shelf = PlaybackScopeShelf

    // MARK: - What a Reader Plays At

    /// An open book plays at its folder's settings, and at the global one for
    /// each value the folder leaves unset. It follows the folder's changes at
    /// once, and the global settings again when the folder's are switched off.
    func testAnOpenBookFollowsItsFolder() throws {
        let shelf = try Shelf(self, scope: PlaybackScope(speech: PlaybackChoices(speed: 300)))
        let reader = shelf.open()
        XCTAssertEqual(reader.speechService.wordsPerMinute, 300)
        XCTAssertEqual(ReaderView.spokenSpeed(of: reader), "300 words per minute, set for the folder Fiction")
        XCTAssertEqual(reader.speechService.pitchMultiplier, 1.2, accuracy: 0.001, "the folder sets no pitch")

        shelf.library.setPlaybackScope(PlaybackScope(speech: PlaybackChoices(speed: 320, pitch: 0.8)), of: shelf.place)
        XCTAssertEqual(reader.speechService.wordsPerMinute, 320)
        XCTAssertEqual(reader.speechService.pitchMultiplier, 0.8, accuracy: 0.001)

        shelf.library.setPlaybackScope(nil, of: shelf.place)
        XCTAssertEqual(reader.speechService.wordsPerMinute, 180)
        XCTAssertEqual(ReaderView.spokenSpeed(of: reader), "180 words per minute")
        XCTAssertEqual(reader.speechService.pitchMultiplier, 1.2, accuracy: 0.001)
        XCTAssertEqual(reader.book.localVoiceSettings, PlaybackChoices(), "following a folder gives the book nothing of its own")
    }

    /// An audiobook takes its folder's audio speed and pitch, and none of the
    /// settings the folder has for books read aloud.
    func testAnAudiobookFollowsItsFoldersAudioSettings() throws {
        let shelf = try Shelf(self, .audio, scope: PlaybackScope(
            speech: PlaybackChoices(speed: 400, pitch: 2), audio: PlaybackChoices(speed: 1.5)
        ))
        let reader = shelf.open()
        XCTAssertEqual(reader.audioSpeed, 1.5)
        XCTAssertEqual(reader.audioPlaybackService.playbackSpeed, 1.5)
        XCTAssertEqual(reader.audioPitch, 0.9, "the folder sets no audio pitch")

        shelf.library.setPlaybackScope(PlaybackScope(audio: PlaybackChoices(speed: 2, pitch: 1.1)), of: shelf.place)
        XCTAssertEqual(reader.audioSpeed, 2)
        XCTAssertEqual(reader.audioPlaybackService.playbackSpeed, 2)
        XCTAssertEqual(reader.audioPitch, 1.1)
    }

    /// A change of the global settings leaves what the folder sets alone.
    func testAGlobalChangeLeavesTheFoldersSettingsInForce() throws {
        let shelf = try Shelf(self, .audio, scope: PlaybackScope(audio: PlaybackChoices(speed: 1.5)))
        let reader = shelf.open()
        shelf.settings.defaultAudioSpeed = 3
        shelf.settings.defaultAudioPitch = 1.3
        shelf.world.notifications.post(name: .speechSettingsChanged, object: nil)
        XCTAssertEqual(reader.audioSpeed, 1.5)
        XCTAssertEqual(reader.audioPitch, 1.3, "the pitch the folder leaves unset follows the global one")
    }

    /// The nearest place whose voice is installed gives the voice: one chosen
    /// on another device may not be here, and is passed over, not forgotten.
    func testAVoiceThatIsNotInstalledIsPassedOver() throws {
        let voice = try XCTUnwrap(AVSpeechSynthesisVoice.speechVoices().last, "This Mac has no voice")
        let shelf = try Shelf(self, scope: PlaybackScope(speech: PlaybackChoices(voiceID: voice.identifier)))
        let missing = PlaybackScope(speech: PlaybackChoices(voiceID: "com.textmouth.test.not-installed"))
        var inner = BookFolder(name: "Series", parentPath: "Fiction")
        inner.playbackScope = missing
        shelf.library.library.folders.append(inner)
        let book = shelf.add("Inner Book", in: "Fiction/Series")

        let reader = shelf.open(book)
        XCTAssertEqual(reader.chosenVoice?.identifier, voice.identifier)
        XCTAssertEqual(reader.speechService.currentVoice?.identifier, voice.identifier)
        XCTAssertEqual(shelf.library.playbackScope(of: .folder(inner.id)), missing)
    }

    /// The Reading List's settings count while the book is read from the
    /// list, before its folder's, and no longer once it leaves the list.
    func testTheReadingListsSettingsCountWhileTheBookIsReadFromIt() throws {
        let shelf = try Shelf(self, scope: PlaybackScope(speech: PlaybackChoices(speed: 250)))
        let library = shelf.library
        library.library.readingList = ReadingList(bookIDs: [shelf.book.id])
        library.setPlaybackScope(PlaybackScope(speech: PlaybackChoices(speed: 350)), of: .readingList)
        let elsewhere = shelf.open()
        XCTAssertEqual(elsewhere.speechService.wordsPerMinute, 250, "opened from its folder, not from the list")
        elsewhere.close()

        let requests = ReadingListOpenRequests()
        requests.request(for: shelf.book.id)
        let reader = shelf.open(requests: requests)
        XCTAssertTrue(reader.isOpenedFromReadingList)
        XCTAssertEqual(reader.speechService.wordsPerMinute, 350)
        XCTAssertEqual(ReaderView.spokenSpeed(of: reader), "350 words per minute, set for the Reading List")
        let recorder = recordingAnnouncements { reader.stepSpeed(forward: true) }
        XCTAssertEqual(recorder.announcements.map(\.message), ["375 words per minute, for the Reading List"])
        XCTAssertEqual(library.playbackScope(of: .readingList)?.speech?.speed, 375)

        library.removeFromReadingList([shelf.book.id])
        XCTAssertEqual(reader.speechService.wordsPerMinute, 250, "its folder's again")
    }

    /// A book moved to another folder takes that folder's settings at once.
    func testAMovedBookTakesTheNewFoldersSettings() throws {
        let shelf = try Shelf(self, scope: PlaybackScope(speech: PlaybackChoices(speed: 300)))
        var other = BookFolder(name: "Essays", parentPath: "")
        other.playbackScope = PlaybackScope(speech: PlaybackChoices(speed: 220))
        shelf.library.library.folders.append(other)
        let reader = shelf.open()

        shelf.library.library.books[0].folderPath = "Essays"
        XCTAssertEqual(reader.speechService.wordsPerMinute, 220)
        shelf.library.library.books[0].folderPath = ""
        XCTAssertEqual(reader.speechService.wordsPerMinute, 180, "the top of the library has only the global settings")
    }

    /// A folder renamed while a recording in it is open changes nothing the
    /// recording plays at, not even for a moment, and its new name is said
    /// from then on.
    func testAFoldersRenameChangesNothingThatPlays() throws {
        let shelf = try Shelf(self, .audio, scope: PlaybackScope(audio: PlaybackChoices(speed: 1.5, pitch: 1)))
        let reader = shelf.open()
        var changes: [Double] = []
        let listening = [reader.$audioSpeed, reader.$audioPitch].map { value in
            value.dropFirst().sink { changes.append($0) }
        }
        defer { listening.forEach { $0.cancel() } }

        // In one change, as the library makes it: the folder's row and its
        // books' paths together.
        var renamed = shelf.library.library
        try renamed.renameFolderThrowing(id: renamed.folders[0].id, to: "Novels")
        shelf.library.library = renamed

        XCTAssertEqual(changes, [], "the global settings were in force for a moment")
        XCTAssertEqual(reader.book.folderPath, "Novels")
        XCTAssertEqual(ReaderView.spokenSpeed(of: reader), "1.5 times speed, set for the folder Novels")
    }

    /// A book whose folder has no row, as when a later TextMouth saved one
    /// this version can't read, follows the Reading List it is read from.
    func testABookInAFolderWithoutARowFollowsTheReadingList() throws {
        let shelf = try Shelf(self, scope: PlaybackScope(speech: PlaybackChoices(speed: 250)))
        let stray = shelf.add("Stray", in: "Elsewhere")
        shelf.library.library.readingList = ReadingList(bookIDs: [stray.id])
        shelf.library.setPlaybackScope(PlaybackScope(speech: PlaybackChoices(speed: 350)), of: .readingList)
        let requests = ReadingListOpenRequests()
        requests.request(for: stray.id)
        let reader = shelf.open(stray, requests: requests)
        XCTAssertEqual(reader.speechService.wordsPerMinute, 350)

        shelf.library.setPlaybackScope(PlaybackScope(speech: PlaybackChoices(speed: 400)), of: .readingList)
        XCTAssertEqual(reader.speechService.wordsPerMinute, 400)
        shelf.library.setPlaybackScope(nil, of: .readingList)
        XCTAssertEqual(reader.speechService.wordsPerMinute, 180)
    }

    // MARK: - What the Listener Changes

    /// The speed keys and the pitch change the folder's settings, not the
    /// book's: every open book of the folder follows, one elsewhere does not,
    /// and VoiceOver names the folder after the new value.
    func testChangesWhileReadingAreTheFolders() throws {
        let shelf = try Shelf(self, scope: PlaybackScope(speech: PlaybackChoices(speed: 250)))
        let reader = shelf.open()
        let neighbor = shelf.open(shelf.add("Neighbor", in: "Fiction"))
        let elsewhere = shelf.open(shelf.add("Elsewhere", in: ""))
        elsewhere.speechService.setSpeedRealtime(180)

        let recorder = recordingAnnouncements {
            reader.stepSpeed(forward: true)
            reader.adjustPitch(to: 1.4)
        }

        XCTAssertEqual(recorder.announcements.map(\.message), [
            "275 words per minute, for the folder Fiction", "Pitch 1.4, for the folder Fiction",
        ])
        let kept = try XCTUnwrap(shelf.library.playbackScope(of: shelf.place)?.speech)
        XCTAssertEqual(kept.speed, 275)
        XCTAssertEqual(try XCTUnwrap(kept.pitch), 1.4, accuracy: 0.001)
        XCTAssertEqual(neighbor.speechService.wordsPerMinute, 275)
        XCTAssertEqual(neighbor.speechService.pitchMultiplier, 1.4, accuracy: 0.001)
        XCTAssertEqual(elsewhere.speechService.wordsPerMinute, 180)
        XCTAssertTrue(shelf.library.library.books.allSatisfy(\.localVoiceSettings.isEmpty), "no book was given a speed")
    }

    /// A voice chosen while reading is the folder's too.
    func testAVoiceChosenWhileReadingIsTheFolders() throws {
        let shelf = try Shelf(self, scope: PlaybackScope(speech: PlaybackChoices()))
        let reader = shelf.open()
        let current = reader.speechService.currentVoice?.identifier
        guard let voice = AVSpeechSynthesisVoice.speechVoices().first(where: { $0.identifier != current }) else {
            throw XCTSkip("Choosing another voice needs a second installed voice")
        }
        let recorder = recordingAnnouncements { reader.setLocalVoice(voice) }
        XCTAssertEqual(recorder.announcements.map(\.message), ["Voice changed to \(voice.name), for the folder Fiction"])
        XCTAssertEqual(shelf.library.playbackScope(of: shelf.place)?.speech?.voiceID, voice.identifier)
        XCTAssertEqual(reader.speechService.currentVoice?.identifier, voice.identifier)
        XCTAssertNil(reader.book.localVoiceID)
    }

    /// An audiobook's speed and pitch change the folder's audio settings.
    func testAnAudiobooksChangesAreItsFolders() throws {
        let shelf = try Shelf(self, .audio, scope: PlaybackScope(audio: PlaybackChoices()))
        let reader = shelf.open()
        XCTAssertEqual(reader.audioSpeed, 1.2, "switched on with nothing set, the global speed plays on")
        let recorder = recordingAnnouncements {
            reader.stepSpeed(forward: true)
            reader.setAudioPitch(1.1)
        }
        XCTAssertEqual(recorder.announcements.map(\.message), [
            "1.3 times speed, for the folder Fiction", "1.1 times pitch, for the folder Fiction",
        ])
        XCTAssertEqual(shelf.library.playbackScope(of: shelf.place), PlaybackScope(audio: PlaybackChoices(speed: 1.3, pitch: 1.1)))
        XCTAssertEqual(reader.audioPlaybackService.playbackSpeed, 1.3)
    }

    /// A feed's item changes its feed's settings.
    func testAnEpisodesSpeedIsItsFeeds() throws {
        let world = try FeedTestWorld(self, label: "PlaybackScopeReaderFeed")
        let record = FeedRecordTests.record(itemCount: 1, folderID: world.bookFolder.id)
        world.center.store.add(record)
        let place = PlaybackPlace.feed(record.feed.id)
        world.library.setPlaybackScope(PlaybackScope(audio: PlaybackChoices(speed: 1.5)), of: place)
        let reader = try openEpisode(of: record, in: world)

        XCTAssertEqual(reader.audioSpeed, 1.5)
        let recorder = recordingAnnouncements { reader.stepSpeed(forward: true) }
        XCTAssertEqual(recorder.announcements.map(\.message), ["1.6 times speed, for this feed"])
        XCTAssertEqual(world.library.playbackScope(of: place)?.audio?.speed, 1.6)
    }

    /// An episode opened before its feed's record is read, as TextMouth opens,
    /// has the feed's speed at once, and a change made then is the feed's once
    /// the record is read (FU82).
    func testAChangeMadeBeforeTheFeedIsReadGoesToTheFeed() async throws {
        let launch = try UnreadFeed(self, remembered: true)
        let reader = launch.reader
        XCTAssertEqual(reader.audioSpeed, 1.5)
        let recorder = recordingAnnouncements { reader.stepSpeed(forward: true) }
        XCTAssertEqual(recorder.announcements.map(\.message), ["1.6 times speed, for this feed"])
        // Saved with the book until the feed can take it.
        XCTAssertEqual(launch.ownSpeed, 1.6)

        await launch.readRecords()
        XCTAssertEqual(launch.feedSpeed, 1.6)
        XCTAssertNil(launch.ownSpeed)
        XCTAssertEqual(reader.audioSpeed, 1.6)
        XCTAssertTrue(launch.world.library.playbackScopes.pending.isEmpty)
    }

    /// The same when the device remembers nothing of the feed, as when another
    /// Mac gave it settings while TextMouth was closed.
    func testAChangeMadeWithNothingRememberedGoesToTheFeed() async throws {
        let launch = try UnreadFeed(self, remembered: false)
        launch.reader.stepSpeed(forward: true)
        let changed = launch.reader.audioSpeed

        await launch.readRecords()
        XCTAssertEqual(launch.feedSpeed, changed)
        XCTAssertNil(launch.ownSpeed)
    }

    /// TextMouth quit before the record was read: the next launch gives the
    /// feed the change.
    func testAChangeWaitingAtAQuitIsPlacedAtTheNextLaunch() async throws {
        let launch = try UnreadFeed(self, remembered: true)
        launch.reader.stepSpeed(forward: true)
        launch.reader.close()

        let next = LibraryViewModel(initializeServices: false)
        next.library = launch.world.library.library
        next.feedEngine = launch.world.engine(self, on: launch.world.environment)
        await next.feeds.store.load()
        await next.playbackScopes.settlePending()

        XCTAssertEqual(next.playbackScope(of: launch.place)?.audio?.speed, 1.6)
        XCTAssertEqual(next.library.books.map(\.localWPM), [nil])
    }

    /// A book changed again, or reset, before the record is read keeps what
    /// it has then, and the feed is left alone.
    func testAResetBeforeTheFeedIsReadForgetsTheWaitingChange() async throws {
        let launch = try UnreadFeed(self, remembered: true)
        launch.reader.stepSpeed(forward: true)
        launch.reader.resetToGlobalSettings()

        await launch.readRecords()
        XCTAssertEqual(launch.feedSpeed, 1.5)
        XCTAssertNil(launch.ownSpeed)
        XCTAssertTrue(launch.world.library.playbackScopes.pending.isEmpty)
    }

    /// A launch that has read the library and no feed record: an episode of a
    /// feed that plays at 1.5, open in a reader.
    private struct UnreadFeed {
        let world: FeedTestWorld
        let place: PlaybackPlace
        let reader: ReaderViewModel

        /// - Parameter remembered: Whether the device kept what counts of the
        ///   feed from the last launch.
        @MainActor
        init(_ test: PlaybackScopeReaderTests, remembered: Bool) throws {
            world = try FeedTestWorld(test, label: "PlaybackScopeReaderUnread")
            var record = FeedRecordTests.record(itemCount: 1, folderID: world.bookFolder.id)
            record.feed.playbackScope = PlaybackScope(audio: PlaybackChoices(speed: 1.5))
            place = .feed(record.feed.id)
            // Written as an earlier launch left it, and not read by this one.
            let folder = world.center.store.location.currentFolder()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FeedRecordCoding.encoder().encode(record)
                .write(to: FeedPaths.recordFile(of: record.feed.id, in: folder))
            if remembered {
                let kept = PlaybackFeedPlaces(
                    feeds: [record.feed.id: PlaybackPlaces.FeedPlace(record.feed)], idsByFolderID: [:]
                )
                PlaybackFeedPlaces.preference.write(kept, to: world.preferences)
            }
            reader = try test.openEpisode(of: record, in: world)
        }

        /// The speed the episode's row keeps of its own.
        @MainActor var ownSpeed: Double? { world.library.library.books.first?.localWPM }

        /// The speed the feed's record keeps.
        @MainActor var feedSpeed: Double? { world.library.playbackScope(of: place)?.audio?.speed }

        /// Reads the feed records and places what waited for them.
        @MainActor
        func readRecords() async {
            await world.center.store.load()
            await world.library.playbackScopes.settlePending()
        }
    }

    /// A book that keeps any setting of its own plays at it and changes
    /// itself alone, and says so; the folder's pitch still counts for it.
    func testABookWithItsOwnSettingsChangesItselfAlone() throws {
        let scope = PlaybackScope(speech: PlaybackChoices(speed: 250, pitch: 0.8))
        let shelf = try Shelf(self, scope: scope)
        shelf.library.library.books[0].localWPM = 310
        let reader = shelf.open()
        XCTAssertEqual(reader.speechService.wordsPerMinute, 310)
        XCTAssertEqual(ReaderView.spokenSpeed(of: reader), "310 words per minute, book-specific speed")
        XCTAssertEqual(reader.speechService.pitchMultiplier, 0.8, accuracy: 0.001)

        let recorder = recordingAnnouncements {
            reader.stepSpeed(forward: false)
            reader.adjustPitch(to: 1)
        }
        XCTAssertEqual(recorder.announcements.map(\.message), [
            "285 words per minute, for this book only", "Pitch 1.0, for this book only",
        ])
        XCTAssertEqual(shelf.library.library.books[0].localVoiceSettings, PlaybackChoices(speed: 285, pitch: 1))
        XCTAssertEqual(shelf.library.playbackScope(of: shelf.place), scope)
    }

    /// With no place around the book, a change is the book's, and VoiceOver
    /// says no more than it did before there were places.
    func testWithNoPlaceTheChangeIsTheBooks() throws {
        let shelf = try Shelf(self, .audio, scope: PlaybackScope(speech: PlaybackChoices(speed: 300)))
        let reader = shelf.open()
        let recorder = recordingAnnouncements { reader.stepSpeed(forward: true) }
        XCTAssertEqual(recorder.announcements.map(\.message), ["1.3 times speed"], "the folder's settings are for books read aloud")
        XCTAssertEqual(shelf.library.library.books[0].localWPM, 1.3)
    }

    // MARK: - The Book's Own Switch, Reset, and Save to Global

    /// Turning on the book's switch gives it what it plays at now; turning it
    /// off lets it follow its folder again. The folder keeps its settings.
    func testTheBooksSwitchCopiesWhatPlaysAndLetsGoOfIt() throws {
        for (format, scope, own, changed) in [
            (.txt, PlaybackScope(speech: PlaybackChoices(speed: 250)), 250, PlaybackScope(speech: PlaybackChoices(speed: 275))),
            (.audio, PlaybackScope(audio: PlaybackChoices(speed: 1.5)), 1.5, PlaybackScope(audio: PlaybackChoices(speed: 2))),
        ] as [(BookFormat, PlaybackScope, Double, PlaybackScope)] {
            let shelf = try Shelf(self, format, scope: scope)
            let reader = shelf.open()
            XCTAssertFalse(reader.keepsOwnPlayback)

            reader.keepsOwnPlayback = true
            XCTAssertEqual(shelf.library.library.books[0].localWPM, own, "\(format)")
            XCTAssertNotNil(shelf.library.library.books[0].localPitch, "\(format): the pitch heard is the book's too")
            XCTAssertNil(reader.playbackOwner, "\(format)")
            shelf.library.setPlaybackScope(changed, of: shelf.place)
            XCTAssertEqual(Self.speed(of: reader), own, "\(format): the book keeps its own")

            reader.keepsOwnPlayback = false
            XCTAssertTrue(shelf.library.library.books[0].localVoiceSettings.isEmpty, "\(format)")
            XCTAssertEqual(Self.speed(of: reader), format == .audio ? 2 : 275, "\(format)")
            XCTAssertEqual(shelf.library.playbackScope(of: shelf.place), changed, "\(format)")
        }
    }

    /// Save to Global Settings copies what the listener hears, the folder's
    /// settings included.
    func testSaveToGlobalCopiesTheFoldersSettings() throws {
        let shelf = try Shelf(self, scope: PlaybackScope(speech: PlaybackChoices(speed: 250)))
        let reader = shelf.open()
        XCTAssertTrue(reader.canSaveSettingsToGlobal)
        recordingAnnouncements { reader.saveSettingsToGlobal() }
        XCTAssertEqual(shelf.settings.wordsPerMinute, 250)
        XCTAssertEqual(shelf.settings.pitchMultiplier, 1.2, accuracy: 0.001, "neither the book nor the folder sets a pitch")
    }

    // MARK: - Fixtures

    /// A reader of the first item of `record`'s feed, an audio episode added
    /// to `world`'s library, closed as the test ends.
    fileprivate func openEpisode(of record: FeedRecord, in world: FeedTestWorld) throws -> ReaderViewModel {
        var episode = Shelf.book("Episode", .audio, in: "")
        episode.feedLink = FeedBookLink(feedID: record.feed.id, itemID: record.items[0].id)
        world.library.library.books.append(episode)
        let reader = ReaderViewModel(
            book: episode, libraryViewModel: world.library, settingsViewModel: try makeIsolatedSettings("PlaybackScopeReaderFeed"),
            notificationCenter: NotificationCenter(), sleepTimer: SleepTimerService()
        )
        addTeardownBlock { reader.close() }
        return reader
    }

    /// The speed `reader` plays at, in its book's own unit.
    private static func speed(of reader: ReaderViewModel) -> Double {
        reader.isAudioBook ? reader.audioSpeed : reader.speechService.wordsPerMinute
    }
}
