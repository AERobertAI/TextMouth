import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The phone edits the same folder or feed the open reader consults at
/// the end of a book. Run against both apps without starting playback.
@MainActor
final class PhoneFolderSettingsTests: XCTestCase {
    /// One stopped reader per case. The iPhone unit bundle checks the
    /// no-argument maker for any call that could start speech or audio.
    @MainActor
    private struct ReaderFixture {
        let book: Book
        let library: LibraryViewModel
        let settings: SettingsViewModel

        /// A private notification center keeps requests inside this test.
        fileprivate func makeReader() -> ReaderViewModel {
            ReaderViewModel(
                book: book, libraryViewModel: library, settingsViewModel: settings,
                notificationCenter: NotificationCenter()
            )
        }
    }

    /// A folder choice made after opening the reader beats the global setting.
    /// The nearest finished book only takes the hand-over when skipping is off.
    func testFolderChoicesReachTheHandOver() {
        // Each real finish records a book. Leave the hosted test library's
        // statistics as they were before these five finishes.
        let statistics = ReadingStatsService.shared
        let saved = statistics.stats
        defer {
            statistics.stats = saved
            statistics.save()
        }
        checkEnd(.playBookAbove, skip: true, expected: "First")
        checkEnd(.playBookAbove, skip: false, expected: "Second")
        checkEnd(.playBookBelow, skip: true, expected: "Fourth")
        checkEnd(.stop, skip: true, expected: nil)
        checkEnd(nil, skip: true, expected: "Fourth")
    }

    /// Finish the third book in manual order. Use a private global setting
    /// opposed to the chosen action and preserve the window set on the Mac.
    private func checkEnd(_ choice: ReadingList.Continuation?, skip: Bool, expected: String?) {
        // Seed the private store directly. The settings setter would also
        // mirror the value to the host's shared configuration.
        let defaults = makeSandboxedPreferences("PhoneFolderSettings")
        let global: EndOfBookBehavior = choice == .stop || choice == nil ? .continueNext : .stop
        defaults.set(global.rawValue, forKey: SettingsPolicy.endOfBookBehavior.key)
        let settings = SettingsViewModel(initializeServices: false, userDefaults: defaults)

        var folder = BookFolder(name: "Lectures")
        folder.listeningOptions = ListeningOptions(
            continuation: choice == .stop ? .playBookAbove : .stop, nextBookWindow: .newWindow
        )
        let current = PhoneLibraryFixture.book("Third", in: folder.fullPath, order: 3)
        let library = PhoneLibraryFixture.model(books: [
            PhoneLibraryFixture.book("First", in: folder.fullPath, order: 1),
            PhoneLibraryFixture.book("Second", in: folder.fullPath, percent: 100, order: 2),
            current,
            PhoneLibraryFixture.book("Fourth", in: folder.fullPath, order: 4),
        ], folders: [folder])
        let reader = ReaderFixture(book: current, library: library, settings: settings).makeReader()
        // Inspect the pending request synchronously and cancel it before
        // the main queue can ask for another reader.
        defer {
            reader.cancelPendingMoves()
            reader.close()
        }
        let model = FolderSettingsModel(
            folderID: folder.id, library: library, feedFolders: .following(library.feeds),
            wordsPerMinute: 200, defaultAudioSpeed: AudioSpeed.normal, defaults: defaults
        )
        model.continuation = choice
        model.skipsFinished = skip
        XCTAssertEqual(model.nextBookWindow, .newWindow)
        XCTAssertEqual(model.globalEndOfBookBehavior, global)
        XCTAssertEqual(settings.endOfBookBehavior, global)
        reader.handleEndOfBook()
        XCTAssertEqual(reader.nextBookHandOver?.nextBookTitle, expected)
        XCTAssertEqual(reader.hasFinishedBook, expected == nil)
    }

    /// The stored value alone cannot refresh a sheet. Both open models
    /// must publish without any change to a folder or a feed record.
    func testGlobalChangeRefreshesBothOpenSheets() async {
        let defaults = makeSandboxedPreferences("PhoneListeningGlobal")
        let rule = SettingsPolicy.endOfBookBehavior
        defaults.set(EndOfBookBehavior.stop.rawValue, forKey: rule.key)
        let folder = BookFolder(name: "Lectures")
        let library = PhoneLibraryFixture.model(books: [], folders: [folder])
        let settings = FolderSettingsModel(
            folderID: folder.id, library: library, feedFolders: .following(library.feeds),
            wordsPerMinute: 200, defaultAudioSpeed: AudioSpeed.normal, defaults: defaults
        )
        let info = FeedInfoModel(feedID: UUID(), center: library.feeds, library: library, defaults: defaults)
        XCTAssertFalse(info.continuesToAnotherEpisode)
        let feedChanged = expectation(description: "Feed Info refreshes")
        let folderChanged = expectation(description: "Folder Settings refreshes")
        let feedSubscription = info.objectWillChange.prefix(1).sink { feedChanged.fulfill() }
        let folderSubscription = settings.objectWillChange.prefix(1).sink { folderChanged.fulfill() }
        defer {
            feedSubscription.cancel()
            folderSubscription.cancel()
        }
        defaults.set(EndOfBookBehavior.continueNext.rawValue, forKey: rule.key)
        await fulfillment(of: [feedChanged, folderChanged], timeout: 5)
        XCTAssertTrue(info.continuesToAnotherEpisode)
        XCTAssertTrue(settings.continuesToAnotherBook)
        XCTAssertEqual(info.globalEndOfBookBehavior, .continueNext)
        XCTAssertEqual(settings.globalEndOfBookBehavior, .continueNext)
    }

    /// Feed Info still applies after Unsubscribe. Its global choice bypasses
    /// the folder and the reader asks again at the end, even after looking
    /// ahead in the other direction. No file needs downloading.
    func testFeedChoicesReachTheOpenReaderAndLeaveTheFolderAlone() throws {
        let defaults = makeSandboxedPreferences("PhoneFeedListening")
        defaults.set(EndOfBookBehavior.continueNext.rawValue, forKey: SettingsPolicy.endOfBookBehavior.key)
        let settings = SettingsViewModel(initializeServices: false, userDefaults: defaults)
        var folder = BookFolder(name: "Reports")
        folder.listeningOptions = ListeningOptions(continuation: .stop, skipsFinished: false)
        let address = try XCTUnwrap(URL(string: "https://reports.example/feed.xml"))
        var feed = Feed(feedURL: address, folderID: folder.id, subscribedDate: Date())
        feed.unsubscribedDate = Date()

        // A private store, never started, with the finished article just
        // above the open one. A plain book shares their folder.
        var environment = FeedEnvironment.app
        environment.records = .folder(try makeSandboxDirectory("PhoneFeedListening"))
        environment.preferences = defaults
        environment.finishedBooksSource = nil
        let center = FeedCenter(environment: environment)
        addTeardownBlock { @MainActor in await center.store.flush() }

        /// The feed link decides which options govern a book in this folder.
        func article(_ title: String, finished: Bool = false) -> Book {
            var book = PhoneLibraryFixture.book(title, in: folder.fullPath, percent: finished ? 100 : nil)
            book.feedLink = FeedBookLink(feedID: feed.id, itemID: title)
            return book
        }
        let current = article("Current")
        let articles = [article("Newest"), article("Finished", finished: true), current, article("Older")]
        let items = articles.map {
            FeedItem(id: $0.title, title: $0.title, firstSeen: Date(), state: .downloaded(bookID: $0.id))
        }
        center.store.add(FeedRecord(feed: feed, items: items))
        let plain = PhoneLibraryFixture.book("Index", in: folder.fullPath)
        let library = PhoneLibraryFixture.model(books: articles + [plain], folders: [folder])
        library.feedEngine = center
        let model = FeedInfoModel(feedID: feed.id, center: center, library: library, defaults: defaults)
        XCTAssertEqual(center.counts(of: feed.id).noun, .article)
        XCTAssertEqual(model.feed?.isSubscribed, false)
        XCTAssertNil(model.episodeEnd)
        XCTAssertTrue(model.continuesToAnotherEpisode)
        let reader = ReaderFixture(book: current, library: library, settings: settings).makeReader()
        defer {
            reader.cancelPendingMoves()
            reader.close()
        }
        XCTAssertEqual(reader.endOfBookRule.behavior, .continueNext)
        XCTAssertEqual(reader.endOfBookRule.direction, .down)
        XCTAssertTrue(reader.endOfBookRule.skipsFinished)

        // The Mac changes the window while the sheet is open. The next
        // write from the phone must preserve the incoming field.
        center.setListeningOptions(ListeningOptions(nextBookWindow: .newWindow), of: feed.id)

        // Waiting for chapter preparation counts as playing. No preparation
        // runs and no speech starts. Both possible next articles are here.
        reader.content = DocumentContent(
            title: current.title, author: current.author, chapters: [Chapter(text: "The vote was unanimous.")]
        )
        reader.chapterSpeechCache.awaitedByPlay = try XCTUnwrap(reader.speechInputs(forChapterAt: 0))
        model.predownloadsNextEpisode = false
        reader.predownloadNextEpisodeIfDue()
        XCTAssertFalse(reader.hasAskedForPredownload)
        model.predownloadsNextEpisode = true
        reader.predownloadNextEpisodeIfDue()
        XCTAssertTrue(reader.hasAskedForPredownload)
        reader.chapterSpeechCache.awaitedByPlay = nil
        // Leave no synthetic position to save. Treat the finish as a replay
        // so the host's statistics count no extra book.
        reader.content = nil
        reader.replaysFinishedEnd = true

        // Stop dims download without clearing it. Changing direction after
        // the early check must still change which book takes the hand-over.
        model.episodeEnd = .stop
        XCTAssertFalse(model.continuesToAnotherEpisode)
        XCTAssertTrue(model.predownloadsNextEpisode)
        XCTAssertEqual(reader.endOfBookRule.behavior, .stop)
        model.episodeEnd = .playBookAbove
        model.skipsFinishedEpisodes = false
        XCTAssertFalse(reader.endOfBookRule.skipsFinished)
        model.skipsFinishedEpisodes = true
        XCTAssertTrue(model.continuesToAnotherEpisode)
        XCTAssertEqual(model.nextEpisodeWindow, .newWindow)
        XCTAssertEqual(library.listeningOptions(of: plain), folder.listeningOptions)
        reader.handleEndOfBook()
        XCTAssertEqual(reader.nextBookHandOver?.nextBookTitle, "Newest")

        // A record removed while the sheet is up (as by sync) cannot be
        // recreated by a late write or leave a folder rule on its article.
        center.store.remove(feed.id)
        model.episodeEnd = .playBookBelow
        model.skipsFinishedEpisodes = false
        model.predownloadsNextEpisode = false
        XCTAssertNil(model.feed)
        XCTAssertNil(library.listeningOptions(of: current))
    }
}
