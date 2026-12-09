import AppKit
import WebKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// A feed's description and an episode's show notes as formatted text
/// (FR78's phase 4): the notes are read from their Markdown with its
/// structure (`FormattedNotes`), written by the book's own writer, and
/// shown by the coordinator as a text of its own, with no place and no
/// highlight. Nothing of the feed's HTML reaches the page, and the text
/// takes focus as the sheets' text area did, and only then.
///
/// The markup is checked as text; the last tests load it in a hosted
/// `WKWebView` through the coordinator. A link is pressed by the page's own
/// `click()`, and what would open goes to `FormattedTextHost`'s recorder:
/// no test opens a browser or a mail app, and nothing speaks.
@MainActor
final class FeedShowNotesFormattedTests: XCTestCase {
    private typealias Fixtures = FormattedTextFixtures

    // MARK: - Helpers

    /// The name the sheets give a description's text.
    private static let name = "Description of Night trams"

    /// Notes with emphasis, a list, and a web link.
    private static let markdown = """
    Which *routes* still run after midnight.

    - The 12, until two
    - [The timetable](https://trams.example/night)
    """

    /// `source` read and written as its document, with the English labels
    /// and the name the sheet gives it; the document keeps the writers'
    /// invariant, or the test fails.
    private func written(
        _ source: FormattedNotes.Source,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> (read: FormattedNotes.Read, page: FormattedChapter) {
        let read = FormattedNotes.read(source)
        let chapter = read.chapter(named: source.name)
        var labels = Fixtures.labels
        labels.contentName = source.name
        let page: FormattedChapter
        if let structure = read.structure {
            page = try XCTUnwrap(
                FormattedMarkdownWriter.write(chapter, structure: structure, labels: labels, styleSheet: ""),
                "the notes' structure does not fit their own text", file: file, line: line
            )
        } else {
            page = FormattedChapterWriter.write(chapter, labels: labels, styleSheet: "")
        }
        Fixtures.assertInvariant(page, of: read.text, "the written notes", file: file, line: line)
        return (read, page)
    }

    /// Runs `body`, a function body, in the script's world of `host`'s
    /// page, as the coordinator calls the script; nil when the call fails.
    @discardableResult
    private func script(_ body: String, _ arguments: [String: Any] = [:], in host: FormattedTextHost) async -> Any? {
        try? await host.coordinator.webView.callAsyncJavaScript(
            body, arguments: arguments, in: nil, contentWorld: FormattedTextLockdown.world
        )
    }

    // MARK: - Reading the Notes

    /// Notes are read from their Markdown: the text is the walk's reading
    /// text, and the document has the notes' emphasis, list, and web link,
    /// in a web area named as the sheet's text area was.
    func testNotesAreReadFromTheirMarkdownWithItsStructure() throws {
        let made = try written(FormattedNotes.Source(markdown: Self.markdown, plainText: "plain words", name: Self.name))
        XCTAssertNotNil(made.read.structure)
        XCTAssertTrue(made.read.text.hasPrefix("Which routes still run after midnight."), made.read.text)
        XCTAssertFalse(made.read.text.contains("plain words"))
        XCTAssertFalse(made.read.text.contains("https://"), "a link's address is in the reading text")
        XCTAssertTrue(made.page.html.contains("<html aria-label=\"Description of Night trams\">"), made.page.html)
        XCTAssertTrue(made.page.html.contains("Which <em>routes</em> still run after midnight."), made.page.html)
        XCTAssertTrue(made.page.html.contains("<ul><li>"), made.page.html)
        XCTAssertTrue(made.page.html.contains("<a href=\"https://trams.example/night\">The timetable</a>"), made.page.html)
    }

    /// Notes with no Markdown, with Markdown that reads as nothing, or with
    /// Markdown nested past what TextMouth reads, show their plain text,
    /// without structure.
    func testNotesWithoutReadableMarkdownShowTheirPlainText() throws {
        let deep = String(repeating: "> ", count: 5_000) + "deep words"
        for markdown in [nil, "", "   \n\n", "<!-- only a comment -->", deep] as [String?] {
            let made = try written(FormattedNotes.Source(markdown: markdown, plainText: "Plain words.\n\nMore.", name: Self.name))
            XCTAssertNil(made.read.structure, markdown.map { String($0.prefix(20)) } ?? "nil")
            XCTAssertEqual(made.read.text, "Plain words.\n\nMore.")
            XCTAssertEqual(made.page.blocks.count, 2)
            XCTAssertTrue(made.page.html.contains("<html aria-label=\"Description of Night trams\">"))
        }
    }

    /// A feed's HTML never reaches the page. The notes are read from the
    /// Markdown TextMouth made of the feed's HTML, by the walk that leaves
    /// raw HTML out, and written from the reading text alone: no script,
    /// frame, picture, style, or handler of the feed's is in the document,
    /// and a link keeps only its address.
    func testAFeedsHTMLNeverReachesThePage() throws {
        let html = "<p style=\"display:none\" onclick=\"steal()\">Hello <b>bold</b> "
            + "<a href=\"https://trams.example/x\" onclick=\"steal()\" target=\"_blank\">the site</a>.</p>"
            + "<script>alert(1)</script><img src=\"https://tracker.example/p.gif\" onerror=\"steal()\" alt=\"A tram\">"
            + "<iframe src=\"https://frames.example/\"></iframe><style>p{color:red}</style>"
            + "<form action=\"https://forms.example/\"><input name=\"q\"></form>"
        let text = try XCTUnwrap(FeedTextConverter.read(html: html), "the feed's text read as nothing")
        // Markdown may hold HTML of its own, which the walk must leave out too.
        let hostile = text.markdown + "\n\n<script>alert(2)</script>\n\n<div onclick=\"steal()\">Inside a block.</div>\n\n"
            + "Words with <span onmouseover=\"steal()\">a span</span> inside."
        for markdown in [text.markdown, hostile] {
            let made = try written(FormattedNotes.Source(markdown: markdown, plainText: text.plainText, name: Self.name))
            let page = made.page.html
            // Markup and attributes only: words a converter kept as text
            // would be text, escaped, and harmless.
            for forbidden in ["<script", "steal", "onclick", "onerror", "onmouseover", "<iframe", "<img", "<form",
                              "<input", "<div", "<span", "tracker.example", "frames.example", "forms.example",
                              "display:none", "target="] {
                XCTAssertFalse(page.contains(forbidden), "\(forbidden) reached the page")
            }
            XCTAssertTrue(page.contains("Hello"), page)
            XCTAssertTrue(page.contains("<a href=\"https://trams.example/x\">the site</a>"), page)
        }
    }

    // MARK: - What the Sheets Show

    /// Show Description… shows the item's content when the feed gives it,
    /// else its summary, each from its own Markdown, and for an item with
    /// neither the sentence that says so, as plain text. The text is named
    /// with the item's title.
    func testShowDescriptionTakesTheMarkdownOfTheTextItShows() throws {
        let feed = Feed(feedURL: URL(fileURLWithPath: "/"), folderID: UUID(), subscribedDate: Date())
        let summary = try XCTUnwrap(FeedTextConverter.read(html: "<p>A short <em>summary</em>.</p>"))
        let content = try XCTUnwrap(FeedTextConverter.read(html: "<p>The whole <strong>content</strong>.</p>"))
        func item(summary: FeedText?, content: FeedText?) -> FeedItem {
            FeedItem(id: "guid:n", title: "Night trams", summary: summary, content: content, firstSeen: Date())
        }
        func description(summary: FeedText?, content: FeedText?) -> FeedItemDescription {
            FeedItemDescription(item(summary: summary, content: content), of: feed)
        }

        let both = description(summary: summary, content: content)
        XCTAssertEqual(both.text, "The whole content.")
        XCTAssertEqual(both.markdown, content.markdown)
        XCTAssertEqual(
            both.notes, FormattedNotes.Source(markdown: content.markdown, plainText: "The whole content.", name: Self.name)
        )

        let summarized = description(summary: summary, content: nil)
        XCTAssertEqual(summarized.text, "A short summary.")
        XCTAssertEqual(summarized.markdown, summary.markdown)

        let empty = description(summary: nil, content: nil)
        let sentence = FeedWording.noDescription(isArticle: item(summary: nil, content: nil).isArticle)
        XCTAssertNil(empty.markdown)
        XCTAssertEqual(empty.notes.plainText, sentence)
        XCTAssertEqual(FormattedNotes.read(empty.notes), FormattedNotes.Read(text: sentence, structure: nil))
    }

    /// Feed Info shows the feed's description from its Markdown, named
    /// with the feed's title, on both apps; a feed that describes itself
    /// with nothing shows none.
    func testFeedInfoTakesTheFeedsDescription() throws {
        var feed = Feed(feedURL: URL(fileURLWithPath: "/"), folderID: UUID(), subscribedDate: Date())
        XCTAssertNil(feed.descriptionNotes)
        feed.title = "The Tactile Atlas"
        let summary = try XCTUnwrap(FeedTextConverter.read(html: "<p>A show for <em>tests</em>.</p>"))
        feed.summary = summary
        XCTAssertEqual(
            feed.descriptionNotes,
            FormattedNotes.Source(markdown: summary.markdown, plainText: "A show for tests.", name: "Description of The Tactile Atlas")
        )
    }

    // MARK: - In the Page

    /// The notes' page has no place and no highlight: no block is the
    /// current one, nothing is painted, and there is no live region. The
    /// web area has the sheet's name for the text, the list is a list, and
    /// nothing took focus unasked.
    func testTheNotesPageHasNoPlaceAndNoHighlight() async throws {
        let read = FormattedNotes.read(FormattedNotes.Source(markdown: Self.markdown, plainText: "", name: Self.name))
        let host = FormattedTextHost(chapters: [])
        defer { host.takeDown() }
        guard await host.showText(read.chapter(named: Self.name), structure: read.structure, name: Self.name) else { return }
        XCTAssertEqual(host.settled, [true])
        XCTAssertNil(host.coordinator.problem)

        let state = await host.coordinator.scriptState(full: true)
        XCTAssertEqual(state["current"] as? Int, -1)
        XCTAssertEqual(state["currentBlocks"] as? [String], [], "a block of the notes is marked as the current one")
        XCTAssertEqual(state["sentence"] as? [String], [], "a sentence of the notes is painted")
        XCTAssertEqual(state["word"] as? [String], [], "a word of the notes is painted")
        XCTAssertEqual(state["live"] as? Int, 0)
        XCTAssertEqual(state["active"] as? String, "", "the notes took the page's focus unasked")
        XCTAssertEqual(host.focusRequests, 0, "the notes took keyboard focus unasked")
        let written = try XCTUnwrap(host.coordinator.chapter)
        XCTAssertEqual(state["texts"] as? [String], written.blocks.map { Fixtures.pageText(read.text, $0.range) })

        let page = await script(
            "return [document.documentElement.getAttribute('aria-label'), String(document.querySelectorAll('ul li').length),"
                + " String(document.querySelectorAll('a[href]').length), String(document.querySelectorAll('[aria-current]').length)]",
            in: host
        ) as? [String]
        XCTAssertEqual(page, [Self.name, "2", "1", "0"])

        // A pressed paragraph plays nothing: there is no book to play.
        await script(
            "document.getElementById('b0').dispatchEvent(new MouseEvent('click', {bubbles: true, detail: 0}))", in: host
        )
        let later = await host.coordinator.scriptState()
        XCTAssertEqual(later["currentBlocks"] as? [String], [])
        XCTAssertEqual(host.played, [])
    }

    /// A web link in the notes asks before it opens, as a book's does, and
    /// the view goes nowhere.
    func testALinkInTheNotesAsksBeforeItOpens() async throws {
        let read = FormattedNotes.read(FormattedNotes.Source(markdown: Self.markdown, plainText: "", name: Self.name))
        let host = FormattedTextHost(chapters: [])
        defer { host.takeDown() }
        guard await host.showText(read.chapter(named: Self.name), structure: read.structure, name: Self.name) else { return }

        await script("document.querySelector('a').click()", in: host)
        let asked = await host.wait(10) { host.coordinator.linkQuestion != nil }
        XCTAssertTrue(asked, "the link's press did not reach the question")
        XCTAssertEqual(host.coordinator.linkQuestion?.question, "Open trams.example in your browser?")
        XCTAssertEqual(host.opened, [])
        XCTAssertEqual(host.coordinator.webView.url, FormattedTextLockdown.pageURL, "the view went somewhere")
        host.coordinator.answerLinkQuestion(opens: false)
        XCTAssertEqual(host.opened, [], "Cancel opened the link")
    }

    // MARK: - Focus

    /// Show Description's text takes focus as it appears: asked while the
    /// page loads, the focus waits, and goes to the text's first paragraph
    /// once the page is there, once.
    func testTheNotesTakeFocusOnTheirFirstParagraphWhenAsked() async throws {
        let read = FormattedNotes.read(FormattedNotes.Source(markdown: Self.markdown, plainText: "", name: Self.name))
        let host = FormattedTextHost(chapters: [])
        defer { host.takeDown() }
        host.coordinator.showText(read.chapter(named: Self.name), structure: read.structure, name: Self.name)
        host.coordinator.focusFirstBlock()
        XCTAssertEqual(host.focusRequests, 0, "focus was taken before the page was there")
        XCTAssertTrue(host.coordinator.owesFocus)
        let settled = await host.wait { !host.settled.isEmpty }
        XCTAssertTrue(settled, "No formatted page settled: WebKit did not load in this test host")
        guard settled, host.coordinator.problem == nil else { return XCTFail("the notes' page could not be shown") }

        XCTAssertEqual(host.focusRequests, 1)
        XCTAssertFalse(host.coordinator.owesFocus)
        // The page's answer comes on a later turn of its own, so it is
        // asked until it says so, for at most ten seconds.
        var active = ""
        let limit = Date().addingTimeInterval(TestMachine.allowed(10))
        while active != "b0", Date() < limit {
            active = await host.coordinator.scriptState()["active"] as? String ?? ""
            if active != "b0" { try? await Task.sleep(nanoseconds: 20_000_000) }
        }
        XCTAssertEqual(active, "b0", "the page's focus is not on the notes' first paragraph")
    }

    /// A person who moved elsewhere while the notes loaded is left there:
    /// the waiting focus is dropped, as a reader's is (B57). And notes that
    /// were never asked to take focus, as Feed Info's, take none.
    func testTheNotesLeaveFocusWhereThePersonMovedIt() async throws {
        let read = FormattedNotes.read(FormattedNotes.Source(markdown: Self.markdown, plainText: "", name: Self.name))
        let host = FormattedTextHost(chapters: [])
        defer { host.takeDown() }
        let elsewhere = NSView()
        host.coordinator.showText(read.chapter(named: Self.name), structure: read.structure, name: Self.name)
        host.coordinator.focusFirstBlock()
        // The person tabbed to another control of the sheet meanwhile.
        host.keyboardHolderElsewhere = ObjectIdentifier(elsewhere)
        let settled = await host.wait { !host.settled.isEmpty }
        XCTAssertTrue(settled, "No formatted page settled: WebKit did not load in this test host")
        guard settled, host.coordinator.problem == nil else { return XCTFail("the notes' page could not be shown") }

        XCTAssertEqual(host.focusRequests, 0, "the page's readiness pulled focus back into the notes")
        XCTAssertFalse(host.coordinator.owesFocus)
        let state = await host.coordinator.scriptState()
        XCTAssertEqual(state["active"] as? String, "")
    }
}
