import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// Time left is figured at the speed a book will play at, so the speed that
/// its feed, its folder, or the Reading List has of its own (FR23) counts
/// wherever a time left is shown or said: the lists' rows and sums on both
/// apps, Speak Info, and a feed's items.
///
/// Every library is held in memory; nothing is read, saved, or heard.
@MainActor
final class PlaybackScopeTimeLeftTests: XCTestCase {

    /// The Library's sum counts each book at its folder's speed, and a sum
    /// kept for one set of speeds is made afresh for another.
    func testTheSumFollowsTheFoldersSpeed() {
        let library = Self.library()
        let books = library.library.books
        let tally = TimeRemainingTally()
        func sum() -> TimeInterval {
            tally.sum(
                of: books, wpm: 200, defaultAudioSpeed: 1, livePositions: .inert, places: library.playbackScopes.places
            ).time
        }
        XCTAssertEqual(sum(), 3_600 + 1_800)

        library.library.folders[0].playbackScope = PlaybackScope(
            speech: PlaybackChoices(speed: 400), audio: PlaybackChoices(speed: 2)
        )
        let estimates = tally.estimateCount
        XCTAssertEqual(sum(), 1_800 + 900)
        XCTAssertEqual(tally.estimateCount, estimates + books.count, "the figures kept for other speeds were used")
        XCTAssertEqual(sum(), 1_800 + 900)
        XCTAssertEqual(tally.estimateCount, estimates + books.count, "the same speeds were figured twice")

        let bar = TimeRemainingBar(books: books, wpm: 200, defaultAudioSpeed: 1, places: library.playbackScopes.places)
        XCTAssertTrue(
            bar.summaryAccessibilityLabel.contains(LibrarySubviewWording.totalRemaining(TimeFormatting.spoken(2_700))),
            bar.summaryAccessibilityLabel
        )
    }

    /// Speak Info says a book's time left at its folder's speed, or at the
    /// Reading List's for a row of the list, and a folder's at its own.
    func testSpeakInfoSaysTheTimeLeftAtThePlacesSpeed() throws {
        let library = Self.library()
        let book = library.library.books[0]
        library.library.folders[0].playbackScope = PlaybackScope(audio: PlaybackChoices(speed: 2))
        library.library.readingList = ReadingList(bookIDs: [book.id])
        library.library.readingList.playbackScope = PlaybackScope(audio: PlaybackChoices(speed: 3))
        func timeLeft(of book: Book, fromReadingList: Bool) -> TimeInterval? {
            BookInfoFacts(
                book, library: library, wordsPerMinute: 200, defaultAudioSpeed: 1, cloudStates: BookCloudStates(),
                keptBooks: KeptBooks(file: nil), measuresFileSize: false, fromReadingList: fromReadingList
            ).timeRemaining
        }
        XCTAssertEqual(timeLeft(of: book, fromReadingList: false), 1_800)
        XCTAssertEqual(timeLeft(of: book, fromReadingList: true), 1_200)
        // Found by a search from the list, but not on it.
        XCTAssertEqual(timeLeft(of: library.library.books[1], fromReadingList: true), 1_800)

        let facts = FolderInfoFacts(
            library.library.folders[0], library: library, feedFolders: LibraryFeedFolders(center: library.feeds),
            wordsPerMinute: 200, defaultAudioSpeed: 1
        )
        XCTAssertEqual(facts.timeRemaining, 1_800 + 1_800)
    }

    /// The iPhone's rows and Continue row say the time left at the folder's
    /// speed, and are built again when it changes; the Reading List's rows
    /// say it at the list's.
    func testTheIPhonesRowsFollowThePlacesSpeed() async throws {
        let book = PhoneLibraryFixture.book("Kiln Atlas", in: "Fiction")
        let library = PhoneLibraryFixture.model(books: [book], folders: [BookFolder(name: "Fiction")], readingList: [book.id])
        let folder = LibraryLocation(category: .folders, folderPath: "Fiction")
        let rows = PhoneLibraryFixture.rows(of: library, at: folder, reach: { library.library.books.first })
        func says(_ seconds: TimeInterval) -> Bool {
            let words = BookRow.remainingText(seconds).spoken
            return rows.sections.flatMap(\.rows).contains { $0.label.contains(words) } && rows.continueRow?.label.contains(words) == true
        }
        XCTAssertTrue(says(600), "2,000 words at the global 200 a minute")

        library.library.folders[0].playbackScope = PlaybackScope(speech: PlaybackChoices(speed: 400))
        await drainMainQueue()
        XCTAssertTrue(says(300), "\(rows.sections.flatMap(\.rows).map(\.label)), \(rows.continueRow?.label ?? "none")")

        library.library.readingList.playbackScope = PlaybackScope(speech: PlaybackChoices(speed: 100))
        let list = PhoneLibraryFixture.rows(of: library, at: LibraryLocation(category: .readingList, folderPath: ""))
        let row = try XCTUnwrap(list.sections.flatMap(\.rows).first)
        XCTAssertTrue(row.label.contains(BookRow.remainingText(1_200).spoken), row.label)
    }

    /// A feed's item whose file went says the time left after its kept place
    /// at the feed's speed, and the Mac's Library, which shows it beside
    /// books of its own, is drawn again when only the feed changed.
    func testAFeedsKeptItemFollowsTheFeedsSpeed() async throws {
        let world = try FeedTestWorld(self, label: "PlaybackScopeTimeLeftFeed")
        // The engine has its library from here on.
        await world.start()
        let record = FeedRecordTests.record(itemCount: 1, folderID: world.bookFolder.id)
        world.center.store.add(record)
        let item = record.items[0]
        var kept = Self.book("Episode", .audio)
        kept.feedLink = FeedBookLink(feedID: record.feed.id, itemID: item.id)
        kept.totalCharacterCount = 1_000
        kept.readingPosition = ReadingPosition(characterOffset: 500, globalCharacterOffset: 500)
        kept.lastOpened = Date()
        world.library.library.feedShelf.put(kept)
        func timeLeft() -> TimeInterval? {
            FeedItemRowContent(item, of: record.feed, in: world.center, wordsPerMinute: 200, defaultAudioSpeed: 1).kept?.remaining
        }
        XCTAssertEqual(timeLeft(), 1_800)

        _ = world.library.playbackScopes
        var redraws = 0
        let counting = world.library.objectWillChange.sink { _ in redraws += 1 }
        defer { counting.cancel() }
        world.library.setPlaybackScope(PlaybackScope(audio: PlaybackChoices(speed: 1.5)), of: .feed(record.feed.id))
        XCTAssertEqual(timeLeft(), 1_200)
        XCTAssertGreaterThan(redraws, 0)
    }

    // MARK: - Fixtures

    /// A library whose folder "Fiction" holds an audiobook an hour long and a
    /// text book of 30 minutes at 200 words a minute, neither begun.
    private static func library() -> LibraryViewModel {
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book("Dune", .audio), book("Emma", .txt)], folders: [BookFolder(name: "Fiction")])
        return library
    }

    /// An unread book in "Fiction": an hour of audio, or 6,000 words.
    private static func book(_ title: String, _ format: BookFormat) -> Book {
        Book(
            title: title, format: format, filePath: "/dev/null", md5Hash: title, folderPath: "Fiction",
            totalWordCount: format == .audio ? nil : 6_000, totalCharacterCount: format == .audio ? nil : 36_000,
            audioDuration: format == .audio ? 3_600 : nil
        )
    }
}
