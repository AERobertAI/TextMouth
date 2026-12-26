import Combine
import XCTest
@testable import TextMouthBase
@testable import TextMouth
@testable import TextMouthSearch
@testable import TextMouthParsers

extension XCTestCase {
    /// Search in Book and Search Library both cancel a pending task as
    /// their screen closes. A separate delayed callback could still speak
    /// after that task ended, so listen past the phone's full typing pause.
    @MainActor
    func waitForCancelledPhoneSearch(
        _ task: Task<Void, Never>, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        XCTAssertTrue(task.isCancelled, "Leaving did not cancel the pending search", file: file, line: line)
        let ended = expectation(description: "The cancelled search ended")
        ended.assertForOverFulfill = false
        Task {
            await task.value
            ended.fulfill()
        }
        await fulfillment(of: [ended], timeout: 10)
        try await Task.sleep(for: .milliseconds(1_400))
    }
}

/// The phone's Search in Book, in the parts the Mac's test host can run: its
/// words, what each result's row says, and the model that runs its searches
/// over the Mac's own engine. The sheet itself is iOS's alone, and the
/// simulator's UI tests read it (`SearchUITests`).
@MainActor
final class PhoneBookSearchTests: XCTestCase {
    // MARK: - Words

    /// The title is the Mac's command, and the hints say what a control does.
    func testTheWords() {
        XCTAssertEqual(PhoneBookSearchVocabulary.title, "Search in Book")
        XCTAssertEqual(PhoneBookSearchVocabulary.buttonHint, "Opens a search of the book's text.")
        XCTAssertEqual(PhoneBookSearchVocabulary.rowHint, "Goes to this result.")
        XCTAssertEqual(PhoneBookSearchVocabulary.backToBook, "Back to Book")
        XCTAssertEqual(BookSearchWording.backToBookHint, "Close search and return to the book")
    }

    /// The words moved out of the Mac's view are the ones the view had.
    func testTheSharedWordsAreTheMacsOwn() {
        XCTAssertEqual(BookSearchWording.fieldLabel, "Search text")
        XCTAssertEqual(BookSearchWording.fieldHint, "Type to search within the book")
        XCTAssertEqual(BookSearchWording.regexLabel, "Use regular expression")
        XCTAssertEqual(BookSearchWording.regexHint, "When enabled, search text is treated as a regular expression")
        XCTAssertEqual(BookSearchWording.resultsLabel, "Search results")
    }

    /// Typing must pause for a second, as the Library's search waits, before
    /// a count is said: not the Mac's quarter second.
    func testTypingPausesForASecond() {
        XCTAssertEqual(PhoneBookSearchVocabulary.typingPause, .seconds(1))
        XCTAssertNotEqual(PhoneBookSearchVocabulary.typingPause, BookSearchModel.debounceInterval)
    }

    // MARK: - Rows

    /// A text book's result reads its context, its heading, and its place as
    /// a percent of the book, in the Mac's words, and shows the percent.
    func testATextResultsRowReadsItsPlaceAsAPercent() {
        let source = Self.source(totalCharacters: 1_000)
        let result = Self.result(globalOffset: 250, location: "The Crossing")

        let row = source.row(for: result)

        XCTAssertEqual(row.id, result.id)
        XCTAssertEqual(row.context, "...the ferry left late...")
        XCTAssertEqual(row.location, "The Crossing")
        XCTAssertEqual(row.position, "25.0%")
        XCTAssertEqual(row.label, "...the ferry left late..., The Crossing, at 25.0 percent of book")
    }

    /// A display change only redraws the result. The next query keeps
    /// that choice, and the next opening starts afresh.
    func testDisplayLastsOneSheetAndDoesNotRestartTheSearch() {
        let source = Self.source(totalCharacters: 1_000, totalWords: 800, wordsPerMinute: 200)
        let model = source.makeModel { _ in }
        XCTAssertEqual(model.displayMode, .percentage)
        XCTAssertEqual(BookSearchWording.displayTitle, "Display")
        XCTAssertEqual(BookSearchView.DisplayMode.choices(isTimed: false, pages: .none).map(\.title), ["Percentage", "Time"])
        XCTAssertTrue(BookSearchView.DisplayMode.choices(isTimed: true, pages: .none).isEmpty)

        model.query = "ferry"
        defer { model.cancelSearch() }
        let generation = model.generation
        model.displayMode = .time
        XCTAssertEqual(model.generation, generation)
        model.query = "late"
        let row = source.row(for: Self.result(globalOffset: 250, location: "Pier"), displayMode: model.displayMode)
        XCTAssertEqual(row.position, TimeFormatting.format(60))
        XCTAssertEqual(row.label, "...the ferry left late..., Pier, at \(TimeFormatting.spoken(60)) into book")
        XCTAssertEqual(source.makeModel { _ in }.displayMode, .percentage)
    }

    /// Search uses chapter-local offsets, including the boundary itself.
    /// A single page adds no choice and a transcript wins over page data.
    func testPageChoiceUsesTheBooksLabelsAndActualMatchOffset() {
        typealias Mode = BookSearchView.DisplayMode
        var source = Self.source(totalCharacters: 1_000)
        let first = PageBreak(label: "iv", chapterIndex: 1, characterOffset: 4)
        source.pages = BookPages(breaks: [first])
        XCTAssertEqual(Mode.choices(isTimed: false, pages: source.pages), [.percentage, .time])
        source.pages = BookPages(breaks: [first, PageBreak(label: "7", chapterIndex: 1, characterOffset: 5)])
        XCTAssertEqual(Mode.choices(isTimed: false, pages: source.pages).map(\.title), ["Percentage", "Time", "Page"])
        XCTAssertTrue(Mode.choices(isTimed: true, pages: source.pages).isEmpty)
        let match = Self.result(globalOffset: 500, location: "Preface")
        let row = source.row(for: match, displayMode: .page)
        XCTAssertEqual(row.position, "Page iv of 7")
        XCTAssertEqual(row.label, "...the ferry left late..., Preface, Page iv of 7")

        let front = BookSearchResult(chapterIndex: 0, characterOffset: 20, matchedText: "ferry", contextSnippet: "ferry", globalOffset: 20)
        XCTAssertEqual(source.row(for: front, displayMode: .page).label, "ferry, Before page iv")
        let timed = Self.result(globalOffset: 500, location: nil, time: 75)
        XCTAssertEqual(source.row(for: timed, displayMode: .page).label, timed.timedLabel)
    }

    /// A result with no heading to name reads without a location.
    func testAResultWithNoHeadingReadsWithoutOne() {
        let row = Self.source(totalCharacters: 1_000).row(for: Self.result(globalOffset: 500, location: nil))

        XCTAssertNil(row.location)
        XCTAssertEqual(row.label, "...the ferry left late..., at 50.0 percent of book")
    }

    /// The marked cache reads just like the unmarked text, including the
    /// UTF-16 offset after an emoji. Search names the second sentence's
    /// time, not the paragraph's, on both platforms.
    func testMarkedTranscriptSearchKeepsSentenceTimesAndWords() throws {
        let transcript = TranscriptFixtures.transcript([(path: "track.wav", duration: 8_000, sentences: [
            TranscriptFixtures.sentence("Ticket 🎫.", from: 321, to: 1_500),
            TranscriptFixtures.sentence("Check here.", from: 2_375, to: 3_500),
        ])])
        let audio = [Chapter(title: "Entry", text: String(repeating: " ", count: 80))]
        let parts = TranscriptTextBuilder.chapters(
            of: transcript, over: BookContentIndex.build(fromChapters: audio, format: .audio), bookFileName: "track.wav"
        )
        let built = try XCTUnwrap(TranscriptTextBuilder.text(of: parts, bookTitle: "Hall", bookAuthor: ""))
        XCTAssertTrue(built.markdown.contains("<!-- time: 321ms -->"))
        XCTAssertEqual(built.chapters.map(\.text), ["Entry\n\nTicket 🎫. Check here."])
        let stamp = TranscriptFixtures.fingerprint()
        let layer = TranscriptTextBuilder.index(of: built, from: transcript, fingerprint: TextCacheFingerprint(source: stamp, cache: stamp))
        let text = TranscriptText(chapters: built.chapters, index: layer)
        let corpus = BookSearchCorpus(
            chapterTexts: text.chapters.map(\.text), chapterTitles: ["Entry"], headings: [], bookTitle: "Hall",
            timing: BookSearchTiming.forTranscript(text, audioChapters: audio)
        )
        guard case .matches(let matches, _) = try BookSearchEngine.search(query: "Check", useRegex: false, in: corpus) else {
            return XCTFail("No search results")
        }
        let result = try XCTUnwrap(matches.first)
        XCTAssertEqual(result.characterOffset, "Entry\n\nTicket 🎫. ".utf16.count)
        XCTAssertEqual(result.time, 2.375)
        let source = PhoneBookSearchSource(corpus: corpus, totalCharacterCount: layer.totalCharacterCount,
                                           totalWordCount: layer.totalWordCount, wordsPerMinute: 200)
        XCTAssertTrue(source.row(for: result).label.hasSuffix(TimeFormatting.spoken(2.375)))
    }

    /// A transcript's result reads the exact time it is heard, and shows it.
    func testATranscriptResultsRowReadsItsTime() {
        let result = Self.result(globalOffset: 250, location: "Chapter 2", time: 75)

        let row = Self.source(totalCharacters: 1_000).row(for: result)

        XCTAssertEqual(row.label, "...the ferry left late..., Chapter 2, at \(TimeFormatting.spoken(75))")
        XCTAssertEqual(row.position, TimeFormatting.format(75))
    }

    /// The row says what the Mac's own row says for the same result, at the
    /// Mac's default display: the phone doesn't word it a second time.
    func testARowSaysWhatTheMacsRowSays() {
        let source = Self.source(totalCharacters: 4_321, totalWords: 800, wordsPerMinute: 200)
        for offset in [0, 1, 999, 4_000] {
            let result = Self.result(globalOffset: offset, location: "Harbor")
            let mac = SearchResultRow(
                result: result, displayMode: .percentage,
                totalCharacterCount: 4_321, totalWordCount: 800, currentWPM: 200
            )
            XCTAssertEqual(source.row(for: result).label, mac.accessibilityDescription, "offset \(offset)")
            XCTAssertEqual(source.row(for: result).position, mac.positionText, "offset \(offset)")
        }
    }

    /// A shortened list must lose the old destinations, and an exact time
    /// belongs to a timed entry as well as its row.
    func testSearchRotorUsesOnlyListedMatchesAndIncludesTranscriptTimes() {
        let matches = [Self.result(globalOffset: 10, location: "Pier")]
        let rotor = ListRotor.searchResults(matches)
        XCTAssertEqual(rotor.name, "Search Results")
        XCTAssertEqual(rotor.entries().map(\.id), matches.map(\.id))
        XCTAssertEqual(rotor.entries().map(\.label), ["...the ferry left late..., Pier"])
        XCTAssertTrue(ListRotor.searchResults([]).entries().isEmpty)
        let timed = Self.result(globalOffset: 10, location: nil, time: 75)
        XCTAssertEqual(ListRotor.searchResults([timed]).entries().first?.label, "...the ferry left late..., at \(TimeFormatting.spoken(75))")
    }

    /// A book of no length, or no source at all, reads 0 percent and never
    /// divides by nothing.
    func testAnEmptySourceReadsZeroPercent() {
        let row = PhoneBookSearchSource.empty.row(for: Self.result(globalOffset: 10, location: nil))

        XCTAssertEqual(row.position, "0.0%")
        XCTAssertFalse(PhoneBookSearchSource.empty.isTranscript)
    }

    // MARK: - The Model

    /// The pause in typing that the tests of what a search finds give their
    /// models, in place of the phone's second.
    private static let shortPause: Duration = .milliseconds(10)

    /// The model searches the book's chapters in reading order, lists what it
    /// found with the Mac's counts, and says the status once, when the search
    /// has run: after the typing pause, not at each letter.
    func testTheModelSearchesTheBookAndSaysTheCountOnce() async throws {
        var said: [String] = []
        let model = Self.source(chapters: ["The ferry left late.", "Nobody minded the ferry."])
            .makeModel(typingPause: Self.shortPause) { said.append($0) }

        // Typed a letter at a time, faster than the pause.
        for typed in ["f", "fe", "fer", "ferry"] {
            model.query = typed
        }
        XCTAssertEqual(model.status, .searching)
        await model.searchTask?.value

        XCTAssertEqual(model.status, .found(count: 2))
        XCTAssertEqual(model.results.map(\.chapterIndex), [0, 1])
        XCTAssertEqual(said, ["2 matches"], "One count, for the final text")
    }

    /// Watch every result, count and change away from searching. A single
    /// look at 600 ms misses a count at 700 ms and can itself run late.
    func testNothingIsSaidUntilTypingHasPausedForASecond() async throws {
        var said: [(words: String, time: ContinuousClock.Instant)] = []
        let model = Self.source(chapters: ["The ferry left late."]).makeModel { said.append(($0, .now)) }
        // A slow search could hide a shorter configured interval.
        XCTAssertEqual(Mirror(reflecting: model).descendant("debounceInterval") as? Duration, .seconds(1))

        let earliest = ContinuousClock.now.advanced(by: .seconds(1))
        model.query = "ferry"
        XCTAssertEqual(model.status, .searching, "The search ran before typing had paused for a second")
        XCTAssertEqual(model.results, [])
        let status = model.$status.sink { value in
            if value != .searching { XCTAssertGreaterThanOrEqual(ContinuousClock.now, earliest, "The search ended early") }
        }
        let results = model.$results.sink { rows in
            if !rows.isEmpty { XCTAssertGreaterThanOrEqual(ContinuousClock.now, earliest, "Results appeared early") }
        }
        defer {
            status.cancel()
            results.cancel()
        }
        await model.searchTask?.value
        XCTAssertEqual(model.status, .found(count: 1))
        XCTAssertEqual(said.map(\.words), ["1 match"])
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(said.first?.time), earliest, "The count was said early")
    }

    /// A word not in the book says "No matches", with no results, and a
    /// pattern that isn't a regular expression says why, with none.
    func testTheModelSaysNoMatchesAndInvalidPatterns() async throws {
        var said: [String] = []
        let model = Self.source(chapters: ["The ferry left late."]).makeModel(typingPause: Self.shortPause) { said.append($0) }

        model.query = "harbor"
        await model.searchTask?.value
        XCTAssertEqual(model.results, [])
        XCTAssertEqual(said, ["No matches"])

        model.useRegex = true
        model.query = "(unclosed"
        await model.searchTask?.value
        XCTAssertEqual(model.results, [])
        XCTAssertTrue(model.status.isError, "An invalid pattern isn't an error: \(model.status)")
        XCTAssertEqual(said.count, 2)
    }

    /// Match Case (DR01) is off as the sheet opens, so capital and small
    /// letters match each other; turned on, the search runs again and keeps
    /// only the matches written as the text is, and says the new count once;
    /// turned off, the first count comes back.
    func testMatchCaseSearchesAgainForTheTextsOwnLetters() async throws {
        var said: [String] = []
        let model = Self.source(chapters: ["Ferry lights. The ferry left late.", "FERRY, said the sign."])
            .makeModel(typingPause: Self.shortPause) { said.append($0) }
        XCTAssertFalse(model.matchCase, "Match Case is on before anyone turned it on")

        model.query = "ferry"
        await model.searchTask?.value
        XCTAssertEqual(model.status, .found(count: 3))

        model.matchCase = true
        XCTAssertEqual(model.status, .searching, "Turning Match Case on did not search again")
        await model.searchTask?.value
        XCTAssertEqual(model.status, .found(count: 1))
        XCTAssertEqual(model.results.map(\.matchedText), ["ferry"])

        model.matchCase = false
        await model.searchTask?.value
        XCTAssertEqual(model.status, .found(count: 3))
        XCTAssertEqual(said, ["3 matches", "1 match", "3 matches"], "One count for each search")
    }

    /// The Match Case switch reads the Mac's checkbox's words: its name, and
    /// a hint that names no gesture.
    func testTheMatchCaseSwitchReadsTheMacsWords() {
        XCTAssertEqual(BookSearchWording.matchCaseLabel, "Match Case")
        XCTAssertEqual(BookSearchWording.matchCaseHint, "When checked, matches must use the same upper and lower case")
    }

    /// Closing the sheet stops a search still waiting, so nothing is said for
    /// a sheet that is gone.
    func testCancellingSaysNothing() async throws {
        var said: [String] = []
        let model = Self.source(chapters: ["The ferry left late."]).makeModel { said.append($0) }

        model.query = "ferry"
        let pending = try XCTUnwrap(model.searchTask)
        model.cancelSearch()
        XCTAssertNil(model.searchTask, "Leaving left the search under way")
        try await waitForCancelledPhoneSearch(pending)

        XCTAssertEqual(said, [])
        XCTAssertEqual(model.results, [])
    }

    // MARK: - Support

    /// A result in a book of `totalCharacters`, at `globalOffset`, whose
    /// context reads "...the ferry left late...".
    private static func result(globalOffset: Int, location: String?, time: TimeInterval? = nil) -> BookSearchResult {
        var result = BookSearchResult(
            chapterIndex: 1,
            characterOffset: 4,
            matchedText: "ferry",
            contextSnippet: "...the ferry left late...",
            globalOffset: globalOffset
        )
        result.locationTitle = location
        result.time = time
        return result
    }

    /// A source of a text book `totalCharacters` long.
    private static func source(totalCharacters: Int, totalWords: Int = 100, wordsPerMinute: Double = 200) -> PhoneBookSearchSource {
        PhoneBookSearchSource(
            corpus: BookSearchCorpus(chapterTexts: [], chapterTitles: [], headings: [], bookTitle: "Weather Notes"),
            totalCharacterCount: totalCharacters,
            totalWordCount: totalWords,
            wordsPerMinute: wordsPerMinute
        )
    }

    /// A source whose book holds `chapters`, untitled and without headings.
    private static func source(chapters: [String]) -> PhoneBookSearchSource {
        PhoneBookSearchSource(
            corpus: BookSearchCorpus(
                chapterTexts: chapters,
                chapterTitles: chapters.map { _ in "" },
                headings: [],
                bookTitle: "Weather Notes"
            ),
            totalCharacterCount: chapters.reduce(0) { $0 + $1.utf16Length },
            totalWordCount: 10,
            wordsPerMinute: 200
        )
    }
}
