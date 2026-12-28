import os
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers
@testable import TextMouthSearch

/// Where and when Search Library says a match in a transcribed audiobook is
/// heard (DR04, DR05): the audio chapter and the time, from the book's
/// stored index alone, and no time at all once that index or the files it
/// describes cannot be trusted.
@MainActor
final class LibrarySearchAudioPlacesTests: XCTestCase {
    // MARK: Fixtures

    /// A made-up match at `offset` of chapter `chapter`, named `location`
    /// as the search engine named it.
    private func makeMatch(chapter: Int, offset: Int, location: String? = "Transcript Chapter") -> BookSearchResult {
        var match = BookSearchResult(
            chapterIndex: chapter, characterOffset: offset, matchedText: "one", contextSnippet: "Second one.",
            globalOffset: offset
        )
        match.locationTitle = location
        return match
    }

    /// An audiobook's index over the two chapters of
    /// `TranscriptTextTests.timedText`, with that text's layer: the first
    /// chapter's sentences start at 1, 4, and 4.5 seconds, at offsets 7, 18,
    /// and 30; the second chapter has none.
    private func makeIndex() -> BookContentIndex {
        let text = TranscriptTextTests.timedText
        // The audio chapters count tenths of seconds, not transcript letters.
        let audio = text.chapters.map { Chapter(title: $0.title, text: String(repeating: " ", count: 60)) }
        var index = BookContentIndex.build(fromChapters: audio, format: .audio)
        index.transcript = text.index
        return index
    }

    /// Places whose text and one audio file, "Harbor.m4b", have made-up
    /// fingerprints, for the tests of files that changed.
    private func makePlaces() throws -> LibrarySearchAudioPlaces {
        let read = try LibrarySearchAudioPlaces.reading(makeIndex()).get()
        return LibrarySearchAudioPlaces(
            timing: read.timing,
            chapterTitles: read.chapterTitles,
            chapterLengths: read.chapterLengths,
            text: TextCacheFingerprint(
                source: FileFingerprint(stamp: sourceStamp, digest: "source-digest"),
                cache: FileFingerprint(stamp: textStamp, digest: "text-digest")
            ),
            audioFiles: [TranscriptAudioFile(path: "Harbor.m4b", fingerprint: FileFingerprint(stamp: audioStamp, digest: "audio-digest"))],
            audioPaths: nil
        )
    }

    /// transcript.json's size and date as the made-up places recorded them.
    private let sourceStamp = FileStamp(byteCount: 900, modificationTimeNanoseconds: 30_000_000_000)
    /// Where the made-up book's transcript.json would be; nothing reads it.
    private let transcriptURL = URL(fileURLWithPath: "/Users/reader/Library/Harbor.tmb/transcript.json")
    /// content.md's size and date as the made-up places recorded them.
    private let textStamp = FileStamp(byteCount: 300, modificationTimeNanoseconds: 40_000_000_000)
    /// The audio file's size and date as the made-up places recorded them.
    private let audioStamp = FileStamp(byteCount: 5_000, modificationTimeNanoseconds: 60_000_000_000)
    /// Where the made-up book's one audio file is.
    private let audioURL = URL(fileURLWithPath: "/Users/reader/Library/Harbor.m4b")

    /// Why `places` withholds its times when transcript.json is `source`
    /// now (as recorded unless given), content.md is `text` now, with the
    /// digest `digest`, and the audio file is `audio` now.
    private func staleness(
        of places: LibrarySearchAudioPlaces,
        source: FileStamp?? = nil,
        sourceInCloud: Bool = false,
        text: FileStamp?,
        digest: String? = "text-digest",
        audio: FileStamp?,
        audioInCloud: Bool = false,
        at url: URL? = nil
    ) -> LibrarySearchAudioPlacesWithheld? {
        places.textStaleness(
            transcriptAt: transcriptURL,
            transcript: source ?? sourceStamp,
            transcriptIsInCloud: sourceInCloud,
            content: text,
            contentDigest: {
                guard let digest else { throw CocoaError(.fileReadNoSuchFile) }
                return digest
            }
        ) ?? places.audioStaleness(audioAt: url ?? audioURL) { _ in (stamp: audio, isInCloud: audioInCloud) }
    }

    // MARK: Reading an Index

    /// An index with a current transcript layer places a match: it names
    /// the audio chapter and gives the time its sentence starts, counted
    /// from the start of the book.
    func testACurrentIndexNamesTheAudioChapterAndTheTime() throws {
        let index = makeIndex()
        let places = try LibrarySearchAudioPlaces.reading(index).get()
        let placed = places.placing(
            [makeMatch(chapter: 0, offset: 20), makeMatch(chapter: 1, offset: 0)], bookTitle: "Harbor Notes"
        )
        XCTAssertEqual(placed.map(\.locationTitle), ["Title", "Quiet"], "The audio chapters' titles")
        XCTAssertEqual(placed.first?.time, 4, "The second sentence starts 4 seconds into the first chapter")
        XCTAssertEqual(places.timing.chapterStarts, [0, 6])
        XCTAssertEqual(placed.last?.time, 6, "The second chapter starts 6 seconds into the book")
    }

    /// A match in a chapter's heading, or between two sentences, gets the
    /// time Search in Book gives the same match, which is where opening it
    /// lands: the chapter's start, and the start of the next sentence. A
    /// rule of the search's own that gave such a match no time would make
    /// the two searches disagree about one place.
    func testAHeadingOrAGapTakesTheTimeSearchInBookGives() throws {
        let index = makeIndex()
        let places = try LibrarySearchAudioPlaces.reading(index).get()
        let text = TranscriptTextTests.timedText
        let audio = text.chapters.map { Chapter(title: $0.title, text: String(repeating: " ", count: 60)) }
        let inBook = BookSearchTiming.forTranscript(text, audioChapters: audio)

        let placed = places.placing(
            [makeMatch(chapter: 0, offset: 0), makeMatch(chapter: 0, offset: 17)], bookTitle: "Harbor Notes"
        )

        XCTAssertEqual(placed.map(\.time), [0, 4])
        XCTAssertEqual(placed.map(\.time), [
            inBook.time(chapterIndex: 0, characterOffset: 0), inBook.time(chapterIndex: 0, characterOffset: 17),
        ])
        XCTAssertEqual(placed.map(\.locationTitle), ["Title", "Title"])
    }

    /// A valid transcript layer does not make an old audio index current.
    func testOldAudioIndexWithCurrentLayerIsRejected() {
        var index = makeIndex()
        index.version = "0"
        XCTAssertEqual(LibrarySearchAudioPlaces.reading(index).failure, .indexNotTrusted)
    }

    /// A match the index has no place for (a chapter it does not list, or
    /// an offset past the chapter's end) keeps its name and gets no time.
    func testAMatchOutsideTheIndexGetsNoTime() throws {
        let places = try LibrarySearchAudioPlaces.reading(makeIndex()).get()
        let outside = [makeMatch(chapter: 0, offset: 100_000), makeMatch(chapter: 7, offset: 0)]
        XCTAssertEqual(places.placing(outside, bookTitle: "Harbor Notes"), outside)
    }

    /// An index without a transcript layer, or with one of an older
    /// version, says nothing a search trusts.
    func testAnIndexWithoutACurrentLayerIsNotTrusted() throws {
        var index = makeIndex()
        index.transcript?.version = "1.0.0"
        XCTAssertEqual(LibrarySearchAudioPlaces.reading(index).failure, .indexNotTrusted)
        index.transcript = nil
        XCTAssertEqual(LibrarySearchAudioPlaces.reading(index).failure, .noTranscript)
    }

    // MARK: Files That Changed

    /// With transcript.json, content.md and the audio as recorded, the
    /// times hold; the text's digest is not even asked for.
    func testUnchangedFilesKeepTheirTimes() throws {
        let places = try makePlaces()
        var digestsAsked = 0
        let stale = places.textStaleness(
            transcriptAt: transcriptURL,
            transcript: sourceStamp,
            transcriptIsInCloud: false,
            content: textStamp,
            contentDigest: {
                digestsAsked += 1
                return "other"
            }
        )
        XCTAssertNil(stale)
        XCTAssertEqual(digestsAsked, 0)
        XCTAssertNil(staleness(of: places, text: textStamp, audio: audioStamp))
    }

    /// A content.md of another size, or missing, or of another date and
    /// other bytes, withholds the times; one whose date alone moved keeps
    /// them, as when a sync or a restore wrote the same text again.
    func testAChangedTextWithholdsTheTimes() throws {
        let places = try makePlaces()
        let resized = FileStamp(byteCount: 301, modificationTimeNanoseconds: textStamp.modificationTimeNanoseconds)
        let redated = FileStamp(byteCount: 300, modificationTimeNanoseconds: 99_000_000_000)
        XCTAssertEqual(staleness(of: places, text: resized, audio: audioStamp), .textChanged)
        XCTAssertEqual(staleness(of: places, text: nil, audio: audioStamp), .textChanged)
        XCTAssertEqual(staleness(of: places, text: redated, digest: "other", audio: audioStamp), .textChanged)
        XCTAssertEqual(staleness(of: places, text: redated, digest: nil, audio: audioStamp), .textChanged)
        XCTAssertNil(staleness(of: places, text: redated, digest: "text-digest", audio: audioStamp))
    }

    /// A transcript.json of another size is another transcript: no times.
    /// One only in the cloud, or missing, is no change, as for the reader.
    func testAChangedTranscriptWithholdsTheTimes() throws {
        let places = try makePlaces()
        let resized = FileStamp(byteCount: 901, modificationTimeNanoseconds: sourceStamp.modificationTimeNanoseconds)
        XCTAssertEqual(staleness(of: places, source: resized, text: textStamp, audio: audioStamp), .textChanged)
        XCTAssertNil(staleness(of: places, source: .some(nil), text: textStamp, audio: audioStamp))
        XCTAssertNil(staleness(of: places, source: resized, sourceInCloud: true, text: textStamp, audio: audioStamp))
    }

    /// Audio of another size or date, or missing, or another file, is no
    /// longer the audio transcribed: the times are withheld. Audio only in
    /// the cloud is taken on trust, as opening the book takes it: with
    /// iCloud Drive keeping audio in the cloud, no book would have a time.
    func testChangedAudioWithholdsTheTimes() throws {
        let places = try makePlaces()
        let resized = FileStamp(byteCount: 5_001, modificationTimeNanoseconds: audioStamp.modificationTimeNanoseconds)
        let redated = FileStamp(byteCount: 5_000, modificationTimeNanoseconds: 99_000_000_000)
        XCTAssertEqual(staleness(of: places, text: textStamp, audio: resized), .audioChanged)
        XCTAssertEqual(staleness(of: places, text: textStamp, audio: redated), .audioChanged)
        XCTAssertEqual(staleness(of: places, text: textStamp, audio: nil), .audioChanged)
        let other = URL(fileURLWithPath: "/Users/reader/Library/Other.m4b")
        XCTAssertEqual(staleness(of: places, text: textStamp, audio: audioStamp, at: other), .audioChanged)
        XCTAssertNil(staleness(of: places, text: textStamp, audio: nil, audioInCloud: true))
    }

    // MARK: A Real Package

    /// A transcribed audiobook of two silent tracks in `world`, as Search
    /// Library reads it, with its library row.
    private func makeTranscribedBook(_ label: String) throws -> (searched: LibrarySearchBook, book: Book) {
        let world = try makeIntegrationWorld(label)
        let book = try TranscriptCleanupFixtures.transcribedBook(in: world).book
        return (LibrarySearchBook(book), book)
    }

    /// A search through the app's own runner gives a transcript's match its
    /// audio chapter and its time: "pier" is said 1.5 seconds into the
    /// first track, and "ferry" opens the second, 3 seconds in.
    func testASearchPlacesTheMatchesOfATranscribedAudiobook() throws {
        let (searched, book) = try makeTranscribedBook("Search Audio Places")
        let audioTitles = try BookContentAnalysisService.load(book: book).index.chapters.map(\.title)
        let folder = try makeSandboxDirectory("LibrarySearchAudioPlaces")
        let store = LibrarySearchTextStore(
            folder: folder.appendingPathComponent("Store", isDirectory: true), space: LibrarySearchTextSpace()
        )
        let runner = LibrarySearchModel.engineRunner(
            store: store, preparer: nil, audioPlaces: LibrarySearchAudioPlaceReader(), fileAccess: MaintenanceFileAccess.live
        )

        func firstMatch(of query: String) throws -> BookSearchResult {
            let found = OSAllocatedUnfairLock<[BookSearchResult]>(initialState: [])
            let outcome = runner(query, TextSearchOptions(), [searched], .library, { false }, { result, _ in
                found.withLock { $0.append(contentsOf: result?.matches ?? []) }
            })
            guard case .finished = outcome else {
                XCTFail("The search for \(query) did not finish: \(outcome)")
                throw CancellationError()
            }
            return try XCTUnwrap(found.withLock { $0 }.first, "No match for \(query)")
        }

        let pier = try firstMatch(of: "pier")
        XCTAssertEqual(pier.time ?? -1, 1.5, accuracy: 0.001)
        XCTAssertEqual(pier.locationTitle, audioTitles.first)
        let ferry = try firstMatch(of: "ferry")
        XCTAssertEqual(ferry.time ?? -1, 3, accuracy: 0.11)
        XCTAssertEqual(ferry.locationTitle, audioTitles.last)
        XCTAssertEqual(audioTitles.count, 2)

        // The package gains two separate notes at the very same time.
        // A cached search still has to find each in its own paragraph.
        guard case .found(var transcript) = TranscriptStore.read(from: book.tmbDirectory) else {
            return XCTFail("Missing original transcript")
        }
        transcript.source = .narration
        transcript.passages = [
            TranscriptFixtures.passage("Barometer.", at: 1_500),
            TranscriptFixtures.passage("Chronometer.", at: 1_500)
        ]
        let installed = try TranscriptStore.install(transcript, for: book)
        for term in ["Barometer", "Chronometer"] {
            let note = try firstMatch(of: term)
            let text = try XCTUnwrap(installed.text.chapterText(0))
            XCTAssertEqual(note.characterOffset, (text as NSString).range(of: term).location)
            XCTAssertEqual(note.time, 1.5)
        }
    }

    /// Even a perfectly current package cannot time offsets that came
    /// from another file before the new transcript was installed.
    func testAResultFromAnEarlierTranscriptKeepsItsOriginalLabel() throws {
        let (book, _) = try makeTranscribedBook("Search Replaced While Scanning")
        var earlier = try XCTUnwrap(ContentFileIdentity(of: book.contentURL))
        earlier.inode ^= 1
        let reader = LibrarySearchAudioPlaceReader()
        XCTAssertNil(reader.places(for: book, fileAccess: MaintenanceFileAccess.live).failure)
        XCTAssertEqual(reader.places(for: book, searched: earlier, fileAccess: MaintenanceFileAccess.live).failure, .textChanged)
    }

    /// A second track only in the cloud is taken on trust, and nothing but
    /// the index is read, even on the first search: the ordinary state of an
    /// audiobook in iCloud Drive, which must still say its times.
    func testACloudOnlyTrackIsTrustedAndNeverRead() throws {
        let (searched, book) = try makeTranscribedBook("Search Cloud Track")
        let index = try BookContentAnalysisService.load(book: book).index
        let tracks = TranscriptionPlan.audioFileLocations(of: book, index: index)
        let cloud = try XCTUnwrap(tracks.last?.url.path)
        let reads = OSAllocatedUnfairLock<[String]>(initialState: [])
        let access = MaintenanceFileAccess(isDataless: { $0.path == cloud }, refusesRead: { url in
            reads.withLock { $0.append(url.path) }
            return false
        })
        let reader = LibrarySearchAudioPlaceReader()
        XCTAssertNil(reader.places(for: searched, fileAccess: access).failure)
        XCTAssertEqual(reads.withLock { $0 }, [TextMouthPaths.contentIndexPath(in: book.tmbDirectory).path])
    }

    /// A track written again with its size and date, as a copy to another
    /// disk, a restore, or a download from the cloud leaves it (a new file
    /// with a new status-change time), keeps its times: the size and date
    /// are what opening the book trusts, and a rule that asked for more
    /// would give a moved library no time at all.
    func testATrackWrittenAgainWithItsSizeAndDateKeepsItsTimes() throws {
        let (searched, book) = try makeTranscribedBook("Search Restored Track")
        let index = try BookContentAnalysisService.load(book: book).index
        let url = try XCTUnwrap(TranscriptionPlan.audioFileLocations(of: book, index: index).last?.url)
        let reader = LibrarySearchAudioPlaceReader()
        let original = try XCTUnwrap(FileStamp(of: url))
        let bytes = try Data(contentsOf: url)
        try bytes.write(to: url, options: .atomic)
        try setModificationTime(of: url, nanoseconds: original.modificationTimeNanoseconds)
        XCTAssertNil(reader.places(for: searched, fileAccess: MaintenanceFileAccess.live).failure)
    }

    /// A track whose date alone moved gives no time, since a search reads
    /// no audio to settle it; opening the book settles it and records the
    /// new date, and the times are back.
    func testATrackWithANewDateGetsItsTimesBackOnceTheBookIsOpened() throws {
        let (searched, book) = try makeTranscribedBook("Search Redated Track")
        let index = try BookContentAnalysisService.load(book: book).index
        let url = try XCTUnwrap(TranscriptionPlan.audioFileLocations(of: book, index: index).last?.url)
        let original = try XCTUnwrap(FileStamp(of: url))
        try setModificationTime(of: url, nanoseconds: original.modificationTimeNanoseconds + 5_000_000_000)
        let reader = LibrarySearchAudioPlaceReader()
        XCTAssertEqual(reader.places(for: searched, fileAccess: MaintenanceFileAccess.live).failure, .audioChanged)

        // What opening the book does: the reader's load, and its save.
        let load = TranscriptTextLoader.load(for: book, audioIndex: index)
        XCTAssertNotNil(load.text)
        XCTAssertTrue(load.indexChanged)
        try book.saveBookInfoThrowing(contentIndex: load.index)
        XCTAssertNil(reader.places(for: searched, fileAccess: MaintenanceFileAccess.live).failure)
    }

    /// A content.md or a transcript.json written again with the same bytes
    /// and a new date (a sync, a restore) keeps the times: both are read
    /// for their digests, as the reader reads them.
    func testTextFilesWithNewDatesAndTheSameBytesKeepTheirTimes() throws {
        let (searched, book) = try makeTranscribedBook("Search Redated Texts")
        let reader = LibrarySearchAudioPlaceReader()
        for url in [searched.contentURL, TextMouthPaths.transcriptPath(in: book.tmbDirectory)] {
            let stamp = try XCTUnwrap(FileStamp(of: url))
            try setModificationTime(of: url, nanoseconds: stamp.modificationTimeNanoseconds + 5_000_000_000)
        }
        XCTAssertNil(reader.places(for: searched, fileAccess: MaintenanceFileAccess.live).failure)
    }

    /// A new transcript.json withholds the times until the book's text is
    /// made from it. An index made again later, with the layer it had,
    /// still gives them: its date alone says nothing against the layer.
    func testAReplacedTranscriptWithholdsTimesAndALaterIndexDoesNot() throws {
        let (searched, book) = try makeTranscribedBook("Search New Transcript")
        let reader = LibrarySearchAudioPlaceReader()
        var index = try BookContentAnalysisService.load(book: book).index
        index.generatedAt = Date().addingTimeInterval(60)
        try book.saveBookInfoThrowing(contentIndex: index)
        XCTAssertNil(reader.places(for: searched, fileAccess: MaintenanceFileAccess.live).failure)

        try Data("{}".utf8).write(to: TextMouthPaths.transcriptPath(in: book.tmbDirectory), options: .atomic)
        XCTAssertEqual(reader.places(for: searched, fileAccess: MaintenanceFileAccess.live).failure, .textChanged)
    }

    /// The reader of stored indexes trusts a package as it was installed,
    /// and withholds the times once the audio is not the audio transcribed.
    func testChangedAudioInAPackageWithholdsTheTimes() throws {
        let (searched, book) = try makeTranscribedBook("Search Audio Changed")
        let reader = LibrarySearchAudioPlaceReader()
        XCTAssertNil(reader.places(for: searched, fileAccess: MaintenanceFileAccess.live).failure)

        let index = try BookContentAnalysisService.load(book: book).index
        let track = try XCTUnwrap(TranscriptionPlan.audioFileLocations(of: book, index: index).first?.url)
        let handle = try FileHandle(forWritingTo: track)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data([0, 0, 0, 0]))
        try handle.close()

        XCTAssertEqual(reader.places(for: searched, fileAccess: MaintenanceFileAccess.live).failure, .audioChanged)
    }

    /// A content.md written again with other text withholds the times, and
    /// so does a package whose index is gone; the search result then reads
    /// as the engine made it.
    func testAChangedTextOrAMissingIndexWithholdsTheTimes() throws {
        let (searched, book) = try makeTranscribedBook("Search Audio Text Changed")
        let reader = LibrarySearchAudioPlaceReader()
        XCTAssertNil(reader.places(for: searched, fileAccess: MaintenanceFileAccess.live).failure)

        try Data("# 01\n\nA text no index describes, longer than the one before it was.\n".utf8)
            .write(to: searched.contentURL)
        XCTAssertEqual(reader.places(for: searched, fileAccess: MaintenanceFileAccess.live).failure, .textChanged)

        try FileManager.default.removeItem(at: TextMouthPaths.contentIndexPath(in: book.tmbDirectory))
        XCTAssertEqual(reader.places(for: searched, fileAccess: MaintenanceFileAccess.live).failure, .noIndex)
        let result = LibrarySearchBookResult(
            book: searched, order: 0, matchCount: 1, countReachedLimit: false, matches: [makeMatch(chapter: 0, offset: 0)]
        )
        let identity = try XCTUnwrap(ContentFileIdentity(of: searched.contentURL))
        XCTAssertEqual(reader.placing(result, searched: identity, fileAccess: MaintenanceFileAccess.live), result)
    }

    /// A text book, and an audiobook Search Library was given no audio
    /// for, are never looked up.
    func testABookWithoutAudioIsNotPlaced() {
        let text = LibrarySearchBook(
            id: UUID(), title: "Oak", author: "", contentURL: URL(fileURLWithPath: "/Users/reader/Oak.tmb/content.md"),
            packageURL: URL(fileURLWithPath: "/Users/reader/Oak.tmb"), isAudiobook: false
        )
        let reader = LibrarySearchAudioPlaceReader()
        XCTAssertEqual(reader.places(for: text, fileAccess: MaintenanceFileAccess.live).failure, .noIndex)
    }

    // MARK: The Row

    /// Under a match, the row shows its place and, for a timed match, the
    /// time as a clock shows it; nothing when neither is known.
    func testTheRowShowsThePlaceAndTheTime() {
        let oak = LibrarySearchBook(
            id: UUID(), title: "Oak", author: "", contentURL: URL(fileURLWithPath: "/Users/reader/Oak.tmb/content.md"),
            packageURL: nil, isAudiobook: true
        )
        var match = makeMatch(chapter: 2, offset: 0, location: "Chapter 3")
        XCTAssertEqual(LibrarySearchMatchRow(book: oak, match: match, ordinal: 0).placeLine, "Chapter 3")
        match.time = 3_825
        XCTAssertEqual(
            LibrarySearchMatchRow(book: oak, match: match, ordinal: 0).placeLine,
            SentenceWording.commaJoined(["Chapter 3", TimeFormatting.format(3_825)])
        )
        match.locationTitle = nil
        XCTAssertEqual(LibrarySearchMatchRow(book: oak, match: match, ordinal: 0).placeLine, TimeFormatting.format(3_825))
        match.time = nil
        XCTAssertNil(LibrarySearchMatchRow(book: oak, match: match, ordinal: 0).placeLine)
    }
}

extension Result {
    /// The failure, or nil for a success: what the tests above compare.
    fileprivate var failure: Failure? {
        if case .failure(let failure) = self { return failure }
        return nil
    }
}
