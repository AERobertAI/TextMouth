import os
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

    /// A partial download can turn off saving and name the missing tracks
    /// without changing the original reading or confusing its two indexes.
    func testPartialDownloadChangesOnlyItsOwnCopyOfTheReading() {
        var index = Self.indexWithATranscript()
        let content = DocumentContent(
            title: "Tracks", author: "", chapters: [Chapter(title: "One", text: "one two", headings: [])],
            contentIndex: index
        )
        index.totalWordCount = 7
        let original = ReaderViewModel.LoadedContent(
            content: content, index: index, audioFiles: ["one.wav"], audioSegments: nil,
            audioTags: AudioMetadata(title: "Tracks"), shouldPersistContentIndex: true,
            cacheFormatVersion: nil, transcriptWithheld: .textInCloud
        )
        var partial = original
        partial.shouldPersistContentIndex = false
        partial.missingFiles = .chapters("2")
        index.transcript?.audioFiles.removeAll()

        XCTAssertTrue(original.shouldPersistContentIndex)
        XCTAssertNil(original.missingFiles)
        XCTAssertFalse(partial.shouldPersistContentIndex)
        XCTAssertEqual(partial.missingFiles, .chapters("2"))
        XCTAssertEqual(partial.content.contentIndex, Self.indexWithATranscript())
        XCTAssertEqual(partial.index.totalWordCount, 7)
        XCTAssertEqual(original.index, partial.index)
        XCTAssertNotEqual(partial.index, index)
        XCTAssertEqual(partial.audioTags?.title, "Tracks")
        XCTAssertEqual(partial.transcriptWithheld, .textInCloud)
    }

    /// The committed counts survive a later change to the source row or
    /// a row that took the summary. Only the interrupted copy says it stopped.
    func testCopiesOfAnUpdateShareOnlyTheCommittedAnalysis() throws {
        var book = Book(title: "Tickets", format: .txt, filePath: "/tickets.txt", md5Hash: "tickets")
        book.totalWordCount = 14
        let original = TextCacheUpdate.summaryOnly(ContentAnalysisSummary(committed: book))
        var copy = original
        copy.recognitionStopped = true
        book.totalWordCount = 42

        let summary = try XCTUnwrap(copy.summary)
        XCTAssertTrue(summary === original.summary)
        XCTAssertFalse(original.recognitionStopped)
        XCTAssertTrue(copy.recognitionStopped)
        summary.apply(to: &book)
        XCTAssertEqual(book.totalWordCount, 14)
        book.totalWordCount = 35
        XCTAssertEqual(original.summary?.fields.totalWordCount, 14)
    }

    /// A reader taking an edit can change its own chapter and keep the
    /// committed text and its index intact for a second reader.
    func testAnAdoptedEditKeepsItsOwnChaptersAndIndex() {
        let book = Book(title: "Train times", format: .txt, filePath: "/times.txt", md5Hash: "times")
        var content = DocumentContent(
            title: book.title, author: "", chapters: [Chapter(title: "Weekdays", text: "five past", headings: [])]
        )
        let edit = BookTextEdit(committed: book, text: .document(content))
        let adopted = BookTextEditCheck.adopted(edit)
        let settlement = BookTextEditSettlement.readTaken(edit)
        content.chapters.removeAll()
        guard case .adopted(let first) = adopted, case .document(var changed) = first.text,
              case .readTaken(let second) = settlement, case .document(let kept) = second.text else {
            return XCTFail("Both readers should get the adopted document")
        }
        changed.chapters.removeAll()
        XCTAssertTrue(changed.chapters.isEmpty)
        XCTAssertEqual(kept.chapters.first?.text, "five past")
        XCTAssertEqual(kept.contentIndex.totalWordCount, 2)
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

    /// An index saved before chapters could play several clips still has
    /// usable timing and restores one clip per chapter, without pages.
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
        XCTAssertEqual(index.makeAudioDocumentContent(title: "Old", author: "")?.pages, BookPages.none)
        XCTAssertEqual(index.restoredAudioSegments(), [
            AudioSegment(title: "Opening", file: "book.mp3", startTime: 0, endTime: 5),
            AudioSegment(title: "Middle", file: "book.mp3", startTime: 5, endTime: 17.5)
        ])
    }

    /// Saving an audio chapter keeps unknown keys, even when a future
    /// reader has made its page list a kind this reader cannot use yet.
    func testAudioChapterKeepsUnknownFieldsAndUnreadablePages() throws {
        let readable = #"[{"label":"iv","chapterIndex":0,"characterOffset":1,"publisher":{"otherLabel":"4"}}]"#
        for pages in [readable, #"{"future":true}"#] {
            let input = """
            {"relativeFilePath":"part.mp3","startTime":1,"duration":3,
             "pages":\(pages),"futureTiming":{"notes":["a",2]}}
            """
            let bytes = Data(input.utf8)
            let chapter = try JSONDecoder().decode(BookContentAudioChapterIndex.self, from: bytes)
            XCTAssertEqual(chapter.pages?.first?.label, pages.hasPrefix("[") ? "iv" : nil)
            let again = try JSONEncoder().encode(chapter)
            XCTAssertEqual(try JSONSerialization.jsonObject(with: again) as? NSDictionary,
                           try JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
        }
    }

    /// An entry from a later version must survive a chapter edit without
    /// hiding the pages this reader knows on either side of it.
    func testAChapterEditKeepsUnfamiliarEntriesBetweenReadablePages() throws {
        let bytes = Data("""
        {"relativeFilePath":"part.mp3","startTime":1,"duration":30,"pages":[
          {"label":"iv","chapterIndex":0,"characterOffset":0,"publisher":"keep"},
          {"announcement":"plate 3"},null,
          {"label":"84","chapterIndex":0,"characterOffset":100}
        ]}
        """.utf8)
        var chapter = try JSONDecoder().decode(BookContentAudioChapterIndex.self, from: bytes)
        XCTAssertEqual(chapter.pages?.map(\.label), ["iv", "84"])
        chapter.relativeFilePath = "renamed.mp3"
        let updated = try JSONEncoder().encode(chapter)
        let before = try XCTUnwrap(try JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
        let after = try XCTUnwrap(try JSONSerialization.jsonObject(with: updated) as? NSDictionary)
        XCTAssertEqual(after["pages"] as? NSArray, before["pages"] as? NSArray)
        XCTAssertEqual(after["relativeFilePath"] as? String, "renamed.mp3")

        // An explicit replacement wins over any previously unreadable list.
        chapter.pages = [PageBreak(label: "85", characterOffset: 120)]
        let replaced = try JSONDecoder().decode(BookContentAudioChapterIndex.self, from: JSONEncoder().encode(chapter))
        XCTAssertEqual(replaced.pages, chapter.pages)
        XCTAssertTrue(replaced.unknownKeys.isEmpty)
    }

    /// No extra key for a book without pages. An offset from outside an
    /// audio chapter must not become a jump to another chapter.
    func testAudioIndexOmitsAbsentPagesAndChecksTheBoundsOfStoredOnes() throws {
        var chapter = Chapter(title: "Tape", text: String(repeating: " ", count: 30))
        let plain = BookContentIndex.build(fromChapters: [chapter], format: .audio)
        let data = try JSONEncoder().encode(plain)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\"pages\""))
        for offset in [-1, 30, Int.max] {
            chapter.pages = [PageBreak(label: "12", characterOffset: offset)]
            let damaged = BookContentIndex.build(fromChapters: [chapter], format: .audio)
            XCTAssertTrue(damaged.validationFailure(for: .audio, audioBaseURL: nil)?.contains("audio.pages") == true)
        }
        let text = BookContentIndex.build(fromChapters: [chapter], format: .txt)
        XCTAssertNil(text.chapters.first?.audio, "A text book keeps its pages in content.md")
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

    /// A package as an older app indexed it. Its stand-in tracks are
    /// never playable, so only the saved clock can supply the times.
    private func oldAudioPackage(
        _ measured: AudioSegment, characters: Int, manifest: Data, source: URL?
    ) throws -> Book {
        try TextMouthPaths.ensureDirectoryStructure()
        let name = "PrintedPages-\(UUID().uuidString).tmb"
        let package = TextMouthPaths.tmbPath(folderPath: "", tmbName: name)
        let folder = package.appendingPathComponent("audio")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        for track in Set(measured.clips.map(\.file)) {
            try Data(track.utf8).write(to: folder.appendingPathComponent(track))
        }
        var index = BookContentIndex.build(
            fromChapters: [Chapter(title: measured.title, text: String(repeating: " ", count: characters))],
            format: .audio, audioSegments: [measured], audioBaseURL: folder
        )
        index.version = BookContentIndex.versionBeforeAudioPages
        try manifest.write(to: folder.appendingPathComponent(AudioManifest.fileName))
        var book = Book(
            title: "Binding", format: .audio, filePath: folder.path, md5Hash: "pages",
            readingPosition: ReadingPosition(chapterIndex: 0, characterOffset: 115),
            tmbDirectoryName: name, sourceFilePath: source?.path
        )
        book.applyContentIndexSummary(index)
        try book.saveBookInfoThrowing(contentIndex: index)
        return book
    }

    /// Two tracks with an open first end the saved index measured.
    private func oldTalkingBook(keepingPages: Bool, source: URL? = nil) throws -> Book {
        let measured = try XCTUnwrap(AudioSegment(title: "Sewing", clips: [
            AudioClip(file: "a.mp3", startTime: 2, endTime: 9),
            AudioClip(file: "b.mp3", startTime: 5.25, endTime: 12)
        ]))
        let pages = keepingPages ? """
        ,"pages":[{"label":"iv","clipIndex":0,"startTime":2},{"label":"84","clipIndex":1,"startTime":8.25}]
        """ : ""
        let manifest = """
        {"publisherField":42,"segments":[{
            "title":"Sewing","file":"a.mp3","startTime":2,"endTime":0,
            "clips":[{"file":"a.mp3","startTime":2,"endTime":0},{"file":"b.mp3","startTime":5.25,"endTime":12}],
            "publisherNote":"Revised"\(pages)
        }]}
        """
        return try oldAudioPackage(measured, characters: 137, manifest: Data(manifest.utf8), source: source)
    }

    /// The statistics pass with no audio edit in progress.
    private let pageCheck = BookContentAnalysisService.AudioPageRecovery.maintenance(AudioEditActivity())

    /// A conversion or an edit can load the clock even when it will be
    /// cancelled. Only maintenance may write pages into the manifest.
    func testLookingUpTheClockDoesNotEditTheManifest() throws {
        let book = try oldTalkingBook(keepingPages: false, source: talkingBookSource())
        let manifest = book.bookFileURL.appendingPathComponent(AudioManifest.fileName)
        let before = try Data(contentsOf: manifest)
        let clock = try BookContentAnalysisService.load(book: book)
        XCTAssertTrue(clock.usedPersistedIndex)
        XCTAssertEqual(clock.index.version, "1.0.0")
        XCTAssertEqual(try Data(contentsOf: manifest), before)
        let read = try BookContentAnalysisService.load(book: book, audioPages: .reading)
        XCTAssertEqual(read.content.pages.breaks.last?.label, "84")
        XCTAssertEqual(read.originalAudioIndex, clock.index)
        // If opening also rebuilt a transcript, it must attach to the
        // clock that maintenance will still recognise on the next launch.
        XCTAssertTrue(read.usedPersistedIndex)
        XCTAssertEqual(read.index, clock.index)
        XCTAssertEqual(try Data(contentsOf: manifest), before)
    }

    /// An edit can start while the pass is checking the tracks. It must
    /// still be able to finish or cancel with the original manifest.
    func testAnAudioEditCanOvertakeThePageCheck() throws {
        let book = try oldTalkingBook(keepingPages: false, source: talkingBookSource())
        let manifest = book.bookFileURL.appendingPathComponent(AudioManifest.fileName)
        let before = try Data(contentsOf: manifest)
        let activity = AudioEditActivity()
        defer { activity.endUse(of: book.id) }
        let checked = try BookContentAnalysisService.load(book: book, isDataless: { url in
            if url.path == book.sourceFilePath { activity.beginUse(of: book.id) }
            return false
        }, audioPages: .maintenance(activity))
        XCTAssertTrue(activity.isBeingEdited(book.id))
        XCTAssertTrue(checked.usedPersistedIndex)
        XCTAssertEqual(try Data(contentsOf: manifest), before)
    }

    /// The archive can take long enough for a file to be replaced or
    /// evicted after the first local check. Neither allows the old map
    /// to be attached to the recording that is now there.
    func testAudioPageRecoveryRechecksTracksAfterReadingTheZIP() throws {
        let source = try talkingBookSource()
        let book = try oldTalkingBook(keepingPages: false, source: source)
        let folder = book.bookFileURL
        let manifest = folder.appendingPathComponent(AudioManifest.fileName)
        let before = try Data(contentsOf: manifest)
        let track = folder.appendingPathComponent("b.mp3")
        let replacement = Data("Replacement recording".utf8)
        let result = try BookContentAnalysisService.load(book: book, isDataless: { file in
            if file.path == source.path {
                do { try replacement.write(to: track, options: .atomic) }
                catch { XCTFail("Could not replace the stand-in track: \(error)") }
            }
            return false
        }, audioPages: pageCheck)
        XCTAssertEqual(try Data(contentsOf: track), replacement)
        XCTAssertEqual(try Data(contentsOf: manifest), before)
        XCTAssertTrue(result.usedPersistedIndex)
        XCTAssertEqual(result.index.version, "1.0.0")
    }

    /// A conversion owns its tracks until it finishes. The first pass
    /// must leave it alone, the next may save the recovered map.
    @MainActor
    func testPageRecoveryWaitsForAConversion() async throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let book = try oldTalkingBook(keepingPages: false, source: talkingBookSource())
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let file = book.bookFileURL.appendingPathComponent(AudioManifest.fileName)
        let before = try Data(contentsOf: file)
        library.oggConversion.beginHold = { _ in {} }
        library.oggConversion.begin(bookID: book.id, title: book.title, tracks: 2)
        await checkPages(in: library)
        library.oggConversion.end(bookID: book.id)
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(book.storedBookInfo()?.contentIndex?.version, "1.0.0")

        await checkPages(in: library)
        XCTAssertEqual(book.storedBookInfo()?.contentIndex?.chapters.first?.audio?.pages?.last?.label, "84")
        XCTAssertEqual(library.bookByID(book.id)?.readingPosition?.characterOffset, 115)
    }

    /// A conversion begun after selection owns the tracks before it
    /// renames one or changes its stamp. A reader can still use the clock.
    @MainActor
    func testConversionCanStartWhileThePageMapIsBeingRead() throws {
        let source = try talkingBookSource()
        let book = try oldTalkingBook(keepingPages: false, source: source)
        let file = book.bookFileURL.appendingPathComponent(AudioManifest.fileName)
        let before = try Data(contentsOf: file)
        let conversions = OggConversionProgress()
        conversions.beginHold = { _ in {} }
        defer { conversions.end(bookID: book.id) }
        let result = try BookContentAnalysisService.load(book: book, isDataless: { url in
            if url.path == source.path {
                conversions.begin(bookID: book.id, title: book.title, tracks: 2)
            }
            return false
        }, audioPages: .maintenance(AudioEditActivity(), conversions: conversions))
        XCTAssertEqual(conversions.underWay?.id, book.id)
        XCTAssertTrue(result.usedPersistedIndex)
        XCTAssertEqual(result.index.version, "1.0.0")
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    /// Wait for the worker and the summary it sends to the library.
    @MainActor
    private func checkPages(in library: LibraryViewModel, access: MaintenanceFileAccess = .live) async {
        let finished = expectation(description: "The statistics pass finished")
        finished.assertForOverFulfill = false
        library.calculateMissingBookStats(access: access) { finished.fulfill() }
        await fulfillment(of: [finished], timeout: 10)
    }

    /// In a shared data folder the older app would keep rebuilding a
    /// 1.1.0 index. Check the actual package twice, including a second
    /// read on a Mac that no longer has the ZIP.
    @MainActor
    func testCloudLibraryKeepsTheOldReadersIndexAndStoresPagesOnce() async throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let local = CloudServices.bookStorage
        let storage = FakeBookCloudStorage()
        CloudServices.bookStorage = storage
        defer { CloudServices.bookStorage = local }
        let source = try talkingBookSource()
        let book = try oldTalkingBook(keepingPages: false, source: source)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let index = TextMouthPaths.contentIndexPath(in: book.tmbDirectory)
        let record = TextMouthPaths.bookInfoPath(in: book.tmbDirectory)
        let oldIndex = try Data(contentsOf: index)
        let oldRecord = try Data(contentsOf: record)
        await checkPages(in: library)
        let file = book.bookFileURL.appendingPathComponent(AudioManifest.fileName)
        let manifest = try Data(contentsOf: file)
        XCTAssertEqual(try AudioManifest.decoded(from: manifest).segments?.first?.pages.count, 2)
        try FileManager.default.removeItem(at: source)
        await checkPages(in: library)
        let read = try BookContentAnalysisService.load(book: book, audioPages: .reading)
        XCTAssertEqual(read.content.pages.breaks.last?.label, "84")
        XCTAssertEqual(try Data(contentsOf: file), manifest)
        XCTAssertEqual(try Data(contentsOf: index), oldIndex)
        XCTAssertEqual(try Data(contentsOf: record), oldRecord)
        XCTAssertEqual(library.bookByID(book.id)?.contentIndexVersion, "1.0.0")
    }

    /// TextMouth Sync compares the recording's manifest, but each device
    /// can rewrite its own derived index without sending a book back.
    func testOnlyThePageManifestChangesTheSyncedVersion() {
        /// The three files a page upgrade could write.
        func version(index: String, pages: String) -> [String] {
            StoreBackup.travelingVersion([
                .init(path: TextMouthPaths.contentIndexFileName, sha256: index, blob: "clock", role: "other", size: 1),
                .init(path: TextMouthPaths.bookInfoFileName, sha256: index, blob: "record", role: "record", size: 1),
                .init(path: "audio/manifest.json", sha256: pages, blob: "manifest", role: "content", size: 1)
            ])
        }
        let updated = version(index: "1.1.0", pages: "iv and 84")
        XCTAssertEqual(version(index: "1.0.0", pages: "iv and 84"), updated)
        XCTAssertNotEqual(version(index: "1.1.0", pages: "none"), updated)
    }

    /// A launch-sized library of rows alone. No package or real file is
    /// needed to tell an ordinary import from an archive at this point.
    private func oldRecordingRows(fromZIP: Bool) -> [Book] {
        (0..<1_000).map { n in
            Book(title: "Part \(n)", format: .audio, filePath: "/books/\(n).tmb/audio", md5Hash: "recording",
                 totalWordCount: 0, totalCharacterCount: 720_000, tmbDirectoryName: "\(n).tmb",
                 sourceFilePath: "/recordings/\(n)" + (fromZIP ? ".zip" : ""),
                 audioDuration: 72_000, contentIndexVersion: "1.0.0")
        }
    }

    /// The launch filter runs on the main thread. Give it rows alone,
    /// with no packages, as it would see them before a download.
    func testPageCheckSelectsArchivesWithoutWalkingOrdinaryTrackFolders() {
        let rows = oldRecordingRows(fromZIP: false)
        let start = ContinuousClock.now
        let selected = rows.filter(LibraryViewModel.needsContentAnalysis)
        print("PG14 launch filter for 1,000 recordings \(start.duration(to: .now))")
        XCTAssertTrue(selected.isEmpty)
        guard var book = rows.first else { return XCTFail("Expected a recording") }
        for source in ["/books/Édition.ZIP", "/books/Volume.daisy", nil] {
            book.sourceFilePath = source
            XCTAssertTrue(LibraryViewModel.needsContentAnalysis(book))
        }
        book.sourceFilePath = "/recordings/1"
        book.audioDuration = nil
        XCTAssertTrue(LibraryViewModel.needsContentAnalysis(book), "The ordinary statistics repair still runs")
    }

    /// Even if every book needs checking, the main actor hands off the
    /// work before looking for a package. Time both stages separately.
    @MainActor
    func testLaunchWithAThousandArchivedBooksChecksFilesOffMain() async throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let storage = CloudServices.bookStorage
        CloudServices.bookStorage = FakeBookCloudStorage()
        defer { CloudServices.bookStorage = storage }
        let rows = oldRecordingRows(fromZIP: true)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: rows)
        let seen = OSAllocatedUnfairLock(initialState: (total: 0, main: 0))
        let access = MaintenanceFileAccess(isDataless: { _ in
            seen.withLock { calls in
                calls.total += 1
                if Thread.isMainThread { calls.main += 1 }
            }
            return true
        })
        let finished = expectation(description: "The cloud-only books were left alone")
        finished.assertForOverFulfill = false
        let start = ContinuousClock.now
        library.calculateMissingBookStats(access: access) { finished.fulfill() }
        let handedOff = ContinuousClock.now
        await fulfillment(of: [finished], timeout: 60)
        print("PG14 1,000 ZIPs. Main actor \(start.duration(to: handedOff)), cloud skips \(handedOff.duration(to: .now))")
        let calls = seen.withLock { $0 }
        XCTAssertEqual(calls.total, rows.count)
        XCTAssertEqual(calls.main, 0)
        XCTAssertEqual(library.library.books, rows)

        // No original ZIP on this device. In a shared folder a page
        // pass alone now has no work, even with a thousand old clocks.
        var shared = rows
        for i in shared.indices { shared[i].sourceFilePath = nil }
        library.library = Library(books: shared)
        await checkPages(in: library, access: access)
        XCTAssertEqual(seen.withLock { $0.total }, calls.total)

        // Ordinary statistics repair still checks a book it can fix.
        guard var incomplete = shared.first else { return XCTFail("Expected a recording") }
        incomplete.audioDuration = nil
        library.library = Library(books: [incomplete])
        await checkPages(in: library, access: access)
        XCTAssertEqual(seen.withLock { $0.total }, calls.total + 1)
    }

    /// A missing original on this device says nothing about whether
    /// another device may bring a page-bearing manifest later.
    func testAudioPageCheckWithoutNavigationLeavesTheOldIndexAlone() throws {
        let book = try oldTalkingBook(keepingPages: false)
        let result = try BookContentAnalysisService.load(book: book, audioPages: pageCheck)
        XCTAssertTrue(result.usedPersistedIndex)
        XCTAssertNil(result.originalAudioIndex)
        XCTAssertEqual(result.index.version, "1.0.0")
    }

    /// Twenty hours and 3,600 pages given backwards. No recording at all
    /// in the ZIP, so any attempt to extract a track would fail. Report
    /// the upgrade and the following reopen separately from fixture setup.
    func testRereadingTwentyHoursWithThousandsOfPages() throws {
        let numbers = 0..<3600
        let spans = numbers.reversed().map { number in
            "<span class='page-normal'><a href='a.smil#p\(number)'>\(number + 1)</a></span>"
        }
        let clips = numbers.map { number in
            "<par id='p\(number)'><audio src='a.mp3' clipBegin='\(20 * number)s' clipEnd='\(20 * (number + 1))s'/></par>"
        }
        let ncc = "<html><body><h1><a href='a.smil#p0'>Binding</a></h1>\(spans.joined())</body></html>"
        let smil = "<smil><body><seq>\(clips.joined())</seq></body></smil>"
        let source = try makeTemporaryZip(prefix: "ManyPages", entries: [
            "ncc.html": Data(ncc.utf8), "a.smil": Data(smil.utf8)
        ])
        defer { try? FileManager.default.removeItem(at: source) }
        let track = AudioSegment(title: "Binding", file: "a.mp3", startTime: 0, endTime: 72_000)
        let manifest = try JSONEncoder().encode(AudioManifest(segments: [track]))
        let book = try oldAudioPackage(track, characters: 720_000, manifest: manifest, source: source)

        let start = ContinuousClock.now
        let result = try BookContentAnalysisService.load(book: book, audioPages: pageCheck)
        let old = try XCTUnwrap(result.originalAudioIndex)
        let saved = try XCTUnwrap(LibraryPersistenceService.saveContentAnalysis(
            for: book, index: result.index, cacheFormatVersion: nil, replacingAudioIndex: old
        ))
        let written = ContinuousClock.now
        let reopened = try BookContentAnalysisService.load(book: saved)
        let elapsed = written.duration(to: .now)
        print("PG14 20 hours, 3,600 pages. Upgrade and save \(start.duration(to: written)), reopen \(elapsed)")

        XCTAssertFalse(result.usedPersistedIndex)
        XCTAssertTrue(reopened.usedPersistedIndex)
        XCTAssertEqual(saved.readingPosition?.characterOffset, 115)
        XCTAssertEqual(reopened.index.totalAudioDuration, 72_000)
        XCTAssertEqual(reopened.index.restoredAudioSegments()?.first?.clips, track.clips)
        XCTAssertEqual(reopened.content.pages, result.content.pages)
        let pages = reopened.content.pages.breaks
        XCTAssertEqual(pages.count, numbers.count)
        XCTAssertNil(pages.enumerated().first { index, page in
            page != PageBreak(label: String(index + 1), characterOffset: index * 200)
        })
    }

    /// A 1.0.0 reader can discard a newer index's pages when rebuilding
    /// it. The next load puts them back from the manifest without probing
    /// or changing the recording, even as the listener moves ahead.
    func testAudioPageUpgradeKeepsTheMeasuredClockAndNewestPlace() throws {
        let book = try oldTalkingBook(keepingPages: true)
        XCTAssertTrue(LibraryViewModel.needsContentAnalysis(book))
        let old = try XCTUnwrap(book.storedBookInfo()?.contentIndex)
        let result = try BookContentAnalysisService.load(book: book, audioPages: pageCheck)
        XCTAssertFalse(result.usedPersistedIndex)
        XCTAssertNil(result.movedPlaces)
        XCTAssertEqual(result.content.pages.breaks, [
            PageBreak(label: "iv", characterOffset: 0), PageBreak(label: "84", characterOffset: 100)
        ])
        XCTAssertEqual(result.index.restoredAudioSegments(), old.restoredAudioSegments())
        XCTAssertEqual(result.index.totalCharacterCount, old.totalCharacterCount)
        XCTAssertEqual(result.index.totalAudioDuration, old.totalAudioDuration)
        var newer = book
        newer.readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: 127)
        newer.bookmarks = [Bookmark(
            number: 1, chapterIndex: 0, characterOffset: 117, label: "Added while reading",
            dateCreated: Date(timeIntervalSince1970: 100)
        )]
        LibraryPersistenceService.saveBookInfo(for: newer)
        let saved = try XCTUnwrap(LibraryPersistenceService.saveContentAnalysis(
            for: book, index: result.index, cacheFormatVersion: nil, replacingAudioIndex: old
        ))
        XCTAssertEqual(saved.readingPosition?.characterOffset, 127)
        XCTAssertEqual(saved.bookmarks, newer.bookmarks)
        XCTAssertEqual(saved.storedBookInfo()?.bookmarks, newer.bookmarks)
        XCTAssertFalse(LibraryViewModel.needsContentAnalysis(saved))
        let again = try BookContentAnalysisService.load(book: saved)
        XCTAssertTrue(again.usedPersistedIndex)
        XCTAssertEqual(again.content.pages, result.content.pages)
    }

    /// Editing a chapter in place keeps the ID, package path and source
    /// hash. A page check started before that edit must let the new index
    /// stand, whether its save has reached the disk yet or is waiting.
    func testAudioPageRecoveryYieldsToAnEditedIndex() throws {
        for pending in [true, false] {
            let book = try oldTalkingBook(keepingPages: true)
            let old = try XCTUnwrap(book.storedBookInfo()?.contentIndex)
            let result = try BookContentAnalysisService.load(book: book, audioPages: pageCheck)
            XCTAssertFalse(result.content.pages.isEmpty)
            var edited = old
            _ = try XCTUnwrap(edited.chapters.first)
            edited.chapters[0].title = "Étoffe"
            LibraryPersistenceService.saveBookInfo(for: book, contentIndex: edited)
            if !pending { LibraryPersistenceService.writePendingBookInfoNow(bookID: book.id) }
            let stale = try LibraryPersistenceService.saveContentAnalysis(
                for: book, index: result.index, cacheFormatVersion: nil, replacingAudioIndex: old
            )
            LibraryPersistenceService.writePendingBookInfoNow(bookID: book.id)
            XCTAssertNil(stale)
            XCTAssertEqual(book.storedBookInfo()?.contentIndex, edited)
            XCTAssertEqual(book.ownStoredRecord()?.state.readingPosition?.characterOffset, 115)
        }
    }

    /// A cloud-only clip defers the whole rereading. The usual cached
    /// reading still opens at the old place and a later pass can retry.
    func testAudioPageUpgradeWaitsForTheLastTrack() throws {
        let book = try oldTalkingBook(keepingPages: true)
        let result = try BookContentAnalysisService.load(
            book: book, isDataless: { $0.lastPathComponent == "b.mp3" }, audioPages: pageCheck
        )
        XCTAssertTrue(result.usedPersistedIndex)
        XCTAssertEqual(result.index.version, BookContentIndex.versionBeforeAudioPages)
        XCTAssertTrue(result.content.pages.breaks.isEmpty)
        XCTAssertEqual(book.storedBookInfo()?.state.readingPosition?.characterOffset, 115)
        XCTAssertTrue(LibraryViewModel.needsContentAnalysis(book))
    }

    /// The original of oldTalkingBook, with a heading and two pages.
    /// The second file's start can be changed to stand for a different
    /// edition now at the original path.
    private func talkingBookSource(secondStart: Double = 5.25) throws -> URL {
        let ncc = """
        <html><body><h1><a href="a.smil#open">Sewing</a></h1>
        <span class="page-front"><a href="a.smil#open">iv</a></span>
        <span class="page-normal"><a href="a.smil#p84">84</a></span></body></html>
        """
        let smil = """
        <smil><body><seq>
          <par id="open"><audio src="a.mp3" clip-begin="npt=2s"/></par>
          <par><audio src="b.mp3" clipBegin="\(secondStart)s" clipEnd="8.25s"/></par>
          <par id="p84"><audio src="b.mp3" clipBegin="8.25s" clipEnd="12s"/></par>
        </seq></body></smil>
        """
        let source = try makeTemporaryZip(prefix: "OldPages", entries: [
            "ncc.html": Data(ncc.utf8), "a.smil": Data(smil.utf8),
            "a.mp3": Data("a.mp3".utf8), "b.mp3": Data("b.mp3".utf8)
        ])
        addTeardownBlock { try? FileManager.default.removeItem(at: source) }
        return source
    }

    /// An old import left the links in the original ZIP. Keep them in
    /// the manifest once, alongside unknown publisher fields. Then write
    /// the original 1.0.0 index over the new one, as the older reader
    /// can do, and load again without access to the original archive.
    func testPageRecoverySurvivesAnOlderReaderRewritingTheIndex() throws {
        let source = try talkingBookSource()
        let book = try oldTalkingBook(keepingPages: false, source: source)
        let oldIndex = try XCTUnwrap(book.storedBookInfo()?.contentIndex)
        let result = try BookContentAnalysisService.load(book: book, audioPages: pageCheck)
        XCTAssertEqual(result.content.pages.breaks, [
            PageBreak(label: "iv", characterOffset: 0), PageBreak(label: "84", characterOffset: 100)
        ])
        let file = book.bookFileURL.appendingPathComponent(AudioManifest.fileName)
        let data = try Data(contentsOf: file)
        let fields = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(fields["publisherField"] as? Int, 42)
        let sections = try XCTUnwrap(fields["segments"] as? [[String: Any]])
        XCTAssertEqual(sections.first?["publisherNote"] as? String, "Revised")
        XCTAssertEqual((sections.first?["pages"] as? [[String: Any]])?.count, 2)
        let upgraded = try XCTUnwrap(LibraryPersistenceService.saveContentAnalysis(
            for: book, index: result.index, cacheFormatVersion: nil
        ))
        XCTAssertEqual(upgraded.storedBookInfo()?.contentIndex?.version, "1.1.0")
        let rewritten = try XCTUnwrap(LibraryPersistenceService.saveContentAnalysis(
            for: upgraded, index: oldIndex, cacheFormatVersion: nil
        ))
        XCTAssertEqual(rewritten.storedBookInfo()?.contentIndex?.version, "1.0.0")
        XCTAssertNil(rewritten.storedBookInfo()?.contentIndex?.chapters.first?.audio?.pages)
        let again = try BookContentAnalysisService.load(
            book: rewritten, isDataless: { $0.path == source.path }, audioPages: .reading
        )
        XCTAssertEqual(again.content.pages, result.content.pages)
        XCTAssertEqual(rewritten.readingPosition?.characterOffset, 115)
        XCTAssertEqual(try Data(contentsOf: file), data)
    }

    /// Without its index an old book can use the lengths of a fresh
    /// analysis and the same original map. No media framework is involved.
    func testRecoverAudioPagesAfterLosingTheIndexFile() throws {
        let versions: [String?] = [BookContentIndex.versionBeforeAudioPages, nil]
        for version in versions {
            var book = try oldTalkingBook(keepingPages: false, source: talkingBookSource())
            book.contentIndexVersion = version
            try FileManager.default.removeItem(at: TextMouthPaths.contentIndexPath(in: book.tmbDirectory))
            let result = try BookContentAnalysisService.analyzeAudio(
                book: book, url: book.bookFileURL,
                prober: AudioMediaProber { .success($0.lastPathComponent == "a.mp3" ? 9 : 12) },
                audioPages: pageCheck
            )
            XCTAssertEqual(result.index.version, BookContentIndex.currentVersion)
            XCTAssertEqual(result.content.pages.breaks.last, PageBreak(label: "84", characterOffset: 100))
            XCTAssertEqual(result.index.chapters.first?.audio?.pages, result.content.pages.breaks)
        }
    }

    /// A reader rebuilding a missing clock can show the pages while
    /// saving a clock that still asks maintenance to keep them permanently.
    func testOpeningBeforeMaintenancePreservesThePageRecoveryRequest() throws {
        let source = try talkingBookSource()
        let book = try oldTalkingBook(keepingPages: false, source: source)
        let manifest = book.bookFileURL.appendingPathComponent(AudioManifest.fileName)
        let before = try Data(contentsOf: manifest)
        try FileManager.default.removeItem(at: TextMouthPaths.contentIndexPath(in: book.tmbDirectory))
        let opened = try BookContentAnalysisService.analyzeAudio(
            book: book, url: book.bookFileURL,
            prober: AudioMediaProber { .success($0.lastPathComponent == "a.mp3" ? 9 : 12) },
            audioPages: .reading
        )
        XCTAssertFalse(opened.usedPersistedIndex)
        XCTAssertEqual(opened.content.pages.breaks.last?.label, "84")
        XCTAssertEqual(opened.index.version, "1.0.0")
        XCTAssertNil(opened.index.chapters.first?.audio?.pages)
        XCTAssertEqual(try Data(contentsOf: manifest), before)
        let replacement = try XCTUnwrap(LibraryPersistenceService.saveContentAnalysis(
            for: book, index: opened.index, cacheFormatVersion: nil
        ))
        XCTAssertTrue(LibraryViewModel.needsContentAnalysis(replacement))
        let recovered = try BookContentAnalysisService.load(book: replacement, audioPages: pageCheck)
        XCTAssertEqual(recovered.index.version, "1.1.0")
        XCTAssertEqual(recovered.content.pages, opened.content.pages)
        try FileManager.default.removeItem(at: source)
        let again = try BookContentAnalysisService.load(book: replacement, audioPages: .reading)
        XCTAssertEqual(again.content.pages, opened.content.pages)
    }

    /// A plain segmented ZIP has no navigation to wait for. It should
    /// finish once and stay out of every later launch's analysis.
    func testAnUnpagedAudioZipFinishesItsPageCheck() throws {
        let source = try makeTemporaryZip(prefix: "PlainAudio", entries: ["a.mp3": Data("plain".utf8)])
        addTeardownBlock { try? FileManager.default.removeItem(at: source) }
        var book = try oldTalkingBook(keepingPages: false, source: source)
        let result = try BookContentAnalysisService.load(book: book, audioPages: pageCheck)
        XCTAssertTrue(result.content.pages.isEmpty)
        book.applyContentIndexSummary(result.index)
        XCTAssertFalse(LibraryViewModel.needsContentAnalysis(book))
    }

    /// Neither a cloud-only archive nor another edition at the same path
    /// can change this book's index, package files or listening position.
    func testPageRecoveryDefersWithoutTheMatchingLocalArchive() throws {
        for cloudOnly in [true, false] {
            let source = try talkingBookSource(secondStart: cloudOnly ? 5.25 : 6)
            let book = try oldTalkingBook(keepingPages: false, source: source)
            let file = book.bookFileURL.appendingPathComponent(AudioManifest.fileName)
            let before = try Data(contentsOf: file)
            let result = try BookContentAnalysisService.load(
                book: book, isDataless: { cloudOnly && $0.path == source.path }, audioPages: pageCheck
            )
            XCTAssertTrue(result.usedPersistedIndex)
            XCTAssertTrue(result.content.pages.breaks.isEmpty)
            XCTAssertEqual(result.index.version, "1.0.0")
            XCTAssertEqual(try Data(contentsOf: file), before)
            XCTAssertEqual(book.storedBookInfo()?.state.readingPosition?.characterOffset, 115)
        }
    }

    /// A package can itself be a link. Comparing a manifest to a package
    /// after resolving both would let the page check write outside the library.
    func testAudioPageRecoveryLeavesALinkedPackageAlone() throws {
        let book = try oldTalkingBook(keepingPages: false, source: talkingBookSource())
        let outside = try makeSandboxDirectory("LinkedPagePackage").appendingPathComponent("Other.tmb")
        let file = book.bookFileURL.appendingPathComponent(AudioManifest.fileName)
        let before = try Data(contentsOf: file)
        try FileManager.default.moveItem(at: book.tmbDirectory, to: outside)
        try FileManager.default.createSymbolicLink(at: book.tmbDirectory, withDestinationURL: outside)

        let result = try BookContentAnalysisService.load(book: book, audioPages: pageCheck)
        XCTAssertTrue(result.usedPersistedIndex)
        XCTAssertEqual(result.index.version, "1.0.0")
        let opened = try BookContentAnalysisService.load(book: book, audioPages: .reading)
        XCTAssertTrue(opened.content.pages.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    /// With a read-only package even a writable audio subfolder must stay
    /// as it is. There is nowhere to save the matching index and record.
    func testAudioPageRecoveryWaitsForAWritablePackage() throws {
        let book = try oldTalkingBook(keepingPages: false, source: talkingBookSource())
        let file = book.bookFileURL.appendingPathComponent(AudioManifest.fileName)
        let before = try Data(contentsOf: file)
        let path = book.tmbDirectory.path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path) }

        let result = try BookContentAnalysisService.load(book: book, audioPages: pageCheck)
        XCTAssertTrue(result.usedPersistedIndex)
        XCTAssertEqual(result.index.version, "1.0.0")
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(result.index.restoredAudioSegments()?.first?.title, "Sewing")

        // Reading needs no write and still offers the printed pages.
        let opened = try BookContentAnalysisService.load(book: book, audioPages: .reading)
        XCTAssertTrue(opened.usedPersistedIndex)
        XCTAssertEqual(opened.content.pages.breaks.map(\.label), ["iv", "84"])
        XCTAssertEqual(opened.index, result.index)
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(book.storedBookInfo()?.contentIndex, result.index)
    }

    /// A concurrent edit between matching the navigation and writing its
    /// pages must win, even if it changes only a publisher's own fields.
    func testAChangedManifestKeepsTheNewerEdit() throws {
        let book = try oldTalkingBook(keepingPages: false)
        let location = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL))
        let original = try Data(contentsOf: location.url)
        let edit = Data(#"{"publisherField":"changed"}"#.utf8)
        let changed = try BookManifestFile.change(manifestAt: location, of: book.id, ifStill: original) { object in
            do { try edit.write(to: location.url) }
            catch { XCTFail("Could not write the concurrent edit: \(error)") }
            object["segments"] = []
        }
        XCTAssertFalse(changed)
        XCTAssertEqual(try Data(contentsOf: location.url), edit)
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
