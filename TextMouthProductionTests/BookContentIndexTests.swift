import XCTest
@testable import TextMouth
@testable import TextMouthParsers

final class BookContentIndexTests: XCTestCase {
    func testTextIndexStoresChapterHeadingAndUTF16Breaks() {
        let chapters = [
            Chapter(
                title: "One",
                text: "🙂 one two",
                headings: [Heading(level: 1, text: "One", characterOffset: 0)]
            ),
            Chapter(
                title: "Two",
                text: "three four five",
                headings: [Heading(level: 2, text: "Two", characterOffset: 6)]
            ),
        ]

        let index = BookContentIndex.build(fromChapters: chapters, format: .epub)

        XCTAssertEqual(index.version, BookContentIndex.currentVersion)
        XCTAssertEqual(index.kind, .text)
        XCTAssertEqual(index.totalWordCount, 6)
        XCTAssertEqual(index.totalCharacterCount, 25)
        XCTAssertEqual(index.chapters.map(\.startCharacterOffset), [0, 10])
        XCTAssertEqual(index.chapters.map(\.wordCount), [3, 3])
        XCTAssertEqual(index.chapters[safe: 1]?.headings[safe: 0]?.globalCharacterOffset, 16)
        XCTAssertEqual(index.allHeadings.map(\.chapterIndex), [0, 1])
    }

    func testDocumentContentUsesPrecomputedIndexForDerivedValues() {
        let chapter = Chapter(title: "Actual", text: "one two", headings: [])
        var precomputed = BookContentIndex.build(fromChapters: [chapter], format: .txt)
        precomputed.totalWordCount = 123
        precomputed.totalCharacterCount = 456

        let content = DocumentContent(
            title: "Book",
            author: "Author",
            chapters: [chapter],
            contentIndex: precomputed
        )

        XCTAssertEqual(content.totalWordCount, 123)
        XCTAssertEqual(content.totalCharacterCount, 456)
    }

    /// An index keeps its fingerprints and its transcript boxed (R08).
    /// Changing a copy's, one field deep inside, by a call that is handed
    /// them, or whole, leaves the original's as they were.
    func testChangingACopyOfAnIndexLeavesTheOriginalAsItWas() {
        let original = Self.indexWithATranscript()
        let changes: [(name: String, apply: (inout BookContentIndex) -> Void)] = [
            ("a fingerprint's field", { $0.textCacheFingerprint?.cache = TranscriptFixtures.fingerprint(byteCount: 1) }),
            ("the transcript's fingerprint", { $0.transcript?.textCacheFingerprint.cache = TranscriptFixtures.fingerprint(byteCount: 1) }),
            ("the transcript's audio files", { $0.transcript?.audioFiles.removeAll() }),
            ("an inout call", { Self.recount(&$0.transcript) }),
            ("no transcript", { $0.transcript = nil }),
        ]

        for change in changes {
            var copy = original
            change.apply(&copy)
            XCTAssertNotEqual(copy, original, change.name)
            // Built apart, so a write into a box the two still shared shows.
            XCTAssertEqual(original, Self.indexWithATranscript(), change.name)
        }
    }

    /// An audiobook's index with fingerprints and a transcript, equal each
    /// time it is built.
    private static func indexWithATranscript() -> BookContentIndex {
        let fingerprint = TranscriptFixtures.fingerprint()
        let fingerprints = TextCacheFingerprint(source: fingerprint, cache: fingerprint)
        var index = BookContentIndex.build(fromChapters: [Chapter(title: "One", text: "one two", headings: [])], format: .audio)
        index.generatedAt = TranscriptFixtures.date
        index.textCacheFingerprint = fingerprints
        index.transcript = BookContentTranscriptIndex(
            version: BookContentTranscriptIndex.currentVersion,
            transcript: TranscriptFixtures.twoFiles.note,
            textCacheFingerprint: fingerprints,
            audioFiles: TranscriptFixtures.twoFiles.audioFiles,
            totalWordCount: 2,
            totalCharacterCount: 7,
            chapters: []
        )
        return index
    }

    /// Changes a transcript's index where it is, as a mutating method would.
    private static func recount(_ transcript: inout BookContentTranscriptIndex?) {
        transcript?.totalWordCount += 1
    }

    /// A package's record keeps the full index and its version summary: the
    /// index in contentIndex.json, and the summary in bookInfo.json, which
    /// never holds the index itself (PERF15).
    func testBookInfoRoundTripsFullIndexAndVersionSummary() throws {
        let content = DocumentContent(
            title: "Book",
            author: "Author",
            chapters: [Chapter(
                title: "Chapter",
                text: "some persisted words",
                headings: [Heading(level: 1, text: "Chapter", characterOffset: 0)]
            )]
        )
        let index = content.contentIndex.replacingFormat(.markdown)
        let info = BookInfo(
            state: BookState(contentIndexVersion: index.version),
            contentIndex: index
        )
        let package = FileManager.default.temporaryDirectory
            .appendingPathComponent("BookInfoRoundTrip-\(UUID().uuidString).tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: package) }

        try info.save(to: package)
        let loaded = try BookInfo.load(from: package)

        XCTAssertEqual(loaded.state.contentIndexVersion, BookContentIndex.currentVersion)
        XCTAssertEqual(loaded.contentIndex, index)
        XCTAssertEqual(loaded.contentIndex?.chapters.first?.headings.first?.text, "Chapter")

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let recordAlone = try decoder.decode(BookInfo.self, from: encoder.encode(info))
        XCTAssertEqual(recordAlone.state.contentIndexVersion, BookContentIndex.currentVersion)
        XCTAssertNil(recordAlone.contentIndex, "bookInfo.json's encoding holds the index")
    }

    func testLegacyBookInfoDecodesWithoutIndex() throws {
        let data = Data(#"""
        {
          "metadata": {
            "title":"Old", "author":"Unknown", "format":"txt", "md5Hash":"old",
            "dateAdded":"2024-01-01T00:00:00Z", "originalFileName":"old.txt",
            "folderPath":"", "bookID":"00000000-0000-0000-0000-000000000001"
          },
          "state": {"isNew":true,"tmbDirectoryName":"old.tmb"},
          "bookmarks": []
        }
        """#.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let decoded = try decoder.decode(BookInfo.self, from: data)

        XCTAssertNil(decoded.contentIndex)
        XCTAssertNil(decoded.state.contentIndexVersion)
    }

    func testLibraryJSONStoresSummaryWithoutFullHeadingIndex() throws {
        var book = Book(
            title: "Compact",
            format: .epub,
            filePath: "/tmp/compact.epub",
            md5Hash: "compact"
        )
        book.contentIndexVersion = BookContentIndex.currentVersion
        let json = String(decoding: try JSONEncoder().encode(Library(books: [book])), as: UTF8.self)

        XCTAssertTrue(json.contains("contentIndexVersion"))
        XCTAssertFalse(json.contains("startCharacterOffset"))
        XCTAssertFalse(json.contains("globalCharacterOffset"))
    }

    func testMetadataSavePreservesExistingContentIndex() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let packageName = "IndexPreservation-\(UUID().uuidString).tmb"
        let package = TextMouthPaths.tmbPath(folderPath: "", tmbName: packageName)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: package) }

        var book = Book(
            title: "Original",
            format: .txt,
            filePath: package.appendingPathComponent("book.txt").path,
            md5Hash: "preserve",
            tmbDirectoryName: packageName,
            contentIndexVersion: BookContentIndex.currentVersion
        )
        let index = BookContentIndex.build(
            fromChapters: [Chapter(title: "One", text: "one two three")],
            format: .txt
        )
        try book.saveBookInfoThrowing(contentIndex: index)

        book.title = "Edited"
        LibraryPersistenceService.saveBookInfo(for: book)
        book.title = "Newest"
        LibraryPersistenceService.saveBookInfo(for: book)
        LibraryPersistenceService.flushPendingSave()
        let restored = try BookInfo.load(from: package)

        XCTAssertEqual(restored.metadata.title, "Newest")
        XCTAssertEqual(restored.contentIndex, index)
    }

    func testImmediateAnalysisSaveMergesNewestPendingBookState() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let packageName = "IncrementalAnalysis-\(UUID().uuidString).tmb"
        let package = TextMouthPaths.tmbPath(folderPath: "", tmbName: packageName)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: package) }

        let parserSnapshot = Book(
            title: "Parser Snapshot",
            format: .txt,
            filePath: package.appendingPathComponent("book.txt").path,
            md5Hash: "incremental",
            tmbDirectoryName: packageName
        )
        var newestBook = parserSnapshot
        newestBook.title = "Newest Metadata"
        newestBook.readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: 7)
        LibraryPersistenceService.saveBookInfo(for: newestBook)

        let index = BookContentIndex.build(
            fromChapters: [Chapter(title: "One", text: "one two three")],
            format: .txt
        )
        try LibraryPersistenceService.saveContentAnalysis(
            for: parserSnapshot,
            index: index,
            cacheFormatVersion: MarkdownCacheService.currentCacheVersion
        )
        LibraryPersistenceService.flushPendingSave()

        let restored = try BookInfo.load(from: package)
        XCTAssertEqual(restored.metadata.title, "Newest Metadata")
        XCTAssertEqual(restored.state.readingPosition?.characterOffset, 7)
        XCTAssertEqual(restored.state.totalWordCount, 3)
        XCTAssertEqual(restored.state.contentIndexVersion, BookContentIndex.currentVersion)
        XCTAssertEqual(restored.state.cacheFormatVersion, MarkdownCacheService.currentCacheVersion)
        XCTAssertEqual(restored.contentIndex, index)
    }

    func testAudioIndexRestoresMultiFileLayoutWithoutAssetParsing() throws {
        let base = URL(fileURLWithPath: "/tmp/audio", isDirectory: true)
        let chapters = [
            Chapter(
                title: "Track One",
                text: String(repeating: " ", count: 100),
                headings: [Heading(level: 1, text: "Track One")]
            ),
            Chapter(
                title: "Track Two",
                text: String(repeating: " ", count: 250),
                headings: [Heading(level: 1, text: "Track Two", chapterIndex: 1)]
            ),
        ]
        let index = BookContentIndex.build(
            fromChapters: chapters,
            format: .audio,
            audioFilePaths: ["/tmp/audio/01.mp3", "/tmp/audio/02.mp3"],
            audioBaseURL: base
        )

        XCTAssertEqual(index.audioLayout, .multiFile)
        XCTAssertEqual(index.totalAudioDuration ?? 0, 35, accuracy: 0.001)
        XCTAssertEqual(index.resolvedAudioFilePaths(relativeTo: base), [
            "/tmp/audio/01.mp3", "/tmp/audio/02.mp3",
        ])
        let restored = try XCTUnwrap(index.makeAudioDocumentContent(title: "Audio", author: "Author"))
        XCTAssertEqual(restored.chapters.map(\.text.utf16Length), [100, 250])
        XCTAssertEqual(restored.totalCharacterCount, 350)
    }

    func testSegmentedAudioIndexRoundTripsTiming() throws {
        let chapter = Chapter(
            title: "Segment",
            text: String(repeating: " ", count: 125),
            headings: [Heading(level: 1, text: "Segment")]
        )
        let index = BookContentIndex.build(
            fromChapters: [chapter],
            format: .audio,
            audioFilePaths: ["/tmp/audio/shared.mp3"],
            audioSegments: [AudioSegment(
                title: "Segment",
                file: "shared.mp3",
                startTime: 10,
                endTime: 22.5
            )]
        )

        let segment = try XCTUnwrap(index.restoredAudioSegments()?.first)
        XCTAssertEqual(index.audioLayout, .segmented)
        XCTAssertEqual(segment.file, "shared.mp3")
        XCTAssertEqual(segment.startTime, 10, accuracy: 0.001)
        XCTAssertEqual(segment.endTime, 22.5, accuracy: 0.001)
        XCTAssertEqual(
            index.resolvedAudioFilePaths(relativeTo: URL(fileURLWithPath: "/tmp/audio")),
            ["/tmp/audio/shared.mp3"]
        )
    }

    /// A chapter that names no file must void the whole file list. Dropping
    /// just that chapter's entry used to shift every later chapter onto the
    /// file of the chapter before it.
    func testChapterWithoutAudioFileVoidsTheFileList() throws {
        let base = URL(fileURLWithPath: "/tmp/audio", isDirectory: true)
        let tracks = ["01.mp3", "02.mp3", "03.mp3"]
        let index = BookContentIndex.build(
            fromChapters: tracks.map { Chapter(title: $0, text: String(repeating: " ", count: 20)) },
            format: .audio,
            audioFilePaths: tracks.map { base.appendingPathComponent($0).path },
            audioBaseURL: base
        )
        XCTAssertEqual(index.resolvedAudioFilePaths(relativeTo: base), tracks.map { "/tmp/audio/\($0)" })

        // The damage below is written by position, so stop here if the index has no second chapter.
        _ = try XCTUnwrap(index.chapters[safe: 1], "the index has no second chapter")
        for missingPath in [nil, ""] {
            var damaged = index
            damaged.chapters[1].audio?.relativeFilePath = missingPath
            XCTAssertNil(damaged.resolvedAudioFilePaths(relativeTo: base), String(describing: missingPath))
        }
    }

    /// Segments follow the same rule: one without a file voids them all.
    func testSegmentWithoutAudioFileVoidsTheSegments() throws {
        let chapters = [Chapter(title: "First"), Chapter(title: "Second")]
        let index = BookContentIndex.build(
            fromChapters: chapters,
            format: .audio,
            audioSegments: [
                AudioSegment(title: "First", file: "shared.mp3", startTime: 0, endTime: 5),
                AudioSegment(title: "Second", file: "shared.mp3", startTime: 5, endTime: 9),
            ]
        )
        XCTAssertEqual(index.restoredAudioSegments()?.map(\.file), ["shared.mp3", "shared.mp3"])

        // The damage below is written by position, so stop here if the index has no first chapter.
        _ = try XCTUnwrap(index.chapters[safe: 0], "the index has no first chapter")
        var damaged = index
        damaged.chapters[0].audio?.relativeFilePath = ""
        XCTAssertNil(damaged.restoredAudioSegments())
        XCTAssertNil(damaged.resolvedAudioFilePaths(relativeTo: URL(fileURLWithPath: "/tmp/audio")))
    }

    // MARK: - Chapters of several clips (TODO I03)

    /// A chapter of several clips records each clip, starts where its first
    /// clip does, and lasts as long as its clips together, as does the
    /// book's total. Saved and read back, the index restores the very same
    /// sections, and each chapter's file is the one it starts in.
    func testSeveralClipSegmentIndexRoundTripsEveryClip() throws {
        let opening = AudioSegment(title: "Opening", file: "a.mp3", startTime: 0, endTime: 30)
        let survey = try XCTUnwrap(AudioSegment(title: "Harbor Survey", clips: [
            AudioClip(file: "a.mp3", startTime: 30, endTime: 60),
            AudioClip(file: "b.mp3", startTime: 0, endTime: 45.5),
            AudioClip(file: "Disc 2/c.mp3", startTime: 2, endTime: 12)
        ]))
        let index = BookContentIndex.build(
            fromChapters: [
                Chapter(title: "Opening", text: String(repeating: " ", count: 300)),
                Chapter(title: "Harbor Survey", text: String(repeating: " ", count: 855))
            ],
            format: .audio,
            audioFilePaths: ["/tmp/audio/a.mp3", "/tmp/audio/a.mp3"],
            audioSegments: [opening, survey]
        )

        let audio = try XCTUnwrap(index.chapters[safe: 1]?.audio, "the index has no second chapter with audio")
        XCTAssertEqual(audio.relativeFilePath, "a.mp3")
        XCTAssertEqual(audio.startTime, 30)
        XCTAssertEqual(audio.duration, 85.5)
        XCTAssertEqual(audio.clips?.map(\.relativeFilePath), ["a.mp3", "b.mp3", "Disc 2/c.mp3"])
        XCTAssertEqual(audio.clips?.map(\.startTime), [30, 0, 2])
        XCTAssertEqual(audio.clips?.map(\.duration), [30, 45.5, 10])
        XCTAssertNil(index.chapters[safe: 0]?.audio?.clips)
        XCTAssertEqual(index.totalAudioDuration, 115.5)
        XCTAssertNil(index.validationFailure(for: .audio, audioBaseURL: nil))

        let saved = try JSONDecoder().decode(BookContentIndex.self, from: JSONEncoder().encode(index))
        XCTAssertEqual(saved, index)
        XCTAssertEqual(saved.restoredAudioSegments(), [opening, survey])
        XCTAssertEqual(
            saved.resolvedAudioFilePaths(relativeTo: URL(fileURLWithPath: "/tmp/audio")),
            ["/tmp/audio/a.mp3", "/tmp/audio/a.mp3"]
        )
    }

    /// Chapters of one clip are written exactly as before, with no clip
    /// list, so no book without several-clip chapters gets a new index.
    func testOneClipSegmentIndexIsWrittenWithoutAClipList() throws {
        let index = BookContentIndex.build(
            fromChapters: [Chapter(title: "Segment", text: String(repeating: " ", count: 125))],
            format: .audio,
            audioSegments: [AudioSegment(title: "Segment", file: "shared.mp3", startTime: 10, endTime: 22.5)]
        )

        let json = String(decoding: try JSONEncoder().encode(index), as: UTF8.self)

        XCTAssertFalse(json.contains("clips"), json)
    }

    /// An index saved before chapters could play several clips, as
    /// bookInfo.json holds it, is still current and valid, and restores one
    /// clip per chapter. Its version is unchanged, so it is not rebuilt.
    func testIndexSavedBeforeClipListsRestoresOneClipPerChapter() throws {
        let json = """
        {"version":"1.0.0","kind":"audio","format":"audio","generatedAt":800000000,\
        "totalWordCount":0,"totalCharacterCount":175,"totalAudioDuration":17.5,"audioLayout":"segmented",\
        "chapters":[\
        {"chapterIndex":0,"title":"Opening","startCharacterOffset":0,"characterCount":50,"wordCount":0,\
        "headings":[{"id":"0-0-1-Opening","level":1,"text":"Opening","characterOffset":0,"globalCharacterOffset":0}],\
        "audio":{"relativeFilePath":"book.mp3","startTime":0,"duration":5}},\
        {"chapterIndex":1,"title":"Middle","startCharacterOffset":50,"characterCount":125,"wordCount":0,\
        "headings":[{"id":"1-0-1-Middle","level":1,"text":"Middle","characterOffset":0,"globalCharacterOffset":50}],\
        "audio":{"relativeFilePath":"book.mp3","startTime":5,"duration":12.5}}]}
        """

        let index = try JSONDecoder().decode(BookContentIndex.self, from: Data(json.utf8))

        XCTAssertTrue(index.isCurrent)
        XCTAssertNil(index.validationFailure(for: .audio, audioBaseURL: nil))
        XCTAssertEqual(index.chapters.map { $0.audio?.clips }, [nil, nil])
        XCTAssertEqual(index.restoredAudioSegments(), [
            AudioSegment(title: "Opening", file: "book.mp3", startTime: 0, endTime: 5),
            AudioSegment(title: "Middle", file: "book.mp3", startTime: 5, endTime: 17.5)
        ])
    }

    /// One clip without its file loses the whole set of segments, as a
    /// chapter without its file does, so no clip shifts onto another.
    func testClipWithoutAudioFileVoidsTheSegments() throws {
        let index = BookContentIndex.build(
            fromChapters: [Chapter(title: "Survey", text: String(repeating: " ", count: 30))],
            format: .audio,
            audioSegments: [try XCTUnwrap(AudioSegment(title: "Survey", clips: [
                AudioClip(file: "a.mp3", startTime: 0, endTime: 1),
                AudioClip(file: "b.mp3", startTime: 0, endTime: 2)
            ]))]
        )
        XCTAssertEqual(index.restoredAudioSegments()?.first?.clips.count, 2)

        // The damage below is written by position, so stop here if the first chapter has no second clip.
        _ = try XCTUnwrap(
            index.chapters[safe: 0]?.audio?.clips?[safe: 1],
            "the first chapter has no second clip"
        )
        for missingPath in [nil, ""] {
            var damaged = index
            damaged.chapters[0].audio?.clips?[1].relativeFilePath = missingPath
            XCTAssertNil(damaged.restoredAudioSegments(), String(describing: missingPath))
        }
        var emptied = index
        emptied.chapters[0].audio?.clips = []
        XCTAssertNil(emptied.restoredAudioSegments())
    }

    func testAudioAnalysisUsesPersistedIndexWithoutOpeningAsset() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let packageName = "SavedAudioIndex-\(UUID().uuidString).tmb"
        let package = TextMouthPaths.tmbPath(folderPath: "", tmbName: packageName)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: package) }

        var book = Book(
            title: "Saved Audio",
            format: .audio,
            filePath: package.appendingPathComponent("missing.m4b").path,
            md5Hash: "saved-audio",
            tmbDirectoryName: packageName,
            contentIndexVersion: BookContentIndex.currentVersion
        )
        let index = BookContentIndex.build(
            fromChapters: [Chapter(
                title: "Chapter",
                text: String(repeating: " ", count: 300),
                headings: [Heading(level: 1, text: "Chapter")]
            )],
            format: .audio
        )
        book.applyContentIndexSummary(index)
        try book.saveBookInfoThrowing(contentIndex: index)

        let result = try BookContentAnalysisService.load(book: book)

        XCTAssertTrue(result.usedPersistedIndex)
        XCTAssertEqual(result.content.totalCharacterCount, 300)
        XCTAssertEqual(result.index.totalAudioDuration ?? 0, 30, accuracy: 0.001)
    }

    func testTextAnalysisInjectsPersistedIndexIntoCacheLoad() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let packageName = "SavedTextIndex-\(UUID().uuidString).tmb"
        let package = TextMouthPaths.tmbPath(folderPath: "", tmbName: packageName)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: package) }

        let source = package.appendingPathComponent("book.md")
        let cache = package.appendingPathComponent("content.md")
        let markdown = "# Chapter\n\none two three"
        try markdown.write(to: source, atomically: true, encoding: .utf8)
        try markdown.write(to: cache, atomically: true, encoding: .utf8)
        var book = Book(
            title: "Saved Text",
            format: .markdown,
            filePath: source.path,
            md5Hash: "saved-text",
            tmbDirectoryName: packageName,
            cacheFormatVersion: MarkdownCacheService.currentCacheVersion,
            contentIndexVersion: BookContentIndex.currentVersion
        )
        let parsed = try MarkdownCacheService.loadFromCache(for: book)
        let index = parsed.contentIndex.replacingFormat(.markdown)
        book.applyContentIndexSummary(index)
        try book.saveBookInfoThrowing(contentIndex: index)

        let result = try BookContentAnalysisService.load(book: book)

        // The saved index is injected as it is, except for the fingerprints
        // that this first load of a cache written without them records
        // (TODO T07); they are new, so the caller must save the index.
        var injected = result.content.contentIndex
        XCTAssertNotNil(injected.textCacheFingerprint)
        injected.textCacheFingerprint = nil
        XCTAssertEqual(injected, index)
        XCTAssertFalse(result.usedPersistedIndex)
        XCTAssertEqual(result.content.totalWordCount, index.totalWordCount)

        // Once saved as callers save it, the fingerprinted index is reused.
        try LibraryPersistenceService.saveContentAnalysis(
            for: book, index: result.index, cacheFormatVersion: result.cacheFormatVersion
        )
        let reopened = try BookContentAnalysisService.load(book: book)
        XCTAssertTrue(reopened.usedPersistedIndex)
        XCTAssertEqual(reopened.content.contentIndex, result.index)
    }

    func testParserVersionForcesPreviousCacheGenerationToRebuild() {
        XCTAssertEqual(MarkdownCacheService.currentCacheVersion, "3.0.7")
        XCTAssertTrue(MarkdownCacheService.isCacheOutdated(stored: "2.0.1"))
        XCTAssertTrue(MarkdownCacheService.isCacheOutdated(stored: "3.0.2"))
        XCTAssertTrue(MarkdownCacheService.isCacheOutdated(stored: "3.0.3"))
        XCTAssertTrue(MarkdownCacheService.isCacheOutdated(stored: "3.0.4"))
        XCTAssertTrue(MarkdownCacheService.isCacheOutdated(stored: "3.0.5"))
        XCTAssertTrue(MarkdownCacheService.isCacheOutdated(stored: "3.0.6"))
        XCTAssertFalse(MarkdownCacheService.isCacheOutdated(stored: "3.0.7"))
    }

    func testFailedRegenerationLeavesPreviousCacheReadable() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let packageName = "RetainedCache-\(UUID().uuidString).tmb"
        let package = TextMouthPaths.tmbPath(folderPath: "", tmbName: packageName)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: package) }
        let cache = package.appendingPathComponent("content.md")
        try "# Last Good Cache".write(to: cache, atomically: true, encoding: .utf8)
        let book = Book(
            title: "Missing Source",
            format: .epub,
            filePath: package.appendingPathComponent("missing.epub").path,
            md5Hash: "missing-source",
            tmbDirectoryName: packageName,
            cacheFormatVersion: "2.0.1"
        )

        XCTAssertFalse(MarkdownCacheService.generateCache(for: book))
        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), "# Last Good Cache")
        XCTAssertEqual(try MarkdownCacheService.loadFromCache(for: book).allHeadings.first?.text, "Last Good Cache")
    }

    func testMigrationSelectsEveryLegacyFormatAndSkipsCompleteCurrentBooks() {
        for format in BookFormat.allCases {
            let legacy = Book(
                title: format.rawValue,
                format: format,
                filePath: "/tmp/legacy.\(format.fileExtensions.first ?? "book")",
                md5Hash: "legacy-\(format.rawValue)",
                totalWordCount: 1,
                totalCharacterCount: 10,
                audioDuration: format.isAudio ? 1 : nil,
                contentIndexVersion: nil
            )
            XCTAssertTrue(LibraryViewModel.needsContentAnalysis(legacy), format.rawValue)

            var current = legacy
            current.contentIndexVersion = BookContentIndex.currentVersion
            XCTAssertFalse(LibraryViewModel.needsContentAnalysis(current), format.rawValue)
        }
    }
}
