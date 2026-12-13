import Darwin
import os
import XCTest
@testable import TextMouth
@testable import TextMouthSearch

/// How much memory a search of a large library holds on the iPhone, and how
/// long it takes (DR01): measured on a library this class writes in a sandbox
/// folder, never a person's, through the engine the Search Library screen
/// runs, with the iPhone's own preparing budget.
///
/// The iPhone has less memory than the Mac, and iOS ends an app past a limit
/// it does not publish, so the search must hold no more there than it does
/// on the Mac. On the Mac's library of 737 books and 676 MB, the first search,
/// which prepares every book, peaked at a 527 MB footprint with the Mac's
/// 32 MB budget, and a search of prepared books at 85 to 103 MB
/// (`research/LIBRARY-SEARCH-RESEARCH-2026-11-13.md`, section 8). The iPhone
/// lets half as much be parsed at once (`LibrarySearchEngine.preparingBudget`).
///
/// **The log is what the test is for.** Each search writes one line,
/// `PHONE_LIBRARY_SEARCH_PEAK search=… books=… text=… peak=… seconds=… matches=…`,
/// where a train's run keeps it. A peak is a measurement that changes from
/// run to run, so the test fails only past bounds no such change reaches:
/// - a search that prepares: 22 times the preparing budget, the most a parse
///   was measured to hold for each byte (`ReadingTextCache`), and 64 MB for
///   the rest. With the iPhone's 16 MB that is 416 MB, under the Mac's
///   measured 527 MB;
/// - a search of prepared books: the preparing budget, 16 MB. Such a search
///   parses nothing, and the test drops each book's results as the engine
///   reports them, so the peak is the engine's own.
///
/// Train 1212-1826 measured these peaks on GitHub's simulator (run
/// 49040158967, December 12, 2026, DR01's check):
/// - the search that prepares: 14.4 MB, in 2 seconds;
/// - the prepared, Match Case, and regular-expression searches: 16 KB,
///   16 KB, and 64 KB, in 0.12 to 0.15 seconds.
///
/// The prepared bound was a 160 MB guess before that run. 16 MB stays far
/// past any change from run to run. A search that held every book's text at
/// once (41 MB of Markdown here) would fail it, where it passed the guess.
///
/// Runs only on GitHub: its bounds allow hundreds of megabytes. Nothing
/// here plays, types, or speaks.
final class PhoneLibrarySearchMemoryTests: XCTestCase {
    /// How many books the library holds.
    private let bookCount = 150
    /// About how much text an ordinary book holds: 240 KB, a short novel.
    private let ordinaryBookBytes = 240 * 1_024
    /// The text of the one large book: 6 MB, a book that is let in to be
    /// prepared with little else beside it.
    private let largeBookBytes = 6 * 1_048_576
    /// How many chapters each book's text is spread over.
    private let chaptersPerBook = 12

    /// The most a search of prepared books may hold: the preparing budget,
    /// far past the peaks measured (see the class's comment).
    private var preparedSearchLimit: UInt64 {
        UInt64(LibrarySearchEngine.preparingBudget)
    }

    /// The most a search that prepares may hold: see the class's comment.
    private var preparingSearchLimit: UInt64 {
        UInt64(LibrarySearchEngine.preparingBudget) * 22 + (64 << 20)
    }

    /// The first search of a library of 150 books (about 42 MB of text)
    /// prepares every book and stays under the preparing bound; the same
    /// search again, a Match Case search, and a regular expression read the
    /// prepared texts and stay under the prepared bound; and each finds
    /// what the first found, or fewer with Match Case.
    func testASearchOfALargeLibraryStaysWithinTheMacsMemory() throws {
        try TestMachine.skipUnlessGitHubRunner("its bounds allow hundreds of megabytes of memory")
        XCTAssertLessThanOrEqual(
            LibrarySearchEngine.preparingBudget, 16 * 1_048_576,
            "The iPhone lets more be parsed at once than the background preparation's 16 MB"
        )
        let library = try makeLibrary()
        var lines: [String] = []

        // Nothing is prepared: the search parses every book and keeps its text.
        let first = try measureSearch("preparing", query: "window", options: TextSearchOptions(), in: library, lines: &lines)
        XCTAssertEqual(first.tally.booksPrepared, bookCount, "The first search did not prepare every book")
        XCTAssertEqual(first.tally.booksSearched, bookCount)
        XCTAssertEqual(first.tally.booksWithMatches, bookCount, "Every generated book holds the word")
        XCTAssertLessThan(
            first.peak, preparingSearchLimit,
            "A search that prepares held \(first.peak) bytes, past \(preparingSearchLimit): \(lines.joined(separator: "; "))"
        )

        // The same search from the store, then the Mac's other options.
        let again = try measureSearch("prepared", query: "window", options: TextSearchOptions(), in: library, lines: &lines)
        XCTAssertEqual(again.tally.booksPrepared, 0, "A second search prepared books again")
        XCTAssertEqual(again.tally.matches, first.tally.matches, "The store's texts found other matches than the parse")
        let matchCase = try measureSearch(
            "match-case", query: "Window", options: TextSearchOptions(matchCase: true, isRegularExpression: false), in: library, lines: &lines
        )
        XCTAssertLessThan(matchCase.tally.matches, first.tally.matches, "Match Case kept every match")
        XCTAssertGreaterThan(matchCase.tally.matches, 0, "Match Case found no capital Window")
        let regex = try measureSearch(
            "regex", query: "wind(ow|lass)", options: TextSearchOptions(matchCase: false, isRegularExpression: true), in: library, lines: &lines
        )
        XCTAssertGreaterThanOrEqual(regex.tally.matches, first.tally.matches)
        for measured in [again, matchCase, regex] {
            XCTAssertLessThan(
                measured.peak, preparedSearchLimit,
                "A search of prepared books held \(measured.peak) bytes, past \(preparedSearchLimit): \(lines.joined(separator: "; "))"
            )
        }
    }

    // MARK: - The Measurement

    /// One search measured: how it ended, and the most physical memory the
    /// process held above what it held as the search began.
    private struct Measured {
        let tally: LibrarySearchTally
        let peak: UInt64
    }

    /// Searches `library` for `query` with the app's limits, through the
    /// engine, and writes the search's line to the log and to `lines`.
    private func measureSearch(
        _ name: String,
        query: String,
        options: TextSearchOptions,
        in library: GeneratedLibrary,
        lines: inout [String]
    ) throws -> Measured {
        // What the fixture and earlier searches left free goes back to the
        // system, so each peak is measured from where this search began.
        malloc_zone_pressure_relief(nil, 0)
        let sampler = FootprintSampler()
        let began = Date()
        sampler.start()
        let outcome = LibrarySearchEngine.search(
            query: query, options: options, in: library.books, store: library.store,
            fileAccess: MaintenanceFileAccess.live, limits: .library,
            isCancelled: { false }, report: { _, _ in }
        )
        let peak = sampler.stop()
        let seconds = Date().timeIntervalSince(began)
        guard case .finished(let tally) = outcome else {
            XCTFail("The \(name) search did not finish: \(outcome)")
            throw XCTSkip("no tally to measure")
        }
        let line = "PHONE_LIBRARY_SEARCH_PEAK search=\(name) books=\(library.books.count) text=\(library.textBytes) peak=\(peak) "
            + "seconds=\(String(format: "%.2f", seconds)) matches=\(tally.matches) prepared=\(tally.booksPrepared)"
        lines.append(line)
        // Into the test's log, where a train's run keeps it.
        NSLog("%@", line)
        return Measured(tally: tally, peak: peak)
    }

    // MARK: - The Library

    /// The generated library: its books, the store their search texts are
    /// kept in, and how much text was written.
    private struct GeneratedLibrary {
        let books: [LibrarySearchBook]
        let store: LibrarySearchTextStore
        let textBytes: Int
    }

    /// Writes `bookCount` books as packages in a sandbox folder, the last of
    /// them the large one, each a content.md of chapters of generated prose,
    /// with an empty store beside them.
    private func makeLibrary() throws -> GeneratedLibrary {
        let folder = try makeSandboxDirectory("PhoneLibrarySearchMemory")
        var books: [LibrarySearchBook] = []
        var textBytes = 0
        for index in 0..<bookCount {
            let package = folder.appendingPathComponent("Library/Book \(index).tmb", isDirectory: true)
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            let content = package.appendingPathComponent("content.md")
            let size = index == bookCount - 1 ? largeBookBytes : ordinaryBookBytes
            let markdown = Data(Self.book(index, about: size, chapters: chaptersPerBook).utf8)
            try markdown.write(to: content)
            textBytes += markdown.count
            books.append(LibrarySearchBook(
                id: UUID(), title: "Generated Book \(index)", author: "Test", contentURL: content, packageURL: package, isAudiobook: false
            ))
        }
        return GeneratedLibrary(
            books: books,
            store: LibrarySearchTextStore(folder: folder.appendingPathComponent("Store", isDirectory: true)),
            textBytes: textBytes
        )
    }

    /// The sentences the books are made of, with the marks a reader's parse
    /// reads differently from its source: emphasis, a link, and a quote. The
    /// word searched for is in the first, in small letters and with a capital.
    private static let sentences = [
        "The window over the quay stayed open all night, and by morning the *salt* had reached the ledgers.",
        "Window after window went dark along the terrace as the tide turned.",
        "Nobody in the counting house could say who had moved the [tide tables](https://example.com/tides) from their shelf.",
        "> A pilot who trusts the lamp alone, the harbour master said, will meet the bar sooner than the channel.",
        "The **windlass** groaned twice before the cable came taut, and the mate marked the hour in chalk.",
        "Rain crossed the estuary in long grey sheets, and the ferry bell could not be heard past the second buoy.",
    ]

    /// The content.md of book `index`: `chapters` chapters, each a heading
    /// and paragraphs of `sentences` in an order of the book's own, adding up
    /// to about `size` bytes.
    private static func book(_ index: Int, about size: Int, chapters: Int) -> String {
        var text = ""
        text.reserveCapacity(size + 1_024)
        let chapterSize = max(1, size / chapters)
        var sentence = index
        for chapter in 1...chapters {
            text += "<!-- chapter: Chapter \(chapter) -->\n## Part \(chapter) of book \(index)\n\n"
            let chapterEnd = text.utf8.count + chapterSize
            while text.utf8.count < chapterEnd {
                // Four sentences to a paragraph, each book starting at its own.
                for _ in 0..<4 {
                    text += sentences[sentence % sentences.count] + " "
                    sentence += 1
                }
                text += "\n\n"
            }
        }
        return text
    }
}
