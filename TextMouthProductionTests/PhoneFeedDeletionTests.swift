import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthFeeds

/// Deleting an episode that a reader has open, on the iPhone (B162, B184). Nothing there closes a book that has played, so
/// each deletion closes the episode's reader itself, which saves the listener's place, and the episode goes. One being
/// transcribed or exported is refused first, with its reader left open. The question before a deletion says that the
/// episode playing stops.
///
/// The rule that deletes downloads after playing closes the reader of the episode heard last as well, once nothing is left
/// to hear in it and its screen is left (B206).
///
/// For the commands a stand-in has the episode open, since `PhoneSessionTests` closes the session's real readers; the rule
/// works on a real session, reader, and navigation. Against a stub server; nothing is heard, and nothing goes to the Trash.
@MainActor
final class PhoneFeedDeletionTests: XCTestCase {
    // MARK: - Each Command

    /// Delete Download on the episode's row, once its question is confirmed. One being transcribed or exported is refused
    /// without a question. The package it leaves keeps the place saved as the reader closed.
    func testDeleteDownloadClosesTheReader() async throws {
        let episode = try await deletingAnOpenEpisode("PhoneDeleteDownload", refusal: Self.feedsRefusal) { episode in
            try episode.perform(.deleteDownload)
            let question = episode.presenter.confirmation
            if let question { episode.presenter.confirm(question, in: episode.context) }
            let refusal = episode.takeRefusal()
            XCTAssertEqual(question == nil, refusal != nil, "It asked about a download that stays, or closed one unasked")
            return refusal
        }
        XCTAssertEqual(episode.keptPlace, OpenEpisode.place.characterOffset)
    }

    /// Delete Episode…, once its question is confirmed, takes the episode off its feed's list, and its place with it.
    func testDeleteEpisodeClosesTheReader() async throws {
        let episode = try await deletingAnOpenEpisode("PhoneDeleteEpisode", refusal: Self.feedsRefusal) { episode in
            try episode.perform(.deleteItem)
            episode.presenter.confirm(try XCTUnwrap(episode.presenter.confirmation), in: episode.context)
            return episode.takeRefusal()
        }
        XCTAssertNil(episode.keptPlace)
        XCTAssertFalse(episode.world.center.listedItems(of: episode.feed.id).contains { $0.id == OpenEpisode.itemID })
    }

    /// Delete Feed…, once its question is confirmed, deletes the feed the episode came from.
    func testDeleteFeedClosesTheReader() async throws {
        let episode = try await deletingAnOpenEpisode("PhoneDeleteFeed", refusal: { use, episode in
            FeedWording.deleteFeedRefused(
                .downloadInUse(title: episode.book.title, use: use), title: episode.feed.title,
                mode: episode.world.library.removalPreferences.deletionMode
            )
        }, delete: { episode in
            await episode.presenter.deleteFeed(episode.feed.id, in: episode.context)?.value
            return episode.takeRefusal()
        })
        XCTAssertNil(episode.world.center.store.record(of: episode.feed.id))
    }

    /// Edit Mode's Remove, once its question is confirmed, deletes a checked episode's download as its row does.
    func testEditModesRemoveClosesTheReader() async throws {
        let episode = try await deletingAnOpenEpisode("PhoneRemoveChecked", refusal: { use, episode in
            use == .transcribing
                ? TranscriptionError.busy(episode.book.title).localizedDescription
                : TextEncodingWording.exportingRefusal(bookTitle: episode.book.title)
        }, delete: { episode in
            let library = episode.world.library
            let folder = try XCTUnwrap(library.feedFolderPath(forFolderID: episode.feed.folderID))
            let rows = PhoneLibraryFixture.rows(
                of: library, at: LibraryLocation(category: .folders, folderPath: folder), transcribedBooks: .shared
            )
            rows.toggleEditing(selecting: episode.book.id)
            let question = rows.removalQuestion(for: try XCTUnwrap(rows.editBar?.selected), syncIsOn: false)
            return rows.removeConfirmed(question, syncIsOn: false) {
                library.removeBooksAndDeleteReturningOutcome($0)
            }.failureMessage
        })
        XCTAssertEqual(episode.keptPlace, OpenEpisode.place.characterOffset)
    }

    /// The Library's removal of the episode's own row, Command-Delete, deletes its download as Delete Download does (B162).
    func testCommandDeleteClosesTheReader() async throws {
        let episode = try await deletingAnOpenEpisode("PhoneRemoveByKey", refusal: { use, episode in
            let why = FeedDownloadInUseError(title: episode.book.title, use: use).localizedDescription
            return RemovalMode.keepFiles.failureMessage(["\(episode.book.title): \(why)"])
        }, delete: { episode in
            episode.world.library.removeBooksAndDeleteReturningOutcome([episode.book]).failureMessage
        })
        XCTAssertEqual(episode.keptPlace, OpenEpisode.place.characterOffset)
    }

    // MARK: - A Feed Whose Deletion Waits

    /// Delete Feed… waits for the imports under way. An episode opened during that wait closes too, before its files go.
    func testAnEpisodeOpenedWhileItsFeedWaitsToGoClosesToo() async throws {
        let episode = try await OpenEpisode(self, label: "PhoneDeleteFeedWaiting")
        let center = episode.world.center
        let imports = await episode.world.holdImports(self)
        let deletion = Task { try await center.deleteFeed(episode.feed.id) }
        await waitFor("Delete Feed… waits for the imports") { center.downloads.isClosed(episode.feed.id) }
        XCTAssertEqual(episode.closings, 1, "the episode played on while its feed waited to go")

        episode.open()
        imports.release()
        _ = try await deletion.value

        XCTAssertEqual(episode.closings, 2)
        XCTAssertNil(center.store.record(of: episode.feed.id))
    }

    /// A feed deleted on another device stays here while an episode of it is open, whose reader is left alone: the listener
    /// asked for nothing here.
    func testAFeedDeletedOnAnotherDeviceWaitsForTheReader() async throws {
        let episode = try await OpenEpisode(self, label: "PhoneDeleteFeedElsewhere")
        do {
            _ = try await episode.world.center.deleteFeed(episode.feed.id, fromSync: true)
            XCTFail("another device's deletion took the episode being read")
        } catch {
            XCTAssertEqual(error, .downloadInUse(title: episode.book.title, use: .openInReader))
        }
        XCTAssertEqual(episode.closings, 0)
        XCTAssertNotNil(episode.world.library.bookByID(episode.book.id))
    }

    // MARK: - A Download Being Converted

    /// Delete Download, Delete Episode…, and Delete Feed… stop the conversion of the audio of an episode that isn't open
    /// before its files go (FU81), and the two that ask say so.
    func testEachDeletionStopsTheConversionFirst() async throws {
        let commands: [(name: String, run: @MainActor (OpenEpisode) throws -> Void)] = [
            ("Delete Download", { try $0.perform(.deleteDownload) }),
            ("Delete Episode…", { episode in
                try episode.perform(.deleteItem)
                let question = try XCTUnwrap(episode.presenter.confirmation)
                XCTAssertTrue(question.message.hasSuffix(" The conversion of its audio stops."), question.message)
                episode.presenter.confirm(question, in: episode.context)
            }),
            ("Delete Feed…", { episode in
                let question = try XCTUnwrap(episode.presenter.deleteFeedConfirmation(for: episode.feed.id, in: episode.context))
                XCTAssertTrue(question.message.hasSuffix(" The conversion of its audio stops."), question.message)
                episode.presenter.confirm(question, in: episode.context)
            }),
        ]
        for (name, run) in commands {
            let episode = try await OpenEpisode(self, label: "PhoneDeleteConverting")
            let library = episode.world.library
            library.openBookIDs = []
            var wasListed: Bool?
            await startConversionUntilCancelled(of: episode.book, in: library) {
                wasListed = library.bookByID(episode.book.id) != nil
            }

            try run(episode)

            await waitFor("\(name) deletes the episode") { library.bookByID(episode.book.id) == nil }
            XCTAssertEqual(wasListed, true, "\(name): the episode went before its conversion had ended")
            XCTAssertNil(episode.takeRefusal(), name)
        }
    }

    /// A deletion waits while a conversion ends, and the Trash setting can change meanwhile. Files that were to go to the
    /// Trash then stay, rather than go for good, and an alert says why.
    func testNoDeletionTakesForGoodWhatWasToGoToTheTrash() async throws {
        let service = ConfigService.shared
        let setting = service.config.moveToTrashInsteadOfDeleting
        defer { service.config.moveToTrashInsteadOfDeleting = setting }
        let commands: [(name: String, run: @MainActor (OpenEpisode) throws -> Void)] = [
            ("Delete Download", { try $0.perform(.deleteDownload) }),
            ("Delete Episode…", { episode in
                try episode.perform(.deleteItem)
                episode.presenter.confirm(try XCTUnwrap(episode.presenter.confirmation), in: episode.context)
            }),
            ("Delete Feed…", { episode in
                let question = try XCTUnwrap(episode.presenter.deleteFeedConfirmation(for: episode.feed.id, in: episode.context))
                episode.presenter.confirm(question, in: episode.context)
            }),
        ]
        for (name, run) in commands {
            let episode = try await OpenEpisode(self, label: "PhoneDeleteTrashChanges")
            let library = episode.world.library
            library.openBookIDs = []
            service.config.moveToTrashInsteadOfDeleting = true
            await startConversionUntilCancelled(of: episode.book, in: library) { service.config.moveToTrashInsteadOfDeleting = false }

            try run(episode)

            await waitFor("\(name) is refused") { episode.presenter.notice != nil }
            XCTAssertEqual(episode.takeRefusal(), RemovalText.libraryChanged, name)
            XCTAssertNotNil(library.bookByID(episode.book.id), name)
            XCTAssertTrue(FileManager.default.fileExists(atPath: episode.book.filePath), name)
        }
    }

    /// Delete Feed… waits for the imports under way too, and a Trash setting changed during that wait keeps the feed as well.
    func testDeleteFeedAsksOfTheTrashAgainAfterTheImports() async throws {
        let service = ConfigService.shared
        let setting = service.config.moveToTrashInsteadOfDeleting
        defer { service.config.moveToTrashInsteadOfDeleting = setting }
        service.config.moveToTrashInsteadOfDeleting = true
        let episode = try await OpenEpisode(self, label: "PhoneDeleteFeedTrashChanges")
        let center = episode.world.center
        let imports = await episode.world.holdImports(self)
        let question = try XCTUnwrap(episode.presenter.deleteFeedConfirmation(for: episode.feed.id, in: episode.context))
        episode.presenter.confirm(question, in: episode.context)
        await waitFor("Delete Feed… waits for the imports") { center.downloads.isClosed(episode.feed.id) }

        service.config.moveToTrashInsteadOfDeleting = false
        imports.release()

        await waitFor("the refusal") { episode.presenter.notice != nil }
        XCTAssertEqual(episode.takeRefusal(), RemovalText.libraryChanged)
        XCTAssertNotNil(center.store.record(of: episode.feed.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: episode.book.filePath))
    }

    // MARK: - The Questions

    /// Delete Download asks, as the other removals do, while the episode is open or plays, and nothing closes or goes before
    /// the answer. Of an episode that is neither it asks nothing.
    func testDeleteDownloadAsksOnlyWhileTheEpisodeIsOpen() async throws {
        let episode = try await OpenEpisode(self, label: "PhoneDeleteDownloadAsks")
        let (library, presenter, title) = (episode.world.library, episode.presenter, episode.book.title)

        try episode.perform(.deleteDownload)
        let question = try XCTUnwrap(presenter.confirmation, "The open episode's download was deleted unasked")
        XCTAssertEqual(question.title, "Delete Download?")
        XCTAssertEqual(question.confirmTitle, "Delete Download")
        XCTAssertTrue(question.message.hasSuffix(" “\(title)”, which is open, closes."), question.message)
        library.playingBookID = { episode.book.id }
        try episode.perform(.deleteDownload)
        let whilePlaying = try XCTUnwrap(presenter.confirmation).message
        XCTAssertTrue(whilePlaying.hasSuffix(" “\(title)” stops playing and closes."), whilePlaying)

        // Cancel.
        presenter.confirmation = nil
        XCTAssertEqual(episode.closings, 0)
        XCTAssertNotNil(library.bookByID(episode.book.id))

        library.playingBookID = { nil }
        library.openBookIDs = []
        try episode.perform(.deleteDownload)
        XCTAssertNil(presenter.confirmation, "It asked about an episode that isn't open")
        XCTAssertNil(library.bookByID(episode.book.id))
    }

    /// The Library's Remove, where the listener has it ask nothing, still asks before it closes an open download: once for
    /// all of them, counting the open ones. With none open they go at once.
    func testRemoveAsksAboutOpenDownloadsWhereItAsksNothingElse() async throws {
        let service = ConfigService.shared
        let confirmsFirst = service.config.confirmBeforeDelete
        service.config.confirmBeforeDelete = false
        defer { service.config.confirmBeforeDelete = confirmsFirst }
        let episode = try await OpenEpisode(self, label: "PhoneRemoveAsks", downloads: 3)
        let (library, books) = (episode.world.library, episode.books)

        library.openBookIDs = Set(books.prefix(2).map(\.id))
        library.removeBooks(books)
        XCTAssertTrue(library.showRemoveBookDialog, "Open episodes were deleted unasked")
        XCTAssertEqual(library.pendingRemoveBooks.map(\.id), books.map(\.id))
        let choice = RemovalChoiceWording(books: books, movesToTrash: false)
        XCTAssertEqual(choice.title, "Delete 3 Downloads?")
        let message = library.deletionMessage(choice.message(syncIsOn: false), deleting: books)
        XCTAssertTrue(message.hasSuffix(" 2 open downloads close."), message)
        XCTAssertFalse(message.contains("open books"), message)

        // Cancel.
        library.showRemoveBookDialog = false
        library.pendingRemoveBooks = []
        library.openBookIDs = []
        recordingAnnouncements { library.removeBooks(books) }
        XCTAssertFalse(library.showRemoveBookDialog, "It asked with nothing open")
        XCTAssertEqual(books.filter { library.bookByID($0.id) != nil }.map(\.title), [])
    }

    /// Each question before a deletion of the open episode says last that it closes, or, while it plays, that it stops
    /// playing too. Another book's playing is not said.
    func testEachQuestionSaysThatTheOpenEpisodeStopsAndCloses() async throws {
        let episode = try await OpenEpisode(self, label: "PhoneDeletionQuestions")
        let library = episode.world.library
        /// What each question says now: those of Delete Episode…, Delete Feed…, Edit Mode's Remove, and Command-Delete.
        func questions() throws -> [String] {
            try episode.perform(.deleteItem)
            let checked = PhoneLibraryAlert.selection(PhoneLibraryRemoval(books: [episode.book], syncIsOn: false))
            return [
                try XCTUnwrap(episode.presenter.confirmation).message,
                try XCTUnwrap(episode.presenter.deleteFeedConfirmation(for: episode.feed.id, in: episode.context)).message,
                checked.message(syncIsOn: false, in: library),
                PhoneLibraryAlert.removal(episode.book).message(syncIsOn: false, in: library),
            ]
        }

        library.openBookIDs = []
        let closed = try questions()
        episode.open()
        let open = closed.map { "\($0) “\(episode.book.title)”, which is open, closes." }
        XCTAssertEqual(try questions(), open)
        library.playingBookID = { UUID() }
        XCTAssertEqual(try questions(), open, "another book's playing was said")
        library.playingBookID = { episode.book.id }
        XCTAssertEqual(try questions(), closed.map { "\($0) “\(episode.book.title)” stops playing and closes." })
    }

    // MARK: - Delete Downloads After Playing (B206)

    /// The download of an episode heard to its end stays while the reader's screen shows, even past the day it was due. Once
    /// the listener leaves that screen the reader closes, and the engine, working on its own, deletes the download. Its
    /// place, the end, is kept.
    func testLeavingAnEpisodeHeardToItsEndLetsItsDownloadGo() async throws {
        let episode = try await HeardEpisode(self, label: "PhoneHeardLeft", goesAfterDays: 0, engineWorksOnItsOwn: true)
        let reader = try await episode.hearToItsEnd(self)
        episode.feeds.advance(by: 86_400)
        let onScreen = await episode.sweep()
        XCTAssertEqual(onScreen.inUseBookIDs, [episode.book.id])
        XCTAssertFalse(reader.hasClosed, "the reader closed under the listener")

        episode.model.path = []

        XCTAssertTrue(reader.hasClosed, "the episode stayed open behind the Library")
        XCTAssertNil(episode.model.session.reader)
        await waitFor("the download goes by itself") { episode.library.bookByID(episode.book.id) == nil }
        let kept = episode.library.feedItemRows(of: episode.feed.id).kept[HeardEpisode.itemID]
        XCTAssertEqual(kept?.restsAtEnd, true, "the place at its end went with the download")
    }

    /// An episode with a day to go as its reader is left stays open, so the AirPods still go back over its last minute. The
    /// rule closes the reader behind the Library itself, once the day is over.
    func testTheRuleClosesTheReaderBehindTheLibraryOnceTheDayIsOver() async throws {
        let episode = try await HeardEpisode(self, label: "PhoneHeardADayAgo", goesAfterDays: 1)
        let reader = try await episode.hearToItsEnd(self)
        episode.model.path = []
        XCTAssertTrue(episode.model.session.reader === reader, "the reader closed before its day was over")

        episode.feeds.advance(by: 86_400)
        let report = await episode.sweep()

        XCTAssertTrue(reader.hasClosed)
        XCTAssertNil(episode.model.session.reader)
        XCTAssertEqual(report.deletedBookIDs, [episode.book.id])
    }

    /// Leaving the reader cuts nothing off that it still has to do, and nor does the rule a day later: a sleep timer, Where Am
    /// I? speaking, the last minute played again, and a pause in it all keep it open. Heard out again, it closes.
    func testAReaderWithSomethingLeftToHearStaysOpen() async throws {
        preserveSleepTimers()
        let episode = try await HeardEpisode(self, label: "PhoneHeardStays", goesAfterDays: 0)
        let reader = try await episode.hearToItsEnd(self)
        episode.feeds.advance(by: 86_400)
        /// Checks that the reader, left as it is now, stays open through a sweep, and shows its screen again.
        func assertStaysOpen(_ why: String) async {
            episode.model.path = []
            let report = await episode.sweep()
            XCTAssertTrue(episode.model.session.reader === reader, "the reader closed \(why)")
            XCTAssertEqual(report.inUseBookIDs, [episode.book.id], why)
            episode.model.showReader()
        }

        reader.startSleepTimer(duration: .minutes(30))
        await assertStaysOpen("with a sleep timer set")
        reader.cancelSleepTimer()
        reader.isWhereAmISpeaking = true
        await assertStaysOpen("while Where Am I? spoke")
        reader.isWhereAmISpeaking = false

        // The episode is a second long, so no wait comes between the skip back, which plays it again, and the pause.
        reader.performSkip(unit: .seconds15, forward: false)
        XCTAssertTrue(reader.audioPlaybackService.isPlaying, "the skip back did not play the last minute again")
        episode.model.path = []
        XCTAssertFalse(reader.hasClosed, "the reader closed as its last minute played again")
        episode.model.showReader()
        reader.pause(playingPauseSound: false)
        await assertStaysOpen("while paused in its last minute")

        reader.handleEndOfBook()
        episode.model.path = []
        XCTAssertTrue(reader.hasClosed)
    }

    /// An episode whose end waits for the next one's download keeps its reader as its screen is left, since the reader is what
    /// goes on. Once the next episode has come it opens, and the first one's download goes.
    func testLeavingAnEpisodeDoesNotStopWhatPlaysNext() async throws {
        let episode = try await HeardEpisode(self, label: "PhoneHeardNext", goesAfterDays: 0)
        episode.feeds.center.setListeningOptions(ListeningOptions(continuation: .playBookBelow), of: episode.feed.id)
        let imports = await episode.feeds.holdImports(self)
        let reader = try await episode.hearToItsEnd(self)
        XCTAssertNotNil(reader.nextEpisodeWait, "the end did not wait for the next episode")

        episode.model.path = []
        XCTAssertFalse(reader.hasClosed, "nothing was left to play the next episode")
        imports.release()
        await waitFor("the next episode opens") { episode.model.session.reader?.book.title == "Episode 2" }

        XCTAssertTrue(reader.hasClosed)
        let report = await episode.sweep()
        XCTAssertEqual(report.deletedBookIDs, [episode.book.id])
    }

    /// A launch opens the last book again, which would keep a download that is due. For an episode heard to its end it waits
    /// for the feeds' records, which say whether it is: one with time to go opens as it was, and one that is due stays closed,
    /// so the launch's own sweep deletes its download.
    func testALaunchDoesNotOpenAnEpisodeWhoseDownloadIsDue() async throws {
        let episode = try await HeardEpisode(self, label: "PhoneHeardRelaunch", goesAfterDays: 1)
        try await episode.hearToItsEnd(self)
        for isDue in [false, true] {
            if isDue { episode.feeds.advance(by: 86_400) }
            await episode.relaunch(self)
            let model = episode.model
            var isKnown = false
            model.session.whenReopeningIsKnown { isKnown = true }
            XCTAssertFalse(isKnown, "the launch decided before the feeds' records were read")
            await episode.library.feeds.start(library: episode.library)?.value
            await waitFor("the launch can decide") { isKnown }

            let reopened = model.lifeCycle.reopenAtLaunch(in: model)

            XCTAssertEqual(reopened, PhoneLifeCycle.LaunchReopened(showsReader: !isDue, lowPriorityWords: nil))
            XCTAssertEqual(model.session.reader?.book.id, isDue ? nil : episode.book.id)
            if !isDue {
                let lines = debugLogLines(containing: "PHONE_REOPEN_READER: \(episode.book.feedLogTag)")
                XCTAssertEqual(lines.count, 1)
                XCTAssertFalse(lines.contains { $0.contains(episode.book.title) })
            }
            await waitFor("a reopened episode loads") { model.session.reader?.isLoading != true }
        }
        let report = await episode.sweep()
        XCTAssertEqual(report.deletedBookIDs, [episode.book.id])
    }

    // MARK: - Support

    /// The refusal of the feeds' own commands, for an episode in use as `use` says.
    private static func feedsRefusal(_ use: FeedBookUse, _ episode: OpenEpisode) -> String {
        FeedDownloadInUseError(title: episode.book.title, use: use).sentence
    }

    /// Runs `delete`, one of the commands, on an open episode three times. While the episode is transcribed, and then while
    /// it is exported, it is refused in the words `refusal` gives, with nothing closed and nothing gone. Once the episode is
    /// only open, its reader closes, once, and it goes.
    /// - Parameters:
    ///   - label: Names the test's data directory.
    ///   - delete: Runs the command, its question confirmed, and returns why it was refused, or nil once it is done.
    /// - Returns: The episode, deleted, for what its command leaves of it.
    private func deletingAnOpenEpisode(
        _ label: String,
        refusal: @MainActor (FeedBookUse, OpenEpisode) -> String,
        delete: @MainActor (OpenEpisode) async throws -> String?
    ) async throws -> OpenEpisode {
        let episode = try await OpenEpisode(self, label: label)
        let (library, id) = (episode.world.library, episode.book.id)
        let transcriptions = TranscribedBooks.shared
        let transcribingBefore = transcriptions.transcribingBookID
        addTeardownBlock { @MainActor in
            transcriptions.setTranscribing(transcribingBefore)
            BookExportModel.noteExportEnded([id])
        }
        for use in [FeedBookUse.transcribing, .exporting] {
            transcriptions.setTranscribing(use == .transcribing ? id : nil)
            if use == .exporting { BookExportModel.noteExportStarted([id]) }

            let refused = try await delete(episode)

            XCTAssertEqual(refused, refusal(use, episode))
            XCTAssertEqual(episode.closings, 0, "the reader closed though the episode is \(use)")
            XCTAssertNotNil(library.bookByID(id), "the episode went though it is \(use)")
        }
        BookExportModel.noteExportEnded([id])

        let refused = try await delete(episode)

        XCTAssertNil(refused)
        XCTAssertEqual(episode.closings, 1, "the reader closes once, before the episode goes")
        XCTAssertNil(library.bookByID(id), "the episode stayed")
        return episode
    }
}

/// A feed of two episodes in an iPhone's library, the first downloaded and open in the reader, with a presenter that runs
/// the feed commands as the iPhone's rows do.
@MainActor
private final class OpenEpisode {
    /// The first episode's identity in its feed.
    static let itemID: FeedItem.ID = "guid:ep-1"
    /// The place the listener has reached, which the reader saves as it closes.
    static let place = ReadingPosition(chapterIndex: 0, characterOffset: 42)

    let world: FeedTestWorld
    let feed: Feed
    /// The first episode's download.
    let book: Book
    /// Every episode's that was downloaded.
    let books: [Book]
    /// Holds the commands' questions and refusals.
    let presenter = LibraryFeedsPresenter()
    /// How many times the reader was closed with the episode open.
    private(set) var closings = 0

    /// An open episode for `test`, whose data directory `label` names, the first of the feed's `downloads`.
    init(_ test: XCTestCase, label: String, downloads: Int = 1) async throws {
        world = try FeedTestWorld(test, label: label)
        let made = try await test.feedWithDownloads(
            episodes: max(2, downloads), downloading: downloads, in: world, into: .newFolder(inParentPath: world.folder.path)
        )
        feed = made.feed
        books = made.books
        book = try XCTUnwrap(made.books.first)
        presenter.announce = { _, _ in }
        world.library.recentlyDeleted = RecentlyDeletedBooks()
        world.library.readerCloser = { [weak self] bookID in self?.close(bookID) }
        open()
    }

    /// What the feed commands work with.
    var context: FeedCommandContext {
        FeedCommandContext(center: world.center, library: world.library, window: nil)
    }

    /// The character reached, in the package kept for the episode once its download has gone, or nil when nothing was kept.
    var keptPlace: Int? {
        world.library.feedItemRows(of: feed.id).kept[Self.itemID]?.readingPosition?.characterOffset
    }

    /// Opens the episode in the reader.
    func open() {
        world.library.openBookIDs = [book.id]
    }

    /// Closes the reader if it has the book `bookID` open, its place saved first, as the session closes one.
    private func close(_ bookID: UUID) {
        guard world.library.openBookIDs.contains(bookID) else { return }
        closings += 1
        world.library.persistReadingPosition(bookID: bookID, position: Self.place)
        world.library.openBookIDs.remove(bookID)
    }

    /// Runs `command` on the episode's row.
    func perform(_ command: FeedItemCommand) throws {
        let action = PhoneFeedRows.itemAction(command, feedID: feed.id, itemID: Self.itemID, in: world.center)
        presenter.perform(try XCTUnwrap(action), in: context)
    }

    /// The refusal the last command showed, if it showed one, which is dismissed.
    func takeRefusal() -> String? {
        defer { presenter.notice = nil }
        return presenter.notice?.message
    }
}

/// An episode in the iPhone's real reader, over a session and a navigation of the test's own, whose feed's downloads go a
/// number of days after they were played. The reader is told that the episode played and ended, as its player tells it, so
/// nothing waits for a player.
@MainActor
private final class HeardEpisode {
    /// The episode's identity in its feed: the newer of two, and the only one downloaded.
    static let itemID: FeedItem.ID = "guid:ep-1"

    /// The feed's world, whose clock and rule the test runs by hand.
    let feeds: FeedTestWorld
    let feed: Feed
    /// The episode's download.
    let book: Book
    /// The app's model, as the latest launch made it: its path empty is the Library.
    private(set) var model: PhoneAppModel
    /// Makes the model of a launch, over the one library and what the session before it kept.
    private let launch: @MainActor () -> PhoneAppModel
    /// Where the session keeps the book to open again.
    private let preferences: UserDefaults

    var library: LibraryViewModel { feeds.library }

    /// The episode, downloaded and not open yet. Its download goes `days` days after it was played, as the test runs the
    /// rule, or by itself when `engineWorksOnItsOwn`, whose other work, refreshes and automatic downloads, stays off.
    init(_ test: XCTestCase, label: String, goesAfterDays days: Int, engineWorksOnItsOwn: Bool = false) async throws {
        // This world makes the readers, and puts back the app's statistics, in which they count a finished book.
        let surroundings = try test.makeIntegrationWorld(label)
        surroundings.settings.endOfBookBehavior = .stop
        let feeds = try FeedTestWorld(test, label: label, worksOnItsOwn: engineWorksOnItsOwn, statistics: .shared)
        FeedSettings.refreshAtLaunchPreference.write(false, to: feeds.preferences)
        FeedSettings.refreshIntervalHoursPreference.write(0, to: feeds.preferences)
        FeedSettings.itemsPreference.write(.everyListedDownloadsByHand, to: feeds.preferences)
        FeedSettings.deleteDownloadsDaysAfterPlayedPreference.write(days, to: feeds.preferences)
        let made = try await test.feedWithDownloads(
            episodes: 2, downloading: 1, in: feeds, into: .newFolder(inParentPath: feeds.folder.path)
        )
        let preferences = test.makeSandboxedPreferences("\(label) Session")
        let sounds = SoundEffectService(preferences: preferences, player: HeldSoundEffectPlayer(holding: false))
        let media = NowPlayingService(installsSystemIntegrations: false, diagnosticSink: { _ in })
        // The phone's readers share one sleep timer.
        let timer = SleepTimerService()
        let config = test.makeConfigService(
            fileURL: try test.makeSandboxDirectory("\(label) Phone Config").appendingPathComponent("config.json")
        )
        let launch: @MainActor () -> PhoneAppModel = {
            let session = PhoneSession(
                library: feeds.library, settings: surroundings.settings, soundEffects: sounds,
                notificationCenter: surroundings.notifications, autoplayRequests: surroundings.autoplayRequests,
                preferences: preferences, config: config,
                makeReader: { surroundings.openReader(for: $0, in: feeds.library, nowPlaying: media, sleepTimer: timer) }
            )
            return PhoneAppModel(
                library: feeds.library, settings: surroundings.settings, soundEffects: sounds, session: session, config: config
            )
        }
        self.feeds = feeds
        self.preferences = preferences
        self.launch = launch
        feed = made.feed
        book = try XCTUnwrap(made.books.first)
        model = launch()
        // Registered last, so the readers close while the feed's folders are still there.
        test.addTeardownBlock { @MainActor [self] in model.session.closeReader() }
    }

    /// Opens the episode with its screen showing, and plays it to its end.
    /// - Returns: Its reader, resting at the end.
    @discardableResult
    func hearToItsEnd(_ test: XCTestCase) async throws -> ReaderViewModel {
        let session = model.session
        let reader = try XCTUnwrap(session.open(book))
        model.showReader()
        await test.waitFor("the episode loads") { !reader.isLoading }
        // The session keeps a book that has played as its screen is left, and closes one that has not.
        reader.isCurrentlyPlaying = true
        await test.waitFor("the session sees the episode play") { session.snapshot?.isPlaying == true }
        reader.handleEndOfBook()
        XCTAssertTrue(reader.cursorRestsAtEnd, "the episode does not rest at its end")
        return reader
    }

    /// Runs the rule once, as the engine does by itself.
    func sweep() async -> FeedSweepReport {
        await library.feeds.sweepPlayedDownloads()
    }

    /// Ends the app with the reader's screen showing and launches it again: a new model, over what the session kept, and a
    /// feed engine that has yet to read its records.
    func relaunch(_ test: XCTestCase) async {
        model.session.noteAppLeavingForeground(readerScreenShowing: true)
        let keys = [PhoneSession.reopenBookKey, PhoneSession.reopenShowsReaderKey, PhoneSession.reopenFromReadingListKey]
        let kept = keys.map { ($0, preferences.object(forKey: $0)) }
        // An app that ends takes its readers with it. Closing them here forgets the book, which is put back.
        model.session.closeReader()
        for (key, value) in kept { preferences.set(value, forKey: key) }
        await library.feeds.finishForTest()
        library.feedEngine = feeds.engine(test, on: feeds.environment)
        model = launch()
    }
}
