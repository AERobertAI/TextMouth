import SwiftSoup
import WebKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

// MARK: - A Book with Documents of Its Own

/// A small EPUB the tests of a book's own document (FR78's phase 5) share:
/// a blank first document, which makes no chapter, then two chapters with
/// a style sheet, a picture, a table, a footnote, a link to the other
/// chapter, a web link, and pictures the page must never load.
enum FormattedOwnBookFixtures {
    /// A PNG picture of one pixel.
    static let dot = Data(
        base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
    ) ?? Data()

    /// The book's style sheet: it hides one paragraph and colors another.
    static let styleSheet = ".gone{display:none} .lead{color:rgb(1, 2, 3)}"

    /// An XHTML document titled `title` whose body is `body`.
    static func xhtml(_ title: String, _ body: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
        <head><title>\(title)</title><link rel="stylesheet" href="css/book.css"/></head>
        <body>\(body)</body>
        </html>
        """
    }

    /// The first chapter's body.
    static let firstBody = """
    <h1 id="top">Harbour Lights</h1>
    <p class="lead">The ferry left at dawn<a epub:type="noteref" href="#fn1" id="ref1">1</a> and nobody waved.</p>
    <p>All morning the crossing was calm, and the passengers stood along the rail counting the grey seals \
    that slept on the sandbank beside the outer marker. Nobody spoke of the weather, which was fine.</p>
    <p class="gone">These hidden words are spoken.</p>
    <p><img id="plain" src="images/dot.png"/> <img id="described" src="images/dot.png" alt="A gull on a post"/></p>
    <p><img id="remote" src="https://example.invalid/x.png" onerror="document.title = 'RAN'"/>\
    <img id="outside" src="../../outside.png"/><img id="other" src="textmouth-other://probe/x.png"/></p>
    <script>document.title = 'RAN';</script>
    <table><tr><th>Port</th><th>Tide</th></tr><tr><td>Northquay</td><td>High at noon</td></tr></table>
    <p>See <a id="next" href="ch2.xhtml#deck">the second chapter</a> or <a id="web" href="https://example.com/tides">the \
    tide tables</a> for more.</p>
    <aside epub:type="footnote" id="fn1"><p>A note about the ferry and its timetable.</p></aside>
    """

    /// The second chapter's body.
    static let secondBody = """
    <h1>Second Deck</h1>
    <p>Below the bridge a narrow stair led down to the second deck, where the benches were bolted to the floor.</p>
    <p id="deck">The deck was wet with spray and smelled of diesel and oranges.</p>
    <p>A steward carried cups of tea along the row without spilling one.</p>
    """

    /// Writes the EPUB into `folder`. For an older reader's incomplete map,
    /// the second chapter can be the text alternative of the picture.
    static func makeEPUB(in folder: URL, secondIsFallback: Bool = false) throws -> URL {
        let alternative = secondIsFallback ? " fallback=\"ch2\"" : ""
        let second = secondIsFallback ? "dot" : "ch2"
        let package = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:identifier id="id">urn:uuid:\(UUID().uuidString)</dc:identifier>
        <dc:title>Harbour Lights</dc:title><dc:language>en</dc:language>
        </metadata>
        <manifest>
        <item id="cover" href="cover.xhtml" media-type="application/xhtml+xml"/>
        <item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
        <item id="ch2" href="ch2.xhtml" media-type="application/xhtml+xml"/>
        <item id="css" href="css/book.css" media-type="text/css"/>
        <item id="dot" href="images/dot.png" media-type="image/png"\(alternative)/>
        </manifest>
        <spine><itemref idref="cover"/><itemref idref="ch1"/><itemref idref="\(second)"/></spine>
        </package>
        """
        let container = """
        <?xml version="1.0"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
        <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
        </container>
        """
        let zip = try makeTemporaryZip(prefix: "TextMouthOwnMarkup", orderedEntries: [
            TestZIPEntry("mimetype", Data("application/epub+zip".utf8)),
            TestZIPEntry("META-INF/container.xml", Data(container.utf8)),
            TestZIPEntry("OEBPS/content.opf", Data(package.utf8)),
            TestZIPEntry("OEBPS/cover.xhtml", Data(xhtml("Cover", "<p> </p>").utf8)),
            TestZIPEntry("OEBPS/ch1.xhtml", Data(xhtml("Harbour Lights", firstBody).utf8)),
            TestZIPEntry("OEBPS/ch2.xhtml", Data(xhtml("Second Deck", secondBody).utf8)),
            TestZIPEntry("OEBPS/css/book.css", Data(styleSheet.utf8)),
            TestZIPEntry("OEBPS/images/dot.png", dot),
            TestZIPEntry("OEBPS/sound.mp3", Data("not audio".utf8)),
        ])
        let epub = folder.appendingPathComponent("book.epub")
        try FileManager.default.moveItem(at: zip, to: epub)
        return epub
    }

    /// The elements whose text stands inside a line, for `page(ofHTML:)`.
    private static let inlineTags: Set<String> = [
        "a", "abbr", "b", "bdi", "bdo", "big", "br", "cite", "code", "del", "dfn", "em", "font", "i", "img", "ins",
        "kbd", "label", "mark", "math", "mi", "mn", "mo", "mrow", "q", "s", "samp", "small", "span", "strike",
        "ruby", "rb", "strong", "sub", "sup", "svg", "time", "tt", "u", "var",
    ]

    /// The elements whose text is never read.
    private static let unreadTags = PublicationSemantics.unreadTags.union(["head", "title"])

    /// The text nodes of `html` with a letter or a digit, each with a
    /// number for the nearest element around it that is not set inside a
    /// line: what the page's script collects in a web view, read here with
    /// the HTML parser instead, so the alignment of a real book is tested
    /// without one.
    static func page(ofHTML html: String) throws -> FormattedTextAlignment.Page {
        let document = try MarkupGuard.parse(html)
        var page = FormattedTextAlignment.Page(texts: [], blocks: [])
        var nextBlock = 1
        // Depth first, in document order, on a stack of the test's own.
        var pending: [(node: Node, block: Int)] = [(document.body() ?? document, 0)]
        while let (node, block) = pending.popLast() {
            if let text = node as? TextNode {
                let words = text.getWholeText()
                if words.unicodeScalars.contains(where: { FineWords.kind(of: $0) != .other }) {
                    page.texts.append(words)
                    page.blocks.append(block)
                }
            } else if let element = node as? Element {
                let tag = element.tagName().lowercased()
                guard !unreadTags.contains(tag) else { continue }
                var own = block
                if !inlineTags.contains(tag) {
                    own = nextBlock
                    nextBlock += 1
                }
                for child in element.getChildNodes().reversed() {
                    pending.append((child, own))
                }
            }
        }
        return page
    }
}

// MARK: - The Tests

/// A book's own files for the formatted Book content (FR78's phase 5),
/// including which document each chapter was read from, the map
/// kept in the Caches folder, the files as they are served, the files that
/// are never served (outside the book, beside a one-file book, audio), and
/// how the documents of the books in `TestData/` line up with their
/// reading text.
final class FormattedBookSourceTests: XCTestCase {
    private typealias Fixtures = FormattedOwnBookFixtures

    /// A cache of maps in a folder of this test's own.
    private func mapCache() throws -> FormattedDocumentMapCache {
        FormattedDocumentMapCache(folder: try makeSandboxDirectory("FormattedMaps"))
    }

    /// The error `body` throws as a refusal, or nil when it throws none or
    /// another.
    private func refusal(_ body: () async throws -> FormattedBookFiles.Resource) async -> FormattedBookFiles.Refusal? {
        do {
            _ = try await body()
            return nil
        } catch {
            return error as? FormattedBookFiles.Refusal
        }
    }

    // MARK: - A Document in WebKit

    /// The publisher's viewport still follows ours, so it can set the
    /// layout, but it cannot take away pinch zoom on the iPhone (FU55).
    @MainActor
    func testABookCannotTurnOffPinchZoom() async throws {
        let page = FormattedTextPage(rules: nil)
        defer { page.takeDown() }
        let publisher = "width=640, user-scalable=no, maximum-scale=1"
        try await load("""
            <html><head><meta name="viewport" content="\(publisher)"></head>
            <body><p>The path crosses the bridge.</p></body></html>
            """, reading: "The path crosses the bridge.", in: page)
        let viewports = await page.script("""
            return Array.from(document.querySelectorAll('meta[name=viewport]'), m => m.getAttribute('content'));
            """) as? [String]
        XCTAssertEqual(viewports, [FormattedTextScript.viewport, publisher])
        #if os(iOS)
        XCTAssertTrue(page.webView.configuration.ignoresViewportScaleLimits)
        #endif
    }

    /// Serve one book through the app's handler and ready its page. The
    /// answer is nil where the script refuses it.
    @MainActor
    private func prepare(
        _ html: String, in page: FormattedTextPage, styled: Bool = true, language: String = ""
    ) async throws -> [String: Any]? {
        let file = try makeSandboxDirectory("OwnHTML").appendingPathComponent("book.html")
        try Data(html.utf8).write(to: file)
        page.handler.files = FormattedBookFiles(source: FormattedBookSource(kind: .htmlFile, fileURL: file), maps: try mapCache())
        page.handler.documentPath = file.lastPathComponent
        page.handler.usesBookStyle = styled
        let url = try XCTUnwrap(FormattedBookSource.url(forPath: file.lastPathComponent))
        let isLoaded = await page.load(at: url)
        XCTAssertTrue(isLoaded, "The book's page did not load")
        return await page.script("return textmouth.prepare(options)", ["options": [
            "style": styled, "css": FormattedTextScript.ownStyleSheet(usesBookStyle: styled),
            "name": "Reading", "language": language, "ourLanguage": "en", "picture": "Picture", "footnote": "Note %@"
        ]]) as? [String: Any]
    }

    /// Ready a book's page and line up its actual DOM with the spoken
    /// chapter, on both platforms (FU55).
    @MainActor
    private func load(
        _ html: String, reading text: String, in page: FormattedTextPage, styled: Bool = true,
        language: String = "", following: [String] = [], window: Range<Int>? = nil
    ) async throws {
        let prepared = try await prepare(html, in: page, styled: styled, language: language)
        let texts = try XCTUnwrap(prepared?["texts"] as? [String])
        let blocks = try XCTUnwrap(prepared?["blocks"] as? [Int])
        let aligned = FormattedTextAlignment.align(chapter: 0, of: [text] + following, page: .init(texts: texts, blocks: blocks))
        XCTAssertTrue(aligned.isGood)
        let shown = window ?? 0..<text.utf16.count
        let part = aligned.part(in: shown)
        XCTAssertFalse(part.blocks.isEmpty)
        let result = await page.script("return textmouth.setupAligned(words, map, length, trims, edges, {})", [
            "words": part.words, "map": part.blockMap, "length": part.pageLength,
            "trims": !following.isEmpty, "edges": aligned.edges(of: shown)
        ]) as? [String: Any]
        XCTAssertEqual(result?["ok"] as? Bool, true)
    }

    /// WebKit shows an XHTML document that is not well formed up to its first error, below "This page contains the following
    /// errors". With the error near a chapter's end enough words lined up, and VoiceOver met that message at the chapter's start.
    @MainActor
    func testADocumentThatIsNotWellFormedIsRefused() async throws {
        for (ending, isShown) in [("Rowe &amp; Sons", true), ("Rowe & Sons", false)] {
            let page = FormattedTextPage(rules: nil)
            defer { page.takeDown() }
            let answer = try await prepare("""
                <?xml version="1.0"?><html xmlns="http://www.w3.org/1999/xhtml"><body><p>One.</p><p>\(ending)</p></body></html>
                """, in: page)
            XCTAssertEqual(answer != nil, isShown, ending)
        }
    }

    /// Spoken words under aria-hidden must reach VoiceOver too, even the
    /// end of a word in a second span. Unspoken decorations stay hidden.
    @MainActor
    func testASpokenWordIsExposedThroughEachOfItsElements() async throws {
        let page = FormattedTextPage(rules: nil)
        defer { page.takeDown() }
        try await load("""
            <html><body><p aria-hidden="TRUE">We took the foot<span aria-hidden="true">bridge<a href="#top" aria-label="Up">↑</a></span>
            <img id="rule" alt="Rule"><small> Page 2</small></p><p id="extra" aria-hidden="true">Decoration</p></body></html>
            """, reading: "We took the footbridge", in: page)
        let hidden = await page.script("""
            return ['p', 'span', '#rule', '#extra', 'a', 'small'].map(s =>
              !!document.querySelector(s).closest('[aria-hidden="true" i]'));
            """) as? [Bool]
        XCTAssertEqual(hidden, [false, false, true, true, true, true])
    }

    /// A large first letter that the book sets afloat begins its paragraph's first word, and a page number that it places in
    /// the margin leaves the paragraph whole. WebKit calls both blocks: the word was lost to the paragraph, which was played
    /// from the next one, and what stood after the number was taken for the number's.
    @MainActor
    func testAFloatingFirstLetterAndAPlacedPageNumberAreTheirParagraphs() async throws {
        let page = FormattedTextPage(rules: nil)
        defer { page.takeDown() }
        try await load("""
            <html><head><style>.first { float: left; font-size: 3em } .page { position: absolute; left: 92% }</style></head>
            <body><p><span class="first">T</span>he ferry left.</p><p>We <span class="page">[12]</span>rowed home.</p></body></html>
            """, reading: "The ferry left.\n\nWe [12]rowed home.", in: page)
        let found = await page.script("""
            textmouth.show(0, 15, 0, 3, false, true);
            const {word, texts, starts} = textmouth.state(true);
            return [...word, ...texts, ...starts.map(String), String(textmouth.show(24, 35, 24, 29, false, true))];
            """) as? [String]
        XCTAssertEqual(found, ["The", "The ferry left.", "We [12]rowed home.", "0", "17", "1"])
    }

    /// Words in elements of their own, with no more than a space, a mark or a line break between them, are words by themselves.
    /// They were joined to one that lined up with nothing, so a book with a span for each word never showed its own pages.
    @MainActor
    func testWordsInElementsOfTheirOwnLineUp() async throws {
        let page = FormattedTextPage(rules: nil)
        defer { page.takeDown() }
        try await load("<html><body><p><span>the</span> <span>tide</span> <i>comes</i>-<b>in</b><br>and goes</p></body></html>",
                       reading: "the tide comes-in and goes", in: page)
        let found = await page.script("""
            return [[0, 3], [4, 8], [9, 14], [15, 17], [18, 21], [22, 26]].map(([start, end]) => {
              textmouth.show(0, 26, start, end, false, true);
              return textmouth.state(false).word.join();
            });
            """) as? [String]
        XCTAssertEqual(found, ["the", "tide", "comes", "in", "and", "goes"])
    }

    /// A document that names no language is in the book's, so VoiceOver reads it in that language's voice, as it does TextMouth's
    /// own page. One that names its own keeps it, also by `xml:lang`, which alone says nothing in HTML.
    @MainActor
    func testADocumentThatNamesNoLanguageIsInTheBooks() async throws {
        for (named, expected) in [("", "de"), ("lang=\"fr\"", "fr"), ("xml:lang=\"fr\"", "fr")] {
            let page = FormattedTextPage(rules: nil)
            defer { page.takeDown() }
            try await load("<html \(named)><body><p>Halt</p></body></html>", reading: "Halt", in: page, language: "de")
            let language = await page.script("return document.querySelector('p').closest('[lang]')?.lang ?? 'none'") as? String
            XCTAssertEqual(language, expected, named)
        }
    }

    /// "Picture" and "Note 1" are TextMouth's words, in the interface's language, among a German book's own.
    @MainActor
    func testTextMouthsWordsInABooksPageSayTheirLanguage() async throws {
        let page = FormattedTextPage(rules: nil)
        defer { page.takeDown() }
        try await load("""
            <html><body><p>Halt<sup><a href="#n">1</a></sup></p><img src="a.png"><img src="b.png" title="Boot">
            <svg width="9" height="9"></svg></body></html>
            """, reading: "Halt1", in: page, language: "de")
        let languages = await page.script("""
            return Array.from(document.querySelectorAll('a, img, svg'), (element) => element.closest('[lang]').getAttribute('lang')).join();
            """) as? String
        XCTAssertEqual(languages, "en,en,de,en")
    }

    /// A page saved out of an editor (`contenteditable`) could be typed into, which changed the words shown.
    @MainActor
    func testNobodyTypesIntoABooksPage() async throws {
        let page = FormattedTextPage(rules: nil)
        defer { page.takeDown() }
        try await load("<html><body contenteditable><p>One.</p></body></html>", reading: "One.", in: page)
        let found = await page.script("return [textmouth.focusBlock(0), document.querySelector('p').isContentEditable]") as? [Bool]
        XCTAssertEqual(found, [true, false])
    }

    /// A web page saved with a dialog open kept VoiceOver and the keyboard from the text behind it, which is read aloud.
    @MainActor
    func testADialogInASavedPageShutsNothingOff() async throws {
        let page = FormattedTextPage(rules: nil)
        defer { page.takeDown() }
        try await load("""
            <html><body><main inert><p>The ferry leaves at nine.</p></main>
            <div role="dialog" aria-modal="true"><p>Take our cookies?</p></div></body></html>
            """, reading: "The ferry leaves at nine.\n\nTake our cookies?", in: page)
        let found = await page.script("return [textmouth.focusBlock(0), document.querySelector('[aria-modal]') === null]") as? [Bool]
        XCTAssertEqual(found, [true, true])
    }

    /// Formatted Text must map the visible base words, even when a media
    /// fallback or a pronunciation before them repeats the next word.
    @MainActor
    func testOwnPageSkipsMediaFallbacksAndRubyNotes() async throws {
        let page = FormattedTextPage(rules: nil)
        defer { page.takeDown() }
        let html = """
            <html><body><video>Platform</video><audio>Change</audio>
            <noscript>Station</noscript><template>Exit</template>
            <p><ruby>東京<rp>(</rp><rt>とうきょう</rt><rp>)</rp></ruby>駅</p>
            <p>Platform change</p></body></html>
            """
        let prepared = try await prepare(html, in: page)
        let texts = try XCTUnwrap(prepared?["texts"] as? [String])
        let blocks = try XCTUnwrap(prepared?["blocks"] as? [Int])
        XCTAssertEqual(texts.joined(), "東京駅Platform change")
        let aligned = FormattedTextAlignment.align(chapter: "東京駅\n\nPlatform change", page: .init(texts: texts, blocks: blocks))
        XCTAssertTrue(aligned.isGood)
        let hidden = await page.script("return document.querySelector('rt').getAttribute('aria-hidden')") as? String
        XCTAssertEqual(hidden, "true")
    }

    /// What the reading text leaves out is no copy for its words: a title that the book hides before the one that shows, or an
    /// entry of its landmarks. The words lined up with the first copy, which was then shown and highlighted.
    @MainActor
    func testATitleTheReaderLeavesOutStaysHidden() async throws {
        let page = FormattedTextPage(rules: nil)
        defer { page.takeDown() }
        try await load("""
            <html><body><h1 hidden>The ferry</h1><nav epub:type="landmarks" style="display:none"><a href="#one">The ferry</a></nav>
            <h1 id="one">The ferry</h1><p>It leaves at nine.</p></body></html>
            """, reading: "The ferry\n\nIt leaves at nine.", in: page)
        let found = await page.script("""
            textmouth.show(0, 9, 0, 3, false, true);
            return [document.querySelectorAll('[data-tm-shown]').length, document.querySelector('[aria-current]').id].join();
            """) as? String
        XCTAssertEqual(found, "0,one")
    }

    /// What a closed `details` holds is read aloud, so the page opens it: its words had no highlight, and a move to one of its
    /// paragraphs left VoiceOver where it was. A press on the summary plays from there, and does not close what is read next.
    @MainActor
    func testClosedDetailsAreOpenedAndStayOpen() async throws {
        let page = FormattedTextPage(rules: nil)
        defer { page.takeDown() }
        try await load("""
            <html><body><p>How deep?</p><details name="a"><summary>Answer</summary><p>Four fathoms.</p></details>
            <details name="a"><summary>Hint</summary><p>Ask the pilot.</p></details></body></html>
            """, reading: "How deep?\n\nAnswer\n\nFour fathoms.\n\nHint\n\nAsk the pilot.", in: page)
        let found = await page.script("""
            const moves = [2, 4].map((block) => textmouth.focusBlock(block));
            document.querySelector('summary').click();
            return [...moves, ...Array.from(document.querySelectorAll('details p'), (element) => element.checkVisibility())];
            """) as? [Bool]
        XCTAssertEqual(found, [true, true, true, true])
    }

    /// A post whose paragraphs only line breaks part, an old web page with words right in its body, and an item with a list inside:
    /// each paragraph of the reading text is a block, so a press plays from it, and a move to it takes VoiceOver there. They had
    /// one block together, the element around them, whose beginning every press and every move went to. A heading that its book
    /// sets in the line of its paragraph is a block itself, and stays a heading to VoiceOver. A paragraph that goes on after a note
    /// its book hides is one block: it had two, and a press on its first words played from those after the note.
    @MainActor
    func testParagraphsRightInOneElementAreBlocksOfTheirOwn() async throws {
        let pages = [
            ("<div>One <i>oar</i>.<br><br>[<a href='#x'>Two</a>] oars.<br>\n<br>Three<br>oars.</div>",
             ["span One oar.", "span [Two] oars.", "span Three oars."]),
            ("One oar.<h2>Two</h2>Three oars.<center>* * *</center>Four oars.<p>Five.</p>",
             ["span One oar.", "h2 Two", "span Three oars.", "span Four oars.", "p Five."]),
            ("<ul><li>One<ul><li>Two</li></ul></li></ul><h1>Three<br><br>oars</h1>", ["span One", "li Two", "h1 Three oars"]),
            ("<style>h4, h4 + p { display: inline }</style><div><h4>One.</h4> <p>Two oars.</p></div>", ["h4 One.", "p Two oars."]),
            ("<p>One <span style='display:none'>oar, two</span> oars.</p><p>Three.</p>", ["p One oar, two oars.", "p Three."]),
        ]
        for (body, blocks) in pages {
            let page = FormattedTextPage(rules: nil)
            defer { page.takeDown() }
            let paragraphs = blocks.map { $0.drop { $0 != " " }.dropFirst() }
            try await load("<html><body>\(body)</body></html>", reading: paragraphs.joined(separator: "\n\n"), in: page)
            let found = await page.script("""
                return Array.from({length: count}, (_, block) => {
                  textmouth.focusBlock(block);
                  const element = document.activeElement;
                  return element.localName + ' ' + element.innerText.replace(/\\s+/g, ' ').trim();
                });
                """, ["count": blocks.count]) as? [String]
            XCTAssertEqual(found, blocks, body)
        }
    }

    /// On the iPhone a paragraph that only line breaks part tells of VoiceOver's swipe onto it, as a `p` does, and is a paragraph
    /// again once it needn't. One with a link stays as it is.
    @MainActor
    func testAParagraphPartedByLineBreaksTellsOfSwipes() async throws {
        let page = FormattedTextPage(rules: nil)
        defer { page.takeDown() }
        try await load("<html><body><div>One.<br><br><a href='#x'>Two</a>.</div><p>Three.</p></body></html>",
                       reading: "One.\n\nTwo.\n\nThree.", in: page)
        let roles = await page.script("""
            return [true, false].map((tells) => {
              textmouth.tellOfSwipes(tells);
              return Array.from(document.querySelectorAll('span, p'), (element) => element.getAttribute('role') ?? 'none').join();
            });
            """) as? [String]
        XCTAssertEqual(roles, ["text,paragraph,text", "paragraph,paragraph,none"])
    }

    /// A web page read as several chapters shows only the words of the one shown, also where they stand right in the body or only
    /// line breaks part them. Text in no element of its own can't be hidden, so the other chapters' words showed as well.
    @MainActor
    func testAChapterShowsOnlyItsOwnWordsOfAnOldWebPage() async throws {
        for body in ["<h1>One</h1>By the rowers.<h1>Two</h1>Up the road.",
                     "<div><b>One</b><br><br>By the rowers.<br><br><b>Two</b><br><br>Up the road.</div>"] {
            let page = FormattedTextPage(rules: nil)
            defer { page.takeDown() }
            try await load("<html><body>\(body)</body></html>", reading: "One\n\nBy the rowers.", in: page,
                           following: ["Two\n\nUp the road."])
            let shown = await page.script("return document.body.innerText.trim().split(/\\s+/).join(' ')") as? String
            XCTAssertEqual(shown, "One By the rowers.", body)
        }
    }

    /// Old web pages have words right in the body, beside other blocks. A link to a place among them goes to the block that begins
    /// there: it used to go to the body, whose beginning is the page's.
    @MainActor
    func testALinkGoesToItsPlaceWhereTheBodyHasWordsOfItsOwn() async throws {
        let page = FormattedTextPage(rules: nil)
        defer { page.takeDown() }
        try await load("""
            <html><body>By the rowers<p>One.</p><a name="two"><h2>Two</h2></a><p>The end.<a name="end"></a></p></body></html>
            """, reading: "By the rowers\n\nOne.\n\nTwo\n\nThe end.", in: page)
        let places = await page.script("""
            return ['two', 'end'].map((name) => {
              const {found, block} = textmouth.goToAnchor(name);
              return [found, block, document.activeElement.textContent].join();
            });
            """) as? [String]
        XCTAssertEqual(places, ["true,2,Two", "true,3,The end."])
    }

    /// A saved web page's `<base href>` gives the page's own links another address: a footnote's asked to open the web, or went
    /// nowhere. They stay in the page, and a link that leaves it keeps its address (FU146).
    @MainActor
    func testALinkWithinAPageThatNamesABaseStaysInIt() async throws {
        for base in ["https://example.com/a/page.html", "parts/"] {
            let page = FormattedTextPage(rules: nil)
            defer { page.takeDown() }
            _ = try await prepare("""
                <html><head><base href="\(base)"></head><body><p>Words<a id="ref" href="#note">1</a>, <a id="far" href="b.html#x">more</a>.</p>
                <p id="note">A note.</p><a id="local" href="#caf%C3%A9">Here</a><p id="café">Here.</p>
                <a id="away" href="#part-two">Another part</a></body></html>
                """, in: page)
            let addresses = await page.script("""
                const own = location.href.split('#')[0];
                return [document.getElementById('ref').href === own + '#note', document.getElementById('far').href.startsWith(own),
                  document.getElementById('local').href === own + '#caf%C3%A9',
                  document.getElementById('away').href === new URL('#part-two', document.baseURI).href];
                """) as? [Bool]
            XCTAssertEqual(addresses, [true, false, true, true], base)
        }
    }

    /// A page's style can forbid selecting, and nothing could be copied from it. The words read aloud can be selected; a page
    /// number, which is no part of them, stays out of what is copied (FU146).
    @MainActor
    func testWordsThatAreReadCanBeSelected() async throws {
        for rule in ["body { -webkit-user-select: none }", "#text { -webkit-user-select: none !important }", "* { -webkit-user-select: none }"] {
            let page = FormattedTextPage(rules: nil)
            defer { page.takeDown() }
            try await load("""
                <html><head><style>\(rule) small { -webkit-user-select: none }</style></head>
                <body><p id="text">The <b>ferry</b> left.<small> ←</small></p></body></html>
                """, reading: "The ferry left.", in: page)
            let selected = await page.script("getSelection().selectAllChildren(document.body); return getSelection().toString().trim()") as? String
            XCTAssertEqual(selected, "The ferry left.", rule)
        }
    }

    /// A box that scrolls by itself, as a poem's or a wide table's in a web page, brings the spoken sentence into view like the
    /// window, which alone moved. One in another moves first, and a person's own scroll of a box counts as one (FU146).
    @MainActor
    func testABoxThatScrollsFollowsTheSpokenSentence() async throws {
        let lines = (0..<40).map { "Line \($0) of the poem." }
        let text = lines.joined(separator: "\n\n")
        let line = try XCTUnwrap(lines.dropFirst(30).first)
        let start = text.utf16Offset(of: try XCTUnwrap(text.range(of: line)).lowerBound)
        let html = lines.map { "<p>\($0)</p>" }.joined()
        for (outer, inner) in [("", "height: 120px; overflow: auto"), ("height: 200px; overflow-y: scroll", "height: 90px; overflow: auto"),
                               ("", "height: 120px; overflow: auto; scroll-behavior: smooth")] {
            let page = FormattedTextPage(rules: nil)
            defer { page.takeDown() }
            try await load("""
                <!DOCTYPE html><html><body><div style="\(outer)"><div style="height: 300px"></div><div id="box" style="\(inner)">\(html)</div>
                <div style="height: 900px"></div></div></body></html>
                """, reading: text, in: page)
            let sight = await page.script("""
                textmouth.show(start, start + 20, start, start + 4, true, false);
                const line = document.querySelectorAll('#box p')[30].getBoundingClientRect();
                return [document.getElementById('box'), document.getElementById('box').parentElement, document.documentElement].map((view) => {
                  const box = view === document.documentElement ? {top: 0, bottom: innerHeight} : view.getBoundingClientRect();
                  return line.top >= box.top && line.bottom <= box.bottom;
                });
                """, ["start": start]) as? [Bool]
            XCTAssertEqual(sight, [true, true, true], inner)
            // While the listener is in the text, painting alone moves no
            // box. A manual scroll right after speech's own must be heard.
            let held = await page.script("""
                const box = document.getElementById('box');
                const before = box.scrollTop;
                textmouth.show(0, 12, 0, 4, false, false);
                const stayed = before > 0 && box.scrollTop === before;
                textmouth.show(0, 12, 0, 4, true, false);
                box.scrollTo({top: before, behavior: 'instant'});
                box.dispatchEvent(new Event('scroll'));
                return stayed;
                """) as? Bool
            XCTAssertEqual(held, true, inner)
            _ = await page.script("return true")
            XCTAssertTrue(page.messages.contains("scroll:-1"), inner)
        }
    }

    /// "Back to top" in a web page goes to `#top`, which is its beginning though no element has that name.
    @MainActor
    func testALinkToTheTopGoesToThePagesBeginning() async throws {
        let page = FormattedTextPage(rules: nil)
        defer { page.takeDown() }
        try await load("<html><body><p>One.</p><p>Two.</p></body></html>", reading: "One.\n\nTwo.", in: page)
        let places = await page.script("""
            textmouth.focusBlock(1);
            return ['nowhere', 'Top'].map((name) => {
              const {found, block} = textmouth.goToAnchor(name);
              return [found, block, document.activeElement.textContent].join();
            });
            """) as? [String]
        XCTAssertEqual(places, ["false,-1,Two.", "true,0,One."])
    }

    /// The last word of a shared chapter can end inside an inline element.
    /// Keep its ending and the next picture when trimming both page edges.
    @MainActor
    func testTheLastPageKeepsTheWholeSpokenWordAndThePictureBetweenChapters() async throws {
        let page = FormattedTextPage(rules: nil)
        defer { page.takeDown() }
        let text = "Intro\nTake the footbridge"
        try await load("""
            <html><body><p id="before">Intro</p><p>Take the foot<em aria-hidden="true">bridge</em></p>
            <img alt="A crossing"><p id="after">Next chapter</p></body></html>
            """, reading: text, in: page, following: ["Next chapter"], window: 6..<text.utf16.count)
        let shown = await page.script("""
            return ['#before', 'em', 'img', '#after'].map(s =>
              !document.querySelector(s).closest('[data-tm-outside], [aria-hidden="true" i]'));
            """) as? [Bool]
        XCTAssertEqual(shown, [false, true, true, false])
    }

    /// A span that begins with the closing marks can also hold the next
    /// page's first word. VoiceOver and the page must get the same marks.
    @MainActor
    func testClosingMarksInTheNextSpanStayWithTheirWord() async throws {
        let first = "«\u{202F}Après la passerelle.\u{202F}»"
        let text = first + " Ensuite."
        let turn = first.utf16.count + 1
        for (window, expected) in [(0..<turn, first), (turn..<text.utf16.count, "Ensuite.")] {
            let page = FormattedTextPage(rules: nil)
            defer { page.takeDown() }
            try await load("""
                <html><head><meta charset="utf-8"></head><body>
                <p aria-hidden="true">«\u{202F}Après la passe<i>relle</i><span>.\u{202F}» Ensuite.</span></p></body></html>
                """, reading: text, in: page, window: window)
            let shown = await page.script("""
                const paragraph = document.querySelector('p').cloneNode(true);
                paragraph.querySelectorAll('[data-tm-outside]').forEach(element => element.remove());
                const visible = paragraph.textContent.trim();
                paragraph.querySelectorAll('[aria-hidden="true" i]').forEach(element => element.remove());
                return [visible, paragraph.textContent.trim()];
                """) as? [String]
            XCTAssertEqual(shown, [expected, expected])
        }
    }

    /// The word at a sentence's end may run through two nodes. The blank
    /// between paragraphs paints neither word and the next mark moves on.
    @MainActor
    func testTheHighlightStopsAtWordAndParagraphBoundaries() async throws {
        let page = FormattedTextPage(rules: nil)
        defer { page.takeDown() }
        try await load("<html><body><p>First <i>wo</i>rd</p><p>Next part</p></body></html>",
                       reading: "First word\n\nNext part", in: page)
        let ranges = await page.script("""
            function marked(start, end, word, limit) {
              textmouth.show(start, end, word, limit, false, true);
              const state = textmouth.state(false);
              return [String(state.current), ...state.sentence, ...state.word];
            }
            return [marked(0, 10, 6, 10), marked(10, 12, 10, 12), marked(12, 21, 12, 16)];
            """) as? [[String]]
        XCTAssertEqual(ranges, [["0", "First word", "word"], ["0"], ["1", "Next part", "Next"]])
    }

    /// The book may use TextMouth's former waiting-style ID. Its style
    /// must go with the other styles and the page must come back into view.
    @MainActor
    func testABooksWaitIDDoesNotProtectItsStyle() async throws {
        let page = FormattedTextPage(rules: nil)
        defer { page.takeDown() }
        try await load("""
            <html><head><style id="tm-wait">p { color: red }</style></head>
            <body><p>The fifth bell rang.</p></body></html>
            """, reading: "The fifth bell rang.", in: page, styled: false)
        let ready = await page.script("""
            return !document.getElementById('tm-wait') && getComputedStyle(document.documentElement).visibility === 'visible';
            """) as? Bool
        XCTAssertEqual(ready, true)
    }

    // MARK: - An EPUB

    /// Each chapter's document is the one the reader read it from: the
    /// blank first document made no chapter, so chapter 0 is the second
    /// document. A book held as another number of chapters has no map.
    func testAnEPUBsMapFollowsTheReadersChapters() async throws {
        let epub = try Fixtures.makeEPUB(in: makeSandboxDirectory("OwnEPUB"))
        let read = try EPUBParser.prepareBook(url: epub)
        XCTAssertEqual(read.chapters.map(\.path), ["OEBPS/ch1.xhtml", "OEBPS/ch2.xhtml"], "the fixture's blank document made a chapter")
        let source = FormattedBookSource(kind: .epub, fileURL: epub)
        let cache = try mapCache()
        let files = FormattedBookFiles(source: source, maps: cache)

        let first = await files.document(forChapter: 0, of: 2)
        XCTAssertEqual(first, FormattedBookFiles.Document(path: "OEBPS/ch1.xhtml", isShared: false))
        let second = await files.document(forChapter: 1, of: 2)
        XCTAssertEqual(second?.path, "OEBPS/ch2.xhtml")
        let past = await files.document(forChapter: 2, of: 2)
        XCTAssertNil(past)
        let chapter = await files.chapterIndex(forDocument: "OEBPS/ch2.xhtml", of: 2)
        XCTAssertEqual(chapter, 1)
        let cover = await files.chapterIndex(forDocument: "OEBPS/cover.xhtml", of: 2)
        XCTAssertNil(cover, "a document that made no chapter is no chapter's")
        let edited = await files.document(forChapter: 0, of: 3)
        XCTAssertNil(edited, "a book edited into three chapters has no map")

        // The map is kept, and a kept map is used without reading the book.
        let key = try XCTUnwrap(FormattedDocumentMapCache.Key(file: epub))
        XCTAssertEqual(cache.paths(for: source.bookID, key: key), ["OEBPS/ch1.xhtml", "OEBPS/ch2.xhtml"])
        cache.store(["OEBPS/ch2.xhtml", "OEBPS/ch1.xhtml"], for: source.bookID, key: key)
        let again = await FormattedBookFiles(source: source, maps: cache).document(forChapter: 0, of: 2)
        XCTAssertEqual(again?.path, "OEBPS/ch2.xhtml", "the kept map was not used")
    }

    /// Redo Text Extraction can add a chapter without touching the archive.
    /// A map kept before the reader followed text alternatives must give way
    /// to the same two documents the new reader extracted (B483).
    func testAnEPUBsEarlierMapGivesWayToTheRecoveredChapter() async throws {
        let epub = try Fixtures.makeEPUB(in: makeSandboxDirectory("EarlierMap"), secondIsFallback: true)
        let source = FormattedBookSource(kind: .epub, fileURL: epub)
        let cache = try mapCache()
        let key = try XCTUnwrap(FormattedDocumentMapCache.Key(file: epub))

        // Write the earlier file directly so the test stays at version 1
        // even as the app's cache format changes.
        struct EarlierMap: Encodable {
            let version = 1
            let key: FormattedDocumentMapCache.Key
            let paths = ["OEBPS/ch1.xhtml"]
        }
        let data = try JSONEncoder().encode(EarlierMap(key: key))
        try data.write(to: cache.url(for: source.bookID))

        let files = FormattedBookFiles(source: source, maps: cache)
        let recovered = await files.document(forChapter: 1, of: 2)
        XCTAssertEqual(recovered?.path, "OEBPS/ch2.xhtml")
        XCTAssertEqual(cache.paths(for: source.bookID, key: key), ["OEBPS/ch1.xhtml", "OEBPS/ch2.xhtml"])
        XCTAssertEqual(FormattedDocumentMapCache.Key(file: epub), key)
    }

    /// A link can name the picture of the reading order or the text read in
    /// its place, with a fresh map and a kept one (B491). The picture is
    /// still served as one, and a file without a chapter leads nowhere.
    func testALinkToAPictureFindsTheTextReadForIt() async throws {
        let epub = try Fixtures.makeEPUB(in: makeSandboxDirectory("PictureLink"), secondIsFallback: true)
        let source = FormattedBookSource(kind: .epub, fileURL: epub)
        let cache = try mapCache()
        for map in ["fresh", "kept"] {
            let files = FormattedBookFiles(source: source, maps: cache)
            for (path, chapter) in [("OEBPS/images/dot.png", 1), ("OEBPS/ch2.xhtml", 1), ("OEBPS/css/book.css", nil)] {
                let found = await files.chapterIndex(forDocument: path, of: 2)
                XCTAssertEqual(found, chapter, "\(path), \(map) map")
            }
            let picture = try await files.resource(at: "OEBPS/images/dot.png")
            XCTAssertEqual(picture.contentType, "image/png")
        }
        // Two chapters read from one document leave open which a link means.
        let key = try XCTUnwrap(FormattedDocumentMapCache.Key(file: epub))
        cache.store(["OEBPS/ch2.xhtml", "OEBPS/ch2.xhtml"], for: source.bookID, key: key)
        let repeated = await FormattedBookFiles(source: source, maps: cache).chapterIndex(forDocument: "OEBPS/images/dot.png", of: 2)
        XCTAssertNil(repeated)
    }

    /// An EPUB's documents, style sheets, and pictures are served with
    /// their types; a file it does not hold, a path that is none, and
    /// audio are refused.
    func testAnEPUBsFilesAreServedAndNothingElse() async throws {
        let epub = try Fixtures.makeEPUB(in: makeSandboxDirectory("OwnEPUB"))
        let files = FormattedBookFiles(source: FormattedBookSource(kind: .epub, fileURL: epub), maps: try mapCache())

        let document = try await files.resource(at: "OEBPS/ch1.xhtml")
        XCTAssertEqual(document.contentType, "application/xhtml+xml; charset=utf-8")
        XCTAssertTrue(String(decoding: document.data, as: UTF8.self).contains("Harbour Lights"))
        let sheet = try await files.resource(at: "OEBPS/css/book.css")
        XCTAssertEqual(sheet, FormattedBookFiles.Resource(data: Data(Fixtures.styleSheet.utf8), contentType: "text/css"))
        let picture = try await files.resource(at: "OEBPS/images/dot.png")
        XCTAssertEqual(picture, FormattedBookFiles.Resource(data: Fixtures.dot, contentType: "image/png"))

        let missing = await refusal { try await files.resource(at: "OEBPS/missing.xhtml") }
        XCTAssertNil(missing, "a missing file fails as the archive's reader says, not as a refusal")
        do {
            _ = try await files.resource(at: "OEBPS/missing.xhtml")
            XCTFail("a file the book does not hold was served")
        } catch {}
        for path in ["OEBPS/../mimetype", "../book.epub", "/OEBPS/ch1.xhtml", "OEBPS//ch1.xhtml", "", "OEBPS/sound.mp3"] {
            let refused = await refusal { try await files.resource(at: path) }
            XCTAssertEqual(refused, .noSuchFile, path)
        }
    }

    // MARK: - A Folder

    /// A DAISY 2.02 book kept as a folder: its one content document is
    /// every chapter's, the navigation file is no content document, and a
    /// symbolic link that leads outside the folder is never followed.
    func testAFolderServesOnlyWhatIsInsideIt() async throws {
        let root = try makeSandboxDirectory("OwnFolder")
        let book = root.appendingPathComponent("book", isDirectory: true)
        try FileManager.default.createDirectory(at: book.appendingPathComponent("images"), withIntermediateDirectories: true)
        try Data("<html><body><h1>Contents</h1></body></html>".utf8).write(to: book.appendingPathComponent("ncc.html"))
        try Data("<html><body><p>The text.</p></body></html>".utf8).write(to: book.appendingPathComponent("content.html"))
        try Fixtures.dot.write(to: book.appendingPathComponent("images/dot.png"))
        let secret = root.appendingPathComponent("secret.txt")
        try Data("outside the book".utf8).write(to: secret)
        try FileManager.default.createSymbolicLink(at: book.appendingPathComponent("leak.txt"), withDestinationURL: secret)
        let files = FormattedBookFiles(source: FormattedBookSource(kind: .daisy, fileURL: book), maps: try mapCache())

        let document = await files.document(forChapter: 2, of: 3)
        XCTAssertEqual(document, FormattedBookFiles.Document(path: "content.html", isShared: true))
        let chapter = await files.chapterIndex(forDocument: "content.html", of: 3)
        XCTAssertNil(chapter, "a document of several chapters names none of them")
        let page = try await files.resource(at: "content.html")
        XCTAssertEqual(page.contentType, "text/html; charset=utf-8")
        let refused = await refusal { try await files.resource(at: "content.html", maximumBytes: 10) }
        XCTAssertEqual(refused, .tooLarge)
        let picture = try await files.resource(at: "images/dot.png")
        XCTAssertEqual(picture.data, Fixtures.dot)

        let leak = await refusal { try await files.resource(at: "leak.txt") }
        XCTAssertEqual(leak, .outsideTheBook)
        let folder = await refusal { try await files.resource(at: "images") }
        XCTAssertEqual(folder, .noSuchFile)
        XCTAssertTrue(FormattedBookFiles.isDAISYContentDocument("text/part1.HTML"))
        XCTAssertTrue(FormattedBookFiles.isDAISYContentDocument("text/ncc.notes.html"))
        XCTAssertFalse(FormattedBookFiles.isDAISYContentDocument("NCC.html"))
        XCTAssertFalse(FormattedBookFiles.isDAISYContentDocument("book/NcC.HtM"))
        XCTAssertFalse(FormattedBookFiles.isDAISYContentDocument("master.smil"))
    }

    /// The navigation file and its SMIL point to part 10 before part 2.
    /// Keep the two fragments of part 10 together and ignore the link
    /// back to a navigation label. File names alone would reverse the book.
    func testDAISYDocumentsPairWithChaptersInReadingOrder() async throws {
        let shelf = try makeSandboxDirectory("OwnDAISY")
        let book = shelf.appendingPathComponent("book", isDirectory: true)
        try FileManager.default.createDirectory(at: book, withIntermediateDirectories: false)
        let navigation = book.appendingPathComponent("ncc.html")
        let contents = """
            <html><body><h1 id="title"><a href="start.smil#begin">Departures</a></h1>
            <h1><a href="end.smil">Arrivals</a></h1></body></html>
            """
        try Data(contents.utf8).write(to: navigation)
        try Data("""
            <smil><body><seq><par id="begin"><text src="ncc.html#title"/></par>
            <par><text src="part10.html#a"/></par><par><text src="part10.html#b"/></par></seq></body></smil>
            """.utf8).write(to: book.appendingPathComponent("start.smil"))
        try Data(#"<smil><body><par><text src="part2.html"/></par></body></smil>"#.utf8)
            .write(to: book.appendingPathComponent("end.smil"))
        try Data(#"<html><body><p id="a">First.</p><p id="b">Second.</p></body></html>"#.utf8)
            .write(to: book.appendingPathComponent("part10.html"))
        try Data("<html><body><p>Third.</p></body></html>".utf8).write(to: book.appendingPathComponent("part2.html"))
        let source = FormattedBookSource(kind: .daisy, fileURL: book)
        let files = FormattedBookFiles(source: source, maps: try mapCache())
        let first = await files.document(forChapter: 0, of: 2)
        XCTAssertEqual(first, FormattedBookFiles.Document(path: "part10.html", isShared: false))
        let second = await files.document(forChapter: 1, of: 2)
        XCTAssertEqual(second?.path, "part2.html")
        let back = await files.chapterIndex(forDocument: "part10.html", of: 2)
        XCTAssertEqual(back, 0)
        let three = await files.document(forChapter: 0, of: 3)
        XCTAssertNil(three, "two documents and three chapters do not pair")

        // The importer skips headings without a file, including a link
        // to the book's own folder. A damaged file or a link outside the
        // book must still stop the map, even if skipping it would work.
        let external = shelf.appendingPathComponent("outside.smil")
        try Data(#"<smil><body><par><text src="part10.html#a"/></par></body></smil>"#.utf8).write(to: external)
        try FileManager.default.createSymbolicLink(at: book.appendingPathComponent("link.smil"), withDestinationURL: external)
        try FileManager.default.createDirectory(at: book.appendingPathComponent("notes"), withIntermediateDirectories: false)
        try Data("<smil><body>".utf8).write(to: book.appendingPathComponent("damaged.smil"))
        for (link, skipped) in [
            ("", true), ("#title", true), ("absent.smil", true), ("notes", true),
            ("damaged.smil", false), ("link.smil", false),
        ] {
            let label = link.isEmpty ? "Part I" : #"<a href="\#(link)">Part I</a>"#
            let ncc = contents.replacingOccurrences(of: "<body>", with: "<body><h1>\(label)</h1>")
            try Data(ncc.utf8).write(to: navigation)
            let part = await FormattedBookFiles(source: source, maps: try mapCache()).document(forChapter: 0, of: 2)
            XCTAssertEqual(part?.path, skipped ? "part10.html" : nil, label)
        }

        try Data("<html><body><h1>Contents</h1></body></html>".utf8).write(to: navigation)
        let unknown = await FormattedBookFiles(source: source, maps: try mapCache()).document(forChapter: 0, of: 2)
        XCTAssertNil(unknown, "Without an order the page must not be guessed by name")
    }

    /// The chapter limit applies before extraction. If the reader opens
    /// the entry first, it sees the bad checksum instead of the limit.
    func testTheDocumentLimitIsCheckedBeforeUnpacking() async throws {
        let zip = try makeTemporaryZip(prefix: "OwnLimit", orderedEntries: [
            TestZIPEntry("chapter.html", Data("<p>A long chapter.</p>".utf8)),
            TestZIPEntry("dot.png", Fixtures.dot)
        ])
        defer { try? FileManager.default.removeItem(at: zip) }
        try setRecordedChecksum(of: "chapter.html", in: zip, to: 0)
        let files = FormattedBookFiles(source: FormattedBookSource(kind: .daisy, fileURL: zip), maps: try mapCache())
        let refused = await refusal { try await files.resource(at: "chapter.html", maximumBytes: 10) }
        XCTAssertEqual(refused, .tooLarge)
        let picture = try await files.resource(at: "dot.png")
        XCTAssertEqual(picture.data, Fixtures.dot)
    }

    /// A DAISY 2.02 book's ZIP archive that counts a file too few still
    /// shows the book's own document, as a sound one does: only an import
    /// refuses it (B76). An archive with a password shows none.
    func testADamagedDAISYArchiveStillShowsItsOwnDocument() async throws {
        let zip = try makeTemporaryZip(prefix: "OwnDAISY", orderedEntries: [
            TestZIPEntry("ncc.html", Data("<html><body><h1>Contents</h1></body></html>".utf8)),
            TestZIPEntry("content.html", Data("<html><body><p>The text.</p></body></html>".utf8)),
            TestZIPEntry("notes.txt", Data("Past the count.".utf8))
        ])
        defer { try? FileManager.default.removeItem(at: zip) }
        let source = FormattedBookSource(kind: .daisy, fileURL: zip)
        let maps = try mapCache()
        let own = FormattedBookFiles.Document(path: "content.html", isShared: false)
        let whole = await FormattedBookFiles(source: source, maps: maps).document(forChapter: 0, of: 1)
        XCTAssertEqual(whole, own, "a sound archive")

        try setRecordedEntryCount(2, in: zip)
        XCTAssertThrowsError(try UnlockedSources.refuseIfLocked(at: zip), "an import took an archive that counts a file too few")
        let short = await FormattedBookFiles(source: source, maps: maps).document(forChapter: 0, of: 1)
        XCTAssertEqual(short, own, "an archive that counts a file too few")

        try markEncrypted(["content.html"], in: zip)
        let locked = await FormattedBookFiles(source: source, maps: maps).document(forChapter: 0, of: 1)
        XCTAssertNil(locked, "an archive with a password")
    }

    // MARK: - One File

    /// An HTML book is its one file: nothing beside it in its folder (the
    /// book's record, its text) is ever served.
    func testAnHTMLBookServesOnlyItsOwnFile() async throws {
        let folder = try makeSandboxDirectory("OwnHTML")
        let file = folder.appendingPathComponent("story.html")
        try Data("<html><body><p>Ferry times.</p></body></html>".utf8).write(to: file)
        try Data("{}".utf8).write(to: folder.appendingPathComponent("bookInfo.json"))
        let files = FormattedBookFiles(source: FormattedBookSource(kind: .htmlFile, fileURL: file), maps: try mapCache())

        let document = await files.document(forChapter: 0, of: 1)
        XCTAssertEqual(document, FormattedBookFiles.Document(path: "story.html", isShared: false))
        let page = try await files.resource(at: "story.html")
        XCTAssertEqual(page.contentType, "text/html; charset=utf-8")
        let exact = try await files.resource(at: "story.html", maximumBytes: page.data.count)
        XCTAssertEqual(exact, page)
        let refused = await refusal { try await files.resource(at: "story.html", maximumBytes: 10) }
        XCTAssertEqual(refused, .tooLarge)
        let record = await refusal { try await files.resource(at: "bookInfo.json") }
        XCTAssertEqual(record, .noSuchFile)
    }

    /// An HTML book's page has the letters the book is read aloud in, in
    /// UTF-8 and served as such: with no declaration, under a wrong one, and
    /// in the encoding the file declares, the import guessed, or the listener
    /// chose (B352).
    func testAnHTMLBooksPageHasTheLettersThatAreRead() async throws {
        let file = try makeSandboxDirectory("OwnLetters").appendingPathComponent("page.html")
        let source = FormattedBookSource(kind: .htmlFile, fileURL: file)
        /// A page of `words` that declares `label`, in the bytes of `encoding`.
        func page(_ words: String, declaring label: String = "", in encoding: String.Encoding = .utf8) throws -> Data {
            let head = label.isEmpty ? "" : "<meta charset=\"\(label)\">"
            return try XCTUnwrap("<html><head>\(head)</head><body><p>\(words)</p></body></html>".data(using: encoding))
        }
        let western = "We don’t cross the café bridge", russian = "Паром уходит в полдень"
        let cases: [(name: String, words: String, bytes: Data, policy: TextFileDecoder.EncodingPolicy)] = [
            ("no declaration", western, try page(western), .fallback),
            ("a wrong declaration", western, try page(western, declaring: "iso-8859-1"), .fallback),
            ("Latin 1, as browsers read it", western, try page(western, declaring: "iso-8859-1", in: .windowsCP1252), .fallback),
            ("UTF-16 with its mark", western, try page(western, in: .utf16), .fallback),
            ("the import's guess", russian, try page(russian, in: .windowsCP1251), .recorded("windows-1251")),
            ("the listener's choice", russian, try page(russian, declaring: "koi8-r", in: .windowsCP1251), .chosen("windows-1251")),
        ]
        for (name, words, bytes, policy) in cases {
            try bytes.write(to: file)
            var asRead = source
            asRead.encoding = policy
            let served = try await FormattedBookFiles(source: asRead, maps: try mapCache()).resource(at: "page.html")
            XCTAssertEqual(served.contentType, "text/html; charset=utf-8", name)
            XCTAssertTrue(try XCTUnwrap(String(data: served.data, encoding: .utf8), name).contains("<p>\(words)</p>"), name)
        }
    }

    /// The web view shows those letters, in HTML and in XHTML, though the
    /// page names no encoding or a wrong one (B352).
    @MainActor
    func testTheWebViewShowsTheLettersThatAreRead() async throws {
        let words = "We don’t cross the café bridge"
        for start in ["<html>", "<?xml version=\"1.0\" encoding=\"iso-8859-1\"?><html xmlns=\"http://www.w3.org/1999/xhtml\">"] {
            let page = FormattedTextPage(rules: nil)
            defer { page.takeDown() }
            try await load("\(start)<head><title>Bridge</title></head><body><p>\(words)</p></body></html>", reading: words, in: page)
            let shown = await page.script("return document.querySelector('p').textContent;") as? String
            XCTAssertEqual(shown, words, start)
        }
    }

    /// A web archive serves its main page, with the type the archive names
    /// and in the letters it is read aloud in, and nothing else.
    func testAWebArchiveServesItsMainPage() async throws {
        let folder = try makeSandboxDirectory("OwnArchive")
        let file = folder.appendingPathComponent("page.webarchive")
        let html = Data("<html><body><p>Saved page.</p></body></html>".utf8)
        let archive: [String: Any] = [
            "WebMainResource": [
                "WebResourceData": html, "WebResourceMIMEType": "text/html",
                "WebResourceTextEncodingName": "UTF-8", "WebResourceURL": "https://example.com/a/page",
            ],
            "WebSubresources": [
                ["WebResourceData": Fixtures.dot, "WebResourceURL": "https://example.com/dot.png", "WebResourceMIMEType": "image/png"],
                ["WebResourceData": Data("alert(1)".utf8), "WebResourceURL": "https://example.com/a.js",
                 "WebResourceMIMEType": "text/javascript"],
                ["WebResourceData": Data("p{color:red}".utf8), "WebResourceURL": "https://example.com/a.css",
                 "WebResourceMIMEType": "text/css; charset=utf-8"],
            ],
        ]
        try PropertyListSerialization.data(fromPropertyList: archive, format: .binary, options: 0).write(to: file)
        let files = FormattedBookFiles(source: FormattedBookSource(kind: .webArchive, fileURL: file), maps: try mapCache())

        let document = await files.document(forChapter: 0, of: 1)
        XCTAssertEqual(document?.path, FormattedBookFiles.webPageName)
        let page = try await files.resource(at: FormattedBookFiles.webPageName)
        XCTAssertEqual(page, FormattedBookFiles.Resource(data: html, contentType: "text/html; charset=utf-8"))
        let other = await refusal { try await files.resource(at: "dot.png") }
        XCTAssertEqual(other, .noSuchFile)

        // Its pictures and style sheets are served by number, and its script is not kept at all.
        let kept = await files.webArchiveFiles()
        XCTAssertEqual(kept, FormattedBookFiles.WebFiles(
            base: "https://example.com/a/page", addresses: ["https://example.com/dot.png", "https://example.com/a.css"]
        ))
        let picture = try await files.resource(at: "web/0")
        XCTAssertEqual(picture, FormattedBookFiles.Resource(data: Fixtures.dot, contentType: "image/png"))
        let sheet = try await files.resource(at: "web/1")
        XCTAssertEqual(sheet.contentType, "text/css")
        for path in ["web/2", "web/-1", "web/x", "web/"] {
            let refused = await refusal { try await files.resource(at: path) }
            XCTAssertEqual(refused, .noSuchFile, path)
        }
        XCTAssertNil(FormattedBookFiles.webFileType("text/html"))
        XCTAssertNil(FormattedBookFiles.webFileType(nil))
        XCTAssertEqual(FormattedBookFiles.webFileType("IMAGE/SVG+XML"), "image/svg+xml")
    }

    /// The page alone counts, even in an archive larger than the limit.
    /// A page a byte over has no map and keeps no pictures.
    func testAWebArchiveChecksOnlyItsPageAgainstTheDocumentLimit() async throws {
        let folder = try makeSandboxDirectory("WebPageLimit")
        for size in [2_000_000, 2_000_001] {
            let file = folder.appendingPathComponent("page\(size).webarchive")
            let archive: [String: Any] = [
                "WebMainResource": ["WebResourceData": Data(repeating: 32, count: size), "WebResourceMIMEType": "text/html"],
                "WebSubresources": [
                    ["WebResourceData": Fixtures.dot, "WebResourceURL": "dot.png", "WebResourceMIMEType": "image/png"]
                ]
            ]
            try PropertyListSerialization.data(fromPropertyList: archive, format: .binary, options: 0).write(to: file)
            let files = FormattedBookFiles(source: FormattedBookSource(kind: .webArchive, fileURL: file), maps: try mapCache())
            let page = await files.document(forChapter: 0, of: 1)
            let media = await files.webArchiveFiles()
            XCTAssertEqual(page != nil, size == 2_000_000)
            XCTAssertEqual(media != nil, size == 2_000_000)
        }
    }

    /// A web archive whose main page is plain text has no document of its
    /// own: the import reads it as plain text, and TextMouth's page shows
    /// its paragraphs, where the document would be one run of words. A page
    /// with no type is a web page, as the import reads it, and XHTML is
    /// served as XHTML. Its letters are those the import reads, in the
    /// encoding the archive names, or else as an HTML file's (B352).
    func testAWebArchiveOfPlainTextHasNoDocument() async throws {
        let folder = try makeSandboxDirectory("OwnPlainArchive")
        let words = "A café.\n\nAnother line."
        let latin = try XCTUnwrap(words.data(using: .windowsCP1252))
        let cases: [(written: String, encoding: String, bytes: Data, served: String?)] = [
            ("Text/Plain; charset=UTF-8", "", Data(words.utf8), nil),
            ("", "", Data(words.utf8), "text/html"), ("text/html", "windows-1252", latin, "text/html"),
            ("APPLICATION/XHTML+XML", "UTF-8", Data(words.utf8), FormattedBookSource.xhtmlType),
        ]
        for (number, (written, encoding, bytes, served)) in cases.enumerated() {
            let file = folder.appendingPathComponent("page\(number).webarchive")
            let archive: [String: Any] = [
                "WebMainResource": [
                    "WebResourceData": bytes, "WebResourceMIMEType": written, "WebResourceTextEncodingName": encoding,
                ],
            ]
            try PropertyListSerialization.data(fromPropertyList: archive, format: .binary, options: 0).write(to: file)
            let files = FormattedBookFiles(source: FormattedBookSource(kind: .webArchive, fileURL: file), maps: try mapCache())

            let document = await files.document(forChapter: 1, of: 2)
            guard let served else {
                XCTAssertNil(document, written)
                let refused = await refusal { try await files.resource(at: FormattedBookFiles.webPageName) }
                XCTAssertEqual(refused, .noSuchFile, written)
                continue
            }
            XCTAssertEqual(document, FormattedBookFiles.Document(path: FormattedBookFiles.webPageName, isShared: true), written)
            let page = try await files.resource(at: FormattedBookFiles.webPageName)
            XCTAssertEqual(page, FormattedBookFiles.Resource(data: Data(words.utf8), contentType: served + "; charset=utf-8"), written)
        }
        XCTAssertNil(FormattedBookFiles.webPageType("text/plain"))
        XCTAssertEqual(FormattedBookFiles.webPageType(nil), "")
    }

    // MARK: - The Books of TestData

    /// The documents of the EPUB in `TestData/` line up with the reading
    /// text of their chapters above the floor, every chapter with words.
    /// A chapter without words (alice.epub's cover page, a picture alone)
    /// has nothing to line up, so it never shows its own document: the
    /// coordinator shows TextMouth's page, as for any chapter that lines up
    /// poorly. The chapters without words must be that cover alone, and
    /// every chapter of the EPUB must have its own document, so that none
    /// is passed over unseen. The other books with documents of their own
    /// (the HTML book, the DAISY 2.02 books) are lined up too and their
    /// scores printed, for whoever sets the floors: `FORMATTED_OWN_FIXTURE`
    /// lines in the test log.
    func testTestDataBooksLineUpWithTheirOwnDocuments() async throws {
        var epubChapters = 0
        var wordless: [String] = []
        for fixture in try TextPipelineFixtures.booksInTestData() {
            let book = try TextPipelineFixtures.imported(fixture.url, for: self)
            guard let source = FormattedBookSource(book) else { continue }
            let url = book.tmbDirectory.appendingPathComponent("content.md")
            let markdown = try MarkdownCacheService.cacheText(from: Data(contentsOf: url), at: url, tables: book.tableReading)
            let chapters = MarkdownCacheService.parseMultiChapterMarkdown(markdown, bookTitle: book.title, bookAuthor: "").chapters
            let files = FormattedBookFiles(source: source, maps: try mapCache())
            var shown = 0
            var lowest = 1.0
            var slowest = 0.0
            for (index, chapter) in chapters.enumerated() {
                guard let document = await files.document(forChapter: index, of: chapters.count),
                      let resource = try? await files.resource(at: document.path) else {
                    XCTAssertNotEqual(book.format, .epub, "\(fixture.name) chapter \(index) has no document of its own")
                    continue
                }
                let page = try Fixtures.page(ofHTML: String(decoding: resource.data, as: UTF8.self))
                let began = Date()
                let result = FormattedTextAlignment.align(chapter: chapter.text, page: page)
                slowest = max(slowest, Date().timeIntervalSince(began))
                if result.isGood { shown += 1 }
                // A chapter without words has no score: it is counted apart.
                if result.chapterWordCount == 0 {
                    if book.format == .epub { wordless.append("\(fixture.name) chapter \(index)") }
                    continue
                }
                lowest = min(lowest, result.chapterScore)
                if book.format == .epub {
                    epubChapters += 1
                    XCTAssertTrue(
                        result.isGood,
                        "\(fixture.name) chapter \(index): \(result.alignedWordCount) of \(result.chapterWordCount) words lined up, "
                            + "\(result.spanWordCount) in the span"
                    )
                }
            }
            print(
                "FORMATTED_OWN_FIXTURE name=\(fixture.name) chapters=\(chapters.count) shown=\(shown) "
                    + "lowestScore=\(String(format: "%.3f", lowest)) slowestMs=\(Int(slowest * 1000))"
            )
        }
        XCTAssertGreaterThan(epubChapters, 5, "TestData's EPUB was not read")
        XCTAssertEqual(wordless, ["alice.epub chapter 0"], "the EPUB chapters without words were not its cover page alone")
    }
}
