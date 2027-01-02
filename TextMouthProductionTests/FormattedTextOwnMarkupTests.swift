import AppKit
import WebKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// A book's own document in the formatted Book content (FR78's phase 5),
/// in a hosted `WKWebView` that never shows: a small EPUB's chapters are
/// read as the reader reads them, and the coordinator shows each as the
/// book's own document. The tests hold what the phase promises: the
/// document's pictures, table, style, and footnote link are there and
/// named; speech is painted on the document's own words; a spoken word the
/// book's style hides is shown; the book's style can be turned off; a link
/// within the book moves the view and Go Back returns; nothing loads but
/// the book's own files, and a document's own refresh goes nowhere; a
/// chapter that does not line up, is too long, or has no document is shown
/// as TextMouth writes it; a document several chapters share shows each its
/// own part; and one page of a chapter is shown alone (FR95). Nothing
/// speaks, and no link opens anything.
@MainActor
final class FormattedTextOwnMarkupTests: XCTestCase {
    private typealias Fixtures = FormattedOwnBookFixtures

    /// What a test changes while its page is up.
    private final class Switches {
        /// Whether Use the book's style is on.
        var usesBookStyle = true
        /// Each word the coordinator sent of Go Back's link: true when one
        /// was kept, false when it was forgotten.
        var linkReturns: [Bool] = []
    }

    /// A host showing the fixture EPUB, its chapters, and its switches.
    private struct Shown {
        let host: FormattedTextHost
        let chapters: [Chapter]
        let switches: Switches
        let files: FormattedBookFiles
    }

    /// Reads the fixture EPUB as the reader does, its tables as `tables`
    /// says (nil: as before B26), and hosts a coordinator that may show its
    /// own documents. `change` edits the chapters the reader holds, and
    /// `keptMap` is put in the map cache before the first load.
    private func makeShown(
        tables: TableReading? = nil,
        change: ((inout [Chapter]) -> Void)? = nil,
        keptMap: [String]? = nil
    ) throws -> Shown {
        let epub = try Fixtures.makeEPUB(in: makeSandboxDirectory("OwnMarkup"))
        let read = try TableExtraction.$current.withValue(tables.map { TableExtraction(reading: $0) }) {
            try EPUBParser.prepareBook(url: epub).chapters.map(\.chapter)
        }
        // A fixture that lost a chapter fails here, before a `change` of
        // the first chapter would trap on an empty list.
        var chapters = try XCTUnwrap(read.count == 2 ? read : nil, "the fixture EPUB reads as two chapters")
        change?(&chapters)
        let source = FormattedBookSource(kind: .epub, fileURL: epub)
        let cache = FormattedDocumentMapCache(folder: try makeSandboxDirectory("OwnMarkupMaps"))
        if let keptMap, let key = FormattedDocumentMapCache.Key(file: epub) {
            cache.store(keptMap, for: source.bookID, key: key)
        }
        let files = FormattedBookFiles(source: source, maps: cache)
        let switches = Switches()
        let host = FormattedTextHost(chapters: chapters)
        let count = chapters.count
        host.coordinator.reader?.ownMarkup = FormattedTextCoordinator.OwnMarkup(
            files: files, chapterCount: { count }, usesBookStyle: { switches.usesBookStyle }
        )
        host.coordinator.reader?.linkReturnChanged = { switches.linkReturns.append($0) }
        return Shown(host: host, chapters: chapters, switches: switches, files: files)
    }

    /// A place in a chapter.
    private func place(_ offset: Int, chapter: Int = 0) -> ReaderSpokenPlace {
        ReaderSpokenPlace(chapterIndex: chapter, offset: offset)
    }

    /// What `body`, a function body run in the page, answers as a string;
    /// "" when it answers none.
    private func answer(_ host: FormattedTextHost, _ body: String) async -> String {
        (await host.script(body)) as? String ?? ""
    }

    /// Waits, up to 20 seconds scaled for the machine, until `body`, a
    /// function body run in the page, answers true.
    private func pageComesTo(_ host: FormattedTextHost, _ body: String) async -> Bool {
        let end = Date().addingTimeInterval(TestMachine.allowed(20))
        while Date() < end {
            if (await host.script(body)) as? Bool == true { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return false
    }

    /// Where `words` stand in `text`, in UTF-16 units; 0 with a failure
    /// when they are not there.
    private func offset(of words: String, in text: String, file: StaticString = #filePath, line: UInt = #line) -> Int {
        let range = (text as NSString).range(of: words)
        XCTAssertNotEqual(range.location, NSNotFound, "the reading text lacks “\(words)”", file: file, line: line)
        return range.location == NSNotFound ? 0 : range.location
    }

    // MARK: - The Document Shown

    /// A chapter of the EPUB is shown as the book's own document: its
    /// words line up, the page is in sight and named as the book's text
    /// is, the book's style applies, the table is a table, every picture
    /// has a name (its own description, or "Picture"), the footnote's link
    /// says what it is, and there is no live region.
    func testAChapterIsShownAsTheBooksOwnDocument() async throws {
        let shown = try makeShown()
        let host = shown.host
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }

        XCTAssertEqual(host.settled, [true])
        XCTAssertTrue(host.coordinator.isReady)
        XCTAssertNil(host.coordinator.problem)
        XCTAssertEqual(
            host.coordinator.ownPage,
            FormattedTextCoordinator.OwnPage(path: "OEBPS/ch1.xhtml", isShared: false, usesBookStyle: true)
        )
        // The iPhone's view paints the page's own background behind it.
        XCTAssertTrue(host.coordinator.showsBookColors, "a page in the book's own style is not shown in its colors")
        let alignment = try XCTUnwrap(host.coordinator.alignment)
        XCTAssertTrue(
            alignment.isGood,
            "\(alignment.alignedWordCount) of \(alignment.chapterWordCount) words lined up, \(alignment.spanWordCount) in the span"
        )
        XCTAssertEqual(host.coordinator.chapter?.blocks, alignment.blocks)
        XCTAssertFalse(alignment.blocks.isEmpty)

        let facts = await host.script("""
        const byId = (id) => document.getElementById(id);
        return {
          visibility: getComputedStyle(document.documentElement).visibility,
          name: document.documentElement.getAttribute('aria-label'),
          leadColor: getComputedStyle(document.querySelector('.lead')).color,
          headerCells: document.querySelectorAll('table th').length,
          plainAlt: byId('plain').getAttribute('alt'),
          describedAlt: byId('described').getAttribute('alt'),
          noteLabel: byId('ref1').getAttribute('aria-label'),
          nextLabel: byId('next').getAttribute('aria-label'),
          waits: Array.from(document.querySelectorAll('style')).filter(s => s.textContent === 'html{visibility:hidden!important}').length,
          viewports: Array.from(document.querySelectorAll('meta[name=viewport]')).map((m) => m.getAttribute('content'))
        };
        """) as? [String: Any] ?? [:]
        XCTAssertEqual(facts["visibility"] as? String, "visible")
        XCTAssertEqual(facts["name"] as? String, ReaderTextArea.accessibilityLabel)
        XCTAssertEqual(facts["leadColor"] as? String, "rgb(1, 2, 3)", "the book's style sheet did not apply")
        XCTAssertEqual(facts["headerCells"] as? Int, 2)
        XCTAssertEqual(facts["plainAlt"] as? String, BookContentWording.pictureName)
        XCTAssertEqual(BookContentWording.pictureName, "Picture")
        XCTAssertEqual(facts["describedAlt"] as? String, "A gull on a post")
        XCTAssertEqual(facts["noteLabel"] as? String, "Footnote 1")
        XCTAssertNil(facts["nextLabel"] as? String, "a link that is no footnote's keeps its own words")
        XCTAssertEqual(facts["waits"] as? Int, 0)
        // The iPhone would otherwise lay the document out 980 pixels wide.
        XCTAssertEqual(facts["viewports"] as? [String], [FormattedTextScript.viewport])

        let state = await host.coordinator.scriptState()
        XCTAssertEqual(state["blocks"] as? Int, alignment.blocks.count)
        XCTAssertEqual(state["live"] as? Int, 0)
        XCTAssertEqual(state["otherChanges"] as? Int, 0)
    }

    /// As speech moves, the sentence and the word are painted on the
    /// document's own words, one block is the current one, and the
    /// document changes in no other way.
    func testSpeechIsPaintedOnTheDocumentsOwnWords() async throws {
        let shown = try makeShown()
        let host = shown.host
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        let text = shown.chapters[0].text
        let paints = (await host.coordinator.scriptState())["paints"] as? Bool ?? false

        host.coordinator.show(place(offset(of: "nobody waved", in: text) + 2))
        var state = await host.coordinator.scriptState()
        if paints {
            XCTAssertEqual(state["word"] as? [String], ["nobody"])
            XCTAssertTrue(((state["sentence"] as? [String])?.first ?? "").contains("nobody waved"))
        }
        let lead = await answer(host, "const e = document.querySelectorAll('[aria-current]'); return e.length + ':' + (e[0] ? e[0].className : '')")
        XCTAssertEqual(lead, "1:lead")

        host.coordinator.show(place(offset(of: "Northquay", in: text) + 1))
        state = await host.coordinator.scriptState()
        if paints { XCTAssertEqual(state["word"] as? [String], ["Northquay"]) }
        let cell = await answer(host, "const e = document.querySelectorAll('[aria-current]'); return e.length + ':' + (e[0] ? e[0].localName : '')")
        XCTAssertEqual(cell, "1:td")

        try await Task.sleep(nanoseconds: 100_000_000)
        state = await host.coordinator.scriptState()
        XCTAssertEqual(state["otherChanges"] as? Int, 0, "speech changed the document beyond aria-current")
        XCTAssertEqual(state["live"] as? Int, 0)
        XCTAssertTrue(host.played.isEmpty)
    }

    /// A book that says its tables' column names before the cells (FR25) is
    /// shown as its own document all the same, where the names stand over the
    /// columns alone. While a name is spoken its cell is the current block,
    /// with its words painted and none of them as the word spoken; a cell
    /// that is pressed plays from its name.
    func testABookThatNamesItsColumnsKeepsItsOwnDocument() async throws {
        let shown = try makeShown(tables: .columnNames)
        let host = shown.host
        defer { host.takeDown() }
        let text = try XCTUnwrap(shown.chapters.first).text
        XCTAssertTrue(text.contains("\n\nPort: Northquay, Tide: High at noon\n\n"), text)
        guard await host.load(place(0)) else { return }
        XCTAssertEqual(host.coordinator.ownPage?.path, "OEBPS/ch1.xhtml")
        let alignment = try XCTUnwrap(host.coordinator.alignment)
        let alone = try makeShown(tables: .commas)
        defer { alone.host.takeDown() }
        XCTAssertEqual(alignment.chapterWordCount, FineWords.words(in: alone.chapters[0].text).count, "a name counts as a word of the book")

        let name = offset(of: "Tide: High", in: text)
        host.coordinator.show(place(name + 2))
        var state = await host.coordinator.scriptState()
        let paints = state["paints"] as? Bool ?? false
        if paints {
            XCTAssertEqual(state["sentence"] as? [String], ["High at noon"])
            XCTAssertEqual(state["word"] as? [String], [])
        }
        let current = "const e = document.querySelectorAll('[aria-current]'); return e.length + ':' + (e[0] ? e[0].textContent : '')"
        let naming = await answer(host, current)
        XCTAssertEqual(naming, "1:High at noon")
        host.coordinator.show(place(name + "Tide: ".utf16.count))
        state = await host.coordinator.scriptState()
        if paints { XCTAssertEqual(state["word"] as? [String], ["High"]) }
        let saying = await answer(host, current)
        XCTAssertEqual(saying, "1:High at noon")

        // A press as VoiceOver's comes, on the first cell of the row.
        await host.script("document.querySelector('td').click()")
        let played = await host.wait { !host.played.isEmpty }
        XCTAssertTrue(played, "the cell pressed did not play")
        XCTAssertEqual(host.played, [place(offset(of: "Port: Northquay", in: text))])
    }

    /// A press on a picture that stands by itself plays the description that is read aloud there; it played nothing. One
    /// without a description has nothing to play (FU146).
    func testAPressOnAPicturePlaysItsDescription() async throws {
        let shown = try makeShown()
        let host = shown.host
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        await host.script("document.getElementById('plain').click(); document.getElementById('described').click()")
        let played = await host.wait { !host.played.isEmpty }
        XCTAssertTrue(played, "the picture pressed did not play")
        let chapter = try XCTUnwrap(shown.chapters.first)
        XCTAssertEqual(host.played, [place(offset(of: "A gull on a post", in: chapter.text))])
    }

    /// A paragraph the book's style hides, whose words the reader reads
    /// aloud, is shown: TextMouth's style sheet has the last word.
    func testASpokenWordTheBooksStyleHidesIsShown() async throws {
        let shown = try makeShown()
        let host = shown.host
        defer { host.takeDown() }
        guard shown.chapters[0].text.contains("These hidden words are spoken") else {
            XCTFail("the reader leaves the hidden paragraph out, so the fixture no longer tests this")
            return
        }
        guard await host.load(place(0)) else { return }

        let display = await answer(host, "return getComputedStyle(document.querySelector('.gone')).display")
        XCTAssertEqual(display, "block")
        let marked = await host.script("return document.querySelector('.gone').hasAttribute('data-tm-shown')") as? Bool
        XCTAssertEqual(marked, true)
        // The words are painted like any others.
        host.coordinator.show(place(offset(of: "hidden words", in: shown.chapters[0].text)))
        let current = await answer(host, "const e = document.querySelector('[aria-current]'); return e ? e.className : ''")
        XCTAssertEqual(current, "gone")
    }

    /// A paragraph the book hides with an important rule more specific
    /// than TextMouth's (an id's), and one its own important style hides,
    /// are shown all the same, since their words are spoken.
    func testASpokenWordTheBooksImportantStyleHidesIsShown() async throws {
        let text = "Before the notes.\n\nThe first hidden note.\n\nThe second hidden note."
        let host = try makeFolderBook(
            content: """
            <html><head><style>#first{display:none!important}</style></head><body>
            <p>Before the notes.</p><p id="first">The first hidden note.</p>
            <p id="second" style="visibility:hidden!important">The second hidden note.</p>
            </body></html>
            """,
            chapters: [Chapter(title: "Notes", text: text)]
        )
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        XCTAssertNotNil(host.coordinator.ownPage)

        let styles = await answer(host, """
        return ['first', 'second'].map((id) => {
          const style = getComputedStyle(document.getElementById(id));
          return style.display + ' ' + style.visibility;
        }).join(', ');
        """)
        XCTAssertEqual(styles, "block visible, block visible")
    }

    // MARK: - Use the Book's Style

    /// With Use the book's style off the document has none of the book's
    /// style, and turning the setting on loads it again with it.
    func testTheBooksStyleCanBeTurnedOffAndOn() async throws {
        let shown = try makeShown()
        let host = shown.host
        defer { host.takeDown() }
        shown.switches.usesBookStyle = false
        guard await host.load(place(0)) else { return }

        XCTAssertEqual(host.coordinator.ownPage?.usesBookStyle, false)
        XCTAssertFalse(host.coordinator.showsBookColors, "a page without the book's style is shown in its colors")
        let plain = await host.script("""
        return {
          leadColor: getComputedStyle(document.querySelector('.lead')).color,
          links: document.querySelectorAll('link[rel~="stylesheet"]').length,
          goneDisplay: getComputedStyle(document.querySelector('.gone')).display
        };
        """) as? [String: Any] ?? [:]
        XCTAssertNotEqual(plain["leadColor"] as? String, "rgb(1, 2, 3)")
        XCTAssertEqual(plain["links"] as? Int, 0)
        XCTAssertEqual(plain["goneDisplay"] as? String, "block")

        // The same settings again load nothing.
        host.coordinator.settingsChanged()
        XCTAssertEqual(host.settled.count, 1)

        shown.switches.usesBookStyle = true
        host.coordinator.settingsChanged()
        let loaded = await host.wait { host.settled.count == 2 }
        XCTAssertTrue(loaded, "the page did not load again with the book's style")
        XCTAssertEqual(host.coordinator.ownPage?.usesBookStyle, true)
        XCTAssertTrue(host.coordinator.showsBookColors)
        let color = await answer(host, "return getComputedStyle(document.querySelector('.lead')).color")
        XCTAssertEqual(color, "rgb(1, 2, 3)")
    }

    // MARK: - Links within the Book

    /// A link to another chapter shows that chapter at the place the link
    /// names, with focus there, and moves no speech; Go Back brings the
    /// view back to the link's chapter, once.
    func testALinkToAnotherChapterMovesTheViewAndGoBackReturns() async throws {
        let shown = try makeShown()
        let host = shown.host
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }

        host.coordinator.linkPressed(URL(string: "textmouth-page://book/own/OEBPS/ch2.xhtml#deck"))
        let moved = await host.wait { host.settled.count == 2 }
        XCTAssertTrue(moved, "the link's chapter did not load")
        XCTAssertEqual(host.coordinator.shown?.chapterIndex, 1)
        XCTAssertEqual(host.coordinator.ownPage?.path, "OEBPS/ch2.xhtml")
        XCTAssertEqual(host.coordinator.linkReturn?.chapterIndex, 0)
        XCTAssertEqual(shown.switches.linkReturns, [true])
        XCTAssertTrue(host.played.isEmpty, "a link moved speech")
        let onDeck = await pageComesTo(host, "return document.activeElement && document.activeElement.id === 'deck'")
        XCTAssertTrue(onDeck, "focus did not come to the place the link names")

        // Speech in the first chapter does not pull the view back while focus is in it.
        host.focusIsInView = true
        host.coordinator.show(place(5))
        XCTAssertEqual(host.coordinator.shown?.chapterIndex, 1)

        XCTAssertTrue(host.coordinator.returnToLink())
        let back = await host.wait { host.settled.count == 3 }
        XCTAssertTrue(back, "Go Back did not load the link's chapter")
        XCTAssertEqual(host.coordinator.shown?.chapterIndex, 0)
        XCTAssertNil(host.coordinator.linkReturn)
        XCTAssertEqual(shown.switches.linkReturns, [true, false])
        XCTAssertFalse(host.coordinator.returnToLink(), "there was a second link to return to")
        XCTAssertTrue(host.played.isEmpty)
    }

    /// WebKit can ask about navigation before the page reports which link
    /// the person pressed. Deliver that number during the chapter lookup.
    func testGoBackUsesALinkReportedWhileLookingUpAnotherChapter() async throws {
        let host = try makeShown().host
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        let number = await host.script("return Array.from(document.querySelectorAll('a[href]')).indexOf(document.getElementById('next'))")
        let link = try XCTUnwrap(number as? Int)
        XCTAssertGreaterThanOrEqual(link, 0)
        host.coordinator.bookLinkPressed(path: "OEBPS/ch2.xhtml", anchor: "deck")
        host.coordinator.notePressedLink(link)

        let moved = await host.wait { host.settled.count == 2 }
        XCTAssertTrue(moved)
        XCTAssertEqual(host.coordinator.linkReturn?.link, link)
        XCTAssertTrue(host.coordinator.returnToLink())
        let back = await host.wait { host.settled.count == 3 }
        XCTAssertTrue(back)
        let onLink = await pageComesTo(host, "return document.activeElement?.id === 'next'")
        XCTAssertTrue(onLink)
    }

    /// A link to a place another chapter lacks shows that chapter from its
    /// start, as a browser does, with focus there and nothing said.
    func testALinkToAMissingPlaceOfAnotherChapterGoesToItsStart() async throws {
        let shown = try makeShown()
        let host = shown.host
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }

        let heard = await recordingAnnouncementsWhileAwaiting {
            host.coordinator.linkPressed(URL(string: "textmouth-page://book/own/OEBPS/ch2.xhtml#missing"))
            let moved = await host.wait { host.settled.count == 2 }
            XCTAssertTrue(moved, "the link's chapter did not load")
            let onStart = await pageComesTo(host, "return document.activeElement === document.querySelector('[tabindex]')")
            XCTAssertTrue(onStart, "focus did not come to the chapter's start")
        }
        XCTAssertEqual(heard.announcements, [])
        XCTAssertEqual(host.coordinator.shown?.chapterIndex, 1)
        XCTAssertEqual(host.coordinator.linkReturn?.chapterIndex, 0)
    }

    /// A footnote's link, pressed in the page, moves focus to the note in
    /// the same document without loading anything, and Go Back puts focus
    /// on the link again.
    func testAFootnoteLinkMovesToTheNoteAndGoBackReturnsToTheLink() async throws {
        let shown = try makeShown()
        let host = shown.host
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }

        await host.script("document.getElementById('ref1').click(); return true")
        let kept = await host.wait { host.coordinator.linkReturn != nil }
        XCTAssertTrue(kept, "the pressed footnote link moved nothing: the page's navigation did not reach the coordinator")
        // The note's link is the page's first link.
        XCTAssertEqual(host.coordinator.linkReturn?.chapterIndex, 0)
        XCTAssertEqual(host.coordinator.linkReturn?.link, 0)
        let onNote = await pageComesTo(
            host, "return !!document.activeElement && document.activeElement.textContent.includes('A note about the ferry')"
        )
        XCTAssertTrue(onNote, "focus did not come to the note")
        XCTAssertEqual(host.settled.count, 1, "a place in the same document loaded a page")
        XCTAssertTrue(host.opened.isEmpty)
        XCTAssertNil(host.coordinator.linkQuestion)

        XCTAssertTrue(host.coordinator.returnToLink())
        let onLink = await pageComesTo(host, "return !!document.activeElement && document.activeElement.id === 'ref1'")
        XCTAssertTrue(onLink, "Go Back did not put focus on the link")
        XCTAssertEqual(host.settled.count, 1)
        XCTAssertEqual(shown.switches.linkReturns, [true, false])
    }

    /// WebKit may ask about a link to a place in the same document before
    /// the page's own message says which link was pressed (B375). Go Back
    /// returns to the link all the same.
    func testGoBackReturnsToALinkWhoseNumberCameAfterItsNavigation() async throws {
        let host = try makeShown().host
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        let target = await answer(host, "return document.getElementById('ref1').href")

        // The press starts on its way first, with no navigation of its own,
        // and the question about the link is answered before it arrives.
        host.coordinator.webView.callAsyncJavaScript(
            """
            document.addEventListener('click', (event) => event.preventDefault(), { once: true });
            document.getElementById('ref1').click();
            """,
            arguments: [:], in: nil, in: FormattedTextLockdown.world
        )
        host.coordinator.linkPressed(URL(string: target))

        let kept = await host.wait { host.coordinator.linkReturn != nil }
        XCTAssertTrue(kept, "the link to \(target) was not followed")
        XCTAssertEqual(host.coordinator.linkReturn?.link, 0, "Go Back must remember the link itself")
        XCTAssertTrue(host.coordinator.returnToLink())
        let onLink = await pageComesTo(host, "return document.activeElement?.id === 'ref1'")
        XCTAssertTrue(onLink, "Go Back did not put focus on the link")
    }

    /// A link to a file of the book that is no chapter's goes nowhere, and
    /// VoiceOver says so (B351); so does a link out of the book's folder,
    /// with nothing said; a web link still asks first.
    func testOtherLinksGoNowhereAndAWebLinkStillAsks() async throws {
        let shown = try makeShown()
        let host = shown.host
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }

        let inTheBook = ["OEBPS/images/dot.png", "OEBPS/cover.xhtml", "OEBPS/missing.xhtml#x"]
        let heard = await recordingAnnouncementsAsHeardWhileAwaiting { recorder in
            // The two outside the book come first: a word about them would
            // be heard before the last of the others.
            for address in ["textmouth-page://book/secret", "file:///etc/hosts"] + inTheBook.map({ "textmouth-page://book/own/\($0)" }) {
                host.coordinator.linkPressed(URL(string: address))
            }
            _ = await host.wait { recorder.announcements.count >= inTheBook.count }
        }
        XCTAssertEqual(
            heard.announcements.map(\.message), inTheBook.map { _ in BookContentWording.linkLeadsNowhere }
        )
        XCTAssertEqual(host.settled.count, 1)
        XCTAssertEqual(host.coordinator.shown?.chapterIndex, 0)
        XCTAssertNil(host.coordinator.linkReturn)
        XCTAssertNil(host.coordinator.linkQuestion)

        await host.script("document.getElementById('web').click(); return true")
        let asked = await host.wait { host.coordinator.linkQuestion != nil }
        XCTAssertTrue(asked, "the web link did not ask")
        XCTAssertEqual(host.coordinator.linkQuestion?.name, "example.com")
        XCTAssertTrue(host.opened.isEmpty)
        XCTAssertEqual(host.settled.count, 1)
    }

    // MARK: - Nothing but the Book's Own Files

    /// The document's own picture loads; a picture on the web, one of
    /// another scheme, and one outside the book's folder do not, and no
    /// request of another scheme ever leaves the page. The document's own
    /// script and its picture's error handler never run, as in a web
    /// archive: an EPUB's or an HTML book's document is as shut.
    func testABooksOwnDocumentLoadsNothingButTheBooksOwnFiles() async throws {
        let shown = try makeShown()
        defer { shown.host.takeDown() }
        let compiled = await FormattedTextLockdown.ruleList.value
        let rules = try XCTUnwrap(compiled, "the content rules did not compile")
        let page = FormattedTextPage(rules: rules)
        defer { page.takeDown() }
        page.handler.files = shown.files
        page.handler.documentPath = "OEBPS/ch1.xhtml"
        let url = try XCTUnwrap(FormattedBookSource.url(forPath: "OEBPS/ch1.xhtml"))
        guard await page.load(at: url) else {
            XCTFail("the book's own document did not load")
            return
        }

        let widths = await page.script("""
        const width = (id) => document.getElementById(id).naturalWidth;
        return {plain: width('plain'), remote: width('remote'), outside: width('outside'), other: width('other')};
        """) as? [String: Any] ?? [:]
        XCTAssertEqual(widths["plain"] as? Int, 1, "the book's own picture did not load")
        XCTAssertEqual(widths["remote"] as? Int, 0)
        XCTAssertEqual(widths["outside"] as? Int, 0)
        XCTAssertEqual(widths["other"] as? Int, 0)
        XCTAssertEqual(page.otherRequests, 0, "the page asked another scheme for a file")
        let title = await page.script("return document.title") as? String
        XCTAssertEqual(title, "Harbour Lights", "a script of the book's own document ran")

        // A path that leaves the book is no document at all.
        let outside = try XCTUnwrap(URL(string: "textmouth-page://book/own/OEBPS/..%2F..%2Fsecret.xhtml"))
        let loaded = await page.load(at: outside)
        XCTAssertFalse(loaded, "a path outside the book was served")
    }

    /// The menu that WebKit opens on a picture offers to copy it, and neither a new window, of which there is none, nor a
    /// download, which nobody saves (FU145).
    func testAPicturesMenuOffersNoWindowAndNoDownload() async throws {
        try TestMachine.skipUnlessGitHubRunner("The page's menu opens on screen")
        let host = try makeShown().host
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        let isIn = await pageComesTo(host, "return document.getElementById('described').naturalWidth > 0")
        XCTAssertTrue(isIn, "the book's own picture did not load")
        // The picture is one pixel: big enough to click on, and in sight.
        let corner = await host.script("""
        const picture = document.getElementById('described');
        picture.style.width = picture.style.height = '80px';
        picture.scrollIntoView({block: 'center'});
        const box = picture.getBoundingClientRect();
        return [box.x, box.y];
        """) as? [Double] ?? []
        guard corner.count == 2 else { return XCTFail("the picture is nowhere") }
        let offered = try await host.menuCommands(at: NSPoint(x: corner[0] + 40, y: corner[1] + 40), within: 20)
        let names = try XCTUnwrap(offered, "no menu opened on the picture")
        XCTAssertTrue(names.contains(NSUserInterfaceItemIdentifier("WKMenuItemIdentifierCopyImage")), "\(names)")
        XCTAssertTrue(FormattedTextWebView.refusedCommands.isDisjoint(with: names), "\(names)")
    }

    // MARK: - TextMouth's Own Page Instead

    /// A chapter whose text was edited away from its document lines up
    /// poorly: TextMouth's own page of the reading text is shown, once,
    /// and follows speech as ever.
    func testAChapterThatLinesUpPoorlyIsShownAsTextMouthWritesIt() async throws {
        let edited = "An edited chapter. None of these sentences stands in the book's document, so nothing lines up."
        let shown = try makeShown(change: { $0[0].text = edited })
        let host = shown.host
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }

        XCTAssertEqual(host.settled, [true])
        XCTAssertNil(host.coordinator.ownPage)
        // The document came in first; TextMouth's page, in its place, takes
        // the box's colors again.
        XCTAssertFalse(host.coordinator.showsBookColors)
        XCTAssertTrue(host.coordinator.isReady)
        XCTAssertNil(host.coordinator.problem)
        XCTAssertFalse(host.coordinator.chapter?.html.isEmpty ?? true)
        let state = await host.coordinator.scriptState(full: true)
        XCTAssertEqual((state["texts"] as? [String])?.joined(), edited)
        host.coordinator.show(place(3))
        let current = await host.coordinator.scriptState()
        XCTAssertEqual(current["currentBlocks"] as? [String], ["b0"])
    }

    /// A chapter longer than a page of TextMouth's shows at once keeps its
    /// parts: its own document is not tried.
    func testAVeryLongChapterKeepsItsParts() async throws {
        let sentence = "A long chapter repeats this sentence many times over. "
        let long = String(repeating: sentence, count: FormattedTextFollowPolicy.maximumWindowLength / sentence.count + 2)
        let shown = try makeShown(change: { $0[0].text = long })
        let host = shown.host
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }

        XCTAssertNil(host.coordinator.ownPage)
        XCTAssertNil(host.coordinator.alignment)
        XCTAssertLessThanOrEqual(host.coordinator.shown?.window.count ?? .max, FormattedTextFollowPolicy.maximumWindowLength)
        XCTAssertEqual(host.settled, [true])
    }

    /// A document whose web content process ends, and ends again while its
    /// reload is on its way, gives way to TextMouth's own page of the
    /// chapter, which shows, rather than leave the chapter unshown.
    func testADocumentWhoseProcessEndsAgainGivesWayToTextMouthsPage() async throws {
        let shown = try makeShown()
        let host = shown.host
        defer { host.takeDown() }
        // Each load of the document asks for the style setting just before
        // it reaches WebKit: the second (the reload) ends its process again
        // as soon as it is on its way.
        var documentLoads = 0
        host.coordinator.reader?.ownMarkup = FormattedTextCoordinator.OwnMarkup(
            files: shown.files,
            chapterCount: { 2 },
            usesBookStyle: {
                documentLoads += 1
                if documentLoads == 2 {
                    Task { @MainActor in host.coordinator.webViewWebContentProcessDidTerminate(host.coordinator.webView) }
                }
                return true
            }
        )
        guard await host.load(place(0)) else { return }
        XCTAssertNotNil(host.coordinator.ownPage)

        host.coordinator.webViewWebContentProcessDidTerminate(host.coordinator.webView)
        let settled = await host.wait { host.settled.count == 2 }
        XCTAssertTrue(settled, "the chapter did not settle after its document's process ended twice")
        XCTAssertEqual(documentLoads, 2, "the document was loaded again after its process ended twice")
        XCTAssertEqual(host.settled, [true, true])
        XCTAssertNil(host.coordinator.problem)
        XCTAssertNil(host.coordinator.ownPage)
        XCTAssertTrue(host.coordinator.isReady)
        XCTAssertFalse(host.coordinator.chapter?.html.isEmpty ?? true, "TextMouth's own page was not written")
    }

    /// A chapter whose document the book does not hold is shown as
    /// TextMouth writes it, with no problem said.
    func testAMissingDocumentIsShownAsTextMouthWritesIt() async throws {
        let shown = try makeShown(keptMap: ["OEBPS/missing.xhtml", "OEBPS/ch2.xhtml"])
        let host = shown.host
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }

        XCTAssertEqual(host.settled, [true])
        XCTAssertNil(host.coordinator.ownPage)
        XCTAssertNil(host.coordinator.problem)
        XCTAssertTrue(host.coordinator.isReady)
        let state = await host.coordinator.scriptState(full: true)
        XCTAssertEqual((state["tags"] as? [String])?.first, "h1")
    }

    // MARK: - One Page at a Time (FR95)

    /// A chapter's own document shown one page at a time shows that page
    /// alone: a paragraph that runs on over the page's end goes on on the next
    /// one, and a picture between two pages is on both. Previous page and
    /// Next page stand at its ends, the only buttons that show. A page none
    /// of whose words are in the document is shown as TextMouth writes it,
    /// and the next one is the document again.
    func testOnePageOfABooksOwnDocumentIsShownAlone() async throws {
        let picture = "data:image/png;base64,\(Fixtures.dot.base64EncodedString())"
        let text = "The quay\n\nThe ferry left at noon. Half of them stayed below.\n\nA gull followed us out.\n\n"
            + "Chart: harbour soundings\n\nThe crossing took an hour."
        let host = try makeFolderBook(
            content: """
            <html><body><h1>The quay</h1><button>Buy</button><p>The ferry left at noon. Half of them stayed below.</p>
            <p>A gull followed us out.</p><img alt="" src="\(picture)"/><p>The crossing took an hour.</p></body></html>
            """,
            chapters: [Chapter(title: "The quay", text: text)]
        )
        defer { host.takeDown() }
        let starts = ["Half of them", "Chart:", "The crossing"].map { offset(of: $0, in: text) }
        host.pages = BookPages(breaks: starts.enumerated().map { PageBreak(label: "\($0 + 2)", characterOffset: $1) })
        /// What the page shows of the document, in order.
        func visible() async -> String {
            await answer(host, """
            return Array.from(document.querySelectorAll('h1, p, img, button'))
              .map((element) => element.getClientRects().length === 0 ? '-' : element.localName).join(' ');
            """)
        }
        /// Presses Next page and waits for the page it loads.
        func next() async -> Bool {
            let before = host.settled.count
            await host.script("document.getElementById(id).click()", ["id": FormattedTextScript.nextPartID])
            return await host.wait { host.settled.count > before }
        }
        guard await host.load(place(0)) else { return }
        XCTAssertEqual(host.coordinator.ownPage?.path, "content.html")
        XCTAssertEqual(host.coordinator.shown?.window, 0..<starts[0])
        XCTAssertEqual(host.coordinator.chapter?.blocks.last?.range.upperBound, starts[0])
        var elements = await visible()
        XCTAssertEqual(elements, "h1 - p - - - button")

        var turned = await next()
        XCTAssertTrue(turned, "Next page loaded nothing")
        XCTAssertEqual(host.coordinator.shown?.window, starts[0]..<starts[1])
        elements = await visible()
        XCTAssertEqual(elements, "button - - p p img - button")
        // Speech is painted on the page's own words.
        host.coordinator.show(place(starts[0] + 1))
        let current = await answer(host, "return document.querySelector('[aria-current]').innerText.trim()")
        XCTAssertEqual(current, "Half of them stayed below.")

        turned = await next()
        XCTAssertTrue(turned, "Next page loaded nothing")
        XCTAssertNil(host.coordinator.ownPage, "a page with none of the document's words is shown as the document")
        XCTAssertEqual(host.coordinator.shown?.window, starts[1]..<starts[2])
        XCTAssertEqual(host.coordinator.chapter?.blocks.count, 1)

        turned = await next()
        XCTAssertTrue(turned, "Next page loaded nothing")
        XCTAssertEqual(host.coordinator.ownPage?.path, "content.html", "one page that did not line up gave up the document")
        elements = await visible()
        XCTAssertEqual(elements, "button - - - - img p", "the book's last page has Next page")
        XCTAssertEqual(host.settled, [true, true, true, true])
    }

    /// The pages of a document together show each of its words once, wherever
    /// a page ends: in an emphasized phrase, right before a full stop outside
    /// one, in a table's cell, in a quotation's paragraph, or in a list, whose
    /// items keep the numbers they have in the whole list. A page's number
    /// between two pages, which the reading leaves out, is on both.
    func testTheDocumentsPagesTogetherShowEachWordOnce() async throws {
        let text = "One two three four five six.\n\nSeven eight. Nine ten.\n\nred, blue\n\nEleven twelve thirteen.\n\n"
            + "first thing\n\nsecond thing\n\nthird thing\n\nfourth thing\n\nThe end."
        let host = try makeFolderBook(
            content: """
            <html><body><p>One <em>two three <b>four</b></em> five six.</p><p>Seven <i>eight</i>. Nine ten.</p>
            <table><tr><td>red</td><td>blue</td></tr></table>
            <blockquote>Eleven twelve <span id="mark">77</span>thirteen.</blockquote>
            <ol start="4"><li>first thing</li><li>second thing</li><li>third thing</li><li>fourth thing</li></ol>
            <p>The end.</p></body></html>
            """,
            chapters: [Chapter(title: "Counting", text: text)]
        )
        defer { host.takeDown() }
        let starts = ["three", "Nine", "blue", "thirteen", "thing\n\nthird", "fourth", "The end"].map { offset(of: $0, in: text) }
        host.pages = BookPages(breaks: starts.enumerated().map { PageBreak(label: "\($0 + 2)", characterOffset: $1) })
        var pages: [String] = []
        for start in [0] + starts {
            guard await host.load(place(start)) else { return }
            // Every text that shows, with a list item's number before it.
            pages.append(await answer(host, """
            const words = [];
            const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
            for (let node = walker.nextNode(); node; node = walker.nextNode()) {
              const element = node.parentElement;
              if (element.closest('button') || element.getClientRects().length === 0 || !node.data.trim()) { continue; }
              const item = element.closest('li');
              if (item && item.hasAttribute('value')) { words.push(item.value + ':'); }
              words.push(node.data.trim());
            }
            return words.join(' ').replace(/ \\./g, '.');
            """))
        }
        XCTAssertEqual(pages, [
            "One two",
            "three four five six. Seven eight.",
            "Nine ten. red",
            "blue Eleven twelve 77",
            "77 thirteen. 4: first thing second",
            "5: thing third thing",
            "7: fourth thing",
            "The end.",
        ])
    }

    /// A link to a place on another page of the same document turns the page,
    /// with focus on the place, and Go Back shows the link's page again.
    func testALinkToAnotherPageTurnsThePageAndGoBackReturns() async throws {
        let text = "The ferry left at noon.\n\nNobody met the boat.\n\nThe road went up."
        let host = try makeFolderBook(
            content: """
            <html><body><p>The ferry <a id="link" href="#road">left</a> at noon.</p><p>Nobody met the boat.</p>
            <p id="road">The road went up.</p></body></html>
            """,
            chapters: [Chapter(title: "Ferry", text: text)]
        )
        defer { host.takeDown() }
        let road = offset(of: "The road", in: text)
        host.pages = BookPages(breaks: [offset(of: "Nobody", in: text), road].map { PageBreak(label: "\($0)", characterOffset: $0) })
        guard await host.load(place(0)) else { return }

        await host.script("document.getElementById('link').click(); return true")
        let turned = await host.wait { host.settled.count == 2 }
        XCTAssertTrue(turned, "the link did not turn the page")
        XCTAssertEqual(host.coordinator.shown?.window, road..<text.utf16Length)
        let onRoad = await pageComesTo(host, "return document.activeElement && document.activeElement.id === 'road'")
        XCTAssertTrue(onRoad, "focus did not come to the place the link names")
        XCTAssertNotNil(host.coordinator.linkReturn)

        XCTAssertTrue(host.coordinator.returnToLink())
        let back = await host.wait { host.settled.count == 3 }
        XCTAssertTrue(back, "Go Back did not show the link's page")
        XCTAssertEqual(host.coordinator.shown?.window.lowerBound, 0)
        let onLink = await pageComesTo(host, "return document.activeElement && document.activeElement.id === 'link'")
        XCTAssertTrue(onLink, "Go Back did not put focus on the link")
        XCTAssertTrue(host.played.isEmpty)
    }

    /// A link goes to the page of the first words at its place: from a mark
    /// between two pages to the later one, and from the second half of a
    /// paragraph to the page the paragraph begins on.
    func testALinkGoesToThePageOfThePlacesFirstWords() async throws {
        let text = "The ferry left at noon.\n\nNobody met the boat."
        let host = try makeFolderBook(
            content: """
            <html><body><p>The ferry <a id="on" href="#mark">left</a> at noon.</p><a id="mark"></a>
            <p id="boat">Nobody met the <a id="back" href="#boat">boat</a>.</p></body></html>
            """,
            chapters: [Chapter(title: "Ferry", text: text)]
        )
        defer { host.takeDown() }
        let nobody = offset(of: "Nobody", in: text)
        let met = offset(of: "met", in: text)
        host.pages = BookPages(breaks: [nobody, met].map { PageBreak(label: "\($0)", characterOffset: $0) })
        /// Clicks the element `id` and returns the window of the page it loads.
        func follow(_ id: String) async -> Range<Int>? {
            let before = host.settled.count
            await host.script("document.getElementById(id).click(); return true", ["id": id])
            let turned = await host.wait { host.settled.count > before }
            XCTAssertTrue(turned, "\(id) turned no page")
            return host.coordinator.shown?.window
        }
        guard await host.load(place(0)) else { return }
        var window = await follow("on")
        XCTAssertEqual(window, nobody..<met)
        window = await follow(FormattedTextScript.nextPartID)
        XCTAssertEqual(window, met..<text.utf16Length)
        window = await follow("back")
        XCTAssertEqual(window, nobody..<met)
    }

    // MARK: - Links between the Chapters of One Document (B351)

    /// A made-up book in one document, as an HTML book is: its contents, a
    /// chapter whose mark stands before its heading, and the notes, whose
    /// last lines point to a place the book lacks and to the document itself.
    private func makeOneDocumentBook() throws -> FormattedTextHost {
        try makeFolderBook(
            content: """
            <html><body><h1>Contents</h1><p>Read <a id="entry" href="#ferry">The Ferry</a> first.</p>
            <a id="ferry"></a><h1>The Ferry</h1><p>It left without us<a id="ref" href="content.html#note">*</a> at noon.</p>
            <h1>Notes</h1><p>What the harbour master wrote.</p><p id="note">By the harbour clock, which ran late.</p>
            <p>See <a id="lost" href="#nowhere">the map</a> or <a id="top" href="content.html">begin again</a>.</p></body></html>
            """,
            chapters: [
                Chapter(title: "Contents", text: "Contents\n\nRead The Ferry first."),
                Chapter(title: "The Ferry", text: "The Ferry\n\nIt left without us* at noon."),
                Chapter(
                    title: "Notes",
                    text: "Notes\n\nWhat the harbour master wrote.\n\nBy the harbour clock, which ran late.\n\n"
                        + "See the map or begin again."
                ),
            ]
        )
    }

    /// Presses the link `id` and waits for the page it loads.
    private func press(_ id: String, in host: FormattedTextHost, file: StaticString = #filePath, line: UInt = #line) async {
        let before = host.settled.count
        await host.script("document.getElementById(id).click(); return true", ["id": id])
        let loaded = await host.wait { host.settled.count > before }
        XCTAssertTrue(loaded, "the link \(id) loaded nothing", file: file, line: line)
    }

    /// Whether focus comes to the paragraph or heading that begins with
    /// `words`. A page with no focus names its whole body.
    private func focusComes(to words: String, in host: FormattedTextHost) async -> Bool {
        await pageComesTo(host, """
        const active = document.activeElement;
        return !!active && active !== document.body && active.textContent.startsWith('\(words)');
        """)
    }

    /// A contents entry shows the chapter its mark stands before, and a
    /// note's number the chapter that ends the document, each with focus on
    /// the place, as a link to another document does; no speech moves, and
    /// Go Back returns to the link itself. A link to the document alone goes
    /// to its first chapter.
    func testALinkToAnotherChapterOfTheSameDocumentShowsThatChapter() async throws {
        let host = try makeOneDocumentBook()
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }

        await press("entry", in: host)
        XCTAssertEqual(host.coordinator.shown?.chapterIndex, 1)
        XCTAssertEqual(host.coordinator.ownPage?.path, "content.html")
        XCTAssertEqual(host.coordinator.linkReturn?.chapterIndex, 0)
        let onHeading = await focusComes(to: "The Ferry", in: host)
        XCTAssertTrue(onHeading, "focus did not come to the chapter's heading")

        await press("ref", in: host)
        XCTAssertEqual(host.coordinator.shown?.chapterIndex, 2)
        XCTAssertEqual(host.coordinator.linkReturn?.chapterIndex, 1)
        let onNote = await focusComes(to: "By the harbour clock", in: host)
        XCTAssertTrue(onNote, "focus did not come to the note")

        var loads = host.settled.count
        XCTAssertTrue(host.coordinator.returnToLink())
        let back = await host.wait { host.settled.count > loads }
        XCTAssertTrue(back, "Go Back did not load the link's chapter")
        XCTAssertEqual(host.coordinator.shown?.chapterIndex, 1)
        let onLink = await pageComesTo(host, "return !!document.activeElement && document.activeElement.id === 'ref'")
        XCTAssertTrue(onLink, "Go Back did not put focus on the link")

        await press("ref", in: host)
        await press("top", in: host)
        XCTAssertEqual(host.coordinator.shown?.chapterIndex, 0, "the document's start is in its first chapter")
        let onStart = await focusComes(to: "Contents", in: host)
        XCTAssertTrue(onStart, "focus did not come to the document's start")
        XCTAssertEqual(host.coordinator.linkReturn?.chapterIndex, 2)
        XCTAssertTrue(host.played.isEmpty, "a link moved speech")

        // From the start, the same link has nowhere else to go.
        loads = host.settled.count
        host.coordinator.linkPressed(URL(string: "textmouth-page://book/own/content.html"))
        let kept = await host.wait { host.coordinator.linkReturn?.chapterIndex == 0 }
        XCTAssertTrue(kept, "the link to the start was not followed")
        XCTAssertEqual(host.settled.count, loads)
    }

    /// Several chapters of a document may each number their notes from 1. A
    /// link then means its own chapter's note, and in a chapter that has none
    /// the document's first.
    func testALinkMeansItsOwnChaptersNoteWhereANameRepeats() async throws {
        let names = ["One", "Two", "Three"]
        let parts = names.map { name in
            "<h1>\(name)</h1><p>The road to \(name) was shut<a id=\"ref\(name)\" href=\"#note1\">*</a> all week.</p>"
                + (name == "Three" ? "" : "<p id=\"note1\">Note of chapter \(name), by the driver.</p>")
        }
        let chapters = names.map { name in
            let note = name == "Three" ? "" : "\n\nNote of chapter \(name), by the driver."
            return Chapter(title: name, text: "\(name)\n\nThe road to \(name) was shut* all week." + note)
        }
        for (index, expected) in [(1, 1), (2, 0)] {
            let host = try makeFolderBook(content: "<html><body>\(parts.joined())</body></html>", chapters: chapters)
            defer { host.takeDown() }
            guard await host.load(place(0, chapter: index)) else { return }
            await host.script("document.getElementById(id).click(); return true", ["id": "ref\(names[index])"])
            let followed = await host.wait { host.coordinator.linkReturn != nil }
            XCTAssertTrue(followed, "chapter \(names[index])'s link was not followed")
            let onNote = await focusComes(to: "Note of chapter \(names[expected])", in: host)
            XCTAssertTrue(onNote, "chapter \(names[index])'s link did not lead to chapter \(names[expected])'s note")
            XCTAssertEqual(host.coordinator.shown?.chapterIndex, expected)
        }
    }

    /// A link to a place the document lacks changes nothing, and VoiceOver
    /// says so once: nothing else tells that the press was heard.
    func testALinkToAMissingPlaceSaysSo() async throws {
        let host = try makeOneDocumentBook()
        defer { host.takeDown() }
        guard await host.load(place(0, chapter: 2)) else { return }
        let heard = await recordingAnnouncementsAsHeardWhileAwaiting { recorder in
            await host.script("document.getElementById('lost').click(); return true")
            _ = await host.wait { !recorder.announcements.isEmpty }
            // Anything the page still had to answer comes before this.
            _ = await answer(host, "return document.title")
        }
        XCTAssertEqual(heard.announcements.map(\.message), [BookContentWording.linkLeadsNowhere])
        XCTAssertEqual(host.settled.count, 1)
        XCTAssertEqual(host.coordinator.shown?.chapterIndex, 2)
        XCTAssertNil(host.coordinator.linkReturn)
    }

    /// One page at a time, a link to a place on a later page of another
    /// chapter shows that chapter's page with the place, not its first.
    func testALinkToAnotherChapterShowsThePageWithThePlace() async throws {
        let host = try makeOneDocumentBook()
        defer { host.takeDown() }
        let notes = host.chapters[2].text
        let clock = offset(of: "By the harbour", in: notes)
        let map = offset(of: "See the map", in: notes)
        host.pages = BookPages(breaks: [
            PageBreak(label: "1", characterOffset: 0), PageBreak(label: "2", chapterIndex: 1, characterOffset: 0),
            PageBreak(label: "3", chapterIndex: 2, characterOffset: 0),
            PageBreak(label: "4", chapterIndex: 2, characterOffset: clock),
            PageBreak(label: "5", chapterIndex: 2, characterOffset: map),
        ])
        guard await host.load(place(0, chapter: 1)) else { return }
        await press("ref", in: host)
        let turned = await host.wait { host.coordinator.shown?.window == clock..<map }
        XCTAssertTrue(turned, "the link shows \(String(describing: host.coordinator.shown)) instead of page 4")
        XCTAssertEqual(host.coordinator.shown?.chapterIndex, 2)
        let onNote = await focusComes(to: "By the harbour clock", in: host)
        XCTAssertTrue(onNote, "focus did not come to the note")
        XCTAssertEqual(host.coordinator.linkReturn?.chapterIndex, 1)
        XCTAssertTrue(host.played.isEmpty)
    }

    /// A link pressed while the chapter showed whole, with pages chosen since:
    /// Go Back shows the page the link is on, not the chapter's first.
    func testGoBackFindsTheLinksPageWhenPagesWereChosenSince() async throws {
        let text = "The ferry left at noon.\n\nNobody met the boat.\n\nThe road went up."
        let host = try makeFolderBook(
            content: """
            <html><body><p id="ferry">The ferry left at noon.</p>
            <p>Nobody <a id="link" href="#ferry">met the boat</a>.</p><p>The road went up.</p></body></html>
            """,
            chapters: [Chapter(title: "Ferry", text: text)]
        )
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        host.focusIsInView = true
        // WebKit reports focus and navigation separately. Start the press
        // only once the coordinator knows which paragraph owns the link.
        await host.script("document.getElementById('link').focus(); return true")
        let focused = await host.wait { host.coordinator.linkHasFocus && host.coordinator.focusedBlock == 1 }
        XCTAssertTrue(focused, "the coordinator did not receive focus on the second paragraph's link")
        await host.script("document.getElementById('link').click(); return true")
        let kept = await host.wait { host.coordinator.linkReturn != nil }
        XCTAssertTrue(kept, "the link was not followed")
        XCTAssertEqual(host.coordinator.linkReturn?.link, 0, "Go Back must remember the link itself")
        let arrived = await host.wait { host.coordinator.focusedBlock == 0 && !host.coordinator.linkHasFocus }
        XCTAssertTrue(arrived, "the destination did not receive focus before the change to pages")

        let nobody = offset(of: "Nobody", in: text)
        let road = offset(of: "The road", in: text)
        host.pages = BookPages(breaks: [nobody, road].map { PageBreak(label: "\($0)", characterOffset: $0) })
        host.coordinator.scopeChanged()
        let chosen = await host.wait { host.settled.count == 2 }
        XCTAssertTrue(chosen, "the choice loaded nothing")
        XCTAssertEqual(host.coordinator.shown?.window, 0..<nobody, "the destination is on page one")
        // The coordinator's page number can change before WebKit lays out
        // the page. Check what a reader has in front of them before Go Back.
        let firstPage = await pageComesTo(host, """
        return document.getElementById('ferry')?.getClientRects().length > 0
          && document.getElementById('link')?.getClientRects().length === 0;
        """)
        XCTAssertTrue(firstPage, "page one did not show the destination alone")

        XCTAssertTrue(host.coordinator.returnToLink())
        let back = await host.wait { host.settled.count == 3 }
        XCTAssertTrue(back, "Go Back did not show the link's page")
        XCTAssertEqual(host.coordinator.shown?.window, nobody..<road)
        let onLink = await pageComesTo(host, """
        const link = document.getElementById('link');
        return link?.getClientRects().length > 0 && document.activeElement === link
          && document.getElementById('ferry')?.getClientRects().length === 0;
        """)
        if !onLink {
            let active = await answer(host, "return document.activeElement?.outerHTML?.slice(0, 200)")
            XCTFail("Go Back did not put focus on the link. Active element: \(active), loads: \(host.settled)")
        }
    }

    // MARK: - A Book Kept as a Folder

    /// A host showing a DAISY 2.02 book kept as a folder, whose one content
    /// document, content.html, is `content`, and which the reader holds as
    /// `chapters`.
    private func makeFolderBook(content: String, chapters: [Chapter]) throws -> FormattedTextHost {
        let book = try makeSandboxDirectory("OwnFolder")
        try Data("<html><body><h1>Contents</h1></body></html>".utf8).write(to: book.appendingPathComponent("ncc.html"))
        try Data(content.utf8).write(to: book.appendingPathComponent("content.html"))
        let files = FormattedBookFiles(
            source: FormattedBookSource(kind: .daisy, fileURL: book),
            maps: FormattedDocumentMapCache(folder: try makeSandboxDirectory("OwnFolderMaps"))
        )
        let host = FormattedTextHost(chapters: chapters)
        let count = chapters.count
        host.coordinator.reader?.ownMarkup = FormattedTextCoordinator.OwnMarkup(files: files, chapterCount: { count })
        return host
    }

    /// The book's language reaches a document that names none, as it does
    /// TextMouth's own page.
    func testADocumentWithNoLanguageIsShownInTheBooks() async throws {
        let text = "Die Fähre legte mittags ab. Am Kai sah niemand auf."
        let host = try makeFolderBook(
            content: "<html><body><p>\(text)</p></body></html>", chapters: [Chapter(title: "Fähre", text: text)]
        )
        host.coordinator.reader?.language = "de"
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        XCTAssertEqual(host.coordinator.ownPage?.path, "content.html")
        let language = await answer(host, "return document.body.lang")
        XCTAssertEqual(language, "de")
    }

    /// A document that asks to go elsewhere by itself, with a refresh to
    /// its own file under another address, stays where it is: only the
    /// coordinator's own load of a page is allowed. (Let through, the
    /// refresh would replace the page with a copy nothing set up, which
    /// the wait keeps out of sight.)
    func testADocumentsOwnRefreshGoesNowhere() async throws {
        let text = "The ferry left at noon. Nobody on the quay looked up."
        let host = try makeFolderBook(
            content: """
            <html><head><meta http-equiv="refresh" content="0; url=content.html?again"></head>
            <body><p>\(text)</p></body></html>
            """,
            chapters: [Chapter(title: "Ferry", text: text)]
        )
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        XCTAssertEqual(host.coordinator.ownPage?.path, "content.html")

        // The refresh is due at once: a moment for it to come and be refused.
        try await Task.sleep(nanoseconds: UInt64(TestMachine.allowed(1) * 1_000_000_000))
        let address = await answer(host, "return location.search + '|' + getComputedStyle(document.documentElement).visibility")
        XCTAssertEqual(address, "|visible", "the document's refresh loaded a page the coordinator did not ask for")
        XCTAssertTrue(host.coordinator.isReady)
        XCTAssertEqual(host.settled, [true])
    }

    /// A DAISY 2.02 book kept as a folder whose one content document holds
    /// all three chapters, which share nearly every word, and a picture
    /// each: the middle chapter lines up with its own part of the document
    /// alone, the page shows only that part, its picture with it, and
    /// speech is painted there. So it does whether the parts stand straight
    /// in the body, as an HTML book's often do, or each in a section of its
    /// own, parted by rules: a rule between two parts shows with both.
    func testAChapterOfASharedDocumentShowsItsOwnPartAlone() async throws {
        let paragraph = "The tide came in and the boats rose with it, as they did every evening."
        let picture = "data:image/png;base64,\(Fixtures.dot.base64EncodedString())"
        let names = ["one", "two", "three"]
        let parts = names.map {
            "<h1>Part \($0)</h1><img alt=\"The quay\" src=\"\(picture)\"/><p>\(paragraph)</p><p>\(paragraph)</p>"
        }
        let chapters = names.map { Chapter(title: "Part \($0)", text: "Part \($0)\n\n\(paragraph)\n\n\(paragraph)") }
        let layouts = [
            (parts.joined(), "- - - - h1 img p p - - - -"),
            (parts.map { "<section>\($0)</section>" }.joined(separator: "<hr/>"), "- - - - hr h1 img p p hr - - - -"),
        ]
        for (body, expected) in layouts {
            let host = try makeFolderBook(content: "<html><body>\(body)</body></html>", chapters: chapters)
            defer { host.takeDown() }
            guard await host.load(place(0, chapter: 1)) else { return }

            XCTAssertEqual(
                host.coordinator.ownPage,
                FormattedTextCoordinator.OwnPage(path: "content.html", isShared: true, usesBookStyle: true)
            )
            let alignment = try XCTUnwrap(host.coordinator.alignment)
            XCTAssertTrue(alignment.isGood, "\(alignment.spanWordCount) words in the span of \(alignment.chapterWordCount)")
            XCTAssertEqual(alignment.spanWordCount, alignment.chapterWordCount, "the stretch reached other chapters")
            // An element inside a hidden section has no box of its own.
            let visible = await answer(host, """
            return Array.from(document.querySelectorAll('h1, img, p, hr'))
              .map((element) => element.getClientRects().length === 0 ? '-' : element.localName).join(' ');
            """)
            XCTAssertEqual(visible, expected, "the page shows more or less than the chapter's part")

            // The first "boats" of the chapter is in its first paragraph, the
            // document's fifth block.
            host.coordinator.show(place(offset(of: "boats", in: chapters[1].text), chapter: 1))
            let current = await answer(host, """
            const blocks = Array.from(document.querySelectorAll('h1, p'));
            return Array.from(document.querySelectorAll('[aria-current]')).map((e) => blocks.indexOf(e)).join(',');
            """)
            XCTAssertEqual(current, "4")
        }
    }
}
