import SwiftSoup
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Pages written for the reader-mode and web tests (FR67): none is a real
/// site's.
enum WebTestPages {
    /// The address the pages are said to come from (the string is an address, so the fallback is never used).
    static let address = URL(string: "https://news.example/harbour/the-morning-ferry") ?? URL(fileURLWithPath: "/")

    /// The article's paragraphs, each long enough for the extractor to count.
    private static func paragraphs(_ count: Int, about subject: String) -> String {
        (1...count).map {
            "<p>Paragraph \($0): \(subject) leaves the north pier at seven each morning, and the passengers who miss it wave from "
                + "the shore for a long while before they walk back up the hill to wait for the next one.</p>"
        }.joined(separator: "\n")
    }

    /// A news page: navigation, a sidebar, an article of `count` paragraphs
    /// about `subject`, comments, and a footer.
    static func article(paragraphs count: Int = 6, about subject: String = "the harbour ferry", title: String = "The Morning Ferry") -> String {
        """
        <!DOCTYPE html><html><head><title>\(title) - Harbour Gazette</title><meta name="author" content="Odile Brandt"></head>
        <body><header><nav><a href="/">Home</a> <a href="/about">About the Gazette</a> <a href="/subscribe">Subscribe now</a></nav></header>
        <aside class="sidebar"><h3>Most read</h3><ul><li><a href="/1">Storm warning for the strait</a></li><li><a href="/2">Lighthouse repairs begin</a></li></ul></aside>
        <main><article><h1>\(title)</h1><p class="byline">By Odile Brandt</p>
        \(paragraphs(count, about: subject))
        <h2>The crossing</h2><p>The crossing takes an hour in fair weather, and the captain likes neither haste nor loud talk on deck, so the passengers drink their tea quietly and watch the grey rocks of the island grow.</p>
        </article></main>
        <section class="comments"><h3>Comments</h3><p>First! Great piece.</p></section>
        <footer><p>Copyright Harbour Gazette. Cookie settings. Privacy policy.</p></footer></body></html>
        """
    }

    /// A page of links with no article in it.
    static let links = "<html><head><title>Links</title></head><body><ul><li><a href='/a'>One</a></li><li><a href='/b'>Two</a></li></ul><p>Short.</p></body></html>"
}

/// Reader mode (FR67): the article found in a page, the whole page when
/// none is found, a local HTML book unchanged on Whole page, the Reading
/// choice re-read, a feed article read by the new reader, and the two
/// fields a book keeps for it, in its row and its record.
@MainActor
final class HTMLReaderModeTests: CloudMaintenanceTestCase {

    // MARK: - Fixtures

    /// An HTML book of the library holding `html`, with its text cached as
    /// the book says it is read, in the encoding `encoding` records. It
    /// came from the listener's file, unless `source` names a web page.
    private func makeHTMLBook(
        _ title: String, html: String, reading: HTMLReading? = nil, source: WebSource? = nil,
        hash: String = UUID().uuidString, encoding: TextEncodingRecord = .unrecorded
    ) throws -> Book {
        let packageName = "\(title)-\(UUID().uuidString).tmb"
        let package = TextMouthPaths.tmbPath(folderPath: folderPath, tmbName: packageName)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let file = package.appendingPathComponent("\(title).html")
        try html.write(to: file, atomically: true, encoding: .utf8)
        var book = Book(
            title: title, format: .html, filePath: file.path, md5Hash: hash, folderPath: folderPath,
            tmbDirectoryName: packageName, sourceFilePath: source == nil ? "/Users/someone/Documents/\(title).html" : nil,
            cacheFormatVersion: "3.0.3", htmlReading: reading, webSource: source
        )
        book.textEncodingRecord = encoding
        return try commitCache(of: book)
    }

    /// The text cached for `book`: its content.md, Markdown in which every
    /// ASCII punctuation mark is escaped (`MarkdownLiteral`), so a test
    /// looks for words with punctuation in their escaped form.
    private func cachedText(of book: Book) throws -> String {
        try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
    }

    // MARK: - The Article

    /// An article is found: its text without the page's navigation,
    /// sidebar, comments, and footer, with its title and its author.
    func testAnArticleIsFoundWithoutThePagesFurniture() throws {
        let article = try XCTUnwrap(HTMLReaderMode.article(inPage: WebTestPages.article(), pageURL: WebTestPages.address))

        XCTAssertEqual(article.title, "The Morning Ferry - Harbour Gazette")
        XCTAssertEqual(article.byline, "Odile Brandt")
        for kept in ["Paragraph 1: the harbour ferry", "Paragraph 6: the harbour ferry", "<h2>The crossing</h2>", "the grey rocks of the island"] {
            XCTAssertTrue(article.contentHTML.contains(kept), kept)
        }
        for dropped in ["Subscribe now", "Most read", "Storm warning", "First! Great piece", "Cookie settings"] {
            XCTAssertFalse(article.contentHTML.contains(dropped), dropped)
        }
    }

    /// Reader mode's page: the title as a heading, where it came from, the
    /// article, and a link back, as a feed's article is written.
    func testReaderModesPageHasATitleItsSourceAndALinkBack() throws {
        let page = HTMLReaderMode.reading(of: WebTestPages.article(), as: HTMLArticleRequest(sourceURL: WebTestPages.address))

        XCTAssertTrue(page.contains("<title>The Morning Ferry - Harbour Gazette</title>"))
        XCTAssertTrue(page.contains("<meta name=\"author\" content=\"Odile Brandt\">"))
        XCTAssertTrue(page.contains("<h1>The Morning Ferry - Harbour Gazette</h1>\n<p>From news.example</p>"))
        XCTAssertTrue(page.contains("<p>Read on the web: <a href=\"https://news.example/harbour/the-morning-ferry\">news.example</a></p>"))
        XCTAssertFalse(page.contains("Most read"))

        // A page of the listener's own names no source and links nowhere.
        let local = HTMLReaderMode.reading(of: WebTestPages.article(), as: HTMLArticleRequest(sourceURL: nil))
        XCTAssertFalse(local.contains("Read on the web:"))
        XCTAssertFalse(local.contains("<p>From "))
        XCTAssertTrue(local.contains("Paragraph 6: the harbour ferry"))
    }

    /// No article found: the whole page is read, byte for byte; so is every
    /// page read without a request, and a page that can't be parsed.
    func testAPageWithoutAnArticleIsReadWhole() {
        XCTAssertNil(HTMLReaderMode.article(inPage: WebTestPages.links))
        XCTAssertEqual(HTMLReaderMode.reading(of: WebTestPages.links, as: HTMLArticleRequest(sourceURL: WebTestPages.address)), WebTestPages.links)
        XCTAssertEqual(HTMLReaderMode.reading(of: WebTestPages.article(), as: nil), WebTestPages.article())
        XCTAssertNil(HTMLReaderMode.article(inPage: ""))
        // A page with more text than the extractor is run on is read whole, and quickly.
        let long = WebTestPages.article(paragraphs: 11_000)
        XCTAssertGreaterThan(long.utf16.count, HTMLReaderMode.longestPageCharacters)
        XCTAssertNil(HTMLReaderMode.article(inPage: long))
        XCTAssertEqual(HTMLReaderMode.reading(of: long, as: HTMLArticleRequest(sourceURL: nil)), long)
        // An article shorter than the least an article holds is no article.
        let stub = "<html><body><article><h2>Night trams</h2><p>The tram climbs past the depot.</p></article></body></html>"
        XCTAssertNil(HTMLReaderMode.article(inPage: stub))
    }

    // MARK: - The Extractor's Work

    /// A page of the harbour master's log: a heading and `lines` short
    /// paragraphs, each of `words` (a phrase repeated), in one `article`,
    /// or in groups of `groupedBy` paragraphs, each group a `div` of its own.
    private func logPage(lines: Int, words: Int = 1, groupedBy group: Int? = nil) -> String {
        let phrase = String(repeating: "the tide comes in over the shingle ", count: words)
        let paragraphs = (1...lines).map { "<p>Line \($0) of the log: \(phrase)</p>" }
        let body: String
        if let group {
            body = stride(from: 0, to: lines, by: group).map { start in
                "<div>" + paragraphs[start..<min(start + group, lines)].joined() + "</div>"
            }.joined()
        } else {
            body = paragraphs.joined()
        }
        return "<html><head><title>The Harbour Log</title></head><body><article><h1>The Harbour Log</h1>\(body)</article></body></html>"
    }

    /// The extractor's work is counted over the body, element by element:
    /// its element children times its child nodes, and the bytes of text
    /// under it.
    func testTheExtractorsWorkIsCountedOverTheBody() throws {
        let document = try MarkupGuard.parse("<html><head><title>T</title></head><body><div><p>ab</p><p>cd</p></div><p>efg</p></body></html>")

        // The body: 2 children of 2 nodes over 7 bytes; the div: 2 of 2 over 4; the paragraphs: no children, over 2, 2 and 3. Five elements.
        XCTAssertEqual(
            HTMLReaderMode.ExtractorWork(of: document),
            HTMLReaderMode.ExtractorWork(siblingSteps: 2 * 2 + 2 * 2, nestedTextBytes: 7 + 4 + 2 + 2 + 3, elements: 5)
        )
        XCTAssertEqual(
            HTMLReaderMode.ExtractorWork(of: try MarkupGuard.parse("")), HTMLReaderMode.ExtractorWork(siblingSteps: 0, nestedTextBytes: 0, elements: 1)
        )
        let most = HTMLReaderMode.ExtractorWork(
            siblingSteps: HTMLReaderMode.mostSiblingSteps, nestedTextBytes: HTMLReaderMode.mostNestedTextBytes, elements: HTMLReaderMode.mostElements
        )
        XCTAssertTrue(most.fitsTheExtractor)
        let measures: [(String, WritableKeyPath<HTMLReaderMode.ExtractorWork, Int>)] = [
            ("sibling steps", \.siblingSteps), ("nested text", \.nestedTextBytes), ("elements", \.elements),
        ]
        for (name, past) in measures {
            var over = most
            over[keyPath: past] += 1
            XCTAssertFalse(over.fitsTheExtractor, "one past the most \(name)")
        }
    }

    /// A search the listener asked for may do as much more work as its
    /// pages may be longer: each measure two and a half times the most a
    /// search on its own may do, and no more.
    func testTheWorkLimitsGrowWithTheLengthSearched() {
        let automatic = HTMLReaderMode.longestPageCharacters
        let chosen = HTMLReaderMode.longestChosenPageCharacters
        XCTAssertEqual(chosen * 2, automatic * 5)
        let most = HTMLReaderMode.ExtractorWork(
            siblingSteps: HTMLReaderMode.mostSiblingSteps * 5 / 2, nestedTextBytes: HTMLReaderMode.mostNestedTextBytes * 5 / 2,
            elements: HTMLReaderMode.mostElements * 5 / 2
        )
        XCTAssertTrue(most.fits(pagesUpTo: chosen))
        XCTAssertFalse(most.fitsTheExtractor)
        let measures: [(String, WritableKeyPath<HTMLReaderMode.ExtractorWork, Int>)] = [
            ("sibling steps", \.siblingSteps), ("nested text", \.nestedTextBytes), ("elements", \.elements),
        ]
        for (name, past) in measures {
            var over = most
            over[keyPath: past] += 1
            XCTAssertFalse(over.fits(pagesUpTo: chosen), "one past the most \(name) of a long search")
        }
    }

    /// A page longer than reader mode searches on its own is searched when
    /// the listener asked for it (FU23), up to `longestChosenPageCharacters`:
    /// the article of a file of their own that they set to Article only.
    func testALongPageIsSearchedWhenTheListenerAskedForIt() throws {
        let sentence = "The tide comes in over the shingle at noon, and goes out again by six, as it has every day of the log. "
        func page(characters: Int) -> String {
            "<html><head><title>The Long Log</title></head><body><article><h1>The Long Log</h1><p>"
                + String(repeating: sentence, count: characters / sentence.count + 1) + "The last line.</p></article></body></html>"
        }
        let long = page(characters: HTMLReaderMode.longestPageCharacters + 100_000)

        XCTAssertNil(HTMLReaderMode.article(inPage: long))
        XCTAssertEqual(HTMLReaderMode.reading(of: long, as: HTMLArticleRequest(sourceURL: nil)), long)
        let found = try XCTUnwrap(HTMLReaderMode.article(inPage: long, searchingLongPages: true))
        XCTAssertTrue(found.contentHTML.contains("The last line."))
        // The finder's own wrapper, which the page itself does not hold.
        let read = HTMLReaderMode.reading(of: long, as: HTMLArticleRequest(sourceURL: nil, searchesLongPages: true))
        XCTAssertTrue(read.contains("<div id=\"readability-page-1\""), String(read.prefix(300)))

        // Past the most it ever searches, the page is read whole, unsearched.
        let tooLong = page(characters: HTMLReaderMode.longestChosenPageCharacters + 100_000)
        XCTAssertNil(HTMLReaderMode.article(inPage: tooLong, searchingLongPages: true))
    }

    /// Only a file of the listener's own asks for the long search: a page
    /// added from the web keeps the length reader mode searches on its own,
    /// as Add from URL… set it to Article only, not the listener.
    func testOnlyAFileOfTheListenersOwnAsksForTheLongSearch() {
        func book(source: WebSource?, reading: HTMLReading?) -> Book {
            Book(title: "A", format: .html, filePath: "/Users/reader/a.html", md5Hash: "a", htmlReading: reading, webSource: source)
        }
        XCTAssertEqual(book(source: nil, reading: .article).htmlArticleRequest, HTMLArticleRequest(sourceURL: nil, searchesLongPages: true))
        XCTAssertEqual(
            book(source: WebSource(address: WebTestPages.address), reading: .article).htmlArticleRequest,
            HTMLArticleRequest(sourceURL: WebTestPages.address, searchesLongPages: false)
        )
        XCTAssertNil(book(source: nil, reading: .wholePage).htmlArticleRequest)
        XCTAssertNil(book(source: nil, reading: nil).htmlArticleRequest)

        // A page out of an archive is the listener's own file too. The
        // archive's address would stand as the page's, at the article's end.
        var archive = WebSource(address: WebTestPages.address)
        archive.archiveMember = ["Harbour/ferry.html"]
        XCTAssertEqual(book(source: archive, reading: .article).htmlArticleRequest, HTMLArticleRequest(sourceURL: nil, searchesLongPages: true))
    }

    /// A page of many short paragraphs side by side reads as an article
    /// (FU23): until the extractor's walk across them was fixed, 1,200 were
    /// past what it could be set, and the page was read whole.
    func testManyShortParagraphsSideBySideReadAsAnArticle() throws {
        let page = logPage(lines: 1_200)
        let work = HTMLReaderMode.ExtractorWork(of: try MarkupGuard.parse(page))
        XCTAssertTrue(work.fitsTheExtractor, "\(work)")

        let article = try XCTUnwrap(HTMLReaderMode.article(inPage: page), "\(work)")
        XCTAssertTrue(article.contentHTML.contains("Line 1 of the log"))
        XCTAssertTrue(article.contentHTML.contains("Line 1200 of the log"))
    }

    /// So many nodes side by side under one parent that taking them out one
    /// by one could cost a second, on a page far under the most text the
    /// extractor is run on, are read whole, and at once.
    func testFarTooManyNodesUnderOneParentAreReadWhole() throws {
        // Twenty paragraphs long enough to look like an article, then 32,000 lines of a few characters.
        let lines = (1...32_000).map { "<p>Line \($0).</p>" }.joined()
        let page = logPage(lines: 20, words: 10).replacingOccurrences(of: "</article>", with: lines + "</article>")
        let document = try MarkupGuard.parse(page)
        XCTAssertTrue(ReaderArticle.looksLikeAnArticle(document))
        let text = try XCTUnwrap(document.body()?.text())
        let work = HTMLReaderMode.ExtractorWork(of: document)
        XCTAssertLessThan(text.utf16.count, HTMLReaderMode.longestPageCharacters)
        XCTAssertLessThanOrEqual(work.elements, HTMLReaderMode.mostElements, "\(work)")
        XCTAssertGreaterThan(work.siblingSteps, HTMLReaderMode.mostSiblingSteps, "\(work)")

        XCTAssertNil(HTMLReaderMode.article(inPage: page))
        XCTAssertEqual(HTMLReaderMode.reading(of: page, as: HTMLArticleRequest(sourceURL: WebTestPages.address)), page)
    }

    /// Text wrapped so deep that the extractor would read it again for each
    /// of ninety wrappers, too much in all though every other limit is kept,
    /// is read whole; the same text under no wrapper reads as an article.
    func testTextUnderTooManyWrappersIsReadWhole() throws {
        let plain = logPage(lines: 1_000, words: 10)
        let wrappers = 90
        let wrapped = plain.replacingOccurrences(of: "<article>", with: "<article>" + String(repeating: "<div>", count: wrappers))
            .replacingOccurrences(of: "</article>", with: String(repeating: "</div>", count: wrappers) + "</article>")
        let document = try MarkupGuard.parse(wrapped)
        XCTAssertTrue(ReaderArticle.looksLikeAnArticle(document))
        let text = try XCTUnwrap(document.body()?.text())
        let work = HTMLReaderMode.ExtractorWork(of: document)
        XCTAssertLessThan(text.utf16.count, HTMLReaderMode.longestPageCharacters)
        XCTAssertLessThanOrEqual(work.siblingSteps, HTMLReaderMode.mostSiblingSteps, "\(work)")
        XCTAssertGreaterThan(work.nestedTextBytes, HTMLReaderMode.mostNestedTextBytes, "\(work)")

        XCTAssertNil(HTMLReaderMode.article(inPage: wrapped))
        XCTAssertNotNil(HTMLReaderMode.article(inPage: plain))
    }

    /// The same short paragraphs in groups, as pages are written, are well
    /// within every limit, and read as an article.
    func testTheSameParagraphsInGroupsReadAsAnArticle() throws {
        let page = logPage(lines: 1_200, groupedBy: 20)
        let work = HTMLReaderMode.ExtractorWork(of: try MarkupGuard.parse(page))
        XCTAssertTrue(work.fitsTheExtractor, "\(work)")

        let article = try XCTUnwrap(HTMLReaderMode.article(inPage: page), "\(work)")
        XCTAssertTrue(article.contentHTML.contains("Line 1 of the log"))
        XCTAssertTrue(article.contentHTML.contains("Line 1200 of the log"))
    }

    /// A page that does not look like one that holds an article is not
    /// searched for one, however much markup it holds.
    func testAPageThatDoesNotLookLikeAnArticleIsNotSearched() throws {
        let links = (1...400).map { "<li><a href='/\($0)'>Notice \($0)</a></li>" }.joined()
        let page = "<html><head><title>Notices</title></head><body><ul>\(links)</ul></body></html>"
        XCTAssertFalse(ReaderArticle.looksLikeAnArticle(try MarkupGuard.parse(page)))
        XCTAssertNil(HTMLReaderMode.article(inPage: page))
        // A page that holds one does, and what the search reports agrees.
        let document = try MarkupGuard.parse(WebTestPages.article())
        XCTAssertTrue(ReaderArticle.looksLikeAnArticle(document))
        XCTAssertEqual(ReaderArticle.extract(from: document)?.isProbablyReaderable, true)
    }

    // MARK: - Books

    /// A local HTML book records no reading and is read whole, exactly as
    /// before: the direct parser and the cache both read the whole page.
    func testALocalHTMLBookIsReadWholeAsBefore() throws {
        let book = try makeHTMLBook("Gazette", html: WebTestPages.article())

        XCTAssertNil(book.htmlReading)
        XCTAssertEqual(book.standingHTMLReading, .wholePage)
        XCTAssertNil(book.htmlArticleRequest)
        XCTAssertTrue(book.offersHTMLReadingChoice)
        let cached = try cachedText(of: book)
        XCTAssertTrue(cached.contains("Most read"))
        XCTAssertTrue(cached.contains(MarkdownLiteral.escaped("First! Great piece.")))
        let parsed = try BookParser.parse(url: book.bookFileURL, format: .html)
        XCTAssertTrue(parsed.chapters.map(\.text).joined().contains("Most read"))
    }

    /// A book set to Article only is read as its article by both readers,
    /// naming the web address it came from.
    func testABookSetToArticleIsReadAsItsArticleByBothReaders() throws {
        let book = try makeHTMLBook("Gazette", html: WebTestPages.article(), reading: .article, source: WebSource(address: WebTestPages.address))

        XCTAssertEqual(book.htmlArticleRequest, HTMLArticleRequest(sourceURL: WebTestPages.address))
        let cached = try cachedText(of: book)
        XCTAssertTrue(cached.contains("# " + MarkdownLiteral.escaped("The Morning Ferry - Harbour Gazette")), String(cached.prefix(200)))
        XCTAssertTrue(cached.contains(MarkdownLiteral.escaped("From news.example")))
        XCTAssertTrue(cached.contains(MarkdownLiteral.escaped("Paragraph 6: the harbour ferry")))
        XCTAssertFalse(cached.contains("Most read"))
        XCTAssertFalse(cached.contains("Cookie settings"))
        let parsed = try BookParser.parse(url: book.bookFileURL, format: .html, htmlArticle: book.htmlArticleRequest)
        let text = parsed.chapters.map(\.text).joined()
        XCTAssertTrue(text.contains("Paragraph 6: the harbour ferry"))
        XCTAssertFalse(text.contains("Most read"))
        XCTAssertEqual(parsed.title, "The Morning Ferry - Harbour Gazette")
    }

    /// Only an HTML book or a web archive of the library's own is offered
    /// the choice, and only they make a request.
    func testOnlyHTMLBooksOfTheLibraryAreOfferedTheChoice() {
        func book(_ format: BookFormat, feedLink: FeedBookLink? = nil) -> Book {
            Book(title: "A", format: format, filePath: "/Users/reader/a", md5Hash: "a", feedLink: feedLink, htmlReading: .article)
        }
        XCTAssertTrue(TextRereadChoice.htmlReading(.article).isOffered(to: book(.html)))
        XCTAssertTrue(TextRereadChoice.htmlReading(.wholePage).isOffered(to: book(.webarchive)))
        XCTAssertFalse(TextRereadChoice.htmlReading(.article).isOffered(to: book(.txt)))
        XCTAssertFalse(TextRereadChoice.htmlReading(.article).isOffered(to: book(.epub)))
        XCTAssertFalse(TextRereadChoice.htmlReading(.article).isOffered(to: book(.html, feedLink: FeedBookLink(feedID: UUID(), itemID: "x"))))
        XCTAssertNil(book(.txt).htmlArticleRequest)
        XCTAssertNotNil(book(.webarchive).htmlArticleRequest)
    }

    // MARK: - The Reading Choice Re-read

    /// Choosing Article only reads the book's file again as its article,
    /// records the choice in the row and the record, and says so; choosing
    /// Whole page brings the whole page back.
    func testTheReadingChoiceReadsTheBookAgain() async throws {
        // A title of this run's own, so the log line the choice writes is
        // this run's: the train runs a new test three times, and the log
        // keeps the lines of the runs before.
        let title = "Gazette \(UUID().uuidString.prefix(8))"
        let book = try makeHTMLBook(title, html: WebTestPages.article())
        let model = makeModel(with: [book])
        var announced: [String] = []
        let previous = VoiceOverAnnouncer.poster
        VoiceOverAnnouncer.poster = { announcement, _ in announced.append(announcement.message) }
        defer { VoiceOverAnnouncer.poster = previous }

        let toArticle = await model.readTextAgain(bookID: book.id, choosing: .htmlReading(.article))

        XCTAssertTrue(toArticle.succeeded, String(describing: toArticle))
        let article = try cachedText(of: book)
        XCTAssertTrue(article.contains(MarkdownLiteral.escaped("Paragraph 6: the harbour ferry")))
        XCTAssertFalse(article.contains("Most read"))
        XCTAssertEqual(model.bookByID(book.id)?.htmlReading, .article)
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.htmlReading, .article)
        XCTAssertTrue(announced.contains { $0.contains("Article only") }, "\(announced)")
        XCTAssertEqual(debugLogLines(containing: "HTML_READING_CHANGED: \(title): read again as article").count, 1)

        let toWhole = await model.readTextAgain(bookID: book.id, choosing: .htmlReading(.wholePage))

        XCTAssertTrue(toWhole.succeeded, String(describing: toWhole))
        XCTAssertTrue(try cachedText(of: book).contains("Most read"))
        XCTAssertEqual(model.bookByID(book.id)?.htmlReading, .wholePage)
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.htmlReading, .wholePage)
    }

    /// The copy that replaces a page set to Article only is read so too, also
    /// together with an encoding chosen for the page, though its import read
    /// it whole. A replacement that doesn't go ahead leaves it as imported.
    func testReplaceExistingKeepsHowThePageIsRead() throws {
        for encoding in [TextEncodingRecord.unrecorded, TextEncodingRecord(identifier: "windows-1252", source: .chosen)] {
            // The same bytes, which a choice of encoding is about.
            let hash = UUID().uuidString
            let existing = try makeHTMLBook("Gazette", html: WebTestPages.article(), reading: .article, hash: hash, encoding: encoding)
            let copy = try makeHTMLBook("Gazette Again", html: WebTestPages.article(), hash: hash)
            XCTAssertTrue(try cachedText(of: copy).contains("Most read"), "the import must read the whole page, or this proves nothing")

            let replacement = try DuplicateReplacement.prepare(replacing: existing, with: copy)

            XCTAssertEqual(replacement.book.htmlReading, .article)
            XCTAssertEqual(replacement.book.textEncodingRecord.isChosen, encoding.isChosen)
            XCTAssertEqual(try BookInfo.load(from: replacement.movedTo).metadata.htmlReading, .article)
            XCTAssertFalse(try cachedText(of: replacement.book).contains("Most read"))

            replacement.undo()
            XCTAssertNil(try BookInfo.load(from: copy.tmbDirectory).metadata.htmlReading)
            XCTAssertTrue(try cachedText(of: copy).contains("Most read"))
        }
    }

    /// A page without an article set to Article only is read whole, and
    /// the pop-up's model says so; a page with one says nothing.
    func testThePopUpSaysWhenNoArticleIsFound() async throws {
        let links = try makeHTMLBook("Links", html: WebTestPages.links, reading: .article)
        let gazette = try makeHTMLBook("Gazette", html: WebTestPages.article(), reading: .article)
        let model = makeModel(with: [links, gazette])

        XCTAssertTrue(try cachedText(of: links).contains(MarkdownLiteral.escaped("Short.")))
        let withoutArticle = HTMLReadingChoiceModel(book: links, library: model)
        await withoutArticle.load()
        XCTAssertEqual(withoutArticle.selection, .article)
        XCTAssertTrue(withoutArticle.showsNoArticleNote)
        XCTAssertEqual(HTMLReadingWording.noArticleNote, "No article was found in this page, so the whole page is read.")

        let withArticle = HTMLReadingChoiceModel(book: gazette, library: model)
        await withArticle.load()
        XCTAssertFalse(withArticle.showsNoArticleNote)
        XCTAssertEqual(withArticle.items.map(withArticle.name(of:)), ["Article only", "Whole page"])
        XCTAssertEqual(withArticle.confirmTitle(for: .wholePage), "Read “Gazette” again as Whole page?")
    }

    // MARK: - Feed Articles (question 18)

    /// A feed article's page is read by reader mode: a page built of plain
    /// divisions, which the old rule read whole, loses its furniture; a page
    /// too short for the extractor keeps the old rule's article element.
    func testAFeedArticleIsReadByReaderMode() throws {
        let divisions = WebTestPages.article()
            .replacingOccurrences(of: "<main><article>", with: "<div class=\"story\">")
            .replacingOccurrences(of: "</article></main>", with: "</div>")
        let readable = try XCTUnwrap(FeedEpisodeImporter.readablePart(ofPage: divisions, pageURL: WebTestPages.address))
        XCTAssertTrue(readable.contains("Paragraph 6: the harbour ferry"))
        XCTAssertFalse(readable.contains("Most read"), "the sidebar was read")
        XCTAssertFalse(readable.contains("First! Great piece"), "the comments were read")

        let short = "<html><body><nav>Home</nav><article><h2>Night trams</h2><p>The tram climbs past the depot.</p></article></body></html>"
        XCTAssertEqual(FeedEpisodeImporter.readablePart(ofPage: short), "<h2>Night trams</h2><p>The tram climbs past the depot.</p>")
    }

    /// Where reader mode finds no article, the page's own part is written out
    /// as it stands: a word divided by tags stays one, and what stood apart
    /// still does (B371).
    func testAWordDividedByTagsStaysWholeInAFeedsArticle() throws {
        let words = "<div><b>T</b>he <i>fer</i>ry leaves.</div><div>It is late.</div>"
        for page in ["<article>\(words)</article>", "<main>\(words)</main>", words] {
            let readable = try XCTUnwrap(FeedEpisodeImporter.readablePart(ofPage: "<html><body>\(page)</body></html>"))
            let read = try XCTUnwrap(FeedTextConverter.read(html: readable))
            XCTAssertEqual(read.plainText, "The ferry leaves.\n\nIt is late.", page)
        }
    }

    // MARK: - The Row and the Record

    /// The JSON a library row of `book` is written as.
    private func row(of book: Book) throws -> [String: Any] {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(book)) as? [String: Any])
    }

    /// The book a library row's JSON decodes as.
    private func decoded(_ row: [String: Any]) throws -> Book {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Book.self, from: JSONSerialization.data(withJSONObject: row))
    }

    /// The ID of the book `webBook()` makes, the same at each call.
    private static let webBookID = UUID()

    /// A book added from the web, as its row holds it: the same book at
    /// each call, its ID fixed and its dates on whole seconds, as a row
    /// keeps them, so its row reads back equal.
    private func webBook() -> Book {
        var source = WebSource(address: WebTestPages.address)
        source.etag = "W/\"v7\""
        source.lastModified = "Sat, 28 Nov 2026 10:00:00 GMT"
        source.digest = "abc123"
        source.lastChecked = Date(timeIntervalSince1970: 1_796_000_000)
        source.lastProblem = "The server says nothing is at that address (error 404)."
        return Book(
            id: Self.webBookID, title: "Gazette", format: .html, filePath: "/Users/reader/Gazette.html", md5Hash: "web-fixture",
            dateAdded: Date(timeIntervalSince1970: 1_795_000_000), tmbDirectoryName: "Gazette.tmb", htmlReading: .article,
            webSource: source
        )
    }

    /// The row writes both fields only when they are set, and reads them
    /// back; a later TextMouth's keys in the web record are kept; a damaged
    /// value of either reads as none and the rest of the book stays.
    func testTheRowKeepsTheReadingAndTheWebRecord() throws {
        let written = try row(of: webBook())
        XCTAssertEqual(written["htmlReading"] as? String, "article")
        let source = try XCTUnwrap(written["webSource"] as? [String: Any])
        XCTAssertEqual(source["address"] as? String, "https://news.example/harbour/the-morning-ferry")
        XCTAssertEqual(source["etag"] as? String, "W/\"v7\"")
        XCTAssertNil(source["finalAddress"], "a key with nothing to say was written")
        XCTAssertEqual(try decoded(written), webBook())

        let plain = try row(of: Book(title: "Plain", format: .html, filePath: "/Users/reader/p.html", md5Hash: "p"))
        XCTAssertNil(plain["htmlReading"])
        XCTAssertNil(plain["webSource"])

        // Phase 2's reload interval (FR69) is a key this version knows, and comes back as it was; a later
        // phase's keys, as a later TextMouth writes them, come back as they were too.
        var later = written
        var laterSource = source
        laterSource["reload"] = 6
        laterSource["shareSheet"] = ["everyHours": 6]
        laterSource["runsScripts"] = true
        later["webSource"] = laterSource
        let kept = try row(of: try decoded(later))
        let keptSource = try XCTUnwrap(kept["webSource"] as? [String: Any])
        XCTAssertEqual(keptSource["runsScripts"] as? Bool, true)
        XCTAssertEqual(keptSource["reload"] as? Int, 6)
        XCTAssertEqual((keptSource["shareSheet"] as? [String: Any])?["everyHours"] as? Int, 6)
        XCTAssertEqual(try decoded(later).webSource?.reloadHours, 6)

        var damaged = written
        damaged["htmlReading"] = "aloud"
        damaged["webSource"] = ["etag": "no address"]
        let repaired = try decoded(damaged)
        XCTAssertNil(repaired.htmlReading)
        XCTAssertNil(repaired.webSource)
        XCTAssertEqual(repaired.title, "Gazette")
    }

    /// The record keeps both fields, and a row that lost them never erases
    /// them from it; a row rebuilt from the record takes them back.
    func testTheRecordKeepsTheReadingAndTheWebRecord() throws {
        let book = webBook()
        let info = book.makeBookInfo()
        XCTAssertEqual(info.metadata.htmlReading, .article)
        XCTAssertEqual(info.metadata.webSource, book.webSource)

        var lost = book
        lost.htmlReading = nil
        lost.webSource = nil
        let stored = StoredBookRecord(info: info, keepsContentIndex: true)
        let rewritten = lost.bookInfo(replacing: stored, contentIndex: nil).metadata
        XCTAssertEqual(rewritten.htmlReading, .article)
        XCTAssertEqual(rewritten.webSource, book.webSource)

        let rebuilt = Book(record: info, filePath: book.filePath, folderPath: "", tmbDirectoryName: book.tmbDirectoryName)
        XCTAssertEqual(rebuilt.htmlReading, .article)
        XCTAssertEqual(rebuilt.webSource, book.webSource)
    }

    /// Remove from Library Only keeps both fields in its marker, so a page
    /// added back is read as it was and can still be reloaded; only an HTML
    /// book or a web archive takes the reading. A marker of an older
    /// TextMouth, or one whose fields can't be read, still reads, with neither.
    func testTheRemovalMarkerKeepsTheReadingAndTheWebRecord() throws {
        let book = webBook()
        let folder = try makeSandboxDirectory("Removal Marker")
        for (name, format, reading) in [("Gazette.html", BookFormat.html, HTMLReading?.some(.article)), ("Gazette.txt", .txt, nil)] {
            let package = folder.appendingPathComponent("\(name).tmb", isDirectory: true)
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            try WebTestPages.article().write(to: package.appendingPathComponent(name), atomically: true, encoding: .utf8)
            try RemovedFromLibraryMarker(book: book).write(into: package)

            let marker = try RemovedFromLibraryMarker.read(in: package)
            XCTAssertEqual(marker.htmlReading, .article, name)
            XCTAssertEqual(marker.webSource, book.webSource, name)
            let rebuilt = try FileImportService.reconstructedBook(inPackage: package, marker: marker, folderPath: "", dateAdded: Date())
            XCTAssertEqual(rebuilt.format, format, name)
            XCTAssertEqual(rebuilt.htmlReading, reading, name)
            XCTAssertEqual(rebuilt.webSource, book.webSource, name)
        }

        let package = folder.appendingPathComponent("Gazette.html.tmb", isDirectory: true)
        let url = TextMouthPaths.removedFromLibraryMarkerPath(in: package)
        let unreadable: [String: Any] = ["htmlReading": "aloud", "webSource": ["etag": "no address"]]
        for fields in [[:], unreadable] {
            var written = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            written["htmlReading"] = fields["htmlReading"]
            written["webSource"] = fields["webSource"]
            try JSONSerialization.data(withJSONObject: written).write(to: url)
            let older = try RemovedFromLibraryMarker.read(in: package)
            XCTAssertEqual(older.bookID, book.id, "\(fields)")
            XCTAssertNil(older.htmlReading, "\(fields)")
            XCTAssertNil(older.webSource, "\(fields)")
        }
    }
}
