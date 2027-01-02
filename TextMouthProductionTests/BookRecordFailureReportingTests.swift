import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// A book's metadata write (its bookInfo.json) that fails is reported with
/// the book's title, the record's path, and a retry, from the debounced save
/// and from the termination flush alike, and the book's next write that
/// succeeds settles it (TODO S09). A read-only package makes the writes
/// fail. A package that is simply gone belongs to a book that moved or left
/// the library after its write was queued, which is not a failure.
final class BookRecordFailureReportingTests: XCTestCase {
    /// A debounced save that cannot be written is reported on its own, with
    /// the book's title and the record's path, from the metadata queue.
    @MainActor
    func testAFailedDebouncedWriteIsReportedWithTheBooksTitle() throws {
        let center = cleanSharedFailureCenter()
        let book = try makePackagedBook("Unsaved Margins")
        makeReadOnly(book.tmbDirectory)

        LibraryPersistenceService.saveBookInfo(for: book)

        XCTAssertTrue(waitUntil(timeout: 5) { center.hasUnsavedChanges }, "the debounced write was not reported")
        let failure = try XCTUnwrap(center.outstandingFailures().first)
        XCTAssertEqual(failure.subject, .bookRecord(bookID: book.id, title: "Unsaved Margins"))
        XCTAssertEqual(failure.path, TextMouthPaths.bookInfoPath(in: book.tmbDirectory).path)
        XCTAssertNotNil(failure.retry)
        XCTAssertTrue(
            failure.sentence.hasPrefix("Changes to “Unsaved Margins” could not be saved: "),
            failure.sentence
        )
    }

    /// The termination flush writes the waiting record at once and reports
    /// its failure before it returns.
    @MainActor
    func testAFailedFlushIsReportedBeforeItReturns() throws {
        let center = cleanSharedFailureCenter()
        let book = try makePackagedBook("Flushed Margins")
        makeReadOnly(book.tmbDirectory)

        LibraryPersistenceService.saveBookInfo(for: book)
        LibraryPersistenceService.flushPendingSave()

        XCTAssertEqual(
            center.outstandingFailures().map(\.subject),
            [.bookRecord(bookID: book.id, title: "Flushed Margins")]
        )
    }

    /// Retry writes the record that failed, reading position and all, once
    /// the package can be written again, and settles the failure.
    @MainActor
    func testRetryWritesTheSameRecordAndSettlesTheFailure() throws {
        let center = cleanSharedFailureCenter()
        var book = try makePackagedBook("Retried Margins")
        book.readingPosition = ReadingPosition(chapterIndex: 3, characterOffset: 421)
        let giveBackPermission = makeReadOnly(book.tmbDirectory)
        LibraryPersistenceService.saveBookInfo(for: book)
        LibraryPersistenceService.flushPendingSave()
        XCTAssertTrue(center.hasUnsavedChanges)

        giveBackPermission()
        let recorder = recordingAnnouncements { center.retry(.bookRecord) }

        XCTAssertFalse(center.hasUnsavedChanges)
        let saved = try BookInfo.load(from: book.tmbDirectory)
        XCTAssertEqual(saved.state.readingPosition?.chapterIndex, 3)
        XCTAssertEqual(saved.state.readingPosition?.characterOffset, 421)
        XCTAssertEqual(recorder.announcements.map(\.message), ["Changes to books saved."])
    }

    /// The book's next save that reaches the disk settles its failure; a
    /// failure of another book stays.
    @MainActor
    func testTheBooksNextSuccessfulWriteSettlesOnlyItsFailure() throws {
        let center = cleanSharedFailureCenter()
        let saved = try makePackagedBook("Saved Later")
        let stuck = try makePackagedBook("Still Stuck")
        let giveBackPermission = makeReadOnly(saved.tmbDirectory)
        makeReadOnly(stuck.tmbDirectory)
        LibraryPersistenceService.saveBookInfo(for: saved)
        LibraryPersistenceService.saveBookInfo(for: stuck)
        LibraryPersistenceService.flushPendingSave()
        XCTAssertEqual(center.outstandingFailures().count, 2)

        giveBackPermission()
        LibraryPersistenceService.saveBookInfo(for: saved)
        LibraryPersistenceService.flushPendingSave()

        XCTAssertEqual(center.outstandingFailures().map(\.key), [.book(stuck.id)])
    }

    /// A queued write whose package is gone by the time it runs belongs to
    /// a book that moved or left the library meanwhile: it is dropped with a
    /// log line, not reported as unsaved.
    @MainActor
    func testAWriteForAPackageThatIsGoneIsNotAFailure() throws {
        let center = cleanSharedFailureCenter()
        let book = try makePackagedBook("Moved Away")
        LibraryPersistenceService.saveBookInfo(for: book)
        try FileManager.default.removeItem(at: book.tmbDirectory)

        LibraryPersistenceService.flushPendingSave()

        XCTAssertTrue(center.outstandingFailures().isEmpty)
        XCTAssertEqual(debugLogLines(containing: "BOOK_METADATA_DROPPED: book \(book.id.uuidString.prefix(8))").count, 1)
    }

    /// An analysis merged into the book's waiting snapshot writes the book's
    /// latest state, so it settles the book's earlier failure too.
    @MainActor
    func testAnAnalysisMergedIntoTheWaitingSnapshotSettlesTheBook() throws {
        let center = cleanSharedFailureCenter()
        let book = try makePackagedBook("Analyzed Margins")
        let giveBackPermission = makeReadOnly(book.tmbDirectory)
        LibraryPersistenceService.saveBookInfo(for: book)
        LibraryPersistenceService.flushPendingSave()
        XCTAssertTrue(center.hasUnsavedChanges)

        giveBackPermission()
        LibraryPersistenceService.saveBookInfo(for: book)
        let index = BookContentIndex.build(
            fromChapters: [Chapter(title: "Chapter", text: "Failure fixture")],
            format: .txt
        )
        XCTAssertNotNil(try LibraryPersistenceService.saveContentAnalysis(for: book, index: index, cacheFormatVersion: nil))

        XCTAssertFalse(center.hasUnsavedChanges)
    }

    // MARK: - A Damaged Record (B262)

    /// The three ways a book's record is saved: the library's save, an analysis merged into it, and the save that goes with
    /// a move of the package. Each throws or reports what stops it.
    private static let saves: [(name: String, run: @Sendable (Book) throws -> Void)] = [
        ("the library's save", { book in
            LibraryPersistenceService.saveBookInfo(for: book)
            LibraryPersistenceService.flushPendingSave()
        }),
        ("an analysis", { book in
            let index = BookContentIndex.build(fromChapters: [Chapter(title: "Chapter", text: "Damage fixture")], format: .txt)
            _ = try LibraryPersistenceService.saveContentAnalysis(for: book, index: index, cacheFormatVersion: nil)
        }),
        ("a move's save", { try $0.saveBookInfoThrowing() }),
    ]

    /// The copies kept of `book`'s record, by name, with what each holds.
    private func keptRecords(of book: Book) throws -> [String: Data] {
        let names = try FileManager.default.contentsOfDirectory(atPath: book.tmbDirectory.path)
            .filter { $0.hasPrefix(TextMouthPaths.bookInfoFileName) && $0 != TextMouthPaths.bookInfoFileName }
        return try Dictionary(uniqueKeysWithValues: names.map { ($0, try Data(contentsOf: book.tmbDirectory.appendingPathComponent($0))) })
    }

    /// A damaged record is set aside before a save writes a new one, whichever save it is, once for each damage and not for
    /// each save. The copy is one of the book's kept copies: no part of the book, and never sent to the user's other
    /// devices. A power cut's zeros leave nothing to keep.
    @MainActor
    func testADamagedRecordIsSetAsideBeforeASaveReplacesIt() throws {
        let center = cleanSharedFailureCenter()
        for save in Self.saves {
            let book = try makePackagedBook("Damaged Margins")
            let record = TextMouthPaths.bookInfoPath(in: book.tmbDirectory)
            let cutShort = try Data(contentsOf: record).prefix(60)
            try cutShort.write(to: record)
            for _ in 0..<3 { try save.run(book) }

            XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.bookID, book.id, save.name)
            let kept = try keptRecords(of: book)
            XCTAssertEqual(Array(kept.values), [cutShort], save.name)
            for name in kept.keys {
                XCTAssertTrue(PackageFileNames.isKeptCopy(name), name)
                XCTAssertFalse(PackageFileNames.isPackageContentName(name), name)
                XCTAssertTrue(StoreBackup.isLeftOut(name), name)
            }

            // The same damage again is known by its bytes, and another is not.
            for damage in [cutShort, Data("{\"metadata\": 7}".utf8), Data(), Data(count: 4_096)] {
                try damage.write(to: record)
                try save.run(book)
                XCTAssertNoThrow(try BookInfo.load(from: book.tmbDirectory), save.name)
            }
            XCTAssertEqual(Set(try keptRecords(of: book).values), [cutShort, Data("{\"metadata\": 7}".utf8)], save.name)
        }
        XCTAssertFalse(center.hasUnsavedChanges)
    }

    /// A record that is there and can't be read now can be whole: no save writes over it, sets it aside, or takes it for
    /// none. The failure is told, and Try Again saves the book once the record can be read.
    @MainActor
    func testARecordThatCantBeReadNowIsNeverSavedOver() throws {
        let center = cleanSharedFailureCenter()
        for save in Self.saves {
            var book = try makePackagedBook("Locked Margins")
            let record = TextMouthPaths.bookInfoPath(in: book.tmbDirectory)
            let whole = try Data(contentsOf: record)
            XCTAssertEqual(chmod(record.path, 0o000), 0)
            book.readingPosition = ReadingPosition(chapterIndex: 2, characterOffset: 17)

            var refusal: Error?
            do { try save.run(book) } catch { refusal = error }

            XCTAssertTrue(refusal != nil || center.outstandingFailures().map(\.key) == [.book(book.id)], "\(save.name) told of no failure")
            XCTAssertEqual(chmod(record.path, 0o644), 0)
            XCTAssertEqual(try Data(contentsOf: record), whole, save.name)
            XCTAssertEqual(try keptRecords(of: book), [:], save.name)
        }

        _ = recordingAnnouncements { center.retry(.bookRecord) }
        XCTAssertFalse(center.hasUnsavedChanges)
    }

    // MARK: - Books Leaving the Library

    /// A book whose record could not be saved has nothing left to save once
    /// it is removed and deleted: its failure is withdrawn, so neither the
    /// banner nor quitting holds on to it. (The deletion is injected, so
    /// nothing goes to the real Trash.)
    @MainActor
    func testRemovingAndDeletingABookWithdrawsItsFailure() throws {
        let center = cleanSharedFailureCenter()
        let book = try failedRecord("Deleted While Unsaved")
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [book])

        let outcome = model.removeBooksAndDeleteReturningOutcome([book]) { _ in }

        XCTAssertTrue(outcome.succeeded)
        XCTAssertTrue(model.library.books.isEmpty)
        XCTAssertFalse(center.hasUnsavedChanges)
    }

    /// Nothing is kept of the writes of a deleted book's record, the one waiting or those done (FU160).
    @MainActor
    func testNothingIsKeptOfADeletedBooksWrites() throws {
        let book = try makePackagedBook("Written and Deleted")
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [book])
        LibraryPersistenceService.saveBookInfo(for: book)
        LibraryPersistenceService.flushPendingSave()
        LibraryPersistenceService.saveBookInfo(for: book)
        XCTAssertTrue(LibraryPersistenceService._remembersWritesForTesting(of: book.id))

        let outcome = model.removeBooksAndDeleteReturningOutcome([book]) { _ in }

        XCTAssertTrue(outcome.succeeded)
        XCTAssertFalse(LibraryPersistenceService._remembersWritesForTesting(of: book.id))
    }

    /// Remove from Library Only withdraws the book's failure the same way
    /// when it retires the package.
    @MainActor
    func testRemovingABookFromTheLibraryOnlyWithdrawsItsFailure() throws {
        let center = cleanSharedFailureCenter()
        let book = try failedRecord("Kept Out While Unsaved")
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [book])

        model.removeBooksFromLibraryOnly([book])

        XCTAssertTrue(model.library.books.isEmpty)
        XCTAssertFalse(model.showError, model.errorMessage ?? "")
        XCTAssertFalse(center.hasUnsavedChanges)
    }

    // MARK: - Helpers

    /// A packaged book titled `title` whose record write has just failed
    /// and been reported, in a package that is writable again.
    @MainActor
    private func failedRecord(_ title: String) throws -> Book {
        let book = try makePackagedBook(title)
        let giveBackPermission = makeReadOnly(book.tmbDirectory)
        LibraryPersistenceService.saveBookInfo(for: book)
        LibraryPersistenceService.flushPendingSave()
        XCTAssertTrue(PersistenceFailureCenter.shared.hasUnsavedChanges, "the record write did not fail")
        giveBackPermission()
        return book
    }
}
