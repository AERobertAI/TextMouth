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

    /// A change made in an episode before the feeds' records are read, as
    /// TextMouth opens, is the feed's at once (FU82): every episode of it
    /// follows, the reader says so, and the read of the records keeps it.
    func testAChangeMadeBeforeTheFeedsAreReadIsTheFeeds() async throws {
        let launch = try UnreadFeed(self, remembered: true)
        let reader = try openEpisode(of: launch.record, in: launch.world)
        let other = try openEpisode(of: launch.record, in: launch.world)
        XCTAssertEqual(reader.audioSpeed, 1.5)
        XCTAssertNil(launch.speed, "read before anything asked for it")

        let recorder = recordingAnnouncements { reader.stepSpeed(forward: true) }
        XCTAssertEqual(recorder.announcements.map(\.message), ["1.6 times speed, for this feed"])
        XCTAssertEqual(ReaderView.spokenSpeed(of: reader), "1.6 times speed, set for the feed The Tactile Atlas")
        XCTAssertFalse(reader.keepsOwnPlayback)
        XCTAssertEqual(other.audioSpeed, 1.6)
        XCTAssertEqual(launch.speed, 1.6)

        // The record on disk still has the speed from before.
        await launch.store.load()
        XCTAssertEqual(launch.speed, 1.6)
        await launch.store.flush()
        XCTAssertEqual(launch.speedOnDisk, 1.6)
        XCTAssertEqual(launch.world.library.library.books.map(\.localWPM), [nil, nil])
    }

    /// The same when the device remembers nothing of the feed, as when another
    /// Mac gave it settings in a library that both use.
    func testAChangeMadeWithNothingRememberedIsTheFeeds() throws {
        let launch = try UnreadFeed(self, remembered: false)
        let reader = try openEpisode(of: launch.record, in: launch.world)
        XCTAssertTrue(reader.playbackLayers.isEmpty)
        let recorder = recordingAnnouncements { reader.setAudioSpeed(2) }
        XCTAssertEqual(recorder.announcements.map(\.message), ["2.0 times speed, for this feed"])
        XCTAssertEqual(launch.speed, 2)
        XCTAssertEqual(reader.audioSpeed, 2)
        XCTAssertNil(reader.book.localWPM)
    }

    /// The device remembers settings of the feed that were switched off since,
    /// on another one: the episode keeps the change, and plays at it.
    func testAChangeWhereTheFeedsSettingsWereSwitchedOffIsPlayed() throws {
        let launch = try UnreadFeed(self, remembered: true, isSwitchedOff: true)
        let reader = try openEpisode(of: launch.record, in: launch.world)
        XCTAssertEqual(reader.audioSpeed, 1.5)
        let recorder = recordingAnnouncements { reader.setAudioSpeed(2) }
        XCTAssertEqual(recorder.announcements.map(\.message), ["2.0 times speed"])
        XCTAssertEqual(reader.audioSpeed, 2)
        XCTAssertEqual(launch.world.library.library.books.map(\.localWPM), [2])
        XCTAssertNil(launch.speed)
    }

    /// An episode with settings of its own changes those, and no record is
    /// read for it.
    func testAnEpisodeWithItsOwnSpeedAsksNoFeed() throws {
        let launch = try UnreadFeed(self, remembered: true)
        let reader = try openEpisode(of: launch.record, in: launch.world, speed: 1.1)
        let recorder = recordingAnnouncements { reader.setAudioSpeed(1.2) }
        XCTAssertEqual(recorder.announcements.map(\.message), ["1.2 times speed, for this book only"])
        XCTAssertNil(launch.store.record(of: launch.record.feed.id))
    }

    /// A record that can't be read, such as one only in the cloud, can keep
    /// nothing, so the episode keeps the change, and VoiceOver says so.
    func testAnEpisodeWhoseFeedCantBeReadKeepsItsOwnChange() throws {
        let launch = try UnreadFeed(self, remembered: true)
        try FileManager.default.removeItem(at: launch.file)
        let reader = try openEpisode(of: launch.record, in: launch.world)
        XCTAssertEqual(reader.audioSpeed, 1.5)
        let recorder = recordingAnnouncements { reader.stepSpeed(forward: true) }
        XCTAssertEqual(recorder.announcements.map(\.message), ["1.6 times speed, for this book only"])
        XCTAssertTrue(reader.keepsOwnPlayback)
        XCTAssertEqual(launch.world.library.library.books.map(\.localWPM), [1.6])
    }

    /// A launch that hasn't read the feeds' records yet: one feed, whose
    /// record on disk says 1.5 times speed.
    @MainActor
    private struct UnreadFeed {
        let world: FeedTestWorld
        let record: FeedRecord
        /// The record's file.
        let file: URL

        var store: FeedStore { world.center.store }
        /// The speed the feed has in the store; nil while its record isn't read.
        var speed: Double? { store.record(of: record.feed.id)?.feed.playbackScope?.audio?.speed }
        /// The speed the feed's record has on disk.
        var speedOnDisk: Double? {
            FeedStore.readRecords(in: world.recordsFolder).records[record.feed.id]?.feed.playbackScope?.audio?.speed
        }

        /// - Parameters:
        ///   - remembered: Whether the device kept what counts of the feed
        ///     from the last launch.
        ///   - isSwitchedOff: Whether the record on disk has no settings any more.
        init(_ test: XCTestCase, remembered: Bool, isSwitchedOff: Bool = false) throws {
            world = try FeedTestWorld(test, label: "PlaybackScopeReaderUnread")
            var record = FeedRecordTests.record(itemCount: 1, folderID: world.bookFolder.id)
            record.feed.playbackScope = PlaybackScope(audio: PlaybackChoices(speed: 1.5))
            self.record = record
            file = FeedPaths.recordFile(of: record.feed.id, in: world.recordsFolder)
            try FileManager.default.createDirectory(at: world.recordsFolder, withIntermediateDirectories: true)
            var saved = record
            if isSwitchedOff { saved.feed.playbackScope = nil }
            try FeedRecordCoding.encoder().encode(saved).write(to: file)
            guard remembered else { return }
            let kept = PlaybackFeedPlaces(feeds: [record.feed.id: PlaybackPlaces.FeedPlace(record.feed)], idsByFolderID: [:])
            PlaybackFeedPlaces.preference.write(kept, to: world.preferences)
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
    /// to `world`'s library with `speed` of its own, closed as the test ends.
    private func openEpisode(of record: FeedRecord, in world: FeedTestWorld, speed: Double? = nil) throws -> ReaderViewModel {
        var episode = Shelf.book("Episode", .audio, in: "")
        episode.localWPM = speed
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
