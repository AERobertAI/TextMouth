import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthFeeds

/// Deleting an episode that a reader has open, on the iPhone (B162, B184). Nothing there closes a book that has played, so
/// each deletion closes the episode's reader itself, which saves the listener's place, and the episode goes. One being
/// transcribed or exported is refused first, with its reader left open. The question before a deletion says that the
/// episode playing stops.
///
/// A stand-in has the episode open here; `PhoneSessionTests` closes the session's real readers. Against a stub server;
/// nothing is played, and nothing goes to the Trash.
@MainActor
final class PhoneFeedDeletionTests: XCTestCase {
    // MARK: - Each Command

    /// Delete Download on the episode's row asks nothing. The package it leaves keeps the place saved as the reader closed.
    func testDeleteDownloadClosesTheReader() async throws {
        let episode = try await deletingAnOpenEpisode("PhoneDeleteDownload", refusal: Self.feedsRefusal) { episode in
            try episode.perform(.deleteDownload)
            return episode.takeRefusal()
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

    // MARK: - The Questions

    /// Each question before a deletion of the episode that plays says last that it stops, and says nothing of it while
    /// nothing plays, or another book does.
    func testEachQuestionSaysThatThePlayingEpisodeStops() async throws {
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

        library.playingBookID = { nil }
        let silent = try questions()
        library.playingBookID = { UUID() }
        XCTAssertEqual(try questions(), silent, "another book's playing was said")
        library.playingBookID = { episode.book.id }
        XCTAssertEqual(try questions(), silent.map { "\($0) “\(episode.book.title)” stops playing." })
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
    /// Holds the commands' questions and refusals.
    let presenter = LibraryFeedsPresenter()
    /// How many times the reader was closed with the episode open.
    private(set) var closings = 0

    /// An open episode for `test`, whose data directory `label` names.
    init(_ test: XCTestCase, label: String) async throws {
        world = try FeedTestWorld(test, label: label)
        let made = try await test.feedWithDownloads(
            episodes: 2, downloading: 1, in: world, into: .newFolder(inParentPath: world.folder.path)
        )
        feed = made.feed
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
