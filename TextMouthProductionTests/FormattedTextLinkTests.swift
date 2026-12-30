import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// Web links in Formatted Text (FR78's phase 4): which links are web links
/// (`FormattedTextLinkPolicy`), how the writer writes one, the question a
/// pressed link asks and the setting that turns it off, and the page's own
/// part: a pressed link takes the view nowhere and plays nothing.
///
/// No test opens anything. Opening goes through one seam,
/// `FormattedTextCoordinator.Links.open`, and `FormattedTextHost` gives it a
/// recorder; the tests read what the recorder was asked to open. Links are
/// pressed by the page's own `click()`, from TextMouth's script world: no
/// browser, no mail app, and no reader that speaks.
@MainActor
final class FormattedTextLinkTests: XCTestCase {
    private typealias Fixtures = FormattedTextFixtures
    private typealias Policy = FormattedTextLinkPolicy

    // MARK: - Helpers

    /// A chapter of `markdown` as the reader holds it, with its structure.
    private func chapter(_ markdown: String) throws -> (chapter: Chapter, structure: MarkdownStructure) {
        try XCTUnwrap(try ContentMarkdown.chapterWithStructure(in: markdown, at: 0, bookTitle: "Book"))
    }

    /// A chapter of `markdown` and its document with its structure, whole
    /// or in `range`; the document keeps the writers' invariant, or the
    /// test fails.
    private func written(
        _ markdown: String,
        range: Range<Int>? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> (chapter: Chapter, page: FormattedChapter) {
        let made = try chapter(markdown)
        let page = try XCTUnwrap(
            FormattedMarkdownWriter.write(
                made.chapter, structure: made.structure, range: range, labels: Fixtures.labels, styleSheet: ""
            ),
            "the structure does not fit its own chapter", file: file, line: line
        )
        Fixtures.assertInvariant(page, of: made.chapter.text, "the written chapter", file: file, line: line)
        return (made.chapter, page)
    }

    /// A settings model on `defaults` that starts no services and posts to a
    /// notification center of its own.
    private func settings(on defaults: UserDefaults) -> SettingsViewModel {
        SettingsViewModel(notificationCenter: NotificationCenter(), initializeServices: false, userDefaults: defaults)
    }

    // MARK: - Which Links Are Web Links

    /// An `http` or `https` address with a host is a web link, named by its
    /// host alone, in lowercase: never by the name and password an address
    /// may put before its host to pass for another site.
    func testAWebAddressIsAWebLinkNamedByItsHost() throws {
        let cases: [(destination: String, host: String)] = [
            ("https://example.com/a?b=1&c=2", "example.com"),
            ("http://example.com", "example.com"),
            ("HTTPS://Example.COM/x", "example.com"),
            ("  https://books.example.org/read \n", "books.example.org"),
            ("https://user:secret@evil.example/login", "evil.example"),
            ("https://bank.example@evil.example/", "evil.example"),
            ("https://example.com:8443/", "example.com"),
        ]
        for entry in cases {
            let link = try XCTUnwrap(Policy.webLink(to: entry.destination), entry.destination)
            XCTAssertEqual(link.kind, .web, entry.destination)
            XCTAssertEqual(link.name, entry.host, entry.destination)
            XCTAssertEqual(link.question, "Open \(entry.host) in your browser?")
        }
        // A host in another script is named as the address is sent, in
        // ASCII, so it cannot pass for a name it only looks like; a system
        // that reads no such address leaves the link text, which is safe too.
        if let named = Policy.webLink(to: "https://b\u{FC}cher.example/") {
            XCTAssertTrue(named.name.unicodeScalars.allSatisfy(\.isASCII), named.name)
        }
    }

    /// A `mailto` address with someone to write to is a web link too, named
    /// by its addressee, and its question says it opens the mail app.
    func testAMailAddressIsAWebLinkNamedByItsAddressee() throws {
        let link = try XCTUnwrap(Policy.webLink(to: "mailto:someone@example.com?subject=Hello"))
        XCTAssertEqual(link.kind, .mail)
        XCTAssertEqual(link.name, "someone@example.com")
        XCTAssertEqual(link.question, "Write to someone@example.com in your mail app?")
        XCTAssertEqual(link.url.absoluteString, "mailto:someone@example.com?subject=Hello")
    }

    /// Everything else stays text: no destination, an address inside the
    /// book, any other scheme, an address with no host or addressee, one
    /// with a control character in it, a mail link whose addressee holds
    /// one once its percent escapes are undone (a line break, a
    /// right-to-left override), and one whose host is longer than any
    /// host's name.
    func testEveryOtherDestinationIsNoWebLink() {
        let others: [String?] = [
            nil, "", "   ", "chapter2.xhtml", "chapter2.xhtml#note1", "#note1", "/absolute/path", "../up.html",
            "//example.com/no-scheme", "file:///etc/hosts", "javascript:alert(1)", "data:text/html,hello",
            "textmouth-page://book/chapter", "ftp://example.com/file", "tel:+15551234567", "sms:+15551234567",
            "about:blank", "https://", "https:///path", "http://?query", "mailto:", "mailto:?subject=x",
            "mailto:nobody", "mailto://someone@example.com", "https://exa\u{0}mple.com/", "https://example.com/a\nb",
            "mailto:some%0Aone@example.com", "mailto:%E2%80%AEmoc.elpmaxe@evil.example",
            "https://" + String(repeating: "a", count: Policy.longestHost + 1) + "/",
            "mailto:" + String(repeating: "a", count: Policy.longestAddressee) + "@example.com",
        ]
        for destination in others {
            XCTAssertNil(Policy.webLink(to: destination), destination ?? "nil")
        }
    }

    /// The second click of a double click on a link is passed over: the
    /// same address within a second. Another address, or the same one
    /// later, is a press of its own.
    func testTheSecondClickOfADoubleClickIsPassedOver() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/"))
        let other = try XCTUnwrap(URL(string: "https://example.org/"))
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        XCTAssertFalse(Policy.isRepeatedPress(of: url, after: nil, now: start))
        XCTAssertTrue(Policy.isRepeatedPress(of: url, after: (url, start), now: start.addingTimeInterval(0.3)))
        XCTAssertFalse(Policy.isRepeatedPress(of: other, after: (url, start), now: start.addingTimeInterval(0.3)))
        XCTAssertFalse(
            Policy.isRepeatedPress(of: url, after: (url, start), now: start.addingTimeInterval(Policy.repeatedPressSeconds))
        )
    }

    // MARK: - The Setting and the Words

    /// Ask before opening web links starts on, is kept under the key the
    /// feed sheets read, and travels in config.json; a file that does not
    /// name it leaves the device's own choice.
    func testAskBeforeOpeningWebLinksStartsOnIsKeptAndTravels() throws {
        let defaults = makeSandboxedPreferences("links-ask")
        let model = settings(on: defaults)
        XCTAssertTrue(model.asksBeforeOpeningWebLinks)
        XCTAssertTrue(Policy.asksFirst(in: defaults))

        model.asksBeforeOpeningWebLinks = false
        XCTAssertFalse(settings(on: defaults).asksBeforeOpeningWebLinks, "the setting was not kept")
        XCTAssertEqual(Policy.asksFirstKey, "asksBeforeOpeningWebLinks")
        XCTAssertEqual(defaults.object(forKey: "asksBeforeOpeningWebLinks") as? Bool, false)
        XCTAssertFalse(Policy.asksFirst(in: defaults))

        let portability = ConfigService.AppConfig.Portability.self
        let key = Policy.asksFirstKey
        XCTAssertTrue(portability.mirrored.contains { $0.storeKey == key && $0.field == key })
        XCTAssertFalse(portability.localStoreKeys.contains(key))
        let named = try JSONDecoder().decode(
            ConfigService.AppConfig.self, from: Data(#"{"asksBeforeOpeningWebLinks": false}"#.utf8)
        )
        XCTAssertEqual(named.asksBeforeOpeningWebLinks, false)
        let silent = try JSONDecoder().decode(ConfigService.AppConfig.self, from: Data("{}".utf8))
        XCTAssertNil(silent.asksBeforeOpeningWebLinks, "a file that names no choice must leave the device's own")
    }

    /// The setting's words, the two questions, and the alert's buttons.
    func testTheWords() {
        XCTAssertEqual(BookContentWording.askBeforeOpeningLinksTitle, "Ask before opening web links")
        XCTAssertEqual(
            BookContentWording.askBeforeOpeningLinksHint,
            "A web link in formatted text or in a feed's description asks before it opens your browser or mail app."
        )
        XCTAssertEqual(BookContentWording.openWebLinkQuestion(host: "example.com"), "Open example.com in your browser?")
        XCTAssertEqual(
            BookContentWording.openMailLinkQuestion(address: "someone@example.com"),
            "Write to someone@example.com in your mail app?"
        )
        XCTAssertEqual(BookContentWording.openLinkTitle, "Open")
        XCTAssertEqual(CommonWording.cancel, "Cancel")
    }

    // MARK: - The Writer

    /// A web link is an `a` with its address around its own words, inside
    /// its block. The reading text, the blocks, and the map are those of
    /// the same words without a link: speech and its following are
    /// unchanged.
    func testAWebLinkIsALinkAndTheMapIsAsWithoutIt() throws {
        let linked = try written("See [the site](https://example.com/a?b=1&c=2) or [write](mailto:someone@example.com) now.")
        let plain = try written("See the site or write now.")
        XCTAssertEqual(linked.chapter.text, "See the site or write now.")
        XCTAssertEqual(linked.page.blocks, plain.page.blocks)
        XCTAssertEqual(linked.page.scriptMap, plain.page.scriptMap)
        XCTAssertTrue(
            linked.page.html.contains(
                "See <a href=\"https://example.com/a?b=1&amp;c=2\">the site</a> or "
                    + "<a href=\"mailto:someone@example.com\">write</a> now."
            ),
            linked.page.html
        )
        XCTAssertFalse(plain.page.html.contains("<a "))
    }

    /// A link that is no web link shows as its text, with nothing of its
    /// destination in the page: a link within the book, a file, a script,
    /// and another scheme, until phase 5 gives the book's own links a way.
    func testAnyOtherLinkStaysText() throws {
        let made = try written(
            "One [inside](chapter2.xhtml#note1), two [anchor](#note2), three [script](javascript:alert(1)), "
                + "four [file](file:///etc/hosts), five [other](ftp://files.example/x)."
        )
        XCTAssertEqual(made.chapter.text, "One inside, two anchor, three script, four file, five other.")
        XCTAssertFalse(made.page.html.contains("<a"), made.page.html)
        for part in ["chapter2", "note2", "javascript", "/etc/hosts", "files.example", "href"] {
            XCTAssertFalse(made.page.html.contains(part), part)
        }
    }

    /// Emphasis inside a link stays inside it, a heading's link is in the
    /// heading, and an address that tries to close its attribute cannot: it
    /// is written as the rules read it, escaped.
    func testALinkHoldsItsEmphasisAndItsAddressIsEscaped() throws {
        let made = try written(
            "Read [*big* news](https://example.com/news) today.\n\n## More [here](https://example.org/more)\n\n"
                + "And [this](https://example.com/\"onmouseover=\"alert(1)) one."
        )
        XCTAssertTrue(
            made.page.html.contains("Read <a href=\"https://example.com/news\"><em>big</em> news</a> today."),
            made.page.html
        )
        XCTAssertTrue(made.page.html.contains("More <a href=\"https://example.org/more\">here</a></h2>"), made.page.html)
        XCTAssertFalse(made.page.html.contains("\"onmouseover"), "an address closed its attribute")
        XCTAssertFalse(made.page.html.contains("=\"alert"), "an address wrote an attribute of its own")
    }

    /// A window that cuts a link's words writes the part it holds as the
    /// link, and a window that holds none of them writes no link.
    func testAWindowCutsALinkWithItsText() throws {
        let markdown = "Alpha [linked words here](https://example.com/) omega."
        let cut = try written(markdown, range: 0..<12)
        XCTAssertEqual(cut.page.blocks.map { Fixtures.pageText(cut.chapter.text, $0.range) }, ["Alpha linked"])
        XCTAssertTrue(cut.page.html.contains("Alpha <a href=\"https://example.com/\">linked</a>"), cut.page.html)
        let before = try written(markdown, range: 0..<5)
        XCTAssertFalse(before.page.html.contains("<a "), before.page.html)
    }

    // MARK: - The Question's Seam

    /// A pressed web link asks, naming its host, and opens nothing until
    /// the answer is Open; Cancel opens nothing. What is opened goes to the
    /// seam, here a recorder.
    func testAPressedLinkAsksAndOpensOnlyOnOpen() throws {
        let host = FormattedTextHost(chapters: [])
        defer { host.takeDown() }
        var clock = Date(timeIntervalSinceReferenceDate: 5_000)
        host.coordinator.now = { clock }
        let url = try XCTUnwrap(URL(string: "https://example.com/a"))

        host.coordinator.linkPressed(url)
        XCTAssertEqual(host.coordinator.linkQuestion?.name, "example.com")
        XCTAssertEqual(host.coordinator.linkQuestion?.question, "Open example.com in your browser?")
        XCTAssertEqual(host.opened, [], "a link opened before its question was answered")

        // Another link pressed while the question is asked is passed over.
        clock += 5
        host.coordinator.linkPressed(URL(string: "https://example.org/b"))
        XCTAssertEqual(host.coordinator.linkQuestion?.name, "example.com")

        host.coordinator.endLinkQuestion()
        XCTAssertNil(host.coordinator.linkQuestion)
        XCTAssertEqual(host.opened, [], "Cancel opened the link")

        clock += 5
        host.coordinator.linkPressed(url)
        let asked = try XCTUnwrap(host.coordinator.linkQuestion)
        host.coordinator.openAskedLink(asked)
        XCTAssertNil(host.coordinator.linkQuestion)
        XCTAssertEqual(host.opened, [url])
        // The alert's own closing, after the button's answer.
        host.coordinator.endLinkQuestion()
        XCTAssertEqual(host.opened, [url], "the question's end opened a link")
    }

    /// Cancel under VoiceOver goes back to the link that asked (FU46), not to
    /// the words before it. Without VoiceOver nothing takes the focus.
    func testCancelGoesBackToTheLinkForVoiceOver() async {
        let read = FormattedNotes.read(FormattedNotes.Source(
            markdown: "See [the pier](https://example.com/pier) or [the harbour](https://example.com/harbour) today.",
            plainText: "", name: "Links"
        ))
        let host = FormattedTextHost(chapters: [])
        defer { host.takeDown() }
        guard await host.showText(read.chapter(named: "Links"), structure: read.structure, name: "Links") else { return }
        /// Presses the page's second link, and answers Cancel.
        func cancelTheSecondLink() async {
            await host.script("document.querySelectorAll('a')[1].click()")
            let asked = await host.wait(10) { host.coordinator.linkQuestion != nil }
            XCTAssertTrue(asked, "the link's press did not reach the question")
            host.coordinator.cancelLinkQuestion()
            XCTAssertNil(host.coordinator.linkQuestion)
        }

        await cancelTheSecondLink()
        XCTAssertEqual(host.focusRequests, 0, "the focus moved without VoiceOver")

        host.coordinator.voiceOverRuns = { true }
        await cancelTheSecondLink()
        XCTAssertEqual(host.focusRequests, 1)
        let focused = await host.script("return document.activeElement.textContent") as? String
        XCTAssertEqual(focused, "the harbour")
        XCTAssertEqual(host.opened, [], "Cancel opened a link")
    }

    /// While a link's question is up, and until VoiceOver is back, the text
    /// stays where the link is, though the iPhone's VoiceOver is in the alert
    /// then and speech is in another chapter. The text used to go to the
    /// speech meanwhile, and Cancel found the link gone.
    func testTheTextStaysWithTheLinkWhileItsQuestionIsUp() async throws {
        let made = try chapter(Self.linked)
        let host = FormattedTextHost(chapters: [Chapter(title: "One", text: "The first chapter."), made.chapter])
        defer { host.takeDown() }
        host.coordinator.reader?.structure = { index, _ in index == 1 ? made.structure : nil }
        host.coordinator.voiceOverRuns = { true }
        var clock = Date()
        host.coordinator.now = { clock }
        guard await host.load(ReaderSpokenPlace(chapterIndex: 1, offset: 0)) else { return }
        // The listener reads on here while speech goes to another chapter.
        host.focusIsInView = true
        host.coordinator.show(ReaderSpokenPlace(chapterIndex: 0, offset: 0))
        await host.script("document.querySelectorAll('a')[1].click()")
        let asked = await host.wait(10) { host.coordinator.linkQuestion != nil }
        XCTAssertTrue(asked, "the link's press did not reach the question")

        // The alert takes VoiceOver, and stays up for a while.
        clock += 60
        host.focusIsInView = false
        host.coordinator.voiceOverLeftText()
        host.coordinator.show(ReaderSpokenPlace(chapterIndex: 0, offset: 4))
        XCTAssertEqual(host.coordinator.shown?.chapterIndex, 1, "the text left the link while its question was up")

        host.coordinator.cancelLinkQuestion()
        clock += 1
        host.coordinator.show(ReaderSpokenPlace(chapterIndex: 0, offset: 8))
        XCTAssertEqual(host.coordinator.shown?.chapterIndex, 1, "the text left the link before VoiceOver was back")
        let focused = await host.script("return document.activeElement.textContent") as? String
        XCTAssertEqual(focused, "write")

        // A listener who went elsewhere has the text follow speech again.
        clock += 60
        let loads = host.settled.count
        host.coordinator.show(ReaderSpokenPlace(chapterIndex: 0, offset: 0))
        let followed = await host.wait { host.settled.count > loads }
        XCTAssertTrue(followed)
        XCTAssertEqual(host.coordinator.shown?.chapterIndex, 0)
    }

    /// A press soon after Cancel asks again: only a link opened at once, with
    /// the question off, makes a second press within a second the second
    /// click of a double click. Until December 9 every press counted, so a
    /// quick Cancel and press again was passed over without a word.
    func testAPressSoonAfterCancelAsksAgain() throws {
        let host = FormattedTextHost(chapters: [])
        defer { host.takeDown() }
        var clock = Date(timeIntervalSinceReferenceDate: 5_000)
        host.coordinator.now = { clock }
        let url = try XCTUnwrap(URL(string: "https://example.com/a"))

        host.coordinator.linkPressed(url)
        // The second click of a double click, while the question is asked.
        clock += 0.2
        host.coordinator.linkPressed(url)
        XCTAssertNotNil(host.coordinator.linkQuestion)
        host.coordinator.endLinkQuestion()

        clock += 0.3
        host.coordinator.linkPressed(url)
        XCTAssertEqual(host.coordinator.linkQuestion?.name, "example.com", "a press just after Cancel was passed over")
        XCTAssertEqual(host.opened, [])
    }

    /// Open opens the link the alert was shown for even when the alert has
    /// ended the question before Open's own action runs: SwiftUI sets the
    /// alert's `isPresented` to false as a button is pressed, in an order it
    /// does not document. Until December 9 Open read the question back, and
    /// in that order opened nothing.
    func testOpenOpensTheAskedLinkAfterTheQuestionEnded() throws {
        let host = FormattedTextHost(chapters: [])
        defer { host.takeDown() }
        let url = try XCTUnwrap(URL(string: "https://example.com/a"))
        host.coordinator.linkPressed(url)
        let asked = try XCTUnwrap(host.coordinator.linkQuestion)

        // The alert's binding first, then Open's action.
        host.coordinator.endLinkQuestion()
        host.coordinator.openAskedLink(asked)
        XCTAssertEqual(host.opened, [url], "Open opened nothing once the alert had ended the question")
        XCTAssertNil(host.coordinator.linkQuestion)
    }

    /// The Mac's question comes up in an alert over the text's window. There
    /// Escape and Return both leave the link alone, and only Open opens it,
    /// though the question has ended by then (B183).
    func testOnlyOpenOpensTheLinkFromTheMacsAlert() throws {
        let host = FormattedTextHost(chapters: [])
        defer { host.takeDown() }
        let url = try XCTUnwrap(URL(string: "https://example.com/a"))

        try withHostedView(Text("A page").formattedTextLinkQuestion(of: host.coordinator), until: { _ in true }) { hostingView in
            try assertOnlyTheAnswerActs(
                "Open", to: "Open example.com in your browser?", over: hostingView, isDone: { host.opened == [url] }
            ) {
                host.coordinator.linkPressed(url)
            }
        }
        XCTAssertNil(host.coordinator.linkQuestion)
    }

    /// With Ask before opening web links off a pressed link opens at once,
    /// once for a double click; a mail link asks, or opens, the same way.
    func testWithTheQuestionOffALinkOpensAtOnce() throws {
        let host = FormattedTextHost(chapters: [])
        defer { host.takeDown() }
        var clock = Date(timeIntervalSinceReferenceDate: 5_000)
        host.coordinator.now = { clock }
        let url = try XCTUnwrap(URL(string: "https://example.com/a"))
        let mail = try XCTUnwrap(URL(string: "mailto:someone@example.com"))

        host.asksBeforeOpeningLinks = false
        host.coordinator.linkPressed(url)
        XCTAssertNil(host.coordinator.linkQuestion)
        XCTAssertEqual(host.opened, [url])
        clock += 0.3
        host.coordinator.linkPressed(url)
        XCTAssertEqual(host.opened, [url], "the second click of a double click opened the link again")
        clock += 2
        host.coordinator.linkPressed(url)
        XCTAssertEqual(host.opened, [url, url])
        clock += 2
        host.coordinator.linkPressed(mail)
        XCTAssertEqual(host.opened, [url, url, mail])

        host.asksBeforeOpeningLinks = true
        clock += 2
        host.coordinator.linkPressed(mail)
        XCTAssertEqual(host.coordinator.linkQuestion?.question, "Write to someone@example.com in your mail app?")
        XCTAssertEqual(host.opened.count, 3)
    }

    /// An address that is no web link is passed over, whatever asked for
    /// it, with the question on or off: nothing is asked and nothing opens.
    func testAnAddressThatIsNoWebLinkIsPassedOver() {
        let host = FormattedTextHost(chapters: [])
        defer { host.takeDown() }
        for asks in [true, false] {
            host.asksBeforeOpeningLinks = asks
            for address in ["file:///etc/hosts", "textmouth-page://book/other", "javascript:alert(1)", "ftp://example.com/",
                            "about:blank", "tel:+15551234567"] {
                host.coordinator.linkPressed(URL(string: address))
                XCTAssertNil(host.coordinator.linkQuestion, address)
            }
            host.coordinator.linkPressed(nil)
        }
        XCTAssertEqual(host.opened, [])
    }

    // MARK: - In the Page

    /// Two web links and a link within the book, then a second paragraph.
    private static let linked = """
    Read [the site](https://example.com/a) or [write](mailto:someone@example.com) or [go](chapter2.xhtml).

    Second paragraph.
    """

    /// The page WebKit parses holds the two web links as links named by
    /// their own words, and the block's text is the reading text all the
    /// same. Pressing a link, as VoiceOver's press or a click does, asks
    /// its question, takes the view nowhere, and plays nothing, though the
    /// book is paused and a press of the paragraph itself would play.
    func testAPressedLinkInThePageAsksAndGoesNowhere() async throws {
        let made = try chapter(Self.linked)
        let host = FormattedTextHost(chapters: [made.chapter])
        defer { host.takeDown() }
        host.coordinator.reader?.structure = { _, _ in made.structure }
        guard await host.load(ReaderSpokenPlace(chapterIndex: 0, offset: 0)) else { return }
        XCTAssertEqual(host.settled, [true])

        let links = await host.script(
            "return Array.from(document.querySelectorAll('a'), (a) => [a.getAttribute('href'), a.textContent, a.closest('[id]').id])"
        ) as? [[String]]
        XCTAssertEqual(links, [
            ["https://example.com/a", "the site", "b0"],
            ["mailto:someone@example.com", "write", "b0"],
        ])
        let state = await host.coordinator.scriptState(full: true)
        XCTAssertEqual(state["texts"] as? [String], ["Read the site or write or go.", "Second paragraph."])
        XCTAssertEqual(state["live"] as? Int, 0)

        // The press, from TextMouth's world: the link's own click.
        await host.script("document.querySelector('a').click()")
        let asked = await host.wait(10) { host.coordinator.linkQuestion != nil }
        XCTAssertTrue(
            asked,
            "the link's press did not reach the question: WebKit did not report it as an activated link to the navigation delegate"
        )
        XCTAssertEqual(host.coordinator.linkQuestion?.name, "example.com")
        XCTAssertEqual(host.opened, [], "the link opened before its question was answered")
        XCTAssertEqual(host.played, [], "pressing a link played from its paragraph")
        XCTAssertEqual(host.coordinator.webView.url, FormattedTextLockdown.pageURL, "the view went somewhere")
        let after = await host.coordinator.scriptState()
        XCTAssertEqual(after["blocks"] as? Int, 2, "the page was replaced")

        host.coordinator.linkQuestion.map(host.coordinator.openAskedLink)
        XCTAssertEqual(host.opened.map(\.absoluteString), ["https://example.com/a"])

        // A press of the paragraph's own words still plays from it.
        await host.script(
            "document.getElementById('b1').dispatchEvent(new MouseEvent('click', {bubbles: true, detail: 0}))"
        )
        _ = await host.coordinator.scriptState()
        XCTAssertEqual(host.played, [ReaderSpokenPlace(chapterIndex: 0, offset: made.chapter.text.utf16Length - 17)])
    }

    /// A right click on a link shows no menu: the script cancels the link's
    /// `contextmenu`, so no menu offers to open or download the link without
    /// the question. A right click on the paragraph's own words keeps its
    /// menu. On the iPhone a link has no touch-and-hold menu, by the style
    /// sheet's rule for links, which only the iPhone's WebKit reads, so this
    /// test can read only the rule's text.
    func testALinkHasNoMenuOfItsOwn() async throws {
        let made = try chapter(Self.linked)
        let host = FormattedTextHost(chapters: [made.chapter])
        defer { host.takeDown() }
        host.coordinator.reader?.structure = { _, _ in made.structure }
        guard await host.load(ReaderSpokenPlace(chapterIndex: 0, offset: 0)) else { return }

        // dispatchEvent answers false when a listener cancelled the event.
        let shown = await host.script(
            """
            const menu = (node) => node.dispatchEvent(
              new MouseEvent('contextmenu', {bubbles: true, cancelable: true, button: 2})
            );
            return [menu(document.querySelector('a')), menu(document.getElementById('b1'))];
            """
        ) as? [Bool]
        XCTAssertEqual(shown, [false, true], "a link's menu was not cancelled, or the paragraph's words lost theirs")
        XCTAssertTrue(FormattedTextScript.styleSheet.contains("a{-webkit-touch-callout:none}"))
    }

    /// The context menu loses WebKit's commands that do nothing here (FU145), and keeps the rest. A menu that had no others is
    /// left with nothing to open for.
    func testTheMenuLosesWhatDoesNothingHere() throws {
        let page = FormattedTextWebView(frame: NSRect(x: 0, y: 0, width: 50, height: 50))
        let click = try FormattedTextHost.rightClick(at: .zero, in: page)
        /// What is left of a menu of WebKit's `commands`, a divider where one is empty.
        func left(of commands: [String]) -> NSMenu {
            let menu = NSMenu()
            menu.items = commands.map { command in
                guard !command.isEmpty else { return .separator() }
                let item = NSMenuItem(title: command, action: nil, keyEquivalent: "")
                item.identifier = NSUserInterfaceItemIdentifier("WKMenuItemIdentifier\(command)")
                return item
            }
            page.willOpenMenu(menu, with: click)
            return menu
        }

        let onAWord = left(of: ["LookUp", "", "Copy", "SpeechMenu"])
        XCTAssertEqual(onAWord.items.map(\.title), ["LookUp", "", "Copy", "SpeechMenu"])
        XCTAssertTrue(onAWord.allowsContextMenuPlugIns)
        XCTAssertEqual(left(of: ["GoBack", "GoForward", "Reload", "Copy"]).items.map(\.title), ["Copy"])
        XCTAssertEqual(left(of: ["OpenImageInNewWindow", "DownloadImage", "CopyImage"]).items.map(\.title), ["CopyImage"])
        let besideTheWords = left(of: ["GoBack", "", "Reload"])
        XCTAssertEqual(besideTheWords.items, [])
        XCTAssertFalse(besideTheWords.allowsContextMenuPlugIns)
    }

    /// The same of the menus WebKit opens itself, in a second chapter, where it has Back too: a right click on a word offers to
    /// copy it, and one below the text, where Back and Reload were all there was, opens nothing.
    func testNoMenuOpensForWhatGoesSomewhere() async throws {
        try TestMachine.skipUnlessGitHubRunner("The page's menus open on screen")
        let chapters = [try chapter("The first chapter.").chapter, try chapter("Second chapter's words.").chapter]
        let host = FormattedTextHost(chapters: chapters)
        defer { host.takeDown() }
        for index in chapters.indices {
            guard await host.load(ReaderSpokenPlace(chapterIndex: index, offset: 0)) else { return }
        }
        let word = await host.script("const box = document.getElementById('b0').getBoundingClientRect(); return [box.x, box.y];")
        let corner = try XCTUnwrap(word as? [Double])
        guard corner.count == 2 else { return XCTFail("The paragraph is nowhere") }
        let onAWord = try await host.menuCommands(at: NSPoint(x: corner[0] + 12, y: corner[1] + 12), within: 20)
        let names = try XCTUnwrap(onAWord, "No menu opened on a word")
        XCTAssertTrue(names.contains(NSUserInterfaceItemIdentifier("WKMenuItemIdentifierCopy")), "\(names)")
        XCTAssertTrue(FormattedTextWebView.refusedCommands.isDisjoint(with: names), "\(names)")

        let page = host.coordinator.webView.bounds
        let below = try await host.menuCommands(at: NSPoint(x: page.midX, y: page.maxY - 20), within: 3)
        XCTAssertNil(below, "A menu opened below the text")
    }

    /// Focus on a link, where VoiceOver's cursor puts it, makes Return the
    /// page's, which presses the link, and counts as focus on the link's
    /// block; focus on a paragraph gives Return back to the reader's
    /// shortcuts.
    func testReturnIsThePagesWhileALinkHasFocus() async throws {
        let made = try chapter(Self.linked)
        let host = FormattedTextHost(chapters: [made.chapter])
        defer { host.takeDown() }
        host.coordinator.reader?.structure = { _, _ in made.structure }
        guard await host.load(ReaderSpokenPlace(chapterIndex: 0, offset: 0)) else { return }
        XCTAssertFalse(host.coordinator.pageTakesReturn)
        XCTAssertFalse(FormattedTextView.takesReturn(host.coordinator.webView))

        await host.script("document.querySelector('a').focus()")
        let onLink = await host.wait(10) { host.coordinator.linkHasFocus }
        XCTAssertTrue(onLink, "the page did not report focus on a link")
        XCTAssertTrue(host.coordinator.pageTakesReturn)
        XCTAssertTrue(FormattedTextView.takesReturn(host.coordinator.webView))
        XCTAssertEqual(host.coordinator.focusedBlock, 0, "focus on a link is focus on its block")

        await host.script("return textmouth.focusBlock(1)")
        let offLink = await host.wait(10) { !host.coordinator.linkHasFocus && host.coordinator.focusedBlock == 1 }
        XCTAssertTrue(offLink, "focus on a paragraph left Return with the page")
        XCTAssertFalse(FormattedTextView.takesReturn(host.coordinator.webView))
    }
}
