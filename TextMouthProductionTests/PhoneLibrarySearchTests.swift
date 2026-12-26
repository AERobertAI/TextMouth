import Combine
import os
import XCTest
@testable import TextMouth
@testable import TextMouthSearch
@testable import TextMouthParsers

/// The iPhone's Search Library (DR01), as far as it is plain: its words, the
/// model the phone makes over the Mac's engine (its states, Match Case, what
/// it says and when), leaving the screen, where focus goes, and a result
/// opening its book at the match. The searches read books this class writes
/// in a sandbox folder, through the Mac's engine and a store of the test's
/// own; nothing is played or shown.
///
/// Shared with the iPhone's unit bundle, so GitHub's simulator runs the same
/// searches the phone's screen runs.
@MainActor
final class PhoneLibrarySearchTests: XCTestCase {

    // MARK: - Fixtures

    /// The books every search here reads. "ferry" is in the first two, in
    /// small letters and with a capital; the third holds no match.
    private static let books: [(title: String, author: String, markdown: String)] = [
        ("Harbor Days", "Odalys Prewitt", """
        <!-- chapter: Morning -->
        The ferry left late. Nobody on the quay minded.

        <!-- chapter: Evening -->
        At dusk the Ferry came back, and the ferry bell rang twice.
        """),
        ("River Notes", "", "A ferry crossed at the bend."),
        ("Dry Land", "Tobiah Rask", "Nothing here crosses any water."),
    ]

    /// What the model was heard to say, in order.
    @MainActor
    private final class Said {
        var words: [String] = []
        /// When a listener would first hear the count.
        var firstAnnouncement: ContinuousClock.Instant?
    }

    /// What an opener was asked to do, in order.
    @MainActor
    private final class Asked {
        /// When the search first asked for books, before any file reads.
        var firstRead: ContinuousClock.Instant?
        /// The books it was asked to open.
        var opened: [UUID] = []
        /// How many times it was asked to show the reader.
        var shownReader = 0
        /// Whether the session opens the next book, or refuses it.
        var opens = true
    }

    /// A library of `Self.books` in a sandbox folder, the store its search
    /// texts are kept in, and the model the iPhone makes over them.
    private struct World {
        let books: [LibrarySearchBook]
        let model: LibrarySearchModel
        let said: Said
        let asked: Asked
        let requests: LibrarySearchJumpRequests
    }

    /// Writes the books as packages and makes the phone's model over the
    /// real engine, with the test's own store, requests, and listeners. Its
    /// searches wait a moment for typing to pause; with `typingPause` nil,
    /// the phone's second, as the app's do.
    private func makeWorld(typingPause: Duration? = .milliseconds(10)) throws -> World {
        let folder = try makeSandboxDirectory("PhoneLibrarySearch")
        var books: [LibrarySearchBook] = []
        for (index, book) in Self.books.enumerated() {
            let package = folder.appendingPathComponent("Library/Book \(index).tmb", isDirectory: true)
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            let content = package.appendingPathComponent("content.md")
            try Data(book.markdown.utf8).write(to: content)
            books.append(LibrarySearchBook(
                id: UUID(), title: book.title, author: book.author, contentURL: content, packageURL: package, isAudiobook: false
            ))
        }
        let store = LibrarySearchTextStore(folder: folder.appendingPathComponent("Store", isDirectory: true))
        let said = Said()
        let asked = Asked()
        let requests = LibrarySearchJumpRequests()
        let opener = PhoneLibrarySearchOpener(
            requests: requests,
            openBook: { bookID in
                asked.opened.append(bookID)
                return asked.opens
            },
            showReader: { asked.shownReader += 1 }
        )
        let listed = books
        let source = LibrarySearchSource(shownPlace: { nil }, books: { _ in
            if asked.firstRead == nil { asked.firstRead = .now }
            return listed
        })
        // The files are the test's own, so they are read plainly, and no
        // background preparation is there to pause.
        let runner: LibrarySearchModel.Runner = { query, options, given, limits, isCancelled, report in
            LibrarySearchEngine.search(
                query: query, options: options, in: given, store: store,
                fileAccess: MaintenanceFileAccess.live, limits: limits,
                isCancelled: isCancelled, report: report
            )
        }
        let sweep = LibrarySearchModel.storeSweep(store: store)
        let announce: @MainActor (String) -> Void = { words in
            if said.firstAnnouncement == nil { said.firstAnnouncement = .now }
            said.words.append(words)
        }
        let model: LibrarySearchModel
        if let typingPause {
            model = PhoneLibrarySearch.makeModel(
                source: source, opener: opener, runner: runner, sweep: sweep, typingPause: typingPause, announce: announce
            )
        } else {
            // An explicit nil would mask a change to the default argument.
            model = PhoneLibrarySearch.makeModel(
                source: source, opener: opener, runner: runner, sweep: sweep, announce: announce
            )
        }
        return World(books: listed, model: model, said: said, asked: asked, requests: requests)
    }

    /// Types `query` and waits for its search to end.
    private func search(_ world: World, for query: String) async {
        world.model.query = query
        await world.model.searchTask?.value
    }

    /// The reader's text of the `index`th book, as a reader that opened it
    /// would search it: the same parse of the same content.md.
    private func readerCorpus(ofBook index: Int) throws -> BookSearchCorpus {
        let book = try XCTUnwrap(Self.books.dropFirst(index).first, "the fixture has no book \(index)")
        let content = MarkdownCacheService.parseMultiChapterMarkdown(book.markdown, bookTitle: book.title, bookAuthor: book.author)
        return BookSearchCorpus(
            chapterTexts: content.chapters.map(\.text),
            chapterTitles: content.chapters.map(\.title),
            headings: content.allHeadings,
            bookTitle: book.title
        )
    }

    // MARK: - Search In

    /// The Search in sheet offers the Mac's choices under the Mac's titles:
    /// the whole library, then the folder or view the Library shows.
    func testTheSearchInSheetOffersTheWholeLibraryAndThePlaceShown() {
        let trees = LibrarySearchPlace(kind: .folder(path: "Shelf/Trees"), name: "Trees")
        let choices = PhoneLibrarySearchChoices.scopes(showing: trees)
        XCTAssertEqual(choices.map(\.id), [.wholeLibrary, .shownPlace])
        XCTAssertEqual(choices.map(\.label), ["Whole library", "Folder Trees and its subfolders"])
        XCTAssertEqual(
            PhoneLibrarySearchChoices.scopes(showing: nil).map(\.label),
            [LibrarySearchWording.wholeLibrary, LibrarySearchWording.shownPlaceChoice]
        )
        XCTAssertTrue(choices.allSatisfy(\.isEnabled))
    }

    // MARK: - The Words

    /// The button and the screen are named by the Mac's window; the button's
    /// hint is the phone's own, a sentence that names no gesture.
    func testTheWords() {
        XCTAssertEqual(PhoneLibrarySearchVocabulary.title, "Search Library")
        XCTAssertEqual(PhoneLibrarySearchVocabulary.title, LibrarySearchWording.windowTitle)
        XCTAssertEqual(PhoneLibrarySearchVocabulary.buttonHint, "Opens a search of the text of every book in the library.")
    }

    /// Every control of the screen reads the Mac's words: the field, the two
    /// switches, the progress, Stop, a result's hint, and Show All's.
    func testTheScreensControlsReadTheMacsWords() {
        XCTAssertEqual(LibrarySearchWording.fieldLabel, "Search the library")
        XCTAssertEqual(LibrarySearchWording.fieldHint, "Type to search the text of every book in the library")
        XCTAssertEqual(LibrarySearchWording.fieldPrompt, "Text to find in every book")
        XCTAssertEqual(BookSearchWording.matchCaseLabel, "Match Case")
        XCTAssertEqual(LibrarySearchWording.regexLabel, "Regular Expression")
        XCTAssertEqual(LibrarySearchWording.progressLabel, "Search progress")
        XCTAssertEqual(LibrarySearchWording.stopButton, "Stop")
        XCTAssertEqual(LibrarySearchWording.stopHint, "Stops the search, keeping the matches found so far")
        XCTAssertEqual(LibrarySearchWording.matchHint, "Opens the book at this match")
        XCTAssertEqual(LibrarySearchWording.showAllHint, "Lists up to 500 of this book's matches here")
    }

    /// Typing pauses for a second before a search, as in the phone's Search
    /// in Book, where the Mac waits a third of a second.
    func testTypingPausesForASecond() {
        XCTAssertEqual(PhoneLibrarySearchVocabulary.typingPause, .seconds(1))
        XCTAssertEqual(PhoneLibrarySearchVocabulary.typingPause, PhoneBookSearchVocabulary.typingPause)
        XCTAssertGreaterThan(PhoneLibrarySearchVocabulary.typingPause, LibrarySearchModel.debounceInterval)
    }

    // MARK: - The Model's States

    /// Before anything is typed the status asks for text; typing says
    /// "Searching…" at once and nothing aloud; the search that ends lists
    /// each book with matches in the library's order, under the Mac's
    /// heading, each row reading the Mac's label, and says its count once.
    func testASearchListsTheMacsResultsAndSaysTheCountOnce() async throws {
        let world = try makeWorld()
        let model = world.model
        XCTAssertEqual(model.status, .idle)
        XCTAssertEqual(model.status.text, "Type text to find in every book of the library.")

        // Typed a letter at a time, faster than the pause.
        for typed in ["f", "fe", "fer", "ferry"] {
            model.query = typed
        }
        XCTAssertTrue(model.status.isSearching)
        XCTAssertEqual(model.status.text, "Searching…")
        XCTAssertEqual(world.said.words, [], "Something was said before the search ran")
        await model.searchTask?.value

        XCTAssertEqual(model.status, .finished("4 matches in 2 books"))
        XCTAssertEqual(world.said.words, ["4 matches in 2 books"], "One count, for the final text")
        let sections = model.sections
        XCTAssertEqual(sections.map(\.group.heading), ["Harbor Days, by Odalys Prewitt: 3 matches", "River Notes: 1 match"])
        XCTAssertEqual(sections.map(\.rows.count), [3, 1])
        XCTAssertEqual(sections.map(\.more), [.nothing, .nothing])
        let first = try XCTUnwrap(sections.first?.rows.first)
        // Each row reads the match in its context, where it is, then its book.
        for (row, title) in [(sections.first?.rows.first, "Harbor Days"), (sections.last?.rows.first, "River Notes")] {
            let row = try XCTUnwrap(row)
            XCTAssertTrue(row.match.contextSnippet.localizedCaseInsensitiveContains("ferry"), row.match.contextSnippet)
            XCTAssertEqual(row.spokenLabel, LibrarySearchWording.matchLabel(
                context: row.match.contextSnippet, location: row.match.locationTitle, bookTitle: title
            ))
            XCTAssertTrue(row.spokenLabel.hasPrefix(row.match.contextSnippet), "The context does not come first: \(row.spokenLabel)")
            XCTAssertTrue(row.spokenLabel.hasSuffix("in \(title)"), "The book does not come last: \(row.spokenLabel)")
        }
        XCTAssertEqual(first.match.locationTitle, "Morning")
    }

    /// Check the whole second at the time of each event. A sample after
    /// 600 ms can miss an early search or wake after a timely one.
    func testNothingIsSaidUntilTypingHasPausedForASecond() async throws {
        let world = try makeWorld(typingPause: nil)
        // A busy machine can disguise a shorter configured interval.
        XCTAssertEqual(Mirror(reflecting: world.model).descendant("debounceInterval") as? Duration, .seconds(1))
        let earliest = ContinuousClock.now.advanced(by: .seconds(1))
        world.model.query = "ferry"
        XCTAssertTrue(world.model.status.isSearching)
        XCTAssertEqual(world.model.groups.count, 0)
        let status = world.model.$status.sink { value in
            if !value.isSearching { XCTAssertGreaterThanOrEqual(ContinuousClock.now, earliest, "The search ended early") }
        }
        let groups = world.model.$groups.sink { rows in
            if !rows.isEmpty { XCTAssertGreaterThanOrEqual(ContinuousClock.now, earliest, "Results appeared early") }
        }
        defer {
            status.cancel()
            groups.cancel()
        }
        await world.model.searchTask?.value
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(world.asked.firstRead), earliest, "Books were read too early")
        XCTAssertEqual(world.said.words, ["4 matches in 2 books"])
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(world.said.firstAnnouncement), earliest, "The count was said early")
    }

    /// A word no book holds says "No matches" and lists nothing; a pattern
    /// that is no regular expression says why, as an error, and lists
    /// nothing; emptying the field goes back to the first words, silently.
    func testNoMatchesAnInvalidPatternAndAnEmptyField() async throws {
        let world = try makeWorld()
        await search(world, for: "glacier")
        XCTAssertEqual(world.model.status, .finished("No matches"))
        XCTAssertEqual(world.model.sections.count, 0)
        XCTAssertEqual(world.said.words, ["No matches"])

        world.model.useRegex = true
        await search(world, for: "(unclosed")
        XCTAssertTrue(world.model.status.isError, "An invalid pattern isn't an error: \(world.model.status)")
        XCTAssertTrue(world.model.status.text.hasPrefix("Invalid regular expression:"), world.model.status.text)
        XCTAssertEqual(world.model.sections.count, 0)
        XCTAssertEqual(world.said.words.count, 2)

        world.model.query = ""
        XCTAssertEqual(world.model.status, .idle)
        XCTAssertNil(world.model.searchTask)
        XCTAssertEqual(world.said.words.count, 2, "Emptying the field said something")
    }

    // MARK: - Match Case and Regular Expression

    /// Match Case is off as the screen opens. Turned on, the search runs
    /// again and keeps the matches written as typed; a regular expression
    /// searches again too; each says its own count once.
    func testMatchCaseAndRegularExpressionSearchAgain() async throws {
        let world = try makeWorld()
        let model = world.model
        XCTAssertFalse(model.matchCase)
        XCTAssertFalse(model.useRegex)
        await search(world, for: "Ferry")
        XCTAssertEqual(model.status, .finished("4 matches in 2 books"))

        model.matchCase = true
        XCTAssertTrue(model.status.isSearching, "Turning Match Case on did not search again")
        await model.searchTask?.value
        XCTAssertEqual(model.status, .finished("1 match in 1 book"))
        XCTAssertEqual(model.sections.first?.rows.map(\.match.matchedText), ["Ferry"])
        XCTAssertEqual(model.foundOptions, TextSearchOptions(matchCase: true, isRegularExpression: false))

        model.matchCase = false
        model.useRegex = true
        await search(world, for: "ferr[iy]\\b")
        XCTAssertEqual(model.status, .finished("4 matches in 2 books"))
        XCTAssertEqual(model.foundOptions, TextSearchOptions(matchCase: false, isRegularExpression: true))
        XCTAssertEqual(world.said.words, ["4 matches in 2 books", "1 match in 1 book", "4 matches in 2 books"])
    }

    // MARK: - Leaving

    /// Leaving the screen while a search waits or runs stops it: nothing is
    /// searched, listed, or said while the screen is away. Showing it again
    /// runs the search, which says its count once. Leaving with no search
    /// under way keeps the results and says nothing on the return.
    func testLeavingStopsASearchAndReturningRunsItAgain() async throws {
        let world = try makeWorld()
        let model = world.model
        model.screenOpened()
        model.query = "ferry"
        let waiting = try XCTUnwrap(model.searchTask)

        model.screenClosed()
        XCTAssertNil(model.searchTask, "Leaving left the search under way")
        XCTAssertTrue(model.searchWasCutOff)
        // Merely clearing the reference and discarding stale results would
        // hide a search left running. Wait for the cancelled task to return.
        XCTAssertTrue(waiting.isCancelled, "Leaving did not cancel the pending search")
        let ended = expectation(description: "The cancelled search ended")
        ended.assertForOverFulfill = false
        Task {
            await waiting.value
            ended.fulfill()
        }
        await fulfillment(of: [ended], timeout: 10)
        XCTAssertNil(world.asked.firstRead, "The search read books for a screen that had gone")
        XCTAssertEqual(model.groups.count, 0, "A search listed results for a screen that had gone")
        XCTAssertEqual(world.said.words, [], "A search spoke for a screen that had gone")
        XCTAssertEqual(model.query, "ferry", "Leaving lost what was typed")

        model.screenOpened()
        XCTAssertFalse(model.searchWasCutOff)
        await model.searchTask?.value
        XCTAssertEqual(model.status, .finished("4 matches in 2 books"))
        XCTAssertEqual(world.said.words, ["4 matches in 2 books"])

        // A finished search: leaving and returning changes nothing.
        model.screenClosed()
        XCTAssertFalse(model.searchWasCutOff)
        model.screenOpened()
        XCTAssertNil(model.searchTask, "Returning searched again with nothing cut off")
        XCTAssertEqual(model.sections.map(\.rows.count), [3, 1])
        XCTAssertEqual(world.said.words, ["4 matches in 2 books"])
    }

    // MARK: - Opening a Result

    /// A result asks its book's reader for the match, opens the book, and
    /// shows the reader; and the request leads the reader to the very match:
    /// the place it names in the reader's own text still holds the words
    /// that matched, so the reader moves there without looking again.
    func testAResultOpensItsBookAtTheMatch() async throws {
        let world = try makeWorld()
        await search(world, for: "ferry")
        // The second book's only match, and the first book's last, in a later chapter.
        let rows = world.model.sections.flatMap(\.rows)
        let book = try XCTUnwrap(world.books.first)
        let last = try XCTUnwrap(rows.first { $0.book.id == book.id && $0.ordinal == 2 }, "no third match in the first book")
        XCTAssertEqual(last.match.chapterIndex, 1, "the fixture's last match is not in the second chapter")

        world.model.open(last)

        XCTAssertEqual(world.asked.opened, [book.id])
        XCTAssertEqual(world.asked.shownReader, 1)
        let request = try XCTUnwrap(world.requests.consume(for: book.id), "no request waits for the book's reader")
        XCTAssertEqual(request.query, "ferry")
        XCTAssertEqual(request.options, TextSearchOptions())
        XCTAssertEqual(request.chapterIndex, last.match.chapterIndex)
        XCTAssertEqual(request.characterOffset, last.match.characterOffset)
        XCTAssertEqual(request.matchedText, "ferry")

        let corpus = try readerCorpus(ofBook: 0)
        let place = try XCTUnwrap(
            LibrarySearchJumpPlace.atPlace(for: request, in: corpus),
            "the reader's text does not hold the match at the place the result names"
        )
        XCTAssertEqual(place.chapterIndex, 1)
        XCTAssertEqual(place.characterOffset, last.match.characterOffset)
        XCTAssertEqual(place.locationTitle, "Evening")
        XCTAssertEqual(place.locationTitle, last.match.locationTitle, "the reader names the place as the result did")
        XCTAssertFalse(place.isFoundAgain)
        XCTAssertEqual(LibrarySearchWording.movedToMatch(location: "Evening"), "Moved to the match, Evening.")
    }

    /// A result opens with the query and options that found it, whatever the
    /// field and the switches hold by then.
    func testAResultOpensWithTheSearchThatFoundIt() async throws {
        let world = try makeWorld()
        world.model.matchCase = true
        await search(world, for: "Ferry")
        let row = try XCTUnwrap(world.model.sections.first?.rows.first)

        // Typed on, and not yet searched: the rows are still the old search's.
        world.model.query = "Ferry b"
        world.model.open(row)
        world.model.cancelSearch()

        let request = try XCTUnwrap(world.requests.consume(for: row.book.id))
        XCTAssertEqual(request.query, "Ferry")
        XCTAssertEqual(request.options, TextSearchOptions(matchCase: true, isRegularExpression: false))
    }

    /// A book the session refuses leaves no request waiting and shows no
    /// reader, so opening the book another way later never jumps to an old
    /// match.
    func testARefusedBookLeavesNoRequestWaiting() async throws {
        let world = try makeWorld()
        await search(world, for: "ferry")
        let row = try XCTUnwrap(world.model.sections.first?.rows.first)
        world.asked.opens = false

        world.model.open(row)

        XCTAssertEqual(world.asked.opened, [row.book.id])
        XCTAssertEqual(world.asked.shownReader, 0, "The reader's screen was shown for a book that did not open")
        XCTAssertFalse(world.requests.hasRequest(for: row.book.id), "A request was left waiting for a book that did not open")
    }

    // MARK: - Where Focus Goes

    /// The controls' names are no row's ID, and only the progress bar and
    /// Stop go as a search ends.
    func testTheControlsNamesAndWhichGoWhenASearchEnds() async throws {
        let world = try makeWorld()
        await search(world, for: "ferry")
        let rows = PhoneLibrarySearchRows.ids(in: world.model.sections)
        let controls = [
            PhoneLibrarySearchElement.field, PhoneLibrarySearchElement.status, PhoneLibrarySearchElement.matchCase,
            PhoneLibrarySearchElement.regularExpression, PhoneLibrarySearchElement.progress, PhoneLibrarySearchElement.stop,
        ]
        XCTAssertEqual(Set(controls).count, controls.count, "Two controls share a name")
        XCTAssertTrue(Set(controls).isDisjoint(with: rows), "A control shares a row's ID")
        XCTAssertEqual(
            controls.filter { PhoneLibrarySearchElement.goesWhenTheSearchEnds($0) },
            [PhoneLibrarySearchElement.progress, PhoneLibrarySearchElement.stop]
        )
        XCTAssertFalse(PhoneLibrarySearchElement.goesWhenTheSearchEnds(nil))
        XCTAssertFalse(PhoneLibrarySearchElement.goesWhenTheSearchEnds(rows.first))
    }

    /// The rows focus can go to are each book's matches in order, then its
    /// Show All row when it has one; the rotors' entries name the same rows.
    func testTheRowsAndTheRotorsEntries() async throws {
        let world = try makeWorld()
        await search(world, for: "ferry")
        let sections = world.model.sections

        XCTAssertEqual(PhoneLibrarySearchRows.ids(in: sections), sections.flatMap { $0.rows.map(\.id) })
        XCTAssertEqual(LibrarySearchRotorEntry.matches(in: sections).map(\.id), PhoneLibrarySearchRows.ids(in: sections))
        XCTAssertEqual(LibrarySearchRotorEntry.matches(in: sections).map(\.label), sections.flatMap { $0.rows.map(\.spokenLabel) })
        XCTAssertEqual(
            LibrarySearchRotorEntry.books(in: sections).map(\.label),
            ["Harbor Days, by Odalys Prewitt: 3 matches", "River Notes: 1 match"]
        )
        XCTAssertEqual(LibrarySearchRotorEntry.books(in: sections).map(\.id), sections.compactMap { $0.rows.first?.id })
    }

    /// A book of twenty-five matches, each with its own offset so each has
    /// its own ID, as a search found it: its group, and its rows, the first
    /// of its matches, as many as asked.
    private func longBook() -> (group: LibrarySearchGroup, rows: (Int) -> [LibrarySearchMatchRow]) {
        let book = LibrarySearchBook(
            id: UUID(), title: "Long Book", author: "",
            contentURL: URL(fileURLWithPath: "/nonexistent/PhoneLibrarySearchTests/content.md"), packageURL: nil, isAudiobook: false
        )
        let matches = (0..<25).map { index in
            BookSearchResult(
                chapterIndex: 0, characterOffset: index * 10, matchedText: "ferry",
                contextSnippet: "the ferry number \(index)", globalOffset: index * 10
            )
        }
        let group = LibrarySearchGroup(LibrarySearchBookResult(
            book: book, order: 0, matchCount: 25, countReachedLimit: false, matches: matches
        ))
        return (group, { count in
            matches.prefix(count).enumerated().map { LibrarySearchMatchRow(book: book, match: $1, ordinal: $0) }
        })
    }

    /// A book with more matches than the list shows ends with Show All,
    /// which focus can go to; once Show All has listed the rest, focus goes
    /// to the first match it added, or the last match when it added none.
    func testShowAllsRowAndWhereFocusGoesAfterIt() throws {
        let fixture = longBook()
        var group = fixture.group
        let cut = LibrarySearchSection(group: group, rows: fixture.rows(20), more: .showAll)
        XCTAssertEqual(cut.moreLabel, "Show all 25 matches in Long Book")
        XCTAssertEqual(PhoneLibrarySearchRows.ids(in: [cut]).last, cut.showAllRowID)
        XCTAssertEqual(PhoneLibrarySearchRows.ids(in: [cut]).count, 21)
        XCTAssertEqual(LibrarySearchRotorEntry.books(in: [cut]).map(\.id), cut.rows.prefix(1).map(\.id))

        group.showsAll = true
        let whole = LibrarySearchSection(group: group, rows: fixture.rows(25), more: .nothing)
        XCTAssertEqual(whole.rows.count, 25)
        XCTAssertEqual(PhoneLibrarySearchRows.rowAfterShowAll(in: whole, shownBefore: 20), whole.rows.dropFirst(20).first?.id)
        XCTAssertEqual(PhoneLibrarySearchRows.rowAfterShowAll(in: whole, shownBefore: 25), whole.rows.last?.id, "nothing added: the last match")
        XCTAssertEqual(PhoneLibrarySearchRows.rowAfterShowAll(in: whole, shownBefore: -3), whole.rows.first?.id)
        let empty = LibrarySearchSection(group: group, rows: [], more: .showAll)
        XCTAssertNil(PhoneLibrarySearchRows.rowAfterShowAll(in: empty, shownBefore: 20))
        // A book that lists no match is reached by its Show All row.
        XCTAssertEqual(LibrarySearchRotorEntry.books(in: [empty]).map(\.id), [empty.showAllRowID])
    }

    /// The listener moved off the Show All row they pressed while its book
    /// was searched, to a match, a control, or a heading or Back, which the
    /// screen does not name: the matches Show All lists then draw no focus
    /// (DR01's check: they pulled it back from wherever the listener went).
    /// Focus leaving another element, or the row going from under focus
    /// once the matches are listed, is no such move.
    func testMovingOffShowAllWhileItSearchesLeavesFocusWhereTheListenerWent() {
        let fixture = longBook()
        let bookID = fixture.group.id
        let cut = LibrarySearchSection(group: fixture.group, rows: fixture.rows(20), more: .showAll)
        XCTAssertTrue(PhoneLibrarySearchRows.movedOffShowAll(of: bookID, leaving: cut.showAllRowID, in: [cut]))
        let others: [String?] = [cut.rows.first?.id, PhoneLibrarySearchElement.field, PhoneLibrarySearchElement.status, nil]
        for other in others {
            XCTAssertFalse(
                PhoneLibrarySearchRows.movedOffShowAll(of: bookID, leaving: other, in: [cut]),
                "focus left \(other ?? "none of the screen's elements"), not the Show All row"
            )
        }
        XCTAssertFalse(
            PhoneLibrarySearchRows.movedOffShowAll(of: UUID(), leaving: cut.showAllRowID, in: [cut]), "a book the list does not hold"
        )

        var group = fixture.group
        group.showsAll = true
        let whole = LibrarySearchSection(group: group, rows: fixture.rows(25), more: .nothing)
        XCTAssertFalse(
            PhoneLibrarySearchRows.movedOffShowAll(of: bookID, leaving: cut.showAllRowID, in: [whole]),
            "the row went from under focus once its matches were listed"
        )
    }
}
