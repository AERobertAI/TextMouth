import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// What happens to a feed item after it downloads (FR03): it is played when
/// its book plays to the end, through the completion that counts Books
/// Finished; its download is deleted the set number of days after, with the
/// clock moved by hand, never while a reader has it open, and in a cloud
/// library only by a Mac holding it whole; its entry stays; and the
/// listener's own commands: Mark as Played, Delete Download, Delete
/// Episode, and ending a subscription.
@MainActor
final class FeedLifecycleTests: XCTestCase {

    // MARK: - Played

    /// A downloaded item's book finishing, as the statistics count Books
    /// Finished, marks the item played at that moment; another book
    /// finishing marks nothing.
    func testABookFinishingMarksItsItemPlayed() async throws {
        let world = try FeedTestWorld(self, label: "FeedPlayed")
        let (feed, book) = try await downloadedEpisode(in: world)

        world.stats.markBookFinished(bookID: UUID(), title: "Another book")
        XCTAssertNil(world.center.store.record(of: feed.id)?.item("guid:ep-1")?.playedDate)

        world.advance(by: 600)
        world.stats.markBookFinished(bookID: book.id, title: book.title)

        XCTAssertEqual(world.center.store.record(of: feed.id)?.item("guid:ep-1")?.playedDate, world.clock.value)
        XCTAssertEqual(world.stats.stats.finishedBooks.map(\.bookID).last, book.id.uuidString, "the episode no longer counts as a finished book")
    }

    /// Books Finished counts a finished book with its kind, which this engine
    /// tells as the book finishes: a podcast episode for an episode it
    /// downloaded, which stays one once its download is deleted; an
    /// audiobook for any other audio; a text book for anything else; and
    /// none for a book the library does not hold.
    func testFinishedBooksAreCountedByKind() async throws {
        let world = try FeedTestWorld(self, label: "FeedFinishedKinds")
        let (feed, episode) = try await downloadedEpisode(in: world)
        let audiobook = Book(title: "Ferry Songs", format: .audio, filePath: "/Ferry Songs.m4a", md5Hash: "")
        let novel = Book(title: "Harbour Lights", format: .epub, filePath: "/Harbour Lights.epub", md5Hash: "")
        world.library.library.books += [audiobook, novel]

        for book in [episode, audiobook, novel] {
            world.stats.markBookFinished(bookID: book.id, title: book.title)
        }
        world.stats.markBookFinished(bookID: UUID(), title: "Not in the library")
        try world.center.deleteDownload("guid:ep-1", of: feed.id)

        XCTAssertEqual(world.stats.stats.finishedBooks.map(\.kind), [.episode, .audiobook, .text, nil])
        XCTAssertNil(world.center.finishedBookKind(of: episode.id), "the deleted download is still in the library")
        XCTAssertEqual(world.stats.booksFinishedAllTimeByKind, FinishedBookCounts(textBooks: 1, audiobooks: 1, episodes: 1))
    }

    /// A book Move to Library… made of an episode counts as an episode among
    /// Books Finished even once no feed's record names its item, as after a
    /// lost record, by the feed link its package record keeps while its row
    /// lost it (REV11); an audiobook of the library's own whose record holds
    /// no link stays an audiobook.
    func testAMovedEpisodeCountsAsAnEpisodeWithoutItsFeedsRecord() async throws {
        let world = try FeedTestWorld(self, label: "FeedFinishedMoved")
        let (feed, episode) = try await downloadedEpisode(in: world)
        let outcome = await world.library.moveToLibraryReturningOutcome([episode], toFolder: world.folder.path)
        XCTAssertTrue(outcome.succeeded, "\(outcome)")
        XCTAssertNil(world.library.bookByID(episode.id)?.feedLink, "the moved book's row kept its feed link")
        XCTAssertEqual(world.center.finishedBookKind(of: episode.id), .episode)

        world.center.store.remove(feed.id)

        XCTAssertNil(world.center.store.item(linkedTo: episode.id))
        XCTAssertEqual(world.center.finishedBookKind(of: episode.id), .episode, "the moved episode became an audiobook")
        // An audiobook in a package of its own whose record is read and
        // holds no feed link, so it counts as an audiobook for that reason,
        // not because no record could be read (REV13 feeds 10).
        var audiobook = Book(
            title: "Ferry Songs",
            format: .audio,
            filePath: "",
            md5Hash: UUID().uuidString,
            folderPath: world.folder.path,
            tmbDirectoryName: "Ferry Songs.tmb"
        )
        let package = audiobook.packageDirectory(inDataDirectory: TextMouthPaths.root)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let file = package.appendingPathComponent("Ferry Songs.m4a")
        try FeedMediaFixtures.silentAAC().write(to: file)
        audiobook.filePath = file.path
        try audiobook.makeBookInfo().save(to: package)
        XCTAssertNil(try StoredBookRecord.read(from: audiobook.tmbDirectory).info.metadata.feedLink, "the audiobook's record names a feed")
        world.library.library.books.append(audiobook)
        XCTAssertEqual(world.center.finishedBookKind(of: audiobook.id), .audiobook)
    }

    /// Mark as Played and Mark as Unplayed set and clear the played date.
    func testMarkingPlayedAndUnplayed() async throws {
        let world = try FeedTestWorld(self, label: "FeedMarkPlayed")
        let (feed, _) = try await downloadedEpisode(in: world)

        world.center.markPlayed("guid:ep-1", of: feed.id)
        XCTAssertEqual(world.center.store.record(of: feed.id)?.item("guid:ep-1")?.playedDate, world.clock.value)

        world.center.markUnplayed("guid:ep-1", of: feed.id)
        XCTAssertNil(world.center.store.record(of: feed.id)?.item("guid:ep-1")?.playedDate)
    }

    // MARK: - Played by Hand and the Reading List

    /// Puts `books` and a book of the library's own on the reading list, in
    /// that order after the library's own, with the option to take finished
    /// books off set as `removesFinished`; returns the library's own book,
    /// which no marking touches.
    private func listBooks(_ books: [Book], in world: FeedTestWorld, removesFinished: Bool) -> Book {
        let ownBook = Book(title: "Ferry Songs", format: .audio, filePath: "/Ferry Songs.m4a", md5Hash: "")
        world.library.library.books.append(ownBook)
        world.library.library.readingList = ReadingList(
            bookIDs: [ownBook.id] + books.map(\.id),
            removesFinished: removesFinished
        )
        return ownBook
    }

    /// Mark Played takes the episode off the reading list when the list
    /// drops finished books, at once, and leaves the other books and the
    /// other episodes on it.
    func testMarkingAnEpisodePlayedTakesItOffTheListWhenTheOptionIsOn() async throws {
        let world = try FeedTestWorld(self, label: "FeedMarkPlayedLeavesList")
        let (feed, books) = try await feedWithDownloads(episodes: 2, downloading: 2, in: world)
        let ownBook = listBooks(books, in: world, removesFinished: true)

        world.center.markPlayed("guid:ep-1", of: feed.id)

        XCTAssertEqual(world.library.library.readingList.bookIDs, [ownBook.id, books[1].id])
    }

    /// With the option off, Mark Played and Mark All Played change nothing
    /// on the list.
    func testMarkingAnEpisodePlayedKeepsItOnTheListWhenTheOptionIsOff() async throws {
        let world = try FeedTestWorld(self, label: "FeedMarkPlayedKeepsList")
        let (feed, books) = try await feedWithDownloads(episodes: 2, downloading: 2, in: world)
        let ownBook = listBooks(books, in: world, removesFinished: false)

        world.center.markPlayed("guid:ep-1", of: feed.id)
        world.center.markAllPlayed(of: feed.id)

        XCTAssertEqual(world.library.library.readingList.bookIDs, [ownBook.id] + books.map(\.id))
    }

    /// Mark All Played takes every episode it marks off the list at once,
    /// and only those: the library's own book stays, and so does a book
    /// that is no episode of the feed.
    func testMarkingAllPlayedTakesTheFeedsEpisodesOffTheList() async throws {
        let world = try FeedTestWorld(self, label: "FeedMarkAllLeavesList")
        let (feed, books) = try await feedWithDownloads(episodes: 2, downloading: 2, in: world)
        let ownBook = listBooks(books, in: world, removesFinished: true)
        let other = Book(title: "Harbour Lights", format: .epub, filePath: "/Harbour Lights.epub", md5Hash: "")
        world.library.library.books.append(other)
        world.library.library.readingList = ReadingList(
            bookIDs: world.library.library.readingList.bookIDs + [other.id],
            removesFinished: true
        )

        XCTAssertEqual(world.center.markAllPlayed(of: feed.id), 2)

        XCTAssertEqual(world.library.library.readingList.bookIDs, [ownBook.id, other.id])
    }

    /// An episode marked played while a reader rests on it from the list
    /// stays until that reader lets go, then leaves; marking it unplayed
    /// before then keeps it, and marking unplayed puts nothing back.
    func testAnEpisodeMarkedPlayedStaysWhileAReaderRestsOnItAndUnplayedKeepsIt() async throws {
        let world = try FeedTestWorld(self, label: "FeedMarkPlayedHeld")
        let (feed, books) = try await feedWithDownloads(episodes: 2, downloading: 2, in: world)
        _ = listBooks(books, in: world, removesFinished: true)
        // A reader rests on each episode, as one read from the list does.
        world.library.holdFinishedBookOnReadingList(books[0].id)
        world.library.holdFinishedBookOnReadingList(books[1].id)

        world.center.markPlayed("guid:ep-1", of: feed.id)
        world.center.markPlayed("guid:ep-2", of: feed.id)
        XCTAssertTrue(world.library.library.readingList.contains(books[0].id), "left with a reader resting on it")
        XCTAssertTrue(world.library.library.readingList.contains(books[1].id), "left with a reader resting on it")

        world.center.markUnplayed("guid:ep-2", of: feed.id)
        world.library.releaseFinishedBookFromReadingList(books[0].id)
        world.library.releaseFinishedBookFromReadingList(books[1].id)
        XCTAssertFalse(world.library.library.readingList.contains(books[0].id), "stayed after its reader moved on")
        XCTAssertTrue(world.library.library.readingList.contains(books[1].id), "left though it is unplayed again")

        // Unplayed again, a book already off the list is not put back.
        world.center.markUnplayed("guid:ep-1", of: feed.id)
        XCTAssertFalse(world.library.library.readingList.contains(books[0].id))
    }

    // MARK: - Deleted After Playing

    /// A played download is deleted once the set number of days has passed,
    /// and not before: its package goes for good, its book leaves the
    /// library, and its item stays, not downloaded, with the date its
    /// download went.
    func testAPlayedDownloadIsDeletedAfterTheSetDays() async throws {
        let world = try FeedTestWorld(self, label: "FeedDeleteAfter")
        let (feed, book) = try await downloadedEpisode(in: world)
        world.stats.markBookFinished(bookID: book.id, title: book.title)
        // Other tests delete an "Episode One" too, so the lines are counted
        // before and after.
        let deleted = "FEED_DOWNLOAD_DELETED: \(book.feedLogTag)"
        let deletedBefore = debugLogLines(containing: deleted).count

        world.advance(by: 86_400 - 60)
        var report = await world.center.sweepPlayedDownloads()
        XCTAssertEqual(report.deletedBookIDs, [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.tmbDirectory.path))

        world.advance(by: 120)
        report = await world.center.sweepPlayedDownloads()

        XCTAssertEqual(report.deletedBookIDs, [book.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.tmbDirectory.path))
        XCTAssertNil(world.library.bookByID(book.id))
        let item = try XCTUnwrap(world.center.store.record(of: feed.id)?.item("guid:ep-1"))
        XCTAssertEqual(item.state, .notDownloaded)
        XCTAssertEqual(item.downloadDeletedDate, world.clock.value)
        XCTAssertNotNil(item.playedDate)
        XCTAssertEqual(debugLogLines(containing: deleted).count, deletedBefore + 1)
    }

    /// A rule's removal of the files is storage work: while a data-directory
    /// move holds the work it logs that it waits and keeps the package, and
    /// once the move lets go it removes the files.
    func testARulesRemovalWaitsWhileAMoveHoldsStorageWork() async throws {
        // A boundary of the test's own: holding `.shared` would stall every later test.
        let boundary = StorageBoundary(root: try makeSandboxDirectory("FeedRemovalHeld"))
        let world = try FeedTestWorld(self, label: "FeedRemovalHeld", boundary: boundary)
        let (feed, book) = try await downloadedEpisode(in: world)
        FeedSettings.deleteDownloadsDaysAfterPlayedPreference.write(0, to: world.preferences)
        world.center.markPlayed("guid:ep-1", of: feed.id)
        let hold = try boundary.holdWork(for: .movingDataDirectory)
        // A second release does nothing, so a failing test still lets go.
        addTeardownBlock { hold.release() }
        // Other tests log this line too, so the lines are counted before and after.
        let waiting = "FEED_DOWNLOAD_DELETE_WAITING"
        let before = debugLogLines(containing: waiting).count

        let sweep = Task { await world.center.sweepPlayedDownloads() }
        await waitFor("the removal waits for the move") { self.debugLogLines(containing: waiting).count > before }
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.tmbDirectory.path), "the files went during the move")
        hold.release()
        let report = await sweep.value

        XCTAssertEqual(report.deletedBookIDs, [book.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.tmbDirectory.path))
        let item = try XCTUnwrap(world.center.store.record(of: feed.id)?.item("guid:ep-1"))
        XCTAssertEqual(item.state, .notDownloaded)
    }

    /// 0 days deletes a played download at the next sweep, -1 never does,
    /// and a feed's own number wins over the setting.
    func testTheDaysSettingAndAFeedsOverride() async throws {
        let world = try FeedTestWorld(self, label: "FeedDeleteDays")
        let (feed, book) = try await downloadedEpisode(in: world)
        world.center.markPlayed("guid:ep-1", of: feed.id)

        FeedSettings.deleteDownloadsDaysAfterPlayedPreference.write(-1, to: world.preferences)
        world.advance(by: 400 * 86_400)
        var report = await world.center.sweepPlayedDownloads()
        XCTAssertEqual(report.deletedBookIDs, [], "-1 deleted a download")

        world.center.setDeleteDownloadsDaysAfterPlayed(0, of: feed.id)
        report = await world.center.sweepPlayedDownloads()
        XCTAssertEqual(report.deletedBookIDs, [book.id])
    }

    /// A refresh in the middle of typing a feed's own days cannot take
    /// the episode or send that intermediate number to other devices.
    func testAPlayedDownloadSurvivesASweepWhileChoosingItsDays() async throws {
        let world = try FeedTestWorld(self, label: "FeedShorterDraft")
        let (feed, book) = try await downloadedEpisode(in: world)
        world.center.markPlayed("guid:ep-1", of: feed.id)
        let model = FeedInfoModel(feedID: feed.id, center: world.center, library: world.library, defaults: world.preferences)
        model.deletesAfterGlobalDays = false
        let draft = DownloadDaysDraft()
        let days = draft.editing(model.ownDays)
        days.wrappedValue = 0
        let during = await world.center.sweepPlayedDownloads()
        XCTAssertEqual(during.deletedBookIDs, [])
        XCTAssertFalse(world.center.downloadIsDue(ofBook: book.id))
        XCTAssertEqual(model.feed?.deleteDownloadsDaysAfterPlayedOverride, 1)

        model.deletesAfterGlobalDays = true
        draft.finish(in: model.ownDays)
        XCTAssertTrue(model.deletesAfterGlobalDays, "leaving restored an override")
        model.deletesAfterGlobalDays = false
        days.wrappedValue = 0
        draft.finish(in: model.ownDays)
        let after = await world.center.sweepPlayedDownloads()
        XCTAssertEqual(after.deletedBookIDs, [book.id])
    }

    /// An episode the listener downloads again after playing it stays, even
    /// with 0 days and after a relaunch, until it has played again (B215).
    /// Until then it stays as played as it was, for its row, the feed's short
    /// list, and Books Finished.
    func testAPlayedEpisodeDownloadedAgainStaysUntilItHasPlayedAgain() async throws {
        let world = try FeedTestWorld(self, label: "FeedPlayedDownloadedAgain")
        let (feed, book) = try await downloadedEpisode(in: world)
        let played = world.clock.value
        world.stats.markBookFinished(bookID: book.id, title: book.title)
        world.advance(by: 86_400)
        var report = await world.center.sweepPlayedDownloads()
        XCTAssertEqual(report.deletedBookIDs, [book.id])

        world.advance(by: 60)
        world.center.download("guid:ep-1", of: feed.id)
        let again = try await downloadedBook(world, feed: feed, item: "guid:ep-1")
        for days in [1, 0] {
            world.center.setDeleteDownloadsDaysAfterPlayed(days, of: feed.id)
            world.advance(by: 30 * 86_400)
            report = await world.center.sweepPlayedDownloads()
            XCTAssertEqual(report.deletedBookIDs, [], "with \(days) days")
            XCTAssertFalse(world.center.downloadIsDue(ofBook: again.id), "with \(days) days")
        }
        XCTAssertEqual(world.center.store.record(of: feed.id)?.item("guid:ep-1")?.playedDate, played)

        // The next launch, whose engine sweeps by itself as it starts, reads the record from its file.
        await world.center.finishForTest()
        let relaunched = await world.relaunch(self)
        report = await relaunched.sweepPlayedDownloads()
        XCTAssertEqual(report.deletedBookIDs, [])
        XCTAssertNotNil(world.library.bookByID(again.id), "the launch deleted what the listener had downloaded again")

        relaunched.markPlayed("guid:ep-1", of: feed.id)
        await waitFor("the download goes once it has played again") { world.library.bookByID(again.id) == nil }
    }

    /// A device whose clock is ahead of this one's marked the episode played. A download that arrives here after its mark
    /// waits to be heard all the same, whatever the two dates say (FR56).
    func testADownloadStaysAfterAPlayedMarkFromAClockAhead() async throws {
        let world = try FeedTestWorld(self, label: "FeedPlayedByAClockAhead")
        let (feed, book) = try await downloadedEpisode(in: world)
        world.center.setDeleteDownloadsDaysAfterPlayed(0, of: feed.id)
        world.center.markPlayed("guid:ep-1", of: feed.id)
        var report = await world.center.sweepPlayedDownloads()
        XCTAssertEqual(report.deletedBookIDs, [book.id])

        let ahead = world.clock.value.addingTimeInterval(600)
        world.center.store.updateItem("guid:ep-1", of: feed.id) { $0.playedDate = ahead }
        world.center.download("guid:ep-1", of: feed.id)
        let again = try await downloadedBook(world, feed: feed, item: "guid:ep-1")
        world.advance(by: 86_400)
        report = await world.center.sweepPlayedDownloads()
        XCTAssertEqual(report.deletedBookIDs, [])
        XCTAssertFalse(world.center.downloadIsDue(ofBook: again.id))
    }

    /// An unplayed download is never deleted, however old.
    func testAnUnplayedDownloadStays() async throws {
        let world = try FeedTestWorld(self, label: "FeedUnplayedStays")
        let (_, book) = try await downloadedEpisode(in: world)
        world.advance(by: 30 * 86_400)

        let report = await world.center.sweepPlayedDownloads()

        XCTAssertEqual(report.deletedBookIDs, [])
        XCTAssertNotNil(world.library.bookByID(book.id))
    }

    /// A due download open in a reader waits; once its reader closes, the
    /// engine, working on its own, deletes it at once.
    ///
    /// The row leaves the books a step before the item's state settles,
    /// the files going off the main thread between the two, so the test
    /// reads the state only once the engine's own work has ended (board
    /// #1821). It holds that step open to show it: with the row gone, the
    /// state is still the download's, as a reading made at that moment, as
    /// this test once made it, found under load.
    func testADownloadOpenInAReaderWaitsUntilItCloses() async throws {
        let world = try FeedTestWorld(self, label: "FeedDeleteOpen", worksOnItsOwn: true)
        FeedSettings.refreshAtLaunchPreference.write(false, to: world.preferences)
        FeedSettings.refreshIntervalHoursPreference.write(0, to: world.preferences)
        // Downloads by hand keep the newest-N rule (FR11) out of this test of
        // the after-playing sweep.
        FeedSettings.itemsPreference.write(.everyListedDownloadsByHand, to: world.preferences)
        let (feed, book) = try await downloadedEpisode(in: world)
        FeedSettings.deleteDownloadsDaysAfterPlayedPreference.write(0, to: world.preferences)
        world.library.openBookIDs = [book.id]
        world.center.markPlayed("guid:ep-1", of: feed.id)

        let report = await world.center.sweepPlayedDownloads()
        XCTAssertEqual(report.inUseBookIDs, [book.id])
        XCTAssertNotNil(world.library.bookByID(book.id))
        await waitFor("the engine's own work ends") { !world.center.isSweeping }

        let imports = await world.holdImports(self)
        world.library.openBookIDs = []
        await waitFor("the download's row goes once its reader closes") { world.library.bookByID(book.id) == nil }
        XCTAssertEqual(
            world.center.store.record(of: feed.id)?.item("guid:ep-1")?.state,
            .downloaded(bookID: book.id),
            "the state settled with the row, so reading it there would not race"
        )
        imports.release()
        await waitFor("the engine's own work ends, its removal settled") { !world.center.isSweeping }
        XCTAssertEqual(world.center.store.record(of: feed.id)?.item("guid:ep-1")?.state, .notDownloaded)
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.tmbDirectory.path))
    }

    /// A due download in use waits for a later sweep, as one open in a
    /// reader does (REV11 F1): one being transcribed, whose transcript would
    /// be thrown away with its file, and one being exported. Once neither
    /// work is under way, the sweep deletes it.
    func testADownloadBeingTranscribedOrExportedWaitsForALaterSweep() async throws {
        let world = try FeedTestWorld(self, label: "FeedDeleteInUse")
        let (feed, book) = try await downloadedEpisode(in: world)
        FeedSettings.deleteDownloadsDaysAfterPlayedPreference.write(0, to: world.preferences)
        world.center.markPlayed("guid:ep-1", of: feed.id)
        let transcriptions = TranscribedBooks.shared
        let transcribingBefore = transcriptions.transcribingBookID
        addTeardownBlock { @MainActor in transcriptions.setTranscribing(transcribingBefore) }

        transcriptions.setTranscribing(book.id)
        var report = await world.center.sweepPlayedDownloads()
        transcriptions.setTranscribing(nil)
        XCTAssertEqual(report.inUseBookIDs, [book.id])
        XCTAssertEqual(report.deletedBookIDs, [])
        XCTAssertNotNil(world.library.bookByID(book.id), "a download being transcribed was deleted")

        BookExportModel.noteExportStarted([book.id])
        report = await world.center.sweepPlayedDownloads()
        BookExportModel.noteExportEnded([book.id])
        XCTAssertEqual(report.inUseBookIDs, [book.id])
        XCTAssertNotNil(world.library.bookByID(book.id), "a download being exported was deleted")

        report = await world.center.sweepPlayedDownloads()
        XCTAssertEqual(report.inUseBookIDs, [])
        XCTAssertEqual(report.deletedBookIDs, [book.id])
    }

    /// A played episode stays on disk until its conversion ends. The sweep
    /// neither cancels the conversion nor forgets the deletion due (B292).
    func testPlayedEpisodeWaitsForConversion() async throws {
        let world = try FeedTestWorld(self, label: "FeedPlayedConverting")
        let (feed, book) = try await downloadedEpisode(in: world)
        FeedSettings.deleteDownloadsDaysAfterPlayedPreference.write(0, to: world.preferences)
        world.center.markPlayed("guid:ep-1", of: feed.id)
        await startConversionUntilCancelled(of: book, in: world.library) {}
        // Even after a day, closing a finished reader cannot free this book.
        world.advance(by: 86_400)
        world.library.finishedReaderCloser = { _ in XCTFail("Tried to close a reader during conversion") }

        let waiting = await world.center.sweepPlayedDownloads()

        XCTAssertEqual(waiting.inUseBookIDs, [book.id])
        XCTAssertTrue(waiting.deletedBookIDs.isEmpty)
        XCTAssertTrue(world.library.oggConversion.isAskedFor(book.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.bookFileURL.path))
        await world.library.oggConversion.stop(book.id)
        let next = await world.center.sweepPlayedDownloads()
        XCTAssertEqual(next.deletedBookIDs, [book.id])
    }

    /// A conversion can begin while a synced Delete Feed waits for imports.
    /// The whole feed must wait for another sync, with its downloads open to
    /// requests again and its episode still being converted (B292).
    func testSyncedFeedDeletionWaitsForConversionStartedDuringImports() async throws {
        let world = try FeedTestWorld(self, label: "FeedSyncConverting")
        let (feed, book) = try await downloadedEpisode(in: world)
        let removal = SyncFeedApplication(feedsToRemove: [feed.id])
        let imports = await world.holdImports(self)
        let deletion = Task { await world.center.applySync(removal) }
        await waitFor("Delete Feed waits for imports") { world.center.downloads.isClosed(feed.id) }
        await startConversionUntilCancelled(of: book, in: world.library) {}
        imports.release()

        let waiting = await deletion.value

        XCTAssertEqual(waiting.feeds, [feed.id])
        XCTAssertFalse(world.center.downloads.isClosed(feed.id))
        XCTAssertNotNil(world.center.store.record(of: feed.id))
        XCTAssertNotNil(world.library.bookByID(book.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.bookFileURL.path))
        XCTAssertTrue(world.library.oggConversion.isAskedFor(book.id))
        await world.library.oggConversion.stop(book.id)
        let next = await world.center.applySync(removal)
        XCTAssertEqual(next, SyncFeedRefusals())
        XCTAssertNil(world.center.store.record(of: feed.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.tmbDirectory.path))
    }

    /// The listener's Delete Feed stops a conversion that began while the
    /// deletion waited for the imports, as the command stopped those before
    /// it, and deletes the feed (B294).
    func testDeleteFeedStopsAConversionStartedDuringImports() async throws {
        let world = try FeedTestWorld(self, label: "FeedDeleteConverting")
        let (feed, book) = try await downloadedEpisode(in: world)
        let imports = await world.holdImports(self)
        let deletion = Task { try await world.center.deleteFeed(feed.id) }
        await waitFor("Delete Feed waits for imports") { world.center.downloads.isClosed(feed.id) }
        await startConversionUntilCancelled(of: book, in: world.library) {}
        imports.release()

        let outcome = try await deletion.value

        XCTAssertEqual(outcome?.deletedDownloads, 1)
        XCTAssertFalse(world.library.oggConversion.holds(book.id), "the conversion still runs on a deleted book")
        XCTAssertNil(world.center.store.record(of: feed.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.tmbDirectory.path))
    }

    /// Delete Feed refuses for a transcription begun during the wait before
    /// it stops a conversion, so a refusal costs the listener nothing (B294).
    func testARefusedDeleteFeedStopsNoConversion() async throws {
        let world = try FeedTestWorld(self, label: "FeedDeleteConvertingRefused")
        let (feed, book) = try await downloadedEpisode(in: world)
        let transcriptions = TranscribedBooks.shared
        let transcribingBefore = transcriptions.transcribingBookID
        addTeardownBlock { @MainActor in transcriptions.setTranscribing(transcribingBefore) }
        let imports = await world.holdImports(self)
        let deletion = Task { try await world.center.deleteFeed(feed.id) }
        await waitFor("Delete Feed waits for imports") { world.center.downloads.isClosed(feed.id) }
        await startConversionUntilCancelled(of: book, in: world.library) {}
        transcriptions.setTranscribing(book.id)
        imports.release()

        do {
            _ = try await deletion.value
            XCTFail("the feed was deleted while a download was transcribed")
        } catch {
            XCTAssertEqual(error as? FeedDeleteError, .downloadInUse(title: book.title, use: .transcribing))
        }
        XCTAssertTrue(world.library.oggConversion.isAskedFor(book.id), "a refused deletion stopped the conversion")
        XCTAssertNotNil(world.center.store.record(of: feed.id))
        await world.library.oggConversion.stop(book.id)
    }

    /// An item opened while a rule removes its file downloads again, and the
    /// removal, ending a step later off the main thread, leaves the new
    /// download's state alone (REV11 F5): the item says Downloading for its
    /// whole transfer, never Not Downloaded, while the date its download
    /// went is noted all the same.
    func testAnItemOpenedDuringARulesRemovalStaysDownloading() async throws {
        let world = try FeedTestWorld(self, label: "FeedRemovalOpened")
        let (feed, book) = try await downloadedEpisode(in: world)
        // Opened once, so its package is kept with its place, and Open
        // restores it.
        world.library.markBookOpened(book.id)
        FeedSettings.deleteDownloadsDaysAfterPlayedPreference.write(0, to: world.preferences)
        world.center.markPlayed("guid:ep-1", of: feed.id)
        // The next download arrives over seconds, so it is under way when
        // the removal ends.
        let audio = try FeedMediaFixtures.silentAAC()
        var slow = FeedMediaFixtures.file(audio, mimeType: "audio/mp4")
        slow.chunkSize = max(1, audio.count / 20)
        slow.pause = 0.2
        world.server.serve("/audio/1.m4a", slow)
        let imports = await world.holdImports(self)

        let sweep = Task { await world.center.sweepPlayedDownloads() }
        await waitFor("the removal readies the row") { world.library.bookByID(book.id) == nil }
        world.center.open("guid:ep-1", of: feed.id)
        XCTAssertEqual(world.center.store.record(of: feed.id)?.item("guid:ep-1")?.state, .downloading)
        imports.release()
        let report = await sweep.value

        XCTAssertEqual(report.deletedBookIDs, [book.id])
        let item = try XCTUnwrap(world.center.store.record(of: feed.id)?.item("guid:ep-1"))
        XCTAssertEqual(item.state, .downloading, "the removal reset an item downloading again")
        XCTAssertEqual(item.downloadDeletedDate, world.clock.value)
        world.center.cancelDownload("guid:ep-1", of: feed.id)
        await waitFor("the download stops") { world.center.downloads.current == nil }
    }

    /// In a cloud library, a due download is deleted only when this Mac
    /// holds its package whole; one only in the cloud is left, with one log
    /// line, for a Mac that has it.
    func testACloudLibraryDeletesOnlyWhatThisMacHolds() async throws {
        let world = try FeedTestWorld(self, label: "FeedDeleteCloud")
        let (feed, book) = try await downloadedEpisode(in: world)
        world.center.markPlayed("guid:ep-1", of: feed.id)
        FeedSettings.deleteDownloadsDaysAfterPlayedPreference.write(0, to: world.preferences)
        world.cloud.setLibraryLocation(.cloud(.iCloudDrive))
        world.cloud.setState(.inCloud, of: book.id)
        let leftInCloud = "FEED_SWEEP_LEFT_IN_CLOUD: 1 played download(s)"
        let leftInCloudBefore = debugLogLines(containing: leftInCloud).count

        var report = await world.center.sweepPlayedDownloads()
        XCTAssertEqual(report.leftInCloudBookIDs, [book.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.tmbDirectory.path))
        XCTAssertEqual(world.center.store.record(of: feed.id)?.item("guid:ep-1")?.state, .downloaded(bookID: book.id))
        XCTAssertEqual(debugLogLines(containing: leftInCloud).count, leftInCloudBefore + 1)

        world.cloud.setState(.downloaded, of: book.id)
        report = await world.center.sweepPlayedDownloads()
        XCTAssertEqual(report.deletedBookIDs, [book.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.tmbDirectory.path))
    }

    /// An item whose book left the library without the engine hearing of
    /// it, as an older build or a lost row can leave one, becomes not
    /// downloaded at the next sweep.
    func testAnItemWhoseBookWasDeletedIsNotDownloaded() async throws {
        let world = try FeedTestWorld(self, label: "FeedBookGone")
        let (feed, book) = try await downloadedEpisode(in: world)
        world.library.library.removeBook(id: book.id)
        XCTAssertEqual(world.center.state(of: try XCTUnwrap(world.center.listedItems(of: feed.id).first), in: feed.id), .notDownloaded)

        let report = await world.center.sweepPlayedDownloads()

        XCTAssertEqual(report.forgottenItemIDs, ["guid:ep-1"])
        XCTAssertEqual(world.center.store.record(of: feed.id)?.item("guid:ep-1")?.state, .notDownloaded)
    }

    /// Nothing is swept while the library's index is recovered: a due
    /// download stays, and an item whose book the provisional list lacks
    /// keeps its book.
    func testNothingIsSweptWhileTheIndexIsRecovered() async throws {
        let world = try FeedTestWorld(self, label: "FeedSweepRecovery")
        let (feed, book) = try await downloadedEpisode(in: world)
        FeedSettings.deleteDownloadsDaysAfterPlayedPreference.write(0, to: world.preferences)
        world.center.markPlayed("guid:ep-1", of: feed.id)
        world.library.indexRecovery = LibraryIndexRecovery(failure: LibraryIndexReadFailure(
            indexURL: world.folder.url.appendingPathComponent("library.json"),
            quarantineURL: nil,
            error: CocoaError(.fileReadCorruptFile),
            byteCount: 0
        ))
        world.library.library.books.removeAll()

        let report = await world.center.sweepPlayedDownloads()

        XCTAssertEqual(report.deletedBookIDs, [])
        XCTAssertEqual(report.forgottenItemIDs, [])
        XCTAssertEqual(world.center.store.record(of: feed.id)?.item("guid:ep-1")?.state, .downloaded(bookID: book.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.tmbDirectory.path))
    }

    // MARK: - The Listener's Commands

    /// Delete Download deletes the book and keeps the item, not downloaded;
    /// it is refused while a reader has the book open.
    func testDeleteDownloadKeepsTheItem() async throws {
        let world = try FeedTestWorld(self, label: "FeedDeleteDownload")
        let (feed, book) = try await downloadedEpisode(in: world)
        world.library.openBookIDs = [book.id]
        XCTAssertThrowsError(try world.center.deleteDownload("guid:ep-1", of: feed.id)) { error in
            XCTAssertEqual(error as? FeedDownloadInUseError, FeedDownloadInUseError(title: "Episode One", use: .openInReader))
        }
        world.library.openBookIDs = []

        try world.center.deleteDownload("guid:ep-1", of: feed.id)

        XCTAssertNil(world.library.bookByID(book.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.tmbDirectory.path))
        XCTAssertEqual(world.center.listedItems(of: feed.id).map(\.state), [.notDownloaded])
    }

    /// The listener's own deletions refuse a download in use, where the
    /// rules wait for it (feed follow-ups item 1): while it is transcribed,
    /// whose transcript would be lost with its file, and while it is
    /// exported, Delete Download, the library's Remove, and Delete Episode
    /// each throw why, naming the download, and nothing goes: the book, its
    /// file, and its item, still downloaded and listed. Once the work ends,
    /// Delete Download deletes it.
    func testTheListenersDeletionsRefuseADownloadInUse() async throws {
        let world = try FeedTestWorld(self, label: "FeedDeleteRefusedInUse")
        let (feed, book) = try await downloadedEpisode(in: world)
        let transcriptions = TranscribedBooks.shared
        let transcribingBefore = transcriptions.transcribingBookID
        addTeardownBlock { @MainActor in transcriptions.setTranscribing(transcribingBefore) }
        addTeardownBlock { @MainActor in BookExportModel.noteExportEnded([book.id]) }

        for use in [FeedBookUse.transcribing, .exporting] {
            switch use {
            case .transcribing: transcriptions.setTranscribing(book.id)
            case .exporting: BookExportModel.noteExportStarted([book.id])
            case .openInReader: world.library.openBookIDs.insert(book.id)
            }
            XCTAssertEqual(world.library.feedBookUse(of: book.id), use)
            XCTAssertTrue(world.library.feedBooksInUse.contains(book.id), "the rules would not wait for a book \(use)")
            let refusal = FeedDownloadInUseError(title: "Episode One", use: use)

            XCTAssertThrowsError(try world.center.deleteDownload("guid:ep-1", of: feed.id)) { error in
                XCTAssertEqual(error as? FeedDownloadInUseError, refusal, "Delete Download")
            }
            XCTAssertThrowsError(try world.center.deleteDownload(ofBook: book, in: world.library)) { error in
                XCTAssertEqual(error as? FeedDownloadInUseError, refusal, "the library's Remove")
            }
            XCTAssertThrowsError(try world.center.deleteItem("guid:ep-1", of: feed.id)) { error in
                XCTAssertEqual(error as? FeedDownloadInUseError, refusal, "Delete Episode")
            }

            XCTAssertNotNil(world.library.bookByID(book.id), "a download \(use) left the library")
            XCTAssertTrue(FileManager.default.fileExists(atPath: book.bookFileURL.path), "the file of a download \(use) went")
            let item = try XCTUnwrap(world.center.store.record(of: feed.id)?.item("guid:ep-1"))
            XCTAssertEqual(item.state, .downloaded(bookID: book.id))
            XCTAssertNil(item.deletedDate, "Delete Episode hid an item whose download is \(use)")
            XCTAssertEqual(world.removedItems.value, [], "something went while the download was \(use)")
            transcriptions.setTranscribing(nil)
            BookExportModel.noteExportEnded([book.id])
        }
        XCTAssertNil(world.library.feedBookUse(of: book.id))

        try world.center.deleteDownload("guid:ep-1", of: feed.id)
        XCTAssertNil(world.library.bookByID(book.id))
    }

    /// A crash between the hidden holder an article's file and text wait in
    /// and the Trash leaves the holder in its feed's folder, where nothing
    /// else ever removes it; the next launch sweeps it as the Delete
    /// Download it belonged to would have sent it, through the listener's
    /// own removal (to the Trash, or for good, as Removal Behavior says):
    /// what it holds goes under the article's own name, never the holder's
    /// hidden one, which Finder hides in the Trash (REV14 feeds 3), and the
    /// emptied holder goes after it. The feed's packages and anything not a
    /// holder stay. Holders named before REV14, by a name of their own
    /// alone, and those named for a download no longer listed as one, are
    /// swept alike.
    func testTheNextLaunchSweepsAHolderACrashLeft() async throws {
        let world = try FeedTestWorld(self, label: "FeedHolderSweep")
        let (feed, book) = try await downloadedEpisode(in: world)
        let folder = FeedPaths.itemsFolder(of: feed.id, in: TextMouthPaths.root)
        let older = try makeHolder(named: FeedItemPackage.removalHolderPrefix + UUID().uuidString, holding: "A Newer Article", in: folder)
        let named = try makeHolder(
            named: FeedItemPackage.removalHolderPrefix + UUID().uuidString + "-" + UUID().uuidString,
            holding: "Another Article",
            in: folder
        )
        let other = folder.appendingPathComponent(".staging-left-alone", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        XCTAssertEqual(Set(FeedItemPackage.removalHolders(in: TextMouthPaths.root).filter { $0.path.hasPrefix(folder.path) }), [older, named])
        let swept = debugLogLines(containing: "FEED_HELD_ASIDE_SWEPT: \(older.lastPathComponent)").count

        _ = await world.relaunch(self)

        XCTAssertFalse(FileManager.default.fileExists(atPath: older.path), "the holder a crash left stayed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: named.path), "the holder a crash left stayed")
        XCTAssertEqual(
            world.removedItems.value.sorted { $0.name < $1.name },
            [
                FeedTestWorld.RemovedItem(name: "A Newer Article", contents: ["A Newer Article.html", TextMouthPaths.contentMarkdownFileName]),
                FeedTestWorld.RemovedItem(name: "Another Article", contents: ["Another Article.html", TextMouthPaths.contentMarkdownFileName]),
            ],
            "what a holder held went other than under its own name"
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.tmbDirectory.path), "a package went with the holder")
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path), "a folder that is no holder went")
        XCTAssertEqual(debugLogLines(containing: "FEED_HELD_ASIDE_SWEPT: \(older.lastPathComponent)").count, swept + 1)
    }

    /// No holder is swept while the library's index is recovered: its list
    /// of books is provisional, so the download whose refused deletion left
    /// a holder could be missing from it, and its files taken for those of
    /// a deletion that went ahead (REV14 feeds 3). Once the index is whole,
    /// the next sweep empties the holder.
    func testNoHolderIsSweptWhileTheIndexIsRecovered() async throws {
        let world = try FeedTestWorld(self, label: "FeedHolderSweepRecovery")
        let (feed, _) = try await downloadedEpisode(in: world)
        let folder = FeedPaths.itemsFolder(of: feed.id, in: TextMouthPaths.root)
        let holder = try makeHolder(named: FeedItemPackage.removalHolderPrefix + UUID().uuidString, holding: "An Article", in: folder)
        world.library.indexRecovery = LibraryIndexRecovery(failure: LibraryIndexReadFailure(
            indexURL: world.folder.url.appendingPathComponent("library.json"),
            quarantineURL: nil,
            error: CocoaError(.fileReadCorruptFile),
            byteCount: 0
        ))

        await world.center.sweepRemovalHolders()

        XCTAssertTrue(FileManager.default.fileExists(atPath: holder.path), "a holder was swept while the index was recovered")
        XCTAssertEqual(world.removedItems.value, [])

        world.library.indexRecovery = nil
        await world.center.sweepRemovalHolders()

        XCTAssertFalse(FileManager.default.fileExists(atPath: holder.path), "the holder stayed once the index was whole")
        XCTAssertEqual(world.removedItems.value.map(\.name), ["An Article"])
    }

    /// How a book is in use, which the listener's deletions refuse, is the
    /// first of open in a reader, being transcribed, and being exported, and
    /// the rules' set of books in use holds exactly the books in some use.
    func testABooksUseIsTheFirstThatHolds() throws {
        let library = LibraryViewModel(initializeServices: false)
        let transcriptions = TranscribedBooks.shared
        let transcribingBefore = transcriptions.transcribingBookID
        let (open, transcribed, exported, idle) = (UUID(), UUID(), UUID(), UUID())
        addTeardownBlock { @MainActor in
            transcriptions.setTranscribing(transcribingBefore)
            BookExportModel.noteExportEnded([open, exported])
        }
        library.openBookIDs = [open]
        transcriptions.setTranscribing(transcribed)
        BookExportModel.noteExportStarted([open, exported])

        XCTAssertEqual(library.feedBookUse(of: open), .openInReader, "open in a reader comes first")
        XCTAssertEqual(library.feedBookUse(of: transcribed), .transcribing)
        XCTAssertEqual(library.feedBookUse(of: exported), .exporting)
        XCTAssertNil(library.feedBookUse(of: idle))
        XCTAssertEqual(library.feedBooksInUse.intersection([open, transcribed, exported, idle]), [open, transcribed, exported])
    }

    /// An Edit Text session for the book `bookID` in `sessions`, begun as
    /// `BookTextEditTests` begins one (a baseline of nothing, a report that
    /// ignores what each check finds), ended when the test does. The test
    /// gives the library these sessions (`LibraryViewModel.textEditSessions`),
    /// never the app's, so it shares no state with another test.
    private func beginEditing(_ bookID: UUID, in sessions: BookTextEditSessions) {
        let baseline = BookTextBaseline(
            source: nil,
            cache: FileFingerprint(stamp: FileStamp(byteCount: 0, modificationTimeNanoseconds: 0), digest: "")
        )
        sessions.begin(bookID, BookTextEditSessions.Session(baseline: baseline, report: { _, _ in }))
        addTeardownBlock { sessions.end(bookID) }
    }

    /// A book whose text is being edited with Edit Text is in the rules' set
    /// of books in use, which they wait for, but has no use the listener's
    /// own deletions refuse (`feedBookUse(of:)`), since an editing session
    /// ends only when TextMouth quits. Without the session it is in neither;
    /// a book in use another way stays in both.
    func testABookBeingEditedIsInUseForTheRulesOnly() throws {
        let library = LibraryViewModel(initializeServices: false)
        let sessions = BookTextEditSessions()
        library.textEditSessions = sessions
        let (edited, open, idle) = (UUID(), UUID(), UUID())
        library.openBookIDs = [open]

        XCTAssertEqual(library.feedBooksInUse.intersection([edited, open, idle]), [open], "a book not being edited was in use")

        beginEditing(edited, in: sessions)

        XCTAssertEqual(library.feedBooksInUse.intersection([edited, open, idle]), [edited, open])
        XCTAssertNil(library.feedBookUse(of: edited), "the listener's deletions would refuse a book being edited")
        XCTAssertEqual(library.feedBookUse(of: open), .openInReader)

        sessions.end(edited)

        XCTAssertEqual(library.feedBooksInUse.intersection([edited, open, idle]), [open])
    }

    /// A due download whose text is being edited waits for a later sweep, as
    /// one in use another way does: the sweep reports it in use and deletes
    /// nothing, and once the session ends, deletes it.
    func testADownloadBeingEditedWaitsForALaterSweep() async throws {
        let world = try FeedTestWorld(self, label: "FeedDeleteBeingEdited")
        let (feed, book) = try await downloadedEpisode(in: world)
        FeedSettings.deleteDownloadsDaysAfterPlayedPreference.write(0, to: world.preferences)
        world.center.markPlayed("guid:ep-1", of: feed.id)
        let sessions = BookTextEditSessions()
        world.library.textEditSessions = sessions
        beginEditing(book.id, in: sessions)

        var report = await world.center.sweepPlayedDownloads()

        XCTAssertEqual(report.inUseBookIDs, [book.id])
        XCTAssertEqual(report.deletedBookIDs, [])
        XCTAssertNotNil(world.library.bookByID(book.id), "a download whose text is being edited was deleted")
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.bookFileURL.path), "its file went")

        sessions.end(book.id)
        report = await world.center.sweepPlayedDownloads()

        XCTAssertEqual(report.inUseBookIDs, [])
        XCTAssertEqual(report.deletedBookIDs, [book.id])
    }

    /// On the iPhone nobody closes the reader of the episode heard last, so the sweep asks for that, a day after the episode
    /// was played (B206). Set to 0 days, the download is due at once, and its reader still has the day. One being exported
    /// or edited is not asked about, and one whose reader stays, with something left to hear, waits for a later sweep.
    func testASweepClosesTheReaderOfAnEpisodePlayedADayAgo() async throws {
        let world = try FeedTestWorld(self, label: "FeedClosesFinishedReader")
        let library = world.library
        let (feed, book) = try await downloadedEpisode(in: world)
        FeedSettings.deleteDownloadsDaysAfterPlayedPreference.write(0, to: world.preferences)
        let sessions = BookTextEditSessions()
        library.textEditSessions = sessions
        library.openBookIDs = [book.id]
        /// The reader that stays open behind the Library: how often it was asked to close, and whether all of it was heard.
        @MainActor final class EndedReader {
            var closingsAsked = 0
            var isHeardOut = false
        }
        let reader = EndedReader()
        library.finishedReaderCloser = { [weak library] bookID in
            reader.closingsAsked += 1
            if reader.isHeardOut { library?.openBookIDs.remove(bookID) }
        }
        /// Checks that a sweep now leaves the download, in use, and has asked for `asked` closings by then.
        func assertWaits(asked: Int, _ why: String) async {
            let report = await world.center.sweepPlayedDownloads()
            XCTAssertEqual(report.inUseBookIDs, [book.id], why)
            XCTAssertEqual(report.deletedBookIDs, [], why)
            XCTAssertEqual(reader.closingsAsked, asked, why)
        }

        world.center.markPlayed("guid:ep-1", of: feed.id)
        world.advance(by: 86_400 - 60)
        await assertWaits(asked: 0, "a minute before the day is over")
        world.advance(by: 60)
        BookExportModel.noteExportStarted([book.id])
        await assertWaits(asked: 0, "while it is exported")
        BookExportModel.noteExportEnded([book.id])
        beginEditing(book.id, in: sessions)
        await assertWaits(asked: 0, "while it is edited")
        sessions.end(book.id)
        await assertWaits(asked: 1, "with something left to hear")

        reader.isHeardOut = true
        let report = await world.center.sweepPlayedDownloads()

        XCTAssertEqual(reader.closingsAsked, 2)
        XCTAssertEqual(report.inUseBookIDs, [])
        XCTAssertEqual(report.deletedBookIDs, [book.id])
    }

    /// The iPhone asks whether a download is due as its reader is left, and before a launch opens it again (B206): it is
    /// when the sweep would delete it were it not open, by its feed's days or the setting's.
    func testADownloadIsDueOnceTheSweepWouldDeleteIt() async throws {
        let world = try FeedTestWorld(self, label: "FeedDownloadIsDue")
        let center = world.center
        let (feed, book) = try await downloadedEpisode(in: world)
        world.library.openBookIDs = [book.id]
        XCTAssertFalse(center.downloadIsDue(ofBook: book.id), "never played")

        center.markPlayed("guid:ep-1", of: feed.id)
        XCTAssertFalse(center.downloadIsDue(ofBook: book.id), "played just now, with a day to go")
        world.advance(by: 86_400)
        XCTAssertTrue(center.downloadIsDue(ofBook: book.id))
        XCTAssertFalse(center.downloadIsDue(ofBook: UUID()), "a book of no feed")

        center.setDeleteDownloadsDaysAfterPlayed(-1, of: feed.id)
        XCTAssertFalse(center.downloadIsDue(ofBook: book.id), "its feed keeps every download")
        center.setDeleteDownloadsDaysAfterPlayed(0, of: feed.id)
        XCTAssertTrue(center.downloadIsDue(ofBook: book.id))
        center.markUnplayed("guid:ep-1", of: feed.id)
        XCTAssertFalse(center.downloadIsDue(ofBook: book.id), "marked unplayed again")
    }

    /// B453. Pause the storage survey after the rule picked the older
    /// download. A change before the indexes are written must still count.
    func testRulesRecheckTheListenersChoiceAfterTheStorageSurvey() async throws {
        let world = try FeedTestWorld(self, label: "FeedSurvey")
        let (feed, books) = try await feedWithDownloads(episodes: 2, downloading: 2, in: world)
        let book = try XCTUnwrap(books.last)
        let itemID = try XCTUnwrap(book.feedLink?.itemID)
        await world.center.finishForTest()
        let storage = CountingBookCloudStorage(world.cloud)
        var environment = world.environment
        environment.bookStorage = { storage }
        let center = world.engine(self, on: environment)
        world.library.feedEngine = center
        await center.start(library: world.library)?.value

        /// No fixed delay. Only the background storage read waits, with
        /// a timeout even when the test ends early.
        @MainActor
        func check(_ label: String, newest: Bool = false, change: () -> Void) async {
            let gate = WorkGate()
            addTeardownBlock { gate.release() }
            storage.onRead { gate.pass() }
            gate.arm()
            let task = Task {
                if newest { return await center.applyItemPolicy(to: [feed.id]).removedBookIDs }
                return await center.sweepPlayedDownloads().deletedBookIDs
            }
            await waitFor("survey before \(label)") { gate.wasReached }
            change()
            gate.release()
            let removed = await task.value
            storage.onRead(nil)
            XCTAssertTrue(removed.isEmpty, "\(label) lost \(removed)")
            XCTAssertTrue(FileManager.default.fileExists(atPath: book.filePath), label)
            XCTAssertEqual(center.store.record(of: feed.id)?.item(itemID)?.state.bookID, book.id, label)
            XCTAssertNotNil(world.library.bookByID(book.id), label)
        }

        center.setDeleteDownloadsDaysAfterPlayed(0, of: feed.id)
        center.markPlayed(itemID, of: feed.id)
        await check("Mark Unplayed") { center.markUnplayed(itemID, of: feed.id) }
        center.markPlayed(itemID, of: feed.id)
        await check("Never") { center.setDeleteDownloadsDaysAfterPlayed(-1, of: feed.id) }

        // The newest-N rule shares the pause. It protects listed books,
        // and a larger window can include the candidate again.
        center.store.update(feed.id) { record in
            record.feed.itemPolicyOverride = FeedItemPolicy(choice: .everyListedNewestDownloaded, newestCount: 1)
            for index in record.items.indices { record.items[index].downloadOrigin = .window }
        }
        await check("Add to Reading List", newest: true) {
            _ = world.library.library.readingList.append([book.id])
        }
        _ = world.library.library.readingList.remove([book.id])
        await check("keep two", newest: true) {
            center.setItemPolicy(FeedItemPolicy(choice: .everyListedNewestDownloaded, newestCount: 2), of: feed.id)
        }
        center.setDeleteDownloadsDaysAfterPlayed(0, of: feed.id)
        let due = await center.sweepPlayedDownloads()
        XCTAssertEqual(due.deletedBookIDs, [book.id])
    }

    /// The listener's own Delete Download is not refused for a download
    /// whose text is being edited: it goes, with the editing session still
    /// open, since a refusal would stand until TextMouth quits.
    func testDeleteDownloadGoesAheadWhileTheTextIsBeingEdited() async throws {
        let world = try FeedTestWorld(self, label: "FeedDeleteBeingEditedByHand")
        let (feed, book) = try await downloadedEpisode(in: world)
        let sessions = BookTextEditSessions()
        world.library.textEditSessions = sessions
        beginEditing(book.id, in: sessions)

        try world.center.deleteDownload("guid:ep-1", of: feed.id)

        XCTAssertNil(world.library.bookByID(book.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.bookFileURL.path))
        XCTAssertEqual(world.center.listedItems(of: feed.id).map(\.state), [.notDownloaded])
        XCTAssertTrue(sessions.isEditing(book.id), "the deletion ended the session")
    }

    /// Delete Episode deletes the download and the item, which no refresh
    /// brings back.
    func testDeleteEpisodeTakesTheItemAway() async throws {
        let world = try FeedTestWorld(self, label: "FeedDeleteEpisode")
        let (feed, book) = try await downloadedEpisode(in: world)

        try world.center.deleteItem("guid:ep-1", of: feed.id)

        XCTAssertNil(world.library.bookByID(book.id))
        XCTAssertEqual(world.center.listedItems(of: feed.id), [])
        XCTAssertNotNil(world.center.store.record(of: feed.id)?.item("guid:ep-1")?.deletedDate)
    }

    /// Unsubscribing is a switch (FR11, branch D): the feed keeps its record,
    /// which says it is unsubscribed, and this Mac's fetch details, and
    /// every download stays its item, in its feed's own folder.
    func testUnsubscribingKeepsTheFeedAndItsDownloads() async throws {
        let world = try FeedTestWorld(self, label: "FeedUnsubscribe")
        let (feed, book) = try await downloadedEpisode(in: world)
        await world.center.store.flush()

        world.center.unsubscribe(feed.id)
        await world.center.store.flush()
        await world.center.fetchStates.flush()

        XCTAssertEqual(world.center.store.record(of: feed.id)?.feed.isSubscribed, false)
        let written = try FeedRecordCoding.decoder().decode(
            FeedRecord.self,
            from: Data(contentsOf: FeedPaths.recordFile(of: feed.id, in: world.recordsFolder))
        )
        XCTAssertEqual(written.feed.unsubscribedDate, world.clock.value)
        XCTAssertTrue(FileManager.default.fileExists(atPath: FeedPaths.recordFile(of: feed.id, in: world.fetchStateFolder).path))
        XCTAssertEqual(world.library.bookByID(book.id)?.feedLink, book.feedLink)
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.filePath))
    }

    // MARK: - Helpers

    /// Makes, in the feed's folder `folder`, a removal holder named `name`
    /// holding a folder named `title` with an article's file and its text,
    /// as a Delete Download cut short leaves one; returns the holder.
    private func makeHolder(named name: String, holding title: String, in folder: URL) throws -> URL {
        let holder = folder.appendingPathComponent(name, isDirectory: true)
        let together = holder.appendingPathComponent(title, isDirectory: true)
        try FileManager.default.createDirectory(at: together, withIntermediateDirectories: true)
        try Data("<p>Words.</p>".utf8).write(to: together.appendingPathComponent("\(title).html"))
        try Data("Words.".utf8).write(to: together.appendingPathComponent(TextMouthPaths.contentMarkdownFileName))
        return holder
    }

    /// Starts `world`'s engine, subscribes it to a feed of one episode,
    /// "Episode One", and downloads it; returns the feed and the book.
    private func downloadedEpisode(in world: FeedTestWorld) async throws -> (Feed, Book) {
        await world.start()
        world.server.serve("/audio/1.m4a", FeedMediaFixtures.file(try FeedMediaFixtures.silentAAC(), mimeType: "audio/mp4"))
        let item = FeedXML.Item(guid: "ep-1", title: "Episode One", published: world.day(-1),
                                enclosure: world.server.url("/audio/1.m4a").absoluteString, enclosureType: "audio/mp4")
        world.server.serve("/feed.xml", .feed(FeedXML.rss(items: [item])))
        let feed = try await world.subscribe("/feed.xml")
        world.center.download("guid:ep-1", of: feed.id)
        return (feed, try await downloadedBook(world, feed: feed, item: "guid:ep-1"))
    }
}
