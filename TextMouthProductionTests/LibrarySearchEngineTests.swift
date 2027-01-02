import XCTest
import os
@testable import TextMouth
@testable import TextMouthSearch
@testable import TextMouthBase
@testable import TextMouthParsers

// MARK: - Fixtures

/// Synthetic books whose Markdown holds what the reader's parse reads
/// differently from its source: emphasis splitting a phrase, links, escapes,
/// entities, headings of both kinds, a table, code, quotes, lists, HTML, page
/// markers, heading annotations, and chapter markers; and the Unicode cases
/// case folding and canonical equivalence turn on: precomposed and decomposed
/// accents, ß and the capital ß, the ﬁ and ﬀ ligatures, the Turkish dotted
/// and dotless I, Greek sigmas, the Kelvin sign, the long s, combining marks,
/// emoji with modifiers, and line endings of CR LF.
private let syntheticBooks: [(title: String, markdown: String)] = [
    ("Emphasis and Links", """
    <!-- chapter: Opening -->
    # The *quick* brown fox

    The **quick** brown fox jumps over the _lazy_ dog. A [quick link](https://example.com) and \\*stars\\*.
    An entity &amp; an accent &eacute;, and `code with the quick fox`.

    <!-- chapter: Second Chapter -->
    Setext Heading
    ==============

    > The quick brown fox, quoted,
    > twice: quick brown fox.

    1. quick
    2. brown fox

    | Name | Fox |
    |------|-----|
    | quick | brown |

    <!-- heading: 2 Annotated place -->
    The fox <!-- page: 7 --> ran on. QUICK BROWN FOX. Quick Brown Fox.
    """),
    ("Unicode Folding", """
    <!-- chapter: Café -->
    Café au lait at the caf\u{E9}; CAFE\u{301} again, then plain cafe. Na\u{EF}ve and nai\u{308}ve.

    Straße, STRASSE, strasse, Stra\u{1E9E}e; the \u{FB01}ne print is fine, FINE; o\u{FB00}er offer.

    <!-- chapter: Turkish and Greek -->
    \u{130}stanbul, istanbul, ISTANBUL, \u{131}rmak, IRMAK; \u{3A3}\u{3BF}\u{3C6}\u{3AF}\u{3B1} \u{3C3}\u{3BF}\u{3C6}\u{3CC}\u{3C2}, \u{3C3}\u{3C2}\u{3A3}.

    The \u{212A}elvin sign beside k and K; the long \u{17F} in Chri\u{17F}tmas; \u{1F44D}\u{1F3FD} and \u{1F469}\u{200D}\u{1F4BB}.
    """),
    ("Digits", """
    Chapter 2 begins.\u{B9} A footnote\u{B2} and \u{2462}, \u{BD} cup or 1\u{2044}2 cup, \u{FF12} wide, \u{2488} stopped.

    The Greek question mark\u{37E} and a plain one; \u{1D7DA} in bold, \u{2185} late.
    """),
    ("Line Endings", "Windows lines\r\nend with CR LF\r\nand the fox\r\nruns at the end fox"),
    ("Single Chapter", "fox at the very start, a fox in the middle, and a last fox"),
    ("No Matches", "Nothing to find here but plain words."),
]

/// Literal queries: words, phrases a Markdown mark splits in the source,
/// punctuation, a space, single letters, and the Unicode cases.
private let literalQueries = [
    "fox", "quick brown fox", "QUICK", "the", "brown fox jumps", "&", "*", " ", "e", "a",
    "café", "cafe", "CAFÉ", "é", "\u{301}", "naïve", "straße", "STRASSE", "ss", "ß", "ﬁne", "fine", "ff",
    "İstanbul", "istanbul", "ı", "I", "σοφός", "Σ", "ς", "k", "K", "\u{212A}", "s", "christmas", "👍", "👩",
    "end fox", "fox\r", "lines", "Annotated", "7",
    "1", "2", "3", "6", "Chapter 2", "1.", ";", "\u{BD}", "1\u{2044}2", "\u{FF12}", "\u{2462}",
]

/// Regular expressions, among them one across a line feed and an invalid one.
private let regexQueries = ["fox\\b", "qu?ick", "caf.", "\\p{M}", "fox\\s+jumps", "end\\s*\\n?", "^The", "[", "e\\u0301"]

// MARK: - Engine

/// Search Library's engine: that it finds exactly what Search in Book finds
/// in each book, with the same counts, whether a book is prepared on the way
/// or read from the store; what it does with books it cannot search; and
/// that it stops when cancelled.
final class LibrarySearchEngineTests: XCTestCase {
    /// A web book awaiting its first load also says In Cloud. There
    /// is no text blob, and a search must never fetch its web address.
    func testWebPlaceholderCountsAsAwayWithoutOfferingTheOriginal() throws {
        let library = try makeLibrary([("Web", "sample")])
        let book = try library.book(0)
        let package = try XCTUnwrap(book.packageURL)
        try FileManager.default.removeItem(at: book.contentURL)
        try Data().write(to: package.appendingPathComponent(SyncPlaceholder.webMarkerName))
        let wasOn = SyncActivity.isOn
        SyncActivity.set(true)
        defer { SyncActivity.set(wasOn) }
        XCTAssertTrue(SyncPlaceholder.filesAreAway(package))
        let tally = try XCTUnwrap(search("sample", .init(), in: library).tally)
        XCTAssertEqual(tally.booksInCloud, 1)
        XCTAssertEqual(tally.booksWithoutText, 0)
        let offer = LibrarySearchCloud.offer(for: library.books, skipped: tally.cloudOrders, files: MaintenanceFileAccess.live) { false }
        XCTAssertTrue(offer.items.isEmpty)
        XCTAssertEqual(offer.failures, [.noText])
    }

    /// A local pointer identifies a cached download while content.md is
    /// away. A changed pointer invalidates it and local text always wins.
    func testSearchDownloadFollowsThePointerAndNeverReplacesLocalText() throws {
        let library = try makeLibrary([("Example", "a needle")])
        let book = try library.book(0)
        let package = try XCTUnwrap(book.packageURL)
        let staged = package.appendingPathComponent("staged")
        try FileManager.default.moveItem(at: book.contentURL, to: staged)
        var pointer = StorePointer(formatVersion: SyncFormats.currentVersion, storeID: UUID(),
                                   bookID: book.id, manifest: "first", files: [])
        try StoreFetch.write(pointer, in: package)
        let wasOn = SyncActivity.isOn
        SyncActivity.set(true)
        defer { SyncActivity.set(wasOn) }
        XCTAssertEqual(search("needle", .init(), in: library).tally?.booksInCloud, 1)
        let version = try XCTUnwrap(book.searchPointer()?.version)
        try library.store.cacheDownload(at: staged, for: book, version: version)
        XCTAssertEqual(search("needle", .init(), in: library).tally?.matches, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.contentURL.path))
        pointer.manifest = "second"
        try StoreFetch.write(pointer, in: package)
        XCTAssertEqual(search("needle", .init(), in: library).tally?.booksInCloud, 1)
        try Data("other".utf8).write(to: book.contentURL)
        XCTAssertEqual(search("other", .init(), in: library).tally?.matches, 1)
    }


    /// Limits high enough that nothing is cut, so every match is compared.
    private let everything = LibrarySearchLimits(keptPerBook: 100_000, countedPerBook: 100_000)

    // MARK: Exactness

    /// For every query and option, each book's matches are Search in Book's:
    /// the same chapters, offsets, matched text, context, global offsets,
    /// and places, in the same order, with the same count; on the first
    /// search, which prepares every book, and on the second, from the store.
    func testMatchesEqualSearchInBookForEverySyntheticBook() throws {
        let library = try makeLibrary(syntheticBooks)
        var compared = 0
        for pass in ["preparing", "from the store"] {
            for (queries, isRegex) in [(literalQueries, false), (regexQueries, true)] {
                for query in queries {
                    for matchCase in [false, true] {
                        let options = TextSearchOptions(matchCase: matchCase, isRegularExpression: isRegex)
                        let found = search(query, options, in: library)
                        let label = "\(pass), \(isRegex ? "regex" : "literal") \(query.debugDescription), match case \(matchCase)"
                        switch found.outcome {
                        case .invalidPattern:
                            XCTAssertThrowsError(try NSRegularExpression(pattern: query), label)
                            continue
                        case .cancelled:
                            XCTFail("\(label): cancelled")
                            continue
                        case .finished(let tally):
                            XCTAssertEqual(tally.booksSearched, library.books.count, label)
                        }
                        for (index, book) in library.books.enumerated() {
                            let expected = oracle(query, options, markdown: syntheticBooks[index].markdown, title: book.title)
                            let result = found.results[book.id]
                            XCTAssertEqual(result?.matchCount ?? 0, expected.count, "\(label), \(book.title): count")
                            XCTAssertEqual(result?.matches ?? [], expected, "\(label), \(book.title): matches")
                            compared += expected.count
                        }
                        if pass == "preparing", query == literalQueries.first, !matchCase {
                            XCTAssertEqual(found.tally?.booksPrepared, library.books.count, "the first search prepares every book")
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(compared, 500, "the fixtures compared too few matches to mean anything")
        let second = search("fox", TextSearchOptions(), in: library)
        XCTAssertEqual(second.tally?.booksPrepared, 0, "a search after the first reads every book from the store")
    }

    /// Random chapters of letters, case pairs, accents written both ways,
    /// ligatures, digits and their compatibility forms, the special
    /// characters, and line breaks, searched for pieces of themselves with
    /// their case changed: the prefiltered search of lines finds exactly what
    /// Search in Book finds in whole chapters.
    func testThePrefilteredSearchAgreesWithSearchInBookOnRandomText() throws {
        var generator = LibrarySearchRandomNumbers(seed: 20_261_113)
        let alphabet: [String] = [
            "a", "b", "e", "f", "i", "k", "s", "t", "A", "E", "I", "K", "S", " ", " ", " ", ",", "\n", "\n", "\r\n",
            "é", "e\u{301}", "É", "ß", "ẞ", "ss", "ﬁ", "ﬀ", "fi", "İ", "ı", "i\u{307}", "\u{212A}", "ſ", "σ", "ς", "Σ",
            "\u{301}", "\u{308}", "ẗ", "ǰ", "ŉ", "\u{2BC}", "n", "’", "—", "😀", "👍🏽", "\u{AD}", "\u{200B}",
            "1", "2", "\u{B2}", "\u{2460}", "\u{2461}", "\u{BC}", "\u{2044}", "\u{FF12}", ";", "\u{37E}",
        ]
        var books: [(title: String, markdown: String)] = []
        for index in 0..<24 {
            let chapters = (0..<3).map { _ in
                (0..<Int.random(in: 40...400, using: &generator))
                    .map { _ in alphabet[Int.random(in: 0..<alphabet.count, using: &generator)] }
                    .joined()
            }
            // Backslashes, stars, and other marks stay out, so each chapter
            // reads as the characters it holds.
            books.append((title: "Random \(index)", markdown: chapters.enumerated()
                .map { "<!-- chapter: Part \($0.offset) -->\n\($0.element)" }
                .joined(separator: "\n\n")))
        }
        let library = try makeLibrary(books)
        // A shorter list would silently omit books from every comparison,
        // and a longer one would have no corpus for its extra entries.
        XCTAssertEqual(library.books.count, books.count, "Each random book needs a search corpus")
        let corpora = zip(books, library.books).map { corpus(markdown: $0.markdown, title: $1.title) }
        var compared = 0
        for round in 0..<120 {
            let source = books[round % books.count].markdown
            let scalars = Array(source.unicodeScalars)
            let start = Int.random(in: 0..<max(1, scalars.count - 4), using: &generator)
            let length = Int.random(in: 1...4, using: &generator)
            var query = String(String.UnicodeScalarView(scalars[start..<min(scalars.count, start + length)]))
            if round % 3 == 0 { query = query.uppercased() }
            if round % 3 == 1 { query = query.lowercased() }
            guard !query.isEmpty, !query.contains("<"), !query.contains("-") else { continue }
            for matchCase in [false, true] {
                let options = TextSearchOptions(matchCase: matchCase, isRegularExpression: false)
                let found = search(query, options, in: library)
                for (book, text) in zip(library.books, corpora) {
                    let expected = oracle(query, options, in: text)
                    XCTAssertEqual(
                        found.results[book.id]?.matches ?? [], expected,
                        "round \(round), query \(query.unicodeScalars.map { String($0.value, radix: 16) }), match case \(matchCase), \(book.title)"
                    )
                    compared += expected.count
                }
            }
        }
        XCTAssertGreaterThan(compared, 1_000, "the random rounds compared too few matches to mean anything")
    }

    /// A word is found whichever apostrophe was typed and whichever the book has, and its match is the book's own text.
    func testAWordIsFoundWhicheverApostropheWasTyped() throws {
        let library = try makeLibrary([
            ("Curly", "They don\u{2019}t row."), ("Straight", "They don\\'t row."), ("Without", "They do row, and I don row."),
        ])
        for query in ["don't", "DON\u{2019}T", "don\u{2018}t"] {
            let found = search(query, TextSearchOptions(), in: library)
            let matched = try (0..<3).map { found.results[(try library.book($0)).id]?.matches.map(\.matchedText) ?? [] }
            XCTAssertEqual(matched, [["don\u{2019}t"], ["don't"], []], query)
        }
    }

    /// So are words in double quotation marks, typed straight and set curly or the other way about.
    func testQuotedWordsAreFoundWhicheverMarksWereTyped() throws {
        let library = try makeLibrary([
            ("Curly", "\u{201C}Row,\u{201D} they said."), ("Straight", "\\\"Row,\\\" they said."), ("Without", "Row, they said."),
        ])
        for query in ["\"row,\" they", "\u{201C}ROW,\u{201D} they"] {
            let found = search(query, TextSearchOptions(), in: library)
            let matched = try (0..<3).map { found.results[(try library.book($0)).id]?.matches.map(\.matchedText) ?? [] }
            XCTAssertEqual(matched, [["\u{201C}Row,\u{201D} they"], ["\"Row,\" they"], []], query)
        }
    }

    /// A name is found whether the book sets it with a plain space or a no-break one, as typeset books do after "Mr.".
    func testANameIsFoundAcrossANoBreakSpace() throws {
        let library = try makeLibrary([("Typeset", "Then Mr.\u{A0}Darcy rose."), ("Plain", "Then Mr. Darcy rose."), ("Without", "Mr.\u{A0}Hurst")])
        for query in ["mr. darcy", "Mr.\u{A0}Darcy"] {
            let found = search(query, TextSearchOptions(), in: library)
            let matched = try (0..<3).map { found.results[(try library.book($0)).id]?.matches.map(\.matchedText) ?? [] }
            XCTAssertEqual(matched, [["Mr.\u{A0}Darcy"], ["Mr. Darcy"], []], query)
        }
    }

    /// A typeset hyphen can be the only clue to an ASCII query in a chapter's
    /// bytes. Looking the other way, a pasted word finds a plain hyphen too.
    func testAHyphenatedWordIsFoundAsTheBookPrintedIt() throws {
        let words = ["co-op", "co\u{2010}op", "co\u{2011}op", "co\u{2013}op"]
        let library = try makeLibrary(words.enumerated().map { ("Book \($0.offset)", "A \($0.element) opens.") })
        for word in words {
            let options = TextSearchOptions(matchCase: true, isRegularExpression: false)
            let found = search(word, options, in: library)
            let matches = library.books.flatMap { found.results[$0.id]?.matches.map(\.matchedText) ?? [] }
            XCTAssertEqual(matches, words, word)
        }
    }

    /// A word is found through the soft hyphens an EPUB's publisher put inside it, though the chapter holds the word's bytes
    /// nowhere in one piece.
    func testAWordIsFoundThroughItsSoftHyphens() throws {
        let library = try makeLibrary([
            ("Divided", "The hy\u{AD}phen\u{AD}ation of it."), ("Whole", "The hyphenation of it."), ("Without", "A hy\u{AD}phen."),
        ])
        for query in ["hyphenation", "hy\u{AD}phenation", "the hyphenation"] {
            let found = search(query, TextSearchOptions(), in: library)
            let matched = try (0..<3).map { found.results[(try library.book($0)).id]?.matches.map(\.matchedText) ?? [] }
            let article = query.hasPrefix("the") ? "The " : ""
            XCTAssertEqual(matched, [[article + "hy\u{AD}phen\u{AD}ation"], [article + "hyphenation"], []], query.debugDescription)
        }
    }

    // MARK: Books It Cannot Search

    /// An empty content.md is searched and holds nothing; one that is not
    /// UTF-8 is counted as unreadable; a package without one has no text; and
    /// none of them stops the search of the rest.
    func testEmptyUnreadableAndMissingTextsAreCountedApart() throws {
        let library = try makeLibrary([("Empty", ""), ("Words", "a fox"), ("Broken", "placeholder"), ("Missing", "x")])
        try Data([0x66, 0x6F, 0x78, 0xFF, 0xFE, 0x20]).write(to: (try library.book(2)).contentURL)
        try FileManager.default.removeItem(at: (try library.book(3)).contentURL)
        let found = search("fox", TextSearchOptions(), in: library)
        let tally = try XCTUnwrap(found.tally, "the search did not finish")
        XCTAssertEqual(tally.booksSearched, 2, "the empty book and the one with words are searched: \(tally)")
        XCTAssertEqual(tally.booksUnreadable, 1, "the book whose content.md is not UTF-8: \(tally)")
        XCTAssertEqual(tally.booksWithoutText, 1, "the book with no content.md: \(tally)")
        XCTAssertEqual(found.results.count, 1, "only the book with words matches")
        XCTAssertEqual(found.results[(try library.book(1)).id]?.matchCount, 1)
    }

    /// A book without a text whose file has a password is counted as locked,
    /// not as one that was never read, so the listener hears why it wasn't
    /// searched (FU10). The search takes the answer an earlier look kept.
    func testABookWithAPasswordIsCountedAsLocked() throws {
        let made = try makeLibrary([("Words", "a fox"), ("Missing", "x"), ("Sealed", "x")])
        for book in made.books.dropFirst() { try FileManager.default.removeItem(at: book.contentURL) }
        let row = Book(title: "Sealed", format: .pdf, filePath: try makeLockedPDF().path, md5Hash: "sealed")
        var sealed = try made.book(2)
        sealed.ownFileURL = LibrarySearchBook(row).ownFileURL
        let library = Library(books: made.books.dropLast() + [sealed], store: made.store)
        XCTAssertEqual(search("fox", TextSearchOptions(), in: library).tally?.booksLocked, 0, "the search read the file itself")
        XCTAssertNil(ProtectionDetector.keptScheme(ofFileAt: row.bookFileURL))

        XCTAssertNotNil(row.protectionScheme, "the launch's look found no password")
        let tally = try XCTUnwrap(search("fox", TextSearchOptions(), in: library).tally)
        XCTAssertEqual(tally.booksLocked, 1, "\(tally)")
        XCTAssertEqual(tally.booksWithoutText, 1, "\(tally)")
        XCTAssertEqual(tally.booksSearched, 1, "\(tally)")
        XCTAssertEqual(tally.booksDone, 3, "\(tally)")
    }

    /// Only a local reading or a stored download warrants opening the
    /// source. A cloud-only reading must leave an unseen file unseen.
    func testCloudOnlyTextDoesNotProbeTheSource() throws {
        let made = try makeLibrary([("Saved", "a fox")])
        var book = try made.book(0)
        let source = try makeLockedPDF()
        book.ownFileURL = source
        book.ownFormat = .pdf
        let library = Library(books: [book], store: made.store)
        let text = book.contentURL
        let cloud = MaintenanceFileAccess(isDataless: { $0 == text })
        let skipped = search("fox", TextSearchOptions(), in: library, fileAccess: cloud)
        XCTAssertEqual(skipped.tally?.booksInCloud, 1)
        XCTAssertNil(ProtectionDetector.keptScheme(ofFileAt: source))
        let here = search("fox", TextSearchOptions(), in: library)
        XCTAssertEqual(here.tally?.booksLocked, 1)
        XCTAssertTrue(here.results.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: made.store.url(for: book.id).path))
    }

    /// Offline copies have no header to check. A double extension alone
    /// is not enough to withhold an ordinary comic's saved reading.
    func testAnOfflineWrapperKeepsEarlierWordsOutOfSearch() throws {
        let made = try makeLibrary([("Wrapped", "a fox"), ("Comic", "a fox")])
        var protected = try made.book(0)
        var ordinary = try made.book(1)
        let name = SealedFile.libraryName(for: protected.id, format: .txt)
        protected.ownFileURL = try XCTUnwrap(protected.packageURL).appendingPathComponent(name)
        protected.ownFormat = .comic
        ordinary.ownFileURL = try XCTUnwrap(ordinary.packageURL).appendingPathComponent(name)
        ordinary.ownFormat = .comic
        let library = Library(books: [protected, ordinary], store: made.store)
        let found = search("fox", TextSearchOptions(), in: library)
        XCTAssertEqual(found.tally?.booksLocked, 1)
        XCTAssertEqual(Set(found.results.keys), [ordinary.id])
    }

    /// A book whose content.md, or whose package, is only in the cloud is
    /// counted and never read: nothing of it reaches the store, so no search
    /// downloads it.
    func testBooksInTheCloudAreCountedAndNeverRead() throws {
        let library = try makeLibrary([("Here", "the fox"), ("Text in the Cloud", "the fox"), ("Package in the Cloud", "the fox")])
        let cloudText = (try library.book(1)).contentURL.standardizedFileURL.path
        let cloudPackage = try XCTUnwrap((try library.book(2)).packageURL).standardizedFileURL.path
        let access = MaintenanceFileAccess(isDataless: { url in
            let path = url.standardizedFileURL.path
            return path == cloudText || path == cloudPackage
        })
        let found = search("fox", TextSearchOptions(), in: library, fileAccess: access)
        let tally = try XCTUnwrap(found.tally)
        XCTAssertEqual(tally.booksInCloud, 2, "\(tally)")
        XCTAssertEqual(tally.cloudOrders, [1, 2])
        let offer = LibrarySearchCloud.offer(for: library.books, skipped: tally.cloudOrders, files: access) { false }
        XCTAssertEqual(offer.items.map(\.order), [1])
        XCTAssertEqual(offer.bytes, 7)
        XCTAssertEqual(offer.failures, [.noText], "a dataless package cannot promise a text-only download")
        XCTAssertEqual(tally.booksSearched, 1, "\(tally)")
        XCTAssertEqual(Set(found.results.keys), [(try library.book(0)).id])
        for book in library.books.dropFirst() {
            XCTAssertFalse(
                FileManager.default.fileExists(atPath: library.store.url(for: book.id).path),
                "\(book.title) was read into the store"
            )
        }
    }

    /// Before the app installs its file access (a mistake in a launch, or a
    /// test bundle without the app), a search reaches no file and nothing
    /// stops the process, as team.md asks of a seam: every book counts as in
    /// the cloud, none is read into the store, and a read is refused before
    /// its body runs, with the refusal a dataless file's read gives.
    func testBeforeTheAppInstallsItsAccessEveryBookCountsAsInTheCloud() throws {
        let library = try makeLibrary([("One", "the fox"), ("Two", "the fox")])
        let found = search("fox", TextSearchOptions(), in: library, fileAccess: NoFileAccess())
        let tally = try XCTUnwrap(found.tally)
        XCTAssertEqual(tally.booksInCloud, 2, "\(tally)")
        XCTAssertEqual(tally.booksSearched, 0, "\(tally)")
        XCTAssertTrue(found.results.isEmpty, "\(found.results.count) results")
        for book in library.books {
            XCTAssertFalse(
                FileManager.default.fileExists(atPath: library.store.url(for: book.id).path),
                "\(book.title) was read into the store"
            )
        }

        // The read itself, which the search never reaches: refused at once.
        let content = try library.book(0).contentURL
        var bodyRan = false
        do {
            try NoFileAccess().read(content) { bodyRan = true }
            XCTFail("a read before the app installs its access went ahead")
        } catch {
            XCTAssertTrue(DatalessFiles.isDownloadRefusal(error), "\(error)")
        }
        XCTAssertFalse(bodyRan, "the read's body ran")
    }

    /// An invalid regular expression ends the search at once with its reason.
    func testAnInvalidRegularExpressionSaysWhy() throws {
        let library = try makeLibrary([("Words", "a fox")])
        let found = search("fox(", TextSearchOptions(matchCase: false, isRegularExpression: true), in: library)
        guard case .invalidPattern(let reason) = found.outcome else {
            return XCTFail("expected an invalid pattern, got \(found.outcome)")
        }
        XCTAssertFalse(reason.isEmpty)
        XCTAssertTrue(found.results.isEmpty)
    }

    // MARK: Limits and Cancelling

    /// A book's count stops one past the limit counted, saying so, and only
    /// the first matches up to the limit kept are kept: Search in Book's
    /// first ones.
    func testABooksCountAndKeptMatchesStopAtTheirLimits() throws {
        let markdown = String(repeating: "tick tock ", count: 50)
        let library = try makeLibrary([("Metronome", markdown)])
        let limits = LibrarySearchLimits(keptPerBook: 10, countedPerBook: 20)
        let found = search("tock", TextSearchOptions(), in: library, limits: limits)
        let result = try XCTUnwrap(found.results[(try library.book(0)).id])
        XCTAssertEqual(result.matchCount, 20)
        XCTAssertTrue(result.countReachedLimit)
        XCTAssertEqual(result.matches, Array(oracle("tock", TextSearchOptions(), markdown: markdown, title: "Metronome").prefix(10)))
        XCTAssertEqual(found.tally?.booksPastTheLimit, 1)

        let exact = search("tock", TextSearchOptions(), in: library, limits: LibrarySearchLimits(keptPerBook: 10, countedPerBook: 50))
        XCTAssertEqual(exact.results[(try library.book(0)).id]?.matchCount, 50, "exactly the limit is no more than it")
        XCTAssertEqual(exact.results[(try library.book(0)).id]?.countReachedLimit, false)
    }

    /// A match as long as its chapter is kept, shown and spoken by its beginning alone, as Search in Book has it, and opens
    /// at its place all the same. One of the most Characters kept stays whole, with its context (B413).
    func testALongMatchIsKeptByItsBeginning() throws {
        let chapter = "It began " + String(repeating: "é and so on ", count: 5_000) + "until the end."
        let library = try makeLibrary([("Long", chapter)])
        let long = try library.book(0)
        let options = TextSearchOptions(matchCase: false, isRegularExpression: true)
        let query = "(?s)began.*end"
        let match = try XCTUnwrap(search(query, options, in: library).results[long.id]?.matches.first)
        XCTAssertEqual(match.matchedText, String(chapter.dropFirst(3).prefix(200)))
        XCTAssertEqual(match.contextSnippet, String(chapter.prefix(203)) + "...")
        XCTAssertEqual([match], oracle(query, options, markdown: chapter, title: "Long"))

        let request = LibrarySearchJumpRequest(
            bookID: long.id, createdAt: Date(), query: query, options: options, chapterIndex: match.chapterIndex,
            characterOffset: match.characterOffset, globalOffset: match.globalOffset, matchedText: match.matchedText
        )
        XCTAssertTrue(LibrarySearchJumpPlace.holds(for: request, in: [chapter]))
        XCTAssertFalse(LibrarySearchJumpPlace.holds(for: request, in: [chapter.replacingOccurrences(of: "so on", with: "on")]))

        let whole = try XCTUnwrap(search("(?s)began.{195}", options, in: library).results[long.id]?.matches.first)
        XCTAssertEqual(whole.matchedText.count, 200)
        XCTAssertEqual(whole.contextSnippet, String(chapter.prefix(233)) + "...")
    }

    /// A search cancelled partway ends cancelled: with one worker, nothing
    /// is reported after the cancel; with several, at most the books already
    /// under way when it came, one a worker, and never the rest.
    func testACancelledSearchStopsAndReportsNothingMore() throws {
        let library = try makeLibrary((0..<40).map { ("Book \($0)", String(repeating: "the fox ran. ", count: 200)) })
        for workers in [1, 4] {
            let cancelled = OSAllocatedUnfairLock(initialState: false)
            let reports = OSAllocatedUnfairLock(initialState: 0)
            let outcome = LibrarySearchEngine.search(
                query: "fox", options: TextSearchOptions(), in: library.books, store: library.store,
                limits: everything, workerCount: workers,
                isCancelled: { cancelled.withLock { $0 } },
                report: { _, _ in
                    reports.withLock { $0 += 1 }
                    cancelled.withLock { $0 = true }
                }
            )
            XCTAssertEqual(outcome, .cancelled, "\(workers) workers")
            let reported = reports.withLock { $0 }
            XCTAssertGreaterThanOrEqual(reported, 1, "\(workers) workers")
            XCTAssertLessThanOrEqual(reported, workers, "\(workers) workers: the search went on after the cancel")
        }
    }

    /// A cancel heard just before a book is prepared stops it before its
    /// content.md is read, and one heard while it is read stops it before
    /// the parse: the book is neither parsed nor kept, and the search ends
    /// cancelled, where until November 13 a cancelled search still parsed
    /// the book it had taken (the review's finding 3). The cancel comes from
    /// the file access itself, at the very moment each check guards.
    func testACancelStopsAPreparationBeforeTheReadAndBeforeTheParse() throws {
        for moment in ["before the read", "during the read"] {
            let library = try makeLibrary([("First", "the fox"), ("Second", "the fox")])
            let first = try library.book(0)
            let second = try library.book(1)
            let secondContent = second.contentURL.standardizedFileURL.path
            let cancelled = OSAllocatedUnfairLock(initialState: false)
            let readsOfSecond = OSAllocatedUnfairLock(initialState: 0)
            let access = MaintenanceFileAccess(
                isDataless: { url in
                    // The second book's content.md is looked at for the
                    // cloud just before the book is prepared.
                    if moment == "before the read", url.standardizedFileURL.path == secondContent {
                        cancelled.withLock { $0 = true }
                    }
                    return false
                },
                refusesRead: { url in
                    if url.standardizedFileURL.path == secondContent {
                        readsOfSecond.withLock { $0 += 1 }
                        if moment == "during the read" { cancelled.withLock { $0 = true } }
                    }
                    return false
                }
            )

            let outcome = LibrarySearchEngine.search(
                query: "fox", options: TextSearchOptions(), in: library.books, store: library.store,
                fileAccess: access, limits: everything, workerCount: 1,
                isCancelled: { cancelled.withLock { $0 } },
                report: { _, _ in }
            )

            XCTAssertEqual(outcome, .cancelled, moment)
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: library.store.url(for: first.id).path),
                "\(moment): the first book, searched before the cancel, was not kept"
            )
            XCTAssertFalse(
                FileManager.default.fileExists(atPath: library.store.url(for: second.id).path),
                "\(moment): the second book was parsed and kept after the cancel"
            )
            XCTAssertEqual(
                readsOfSecond.withLock { $0 }, moment == "before the read" ? 0 : 1,
                "\(moment): reads of the second book's content.md"
            )
        }
    }

    /// A wait at the preparing gate ends as soon as its search is cancelled,
    /// letting nothing in, where until November 13 it waited for the parse
    /// ahead of it to end (the review's finding 3); uncancelled, a wait goes
    /// on until the book ahead leaves, and is then let in.
    func testAWaitAtThePreparingGateEndsOnACancel() {
        let gate = LibrarySearchPreparingGate(budget: 10)
        XCTAssertTrue(gate.enter(10, isCancelled: { false }), "an empty gate lets a book in")

        let cancelled = OSAllocatedUnfairLock(initialState: false)
        let admitted = OSAllocatedUnfairLock<Bool?>(initialState: nil)
        let cancelledWaitEnded = expectation(description: "the cancelled wait ended")
        DispatchQueue.global().async {
            let entered = gate.enter(5, isCancelled: { cancelled.withLock { $0 } })
            admitted.withLock { $0 = entered }
            cancelledWaitEnded.fulfill()
        }
        // The waiter waits while the first book is in.
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertNil(admitted.withLock { $0 }, "a second book was let in beside a gate already full")
        cancelled.withLock { $0 = true }
        wait(for: [cancelledWaitEnded], timeout: 2)
        XCTAssertEqual(admitted.withLock { $0 }, false, "a cancelled wait was let in")

        // Uncancelled, the next book is let in once the first leaves.
        let letIn = OSAllocatedUnfairLock<Bool?>(initialState: nil)
        let uncancelledWaitEnded = expectation(description: "the uncancelled wait ended")
        DispatchQueue.global().async {
            let entered = gate.enter(5, isCancelled: { false })
            letIn.withLock { $0 = entered }
            if entered { gate.leave(5) }
            uncancelledWaitEnded.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertNil(letIn.withLock { $0 }, "the next book was let in before the first left")
        gate.leave(10)
        wait(for: [uncancelledWaitEnded], timeout: 5)
        XCTAssertEqual(letIn.withLock { $0 }, true, "the next book was not let in once the first left")
    }

    // MARK: The Store

    /// A book's text changed since the last search (as Edit Text changes it)
    /// is prepared again, and the search finds what it holds now.
    func testABookChangedSinceTheLastSearchIsPreparedAgain() throws {
        let library = try makeLibrary([("Changing", "the fox"), ("Steady", "the fox")])
        XCTAssertEqual(search("fox", TextSearchOptions(), in: library).tally?.booksPrepared, 2)
        try "the hound and the fox and the fox".write(to: (try library.book(0)).contentURL, atomically: true, encoding: .utf8)
        let found = search("fox", TextSearchOptions(), in: library)
        XCTAssertEqual(found.tally?.booksPrepared, 1, "only the changed book is prepared again")
        XCTAssertEqual(found.results[(try library.book(0)).id]?.matchCount, 2, "the changed book's new text is searched")
    }

    /// A store file cut short after its header (a disk that filled, a crash
    /// while it was copied) is not searched as far as it goes: it is removed,
    /// and the book is prepared again and searched whole.
    func testABookWhoseStoreFileIsCutShortIsPreparedAgain() throws {
        let markdown = "<!-- chapter: One -->\nthe fox\n\n<!-- chapter: Two -->\n" + String(repeating: "a fox ran. ", count: 400)
        let library = try makeLibrary([("Cut Short", markdown)])
        XCTAssertEqual(search("fox", TextSearchOptions(), in: library).results[(try library.book(0)).id]?.matchCount, 401)
        let file = library.store.url(for: (try library.book(0)).id)
        let size = try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(size - 100))
        try handle.close()

        let found = search("fox", TextSearchOptions(), in: library)
        XCTAssertEqual(found.tally?.booksPrepared, 1, "the book with a damaged file is prepared again")
        XCTAssertEqual(found.results[(try library.book(0)).id]?.matchCount, 401, "and searched whole")
        let again = search("fox", TextSearchOptions(), in: library)
        XCTAssertEqual(again.tally?.booksPrepared, 0, "the file made again is used")
    }

    /// On a disk with less free than the app's reserve, a search keeps no
    /// search text and works from what it parsed: the same matches as with
    /// room, every book prepared, none counted unreadable, so the status says
    /// nothing new; and the next search prepares them again (the review of
    /// November 13, finding 10).
    func testOnAFullDiskTheSearchWorksFromTheParseAndKeepsNothing() throws {
        let books = [("Full One", "the fox and the fox"), ("Full Two", "<!-- chapter: A -->\na fox\n\n<!-- chapter: B -->\nno match")]
        let roomy = try makeLibrary(books)
        let full = try makeLibrary(books, space: LibrarySearchTextSpace(reserve: 1_000_000_000, freeSpace: { _ in 10_000 }))

        let withRoom = search("fox", TextSearchOptions(), in: roomy)
        let onAFullDisk = search("fox", TextSearchOptions(), in: full)

        let tally = try XCTUnwrap(onAFullDisk.tally, "the search on a full disk did not finish")
        XCTAssertEqual(tally.booksPrepared, 2, "\(tally)")
        XCTAssertEqual(tally.booksUnreadable, 0, "a book that could not be kept was counted unreadable: \(tally)")
        XCTAssertEqual(tally.matches, 3, "\(tally)")
        for index in books.indices {
            let id = try full.book(index).id
            let roomyID = try roomy.book(index).id
            XCTAssertEqual(
                onAFullDisk.results[id]?.matches.map(\.globalOffset), withRoom.results[roomyID]?.matches.map(\.globalOffset),
                "book \(index): the matches on a full disk differ from those with room"
            )
        }
        let kept = (try? FileManager.default.contentsOfDirectory(atPath: full.store.folder.path)) ?? []
        XCTAssertEqual(kept, [], "a search text was kept on a full disk")
        XCTAssertEqual(search("fox", TextSearchOptions(), in: full).tally?.booksPrepared, 2, "the next search prepares again")
    }

    // MARK: Speed

    /// A plain search of a prepared synthetic library takes no longer than a
    /// loose limit per megabyte of text, so a change that slows the search
    /// many times over fails here rather than on the user's library. The
    /// limit is the hosted Debug build's, far above the Release app's (the
    /// research document has the user's library's numbers): on the
    /// development Mac (an M3) the Debug build measured 0.41 to 0.44 seconds a
    /// megabyte on November 13, 2026, in a full suite and alone, so a limit of
    /// 1 second leaves room for a busy Mac while a search made several times
    /// slower still fails. (The first limit, 0.25, passed only on GitHub's
    /// runner, whose `TestMachine.timeScale` widens it.)
    func testAPlainSearchKeepsToItsTimePerMegabyte() throws {
        let paragraph = String(repeating: "The garden window looked over the river at night, and \u{2019}twas quiet. ", count: 40)
        let book = (0..<20).map { "<!-- chapter: Part \($0) -->\n\(paragraph)\n\n\(paragraph)" }.joined(separator: "\n\n")
        let library = try makeLibrary((0..<32).map { ("Speed \($0)", book) })
        let megabytes = Double(library.books.count * book.utf8.count) / 1_048_576
        _ = search("zebra", TextSearchOptions(), in: library)

        var best = Double.infinity
        for _ in 0..<3 {
            let start = DispatchTime.now().uptimeNanoseconds
            let found = search("zebra", TextSearchOptions(), in: library)
            best = min(best, Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9)
            XCTAssertEqual(found.tally?.booksPrepared, 0, "the library was prepared before it was timed")
        }
        let perMegabyte = best / megabytes
        print(String(format: "PERFORMANCE: library search of %.1f MB: %.3f s, %.4f s a megabyte", megabytes, best, perMegabyte))
        XCTAssertLessThan(perMegabyte, TestMachine.allowed(1.0), "a plain search took \(best) s for \(megabytes) MB")
    }

    // MARK: Helpers

    /// A library made by the test: each book's content.md in a package of its
    /// own, a store in a folder of its own, all in the sandbox.
    private struct Library {
        let books: [LibrarySearchBook]
        let store: LibrarySearchTextStore

        /// The `index`th book, or a test failure when there is none.
        func book(_ index: Int) throws -> LibrarySearchBook {
            try XCTUnwrap(books.indices.contains(index) ? books[index] : nil, "the library has no book \(index)")
        }
    }

    /// Writes `books` as packages in a sandbox folder, with a store whose
    /// room on the disk `space` decides (the disk's own by default).
    private func makeLibrary(
        _ books: [(title: String, markdown: String)],
        space: LibrarySearchTextSpace = LibrarySearchTextSpace()
    ) throws -> Library {
        let folder = try makeSandboxDirectory("LibrarySearch")
        var made: [LibrarySearchBook] = []
        for (index, book) in books.enumerated() {
            let package = folder.appendingPathComponent("Library/Book \(index).tmb", isDirectory: true)
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            let content = package.appendingPathComponent("content.md")
            try Data(book.markdown.utf8).write(to: content)
            made.append(LibrarySearchBook(
                id: UUID(), title: book.title, author: "Test", contentURL: content, packageURL: package, isAudiobook: false
            ))
        }
        return Library(
            books: made,
            store: LibrarySearchTextStore(folder: folder.appendingPathComponent("Store", isDirectory: true), space: space)
        )
    }

    /// What one library search found: its outcome, its tally, and each
    /// book's result.
    private struct Found {
        var outcome: LibrarySearchOutcome
        var results: [UUID: LibrarySearchBookResult]
        var tally: LibrarySearchTally? {
            if case .finished(let tally) = outcome { return tally }
            return nil
        }
    }

    /// Searches `library` for `query` with `options`.
    private func search(
        _ query: String,
        _ options: TextSearchOptions,
        in library: Library,
        limits: LibrarySearchLimits? = nil,
        fileAccess: any LibrarySearchFileAccess = MaintenanceFileAccess.live
    ) -> Found {
        let results = OSAllocatedUnfairLock(initialState: [UUID: LibrarySearchBookResult]())
        let outcome = LibrarySearchEngine.search(
            query: query, options: options, in: library.books, store: library.store,
            fileAccess: fileAccess, limits: limits ?? everything,
            isCancelled: { false },
            report: { result, _ in
                if let result { results.withLock { $0[result.book.id] = result } }
            }
        )
        return Found(outcome: outcome, results: results.withLock { $0 })
    }

    /// What Search in Book finds in the book whose content.md is `markdown`.
    private func oracle(_ query: String, _ options: TextSearchOptions, markdown: String, title: String) -> [BookSearchResult] {
        oracle(query, options, in: corpus(markdown: markdown, title: title))
    }

    /// What Search in Book reads of the book whose content.md is `markdown`:
    /// the reader's chapters, parsed as the reader parses them, with its headings.
    private func corpus(markdown: String, title: String) -> BookSearchCorpus {
        let content = MarkdownCacheService.parseMultiChapterMarkdown(markdown, bookTitle: title, bookAuthor: "Test")
        return BookSearchCorpus(
            chapterTexts: content.chapters.map(\.text),
            chapterTitles: content.chapters.map(\.title),
            headings: content.allHeadings,
            bookTitle: title
        )
    }

    /// What Search in Book's engine finds in `corpus`.
    private func oracle(_ query: String, _ options: TextSearchOptions, in corpus: BookSearchCorpus) -> [BookSearchResult] {
        guard case .matches(let results, _) = (try? BookSearchEngine.search(
            query: query, options: options, in: corpus, limit: 100_000, isCancelled: { false }
        )) ?? .matches([], isTruncated: false) else { return [] }
        return results
    }
}

/// A generator of the same random numbers for the same seed (SplitMix64), so
/// a failure of the random rounds comes back on every run.
private struct LibrarySearchRandomNumbers: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
