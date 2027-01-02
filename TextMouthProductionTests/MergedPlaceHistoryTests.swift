import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// A listener's place in a book between the sync, saves that fail, and new launches (B433).
///
/// A merge can choose a place that is dated before the one this device's files hold, as two devices' clocks differ. From
/// then on the dates say the wrong thing, and only the merge's mark keeps the refused place away until the book's record
/// holds the merged row. The place that must win is the one chosen last: where the listener read on to, or what the last
/// merge brought.
///
/// A new index of the book goes the same way, as after its audio was edited or converted: it reaches the record with
/// whichever save works next (B510).
@MainActor
final class MergedPlaceHistoryTests: XCTestCase {
    /// The books of a test, whose packages go when it ends.
    private var books: [ListenedBook] = []

    override func setUp() async throws {
        PersistenceFailureCenter.shared.reset()
    }

    override func tearDown() async throws {
        for book in books { book.remove() }
        books = []
        PersistenceFailureCenter.shared.reset()
    }

    /// A book in the hosted library, at its start.
    private func makeBook() throws -> ListenedBook {
        let book = try ListenedBook()
        books.append(book)
        return book
    }

    /// The case of the issue: the listener is at 900, the other device's place is at 100 and has the earlier date, and the
    /// first save of it fails. Trying again saves 100, and a reader and a new launch find it.
    func testTryingAgainSavesThePlaceThatTheMergeChose() throws {
        let book = try makeBook()
        book.choose(900, savedAt: book.now, isMerged: false)
        LibraryPersistenceService.flushPendingSave()
        book.isBroken = true
        book.choose(100, savedAt: book.now - 800, isMerged: true)
        LibraryPersistenceService.flushPendingSave()
        XCTAssertEqual(try book.recordedOffset(), 900, "the save should have failed")

        book.isBroken = false
        book.retry()

        XCTAssertEqual(try book.recordedOffset(), 100)
        XCTAssertFalse(PersistenceFailureCenter.shared.hasUnsavedChanges)
        try book.relaunch()
        book.open()
        XCTAssertEqual(book.offset, 100)
    }

    /// Before the save is tried again, neither a reader nor one of the next launch takes the refused place from the
    /// record. Another book's reader still takes a later place that its record holds.
    func testAReaderLeavesTheRefusedPlaceInTheRecord() throws {
        let book = try makeBook()
        book.choose(900, savedAt: book.now, isMerged: false)
        LibraryPersistenceService.flushPendingSave()
        book.isBroken = true
        book.choose(100, savedAt: book.now - 800, isMerged: true)
        LibraryPersistenceService.flushPendingSave()
        book.isBroken = false

        XCTAssertNil(try ReaderViewModel.readContent(of: book.row, weighingRecordedState: true).recordedState)
        try book.relaunch()
        XCTAssertNil(try ReaderViewModel.readContent(of: book.row, weighingRecordedState: true).recordedState)

        let other = try makeBook()
        other.choose(900, savedAt: other.now, isMerged: false)
        LibraryPersistenceService.flushPendingSave()
        var behind = other.row
        behind.readingPosition = ListenedBook.place(100, savedAt: other.now - 800)
        let taken = try ReaderViewModel.readContent(of: behind, weighingRecordedState: true).recordedState
        XCTAssertEqual(taken?.readingPosition?.characterOffset, 900)
    }

    /// An older library.json, as when neither file could be saved, holds another place than the one whose save failed: the
    /// record's later place stands over it as it always did, and the next sync makes the merge again.
    func testARowThatTheMergeNeverReachedGivesWayToItsRecord() throws {
        let book = try makeBook()
        let before = book.row
        book.choose(900, savedAt: book.now + 10, isMerged: false)
        LibraryPersistenceService.flushPendingSave()
        book.isBroken = true
        book.choose(100, savedAt: book.now - 800, isMerged: true)
        try book.relaunch()

        XCTAssertFalse(LibraryPersistenceService.standsOverItsRecord(before))
    }

    /// Another device's choice of how a file is read is kept for the next try too (FU25).
    func testTryingAgainSavesTheReadingChoiceThatTheMergeBrought() throws {
        let book = try makeBook()
        var row = book.row
        row.textEncodingRecord = TextEncodingRecord(identifier: "windows-1251", source: .chosen)
        try row.saveBookInfoThrowing()
        row.textEncodingRecord = TextEncodingRecord(identifier: "koi8-r", source: .chosen)
        book.isBroken = true
        LibraryPersistenceService.saveBookInfo(for: row, decidingReadingChoices: true)
        LibraryPersistenceService.flushPendingSave()

        book.isBroken = false
        book.retry()

        XCTAssertEqual(try BookInfo.load(from: row.tmbDirectory).metadata.textEncodingRecord, row.textEncodingRecord)
    }

    /// A new index whose save fails is written by the next save of the book, whatever that one is for, and only then is
    /// nothing unsaved any more.
    func testAnIndexWhoseSaveFailedIsWrittenByTheNextSave() throws {
        let book = try makeBook()
        book.isBroken = true
        book.saveIndex()
        LibraryPersistenceService.flushPendingSave()
        XCTAssertNil(try book.recordedIndex(), "the save should have failed")
        XCTAssertTrue(PersistenceFailureCenter.shared.hasUnsavedChanges)

        book.isBroken = false
        LibraryPersistenceService.saveBookInfo(for: book.row)
        LibraryPersistenceService.flushPendingSave()

        XCTAssertEqual(try book.recordedIndex(), book.index)
        XCTAssertFalse(PersistenceFailureCenter.shared.hasUnsavedChanges)
    }

    /// An index that was read after the one whose save failed stays when that save is tried again.
    func testTryingAgainLeavesANewerIndex() throws {
        let book = try makeBook()
        book.isBroken = true
        book.saveIndex()
        LibraryPersistenceService.flushPendingSave()
        let failed = book.index
        book.isBroken = false
        book.analyze()
        XCTAssertNotEqual(book.index, failed, "the newer index should have been saved")

        book.retry()

        XCTAssertEqual(try book.recordedIndex(), book.index)
    }

    /// An index whose save failed is not laid over another file that a sync brought since.
    func testAnIndexWhoseSaveFailedStaysAwayFromAnotherFile() throws {
        let book = try makeBook()
        book.isBroken = true
        book.saveIndex()
        LibraryPersistenceService.flushPendingSave()
        book.isBroken = false
        var synced = book.row
        synced.md5Hash = "another-\(UUID().uuidString)"

        LibraryPersistenceService.saveBookInfo(for: synced, asMerged: true)
        LibraryPersistenceService.flushPendingSave()

        XCTAssertNil(try book.recordedIndex())
    }

    /// Random orders of reading on, merges, other changes, saves that fail and are tried again, new indexes of the book,
    /// openings and launches. After each step the book is at the place chosen last, and in the end its record is too, with
    /// the index that was saved last.
    func testNoOrderOfStepsBringsARefusedPlaceBack() throws {
        for seed in 0..<120 {
            var random = SeededGenerator(state: UInt64(seed))
            let book = try makeBook()
            var done: [ListenedBook.Step] = []
            for _ in 0..<Int.random(in: 3...25, using: &random) {
                let step = ListenedBook.Step.allCases.randomElement(using: &random) ?? .open
                done.append(step)
                try book.take(step, using: &random)
                guard book.offset == book.chosen else {
                    return XCTFail("seed \(seed), at \(book.offset ?? -1) instead of \(book.chosen) after \(done)")
                }
            }

            book.isBroken = false
            book.retry()
            LibraryPersistenceService.saveBookInfo(for: book.row)
            try book.relaunch()
            book.open()
            XCTAssertEqual(book.offset, book.chosen, "seed \(seed), in the end after \(done)")
            XCTAssertEqual(try book.recordedOffset(), book.chosen, "seed \(seed), the record after \(done)")
            XCTAssertEqual(try book.recordedIndex(), book.index, "seed \(seed), the record's index after \(done)")
            let unwritten = SyncPreferences.unwrittenMerges.read(from: TextMouthRuntime.current.preferences)
            XCTAssertNil(unwritten[book.row.id.uuidString], "seed \(seed) left a mark after \(done)")
        }
    }
}

/// A book that is listened to here and on another device: its row as the library holds it, and its record in a package that
/// can refuse to be written. Its offsets count the choices of a place.
@MainActor
private final class ListenedBook {
    /// What can happen to the book, in any order.
    enum Step: CaseIterable {
        case readOn, merge, changeOther, breakOrMend, retry, index, saveIndex, open, relaunch, save
    }

    private(set) var row: Book
    /// The place that must win.
    private(set) var chosen = 0
    /// The title in the index that the record must come to hold; nil before the first index.
    private(set) var index: String?
    /// How many indexes there have been.
    private var indexCount = 0
    /// This device's clock, in seconds.
    private(set) var now = 1_790_000_000
    /// Whether the package refuses each write.
    var isBroken = false {
        didSet { chmod(row.tmbDirectory.path, isBroken ? 0o555 : 0o755) }
    }

    /// Makes the package, with the record of a book at its start.
    init() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let name = "ListenedBook-\(UUID().uuidString).tmb"
        let package = TextMouthPaths.tmbPath(folderPath: "", tmbName: name)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let file = package.appendingPathComponent("book.txt")
        try Data("A place among words.".utf8).write(to: file)
        row = Book(
            title: "Listened Book", format: .txt, filePath: file.path, md5Hash: "listened-\(UUID().uuidString)", folderPath: "",
            tmbDirectoryName: name
        )
        row.readingPosition = Self.place(0, savedAt: now)
        try row.saveBookInfoThrowing()
    }

    /// Deletes the package.
    func remove() {
        isBroken = false
        try? FileManager.default.removeItem(at: row.tmbDirectory)
    }

    /// The place at `offset`, saved at `second`.
    static func place(_ offset: Int, savedAt second: Int) -> ReadingPosition {
        var place = ReadingPosition(chapterIndex: 0, characterOffset: offset)
        place.lastUpdated = Date(timeIntervalSince1970: TimeInterval(second))
        return place
    }

    /// Where the row is.
    var offset: Int? { row.readingPosition?.characterOffset }

    /// Where the record is.
    func recordedOffset() throws -> Int? {
        try BookInfo.load(from: row.tmbDirectory).state.readingPosition?.characterOffset
    }

    /// The title in the index that the record has.
    func recordedIndex() throws -> String? {
        try BookInfo.load(from: row.tmbDirectory).contentIndex?.chapters.first?.title
    }

    /// Another index of the book, told from the others by its title.
    private func nextIndex() -> (title: String, index: BookContentIndex) {
        indexCount += 1
        let title = "Words \(indexCount)"
        return (title, BookContentIndex.build(fromChapters: [Chapter(title: title, text: "A place among words.")], format: .txt))
    }

    /// Saves another index with the row, as an edit of the audio or a conversion does: from then on the record must come to
    /// hold it.
    func saveIndex() {
        let next = nextIndex()
        LibraryPersistenceService.saveBookInfo(for: row, contentIndex: next.index)
        index = next.title
    }

    /// Saves another index as a new reading of the file does, at once, which is refused while the package can't be written.
    func analyze() {
        let next = nextIndex()
        let saved = try? LibraryPersistenceService.saveContentAnalysis(for: row, index: next.index, cacheFormatVersion: nil)
        if saved != nil { index = next.title }
    }

    /// Puts the book at `offset`, as the listener or a merge does, and queues the save.
    func choose(_ offset: Int, savedAt second: Int, isMerged: Bool) {
        chosen = offset
        row.readingPosition = Self.place(offset, savedAt: second)
        LibraryPersistenceService.saveBookInfo(for: row, asMerged: isMerged)
    }

    /// Opens the book as a reader does (`ReaderViewModel.readContent`), which weighs the row against its record.
    func open() {
        guard !LibraryPersistenceService.standsOverItsRecord(row), let record = row.ownStoredRecord(),
              row.takeStandingReadingState(of: record) else { return }
        LibraryPersistenceService.saveBookInfo(for: row)
    }

    /// Presses Retry for each save that failed.
    func retry() {
        for failure in PersistenceFailureCenter.shared.outstandingFailures() { failure.retry?(failure.id) }
    }

    /// Quits, which saves what waits, and launches again: the row is as library.json has it, and the session's marks and
    /// failures are gone. So is an index that couldn't be written even then.
    func relaunch() throws {
        LibraryPersistenceService.flushPendingSave()
        LibraryPersistenceService._forgetMergesForTesting()
        if isBroken { index = try recordedIndex() }
        PersistenceFailureCenter.shared.reset()
        let index = try LibraryPersistenceService.encodedIndex(Library(books: [row]))
        row = try XCTUnwrap(LibraryPersistenceService.decodeIndex(from: index).books.first)
    }

    /// Does `step`, with its dates from `random`.
    func take(_ step: Step, using random: inout SeededGenerator) throws {
        switch step {
        case .readOn:
            // A book is open before it plays, and its next place is dated after the one it plays on from.
            open()
            now += Int.random(in: 1...50, using: &random)
            choose(chosen + 1, savedAt: max(now, Int(ReadingPosition.savedSecond(of: row.readingPosition)) + 1), isMerged: false)
        case .merge:
            choose(chosen + 1, savedAt: now + Int.random(in: -400...400, using: &random), isMerged: true)
        case .changeOther:
            LibraryPersistenceService.saveBookInfo(for: row)
        case .breakOrMend:
            isBroken.toggle()
        case .retry:
            retry()
        case .index:
            analyze()
        case .saveIndex:
            saveIndex()
        case .open:
            open()
        case .relaunch:
            try relaunch()
        case .save:
            LibraryPersistenceService.flushPendingSave()
        }
    }
}
