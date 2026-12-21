import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// What brings the word counts of books already in a library up to date (B95). A text whose words an older TextMouth
/// counted has them counted again, once, at its next load; and the statistics pass of each launch loads the books whose
/// reading time was wrong, those in Chinese, Japanese, and Thai, before anyone opens them.
final class StoredWordCountTests: CloudMaintenanceTestCase {
    /// A book in English, whose words count as they always did.
    private static let english = "# Opening\n\nThe ferry left at nine, and nobody on the quay waved."

    /// The launch counts the words of Chinese, Japanese, and Thai books again and changes nothing else of them, leaves
    /// an English book for its next opening, and at the next launch only looks at the records.
    @MainActor
    func testALaunchCountsTheWordsOfOlderBooksOnce() async throws {
        let prose = Array(UnspacedProse.all.prefix(3))
        let books = try prose.map { try makeBookCountedBefore($0.text, title: $0.language) }
        let english = try makeBookCountedBefore(Self.english, title: "English")
        let texts = books.map { contents(of: MarkdownCacheService.cacheURL(for: $0)) }
        let englishFiles = packageFiles(of: english)
        let model = makeModel(with: books + [english])

        await runStatisticsPass(of: model)

        for (book, (prose, text)) in zip(books, zip(prose, texts)) {
            let row = try XCTUnwrap(model.bookByID(book.id))
            let index = try savedIndex(of: book)
            XCTAssertEqual(row.totalWordCount, Chapter.wordCount(of: prose.text), prose.language)
            XCTAssertEqual(index.totalWordCount, row.totalWordCount, prose.language)
            XCTAssertFalse(index.holdsOldWordCounts, prose.language)
            var unchanged = row
            unchanged.totalWordCount = book.totalWordCount
            XCTAssertEqual(unchanged, book, "\(prose.language): more than its count changed")
            XCTAssertEqual(contents(of: MarkdownCacheService.cacheURL(for: book)), text, prose.language)
        }
        XCTAssertEqual(packageFiles(of: english), englishFiles)

        let files = books.map { packageFiles(of: $0) }
        await runStatisticsPass(of: model)
        XCTAssertEqual(books.map { packageFiles(of: $0) }, files, "a book was counted again at the next launch")
    }

    /// A load counts the words of a book in any language again when an older rule counted them, and its result is saved;
    /// the next load reads the saved counts. An index from before fingerprints is no different, and neither is reported
    /// as damaged.
    func testALoadCountsTheWordsOfAnOlderBookOnce() throws {
        let reports = logLineCount("CONTENT_INDEX_REJECTED")
        for text in UnspacedProse.all.map(\.text) + [Self.english] {
            for hasFingerprints in [true, false] {
                let book = try makeBookCountedBefore(text, title: "Older", hasFingerprints: hasFingerprints)

                let first = try BookContentAnalysisService.load(book: book)
                XCTAssertFalse(first.usedPersistedIndex, text)
                XCTAssertEqual(first.index, BookContentIndex.build(from: first.content, format: .markdown).dated(as: first.index), text)
                XCTAssertEqual(first.content.contentIndex, first.index, text)

                let saved = try XCTUnwrap(LibraryPersistenceService.saveContentAnalysis(
                    for: book, index: first.index, cacheFormatVersion: first.cacheFormatVersion
                ))
                let second = try BookContentAnalysisService.load(book: saved)
                XCTAssertTrue(second.usedPersistedIndex, text)
                XCTAssertEqual(second.index, first.index, text)
            }
        }
        XCTAssertEqual(logLineCount("CONTENT_INDEX_REJECTED"), reports)
    }

    /// Opening such a book shows its right reading time at once, and leaves the right count in the library and the
    /// package, with the place it was at.
    @MainActor
    func testAnOlderBookOpensWithItsRightReadingTime() throws {
        let world = try makeIntegrationWorld("Older Word Counts")
        let prose = try XCTUnwrap(UnspacedProse.all.first)
        let book = try makeBookCountedBefore(prose.text, title: prose.language)
        world.library.library.addBook(book)

        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        LibraryPersistenceService.flushPendingSave()

        let words = Chapter.wordCount(of: prose.text)
        XCTAssertEqual(reader.totalWordCount, words)
        XCTAssertEqual(reader.currentCharacterOffset, book.readingPosition?.characterOffset)
        XCTAssertEqual(world.library.bookByID(book.id)?.totalWordCount, words)
        XCTAssertEqual(try savedIndex(of: book).totalWordCount, words)
        XCTAssertFalse(try savedIndex(of: book).holdsOldWordCounts)
    }

    // MARK: - Fixtures

    /// A book of `text` as TextMouth left it before B95, with a place in it: the runs between white space are its words,
    /// in its row and its package, and its index names no rule. Without `hasFingerprints`, as before fingerprints too.
    private func makeBookCountedBefore(_ text: String, title: String, hasFingerprints: Bool = true) throws -> Book {
        var book = try commitCache(of: makePackagedBook(title: title, text: text))
        var index = try savedIndex(of: book)
        for (position, chapter) in try MarkdownCacheService.loadFromCache(for: book).chapters.enumerated() {
            index.chapters[position].wordCount = chapter.text.split(whereSeparator: \.isWhitespace).count
        }
        index.totalWordCount = index.chapters.reduce(0) { $0 + $1.wordCount }
        index.wordRule = nil
        if !hasFingerprints { index.textCacheFingerprint = nil }
        book.applyContentAnalysis(index, cacheFormatVersion: book.cacheFormatVersion)
        book.readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: 12, globalCharacterOffset: 12)
        try book.saveBookInfoThrowing(contentIndex: index)
        return book
    }

    /// The index saved in `book`'s package.
    private func savedIndex(of book: Book) throws -> BookContentIndex {
        try XCTUnwrap(BookInfo.load(from: book.tmbDirectory).contentIndex)
    }

    /// The record and the index in `book`'s package, as they are on disk: any save changes the record's revision.
    private func packageFiles(of book: Book) -> [Data?] {
        [TextMouthPaths.bookInfoPath(in: book.tmbDirectory), TextMouthPaths.contentIndexPath(in: book.tmbDirectory)]
            .map { contents(of: $0) }
    }

    /// Runs the statistics pass of `model` to its end, with every save on disk.
    @MainActor
    private func runStatisticsPass(of model: LibraryViewModel) async {
        let finished = expectation(description: "The statistics pass finished")
        // A second report would only repeat the first; it must not end the whole run.
        finished.assertForOverFulfill = false
        model.calculateMissingBookStats(access: cloud.access) { finished.fulfill() }
        await fulfillment(of: [finished], timeout: 10)
        LibraryPersistenceService.flushPendingSave()
    }
}

private extension BookContentIndex {
    /// This index with the date and the files of `other`, which say nothing of the text.
    func dated(as other: BookContentIndex) -> BookContentIndex {
        var copy = self
        copy.generatedAt = other.generatedAt
        copy.textCacheFingerprint = other.textCacheFingerprint
        return copy
    }
}
