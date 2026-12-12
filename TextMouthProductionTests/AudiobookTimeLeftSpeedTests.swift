import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// An audiobook's time left is figured at the speed it will really play at
/// (FU33): its own speed when it has one, otherwise the default audiobook
/// speed (FR71, `SettingsViewModel.defaultAudioSpeed`), so a default of 1.5
/// gives two thirds of the length. A text book keeps its speech-rate
/// estimate. Every surface that says a time left follows: the Library's rows,
/// its Continue button, its summary bar, and Speak Info; and a change of the
/// default is published, so the Library window draws them again. Words are
/// checked with the helpers the surfaces use, so the tests follow the wording.
@MainActor
final class AudiobookTimeLeftSpeedTests: XCTestCase {

    /// How long the fixture audiobook is: an hour.
    private static let duration: TimeInterval = 3_600

    /// An audiobook an hour long, with the speed of its own `speed` (nil for
    /// none, so it plays at the default) and no place saved, so all of it is
    /// left.
    private static func audiobook(speed: Double? = nil) -> Book {
        Book(
            title: "Dune", author: "Frank Herbert", format: .audio, filePath: "dune.m4b", md5Hash: "dune-audio",
            localWPM: speed, audioDuration: duration
        )
    }

    /// A text book of 6,000 words with no place saved: 30 minutes at 200
    /// words a minute.
    private static func textBook() -> Book {
        Book(
            title: "Emma", author: "Jane Austen", format: .txt, filePath: "emma.txt", md5Hash: "emma-text",
            totalWordCount: 6_000, totalCharacterCount: 36_000
        )
    }

    // MARK: - The Book's Estimate

    /// A change of the default audiobook speed changes the time left of an
    /// audiobook with no speed of its own, in proportion.
    func testTheDefaultSpeedChangesTheTimeLeftOfAnAudiobookWithNoSpeedOfItsOwn() {
        let book = Self.audiobook()
        XCTAssertEqual(book.estimatedTimeRemaining(wpm: 200, defaultAudioSpeed: AudioSpeed.normal), 3_600)
        XCTAssertEqual(book.estimatedTimeRemaining(wpm: 200, defaultAudioSpeed: 1.5), 2_400)
        XCTAssertEqual(book.estimatedTimeRemaining(wpm: 200, defaultAudioSpeed: 2.0), 1_800)
        XCTAssertEqual(book.estimatedTimeRemaining(wpm: 200, defaultAudioSpeed: 0.5), 7_200)
    }

    /// An audiobook with a speed of its own plays at it, whatever the
    /// default: its estimate ignores the default.
    func testAnAudiobookWithItsOwnSpeedIgnoresTheDefault() {
        let book = Self.audiobook(speed: 2.0)
        for defaultSpeed in [0.5, AudioSpeed.normal, 1.5, 3.0] {
            XCTAssertEqual(book.estimatedTimeRemaining(wpm: 200, defaultAudioSpeed: defaultSpeed), 1_800, "default \(defaultSpeed)")
        }
    }

    /// The time left keeps the book's place: half way through, half the
    /// length at the speed it plays at.
    func testThePlaceIsKeptAtTheDefaultSpeed() {
        var book = Self.audiobook()
        book.totalCharacterCount = 1_000
        book.readingPosition = ReadingPosition(characterOffset: 500, globalCharacterOffset: 500)
        XCTAssertEqual(book.estimatedTimeRemaining(wpm: 200, defaultAudioSpeed: 1.5), 1_200)
    }

    /// The estimate and playback share one rule for the speed (a default off
    /// the grid is snapped, as the player snaps it), so the estimate is the
    /// length divided by the speed the reader will play at.
    func testTheEstimateFollowsThePlayersSpeedForAnyDefault() throws {
        let book = Self.audiobook()
        for defaultSpeed in [0.0, 1.2345, 99, 3.99] {
            let played = book.effectiveAudioSpeed(fallback: defaultSpeed)
            XCTAssertEqual(
                try XCTUnwrap(book.estimatedTimeRemaining(wpm: 200, defaultAudioSpeed: defaultSpeed)),
                Self.duration / played, accuracy: 0.000_001, "default \(defaultSpeed)"
            )
        }
    }

    /// A text book's estimate is its words at the speech rate, whatever the
    /// default audiobook speed.
    func testATextBookIgnoresTheDefaultAudiobookSpeed() {
        let book = Self.textBook()
        for defaultSpeed in [0.5, AudioSpeed.normal, 3.0] {
            XCTAssertEqual(book.estimatedTimeRemaining(wpm: 200, defaultAudioSpeed: defaultSpeed), 1_800, "default \(defaultSpeed)")
        }
    }

    // MARK: - The Library's Rows

    /// A row's time left, shown and spoken, is the book's at the default
    /// audiobook speed the row is given; one of the book's own speed is not
    /// moved by it.
    func testARowSaysTheTimeLeftAtTheDefaultSpeed() throws {
        let book = Self.audiobook()
        let atOneAndAHalf = BookRow(book: book, wpm: 200, defaultAudioSpeed: 1.5)
        let atNormal = BookRow(book: book, wpm: 200, defaultAudioSpeed: AudioSpeed.normal)
        XCTAssertEqual(BookRow.timeRemaining(for: book, wpm: 200, defaultAudioSpeed: 1.5), 2_400)
        XCTAssertTrue(atOneAndAHalf.rowAccessibilityLabel.contains(BookRow.remainingText(2_400).spoken), atOneAndAHalf.rowAccessibilityLabel)
        XCTAssertTrue(atNormal.rowAccessibilityLabel.contains(BookRow.remainingText(3_600).spoken), atNormal.rowAccessibilityLabel)
        XCTAssertNotEqual(atOneAndAHalf.rowAccessibilityLabel, atNormal.rowAccessibilityLabel)

        let own = Self.audiobook(speed: 2.0)
        XCTAssertEqual(
            BookRow(book: own, wpm: 200, defaultAudioSpeed: 1.5).rowAccessibilityLabel,
            BookRow(book: own, wpm: 200, defaultAudioSpeed: AudioSpeed.normal).rowAccessibilityLabel,
            "The default moved a book with a speed of its own"
        )
    }

    /// The Continue button shows and speaks the time left at the default.
    func testTheContinueButtonSaysTheTimeLeftAtTheDefaultSpeed() {
        let book = Self.audiobook()
        XCTAssertEqual(
            LibraryView.continueTimeText(for: book, wpm: 200, defaultAudioSpeed: 1.5),
            BookRow.remainingText(2_400).visible
        )
        XCTAssertEqual(
            LibraryView.continueAccessibilityLabel(for: book, wpm: 200, defaultAudioSpeed: 1.5),
            "\(LibraryListWording.continueListeningTo("Dune")), \(BookRow.remainingText(2_400).spoken)"
        )
        XCTAssertNotEqual(
            LibraryView.continueTimeText(for: book, wpm: 200, defaultAudioSpeed: 1.5),
            LibraryView.continueTimeText(for: book, wpm: 200, defaultAudioSpeed: AudioSpeed.normal)
        )
    }

    // MARK: - The Summary Bar

    /// The bar adds up the books at the default speed, and a tally kept for
    /// one default is made afresh for another, so a change of the default
    /// changes the sum of the same list.
    func testTheSummaryBarFollowsTheDefaultSpeed() {
        let books = [Self.audiobook(), Self.textBook()]
        let live = LiveReadingPositions.inert
        let tally = TimeRemainingTally()

        XCTAssertEqual(tally.sum(of: books, wpm: 200, defaultAudioSpeed: AudioSpeed.normal, livePositions: live).time, 3_600 + 1_800)
        let countBefore = tally.estimateCount
        XCTAssertEqual(tally.sum(of: books, wpm: 200, defaultAudioSpeed: 1.5, livePositions: live).time, 2_400 + 1_800)
        XCTAssertEqual(tally.estimateCount, countBefore + books.count, "The kept figures were reused for another default")
        // Asked again at the same speeds, it reuses what it kept.
        _ = tally.sum(of: books, wpm: 200, defaultAudioSpeed: 1.5, livePositions: live)
        XCTAssertEqual(tally.estimateCount, countBefore + books.count)

        XCTAssertEqual(TimeRemainingTally.sum(of: books, wpm: 200, defaultAudioSpeed: 1.5, livePositions: live).time, 4_200)
        let bar = TimeRemainingBar(books: books, wpm: 200, defaultAudioSpeed: 1.5)
        XCTAssertTrue(
            bar.summaryAccessibilityLabel.contains(LibrarySubviewWording.totalRemaining(TimeFormatting.spoken(4_200))),
            bar.summaryAccessibilityLabel
        )
    }

    /// A book a reader has open is figured at the default too, from its live
    /// position.
    func testALiveBookIsFiguredAtTheDefaultSpeed() {
        var book = Self.audiobook()
        book.totalCharacterCount = 1_000
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [book], folders: [])
        model.updateLiveReadingPosition(
            bookID: book.id, position: ReadingPosition(characterOffset: 500, globalCharacterOffset: 500)
        )
        XCTAssertEqual(
            model.livePositions.estimatedTimeRemaining(of: book, wpm: 200, defaultAudioSpeed: 1.5), 1_200
        )
        XCTAssertEqual(
            TimeRemainingTally().sum(of: [book], wpm: 200, defaultAudioSpeed: 1.5, livePositions: model.livePositions).time, 1_200
        )
    }

    // MARK: - Speak Info

    /// Speak Info says a book's time left at the default speed: the book's
    /// facts, a folder's total, and the spoken summary.
    func testSpeakInfoSaysTheTimeLeftAtTheDefaultSpeed() throws {
        var book = Self.audiobook()
        book.folderPath = "Classics"
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book], folders: [BookFolder(name: "Classics")])

        func facts(speed: Double) -> BookInfoFacts {
            BookInfoFacts(
                book, library: library, wordsPerMinute: 200, defaultAudioSpeed: speed,
                cloudStates: BookCloudStates(), keptBooks: KeptBooks(file: nil), measuresFileSize: false
            )
        }
        XCTAssertEqual(facts(speed: 1.5).timeRemaining, 2_400)
        XCTAssertEqual(facts(speed: AudioSpeed.normal).timeRemaining, 3_600)
        XCTAssertTrue(LibraryInfoWording.briefParts(of: facts(speed: 1.5)).contains(LibraryInfoWording.remaining(2_400)))

        let folder = try XCTUnwrap(library.library.folders.first)
        let feedFolders = LibraryFeedFolders(center: library.feeds)
        let folderFacts = FolderInfoFacts(
            folder, library: library, feedFolders: feedFolders, wordsPerMinute: 200, defaultAudioSpeed: 1.5
        )
        XCTAssertEqual(folderFacts.timeRemaining, 2_400)
    }

    // MARK: - The Library Window's Redraw

    /// A change of the default audiobook speed is published by the settings
    /// model at once, as a change of the speech rate is. The Mac's Library
    /// window observes that model, so it draws its rows, its Continue button,
    /// and its summary bar again at the new speed instead of keeping the old
    /// total (FU33). The value is an `@AppStorage` behind a computed property
    /// whose `didSet` only posts `speechSettingsChanged`, which the Library
    /// does not hear: the publish is the storage's own, and this pins it.
    func testAChangeOfTheDefaultSpeedIsPublishedToTheLibraryWindow() throws {
        let settings = try makeIsolatedSettings("fu33-default-speed-publish")
        var published = 0
        let subscription = settings.objectWillChange.sink { _ in published += 1 }
        defer { subscription.cancel() }

        settings.defaultAudioSpeed = 1.5

        XCTAssertGreaterThan(
            published, 0,
            "The default audiobook speed changed without the settings model publishing it, so the Library would keep its old times"
        )
        XCTAssertEqual(settings.defaultAudioSpeed, 1.5)
    }
}
